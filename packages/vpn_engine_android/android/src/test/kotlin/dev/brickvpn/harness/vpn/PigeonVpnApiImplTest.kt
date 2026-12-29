package dev.brickvpn.harness.vpn

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.net.InetAddress
import java.net.ServerSocket

@OptIn(ExperimentalCoroutinesApi::class)
class PigeonVpnApiImplTest {

    private val testDispatcher = StandardTestDispatcher()
    private val dummyContext: Context = ContextWrapper(null)
    private var hubListener: ((CommandKind, VpnCommandResult) -> Unit)? = null
    private lateinit var coordinator: CommandCoordinator

    @Before
    fun setUp() {
        Dispatchers.setMain(testDispatcher)
        hubListener = null
        PendingConfigHolder.clear()
        coordinator = CommandCoordinator(
            setListener = { hubListener = it },
            mainDispatcher = testDispatcher,
        )
    }

    @After
    fun tearDown() {
        Dispatchers.resetMain()
        hubListener = null
        PendingConfigHolder.clear()
    }

    // ------------------------------------------------------------- start()

    @Test
    fun `start with empty profileJson returns REJECTED_INVALID_CONFIG immediately`() = runTest(testDispatcher) {
        var prepareCheckerCalled = false
        var startLauncherCalled = false

        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { prepareCheckerCalled = true; null },
            startServiceLauncher = { startLauncherCalled = true },
        )

        val outcome = impl.start(emptyMap())

