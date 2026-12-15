package com.varinghub.nexasisagent

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.AlarmClock
import io.flutter.plugin.common.MethodCall

internal fun Activity.deviceTool(call: MethodCall): String {
    val intent = when (call.method) {
        "launch" -> {
            val label = requireNotNull(call.argument<String>("name"))
            val query = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            val matches = packageManager.queryIntentActivities(query, PackageManager.ResolveInfoFlags.of(0L))
                .filter { it.activityInfo.exported && it.loadLabel(packageManager).toString().equals(label, true) }
                .distinctBy { it.activityInfo.packageName }
            require(matches.size == 1) { "Use the exact, unique app name shown in your launcher." }
            val app = matches.single().activityInfo
            return "${app.packageName}/${app.name}"
        }
        "openApp" -> {
            val component = requireNotNull(android.content.ComponentName.unflattenFromString(requireNotNull(call.argument<String>("component"))))
            Intent.makeMainActivity(component)
        }
        "alarm" -> {
            val minutes = requireNotNull(call.argument<Int>("value"))
            require(minutes in 0..1439)
            Intent(AlarmClock.ACTION_SET_ALARM).putExtra(AlarmClock.EXTRA_HOUR, minutes / 60)
                .putExtra(AlarmClock.EXTRA_MINUTES, minutes % 60)
        }
        "timer" -> {
            val seconds = requireNotNull(call.argument<Int>("value"))
            require(seconds in 1..86399)
            Intent(AlarmClock.ACTION_SET_TIMER).putExtra(AlarmClock.EXTRA_LENGTH, seconds)
        }
        else -> error("Unsupported action")
    }
    try {
        startActivity(intent)
    } catch (e: android.content.ActivityNotFoundException) {
        error("No compatible app found for this action.")
    }
    return if (call.method == "openApp") "App launch requested." else "Request sent. Check Clock to confirm or cancel."
}
