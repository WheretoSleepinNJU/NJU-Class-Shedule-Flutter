package com.wheretosleepinnju.system_alarm

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.security.MessageDigest

internal object AlarmScheduler {
    const val FIRE_ACTION = "com.wheretosleepinnju.system_alarm.FIRE"
    const val MAX_SCHEDULED = 100
    private val operationLock = Any()
    private const val CONFIG_PREFS = "system_alarm_native_v1"
    private const val SHOW_AS_NEXT_ALARM_KEY = "option_show_as_system_next_alarm"

    fun configure(context: Context, showAsSystemNextAlarm: Boolean, requireExact: Boolean): Boolean = synchronized(operationLock) {
        context.applicationContext
            .getSharedPreferences(CONFIG_PREFS, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(SHOW_AS_NEXT_ALARM_KEY, showAsSystemNextAlarm)
            .putBoolean("requireExact", requireExact)
            .commit()
    }

    fun configuredShowAsSystemNextAlarm(context: Context): Boolean = synchronized(operationLock) {
        context.applicationContext
            .getSharedPreferences(CONFIG_PREFS, Context.MODE_PRIVATE)
            .getBoolean(SHOW_AS_NEXT_ALARM_KEY, true)
    }

    fun platformId(id: String): String =
        "systemalarm://" + URLEncoder.encode(id, StandardCharsets.UTF_8.name())

    fun pendingIntent(context: Context, id: String, noCreate: Boolean = false): PendingIntent? {
        val intent = Intent(context, AlarmFireReceiver::class.java).apply {
            action = FIRE_ACTION
            data = Uri.parse(platformId(id))
            putExtra(AlarmFireReceiver.EXTRA_ID, id)
        }
        var flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        if (noCreate) flags = PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getBroadcast(context, stableRequestCode(id), intent, flags)
    }

    fun stableRequestCode(id: String): Int {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(id.toByteArray(StandardCharsets.UTF_8))
        return ((digest[0].toInt() and 0x7f) shl 24) or
            ((digest[1].toInt() and 0xff) shl 16) or
            ((digest[2].toInt() and 0xff) shl 8) or
            (digest[3].toInt() and 0xff)
    }

    fun canScheduleExactAlarms(context: Context): Boolean {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return false
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.S || manager.canScheduleExactAlarms()
    }

    fun schedule(
        context: Context,
        record: NativeAlarmRecord,
        checkCapacity: Boolean = true
    ): AlarmScheduleAttempt = synchronized(operationLock) {
        scheduleLocked(context, record, checkCapacity)
    }

    private fun scheduleLocked(
        context: Context,
        record: NativeAlarmRecord,
        checkCapacity: Boolean
    ): AlarmScheduleAttempt {
        val appContext = context.applicationContext
        val manager = appContext.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            ?: return AlarmScheduleAttempt(false, false, "AlarmManager unavailable", false)
        val configuredRecord = record.copy(
            showAsSystemNextAlarm = configuredShowAsSystemNextAlarm(appContext)
        )

        if (checkCapacity) {
            val existing = AlarmDataStore.record(appContext, configuredRecord.id) != null
            if (!existing && AlarmDataStore.records(appContext).size >= MAX_SCHEDULED) {
                return AlarmScheduleAttempt(false, false, "capacityReached", true)
            }
        }

        val requireExact = appContext.getSharedPreferences(CONFIG_PREFS, Context.MODE_PRIVATE)
            .getBoolean("requireExact", false)
        val exactInitiallyAllowed = canScheduleExactAlarms(appContext)
        if (requireExact && !exactInitiallyAllowed) {
            return AlarmScheduleAttempt(false, false, "authorizationDenied", false)
        }
        val operation = pendingIntent(appContext, configuredRecord.id)
            ?: return AlarmScheduleAttempt(false, false, "PendingIntent unavailable", false)
        var exact = exactInitiallyAllowed
        var fallback = !exactInitiallyAllowed

        try {
            if (exact) {
                scheduleExact(manager, appContext, configuredRecord, operation)
            } else {
                scheduleInexact(manager, configuredRecord.fireAtEpochMillis, operation)
            }
        } catch (security: SecurityException) {
            if (requireExact) return AlarmScheduleAttempt(false, false, "authorizationDenied", false)
            // Permission may be revoked between canScheduleExactAlarms() and the call,
            // or an OEM may reject the API. Retry with a non-exact alarm, never claim exact.
            if (!exact) {
                return AlarmScheduleAttempt(false, false, security.message ?: "SecurityException", false)
            }
            exact = false
            fallback = true
            try {
                scheduleInexact(manager, configuredRecord.fireAtEpochMillis, operation)
            } catch (capacity: IllegalStateException) {
                return AlarmScheduleAttempt(false, false, "capacityReached", true)
            } catch (error: Exception) {
                return AlarmScheduleAttempt(false, false, error.message ?: error.javaClass.simpleName, false)
            }
        } catch (capacity: IllegalStateException) {
            return AlarmScheduleAttempt(false, false, "capacityReached", true)
        } catch (error: Exception) {
            return AlarmScheduleAttempt(false, false, error.message ?: error.javaClass.simpleName, false)
        }

        val persisted = configuredRecord.copy(exact = exact, ringing = false)
        if (!AlarmDataStore.saveRecord(appContext, persisted)) {
            manager.cancel(operation)
            operation.cancel()
            return AlarmScheduleAttempt(false, false, "native rebuild record commit failed", false)
        }
        return AlarmScheduleAttempt(true, exact, null, fallback)
    }

    fun cancel(context: Context, id: String): Boolean = synchronized(operationLock) {
        cancelLocked(context, id)
    }

    private fun cancelLocked(context: Context, id: String): Boolean {
        val appContext = context.applicationContext
        val manager = appContext.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            ?: return false
        val recordExisted = AlarmDataStore.record(appContext, id) != null
        val operation = pendingIntent(appContext, id, noCreate = true)
        // A fired and dismissed alarm already satisfies cancellation.
        if (!recordExisted && operation == null) return true
        if (operation != null) {
            manager.cancel(operation)
            operation.cancel()
        }
        if (!AlarmDataStore.removeRecord(appContext, id)) return false
        return true
    }

    fun rescheduleAfterRestore(context: Context, record: NativeAlarmRecord): AlarmScheduleAttempt {
        if (record.ringing) {
            cancel(context, record.id)
            AlarmEventJournal.append(
                context,
                record.id,
                "removed",
                "inferred",
                record.payload,
                "alarm was already ringing when the process was unavailable"
            )
            return AlarmScheduleAttempt(false, false, "inThePast", false)
        }
        if (record.fireAtEpochMillis <= System.currentTimeMillis()) {
            cancel(context, record.id)
            AlarmEventJournal.append(
                context,
                record.id,
                "removed",
                "inferred",
                record.payload,
                "expired while the device was unavailable"
            )
            return AlarmScheduleAttempt(false, false, "inThePast", false)
        }
        return schedule(context, record, checkCapacity = false)
    }

    fun exactSettingsIntent(context: Context): Intent =
        Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM).apply {
            data = Uri.parse("package:${context.packageName}")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

    private fun scheduleExact(
        manager: AlarmManager,
        context: Context,
        record: NativeAlarmRecord,
        operation: PendingIntent
    ) {
        if (record.showAsSystemNextAlarm) {
            val showIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)?.let {
                PendingIntent.getActivity(
                    context,
                    stableRequestCode("show:${record.id}"),
                    it,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            }
            val alarmClockInfo = AlarmManager.AlarmClockInfo(record.fireAtEpochMillis, showIntent)
            manager.setAlarmClock(alarmClockInfo, operation)
        } else {
            manager.setExactAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP,
                record.fireAtEpochMillis,
                operation
            )
        }
    }

    private fun scheduleInexact(manager: AlarmManager, fireAtEpochMillis: Long, operation: PendingIntent) {
        manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, fireAtEpochMillis, operation)
    }
}

internal data class AlarmScheduleAttempt(
    val scheduled: Boolean,
    val exact: Boolean,
    val error: String?,
    val degraded: Boolean
)
