package dev.brickvpn.harness.vpn

import android.content.Context
import android.util.Log
import io.nekohasekai.libbox.libbox.CommandClient
import io.nekohasekai.libbox.libbox.CommandClientHandler
import io.nekohasekai.libbox.libbox.CommandClientOptions
import io.nekohasekai.libbox.libbox.CommandServer
import io.nekohasekai.libbox.libbox.CommandServerHandler
import io.nekohasekai.libbox.libbox.ConnectionEvents
import io.nekohasekai.libbox.libbox.Libbox
import io.nekohasekai.libbox.libbox.LogIterator
import io.nekohasekai.libbox.libbox.OutboundGroupItemIterator
import io.nekohasekai.libbox.libbox.OutboundGroupIterator
import io.nekohasekai.libbox.libbox.OverrideOptions
import io.nekohasekai.libbox.libbox.StatusMessage
import io.nekohasekai.libbox.libbox.StringIterator
import io.nekohasekai.libbox.libbox.SystemProxyStatus
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Real [TunnelEngine] backed by sing-box **v1.14.4** (`CommandServer` + `CommandClient`).
 */
class LibboxTunnelEngine(
    private val configJsonProvider: () -> String = { GATE_A_CONFIG_JSON },
    private val socketProtector: (Int) -> Unit = {},
    private val onLogReceived: (String) -> Unit = {},
    private val appContext: Context? = null,
    private val onActiveOutboundTag: (String?) -> Unit = ActiveOutboundTagHub::publish,
    private val onUrlTestResults: (List<Map<String, Any>>) -> Unit =
        UrlTestResultsHub::publish,
) : TunnelEngine {

    constructor(configJsonProvider: () -> String) : this(
        configJsonProvider = configJsonProvider,
        socketProtector = {},
    )

    constructor(
        configJsonProvider: () -> String,
        socketProtector: (Int) -> Unit,
    ) : this(
        configJsonProvider = configJsonProvider,
        socketProtector = socketProtector,
        onLogReceived = {},
        appContext = null,
    )

    private val tag = "LibboxTunnelEngine"

    @Volatile
    private var commandServer: CommandServer? = null

    @Volatile
    private var logClient: CommandClient? = null

    @Volatile
    private var lentFd: Int? = null

    @Volatile
    private var platformInterface: LibboxPlatformInterface? = null

    private val running = AtomicBoolean(false)

    /**
     * Config most recently accepted by libbox, kept so a failed reload can
     * restore it. `startOrReloadService` closes the previous instance before
     * starting the new one, so a rejected config would otherwise leave the
     * tunnel down.
     */
    @Volatile
    private var lastAppliedConfig: String? = null

    /**
     * Last tag handed to [onActiveOutboundTag], plus whether anything was ever
     * published. Together they dedupe `urltest` telemetry so a stable winner
     * emits nothing and a real switch (`proxy-1` -> `proxy-0`) emits once.
     */
    private var lastPublishedTag: String? = null
    private var hasPublishedTag = false

    /** Guards [lastPublishedTag] / [hasPublishedTag]. */
    private val tagLock = Any()

    /** Last result list handed to [onUrlTestResults], for dedupe. */
    private var lastPublishedResults: List<Map<String, Any>> = emptyList()
    private var hasPublishedResults = false

    private val serverHandler = object : CommandServerHandler {
        override fun serviceStop() {
            Log.i(tag, "CommandServerHandler.serviceStop")
        }

        override fun serviceReload() {
            Log.i(tag, "CommandServerHandler.serviceReload")
        }

        override fun getSystemProxyStatus(): SystemProxyStatus =
            SystemProxyStatus().apply {
                available = false
                enabled = false
            }

        override fun setSystemProxyEnabled(isEnabled: Boolean) {}

        override fun triggerNativeCrash() {}

        override fun writeDebugMessage(message: String?) {
            if (!message.isNullOrBlank()) {
                forwardLogLine(LEVEL_INFO, message)
            }
        }

        override fun connectSSHAgent(): Int = -1
    }

    override suspend fun start(tunFd: Int, configJson: String?) {
        check(commandServer == null) { "start() called while a libbox service is already running" }
        lentFd = tunFd
        // A new session starts with no known winner: drop any previous tag so
        // the UI cannot show a stale country while the pool is re-probing.
        resetActiveTagTracking()
        publishUrlTestResults(emptyList())
        val pi = LibboxPlatformInterface(
            context = appContext,
            tunFdProvider = { currentLentFd() },
            socketProtector = socketProtector,
        )
        platformInterface = pi
        val config = configJson?.takeIf { it.isNotBlank() } ?: configJsonProvider()
        try {
            val server = withContext(Dispatchers.IO) { Libbox.newCommandServer(serverHandler, pi) }
            commandServer = server
            withContext(Dispatchers.IO) { server.start() }
            withContext(Dispatchers.IO) { server.startOrReloadService(config, OverrideOptions()) }
            lastAppliedConfig = config
            running.set(true)
            Log.i(tag, "libbox service started; needWIFIState=${server.needWIFIState()}")

            val client = Libbox.newCommandClient(
                createLogClientHandler(),
                CommandClientOptions().apply {
                    addCommand(Libbox.CommandLog)
                    // `CommandClientOptions` accepts multiple commands
                    // (verified against the vendored `libbox.aar` with javap),
                    // so `urltest` group telemetry rides this same connection
                    // instead of a second RPC client.
                    addCommand(Libbox.CommandGroup)
                },
            )
            logClient = client
            withContext(Dispatchers.IO) {
                runCatching { client.connect() }
                    .onFailure { Log.w(tag, "log CommandClient connect skipped: ${it.message}") }
            }
        } catch (t: Throwable) {
            runCatching { logClient?.disconnect() }
                .onFailure { Log.w(tag, "cleanup logClient disconnect failed: ${it.message}") }
            runCatching { commandServer?.closeService() }
                .onFailure { Log.w(tag, "cleanup closeService failed: ${it.message}") }
            runCatching { commandServer?.close() }
                .onFailure { Log.w(tag, "cleanup CommandServer close failed: ${it.message}") }
            logClient = null
            commandServer = null
            platformInterface = null
            lentFd = null
            publishActiveTag(null)
            publishUrlTestResults(emptyList())
            val errLine = "ERROR libbox start failed: ${t.javaClass.simpleName}: ${t.message}"
            Log.e(tag, errLine)
            runCatching { onLogReceived(errLine) }
            runCatching { globalLogConsumer?.invoke(errLine) }
            throw t
        }
    }

    /**
     * Hot-reloads the running service with [configJson] (proxy sharing).
     *
     * libbox's `startOrReloadService` closes the previous instance and starts
     * a new one on the same borrowed TUN descriptor (libbox dups the fd it
     * gets from `openTun`, so the service-owned descriptor stays valid). If
     * the new config is rejected, the last accepted config is restored so a
     * bad proxy-sharing change can never take the tunnel offline.
     */
    override suspend fun reloadConfig(configJson: String): Boolean {
        val server = commandServer ?: return false
        if (!running.get()) return false
        return try {
            withContext(Dispatchers.IO) { server.startOrReloadService(configJson, OverrideOptions()) }
            lastAppliedConfig = configJson
            Log.i(tag, "libbox service reloaded with updated config")
            true
        } catch (t: Throwable) {
            Log.e(tag, "libbox reload failed: ${t.javaClass.simpleName}: ${t.message}")
            val previous = lastAppliedConfig
            if (previous != null && previous != configJson) {
                runCatching {
                    withContext(Dispatchers.IO) {
                        server.startOrReloadService(previous, OverrideOptions())
                    }
                }.onFailure { restoreError ->
                    Log.e(
                        tag,
                        "libbox restore after failed reload failed: " +
                            "${restoreError.javaClass.simpleName}: ${restoreError.message}",
                    )
                }
            }
            false
        }
    }

    override suspend fun stop() {
        val toDisconnect = logClient
        val toClose = commandServer
        logClient = null
        commandServer = null
        platformInterface = null
        lentFd = null
        lastAppliedConfig = null
        if (toClose == null && toDisconnect == null) {
            Log.i(tag, "stop(): no libbox service to close (already stopped)")
            return
        }
        withContext(Dispatchers.IO) {
            runCatching { toDisconnect?.disconnect() }
                .onFailure { Log.w(tag, "logClient disconnect failed: ${it.message}") }
            runCatching { toClose?.closeService() }
                .onFailure { Log.w(tag, "CommandServer closeService failed: ${it.message}") }
            toClose?.close()
        }
        running.set(false)
        // No pool is alive any more: the resolved winner and test results must
        // disappear immediately on disconnect / failure.
        publishActiveTag(null)
        publishUrlTestResults(emptyList())
        Log.i(tag, "libbox CommandServer closed")
    }

    private fun createLogClientHandler(): CommandClientHandler = object : CommandClientHandler {
        override fun clearLogs() {}

        override fun connected() {
            Log.i(tag, "CommandClient log stream connected")
        }

        override fun disconnected(message: String?) {
            Log.i(tag, "CommandClient log stream disconnected: ${message ?: "closed"}")
        }

        override fun initializeClashMode(modeList: StringIterator?, currentMode: String?) {}

        override fun setDefaultLogLevel(level: Int) {}

        override fun updateClashMode(newMode: String?) {}

        override fun writeConnectionEvents(events: ConnectionEvents?) {}

        override fun writeGroups(groups: OutboundGroupIterator?) {
            handleGroups(groups)
        }

        override fun writeLogs(messageList: LogIterator?) {
            if (messageList == null) return
            while (messageList.hasNext()) {
                val entry = messageList.next() ?: continue
                val msg = entry.message ?: continue
                forwardLogLine(entry.level, msg)
            }
        }

        override fun writeOutbounds(outbounds: OutboundGroupItemIterator?) {}

        override fun writeStatus(message: StatusMessage?) {}
    }

    /**
     * Reads every group sing-box pushed and republishes the active winner.
     *
     * A `null` iterator is treated as "no groups": the tag clears, which is
     * the honest state when the command client reconnects or the service is
     * shutting down.
     */
    internal fun handleGroups(groups: OutboundGroupIterator?) {
        val snapshots = ArrayList<GroupSnapshot>(4)
        if (groups != null) {
            while (groups.hasNext()) {
                val group = groups.next() ?: continue
                val items = ArrayList<GroupItemSnapshot>(4)
                val iterator = runCatching { group.items }.getOrNull()
                if (iterator != null) {
                    while (iterator.hasNext()) {
                        val item = iterator.next() ?: continue
                        items.add(
                            GroupItemSnapshot(
                                tag = item.tag ?: "",
                                delayMs = item.urlTestDelay,
                                testedAtSeconds = item.urlTestTime,
                            ),
                        )
                    }
                }
                snapshots.add(
                    GroupSnapshot(
                        tag = group.tag ?: "",
                        type = group.type ?: "",
                        selected = group.selected,
                        items = items,
                    ),
                )
            }
        }
        handleGroupSnapshots(snapshots)
    }

    /**
     * Pure half of [handleGroups]: picks the winner from already-read groups.
     *
     * Split out so the selection + dedupe path is JVM-testable without
     * constructing gomobile proxy objects, which need the native library.
     */
    internal fun handleGroupSnapshots(snapshots: List<GroupSnapshot>) {
        publishActiveTag(chooseActiveOutboundTag(snapshots))
        val group = chooseActiveOutboundGroup(snapshots)
        val results = group?.items
            ?.filter { it.tag.isNotBlank() }
            ?.map {
                mapOf<String, Any>(
                    "tag" to it.tag.trim(),
                    "delay" to it.delayMs,
                    "time" to it.testedAtSeconds,
                )
            }
            .orEmpty()
        publishUrlTestResults(results)
    }

    /** Deduped publish of per-candidate results. Never throws into libbox. */
    internal fun publishUrlTestResults(results: List<Map<String, Any>>) {
        val normalized = results.toList()
        synchronized(tagLock) {
            if (hasPublishedResults && lastPublishedResults == normalized) return
            lastPublishedResults = normalized
            hasPublishedResults = true
        }
        try {
            onUrlTestResults(normalized)
        } catch (t: Throwable) {
            Log.w(tag, "urltest results listener failed: ${t.message}")
        }
    }

    /** Deduped publish of the active tag. Never throws into the libbox thread. */
    internal fun publishActiveTag(outboundTag: String?) {
        val normalized = outboundTag?.trim()?.takeIf { it.isNotEmpty() }
        synchronized(tagLock) {
            if (hasPublishedTag && lastPublishedTag == normalized) return
            lastPublishedTag = normalized
            hasPublishedTag = true
        }
        try {
            onActiveOutboundTag(normalized)
        } catch (t: Throwable) {
            Log.w(tag, "active outbound tag listener failed: ${t.message}")
        }
    }

    private fun resetActiveTagTracking() {
        synchronized(tagLock) {
            lastPublishedTag = null
            hasPublishedTag = false
            lastPublishedResults = emptyList()
            hasPublishedResults = false
        }
    }

    private fun forwardLogLine(level: Int, rawMessage: String) {
        val cleaned = ANSI_ESCAPE_REGEX.replace(rawMessage, "").trim()
        if (cleaned.isEmpty()) return
        val formatted = formatLogLine(level, cleaned)
        Log.i(tag, "libbox: $formatted")
        runCatching { onLogReceived(formatted) }
        runCatching { globalLogConsumer?.invoke(formatted) }
    }

    private fun currentLentFd(): Int = lentFd
        ?: error("libbox asked for a TUN descriptor but none is currently lent")

    fun isRunning(): Boolean = running.get()

    /**
     * The `urltest` group tag the Brick VPN config assigns in
     * `PigeonVpnApiImpl.buildConfigJson` (`"tag": "proxy"`).
     */
    internal data class GroupItemSnapshot(
        val tag: String,
        val delayMs: Int,
        val testedAtSeconds: Long,
    )

    internal data class GroupSnapshot(
        val tag: String,
        val type: String,
        val selected: String?,
        val items: List<GroupItemSnapshot> = emptyList(),
    )

    companion object {
        @Volatile
        var globalLogConsumer: ((String) -> Unit)? = null

        /** Tag of the `urltest` group Brick VPN's config emits. */
        internal const val ACTIVE_GROUP_TAG = "proxy"

        /** Outbound type of that group. */
        internal const val ACTIVE_GROUP_TYPE = "urltest"

        /**
         * Picks the selected member of the active `urltest` group.
         *
         * Prefers the exact `proxy` tag, falls back to any `urltest` group, and
         * returns `null` when neither exists or the selection is empty — never
         * a guess, because a wrong country flag is worse than none.
         */
        internal fun chooseActiveOutboundGroup(
            groups: List<GroupSnapshot>,
        ): GroupSnapshot? {
            // The type filter comes first: a `selector` may carry the same
            // `proxy` tag, and reporting its manual pick as the `urltest`
            // winner would show a country the pool never chose.
            val autoGroups = groups.filter {
                it.type.trim().equals(ACTIVE_GROUP_TYPE, ignoreCase = true)
            }
            return autoGroups.firstOrNull { it.tag.trim() == ACTIVE_GROUP_TAG }
                ?: autoGroups.firstOrNull()
        }

        internal fun chooseActiveOutboundTag(groups: List<GroupSnapshot>): String? {
            val group = chooseActiveOutboundGroup(groups) ?: return null
            return group.selected?.trim()?.takeIf { it.isNotEmpty() }
        }

        private const val LEVEL_PANIC = 0
        private const val LEVEL_FATAL = 1
        private const val LEVEL_ERROR = 2
        private const val LEVEL_WARN = 3
        private const val LEVEL_INFO = 4
        private const val LEVEL_DEBUG = 5
        private const val LEVEL_TRACE = 6

        private val ANSI_ESCAPE_REGEX = Regex("\u001B\\[[0-9;]*[mK]")
        private val LEADING_LEVEL_REGEX =
            Regex("""^(?:[+-]\d{4}\s+\d{4}[-/]\d{2}[-/]\d{2}\s+\d{2}:\d{2}:\d{2}(?:\.\d+)?\s+)?(?:\[?(?:PANIC|FATAL|ERROR|WARN|WARNING|INFO|DEBUG|TRACE)\]?\b)""")

        internal fun formatLogLine(level: Int, cleanMessage: String): String {
            if (LEADING_LEVEL_REGEX.containsMatchIn(cleanMessage)) {
                return cleanMessage
            }
            val label = when (level) {
                LEVEL_PANIC -> "FATAL"
                LEVEL_FATAL -> "FATAL"
                LEVEL_ERROR -> "ERROR"
                LEVEL_WARN -> "WARN"
                LEVEL_INFO -> "INFO"
                LEVEL_DEBUG -> "DEBUG"
                LEVEL_TRACE -> "TRACE"
                else -> "INFO"
            }
            return "$label $cleanMessage"
        }

        /**
         * Gate A lifecycle-test config updated for sing-box **v1.14.4**:
         * uses a `direct` outbound with a catch-all `reject` route action
         * (zero remote servers, zero DNS, zero external downloads).
         */
        const val GATE_A_CONFIG_JSON: String = """
        {
          "log": { "level": "info", "timestamp": false },
          "inbounds": [
            {
              "type": "tun",
              "tag": "tun-in",
              "address": [ "10.111.222.1/24" ],
              "mtu": 9000
            }
          ],
          "outbounds": [
            { "type": "direct", "tag": "direct-out" }
          ],
          "route": {
            "auto_detect_interface": true,
            "rules": [
              { "action": "reject" }
            ]
          }
        }
        """
    }
}
