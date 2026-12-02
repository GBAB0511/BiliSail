package dev.bilisail.bilisail

import java.lang.reflect.Method

/**
 * HyperOS / MIUI 的 MiHaptic 接入（IEEE 2861.3 的 android.os.DynamicEffect 与
 * android.os.HapticPlayer）。
 *
 * 这两个类由小米框架实现，不在公开 SDK 内，正常 import 在非小米设备上会直接
 * 编译或链接失败，所以只用反射；探测不到或创建效果失败时返回 null，调用方
 * 继续降级到标准 VibrationEffect。
 */
internal class MiHapticHaptics private constructor(
    private val effectClass: Class<*>,
    private val playerClass: Class<*>,
    private val create: Method,
    private val start: Method,
    private val stop: Method?,
) {
    private var player: Any? = null

    fun play(semantic: HapticSemantic): Boolean {
        val json = HE_JSON[semantic] ?: return false
        return try {
            val effect = create.invoke(null, json) ?: return false
            val instance = playerClass.getConstructor(effectClass).newInstance(effect)
            if (playerClass.getMethod("isAvailable").invoke(instance) == false) return false
            // loop=1 表示只播一次；强度写在 HE 的 Intensity 里，不再整体缩放。
            start.invoke(instance, 1)
            player = instance
            true
        } catch (error: Throwable) {
            false
        }
    }

    fun cancel() {
        val current = player ?: return
        player = null
        try {
            stop?.invoke(current)
        } catch (error: Throwable) {
            // 播放器可能已被系统回收，停止失败无需再处理。
        }
    }

    companion object {
        private const val EFFECT_CLASS = "android.os.DynamicEffect"
        private const val PLAYER_CLASS = "android.os.HapticPlayer"

        fun probe(): MiHapticHaptics? = try {
            val effectClass = Class.forName(EFFECT_CLASS)
            val playerClass = Class.forName(PLAYER_CLASS)
            MiHapticHaptics(
                effectClass = effectClass,
                playerClass = playerClass,
                create = effectClass.getMethod("create", String::class.java),
                start = playerClass.getMethod("start", Int::class.javaPrimitiveType),
                stop = runCatching { playerClass.getMethod("stop") }.getOrNull(),
            )
        } catch (error: Throwable) {
            null
        }

        /**
         * HE 描述：click 用单个 transient，confirm 用两次间隔 78ms 的瞬态，
         * longPress 用带包络的 180ms continuous。HE 最多 16 个 event，这里远低于上限。
         */
        private val HE_JSON = mapOf(
            HapticSemantic.CLICK to
                """
                {"Metadata":{"Version":1,"Created":"2026-12-02","Description":"bilisail click"},
                "Pattern":[{"Event":{"Type":"transient","RelativeTime":0,
                "Parameters":{"Intensity":52,"Frequency":58}}}]}
                """.trimIndent(),
            HapticSemantic.CONFIRM to
                """
                {"Metadata":{"Version":1,"Created":"2026-12-02","Description":"bilisail confirm"},
                "Pattern":[
                {"Event":{"Type":"transient","RelativeTime":0,
                "Parameters":{"Intensity":70,"Frequency":56}}},
                {"Event":{"Type":"transient","RelativeTime":78,
                "Parameters":{"Intensity":58,"Frequency":62}}}]}
                """.trimIndent(),
            HapticSemantic.LONG_PRESS to
                """
                {"Metadata":{"Version":1,"Created":"2026-12-02","Description":"bilisail long press"},
                "Pattern":[{"Event":{"Type":"continuous","RelativeTime":0,"Duration":180,
                "Parameters":{"Intensity":64,"Frequency":44,"Curve":[
                {"Time":0,"Intensity":0,"Frequency":44},
                {"Time":45,"Intensity":0.9,"Frequency":48},
                {"Time":140,"Intensity":0.5,"Frequency":42},
                {"Time":180,"Intensity":0,"Frequency":44}]}}}]}
                """.trimIndent(),
        )
    }
}
