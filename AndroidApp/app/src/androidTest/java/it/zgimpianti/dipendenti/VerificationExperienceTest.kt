package it.zgimpianti.dipendenti

import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Surface
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.test.platform.app.InstrumentationRegistry
import it.zgimpianti.dipendenti.data.*
import org.apache.poi.hssf.usermodel.HSSFWorkbook
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import android.graphics.Bitmap

class VerificationExperienceTest {
    @get:Rule val compose = createComposeRule()
    private val employee = EmployeeProfile("synthetic", "Marco", "Rossi", "nobody@example.invalid", "", "", 60, "dipendente", false)
    private val sheet = VerificationSheet("00000000-0000-4000-8000-000000000030", "Scuola", "Q1", "2026-01-01", null, listOf(
        VerificationRow().with("ubicazione", "LUCI & PRESE").with("marca", "BTicino").with("npoli", "2").with("codice", "A<1").with("esito", "NON OK"),
        VerificationRow().with("tipo", "divisore").with("testo", "PIANO 2")
    ))

    @Test fun unselectedEmployeeCannotSeeVerifications() {
        compose.setContent { EmployeeTheme { Surface { Column(Modifier.verticalScroll(rememberScrollState())) {
            MoreScreen(employee, false, {}, {})
        } } } }
        compose.onNodeWithText("Verifiche").assertDoesNotExist()
        compose.onNodeWithText("Calendario").performScrollTo().assertExists()
    }

    @Test fun selectedEmployeeCanOpenVerifications() {
        var route = ""
        compose.setContent { EmployeeTheme { Surface { Column(Modifier.verticalScroll(rememberScrollState())) {
            MoreScreen(employee, true, { route = it }, {})
        } } } }
        compose.onNodeWithText("Verifiche").performScrollTo().performClick()
        compose.runOnIdle { assertEquals("VERIFICATIONS", route) }
    }

