package com.osmium.osmium_mobile

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper
import java.net.Inet4Address
import java.nio.ByteBuffer

internal class LanNetworks(context: Context) : ConnectivityManager.NetworkCallback() {
    private val manager = context.getSystemService(ConnectivityManager::class.java)
    private var listening = false
    private var defaultNetwork: Network? = null
    private val addresses = mutableMapOf<Network, IntArray>()
    private val defaultObserver = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = selectDefault(network)

        override fun onLost(network: Network) {
            if (network == defaultNetwork) selectDefault(null)
        }
    }

    init {
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        try {
            val handler = Handler(Looper.getMainLooper())
            manager?.registerNetworkCallback(request, this, handler)
            listening = manager != null
            manager?.registerDefaultNetworkCallback(defaultObserver, handler)
        } catch (_: RuntimeException) {
            defaultNetwork = null
        }
    }

    private fun selectDefault(network: Network?) {
        if (!listening || defaultNetwork == network) return
        defaultNetwork = network
        for ((link, ips) in addresses) publish(link, ips)
    }

    private fun publish(network: Network, ips: IntArray) {
        nativeUpdate(network.networkHandle, if (network == defaultNetwork) intArrayOf() else ips)
    }

    override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) {
        if (!listening) return
        val ips = properties.linkAddresses.mapNotNull { link ->
            val ip = link.address as? Inet4Address ?: return@mapNotNull null
            if (!ip.isSiteLocalAddress || link.prefixLength !in 1..31) return@mapNotNull null
            ByteBuffer.wrap(ip.address).int
        }.toIntArray()
        addresses[network] = ips
        publish(network, ips)
    }

    override fun onLost(network: Network) {
        if (!listening) return
        addresses.remove(network)
        nativeUpdate(network.networkHandle, intArrayOf())
    }

    fun close() {
        if (!listening) return
        listening = false
        runCatching { manager?.unregisterNetworkCallback(this) }
        runCatching { manager?.unregisterNetworkCallback(defaultObserver) }
        addresses.clear()
        nativeUpdate(0L, intArrayOf())
    }

    private external fun nativeUpdate(network: Long, addresses: IntArray)
}
