package id.teliseng.tel_iseng.evac

import kotlin.math.max
import kotlin.math.min

enum class Stage(val wire: String) {
    START("start"),
    EN_ROUTE("en_route"),
    HALF("half"),
    NEAR("near"),
    ARRIVED("arrived"),
}

class TripSpec(
    val tripId: String,
    val destId: String,
    val destName: String,
    val kind: String,
    val forumId: String,
    val destLat: Double,
    val destLng: Double,
    val mode: String,
    var avgSpeedMps: Double,
)

class Fix(
    val lat: Double,
    val lng: Double,
    val accuracyM: Double,
    val speedMps: Double?,
    val timeMs: Long,
)

class Snapshot(
    val remainingM: Double,
    val totalM: Double,
    val progress: Double,
    val etaS: Double,
    val stage: Stage,
    val lateralM: Double,
    val offRoute: Boolean,
    val lat: Double,
    val lng: Double,
    val accuracyM: Double,
    val detectedMode: String = "Jalan kaki",
    val nextTurnDir: String? = null,
    val nextTurnDistM: Double? = null,
)

class TripConfig(
    val arriveRadiusM: Double = 40.0,
    val nearM: Double = 200.0,
    val offRouteM: Double = 80.0,
    val offRouteFixes: Int = 3,
    val offRouteCooldownMs: Long = 45_000,
    val maxAccuracyM: Double = 100.0,
    val offRouteAccuracyM: Double = 50.0,
    val arriveAccuracyM: Double = 60.0,
    val arriveStrictAccuracyM: Double = 30.0,
    val arriveConfirmFixes: Int = 2,
    val routeEndConsumedM: Double = 20.0,
    val routeEndArriveM: Double = 150.0,
    val startProgress: Double = 0.03,
)