    @Test fun nativeArchiveOpensEditsAndSavesWithoutRemoteCalls() {
        var saved: VerificationSheet? = null
        compose.setContent {
            EmployeeTheme { Surface { Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp)) {
                VerificationScreen("synthetic-archive", {}, {}, archiveLoader = { VerificationArchive(listOf(sheet), emptyList()) },
                    accessLoader = { true }, sheetSaver = { saved = it; it.copy(updatedAt = "version-1") })
            } } }
        }
        compose.onNodeWithText("Scuola\nQ1").performScrollTo().assertExists()
        screenshot("verification-archive")
        compose.onNodeWithText("Scuola\nQ1").performClick()
        compose.onNodeWithText("Si, modifica").performClick()
        compose.onNodeWithText("Luogo").performScrollTo().performTextReplacement("Scuola aggiornata")
        compose.onNodeWithText("Salva scheda").performScrollTo().performClick()
        compose.onNodeWithText("Scheda salvata.").assertExists()
        compose.runOnIdle { assertEquals("Scuola aggiornata", saved?.place); assertEquals(sheet.rows, saved?.rows) }
        screenshot("verification-editor")
    }

    @Test fun archiveUsesPlainNamesAndNavigatesFoldersAndSearchResults() {
        val root = VerificationGroup("root", "Caluso 2026", null, "")
        val sede = VerificationGroup("sede", "COMUNE", root.id, "")
        val dated = VerificationGroup("date", "01/06/2026", sede.id, "")
        var opened: VerificationSheet? = null
        val archive = VerificationArchive(listOf(sheet.copy(groupId = dated.id)), listOf(root, sede, dated))
        compose.setContent {
            var group by remember { mutableStateOf<String?>(null) }
            var search by remember { mutableStateOf("") }
            EmployeeTheme { Surface { Column(Modifier.verticalScroll(rememberScrollState()).padding(20.dp)) {
                VerificationArchiveBrowser(archive, group, search, true,
                    onGroup = { group = it; search = "" }, onSearch = { search = it }, onSheet = { opened = it })
            } } }
        }
        compose.onNodeWithText("Gruppo: Caluso 2026").assertDoesNotExist()
        compose.onNodeWithText("Nessuna scheda in questa cartella.").assertDoesNotExist()
        compose.onNodeWithText("Caluso 2026").performClick()
        compose.onNodeWithText("Si, modifica").performClick()
        compose.onNodeWithText("COMUNE").performClick()
        compose.onNodeWithText("Si, modifica").performClick()
        compose.onNodeWithText("01/06/2026").performClick()
        compose.onNodeWithText("Si, modifica").performClick()
        compose.onNodeWithText("Scuola\nQ1").performScrollTo().performClick()
        compose.runOnIdle { assertEquals(sheet.id, opened?.id) }
        compose.onNodeWithContentDescription("Livello precedente").performScrollTo().performClick()
        compose.onNodeWithText("01/06/2026").assertExists()
        compose.onNodeWithText("Archivio").performClick()
        compose.onNodeWithText("Cerca").performTextReplacement("COMUNE")
        compose.onAllNodesWithText("COMUNE").assertCountEquals(2)
        compose.onNodeWithText("Risultati nell'intero archivio").assertExists()
        compose.onNodeWithContentDescription("Cancella ricerca").performClick()
        compose.onNodeWithText("Caluso 2026").assertExists()
        compose.onNodeWithText("COMUNE").assertDoesNotExist()
        compose.onNodeWithText("Cerca").performTextReplacement("inesistente")
        compose.onNodeWithText("Nessun risultato. Prova con un altro nome.").assertExists()
    }

    @Test fun archiveLongNamesRemainReadableWithLargeText() {
        val names = listOf("ARE", "CENTRO APERTO", "COMUNE", "EX ASILO NIDO", "EX CHIOSTRO",
            "PALAZZO UBERTINI SEDE P.M.", "RODALLO", "SCUOLA DELL'INFANZIA D.B. TRONZANO")
        var opened: String? = null
        compose.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density, 1.5f)) {
                EmployeeTheme { Surface { Column(Modifier.width(360.dp).verticalScroll(rememberScrollState()).padding(20.dp)) {
                    VerificationArchiveBrowser(VerificationArchive(emptyList(), names.mapIndexed { index, name ->
                        VerificationGroup("$index", name, null, "")
                    }), null, "", true, onGroup = { opened = it }, onSearch = {}, onSheet = {})
                } } }
            }
        }
        compose.onNodeWithText("Gruppo: ARE").assertDoesNotExist()
        compose.onNodeWithText(names.last()).performScrollTo().performClick()
        compose.runOnIdle { assertEquals("7", opened) }
        compose.onNodeWithText(names.first()).performScrollTo()
        screenshot("verification-folders-large-text")
    }

    @Test fun lastSavedResultCompletesFolderAndReopeningRequiresConsent() {
        val groups = listOf(VerificationGroup("round", "02/11/2026", null, ""), VerificationGroup("are", "ARE", "round", ""))
        var stored = sheet.copy(groupId = "are", rows = listOf(VerificationRow().with("ubicazione", "LUCI")))
        var failSave = true
        compose.setContent { EmployeeTheme { Surface { Column(Modifier.verticalScroll(rememberScrollState()).padding(20.dp)) {
            VerificationScreen("synthetic-completion", {}, {},
                archiveLoader = { VerificationArchive(listOf(stored), groups, "round") }, accessLoader = { true },
                sheetSaver = { if (failSave) error("Errore salvataggio sintetico"); stored = it; it })
        } } } }
        compose.onNodeWithText("ARE").performScrollTo().performClick()
        compose.onNodeWithText("Scuola\nQ1").performScrollTo().performClick()
        compose.onNodeWithText("1. LUCI").performScrollTo().performClick()
        compose.onNodeWithText("NON OK").performScrollTo().performClick()
        compose.onNodeWithText("Applica riga").performClick()
        compose.onNodeWithText("Verifiche completate").assertDoesNotExist()
        compose.onNodeWithText("Salva scheda").performScrollTo().performClick()
        compose.onNodeWithText("Errore salvataggio sintetico").performScrollTo().assertExists()
        compose.onNodeWithText("Verifiche completate").assertDoesNotExist()
        compose.runOnIdle { failSave = false }
        compose.onNodeWithText("Salva scheda").performScrollTo().performClick()
        compose.onNodeWithText("Hai completato ARE.", substring = true).assertExists()
        compose.onNodeWithText("Continua").performClick()
        compose.onNodeWithText("Tornata").performScrollTo().performClick()
        compose.onNodeWithContentDescription("Cartella completata").assertExists()
        screenshot("verification-completed-folder")
        compose.onNodeWithText("ARE").performClick()
        compose.onNodeWithText("Questa cartella ARE e' gia stata completata. Vuoi modificare?").assertExists()
        compose.onNodeWithText("No").performClick()
        compose.onNodeWithText("Scuola\nQ1").assertDoesNotExist()
        compose.onNodeWithText("ARE").performClick()
        compose.onNodeWithText("Si, modifica").performClick()
        compose.onNodeWithText("Scuola\nQ1").performScrollTo().assertExists()
    }

    @Test fun noActiveRoundDoesNotShowHistory() {
        compose.setContent { EmployeeTheme { Surface { Column {
            VerificationScreen("synthetic-no-round", {}, {},
                archiveLoader = { VerificationArchive(emptyList(), emptyList()) }, accessLoader = { true })
        } } } }
        compose.onNodeWithText("Nessuna tornata attiva. Chiedi all'ufficio di attivarla dal web.").assertExists()
        compose.onNodeWithText("Scuola\nQ1").assertDoesNotExist()
    }

    @Test fun multipleVisibleFoldersNavigateIndependentlyWithoutExposingTheirParents() {
        val groups = listOf(VerificationGroup("are", "ARE", null, ""), VerificationGroup("comune", "COMUNE", null, ""))
        val pending = sheet.copy(rows = listOf(VerificationRow()))
        compose.setContent { EmployeeTheme { Surface { Column(Modifier.verticalScroll(rememberScrollState()).padding(20.dp)) {
            VerificationScreen("synthetic-multiple-visible", {}, {},
                archiveLoader = { VerificationArchive(listOf(pending.copy(id = "a", groupId = "are"),
                    pending.copy(id = "b", groupId = "comune")), groups) }, accessLoader = { true })
        } } } }
        compose.onNodeWithText("ARE").performScrollTo().performClick()
        compose.onNodeWithText("Scuola\nQ1").performScrollTo().assertExists()
        compose.onNodeWithText("Archivio").performScrollTo().performClick()
        compose.onNodeWithText("COMUNE").performScrollTo().performClick()
        compose.onNodeWithText("Scuola\nQ1").performScrollTo().assertExists()
        compose.onNodeWithContentDescription("Livello precedente").performScrollTo().performClick()
        compose.onNodeWithText("ARE").assertExists()
        compose.onNodeWithText("COMUNE").assertExists()
        compose.onNodeWithText("18/10/2026").assertDoesNotExist()
    }

    @Test fun revocationOnResumeClearsAnOpenSheet() {
        var allowed = true
        val owner = object : LifecycleOwner {
            val registry = LifecycleRegistry(this)
            override val lifecycle: Lifecycle get() = registry
        }
        compose.runOnIdle { owner.registry.currentState = Lifecycle.State.RESUMED }
        compose.setContent {
            CompositionLocalProvider(LocalLifecycleOwner provides owner) {
                EmployeeTheme { Surface { Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp)) {
                    VerificationScreen("synthetic-revocation", {}, {}, archiveLoader = { VerificationArchive(listOf(sheet), emptyList()) },
                        accessLoader = { allowed })
                } } }
            }
        }
        compose.onNodeWithText("Scuola\nQ1").performScrollTo().performClick()
        compose.onNodeWithText("Si, modifica").performClick()
        compose.onNodeWithText("Luogo").assertExists()
        compose.runOnIdle {
            allowed = false
            owner.registry.currentState = Lifecycle.State.STARTED
            owner.registry.currentState = Lifecycle.State.RESUMED
        }
        compose.onNodeWithText("Accesso Verifiche revocato. Contatta l'ufficio.").assertExists()
        compose.onNodeWithText("Luogo").assertDoesNotExist()
    }

    private fun screenshot(name: String) {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        File(context.filesDir, "$name.png").outputStream().use { output ->
            compose.onRoot().captureToImage().asAndroidBitmap().compress(Bitmap.CompressFormat.PNG, 100, output)
        }
    }

    @Test fun rowEditorValidatesPolesAndAppliesNonOk() {
        var result: VerificationRow? = null
        compose.setContent { EmployeeTheme { VerificationRowDialog(VerificationRow(), {}, { result = it }) } }
        compose.onNodeWithText("Numero poli (1-6)").performScrollTo().performTextReplacement("7")
        compose.onNodeWithText("Applica riga").performClick()
        compose.onNodeWithText("Numero poli: inserisci un valore da 1 a 6.").performScrollTo().assertExists()
        compose.onNodeWithText("Numero poli (1-6)").performScrollTo().performTextReplacement("4")
        compose.onNodeWithText("NON OK").performScrollTo().performClick()
        compose.onNodeWithText("Applica riga").performClick()
        compose.runOnIdle { assertEquals("4", result?.text("npoli")); assertEquals("NON OK", result?.text("esito")) }
    }

    @Test fun brandDropdownAllowsCustomTextOnlyAfterChoosingOther() {
        var result: VerificationRow? = null
        compose.setContent { EmployeeTheme { VerificationRowDialog(VerificationRow().with("marca", "ABB"), {}, { result = it }) } }
        compose.onNodeWithText("Specifica marca").assertDoesNotExist()
        compose.onNodeWithText("Marca").performScrollTo().performClick()
        compose.onNodeWithText("Altro").performScrollTo().performClick()
        compose.onNodeWithText("Applica riga").performClick()
        compose.onNodeWithText("Specifica la marca oppure scegli una voce dall'elenco.").performScrollTo().assertExists()
        compose.onNodeWithText("Specifica marca").performScrollTo().performTextReplacement("Marca locale")
        compose.onNodeWithText("Applica riga").performClick()
        compose.runOnIdle { assertEquals("Marca locale", result?.text("marca")) }
        compose.onNodeWithText("Marca").performScrollTo().performClick()
        compose.onNodeWithText("BTicino").performScrollTo().performClick()
        compose.onNodeWithText("Specifica marca").assertDoesNotExist()
        compose.onNodeWithText("Applica riga").performClick()
        compose.runOnIdle { assertEquals("BTicino", result?.text("marca")) }
    }

    @Test fun existingCustomBrandIsPreservedWithoutEditing() {
        var result: VerificationRow? = null
        val row = VerificationRow().with("marca", "Marca storica").with("campo_futuro", "invariato")
        compose.setContent { EmployeeTheme { VerificationRowDialog(row, {}, { result = it }) } }
        compose.onNodeWithText("Altro").assertExists()
        compose.onNodeWithText("Marca storica").performScrollTo().assertExists()
        compose.onNodeWithText("Applica riga").performClick()
        compose.runOnIdle { assertEquals(row, result) }
    }

    @Test fun employeeSeesOnlyEditingAndSavingNotOfficeCommands() {
        compose.setContent {
            EmployeeTheme { Surface { Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp)) {
                VerificationScreen("synthetic-simple", {}, {}, archiveLoader = { VerificationArchive(listOf(sheet), emptyList()) },
                    accessLoader = { true })
            } } }
        }
        compose.onNodeWithText("Scuola\nQ1").performScrollTo().assertExists()
        listOf("+ Scheda", "+ Gruppo", "Duplica", "Sposta", "Unisci", "Elimina scheda", "Esporta Excel", "Importa Excel", "PDF", "Email").forEach {
            compose.onNodeWithText(it).assertDoesNotExist()
        }
        compose.onNodeWithText("Scuola\nQ1").performClick()
        compose.onNodeWithText("Si, modifica").performClick()
        listOf("+ Verifica", "+ Sezione", "Esporta Excel", "Importa Excel", "Condividi PDF", "Email").forEach {
            compose.onNodeWithText(it).assertDoesNotExist()
        }
        compose.onNodeWithText("1. LUCI & PRESE").performScrollTo().performClick()
        listOf("Sposta su", "Sposta giu", "Duplica riga", "Elimina riga", "Inserisci sezione dopo").forEach {
            compose.onNodeWithText(it).assertDoesNotExist()
        }
    }

    @Test fun blankResultRemainsBlankUntilEmployeeChooses() {
        var result: VerificationRow? = null
        val blank = sheet.rows.first().with("esito", "")
        compose.setContent { EmployeeTheme { VerificationRowDialog(blank, {}, { result = it }) } }
        compose.onNodeWithText("Da verificare: scegli OK oppure NON OK.").performScrollTo().assertExists()
        compose.onNodeWithText("Applica riga").performClick()
        compose.runOnIdle { assertEquals("", result?.text("esito")); assertEquals(blank, result) }
    }

    @Test fun blankResultsAreNotChangedToOkInExcel() {
        val blank = sheet.copy(rows = listOf(sheet.rows.first().with("esito", "")))
        val result = VerificationDocuments.parseExcel(VerificationDocuments.excel(listOf(blank))).single()
        assertEquals("", result.rows.single().text("esito"))
    }

    @Test fun xlsxRoundTripKeepsWebIdsResultsAndDividers() {
        val parsed = VerificationDocuments.parseExcel(VerificationDocuments.excel(listOf(sheet, sheet.copy(id = "other"))))
        assertEquals(2, parsed.size)
        assertEquals(sheet.id, parsed[0].sheetId)
        assertEquals(sheet.rows.map { it.text("ubicazione") }, parsed[0].rows.map { it.text("ubicazione") })
        assertEquals("NON OK", parsed[0].rows[0].text("esito"))
        assertEquals("PIANO 2", parsed[0].rows[1].text("testo"))
    }

    @Test fun legacyXlsImportWorksOnAndroid() {
        val bytes = ByteArrayOutputStream()
        HSSFWorkbook().use { book ->
            val tab = book.createSheet("Verifica")
            val rows = listOf(listOf("SCHEDA_ID", sheet.id), listOf("#", "UBICAZIONE", "MARCA", "N° POLI", "CODICE", "ESITO"), listOf("1", "Prese", "ABB", "2", "C16", "NON OK"))
            rows.forEachIndexed { r, values -> val row = tab.createRow(r); values.forEachIndexed { c, text -> row.createCell(c).setCellValue(text) } }
            book.write(bytes)
        }
        val imported = VerificationDocuments.parseExcel(bytes.toByteArray()).single()
        assertEquals(sheet.id, imported.sheetId)
        assertEquals("PRESE", imported.rows.single().text("ubicazione"))
        assertEquals("NON OK", imported.rows.single().text("esito"))
    }

    @Test fun invalidDocumentsFailExplicitlyWithoutChangingSheets() {
        assertThrows(IllegalArgumentException::class.java) { VerificationDocuments.parseExcel("not an Excel file".toByteArray()) }
        val invalid = sheet.copy(rows = listOf(VerificationRow().with("npoli", "7")))
        val poles = assertThrows(IllegalArgumentException::class.java) { VerificationDocuments.parseExcel(VerificationDocuments.excel(listOf(invalid))) }
        assertTrue(poles.message.orEmpty().contains("numero poli non valido"))
        val header = assertThrows(IllegalArgumentException::class.java) { VerificationDocuments.pdf(listOf(sheet.copy(place = "W".repeat(2000))), null) }
        assertTrue(header.message.orEmpty().contains("intestazione PDF"))
    }

    @Test fun pdfPaginatesLongSheetsAndIsReadable() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val bytes = VerificationDocuments.pdf(listOf(sheet.copy(rows = List(150) { sheet.rows.first() }), sheet), null)
        val file = File(context.cacheDir, "verification-test.pdf")
        try {
            file.writeBytes(bytes)
            ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
                PdfRenderer(fd).use { pdf ->
                    assertTrue(pdf.pageCount >= 5)
                    pdf.openPage(0).use { assertEquals(595, it.width); assertEquals(842, it.height) }
                }
            }
        } finally { file.delete() }
    }
}
