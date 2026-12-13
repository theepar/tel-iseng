package id.teliseng.tel_iseng

import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.os.Build
import android.util.Rational
import android.view.WindowManager
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal class NavigationPip(private val activity: MainActivity) {
    private var channel: MethodChannel? = null
    private var enabled = false

    private val supported: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "tel_iseng/navigation_pip").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "configure" -> {
                        configure(call.argument<Boolean>("enabled") == true)
                        result.success(mapOf(
                            "supported" to supported,
                            "inPip" to (supported && activity.isInPictureInPictureMode),
                        ))
                    }
                    "enter" -> result.success(enter())
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun configure(requested: Boolean) {
        enabled = requested && supported
        if (requested) {
            activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && supported) {
            runCatching { activity.setPictureInPictureParams(params()) }
        }
    }

    fun onUserLeaveHint() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) enter()
    }

    fun onModeChanged(inPip: Boolean) {
        channel?.invokeMethod("modeChanged", inPip)
    }

    private fun enter(): Boolean {
        if (!enabled || Build.VERSION.SDK_INT < Build.VERSION_CODES.O || activity.isFinishing) return false
        return runCatching { activity.enterPictureInPictureMode(params()) }.getOrDefault(false)
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun params(): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder().setAspectRatio(Rational(4, 3))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) builder.setAutoEnterEnabled(enabled)
        return builder.build()
    }

    fun detach() {
        configure(false)
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
