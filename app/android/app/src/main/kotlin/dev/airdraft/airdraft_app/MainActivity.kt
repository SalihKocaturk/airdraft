package dev.airdraft.airdraft_app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var pendingPairUri: String? = null
    private var previewDiscoverer: AdbPortDiscoverer? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        handleIncomingIntent(intent)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.airdraft/events")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    AirdraftBridgeBus.listener = { payload ->
                        mainHandler.post { eventSink?.success(payload) }
                    }
                    // Immediately sync live ForegroundService state when app reopens
                    AirdraftBridgeBus.lastState?.let { latest ->
                        mainHandler.post { eventSink?.success(latest) }
                    }
                    pendingPairUri?.let { uri ->
                        pendingPairUri = null
                        mainHandler.post {
                            eventSink?.success(mapOf("type" to "deep_link_pair", "uri" to uri))
                        }
                    }
                    // Start lightweight mDNS port probe while UI is visible
                    previewDiscoverer?.stop()
                    previewDiscoverer = AdbPortDiscoverer(
                        context = this@MainActivity,
                        onPortFound = { port, lanIp ->
                            mainHandler.post {
                                eventSink?.success(
                                    mapOf(
                                        "type" to "adb_probe",
                                        "adbPort" to port,
                                        "lanIp" to (lanIp ?: "")
                                    )
                                )
                            }
                        }
                    ).also { it.start() }
                }

                override fun onCancel(arguments: Any?) {
                    AirdraftBridgeBus.listener = null
                    previewDiscoverer?.stop()
                    previewDiscoverer = null
                    eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.airdraft/bridge")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "connect" -> {
                        val intent = Intent(this, AirdraftTunnelService::class.java).apply {
                            action = AirdraftTunnelService.ACTION_CONNECT
                            putExtra(AirdraftTunnelService.EXTRA_RELAY_URL, call.argument<String>("relayUrl"))
                            putExtra(AirdraftTunnelService.EXTRA_ROOM_CODE, call.argument<String>("roomCode"))
                            putExtra(AirdraftTunnelService.EXTRA_KEY, call.argument<String>("key"))
                            putExtra(AirdraftTunnelService.EXTRA_HOST_NAME, call.argument<String>("hostName"))
                            putExtra(AirdraftTunnelService.EXTRA_ADB_PORT, call.argument<Int>("adbPort") ?: 0)
                        }
                        startForegroundService(intent)
                        result.success(true)
                    }
                    "disconnect" -> {
                        val intent = Intent(this, AirdraftTunnelService::class.java).apply {
                            action = AirdraftTunnelService.ACTION_DISCONNECT
                        }
                        startService(intent)
                        result.success(true)
                    }
                    "setManualAdbPort" -> {
                        val port = call.argument<Int>("port") ?: 0
                        val intent = Intent(this, AirdraftTunnelService::class.java).apply {
                            action = AirdraftTunnelService.ACTION_SET_MANUAL_PORT
                            putExtra(AirdraftTunnelService.EXTRA_ADB_PORT, port)
                        }
                        startService(intent)
                        result.success(true)
                    }
                    "getBuildHistory" -> {
                        result.success(AirdraftTunnelService.loadBuildHistory(this))
                    }
                    "installApk" -> {
                        val path = call.argument<String>("filePath")
                        if (path != null) {
                            AirdraftTunnelService.launchApkInstaller(this, File(path))
                            result.success(true)
                        } else {
                            result.error("NO_PATH", "Missing filePath", null)
                        }
                    }
                    "getDeviceInfo" -> {
                        result.success(
                            mapOf(
                                "deviceName" to "${Build.MANUFACTURER} ${Build.MODEL}".trim(),
                                "androidVersion" to (Build.VERSION.RELEASE ?: "Android"),
                                "lanIp" to (AdbPortDiscoverer.getLocalWifiIpv4() ?: ""),
                                "canInstallPackages" to packageManager.canRequestPackageInstalls(),
                                "onboardingDone" to getSharedPreferences("airdraft_pairing", MODE_PRIVATE)
                                    .getBoolean("onboardingDone", false),
                                "adbPaired" to getSharedPreferences("airdraft_pairing", MODE_PRIVATE)
                                    .getBoolean("adbPaired", false)
                            )
                        )
                    }
                    "setOnboardingDone" -> {
                        val done = call.argument<Boolean>("done") ?: true
                        val adbPaired = call.argument<Boolean>("adbPaired")
                        val editor = getSharedPreferences("airdraft_pairing", MODE_PRIVATE).edit()
                            .putBoolean("onboardingDone", done)
                        if (adbPaired != null) editor.putBoolean("adbPaired", adbPaired)
                        editor.apply()
                        result.success(true)
                    }
                    "openWirelessDebugging" -> {
                        try {
                            startActivity(Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS))
                        } catch (_: Exception) {
                            startActivity(Intent(Settings.ACTION_SETTINGS))
                        }
                        result.success(true)
                    }
                    "startAutoAdbPair" -> {
                        if (Build.VERSION.SDK_INT >= 33 &&
                            ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.POST_NOTIFICATIONS
                            ) != PackageManager.PERMISSION_GRANTED
                        ) {
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                9001
                            )
                            result.success("needs_notification_permission")
                        } else {
                            val svc = Intent(this, AirdraftTunnelService::class.java).apply {
                                action = AirdraftTunnelService.ACTION_START_ADB_PAIR_WATCH
                            }
                            startService(svc)
                            try {
                                startActivity(Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS))
                            } catch (_: Exception) {
                                startActivity(Intent(Settings.ACTION_SETTINGS))
                            }
                            result.success("started")
                        }
                    }
                    "openInstallPermission" -> {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName")
                        )
                        startActivity(intent)
                        result.success(true)
                    }
                    "savePairing" -> {
                        val prefs = getSharedPreferences("airdraft_pairing", MODE_PRIVATE)
                        prefs.edit()
                            .putString("roomCode", call.argument<String>("roomCode") ?: "")
                            .putString("key", call.argument<String>("key") ?: "")
                            .putString("relayUrl", call.argument<String>("relayUrl") ?: "")
                            .putString("hostName", call.argument<String>("hostName") ?: "")
                            .putInt("manualAdbPort", call.argument<Int>("manualAdbPort") ?: 0)
                            .apply()
                        result.success(true)
                    }
                    "loadPairing" -> {
                        val prefs = getSharedPreferences("airdraft_pairing", MODE_PRIVATE)
                        val room = prefs.getString("roomCode", "") ?: ""
                        if (room.isEmpty()) {
                            result.success(null)
                        } else {
                            result.success(
                                mapOf(
                                    "roomCode" to room,
                                    "key" to (prefs.getString("key", "") ?: ""),
                                    "relayUrl" to (prefs.getString("relayUrl", "") ?: ""),
                                    "hostName" to (prefs.getString("hostName", "") ?: ""),
                                    "manualAdbPort" to prefs.getInt("manualAdbPort", 0)
                                )
                            )
                        }
                    }
                    "scanQrCode" -> {
                        val options = GmsBarcodeScannerOptions.Builder()
                            .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
                            .enableAutoZoom()
                            .build()
                        val scanner = GmsBarcodeScanning.getClient(this, options)
                        scanner.startScan()
                            .addOnSuccessListener { barcode ->
                                result.success(barcode.rawValue)
                            }
                            .addOnCanceledListener {
                                result.success(null)
                            }
                            .addOnFailureListener { e ->
                                result.error("SCAN_ERROR", e.message ?: "QR scan failed", null)
                            }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIncomingIntent(intent)
    }

    private fun handleIncomingIntent(intent: Intent?) {
        val data = intent?.data ?: return
        if (data.scheme == "airdraft" && data.host == "pair") {
            val uriStr = data.toString()
            if (eventSink != null) {
                mainHandler.post {
                    eventSink?.success(mapOf("type" to "deep_link_pair", "uri" to uriStr))
                }
            } else {
                pendingPairUri = uriStr
            }
        }
    }
}
