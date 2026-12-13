package id.teliseng.tel_iseng

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.Bundle
import id.teliseng.tel_iseng.evac.EvacBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val mapHeading by lazy { MapHeading(this) }
    private val sosBridge by lazy { SosBridge(this) }
    private val nearbyChat by lazy { NearbyChatBridge(this) }
    private val navigationPip by lazy { NavigationPip(this) }
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        EvacBridge.handleIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EvacBridge.attach(flutterEngine, applicationContext)
        nearbyChat.attach(flutterEngine.dartExecutor.binaryMessenger)
        navigationPip.attach(flutterEngine.dartExecutor.binaryMessenger)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "tel_iseng/map_heading")
            .setStreamHandler(mapHeading)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tel_iseng/sos")
            .setMethodCallHandler(sosBridge)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tel_iseng/maps")
            .setMethodCallHandler { call, result ->
                val lat = call.argument<Double>("lat")
                val lng = call.argument<Double>("lng")
                val url = call.argument<String>("url")
                if (call.method == "openUrl" && url != null) {
                    result.success(openWeb(url))
                } else if (call.method == "show" && lat != null && lng != null) {
                    result.success(showPlace(lat, lng, call.argument<String>("label")))
                } else if (call.method != "open" || lat == null || lng == null) {
                    result.notImplemented()
                } else {
                    result.success(openMaps(lat, lng))
                }
            }
    }

    private fun openMaps(lat: Double, lng: Double): Boolean =
        startNavigation("google.navigation:q=$lat,$lng&mode=d", "com.google.android.apps.maps") ||
            startNavigation("geo:0,0?q=$lat,$lng", null) ||
            openWeb("https://www.google.com/maps/dir/?api=1&destination=$lat,$lng&travelmode=driving&dir_action=navigate")

    private fun showPlace(lat: Double, lng: Double, label: String?): Boolean {
        val name = Uri.encode(label?.take(60) ?: "")
        val query = if (name.isEmpty()) "$lat,$lng" else "$lat,$lng($name)"
        return startNavigation("geo:$lat,$lng?q=$query", "com.google.android.apps.maps") ||
            startNavigation("geo:$lat,$lng?q=$query", null) ||
            openWeb("https://www.google.com/maps/search/?api=1&query=$lat,$lng")
    }

    private fun startNavigation(uri: String, pkg: String?): Boolean {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(uri))
        if (pkg != null) intent.setPackage(pkg)
        return try {
            startActivity(intent)
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    private fun openWeb(url: String): Boolean {
        val uri = Uri.parse(url)
        if (uri.scheme != "https") return false
        return try {
            startActivity(Intent(Intent.ACTION_VIEW, uri))
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (sosBridge.onActivityResult(requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onResume() {
        super.onResume()
        mapHeading.resume()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        nearbyChat.permissionResult(requestCode)
    }

    override fun onPause() {
        mapHeading.pause()
        super.onPause()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        navigationPip.onUserLeaveHint()
    }

    override fun onPictureInPictureModeChanged(inPictureInPicture: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(inPictureInPicture, newConfig)
        navigationPip.onModeChanged(inPictureInPicture)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        EvacBridge.detach()
        nearbyChat.detach()
        navigationPip.detach()
        mapHeading.onCancel(null)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "tel_iseng/map_heading")
            .setStreamHandler(null)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        EvacBridge.handleIntent(intent)
    }
}
