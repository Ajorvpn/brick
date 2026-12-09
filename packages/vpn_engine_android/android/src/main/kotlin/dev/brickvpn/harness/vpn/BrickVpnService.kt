package dev.brickvpn.harness.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log
import androidx.core.app.NotificationCompat
import dev.brickvpn.harness.LibboxBootstrap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.nio.charset.StandardCharsets
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLPeerUnverifiedException
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory
import org.json.JSONObject

/**
 * Gate A `VpnService`. Wires real Android lifecycle events to the P3-T5
 * [VpnStateMachine], and (since P3-T7) to a real libbox instance.
 *
 * ## P3-T6 -> P3-T7: the engine changed, the lifecycle did not
 *
 * P3-T6 ran [FakeTunnelEngine], so `Running` meant "a timer elapsed". P3-T7
 * replaces it with [LibboxTunnelEngine], so `Running` means "libbox actually
 * started". What deliberately did **not** change is the shape of this class:
 * it still owns the Android objects, still borrows a descriptor rather than
 * taking it, and still delegates every decision to [VpnStateMachine]. That
 * separation is what made P3-T6's bugs attributable to the Android layer
 * instead of the native bridge, and it is why swapping the engine was a
 * one-line change here rather than a rewrite.
 *
 * ## Threading
 *
 * `onStartCommand` / `onDestroy` / `onRevoke` run on the main thread and do
 * **no** blocking work there: descriptor establishment, descriptor close, and
 * every deferrable state-machine call run on [ioScope] ([Dispatchers.IO]).
 * The state machine is internally synchronized, so this is about not blocking
 * the main thread, not about thread-safety.
 */
class BrickVpnService : VpnService() {

    /** P3-T5 machine. Public so instrumented tests can observe real transitions. */
    val stateMachine: VpnStateMachine =
        VpnStateMachine(
            scope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
            startWatchdogTimeoutMillis = START_WATCHDOG_TIMEOUT_MILLIS,
        )

    /**
     * Engine seam. A real [LibboxTunnelEngine] since P3-T7.
     *
     * Still a `var` so a test can inject [FakeTunnelEngine] to exercise the
     * Android layer without libbox; production never overrides it.
     */
    private var customEngine: TunnelEngine? = null
    private val defaultEngine: TunnelEngine by lazy {
        engineFactoryForTests?.invoke()
            ?: LibboxTunnelEngine(
                socketProtector = { fd -> protect(fd) },
                appContext = applicationContext,
            )
    }

    var engine: TunnelEngine
        get() = customEngine ?: defaultEngine
        set(value) {
            customEngine = value
        }

    private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /**
     * The most recent `onStartCommand` start id.
     *
     * A teardown that finishes *after* a newer `ACTION_START` must not destroy
     * the service: `stopSelf(id)` is a no-op unless `id` is still the newest.
     * Before this field, a bare `stopSelf()` at the end of `ACTION_STOP` killed
     * a freshly started session ~1 frame after its `ACTION_START`, which is the
     * native half of the multi-server switch race.
     */
    @Volatile
    private var latestStartId: Int = -1

    /**
     * Survives `onDestroy` so the descriptor close is *guaranteed*: on a scope
     * cancelled during `onDestroy` the close could be skipped and the TUN
     * interface leaked — the exact legacy bug this project must not inherit.
     */
    private val cleanupScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /**
     * The retained TUN descriptor. Kotlin owns it; libbox receives only the
     * borrowed `fd` int, which `LibboxPlatformInterface.openTun` hands back to
     * Go and `LibboxTunnelEngine` invalidates before teardown.
     * `detachFd()` is never called — see `REFERENCE_ARCHITECTURE_STUDY.md`
     * Domain 2.
     *
     * ## Why an `AtomicReference` and not a flag + field
     *
     * This was previously a `@Volatile var` beside a one-shot `AtomicBoolean`
     * "already closed" flag, and that pair **leaked a descriptor** on the
     * start/stop race, observed on-device during P3-T7:
     *
     * ```
     * ACTION_STOP -> state -> Stopping -> state -> Stopped   // close runs, tunPfd is null
     * TUN descriptor acquired (fd=67)                        // in-flight start, too late
     * ```
     *
     * The teardown consumed the one-shot flag while `tunPfd` was still `null`,
     * then the racing `runStartSequence` published a descriptor that no future
     * `closeTunOnce()` could ever release — the flag was permanently spent.
     *
     * An `AtomicReference` makes the close a **claim on the descriptor itself**
     * via [getAndSet]: whichever caller observes a descriptor closes it, exactly
     * once, and a descriptor published *after* an earlier close is still
     * released. There is no global flag to spend prematurely.
     */
    private val tunPfd = AtomicReference<ParcelFileDescriptor?>(null)
    private val verificationJob = AtomicReference<Job?>(null)

