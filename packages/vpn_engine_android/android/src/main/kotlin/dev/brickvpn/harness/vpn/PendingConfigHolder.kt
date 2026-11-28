package dev.brickvpn.harness.vpn

import java.util.concurrent.atomic.AtomicReference

data class LoopbackProbeConfig(
    val port: Int,
    val username: String,
    val password: String,
)

data class PendingLaunchConfig(
    val configJson: String,
    val probeConfig: LoopbackProbeConfig? = null,
)

object PendingConfigHolder {
    private val pending = AtomicReference<PendingLaunchConfig?>(null)

    fun put(configJson: String, probeConfig: LoopbackProbeConfig? = null) {
        pending.set(PendingLaunchConfig(configJson = configJson, probeConfig = probeConfig))
    }

    fun take(): String? = pending.getAndSet(null)?.configJson

    fun takeLaunchConfig(): PendingLaunchConfig? = pending.getAndSet(null)

    fun hasPending(): Boolean = pending.get() != null

    fun clearIfMatches(expected: String): Boolean {
        while (true) {
            val current = pending.get() ?: return false
            if (current.configJson != expected) return false
            if (pending.compareAndSet(current, null)) return true
        }
    }

    fun clear() {
        pending.set(null)
    }
}
