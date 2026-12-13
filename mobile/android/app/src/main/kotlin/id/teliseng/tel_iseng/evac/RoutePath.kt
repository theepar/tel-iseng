package id.teliseng.tel_iseng.evac

import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

object Geo {
    private const val EARTH_M = 6371008.8
    const val METERS_PER_DEGREE = 111320.0

    fun distance(aLat: Double, aLng: Double, bLat: Double, bLng: Double): Double {
        val p1 = Math.toRadians(aLat)
        val p2 = Math.toRadians(bLat)
        val dp = p2 - p1
        val dl = Math.toRadians(bLng - aLng)
        val h = sin(dp / 2).pow(2) + cos(p1) * cos(p2) * sin(dl / 2).pow(2)
        return 2 * EARTH_M * asin(min(1.0, sqrt(h)))
    }
}

class Projection(val along: Double, val lateral: Double)

class TurnInfo(val direction: String, val distanceM: Double)

class RoutePath(lats: DoubleArray, lngs: DoubleArray) {
    private val lats: DoubleArray
    private val lngs: DoubleArray
    val size: Int
    val cumulative: DoubleArray

    init {
        val points = ArrayList<Int>()
        val n = min(lats.size, lngs.size)
        for (i in 0 until n) {
            if (lats[i].isFinite() && lngs[i].isFinite()) points.add(i)
        }
        this.lats = DoubleArray(points.size) { lats[points[it]] }
        this.lngs = DoubleArray(points.size) { lngs[points[it]] }
        size = points.size
        cumulative = DoubleArray(size)
        for (i in 1 until size) {
            cumulative[i] = cumulative[i - 1] +
                Geo.distance(this.lats[i - 1], this.lngs[i - 1], this.lats[i], this.lngs[i])
        }
    }

    val length: Double get() = if (size > 0) cumulative[size - 1] else 0.0

    val usable: Boolean get() = size >= 2 && length > 1.0

    fun project(lat: Double, lng: Double, minAlong: Double): Projection? {
        if (!usable) return null
        val mLat = Geo.METERS_PER_DEGREE
        val mLng = Geo.METERS_PER_DEGREE * cos(Math.toRadians(lat))
        var best: Projection? = null
        var bestScore = Double.MAX_VALUE
        for (i in 0 until size - 1) {
            val ax = (lngs[i] - lng) * mLng
            val ay = (lats[i] - lat) * mLat
            val bx = (lngs[i + 1] - lng) * mLng
            val by = (lats[i + 1] - lat) * mLat
            val dx = bx - ax
            val dy = by - ay
            val len2 = dx * dx + dy * dy
            val t = if (len2 <= 0.0) 0.0 else (-(ax * dx + ay * dy) / len2).coerceIn(0.0, 1.0)
            val lateral = hypot(ax + t * dx, ay + t * dy)
            val segment = cumulative[i + 1] - cumulative[i]
            val along = cumulative[i] + t * segment
            val penalty = if (along < minAlong - BACKTRACK_TOLERANCE_M) BACKTRACK_PENALTY_M else 0.0
            val score = lateral + penalty
            if (score < bestScore) {
                bestScore = score
                best = Projection(along, lateral)
            }
        }
        return best
    }

    fun nextTurn(along: Double): TurnInfo? {
        if (size < 3) return null
        val mLat = Geo.METERS_PER_DEGREE
        val mLng = Geo.METERS_PER_DEGREE * cos(Math.toRadians(lats[0]))
        for (i in 1 until size - 1) {
            val vertexDist = cumulative[i]
            if (vertexDist <= along + 5.0) continue
            val v1x = (lngs[i] - lngs[i - 1]) * mLng
            val v1y = (lats[i] - lats[i - 1]) * mLat
            val v2x = (lngs[i + 1] - lngs[i]) * mLng
            val v2y = (lats[i + 1] - lats[i]) * mLat
            if (hypot(v1x, v1y) < 3.0 || hypot(v2x, v2y) < 3.0) continue
            val a1 = atan2(v1y, v1x)
            val a2 = atan2(v2y, v2x)
            var delta = Math.toDegrees(a2 - a1)
            while (delta > 180.0) delta -= 360.0
            while (delta < -180.0) delta += 360.0
            val absDelta = kotlin.math.abs(delta)
            if (absDelta < 25.0) continue
            val dir = when {
                delta >= 55.0 -> "Belok kiri"
                delta >= 25.0 -> "Serong kiri"
                delta <= -55.0 -> "Belok kanan"
                else -> "Serong kanan"
            }
            return TurnInfo(dir, (vertexDist - along).coerceAtLeast(0.0))
        }
        return null
    }

    companion object {
        const val BACKTRACK_TOLERANCE_M = 40.0
        const val BACKTRACK_PENALTY_M = 250.0

        fun fromLists(lats: List<Number>, lngs: List<Number>): RoutePath =
            RoutePath(
                DoubleArray(lats.size) { lats[it].toDouble() },
                DoubleArray(lngs.size) { lngs[it].toDouble() },
            )

        fun straight(fromLat: Double, fromLng: Double, toLat: Double, toLng: Double): RoutePath =
            RoutePath(doubleArrayOf(fromLat, toLat), doubleArrayOf(fromLng, toLng))
    }
}
