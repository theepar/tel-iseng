package id.teliseng.tel_iseng

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.location.Location
import android.location.LocationManager
import android.location.provider.ProviderProperties
import android.os.Build
import android.os.SystemClock
import android.util.Log

class MockLocationReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val providers = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
        if (intent.getBooleanExtra("off", false)) {
            for (p in providers) {
                updateProvider(p) { lm.removeTestProvider(p) }
            }
            return
        }
        val lat = intent.getStringExtra("lat")?.toDoubleOrNull() ?: return
        val lng = intent.getStringExtra("lng")?.toDoubleOrNull() ?: return
        val accuracy = intent.getStringExtra("acc")?.toFloatOrNull() ?: 8f
        if (lat !in -90.0..90.0 || lng !in -180.0..180.0 || !accuracy.isFinite() || accuracy <= 0) return
        for (p in providers) {
            updateProvider(p) {
                lm.addTestProvider(
                    p, false, false, false, false, true, true, true,
                    ProviderProperties.POWER_USAGE_LOW, ProviderProperties.ACCURACY_FINE,
                )
                lm.setTestProviderEnabled(p, true)
                val location = Location(p).apply {
                    latitude = lat
                    longitude = lng
                    this.accuracy = accuracy
                    altitude = 0.0
                    time = System.currentTimeMillis()
                    elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
                    if (Build.VERSION.SDK_INT >= 26) bearingAccuracyDegrees = 0f
                }
                lm.setTestProviderLocation(p, location)
            }
        }
    }

    private fun updateProvider(provider: String, update: () -> Unit) {
        try {
            update()
        } catch (error: SecurityException) {
            Log.w("MockLocationReceiver", "Mock location is not allowed for $provider", error)
        } catch (error: IllegalArgumentException) {
            Log.w("MockLocationReceiver", "Test provider unavailable: $provider", error)
        }
    }
}
