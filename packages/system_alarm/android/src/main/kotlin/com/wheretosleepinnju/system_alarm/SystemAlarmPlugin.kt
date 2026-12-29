package com.wheretosleepinnju.system_alarm

import android.Manifest
import android.app.Activity
import android.app.Application
import android.app.ActivityManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

/** Android implementation for the system_alarm channels. */
class SystemAlarmPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
    PluginRegistry.RequestPermissionsResultListener {

    private lateinit var applicationContext: Context
    private lateinit var methodChannel: MethodChannel
    private lateinit var eventsChannel: EventChannel
    private lateinit var environmentChannel: EventChannel
    private var activityBinding: ActivityPluginBinding? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var lifecycleApplication: Application? = null
    private var lifecycleCallbacks: Application.ActivityLifecycleCallbacks? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        methodChannel = MethodChannel(binding.binaryMessenger, "system_alarm/methods")
        eventsChannel = EventChannel(binding.binaryMessenger, "system_alarm/events")
        environmentChannel = EventChannel(binding.binaryMessenger, "system_alarm/environment")

        methodChannel.setMethodCallHandler(this)
        eventsChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                AlarmChannelBus.onListenEvents(applicationContext, events)
            }

            override fun onCancel(arguments: Any?) {
                AlarmChannelBus.endEvents()
            }
        })
        environmentChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                AlarmChannelBus.onListenEnvironment(applicationContext, events)
            }

            override fun onCancel(arguments: Any?) {
                AlarmChannelBus.endEnvironment()
            }
        })
        AlarmNotification.ensureChannel(applicationContext)
        reportForceStopIfAvailable(applicationContext)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel.setMethodCallHandler(null)
        eventsChannel.setStreamHandler(null)
        environmentChannel.setStreamHandler(null)
        AlarmChannelBus.endEvents()
        AlarmChannelBus.endEnvironment()
        detachLifecycleCallbacks()
        pendingPermissionResult?.error("plugin_detached", "Plugin detached before permission result", null)
        pendingPermissionResult = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addRequestPermissionsResultListener(this)
        attachLifecycleCallbacks(binding.activity)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding = null
        detachLifecycleCallbacks()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding = null
        detachLifecycleCallbacks()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "configure" -> configure(call, result)
                "capabilities" -> result.success(capabilities())
                "authorizations" -> result.success(authorizations())
                "requestAuthorization" -> requestAuthorization(call, result)
                "openSettings" -> openSettings(call, result)
                "schedule" -> result.success(schedule(call))
                "cancel" -> result.success(cancel(call))
                "scheduled" -> result.success(emptyList<Map<String, Any?>>())
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error("system_alarm_error", error.message ?: error.javaClass.simpleName, null)
        }
    }

    private fun configure(call: MethodCall, result: MethodChannel.Result) {
        val arguments = call.arguments as? Map<*, *>
        if (arguments == null) {
            configurationError(result, "$", "map", call.arguments)
            return
        }

        val androidOptions = arguments["android"] as? Map<*, *>
        if (androidOptions == null) {
            val actual = if (arguments.containsKey("android")) arguments["android"] else MISSING_VALUE
            configurationError(result, "android", "map", actual)
            return
        }
        if (!androidOptions.containsKey("showAsSystemNextAlarm")) {
            configurationError(result, "android.showAsSystemNextAlarm", "bool", MISSING_VALUE)
            return
        }
        val showAsSystemNextAlarm = androidOptions["showAsSystemNextAlarm"]
        if (showAsSystemNextAlarm !is Boolean) {
            configurationError(result, "android.showAsSystemNextAlarm", "bool", showAsSystemNextAlarm)
            return
        }
        val requireExact = androidOptions["requireExact"] ?: false
        if (requireExact !is Boolean) {
            configurationError(result, "android.requireExact", "bool", requireExact)
            return
        }
        if (!AlarmScheduler.configure(applicationContext, showAsSystemNextAlarm, requireExact)) {
            result.error(
                "configuration_persistence_failed",
                "Unable to persist Android system alarm options",
                mapOf("field" to "android.showAsSystemNextAlarm", "reason" to "commitFailed")
            )
            return
        }
        result.success(null)
    }

    private fun configurationError(
        result: MethodChannel.Result,
        field: String,
        expected: String,
        actualValue: Any?
    ) {
        val actual = when (actualValue) {
            MISSING_VALUE -> "missing"
            null -> "null"
            else -> actualValue.javaClass.simpleName
        }
        result.error(
            "invalid_configuration",
            "Invalid configure parameter",
            mapOf("field" to field, "expected" to expected, "actual" to actual)
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ): Boolean {
        if (requestCode != REQUEST_NOTIFICATIONS) return false
        val result = pendingPermissionResult
        pendingPermissionResult = null
        // An empty grantResults means the dialog was dismissed without a
        // decision; do not record that as "denied".
        val decided = grantResults.isNotEmpty()
        val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        if (decided) markNotificationsDecision(granted)
        if (granted) {
            applicationContext.getSharedPreferences(NATIVE_PREFS, Context.MODE_PRIVATE)
                .edit().putBoolean("known_notifications", true).commit()
            AlarmEventJournal.appendEnvironment(applicationContext, "permissionGranted")
        }
        result?.success(authorizationMap("notifications"))
        return true
    }

    private fun capabilities(): Map<String, Any?> = mapOf(
        "scheduler" to "system",
        "ringer" to "app",
        "canSnooze" to true,
        "canCustomSound" to true,
        "canFullScreen" to true,
        "canQuery" to false,
        "canCancel" to true,
        "canDetectFired" to true,
        "maxScheduled" to AlarmScheduler.MAX_SCHEDULED,
        "maxSoundLengthMillis" to null,
        "requiresWidgetExtension" to false,
        "requiresHostEntitlement" to false,
        "canDetectSilentSwitch" to false,
        "canDetectAlarmVolume" to false
    )

    private fun authorizations(): List<Map<String, Any?>> =
        listOf("exactAlarm", "fullScreenIntent", "notifications").map(::authorizationMap)

    private fun authorizationMap(kind: String): Map<String, Any?> {
        val status = when (kind) {
            "exactAlarm" -> if (AlarmScheduler.canScheduleExactAlarms(applicationContext)) "granted" else "unknown"
            "fullScreenIntent" -> if (canUseFullScreenIntent()) "granted" else "unknown"
            "notifications" -> notificationAuthorizationStatus()
            else -> "unknown"
        }
        return mapOf(
            "kind" to kind,
            "status" to status,
            "canRequest" to when (kind) {
                "exactAlarm" -> Build.VERSION.SDK_INT >= 31
                "fullScreenIntent" -> Build.VERSION.SDK_INT >= 34
                "notifications" -> Build.VERSION.SDK_INT >= 33
                else -> false
            },
            "hasSettingsPage" to when (kind) {
                "exactAlarm" -> Build.VERSION.SDK_INT >= 31
                "fullScreenIntent" -> Build.VERSION.SDK_INT >= 34
                "notifications" -> true
                else -> false
            }
        )
    }

    private fun requestAuthorization(call: MethodCall, result: MethodChannel.Result) {
        when (val kind = authorizationKind(call)) {
            "notifications" -> {
                if (Build.VERSION.SDK_INT < 33 || notificationAuthorizationStatus() == "granted") {
                    result.success(authorizationMap(kind))
                    return
                }
                val activity = activityBinding?.activity
                if (activity == null) {
                    launchSettings(notificationSettingsIntent())
                    result.success(authorizationMap(kind))
                    return
                }
                if (pendingPermissionResult != null) {
                    result.error("request_in_progress", "Notification permission request is already in progress", null)
                    return
                }
                pendingPermissionResult = result
                markNotificationsRequested()
                activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATIONS)
            }
            "exactAlarm" -> {
                if (Build.VERSION.SDK_INT >= 31 && !AlarmScheduler.canScheduleExactAlarms(applicationContext)) {
                    launchSettings(AlarmScheduler.exactSettingsIntent(applicationContext))
                }
                result.success(authorizationMap(kind))
            }
            "fullScreenIntent" -> {
                if (Build.VERSION.SDK_INT >= 34 && !canUseFullScreenIntent()) {
                    launchSettings(fullScreenSettingsIntent())
                }
                result.success(authorizationMap(kind))
            }
        }
    }

    private fun openSettings(call: MethodCall, result: MethodChannel.Result) {
        when (authorizationKind(call)) {
            "exactAlarm" -> launchSettings(AlarmScheduler.exactSettingsIntent(applicationContext))
            "fullScreenIntent" -> if (Build.VERSION.SDK_INT >= 34) launchSettings(fullScreenSettingsIntent())
            "notifications" -> launchSettings(notificationSettingsIntent())
        }
        result.success(null)
    }

    private fun authorizationKind(call: MethodCall): String {
        val arguments = call.arguments as? Map<*, *>
            ?: throw IllegalArgumentException("${call.method} requires a map")
        return when (arguments["kind"] as? String) {
            "exactAlarm" -> "exactAlarm"
            "fullScreenIntent" -> "fullScreenIntent"
            "notifications" -> "notifications"
            else -> throw IllegalArgumentException("Unsupported authorization kind: ${arguments["kind"]}")
        }
    }

    private fun schedule(call: MethodCall): Map<String, Any?> {
        val args = call.arguments as? Map<*, *>
            ?: return failedResult("", "invalidRequest")
        val request = args["request"] as? Map<*, *>
            ?: return failedResult("", "invalidRequest")
        val id = request["id"] as? String
            ?: return failedResult("", "invalidRequest")
        val fireAt = request["fireAtEpochMillis"] as? Number
            ?: return failedResult(id, "invalidRequest")
        val title = request["title"] as? String
            ?: return failedResult(id, "invalidRequest")
        val rawPayload = request["payload"] ?: emptyMap<String, Any?>()
        val payload = asStringMap(rawPayload)
            ?: return failedResult(id, "invalidRequest")
        if (!isPayloadValue(payload)) return failedResult(id, "invalidRequest")
        val rawBody = request["body"]
        if (rawBody != null && rawBody !is String) return failedResult(id, "invalidRequest")
        val rawSound = request["soundAsset"]
        if (rawSound != null && rawSound !is String) return failedResult(id, "invalidRequest")
        val rawSnooze = request["snoozeMillis"]
        val snoozeNumber = rawSnooze as? Number
        if (rawSnooze != null && snoozeNumber == null) return failedResult(id, "invalidRequest")
        val rawFullScreen = request["fullScreen"]
        if (rawFullScreen != null && rawFullScreen !is Boolean) return failedResult(id, "invalidRequest")
        val body = rawBody as? String
        val soundAsset = rawSound as? String
        val snoozeMillis = snoozeNumber?.toLong()
        val fullScreen = rawFullScreen as? Boolean ?: false
        val fireAtMillis = fireAt.toLong()

        if (!isFiniteNumber(fireAt) || fireAt.toDouble() != fireAtMillis.toDouble()) {
            return failedResult(id, "invalidRequest")
        }
        if (id.isBlank() || title.isBlank() || (snoozeNumber != null &&
                (snoozeNumber.toLong() <= 0 || !isFiniteNumber(snoozeNumber) ||
                    snoozeNumber.toDouble() != snoozeNumber.toLong().toDouble()))
        ) return failedResult(id, "invalidRequest")
        if (fireAtMillis <= System.currentTimeMillis()) return failedResult(id, "inThePast")

        val soundFallbackDetail = soundAsset?.let {
            AlarmCustomSoundAsset.preflightDiagnostic(applicationContext, it)
        }
        val record = NativeAlarmRecord(
            id = id,
            fireAtEpochMillis = fireAtMillis,
            title = title,
            body = body,
            soundAsset = soundAsset,
            soundFallback = soundFallbackDetail != null,
            soundFallbackDetail = soundFallbackDetail,
            snoozeMillis = snoozeMillis,
            fullScreen = fullScreen,
            payload = payload,
            showAsSystemNextAlarm = AlarmScheduler.configuredShowAsSystemNextAlarm(applicationContext),
            exact = false
        )
        val attempt = AlarmScheduler.schedule(applicationContext, record)
        if (!attempt.scheduled) {
            val reason = when (attempt.error) {
                "capacityReached" -> "capacityReached"
                "authorizationDenied" -> "authorizationDenied"
                else -> "platformError"
            }
            AlarmEventJournal.append(applicationContext, id, "error", "confirmed", payload, attempt.error)
            return failedResult(id, reason)
        }

        AlarmEventJournal.append(
            applicationContext,
            id,
            "scheduled",
            "confirmed",
            payload,
            soundFallbackDetail
        )
        val fullScreenUnavailable = fullScreen && !canUseFullScreenIntent()
        val reason = when {
            attempt.degraded -> "inexactFallback"
            soundFallbackDetail != null -> "soundFallback"
            fullScreenUnavailable -> "hostNotConfigured"
            else -> null
        }
        return resultMap(
            id = id,
            outcome = if (reason == null) "scheduled" else "degraded",
            scheduledAt = fireAtMillis,
            exact = attempt.exact,
            reason = reason,
            constraints = constraints(),
            platformId = AlarmScheduler.platformId(id)
        )
    }

    private fun cancel(call: MethodCall): Boolean {
        val args = call.arguments as? Map<*, *> ?: return false
        val id = args["id"] as? String ?: return false
        val record = AlarmDataStore.record(applicationContext, id)
        val cancelled = AlarmScheduler.cancel(applicationContext, id)
        if (cancelled && record != null) {
            AlarmRingingService.stopAlarm(applicationContext, id)
            (applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager)
                ?.cancel(AlarmNotification.notificationId(id))
            AlarmEventJournal.append(applicationContext, id, "cancelled", "confirmed", record.payload)
        }
        return cancelled
    }

    private fun failedResult(id: String, reason: String): Map<String, Any?> =
        resultMap(
            id = id,
            outcome = "notScheduled",
            scheduledAt = null,
            exact = false,
            reason = reason,
            constraints = constraints(),
            platformId = null
        )

    private fun resultMap(
        id: String,
        outcome: String,
        scheduledAt: Long?,
        exact: Boolean,
        reason: String?,
        constraints: List<Map<String, Any?>>,
        platformId: String?
    ): Map<String, Any?> = buildMap {
        put("id", id)
        put("outcome", outcome)
        put("scheduler", "system")
        put("ringer", "app")
        put("scheduledAtEpochMillis", scheduledAt)
        put("exact", exact)
        put("reason", reason)
        put("constraints", constraints)
        put("platformId", platformId)
    }

    private fun constraints(): List<Map<String, Any?>> {
        val notificationsGranted = notificationAuthorizationStatus() == "granted"
        val channelBlockReason = AlarmNotification.channelBlockReason(applicationContext)
        val notificationSatisfied = notificationsGranted && channelBlockReason == null
        val notificationDetail = when {
            !notificationsGranted -> "POST_NOTIFICATIONS is not granted; foreground service can still run"
            else -> channelBlockReason
        }
        return listOf(
            mapOf(
                "kind" to "timeZoneFollow",
                "detectable" to true,
                "satisfied" to false,
                "detail" to null
            ),
            mapOf(
                "kind" to "silentSwitch",
                "detectable" to false,
                "satisfied" to null,
                "detail" to null
            ),
            mapOf(
                "kind" to "channelMuted",
                "detectable" to true,
                "satisfied" to notificationSatisfied,
                "detail" to notificationDetail
            )
        )
    }

    private fun asStringMap(value: Any?): Map<String, Any?>? {
        val map = value as? Map<*, *> ?: return null
        val normalized = LinkedHashMap<String, Any?>()
        for ((key, nested) in map) {
            if (key !is String) return null
            normalized[key] = nested
        }
        return normalized
    }

    private fun isPayloadValue(value: Any?): Boolean = when (value) {
        null, is String, is Boolean -> true
        is Number -> isFiniteNumber(value)
        is Map<*, *> -> value.all { (key, nested) -> key is String && isPayloadValue(nested) }
        is Iterable<*> -> value.all(::isPayloadValue)
        is Array<*> -> value.all(::isPayloadValue)
        else -> false
    }

    private fun isFiniteNumber(value: Number): Boolean = when (value) {
        is Double -> value.isFinite()
        is Float -> value.isFinite()
        else -> true
    }

    private fun canUseFullScreenIntent(): Boolean {
        if (Build.VERSION.SDK_INT < 34) return true
        val manager = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return false
        return manager.canUseFullScreenIntent()
    }

    private fun notificationAuthorizationStatus(): String {
        if (Build.VERSION.SDK_INT < 33) return "granted"
        if (applicationContext.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) return "granted"

        // PackageManager.getPermissionFlags 是 @SystemApi，普通应用不可用。
        // 只能靠"我们是否已经发起过请求"来区分 denied / notDetermined；
        // 没发起过请求就当 unknown，不要猜成 denied。
        val prefs = applicationContext.getSharedPreferences(NATIVE_PREFS, Context.MODE_PRIVATE)
        val requested = prefs.getBoolean(KEY_NOTIFICATIONS_REQUESTED, false)
        val decision = prefs.getString(KEY_NOTIFICATIONS_DECISION, null)
        return when {
            decision == "denied" -> "denied"
            requested && decision == null -> "unknown"
            requested -> "notDetermined"
            else -> "unknown"
        }
    }

    private fun markNotificationsRequested() {
        applicationContext.getSharedPreferences(NATIVE_PREFS, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_NOTIFICATIONS_REQUESTED, true)
            .apply()
    }

    private fun markNotificationsDecision(granted: Boolean) {
        applicationContext.getSharedPreferences(NATIVE_PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_NOTIFICATIONS_DECISION, if (granted) "granted" else "denied")
            .apply()
    }

    private fun notificationSettingsIntent(): Intent =
        if (Build.VERSION.SDK_INT >= 26) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, applicationContext.packageName)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        } else {
            applicationSettingsIntent()
        }

    private fun fullScreenSettingsIntent(): Intent =
        Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT).apply {
            data = android.net.Uri.parse("package:${applicationContext.packageName}")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

    private fun applicationSettingsIntent(): Intent =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = android.net.Uri.parse("package:${applicationContext.packageName}")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

    private fun launchSettings(intent: Intent) {
        try {
            applicationContext.startActivity(intent)
        } catch (_: Exception) {
            applicationContext.startActivity(applicationSettingsIntent())
        }
    }

    private fun attachLifecycleCallbacks(activity: Activity) {
        detachLifecycleCallbacks()
        val app = activity.application
        val callbacks = object : Application.ActivityLifecycleCallbacks {
            override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = Unit
            override fun onActivityStarted(activity: Activity) = Unit
            override fun onActivityResumed(activity: Activity) {
                if (activity === activityBinding?.activity) refreshPermissionTransitions()
            }
            override fun onActivityPaused(activity: Activity) = Unit
            override fun onActivityStopped(activity: Activity) = Unit
            override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit
            override fun onActivityDestroyed(activity: Activity) = Unit
        }
        lifecycleApplication = app
        lifecycleCallbacks = callbacks
        app.registerActivityLifecycleCallbacks(callbacks)
    }

    private fun detachLifecycleCallbacks() {
        val app = lifecycleApplication
        val callbacks = lifecycleCallbacks
        if (app != null && callbacks != null) app.unregisterActivityLifecycleCallbacks(callbacks)
        lifecycleApplication = null
        lifecycleCallbacks = null
    }

    private fun refreshPermissionTransitions() {
        val prefs = applicationContext.getSharedPreferences("system_alarm_native_v1", Context.MODE_PRIVATE)
        val currentExact = AlarmScheduler.canScheduleExactAlarms(applicationContext)
        val currentFullScreen = canUseFullScreenIntent()
        val notificationStatus = notificationAuthorizationStatus()
        var revoked = false
        var exactRevoked = false
        var granted = false

        fun compare(key: String, current: Boolean): Boolean {
            val knownKey = "known_$key"
            val wasKnown = prefs.contains(knownKey)
            val previous = prefs.getBoolean(knownKey, false)
            if (wasKnown && previous && !current) {
                revoked = true
                if (key == "exact_alarm") exactRevoked = true
            }
            prefs.edit().putBoolean(knownKey, current).commit()
            return wasKnown && !previous && current
        }

        granted = compare("exact_alarm", currentExact) || granted
        granted = compare("full_screen_intent", currentFullScreen) || granted
        if (notificationStatus != "unknown") {
            granted = compare("notifications", notificationStatus == "granted") || granted
        }
        if (exactRevoked) {
            AlarmDataStore.records(applicationContext).forEach { record ->
                if (record.ringing) return@forEach
                val attempt = AlarmScheduler.schedule(applicationContext, record)
                if (!attempt.scheduled) {
                    AlarmEventJournal.append(
                        applicationContext,
                        record.id,
                        "error",
                        "confirmed",
                        record.payload,
                        attempt.error
                    )
                }
            }
        }
        if (revoked) {
            AlarmEventJournal.appendEnvironment(applicationContext, "permissionRevokedSuspected")
        }
        if (granted) AlarmEventJournal.appendEnvironment(applicationContext, "permissionGranted")
    }

    private fun reportForceStopIfAvailable(context: Context) {
        if (Build.VERSION.SDK_INT < 35) return
        try {
            val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return
            val forceStoppedStart = manager.getHistoricalProcessStartReasons(10).firstOrNull()
                ?.takeIf { it.wasForceStopped() } ?: return
            val timestamp = forceStoppedStart.startupTimestamps[
                android.app.ApplicationStartInfo.START_TIMESTAMP_LAUNCH
            ] ?: return
            val prefs = context.getSharedPreferences("system_alarm_native_v1", Context.MODE_PRIVATE)
            val processId = forceStoppedStart.pid
            val alreadyReported = prefs.getInt("force_stop_reported_pid", -1) == processId &&
                prefs.getLong("force_stop_reported_at", Long.MIN_VALUE) == timestamp
            if (!alreadyReported) {
                AlarmEventJournal.appendEnvironment(context, "forceStoppedSuspected")
                prefs.edit()
                    .putInt("force_stop_reported_pid", processId)
                    .putLong("force_stop_reported_at", timestamp)
                    .commit()
            }
        } catch (_: Exception) {
            // Best-effort signal only: inability to query must not infer a force-stop.
        }
    }

    companion object {
        private const val REQUEST_NOTIFICATIONS = 47_201
        private const val NATIVE_PREFS = "system_alarm_native_v1"
        private const val KEY_NOTIFICATIONS_REQUESTED = "notifications_requested"
        private const val KEY_NOTIFICATIONS_DECISION = "notifications_decision"
        private val MISSING_VALUE = Any()
    }
}
