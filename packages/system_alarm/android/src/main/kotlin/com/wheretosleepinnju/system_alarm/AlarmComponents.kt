package com.wheretosleepinnju.system_alarm

import android.app.Activity
import android.app.NotificationManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import com.gdelataillade.alarm.services.AudioService

class AlarmFireReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra(EXTRA_ID) ?: return
        val record = AlarmDataStore.markRinging(context, id) ?: return

        AlarmEventJournal.append(context, id, "fired", "confirmed", record.payload)
        val serviceIntent = Intent(context, AlarmRingingService::class.java).apply {
            action = AlarmRingingService.ACTION_START
            putExtra(EXTRA_ID, id)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(serviceIntent)
            } else {
                context.startService(serviceIntent)
            }
        } catch (error: Exception) {
            AlarmEventJournal.append(context, id, "error", "confirmed", record.payload, error.message)
        }
    }

    companion object {
        const val EXTRA_ID = "system_alarm_id"
    }
}

class AlarmActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra(EXTRA_ID) ?: return
        when (intent.action) {
            ACTION_STOP -> stop(context, id)
            ACTION_SNOOZE -> snooze(context, id)
        }
    }

    private fun stop(context: Context, id: String) {
        val record = AlarmDataStore.record(context, id)
        if (record != null) {
            AlarmScheduler.cancel(context, id)
            AlarmEventJournal.append(context, id, "stopped", "confirmed", record.payload)
        }
        val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        notificationManager?.cancel(AlarmNotification.notificationId(id))
        AlarmRingingService.stopAlarm(context, id)
    }

    private fun snooze(context: Context, id: String) {
        val record = AlarmDataStore.record(context, id) ?: return
        val snoozeMillis = record.snoozeMillis
        if (snoozeMillis == null || snoozeMillis <= 0) {
            AlarmEventJournal.append(context, id, "error", "confirmed", record.payload, "snooze is not configured")
            return
        }

        AlarmScheduler.cancel(context, id)
        val snoozed = record.copy(
            fireAtEpochMillis = System.currentTimeMillis() + snoozeMillis,
            exact = false
        )
        val attempt = AlarmScheduler.schedule(context, snoozed)
        if (attempt.scheduled) {
            AlarmEventJournal.append(context, id, "snoozed", "confirmed", record.payload)
        } else {
            AlarmEventJournal.append(context, id, "error", "confirmed", record.payload, attempt.error)
        }
        val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        notificationManager?.cancel(AlarmNotification.notificationId(id))
        AlarmRingingService.stopAlarm(context, id)
    }

    companion object {
        const val EXTRA_ID = AlarmFireReceiver.EXTRA_ID
        const val ACTION_STOP = "com.wheretosleepinnju.system_alarm.STOP"
        const val ACTION_SNOOZE = "com.wheretosleepinnju.system_alarm.SNOOZE"
    }
}

class AlarmEnvironmentReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val environmentKind = when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED -> "bootCompleted"
            Intent.ACTION_TIMEZONE_CHANGED -> "timeZoneChanged"
            Intent.ACTION_TIME_CHANGED -> "timeChanged"
            Intent.ACTION_MY_PACKAGE_REPLACED -> "packageReplaced"
            AlarmManagerAction.EXACT_PERMISSION_GRANTED -> "permissionGranted"
            else -> return
        }
        val pendingResult = goAsync()
        Thread({
            try {
                if (intent.action == AlarmManagerAction.EXACT_PERMISSION_GRANTED) {
                    context.getSharedPreferences("system_alarm_native_v1", Context.MODE_PRIVATE)
                        .edit()
                        .putBoolean("known_exact_alarm", AlarmScheduler.canScheduleExactAlarms(context))
                        .commit()
                }
                // Re-arm native records only; never start the mediaPlayback service from boot.
                AlarmDataStore.records(context).forEach { record ->
                    val isBootOrPackageUpdate = intent.action == Intent.ACTION_BOOT_COMPLETED ||
                        intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
                    if (record.ringing && !isBootOrPackageUpdate) return@forEach
                    val attempt = AlarmScheduler.rescheduleAfterRestore(context, record)
                    if (!attempt.scheduled && attempt.error != "inThePast") {
                        AlarmEventJournal.append(
                            context,
                            record.id,
                            "error",
                            "confirmed",
                            record.payload,
                            attempt.error
                        )
                    }
                }
                AlarmEventJournal.appendEnvironment(context, environmentKind)
            } finally {
                pendingResult.finish()
            }
        }, "system-alarm-restore").start()
    }
}

private object AlarmManagerAction {
    const val EXACT_PERMISSION_GRANTED =
        "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED"
}

class AlarmRingingService : Service() {
    private var audioService: AudioService? = null
    private var customSoundPlayer: AlarmCustomSoundPlayer? = null
    private val activeIds = mutableSetOf<String>()

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    override fun onBind(intent: Intent?): android.os.IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val id = intent?.getStringExtra(AlarmFireReceiver.EXTRA_ID)
        if (id.isNullOrBlank()) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        val record = AlarmDataStore.record(this, id)
        if (record == null) {
            stopSelf(startId)
            return START_NOT_STICKY
        }