    internal var dataPlaneVerifier: suspend (LoopbackProbeConfig) -> Boolean =
        { cfg -> defaultDataPlaneVerify(cfg) }

    override fun onCreate() {
        super.onCreate()
        current = this
        Log.i(TAG, "service created")
        ServiceLifecycleHub.created(stateMachine)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // The framework's most recent start id. A finishing ACTION_STOP uses
        // this to avoid destroying the service after a newer ACTION_START has
        // already arrived (see requestStop / stopSelf(startId)).
        latestStartId = startId

        // Must be called for EVERY action, including ACTION_STOP. The framework
        // kills a service that was started with startForegroundService() and did
        // not call startForeground() within its window — which is exactly what
        // happened when ACTION_STOP skipped it:
        //   android.app.RemoteServiceException: Context.startForegroundService()
        //   did not then call Service.startForeground()
        startForegroundSafely()

        return when (intent?.action) {
            ACTION_STOP -> {
                Log.i(TAG, "onStartCommand: ACTION_STOP")
                requestStop(StopReason.ACTION_STOP, startId)
                START_NOT_STICKY
            }

            ACTION_LOCKDOWN -> {
                Log.i(TAG, "onStartCommand: ACTION_LOCKDOWN")
                setLockdown(true)
                START_STICKY
            }

            ACTION_START -> {
                Log.i(TAG, "onStartCommand: start")
                requestStart()
                START_STICKY
            }

            null -> {
                Log.i(TAG, "onStartCommand: null intent (system restart)")
                if (isLockdownEnabled && stateMachine.currentState.isInactiveForLockdown()) {
                    handleLockdownChange(true)
                    START_STICKY
                } else if (stateMachine.currentState is VpnState.Idle || stateMachine.currentState is VpnState.Stopped) {
                    stopSelf()
                    START_NOT_STICKY
                } else {
                    START_STICKY
                }
            }

            else -> {
                Log.i(TAG, "onStartCommand: unrecognized intent action: ${intent?.action}")
                requestStart()
                START_STICKY
            }
        }
    }

    /**
     * OS-initiated VPN permission withdrawal. Per the P3-T6 architecture study
     * this maps to the dedicated `Revoked` transition, **not** to a parallel
     * teardown path — the state machine stays the single source of truth.
     */
    override fun onRevoke() {
        Log.w(TAG, "onRevoke: VPN permission withdrawn by the system")
        setLockdown(false)
        val token = stateMachine.activeSession
        ioScope.launch {
            if (token != null) stateMachine.onRevoke()
            stopEngine(StopReason.USER_STOP)
            closeTunOnce()
        }
        stopSelf()
    }

    override fun onDestroy() {
        Log.i(TAG, "onDestroy")
        // Deliberately NOT cancelling ioScope before the descriptor is closed.
        // Force a final stop, then close on cleanupScope, which outlives the
        // service. Nothing here blocks the main thread.
        val token = stateMachine.activeSession
        cleanupScope.launch {
            try {
                if (token != null && stateMachine.stop() == VpnCommandResult.Accepted) {
                    stopEngine(StopReason.ON_DESTROY)
                    stateMachine.onStopped(token)
                }
                closeTunOnce()
            } finally {
                cleanupScope.cancel()
                stateMachine.close()
            }
        }
        ioScope.cancel()
        if (current === this) {
            current = null
        }
        super.onDestroy()
        ServiceLifecycleHub.destroyed()
    }


    // ------------------------------------------------------------- transitions

    private fun requestStart() {
        val pendingLaunch = PendingConfigHolder.takeLaunchConfig()
        val result = stateMachine.start()

        // A server switch that outruns the previous teardown lands here: the
        // stop was accepted, `state -> Stopping` is still in flight, and
        // `start()` correctly refuses to layer a session over a teardown
        // (RejectedBusy). Surfacing that to the user would make a perfectly
        // valid switch fail, so wait (bounded) for the resting state and retry
        // once. `CommandVerdictHub` is only published after the retry, which
        // keeps the Dart `start()` await semantically identical.
        if (result == VpnCommandResult.RejectedBusy &&
            stateMachine.currentState is VpnState.Stopping
        ) {
            Log.i(TAG, "start deferred: previous teardown still in flight")
            ioScope.launch {
                val stopped = awaitTeardownComplete(TEARDOWN_WAIT_MS)
                val retry = if (stopped) {
                    stateMachine.start()
                } else {
                    VpnCommandResult.RejectedBusy
                }
                CommandVerdictHub.publish(CommandKind.START, retry)
                if (retry == VpnCommandResult.Accepted) {
                    Log.i(TAG, "start accepted after teardown wait")
                    runStartSequence(pendingLaunch?.configJson, pendingLaunch?.probeConfig)
                } else {
                    Log.w(TAG, "start rejected after teardown wait: " +
                        "$retry (state=${stateMachine.currentState})")
                }
            }
            return
        }

        CommandVerdictHub.publish(CommandKind.START, result)
        when (result) {
            VpnCommandResult.Accepted -> ioScope.launch {
                runStartSequence(pendingLaunch?.configJson, pendingLaunch?.probeConfig)
            }
            else -> {
                Log.w(TAG, "start rejected: $result (state=${stateMachine.currentState})")
            }
        }
    }

