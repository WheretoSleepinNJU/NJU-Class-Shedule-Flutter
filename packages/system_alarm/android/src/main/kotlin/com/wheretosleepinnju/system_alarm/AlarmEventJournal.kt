package com.wheretosleepinnju.system_alarm

import android.util.Log
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

internal object AlarmEventJournal {
    fun append(
        context: android.content.Context,
        id: String,
        kind: String,
        reliability: String,
        payload: Map<String, Any?> = emptyMap(),
        message: String? = null
    ) {
        val event = linkedMapOf<String, Any?>(
            "id" to id,
            "kind" to kind,
            "reliability" to reliability,
            "atEpochMillis" to System.currentTimeMillis(),
            "payload" to payload
        )
        event["message"] = message
        if (!AlarmDataStore.appendEvent(context, event)) {
            Log.e(TAG, "Failed to commit event journal entry: $id/$kind")
        }
        AlarmChannelBus.publishEvent(event)
    }

    fun appendEnvironment(context: android.content.Context, kind: String) {
        if (!AlarmDataStore.appendEnvironment(context, kind)) {
            Log.e(TAG, "Failed to commit environment journal entry: $kind")
        }
        AlarmChannelBus.publishEnvironment(kind)
    }

    private const val TAG = "SystemAlarmEvents"
}

/**
 * Keeps a strict replay-before-live boundary when the Dart EventChannel listens.
 * The durable journal is drained on listen; live events arriving during replay are buffered.
 */
internal object AlarmChannelBus {
    private val lock = Any()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var environmentSink: EventChannel.EventSink? = null
    private var replayingEvents = false
    private var replayingEnvironment = false
    private val pendingEvents = mutableListOf<Map<String, Any?>>()
    private val pendingEnvironment = mutableListOf<String>()

    fun onListenEvents(context: android.content.Context, sink: EventChannel.EventSink) {
        synchronized(lock) {
            eventSink = sink
            replayingEvents = true
            pendingEvents.clear()
            AlarmDataStore.drainEvents(context).forEach(sink::success)
            replayingEvents = false
            pendingEvents.toList().forEach(sink::success)
            pendingEvents.clear()
        }
    }

    fun onListenEnvironment(context: android.content.Context, sink: EventChannel.EventSink) {
        synchronized(lock) {
            environmentSink = sink
            replayingEnvironment = true
            pendingEnvironment.clear()
            AlarmDataStore.drainEnvironment(context).forEach(sink::success)
            replayingEnvironment = false
            pendingEnvironment.toList().forEach(sink::success)
            pendingEnvironment.clear()
        }
    }

    fun endEvents() = synchronized(lock) {
        eventSink = null
        pendingEvents.clear()
    }

    fun endEnvironment() = synchronized(lock) {
        environmentSink = null
        pendingEnvironment.clear()
    }

    fun publishEvent(event: Map<String, Any?>) = synchronized(lock) {
        if (replayingEvents) {
            pendingEvents.add(event)
        } else {
            val sink = eventSink
            if (sink != null) {
                mainHandler.post {
                    synchronized(lock) {
                        if (eventSink === sink) sink.success(event)
                    }
                }
            }
        }
    }

    fun publishEnvironment(kind: String) = synchronized(lock) {
        if (replayingEnvironment) {
            pendingEnvironment.add(kind)
        } else {
            val sink = environmentSink
            if (sink != null) {
                mainHandler.post {
                    synchronized(lock) {
                        if (environmentSink === sink) sink.success(kind)
                    }
                }
            }
        }
    }
}
