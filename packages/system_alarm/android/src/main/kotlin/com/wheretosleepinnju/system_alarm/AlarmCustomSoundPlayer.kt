package com.wheretosleepinnju.system_alarm

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import java.io.File

/**
 * Resolves the same Flutter asset / app_flutter / absolute-path forms accepted by the
 * vendored AudioService. A successful preflight only proves that the resource can be
 * opened; codec and device playback failures are still handled at fire time.
 */
internal object AlarmCustomSoundAsset {
    fun preflightDiagnostic(context: Context, asset: String): String? {
        return try {
            when {
                asset.startsWith("assets/") -> {
                    context.assets.openFd("flutter_assets/$asset").use { }
                }
                else -> {
                    val file = resolveFile(context, asset)
                    if (!file.isFile) {
                        return "soundAsset=$asset; file not found: ${file.absolutePath}"
                    }
                    if (!file.canRead()) {
                        return "soundAsset=$asset; file is not readable: ${file.absolutePath}"
                    }
                }
            }
            null
        } catch (error: Exception) {
            "soundAsset=$asset; ${error.javaClass.simpleName}: ${error.message ?: "no detail"}"
        }
    }

    fun resolveFile(context: Context, asset: String): File {
        if (asset.startsWith("/")) return File(asset)
        val base = context.filesDir.parentFile?.resolve("app_flutter")
            ?: File(context.filesDir, "app_flutter")
        return File(base, asset)
    }
}

/** Custom asset player; the vendored AudioService remains the system-default fallback. */
internal class AlarmCustomSoundPlayer(private val context: Context) {
    private val players = mutableMapOf<Int, MediaPlayer>()

    fun start(playerId: Int, asset: String, onRuntimeError: (String) -> Unit): String? {
        stop(playerId)
        val player = MediaPlayer()
        try {
            if (asset.startsWith("assets/")) {
                context.assets.openFd("flutter_assets/$asset").use { descriptor ->
                    player.setDataSource(
                        descriptor.fileDescriptor,
                        descriptor.startOffset,
                        descriptor.length
                    )
                }
            } else {
                player.setDataSource(AlarmCustomSoundAsset.resolveFile(context, asset).absolutePath)
            }
            player.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            )
            player.setOnErrorListener { _, what, extra ->
                val diagnostic = "soundAsset=$asset; MediaPlayer error what=$what extra=$extra"
                stop(playerId)
                onRuntimeError(diagnostic)
                true
            }
            player.isLooping = true
            player.prepare()
            players[playerId] = player
            player.start()
            return null
        } catch (error: Exception) {
            players.remove(playerId)
            runCatching { player.release() }
            return "soundAsset=$asset; ${error.javaClass.simpleName}: ${error.message ?: "no detail"}"
        }
    }

    fun stop(playerId: Int) {
        val player = players.remove(playerId) ?: return
        runCatching {
            if (player.isPlaying) player.stop()
        }
        runCatching { player.release() }
    }

    fun stopAll() {
        players.keys.toList().forEach(::stop)
    }
}
