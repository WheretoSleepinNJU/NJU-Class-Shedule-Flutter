package com.gdelataillade.alarm.models

import kotlin.time.Duration

/**
 * Minimal type retained for the vendored AudioService API.
 * The upstream serialized settings/wire model is intentionally not vendored.
 */
data class VolumeFadeStep(
    val time: Duration,
    val volume: Double
)
