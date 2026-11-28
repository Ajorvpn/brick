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
                BrickVpnService.defaultDataPlaneVerify(cfg, initialSettleDelayMs = 0L) { _, _ ->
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
        assertTrue(seenHeaders.first().startsWith("CONNECT www.gstatic.com:443 HTTP/1.1"))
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

    @Test
    fun `defaultDataPlaneVerify waits initialSettleDelayMs before attempt 1`() = runTest {
        val cfg = LoopbackProbeConfig(port = 40004, username = "u", password = "p")
        var attemptCount = 0
        var timeWhenFirstAttemptStarted = -1L

        val job = async {
            BrickVpnService.defaultDataPlaneVerify(
                cfg = cfg,
                initialSettleDelayMs = BrickVpnService.DATA_PLANE_INITIAL_SETTLE_MS,
            ) { _, _ ->
                attemptCount++
                timeWhenFirstAttemptStarted = testScheduler.currentTime
                true
            }
        }
        runCurrent()
        assertEquals("Attempt 1 must not start before settle delay", 0, attemptCount)

        advanceUntilIdle()
        assertTrue(job.await())
        assertEquals(1, attemptCount)
        assertEquals(BrickVpnService.DATA_PLANE_INITIAL_SETTLE_MS, timeWhenFirstAttemptStarted)
    }

    @Test
    fun `cancelling verificationJob during initialSettleDelayMs aborts before attempt 1`() = runTest {
        val sm = VpnStateMachine(
            scope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
            startWatchdogTimeoutMillis = 25_000L,
        )
        sm.start()
        val token = sm.activeSession!!
        assertTrue(sm.onPreparingComplete(token))

        val holder = AtomicReference<Job?>(null)
        var attempts = 0
        var cancelledCaught = false

        val startTask = async {
            try {
                BrickVpnService.verifyStartupDataPlane(
                    token = token,
                    probeConfig = LoopbackProbeConfig(port = 40005, username = "u", password = "p"),
                    stateMachine = sm,
                    verificationJobHolder = holder,
                    verifier = { cfg ->
                        BrickVpnService.defaultDataPlaneVerify(
                            cfg = cfg,
                            initialSettleDelayMs = BrickVpnService.DATA_PLANE_INITIAL_SETTLE_MS,
                        ) { _, _ ->
                            attempts++
                            true
                        }
                    },
                    onStopEngine = {},
                    onCleanupAfterFailure = {},
                )
            } catch (_: CancellationException) {
                cancelledCaught = true
                false
            }
        }

        // Advance partway through settle window (600ms < 1200ms)
        testScheduler.advanceTimeBy(600L)
        runCurrent()
        assertEquals(0, attempts)

        assertEquals(VpnCommandResult.Accepted, sm.stop())
        holder.getAndSet(null)?.cancel()
        advanceUntilIdle()

        assertFalse(startTask.await())
        assertTrue(cancelledCaught)
        assertEquals(0, attempts)
        sm.close()
    }
}
