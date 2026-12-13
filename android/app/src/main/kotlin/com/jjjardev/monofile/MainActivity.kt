package com.jjjardev.monofile

import android.content.Intent
import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.pm.PackageManager
import android.net.Uri
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var pendingText: String? = null
    private var pendingSource: String = "shared"
    private var eventSink: EventChannel.EventSink? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "notify") {
                    val title = call.argument<String>("title") ?: "Monofile"
                    val body = call.argument<String>("body") ?: ""
                    try {
                        val nm = getSystemService(NotificationManager::class.java)
                        nm.createNotificationChannel(
                            NotificationChannel("monofile_alerts", "App alerts", NotificationManager.IMPORTANCE_HIGH)
                        )
                        val n = Notification.Builder(this, "monofile_alerts")
                            .setContentTitle(title)
                            .setContentText(body)
                            .setSmallIcon(android.R.drawable.ic_dialog_info)
                            .setAutoCancel(true)
                            .build()
                        nm.notify(1001, n)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                } else if (call.method == "requestNotifications") {
                    if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
                        result.success(true)
                    } else {
                        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 4211)
                        result.success(false)
                    }
                } else if (call.method == "takePayload") {
                    val text = pendingText
                    val source = pendingSource
                    pendingText = null
                    result.success(mapOf("text" to text, "source" to source))
                } else {
                    result.notImplemented()
                }
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })
        handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
        // Deliver live intents to Dart immediately (not only on resume poll).
        val text = pendingText
        if (text != null) {
            eventSink?.success(mapOf("text" to text, "source" to pendingSource))
            pendingText = null
        }
    }

    private fun handleIntent(intent: Intent?) {
        if (intent == null) return
        try {
            when (intent.action) {
                Intent.ACTION_SEND -> {
                    val text = intent.getStringExtra(Intent.EXTRA_TEXT)
                    if (!text.isNullOrBlank()) {
                        pendingText = text
                        pendingSource = "shared text"
                        return
                    }
                    val stream = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                    if (stream != null) readUri(stream, "shared file")
                }
                Intent.ACTION_SEND_MULTIPLE -> {
                    val streams = intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                    val first = streams?.firstOrNull()
                    if (first != null) readUri(first, "shared file")
                }
                Intent.ACTION_VIEW -> {
                    val data = intent.data
                    if (data != null) readUri(data, "opened file")
                }
            }
        } catch (_: Exception) {
            // Malformed share payloads are dropped; the Dart side shows nothing.
        }
    }

    // Bounded intake (F3/R-03): stream with a hard byte budget counted
    // DURING the read, aborting (and discarding) past MAX_INTAKE_BYTES
    // instead of materializing the whole payload first.
    private fun java.io.InputStream.readBounded(max: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val buf = ByteArray(8192)
        var total = 0
        while (true) {
            val n = read(buf)
            if (n == -1) break
            total += n
            if (total > max) throw IllegalArgumentException("intake too large")
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    private fun readUri(uri: Uri, source: String) {
        val scheme = uri.scheme
        val text: String? = when (scheme) {
            "content" -> contentResolver.openInputStream(uri)?.use { input ->
                input.readBounded(MAX_INTAKE_BYTES).toString(Charsets.UTF_8)
            }
            else -> null
        }
        if (!text.isNullOrBlank()) {
            pendingText = text
            pendingSource = source
            return
        }
        // Fall back to copying into cache and reading as malformed-tolerant UTF-8.
        try {
            val tmp = File(cacheDir, "intake-${System.currentTimeMillis()}.txt")
            contentResolver.openInputStream(uri)?.use { input ->
                tmp.outputStream().use { out -> out.write(input.readBounded(MAX_INTAKE_BYTES)) }
            }
            if (tmp.exists()) {
                pendingText = tmp.inputStream().use {
                    it.readBounded(MAX_INTAKE_BYTES)
                }.toString(Charsets.UTF_8)
                pendingSource = source
                tmp.delete() // no leftover staging copies (F3)
            }
        } catch (_: Exception) {
        }
    }

    companion object {
        private const val CHANNEL = "com.jjjardev.monofile/intake"
        private const val EVENTS_CHANNEL = "com.jjjardev.monofile/intake/events"
        private const val MAX_INTAKE_BYTES = 2_000_000
    }
}
