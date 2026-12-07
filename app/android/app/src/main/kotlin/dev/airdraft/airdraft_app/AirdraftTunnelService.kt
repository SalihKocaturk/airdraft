package dev.airdraft.airdraft_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.app.Service
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.IBinder
import androidx.core.content.FileProvider
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

object AirdraftBridgeBus {
    @Volatile
    var listener: ((Map<String, Any?>) -> Unit)? = null
    @Volatile
    var lastState: Map<String, Any?>? = null

    fun emit(event: Map<String, Any?>) {
        if (event["type"] == "state") {
            lastState = event
        }
        listener?.invoke(event)
    }
}

class AirdraftTunnelService : Service() {
    private val ioExecutor = Executors.newCachedThreadPool()
    private val httpClient = OkHttpClient.Builder()
        .connectTimeout(45, TimeUnit.SECONDS)
        .pingInterval(20, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .build()

    private var webSocket: WebSocket? = null
    private var crypto: AirdraftCrypto? = null
    private var discoverer: AdbPortDiscoverer? = null

    private val tcpStreams = ConcurrentHashMap<Int, Socket>()
    private val streamWriters = ConcurrentHashMap<Int, java.util.concurrent.ExecutorService>()
    private val activePushes = ConcurrentHashMap<Int, IncomingPush>()

    @Volatile private var currentAdbPort: Int = 0
    @Volatile private var currentAdbHost: String? = null
    @Volatile private var currentPairingPort: Int = 0
    @Volatile private var currentPairingHost: String? = null
    @Volatile private var manualAdbPort: Int = 0
    @Volatile private var roomCode: String = ""
    @Volatile private var hostName: String = ""
    @Volatile private var lastRelayUrl: String = ""
    @Volatile private var lastEncodedKey: String = ""
    @Volatile private var userDisconnected: Boolean = false
    @Volatile private var reconnectAttempt: Int = 0
    @Volatile private var status: String = "disconnected"
    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private var reconnectRunnable: Runnable? = null
    @Volatile private var bytesIn: Long = 0
    @Volatile private var bytesOut: Long = 0

    data class IncomingPush(
        val appName: String,
        val fileName: String,
        val version: String,
        val expectedSize: Long,
        val expectedSha256: String,
        val releaseNote: String,
        val tempFile: File,
        val output: FileOutputStream,
        val digest: MessageDigest,
        var receivedBytes: Long = 0
    )

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
        discoverer = AdbPortDiscoverer(
            context = this,
            onPortFound = { port, lanIp ->
                currentAdbPort = port
                if (!lanIp.isNullOrBlank()) currentAdbHost = lanIp
                emitState()
                sendAdbPortUpdate(port, lanIp)
            },
            onPairingPortFound = { pairPort, host ->
                currentPairingPort = pairPort
                if (!host.isNullOrBlank()) currentPairingHost = host
                showPairingCodeInputNotification(pairPort)
            }
        )
        discoverer?.start()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_DISCONNECT -> {
                userDisconnected = true
                cancelReconnect()
                disconnectInternal()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_SET_MANUAL_PORT -> {
                val p = intent.getIntExtra(EXTRA_ADB_PORT, 0)
                manualAdbPort = p
                if (p > 0) {
                    sendAdbPortUpdate(p, AdbPortDiscoverer.getLocalWifiIpv4())
                }
                emitState()
                return START_STICKY
            }
            ACTION_START_ADB_PAIR_WATCH -> {
                discoverer?.startPairingDiscovery()
                showPairingSearchingNotification()
                return START_STICKY
            }
            ACTION_SUBMIT_PAIR_CODE -> {
                val bundle = RemoteInput.getResultsFromIntent(intent)
                val code = bundle?.getCharSequence(KEY_PAIR_CODE)?.toString()?.trim() ?: ""
                val port = currentPairingPort
                if (code.length >= 6 && port > 0) {
                    showPairingStatusNotification("Pairing with $hostName...", ongoing = true)
                    val req = JSONObject().apply {
                        put("pairPort", port)
                        put("code", code)
                    }
                    sendFrame(FRAME_ADB_PAIR_REQ, 0, req.toString().toByteArray(Charsets.UTF_8))
                } else {
                    showPairingStatusNotification(
                        "Pairing port or 6-digit code missing — open 'Pair device with pairing code' again.",
                        ongoing = false
                    )
                }
                return START_STICKY
            }
            ACTION_CONNECT -> {
                val relay = intent.getStringExtra(EXTRA_RELAY_URL) ?: return START_NOT_STICKY
                val room = intent.getStringExtra(EXTRA_ROOM_CODE) ?: return START_NOT_STICKY
                val key = intent.getStringExtra(EXTRA_KEY) ?: return START_NOT_STICKY
                val host = intent.getStringExtra(EXTRA_HOST_NAME) ?: "Paired Computer"
                val overridePort = intent.getIntExtra(EXTRA_ADB_PORT, 0)
                if (overridePort > 0) manualAdbPort = overridePort

                roomCode = room
                hostName = host
                lastRelayUrl = relay
                lastEncodedKey = key
                userDisconnected = false
                reconnectAttempt = 0
                cancelReconnect()
                startForeground(NOTIF_ID, buildNotification("Connecting to $host..."))
                connectWebSocket(relay, room, key)
            }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        userDisconnected = true
        cancelReconnect()
        disconnectInternal()
        discoverer?.stop()
        ioExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun cancelReconnect() {
        reconnectRunnable?.let { mainHandler.removeCallbacks(it) }
        reconnectRunnable = null
    }

    private fun scheduleReconnect() {
        if (userDisconnected || lastRelayUrl.isBlank() || roomCode.isBlank() || lastEncodedKey.isBlank()) {
            return
        }
        cancelReconnect()
        val delayMs = minOf(3000L * (1 shl minOf(reconnectAttempt, 3)), 20000L)
        reconnectAttempt++
        status = "connecting"
        updateNotification("Waking relay & reconnecting...")
        emitState()
        val r = Runnable {
            if (!userDisconnected) {
                connectWebSocket(lastRelayUrl, roomCode, lastEncodedKey)
            }
        }
        reconnectRunnable = r
        mainHandler.postDelayed(r, delayMs)
    }

    private fun effectiveAdbPort(): Int = if (manualAdbPort > 0) manualAdbPort else currentAdbPort

    private fun connectWebSocket(relayUrl: String, room: String, encodedKey: String) {
        disconnectInternal()
        try {
            crypto = AirdraftCrypto(AirdraftCrypto.decodeKey(encodedKey))
        } catch (e: Exception) {
            status = "error"
            emitState(error = "Invalid encryption key: ${e.message}")
            return
        }

        status = "connecting"
        emitState()

        val token = AirdraftCrypto.roomToken(room, encodedKey)
        val base = relayUrl.trimEnd('/')
        val url = "$base/v1/room/$token?role=device"
        val request = Request.Builder().url(url).build()

        webSocket = httpClient.newWebSocket(request, object : WebSocketListener() {
            override fun onOpen(ws: WebSocket, response: Response) {
                reconnectAttempt = 0
                status = "waiting_peer"
                updateNotification("Waiting for $hostName...")
                emitState()
            }

            override fun onMessage(ws: WebSocket, text: String) {
                try {
                    val ev = JSONObject(text)
                    when (ev.optString("type")) {
                        "peer_joined" -> {
                            // Clear any stale streams from a previous host session & refresh Wireless ADB port
                            closeAllStreams()
                            discoverer?.start()
                            status = "connected"
                            updateNotification("Live tunnel active • $hostName")
                            sendHello()
                            emitState()
                        }
                        "peer_left" -> {
                            status = "waiting_peer"
                            closeAllStreams()
                            updateNotification("Waiting for $hostName to reconnect...")
                            emitState()
                        }
                    }
                } catch (_: Exception) {
                }
            }

            override fun onMessage(ws: WebSocket, bytes: ByteString) {
                val c = crypto ?: return
                bytesIn += bytes.size
                try {
                    val plain = c.open(bytes.toByteArray())
                    if (plain.size < 5) return
                    val frameType = plain[0].toInt() and 0xFF
                    val streamId = ByteBuffer.wrap(plain, 1, 4).order(ByteOrder.BIG_ENDIAN).int
                    val payload = plain.copyOfRange(5, plain.size)
                    handleFrame(frameType, streamId, payload)
                } catch (_: Exception) {
                    // Drop unauthenticated frames silently
                }
            }

            override fun onFailure(ws: WebSocket, t: Throwable, response: Response?) {
                closeAllStreams()
                if (!userDisconnected && reconnectAttempt < 6) {
                    scheduleReconnect()
                } else {
                    status = "error"
                    updateNotification("Disconnected • Tap to reopen")
                    emitState(error = t.message ?: "Connection failed")
                }
            }

            override fun onClosed(ws: WebSocket, code: Int, reason: String) {
                closeAllStreams()
                if (!userDisconnected && code != 1000) {
                    scheduleReconnect()
                } else {
                    status = "disconnected"
                    emitState()
                }
            }
        })
    }

    private fun handleFrame(frameType: Int, streamId: Int, payload: ByteArray) {
        when (frameType) {
            FRAME_HELLO -> {
                try {
                    val obj = JSONObject(String(payload, Charsets.UTF_8))
                    val remoteName = obj.optString("deviceName")
                    if (remoteName.isNotBlank()) {
                        hostName = remoteName
                        updateNotification("Connected to $hostName • E2EE")
                        emitState()
                    }
                } catch (_: Exception) {
                }
            }
            FRAME_PING -> sendFrame(FRAME_PONG, 0, payload)
            FRAME_TCP_OPEN -> handleTcpOpen(streamId, payload)
            FRAME_TCP_DATA -> {
                val sock = tcpStreams[streamId] ?: return
                val writer = streamWriters[streamId] ?: return
                writer.execute {
                    try {
                        sock.getOutputStream().write(payload)
                        sock.getOutputStream().flush()
                    } catch (_: Exception) {
                        closeStream(streamId, true)
                    }
                }
            }
            FRAME_TCP_CLOSE -> closeStream(streamId, false)
            FRAME_PUSH_START -> handlePushStart(streamId, payload)
            FRAME_PUSH_CHUNK -> handlePushChunk(streamId, payload)
            FRAME_ADB_PAIR_RESULT -> {
                try {
                    val obj = JSONObject(String(payload, Charsets.UTF_8))
                    val ok = obj.optBoolean("ok", false)
                    val msg = obj.optString("message", if (ok) "Paired!" else "Pairing failed")
                    if (ok) {
                        discoverer?.stopPairingDiscovery()
                        showPairingStatusNotification("Paired! Live Debug is ready.", ongoing = false)
                    } else {
                        showPairingStatusNotification("Pairing failed: $msg", ongoing = false)
                    }
                    AirdraftBridgeBus.emit(
                        mapOf(
                            "type" to "adb_pair_result",
                            "ok" to ok,
                            "message" to msg
                        )
                    )
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun handleTcpOpen(streamId: Int, payload: ByteArray) {
        ioExecutor.execute {
            var targetPort = effectiveAdbPort()
            var isPairTarget = false
            try {
                val req = JSONObject(String(payload, Charsets.UTF_8))
                val target = req.optString("target", "adb")
                val requested = req.optInt("port", 0)
                if (target == "pair" || target == "custom") {
                    isPairTarget = true
                    if (requested > 0) targetPort = requested
                } else if (requested > 0 && targetPort == 0) {
                    targetPort = requested
                }
            } catch (_: Exception) {
            }

            if (targetPort <= 0) {
                sendFrame(
                    FRAME_TCP_CLOSE,
                    streamId,
                    "Wireless Debugging port not found. Enable Wireless Debugging in Developer Options.".toByteArray()
                )
                return@execute
            }

            try {
                // On Samsung/Android 11+, Wireless Debugging often binds to wlan0 IP instead of loopback.
                val candidates = linkedSetOf<String>()
                if (isPairTarget) {
                    currentPairingHost?.takeIf { it.isNotBlank() }?.let { candidates.add(it) }
                }
                currentAdbHost?.takeIf { it.isNotBlank() }?.let { candidates.add(it) }
                AdbPortDiscoverer.getLocalWifiIpv4()?.takeIf { it.isNotBlank() }?.let { candidates.add(it) }
                candidates.add("127.0.0.1")

                var socket: Socket? = null
                var lastErr: Exception? = null
                for (host in candidates) {
                    try {
                        val s = Socket()
                        s.connect(java.net.InetSocketAddress(host, targetPort), 3000)
                        s.tcpNoDelay = true
                        socket = s
                        break
                    } catch (e: Exception) {
                        lastErr = e
                    }
                }
                if (socket == null) {
                    // Android may have rotated the Wireless Debugging port — trigger fresh mDNS probe immediately
                    if (!isPairTarget) {
                        currentAdbPort = 0
                        discoverer?.start()
                    }
                    throw lastErr ?: Exception("Could not connect to local ADB port $targetPort")
                }

                tcpStreams[streamId] = socket
                streamWriters[streamId] = Executors.newSingleThreadExecutor()
                sendFrame(FRAME_TCP_OPEN_OK, streamId, ByteArray(0))
                emitState()

                val input = socket.getInputStream()
                val buf = ByteArray(32 * 1024)
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    sendFrame(FRAME_TCP_DATA, streamId, buf.copyOf(n))
                }
            } catch (e: Exception) {
                sendFrame(FRAME_TCP_CLOSE, streamId, (e.message ?: "ADB socket error").toByteArray())
            } finally {
                closeStream(streamId, true)
            }
        }
    }

    private fun handlePushStart(streamId: Int, payload: ByteArray) {
        try {
            val meta = JSONObject(String(payload, Charsets.UTF_8))
            val buildsDir = File(filesDir, "builds").apply { mkdirs() }
            val safeName = meta.optString("fileName", "build.apk").replace(Regex("[^a-zA-Z0-9._-]"), "_")
            val file = File(buildsDir, "${System.currentTimeMillis()}_$safeName")
            val push = IncomingPush(
                appName = meta.optString("appName", "App"),
                fileName = safeName,
                version = meta.optString("version", ""),
                expectedSize = meta.optLong("size", 0L),
                expectedSha256 = meta.optString("sha256", ""),
                releaseNote = meta.optString("releaseNote", ""),
                tempFile = file,
                output = FileOutputStream(file),
                digest = MessageDigest.getInstance("SHA-256")
            )
            activePushes[streamId] = push
            emitPushProgress(push, "receiving")
        } catch (e: Exception) {
            sendPushAck(streamId, 0, "error", e.message)
        }
    }

    private fun handlePushChunk(streamId: Int, payload: ByteArray) {
        val push = activePushes[streamId] ?: return
        try {
            push.output.write(payload)
            push.digest.update(payload)
            push.receivedBytes += payload.size

            if (push.expectedSize > 0 && push.receivedBytes >= push.expectedSize) {
                push.output.flush()
                push.output.close()
                activePushes.remove(streamId)

                sendPushAck(streamId, push.receivedBytes, "verifying", null)
                emitPushProgress(push, "verifying")

                val actualHash = push.digest.digest().joinToString("") { "%02x".format(it) }
                if (push.expectedSha256.isNotBlank() && !actualHash.equals(push.expectedSha256, ignoreCase = true)) {
                    push.tempFile.delete()
                    sendPushAck(streamId, push.receivedBytes, "error", "SHA-256 checksum mismatch")
                    emitPushProgress(push, "error")
                    return
                }

                saveBuildRecord(this, push, actualHash)
                sendPushAck(streamId, push.receivedBytes, "installing", null)
                emitPushProgress(push, "ready")
                launchApkInstaller(this, push.tempFile)
            } else {
                emitPushProgress(push, "receiving")
            }
        } catch (e: Exception) {
            try { push.output.close() } catch (_: Exception) {}
            activePushes.remove(streamId)
            sendPushAck(streamId, push.receivedBytes, "error", e.message)
        }
    }

    private fun sendPushAck(streamId: Int, received: Long, status: String, error: String?) {
        val obj = JSONObject().apply {
            put("receivedBytes", received)
            put("status", status)
            if (error != null) put("error", error)
        }
        sendFrame(FRAME_PUSH_ACK, streamId, obj.toString().toByteArray(Charsets.UTF_8))
    }

    private fun emitPushProgress(push: IncomingPush, phase: String) {
        AirdraftBridgeBus.emit(
            mapOf(
                "type" to "push_progress",
                "appName" to push.appName,
                "fileName" to push.fileName,
                "version" to push.version,
                "releaseNote" to push.releaseNote,
                "receivedBytes" to push.receivedBytes,
                "totalBytes" to push.expectedSize,
                "phase" to phase,
                "filePath" to push.tempFile.absolutePath
            )
        )
    }

    private fun sendHello() {
        val obj = JSONObject().apply {
            put("role", "device")
            put("deviceName", "${Build.MANUFACTURER} ${Build.MODEL}".trim())
            put("platform", "android")
            put("androidVersion", Build.VERSION.RELEASE ?: "Android")
            put("adbPort", effectiveAdbPort())
            AdbPortDiscoverer.getLocalWifiIpv4()?.let { put("lanIp", it) }
            put("capabilities", JSONArray(listOf("adb", "push")))
        }
        sendFrame(FRAME_HELLO, 0, obj.toString().toByteArray(Charsets.UTF_8))
    }

    private fun sendAdbPortUpdate(port: Int, lanIp: String?) {
        val obj = JSONObject().apply {
            put("port", port)
            if (lanIp != null) put("lanIp", lanIp)
        }
        sendFrame(FRAME_ADB_PORT_UPDATE, 0, obj.toString().toByteArray(Charsets.UTF_8))
    }

    private fun sendFrame(frameType: Int, streamId: Int, payload: ByteArray) {
        val c = crypto ?: return
        val ws = webSocket ?: return
        val buf = ByteBuffer.allocate(5 + payload.size).order(ByteOrder.BIG_ENDIAN)
        buf.put(frameType.toByte())
        buf.putInt(streamId)
        buf.put(payload)
        try {
            val sealed = c.seal(buf.array())
            bytesOut += sealed.size
            ws.send(sealed.toByteString())
        } catch (_: Exception) {
        }
    }

    private fun closeStream(streamId: Int, notifyPeer: Boolean) {
        streamWriters.remove(streamId)?.shutdownNow()
        val sock = tcpStreams.remove(streamId)
        if (sock != null) {
            try { sock.close() } catch (_: Exception) {}
            if (notifyPeer) sendFrame(FRAME_TCP_CLOSE, streamId, ByteArray(0))
            emitState()
        }
    }

    private fun closeAllStreams() {
        tcpStreams.keys.toList().forEach { closeStream(it, false) }
    }

    private fun disconnectInternal() {
        closeAllStreams()
        webSocket?.close(1000, "user disconnected")
        webSocket = null
        status = "disconnected"
        emitState()
    }

    private fun emitState(error: String? = null) {
        AirdraftBridgeBus.emit(
            mapOf(
                "type" to "state",
                "status" to status,
                "hostName" to hostName,
                "roomCode" to roomCode,
                "adbPort" to effectiveAdbPort(),
                "discoveredAdbPort" to currentAdbPort,
                "lanIp" to (AdbPortDiscoverer.getLocalWifiIpv4() ?: ""),
                "activeStreams" to tcpStreams.size,
                "bytesIn" to bytesIn,
                "bytesOut" to bytesOut,
                "error" to error
            )
        )
    }

    private fun createNotificationChannel() {
        val nm = getSystemService(NotificationManager::class.java)
        val tunnelChannel = NotificationChannel(
            CHANNEL_ID,
            "Airdraft Live Tunnel",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Keeps your encrypted wireless debugging & build push tunnel active"
        }
        val pairChannel = NotificationChannel(
            PAIR_CHANNEL_ID,
            "Wireless Debugging Pairing",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Enter the 6-digit Wireless Debugging pairing code directly from the notification"
        }
        nm.createNotificationChannel(tunnelChannel)
        nm.createNotificationChannel(pairChannel)
    }

    private fun showPairingSearchingNotification() {
        val nm = getSystemService(NotificationManager::class.java)
        val notif = Notification.Builder(this, PAIR_CHANNEL_ID)
            .setContentTitle("Airdraft • Setup Live Debug")
            .setContentText("Tap 'Pair device with pairing code' in Wireless Debugging...")
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setOngoing(true)
            .build()
        nm.notify(PAIR_NOTIF_ID, notif)
    }

    private fun showPairingCodeInputNotification(pairPort: Int) {
        val nm = getSystemService(NotificationManager::class.java)
        val remoteInput = RemoteInput.Builder(KEY_PAIR_CODE)
            .setLabel("6-digit pairing code")
            .build()

        val replyIntent = Intent(this, AirdraftTunnelService::class.java).apply {
            action = ACTION_SUBMIT_PAIR_CODE
        }
        // FLAG_MUTABLE is required on Android 12+ so RemoteInput delivers the user's typed code
        val replyPending = PendingIntent.getService(
            this,
            2,
            replyIntent,
            PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val action = Notification.Action.Builder(null, "Enter Code", replyPending)
            .addRemoteInput(remoteInput)
            .build()

        val notif = Notification.Builder(this, PAIR_CHANNEL_ID)
            .setContentTitle("Pairing screen detected (:$pairPort)")
            .setContentText("Tap 'Enter Code' and type the 6-digit code shown on screen")
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .addAction(action)
            .setOngoing(true)
            .build()
        nm.notify(PAIR_NOTIF_ID, notif)
    }

    private fun showPairingStatusNotification(message: String, ongoing: Boolean) {
        val nm = getSystemService(NotificationManager::class.java)
        val notif = Notification.Builder(this, PAIR_CHANNEL_ID)
            .setContentTitle("Airdraft • Live Debug")
            .setContentText(message)
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setOngoing(ongoing)
            .setAutoCancel(!ongoing)
            .build()
        nm.notify(PAIR_NOTIF_ID, notif)
    }

    private fun buildNotification(subtitle: String): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val openPending = PendingIntent.getActivity(
            this, 0, openIntent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val stopIntent = Intent(this, AirdraftTunnelService::class.java).apply {
            action = ACTION_DISCONNECT
        }
        val stopPending = PendingIntent.getService(
            this, 1, stopIntent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Airdraft")
            .setContentText(subtitle)
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setContentIntent(openPending)
            .setOngoing(true)
            .addAction(
                Notification.Action.Builder(null, "Disconnect", stopPending).build()
            )
            .build()
    }

    private fun updateNotification(subtitle: String) {
        val nm = getSystemService(NotificationManager::class.java)
        nm.notify(NOTIF_ID, buildNotification(subtitle))
    }

    companion object {
        const val ACTION_CONNECT = "dev.airdraft.ACTION_CONNECT"
        const val ACTION_DISCONNECT = "dev.airdraft.ACTION_DISCONNECT"
        const val ACTION_SET_MANUAL_PORT = "dev.airdraft.ACTION_SET_MANUAL_PORT"
        const val ACTION_START_ADB_PAIR_WATCH = "dev.airdraft.ACTION_START_ADB_PAIR_WATCH"
        const val ACTION_SUBMIT_PAIR_CODE = "dev.airdraft.ACTION_SUBMIT_PAIR_CODE"

        const val EXTRA_RELAY_URL = "relayUrl"
        const val EXTRA_ROOM_CODE = "roomCode"
        const val EXTRA_KEY = "key"
        const val EXTRA_HOST_NAME = "hostName"
        const val EXTRA_ADB_PORT = "adbPort"

        private const val KEY_PAIR_CODE = "airdraft_pair_code"
        private const val CHANNEL_ID = "airdraft_tunnel_channel"
        private const val PAIR_CHANNEL_ID = "airdraft_pairing_channel"
        private const val NOTIF_ID = 4747
        private const val PAIR_NOTIF_ID = 4748

        private const val FRAME_HELLO = 0x01
        private const val FRAME_PING = 0x02
        private const val FRAME_PONG = 0x03
        private const val FRAME_TCP_OPEN = 0x10
        private const val FRAME_TCP_OPEN_OK = 0x11
        private const val FRAME_TCP_DATA = 0x12
        private const val FRAME_TCP_CLOSE = 0x13
        private const val FRAME_PUSH_START = 0x20
        private const val FRAME_PUSH_CHUNK = 0x21
        private const val FRAME_PUSH_ACK = 0x22
        private const val FRAME_ADB_PORT_UPDATE = 0x30
        private const val FRAME_ADB_PAIR_REQ = 0x31
        private const val FRAME_ADB_PAIR_RESULT = 0x32

        fun saveBuildRecord(context: Context, push: IncomingPush, sha256: String) {
            // Read the real app label & versionName directly from the APK manifest when available.
            var resolvedAppName = push.appName
            var resolvedVersion = push.version
            try {
                val pm = context.packageManager
                @Suppress("DEPRECATION")
                val pkgInfo = pm.getPackageArchiveInfo(push.tempFile.absolutePath, 0)
                if (pkgInfo != null) {
                    pkgInfo.applicationInfo?.let { appInfo ->
                        appInfo.sourceDir = push.tempFile.absolutePath
                        appInfo.publicSourceDir = push.tempFile.absolutePath
                        val label = pm.getApplicationLabel(appInfo)?.toString()?.trim()
                        if (!label.isNullOrBlank()) {
                            resolvedAppName = label
                        }
                    }
                    val vName = pkgInfo.versionName?.trim()
                    if (resolvedVersion.isBlank() && !vName.isNullOrBlank()) {
                        resolvedVersion = vName
                    }
                }
            } catch (_: Exception) {
            }

            val prefs = context.getSharedPreferences("airdraft_builds", Context.MODE_PRIVATE)
            val existing = JSONArray(prefs.getString("history", "[]") ?: "[]")
            val entry = JSONObject().apply {
                put("id", System.currentTimeMillis().toString())
                put("appName", resolvedAppName)
                put("fileName", push.fileName)
                put("version", resolvedVersion.ifBlank { "dev" })
                put("releaseNote", push.releaseNote)
                put("size", push.expectedSize)
                put("sha256", sha256.take(12))
                put("filePath", push.tempFile.absolutePath)
                put("receivedAt", System.currentTimeMillis())
            }
            val updated = JSONArray()
            updated.put(entry)
            for (i in 0 until minOf(existing.length(), 19)) {
                updated.put(existing.getJSONObject(i))
            }
            prefs.edit().putString("history", updated.toString()).apply()
        }

        fun loadBuildHistory(context: Context): List<Map<String, Any?>> {
            val prefs = context.getSharedPreferences("airdraft_builds", Context.MODE_PRIVATE)
            val arr = JSONArray(prefs.getString("history", "[]") ?: "[]")
            val result = mutableListOf<Map<String, Any?>>()
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val path = o.optString("filePath")
                if (File(path).exists()) {
                    result.add(
                        mapOf(
                            "id" to o.optString("id"),
                            "appName" to o.optString("appName"),
                            "fileName" to o.optString("fileName"),
                            "version" to o.optString("version"),
                            "releaseNote" to o.optString("releaseNote"),
                            "size" to o.optLong("size"),
                            "sha256" to o.optString("sha256"),
                            "filePath" to path,
                            "receivedAt" to o.optLong("receivedAt")
                        )
                    )
                }
            }
            return result
        }

        fun launchApkInstaller(context: Context, apkFile: File) {
            if (!apkFile.exists()) return
            val uri: Uri = FileProvider.getUriForFile(
                context,
                "${context.packageName}.fileprovider",
                apkFile
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            try {
                context.startActivity(intent)
            } catch (_: Exception) {
            }
        }
    }
}
