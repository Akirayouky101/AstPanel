package it.zgimpianti.dipendenti

import androidx.compose.material3.Surface
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performScrollTo
import it.zgimpianti.dipendenti.data.EmployeeTask
import it.zgimpianti.dipendenti.data.TaskIntervention
import it.zgimpianti.dipendenti.data.TaskSchedule
import org.junit.Rule
import org.junit.Test
import java.time.LocalDate

class ReturnTaskExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun returnCardShowsMainTaskAndPlannedTime() {
        val date = LocalDate.now().plusDays(5).toString()
        val task = EmployeeTask("return", "Rientro", "", "", "", "", "", "", emptyList(),
            "da_fare", "media", date, date, "09:00", "11:30",
            listOf(date), 0, "", "", parentTaskId = "main")
        compose.setContent { EmployeeTheme { Surface { TaskCard(task) } } }
        compose.onNodeWithText("Rientro · Lavorazione principale: main").assertIsDisplayed()
        compose.onNodeWithText("Prossimo intervento · ${displayDate(date)} · 09:00 - 11:30").assertIsDisplayed()
    }

    @Test fun maintenanceCardIsNotLabelledAsAReturn() {
        val task = EmployeeTask(
            "maintenance", "Manutenzione impianto", "", "", "", "", "", "", emptyList(),
            "da_fare", "media", "2026-12-20", "2026-12-20", "09:00", "11:30",
            listOf("2026-12-20"), 0, "", "", parentTaskId = "main", visitKind = "maintenance"
        )
        compose.setContent { EmployeeTheme { Surface { TaskCard(task) } } }
        compose.onNodeWithText("Manutenzione · Lavorazione principale: main").assertIsDisplayed()
        compose.onNodeWithText("Rientro · Lavorazione principale: main").assertDoesNotExist()
    }

    @Test fun taskDetailOrganizesDatesAssigneesNotesAndMaintenanceHistory() {
        val task = EmployeeTask(
            "main", "Impianto cliente", "Installazione iniziale", "Cliente Alfa", "", "", "Luca Rossi",
            "Squadra A", emptyList(), "in_corso", "media", "2026-12-20", "2026-12-20",
            "09:00", "11:30", listOf("2026-12-20"), 35, "Verificati collegamenti", "",
            schedules = listOf(TaskSchedule("2026-12-20", "09:00", "11:30")),
            assigneeNames = listOf("Luca Rossi", "Sara Bianchi")
        )
        val history = TaskIntervention(
            "maintenance-1", "Manutenzione annuale", "maintenance", "da_fare", "Controllo filtri",
            listOf(TaskSchedule("2027-01-15", "08:30", "10:00")), listOf("Sara Bianchi")
        )
        compose.setContent {
            EmployeeTheme {
                Surface {
                    TaskUpdateDialog(
                        task = task,
                        saving = false,
                        error = null,
                        onDismiss = {},
                        onManageComponents = {},
                        interventionState = TaskInterventionPresentationState(interventions = listOf(history)),
                        onSave = { _, _, _ -> }
                    )
                }
            }
        }
        compose.onNodeWithText("Date e orari").assertIsDisplayed()
        compose.onNodeWithText("20 dic 2026 · 09:00 - 11:30").assertIsDisplayed()
        compose.onNodeWithText("Luca Rossi, Sara Bianchi").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Note lavorazione").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Storico rientri e manutenzioni").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Manutenzione annuale").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Nota · Controllo filtri").performScrollTo().assertIsDisplayed()
    }
}
