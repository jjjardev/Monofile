package com.jjjardev.monofile

import android.content.Intent
import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.pm.PackageManager
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.net.Uri
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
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
    private var pendingNotifyUuid: String? = null
    private var pendingNotifyAppName: String = ""
    private var pendingOpenUuid: String? = null
    private val channelsCreated = mutableSetOf<String>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "notify") {
                    val title = call.argument<String>("title") ?: "Monofile"
                    val body = call.argument<String>("body") ?: ""
                    val uuid = call.argument<String>("uuid")
                    val appName = call.argument<String>("appName") ?: ""
                    if (notificationsGranted()) {
                        result.success(postNotification(title, body, uuid, appName))
                    } else if (pendingNotifyResult == null) {
                        // Hold the result until the OS prompt answers.
                        pendingNotifyResult = result
                        pendingNotifyTitle = title
                        pendingNotifyBody = body
                        pendingNotifyUuid = uuid
                        pendingNotifyAppName = appName
                        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_NOTIFY)
                    } else {
                        result.success(false)
                    }
                } else if (call.method == "keyStorePut") {
                    val slot = call.argument<String>("slot") ?: ""
                    val value = call.argument<String>("value") ?: ""
                    result.success(keyStorePut(slot, value))
                } else if (call.method == "keyStoreGet") {
                    val slot = call.argument<String>("slot") ?: ""
                    result.success(keyStoreGet(slot))
                } else if (call.method == "keyStoreDelete") {
                    val slot = call.argument<String>("slot") ?: ""
                    result.success(keyStoreDelete(slot))
                } else if (call.method == "pinShortcut") {
                    val uuid = call.argument<String>("uuid") ?: ""
                    val label = call.argument<String>("label") ?: "Monofile app"
                    result.success(pinShortcut(uuid, label))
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
                    val openUuid = pendingOpenUuid
                    pendingText = null
                    pendingOpenUuid = null
                    if (pendingTooLarge) {
                        pendingTooLarge = false
                        result.success(mapOf("text" to "", "source" to "__error_too_large__", "openUuid" to openUuid))
                    } else {
                        result.success(mapOf("text" to text, "source" to source, "openUuid" to openUuid))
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

    // Agent API keys at rest (D110, security audit dsD): AES-GCM
    // with a fresh AndroidKeyStore key per save, AAD binding the
    // format version and slot, ciphertext only in private prefs.
    // Delete removes the keystore entry first (fail closed: any
    // captured ciphertext becomes undecryptable), then the prefs
    // entry. Commits are synchronous so Forget/rotation are durable
    // before success is reported to Dart.
    private fun agentKeyStore(): KeyStore {
        val ks = KeyStore.getInstance("AndroidKeyStore")
        ks.load(null)
        return ks
    }

    private fun deleteAgentAlias(alias: String) {
        try {
            agentKeyStore().deleteEntry(alias)
        } catch (_: Exception) {
        }
    }

    private fun generateAgentKey(alias: String): SecretKey? {
        return try {
            val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            val spec = KeyGenParameterSpec.Builder(
                alias,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
            gen.init(spec)
            gen.generateKey()
        } catch (e: Exception) {
            null
        }
    }

    private fun agentKey(alias: String): SecretKey? {
        return try {
            val entry = agentKeyStore().getEntry(alias, null) as? KeyStore.SecretKeyEntry
            entry?.secretKey
        } catch (e: Exception) {
            null
        }
    }

    private fun agentAad(slot: String): ByteArray =
        "monofile-agent-key|v1|$slot".toByteArray(Charsets.UTF_8)

    private fun validAgentSlot(slot: String): Boolean =
        slot.length <= 64 && Regex("agent_[a-z0-9_]+").matches(slot)

    private fun keyStorePut(slot: String, value: String): Boolean {
        if (!validAgentSlot(slot) || value.isEmpty()) return false
        val alias = "monofile_agent_$slot"
        return try {
            // Fresh key per save: prior ciphertext copies die here.
            deleteAgentAlias(alias)
            var key = generateAgentKey(alias) ?: return false
            var cipher = Cipher.getInstance("AES/GCM/NoPadding")
            try {
                cipher.init(Cipher.ENCRYPT_MODE, key)
            } catch (e: Exception) {
                // Permanently invalidated entry: regenerate once.
                deleteAgentAlias(alias)
                key = generateAgentKey(alias) ?: return false
                cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.ENCRYPT_MODE, key)
            }
            cipher.updateAAD(agentAad(slot))
            val iv = cipher.iv
            val encrypted = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
            val stored = "v1:" + Base64.encodeToString(iv, Base64.NO_WRAP) + ":" +
                Base64.encodeToString(encrypted, Base64.NO_WRAP)
            getSharedPreferences("monofile_agent_keys", MODE_PRIVATE)
                .edit().putString(slot, stored).commit()
        } catch (e: Exception) {
            false
        }
    }

    private fun keyStoreGet(slot: String): String? {
        if (!validAgentSlot(slot)) return null
        val prefs = getSharedPreferences("monofile_agent_keys", MODE_PRIVATE)
        val stored = prefs.getString(slot, null) ?: return null
        try {
            val parts = stored.split(":")
            if (parts.size != 3 || parts[0] != "v1") {
                prefs.edit().remove(slot).commit()
                return null
            }
            val iv = Base64.decode(parts[1], Base64.NO_WRAP)
            val encrypted = Base64.decode(parts[2], Base64.NO_WRAP)
            val key = agentKey("monofile_agent_$slot")
            if (key == null) {
                // Alias gone (wipe or rotation): scrub orphan ciphertext.
                prefs.edit().remove(slot).commit()
                return null
            }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            cipher.updateAAD(agentAad(slot))
            return String(cipher.doFinal(encrypted), Charsets.UTF_8)
        } catch (e: Exception) {
            // Corrupt or tampered slot: scrub it rather than retry.
            prefs.edit().remove(slot).commit()
            return null
        }
    }

    private fun keyStoreDelete(slot: String): Boolean {
        if (!validAgentSlot(slot)) return false
        val alias = "monofile_agent_$slot"
        return try {
            deleteAgentAlias(alias)
            val gone = try {
                agentKeyStore().getEntry(alias, null) == null
            } catch (e: Exception) {
                false
            }
            if (!gone) return false
            getSharedPreferences("monofile_agent_keys", MODE_PRIVATE)
                .edit().remove(slot).commit()
        } catch (e: Exception) {
            false
        }
    }

    private fun notificationsGranted(): Boolean =
        ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    // Intent that opens one named Monofile app (shortcut and
    // notification taps). singleTop delivery lands in onNewIntent.
    private fun openAppIntent(uuid: String?): Intent {
        val intent = Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (!uuid.isNullOrBlank()) {
                putExtra("monofile_app_uuid", uuid)
                putExtra("monofile_action", "open")
            }
        }
        return intent
    }

    private fun pinShortcut(uuid: String, label: String): Boolean {
        if (uuid.isBlank()) return false
        return try {
            val sm = getSystemService(ShortcutManager::class.java)
            if (sm == null || !sm.isRequestPinShortcutSupported) {
                false
            } else {
                val info = ShortcutInfo.Builder(this, "open_$uuid")
                    .setShortLabel(label)
                    .setLongLabel(label)
                    .setIcon(Icon.createWithResource(this, R.mipmap.ic_launcher))
                    .setIntent(openAppIntent(uuid))
                    .build()
                sm.requestPinShortcut(info, null)
            }
        } catch (e: Exception) {
            false
        }
    }

    // Per-app channels and ids: two Monofile apps never overwrite each
    // other's notifications, and Android settings can mute one app.
    // String.hashCode is stable for a given uuid, so taps route back.
    private fun postNotification(title: String, body: String, uuid: String?, appName: String): Boolean {
        return try {
            val nm = getSystemService(NotificationManager::class.java)
            val channelId = if (uuid.isNullOrBlank()) "monofile_alerts" else "monofile_app_${uuid.hashCode()}"
            if (channelId !in channelsCreated) {
                val channelName = if (uuid.isNullOrBlank() || appName.isBlank()) "App alerts" else appName
                nm.createNotificationChannel(
                    NotificationChannel(channelId, channelName, NotificationManager.IMPORTANCE_HIGH)
                )
                channelsCreated.add(channelId)
            }
            val notificationId = if (uuid.isNullOrBlank()) 1001 else uuid.hashCode()
            val tap = PendingIntent.getActivity(
                this,
                notificationId,
                openAppIntent(uuid),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val n = Notification.Builder(this, channelId)
                .setContentTitle(title)
                .setContentText(body)
                .setSmallIcon(R.drawable.ic_stat_monofile)
                .setAutoCancel(true)
                .setContentIntent(tap)
                .build()
            nm.notify(notificationId, n)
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
                    res.success(granted && postNotification(pendingNotifyTitle, pendingNotifyBody, pendingNotifyUuid, pendingNotifyAppName))
                }
                pendingNotifyUuid = null
                pendingNotifyAppName = ""
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
        // Shortcut and notification taps: deliver at once.
        val openUuid = pendingOpenUuid
        if (openUuid != null) {
            eventSink?.success(mapOf("text" to "", "source" to "__open_app__", "openUuid" to openUuid))
            pendingOpenUuid = null
            return
        }
        // Deliver live intents to Dart immediately (not only on resume poll).
        val text = pendingText
        if (text != null) {
            eventSink?.success(mapOf("text" to text, "source" to pendingSource))
            pendingText = null
        }
    }

    private fun handleIntent(intent: Intent?) {
        if (intent == null) return
        val openUuid = intent.getStringExtra("monofile_app_uuid")
        if (!openUuid.isNullOrBlank()) {
            pendingOpenUuid = openUuid
            return
        }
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
