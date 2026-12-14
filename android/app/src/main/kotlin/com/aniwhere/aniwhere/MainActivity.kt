package com.aniwhere.aniwhere

import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.util.Rational
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadata
import android.media.MediaMuxer
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.view.WindowManager
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.URL
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.aniwhere.music/notification"
    private val NATIVE_CHANNEL = "com.aniwhere/native"
    private val NOTIFICATION_ID = 1001
    private val CHANNEL_ID = "aniwhere_music_channel"
    private var methodChannel: MethodChannel? = null
    private var mediaSession: MediaSession? = null
    private val executor = Executors.newSingleThreadExecutor()
    private var lastArtUrl: String? = null
    private var lastBitmap: Bitmap? = null

    private var youtubePipChannel: MethodChannel? = null
    private var youtubePlaying = false
    private var activeMediaSource = "music"

    private fun supportsVideoPip() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    @android.annotation.TargetApi(Build.VERSION_CODES.O)
    private fun videoPipParams(): PictureInPictureParams {
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val prevAction = RemoteAction(
            Icon.createWithResource(this, android.R.drawable.ic_media_previous),
            "Previous",
            "Previous video",
            PendingIntent.getBroadcast(this, 11, Intent("com.aniwhere.music.ACTION_PREVIOUS").setPackage(packageName), flags)
        )
        val playPauseAction = if (youtubePlaying) {
            RemoteAction(
                Icon.createWithResource(this, android.R.drawable.ic_media_pause),
                "Pause",
                "Pause video",
                PendingIntent.getBroadcast(this, 12, Intent("com.aniwhere.music.ACTION_PAUSE").setPackage(packageName), flags)
            )
        } else {
            RemoteAction(
                Icon.createWithResource(this, android.R.drawable.ic_media_play),
                "Play",
                "Play video",
                PendingIntent.getBroadcast(this, 13, Intent("com.aniwhere.music.ACTION_PLAY").setPackage(packageName), flags)
            )
        }
        val nextAction = RemoteAction(
            Icon.createWithResource(this, android.R.drawable.ic_media_next),
            "Next",
            "Next video",
            PendingIntent.getBroadcast(this, 14, Intent("com.aniwhere.music.ACTION_NEXT").setPackage(packageName), flags)
        )

        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational(16, 9))
            .setActions(listOf(prevAction, playPauseAction, nextAction))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(youtubePlaying && activeMediaSource == "youtube")
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (youtubePlaying && activeMediaSource == "youtube" && supportsVideoPip() && !isInPictureInPictureMode) {
            try {
                enterPictureInPictureMode(videoPipParams())
            } catch (_: Throwable) {}
        }
    }

    override fun onPictureInPictureModeChanged(active: Boolean, config: Configuration) {
        super.onPictureInPictureModeChanged(active, config)
        youtubePipChannel?.invokeMethod("modeChanged", active)
    }

    private fun dispatchMediaAction(action: String, arg: Any? = null) {
        if (activeMediaSource == "youtube") {
            youtubePipChannel?.invokeMethod("mediaAction", mapOf("action" to action, "arg" to arg))
        } else {
            methodChannel?.invokeMethod(action, arg)
        }
    }

    private val actionReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val action = intent?.action ?: return
            when (action) {
                "com.aniwhere.music.ACTION_PLAY" -> dispatchMediaAction("play")
                "com.aniwhere.music.ACTION_PAUSE" -> dispatchMediaAction("pause")
                "com.aniwhere.music.ACTION_NEXT" -> dispatchMediaAction("next")
                "com.aniwhere.music.ACTION_PREVIOUS" -> dispatchMediaAction("previous")
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)

        youtubePipChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.aniwhere/youtube_pip")
        youtubePipChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "playing" -> {
                    youtubePlaying = call.arguments == true
                    if (supportsVideoPip()) setPictureInPictureParams(videoPipParams())
                    result.success(null)
                }
                "updateMedia" -> {
                    activeMediaSource = "youtube"
                    val title = call.argument<String>("title") ?: "YouTube Video"
                    val artist = call.argument<String>("artist") ?: "YouTube"
                    val artUrl = call.argument<String>("artUrl")
                    val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                    val position = (call.argument<Number>("position")?.toLong()) ?: 0L
                    val duration = (call.argument<Number>("duration")?.toLong()) ?: 0L
                    youtubePlaying = isPlaying
                    if (supportsVideoPip()) setPictureInPictureParams(videoPipParams())
                    updateMediaSessionAndNotification(title, artist, "YouTube", artUrl, isPlaying, position, duration)
                    result.success(true)
                }
                "stopMedia" -> {
                    if (activeMediaSource == "youtube") {
                        activeMediaSource = "music"
                        youtubePlaying = false
                        if (supportsVideoPip()) setPictureInPictureParams(videoPipParams())
                        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                        notificationManager.cancel(NOTIFICATION_ID)
                        mediaSession?.isActive = false
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // Initialize Android system MediaSession for notification drawer and device capsule
        mediaSession = MediaSession(this, "AniwhereMusicSession").apply {
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() {
                    dispatchMediaAction("play")
                }

                override fun onPause() {
                    dispatchMediaAction("pause")
                }

                override fun onSkipToNext() {
                    dispatchMediaAction("next")
                }

                override fun onSkipToPrevious() {
                    dispatchMediaAction("previous")
                }

                override fun onSeekTo(pos: Long) {
                    dispatchMediaAction("seek", mapOf("position" to pos))
                }
            })
            isActive = true
        }

        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "updatePlaybackState" -> {
                    activeMediaSource = "music"
                    val title = call.argument<String>("title") ?: "Now Playing"
                    val artist = call.argument<String>("artist") ?: ""
                    val album = call.argument<String>("album") ?: ""
                    val artUrl = call.argument<String>("artUrl")
                    val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                    val position = (call.argument<Number>("position")?.toLong()) ?: 0L
                    val duration = (call.argument<Number>("duration")?.toLong()) ?: 0L

                    updateMediaSessionAndNotification(title, artist, album, artUrl, isPlaying, position, duration)
                    result.success(true)
                }
                "stopNotification" -> {
                    val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    notificationManager.cancel(NOTIFICATION_ID)
                    mediaSession?.isActive = false
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // General-purpose native bridge (WebView cookies, network type, keep-screen-on)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NATIVE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getCookies" -> {
                    val url = call.argument<String>("url") ?: ""
                    try {
                        val cm = CookieManager.getInstance()
                        cm.flush()
                        result.success(cm.getCookie(url))
                    } catch (e: Exception) {
                        result.success(null)
                    }
                }
                "clearCookies" -> {
                    try {
                        val cm = CookieManager.getInstance()
                        cm.removeAllCookies { cm.flush() }
                    } catch (_: Exception) {}
                    result.success(true)
                }
                "isCellular" -> {
                    var cellular = false
                    try {
                        val conn = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            val caps = conn.getNetworkCapabilities(conn.activeNetwork)
                            cellular = caps != null &&
                                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) &&
                                !caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                        } else {
                            @Suppress("DEPRECATION")
                            cellular = conn.activeNetworkInfo?.type == ConnectivityManager.TYPE_MOBILE
                        }
                    } catch (_: Exception) {}
                    result.success(cellular)
                }
                "setKeepScreenOn" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(true)
                }
                "muxVideoAudio" -> {
                    val videoPath = call.argument<String>("videoPath") ?: ""
                    val audioPath = call.argument<String>("audioPath") ?: ""
                    val outputPath = call.argument<String>("outputPath") ?: ""
                    val useWebm = call.argument<Boolean>("useWebm") ?: false
                    executor.execute {
                        val ok = muxStreams(videoPath, audioPath, outputPath, useWebm)
                        runOnUiThread { result.success(ok) }
                    }
                }
                "saveToDownloads" -> {
                    val filePath = call.argument<String>("filePath") ?: ""
                    val fileName = call.argument<String>("fileName") ?: "song.m4a"
                    val mimeType = call.argument<String>("mimeType") ?: "audio/mp4"
                    executor.execute {
                        try {
                            val srcFile = File(filePath)
                            if (!srcFile.exists()) {
                                runOnUiThread { result.success(null) }
                                return@execute
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                                val values = ContentValues().apply {
                                    put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                                    put(MediaStore.Downloads.MIME_TYPE, mimeType)
                                    put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/Aniwhere")
                                    put(MediaStore.Downloads.IS_PENDING, 1)
                                }
                                val resolver = applicationContext.contentResolver
                                val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                                if (uri != null) {
                                    resolver.openOutputStream(uri)?.use { outStream ->
                                        FileInputStream(srcFile).use { inStream ->
                                            inStream.copyTo(outStream)
                                        }
                                    }
                                    values.clear()
                                    values.put(MediaStore.Downloads.IS_PENDING, 0)
                                    resolver.update(uri, values, null, null)
                                    runOnUiThread { result.success("Download/Aniwhere/$fileName") }
                                } else {
                                    runOnUiThread { result.success(filePath) }
                                }
                            } else {
                                @Suppress("DEPRECATION")
                                val pubDir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "Aniwhere")
                                if (!pubDir.exists()) pubDir.mkdirs()
                                val dstFile = File(pubDir, fileName)
                                FileInputStream(srcFile).use { inStream ->
                                    FileOutputStream(dstFile).use { outStream ->
                                        inStream.copyTo(outStream)
                                    }
                                }
                                runOnUiThread { result.success(dstFile.absolutePath) }
                            }
                        } catch (e: Exception) {
                            runOnUiThread { result.success(filePath) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }

        val filter = IntentFilter().apply {
            addAction("com.aniwhere.music.ACTION_PLAY")
            addAction("com.aniwhere.music.ACTION_PAUSE")
            addAction("com.aniwhere.music.ACTION_NEXT")
            addAction("com.aniwhere.music.ACTION_PREVIOUS")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(actionReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(actionReceiver, filter)
        }
    }

    private fun muxStreams(videoPath: String, audioPath: String, outputPath: String, useWebm: Boolean): Boolean {
        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        return try {
            videoExtractor.setDataSource(videoPath)
            audioExtractor.setDataSource(audioPath)
            val format = if (useWebm && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                MediaMuxer.OutputFormat.MUXER_OUTPUT_WEBM
            } else {
                MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
            }
            muxer = MediaMuxer(outputPath, format)

            var vTrack = -1
            for (i in 0 until videoExtractor.trackCount) {
                val fmt = videoExtractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("video/")) {
                    videoExtractor.selectTrack(i)
                    vTrack = muxer.addTrack(fmt)
                    break
                }
            }

            var aTrack = -1
            for (i in 0 until audioExtractor.trackCount) {
                val fmt = audioExtractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("audio/")) {
                    audioExtractor.selectTrack(i)
                    aTrack = muxer.addTrack(fmt)
                    break
                }
            }

            if (vTrack < 0 || aTrack < 0) return false
            muxer.start()

            val buf = java.nio.ByteBuffer.allocate(1024 * 1024)
            val info = MediaCodec.BufferInfo()

            fun copyTrack(ext: MediaExtractor, trackIdx: Int) {
                while (true) {
                    info.offset = 0
                    info.size = ext.readSampleData(buf, 0)
                    if (info.size < 0) break
                    info.presentationTimeUs = ext.sampleTime
                    val sampleFlags = ext.sampleFlags
                    info.flags = if ((sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                        MediaCodec.BUFFER_FLAG_KEY_FRAME
                    } else {
                        0
                    }
                    muxer.writeSampleData(trackIdx, buf, info)
                    ext.advance()
                }
            }

            copyTrack(videoExtractor, vTrack)
            copyTrack(audioExtractor, aTrack)
            muxer.stop()
            true
        } catch (_: Throwable) {
            try { File(outputPath).delete() } catch (_: Throwable) {}
            false
        } finally {
            try { muxer?.release() } catch (_: Throwable) {}
            try { videoExtractor.release() } catch (_: Throwable) {}
            try { audioExtractor.release() } catch (_: Throwable) {}
        }
    }

    override fun onDestroy() {
        try {
            unregisterReceiver(actionReceiver)
        } catch (_: Exception) {}
        mediaSession?.release()
        mediaSession = null
        super.onDestroy()
    }

    private fun updateMediaSessionAndNotification(
        title: String,
        artist: String,
        album: String,
        artUrl: String?,
        isPlaying: Boolean,
        position: Long,
        duration: Long
    ) {
        val session = mediaSession ?: return
        session.isActive = true

        // 1. PlaybackState for Android system transport controls & status capsule
        val stateBuilder = PlaybackState.Builder()
            .setActions(
                PlaybackState.ACTION_PLAY or
                PlaybackState.ACTION_PAUSE or
                PlaybackState.ACTION_PLAY_PAUSE or
                PlaybackState.ACTION_SKIP_TO_NEXT or
                PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                PlaybackState.ACTION_SEEK_TO
            )
            .setState(
                if (isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                position,
                1.0f
            )
        session.setPlaybackState(stateBuilder.build())

        // 2. Fetch cover art bitmap asynchronously for notification & Quick Settings tile
        if (artUrl != null && artUrl.isNotEmpty() && artUrl != lastArtUrl) {
            executor.execute {
                try {
                    val input = URL(artUrl).openStream()
                    val bitmap = BitmapFactory.decodeStream(input)
                    lastArtUrl = artUrl
                    lastBitmap = bitmap
                    runOnUiThread {
                        applyMetadataAndPostNotification(session, title, artist, album, duration, isPlaying, bitmap)
                    }
                } catch (_: Exception) {
                    runOnUiThread {
                        applyMetadataAndPostNotification(session, title, artist, album, duration, isPlaying, lastBitmap)
                    }
                }
            }
        } else {
            applyMetadataAndPostNotification(session, title, artist, album, duration, isPlaying, lastBitmap)
        }
    }

    private fun applyMetadataAndPostNotification(
        session: MediaSession,
        title: String,
        artist: String,
        album: String,
        duration: Long,
        isPlaying: Boolean,
        artBitmap: Bitmap?
    ) {
        // Set metadata on MediaSession
        val metaBuilder = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
            .putString(MediaMetadata.METADATA_KEY_ALBUM, album)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, duration)
        if (artBitmap != null) {
            metaBuilder.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, artBitmap)
            metaBuilder.putBitmap(MediaMetadata.METADATA_KEY_ART, artBitmap)
        }
        session.setMetadata(metaBuilder.build())

        // Prepare NotificationChannel
        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Music Playback",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Shows now playing music controls"
                setShowBadge(false)
            }
            notificationManager.createNotificationChannel(channel)
        }

        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }

        val openIntent = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java),
            flags
        )

        val playPauseAction = if (isPlaying) {
            val pauseIntent = PendingIntent.getBroadcast(
                this, 1,
                Intent("com.aniwhere.music.ACTION_PAUSE"),
                flags
            )
            Notification.Action.Builder(
                android.R.drawable.ic_media_pause,
                "Pause",
                pauseIntent
            ).build()
        } else {
            val playIntent = PendingIntent.getBroadcast(
                this, 2,
                Intent("com.aniwhere.music.ACTION_PLAY"),
                flags
            )
            Notification.Action.Builder(
                android.R.drawable.ic_media_play,
                "Play",
                playIntent
            ).build()
        }

        val prevIntent = PendingIntent.getBroadcast(
            this, 3,
            Intent("com.aniwhere.music.ACTION_PREVIOUS"),
            flags
        )
        val prevAction = Notification.Action.Builder(
            android.R.drawable.ic_media_previous,
            "Previous",
            prevIntent
        ).build()

        val nextIntent = PendingIntent.getBroadcast(
            this, 4,
            Intent("com.aniwhere.music.ACTION_NEXT"),
            flags
        )
        val nextAction = Notification.Action.Builder(
            android.R.drawable.ic_media_next,
            "Next",
            nextIntent
        ).build()

        // Notification.MediaStyle connected to MediaSession token
        val mediaStyle = Notification.MediaStyle()
            .setMediaSession(session.sessionToken)
            .setShowActionsInCompactView(0, 1, 2)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        builder
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(title)
            .setContentText(artist)
            .setContentIntent(openIntent)
            .setStyle(mediaStyle)
            .setOngoing(isPlaying)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .addAction(prevAction)
            .addAction(playPauseAction)
            .addAction(nextAction)

        if (artBitmap != null) {
            builder.setLargeIcon(artBitmap)
        }

        notificationManager.notify(NOTIFICATION_ID, builder.build())
    }
}
