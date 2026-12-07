package dev.airdraft.airdraft_app

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import java.net.Inet4Address
import java.net.NetworkInterface

class AdbPortDiscoverer(
    private val context: Context,
    private val onPortFound: (Int, String?) -> Unit,
    private val onPairingPortFound: ((Int, String?) -> Unit)? = null
) {
    private val nsdManager = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private var connectListener: NsdManager.DiscoveryListener? = null
    private var pairingListener: NsdManager.DiscoveryListener? = null

    @Volatile
    var discoveredPort: Int = 0
        private set
    @Volatile
    var discoveredHost: String? = null
        private set
    @Volatile
    var pairingPort: Int = 0
        private set
    @Volatile
    var pairingHost: String? = null
        private set

    fun start() {
        stopConnectDiscovery()
        val listener = createListener(isPairing = false)
        connectListener = listener
        try {
            nsdManager.discoverServices(CONNECT_SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (_: Exception) {
        }
    }

    fun startPairingDiscovery() {
        stopPairingDiscovery()
        pairingPort = 0
        pairingHost = null
        val listener = createListener(isPairing = true)
        pairingListener = listener
        try {
            nsdManager.discoverServices(PAIRING_SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (_: Exception) {
        }
    }

    fun stopPairingDiscovery() {
        pairingListener?.let {
            try {
                nsdManager.stopServiceDiscovery(it)
            } catch (_: Exception) {
            }
        }
        pairingListener = null
    }

    private fun stopConnectDiscovery() {
        connectListener?.let {
            try {
                nsdManager.stopServiceDiscovery(it)
            } catch (_: Exception) {
            }
        }
        connectListener = null
    }

    fun stop() {
        stopConnectDiscovery()
        stopPairingDiscovery()
    }

    private fun createListener(isPairing: Boolean): NsdManager.DiscoveryListener {
        val localIp = getLocalWifiIpv4()
        return object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {}
            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                try {
                    @Suppress("DEPRECATION")
                    nsdManager.resolveService(serviceInfo, object : NsdManager.ResolveListener {
                        override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {}
                        override fun onServiceResolved(resolved: NsdServiceInfo) {
                            val hostIp = resolved.host?.hostAddress
                            val currentIp = getLocalWifiIpv4()
                            if (currentIp == null || hostIp == currentIp || hostIp == "127.0.0.1") {
                                if (resolved.port > 0) {
                                    val chosenHost = hostIp ?: currentIp ?: localIp
                                    if (isPairing) {
                                        pairingPort = resolved.port
                                        pairingHost = chosenHost
                                        onPairingPortFound?.invoke(resolved.port, chosenHost)
                                    } else if (resolved.port != discoveredPort || chosenHost != discoveredHost) {
                                        discoveredPort = resolved.port
                                        discoveredHost = chosenHost
                                        onPortFound(resolved.port, chosenHost)
                                    }
                                }
                            }
                        }
                    })
                } catch (_: Exception) {
                }
            }
            override fun onServiceLost(serviceInfo: NsdServiceInfo) {}
            override fun onDiscoveryStopped(serviceType: String) {}
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                if (isPairing) stopPairingDiscovery() else stopConnectDiscovery()
            }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
                if (isPairing) stopPairingDiscovery() else stopConnectDiscovery()
            }
        }
    }

    companion object {
        private const val CONNECT_SERVICE_TYPE = "_adb-tls-connect._tcp."
        private const val PAIRING_SERVICE_TYPE = "_adb-tls-pairing._tcp."

        fun getLocalWifiIpv4(): String? {
            try {
                val interfaces = NetworkInterface.getNetworkInterfaces() ?: return null
                for (intf in interfaces) {
                    if (!intf.isUp || intf.isLoopback) continue
                    for (addr in intf.inetAddresses) {
                        if (addr is Inet4Address && !addr.isLoopbackAddress) {
                            val host = addr.hostAddress ?: continue
                            if (host.startsWith("192.168.") || host.startsWith("10.") || host.startsWith("172.")) {
                                return host
                            }
                        }
                    }
                }
            } catch (_: Exception) {
            }
            return null
        }
    }
}
