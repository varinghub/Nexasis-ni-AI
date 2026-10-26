package com.varinghub.nexasisni

import android.app.NotificationManager
import android.content.Intent
import android.os.Looper
import org.junit.Assert.*
import org.junit.Test
import org.junit.Before
import org.robolectric.RuntimeEnvironment
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.Duration

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class GenerationServiceTest {
    @Before fun grantNotifications() {
        shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS)
    }
    private class Backend : GenerationBackend {
        override var activeRequest: String? = "request-new"
        var startedId: String? = null
        var cancelled: String? = null
        override fun started(id: String) { startedId = id }
        override fun failedStart(id: String, reason: String) { throw AssertionError(reason) }
        override fun cancel(id: String) {
            if (id == activeRequest) { cancelled = id; activeRequest = null }
        }
    }
    @Test fun foregroundWorkHoldsCpuPastThreeMinutesAndReleasesOnCompletion() {
        val controller = Robolectric.buildService(GenerationService::class.java).create()
        val service = controller.get()
        val backend = Backend(); service.backend = backend
        service.onStartCommand(Intent().putExtra("requestId", "request-new"), 0, 1)
        assertEquals("request-new", backend.startedId)
        assertTrue(service.isCpuAwake)
        val manager = service.getSystemService(NotificationManager::class.java)
        val notification = manager.activeNotifications.single().notification
        assertEquals("Cancel", notification.actions.single().title)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMinutes(9))
        assertTrue("Long generation must renew its bounded CPU lease", service.isCpuAwake)
        service.finish("request-old")
        assertTrue("Late cleanup must not stop a newer job", service.isCpuAwake)
        backend.activeRequest = null
        service.finish("request-new")
        assertFalse(service.isCpuAwake)
        controller.destroy()
        assertNull(backend.cancelled)
    }
    @Test fun staleNotificationCancelDoesNotCancelNewJob() {
        val controller = Robolectric.buildService(GenerationService::class.java).create()
        val service = controller.get(); val backend = Backend(); service.backend = backend
        service.onStartCommand(Intent().putExtra("requestId", "request-new"), 0, 1)
        service.onStartCommand(Intent().setAction(GenerationService.CANCEL).putExtra("requestId", "request-old"), 0, 2)
        assertEquals("request-new", backend.activeRequest)
        assertTrue(service.isCpuAwake)
        service.onStartCommand(Intent().setAction(GenerationService.CANCEL).putExtra("requestId", "request-new"), 0, 3)
        assertEquals("request-new", backend.cancelled)
        controller.destroy()
        assertFalse(service.isCpuAwake)
    }
    @Test fun unexpectedServiceDestructionCancelsOnlyItsOwnRequestAndReleasesCpu() {
        val controller = Robolectric.buildService(GenerationService::class.java).create()
        val service = controller.get(); val backend = Backend(); service.backend = backend
        service.onStartCommand(Intent().putExtra("requestId", "request-new"), 0, 1)
        controller.destroy()
        assertFalse(service.isCpuAwake)
        assertEquals("request-new", backend.cancelled)
        assertNull(GenerationService.current)
    }
}
