package dev.brickvpn.harness.vpn

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

@OptIn(ExperimentalCoroutinesApi::class)
class DataPlaneStartupGateTest {

    @Test
    fun `verifyStartupDataPlane transitions Starting to Running when verifier passes`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val sm = VpnStateMachine(scope = CoroutineScope(SupervisorJob() + dispatcher))
        sm.start()
        val token = sm.activeSession!!
        assertTrue(sm.onPreparingComplete(token))
        assertEquals(VpnState.Starting, sm.currentState)

        val holder = AtomicReference<Job?>(null)
        var stoppedEngine = false
        var cleanedUp = false

        val ok = BrickVpnService.verifyStartupDataPlane(
            token = token,
            probeConfig = LoopbackProbeConfig(port = 40001, username = "u", password = "p"),
            stateMachine = sm,
            verificationJobHolder = holder,
            verifier = { true },
            onStopEngine = { stoppedEngine = true },
            onCleanupAfterFailure = { cleanedUp = true },
        )

        assertTrue(ok)
        assertEquals(VpnState.Running, sm.currentState)
        assertFalse(stoppedEngine)
        assertFalse(cleanedUp)
        sm.close()
    }

    @Test
    fun `verifyStartupDataPlane emits DATA_PLANE_UNREACHABLE and runs killswitch cleanup on failure after retry`() = runTest {
        val sm = VpnStateMachine(
            scope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
            startWatchdogTimeoutMillis = 20_000L,
        )
        sm.start()
        val token = sm.activeSession!!
        assertTrue(sm.onPreparingComplete(token))

        val statesSeen = mutableListOf<VpnState>()
        val collectJob = launch {
            sm.state.collect { statesSeen.add(it) }
        }
        runCurrent()

        val holder = AtomicReference<Job?>(null)
        var engineStopped = false
        var lockdownReestablished = false
        var attempts = 0

        val ok = BrickVpnService.verifyStartupDataPlane(
            token = token,
            probeConfig = LoopbackProbeConfig(port = 40002, username = "u", password = "p"),
            stateMachine = sm,
            verificationJobHolder = holder,
            verifier = { cfg ->
                BrickVpnService.defaultDataPlaneVerify(cfg) { _ ->
                    attempts++
                    false
                }
            },
            onStopEngine = { engineStopped = true },
            onCleanupAfterFailure = { lockdownReestablished = true },
        )
        runCurrent()

        assertFalse(ok)
        assertEquals(2, attempts) // 1 initial attempt + 1 retry
        assertTrue(engineStopped)
        assertTrue(lockdownReestablished)
        assertFalse("Must never emit Running on data-plane failure", statesSeen.contains(VpnState.Running))
        assertEquals(VpnState.Error("DATA_PLANE_UNREACHABLE"), sm.currentState)

        collectJob.cancel()
        sm.close()
    }

    @Test
    fun `pool data plane verify retries until urltest selection makes a healthy candidate active`() = runTest {
        val cfg = LoopbackProbeConfig(port = 40011, username = "u", password = "p")
        var attempts = 0

        val passed = BrickVpnService.defaultDataPlaneVerify(
            cfg = cfg,
            roundRunner = { _ ->
                attempts++
                attempts >= 4
            },
            maxRounds = 6,
            retryWindowMs = 60_000L,
        )

        assertTrue(passed)
        assertEquals(4, attempts)
    }

    @Test
    fun `cancelling verificationJob aborts in-flight verify without transitioning to Error`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val sm = VpnStateMachine(
            scope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
            startWatchdogTimeoutMillis = 20_000L,
        )
        sm.start()
        val token = sm.activeSession!!
        assertTrue(sm.onPreparingComplete(token))

        val holder = AtomicReference<Job?>(null)
        var cancelledCaught = false

        val startTask = async(dispatcher) {
            try {
                BrickVpnService.verifyStartupDataPlane(
                    token = token,
                    probeConfig = LoopbackProbeConfig(port = 40003, username = "u", password = "p"),
                    stateMachine = sm,
                    verificationJobHolder = holder,
                    verifier = {
                        awaitCancellation()
                    },
                    onStopEngine = {},
                    onCleanupAfterFailure = {},
                )
            } catch (_: CancellationException) {
                cancelledCaught = true
                false
            }
        }
        runCurrent()

        // Simulate ACTION_STOP cancelling verificationJob
        assertEquals(VpnCommandResult.Accepted, sm.stop())
        holder.getAndSet(null)?.cancel()
        advanceUntilIdle()

        assertFalse(startTask.await())
        assertTrue(cancelledCaught)
        assertTrue(sm.onStopped(token))
        assertEquals(VpnState.Stopped, sm.currentState)
        sm.close()
    }

    @Test
    fun `proxy connect helper sends Basic Proxy-Authorization matching LoopbackProbeConfig`() {
        val server = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))
        val cfg = LoopbackProbeConfig(port = server.localPort, username = "u123", password = "p456")
        val seenHeaders = mutableListOf<String>()

        val acceptThread = Thread {
            server.use { srv ->
                srv.accept().use { client ->
                    val reader = BufferedReader(InputStreamReader(client.getInputStream()))
                    while (true) {
                        val line = reader.readLine() ?: break
                        if (line.isEmpty()) break
                        seenHeaders.add(line)
                    }
                    // Reject after CONNECT so test stays self-contained without external TLS endpoint
                    client.getOutputStream().write("HTTP/1.1 403 Forbidden\r\n\r\n".toByteArray())
                    client.getOutputStream().flush()
                }
            }
        }
        acceptThread.start()

        val result = BrickVpnService.probeHttpsAssetViaLoopbackProxy(cfg)
        acceptThread.join(2000)

        assertFalse(result)
        val expectedAuth = "Proxy-Authorization: Basic ${BrickVpnService.encodeBase64Ascii("u123:p456".toByteArray())}"
        assertTrue("Expected $expectedAuth in $seenHeaders", seenHeaders.any { it.equals(expectedAuth, ignoreCase = true) })
        assertTrue(seenHeaders.first().startsWith("CONNECT www.youtube.com:443 HTTP/1.1"))
    }

    @Test
    fun `probe aborts at hard wall-clock deadline when loopback proxy trickles TLS bytes past it`() {
        val server = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))
        val cfg = LoopbackProbeConfig(port = server.localPort, username = "u", password = "p")
        val stopTrickle = AtomicBoolean(false)

        val acceptThread = Thread({
            try {
                server.use { srv ->
                    srv.accept().use { client ->
                        val reader = BufferedReader(InputStreamReader(client.getInputStream()))
                        while (true) {
                            val line = reader.readLine() ?: break
                            if (line.isEmpty()) break
                        }
                        val out = client.getOutputStream()
                        out.write("HTTP/1.1 200 Connection Established\r\n\r\n".toByteArray())
                        out.flush()
                        // A TLS handshake record header announcing a large payload, then a
                        // trickle that can never complete the record inside the 400 ms budget.
                        out.write(byteArrayOf(0x16, 0x03, 0x03, 0x40, 0x00))
                        out.flush()
                        while (!stopTrickle.get()) {
                            Thread.sleep(20)
                            out.write(byteArrayOf(0x02, 0x00, 0x00, 0x2e))
                            out.flush()
                        }
                    }
                }
            } catch (_: Throwable) {
                // Socket closed by the client/watchdog once the deadline fires.
            }
        }, "brick-dp-trickle-proxy")
        acceptThread.isDaemon = true
        acceptThread.start()

        val startedAt = System.currentTimeMillis()
        val result = BrickVpnService.probeHttpsAssetViaLoopbackProxy(cfg, timeoutMs = 400)
        val elapsedMs = System.currentTimeMillis() - startedAt

        stopTrickle.set(true)
        runCatching { server.close() }
        acceptThread.join(2_000)

        assertFalse("A trickling proxy must never satisfy the data-plane probe", result)
        assertTrue(
            "Probe must abort at the 400 ms total deadline, took ${elapsedMs}ms",
            elapsedMs < 900,
        )
    }

    /**
     * 400 ms budget + 1500 ms scheduling slack for a saturated cold JVM.
     *
     * The invariant under test is "the probe returns within a small multiple of
     * its budget, never after the ~82 s a byte-trickling peer would otherwise
     * force", not a tight wall-clock bound: Thread scheduling on a machine whose
     * CPU is fully consumed can delay even a watchdog wake-up by hundreds of ms.
     */
    private val DEADLINE_SLACK_BOUND_MS = 1_900L

    /**
     * The same fake proxy as the single-shot trickle test above, but with a fresh
     * [ServerSocket] per call so the deadline path can be exercised in a loop.
     * Returns the probe verdict together with the probe's elapsed wall-clock time.
     */
    private fun runTrickleProbe(timeoutMs: Int): Pair<Boolean, Long> {
        val server = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))
        val cfg = LoopbackProbeConfig(port = server.localPort, username = "u", password = "p")
        val stopTrickle = AtomicBoolean(false)

        val acceptThread = Thread({
            try {
                server.use { srv ->
                    srv.accept().use { client ->
                        val reader = BufferedReader(InputStreamReader(client.getInputStream()))
                        while (true) {
                            val line = reader.readLine() ?: break
                            if (line.isEmpty()) break
                        }
                        val out = client.getOutputStream()
                        out.write("HTTP/1.1 200 Connection Established\r\n\r\n".toByteArray())
                        out.flush()
                        // A TLS handshake record header announcing a large payload, then a
                        // trickle that can never complete the record inside the budget.
                        out.write(byteArrayOf(0x16, 0x03, 0x03, 0x40, 0x00))
                        out.flush()
                        while (!stopTrickle.get()) {
                            Thread.sleep(20)
                            out.write(byteArrayOf(0x02, 0x00, 0x00, 0x2e))
                            out.flush()
                        }
                    }
                }
            } catch (_: Throwable) {
                // Socket closed by the client/watchdog once the deadline fires.
            }
        }, "brick-dp-trickle-loop-proxy")
        acceptThread.isDaemon = true
        acceptThread.start()

        val startedAt = System.nanoTime()
        val result = try {
            BrickVpnService.probeHttpsAssetViaLoopbackProxy(cfg, timeoutMs = timeoutMs)
        } catch (_: Throwable) {
            false
        }
        val elapsedMs = (System.nanoTime() - startedAt) / 1_000_000L

        stopTrickle.set(true)
        runCatching { server.close() }
        acceptThread.join(2_000)
        return result to elapsedMs
    }

    @Test(timeout = 60_000)
    fun `probe aborts at the deadline in 25 consecutive trickle runs`() {
        // Warm-up: a cold JVM must not be blamed for a first-call JIT/classload
        // delay, so its verdict is checked but its timing is not.
        val warmUp = runTrickleProbe(400)
        assertFalse("A trickling proxy must never satisfy the data-plane probe", warmUp.first)

        var maxElapsedMs = 0L
        repeat(25) { iteration ->
            val (result, elapsedMs) = runTrickleProbe(400)
            maxElapsedMs = maxOf(maxElapsedMs, elapsedMs)
            assertFalse("Iteration $iteration: a trickling proxy must never satisfy the probe", result)
            assertTrue(
                "Iteration $iteration: probe must return shortly after its 400 ms budget, took ${elapsedMs}ms",
                elapsedMs < DEADLINE_SLACK_BOUND_MS,
            )
        }
        println("PROBE_MAX_MS=$maxElapsedMs (25 consecutive trickle runs)")
    }

    @Test(timeout = 20_000)
    fun `probe aborts at the deadline when proxy never answers CONNECT`() {
        val server = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))
        val cfg = LoopbackProbeConfig(port = server.localPort, username = "u", password = "p")
        val stop = AtomicBoolean(false)

        val acceptThread = Thread({
            try {
                server.use { srv ->
                    srv.accept().use { client ->
                        val reader = BufferedReader(InputStreamReader(client.getInputStream()))
                        while (true) {
                            val line = reader.readLine() ?: break
                            if (line.isEmpty()) break
                        }
                        // Never answer the CONNECT request: hold the connection
                        // open until the test tears everything down.
                        while (!stop.get()) {
                            Thread.sleep(20)
                        }
                    }
                }
            } catch (_: Throwable) {
                // Socket closed by the client/watchdog once the deadline fires.
            }
        }, "brick-dp-silent-proxy")
        acceptThread.isDaemon = true
        acceptThread.start()

        val startedAt = System.nanoTime()
        val result = try {
            BrickVpnService.probeHttpsAssetViaLoopbackProxy(cfg, timeoutMs = 400)
        } catch (_: Throwable) {
            false
        }
        val elapsedMs = (System.nanoTime() - startedAt) / 1_000_000L

        stop.set(true)
        runCatching { server.close() }
        acceptThread.join(2_000)
        println("PROBE_MAX_MS=$elapsedMs (proxy never answers CONNECT)")

        assertFalse("A silent proxy must never satisfy the data-plane probe", result)
        assertTrue(
            "Probe must return shortly after its 400 ms budget, took ${elapsedMs}ms",
            elapsedMs < DEADLINE_SLACK_BOUND_MS,
        )
    }

    @Test(timeout = 20_000)
    fun `probe aborts at the deadline when proxy trickles the CONNECT response headers`() {
        val server = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))
        val cfg = LoopbackProbeConfig(port = server.localPort, username = "u", password = "p")
        val stop = AtomicBoolean(false)

        val acceptThread = Thread({
            try {
                server.use { srv ->
                    srv.accept().use { client ->
                        val reader = BufferedReader(InputStreamReader(client.getInputStream()))
                        while (true) {
                            val line = reader.readLine() ?: break
                            if (line.isEmpty()) break
                        }
                        val out = client.getOutputStream()
                        out.write("HTTP/1.1 200 Connection Established\r\n".toByteArray())
                        out.flush()
                        // One padded header line every 20 ms and never the blank
                        // line that would end the header block: every single read
                        // succeeds well inside the per-read socket timeout, so only
                        // a total-deadline watchdog can stop the probe.
                        while (!stop.get()) {
                            Thread.sleep(20)
                            out.write("X-Pad: 1\r\n".toByteArray())
                            out.flush()
                        }
                    }
                }
            } catch (_: Throwable) {
                // Socket closed by the client/watchdog once the deadline fires.
            }
        }, "brick-dp-header-trickle-proxy")
        acceptThread.isDaemon = true
        acceptThread.start()

        val startedAt = System.nanoTime()
        val result = try {
            BrickVpnService.probeHttpsAssetViaLoopbackProxy(cfg, timeoutMs = 400)
        } catch (_: Throwable) {
            false
        }
        val elapsedMs = (System.nanoTime() - startedAt) / 1_000_000L

        stop.set(true)
        runCatching { server.close() }
        acceptThread.join(2_000)
        println("PROBE_MAX_MS=$elapsedMs (trickling CONNECT response headers)")

        assertFalse("A header-trickling proxy must never satisfy the data-plane probe", result)
        assertTrue(
            "Probe must return shortly after its 400 ms budget, took ${elapsedMs}ms",
            elapsedMs < DEADLINE_SLACK_BOUND_MS,
        )
    }

    @Test
    fun `strict round requires at least two blocked-domain HTTPS targets and a clean DNS answer`() = runTest {
        val cfg = LoopbackProbeConfig(port = 40010, username = "u", password = "p")
        val targets = BrickVpnService.DATA_PLANE_BLOCKED_IRAN_TARGETS
        assertEquals(3, targets.size)
        assertEquals(
            listOf("www.youtube.com", "telegram.org", "www.facebook.com"),
            targets.map { it.host },
        )

        suspend fun runRound(httpsResults: List<Boolean>, dnsOk: Boolean): Boolean =
            BrickVpnService.runStrictDataPlaneRound(
                cfg = cfg,
                targets = targets,
                httpsProbe = { _, target, _ -> httpsResults[targets.indexOf(target)] },
                dnsProbe = { _, _ -> dnsOk },
            )

        assertTrue(runRound(listOf(true, true, true), true))
        assertTrue(runRound(listOf(true, false, true), true))
        assertFalse("only one blocked domain is not enough", runRound(listOf(true, false, false), true))
        assertFalse("a DNS leak must fail the round", runRound(listOf(true, true, true), false))
        assertFalse(runRound(listOf(false, false, false), false))
    }

    @Test
    fun `strict content checks reject HTML block pages and accept real image magic`() {
        val ico = byteArrayOf(0x00, 0x00, 0x01, 0x00, 0x01, 0x00) + ByteArray(600)
        val png = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A) + ByteArray(600)
        val html = ("<!DOCTYPE html><html><body>blocked</body></html>").toByteArray() + ByteArray(600)
        assertTrue(BrickVpnService.looksLikeImage(ico))
        assertTrue(BrickVpnService.looksLikeImage(png))
        assertFalse(BrickVpnService.looksLikeImage(html))
        assertFalse(BrickVpnService.looksLikeImage(ByteArray(0)))
    }

    @Test
    fun `cache buster query is appended without breaking existing query strings`() {
        assertEquals(
            "/favicon.ico?_brick=abc123",
            BrickVpnService.buildStrictProbePath("/favicon.ico", "abc123"),
        )
        assertEquals(
            "/x?y=1&_brick=abc123",
            BrickVpnService.buildStrictProbePath("/x?y=1", "abc123"),
        )
    }

    @Test
    fun `DNS sinkhole and non-public IPv4 addresses are rejected`() {
        val rejected = listOf(
            "10.10.34.34",
            "10.10.34.36",
            "10.10.35.35",
            "10.0.0.1",
            "127.0.0.1",
            "192.168.1.1",
            "172.16.0.1",
            "100.64.0.1",
            "169.254.1.1",
            "198.18.0.5",
            "224.0.0.1",
            "not-an-ip",
        )
        for (ip in rejected) {
            assertTrue("$ip must be rejected", BrickVpnService.isSinkholeOrNonPublicIpv4(ip))
        }
        for (ip in listOf("142.251.155.4", "149.154.167.99", "57.144.34.1")) {
            assertFalse("$ip must be accepted", BrickVpnService.isSinkholeOrNonPublicIpv4(ip))
        }
    }

    @Test
    fun `DoH answer validation rejects poisoned, empty and non-NOERROR replies`() {
        val clean = """{"Status":0,"Answer":[{"name":"www.youtube.com.","type":5,"data":"youtube.com."},{"name":"www.youtube.com.","type":1,"data":"142.251.155.4"}]}"""
        val poisoned = """{"Status":0,"Answer":[{"name":"www.youtube.com.","type":1,"data":"10.10.34.35"}]}"""
        val mixed = """{"Status":0,"Answer":[{"name":"www.youtube.com.","type":1,"data":"142.251.155.4"},{"name":"www.youtube.com.","type":1,"data":"10.10.34.36"}]}"""
        val cnameOnly = """{"Status":0,"Answer":[{"name":"www.youtube.com.","type":5,"data":"youtube.com."}]}"""
        val nxdomain = """{"Status":3}"""
        assertTrue(BrickVpnService.validateDohAnswer(clean))
        assertFalse(BrickVpnService.validateDohAnswer(poisoned))
        assertFalse(BrickVpnService.validateDohAnswer(mixed))
        assertFalse(BrickVpnService.validateDohAnswer(cnameOnly))
        assertFalse(BrickVpnService.validateDohAnswer(nxdomain))
        assertFalse(BrickVpnService.validateDohAnswer("not-json"))
    }

    @Test
    fun `verifyStartupDataPlane with null probeConfig transitions to Running once`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val sm = VpnStateMachine(scope = CoroutineScope(SupervisorJob() + dispatcher))
        sm.start()
        val token = sm.activeSession!!
        assertTrue(sm.onPreparingComplete(token))

        val ok = BrickVpnService.verifyStartupDataPlane(
            token = token,
            probeConfig = null,
            stateMachine = sm,
            verificationJobHolder = AtomicReference<Job?>(null),
            verifier = { error("verifier must not run without a probeConfig") },
            onStopEngine = { error("engine must not be stopped") },
            onCleanupAfterFailure = { error("cleanup must not run") },
        )
        assertTrue(ok)
        assertEquals(VpnState.Running, sm.currentState)
        assertFalse("a second Running transition must be refused", sm.onRunning(token))
        sm.close()
    }
}
