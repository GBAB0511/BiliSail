package dev.bilisail.bilisail

import android.content.Context
import android.os.Build
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 与 Dart 侧 VibrationManager 的语义方法对应；各桥接层按此顺序选效果。
 *
 * 这里只保存旧版本可用的兜底参数，不引用 VibrationEffect 常量：minSdk 24
 * 的机器上没有这个类，枚举初始化时碰到它会把整个触感链路一起废掉。
 */
internal enum class HapticSemantic(
    val durationMs: Long,
    val fallbackAmplitude: Int,
) {
    CLICK(12L, 120),
    CONFIRM(26L, 150),
    LONG_PRESS(34L, 190),
}

/**
 * 振动反馈的唯一原生出口。
 *
 * 通道 `bilisail/haptics` 的方法 click / confirm / longPress / pattern / cancel
 * 与 Dart 侧 lib/core/platform/vibration_manager.dart 一一对应，调参时两侧
 * 的方法名和参数结构必须同时更新，否则请求会被静默丢弃。
 *
 * 每个方法都回传 `{performedPath, reason?, durationMs?}`，Dart 侧据此生成
 * HapticResult；`performedPath` 的取值同样以 Dart 枚举为准。
 */
class HapticHandler(context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val appContext = context.applicationContext

    // 探测放在首次使用时执行：没有播放过触感就不必加载厂商类。
    private val vibrator: Vibrator? by lazy { resolveVibrator() }
    private val richTap: RichTapHaptics? by lazy { RichTapHaptics.probe(appContext) }
    private val miHaptic: MiHapticHaptics? by lazy { MiHapticHaptics.probe() }

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (val response = handle(call)) {
                    null -> result.notImplemented()
                    else -> result.success(response)
                }
            } catch (error: Throwable) {
                // 触感是可选的增强体验，隐藏 API 的失败可能是 NoSuchMethodError、
                // IllegalAccessError 这类普通 Exception 接不住的错误；一次点击
                // 不能因为它变成崩溃，所以这里兜住一切并回一个可解释的跳过。
                log("${call.method} failed: ${error.javaClass.simpleName}")
                result.success(skipped(INTERNAL_ERROR))
            }
        }
    }

    private fun handle(call: MethodCall): Map<String, Any?>? = when (call.method) {
        "click" -> play(HapticSemantic.CLICK)
        "confirm" -> play(HapticSemantic.CONFIRM)
        "longPress" -> play(HapticSemantic.LONG_PRESS)
        "pattern" -> playPattern(call)
        "cancel" -> cancel()
        // 仅调试包暴露设备探测：release 下 BuildConfig.DEBUG 是 false，
        // R8 会把这个分支折成 null（notImplemented），diagnostics() 随之不可达。
        "diagnostics" -> if (BuildConfig.DEBUG) diagnostics() else null
        else -> null
    }

    /**
     * 降级顺序固定为 RichTap → MiHaptic → 标准 VibrationEffect：
     * RichTap 能复现设计稿里的高保真波形；MiHaptic 是 HyperOS 自带的马达驱动，
     * 通常也由系统转到 RichTap 算法；标准接口保证所有 Android 设备有兜底。
     */
    private fun play(semantic: HapticSemantic): Map<String, Any?> {
        skipReason()?.let { return skipped(it) }
        if (richTap?.play(semantic) == true) {
            log("${semantic.name} via RichTap")
            return performed(PATH_RICH_TAP, semantic.durationMs)
        }
        if (miHaptic?.play(semantic) == true) {
            log("${semantic.name} via MiHaptic")
            return performed(PATH_MI_HAPTIC, semantic.durationMs)
        }
        return playStandard(semantic)
    }

    private fun playStandard(semantic: HapticSemantic): Map<String, Any?> {
        val device = vibrator ?: return skipped(REASON_NO_VIBRATOR)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                // 预定义效果交给厂商映射到自家马达，比自造波形更省电；
                // 不使用 Composition：它在低版本没有自动回退，等于放弃旧设备。
                device.vibrate(VibrationEffect.createPredefined(predefinedOf(semantic)))
                return performed(PATH_PREDEFINED, semantic.durationMs)
            } catch (error: RuntimeException) {
                // 个别 ROM 的预定义效果表为空，继续走一次性波形而不是放弃。
                log("predefined rejected: ${error.javaClass.simpleName}")
            }
        }
        return playOneShot(device, semantic)
    }

    private fun playOneShot(
        device: Vibrator,
        semantic: HapticSemantic,
    ): Map<String, Any?> = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            device.vibrate(
                VibrationEffect.createOneShot(
                    semantic.durationMs,
                    semantic.fallbackAmplitude,
                ),
            )
        } else {
            @Suppress("DEPRECATION")
            device.vibrate(semantic.durationMs)
        }
        performed(PATH_ONE_SHOT, semantic.durationMs)
    } catch (error: RuntimeException) {
        log("standard vibration failed: ${error.javaClass.simpleName}")
        skipped(STANDARD_FAILED)
    }

    private fun predefinedOf(semantic: HapticSemantic): Int = when (semantic) {
        HapticSemantic.CLICK -> VibrationEffect.EFFECT_CLICK
        HapticSemantic.CONFIRM -> VibrationEffect.EFFECT_DOUBLE_CLICK
        // 标准预设里没有"长按"，用最重的点击效果近似。
        HapticSemantic.LONG_PRESS -> VibrationEffect.EFFECT_HEAVY_CLICK
    }

    private fun playPattern(call: MethodCall): Map<String, Any?> {        skipReason()?.let { return skipped(it) }
        val device = vibrator ?: return skipped(REASON_NO_VIBRATOR)

        val timings = call.argument<List<*>>("timings")
            ?.mapNotNull { (it as? Number)?.toLong() }
            ?.toLongArray()
        if (timings == null || timings.isEmpty() || timings.any { it < 0 }) {
            log("pattern ignored: invalid timings")
            return skipped("invalidTimings")
        }

        val repeat = call.argument<Number>("repeat")?.toInt() ?: -1
        val safeRepeat = if (repeat == -1 || repeat in timings.indices) repeat else -1

        val rawAmplitudes = call.argument<List<*>>("amplitudes")
        val amplitudes = rawAmplitudes
            ?.mapNotNull { (it as? Number)?.toInt()?.coerceIn(0, 255) }
            ?.toIntArray()
            ?.takeIf { timings.size % 2 == 0 && it.size == timings.size / 2 }
        if (rawAmplitudes != null && amplitudes == null) {
            log("pattern amplitudes dropped: must pair with vibration segments")
            return skipped("invalidAmplitudes")
        }

        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val shape = if (amplitudes != null && device.hasAmplitudeControl()) {
                    VibrationEffect.createWaveform(timings, amplitudes, safeRepeat)
                } else {
                    VibrationEffect.createWaveform(timings, safeRepeat)
                }
                device.vibrate(shape)
            } else {
                @Suppress("DEPRECATION")
                device.vibrate(timings, safeRepeat)
            }
            performed(PATH_WAVEFORM, timings.sum())
        } catch (error: RuntimeException) {
            // 部分机型对时序长度或重复下标更严格，非法参数在这里丢弃。
            log("pattern rejected: ${error.javaClass.simpleName}")
            skipped("waveformRejected")
        }
    }

    private fun cancel(): Map<String, Any?> {
        richTap?.cancel()
        miHaptic?.cancel()
        try {
            vibrator?.cancel()
        } catch (error: RuntimeException) {
            log("cancel failed: ${error.javaClass.simpleName}")
        }
        return mapOf("performedPath" to PATH_CANCELED)
    }

    /**
     * 没有马达、省电模式、系统触感总开关关闭时，用户明确不想被振，
     * 返回原因后提前退出，免得继续在 RichTap/MiHaptic 上做无意义的探测。
     */
    private fun skipReason(): String? {
        val device = vibrator ?: return REASON_NO_VIBRATOR
        if (!device.hasVibrator()) return REASON_NO_VIBRATOR
        if (isPowerSaveMode()) return REASON_POWER_SAVE
        if (!touchFeedbackEnabled()) return REASON_TOUCH_FEEDBACK_OFF
        return null
    }

    /** 只有调试页面会请求，因此直接复用各探测结果，不做额外代价。 */
    private fun diagnostics(): Map<String, Any?> {
        val device = vibrator
        return mapOf(
            "manufacturer" to Build.MANUFACTURER,
            "model" to Build.MODEL,
            "release" to Build.VERSION.RELEASE,
            "sdkInt" to Build.VERSION.SDK_INT,
            "hasVibrator" to (device?.hasVibrator() == true),
            "hasAmplitudeControl" to (
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                    device?.hasAmplitudeControl() == true
                ),
            "richTap" to (richTap != null),
            "miHaptic" to (miHaptic != null),
            "powerSaveMode" to isPowerSaveMode(),
            "touchFeedbackEnabled" to touchFeedbackEnabled(),
        )
    }

    /**
     * Android 12 起 Vibrator 由 VibratorManager 代理，直接取 VIBRATOR_SERVICE
     * 在部分机型（含折叠屏、分体设备）会拿到空实例或无效代理。
     */
    private fun resolveVibrator(): Vibrator? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (appContext.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                ?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            appContext.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    } catch (error: RuntimeException) {
        log("vibrator unavailable: ${error.javaClass.simpleName}")
        null
    }

    private fun isPowerSaveMode(): Boolean =
        (appContext.getSystemService(Context.POWER_SERVICE) as? PowerManager)
            ?.isPowerSaveMode == true

    /**
     * 系统"触感反馈"总开关仍是这一项，超时未设置时按开启处理；
     * 新 API 没有等价的只读查询，所以保留这个已废弃的常量。
     */
    @Suppress("DEPRECATION")
    private fun touchFeedbackEnabled(): Boolean = try {
        Settings.System.getInt(
            appContext.contentResolver,
            Settings.System.HAPTIC_FEEDBACK_ENABLED,
            1,
        ) != 0
    } catch (error: Exception) {
        // 读不到设置项时不能假定用户关了触感，交回系统决定。
        true
    }

    private fun performed(path: String, durationMs: Long): Map<String, Any?> = mapOf(
        "performedPath" to path,
        "durationMs" to durationMs.toInt(),
    )

    private fun skipped(reason: String): Map<String, Any?> = mapOf(
        "performedPath" to PATH_SKIPPED,
        "reason" to reason,
    )

    fun close() {
        channel.setMethodCallHandler(null)
        try {
            vibrator?.cancel()
        } catch (error: RuntimeException) {
            log("cancel on close failed: ${error.javaClass.simpleName}")
        }
    }

    private fun log(message: String) {
        if (DEBUG_LOG) Log.d(TAG, message)
    }

    companion object {
        private const val CHANNEL = "bilisail/haptics"
        private const val TAG = "BiliSailHaptic"

        /** 排查触感问题时的原生侧开关，与 Dart 侧 VibrationManager.debugLogging 对应。 */
        private const val DEBUG_LOG = false

        private const val PATH_RICH_TAP = "richTap"
        private const val PATH_MI_HAPTIC = "miHaptic"
        private const val PATH_PREDEFINED = "predefined"
        private const val PATH_ONE_SHOT = "oneShotFallback"
        private const val PATH_WAVEFORM = "waveform"
        private const val PATH_CANCELED = "canceled"
        private const val PATH_SKIPPED = "skipped"

        private const val REASON_NO_VIBRATOR = "noVibrator"
        private const val REASON_POWER_SAVE = "powerSaveMode"
        private const val REASON_TOUCH_FEEDBACK_OFF = "touchFeedbackOff"
        private const val STANDARD_FAILED = "standardFailed"
        private const val INTERNAL_ERROR = "internalError"
    }
}
