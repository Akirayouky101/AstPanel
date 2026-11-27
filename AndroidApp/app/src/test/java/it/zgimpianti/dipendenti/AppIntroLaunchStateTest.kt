package it.zgimpianti.dipendenti

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppIntroLaunchStateTest {
    @Test fun introRunsOncePerProcessNotOnActivityRecreation() {
        val state = AppIntroLaunchState()
        assertTrue(state.claim(false))
        assertFalse(state.claim(false))
        assertFalse(state.claim(true))
    }

    @Test fun restoringAnActivityDoesNotReplayIntroEvenInANewProcess() {
        val state = AppIntroLaunchState()
        assertFalse(state.claim(true))
        assertFalse(state.claim(false))
        assertTrue(AppIntroLaunchState().claim(false))
    }
}
