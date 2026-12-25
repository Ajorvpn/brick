package dev.brickvpn.harness.vpn

import android.util.Log

/**
 * P3-T13 Part A seam: informed whenever `BrickVpnService` is created or
 * destroyed, carrying the live [VpnStateMachine] so Part B's Pigeon bridge can
 * attach to the real machine (state flow, session) without polling or
 * re-creating one.
 *
 * Exactly one observer at a time. Events fired while [observer] is `null` are
 * dropped — a later observer does not replay missed events.
 */
interface ServiceLifecycleObserver {

    /** The service finished `onCreate`; [machine] is its live state machine. */
    fun onCreated(machine: VpnStateMachine)

    /** The service entered `onDestroy`. */
    fun onDestroyed()
}

/**
 * Registry for the single [ServiceLifecycleObserver].
 *
 * - [created] / [destroyed] are called by `BrickVpnService` as the LAST
 *   statement of `onCreate` / `onDestroy`, after the service's own state is
 *   consistent.
 * - Both calls NEVER throw: a throwing observer is caught and routed to
 *   [errorLogger] (default: `android.util.Log.w`), and a throwing
 *   [errorLogger] is itself caught — a seam must not be able to take the
 *   service down.
 * - [reset] clears both hooks (tests call it in `@After`).
 */
object ServiceLifecycleHub {

    private const val TAG = "ServiceLifecycleHub"

    /** Sink for lifecycle events. Exactly one; `null` (the default) drops all. */
    @Volatile
    @JvmStatic
    var observer: ServiceLifecycleObserver? = null

    /**
     * Failure sink for a throwing [observer]. `null` (the default) falls back
     * to `Log.w`. Overridden by JVM tests so no `android.*` class is touched
     * on the host.
     */
    @Volatile
    @JvmStatic
    var errorLogger: ((String, Throwable) -> Unit)? = null

    /** Publishes a creation event. Synchronous; never throws. */
    @JvmStatic
    fun created(machine: VpnStateMachine) {
        try {
            observer?.onCreated(machine)
        } catch (t: Throwable) {
            report("onCreated", t)
        }
    }

    /** Publishes a destruction event. Synchronous; never throws. */
    @JvmStatic
    fun destroyed() {
        try {
            observer?.onDestroyed()
        } catch (t: Throwable) {
            report("onDestroyed", t)
        }
    }

    /** Clears [observer] and [errorLogger]. */
    @JvmStatic
    fun reset() {
        observer = null
        errorLogger = null
    }

    internal fun report(where: String, t: Throwable) {
        try {
            val logger = errorLogger
            if (logger != null) {
                logger("$where threw", t)
            } else {
                Log.w(TAG, "$where threw", t)
            }
        } catch (_: Throwable) {
            // Deliberately final: created()/destroyed() are documented never to
            // throw, so even a failing errorLogger must not escape. This is the
            // one place in the seam where swallowing is the contract.
        }
    }
}

/**
 * Deduplicating publisher for the tag of the outbound the live native
 * `urltest` group has selected (`proxy-0`, `proxy-1`, ...).
 *
 * ## Why a hub instead of a direct callback
 *
 * `LibboxTunnelEngine` runs inside `BrickVpnService`, a different component
 * from the Flutter plugin that owns the Dart EventChannel. The engine must not
 * know about Flutter, and the plugin must not reach into the engine, so both
 * meet here — the same shape [ServiceLifecycleHub] already uses for the state
 * machine.
 *
 * ## Contract
 *
 * - Values are opaque candidate tags, or `null` when no pool is active.
 *   Never a hostname, IP address, or credential.
 * - Duplicate publications are dropped, so a switching `urltest` produces one
 *   event per real change and no event at all while the winner is stable.
 * - At most one listener (the Dart stream handler). A listener that attaches
 *   mid-session calls [replayTo] to receive the current winner immediately,
 *   which [publish] alone would have deduped away.
 * - Never throws: a throwing listener is caught and routed to
 *   [ServiceLifecycleHub.errorLogger].
 */
object ActiveOutboundTagHub {

    private const val TAG = "ActiveOutboundTagHub"

    private val lock = Any()
    private var current: String? = null
    private var hasValue: Boolean = false

    /** The Dart-side sink. `null` (the default) retains the latest value. */
    @Volatile
    @JvmStatic
    var listener: ((String?) -> Unit)? = null

    /** Latest published tag, or `null` when none is active. */
    @JvmStatic
    fun currentTag(): String? = synchronized(lock) { current }

    /** Publishes [tag], dropping an unchanged repeat. Never throws. */
    @JvmStatic
    fun publish(tag: String?) {
        val normalized = tag?.trim()?.takeIf { it.isNotEmpty() }
        val emit: Boolean
        synchronized(lock) {
            emit = !hasValue || current != normalized
            current = normalized
            hasValue = true
        }
        if (!emit) return
        val sink = listener ?: return
        try {
            sink(normalized)
        } catch (t: Throwable) {
            ServiceLifecycleHub.report("$TAG listener", t)
        }
    }

    /** Replays the retained value to a freshly attached listener. */
    @JvmStatic
    fun replayTo(sink: (String?) -> Unit) {
        val tag = synchronized(lock) { if (hasValue) current else null }
        try {
            sink(tag)
        } catch (t: Throwable) {
            ServiceLifecycleHub.report("$TAG replay", t)
        }
    }

    /** Clears the listener and forgets the retained value (tests call this). */
    @JvmStatic
    fun reset() {
        listener = null
        synchronized(lock) {
            current = null
            hasValue = false
        }
    }
}

/**
 * Latest per-candidate `urltest` results from `Libbox.CommandGroup`.
 *
 * - Payload entries contain only an opaque candidate tag (`proxy-<i>`), the
 *   measured delay in milliseconds, and the native test timestamp in seconds.
 *   Never a hostname, IP address, or credential.
 * - Duplicate publications are dropped; stopping the pool publishes an empty
 *   list so the UI cannot show stale results.
 */
object UrlTestResultsHub {

    private const val TAG = "UrlTestResultsHub"

    private val lock = Any()
    private var current: List<Map<String, Any>> = emptyList()
    private var hasValue: Boolean = false

    /** The Dart-side sink. `null` (the default) retains the latest list. */
    @Volatile
    @JvmStatic
    var listener: ((List<Map<String, Any>>) -> Unit)? = null

    /** Publishes [results], dropping an unchanged repeat. Never throws. */
    @JvmStatic
    fun publish(results: List<Map<String, Any>>) {
        val normalized = results.toList()
        val emit: Boolean
        synchronized(lock) {
            emit = !hasValue || current != normalized
            current = normalized
            hasValue = true
        }
        if (!emit) return
        val sink = listener ?: return
        try {
            sink(normalized)
        } catch (t: Throwable) {
            ServiceLifecycleHub.report("$TAG listener", t)
        }
    }

    /** Replays the retained value to a freshly attached listener. */
    @JvmStatic
    fun replayTo(sink: (List<Map<String, Any>>) -> Unit) {
        val snapshot = synchronized(lock) { if (hasValue) current else emptyList() }
        try {
            sink(snapshot)
        } catch (t: Throwable) {
            ServiceLifecycleHub.report("$TAG replay", t)
        }
    }

    /** Clears the listener and forgets the retained value (tests call this). */
    @JvmStatic
    fun reset() {
        listener = null
        synchronized(lock) {
            current = emptyList()
            hasValue = false
        }
    }
}