        assertEquals(VpnCommandOutcome.REJECTED_INVALID_CONFIG, outcome)
        assertFalse("prepareChecker must not be called", prepareCheckerCalled)
        assertFalse("startServiceLauncher must not be called", startLauncherCalled)
    }

    @Test
    fun `start with permission denied returns REJECTED_PERMISSION_DENIED without starting service`() = runTest(testDispatcher) {
        var startLauncherCalled = false

        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { Intent() },
            startServiceLauncher = { startLauncherCalled = true },
        )

        val outcome = impl.start(mapOf("outbound" to mapOf("type" to "block")))

        assertEquals(VpnCommandOutcome.REJECTED_PERMISSION_DENIED, outcome)
        assertFalse("startServiceLauncher must not be called", startLauncherCalled)
    }

    @Test
    fun `start with valid config and permission dispatches through coordinator and returns outcome`() = runTest(testDispatcher) {
        var startLauncherCalled = false

        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = { startLauncherCalled = true },
        )

        val profile = mapOf("outbound" to mapOf("type" to "block"))

        val deferredOutcome = async {
            impl.start(profile)
        }
        runCurrent()

        assertTrue("startServiceLauncher must be dispatched", startLauncherCalled)
        hubListener?.invoke(CommandKind.START, VpnCommandResult.Accepted)
        runCurrent()

        assertEquals(VpnCommandOutcome.ACCEPTED, deferredOutcome.await())
    }

    @Test
    fun `start with missing outbound returns REJECTED_INVALID_CONFIG`() = runTest(testDispatcher) {
        var startLauncherCalled = false

        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = { startLauncherCalled = true },
        )

        val outcome = impl.start(mapOf("profile" to "test-data"))

        assertEquals(VpnCommandOutcome.REJECTED_INVALID_CONFIG, outcome)
        assertFalse("startServiceLauncher must not be called", startLauncherCalled)
    }

    @Test
    fun `start with empty outbound returns REJECTED_INVALID_CONFIG`() = runTest(testDispatcher) {
        var startLauncherCalled = false

        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = { startLauncherCalled = true },
        )

        val outcome = impl.start(mapOf("outbound" to emptyMap<String, Any?>()))

        assertEquals(VpnCommandOutcome.REJECTED_INVALID_CONFIG, outcome)
        assertFalse("startServiceLauncher must not be called", startLauncherCalled)
    }

    @Test
    fun `start with valid config places generated JSON into PendingConfigHolder`() = runTest(testDispatcher) {
        var startLauncherCalled = false

        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = { startLauncherCalled = true },
        )

        val profile = mapOf("outbound" to mapOf("type" to "direct", "tag" to "proxy"))

        val deferredOutcome = async {
            impl.start(profile)
        }
        runCurrent()

        val pending = PendingConfigHolder.take()
        assertNotNull(pending)
        val json = org.json.JSONObject(pending!!)
        assertTrue("pending config must contain dns block for non-block outbound", json.has("dns"))
        val outbounds = json.getJSONArray("outbounds")
        val firstOutbound = outbounds.getJSONObject(0)
        assertEquals("proxy", firstOutbound.getString("tag"))
        val secondOutbound = outbounds.getJSONObject(1)
        assertEquals("direct", secondOutbound.getString("type"))
        assertEquals("direct-out", secondOutbound.getString("tag"))
        assertEquals("proxy", json.getJSONObject("route").getString("final"))
        val dnsServer = json.getJSONObject("dns").getJSONArray("servers").getJSONObject(0)
        assertEquals("udp", dnsServer.getString("type"))
        assertEquals("1.1.1.1", dnsServer.getString("server"))
        assertFalse(dnsServer.has("detour"))

        hubListener?.invoke(CommandKind.START, VpnCommandResult.Accepted)
        runCurrent()

        assertEquals(VpnCommandOutcome.ACCEPTED, deferredOutcome.await())
    }

    @Test
    fun `start with outbound lacking tag injects tag proxy and matching route final`() = runTest(testDispatcher) {
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = {},
        )

        val profile = mapOf(
            "outbound" to mapOf(
                "type" to "vless",
                "server" to "example.com",
                "server_port" to 443,
                "uuid" to "00000000-0000-0000-0000-000000000000",
            ),
        )

        val deferredOutcome = async { impl.start(profile) }
        runCurrent()

        val pending = PendingConfigHolder.take()
        assertNotNull(pending)
        val json = org.json.JSONObject(pending!!)
        val outbounds = json.getJSONArray("outbounds")
        val firstOutbound = outbounds.getJSONObject(0)
        assertEquals("proxy", firstOutbound.getString("tag"))
        val secondOutbound = outbounds.getJSONObject(1)
        assertEquals("direct", secondOutbound.getString("type"))
        assertEquals("direct-out", secondOutbound.getString("tag"))
        assertEquals("proxy", json.getJSONObject("route").getString("final"))
        val dnsServer = json.getJSONObject("dns").getJSONArray("servers").getJSONObject(0)
        assertEquals("udp", dnsServer.getString("type"))
        assertEquals("1.1.1.1", dnsServer.getString("server"))
        assertFalse(dnsServer.has("detour"))

        hubListener?.invoke(CommandKind.START, VpnCommandResult.Accepted)
        runCurrent()
        assertEquals(VpnCommandOutcome.ACCEPTED, deferredOutcome.await())
    }

    @Test
    fun `start with block outbound places valid block config into PendingConfigHolder`() = runTest(testDispatcher) {
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = {},
        )

        val profile = mapOf("outbound" to mapOf("type" to "block"))

        val deferredOutcome = async { impl.start(profile) }
        runCurrent()

        val pending = PendingConfigHolder.take()
        assertNotNull(pending)
        val json = org.json.JSONObject(pending!!)
        val outbounds = json.getJSONArray("outbounds")
        val firstOutbound = outbounds.getJSONObject(0)
        assertEquals("block", firstOutbound.getString("type"))
        assertEquals("block-out", firstOutbound.getString("tag"))
        assertFalse(json.has("dns"))

        hubListener?.invoke(CommandKind.START, VpnCommandResult.Accepted)
        runCurrent()
        assertEquals(VpnCommandOutcome.ACCEPTED, deferredOutcome.await())
    }

    // -------------------------------------------------------------- stop() (Decision D1)

    @Test
    fun `stop in Idle, Stopped, Stopping, or Revoked returns REJECTED_BUSY without sending intent`() = runTest(testDispatcher) {
        val busyStates = listOf(
            VpnState.Idle,
            VpnState.Stopped,
            VpnState.Stopping,
            VpnState.Revoked,
        )

        for (state in busyStates) {
            var stopLauncherCount = 0
            val impl = PigeonVpnApiImpl(
                appContext = dummyContext,
                coordinator = coordinator,
                stateProvider = { state },
                stopServiceLauncher = { stopLauncherCount++ },
            )

            val outcome = impl.stop()

            assertEquals("State $state should return REJECTED_BUSY", VpnCommandOutcome.REJECTED_BUSY, outcome)
            assertEquals("stopServiceLauncher must never be called for $state", 0, stopLauncherCount)
        }
    }

    @Test
    fun `stop in Preparing, Starting, Running, or Error dispatches STOP and returns outcome`() = runTest(testDispatcher) {
        val activeStates = listOf(
            VpnState.Preparing,
            VpnState.Starting,
            VpnState.Running,
            VpnState.Error("test error"),
        )

        for (state in activeStates) {
            var stopLauncherCount = 0
            val impl = PigeonVpnApiImpl(
                appContext = dummyContext,
                coordinator = coordinator,
                stateProvider = { state },
                stopServiceLauncher = { stopLauncherCount++ },
            )

            val deferredOutcome = async {
                impl.stop()
            }
            runCurrent()

            assertEquals("stopServiceLauncher should be called once for $state", 1, stopLauncherCount)
            hubListener?.invoke(CommandKind.STOP, VpnCommandResult.Accepted)
            runCurrent()

            assertEquals("State $state should complete with ACCEPTED", VpnCommandOutcome.ACCEPTED, deferredOutcome.await())
        }
    }

    // --------------------------------------------------------- getStatus()

    @Test
    fun `getStatus maps all 8 VpnState variants to VpnNativeState correctly`() {
        val mappings = listOf(
            VpnState.Idle to (VpnNativeState.IDLE to null),
            VpnState.Preparing to (VpnNativeState.PREPARING to null),
            VpnState.Starting to (VpnNativeState.STARTING to null),
            VpnState.Running to (VpnNativeState.RUNNING to null),
            VpnState.Stopping to (VpnNativeState.STOPPING to null),
            VpnState.Stopped to (VpnNativeState.STOPPED to null),
            VpnState.Revoked to (VpnNativeState.REVOKED to null),
            VpnState.Error("boom") to (VpnNativeState.ERROR to "boom"),
        )

        for ((state, expected) in mappings) {
            val (expectedNative, expectedReason) = expected
            val impl = PigeonVpnApiImpl(
                appContext = dummyContext,
                coordinator = coordinator,
                stateProvider = { state },
            )

            val status = impl.getStatus()
            assertEquals("Native state for $state", expectedNative, status.state)
            assertEquals("Error reason for $state", expectedReason, status.errorReason)
        }
    }

    // ----------------------------------------------------------- prepare() (R2)

    @Test
    fun `prepare when already granted returns ALREADY_GRANTED`() = runTest(testDispatcher) {
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
        )

        val status = impl.prepare()
        assertEquals(VpnConsentStatus.ALREADY_GRANTED, status)
    }

    @Test
    fun `prepare when consent required but activity is null returns NO_ACTIVITY`() = runTest(testDispatcher) {
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { Intent() },
            activityProvider = { null },
        )

        val status = impl.prepare()
        assertEquals(VpnConsentStatus.NO_ACTIVITY, status)
    }

    @Test
    fun `prepare when detached from activity while pending returns DENIED`() = runTest(testDispatcher) {
        val dummyActivity = object : Activity() {}
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { Intent() },
            activityProvider = { dummyActivity },
            activityStarter = { _, _, _ -> },
        )

        val deferred = async { impl.prepare() }
        runCurrent()

        impl.onDetachedFromActivity()
        runCurrent()

        assertEquals(VpnConsentStatus.DENIED, deferred.await())
    }

    @Test
    fun `prepare completes with GRANTED on RESULT_OK via handleActivityResult`() = runTest(testDispatcher) {
        val dummyActivity = object : Activity() {}
        var capturedRequestCode = -1
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { Intent() },
            activityProvider = { dummyActivity },
            activityStarter = { _, _, code -> capturedRequestCode = code },
        )

        val deferred = async { impl.prepare() }
        runCurrent()

        val handled = impl.handleActivityResult(capturedRequestCode, Activity.RESULT_OK)
        runCurrent()

        assertTrue(handled)
        assertEquals(VpnConsentStatus.GRANTED, deferred.await())
    }

    @Test
    fun `prepare completes with DENIED on RESULT_CANCELED via handleActivityResult`() = runTest(testDispatcher) {
        val dummyActivity = object : Activity() {}
        var capturedRequestCode = -1
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { Intent() },
            activityProvider = { dummyActivity },
            activityStarter = { _, _, code -> capturedRequestCode = code },
        )

        val deferred = async { impl.prepare() }
        runCurrent()

        val handled = impl.handleActivityResult(capturedRequestCode, Activity.RESULT_CANCELED)
        runCurrent()

        assertTrue(handled)
        assertEquals(VpnConsentStatus.DENIED, deferred.await())
    }

    @Test
    fun `concurrent prepare calls reuse existing deferred`() = runTest(testDispatcher) {
        val dummyActivity = object : Activity() {}
        var capturedRequestCode = -1
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { Intent() },
            activityProvider = { dummyActivity },
            activityStarter = { _, _, code -> capturedRequestCode = code },
        )

        val deferred1 = async { impl.prepare() }
        val deferred2 = async { impl.prepare() }
        runCurrent()

        val handled = impl.handleActivityResult(capturedRequestCode, Activity.RESULT_OK)
        runCurrent()

        assertTrue(handled)
        assertEquals(VpnConsentStatus.GRANTED, deferred1.await())
        assertEquals(VpnConsentStatus.GRANTED, deferred2.await())
    }

    @Test
    fun `handleActivityResult with mismatched request code returns false and leaves pending`() = runTest(testDispatcher) {
        val dummyActivity = object : Activity() {}
        var capturedRequestCode = -1
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { Intent() },
            activityProvider = { dummyActivity },
            activityStarter = { _, _, code -> capturedRequestCode = code },
        )

        val deferred = async { impl.prepare() }
        runCurrent()

        val handled = impl.handleActivityResult(capturedRequestCode + 999, Activity.RESULT_OK)
        runCurrent()

        assertFalse(handled)
        assertFalse(deferred.isCompleted)

        // Complete cleanly with correct code
        impl.handleActivityResult(capturedRequestCode, Activity.RESULT_OK)
        runCurrent()
        assertEquals(VpnConsentStatus.GRANTED, deferred.await())
    }

    // ------------------------------------------------------------- P7-T3 DNS & Hardening

    @Test
    fun `buildConfigJson enforces DNS bootstrap, TUN hijack, strict_route and zero remote rule sets`() {
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
        )
        val outbound = mapOf(
            "type" to "vless",
            "tag" to "tokyo-proxy",
            "server" to "node.example.com",
            "server_port" to 443,
        )
        val jsonStr = impl.buildConfigJson(outbound, isBlock = false)
        val root = org.json.JSONObject(jsonStr)

        // 1. Zero remote rule_set URLs
        assertFalse("Configuration must not contain remote rule_set", root.has("rule_set"))

        // 2. Strict route on TUN inbound, aligned MTU 1500, IPv4 + ULA IPv6, no legacy sniff
        val inbounds = root.getJSONArray("inbounds")
        val tun = inbounds.getJSONObject(0)
        assertEquals("tun", tun.getString("type"))
        assertEquals(1500, tun.getInt("mtu"))
        val tunAddrs = tun.getJSONArray("address")
        assertEquals(2, tunAddrs.length())
        assertEquals("10.111.222.1/24", tunAddrs.getString(0))
        assertEquals("fdfe:dcba:9876::1/126", tunAddrs.getString(1))
        assertTrue("TUN inbound must set strict_route = true", tun.getBoolean("strict_route"))
        assertTrue("TUN inbound must set auto_route = true", tun.getBoolean("auto_route"))
        assertFalse("tun-in must not contain legacy sniff field", tun.has("sniff"))

        // 3. Typed v1.14.4 DNS configuration: bootstrap resolver & remote tunnel resolver
        val dns = root.getJSONObject("dns")
        val dnsServers = dns.getJSONArray("servers")
        var hasDnsRemote = false
        var hasDnsDirect = false
        for (i in 0 until dnsServers.length()) {
            val server = dnsServers.getJSONObject(i)
            assertFalse("v1.14.4 DNS server must not use legacy address key", server.has("address"))
            val tag = server.getString("tag")
            if (tag == "dns-remote") {
                hasDnsRemote = true
                assertEquals("https", server.getString("type"))
                assertEquals("1.1.1.1", server.getString("server"))
                assertEquals("/dns-query", server.getString("path"))
                assertEquals("tokyo-proxy", server.getString("detour"))
                assertEquals("close", server.getJSONObject("headers").getString("Connection"))
                val tls = server.getJSONObject("tls")
                assertTrue(tls.getBoolean("enabled"))
                val alpn = tls.getJSONArray("alpn")
                assertEquals(1, alpn.length())
                assertEquals("http/1.1", alpn.getString(0))
            } else if (tag == "dns-direct") {
                hasDnsDirect = true
                assertEquals("udp", server.getString("type"))
                assertEquals("1.1.1.1", server.getString("server"))
                assertFalse(
                    "dns-direct must omit detour to avoid empty direct outbound error",
                    server.has("detour"),
                )
            }
        }
        assertTrue("Must include dns-remote server", hasDnsRemote)
        assertTrue("Must include direct bootstrap dns-direct server", hasDnsDirect)
        assertEquals("dns-remote", dns.getString("final"))
        assertEquals("ipv4_only", dns.getString("strategy"))
        assertEquals("4s", dns.getString("timeout"))
        assertFalse("Deprecated dns.rules outbound:any must be omitted", dns.has("rules"))

        // 4. Route: v1.14.4 rule actions (sniff + hijack-dns + QUIC reject) & default_domain_resolver
        val route = root.getJSONObject("route")
        assertEquals("tokyo-proxy", route.getString("final"))
        assertEquals("dns-direct", route.getString("default_domain_resolver"))
        val routeRules = route.getJSONArray("rules")
        assertEquals(3, routeRules.length())
        assertEquals("sniff", routeRules.getJSONObject(0).getString("action"))
        val dnsHijack = routeRules.getJSONObject(1)
        assertEquals("dns", dnsHijack.getString("protocol"))
        assertEquals("hijack-dns", dnsHijack.getString("action"))
        val quicReject = routeRules.getJSONObject(2)
        assertEquals("udp", quicReject.getString("network"))
        assertEquals(443, quicReject.getInt("port"))
        assertEquals("reject", quicReject.getString("action"))
    }

    // ------------------------------------------------ v1.14.4 schema regression guards

    @Test
    fun `buildConfigJson emits strict v1_14_4 route, typed DNS, and no removed dns outbound`() {
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
        )
        val outbound = mapOf(
            "type" to "shadowsocks",
            "tag" to "ss-proxy",
            "server" to "node.example.com",
            "server_port" to 8388,
        )
        val root = org.json.JSONObject(impl.buildConfigJson(outbound, isBlock = false))

        // 1. Removed dns special outbound must NOT appear.
        val outbounds = root.getJSONArray("outbounds")
        for (i in 0 until outbounds.length()) {
            val candidate = outbounds.getJSONObject(i)
            assertFalse(
                "Removed v1.10.7 dns outbound must not be emitted",
                candidate.optString("type") == "dns",
            )
        }

        // 2. Route rules must use v1.14.4 actions: [sniff, protocol:dns -> hijack-dns, udp:443 -> reject].
        val route = root.getJSONObject("route")
        assertEquals("dns-direct", route.getString("default_domain_resolver"))
        val rules = route.getJSONArray("rules")
        assertEquals(3, rules.length())
        assertEquals("sniff", rules.getJSONObject(0).getString("action"))
        val hijack = rules.getJSONObject(1)
        assertEquals("dns", hijack.getString("protocol"))
        assertEquals("hijack-dns", hijack.getString("action"))
        assertFalse(hijack.has("outbound"))
        val quicReject = rules.getJSONObject(2)
        assertEquals("udp", quicReject.getString("network"))
        assertEquals(443, quicReject.getInt("port"))
        assertEquals("reject", quicReject.getString("action"))

        // 3. TUN must NOT set legacy sniff field and must align MTU 1500 + dual-stack addrs.
        val tun = root.getJSONArray("inbounds").getJSONObject(0)
        assertFalse("tun-in must not contain removed sniff field", tun.has("sniff"))
        assertEquals(1500, tun.getInt("mtu"))

        // 4. Typed DNS servers: udp + HTTP/1.1 DoH (Connection: close) with ipv4_only + 4s timeout.
        val dnsObj = root.getJSONObject("dns")
        assertEquals("ipv4_only", dnsObj.getString("strategy"))
        assertEquals("4s", dnsObj.getString("timeout"))
        val dnsServers = dnsObj.getJSONArray("servers")
        var remoteServerObj: org.json.JSONObject? = null
        for (i in 0 until dnsServers.length()) {
            val server = dnsServers.getJSONObject(i)
            assertFalse(server.has("address"))
            if (server.getString("tag") == "dns-remote") {
                remoteServerObj = server
            }
        }
        val remote = remoteServerObj!!
        assertEquals("ss-proxy", remote.getString("detour"))
        assertEquals("https", remote.getString("type"))
        assertEquals("1.1.1.1", remote.getString("server"))
        assertEquals("/dns-query", remote.getString("path"))
        assertEquals("close", remote.getJSONObject("headers").getString("Connection"))
        val remoteTls = remote.getJSONObject("tls")
        assertTrue(remoteTls.getBoolean("enabled"))
        assertEquals(1, remoteTls.getJSONArray("alpn").length())
        assertEquals("http/1.1", remoteTls.getJSONArray("alpn").getString(0))

        // 5. Block (Gate A) config stays lean: no dns, no route rules, no sniff.
        val blockRoot = org.json.JSONObject(impl.buildConfigJson(mapOf("type" to "block"), isBlock = true))
        assertFalse(blockRoot.getJSONObject("route").has("rules"))
        assertFalse(blockRoot.getJSONArray("inbounds").getJSONObject(0).has("sniff"))
    }

    @Test
    fun `buildConfigJson translates legacy wireguard outbound into v1_14_4 endpoints`() {
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
        )
        val outbound = mapOf(
            "type" to "wireguard",
            "tag" to "wg-proxy",
            "server" to "198.51.100.10",
            "server_port" to 51820,
            "system_interface" to false,
            "local_address" to listOf("10.0.0.2/32"),
            "private_key" to "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
            "peer_public_key" to "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=",
            "pre_shared_key" to "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC=",
            "reserved" to listOf(1, 2, 3),
            "mtu" to 1420,
        )
        val root = org.json.JSONObject(impl.buildConfigJson(outbound, isBlock = false))

        // Outbounds must not contain removed wireguard outbound type
        val outbounds = root.getJSONArray("outbounds")
        for (i in 0 until outbounds.length()) {
            assertFalse(
                "wireguard must not appear in outbounds",
                outbounds.getJSONObject(i).optString("type") == "wireguard",
            )
        }

        // Top-level endpoints[0] must carry translated WireGuardEndpointOptions + peers[0]
        val endpoints = root.getJSONArray("endpoints")
        assertEquals(1, endpoints.length())
        val ep = endpoints.getJSONObject(0)
        assertEquals("wireguard", ep.getString("type"))
        assertEquals("wg-proxy", ep.getString("tag"))
        assertEquals(false, ep.getBoolean("system"))
        assertEquals(1420, ep.getInt("mtu"))
        assertEquals("10.0.0.2/32", ep.getJSONArray("address").getString(0))
        val peers = ep.getJSONArray("peers")
        assertEquals(1, peers.length())
        val peer = peers.getJSONObject(0)
        assertEquals("198.51.100.10", peer.getString("address"))
        assertEquals(51820, peer.getInt("port"))
        assertEquals("BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=", peer.getString("public_key"))
        assertEquals("CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC=", peer.getString("pre_shared_key"))
        assertEquals("0.0.0.0/0", peer.getJSONArray("allowed_ips").getString(0))
        assertEquals("::/0", peer.getJSONArray("allowed_ips").getString(1))
        assertEquals("wg-proxy", root.getJSONObject("route").getString("final"))
    }

    @Test
    fun `BrickVpnService lockdown transitions maintain state across lifecycle`() {
        assertFalse(BrickVpnService.isLockdownEnabled)
        BrickVpnService.setLockdown(true)
        assertTrue(BrickVpnService.isLockdownEnabled)
        BrickVpnService.setLockdown(false)
        assertFalse(BrickVpnService.isLockdownEnabled)
    }

    @Test
    fun `SecureStorageHelper round-trip encrypts and decrypts with enc v1 envelope`() {
        val secret = "super-sensitive-uuid-12345-secret"
        val encrypted = dev.brickvpn.harness.SecureStorageHelper.encrypt(secret)
        assertTrue(encrypted.startsWith("enc:v1:"))
        assertFalse(encrypted.contains(secret))

        val decrypted = dev.brickvpn.harness.SecureStorageHelper.decrypt(encrypted)
        assertEquals(secret, decrypted)
    }

    @Test(expected = Exception::class)
    fun `SecureStorageHelper rejects tampered ciphertext`() {
        val secret = "another-secret"
        val encrypted = dev.brickvpn.harness.SecureStorageHelper.encrypt(secret)
        val prefix = "enc:v1:"
        val payload = encrypted.substring(prefix.length)
        // Flip one character in base64 payload
        val tamperedChar = if (payload.last() == 'A') 'B' else 'A'
        val tampered = prefix + payload.dropLast(1) + tamperedChar
        dev.brickvpn.harness.SecureStorageHelper.decrypt(tampered)
    }

    // ------------------------------------------------------------- urltest pool

    @Test
    fun `buildConfigJson with 3 candidates emits urltest group and 3s connect_timeout`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val primary = mapOf("type" to "shadowsocks", "server" to "198.51.100.1", "server_port" to 8388)
        val backup1 = mapOf("type" to "vless", "server" to "198.51.100.2", "server_port" to 443)
        val backup2 = mapOf("type" to "trojan", "server" to "198.51.100.3", "server_port" to 443, "connect_timeout" to "5s")

        val root = org.json.JSONObject(
            impl.buildConfigJson(primary, isBlock = false, candidates = listOf(primary, backup1, backup2)),
        )

        val outbounds = root.getJSONArray("outbounds")
        // proxy-0, proxy-1, proxy-2, urltest("proxy"), direct-out
        assertEquals(5, outbounds.length())
        assertEquals("proxy-0", outbounds.getJSONObject(0).getString("tag"))
        assertEquals("3s", outbounds.getJSONObject(0).getString("connect_timeout"))
        assertEquals("proxy-1", outbounds.getJSONObject(1).getString("tag"))
        assertEquals("3s", outbounds.getJSONObject(1).getString("connect_timeout"))
        assertEquals("proxy-2", outbounds.getJSONObject(2).getString("tag"))
        assertEquals("5s", outbounds.getJSONObject(2).getString("connect_timeout"))

        val urltest = outbounds.getJSONObject(3)
        assertEquals("urltest", urltest.getString("type"))
        assertEquals("proxy", urltest.getString("tag"))
        assertEquals("https://www.youtube.com/favicon.ico", urltest.getString("url"))
        assertEquals("2m", urltest.getString("interval"))
        assertEquals(150, urltest.getInt("tolerance"))
        assertEquals("15m", urltest.getString("idle_timeout"))
        // v0.4.0 keeps established flows alive across a `urltest` switch.
        assertFalse(urltest.getBoolean("interrupt_exist_connections"))
        val memberTags = urltest.getJSONArray("outbounds")
        assertEquals(3, memberTags.length())
        assertEquals("proxy-0", memberTags.getString(0))
        assertEquals("proxy-1", memberTags.getString(1))
        assertEquals("proxy-2", memberTags.getString(2))

        assertEquals("direct", outbounds.getJSONObject(4).getString("type"))
        assertEquals("direct-out", outbounds.getJSONObject(4).getString("tag"))

        val dns = root.getJSONObject("dns")
        assertEquals("4s", dns.getString("timeout"))
        assertEquals("dns-remote", dns.getString("final"))
        val dnsServers = dns.getJSONArray("servers")
        assertEquals(2, dnsServers.length())
        val dnsRemote = dnsServers.getJSONObject(1)
        assertEquals("dns-remote", dnsRemote.getString("tag"))
        assertEquals("https", dnsRemote.getString("type"))
        assertEquals("proxy", dnsRemote.getString("detour"))
        assertEquals("close", dnsRemote.getJSONObject("headers").getString("Connection"))
        assertEquals("http/1.1", dnsRemote.getJSONObject("tls").getJSONArray("alpn").getString(0))

        assertEquals("proxy", root.getJSONObject("route").getString("final"))
    }

    @Test
    fun `buildConfigJson with single candidate falls back to single outbound without urltest`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val primary = mapOf("type" to "shadowsocks", "server" to "198.51.100.1", "server_port" to 8388)

        val root = org.json.JSONObject(
            impl.buildConfigJson(primary, isBlock = false, candidates = listOf(primary)),
        )

        val outbounds = root.getJSONArray("outbounds")
        assertEquals(2, outbounds.length())
        assertEquals("shadowsocks", outbounds.getJSONObject(0).getString("type"))
        assertEquals("proxy", outbounds.getJSONObject(0).getString("tag"))
        assertFalse(outbounds.getJSONObject(0).has("connect_timeout"))
        assertEquals("direct", outbounds.getJSONObject(1).getString("type"))
    }

    @Test
    fun `buildConfigJson caps candidates at 10 and ignores block or empty maps`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val primary = mapOf("type" to "vless", "server" to "198.51.100.0", "server_port" to 443)
        val candidates = listOf(
            emptyMap<String, Any>(),
            mapOf("type" to "block"),
        ) + (0 until 13).map { i ->
            mapOf("type" to "vless", "server" to "198.51.100.$i", "server_port" to 443)
        }

        val root = org.json.JSONObject(
            impl.buildConfigJson(primary, isBlock = false, candidates = candidates),
        )

        val outbounds = root.getJSONArray("outbounds")
        // 10 candidate outbounds + urltest("proxy") + direct-out = 12
        assertEquals(12, outbounds.length())
        val urltest = outbounds.getJSONObject(10)
        assertEquals("urltest", urltest.getString("type"))
        assertEquals(10, urltest.getJSONArray("outbounds").length())
        assertEquals("proxy-0", urltest.getJSONArray("outbounds").getString(0))
        assertEquals("proxy-9", urltest.getJSONArray("outbounds").getString(9))
    }

    @Test
    fun `buildConfigJson ignores candidates when isBlock is true`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val block = mapOf("type" to "block")
        val backup = mapOf("type" to "vless", "server" to "198.51.100.2", "server_port" to 443)

        val root = org.json.JSONObject(
            impl.buildConfigJson(block, isBlock = true, candidates = listOf(backup, backup)),
        )

        val outbounds = root.getJSONArray("outbounds")
        assertEquals(1, outbounds.length())
        assertEquals("block", outbounds.getJSONObject(0).getString("type"))
    }

    @Test
    fun `buildConfigJson urltest pool supports mixed wireguard endpoint and non-wireguard outbound`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val ssPrimary = mapOf("type" to "shadowsocks", "server" to "198.51.100.1", "server_port" to 8388)
        val wgBackup = mapOf(
            "type" to "wireguard",
            "server" to "198.51.100.10",
            "server_port" to 51820,
            "local_address" to listOf("10.0.0.2/32"),
            "private_key" to "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
            "peer_public_key" to "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=",
        )

        val root = org.json.JSONObject(
            impl.buildConfigJson(ssPrimary, isBlock = false, candidates = listOf(ssPrimary, wgBackup)),
        )

        val endpoints = root.getJSONArray("endpoints")
        assertEquals(1, endpoints.length())
        assertEquals("wireguard", endpoints.getJSONObject(0).getString("type"))
        assertEquals("proxy-1", endpoints.getJSONObject(0).getString("tag"))

        val outbounds = root.getJSONArray("outbounds")
        // proxy-0 + urltest("proxy") + direct-out = 3
        assertEquals(3, outbounds.length())
        assertEquals("proxy-0", outbounds.getJSONObject(0).getString("tag"))
        val urltest = outbounds.getJSONObject(1)
        assertEquals("urltest", urltest.getString("type"))
        val tags = urltest.getJSONArray("outbounds")
        assertEquals("proxy-0", tags.getString(0))
        assertEquals("proxy-1", tags.getString(1))
    }

    @Test
    fun `start with candidates stores urltest config in PendingConfigHolder`() = runTest(testDispatcher) {
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = {},
        )
        val primary = mapOf("type" to "shadowsocks", "server" to "198.51.100.1", "server_port" to 8388)
        val backup = mapOf("type" to "vless", "server" to "198.51.100.2", "server_port" to 443)
        val profile = mapOf(
            "id" to "p1",
            "name" to "Pool Test",
            "outbound" to primary,
            "candidates" to listOf(primary, backup),
        )

        val deferredOutcome = async { impl.start(profile) }
        runCurrent()
        val storedJson = PendingConfigHolder.take()
        assertNotNull(storedJson)
        val parsed = org.json.JSONObject(storedJson!!)
        val outbounds = parsed.getJSONArray("outbounds")
        assertTrue(
            (0 until outbounds.length()).any {
                outbounds.getJSONObject(it).optString("type") == "urltest"
            },
        )

        hubListener?.invoke(CommandKind.START, VpnCommandResult.Accepted)
        runCurrent()
        assertEquals(VpnCommandOutcome.ACCEPTED, deferredOutcome.await())
    }

    // ------------------------------------------------ SS-2022 runtime validation & QUIC guards

    @Test
    fun `start rejects single invalid Shadowsocks-2022 outbound immediately`() = runTest(testDispatcher) {
        var prepareCheckerCalled = false
        var startLauncherCalled = false
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { prepareCheckerCalled = true; null },
            startServiceLauncher = { startLauncherCalled = true },
        )
        val brokenSs2022 = mapOf(
            "type" to "shadowsocks",
            "server" to "198.51.100.8",
            "server_port" to 8388,
            "method" to "2022-blake3-aes-256-gcm",
            // 43 chars: missing '=' padding (triggers byte 43 decode error in libbox)
            "password" to "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
        )

        val outcome = impl.start(mapOf("id" to "sg-08", "outbound" to brokenSs2022))

        assertEquals(VpnCommandOutcome.REJECTED_INVALID_CONFIG, outcome)
        assertFalse("prepareChecker must not be called", prepareCheckerCalled)
        assertFalse("startServiceLauncher must not be called", startLauncherCalled)
    }

    @Test
    fun `buildConfigJson drops invalid Shadowsocks-2022 candidates while preserving valid SS-2022 keys`() {
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
        )
        val validVless = mapOf("type" to "vless", "server" to "198.51.100.1", "server_port" to 443)
        val badLength = mapOf(
            "type" to "shadowsocks",
            "server" to "198.51.100.2",
            "server_port" to 8388,
            "method" to "2022-blake3-aes-256-gcm",
            "password" to "AAAAAAAAAAAAAAAAAAAAAA==", // 16 bytes for a 32-byte cipher
        )
        val badBase64 = mapOf(
            "type" to "shadowsocks",
            "server" to "198.51.100.3",
            "server_port" to 8388,
            "method" to "2022-blake3-aes-256-gcm",
            "password" to "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", // 43 chars
        )
        val badChachaEih = mapOf(
            "type" to "shadowsocks",
            "server" to "198.51.100.4",
            "server_port" to 8388,
            "method" to "2022-blake3-chacha20-poly1305",
            "password" to "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=:AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI=",
        )
        val valid128Eih = mapOf(
            "type" to "shadowsocks",
            "server" to "198.51.100.5",
            "server_port" to 8388,
            "method" to "2022-blake3-aes-128-gcm",
            "password" to "AAAAAAAAAAAAAAAAAAAAAA==:AQEBAQEBAQEBAQEBAQEBAQ==",
        )
        val valid256 = mapOf(
            "type" to "shadowsocks",
            "server" to "198.51.100.6",
            "server_port" to 8388,
            "method" to "2022-blake3-aes-256-gcm",
            "password" to "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
        )

        val root = org.json.JSONObject(
            impl.buildConfigJson(
                outbound = validVless,
                isBlock = false,
                candidates = listOf(validVless, badLength, badBase64, badChachaEih, valid128Eih, valid256),
            ),
        )

        val outbounds = root.getJSONArray("outbounds")
        val servers = (0 until outbounds.length())
            .map { outbounds.getJSONObject(it) }
            .filter { it.optString("tag").startsWith("proxy-") }
            .map { it.getString("server") }
        assertEquals(listOf("198.51.100.1", "198.51.100.5", "198.51.100.6"), servers)
    }

    @Test
    fun `start promotes valid backup candidate when primary is invalid Shadowsocks-2022`() = runTest(testDispatcher) {
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = {},
        )
        val brokenPrimary = mapOf(
            "type" to "shadowsocks",
            "server" to "198.51.100.8",
            "server_port" to 8388,
            "method" to "2022-blake3-aes-256-gcm",
            "password" to "invalid_url-safe_or_short",
        )
        val healthyBackup = mapOf(
            "type" to "vless",
            "server" to "198.51.100.9",
            "server_port" to 443,
        )

        val deferredOutcome = async {
            impl.start(
                mapOf(
                    "id" to "sg-pool",
                    "outbound" to brokenPrimary,
                    "candidates" to listOf(brokenPrimary, healthyBackup),
                ),
            )
        }
        runCurrent()
        val storedJson = PendingConfigHolder.take()
        assertNotNull(storedJson)
        val parsed = org.json.JSONObject(storedJson!!)
        val outbounds = parsed.getJSONArray("outbounds")
        assertEquals("198.51.100.9", outbounds.getJSONObject(0).getString("server"))
        assertFalse(
            (0 until outbounds.length()).any { outbounds.getJSONObject(it).optString("server") == "198.51.100.8" },
        )

        hubListener?.invoke(CommandKind.START, VpnCommandResult.Accepted)
        runCurrent()
        assertEquals(VpnCommandOutcome.ACCEPTED, deferredOutcome.await())
    }

    // ------------------------------------------------ Loopback probe-in inbound & credentials

    @Test
    fun `buildConfigJson emits authenticated probe-in inbound when probeConfig provided and omits for block`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val probeCfg = LoopbackProbeConfig(port = 41234, username = "u-tok-a", password = "p-tok-b")
        val primary = mapOf("type" to "vless", "server" to "198.51.100.1", "server_port" to 443)

        val normalRoot = org.json.JSONObject(
            impl.buildConfigJson(primary, isBlock = false, candidates = null, probeConfig = probeCfg),
        )
        val inbounds = normalRoot.getJSONArray("inbounds")
        assertEquals(2, inbounds.length())
        val probeIn = inbounds.getJSONObject(1)
        assertEquals("http", probeIn.getString("type"))
        assertEquals("probe-in", probeIn.getString("tag"))
        assertEquals("127.0.0.1", probeIn.getString("listen"))
        assertEquals(41234, probeIn.getInt("listen_port"))
        val users = probeIn.getJSONArray("users")
        assertEquals(1, users.length())
        assertEquals("u-tok-a", users.getJSONObject(0).getString("username"))
        assertEquals("p-tok-b", users.getJSONObject(0).getString("password"))

        val blockRoot = org.json.JSONObject(
            impl.buildConfigJson(mapOf("type" to "block"), isBlock = true, candidates = null, probeConfig = probeCfg),
        )
        assertEquals(1, blockRoot.getJSONArray("inbounds").length())
    }

    @Test
    fun `default probeConfigFactory uses the constant brick-probe username with a fresh random password`() {
        val first = PigeonVpnApiImpl.defaultLoopbackProbeConfig()
        val second = PigeonVpnApiImpl.defaultLoopbackProbeConfig()

        assertEquals("brick-probe", PigeonVpnApiImpl.PROBE_IN_USERNAME)
        assertEquals(PigeonVpnApiImpl.PROBE_IN_USERNAME, first.username)
        assertTrue("password must not be empty", first.password.isNotEmpty())
        assertTrue(
            "password must be a 32-char hex token, got '${first.password}' (${first.password.length} chars)",
            Regex("^[0-9a-f]{32}$").matches(first.password),
        )
        assertNotEquals(
            "every session must get a fresh secret",
            first.password,
            second.password,
        )

        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val root = org.json.JSONObject(
            impl.buildConfigJson(
                mapOf("type" to "vless", "server" to "198.51.100.1", "server_port" to 443),
                isBlock = false,
                candidates = null,
                probeConfig = first,
            ),
        )
        val user = root.getJSONArray("inbounds")
            .getJSONObject(1)
            .getJSONArray("users")
            .getJSONObject(0)
        assertEquals("brick-probe", user.getString("username"))
        assertEquals(first.password, user.getString("password"))
    }

    @Test
    fun `generated config with a urltest pool passes sing-box check`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val probe = PigeonVpnApiImpl.defaultLoopbackProbeConfig()

        fun candidate(host: String): Map<String, Any> = mapOf(
            "type" to "vless",
            "server" to host,
            "server_port" to 443,
            "uuid" to java.util.UUID.randomUUID().toString(),
        )

        val configJson = impl.buildConfigJson(
            candidate("probe-a.invalid"),
            isBlock = false,
            candidates = listOf(candidate("probe-a.invalid"), candidate("probe-b.invalid")),
            probeConfig = probe,
        )

        val root = org.json.JSONObject(configJson)
        assertEquals(2, root.getJSONArray("inbounds").length())
        val probeUser = root.getJSONArray("inbounds")
            .getJSONObject(1)
            .getJSONArray("users")
            .getJSONObject(0)
        assertEquals("brick-probe", probeUser.getString("username"))

        // The native winning-country mapping resolves `proxy-<index>` against
        // the ordered candidate list, so the pool's tag scheme is part of the
        // contract this test pins.
        val outbounds = root.getJSONArray("outbounds")
        val tags = (0 until outbounds.length()).map { outbounds.getJSONObject(it).getString("tag") }
        assertTrue(
            "urltest pool tags missing from $tags",
            tags.containsAll(listOf("proxy-0", "proxy-1", "proxy", "direct-out")),
        )

        // A real semantic validation runs whenever a `sing-box` binary is
        // provided; the file lives in the system temp directory and is always
        // deleted. The password is written to that file and never printed.
        val singBox = System.getenv("SING_BOX_BIN")
        val file = java.io.File.createTempFile("brick-config-", ".json")
        try {
            file.writeText(configJson)
            // Optional export for an out-of-process `sing-box check` run in
            // CI or a manual audit. Nothing is printed; the caller owns the
            // file and deletes it.
            System.getenv("SING_BOX_CONFIG_OUT")?.takeIf { it.isNotBlank() }?.let { out ->
                java.io.File(out).writeText(configJson)
            }
            if (singBox.isNullOrBlank()) return
            val process = ProcessBuilder(singBox, "check", "-c", file.absolutePath)
                .redirectErrorStream(true)
                .start()
            val output = process.inputStream.bufferedReader().readText()
            assertEquals("sing-box check failed: $output", 0, process.waitFor())
        } finally {
            file.delete()
        }
    }

    @Test
    fun `start allocates ephemeral loopback probeConfig and stores PendingLaunchConfig`() = runTest(testDispatcher) {
        val fixedProbe = LoopbackProbeConfig(port = 45678, username = "user-rand", password = "pass-rand")
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = {},
            probeConfigFactory = { fixedProbe },
        )
        val primary = mapOf("type" to "vless", "server" to "198.51.100.1", "server_port" to 443)
        val deferredOutcome = async {
            impl.start(mapOf("id" to "s1", "outbound" to primary))
        }
        runCurrent()

        val launchCfg = PendingConfigHolder.takeLaunchConfig()
        assertNotNull(launchCfg)
        assertEquals(fixedProbe, launchCfg!!.probeConfig)
        val root = org.json.JSONObject(launchCfg.configJson)
        assertEquals(2, root.getJSONArray("inbounds").length())
        assertFalse(PendingConfigHolder.hasPending())

        hubListener?.invoke(CommandKind.START, VpnCommandResult.Accepted)
        runCurrent()
        assertEquals(VpnCommandOutcome.ACCEPTED, deferredOutcome.await())
    }

    // ------------------------------------------------ Phase 2B / 2C: TCP-only HTTP hardening

    private fun sampleHttpOutbound(ip: String, insecure: Boolean = true): Map<String, Any> = mapOf(
        "type" to "http",
        "server" to ip,
        "server_port" to 443,
        "connect_timeout" to "4s",
        "tls" to mapOf(
            "enabled" to true,
            "server_name" to ip,
            "insecure" to insecure,
        ),
    )

    private fun assertPhase2cHttpHardening(root: org.json.JSONObject, rawConfigJson: String) {
        val tunIn = root.getJSONArray("inbounds").getJSONObject(0)
        assertEquals("tun-in", tunIn.getString("tag"))
        val addresses = tunIn.getJSONArray("address")
        assertEquals(1, addresses.length())
        assertEquals("10.111.222.1/24", addresses.getString(0))
        assertFalse(BrickVpnService.shouldEnableIpv6Tun(rawConfigJson))

        val rules = root.getJSONObject("route").getJSONArray("rules")
        assertEquals(5, rules.length())

        val hijackPort53 = rules.getJSONObject(0)
        assertEquals(53, hijackPort53.getInt("port"))
        assertEquals("hijack-dns", hijackPort53.getString("action"))

        val rejectUdp = rules.getJSONObject(1)
        assertEquals("udp", rejectUdp.getString("network"))
        assertEquals("reject", rejectUdp.getString("action"))
        assertEquals("default", rejectUdp.getString("method"))
        assertTrue(rejectUdp.getBoolean("no_drop"))

        val rejectIpv6 = rules.getJSONObject(2)
        assertEquals(6, rejectIpv6.getInt("ip_version"))
        assertEquals("reject", rejectIpv6.getString("action"))
        assertEquals("default", rejectIpv6.getString("method"))
        assertTrue(rejectIpv6.getBoolean("no_drop"))

        val sniffRule = rules.getJSONObject(3)
        assertEquals("sniff", sniffRule.getString("action"))
        assertFalse(sniffRule.has("override_destination"))

        val hijackProtoDns = rules.getJSONObject(4)
        assertEquals("dns", hijackProtoDns.getString("protocol"))
        assertEquals("hijack-dns", hijackProtoDns.getString("action"))

        val dns = root.getJSONObject("dns")
        assertEquals("dns-direct", root.getJSONObject("route").getString("default_domain_resolver"))
        assertEquals("dns-remote", dns.getString("final"))
        assertEquals("ipv4_only", dns.getString("strategy"))

        val dnsServers = dns.getJSONArray("servers")
        assertEquals(3, dnsServers.length())

        val dnsDirect = dnsServers.getJSONObject(0)
        assertEquals("dns-direct", dnsDirect.getString("tag"))
        assertEquals("udp", dnsDirect.getString("type"))
        assertEquals("1.1.1.1", dnsDirect.getString("server"))

        val dnsFakeIp = dnsServers.getJSONObject(1)
        assertEquals("dns-fakeip", dnsFakeIp.getString("tag"))
        assertEquals("fakeip", dnsFakeIp.getString("type"))
        assertEquals("198.18.0.0/15", dnsFakeIp.getString("inet4_range"))
        assertFalse(dnsFakeIp.has("inet6_range"))

        val dnsRemote = dnsServers.getJSONObject(2)
        assertEquals("dns-remote", dnsRemote.getString("tag"))
        assertEquals("https", dnsRemote.getString("type"))
        assertEquals("cloudflare-dns.com", dnsRemote.getString("server"))
        assertFalse("TCP-only HTTP dns-remote must not resolve its hostname locally", dnsRemote.has("domain_resolver"))
        assertEquals("proxy", dnsRemote.getString("detour"))
        assertEquals("/dns-query", dnsRemote.getString("path"))
        assertEquals("close", dnsRemote.getJSONObject("headers").getString("Connection"))
        assertEquals("http/1.1", dnsRemote.getJSONObject("tls").getJSONArray("alpn").getString(0))

        val dnsRules = dns.getJSONArray("rules")
        assertEquals(1, dnsRules.length())
        val fakeIpRule = dnsRules.getJSONObject(0)
        assertEquals("dns-fakeip", fakeIpRule.getString("server"))
        val ruleInbounds = fakeIpRule.getJSONArray("inbound")
        assertEquals(1, ruleInbounds.length())
        assertEquals("tun-in", ruleInbounds.getString(0))
        val queryTypes = fakeIpRule.getJSONArray("query_type")
        assertEquals(listOf("A", "AAAA"), listOf(queryTypes.getString(0), queryTypes.getString(1)))
    }

    @Test
    fun `buildConfigJson activates UDP reject no_drop before sniff for single HTTP session and passes sing-box check`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val probe = PigeonVpnApiImpl.defaultLoopbackProbeConfig()
        val httpOutbound = sampleHttpOutbound("198.51.100.14")

        val configJson = impl.buildConfigJson(
            outbound = httpOutbound,
            isBlock = false,
            candidates = null,
            probeConfig = probe,
        )
        val root = org.json.JSONObject(configJson)
        assertPhase2cHttpHardening(root, configJson)

        val singBox = System.getenv("SING_BOX_BIN")
        if (!singBox.isNullOrBlank()) {
            val file = java.io.File.createTempFile("brick-http-single-", ".json")
            try {
                file.writeText(configJson)
                val process = ProcessBuilder(singBox, "check", "-c", file.absolutePath)
                    .redirectErrorStream(true)
                    .start()
                val output = process.inputStream.bufferedReader().readText()
                assertEquals("sing-box check failed: $output", 0, process.waitFor())
                println("SING_BOX_CHECK_SINGLE_EXECUTED_EXIT=0")
                println("SING_BOX_SINGLE_RAW_JSON=$configJson")
            } finally {
                file.delete()
            }
        }
    }

    @Test
    fun `buildConfigJson activates UDP reject no_drop before sniff for HTTP-only urltest pool`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val probe = PigeonVpnApiImpl.defaultLoopbackProbeConfig()
        val http1 = sampleHttpOutbound("198.51.100.14")
        val http2 = sampleHttpOutbound("203.0.113.20")

        val configJson = impl.buildConfigJson(
            outbound = http1,
            isBlock = false,
            candidates = listOf(http1, http2),
            probeConfig = probe,
        )
        val root = org.json.JSONObject(configJson)
        assertPhase2cHttpHardening(root, configJson)

        val singBox = System.getenv("SING_BOX_BIN")
        if (!singBox.isNullOrBlank()) {
            val file = java.io.File.createTempFile("brick-http-pool-", ".json")
            try {
                file.writeText(configJson)
                val process = ProcessBuilder(singBox, "check", "-c", file.absolutePath)
                    .redirectErrorStream(true)
                    .start()
                val output = process.inputStream.bufferedReader().readText()
                assertEquals("sing-box check failed: $output", 0, process.waitFor())
                println("SING_BOX_CHECK_POOL_EXECUTED_EXIT=0")
                println("SING_BOX_POOL_RAW_JSON=$configJson")
            } finally {
                file.delete()
            }
        }
    }

    @Test
    fun `buildConfigJson leaves non-HTTP and mixed pools unchanged without full-UDP reject`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val vless = mapOf("type" to "vless", "server" to "198.51.100.1", "server_port" to 443)
        val http = sampleHttpOutbound("198.51.100.14")

        val vlessJson = impl.buildConfigJson(vless, isBlock = false, candidates = null)
        val mixedJson = impl.buildConfigJson(http, isBlock = false, candidates = listOf(http, vless))

        assertTrue(BrickVpnService.shouldEnableIpv6Tun(vlessJson))
        assertTrue(BrickVpnService.shouldEnableIpv6Tun(mixedJson))
        assertTrue(BrickVpnService.shouldEnableIpv6Tun(null))

        val vlessRoot = org.json.JSONObject(vlessJson)
        val mixedRoot = org.json.JSONObject(mixedJson)

        for (root in listOf(vlessRoot, mixedRoot)) {
            val tunAddresses = root.getJSONArray("inbounds").getJSONObject(0).getJSONArray("address")
            assertEquals(2, tunAddresses.length())
            assertEquals("10.111.222.1/24", tunAddresses.getString(0))
            assertEquals("fdfe:dcba:9876::1/126", tunAddresses.getString(1))

            val dns = root.getJSONObject("dns")
            assertFalse(dns.has("rules"))
            val dnsServers = dns.getJSONArray("servers")
            assertEquals(2, dnsServers.length())
            val dnsRemote = dnsServers.getJSONObject(1)
            assertEquals("1.1.1.1", dnsRemote.getString("server"))
            assertFalse(dnsRemote.has("domain_resolver"))

            val rules = root.getJSONObject("route").getJSONArray("rules")
            assertEquals(3, rules.length())
            assertEquals("sniff", rules.getJSONObject(0).getString("action"))
            assertEquals("dns", rules.getJSONObject(1).getString("protocol"))
            assertEquals("hijack-dns", rules.getJSONObject(1).getString("action"))
            assertEquals("udp", rules.getJSONObject(2).getString("network"))
            assertEquals(443, rules.getJSONObject(2).getInt("port"))
            assertEquals("reject", rules.getJSONObject(2).getString("action"))
            assertFalse(rules.getJSONObject(2).has("no_drop"))
        }
    }

    // ------------------------------------------------------------- proxy sharing

    private fun freePort(): Int =
        ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { it.localPort }

    private fun mixedInbounds(root: org.json.JSONObject): List<org.json.JSONObject> {
        val inbounds = root.getJSONArray("inbounds")
        val result = mutableListOf<org.json.JSONObject>()
        for (i in 0 until inbounds.length()) {
            val inbound = inbounds.getJSONObject(i)
            if (inbound.getString("type") == "mixed") result.add(inbound)
        }
        return result
    }

    @Test
    fun `buildConfigJson adds a loopback mixed inbound when proxy sharing is enabled`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val outbound = mapOf("type" to "vless", "server" to "node.example.com", "server_port" to 443)

        val root = org.json.JSONObject(
            impl.buildConfigJson(
                outbound,
                isBlock = false,
                proxySharing = mapOf("enabled" to true, "port" to 10808, "allowLan" to false),
            ),
        )

        val mixed = mixedInbounds(root)
        assertEquals(1, mixed.size)
        val inbound = mixed.first()
        assertEquals("proxy-sharing-in", inbound.getString("tag"))
        assertEquals("127.0.0.1", inbound.getString("listen"))
        assertEquals(10808, inbound.getInt("listen_port"))
        assertFalse("Loopback sharing must not emit users", inbound.has("users"))
        // The tun inbound stays first so BrickVpnService's IPv6 check is unaffected.
        assertEquals("tun", root.getJSONArray("inbounds").getJSONObject(0).getString("type"))
    }

    @Test
    fun `buildConfigJson binds 0_0_0_0 with users when allowLan has credentials`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val outbound = mapOf("type" to "vless", "server" to "node.example.com", "server_port" to 443)

        val root = org.json.JSONObject(
            impl.buildConfigJson(
                outbound,
                isBlock = false,
                proxySharing = mapOf(
                    "enabled" to true,
                    "port" to 10809,
                    "allowLan" to true,
                    "username" to "brick",
                    "password" to "k7Xm2Qp9",
                ),
            ),
        )

        val inbound = mixedInbounds(root).single()
        assertEquals("0.0.0.0", inbound.getString("listen"))
        assertEquals(10809, inbound.getInt("listen_port"))
        val users = inbound.getJSONArray("users")
        assertEquals(1, users.length())
        assertEquals("brick", users.getJSONObject(0).getString("username"))
        assertEquals("k7Xm2Qp9", users.getJSONObject(0).getString("password"))
    }

    @Test
    fun `buildConfigJson binds 0_0_0_0 without users when requireAuth is off`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val outbound = mapOf("type" to "vless", "server" to "node.example.com", "server_port" to 443)

        val root = org.json.JSONObject(
            impl.buildConfigJson(
                outbound,
                isBlock = false,
                proxySharing = mapOf(
                    "enabled" to true,
                    "port" to 10809,
                    "allowLan" to true,
                    "requireAuth" to false,
                    "username" to "brick",
                    "password" to "k7Xm2Qp9",
                ),
            ),
        )

        val inbound = mixedInbounds(root).single()
        assertEquals("0.0.0.0", inbound.getString("listen"))
        assertEquals(10809, inbound.getInt("listen_port"))
        assertFalse("Open LAN sharing must not emit users", inbound.has("users"))
    }

    @Test
    fun `buildConfigJson binds 0_0_0_0 without users when requireAuth is off and credentials are empty`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val outbound = mapOf("type" to "vless", "server" to "node.example.com", "server_port" to 443)

        val root = org.json.JSONObject(
            impl.buildConfigJson(
                outbound,
                isBlock = false,
                proxySharing = mapOf(
                    "enabled" to true,
                    "port" to 10808,
                    "allowLan" to true,
                    "requireAuth" to false,
                ),
            ),
        )

        val inbound = mixedInbounds(root).single()
        assertEquals("0.0.0.0", inbound.getString("listen"))
        assertFalse("Open LAN sharing must not emit users", inbound.has("users"))
    }

    @Test
    fun `buildConfigJson keeps loopback when allowLan lacks credentials`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val outbound = mapOf("type" to "vless", "server" to "node.example.com", "server_port" to 443)

        val root = org.json.JSONObject(
            impl.buildConfigJson(
                outbound,
                isBlock = false,
                proxySharing = mapOf(
                    "enabled" to true,
                    "port" to 10808,
                    "allowLan" to true,
                    "username" to "brick",
                    "password" to "",
                ),
            ),
        )

        val inbound = mixedInbounds(root).single()
        assertEquals("127.0.0.1", inbound.getString("listen"))
        assertFalse("An unauthenticated LAN listener must never be emitted", inbound.has("users"))
    }

    @Test
    fun `buildConfigJson omits the proxy inbound when disabled, invalid, colliding or block`() {
        val impl = PigeonVpnApiImpl(appContext = dummyContext, coordinator = coordinator)
        val outbound = mapOf("type" to "vless", "server" to "node.example.com", "server_port" to 443)
        val probe = LoopbackProbeConfig(port = 40000, username = "brick-probe", password = "x")

        fun configFor(proxySharing: Map<*, *>?, isBlock: Boolean = false, probeConfig: LoopbackProbeConfig? = null) =
            org.json.JSONObject(
                impl.buildConfigJson(
                    if (isBlock) mapOf("type" to "block") else outbound,
                    isBlock = isBlock,
                    probeConfig = probeConfig,
                    proxySharing = proxySharing,
                ),
            )

        assertTrue(mixedInbounds(configFor(mapOf("enabled" to false, "port" to 10808))).isEmpty())
        assertTrue(mixedInbounds(configFor(mapOf("enabled" to true, "port" to 80))).isEmpty())
        assertTrue(mixedInbounds(configFor(mapOf("enabled" to true, "port" to 70000))).isEmpty())
        assertTrue(
            "A port colliding with the loopback probe must be skipped",
            mixedInbounds(configFor(mapOf("enabled" to true, "port" to 40000), probeConfig = probe)).isEmpty(),
        )
        assertTrue(
            "Block configs never carry a proxy inbound",
            mixedInbounds(configFor(mapOf("enabled" to true, "port" to 10808), isBlock = true)).isEmpty(),
        )
        // The probe inbound itself is unaffected.
        val withProbe = configFor(mapOf("enabled" to true, "port" to 10808), probeConfig = probe)
        assertEquals(1, mixedInbounds(withProbe).size)
        val inbounds = withProbe.getJSONArray("inbounds")
        assertEquals(3, inbounds.length())
        assertEquals("http", inbounds.getJSONObject(1).getString("type"))
        assertEquals("mixed", inbounds.getJSONObject(2).getString("type"))
    }

    @Test
    fun `start with proxySharing places the mixed inbound into PendingConfigHolder`() = runTest(testDispatcher) {
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = {},
        )
        val profile = mapOf(
            "id" to "p1",
            "name" to "Proxy Test",
            "outbound" to mapOf("type" to "vless", "server" to "node.example.com", "server_port" to 443),
            "proxySharing" to mapOf(
                "enabled" to true,
                "port" to 10808,
                "allowLan" to true,
                "username" to "brick",
                "password" to "k7Xm2Qp9",
            ),
        )

        val deferredOutcome = async { impl.start(profile) }
        runCurrent()
        val storedJson = PendingConfigHolder.take()
        assertNotNull(storedJson)
        val inbound = mixedInbounds(org.json.JSONObject(storedJson!!)).single()
        assertEquals("0.0.0.0", inbound.getString("listen"))
        assertEquals(10808, inbound.getInt("listen_port"))
        hubListener?.invoke(CommandKind.START, VpnCommandResult.Accepted)
        runCurrent()
        assertEquals(VpnCommandOutcome.ACCEPTED, deferredOutcome.await())
    }

    @Test
    fun `updateProxySharing is a no-op accepted before any session started`() = runTest(testDispatcher) {
        var reloaded: String? = null
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            configReloader = { config -> reloaded = config; true },
        )

        val outcome = impl.updateProxySharing(mapOf("enabled" to true, "port" to 10808))

        assertEquals(VpnCommandOutcome.ACCEPTED, outcome)
        assertEquals(null, reloaded)
    }

    @Test
    fun `updateProxySharing reloads a running session with the rebuilt config`() = runTest(testDispatcher) {
        var reloaded: String? = null
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = {},
            stateProvider = { VpnState.Running },
            configReloader = { config -> reloaded = config; true },
        )
        val profile = mapOf(
            "id" to "p1",
            "name" to "Proxy Test",
            "outbound" to mapOf("type" to "vless", "server" to "node.example.com", "server_port" to 443),
        )
        val started = async { impl.start(profile) }
        runCurrent()
        PendingConfigHolder.take()
        hubListener?.invoke(CommandKind.START, VpnCommandResult.Accepted)
        runCurrent()
        assertEquals(VpnCommandOutcome.ACCEPTED, started.await())

        val port = freePort()
        val outcome = impl.updateProxySharing(
            mapOf(
                "enabled" to true,
                "port" to port,
                "allowLan" to true,
                "username" to "brick",
                "password" to "k7Xm2Qp9",
            ),
        )

        assertEquals(VpnCommandOutcome.ACCEPTED, outcome)
        assertNotNull(reloaded)
        val root = org.json.JSONObject(reloaded!!)
        val inbound = mixedInbounds(root).single()
        assertEquals("0.0.0.0", inbound.getString("listen"))
        assertEquals(port, inbound.getInt("listen_port"))
        // The rebuilt config keeps the tunnel intact.
        assertEquals("tun", root.getJSONArray("inbounds").getJSONObject(0).getString("type"))
        assertEquals("proxy", root.getJSONObject("route").getString("final"))
    }

    @Test
    fun `updateProxySharing returns FAILED when the reloader rejects the config`() = runTest(testDispatcher) {
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = {},
            stateProvider = { VpnState.Running },
            configReloader = { false },
        )
        val profile = mapOf(
            "id" to "p1",
            "name" to "Proxy Test",
            "outbound" to mapOf("type" to "vless", "server" to "node.example.com", "server_port" to 443),
        )
        val started = async { impl.start(profile) }
        runCurrent()
        PendingConfigHolder.take()
        hubListener?.invoke(CommandKind.START, VpnCommandResult.Accepted)
        runCurrent()
        assertEquals(VpnCommandOutcome.ACCEPTED, started.await())

        val outcome = impl.updateProxySharing(
            mapOf("enabled" to true, "port" to freePort(), "allowLan" to false),
        )

        assertEquals(VpnCommandOutcome.FAILED, outcome)
    }

    @Test
    fun `updateProxySharing rejects a port already bound by another process`() = runTest(testDispatcher) {
        var reloaded: String? = null
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = {},
            stateProvider = { VpnState.Running },
            configReloader = { config -> reloaded = config; true },
        )
        val profile = mapOf(
            "id" to "p1",
            "name" to "Proxy Test",
            "outbound" to mapOf("type" to "vless", "server" to "node.example.com", "server_port" to 443),
        )
        val started = async { impl.start(profile) }
        runCurrent()
        PendingConfigHolder.take()
        hubListener?.invoke(CommandKind.START, VpnCommandResult.Accepted)
        runCurrent()
        assertEquals(VpnCommandOutcome.ACCEPTED, started.await())

        ServerSocket().use { occupied ->
            occupied.reuseAddress = false
            occupied.bind(java.net.InetSocketAddress("127.0.0.1", 0))
            val busyPort = occupied.localPort

            val outcome = impl.updateProxySharing(
                mapOf("enabled" to true, "port" to busyPort, "allowLan" to false),
            )

            assertEquals(VpnCommandOutcome.FAILED, outcome)
            assertEquals("A rejected port must not trigger a reload", null, reloaded)
        }
    }

    @Test
    fun `updateProxySharing skips the port check when the port is unchanged`() = runTest(testDispatcher) {
        var reloaded: String? = null
        val impl = PigeonVpnApiImpl(
            appContext = dummyContext,
            coordinator = coordinator,
            prepareChecker = { null },
            startServiceLauncher = {},
            stateProvider = { VpnState.Running },
            configReloader = { config -> reloaded = config; true },
        )
        ServerSocket().use { occupied ->
            occupied.reuseAddress = false
            occupied.bind(java.net.InetSocketAddress("127.0.0.1", 0))
            val port = occupied.localPort
            val profile = mapOf(
                "id" to "p1",
                "name" to "Proxy Test",
                "outbound" to mapOf("type" to "vless", "server" to "node.example.com", "server_port" to 443),
                "proxySharing" to mapOf("enabled" to true, "port" to port, "allowLan" to false),
            )
            val started = async { impl.start(profile) }
            runCurrent()
            PendingConfigHolder.take()
            hubListener?.invoke(CommandKind.START, VpnCommandResult.Accepted)
            runCurrent()
            assertEquals(VpnCommandOutcome.ACCEPTED, started.await())

            // Same port, only LAN toggled: the port is held by our own listener,
            // so the availability probe must be skipped and the reload allowed.
            val outcome = impl.updateProxySharing(
                mapOf(
                    "enabled" to true,
                    "port" to port,
                    "allowLan" to true,
                    "username" to "brick",
                    "password" to "k7Xm2Qp9",
                ),
            )

            assertEquals(VpnCommandOutcome.ACCEPTED, outcome)
            assertNotNull(reloaded)
            assertEquals("0.0.0.0", mixedInbounds(org.json.JSONObject(reloaded!!)).single().getString("listen"))
        }
    }

}
