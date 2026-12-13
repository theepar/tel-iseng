package id.teliseng.tel_iseng.evac

import android.Manifest
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

object EvacBridge : EventChannel.StreamHandler, MethodChannel.MethodCallHandler {
    private const val METHOD_CHANNEL = "id.teliseng/evac"
    private const val EVENT_CHANNEL = "id.teliseng/evac_events"

    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private var appContext: Context? = null
    private var lastState: Map<String, Any?>? = null
    private var pendingLaunch: Map<String, Any?>? = null
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null

    fun attach(engine: FlutterEngine, context: Context) {
        appContext = context.applicationContext
        methodChannel = MethodChannel(engine.dartExecutor.binaryMessenger, METHOD_CHANNEL).also {
            it.setMethodCallHandler(this)
        }
        eventChannel = EventChannel(engine.dartExecutor.binaryMessenger, EVENT_CHANNEL).also {
            it.setStreamHandler(this)
        }
    }

    fun detach() {
        methodChannel?.setMethodCallHandler(null)
        eventChannel?.setStreamHandler(null)
        methodChannel = null
        eventChannel = null
        sink = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    private fun post(event: Map<String, Any?>) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            sink?.success(event)
        } else {
            main.post { sink?.success(event) }
        }
    }

    fun emitState(spec: TripSpec, snap: Snapshot?, gpsOn: Boolean, running: Boolean) {
        val state = HashMap<String, Any?>()
        state["type"] = "state"
        state["running"] = running
        state["tripId"] = spec.tripId
        state["destId"] = spec.destId
        state["destName"] = spec.destName
        state["kind"] = spec.kind
        state["forumId"] = spec.forumId
        state["destLat"] = spec.destLat
        state["destLng"] = spec.destLng
        state["mode"] = spec.mode
        state["gpsOn"] = gpsOn
        state["hasFix"] = snap != null
        if (snap != null) {
            state["remainingM"] = snap.remainingM
            state["totalM"] = snap.totalM
            state["progress"] = snap.progress
            state["etaS"] = snap.etaS
            state["stage"] = snap.stage.wire
            state["lat"] = snap.lat
            state["lng"] = snap.lng
            state["accuracyM"] = snap.accuracyM
        }
        lastState = if (running) state else null
        post(state)
    }

    fun emitOffRoute(spec: TripSpec, snap: Snapshot) {
        post(
            mapOf(
                "type" to "offRoute",
                "tripId" to spec.tripId,
                "lat" to snap.lat,
                "lng" to snap.lng,
            ),
        )
    }

    fun emitArrived(spec: TripSpec) {
        post(mapOf("type" to "arrived", "tripId" to spec.tripId, "destId" to spec.destId))
    }

    fun emitStopped(spec: TripSpec, reason: String) {
        post(mapOf("type" to "stopped", "tripId" to spec.tripId, "reason" to reason))
    }

    fun emitError(code: String, message: String) {
        post(mapOf("type" to "error", "code" to code, "message" to message))
    }

    fun handleIntent(intent: Intent?) {
        val action = intent?.getStringExtra(EvacNotifier.EXTRA_EVAC_ACTION) ?: return
        val launch = HashMap<String, Any?>()
        launch["type"] = "launch"
        launch["action"] = action
        launch["forumId"] = intent.getStringExtra(EvacNotifier.EXTRA_FORUM_ID) ?: ""
        launch["destName"] = intent.getStringExtra(EvacNotifier.EXTRA_DEST_NAME) ?: ""
        launch["destId"] = intent.getStringExtra(EvacNotifier.EXTRA_DEST_ID) ?: ""
        launch["kind"] = intent.getStringExtra(EvacNotifier.EXTRA_KIND) ?: ""
        if (intent.hasExtra(EvacNotifier.EXTRA_LAT)) {
            launch["lat"] = intent.getDoubleExtra(EvacNotifier.EXTRA_LAT, 0.0)
            launch["lng"] = intent.getDoubleExtra(EvacNotifier.EXTRA_LNG, 0.0)
        }
        intent.removeExtra(EvacNotifier.EXTRA_EVAC_ACTION)
        val live = sink
        if (live != null) {
            pendingLaunch = null
            post(launch)
        } else {
            pendingLaunch = launch
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val ctx = appContext
        if (ctx == null) {
            result.error("no_context", "context missing", null)
            return
        }
        when (call.method) {
            "capabilities" -> result.success(capabilities(ctx))
            "start" -> result.success(start(ctx, call))
            "stop" -> {
                val service = EvacTrackingService.instance
                if (service != null) {
                    service.stopByUser()
                } else {
                    ctx.stopService(Intent(ctx, EvacTrackingService::class.java))
                }
                result.success(null)
            }
            "updateRoute" -> result.success(updateRoute(call))
            "state" -> result.success(if (EvacTrackingService.running) lastState else null)
            "consumeLaunch" -> {
                val launch = pendingLaunch
                pendingLaunch = null
                result.success(launch)
            }
            "openSettings" -> result.success(openSettings(ctx, call.argument<String>("page") ?: "app"))
            else -> result.notImplemented()
        }
    }

    private fun capabilities(ctx: Context): Map<String, Any?> {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val progressStyle = Build.VERSION.SDK_INT >= 36
        val promoted = progressStyle && try {
            nm.canPostPromotedNotifications()
        } catch (e: Throwable) {
            false
        }
        return mapOf(
            "sdk" to Build.VERSION.SDK_INT,
            "progressStyle" to progressStyle,
            "promotedAllowed" to promoted,
            "notificationsEnabled" to NotificationManagerCompat.from(ctx).areNotificationsEnabled(),
        )
    }

    private fun hasLocationPermission(ctx: Context): Boolean =
        ContextCompat.checkSelfPermission(ctx, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

    private fun doubles(call: MethodCall, key: String): DoubleArray {
        val list = call.argument<List<Number>>(key) ?: return DoubleArray(0)
        return DoubleArray(list.size) { list[it].toDouble() }
    }

    private fun start(ctx: Context, call: MethodCall): String {
        if (!hasLocationPermission(ctx)) return "no_location_permission"
        val lat = call.argument<Number>("destLat")?.toDouble()
        val lng = call.argument<Number>("destLng")?.toDouble()
        if (lat == null || lng == null) return "bad_request"
        val intent = Intent(ctx, EvacTrackingService::class.java)
            .setAction(EvacTrackingService.ACTION_START)
            .putExtra(EvacTrackingService.EXTRA_TRIP_ID, call.argument<String>("tripId") ?: "")
            .putExtra(EvacTrackingService.EXTRA_DEST_ID, call.argument<String>("destId") ?: "")
            .putExtra(EvacTrackingService.EXTRA_DEST_NAME, call.argument<String>("destName") ?: "")
            .putExtra(EvacTrackingService.EXTRA_KIND, call.argument<String>("kind") ?: "")
            .putExtra(EvacTrackingService.EXTRA_FORUM_ID, call.argument<String>("forumId") ?: "")
            .putExtra(EvacTrackingService.EXTRA_MODE, call.argument<String>("mode") ?: "auto")
            .putExtra(EvacTrackingService.EXTRA_DEST_LAT, lat)
            .putExtra(EvacTrackingService.EXTRA_DEST_LNG, lng)
            .putExtra(EvacTrackingService.EXTRA_DISTANCE_M, call.argument<Number>("distanceM")?.toDouble() ?: 0.0)
            .putExtra(EvacTrackingService.EXTRA_DURATION_S, call.argument<Number>("durationS")?.toDouble() ?: 0.0)
            .putExtra(EvacTrackingService.EXTRA_LATS, doubles(call, "lats"))
            .putExtra(EvacTrackingService.EXTRA_LNGS, doubles(call, "lngs"))
        return try {
            ContextCompat.startForegroundService(ctx, intent)
            "ok"
        } catch (e: Exception) {
            "foreground_denied"
        }
    }

    private fun updateRoute(call: MethodCall): Boolean {
        val service = EvacTrackingService.instance ?: return false
        service.applyRoute(
            doubles(call, "lats"),
            doubles(call, "lngs"),
            call.argument<Number>("distanceM")?.toDouble() ?: 0.0,
            call.argument<Number>("durationS")?.toDouble() ?: 0.0,
        )
        return true
    }

    private fun openSettings(ctx: Context, page: String): Boolean {
        val candidates = ArrayList<Intent>()
        if (page == "promoted" && Build.VERSION.SDK_INT >= 36) {
            candidates.add(
                Intent("android.settings.MANAGE_APP_PROMOTED_NOTIFICATIONS", Uri.parse("package:${ctx.packageName}")),
            )
            candidates.add(
                Intent("android.settings.MANAGE_APP_PROMOTED_NOTIFICATIONS")
                    .putExtra(Settings.EXTRA_APP_PACKAGE, ctx.packageName),
            )
        }
        if (Build.VERSION.SDK_INT >= 26) {
            candidates.add(
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, ctx.packageName),
            )
        }
        candidates.add(
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}")),
        )
        for (intent in candidates) {
            try {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                ctx.startActivity(intent)
                return true
            } catch (e: Exception) {
            }
        }
        return false
    }
}