class TripEngine(
    private val spec: TripSpec,
    path: RoutePath,
    private val config: TripConfig = TripConfig(),
) {
    private var path: RoutePath = path
    private var coveredBase = 0.0
    private var lastAlong = 0.0
    private var offCount = 0
    private var lastOffRouteAt = Long.MIN_VALUE / 2
    private var speedEma = 0.0
    private var prev: Fix? = null
    private var initialStraight = -1.0
    private var bestRemaining = Double.MAX_VALUE
    private var arriveCount = 0

    var lastSnapshot: Snapshot? = null
        private set

    val coveredMeters: Double get() = coveredBase + lastAlong

    fun replaceRoute(newPath: RoutePath) {
        coveredBase = lastSnapshot?.let { it.totalM - it.remainingM }?.coerceAtLeast(0.0) ?: coveredBase
        path = newPath
        lastAlong = 0.0
        offCount = 0
        arriveCount = 0
        bestRemaining = Double.MAX_VALUE
    }

    fun seedFromRoute(distanceM: Double, durationS: Double): Snapshot? {
        if (lastSnapshot != null) return lastSnapshot
        val routeLen = if (path.usable) path.length else 0.0
        val rem = max(distanceM, routeLen)
        if (rem <= 1.0) return null
        val turn = if (path.usable) path.nextTurn(0.0) else null
        val eta = if (durationS > 0.0) durationS else rem / effectiveSpeed()
        val snap = Snapshot(
            remainingM = rem,
            totalM = rem,
            progress = 0.0,
            etaS = eta,
            stage = Stage.START,
            lateralM = 0.0,
            offRoute = false,
            lat = spec.destLat,
            lng = spec.destLng,
            accuracyM = 50.0,
            detectedMode = detectMotionMode(),
            nextTurnDir = turn?.direction,
            nextTurnDistM = turn?.distanceM,
        )
        lastSnapshot = snap
        return snap
    }

    fun onFix(fix: Fix): Snapshot? {
        if (!fix.lat.isFinite() || !fix.lng.isFinite()) return null
        if (fix.accuracyM > config.maxAccuracyM) return null

        val straight = Geo.distance(fix.lat, fix.lng, spec.destLat, spec.destLng)
        if (initialStraight < 0) initialStraight = straight
        updateSpeed(fix)

        var lateral = 0.0
        val remaining: Double
        val total: Double
        if (path.usable) {
            val p = path.project(fix.lat, fix.lng, lastAlong)
            if (p != null) {
                if (p.lateral <= config.offRouteM) lastAlong = max(lastAlong, p.along)
                lateral = p.lateral
            }
            val routeRemaining = path.length - lastAlong
            val adjusted = if (lateral > config.offRouteM) routeRemaining + lateral else routeRemaining
            var floor = max(adjusted, straight)
            if (lateral <= config.offRouteM) {
                floor = min(floor, bestRemaining)
                bestRemaining = floor
            }
            remaining = floor
            total = max(coveredBase + path.length, remaining)
        } else {
            remaining = straight
            total = max(coveredBase + initialStraight, remaining)
        }

        val progress = if (total > 0) ((total - remaining) / total).coerceIn(0.0, 1.0) else 1.0
        val atRouteEnd = path.usable &&
            path.length - lastAlong <= config.routeEndConsumedM &&
            straight <= config.routeEndArriveM
        val arriveCandidate = (straight <= config.arriveRadiusM || atRouteEnd) &&
            fix.accuracyM <= config.arriveAccuracyM
        arriveCount = if (arriveCandidate) arriveCount + 1 else 0
        val arrived = arriveCandidate &&
            (fix.accuracyM <= config.arriveStrictAccuracyM || arriveCount >= config.arriveConfirmFixes)
        val stage = when {
            arrived -> Stage.ARRIVED
            remaining <= config.nearM -> Stage.NEAR
            progress >= 0.5 -> Stage.HALF
            progress >= config.startProgress -> Stage.EN_ROUTE
            else -> Stage.START
        }

        var offRoute = false
        if (path.usable && !arrived) {
            if (lateral > config.offRouteM && fix.accuracyM <= config.offRouteAccuracyM) {
                offCount++
            } else if (lateral <= config.offRouteM) {
                offCount = 0
            }
            if (offCount >= config.offRouteFixes &&
                fix.timeMs - lastOffRouteAt >= config.offRouteCooldownMs
            ) {
                offRoute = true
                lastOffRouteAt = fix.timeMs
            }
        }

        val turn = if (path.usable && !arrived) path.nextTurn(lastAlong) else null
        val snapshot = Snapshot(
            remainingM = if (arrived) 0.0 else remaining,
            totalM = total,
            progress = if (arrived) 1.0 else progress,
            etaS = if (arrived) 0.0 else remaining / effectiveSpeed(),
            stage = stage,
            lateralM = lateral,
            offRoute = offRoute,
            lat = fix.lat,
            lng = fix.lng,
            accuracyM = fix.accuracyM,
            detectedMode = detectMotionMode(),
            nextTurnDir = turn?.direction,
            nextTurnDistM = turn?.distanceM,
        )
        lastSnapshot = snapshot
        prev = fix
        return snapshot
    }

    private fun updateSpeed(fix: Fix) {
        val measured = fix.speedMps?.takeIf { it > 0.0 } ?: prev?.let {
            val dt = (fix.timeMs - it.timeMs) / 1000.0
            if (dt > 0.5) Geo.distance(it.lat, it.lng, fix.lat, fix.lng) / dt else null
        }
        if (measured == null || !measured.isFinite() || measured >= 60.0) return
        speedEma = when {
            measured >= 0.3 -> if (speedEma <= 0.0) measured else 0.3 * measured + 0.7 * speedEma
            speedEma < 0.3 -> 0.0
            else -> 0.7 * speedEma
        }
    }

    private fun detectMotionMode(): String {
        if (speedEma >= 0.4) {
            return when {
                speedEma < 2.3 -> "Jalan kaki"
                speedEma < 6.2 -> "Sepeda"
                speedEma < 16.0 -> "Motor"
                else -> "Mobil"
            }
        }
        return when (spec.mode) {
            "pedestrian" -> "Jalan kaki"
            "bicycle" -> "Sepeda"
            "motorcycle" -> "Motor"
            "car" -> "Mobil"
            else -> "Otomatis"
        }
    }

    private fun effectiveSpeed(): Double {
        val avg = spec.avgSpeedMps
        val blended = if (speedEma >= 0.4) 0.75 * speedEma + 0.25 * avg else avg
        return blended.coerceIn(0.5, 40.0)
    }

    companion object {
        fun defaultSpeed(mode: String): Double = when (mode) {
            "pedestrian" -> 1.25
            "motorcycle" -> 7.0
            else -> 8.0
        }

        fun avgSpeed(mode: String, distanceM: Double, durationS: Double): Double {
            val derived = if (distanceM > 0 && durationS > 0) distanceM / durationS else Double.NaN
            return if (derived.isFinite() && derived in 0.3..45.0) derived else defaultSpeed(mode)
        }
    }
}
