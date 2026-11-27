package it.zgimpianti.amministratori

import org.junit.Assert.*
import org.junit.Test

class AppIntroLaunchStateTest {
    @Test fun introRunsOncePerProcessNotOnActivityRecreation() {
        val state = AppIntroLaunchState()
        assertTrue(state.claim(false))
        assertFalse(state.claim(false))
        assertFalse(state.claim(true))
    }

    @Test fun restoredActivityDoesNotReplayIntroEvenInNewProcess() {
        val state = AppIntroLaunchState()
        assertFalse(state.claim(true))
        assertFalse(state.claim(false))
        assertTrue(AppIntroLaunchState().claim(false))
    }
}