        try {
            val notification = AlarmNotification.build(this, record)
            val notificationId = AlarmNotification.notificationId(id)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    notificationId,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                )
            } else {
                startForeground(notificationId, notification)
            }
        } catch (error: Exception) {
            AlarmEventJournal.append(this, id, "error", "confirmed", record.payload, error.message)
            stopSelf(startId)
            return START_NOT_STICKY
        }

        AlarmEventJournal.append(this, id, "alerting", "confirmed", record.payload)
        val playerId = AlarmNotification.notificationId(id)
        activeIds.add(id)
        val runtimeSoundError = if (record.soundAsset != null && !record.soundFallback) {
            (customSoundPlayer ?: AlarmCustomSoundPlayer(applicationContext).also {
                customSoundPlayer = it
            }).start(playerId, record.soundAsset) { diagnostic ->
                fallbackAfterCustomSoundError(id, playerId, record, diagnostic)
            }
        } else {
            null
        }

        if (runtimeSoundError != null || record.soundAsset == null || record.soundFallback) {
            playSystemDefault(id, playerId)
            if (runtimeSoundError != null) {
                AlarmEventJournal.append(
                    this,
                    id,
                    "error",
                    "confirmed",
                    record.payload,
                    "$runtimeSoundError; playbackFallback=systemDefault"
                )
            }
        }
        return START_NOT_STICKY
    }

    private fun fallbackAfterCustomSoundError(
        id: String,
        playerId: Int,
        record: NativeAlarmRecord,
        diagnostic: String
    ) {
        if (id !in activeIds) return
        playSystemDefault(id, playerId)
        AlarmEventJournal.append(
            this,
            id,
            "error",
            "confirmed",
            record.payload,
            "$diagnostic; playbackFallback=systemDefault"
        )
    }

    private fun playSystemDefault(id: String, playerId: Int) {
        val player = audioService ?: AudioService(applicationContext).also { audioService = it }
        player.playAudio(
            id = playerId,
            filePath = null,
            loopAudio = true,
            fadeDuration = null,
            fadeSteps = emptyList(),
            preferConnectedAudioDevice = false
        )
        if (playerId !in player.getPlayingMediaPlayersIds()) {
            AlarmEventJournal.append(
                this,
                id,
                "error",
                "confirmed",
                message = "systemDefault alarm audio playback failed"
            )
        }
    }

    override fun onDestroy() {
        audioService?.cleanUp()
        audioService = null
        customSoundPlayer?.stopAll()
        customSoundPlayer = null
        activeIds.clear()
        if (instance === this) instance = null
        super.onDestroy()
    }

    private fun stopOneAlarm(id: String) {
        val playerId = AlarmNotification.notificationId(id)
        activeIds.remove(id)
        audioService?.stopAudio(playerId)
        customSoundPlayer?.stop(playerId)
        if (activeIds.isEmpty()) {
            stopForeground(true)
            stopSelf()
        }
    }

    companion object {
        const val ACTION_START = "com.wheretosleepinnju.system_alarm.START_RINGING"
        @Volatile
        private var instance: AlarmRingingService? = null

        fun stopAlarm(context: Context, id: String) {
            val running = instance
            if (running != null) {
                running.stopOneAlarm(id)
            } else {
                context.stopService(Intent(context, AlarmRingingService::class.java))
            }
        }
    }
}

class AlarmRingingActivity : Activity() {
    private var id: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        configureLockScreen()
        render(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        render(intent)
    }

    private fun configureLockScreen() {
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                    WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
            )
        }
    }

    private fun render(intent: Intent?) {
        val alarmId = intent?.getStringExtra(AlarmFireReceiver.EXTRA_ID) ?: return
        id = alarmId
        val record = AlarmDataStore.record(this, alarmId)
        val title = record?.title ?: intent?.getStringExtra("title").orEmpty()
        val body = record?.body.orEmpty()
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(32, 32, 32, 32)
        }
        root.addView(TextView(this).apply {
            text = title
            textSize = 28f
            gravity = Gravity.CENTER
        })
        if (body.isNotEmpty()) {
            root.addView(TextView(this).apply {
                text = body
                textSize = 18f
                gravity = Gravity.CENTER
                setPadding(0, 20, 0, 20)
            })
        }
        record?.snoozeMillis?.let {
            root.addView(Button(this).apply {
                text = "Snooze"
                setOnClickListener {
                    sendAction(alarmId, AlarmActionReceiver.ACTION_SNOOZE)
                    finish()
                }
            })
        }
        root.addView(Button(this).apply {
            text = "Stop"
            setOnClickListener {
                sendAction(alarmId, AlarmActionReceiver.ACTION_STOP)
                finish()
            }
        })
        setContentView(root)
    }

    private fun sendAction(alarmId: String, action: String) {
        sendBroadcast(
            Intent(this, AlarmActionReceiver::class.java).apply {
                this.action = action
                putExtra(AlarmActionReceiver.EXTRA_ID, alarmId)
            }
        )
    }

    companion object {
        const val ACTION_SHOW_RINGING = "com.wheretosleepinnju.system_alarm.SHOW_RINGING"
    }
}
