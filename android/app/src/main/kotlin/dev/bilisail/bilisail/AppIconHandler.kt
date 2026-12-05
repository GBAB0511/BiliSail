package dev.bilisail.bilisail

import android.app.Activity
import android.app.ActivityManager
import android.content.ComponentName
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

class AppIconHandler(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "bilisail/app_icon")

    // Keep class names in the production namespace; packageName also includes
    // .test for development builds, so ComponentName must use both separately.
    private val production = mapOf(
        "bilisail" to ComponentName(activity.packageName, "dev.bilisail.bilisail.LauncherDefault"),
        "bilibili" to ComponentName(activity.packageName, "dev.bilisail.bilisail.LauncherBilibili"),
    )

    // Development installs use a parallel alias set whose artwork carries a
    // DEBUG badge. Only one set is ever enabled, so the launcher shows one entry.
    private val development = mapOf(
        "bilisail" to ComponentName(activity.packageName, "dev.bilisail.bilisail.LauncherDefaultTest"),
        "bilibili" to ComponentName(activity.packageName, "dev.bilisail.bilisail.LauncherBilibiliTest"),
    )

    private val usesDevelopmentIcons =
        BuildConfig.DEBUG || activity.packageName.endsWith(".test")
    private val aliases = if (usesDevelopmentIcons) development else production
    private val otherAliases = if (usesDevelopmentIcons) production else development
    private val iconResources = if (usesDevelopmentIcons)
        mapOf(
            "bilisail" to R.mipmap.ic_launcher_test,
            "bilibili" to R.mipmap.ic_launcher_bilibili_test,
        )
    else
        mapOf("bilisail" to R.mipmap.ic_launcher, "bilibili" to R.mipmap.ic_launcher_bilibili)

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getIcon" -> result.success(currentIcon())
                "setIcon" -> {
                    val icon = call.argument<String>("icon")
                    if (icon == null || icon !in aliases) {
                        result.error("invalid_icon", "Unknown application icon.", null)
                    } else {
                        val previous = currentIcon()
                        try {
                            select(icon)
                            result.success(null)
                        } catch (error: RuntimeException) {
                            try { select(previous) } catch (_: RuntimeException) { /* Retried on the next explicit change. */ }
                            result.error("icon_change_failed", "Cannot change the launcher icon.", null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        restoreLauncherSet()
    }

    private fun isEnabled(component: ComponentName): Boolean =
        activity.packageManager.getComponentEnabledSetting(component) ==
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED

    private fun currentIcon(): String {
        if (isEnabled(aliases.getValue("bilibili"))) return "bilibili"
        // A Debug install and a Release install share the package id, and
        // `install -r` keeps component states. Carry the previous choice across
        // when the active set itself has never been enabled.
        if (aliases.values.none { isEnabled(it) } &&
            isEnabled(otherAliases.getValue("bilibili"))
        ) {
            return "bilibili"
        }
        return "bilisail"
    }

    /// Re-point the launcher when the installed build no longer matches the
    /// enabled alias set (e.g. a release build replaced a debug one).
    private fun restoreLauncherSet() {
        if (!otherAliases.values.any { isEnabled(it) } &&
            aliases.values.any { isEnabled(it) }
        ) {
            return
        }
        select(currentIcon(), updateTaskDescription = false)
    }

    private fun select(icon: String, updateTaskDescription: Boolean = true) {
        val manager = activity.packageManager
        val chosen = aliases.getValue(icon)
        val all = aliases.values + otherAliases.values
        fun state(component: ComponentName) = if (component == chosen)
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        else PackageManager.COMPONENT_ENABLED_STATE_DISABLED

        if (Build.VERSION.SDK_INT >= 33) {
            manager.setComponentEnabledSettings(all.map {
                PackageManager.ComponentEnabledSetting(it, state(it), PackageManager.DONT_KILL_APP)
            })
        } else {
            // Enable the target first so interruption never leaves no launcher.
            manager.setComponentEnabledSetting(chosen, state(chosen), PackageManager.DONT_KILL_APP)
            all.filter { it != chosen }.forEach { component ->
                manager.setComponentEnabledSetting(component, state(component), PackageManager.DONT_KILL_APP)
            }
        }
        if (updateTaskDescription) {
            activity.setTaskDescription(ActivityManager.TaskDescription(
                activity.applicationInfo.loadLabel(manager).toString(),
                BitmapFactory.decodeResource(activity.resources, iconResources.getValue(icon)),
            ))
        }
    }

    fun close() { channel.setMethodCallHandler(null) }
}
