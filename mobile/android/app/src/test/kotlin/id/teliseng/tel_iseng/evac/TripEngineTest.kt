package id.teliseng.tel_iseng.evac

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TripEngineTest {
    private val startLat = -7.600
    private val endLat = -7.620
    private val lng = 110.400

    private fun route(): RoutePath {
        val lats = DoubleArray(11) { startLat + (endLat - startLat) * it / 10.0 }
        val lngs = DoubleArray(11) { lng }
        return RoutePath(lats, lngs)
    }

    private fun spec(speed: Double = 1.25, kind: String = "posko") = TripSpec(
        tripId = "t",
        destId = "p1",
        destName = "Posko Uji",
        kind = kind,
        forumId = "f",
        destLat = endLat,
        destLng = lng,
        mode = "pedestrian",
        avgSpeedMps = speed,
    )

    private fun fix(lat: Double, lngValue: Double = lng, acc: Double = 10.0, t: Long = 0, speed: Double? = null) =
        Fix(lat, lngValue, acc, speed, t)

    private fun latAt(fraction: Double) = startLat + (endLat - startLat) * fraction

    @Test
    fun routeLengthMatchesHaversine() {
        val r = route()
        val expected = Geo.distance(startLat, lng, endLat, lng)
        assertEquals(expected, r.length, 1.0)
        assertTrue(r.usable)
    }

    @Test
    fun progressGrowsAlongTheRoute() {
        val engine = TripEngine(spec(), route())
        val a = engine.onFix(fix(latAt(0.0)))!!
        val b = engine.onFix(fix(latAt(0.55), t = 60_000))!!
        val c = engine.onFix(fix(latAt(0.95), t = 120_000))!!
        assertEquals(0.0, a.progress, 0.01)
        assertEquals(Stage.START, a.stage)
        assertEquals(0.55, b.progress, 0.02)
        assertEquals(Stage.HALF, b.stage)
        assertTrue(c.progress > b.progress)
        assertEquals(Stage.NEAR, c.stage)
        assertTrue(c.remainingM < b.remainingM)
    }

    @Test
    fun progressNeverGoesBackwardsOnJitter() {
        val engine = TripEngine(spec(), route())
        engine.onFix(fix(latAt(0.0)))
        val forward = engine.onFix(fix(latAt(0.6), t = 1000))!!
        val jitter = engine.onFix(fix(latAt(0.58), t = 2000))!!
        assertTrue(jitter.progress >= forward.progress - 1e-9)
        assertTrue(jitter.remainingM <= forward.remainingM + 1e-6)
    }

    @Test
    fun arrivalNeedsRadiusAndAccuracy() {
        val engine = TripEngine(spec(), route())
        val poorAccuracy = engine.onFix(fix(endLat, acc = 90.0))!!
        assertTrue(poorAccuracy.stage != Stage.ARRIVED)
        val arrived = engine.onFix(fix(endLat, acc = 10.0, t = 2000))!!
        assertEquals(Stage.ARRIVED, arrived.stage)
        assertEquals(0.0, arrived.remainingM, 0.0)
        assertEquals(1.0, arrived.progress, 0.0)
    }

    @Test
    fun finishingTheRouteCountsAsArrivalWhenTheDestinationIsOffRoad() {
        val offRoadSpec = TripSpec(
            "t", "p1", "Posko Uji", "posko", "f", endLat - 0.0004, lng, "pedestrian", 1.25,
        )
        val engine = TripEngine(offRoadSpec, route())
        val atEnd = engine.onFix(fix(endLat))!!
        assertEquals(Stage.ARRIVED, atEnd.stage)
        val far = TripEngine(offRoadSpec, route())
        val mid = far.onFix(fix(latAt(0.5)))!!
        assertTrue(mid.stage != Stage.ARRIVED)
    }

    @Test
    fun inaccurateFixesAreRejected() {
        val engine = TripEngine(spec(), route())
        assertNull(engine.onFix(fix(latAt(0.5), acc = 400.0)))
        assertNull(engine.onFix(Fix(Double.NaN, lng, 5.0, null, 0)))
    }

    @Test
    fun offRouteNeedsThreeFixesAndRespectsCooldown() {
        val engine = TripEngine(spec(), route())
        val sideLng = lng + 0.0015
        assertFalse(engine.onFix(fix(latAt(0.3), sideLng, t = 0))!!.offRoute)
        assertFalse(engine.onFix(fix(latAt(0.3), sideLng, t = 3000))!!.offRoute)
        val third = engine.onFix(fix(latAt(0.3), sideLng, t = 6000))!!
        assertTrue(third.offRoute)
        assertTrue(third.lateralM > 80.0)
        assertFalse(engine.onFix(fix(latAt(0.3), sideLng, t = 9000))!!.offRoute)
        assertFalse(engine.onFix(fix(latAt(0.3), sideLng, t = 40_000))!!.offRoute)
        assertTrue(engine.onFix(fix(latAt(0.3), sideLng, t = 60_000))!!.offRoute)
    }

    @Test
    fun returningToTheRouteResetsTheOffRouteCounter() {
        val engine = TripEngine(spec(), route())
        val sideLng = lng + 0.0015
        engine.onFix(fix(latAt(0.3), sideLng, t = 0))
        engine.onFix(fix(latAt(0.3), sideLng, t = 3000))
        engine.onFix(fix(latAt(0.3), lng, t = 6000))
        assertFalse(engine.onFix(fix(latAt(0.3), sideLng, t = 9000))!!.offRoute)
    }

    @Test
    fun replacingTheRouteKeepsProgressContinuous() {
        val engine = TripEngine(spec(), route())
        engine.onFix(fix(latAt(0.0)))
        val before = engine.onFix(fix(latAt(0.5), t = 60_000))!!
        val here = latAt(0.5)
        engine.replaceRoute(
            RoutePath(doubleArrayOf(here, endLat), doubleArrayOf(lng, lng)),
        )
        val after = engine.onFix(fix(here, t = 61_000))!!
        assertEquals(before.progress, after.progress, 0.03)
        assertEquals(before.remainingM, after.remainingM, 30.0)
        val later = engine.onFix(fix(latAt(0.8), t = 120_000))!!
        assertTrue(later.progress > after.progress)
    }

    @Test
    fun withoutARouteTheStraightLineIsUsed() {
        val engine = TripEngine(spec(), RoutePath(DoubleArray(0), DoubleArray(0)))
        val a = engine.onFix(fix(startLat))!!
        val b = engine.onFix(fix(latAt(0.5), t = 60_000))!!
        assertEquals(Geo.distance(startLat, lng, endLat, lng), a.remainingM, 2.0)
        assertEquals(0.5, b.progress, 0.03)
        assertFalse(b.offRoute)
    }

    @Test
    fun etaUsesRouteSpeedAndBlendsMeasuredSpeed() {
        val slow = TripEngine(spec(speed = 1.25), route())
        val s = slow.onFix(fix(latAt(0.0)))!!
        assertEquals(s.remainingM / 1.25, s.etaS, 1.0)

        val fast = TripEngine(spec(speed = 1.25), route())
        fast.onFix(fix(latAt(0.0), speed = 5.0))
        val f = fast.onFix(fix(latAt(0.1), t = 10_000, speed = 5.0))!!
        assertTrue(f.etaS < f.remainingM / 1.25)
    }

    @Test
    fun zeroReportedSpeedFallsBackToMeasuredMovement() {
        val engine = TripEngine(spec(speed = 1.25), route())
        engine.onFix(fix(latAt(0.0), speed = 0.0))
        val f = engine.onFix(fix(latAt(0.1), t = 60_000, speed = 0.0))!!
        assertTrue(f.etaS < f.remainingM / 1.25)
    }

    @Test
    fun backtrackingIsDiscouragedWhenTheRouteLoopsBack() {
        val lats = doubleArrayOf(-7.600, -7.610, -7.600)
        val lngs = doubleArrayOf(110.4000, 110.4000, 110.40001)
        val loop = RoutePath(lats, lngs)
        val first = loop.project(-7.605, 110.4000, 0.0)!!
        assertEquals(loop.length / 4.0, first.along, 20.0)
        val second = loop.project(-7.605, 110.4000, loop.length * 0.75)!!
        assertTrue(second.along > loop.length * 0.7)
    }

    @Test
    fun moderateAccuracyArrivalNeedsTwoConsecutiveFixes() {
        val engine = TripEngine(spec(), route())
        val first = engine.onFix(fix(endLat, acc = 45.0))!!
        assertTrue(first.stage != Stage.ARRIVED)
        val second = engine.onFix(fix(endLat, acc = 45.0, t = 3000))!!
        assertEquals(Stage.ARRIVED, second.stage)
    }

    @Test
    fun aMissedFixResetsTheArrivalConfirmation() {
        val engine = TripEngine(spec(), route())
        engine.onFix(fix(endLat, acc = 45.0))
        engine.onFix(fix(latAt(0.5), acc = 10.0, t = 3000))
        val again = engine.onFix(fix(endLat, acc = 45.0, t = 6000))!!
        assertTrue(again.stage != Stage.ARRIVED)
    }

    @Test
    fun fixesFarFromTheRouteDoNotAdvanceProgress() {
        val u = RoutePath(
            doubleArrayOf(-7.600, -7.620, -7.620, -7.600),
            doubleArrayOf(110.400, 110.400, 110.403, 110.403),
        )
        val engine = TripEngine(spec(), u)
        engine.onFix(fix(-7.600, 110.400))
        val side = engine.onFix(fix(-7.610, 110.4015, t = 3000))!!
        assertTrue(side.lateralM > 80.0)
        assertEquals(0.0, engine.coveredMeters, 1.0)
    }

    @Test
    fun offRouteIgnoresFixesLessAccurateThanTheOffRouteLimit() {
        val engine = TripEngine(spec(), route())
        val sideLng = lng + 0.0015
        for (i in 0 until 5) {
            assertFalse(engine.onFix(fix(latAt(0.3), sideLng, acc = 70.0, t = i * 3000L))!!.offRoute)
        }
    }

    @Test
    fun speedDefaultsApplyWhenRouteMetaIsMissing() {
        assertEquals(1.25, TripEngine.avgSpeed("pedestrian", 0.0, 0.0), 0.0)
        assertEquals(7.0, TripEngine.avgSpeed("motorcycle", -1.0, 10.0), 0.0)
        assertEquals(8.0, TripEngine.avgSpeed("auto", 1000.0, 0.0), 0.0)
        assertEquals(2.0, TripEngine.avgSpeed("auto", 1000.0, 500.0), 0.0)
    }

    @Test
    fun routeEndArrivalStillNeedsArrivalAccuracy() {
        val offRoadSpec = TripSpec(
            "t", "p1", "Posko Uji", "posko", "f", endLat - 0.0004, lng, "pedestrian", 1.25,
        )
        val engine = TripEngine(offRoadSpec, route())
        val blurry = engine.onFix(fix(endLat, acc = 80.0))!!
        assertTrue(blurry.stage != Stage.ARRIVED)
    }

    @Test
    fun unusableRoutesFallBackToTheStraightLine() {
        val single = RoutePath(doubleArrayOf(startLat), doubleArrayOf(lng))
        val tiny = RoutePath(doubleArrayOf(startLat, startLat), doubleArrayOf(lng, lng))
        val nan = RoutePath(doubleArrayOf(Double.NaN, startLat), doubleArrayOf(lng, lng))
        for (path in listOf(single, tiny, nan)) {
            assertFalse(path.usable)
            val engine = TripEngine(spec(), path)
            val snap = engine.onFix(fix(latAt(0.5)))!!
            assertEquals(Geo.distance(latAt(0.5), lng, endLat, lng), snap.remainingM, 2.0)
            assertFalse(snap.offRoute)
        }
    }

    @Test
    fun replacingTheRouteWhileOffRouteStaysContinuous() {
        val engine = TripEngine(spec(), route())
        engine.onFix(fix(latAt(0.0)))
        engine.onFix(fix(latAt(0.4), t = 60_000))
        val sideLng = lng + 0.0015
        val off = engine.onFix(fix(latAt(0.4), sideLng, t = 63_000))!!
        assertTrue(off.lateralM > 80.0)
        engine.replaceRoute(
            RoutePath(doubleArrayOf(latAt(0.4), endLat), doubleArrayOf(sideLng, lng)),
        )
        val after = engine.onFix(fix(latAt(0.4), sideLng, t = 66_000))!!
        assertEquals(off.progress, after.progress, 0.1)
        assertTrue(after.lateralM < 80.0)
        assertFalse(after.offRoute)
    }

    @Test
    fun leavingTheRouteNeverShrinksRemainingDistance() {
        val engine = TripEngine(spec(), route())
        engine.onFix(fix(latAt(0.0)))
        val on = engine.onFix(fix(latAt(0.3), t = 30_000))!!
        val off = engine.onFix(fix(latAt(0.3), lng + 0.0015, t = 33_000))!!
        assertTrue(off.remainingM >= on.remainingM - 1.0)
    }

    @Test
    fun aHugeJumpAwayFromTheRouteDoesNotArriveOrAdvance() {
        val engine = TripEngine(spec(), route())
        engine.onFix(fix(latAt(0.1)))
        val covered = engine.coveredMeters
        val jump = engine.onFix(fix(latAt(0.1), lng + 0.05, acc = 20.0, t = 3000))!!
        assertTrue(jump.stage != Stage.ARRIVED)
        assertEquals(covered, engine.coveredMeters, 1.0)
        assertTrue(jump.lateralM > 1000.0)
    }

    @Test
    fun stoppedUsersLoseTheirMeasuredSpeedBoost() {
        val engine = TripEngine(spec(speed = 1.25), route())
        var t = 0L
        engine.onFix(fix(latAt(0.0), t = t, speed = 8.0))
        var snap = engine.onFix(fix(latAt(0.01), t = 5_000, speed = 8.0))!!
        val moving = snap.remainingM / snap.etaS
        assertTrue(moving > 3.0)
        t = 10_000
        repeat(12) {
            snap = engine.onFix(fix(latAt(0.01), t = t, speed = 0.0))!!
            t += 5_000
        }
        val stopped = snap.remainingM / snap.etaS
        assertEquals(1.25, stopped, 0.15)
    }

    @Test
    fun slowWalkersGetTheirOwnPaceInTheEta() {
        val engine = TripEngine(spec(speed = 1.25), route())
        engine.onFix(fix(latAt(0.0), t = 0, speed = 0.5))
        val snap = engine.onFix(fix(latAt(0.001), t = 5_000, speed = 0.5))!!
        assertTrue(snap.remainingM / snap.etaS < 1.1)
    }

    @Test
    fun distanceFormattingRoundsForTheNotification() {
        assertEquals("0 m", EvacNotifier.formatDistance(-3.0))
        assertEquals("60 m", EvacNotifier.formatDistance(62.0))
        assertEquals("240 m", EvacNotifier.formatDistance(237.0))
        assertEquals("1.2 km", EvacNotifier.formatDistance(1240.0))
    }
}
