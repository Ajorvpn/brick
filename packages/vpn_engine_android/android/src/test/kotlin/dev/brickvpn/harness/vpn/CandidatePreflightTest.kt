package dev.brickvpn.harness.vpn

import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class CandidatePreflightTest {

    private fun poolConfig(memberTags: List<String> = listOf("proxy-0", "proxy-1", "proxy-2")): String {
        val members = memberTags.joinToString("\",\"")
        return """
            {
              "outbounds": [
                {"type":"vless","tag":"proxy-0","server":"198.51.100.1","server_port":443},
                {"type":"vless","tag":"proxy-1","server":"198.51.100.2","server_port":8443},
                {"type":"urltest","tag":"proxy","outbounds":["$members"],"url":"https://www.youtube.com/favicon.ico"},
                {"type":"direct","tag":"direct-out"}
              ],
              "endpoints": [
                {"type":"wireguard","tag":"proxy-2","address":["10.0.0.2/32"],"peers":[{"address":"198.51.100.3","port":51820,"public_key":"y","allowed_ips":["0.0.0.0/0"]}]}
              ]
            }
        """.trimIndent()
    }

    @Test
    fun `extractUrlTestEndpoints reads regular outbounds and wireguard endpoints`() {
        val endpoints = CandidatePreflight.extractUrlTestEndpoints(poolConfig())

        assertEquals(
            listOf(
                CandidatePreflight.Endpoint("proxy-0", "198.51.100.1", 443),
                CandidatePreflight.Endpoint("proxy-1", "198.51.100.2", 8443),
                CandidatePreflight.Endpoint("proxy-2", "198.51.100.3", 51820),
            ),
            endpoints,
        )
    }

    @Test
    fun `extractUrlTestEndpoints returns empty for configs without a urltest group`() {
        val single = """
            {"outbounds":[{"type":"vless","tag":"proxy","server":"198.51.100.1","server_port":443}]}
        """.trimIndent()
        assertTrue(CandidatePreflight.extractUrlTestEndpoints(single).isEmpty())
        assertTrue(CandidatePreflight.extractUrlTestEndpoints("not-json").isEmpty())
    }

    @Test
    fun `preferCandidateInConfig moves only the urltest membership order`() {
        val original = poolConfig()
        val updated = CandidatePreflight.preferCandidateInConfig(original, "proxy-2")
        val root = JSONObject(updated)
        val outbounds = root.getJSONArray("outbounds")

        // Outbound definitions and tag indexes stay untouched.
        assertEquals("proxy-0", outbounds.getJSONObject(0).getString("tag"))
        assertEquals("proxy-1", outbounds.getJSONObject(1).getString("tag"))
        val urlTest = outbounds.getJSONObject(2)
        val members = urlTest.getJSONArray("outbounds")
        assertEquals(3, members.length())
        assertEquals("proxy-2", members.getString(0))
        assertEquals("proxy-0", members.getString(1))
        assertEquals("proxy-1", members.getString(2))
        assertEquals("https://www.youtube.com/favicon.ico", urlTest.getString("url"))
    }

    @Test
    fun `preferCandidateInConfig returns the same JSON for unknown or already-first tags`() {
        val original = poolConfig()
        assertSame(original, CandidatePreflight.preferCandidateInConfig(original, "missing"))
        assertSame(original, CandidatePreflight.preferCandidateInConfig(original, "proxy-0"))
    }

    @Test
    fun `firstReachableTag selects the lowest-latency reachable candidate`() {
        val results = listOf(
            CandidatePreflight.ProbeResult("proxy-0", reachable = false, latencyMs = Long.MAX_VALUE),
            CandidatePreflight.ProbeResult("proxy-1", reachable = true, latencyMs = 120),
            CandidatePreflight.ProbeResult("proxy-2", reachable = true, latencyMs = 40),
        )
        assertEquals("proxy-2", CandidatePreflight.firstReachableTag(results))
        assertNull(
            CandidatePreflight.firstReachableTag(
                listOf(CandidatePreflight.ProbeResult("proxy-0", false, Long.MAX_VALUE)),
            ),
        )
    }

    @Test
    fun `preflightConfig promotes the first reachable candidate without dropping others`() = runTest {
        val original = poolConfig()
        val updated = CandidatePreflight.preflightConfig(original) { endpoint, _ ->
            when (endpoint.tag) {
                "proxy-0" -> null
                "proxy-1" -> 120L
                "proxy-2" -> 35L
                else -> null
            }
        }
        val members = JSONObject(updated)
            .getJSONArray("outbounds")
            .getJSONObject(2)
            .getJSONArray("outbounds")
        assertEquals(listOf("proxy-2", "proxy-0", "proxy-1"), (0 until members.length()).map { members.getString(it) })
    }

    @Test
    fun `preflightConfig leaves the config unchanged when no candidate is reachable`() = runTest {
        val original = poolConfig()
        val updated = CandidatePreflight.preflightConfig(original) { _, _ -> null }
        assertEquals(original, updated)
    }
}
