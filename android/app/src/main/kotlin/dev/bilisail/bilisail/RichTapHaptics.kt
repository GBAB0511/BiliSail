package dev.bilisail.bilisail

import android.content.Context
import java.lang.reflect.Method

/**
 * RichTap SDK 的可选接入。
 *
 * SDK 的 AAR 默认不在依赖里，直接 import 会让未集成时整包编译失败，因此所有
 * 调用都走反射：类缺失、初始化失败或设备不支持都返回 null，HapticHandler 会
 * 继续降级到 MiHaptic。集成 SDK 后无需改这里，只要类名与下方常量一致。
 */
internal class RichTapHaptics private constructor(
    private val api: Any,
    private val playExtPrebaked: Method,
    private val stop: Method?,
    private val presets: Map<HapticSemantic, Int>,
) {
    fun play(semantic: HapticSemantic): Boolean {
        val preset = presets[semantic] ?: return false
        return try {
            // SDK 会返回是否真的由 RichTap 播放；老版本无返回值时按成功处理，
            // 因为此时设备已经被 init 判定为支持 RichTap。
            playExtPrebaked.invoke(api, preset, AMPLITUDE) as? Boolean ?: true
        } catch (error: Throwable) {
            false
        }
    }

    fun cancel() {
        try {
            stop?.invoke(api)
        } catch (error: Throwable) {
            // 停止没有补救手段；下一次播放本来就会打断上一个效果。
        }
    }

    companion object {
        private const val UTILS_CLASS = "com.apprichtap.haptic.RichTapUtils"
        private const val PREBAKED_CLASS = "com.apprichtap.haptic.base.PrebakedEffectId"
        private const val AMPLITUDE = 255

        /**
         * 兜底 id 取自 PrebakedEffectId 的公开枚举顺序，SDK 改版时仍有常量字段优先。
         *
         * 这里没有滚轮条目：预置效果是"一次性成品"，表达不了"两端清脆、中间绵密"，
         * 查不到时 play() 直接返回 false，由 MiHaptic 或波形分支接手。
         */
        private val FALLBACK_PRESETS = mapOf(
            HapticSemantic.CLICK to 10001,
            HapticSemantic.CONFIRM to 10022,
            HapticSemantic.LONG_PRESS to 10010,
        )

        private val PRESET_FIELDS = mapOf(
            HapticSemantic.CLICK to "RT_CLICK",
            HapticSemantic.CONFIRM to "RT_CONFIRM",
            HapticSemantic.LONG_PRESS to "RT_LONG_PRESS",
        )

        fun probe(context: Context): RichTapHaptics? {
            return try {
                val clazz = Class.forName(UTILS_CLASS)
                val api = clazz.getMethod("getInstance").invoke(null) ?: return null
                clazz.getMethod("init", Context::class.java).invoke(api, context)
                val supported =
                    clazz.getMethod("isSupportedRichTap").invoke(api) as? Boolean ?: false
                if (!supported) return null
                RichTapHaptics(
                    api = api,
                    playExtPrebaked = clazz.getMethod(
                        "playExtPrebaked",
                        Int::class.javaPrimitiveType,
                        Int::class.javaPrimitiveType,
                    ),
                    stop = runCatching { clazz.getMethod("stop") }.getOrNull(),
                    presets = resolvePresets(),
                )
            } catch (error: Throwable) {
                null
            }
        }

        private fun resolvePresets(): Map<HapticSemantic, Int> = try {
            val clazz = Class.forName(PREBAKED_CLASS)
            FALLBACK_PRESETS.mapValues { (semantic, fallback) ->
                val field = PRESET_FIELDS[semantic]
                if (field == null) {
                    fallback
                } else {
                    runCatching { clazz.getField(field).getInt(null) }.getOrDefault(fallback)
                }
            }
        } catch (error: Throwable) {
            FALLBACK_PRESETS
        }
    }
}
