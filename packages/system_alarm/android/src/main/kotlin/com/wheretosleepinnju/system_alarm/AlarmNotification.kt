package com.wheretosleepinnju.system_alarm

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import java.net.URLEncoder
import java.nio.charset.StandardCharsets

internal object AlarmNotification {
    const val CHANNEL_ID = "system_alarm_ringing"
    const val CHANNEL_NAME = "Alarms"

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, CHANNEL_NAME, NotificationManager.IMPORTANCE_HIGH).apply {
                description = "System alarm ringing notifications"
                setSound(null, null)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
        )
    }

    fun channelBlockReason(context: Context): String? {
        if (Build.VERSION.SDK_INT < 26) return null
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return "NotificationManager unavailable"
        if (!manager.areNotificationsEnabled()) return "app notifications are disabled"
        val channel = manager.getNotificationChannel(CHANNEL_ID)
            ?: return "alarm notification channel is unavailable"
        if (channel.importance == NotificationManager.IMPORTANCE_NONE) {
            return "alarm notification channel is blocked"
        }
        return null
    }

    fun notificationId(id: String): Int = AlarmScheduler.stableRequestCode("notification:$id")

    fun build(context: Context, record: NativeAlarmRecord): Notification {
        ensureChannel(context)
        val activityIntent = Intent(context, AlarmRingingActivity::class.java).apply {
            action = AlarmRingingActivity.ACTION_SHOW_RINGING
            data = Uri.parse("systemalarm://ringing/" + URLEncoder.encode(idToken(record.id), StandardCharsets.UTF_8.name()))
            putExtra(AlarmActionReceiver.EXTRA_ID, record.id)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val activityPendingIntent = PendingIntent.getActivity(
            context,
            AlarmScheduler.stableRequestCode("activity:${record.id}"),
            activityIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val stopPendingIntent = actionPendingIntent(context, record.id, AlarmActionReceiver.ACTION_STOP)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }

        builder
            .setSmallIcon(context.applicationInfo.icon.takeIf { it != 0 } ?: android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle(record.title)
            .setContentText(record.body ?: "")
            .setStyle(Notification.BigTextStyle().bigText(record.body ?: ""))
            .setCategory(Notification.CATEGORY_ALARM)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setAutoCancel(false)
            .setContentIntent(activityPendingIntent)
            .setDeleteIntent(stopPendingIntent)
            .setPriority(Notification.PRIORITY_MAX)
            .addAction(
                Notification.Action.Builder(0, "Stop", stopPendingIntent).build()
            )

        if (record.snoozeMillis != null) {
            builder.addAction(
                Notification.Action.Builder(
                    0,
                    "Snooze",
                    actionPendingIntent(context, record.id, AlarmActionReceiver.ACTION_SNOOZE)
                ).build()
            )
        }

        if (record.fullScreen && canUseFullScreenIntent(context)) {
            builder.setFullScreenIntent(activityPendingIntent, true)
        }
        return builder.build()
    }

    fun actionPendingIntent(context: Context, id: String, action: String): PendingIntent {
        val intent = Intent(context, AlarmActionReceiver::class.java).apply {
            this.action = action
            data = Uri.parse("systemalarm://action/$action/" + URLEncoder.encode(idToken(id), StandardCharsets.UTF_8.name()))
            putExtra(AlarmActionReceiver.EXTRA_ID, id)
        }
        return PendingIntent.getBroadcast(
            context,
            AlarmScheduler.stableRequestCode("$action:$id"),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun canUseFullScreenIntent(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 34) return true
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return false
        return manager.canUseFullScreenIntent()
    }

    private fun idToken(id: String): String = id
}
