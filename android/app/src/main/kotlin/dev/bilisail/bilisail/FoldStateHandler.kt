package dev.bilisail.bilisail

import android.app.Activity
import android.content.Context
import android.graphics.Rect
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.util.DisplayMetrics
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Publishes the physical fold state the platform actually exposes.
 *
 * The hinge angle comes from [Sensor.TYPE_HINGE_ANGLE], which Android 11 added
 * for foldables: 0 means closed, 90 an upright "L" hold and 180 flat. Vendors
 * are not required to register it, so an absent sensor is reported rather than
 * guessed. There is no public API for naming the inner and outer panel, so only
 * measurements travel to Dart and the naming rule lives there where it is
 * testable.
 */
class FoldStateHandler(private val activity: Activity, messenger: BinaryMessenger) :
    SensorEventListener, EventChannel.StreamHandler {

    private val methods = MethodChannel(messenger, "bilisail/fold_state")
    private val events = EventChannel(messenger, "bilisail/fold_state_events")
    private val sensors = activity.getSystemService(Context.SENSOR_SERVICE) as? SensorManager

    // Some OEM builds expose the sensor without the platform type, so the name
    // match is a second chance rather than dead code.
    private val hinge: Sensor? = sensors?.let { manager ->
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            manager.getDefaultSensor(Sensor.TYPE_HINGE_ANGLE)
        } else {
            null
        }
    } ?: sensors?.getSensorList(Sensor.TYPE_ALL)?.firstOrNull { sensor ->
        sensor.name.contains("hinge", ignoreCase = true) ||
            sensor.name.contains("fold", ignoreCase = true)
    }

    private var sink: EventChannel.EventSink? = null
    private var angle: Float? = null

    init {
        events.setStreamHandler(this)
        methods.setMethodCallHandler { call, result ->
            if (call.method == "read") {
                result.success(snapshot())
            } else {
                result.notImplemented()
            }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        val sensor = hinge
        if (sensor == null) {
            events?.success(snapshot())
            return
        }
        sensors?.registerListener(this, sensor, SensorManager.SENSOR_DELAY_UI)
        // The first sample may arrive later; send what is known now so the
        // label appears immediately instead of after the first hinge movement.
        events?.success(snapshot())
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        sensors?.unregisterListener(this)
    }

    override fun onSensorChanged(event: SensorEvent) {
        angle = event.values.firstOrNull()
        sink?.success(snapshot())
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    /**
     * Re-announces the measurement without a sensor event. Moving the Activity
     * between panels changes the window size but not the hinge angle.
     */
    fun refresh() {
        sink?.success(snapshot())
    }

    fun close() {
        events.setStreamHandler(null)
        methods.setMethodCallHandler(null)
        sink = null
        sensors?.unregisterListener(this)
    }

    private fun snapshot(): Map<String, Any?> {
        val density = activity.resources.displayMetrics.density.takeIf { it > 0f } ?: 1f
        val bounds = windowBounds()
        val widthDp = bounds.width() / density
        val heightDp = bounds.height() / density
        return mapOf(
            "angle" to angle?.toDouble(),
            "hasHingeSensor" to (hinge != null),
            "widthDp" to widthDp,
            "heightDp" to heightDp,
            "displayId" to currentDisplayId(),
        )
    }

    private fun windowBounds(): Rect {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            return activity.windowManager.currentWindowMetrics.bounds
        }
        val metrics = DisplayMetrics()
        @Suppress("DEPRECATION")
        activity.windowManager.defaultDisplay.getRealMetrics(metrics)
        return Rect(0, 0, metrics.widthPixels, metrics.heightPixels)
    }

    private fun currentDisplayId(): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            return activity.display?.displayId ?: 0
        }
        @Suppress("DEPRECATION")
        return activity.windowManager.defaultDisplay.displayId
    }
}
