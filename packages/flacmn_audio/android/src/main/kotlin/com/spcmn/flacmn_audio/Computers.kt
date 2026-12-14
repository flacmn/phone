package com.spcmn.flacmn_audio

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import java.net.Inet4Address

/** Computers running flacmn on the home network, found over DNS-SD (`_flacmn._tcp`, Bonjour's), for receiving
 *  albums. Browsing runs only while Dart listens (the Receive screen is open). Each one is sent as id, name, host (an
 *  IPv4 address when there is one) and port. Android resolves one service at a time, so they wait their turn. */
class Computers(context: Context) : EventChannel.StreamHandler {
    private val nsd = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    // Wi-Fi drops multicast (mDNS answers included) unless an app holds this lock, on some phones even for the
    // system's own NsdManager: without it a Pixel 2 XL on Android 11 found nothing (2026-11-30), though the computer
    // was advertising and reachable. Held only while browsing; it costs battery.
    private val multicast = (context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager)
        ?.createMulticastLock("flacmn computers")?.apply { setReferenceCounted(false) }
    private val main = Handler(Looper.getMainLooper())
    private var events: EventChannel.EventSink? = null
    private var browsing: NsdManager.DiscoveryListener? = null
    private val found = mutableMapOf<String, Map<String, Any>>()   // service name -> the computer
    private val waiting = ArrayDeque<NsdServiceInfo>()
    private var resolving = false
    private var generation = 0                                       // so answers after a stop are ignored

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
        events = sink
        stop()
        val gen = generation
        val l = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(type: String) {}
            override fun onDiscoveryStopped(type: String) {}
            override fun onStartDiscoveryFailed(type: String, code: Int) {}
            override fun onStopDiscoveryFailed(type: String, code: Int) {}

            override fun onServiceFound(s: NsdServiceInfo) = main.post {
                if (gen != generation) return@post
                waiting.addLast(s)
                resolveNext()
            }.let {}

            override fun onServiceLost(s: NsdServiceInfo) = main.post {
                if (gen != generation) return@post
                waiting.removeAll { it.serviceName == s.serviceName }
                if (found.remove(s.serviceName) != null) send()
            }.let {}
        }
        browsing = l
        multicast?.acquire()
        nsd.discoverServices("_flacmn._tcp", NsdManager.PROTOCOL_DNS_SD, l)
        send()
    }

    override fun onCancel(arguments: Any?) {
        stop()
        events = null
    }

    private fun stop() {
        generation++
        browsing?.let {
            try {
                nsd.stopServiceDiscovery(it)
            } catch (_: Exception) {
            }
        }
        browsing = null
        if (multicast?.isHeld == true) multicast.release()
        waiting.clear()
        resolving = false
        found.clear()
    }

    @Suppress("DEPRECATION")   // resolveService: its replacement, registerServiceInfoCallback, is Android 14 and on
    private fun resolveNext() {
        if (resolving) return
        val s = waiting.removeFirstOrNull() ?: return
        resolving = true
        val gen = generation
        nsd.resolveService(s, object : NsdManager.ResolveListener {
            override fun onResolveFailed(s: NsdServiceInfo, code: Int) = main.post { done(gen) }.let {}

            override fun onServiceResolved(s: NsdServiceInfo) = main.post {
                if (gen == generation && s.port > 0) {
                    val txt = s.attributes.mapValues { (_, v) -> v?.toString(Charsets.UTF_8) ?: "" }
                    found[s.serviceName] = mapOf("id" to (txt["id"] ?: s.serviceName),
                        "name" to (txt["name"] ?: s.serviceName), "host" to host(s), "port" to s.port,
                        "kind" to (txt["kind"] ?: ""))
                    send()
                }
                done(gen)
            }.let {}
        })
    }

    private fun done(gen: Int) {
        if (gen != generation) return
        resolving = false
        resolveNext()
    }

    @Suppress("DEPRECATION")
    private fun host(s: NsdServiceInfo): String {
        val all = if (Build.VERSION.SDK_INT >= 34) s.hostAddresses else listOfNotNull(s.host)
        val a = all.firstOrNull { it is Inet4Address } ?: all.firstOrNull()
        return a?.hostAddress ?: ""
    }

    private fun send() {
        events?.success(found.values.toList())
    }
}
