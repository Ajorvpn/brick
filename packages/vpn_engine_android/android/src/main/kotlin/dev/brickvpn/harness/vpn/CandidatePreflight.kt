package dev.brickvpn.harness.vpn

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import org.json.JSONArray
import org.json.JSONObject
import java.net.InetSocketAddress
import java.net.Socket

/**
 * Pre-start candidate selection for a `urltest` pool.
 *
 * Why this exists: sing-box's `urltest` does not pick a winner until its first
 * full probing round finishes, and until then it sends traffic through the
 * first member of its `outbounds` list. With the old order, a dead or
 * Iran-blocked first candidate caused the startup data-plane gate to fail in
 * under three seconds even when healthy candidates were in the pool.
 *
 * This preflight probes candidate endpoints directly and in parallel (bounded
 * by [DEFAULT_PROBE_TIMEOUT_MS]) and moves the first reachable candidate (the
 * one with the lowest connect latency) to the front of the urltest membership
 * list. It only reorders membership tags: `proxy-<i>` tags and their indexes
 * stay unchanged, so the Dart country mapping for the winning tag remains
 * correct. All ten candidates stay in the pool for normal `urltest` failover.
 */
internal object CandidatePreflight {

    internal data class Endpoint(val tag: String, val host: String, val port: Int)

    internal data class ProbeResult(val tag: String, val reachable: Boolean, val latencyMs: Long)

    internal const val DEFAULT_PROBE_TIMEOUT_MS = 1_500

    /**
     * Extracts the candidate endpoints of the config's `urltest` group in
     * membership order. Supports regular outbounds (`server`/`server_port`)
     * and WireGuard endpoints (`peers[0].address`/`peers[0].port`). Returns an
     * empty list when the config has no urltest group or fewer than two
     * resolvable endpoints.
     */
    internal fun extractUrlTestEndpoints(configJson: String): List<Endpoint> {
        return try {
            val root = JSONObject(configJson)
            val outbounds = root.optJSONArray("outbounds") ?: return emptyList()
            var urlTest: JSONObject? = null
            val byTag = HashMap<String, JSONObject>()
            for (i in 0 until outbounds.length()) {
                val obj = outbounds.optJSONObject(i) ?: continue
                val tag = obj.optString("tag")
                if (obj.optString("type") == "urltest") urlTest = obj
                if (tag.isNotEmpty()) byTag[tag] = obj
            }
            val endpoints = root.optJSONArray("endpoints")
            if (endpoints != null) {
                for (i in 0 until endpoints.length()) {
                    val obj = endpoints.optJSONObject(i) ?: continue
                    val tag = obj.optString("tag")
                    if (tag.isNotEmpty()) byTag[tag] = obj
                }
            }
            val group = urlTest ?: return emptyList()
            val members = group.optJSONArray("outbounds") ?: return emptyList()
            val result = mutableListOf<Endpoint>()
            for (i in 0 until members.length()) {
                val tag = members.optString(i)
                val obj = byTag[tag] ?: continue
                endpointOf(tag, obj)?.let { result.add(it) }
            }
            result
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun endpointOf(tag: String, obj: JSONObject): Endpoint? {
        if (obj.optString("type") == "wireguard") {
            val peer = obj.optJSONArray("peers")?.optJSONObject(0) ?: return null
            val host = peer.optString("address").takeIf { it.isNotBlank() } ?: return null
            val port = peer.optInt("port", 0)
            if (port !in 1..65535) return null
            return Endpoint(tag, host, port)
        }
        val host = obj.optString("server").takeIf { it.isNotBlank() } ?: return null
        val port = obj.optInt("server_port", 0)
        if (port !in 1..65535) return null
        return Endpoint(tag, host, port)
    }

    /** Returns the reachable candidate with the lowest latency, or null. */
    internal fun firstReachableTag(results: List<ProbeResult>): String? =
        results.filter { it.reachable }.minByOrNull { it.latencyMs }?.tag

    /**
     * Moves [tag] to the front of the urltest group's `outbounds` membership
     * array while leaving every `proxy-<i>` tag and outbound definition in
     * place, so winner-tag-to-candidate-country mapping does not shift.
     */
    internal fun preferCandidateInConfig(configJson: String, tag: String): String {
        return try {
            val root = JSONObject(configJson)
            val outbounds = root.optJSONArray("outbounds") ?: return configJson
            for (i in 0 until outbounds.length()) {
                val obj = outbounds.optJSONObject(i) ?: continue
                if (obj.optString("type") != "urltest") continue
                val members = obj.optJSONArray("outbounds") ?: return configJson
                val existing = (0 until members.length()).map { members.optString(it) }
                if (tag !in existing || existing.firstOrNull() == tag) return configJson
                val reordered = listOf(tag) + existing.filter { it != tag }
                obj.put("outbounds", JSONArray(reordered))
                return root.toString()
            }
            configJson
        } catch (_: Throwable) {
            configJson
        }
    }

    internal suspend fun probeEndpoints(
        endpoints: List<Endpoint>,
        timeoutMs: Int = DEFAULT_PROBE_TIMEOUT_MS,
        tcpProbe: suspend (Endpoint, Int) -> Long? = ::defaultTcpProbe,
    ): List<ProbeResult> = coroutineScope {
        endpoints.map { endpoint ->
            async(Dispatchers.IO) {
                val latency = try {
                    tcpProbe(endpoint, timeoutMs)
                } catch (_: Throwable) {
                    null
                }
                ProbeResult(endpoint.tag, latency != null, latency ?: Long.MAX_VALUE)
            }
        }.awaitAll()
    }

    internal suspend fun selectFirstReachable(
        configJson: String,
        timeoutMs: Int = DEFAULT_PROBE_TIMEOUT_MS,
        tcpProbe: suspend (Endpoint, Int) -> Long? = ::defaultTcpProbe,
    ): String? {
        val endpoints = extractUrlTestEndpoints(configJson)
        if (endpoints.size < 2) return null
        return firstReachableTag(probeEndpoints(endpoints, timeoutMs, tcpProbe))
    }

    /**
     * Returns [configJson] with the first reachable candidate moved to the
     * front of its urltest group, or the original JSON when probing finds no
     * reachable candidate (or there is no urltest group).
     */
    internal suspend fun preflightConfig(
        configJson: String,
        timeoutMs: Int = DEFAULT_PROBE_TIMEOUT_MS,
        tcpProbe: suspend (Endpoint, Int) -> Long? = ::defaultTcpProbe,
    ): String {
        val tag = selectFirstReachable(configJson, timeoutMs, tcpProbe) ?: return configJson
        return preferCandidateInConfig(configJson, tag)
    }

    private suspend fun defaultTcpProbe(endpoint: Endpoint, timeoutMs: Int): Long? {
        val startedAt = System.nanoTime()
        return try {
            Socket().use { socket ->
                socket.connect(InetSocketAddress(endpoint.host, endpoint.port), timeoutMs)
                (System.nanoTime() - startedAt) / 1_000_000L
            }
        } catch (_: Throwable) {
            null
        }
    }
}
