package com.wheretosleepinnju.system_alarm

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder
import java.nio.charset.StandardCharsets

internal data class NativeAlarmRecord(
    val id: String,
    val fireAtEpochMillis: Long,
    val title: String,
    val body: String?,
    val soundAsset: String?,
    val soundFallback: Boolean = false,
    val soundFallbackDetail: String? = null,
    val snoozeMillis: Long?,
    val fullScreen: Boolean,
    val payload: Map<String, Any?>,
    val showAsSystemNextAlarm: Boolean,
    val exact: Boolean,
    val ringing: Boolean = false
)

/**
 * The native rebuild record and event journal are deliberately independent of Flutter/Dart.
 * SharedPreferences.commit() is used at the API boundary so success is not reported before
 * the record or journal entry is durable.
 */
internal object AlarmDataStore {
    private const val TAG = "SystemAlarmStore"
    private const val PREFS = "system_alarm_native_v1"
    private const val RECORD_PREFIX = "record:"
    private const val EVENTS_KEY = "event_journal"
    private const val ENVIRONMENT_KEY = "environment_journal"
    private val lock = Any()

    private fun preferences(context: Context): SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun records(context: Context): List<NativeAlarmRecord> = synchronized(lock) {
        preferences(context).all.entries
            .asSequence()
            .filter { it.key.startsWith(RECORD_PREFIX) }
            .mapNotNull { entry ->
                (entry.value as? String)?.let { decodeRecord(it) }
            }
            .toList()
    }

    fun record(context: Context, id: String): NativeAlarmRecord? = synchronized(lock) {
        val value = preferences(context).getString(recordKey(id), null) ?: return null
        decodeRecord(value)
    }

    fun saveRecord(context: Context, record: NativeAlarmRecord): Boolean = synchronized(lock) {
        preferences(context).edit()
            .putString(recordKey(record.id), encodeRecord(record).toString())
            .commit()
    }

    fun removeRecord(context: Context, id: String): Boolean = synchronized(lock) {
        preferences(context).edit().remove(recordKey(id)).commit()
    }

    fun markRinging(context: Context, id: String): NativeAlarmRecord? = synchronized(lock) {
        val current = record(context, id) ?: return null
        val updated = current.copy(ringing = true)
        if (!saveRecord(context, updated)) {
            Log.e(TAG, "Failed to commit ringing state for alarm $id")
        }
        updated
    }

    fun appendEvent(context: Context, event: Map<String, Any?>): Boolean {
        val json = JSONObject()
        event.forEach { (key, value) -> json.put(key, anyToJson(value)) }
        return appendJournal(context, EVENTS_KEY, json)
    }

    fun appendEnvironment(context: Context, kind: String): Boolean =
        appendJournal(context, ENVIRONMENT_KEY, JSONObject().put("kind", kind))

    fun drainEvents(context: Context): List<Map<String, Any?>> =
        drainJournal(context, EVENTS_KEY).mapNotNull { json ->
            jsonObjectToMap(json)
        }

    fun drainEnvironment(context: Context): List<String> =
        drainJournal(context, ENVIRONMENT_KEY).mapNotNull { it.optString("kind").takeIf(String::isNotEmpty) }

    private fun appendJournal(context: Context, key: String, item: JSONObject): Boolean =
        synchronized(lock) {
            val prefs = preferences(context)
            val entries = readJournal(prefs.getString(key, null))
            entries.put(item)
            prefs.edit().putString(key, entries.toString()).commit()
        }

    private fun drainJournal(context: Context, key: String): List<JSONObject> = synchronized(lock) {
        val prefs = preferences(context)
        val entries = readJournal(prefs.getString(key, null))
        val result = (0 until entries.length()).mapNotNull { entries.optJSONObject(it) }
        prefs.edit().remove(key).commit()
        result
    }

    private fun readJournal(serialized: String?): JSONArray = try {
        if (serialized.isNullOrBlank()) JSONArray() else JSONArray(serialized)
    } catch (error: Exception) {
        Log.e(TAG, "Discarding unreadable native journal", error)
        JSONArray()
    }

    private fun encodeRecord(record: NativeAlarmRecord): JSONObject =
        JSONObject()
            .put("id", record.id)
            .put("fireAtEpochMillis", record.fireAtEpochMillis)
            .put("title", record.title)
            .put("body", record.body ?: JSONObject.NULL)
            .put("soundAsset", record.soundAsset ?: JSONObject.NULL)
            .put("soundFallback", record.soundFallback)
            .put("soundFallbackDetail", record.soundFallbackDetail ?: JSONObject.NULL)
            .put("snoozeMillis", record.snoozeMillis ?: JSONObject.NULL)
            .put("fullScreen", record.fullScreen)
            .put("payload", anyToJson(record.payload))
            .put("showAsSystemNextAlarm", record.showAsSystemNextAlarm)
            .put("exact", record.exact)
            .put("ringing", record.ringing)

    private fun decodeRecord(serialized: String): NativeAlarmRecord? = try {
        val json = JSONObject(serialized)
        NativeAlarmRecord(
            id = json.getString("id"),
            fireAtEpochMillis = json.getLong("fireAtEpochMillis"),
            title = json.getString("title"),
            body = json.optNullableString("body"),
            soundAsset = json.optNullableString("soundAsset"),
            soundFallback = json.optBoolean("soundFallback", false),
            soundFallbackDetail = json.optNullableString("soundFallbackDetail"),
            snoozeMillis = json.optNullableLong("snoozeMillis"),
            fullScreen = json.optBoolean("fullScreen", false),
            payload = jsonObjectToMap(json.optJSONObject("payload") ?: JSONObject()),
            showAsSystemNextAlarm = json.optBoolean("showAsSystemNextAlarm", true),
            exact = json.optBoolean("exact", false),
            ringing = json.optBoolean("ringing", false)
        )
    } catch (error: Exception) {
        Log.e(TAG, "Discarding unreadable native alarm record", error)
        null
    }

    private fun JSONObject.optNullableString(key: String): String? {
        val value = opt(key)
        return if (value == null || value === JSONObject.NULL) null else value.toString()
    }

    private fun JSONObject.optNullableLong(key: String): Long? {
        val value = opt(key)
        return if (value == null || value === JSONObject.NULL) null else (value as? Number)?.toLong()
    }

    private fun recordKey(id: String): String =
        RECORD_PREFIX + URLEncoder.encode(id, StandardCharsets.UTF_8.name())

    private fun anyToJson(value: Any?): Any = when (value) {
        null -> JSONObject.NULL
        is Map<*, *> -> {
            val result = JSONObject()
            value.forEach { (key, nested) ->
                require(key is String) { "payload map keys must be strings" }
                result.put(key, anyToJson(nested))
            }
            result
        }
        is Iterable<*> -> JSONArray().also { result ->
            value.forEach { result.put(anyToJson(it)) }
        }
        is Array<*> -> JSONArray().also { result ->
            value.forEach { result.put(anyToJson(it)) }
        }
        is String, is Number, is Boolean -> value
        else -> throw IllegalArgumentException("Unsupported JSON payload value: ${value::class.java.name}")
    }

    private fun jsonObjectToMap(json: JSONObject): Map<String, Any?> =
        json.keys().asSequence().associateWith { key -> jsonToAny(json.opt(key)) }

    private fun jsonToAny(value: Any?): Any? = when (value) {
        null, JSONObject.NULL -> null
        is JSONObject -> jsonObjectToMap(value)
        is JSONArray -> (0 until value.length()).map { jsonToAny(value.opt(it)) }
        else -> value
    }
}
