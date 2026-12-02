package dev.brickvpn.harness.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * JVM tests for the `Libbox.CommandGroup` winner parsing and its deduped
 * publisher.
 *
 * These deliberately exercise the pure `chooseActiveOutboundTag` / 
 * `publishActiveTag` seams rather than a live [io.nekohasekai.libbox.libbox.OutboundGroupIterator]:
 * constructing libbox Go objects needs the native library, which a host JVM
 * does not have. The mapping from the iterator to [LibboxTunnelEngine.GroupSnapshot]
 * is a straight field copy and is covered on-device.
 */
class LibboxActiveOutboundTagTest {

    private fun snapshot(
        tag: String,
        type: String,
        selected: String?,
    ) = LibboxTunnelEngine.GroupSnapshot(tag = tag, type = type, selected = selected)

    @Test
    fun `chooses the selected member of the proxy urltest group`() {
        val groups = listOf(
            snapshot("direct", "direct", null),
            snapshot("proxy", "urltest", "proxy-3"),
        )

        assertEquals("proxy-3", LibboxTunnelEngine.chooseActiveOutboundTag(groups))
    }

    @Test
    fun `ignores unrelated groups even when they are selected`() {
        val groups = listOf(
            snapshot("some-other-urltest", "urltest", "proxy-9"),
            snapshot("proxy", "urltest", "proxy-1"),
            snapshot("manual", "selector", "proxy-7"),
        )

        assertEquals("proxy-1", LibboxTunnelEngine.chooseActiveOutboundTag(groups))
    }

    @Test
    fun `falls back to any urltest group when the proxy tag is absent`() {
        val groups = listOf(
            snapshot("default", "urltest", "proxy-2"),
        )

        assertEquals("proxy-2", LibboxTunnelEngine.chooseActiveOutboundTag(groups))
    }

    @Test
    fun `returns null for empty groups, blank selection and non urltest groups`() {
        assertNull(LibboxTunnelEngine.chooseActiveOutboundTag(emptyList()))
        assertNull(
            LibboxTunnelEngine.chooseActiveOutboundTag(
                listOf(snapshot("proxy", "urltest", "   ")),
            ),
        )
        assertNull(
            LibboxTunnelEngine.chooseActiveOutboundTag(
                listOf(snapshot("proxy", "selector", "proxy-1")),
            ),
        )
    }

    @Test
    fun `publishActiveTag dedupes identical updates and clears on null`() {
        val published = mutableListOf<String?>()
        val engine = LibboxTunnelEngine(onActiveOutboundTag = { published.add(it) })

        engine.publishActiveTag("proxy-1")
        engine.publishActiveTag("proxy-1")
        engine.publishActiveTag(" proxy-1 ")
        engine.publishActiveTag("proxy-0")
        engine.publishActiveTag("proxy-0")
        engine.publishActiveTag(null)
        engine.publishActiveTag(null)

        assertEquals(listOf("proxy-1", "proxy-0", null), published)
    }

    @Test
    fun `handleGroupSnapshots publishes the winner and a null iterator clears it`() {
        val published = mutableListOf<String?>()
        val engine = LibboxTunnelEngine(onActiveOutboundTag = { published.add(it) })

        engine.handleGroupSnapshots(
            listOf(
                snapshot("direct", "direct", null),
                snapshot("proxy", "urltest", "proxy-2"),
            ),
        )
        // A null iterator is what libbox pushes when the command client
        // reconnects or the service shuts down: the tag must clear.
        engine.handleGroups(null)

        assertEquals(listOf("proxy-2", null), published)
    }
}
