package id.teliseng.tel_iseng

import android.content.Intent
import android.os.Bundle
import id.teliseng.tel_iseng.evac.EvacBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel

class MainActivity : FlutterActivity() {
    private val mapHeading by lazy { MapHeading(this) }
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        EvacBridge.handleIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EvacBridge.attach(flutterEngine, applicationContext)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "tel_iseng/map_heading")
            .setStreamHandler(mapHeading)
    }

    override fun onResume() {
        super.onResume()
        mapHeading.resume()
    }

    override fun onPause() {
        mapHeading.pause()
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        EvacBridge.detach()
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
