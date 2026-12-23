package it.zgimpianti.dipendenti

import android.os.SystemClock
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import it.zgimpianti.dipendenti.data.EmployeeTask
import it.zgimpianti.dipendenti.data.TaskWorkClockRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.Instant
import java.util.Locale

internal fun workActionLabel(action: String) = when (action) {
    "start" -> "Inizia lavorazione"
    "pause" -> "Metti in pausa"
    "resume" -> "Riprendi lavorazione"
    "finish" -> "Termina lavorazione"
    else -> action
}

@Composable
internal fun TaskWorkClockPanel(employeeId: String, task: EmployeeTask, clockOverride: WorkClock? = null) {
    val context = LocalContext.current
    val clockResult = remember(employeeId, clockOverride) {
        runCatching { clockOverride ?: TaskWorkClockRepository.clock(context, employeeId) }
    }
    val clock = clockResult.getOrNull()
    var state by remember(employeeId, task.id) { mutableStateOf<WorkState?>(null) }
    var pending by remember(employeeId) { mutableStateOf<WorkPending?>(null) }
    var busy by remember(employeeId, task.id) { mutableStateOf(false) }
    var error by remember(employeeId, task.id) { mutableStateOf<String?>(null) }
    var elapsed by remember { mutableStateOf(SystemClock.elapsedRealtime()) }
    var anchorElapsed by remember(employeeId, task.id) { mutableStateOf(elapsed) }
    val scope = rememberCoroutineScope()

    fun run(action: String? = null, retry: Boolean = false) {
        if (busy || clock == null) return
        busy = true
        scope.launch {
            try {
                pending = withContext(Dispatchers.IO) { clock.pending() }
                val restored = withContext(Dispatchers.IO) {
                    if (action != null || retry) clock.act(task.id, action.orEmpty(), retry)
                    else clock.state(task.id)
                }
                anchorElapsed = SystemClock.elapsedRealtime()
                elapsed = anchorElapsed
                state = restored
                pending = withContext(Dispatchers.IO) { clock.pending() }
                error = null
            } catch (e: Exception) {
                state = null
                if (e is CancellationException) throw e
                error = when (e) {
                    is WorkActionRejected -> "Timbratura rifiutata dal server: ${e.reason} " +
                        "Azione non eseguita; richiesta rimossa dal diario. Aggiorna lo stato prima di proseguire."
                    is WorkActionUnconfirmed -> e.message
                    is WorkActionConfirmedStateUnavailable -> e.message
                    else -> "Timbratura non disponibile o esito non confermato. Nessuna conferma locale: aggiorna o riprova."
                }
                try {
                    pending = withContext(Dispatchers.IO) { clock.pending() }
                } catch (_: Exception) {
                    error = "Archivio timbratura non leggibile. Controlli disabilitati: contatta l'assistenza."
                }
            } finally {
                busy = false
            }
        }
    }

    LaunchedEffect(employeeId, task.id) {
        run()
    }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { run() }
    LaunchedEffect(employeeId, task.id) {
        while (true) {
            elapsed = SystemClock.elapsedRealtime()
            delay(1000)
        }
    }
    Column(Modifier.fillMaxWidth().padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        HorizontalDivider()
        Text("Le mie ore effettive", fontWeight = FontWeight.Bold)
        Text("Solo questa lavorazione. Non modifica presenza, orari pianificati, avanzamento o magazzino.")
        Text("«Termina lavorazione» termina solo la tua sessione: non chiude né completa la lavorazione.")
        state?.let { current ->
            val now = Instant.parse(current.server_now).plusMillis((elapsed - anchorElapsed).coerceAtLeast(0))
            val seconds = current.netSeconds(now)
            val concluded = current.concludedSeconds()
            Text("Tempo netto sessioni concluse: " + String.format(Locale.ITALY, "%02d:%02d:%02d", concluded / 3600, concluded / 60 % 60, concluded % 60))
            if (current.openSession != null) {
                Text("Totale con sessione aperta (non definitivo): " + String.format(Locale.ITALY, "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60))
            }
            Text("Stato server: ${current.server_now}")
            Text(when {
                current.open_task_id != null && current.open_task_id != task.id ->
                    "Hai una sessione aperta su un'altra lavorazione (${current.open_task_id}). Terminala prima di iniziare qui."
                current.openSession == null -> "Nessuna sessione aperta su questa lavorazione"
                current.openSession!!.pauses.any { it.ended_at == null } -> "In pausa"
                else -> "Lavoro in corso · tempo indicativo aggiornato sul dispositivo"
            })
        }
        if (clock == null) Text("Timbratura disabilitata: sessione utente non disponibile.")
        error?.let { Text(it) }
        pending?.let { request ->
            Text("Esito non confermato: ${workActionLabel(request.action)} · lavorazione ${request.taskId}. La riprova riusa lo stesso identificativo.")
            Button(enabled = !busy && clock != null, onClick = { run(retry = true) }) { Text("Riprova timbratura") }
        }
        val taskClosed = task.status.lowercase() in setOf("completato", "completata", "annullato", "annullata")
        val actions = state?.actions(task.id, taskClosed).orEmpty()
        actions.forEach { action ->
            Button(enabled = !busy && pending == null && error == null, onClick = { run(action) }) {
                Text(workActionLabel(action))
            }
        }
        if (state == null && pending == null) Button(enabled = false, onClick = {}) { Text("Timbratura non disponibile") }
        TextButton(enabled = !busy && clock != null, onClick = { run() }) {
            Text(if (busy) "Verifica in corso…" else "Aggiorna stato dal server")
        }
        HorizontalDivider()
    }
}