    /**
     * Waits for an in-flight teardown to leave [VpnState.Stopping].
     *
     * Bounded by [maxMillis] so a wedged teardown can never block a start
     * forever (the state machine's own stop watchdog is the authority for that
     * case; this method only serializes against the normal ~50 ms window).
     *
     * @return true when the machine is no longer [VpnState.Stopping].
     */
    private suspend fun awaitTeardownComplete(maxMillis: Long): Boolean {
        val deadline = System.currentTimeMillis() + maxMillis
        while (stateMachine.currentState is VpnState.Stopping &&
            System.currentTimeMillis() < deadline
        ) {
            delay(TEARDOWN_POLL_MS)
        }
        return stateMachine.currentState !is VpnState.Stopping
    }

    /**
     * Preparing -> Starting -> Running. Mirrors the study's Domain 1 startup
     * sequence, driving the real `libbox` engine since P3-T7.
     *
     * ## The start/stop race (a real descriptor leak this sequence now closes)
     *
     * A stop can arrive while `establish()` is still in flight. The machine
     * correctly lands on `Stopped`, the teardown's [closeTunOnce] finds no
     * descriptor yet, and then this sequence acquires one — which, before the
     * [tunPfd] fix, could never be released. The `onPreparingComplete` check
     * below is therefore not just a legality guard: when it is refused, this
     * sequence owns a descriptor nobody else will close, so it releases it.
     */
    private suspend fun runStartSequence(
        configJson: String? = null,
        probeConfig: LoopbackProbeConfig? = null,
    ) {
        val token = stateMachine.activeSession ?: return
        // Fresh session: no `urltest` winner exists until the command client
        // reports one, so a stale country flag can never survive a restart.
        ActiveOutboundTagHub.publish(null)
        try {
            val isReal = !configJson.isNullOrBlank() &&
                configJson.contains("\"type\": \"block\"") != true &&
                configJson.contains("\"type\":\"block\"") != true
            val enableIpv6 = shouldEnableIpv6Tun(configJson)
            val pfd = withContext(Dispatchers.IO) {
                establishTun(isRealConfig = isReal, enableIpv6 = enableIpv6)
            }
            if (pfd == null) {
                Log.e(TAG, "establish() returned null; treating as permission/revocation")
                stateMachine.onFailure(token, "establish() returned null")
                return
            }
            val old = tunPfd.getAndSet(pfd)
            try {
                old?.close()
            } catch (_: Throwable) {}
            Log.i(TAG, "TUN descriptor acquired (fd=${pfd.fd})")

            if (!stateMachine.onPreparingComplete(token)) {
                // The session was superseded while establish() was in flight (a
                // stop arrived first), so `Stopped -> Starting` is *refused* --
                // correctly. This descriptor belongs to a dead session and is
                // nobody else's to release, so release it here.
                Log.i(TAG, "start superseded before Running; releasing TUN descriptor")
                closeTunOnce()
                return
            }
            Log.i(TAG, "state -> Starting")

            LibboxBootstrap.ensureSetup(this)
            withTimeout(15_000L) {
                engine.start(pfd.fd, configJson) // real: Libbox.newService(...) + BoxService.start()
            }

            if (stateMachine.onRunning(token)) Log.i(TAG, "state -> Running")
            val gatePassed = verifyStartupDataPlane(
                token = token,
                probeConfig = probeConfig,
                stateMachine = stateMachine,
                verificationJobHolder = verificationJob,
                verifier = dataPlaneVerifier,
                onStopEngine = { stopEngine(StopReason.DATA_PLANE_FAILED) },
                onCleanupAfterFailure = {
                    if (isLockdownEnabled) {
                        Log.i(TAG, "Verification failed and lockdown enabled; establishing lockdown TUN")
                        establishLockdownTun()
                    } else {
                        closeTunOnce()
                        if (!PendingConfigHolder.hasPending() && stopStartIdSafely()) {
                            stopSelf(latestStartId)
                        }
                    }
                },
            )
            if (gatePassed) {
                Log.i(TAG, "state -> Running")
            }
        } catch (cancelled: CancellationException) {
            Log.i(TAG, "start verification cancelled")
            throw cancelled
        } catch (t: Throwable) {
            // The reason must be SPECIFIC (ROADMAP P3-T7 "Notes for Agent"): the
            // bare class name `proxyerror` is only gomobile's proxy wrapper and
            // says nothing about the cause. The real Go error travels in the
            // message -- observed on-device as "pre-start cache file: open
            // cache.db: read-only file system" -- so it belongs in the state's
            // reason, not only in the log line.
            val reason = "start failed: ${t.javaClass.simpleName}: ${t.message}"
            Log.e(TAG, reason)
            stateMachine.onFailure(token, reason)
            if (isLockdownEnabled) {
                Log.i(TAG, "Start failed and lockdown enabled; establishing lockdown TUN")
                establishLockdownTun()
            } else {
                // No lockdown TUN will take ownership of the descriptor, so the
                // failed session must release it or tun0 leaks until the
                // process dies.
                Log.i(TAG, "Start failed without lockdown; releasing TUN descriptor")
                closeTunOnce()
            }
        }
    }

