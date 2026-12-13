package id.teliseng.tel_iseng.evac

import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import kotlin.math.abs

class EvacTrackingService : Service(), LocationListener {
    private var spec: TripSpec? = null
    private var engine: TripEngine? = null
    private var locationManager: LocationManager? = null
    private val handler = Handler(Looper.getMainLooper())
    private var gpsOn = true
    private var finished = false
    private var lastGpsFixAt = 0L
    private var lastNotifyAt = 0L
    private var lastNotifyRemaining = -1.0
    private var lastNotifyStage: Stage? = null
    private var lastNotifyGpsOn = true
    private val timeoutTask = Runnable { finish("timeout") }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> startTrip(intent)
            ACTION_STOP -> finish("user")
            else -> if (engine == null) stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun startTrip(intent: Intent) {
        val parsed = parse(intent)
        if (parsed == null) {
            EvacNotifier.ensureChannels(this)
            val placeholder = TripSpec("", "", "", "", "", 0.0, 0.0, "auto", 1.0)
            tryStartForeground(EvacNotifier.trip(this, placeholder, null, true))
            EvacBridge.emitError("bad_request", "invalid trip")
            finish("error")
            return
        }
        stopUpdates()
        handler.removeCallbacks(timeoutTask)
        finished = false
        spec = parsed.first
        engine = TripEngine(parsed.first, parsed.second)
        instance = this
        lastNotifyAt = 0L
        lastNotifyRemaining = -1.0
        lastNotifyStage = null
        EvacNotifier.ensureChannels(this)
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(EvacNotifier.ID_ARRIVE)
        locationManager = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        gpsOn = isGpsEnabled()
        val distanceM = intent.getDoubleExtra(EXTRA_DISTANCE_M, 0.0)
        val durationS = intent.getDoubleExtra(EXTRA_DURATION_S, 0.0)
        val initialSnap = seedInitialLocation() ?: engine?.seedFromRoute(distanceM, durationS)
        if (!tryStartForeground(EvacNotifier.trip(this, parsed.first, initialSnap, gpsOn))) {
            EvacBridge.emitError("foreground_denied", "foreground service not allowed")
            finish("error")
            return
        }
        if (!startUpdates()) {
            EvacBridge.emitError("no_location_permission", "location permission missing")
            finish("error")
            return
        }
        if (finished) return
        handler.postDelayed(timeoutTask, MAX_TRIP_MS)
        EvacBridge.emitState(parsed.first, engine?.lastSnapshot, gpsOn, running = true)
    }

