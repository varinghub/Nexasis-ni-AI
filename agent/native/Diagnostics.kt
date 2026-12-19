package com.varinghub.nexasisagent

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.PowerManager

internal class Diagnostics(private val context: Context) {
    fun battery(): String {
        val data = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            ?: return "Battery data unavailable"
        fun read(key: String) = data.getIntExtra(key, Int.MIN_VALUE)
        val temp = read(BatteryManager.EXTRA_TEMPERATURE)
        val temperature = if (temp == Int.MIN_VALUE) "unavailable" else "${temp / 10.0} °C"
        val level = read(BatteryManager.EXTRA_LEVEL)
        val scale = read(BatteryManager.EXTRA_SCALE)
        val percent = if (scale > 0 && level in 0..scale) "${level * 100 / scale}%" else "unknown level"
        val status = when (read(BatteryManager.EXTRA_STATUS)) {
            BatteryManager.BATTERY_STATUS_CHARGING -> "charging"
            BatteryManager.BATTERY_STATUS_FULL -> "full"
            BatteryManager.BATTERY_STATUS_DISCHARGING -> "discharging"
            BatteryManager.BATTERY_STATUS_NOT_CHARGING -> "not charging"
            else -> "unknown charging status"
        }
        val health = when (read(BatteryManager.EXTRA_HEALTH)) {
            BatteryManager.BATTERY_HEALTH_GOOD -> "good"
            BatteryManager.BATTERY_HEALTH_OVERHEAT -> "overheating"
            BatteryManager.BATTERY_HEALTH_COLD -> "cold"
            BatteryManager.BATTERY_HEALTH_OVER_VOLTAGE -> "overvoltage"
            BatteryManager.BATTERY_HEALTH_DEAD -> "dead"
            BatteryManager.BATTERY_HEALTH_UNSPECIFIED_FAILURE -> "failure"
            else -> "unknown"
        }
        return "Battery temperature: $temperature\n$percent • $status • Android health status: $health"
    }

    fun memory(): String {
        val info = ActivityManager.MemoryInfo()
        context.getSystemService(ActivityManager::class.java)!!.getMemoryInfo(info)
        val summary = "%.2f of %.2f GiB available".format(info.availMem / 1073741824.0, info.totalMem / 1073741824.0)
        return "RAM: $summary\nLow memory: ${if (info.lowMemory) "yes" else "no"}"
    }

    fun thermal(): String {
        val status = context.getSystemService(PowerManager::class.java)!!.currentThermalStatus
        val severity = listOf("none", "light", "moderate", "severe", "critical", "emergency", "shutdown")
        return "Android thermal severity: ${severity.getOrNull(status) ?: "unknown"}"
    }
}

internal fun Context.snapshot(): Map<String, Any?> {
    val battery = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
    val temp = battery?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE)
    val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, 0) ?: 0
    val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
    val mem = ActivityManager.MemoryInfo()
    getSystemService(ActivityManager::class.java)!!.getMemoryInfo(mem)
    val disk = android.os.StatFs(filesDir.path)
    val power = getSystemService(PowerManager::class.java)!!
    return mapOf(
        "time" to System.currentTimeMillis(),
        "temperature" to temp?.takeUnless { it == Int.MIN_VALUE }?.div(10.0),
        "battery" to if (scale > 0 && level in 0..scale) level * 100.0 / scale else null,
        "thermal" to power.currentThermalStatus,
        "ram" to mem.availMem / 1073741824.0, "ramTotal" to mem.totalMem / 1073741824.0,
        "disk" to disk.availableBytes / 1073741824.0, "diskTotal" to disk.totalBytes / 1073741824.0,
        "low" to mem.lowMemory, "saver" to power.isPowerSaveMode
    )
}