    private fun stopStartIdSafely(): Boolean = latestStartId >= 0

    private fun requestStop(reason: StopReason, stopStartId: Int = -1) {
        verificationJob.getAndSet(null)?.cancel()
        val token = stateMachine.activeSession
        ioScope.launch {
            val result = stateMachine.stop()
            CommandVerdictHub.publish(CommandKind.STOP, result)
            if (token != null && result == VpnCommandResult.Accepted) {
                Log.i(TAG, "state -> Stopping (reason=$reason)")
                stopEngine(reason)
                closeTunOnce()
                if (stateMachine.onStopped(token)) Log.i(TAG, "state -> Stopped")
            }
            if (isLockdownEnabled) {
                Log.i(TAG, "Lockdown active: establishing lockdown TUN and keeping service alive")
                establishLockdownTun()
            } else {
                // Scoped stop: if a newer ACTION_START arrived while this
                // teardown was running, the framework ignores this older id and
                // the service survives for the new session. A bare stopSelf()
                // here killed the brand-new session's service ~1 frame after
                // its ACTION_START.
                if (PendingConfigHolder.hasPending()) {
                    Log.i(TAG, "skipping stopSelf: new ACTION_START config already staged")
                } else if (stopStartId >= 0) {
                    Log.i(TAG, "stopSelf(startId=$stopStartId) " +
                        "(latestStartId=$latestStartId)")
                    stopSelf(stopStartId)
                } else {
                    stopSelf()
                }
            }
        }
    }

    /**
     * Stops the engine, logging — rather than swallowing — a teardown failure.
     *
     * These paths (`ACTION_STOP`, `onRevoke`, `onDestroy`) all run after the
     * state machine has already committed to a terminal state, and
     * `Stopping -> Error` is *illegal* in the normative graph, so a teardown
     * failure cannot be reported as `Error` without coercing an impossible
     * transition. It must therefore be observable somewhere, and logcat is that
     * somewhere: the ROADMAP's "do not silently swallow any libbox error" rule
     * applies to `runCatching { … }` just as much as to a bare try/catch.
     */
    private suspend fun stopEngine(reason: StopReason) {
        // Cleared before the engine teardown so the UI drops the resolved
        // country at the same moment the tunnel starts going down.
        ActiveOutboundTagHub.publish(null)
        runCatching { engine.stop() }
            .onFailure {
                Log.w(
                    TAG,
                    "engine stop failed (reason=$reason): " +
                        "${it.javaClass.simpleName}: ${it.message}",
                )
            }
    }

    /** Idempotent, off-main-thread, safe to call from any teardown path. */
    private suspend fun closeTunOnce() {
        // Atomic claim: exactly one caller wins the descriptor, so a double
        // teardown cannot double-close, and — critically — a descriptor
        // published by a racing start *after* an earlier close is still
        // released rather than stranded (see the [tunPfd] KDoc).
        val pfd = tunPfd.getAndSet(null) ?: return
        withContext(Dispatchers.IO) {
            runCatching { pfd.close() }
                .onSuccess { Log.i(TAG, "TUN descriptor closed") }
                .onFailure { Log.w(TAG, "descriptor close failed: ${it.message}") }
        }
    }

    // ------------------------------------------------------------------- TUN

