package com.osmium.osmium_mobile

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

internal class VpnStatusStream(context: Context, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private val manager = context.getSystemService(ConnectivityManager::class.java)
    private val channel = EventChannel(messenger, "com.osmium.mobile/vpn_status")
    private var callback: ConnectivityManager.NetworkCallback? = null

    init {
        channel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stop()
        val service = manager ?: return events.endOfStream()
        val listener = object : ConnectivityManager.NetworkCallback() {
            private var current: Network? = null
            private var lastStatus: Triple<Network?, Boolean, Boolean>? = null

            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                if (callback !== this) return
                current = network
                publish(
                    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN),
                    capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                )
            }

            override fun onLost(network: Network) {
                if (callback !== this || current != network) return
                current = null
                publish(false, false)
            }

            private fun publish(active: Boolean, validated: Boolean) {
                val next = Triple(current, active, validated)
                val previous = lastStatus
                if (next == previous) return
                lastStatus = next
                events.success(mapOf("vpn" to active, "changed" to (previous != null)))
            }
        }
        callback = listener
        try {
            service.registerDefaultNetworkCallback(listener, Handler(Looper.getMainLooper()))
        } catch (_: RuntimeException) {
            callback = null
            val capabilities = runCatching {
                service.activeNetwork?.let { service.getNetworkCapabilities(it) }
            }.getOrNull()
            if (capabilities != null) {
                events.success(capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN))
            }
            events.endOfStream()
        }
    }

    override fun onCancel(arguments: Any?) = stop()

    private fun stop() {
        val listener = callback ?: return
        callback = null
        runCatching { manager?.unregisterNetworkCallback(listener) }
    }

    fun close() {
        stop()
        channel.setStreamHandler(null)
    }
}
