package com.mystyle.purelive

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.View
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/**
 * Native Media3/ExoPlayer engine rendered through a PlatformView whose
 * PlayerView owns a real SurfaceView. Frames never pass through a Flutter
 * Texture, so the legacy SurfaceTexture abandonment that blacked out the
 * fvp engine after occlusion/backgrounding cannot happen here: Android
 * recreates the SurfaceView surface and ExoPlayer re-attaches to it.
 */
class NativeMedia3PlayerPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    companion object {
        const val VIEW_TYPE = "pure_live/native_media3"
        private const val METHOD_CHANNEL = "pure_live/native_media3"
        private const val EVENT_CHANNEL = "pure_live/native_media3_events"
    }

    private var context: Context? = null
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val players = HashMap<Int, NativePlayer>()
    private var nextId = 1

    inner class NativePlayer(val id: Int) {
        val player: ExoPlayer = buildPlayer()
        var view: PlayerView? = null
        var fit: Int = AspectRatioFrameLayout.RESIZE_MODE_FIT
        private var lastUrl: String? = null
        private var lastHeaders: Map<String, String> = emptyMap()
        private var lastAudioOnly: Boolean = false
        private var frameCount = 0
        private var lastFrameEmitMs = 0L

        private fun buildPlayer(): ExoPlayer {
            // minBuffer must cover the HLS live target offset (10s) or the
            // player can never hold its live-edge distance; the old
            // 2s/12s/1s/1.5s budget resumed on a near-empty buffer, so one
            // network dip became a stall-play-stall cycle. Resume only
            // after 5s is buffered again.
            val loadControl = DefaultLoadControl.Builder()
                .setBufferDurationsMs(15000, 50000, 2500, 5000)
                .setPrioritizeTimeOverSizeThresholds(true)
                .build()
            val exo = ExoPlayer.Builder(context!!)
                .setLoadControl(loadControl)
                .build()
            // Per-frame heartbeat (throttled to 1/s) for the manager's
            // video-frame stall watchdog; first-frame alone would look stalled.
            exo.setVideoFrameMetadataListener { _, _, _, _ ->
                val now = android.os.SystemClock.elapsedRealtime()
                if (now - lastFrameEmitMs >= 1000) {
                    lastFrameEmitMs = now
                    frameCount++
                    emit("frame", mapOf("count" to frameCount))
                }
            }
            exo.addListener(object : Player.Listener {
                override fun onPlaybackStateChanged(state: Int) {
                    val name = when (state) {
                        Player.STATE_BUFFERING -> "buffering"
                        Player.STATE_READY -> "ready"
                        Player.STATE_ENDED -> "ended"
                        else -> "idle"
                    }
                    emit("state", mapOf("state" to name))
                    if (state == Player.STATE_READY) {
                        emit("loading", mapOf("loading" to false))
                    }
                }

                override fun onIsPlayingChanged(isPlaying: Boolean) {
                    emit("playing", mapOf("playing" to isPlaying))
                    if (isPlaying) emit("loading", mapOf("loading" to false))
                }

                override fun onPlayerError(error: PlaybackException) {
                    emit(
                        "error",
                        mapOf(
                            "message" to (error.message ?: "Media3 playback error"),
                            "code" to error.errorCodeName,
                        ),
                    )
                }

                override fun onVideoSizeChanged(videoSize: VideoSize) {
                    if (videoSize.width > 0 && videoSize.height > 0) {
                        emit(
                            "size",
                            mapOf("width" to videoSize.width, "height" to videoSize.height),
                        )
                    }
                }

                override fun onRenderedFirstFrame() {
                    frameCount++
                    emit("frame", mapOf("count" to frameCount))
                }
            })
            return exo
        }

        fun emit(type: String, data: Map<String, Any>) {
            val payload = HashMap<String, Any>(data)
            payload["id"] = id
            payload["type"] = type
            mainHandler.post { eventSink?.success(payload) }
        }

        fun setDataSource(url: String, headers: Map<String, String>, audioOnly: Boolean) {
            lastUrl = url
            lastHeaders = headers
            lastAudioOnly = audioOnly
            val httpFactory = DefaultHttpDataSource.Factory()
                .setAllowCrossProtocolRedirects(true)
                .setConnectTimeoutMs(5000)
                // 8s read timeout stays inside the manager's 12s buffering
                // watchdog, so a dead segment fails (and retries below)
                // before the whole stream is torn down and reopened.
                .setReadTimeoutMs(8000)
            val userAgent = headers.entries.firstOrNull {
                it.key.equals("User-Agent", ignoreCase = true)
            }?.value
            if (!userAgent.isNullOrBlank()) httpFactory.setUserAgent(userAgent)
            val rest = headers.filterKeys { !it.equals("User-Agent", ignoreCase = true) }
            if (rest.isNotEmpty()) httpFactory.setDefaultRequestProperties(rest)

            val mediaSourceFactory = DefaultMediaSourceFactory(context!!)
                .setDataSourceFactory(httpFactory)
                .setLoadErrorHandlingPolicy(LiveLoadErrorHandlingPolicy())
            // HLS segments arrive in multi-second chunks; a 4s target
            // offset sits inside one segment, so normal segment cadence
            // reads as repeated stalls. Hold 10s behind the live edge
            // (6s..20s window) and correct drift gently. Progressive FLV
            // has no segment cadence and keeps the tighter offset.
            val isHls = url.substringBefore('?').endsWith(".m3u8", ignoreCase = true)
            val liveConfiguration = if (isHls) {
                MediaItem.LiveConfiguration.Builder()
                    .setTargetOffsetMs(10000)
                    .setMinOffsetMs(6000)
                    .setMaxOffsetMs(20000)
                    .setMinPlaybackSpeed(0.97f)
                    .setMaxPlaybackSpeed(1.03f)
                    .build()
            } else {
                MediaItem.LiveConfiguration.Builder()
                    .setTargetOffsetMs(4000)
                    .setMinPlaybackSpeed(0.95f)
                    .setMaxPlaybackSpeed(1.08f)
                    .build()
            }
            val mediaItem = MediaItem.Builder()
                .setUri(url)
                .setLiveConfiguration(liveConfiguration)
                .build()
            player.setMediaSource(mediaSourceFactory.createMediaSource(mediaItem))
            setAudioOnly(audioOnly)
            // Rebind the view before prepare so the decoder is created
            // against the current SurfaceView surface, not a stale one
            // left over from before backgrounding/occlusion.
            rebindSurface()
            player.prepare()
            player.seekToDefaultPosition()
            player.playWhenReady = true
        }

        fun setAudioOnly(audioOnly: Boolean) {
            player.trackSelectionParameters = player.trackSelectionParameters
                .buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, audioOnly)
                .build()
        }

        fun rebindSurface() {
            val v = view ?: return
            v.player = null
            v.player = player
            applyFit()
        }

        /**
         * Foreground return after the OS destroyed/replaced the surface:
         * audio keeps playing but the decoder renders into a dead surface
         * and the picture stays frozen. Rebind the view and reload the
         * stream so a fresh decoder attaches to the new surface at the
         * live edge.
         */
        fun restoreVideoOutput() {
            val url = lastUrl ?: return
            if (url.isBlank()) return
            rebindSurface()
            setDataSource(url, lastHeaders, lastAudioOnly)
        }

        fun applyFit() {
            view?.resizeMode = fit
        }

        fun release() {
            view?.player = null
            view = null
            player.release()
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL).also {
            it.setMethodCallHandler(this)
        }
        eventChannel = EventChannel(binding.binaryMessenger, EVENT_CHANNEL).also { channel ->
            channel.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })
        }
        binding.platformViewRegistry.registerViewFactory(
            VIEW_TYPE,
            object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                override fun create(
                    ctx: Context,
                    viewId: Int,
                    args: Any?,
                ): PlatformView {
                    val params = args as? Map<*, *>
                    val playerId = (params?.get("playerId") as? Number)?.toInt() ?: -1
                    val fit = (params?.get("fit") as? Number)?.toInt()
                    return NativePlayerView(ctx, playerId, fit)
                }
            },
        )
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel?.setMethodCallHandler(null)
        eventChannel?.setStreamHandler(null)
        players.values.forEach { it.release() }
        players.clear()
        context = null
    }

    private inner class NativePlayerView(
        ctx: Context,
        private val playerId: Int,
        fit: Int?,
    ) : PlatformView {
        private val playerView = PlayerView(ctx).apply {
            useController = false
            setShutterBackgroundColor(android.graphics.Color.BLACK)
            layoutParams = android.view.ViewGroup.LayoutParams(
                android.view.ViewGroup.LayoutParams.MATCH_PARENT,
                android.view.ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }

        init {
            val native = players[playerId]
            if (native != null) {
                if (fit != null) native.fit = fit
                native.view = playerView
                playerView.player = native.player
                native.applyFit()
            }
            playerView.addOnAttachStateChangeListener(
                object : View.OnAttachStateChangeListener {
                    override fun onViewAttachedToWindow(v: View) {
                        val n = players[playerId] ?: return
                        if (n.view === playerView) n.rebindSurface()
                    }

                    override fun onViewDetachedFromWindow(v: View) {}
                },
            )
        }

        override fun getView(): View = playerView

        override fun dispose() {
            val native = players[playerId]
            if (native?.view === playerView) {
                native.view = null
            }
            playerView.player = null
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "create" -> {
                    val id = nextId++
                    players[id] = NativePlayer(id)
                    result.success(id)
                }
                "setDataSource" -> {
                    val native = requirePlayer(call)
                    @Suppress("UNCHECKED_CAST")
                    val headers = (call.argument<Map<String, Any>>("headers") ?: emptyMap())
                        .mapValues { it.value.toString() }
                    native.setDataSource(
                        call.argument<String>("url") ?: "",
                        headers,
                        call.argument<Boolean>("audioOnly") ?: false,
                    )
                    result.success(null)
                }
                "restoreVideoOutput" -> {
                    requirePlayer(call).restoreVideoOutput()
                    result.success(null)
                }
                "play" -> {
                    requirePlayer(call).player.play()
                    result.success(null)
                }
                "pause" -> {
                    requirePlayer(call).player.pause()
                    result.success(null)
                }
                "stop" -> {
                    val native = requirePlayer(call)
                    native.player.pause()
                    native.player.stop()
                    native.player.clearMediaItems()
                    result.success(null)
                }
                "softStop" -> {
                    val native = requirePlayer(call)
                    native.player.volume = 0f
                    native.player.pause()
                    result.success(null)
                }
                "setVolume" -> {
                    val volume = call.argument<Double>("volume") ?: 1.0
                    requirePlayer(call).player.volume = volume.toFloat().coerceIn(0f, 1f)
                    result.success(null)
                }
                "setAudioOnly" -> {
                    requirePlayer(call).setAudioOnly(call.argument<Boolean>("audioOnly") ?: false)
                    result.success(null)
                }
                "setFit" -> {
                    val native = requirePlayer(call)
                    native.fit = call.argument<Int>("fit") ?: AspectRatioFrameLayout.RESIZE_MODE_FIT
                    native.applyFit()
                    result.success(null)
                }
                "dispose" -> {
                    val id = call.argument<Int>("id") ?: -1
                    players.remove(id)?.release()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("native_media3_error", e.message, null)
        }
    }

    private fun requirePlayer(call: MethodCall): NativePlayer {
        val id = call.argument<Int>("id") ?: -1
        return players[id] ?: throw IllegalStateException("NativeMedia3 player $id not found")
    }
}

/**
 * Segment-level retry for live loads: up to 3 retries with exponential
 * backoff (0.5s/1s/2s) so a transient segment failure recovers in place
 * instead of surfacing as a player error that reopens the whole stream.
 * 403/404 mean the signed URL or segment is gone; retrying only delays
 * the manager's line failover, so fail fast.
 */
private class LiveLoadErrorHandlingPolicy : DefaultLoadErrorHandlingPolicy() {
    override fun getMinimumLoadableRetryCount(dataType: Int): Int = MAX_RETRIES

    override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
        val exception = loadErrorInfo.exception
        if (exception is HttpDataSource.InvalidResponseCodeException &&
            (exception.responseCode == 403 || exception.responseCode == 404)
        ) {
            return C.TIME_UNSET
        }
        if (loadErrorInfo.errorCount > MAX_RETRIES) return C.TIME_UNSET
        return BASE_DELAY_MS shl (loadErrorInfo.errorCount - 1).coerceAtLeast(0)
    }

    private companion object {
        const val MAX_RETRIES = 3
        const val BASE_DELAY_MS = 500L
    }
}
