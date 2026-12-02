// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

package app.omninput.screen

import android.app.Activity
import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.IntentFilter
import android.content.pm.PackageManager

/**
 * Kiosk mode (docs/KIOSK.md in Omninput, "An Android TV stick as a kiosk"): the device shows nothing but this screen.
 * It boots into it (it is the home app), the system's buttons can't leave it (lock task), and it stays on.
 *
 * Android allows that to the device owner only, which is set once, on a device with no accounts, by adb:
 *   adb shell dpm set-device-owner app.omninput.screen/.Kiosk\$Admin
 * (or by the factory, on a wholesale order). Without it, the settings say how.
 */
object Kiosk {
    /** Android's device-admin receiver: what makes this app a device's owner. */
    class Admin : DeviceAdminReceiver()

    private fun admin(c: Context) = ComponentName(c, Admin::class.java)
    private fun home(c: Context) = ComponentName(c, "app.omninput.screen.KioskHome")
    private fun dpm(c: Context) = c.getSystemService(DevicePolicyManager::class.java)
    private fun prefs(c: Context) = c.getSharedPreferences("kiosk", Context.MODE_PRIVATE)

    /** This app owns the device (kiosk mode is possible). */
    fun owner(c: Context): Boolean = runCatching { dpm(c).isDeviceOwnerApp(c.packageName) }.getOrDefault(false)

    /** Kiosk mode is on. */
    fun on(c: Context): Boolean = owner(c) && prefs(c).getBoolean("on", false)

    /**
     * Turns kiosk mode on or off: the home app (so the device boots here and Home comes back here), the system's
     * buttons and notifications kept out (lock task), no lock screen; off undoes each.
     */
    fun set(a: Activity, on: Boolean) {
        val c = a.applicationContext
        if (!owner(c)) return
        val dpm = dpm(c)
        val admin = admin(c)
        prefs(c).edit().putBoolean("on", on).apply()
        c.packageManager.setComponentEnabledSetting(home(c),
            if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            PackageManager.DONT_KILL_APP)
        if (on) {
            val filter = IntentFilter(android.content.Intent.ACTION_MAIN).apply {
                addCategory(android.content.Intent.CATEGORY_HOME)
                addCategory(android.content.Intent.CATEGORY_DEFAULT)
            }
            dpm.addPersistentPreferredActivity(admin, filter, home(c))
            dpm.setLockTaskPackages(admin, arrayOf(c.packageName))
            runCatching { dpm.setKeyguardDisabled(admin, true) }
            runCatching { dpm.setStatusBarDisabled(admin, true) }
            if (android.os.Build.VERSION.SDK_INT >= 28) {
                // Nothing of the system's own over the screen (no home, overview or notifications).
                runCatching { dpm.setLockTaskFeatures(admin, DevicePolicyManager.LOCK_TASK_FEATURE_NONE) }
            }
            enter(a)
        } else {
            dpm.clearPackagePersistentPreferredActivities(admin, c.packageName)
            runCatching { a.stopLockTask() }
            dpm.setLockTaskPackages(admin, arrayOf())
            runCatching { dpm.setKeyguardDisabled(admin, false) }
            runCatching { dpm.setStatusBarDisabled(admin, false) }
        }
    }

    /** In kiosk mode, the screen pins itself (at start and whenever it comes back to the front). */
    fun enter(a: Activity) {
        if (!on(a)) return
        val am = a.getSystemService(android.app.ActivityManager::class.java)
        if (am.lockTaskModeState == android.app.ActivityManager.LOCK_TASK_MODE_NONE) runCatching { a.startLockTask() }
    }

    /** What the settings say about kiosk mode: the item's text, or null when it can't be offered here. */
    fun item(c: Context): String =
        when {
            on(c) -> "Stop kiosk mode"
            owner(c) -> "Kiosk mode: show only Omninput Screen"
            else -> "Kiosk mode…"
        }

    /** Why kiosk mode can't start on this device, for the settings. */
    const val HOW = "Kiosk mode makes this device show only Omninput Screen, from the moment it starts. Android allows " +
        "that only to the device's owner app, set once on a device with no accounts signed in: " +
        "adb shell dpm set-device-owner app.omninput.screen/.Kiosk\\\$Admin"
}
