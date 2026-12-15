package com.rahat.poyshik

import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Adds "poyshik/system": the phone's maker and shortcuts to the settings
 * screens that decide whether reminders arrive (notifications, battery,
 * and the Autostart lists some makers add). Opens screens only; it never
 * changes a setting itself.
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "poyshik/system")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "manufacturer" -> result.success(Build.MANUFACTURER ?: "")
                    "openAppSettings" -> result.success(openAppSettings())
                    "openNotificationSettings" -> result.success(openNotificationSettings())
                    "openAutostart" -> result.success(openAutostart())
                    else -> result.notImplemented()
                }
            }
    }

    private fun tryStart(intent: Intent): Boolean = try {
        startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (_: Exception) {
        // Not on this phone, or the maker blocks it: try the next one.
        false
    }

    /** Poyshik's App info page (battery, permissions, notifications). */
    private fun openAppSettings(): Boolean = tryStart(
        Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", packageName, null),
        ),
    )

    private fun openNotificationSettings(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            tryStart(
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName),
            )
        ) {
            return true
        }
        return openAppSettings()
    }

    /**
     * The maker's Autostart list, where there is one. These screens aren't
     * part of Android, so their names differ by maker and version; falls
     * back to App info. True if an Autostart screen opened.
     */
    private fun openAutostart(): Boolean {
        val screens = listOf(
            "com.miui.securitycenter" to "com.miui.permcenter.autostart.AutoStartManagementActivity",
            "com.coloros.safecenter" to "com.coloros.safecenter.permission.startup.StartupAppListActivity",
            "com.coloros.safecenter" to "com.coloros.safecenter.startupapp.StartupAppListActivity",
            "com.oppo.safe" to "com.oppo.safe.permission.startup.StartupAppListActivity",
            "com.vivo.permissionmanager" to "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
            "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity",
            "com.huawei.systemmanager" to "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
            "com.transsion.phonemaster" to "com.cyin.himgr.autostart.AutoStartActivity",
        )
        for ((pkg, cls) in screens) {
            if (tryStart(Intent().setComponent(ComponentName(pkg, cls)))) return true
        }
        openAppSettings()
        return false
    }
}
