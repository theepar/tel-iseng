package id.teliseng.tel_iseng

import android.app.Activity
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.view.Surface
import io.flutter.plugin.common.EventChannel

internal class MapHeading(private val activity: Activity) :
    EventChannel.StreamHandler, SensorEventListener {
    private val sensors = activity.getSystemService(SensorManager::class.java)
    private val sensor = sensors?.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
        ?: sensors?.getDefaultSensor(Sensor.TYPE_GEOMAGNETIC_ROTATION_VECTOR)
    private val rotation = FloatArray(9)
    private val displayRotation = FloatArray(9)
    private val orientation = FloatArray(3)
    private var sink: EventChannel.EventSink? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        resume()
    }

    override fun onCancel(arguments: Any?) {
        pause()
        sink = null
    }

    fun resume() {
        val events = sink ?: return
        if (sensor == null || sensors?.registerListener(this, sensor, SensorManager.SENSOR_DELAY_UI) != true) {
            events.error("unavailable", "Device compass is unavailable.", null)
        }
    }

    fun pause() {
        sensors?.unregisterListener(this)
    }

    @Suppress("DEPRECATION")
    override fun onSensorChanged(event: SensorEvent) {
        if (event.accuracy == SensorManager.SENSOR_STATUS_UNRELIABLE) {
            sink?.success(null)
            return
        }
        val (x, y) = when (activity.windowManager.defaultDisplay.rotation) {
            Surface.ROTATION_90 -> SensorManager.AXIS_Y to SensorManager.AXIS_MINUS_X
            Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_X to SensorManager.AXIS_MINUS_Y
            Surface.ROTATION_270 -> SensorManager.AXIS_MINUS_Y to SensorManager.AXIS_X
            else -> SensorManager.AXIS_X to SensorManager.AXIS_Y
        }
        SensorManager.getRotationMatrixFromVector(rotation, event.values)
        if (!SensorManager.remapCoordinateSystem(rotation, x, y, displayRotation)) return
        SensorManager.getOrientation(displayRotation, orientation)
        val heading = Math.toDegrees(orientation[0].toDouble())
        sink?.success((heading + 360) % 360)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
}
