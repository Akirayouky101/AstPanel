package it.zgimpianti.amministratori

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.io.IOException

@OptIn(ExperimentalCoroutinesApi::class)
class AdminUpdatesTest {
    private val release = AdminRelease(3, "0.1.2", "releases/it.zgimpianti.amministratori/3/release.apk", "a".repeat(64))

    @Test
    fun `only administrator paths and valid hashes accepted`() {
        release.validate()
        for (invalid in listOf(release.copy(path = "releases/it.zgimpianti.dipendenti/3/app.apk"),
            release.copy(path = "releases/it.zgimpianti.amministratori/../app.apk"),
            release.copy(sha256 = "abc"), release.copy(code = 0))) {
            assertThrows(IllegalArgumentException::class.java) { invalid.validate() }
        }
    }

    @Test
    fun `one successful check per launch no repeat during use`() = testModel {
        val repo = FakeUpdates()
        val model = AdminUpdateViewModel(repo)
        assertEquals(UpdateStage.READY, model.state.value.stage)
        model.check()
        model.check()
        assertEquals(1, repo.checks)
        AdminUpdateViewModel(repo)
        assertEquals("New launch checks again", 2, repo.checks)
    }

    @Test
    fun `new release downloads and cannot bypass required installation`() = testModel {
        val repo = FakeUpdates(release)
        val model = AdminUpdateViewModel(repo)
        assertEquals(UpdateStage.INSTALL, model.state.value.stage)
        assertEquals(100, model.state.value.progress)
        assertNotNull(model.state.value.apk)
        model.installerFailed("Installazione annullata")
        assertEquals(UpdateStage.INSTALL, model.state.value.stage)
        assertEquals(1, repo.checks)
        assertNotNull(model.state.value.error)
    }

    @Test
    fun `network or integrity errors block access and retry is explicit`() = testModel {
        val repo = FakeUpdates(release).apply { failure = IOException("offline") }
        val model = AdminUpdateViewModel(repo)
        assertEquals(UpdateStage.ERROR, model.state.value.stage)
        assertNull(model.state.value.apk)
        repo.failure = null
        repo.downloadFailure = IOException("Integrita non valida")
        model.check()
        assertEquals(UpdateStage.ERROR, model.state.value.stage)
        assertNull(model.state.value.apk)
        repo.downloadFailure = null
        model.check()
        assertEquals(UpdateStage.INSTALL, model.state.value.stage)
        assertEquals(3, repo.checks)
    }

    private fun testModel(block: suspend () -> Unit): Unit = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try { block() } finally { Dispatchers.resetMain() }
    }
}

private class FakeUpdates(private val release: AdminRelease? = null) : AdminUpdates {
    var checks = 0
    var failure: Exception? = null
    var downloadFailure: Exception? = null
    override suspend fun latest(): AdminRelease? {
        checks++
        failure?.let { throw it }
        return release
    }
    override suspend fun download(release: AdminRelease, progress: (Int) -> Unit): File {
        downloadFailure?.let { throw it }
        progress(50)
        return File("test-only.apk")
    }
}
