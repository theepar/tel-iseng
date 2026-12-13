package id.teliseng.tel_iseng.evac

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import androidx.annotation.RequiresApi
import androidx.core.app.NotificationCompat
import id.teliseng.tel_iseng.MainActivity
import id.teliseng.tel_iseng.R
import java.util.Locale
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.roundToInt

object EvacNotifier {
    const val CHANNEL_TRIP = "siaga_evac_trip"
    const val CHANNEL_ARRIVE = "siaga_evac_arrive"
    const val ID_TRIP = 7101
    const val ID_ARRIVE = 7102
    const val ACTION_OPEN = "id.teliseng.evac.OPEN"
    const val EXTRA_EVAC_ACTION = "evac_action"
    const val EXTRA_FORUM_ID = "forum_id"
    const val EXTRA_DEST_NAME = "dest_name"
    const val EXTRA_DEST_ID = "dest_id"
    const val EXTRA_KIND = "kind"
    const val EXTRA_LAT = "dest_lat"
    const val EXTRA_LNG = "dest_lng"
    const val OPEN_TRIP = "open_trip"
    const val OPEN_FORUM = "open_forum"
    const val OPEN_CREATE_POSKO = "create_posko"
    const val PROGRESS_MAX = 1000
    private const val BRAND_BLUE = 0xFF0084FF.toInt()

