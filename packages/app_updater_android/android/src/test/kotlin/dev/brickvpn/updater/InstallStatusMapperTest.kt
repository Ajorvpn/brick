// SPDX-License-Identifier: GPL-3.0-or-later

package dev.brickvpn.updater

import android.content.pm.PackageInstaller
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class InstallStatusMapperTest {
    @Test
    fun `success maps to success`() {
        val result = InstallStatusMapper.map(PackageInstaller.STATUS_SUCCESS)
        assertEquals(InstallOutcome.SUCCESS, result.outcome)
        assertEquals(0L, result.statusCode)
        assertNull(result.reasonCode)
    }

    @Test
    fun `pending user action maps to pendingUserAction`() {
        val result = InstallStatusMapper.map(PackageInstaller.STATUS_PENDING_USER_ACTION)
        assertEquals(InstallOutcome.PENDING_USER_ACTION, result.outcome)
        assertEquals(-1L, result.statusCode)
        assertNull(result.reasonCode)
    }

    @Test
    fun `blocked maps to blocked`() {
        val result = InstallStatusMapper.map(PackageInstaller.STATUS_FAILURE_BLOCKED)
        assertEquals(InstallOutcome.BLOCKED, result.outcome)
        assertEquals(2L, result.statusCode)
        assertNull(result.reasonCode)
    }

    @Test
    fun `aborted without reason maps to cancelled`() {
        val result = InstallStatusMapper.map(PackageInstaller.STATUS_FAILURE_ABORTED)
        assertEquals(InstallOutcome.CANCELLED, result.outcome)
        assertEquals(3L, result.statusCode)
        assertNull(result.reasonCode)
    }

    @Test
    fun `aborted with developer verification reason maps to developerVerificationFailed`() {
        val result = InstallStatusMapper.map(PackageInstaller.STATUS_FAILURE_ABORTED, 7)
        assertEquals(InstallOutcome.DEVELOPER_VERIFICATION_FAILED, result.outcome)
        assertEquals(3L, result.statusCode)
        assertEquals("7", result.reasonCode)
    }

    @Test
    fun `aborted with zero reason still maps to developerVerificationFailed`() {
        val result = InstallStatusMapper.map(PackageInstaller.STATUS_FAILURE_ABORTED, 0)
        assertEquals(InstallOutcome.DEVELOPER_VERIFICATION_FAILED, result.outcome)
        assertEquals("0", result.reasonCode)
    }

    @Test
    fun `other failure codes map to failed with raw status`() {
        val failures = listOf(
            PackageInstaller.STATUS_FAILURE,
            PackageInstaller.STATUS_FAILURE_INVALID,
            PackageInstaller.STATUS_FAILURE_CONFLICT,
            PackageInstaller.STATUS_FAILURE_STORAGE,
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE,
            PackageInstaller.STATUS_FAILURE_TIMEOUT,
            99,
        )
        for (status in failures) {
            val result = InstallStatusMapper.map(status)
            assertEquals("status $status", InstallOutcome.FAILED, result.outcome)
            assertEquals("status $status", status.toLong(), result.statusCode)
            assertNull(result.reasonCode)
        }
    }

    @Test
    fun `registry allows only one active install and clears by session id`() {
        InstallSessionRegistry.reset()
        try {
            val first = InstallSessionRegistry.register(11)
            assertNotNull(first)
            assertNull(InstallSessionRegistry.register(12))
            InstallSessionRegistry.clear(12)
            assertNotNull(InstallSessionRegistry.active())
            InstallSessionRegistry.clear(11)
            assertNull(InstallSessionRegistry.active())
            val second = InstallSessionRegistry.register(13)
            assertNotNull(second)
            assertFalse(second!!.first.isCompleted)
            assertFalse(second.final.isCompleted)
            second.first.complete(InstallResult(InstallOutcome.PENDING_USER_ACTION, -1))
            assertTrue(second.first.isCompleted)
            assertFalse(second.final.isCompleted)
        } finally {
            InstallSessionRegistry.reset()
        }
    }
}
