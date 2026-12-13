package id.teliseng.tel_iseng

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.location.Geocoder
import android.net.Uri
import android.provider.ContactsContract.CommonDataKinds.Phone
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import kotlin.concurrent.thread

internal class SosBridge(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private var picking: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "sms" -> result.success(
                sms(
                    call.argument<List<String>>("numbers").orEmpty(),
                    call.argument<String>("body").orEmpty(),
                ),
            )
            "share" -> result.success(share(call.argument<String>("text").orEmpty()))
            "place" -> place(call.argument<Double>("lat"), call.argument<Double>("lng"), result)
            "pick" -> pick(result)
            else -> result.notImplemented()
        }
    }

    private fun sms(numbers: List<String>, body: String): Boolean {
        val to = Uri.encode(numbers.joinToString(";"), "+;")
        val intent = Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:$to")).putExtra("sms_body", body)
        return start(intent)
    }

    private fun share(text: String): Boolean {
        val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
        return start(Intent.createChooser(send, null))
    }

    private fun start(intent: Intent): Boolean =
        try {
            activity.startActivity(intent)
            true
        } catch (e: ActivityNotFoundException) {
            false
        }

    @Suppress("DEPRECATION")
    private fun place(lat: Double?, lng: Double?, result: MethodChannel.Result) {
        if (lat == null || lng == null || !Geocoder.isPresent()) {
            result.success(null)
            return
        }
        thread {
            val line = runCatching {
                Geocoder(activity, Locale("id", "ID")).getFromLocation(lat, lng, 1)?.firstOrNull()?.let {
                    listOfNotNull(
                        it.thoroughfare ?: it.featureName,
                        it.subLocality,
                        it.locality,
                        it.subAdminArea,
                        it.adminArea,
                    ).distinct().joinToString(", ")
                }
            }.getOrNull()
            activity.runOnUiThread { result.success(line) }
        }
    }

    private fun pick(result: MethodChannel.Result) {
        picking?.success(null)
        picking = result
        if (!startForResult(Intent(Intent.ACTION_PICK, Phone.CONTENT_URI))) {
            picking = null
            result.success(null)
        }
    }

    private fun startForResult(intent: Intent): Boolean =
        try {
            activity.startActivityForResult(intent, PICK_REQUEST)
            true
        } catch (e: ActivityNotFoundException) {
            false
        }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_REQUEST) return false
        val result = picking ?: return true
        picking = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return true
        }
        val picked = runCatching {
            activity.contentResolver.query(uri, arrayOf(Phone.DISPLAY_NAME, Phone.NUMBER), null, null, null)?.use {
                if (it.moveToFirst()) {
                    mapOf("name" to it.getString(0).orEmpty(), "phone" to it.getString(1).orEmpty())
                } else {
                    null
                }
            }
        }.getOrNull()
        result.success(picked)
        return true
    }

    private companion object {
        const val PICK_REQUEST = 4711
    }
}