    private fun seedInitialLocation(): Snapshot? {
        val currentEngine = engine ?: return null
        val lm = locationManager ?: return null
        val now = System.currentTimeMillis()
        var bestLoc: Location? = null
        for (p in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, LocationManager.PASSIVE_PROVIDER)) {
            val loc = try { lm.getLastKnownLocation(p) } catch (_: SecurityException) { null } catch (_: Exception) { null } ?: continue
            val ageMs = (SystemClock.elapsedRealtimeNanos() - loc.elapsedRealtimeNanos) / 1_000_000L
            if (ageMs <= SEED_MAX_AGE_MS && (bestLoc == null || loc.elapsedRealtimeNanos > bestLoc.elapsedRealtimeNanos)) {
                bestLoc = loc
            }
        }
        val loc = bestLoc ?: return null
        val fix = Fix(
            lat = loc.latitude,
            lng = loc.longitude,
            accuracyM = if (loc.hasAccuracy()) loc.accuracy.toDouble().coerceAtMost(90.0) else 25.0,
            speedMps = if (loc.hasSpeed()) loc.speed.toDouble() else null,
            timeMs = now,
        )
        return currentEngine.onFix(fix)
    }

    private fun parse(intent: Intent): Pair<TripSpec, RoutePath>? {
        val destLat = intent.getDoubleExtra(EXTRA_DEST_LAT, Double.NaN)
        val destLng = intent.getDoubleExtra(EXTRA_DEST_LNG, Double.NaN)
        if (!destLat.isFinite() || !destLng.isFinite()) return null
        val mode = intent.getStringExtra(EXTRA_MODE) ?: "auto"
        val distanceM = intent.getDoubleExtra(EXTRA_DISTANCE_M, 0.0)
        val durationS = intent.getDoubleExtra(EXTRA_DURATION_S, 0.0)
        val spec = TripSpec(
            tripId = intent.getStringExtra(EXTRA_TRIP_ID) ?: "",
            destId = intent.getStringExtra(EXTRA_DEST_ID) ?: "",
            destName = intent.getStringExtra(EXTRA_DEST_NAME) ?: "",
            kind = intent.getStringExtra(EXTRA_KIND) ?: "",
            forumId = intent.getStringExtra(EXTRA_FORUM_ID) ?: "",
            destLat = destLat,
            destLng = destLng,
            mode = mode,
            avgSpeedMps = TripEngine.avgSpeed(mode, distanceM, durationS),
        )
        val path = RoutePath(
            intent.getDoubleArrayExtra(EXTRA_LATS) ?: DoubleArray(0),
            intent.getDoubleArrayExtra(EXTRA_LNGS) ?: DoubleArray(0),
        )
        return spec to path
    }

    private fun tryStartForeground(notification: android.app.Notification): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(
                    EvacNotifier.ID_TRIP,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION,
                )
            } else {
                startForeground(EvacNotifier.ID_TRIP, notification)
            }
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun isGpsEnabled(): Boolean = try {
        locationManager?.isProviderEnabled(LocationManager.GPS_PROVIDER) == true
    } catch (e: Exception) {
        false
    }

    private fun startUpdates(): Boolean {
        val lm = locationManager ?: return false
        val providers = lm.allProviders
        val registered = ArrayList<String>()
        for (p in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)) {
            if (p !in providers) continue
            try {
                lm.requestLocationUpdates(p, MIN_TIME_MS, MIN_DISTANCE_M, this, Looper.getMainLooper())
                registered.add(p)
            } catch (e: SecurityException) {
            } catch (e: IllegalArgumentException) {
            }
        }
        for (p in registered) {
            try {
                lm.getLastKnownLocation(p)?.let { onLocationChanged(it) }
            } catch (e: SecurityException) {
            }
        }
        return registered.isNotEmpty()
    }

    private fun stopUpdates() {
        try {
            locationManager?.removeUpdates(this)
        } catch (e: SecurityException) {
        }
    }

    override fun onLocationChanged(location: Location) {
        val currentSpec = spec ?: return
        val currentEngine = engine ?: return
        if (finished) return
        val ageMs = (SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos) / 1_000_000L
        if (ageMs > MAX_FIX_AGE_MS) return
        val now = System.currentTimeMillis()
        if (location.provider == LocationManager.GPS_PROVIDER) {
            lastGpsFixAt = now
        } else if (now - lastGpsFixAt < GPS_PREFERENCE_MS) {
            return
        }
        val fix = Fix(
            lat = location.latitude,
            lng = location.longitude,
            accuracyM = if (location.hasAccuracy()) location.accuracy.toDouble() else 25.0,
            speedMps = if (location.hasSpeed()) location.speed.toDouble() else null,
            timeMs = now,
        )
        val snap = currentEngine.onFix(fix) ?: return
        gpsOn = isGpsEnabled() || gpsOn
        EvacBridge.emitState(currentSpec, snap, gpsOn, running = true)
        if (snap.stage == Stage.ARRIVED) {
            arrive(currentSpec)
            return
        }
        if (snap.offRoute) EvacBridge.emitOffRoute(currentSpec, snap)
        publish(currentSpec, snap)
    }

    private fun publish(currentSpec: TripSpec, snap: Snapshot?) {
        val now = SystemClock.elapsedRealtime()
        val remaining = snap?.remainingM ?: -1.0
        val stageChanged = snap?.stage != lastNotifyStage
        val moved = abs(remaining - lastNotifyRemaining) >= NOTIFY_MIN_DELTA_M
        val due = now - lastNotifyAt >= NOTIFY_MIN_INTERVAL_MS
        val gpsChanged = gpsOn != lastNotifyGpsOn
        if (lastNotifyAt != 0L && !stageChanged && !gpsChanged && !(moved && due)) return
        lastNotifyAt = now
        lastNotifyRemaining = remaining
        lastNotifyStage = snap?.stage
        lastNotifyGpsOn = gpsOn
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(EvacNotifier.ID_TRIP, EvacNotifier.trip(this, currentSpec, snap, gpsOn))
    }

    private fun arrive(currentSpec: TripSpec) {
        if (finished) return
        finished = true
        stopUpdates()
        handler.removeCallbacks(timeoutTask)
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        removeForeground()
        nm.cancel(EvacNotifier.ID_TRIP)
        nm.notify(EvacNotifier.ID_ARRIVE, EvacNotifier.arrival(this, currentSpec))
        EvacBridge.emitArrived(currentSpec)
        EvacBridge.emitState(currentSpec, engine?.lastSnapshot, gpsOn, running = false)
        release()
    }

    private fun finish(reason: String) {
        val currentSpec = spec
        if (!finished) {
            finished = true
            stopUpdates()
            handler.removeCallbacks(timeoutTask)
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            removeForeground()
            nm.cancel(EvacNotifier.ID_TRIP)
            if (currentSpec != null) {
                EvacBridge.emitStopped(currentSpec, reason)
                EvacBridge.emitState(currentSpec, engine?.lastSnapshot, gpsOn, running = false)
            }
        }
        release()
    }

    private fun release() {
        if (instance === this) instance = null
        engine = null
        spec = null
        stopSelf()
    }

    @Suppress("DEPRECATION")
    private fun removeForeground() {
        if (Build.VERSION.SDK_INT >= 24) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            stopForeground(true)
        }
    }

    fun applyRoute(lats: DoubleArray, lngs: DoubleArray, distanceM: Double, durationS: Double) {
        val currentEngine = engine ?: return
        val currentSpec = spec ?: return
        if (finished) return
        val path = RoutePath(lats, lngs)
        if (!path.usable) return
        currentSpec.avgSpeedMps = TripEngine.avgSpeed(currentSpec.mode, distanceM, durationS)
        currentEngine.replaceRoute(path)
    }

    fun stopByUser() = finish("user")

    override fun onProviderEnabled(provider: String) {
        if (provider == LocationManager.GPS_PROVIDER) {
            gpsOn = true
            spec?.let { publish(it, engine?.lastSnapshot) }
            spec?.let { EvacBridge.emitState(it, engine?.lastSnapshot, gpsOn, running = true) }
        }
    }

    override fun onProviderDisabled(provider: String) {
        if (provider == LocationManager.GPS_PROVIDER) {
            gpsOn = false
            spec?.let { publish(it, engine?.lastSnapshot) }
            spec?.let { EvacBridge.emitState(it, engine?.lastSnapshot, gpsOn, running = true) }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {
    }

    override fun onDestroy() {
        stopUpdates()
        handler.removeCallbacks(timeoutTask)
        if (!finished) {
            finished = true
            spec?.let { EvacBridge.emitState(it, engine?.lastSnapshot, gpsOn, running = false) }
        }
        if (instance === this) instance = null
        super.onDestroy()
    }

    companion object {
        const val ACTION_START = "id.teliseng.evac.START"
        const val ACTION_STOP = "id.teliseng.evac.STOP"
        const val EXTRA_TRIP_ID = "trip_id"
        const val EXTRA_DEST_ID = EvacNotifier.EXTRA_DEST_ID
        const val EXTRA_DEST_NAME = EvacNotifier.EXTRA_DEST_NAME
        const val EXTRA_KIND = EvacNotifier.EXTRA_KIND
        const val EXTRA_FORUM_ID = EvacNotifier.EXTRA_FORUM_ID
        const val EXTRA_DEST_LAT = "service_dest_lat"
        const val EXTRA_DEST_LNG = "service_dest_lng"
        const val EXTRA_MODE = "mode"
        const val EXTRA_DISTANCE_M = "distance_m"
        const val EXTRA_DURATION_S = "duration_s"
        const val EXTRA_LATS = "lats"
        const val EXTRA_LNGS = "lngs"
        const val MIN_TIME_MS = 2000L
        const val MIN_DISTANCE_M = 8f
        const val MAX_FIX_AGE_MS = 30_000L
        const val SEED_MAX_AGE_MS = 1_800_000L
        const val GPS_PREFERENCE_MS = 15_000L
        const val NOTIFY_MIN_INTERVAL_MS = 4_000L
        const val NOTIFY_MIN_DELTA_M = 10.0
        const val MAX_TRIP_MS = 3L * 60L * 60L * 1000L

        @Volatile
        var instance: EvacTrackingService? = null
            private set

        val running: Boolean get() = instance != null
    }
}