    fun ensureChannels(ctx: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = ctx.getSystemService(NotificationManager::class.java)
        val trip = NotificationChannel(
            CHANNEL_TRIP,
            ctx.getString(R.string.evac_channel_trip),
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = ctx.getString(R.string.evac_channel_trip_desc)
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        val arrive = NotificationChannel(
            CHANNEL_ARRIVE,
            ctx.getString(R.string.evac_channel_arrive),
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = ctx.getString(R.string.evac_channel_arrive_desc)
            enableVibration(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        nm.createNotificationChannel(trip)
        nm.createNotificationChannel(arrive)
    }

    fun formatDistance(meters: Double): String {
        val m = max(meters, 0.0)
        return when {
            m < 100 -> "${((m / 5).roundToInt() * 5)} m"
            m < 1000 -> "${((m / 10).roundToInt() * 10)} m"
            else -> String.format(Locale.US, "%.1f km", m / 1000.0)
        }
    }

    fun formatEta(ctx: Context, seconds: Double): String {
        if (seconds < 60) return ctx.getString(R.string.evac_less_than_min)
        val minutes = ceil(seconds / 60.0).toInt()
        if (minutes < 60) return ctx.getString(R.string.evac_min, minutes)
        return ctx.getString(R.string.evac_hour_min, minutes / 60, minutes % 60)
    }

    fun chipText(ctx: Context, snap: Snapshot?): String? {
        if (snap == null) return null
        if (snap.stage == Stage.ARRIVED) return ctx.getString(R.string.evac_chip_arrived)
        if (snap.etaS < 60) return ctx.getString(R.string.evac_min, 1)
        val minutes = ceil(snap.etaS / 60.0).toInt()
        if (minutes < 60) return ctx.getString(R.string.evac_min, minutes)
        return ctx.getString(R.string.evac_chip_hour_min, minutes / 60, minutes % 60)
    }

    fun stageLabel(ctx: Context, stage: Stage): String = ctx.getString(
        when (stage) {
            Stage.START -> R.string.evac_stage_start
            Stage.EN_ROUTE -> R.string.evac_stage_en_route
            Stage.HALF -> R.string.evac_stage_half
            Stage.NEAR -> R.string.evac_stage_near
            Stage.ARRIVED -> R.string.evac_stage_arrived
        },
    )

    private fun title(ctx: Context, spec: TripSpec): String =
        ctx.getString(R.string.evac_title, spec.destName.ifBlank { spec.kind })

    private fun body(ctx: Context, snap: Snapshot?, gpsOn: Boolean): String = when {
        snap == null && !gpsOn -> ctx.getString(R.string.evac_gps_off)
        snap == null -> ctx.getString(R.string.evac_searching)
        !gpsOn -> ctx.getString(R.string.evac_gps_off)
        snap.nextTurnDir != null && snap.nextTurnDistM != null ->
            "${formatDistance(snap.nextTurnDistM)} ${snap.nextTurnDir} · ${formatDistance(snap.remainingM)} (${formatEta(ctx, snap.etaS)}) · ${snap.detectedMode}"
        else ->
            "${formatDistance(snap.remainingM)} lagi · ${formatEta(ctx, snap.etaS)} · ${snap.detectedMode}"
    }

    private fun openIntent(ctx: Context, action: String, spec: TripSpec, code: Int): PendingIntent {
        val intent = Intent(ctx, MainActivity::class.java)
            .setAction(ACTION_OPEN)
            .putExtra(EXTRA_EVAC_ACTION, action)
            .putExtra(EXTRA_FORUM_ID, spec.forumId)
            .putExtra(EXTRA_DEST_NAME, spec.destName)
            .putExtra(EXTRA_DEST_ID, spec.destId)
            .putExtra(EXTRA_KIND, spec.kind)
            .putExtra(EXTRA_LAT, spec.destLat)
            .putExtra(EXTRA_LNG, spec.destLng)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        return PendingIntent.getActivity(
            ctx,
            code,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun stopIntent(ctx: Context): PendingIntent = PendingIntent.getService(
        ctx,
        1,
        Intent(ctx, EvacTrackingService::class.java).setAction(EvacTrackingService.ACTION_STOP),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    fun trip(ctx: Context, spec: TripSpec, snap: Snapshot?, gpsOn: Boolean): Notification {
        if (Build.VERSION.SDK_INT >= 36) {
            try {
                return tripProgressStyle(ctx, spec, snap, gpsOn)
            } catch (_: Throwable) {
            }
        }
        return tripCompat(ctx, spec, snap, gpsOn)
    }

    @RequiresApi(36)
    private fun tripProgressStyle(
        ctx: Context,
        spec: TripSpec,
        snap: Snapshot?,
        gpsOn: Boolean,
    ): Notification {
        val style = Notification.ProgressStyle()
            .setStyledByProgress(true)
            .setProgressSegments(
                listOf(Notification.ProgressStyle.Segment(PROGRESS_MAX).setColor(BRAND_BLUE)),
            )
            .setProgressPoints(
                listOf(Notification.ProgressStyle.Point(PROGRESS_MAX / 2).setColor(BRAND_BLUE)),
            )
            .setProgressStartIcon(Icon.createWithResource(ctx, R.drawable.ic_evac_start))
            .setProgressEndIcon(Icon.createWithResource(ctx, R.drawable.ic_evac_end))
            .setProgressTrackerIcon(Icon.createWithResource(ctx, R.drawable.ic_evac_tracker))
        if (snap == null) {
            style.setProgressIndeterminate(true)
        } else {
            style.setProgress((snap.progress * PROGRESS_MAX).roundToInt().coerceIn(0, PROGRESS_MAX))
        }
        val builder = Notification.Builder(ctx, CHANNEL_TRIP)
            .setSmallIcon(R.drawable.ic_stat_evac)
            .setContentTitle(title(ctx, spec))
            .setContentText(body(ctx, snap, gpsOn))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setColor(BRAND_BLUE)
            .setCategory(Notification.CATEGORY_NAVIGATION)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(openIntent(ctx, OPEN_TRIP, spec, 2))
            .setStyle(style)
            .addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(ctx, R.drawable.ic_stat_evac),
                    ctx.getString(R.string.evac_action_stop),
                    stopIntent(ctx),
                ).build(),
            )
        if (snap != null && snap.etaS >= 60 && snap.stage != Stage.ARRIVED) {
            builder
                .setShowWhen(true)
                .setWhen(System.currentTimeMillis() + (snap.etaS * 1000.0).toLong())
                .setUsesChronometer(true)
                .setChronometerCountDown(true)
        } else {
            builder.setShowWhen(false)
        }
        if (snap != null) builder.setSubText("${stageLabel(ctx, snap.stage)} · ${snap.detectedMode}")
        val chip = chipText(ctx, snap) ?: if (gpsOn) "GPS..." else "GPS!"
        builder.setShortCriticalText(chip)
        builder.setRequestPromotedOngoing(true)
        return builder.build()
    }

    private fun tripCompat(
        ctx: Context,
        spec: TripSpec,
        snap: Snapshot?,
        gpsOn: Boolean,
    ): Notification {
        val text = body(ctx, snap, gpsOn)
        val builder = NotificationCompat.Builder(ctx, CHANNEL_TRIP)
            .setSmallIcon(R.drawable.ic_stat_evac)
            .setContentTitle(title(ctx, spec))
            .setContentText(text)
            .setStyle(
                NotificationCompat.BigTextStyle()
                    .setBigContentTitle(title(ctx, spec))
                    .bigText(text),
            )
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setColor(BRAND_BLUE)
            .setCategory(NotificationCompat.CATEGORY_NAVIGATION)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(openIntent(ctx, OPEN_TRIP, spec, 2))
            .addAction(0, ctx.getString(R.string.evac_action_open), openIntent(ctx, OPEN_TRIP, spec, 2))
            .addAction(0, ctx.getString(R.string.evac_action_stop), stopIntent(ctx))
        if (snap != null && snap.etaS >= 60 && snap.stage != Stage.ARRIVED) {
            builder
                .setShowWhen(true)
                .setWhen(System.currentTimeMillis() + (snap.etaS * 1000.0).toLong())
                .setUsesChronometer(true)
        } else {
            builder.setShowWhen(false)
        }
        if (Build.VERSION.SDK_INT >= 24 && snap != null && snap.etaS >= 60 && snap.stage != Stage.ARRIVED) {
            builder.setChronometerCountDown(true)
        }
        if (snap == null) {
            builder.setProgress(PROGRESS_MAX, 0, true)
        } else {
            builder.setProgress(
                PROGRESS_MAX,
                (snap.progress * PROGRESS_MAX).roundToInt().coerceIn(0, PROGRESS_MAX),
                false,
            )
            builder.setSubText("${stageLabel(ctx, snap.stage)} · ${snap.detectedMode}")
        }
        return builder.build()
    }

    fun arrival(ctx: Context, spec: TripSpec): Notification {
        val safePoint = spec.kind == "safe_point"
        val builder = NotificationCompat.Builder(ctx, CHANNEL_ARRIVE)
            .setSmallIcon(R.drawable.ic_stat_evac)
            .setContentTitle(ctx.getString(R.string.evac_arrived_title, spec.destName.ifBlank { spec.kind }))
            .setContentText(
                ctx.getString(
                    if (safePoint) R.string.evac_arrived_safe_point_text else R.string.evac_arrived_text,
                ),
            )
            .setStyle(
                NotificationCompat.BigTextStyle().bigText(
                    ctx.getString(
                        if (safePoint) R.string.evac_arrived_safe_point_text else R.string.evac_arrived_text,
                    ),
                ),
            )
            .setColor(BRAND_BLUE)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setContentIntent(openIntent(ctx, OPEN_TRIP, spec, 2))
        if (spec.forumId.isNotBlank()) {
            builder.addAction(
                0,
                ctx.getString(R.string.evac_action_forum),
                openIntent(ctx, OPEN_FORUM, spec, 3),
            )
        } else if (safePoint) {
            builder.addAction(
                0,
                ctx.getString(R.string.evac_action_open),
                openIntent(ctx, OPEN_CREATE_POSKO, spec, 4),
            )
        }
        return builder.build()
    }

}
