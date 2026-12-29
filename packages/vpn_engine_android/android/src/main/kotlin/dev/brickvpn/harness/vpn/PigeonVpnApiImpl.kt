package dev.brickvpn.harness.vpn

import android.app.Activity
import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import android.net.VpnService
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONObject
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.security.SecureRandom

/**
 * P3-T13 Part B: thin adapter from the Pigeon host API to the proven Gate A
 * seams. Contains no lifecycle logic beyond argument translation and delegation.
 */
class PigeonVpnApiImpl(
    private val appContext: Context,
    private val coordinator: CommandCoordinator,
    private val prepareChecker: (Context) -> Intent? = { VpnService.prepare(it) },
    activityProvider: () -> Activity? = { null },
    private val stateProvider: () -> VpnState = {
        BrickVpnService.current?.stateMachine?.currentState ?: VpnState.Idle
    },
    private val startServiceLauncher: () -> Unit = {
        ContextCompat.startForegroundService(
            appContext,
            Intent(appContext, BrickVpnService::class.java).setAction(BrickVpnService.ACTION_START),
        )
    },
    private val stopServiceLauncher: () -> Unit = {
        appContext.startService(
            Intent(appContext, BrickVpnService::class.java).setAction(BrickVpnService.ACTION_STOP),
        )
    },
    private val activityStarter: (Activity, Intent, Int) -> Unit = { act, intent, requestCode ->
        act.startActivityForResult(intent, requestCode)
    },
    private val probeConfigFactory: () -> LoopbackProbeConfig = ::defaultLoopbackProbeConfig,
    private val configReloader: suspend (String) -> Boolean = { configJson ->
        BrickVpnService.current?.engine?.reloadConfig(configJson) ?: false
    },
) : VpnEngineHostApi, ActivityAware {

    /**
     * Inputs of the most recent accepted [start], kept so a proxy-sharing
     * change can rebuild the exact same sing-box config and hot-reload it.
     */
    private data class StartSnapshot(
        val outbound: Map<*, *>,
        val isBlock: Boolean,
        val candidates: List<*>?,
        val probeConfig: LoopbackProbeConfig?,
    )

    /** Parsed `proxySharing` wire shape (`ProxySharingConfig.toJson()`). */
    private data class ProxySharingSpec(
        val enabled: Boolean,
        val port: Int,
        val allowLan: Boolean,
        val requireAuth: Boolean,
        val username: String,
        val password: String,
    ) {
        val hasCredentials: Boolean
            get() = username.isNotEmpty() && password.isNotEmpty()

        val exposesLan: Boolean
            get() = allowLan && (!requireAuth || hasCredentials)
    }

    @Volatile
    private var lastStartSnapshot: StartSnapshot? = null

    /** Proxy-sharing map most recently accepted by a live reload. */
    @Volatile
    private var lastAppliedProxySharing: Map<*, *>? = null

    /** Newest proxy-sharing map requested while a reload was in flight. */
    @Volatile
    private var latestProxySharing: Map<*, *>? = null

    /** Serializes live reloads so the newest requested config always wins. */
    private val proxyReloadMutex = Mutex()

    @Volatile
    private var activity: Activity? = activityProvider()

    private var activityBinding: ActivityPluginBinding? = null

    private val prepareLock = Any()
    private var pendingPrepare: CompletableDeferred<VpnConsentStatus>? = null
    private var currentRequestCode: Int = 0

    fun handleActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != currentRequestCode || pendingPrepare == null) return false
        val outcome = if (resultCode == Activity.RESULT_OK) VpnConsentStatus.GRANTED else VpnConsentStatus.DENIED
        synchronized(prepareLock) {
            pendingPrepare?.complete(outcome)
            pendingPrepare = null
        }
        return true
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addActivityResultListener { requestCode, resultCode, _ ->
            handleActivityResult(requestCode, resultCode)
        }
    }

    override fun onDetachedFromActivityForConfigChanges() {}

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
    }

    override fun onDetachedFromActivity() {
        synchronized(prepareLock) {
            pendingPrepare?.complete(VpnConsentStatus.DENIED)
            pendingPrepare = null
        }
        activity = null
        activityBinding = null
    }

    override suspend fun prepare(): VpnConsentStatus {
        val intent = prepareChecker(appContext)
        if (intent == null) return VpnConsentStatus.ALREADY_GRANTED

        val deferred: CompletableDeferred<VpnConsentStatus>
        val isNew: Boolean
        synchronized(prepareLock) {
            val existing = pendingPrepare
            if (existing != null) {
                deferred = existing
                isNew = false
            } else {
                deferred = CompletableDeferred()
                pendingPrepare = deferred
                isNew = true
                currentRequestCode = (currentRequestCode + 1) and 0x7fffffff
            }
        }

        if (!isNew) return deferred.await()

        val act = activity
        if (act == null) {
            synchronized(prepareLock) { pendingPrepare = null }
            deferred.complete(VpnConsentStatus.NO_ACTIVITY)
            return VpnConsentStatus.NO_ACTIVITY
        }

        withContext(Dispatchers.Main.immediate) {
            activityStarter(act, intent, currentRequestCode)
        }
        return deferred.await()
    }

    override suspend fun start(profileJson: Map<String, Any?>): VpnCommandOutcome {
        if (profileJson.isEmpty()) return VpnCommandOutcome.REJECTED_INVALID_CONFIG
        val outbound = profileJson["outbound"] as? Map<*, *>
        if (outbound == null || outbound.isEmpty()) return VpnCommandOutcome.REJECTED_INVALID_CONFIG

        val isBlock = outbound["type"] == "block"
        val candidates = profileJson["candidates"] as? List<*>
        val validCandidates = if (isBlock) emptyList() else filterValidCandidates(candidates)
        val effectiveOutbound: Map<*, *>? = when {
            isBlock -> outbound
            isValidRuntimeOutbound(outbound) -> outbound
            validCandidates.isNotEmpty() -> validCandidates.first()
            else -> null
        }
        if (effectiveOutbound == null) return VpnCommandOutcome.REJECTED_INVALID_CONFIG
        if (prepareChecker(appContext) != null) return VpnCommandOutcome.REJECTED_PERMISSION_DENIED

        val probeConfig = if (isBlock) null else probeConfigFactory()
        val proxySharing = profileJson["proxySharing"] as? Map<*, *>
        val configJson = buildConfigJson(effectiveOutbound, isBlock, candidates, probeConfig, proxySharing)

        val outcome = coordinator.run(CommandKind.START) {
            PendingConfigHolder.put(configJson, probeConfig)
            try {
                startServiceLauncher()
            } catch (t: Throwable) {
                PendingConfigHolder.clearIfMatches(configJson)
                throw t
            }
        }
        if (outcome != VpnCommandOutcome.ACCEPTED) {
            PendingConfigHolder.clearIfMatches(configJson)
        } else {
            lastStartSnapshot = StartSnapshot(effectiveOutbound, isBlock, candidates, probeConfig)
            lastAppliedProxySharing = proxySharing
            latestProxySharing = proxySharing
        }
        return outcome
    }

    /**
     * Applies a proxy-sharing change to the running session without dropping
     * the tunnel.
     *
     * When no session is running the call is a no-op: the next [start] carries
     * the config in its `profileJson`. While a session is starting it waits
     * (bounded) for `Running` and then reloads, so a toggle during the
     * connecting window is not lost. A reload is rejected — leaving the
     * previous configuration in effect — when the port is invalid, collides
     * with the loopback probe port, or is already bound by another process.
     */
    override suspend fun updateProxySharing(proxySharing: Map<String, Any?>): VpnCommandOutcome {
        latestProxySharing = proxySharing
        val snapshot = lastStartSnapshot ?: return VpnCommandOutcome.ACCEPTED
        return proxyReloadMutex.withLock {
            val desired = latestProxySharing ?: proxySharing
            if (!awaitRunningSession()) return VpnCommandOutcome.ACCEPTED
            val spec = parseProxySharing(desired)
            if (spec != null && spec.enabled) {
                if (spec.port !in PROXY_SHARING_MIN_PORT..PROXY_SHARING_MAX_PORT) {
                    return VpnCommandOutcome.FAILED
                }
                if (snapshot.probeConfig?.port == spec.port) {
                    return VpnCommandOutcome.FAILED
                }
                val previous = parseProxySharing(lastAppliedProxySharing)
                val portChanged = previous?.enabled != true || previous.port != spec.port
                if (portChanged && !isProxyPortAvailable(spec.port, spec.exposesLan)) {
                    return VpnCommandOutcome.FAILED
                }
            }
            val configJson = buildConfigJson(
                snapshot.outbound,
                snapshot.isBlock,
                snapshot.candidates,
                snapshot.probeConfig,
                desired,
            )
            if (configReloader(configJson)) {
                lastAppliedProxySharing = desired
                VpnCommandOutcome.ACCEPTED
            } else {
                VpnCommandOutcome.FAILED
            }
        }
    }

    /** True when a session is running, waiting (bounded) through a start. */
    private suspend fun awaitRunningSession(): Boolean {
        val machine = BrickVpnService.current?.stateMachine
        val state = machine?.currentState ?: stateProvider()
        return when (state) {
            VpnState.Running -> true
            VpnState.Preparing, VpnState.Starting -> {
                if (machine == null) return false
                val reached = withTimeoutOrNull(PROXY_RELOAD_WAIT_TIMEOUT_MS) {
                    machine.state.first { it !is VpnState.Preparing && it !is VpnState.Starting }
                }
                reached is VpnState.Running
            }
            else -> false
        }
    }

    /** True when [port] can be bound on the interface the listener will use. */
    private fun isProxyPortAvailable(port: Int, exposeLan: Boolean): Boolean {
        return try {
            ServerSocket().use { socket ->
                socket.reuseAddress = false
                socket.bind(InetSocketAddress(if (exposeLan) "0.0.0.0" else "127.0.0.1", port))
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun parseProxySharing(raw: Map<*, *>?): ProxySharingSpec? {
        if (raw == null) return null
        return ProxySharingSpec(
            enabled = raw["enabled"] as? Boolean ?: false,
            port = (raw["port"] as? Number)?.toInt() ?: DEFAULT_PROXY_SHARING_PORT,
            allowLan = raw["allowLan"] as? Boolean ?: false,
            requireAuth = raw["requireAuth"] as? Boolean ?: true,
            username = (raw["username"] as? String)?.trim().orEmpty(),
            password = (raw["password"] as? String).orEmpty(),
        )
    }

    internal fun buildConfigJson(
        outbound: Map<*, *>,
        isBlock: Boolean,
        candidates: List<*>? = null,
        probeConfig: LoopbackProbeConfig? = null,
        proxySharing: Map<*, *>? = null,
    ): String {
        val root = JSONObject()
        root.put("log", JSONObject().put("level", "info").put("timestamp", false))
        val validCandidates = if (isBlock) emptyList() else filterValidCandidates(candidates)
        val isTcpOnlyHttpSession = if (isBlock) {
            false
        } else if (validCandidates.size >= 2) {
            validCandidates.all {
                (it["type"] as? String)?.trim()?.lowercase() == "http"
            }
        } else {
            val fallbackOutbound = if (isValidRuntimeOutbound(outbound)) {
                outbound
            } else {
                validCandidates.firstOrNull() ?: outbound
            }
            (fallbackOutbound["type"] as? String)?.trim()?.lowercase() == "http"
        }

        val tunAddresses = JSONArray().put("10.111.222.1/24")
        if (!isTcpOnlyHttpSession) {
            tunAddresses.put("fdfe:dcba:9876::1/126")
        }

        val inbounds = JSONArray()
        inbounds.put(
            JSONObject()
                .put("type", "tun")
                .put("tag", "tun-in")
                .put("address", tunAddresses)
                .put("mtu", 1500)
                .put("auto_route", true)
                .put("strict_route", true),
        )
        if (!isBlock && probeConfig != null) {
            inbounds.put(
                JSONObject()
                    .put("type", "http")
                    .put("tag", "probe-in")
                    .put("listen", "127.0.0.1")
                    .put("listen_port", probeConfig.port)
                    .put(
                        "users",
                        JSONArray().put(
                            JSONObject()
                                .put("username", probeConfig.username)
                                .put("password", probeConfig.password),
                        ),
                    ),
            )
        }
        if (!isBlock) {
            val spec = parseProxySharing(proxySharing)
            // `mixed` speaks SOCKS4/4a/5 and HTTP on one port. Loopback by
            // default; LAN exposure asks for credentials unless the user turned
            // authentication off, and a port that collides with the probe
            // listener is skipped so sing-box can always bind both inbounds.
            if (spec != null &&
                spec.enabled &&
                spec.port in PROXY_SHARING_MIN_PORT..PROXY_SHARING_MAX_PORT &&
                spec.port != probeConfig?.port
            ) {
                val inbound = JSONObject()
                    .put("type", "mixed")
                    .put("tag", PROXY_SHARING_INBOUND_TAG)
                    .put("listen", if (spec.exposesLan) "0.0.0.0" else "127.0.0.1")
                    .put("listen_port", spec.port)
                if (spec.exposesLan && spec.requireAuth) {
                    inbound.put(
                        "users",
                        JSONArray().put(
                            JSONObject()
                                .put("username", spec.username)
                                .put("password", spec.password),
                        ),
                    )
                }
                inbounds.put(inbound)
            }
        }
        root.put("inbounds", inbounds)
        val outbounds = JSONArray()
        if (isBlock) {
            outbounds.put(JSONObject().put("type", "block").put("tag", "block-out"))
            root.put("outbounds", outbounds)
            root.put("route", JSONObject().put("auto_detect_interface", true))
        } else {
            val outboundTag: String
            if (validCandidates.size >= 2) {
                outboundTag = "proxy"
                val endpoints = JSONArray()
                val candidateTags = JSONArray()
                validCandidates.forEachIndexed { index, candidate ->
                    val candidateTag = "proxy-$index"
                    candidateTags.put(candidateTag)
                    if (candidate["type"] == "wireguard") {
                        endpoints.put(buildWireGuardEndpoint(candidate, candidateTag))
                    } else {
                        val candidateObj = JSONObject(candidate).put("tag", candidateTag)
                        if (!candidateObj.has("connect_timeout")) {
                            candidateObj.put("connect_timeout", URLTEST_CONNECT_TIMEOUT)
                        }
                        outbounds.put(candidateObj)
                    }
                }
                if (endpoints.length() > 0) {
                    root.put("endpoints", endpoints)
                }
                outbounds.put(
                    JSONObject()
                        .put("type", "urltest")
                        .put("tag", outboundTag)
                        .put("outbounds", candidateTags)
                        .put("url", URLTEST_PROBE_URL)
                        .put("interval", URLTEST_INTERVAL)
                        .put("tolerance", URLTEST_TOLERANCE_MS)
                        .put("idle_timeout", URLTEST_IDLE_TIMEOUT)
                        // v0.4.0 shipped this as `false`: a `urltest` switch must
                        // not tear down the established flows that are already
                        // riding the previous winner.
                        .put("interrupt_exist_connections", false),
                )
            } else {
                val fallbackOutbound = if (isValidRuntimeOutbound(outbound)) {
                    outbound
                } else {
                    validCandidates.firstOrNull() ?: outbound
                }
                outboundTag = (fallbackOutbound["tag"] as? String)?.takeIf { it.isNotBlank() } ?: "proxy"
                val isWireGuard = fallbackOutbound["type"] == "wireguard"
                if (isWireGuard) {
                    root.put("endpoints", JSONArray().put(buildWireGuardEndpoint(fallbackOutbound, outboundTag)))
                } else {
                    val primaryOutbound = JSONObject(fallbackOutbound).put("tag", outboundTag)
                    outbounds.put(primaryOutbound)
                }
            }
            outbounds.put(JSONObject().put("type", "direct").put("tag", "direct-out"))
            root.put("outbounds", outbounds)

            // v1.14.4 typed DNS servers (`address` legacy format was removed in 1.14.0).
            // `dns-direct` omits `detour` intentionally: common/dialer/detour.go rejects
            // detouring to an empty direct outbound; default dialer routes direct via
            // route.auto_detect_interface = true.
            val dnsServers = JSONArray()
            dnsServers.put(
                JSONObject()
                    .put("type", "udp")
                    .put("tag", "dns-direct")
                    .put("server", "1.1.1.1"),
            )
            if (isTcpOnlyHttpSession) {
                // Phase 2C: In-memory FakeIP translates tun-in domain lookups into
                // 198.18.0.0/15 IPv4 addresses so sing-box restores the FQDN before
                // outbound/http issues HTTP CONNECT <domain>:443 (instead of raw IP).
                dnsServers.put(
                    JSONObject()
                        .put("tag", "dns-fakeip")
                        .put("type", "fakeip")
                        .put("inet4_range", "198.18.0.0/15"),
                )
            }
            // P10-HF1 / v1.14.4 fix: plain UDP/TCP DNS is intercepted on Iranian
            // carriers, HTTP/2 DoH stalls 10.0s on dead ClientConn pools, and DoT
            // (tls) pools idle sockets across silent proxy drops causing 2s+ retries;
            // forcing HTTP/1.1 ALPN with Connection: close uses a fresh encrypted
            // DoH connection per query inside outboundTag with a bounded 4s timeout.
            val dnsRemote = JSONObject()
                .put("type", "https")
                .put("tag", "dns-remote")
                .put("server", if (isTcpOnlyHttpSession) "cloudflare-dns.com" else "1.1.1.1")
                .put("path", "/dns-query")
                .put("detour", outboundTag)
                .put("headers", JSONObject().put("Connection", "close"))
                .put(
                    "tls",
                    JSONObject()
                        .put("enabled", true)
                        .put("alpn", JSONArray().put("http/1.1")),
                )
            // Phase 2C-F1: dns-remote deliberately has NO `domain_resolver`. With `detour` set,
            // sing-box (common/dialer/dialer.go:65) then hands the DoH hostname to the detour
            // outbound unresolved, so the HTTP proxy resolves it outside Iran. A
            // `domain_resolver` here made sing-box resolve it locally through `dns-direct`
            // (plain UDP/53 outside the tunnel), which Iranian carriers poison
            // (cloudflare-dns.com -> 10.10.34.36), breaking every non-FakeIP DNS query.
            dnsServers.put(dnsRemote)
            val dnsObj = JSONObject()
                .put("servers", dnsServers)
                .put("final", "dns-remote")
                .put("strategy", "ipv4_only")
                .put("timeout", "4s")
            if (isTcpOnlyHttpSession) {
                dnsObj.put(
                    "rules",
                    JSONArray().put(
                        JSONObject()
                            .put("inbound", JSONArray().put("tun-in"))
                            .put("query_type", JSONArray().put("A").put("AAAA"))
                            .put("server", "dns-fakeip"),
                    ),
                )
            }
            root.put("dns", dnsObj)

            val routeRules = JSONArray()
            if (isTcpOnlyHttpSession) {
                // Placed strictly before `sniff`: hijacks port-53 DNS into FakeIP/DoH,
                // rejects all UDP and IPv6 immediately with `no_drop: true` so QUIC and
                // IPv6 literals fail fast cleanly, and avoids silent drops.
                routeRules.put(
                    JSONObject()
                        .put("port", 53)
                        .put("action", "hijack-dns"),
                )
                routeRules.put(
                    JSONObject()
                        .put("network", "udp")
                        .put("action", "reject")
                        .put("method", "default")
                        .put("no_drop", true),
                )
                routeRules.put(
                    JSONObject()
                        .put("ip_version", 6)
                        .put("action", "reject")
                        .put("method", "default")
                        .put("no_drop", true),
                )
                routeRules.put(JSONObject().put("action", "sniff"))
                routeRules.put(
                    JSONObject()
                        .put("protocol", "dns")
                        .put("action", "hijack-dns"),
                )
            } else {
                routeRules.put(JSONObject().put("action", "sniff"))
                routeRules.put(
                    JSONObject()
                        .put("protocol", "dns")
                        .put("action", "hijack-dns"),
                )
                // Reject Chrome QUIC (UDP:443) locally so HTTPS falls back to TCP:443 cleanly
                // instead of stalling on free proxies that blackhole UDP.
                routeRules.put(
                    JSONObject()
                        .put("network", "udp")
                        .put("port", 443)
                        .put("action", "reject"),
                )
            }
            root.put(
                "route",
                JSONObject()
                    .put("auto_detect_interface", true)
                    .put("default_domain_resolver", "dns-direct")
                    .put("rules", routeRules)
                    .put("final", outboundTag),
            )
        }
        return root.toString()
    }

    private fun buildWireGuardEndpoint(outbound: Map<*, *>, tag: String): JSONObject {
        val endpoint = JSONObject()
            .put("type", "wireguard")
            .put("tag", tag)
            .put("system", (outbound["system_interface"] as? Boolean) ?: false)
        (outbound["mtu"] as? Number)?.let { endpoint.put("mtu", it.toInt()) }
        (outbound["workers"] as? Number)?.let { endpoint.put("workers", it.toInt()) }
        val localAddresses = JSONArray()
        when (val rawAddr = outbound["local_address"]) {
            is Iterable<*> -> rawAddr.filterIsInstance<String>().forEach { localAddresses.put(it) }
            is Array<*> -> rawAddr.filterIsInstance<String>().forEach { localAddresses.put(it) }
            is String -> if (rawAddr.isNotBlank()) localAddresses.put(rawAddr)
        }
        endpoint.put("address", localAddresses)
        (outbound["private_key"] as? String)?.let { endpoint.put("private_key", it) }

        val peer = JSONObject()
        (outbound["server"] as? String)?.let { peer.put("address", it) }
        (outbound["server_port"] as? Number)?.let { peer.put("port", it.toInt()) }
        (outbound["peer_public_key"] as? String)?.let { peer.put("public_key", it) }
        (outbound["pre_shared_key"] as? String)?.takeIf { it.isNotBlank() }?.let {
            peer.put("pre_shared_key", it)
        }
        val reservedRaw = outbound["reserved"]
        if (reservedRaw is Iterable<*>) {
            val reserved = JSONArray()
            reservedRaw.filterIsInstance<Number>().forEach { reserved.put(it.toInt()) }
            if (reserved.length() > 0) peer.put("reserved", reserved)
        }
        peer.put("allowed_ips", JSONArray().put("0.0.0.0/0").put("::/0"))

        endpoint.put("peers", JSONArray().put(peer))
        return endpoint
    }

    override suspend fun stop(): VpnCommandOutcome {
        return when (stateProvider()) {
            VpnState.Idle,
            VpnState.Stopped,
            VpnState.Stopping,
            VpnState.Revoked -> VpnCommandOutcome.REJECTED_BUSY

            VpnState.Preparing,
            VpnState.Starting,
            VpnState.Running,
            is VpnState.Error -> coordinator.run(CommandKind.STOP) {
                stopServiceLauncher()
            }
        }
    }

    override fun getStatus(): VpnStateEvent {
        val state = stateProvider()
        return VpnStateEvent(
            state = state.toNativeState(),
            errorReason = (state as? VpnState.Error)?.reason,
        )
    }

    private fun filterValidCandidates(candidates: List<*>?): List<Map<*, *>> =
        (candidates ?: emptyList<Any?>())
            .mapNotNull { it as? Map<*, *> }
            .filter { it.isNotEmpty() && it["type"] != "block" && isValidRuntimeOutbound(it) }
            .take(MAX_URLTEST_CANDIDATES)

    private fun VpnState.toNativeState(): VpnNativeState = when (this) {
        VpnState.Idle -> VpnNativeState.IDLE
        VpnState.Preparing -> VpnNativeState.PREPARING
        VpnState.Starting -> VpnNativeState.STARTING
        VpnState.Running -> VpnNativeState.RUNNING
        VpnState.Stopping -> VpnNativeState.STOPPING
        VpnState.Stopped -> VpnNativeState.STOPPED
        is VpnState.Error -> VpnNativeState.ERROR
        VpnState.Revoked -> VpnNativeState.REVOKED
    }

    internal companion object {
        const val MAX_URLTEST_CANDIDATES = 10
        const val PROXY_SHARING_INBOUND_TAG = "proxy-sharing-in"
        const val DEFAULT_PROXY_SHARING_PORT = 10808
        const val PROXY_SHARING_MIN_PORT = 1024
        const val PROXY_SHARING_MAX_PORT = 65535
        const val PROXY_RELOAD_WAIT_TIMEOUT_MS = 20_000L
        const val URLTEST_CONNECT_TIMEOUT = "3s"
        // Strict urltest health check: a domain blocked inside Iran. A
        // candidate only counts as healthy when it can actually reach blocked
        // content through the tunnel (gstatic is allowed in Iran and proves
        // nothing about circumvention).
        const val URLTEST_PROBE_URL = "https://www.youtube.com/favicon.ico"
        const val URLTEST_INTERVAL = "2m"
        const val URLTEST_TOLERANCE_MS = 150
        const val URLTEST_IDLE_TIMEOUT = "15m"

        /**
         * Returns false when an outbound would fail `libbox` startup before dial,
         * e.g. a Shadowsocks-2022 outbound with invalid Base64 PSK or wrong key length.
         */
        internal fun isValidRuntimeOutbound(outbound: Map<*, *>): Boolean {
            if (outbound.isEmpty()) return false
            val type = (outbound["type"] as? String)?.trim()?.lowercase() ?: return false
            if (type != "shadowsocks") return true
            val method = (outbound["method"] as? String)?.trim()?.lowercase() ?: return true
            if (!method.startsWith("2022-blake3-")) return true
            val password = outbound["password"] as? String ?: return false
            return isValidSs2022Key(method, password)
        }

        private fun isValidSs2022Key(method: String, password: String): Boolean {
            val requiredBytes: Int
            val allowMultiKey: Boolean
            when (method) {
                "2022-blake3-aes-128-gcm" -> {
                    requiredBytes = 16
                    allowMultiKey = true
                }
                "2022-blake3-aes-256-gcm" -> {
                    requiredBytes = 32
                    allowMultiKey = true
                }
                "2022-blake3-chacha20-poly1305" -> {
                    requiredBytes = 32
                    allowMultiKey = false
                }
                else -> return false
            }
            if (password.isEmpty()) return false
            val parts = password.split(':')
            if (!allowMultiKey && parts.size > 1) return false
            return parts.all { strictStdBase64DecodedLength(it) == requiredBytes }
        }

        private fun strictStdBase64DecodedLength(input: String): Int? {
            if (input.isEmpty() || input.length % 4 != 0) return null
            var decodedBytes = 0
            var i = 0
            while (i < input.length) {
                val c0 = input[i]
                val c1 = input[i + 1]
                val c2 = input[i + 2]
                val c3 = input[i + 3]
                if (!isStdBase64Char(c0) || !isStdBase64Char(c1)) return null
                val isLastBlock = i + 4 == input.length
                decodedBytes += when {
                    c2 == '=' && c3 == '=' -> {
                        if (!isLastBlock) return null
                        1
                    }
                    c2 == '=' -> return null
                    c3 == '=' -> {
                        if (!isLastBlock || !isStdBase64Char(c2)) return null
                        2
                    }
                    else -> {
                        if (!isStdBase64Char(c2) || !isStdBase64Char(c3)) return null
                        3
                    }
                }
                i += 4
            }
            return decodedBytes
        }

        private fun isStdBase64Char(ch: Char): Boolean =
            ch in 'A'..'Z' || ch in 'a'..'z' || ch in '0'..'9' || ch == '+' || ch == '/'

        private val secureRandom = SecureRandom()

        /**
         * Non-secret loopback proxy username.
         *
         * sing-box logs `inbound/http[probe-in]: [<username>] ...` at INFO for
         * every probe connection, so this value is public by construction. It
         * is therefore a fixed constant, never a per-session secret. The
         * password below is the only credential, and sing-box never logs it.
         */
        internal const val PROBE_IN_USERNAME = "brick-probe"

        internal fun defaultLoopbackProbeConfig(): LoopbackProbeConfig {
            val port = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { it.localPort }
            return LoopbackProbeConfig(
                port = port,
                username = PROBE_IN_USERNAME,
                password = randomHexToken(16),
            )
        }

        private fun randomHexToken(numBytes: Int): String {
            val bytes = ByteArray(numBytes)
            secureRandom.nextBytes(bytes)
            val sb = StringBuilder(numBytes * 2)
            for (b in bytes) {
                val v = b.toInt() and 0xff
                sb.append("0123456789abcdef"[v ushr 4])
                sb.append("0123456789abcdef"[v and 0x0f])
            }
            return sb.toString()
        }
    }
}