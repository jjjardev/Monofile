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

class MainActivity : FlutterActivity() {
    private var pendingText: String? = null
    private var pendingSource: String = "shared"
    private var pendingTooLarge = false
    private var eventSink: EventChannel.EventSink? = null
    // Held MethodChannel results while an OS permission prompt is up;
    // completed from onRequestPermissionsResult (Stage-0 fix: the old
    // code answered success(false) immediately and posted anyway).
    private var pendingRequestResult: MethodChannel.Result? = null
    private var pendingNotifyResult: MethodChannel.Result? = null
    private var pendingNotifyTitle: String = ""
    private var pendingNotifyBody: String = ""
    private var channelCreated = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "notify") {
                    val title = call.argument<String>("title") ?: "Monofile"
                    val body = call.argument<String>("body") ?: ""
                    if (notificationsGranted()) {
                        result.success(postNotification(title, body))
                    } else if (pendingNotifyResult == null) {
                        // Hold the result until the OS prompt answers.
                        pendingNotifyResult = result
                        pendingNotifyTitle = title
                        pendingNotifyBody = body
                        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_NOTIFY)
                    } else {
                        result.success(false)
                    }
                } else if (call.method == "requestNotifications") {
                    if (notificationsGranted()) {
                        result.success(true)
                    } else if (pendingRequestResult == null) {
                        pendingRequestResult = result
                        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_PERMISSION)
                    } else {
                        result.success(false)
                    }
                } else if (call.method == "openUrl") {
                    // Explicit-tap browser handoff for the example-apps
                    // depository (D92/UX4-07): no auto-download/auto-install,
                    // the file still enters via the standard intake.
                    val url = call.argument<String>("url") ?: ""
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                } else if (call.method == "takePayload") {
                    val text = pendingText
                    val source = pendingSource
                    pendingText = null
                    if (pendingTooLarge) {
                        pendingTooLarge = false
                        result.success(mapOf("text" to "", "source" to "__error_too_large__"))
                    } else {
                        result.success(mapOf("text" to text, "source" to source))
                    }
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

    private fun notificationsGranted(): Boolean =
        ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    private fun postNotification(title: String, body: String): Boolean {
        return try {
            val nm = getSystemService(NotificationManager::class.java)
            if (!channelCreated) {
                nm.createNotificationChannel(
                    NotificationChannel("monofile_alerts", "App alerts", NotificationManager.IMPORTANCE_HIGH)
                )
                channelCreated = true
            }
            val n = Notification.Builder(this, "monofile_alerts")
                .setContentTitle(title)
                .setContentText(body)
                .setSmallIcon(R.drawable.ic_stat_monofile)
                .setAutoCancel(true)
                .build()
            nm.notify(1001, n)
            true
        } catch (e: Exception) {
            false
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        when (requestCode) {
            REQ_PERMISSION -> {
                pendingRequestResult?.success(granted)
                pendingRequestResult = null
            }
            REQ_NOTIFY -> {
                val res = pendingNotifyResult
                pendingNotifyResult = null
                if (res != null) {
                    res.success(granted && postNotification(pendingNotifyTitle, pendingNotifyBody))
                }
            }
        }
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
                    // Stream wins over text (device-verified): share
                    // sheets routinely attach a caption EXTRA_TEXT
                    // alongside EXTRA_STREAM (our own export does);
                    // preferring the caption imported the caption
                    // itself as a "Python app" and dropped the file.
                    val stream = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                    if (stream != null) {
                        readUri(stream, "shared file")
                        return
                    }
                    val text = intent.getStringExtra(Intent.EXTRA_TEXT)
                    if (!text.isNullOrBlank()) {
                        pendingText = text
                        pendingSource = "shared text"
                        return
                    }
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
        // content:// only (Stage-0 security fix): a file:// VIEW intent can
        // name Monofile-private paths (library.json, other apps' files) and
        // must never be readable through intake. The system picker covers
        // local files on the Dart side.
        if (uri.scheme != "content") return
        try {
            val text = contentResolver.openInputStream(uri)?.use { input ->
                input.readBounded(MAX_INTAKE_BYTES).toString(Charsets.UTF_8)
            }
            if (!text.isNullOrBlank()) {
                pendingText = text
                pendingSource = source
            }
        } catch (e: IllegalArgumentException) {
            // Overflow is surfaced, never silent (Stage-1 F1): the Dart
            // side shows a plain-language too-large dialog.
            if (e.message == "intake too large") {
                pendingTooLarge = true
                eventSink?.success(mapOf("text" to "", "source" to "__error_too_large__"))
            }
        } catch (_: Exception) {
            // Unreadable payloads are dropped.
        }
    }

    companion object {
        private const val CHANNEL = "com.jjjardev.monofile/intake"
        private const val EVENTS_CHANNEL = "com.jjjardev.monofile/intake/events"
        // Unified 32 MB intake cap across picker/paste/share (Stage-1
        // F1) so export-with-data files re-import at real sizes while
        // the read stays bounded during streaming.
        private const val MAX_INTAKE_BYTES = 33_554_432
        private const val REQ_PERMISSION = 4211
        private const val REQ_NOTIFY = 4212
    }
}