    /**
     * Builds a deliberately **restricted** TUN. These are placeholder values, not
     * a working tunnel:
     *
     *  - Address `10.111.222.1/24` — an RFC1918 address in a range chosen to be
     *    unlikely to collide with the test device's real network.
     *  - Route `10.111.222.0/24` — the same test range only. A real tunnel uses
     *    `0.0.0.0/0`; restricting the route here means this lifecycle test
     *    cannot hijack the device's actual traffic. That matters even with the
     *    real libbox engine: the Gate A config's only outbound is `block`, so
     *    anything routed here would be silently discarded rather than proxied.
     *  - DNS `10.111.222.2` — inside the same reserved range and therefore
     *    unroutable, so DNS cannot be perturbed.
     */
    private fun establishTun(
        isRealConfig: Boolean = false,
        enableIpv6: Boolean = true,
    ): ParcelFileDescriptor? =
        if (isRealConfig) {
            Builder()
                .setSession("Brick VPN")
                .setMtu(TUN_MTU)
                .addAddress(TUN_ADDRESS, TUN_PREFIX)
                .apply {
                    if (enableIpv6) {
                        addAddress(TUN_ADDRESS_V6, TUN_PREFIX_V6)
                    }
                }
                .addRoute("0.0.0.0", 0)
                .apply {
                    if (enableIpv6) {
                        addRoute("::", 0)
                    }
                }
                .addDnsServer("1.1.1.1")
                .addDnsServer("8.8.8.8")
                .establish()
        } else {
            Builder()
                .setSession("Brick VPN")
                .addAddress(TUN_ADDRESS, TUN_PREFIX)
                .addRoute(TUN_SUBNET, TUN_PREFIX)
                .addDnsServer(TUN_DNS)
                .establish()
        }

    private fun VpnState.isInactiveForLockdown(): Boolean =
        this is VpnState.Idle || this is VpnState.Stopped || this is VpnState.Error || this is VpnState.Revoked

    internal fun handleLockdownChange(active: Boolean) {
        ioScope.launch {
            if (active) {
                if (stateMachine.currentState.isInactiveForLockdown()) {
                    establishLockdownTun()
                }
            } else {
                if (stateMachine.currentState.isInactiveForLockdown()) {
                    closeTunOnce()
                    stopSelf()
                }
            }
        }
    }

