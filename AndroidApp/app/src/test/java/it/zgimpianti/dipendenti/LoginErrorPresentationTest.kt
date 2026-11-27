package it.zgimpianti.dipendenti

import org.junit.Assert.assertEquals
import org.junit.Test

class LoginErrorPresentationTest {
    @Test fun supabaseInvalidCredentialsArePresentedWithoutTechnicalCode() {
        assertEquals("Credenziali errate", Exception("Invalid login credentials").loginErrorMessage())
        assertEquals("Credenziali errate", Exception("Auth failure", Exception("invalid_grant")).loginErrorMessage())
    }

    @Test fun unrelatedLoginFailuresKeepTheirReadableMessage() {
        assertEquals("Connessione non disponibile", Exception("Connessione non disponibile").loginErrorMessage())
    }
}
