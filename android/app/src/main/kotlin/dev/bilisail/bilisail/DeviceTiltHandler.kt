package dev.bilisail.bilisail

import android.app.Activity
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlin.math.sqrt

/**
 * Publishes the fused device orientation for the card tilt effect.
 *
 * Only a fused rotation vector is used: [Sensor.TYPE_ROTATION_VECTOR] combines
 * accelerometer, gyroscope and magnetometer into an absolute orientation, and
 * [Sensor.TYPE_GAME_ROTATION_VECTOR] is the fallback for devices without a
 * magnetometer. Raw accelerometer values would mix gravity with linear hand
 * movement, so they are never sent.
 *
 * The quaternion travels as four doubles and the roll/pitch conversion lives in
 * Dart, in the same spirit as [FoldStateHandler]: the platform reports what the
 * sensor said, the product decides what it means.
 *
 * The stream is registered at ~30 Hz rather than the sensor's fastest rate,
 * which is enough for a 0.8° effect and keeps wakeups low. Subscribing is what
 * starts sampling; the Dart side cancels the subscription when the page is
 * hidden, the app goes to the background or the user turns the effect off.
 */
class DeviceTiltHandler(activity: Activity, messenger: BinaryMessenger) :
    SensorEventListener, EventChannel.StreamHandler {

    private val methods = MethodChannel(messenger, "bilisail/device_tilt")
    private val events = EventChannel(messenger, "bilisail/device_tilt_events")
    private val sensors =
        activity.getSystemService(Context.SENSOR_SERVICE) as? SensorManager

    private val rotation: Sensor? = sensors?.let { manager ->
        manager.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
            ?: manager.getDefaultSensor(Sensor.TYPE_GAME_ROTATION_VECTOR)
    }

    private var sink: EventChannel.EventSink? = null

    init {
        events.setStreamHandler(this)
        methods.setMethodCallHandler { call, result ->
            if (call.method == "isSupported") {
                result.success(rotation != null)
            } else {
                result.notImplemented()
            }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        val sensor = rotation
        if (sensor == null) {
            // A phone without a fused vector keeps its static cards; the Dart
            // side asks isSupported() first and never expects samples here.
            return
        }
        sink = events
        sensors?.registerListener(this, sensor, SAMPLE_PERIOD_US)
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        sensors?.unregisterListener(this)
    }

    override fun onSensorChanged(event: SensorEvent) {
        val current = sink ?: return
        val values = event.values
        if (values.size < 3) return
        val x = values[0].toDouble()
        val y = values[1].toDouble()
        val z = values[2].toDouble()
        // Some sensors omit the scalar component; the unit quaternion recovers
        // it. Clamping guards against a slightly denormalised sample.
        val w = if (values.size >= 4) {
            values[3].toDouble()
        } else {
            sqrt((1.0 - x * x - y * y - z * z).coerceAtLeast(0.0))
        }
        current.success(doubleArrayOf(x, y, z, w))
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    fun close() {
        events.setStreamHandler(null)
        methods.setMethodCallHandler(null)
        sink = null
        sensors?.unregisterListener(this)
    }

    private companion object {
        /** ~30 Hz. */
        const val SAMPLE_PERIOD_US = 33_333
    }
}