    private fun establishLockdownTun() {
        try {
            val builder = Builder()
                .setSession("Brick VPN Lockdown")
                .setMtu(TUN_MTU)
                .addAddress(TUN_ADDRESS, TUN_PREFIX)
                .addAddress(TUN_ADDRESS_V6, TUN_PREFIX_V6)
                .addRoute("0.0.0.0", 0)
                .addRoute("::", 0)
                .addDnsServer(TUN_DNS)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                builder.setMetered(false)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                builder.setBlocking(true)
            }
            val pfd = builder.establish()
            if (pfd != null) {
                val old = tunPfd.getAndSet(pfd)
                try {
                    old?.close()
                } catch (_: Throwable) {}
                Log.i(TAG, "Lockdown TUN established (fd=${pfd.fd}) - blackholing traffic")
            }
        } catch (t: Throwable) {
            Log.e(TAG, "Failed to establish lockdown TUN: ${t.message}")
        }
    }

    // ---------------------------------------------------- foreground / notification

    private fun startForegroundSafely() {
        ensureNotificationChannel()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            // API 34+ requires an explicit, manifest-declared type.
            startForeground(
                NOTIFICATION_ID,
                buildNotification(),
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, buildNotification())
        }
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, CHANNEL_NAME, NotificationManager.IMPORTANCE_LOW)
        )
    }

    private fun buildNotification(): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val contentIntent = launchIntent?.let {
            PendingIntent.getActivity(
                this,
                0,
                it,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        }
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setContentTitle("Brick VPN")
            .setContentText("Tunnel active")
            .setOngoing(true)
            .apply { if (contentIntent != null) setContentIntent(contentIntent) }
            .build()
    }

    enum class StopReason { ACTION_STOP, USER_STOP, ON_DESTROY, DATA_PLANE_FAILED }

    companion object {
        private const val START_WATCHDOG_TIMEOUT_MILLIS = 20_000L
        internal const val DATA_PLANE_UNREACHABLE_CODE = "DATA_PLANE_UNREACHABLE"
        private const val DATA_PLANE_PROBE_HOST = "www.gstatic.com"
        private const val DATA_PLANE_PROBE_PORT = 443
        private const val DATA_PLANE_PROBE_PATH = "/webp/gallery/1.webp"
        private const val DATA_PLANE_MIN_BYTES = 25_000

        /**
         * Total wall-clock budget of ONE probe attempt: connect + CONNECT +
         * TLS handshake + request + body are all charged against it, so a
         * peer that trickles bytes can never stretch an attempt past it.
         */
        private const val DATA_PLANE_TIMEOUT_MS = 4_500
        private const val DATA_PLANE_RETRY_DELAY_MS = 600L

        internal suspend fun verifyStartupDataPlane(
            token: SessionToken,
            probeConfig: LoopbackProbeConfig?,
            stateMachine: VpnStateMachine,
            verificationJobHolder: AtomicReference<Job?>,
            verifier: suspend (LoopbackProbeConfig) -> Boolean,
            onStopEngine: suspend () -> Unit,
            onCleanupAfterFailure: suspend () -> Unit,
        ): Boolean {
            if (probeConfig == null) {
                return stateMachine.onRunning(token)
            }
            val passed = coroutineScope {
                val job = async { verifier(probeConfig) }
                verificationJobHolder.set(job)
                try {
                    job.await()
                } finally {
                    verificationJobHolder.compareAndSet(job, null)
                }
            }
            if (passed) {
                return stateMachine.onRunning(token)
            }
            withContext(NonCancellable) {
                onStopEngine()
                stateMachine.onFailure(token, DATA_PLANE_UNREACHABLE_CODE)
                onCleanupAfterFailure()
            }
            return false
        }

        internal suspend fun defaultDataPlaneVerify(
            cfg: LoopbackProbeConfig,
            attemptRunner: (LoopbackProbeConfig, (Socket) -> Unit) -> Boolean = { c, onSock ->
                probeHttpsAssetViaLoopbackProxy(c, onSocketCreated = onSock)
            },
        ): Boolean {
            if (runAttemptInterruptible(cfg, attemptRunner)) return true
            delay(DATA_PLANE_RETRY_DELAY_MS)
            return runAttemptInterruptible(cfg, attemptRunner)
        }

        private suspend fun runAttemptInterruptible(
            cfg: LoopbackProbeConfig,
            attemptRunner: (LoopbackProbeConfig, (Socket) -> Unit) -> Boolean,
        ): Boolean {
            val activeSocket = AtomicReference<Socket?>(null)
            return kotlinx.coroutines.suspendCancellableCoroutine { cont ->
                cont.invokeOnCancellation {
                    runCatching { activeSocket.getAndSet(null)?.close() }
                }
                val worker = Thread({
                    val ok = try {
                        attemptRunner(cfg) { sock ->
                            activeSocket.set(sock)
                            if (cont.isCancelled) {
                                runCatching { sock.close() }
                            }
                        }
                    } catch (_: Throwable) {
                        false
                    } finally {
                        activeSocket.set(null)
                    }
                    if (cont.isActive) {
                        cont.resumeWith(Result.success(ok))
                    }
                }, "brick-dp-verify")
                worker.isDaemon = true
                worker.start()
            }
        }

        /**
         * One HTTPS GET through the loopback HTTP proxy, as the pre-`Running`
         * data-plane gate.
         *
         * `timeoutMs` is the TOTAL wall-clock budget of one attempt — connect,
         * CONNECT, TLS handshake, request, and body together. Per-socket
         * timeouts alone cannot express that: a peer that keeps trickling a byte
         * every few milliseconds resets every read timeout forever, so the probe
         * would block for minutes on a peer that will never deliver the asset.
         * A daemon watchdog therefore closes the sockets when the budget is
         * spent, which guarantees this call returns shortly after `timeoutMs` even
         * if the peer trickles bytes forever.
         */
        internal fun probeHttpsAssetViaLoopbackProxy(
            cfg: LoopbackProbeConfig,
            targetHost: String = DATA_PLANE_PROBE_HOST,
            targetPort: Int = DATA_PLANE_PROBE_PORT,
            targetPath: String = DATA_PLANE_PROBE_PATH,
            minBodyBytes: Int = DATA_PLANE_MIN_BYTES,
            timeoutMs: Int = DATA_PLANE_TIMEOUT_MS,
            sslSocketFactory: SSLSocketFactory = SSLSocketFactory.getDefault() as SSLSocketFactory,
            verifyHostname: Boolean = true,
            onSocketCreated: ((Socket) -> Unit)? = null,
        ): Boolean {
            val deadlineNanos = System.nanoTime() + timeoutMs.toLong() * 1_000_000L
            fun remainingMs(): Int {
                val leftMs = (deadlineNanos - System.nanoTime()) / 1_000_000L
                if (leftMs <= 0L) throw SocketTimeoutException("data-plane probe deadline exceeded")
                return if (leftMs > Int.MAX_VALUE.toLong()) Int.MAX_VALUE else leftMs.toInt()
            }

            val rawSock = Socket()
            val sslRef = AtomicReference<SSLSocket?>(null)
            val finished = CountDownLatch(1)
            var sslSock: SSLSocket? = null

            onSocketCreated?.invoke(rawSock)

            // Backstop for the case per-socket timeouts cannot catch: a peer that
            // keeps every single read succeeding while the total budget drains.
            // The raw socket is closed FIRST because it unblocks a thread parked
            // in a read or inside startHandshake; closing the TLS socket alone can
            // leave the handshake waiting on the raw stream.
            val watchdog = Thread({
                val timedOut = try {
                    !finished.await(timeoutMs.toLong(), TimeUnit.MILLISECONDS)
                } catch (_: InterruptedException) {
                    false
                }
                if (timedOut) {
                    try {
                        rawSock.close()
                    } catch (_: Throwable) {}
                    try {
                        sslRef.get()?.close()
                    } catch (_: Throwable) {}
                }
            }, "brick-dp-probe-watchdog")
            watchdog.isDaemon = true
            watchdog.start()

            return try {
                rawSock.soTimeout = remainingMs()
                rawSock.connect(InetSocketAddress("127.0.0.1", cfg.port), remainingMs())
                val credBytes = "${cfg.username}:${cfg.password}".toByteArray(StandardCharsets.UTF_8)
                val authB64 = encodeBase64Ascii(credBytes)
                val out = rawSock.getOutputStream()
                val connectReq = "CONNECT $targetHost:$targetPort HTTP/1.1\r\n" +
                    "Host: $targetHost:$targetPort\r\n" +
                    "Proxy-Authorization: Basic $authB64\r\n\r\n"
                out.write(connectReq.toByteArray(StandardCharsets.US_ASCII))
                out.flush()

                rawSock.soTimeout = remainingMs()
                val rawIn = BufferedInputStream(rawSock.getInputStream())
                val connectStatus = readHttpStatusLineAndHeaders(rawIn).first
                if (connectStatus !in 200..299) {
                    return false
                }

                val created = sslSocketFactory.createSocket(rawSock, targetHost, targetPort, true) as SSLSocket
                // Publish the TLS socket before the handshake so the watchdog can
                // close it as well as the raw stream.
                sslRef.set(created)
                sslSock = created
                created.soTimeout = remainingMs()
                created.startHandshake()
                if (verifyHostname && !HttpsURLConnection.getDefaultHostnameVerifier().verify(targetHost, created.session)) {
                    throw SSLPeerUnverifiedException("Hostname verification failed for $targetHost")
                }

                val sslOut = created.getOutputStream()
                val httpReq = "GET $targetPath HTTP/1.1\r\n" +
                    "Host: $targetHost\r\n" +
                    "Connection: close\r\n\r\n"
                sslOut.write(httpReq.toByteArray(StandardCharsets.US_ASCII))
                sslOut.flush()

                created.soTimeout = remainingMs()
                val sslIn = BufferedInputStream(created.getInputStream())
                val (httpStatus, isChunked) = readHttpStatusLineAndHeaders(sslIn)
                if (httpStatus != 200) {
                    return false
                }
                val receivedBytes = if (isChunked) {
                    countChunkedBodyBytes(sslIn, minBodyBytes)
                } else {
                    countRawBodyBytes(sslIn, minBodyBytes)
                }
                receivedBytes >= minBodyBytes
            } catch (_: Throwable) {
                false
            } finally {
                finished.countDown()
                try {
                    sslSock?.close()
                } catch (_: Throwable) {}
                try {
                    rawSock.close()
                } catch (_: Throwable) {}
            }
        }

        private fun readHttpStatusLineAndHeaders(input: BufferedInputStream): Pair<Int, Boolean> {
            val statusLine = readAsciiLine(input) ?: return (-1 to false)
            val parts = statusLine.split(' ')
            val code = parts.getOrNull(1)?.toIntOrNull() ?: return (-1 to false)
            var isChunked = false
            while (true) {
                val line = readAsciiLine(input) ?: break
                if (line.isEmpty()) break
                if (line.startsWith("transfer-encoding:", ignoreCase = true) &&
                    line.contains("chunked", ignoreCase = true)
                ) {
                    isChunked = true
                }
            }
            return (code to isChunked)
        }

        private fun readAsciiLine(input: BufferedInputStream): String? {
            val buf = ByteArrayOutputStream(128)
            var prevCr = false
            while (true) {
                val b = input.read()
                if (b == -1) {
                    return if (buf.size() == 0) null else buf.toString(StandardCharsets.US_ASCII.name())
                }
                if (b == '\n'.code) {
                    val bytes = buf.toByteArray()
                    val len = if (prevCr && bytes.isNotEmpty()) bytes.size - 1 else bytes.size
                    return String(bytes, 0, len, StandardCharsets.US_ASCII)
                }
                prevCr = (b == '\r'.code)
                buf.write(b)
            }
        }

        private fun countRawBodyBytes(input: BufferedInputStream, target: Int): Int {
            var total = 0
            val buf = ByteArray(8192)
            while (total < target) {
                val n = input.read(buf)
                if (n <= 0) break
                total += n
            }
            return total
        }

        private fun countChunkedBodyBytes(input: BufferedInputStream, target: Int): Int {
            var total = 0
            val buf = ByteArray(8192)
            while (total < target) {
                val sizeLine = readAsciiLine(input) ?: break
                val hex = sizeLine.substringBefore(';').trim()
                val chunkLen = hex.toIntOrNull(16) ?: break
                if (chunkLen <= 0) break
                var rem = chunkLen
                while (rem > 0) {
                    val toRead = minOf(rem, buf.size)
                    val n = input.read(buf, 0, toRead)
                    if (n <= 0) return total
                    total += n
                    rem -= n
                    if (total >= target) return total
                }
                readAsciiLine(input) // trailing CRLF after chunk
            }
            return total
        }

        internal fun encodeBase64Ascii(bytes: ByteArray): String {
            val alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
            val out = StringBuilder(((bytes.size + 2) / 3) * 4)
            var i = 0
            while (i < bytes.size) {
                val b0 = bytes[i].toInt() and 0xff
                val b1 = if (i + 1 < bytes.size) bytes[i + 1].toInt() and 0xff else -1
                val b2 = if (i + 2 < bytes.size) bytes[i + 2].toInt() and 0xff else -1
                out.append(alphabet[b0 ushr 2])
                if (b1 < 0) {
                    out.append(alphabet[(b0 and 0x03) shl 4])
                    out.append("==")
                } else {
                    out.append(alphabet[((b0 and 0x03) shl 4) or (b1 ushr 4)])
                    if (b2 < 0) {
                        out.append(alphabet[(b1 and 0x0f) shl 2])
                        out.append('=')
                    } else {
                        out.append(alphabet[((b1 and 0x0f) shl 2) or (b2 ushr 6)])
                        out.append(alphabet[b2 and 0x3f])
                    }
                }
                i += 3
            }
            return out.toString()
        }
        /**
         * Test seam: lets an instrumented test supply the engine BEFORE
         * `runStartSequence` reads it.
         *
         * [engine] is a `var` so a test can inject a fake, but a `VpnService` is
         * created by the system at `startForegroundService(...)` time, so a test
         * that assigns `svc.engine` afterwards races the start sequence. This
         * factory is read during construction, which makes substitution
         * deterministic. Always `null` in production.
         */
        @Volatile
        @JvmStatic
        var engineFactoryForTests: (() -> TunnelEngine)? = null

        private const val TAG = "BrickVpnService"
        private const val CHANNEL_ID = "brick_vpn_gate_a"
        private const val CHANNEL_NAME = "VPN status"
        private const val NOTIFICATION_ID = 1001
        /** Upper bound for serializing a start behind an in-flight teardown. */
        private const val TEARDOWN_WAIT_MS = 3_000L

        /** Poll interval while waiting for a teardown to reach a resting state. */
        private const val TEARDOWN_POLL_MS = 10L

        private const val TUN_ADDRESS = "10.111.222.1"
        private const val TUN_ADDRESS_V6 = "fdfe:dcba:9876::1"
        private const val TUN_SUBNET = "10.111.222.0"
        private const val TUN_DNS = "10.111.222.2"
        private const val TUN_PREFIX = 24
        private const val TUN_PREFIX_V6 = 126
        private const val TUN_MTU = 1500

        /**
         * Returns `false` ONLY when `tun-in` is present in [configJson] with at
         * least one configured CIDR and none of its entries contains `:` (IPv6);
         * defaults to `true` for all legacy / non-HTTP / dual-stack configs.
         */
        internal fun shouldEnableIpv6Tun(configJson: String?): Boolean {
            if (configJson.isNullOrBlank()) return true
            return try {
                val inbounds = JSONObject(configJson).optJSONArray("inbounds") ?: return true
                for (i in 0 until inbounds.length()) {
                    val inbound = inbounds.optJSONObject(i) ?: continue
                    if (inbound.optString("tag") != "tun-in") continue
                    val addresses = inbound.optJSONArray("address") ?: return true
                    val entries = (0 until addresses.length())
                        .mapNotNull { idx -> addresses.optString(idx).takeIf { it.isNotBlank() } }
                    if (entries.isEmpty()) return true
                    return entries.any { it.contains(':') }
                }
                true
            } catch (_: Throwable) {
                true
            }
        }

        const val ACTION_START = "dev.brickvpn.harness.action.START"
        const val ACTION_STOP = "dev.brickvpn.harness.action.STOP"
        const val ACTION_LOCKDOWN = "dev.brickvpn.harness.action.LOCKDOWN"

        /** The running instance, for instrumented tests. */
        @Volatile
        var current: BrickVpnService? = null
            private set

        @Volatile
        var isLockdownEnabled: Boolean = false
            private set

        fun setLockdown(active: Boolean, context: Context? = null) {
            isLockdownEnabled = active
            val svc = current
            if (svc != null) {
                svc.handleLockdownChange(active)
            } else if (active && context != null) {
                try {
                    if (prepare(context) == null) {
                        val intent = Intent(context, BrickVpnService::class.java).apply {
                            action = ACTION_LOCKDOWN
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            context.startForegroundService(intent)
                        } else {
                            context.startService(intent)
                        }
                    }
                } catch (t: Throwable) {
                    Log.e(TAG, "Failed to start BrickVpnService for lockdown: ${t.message}")
                }
            }
        }
    }
}
