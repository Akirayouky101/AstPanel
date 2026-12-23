package it.zgimpianti.dipendenti

import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.Serializable
import java.time.Duration
import java.time.Instant
import java.util.UUID

@Serializable
internal data class WorkPause(val started_at: String, val ended_at: String? = null)

@Serializable
internal data class WorkSession(
    val id: String,
    val task_id: String,
    val started_at: String,
    val ended_at: String? = null,
    val pauses: List<WorkPause>
)

@Serializable
internal data class WorkState(val sessions: List<WorkSession>, val open_task_id: String?, val server_now: String) {
    val openSession get() = sessions.singleOrNull { it.ended_at == null }

    fun validate(taskId: String): WorkState = apply {
        Instant.parse(server_now)
        require(sessions.map { it.id }.distinct().size == sessions.size)
        require(sessions.count { it.ended_at == null } <= 1)
        sessions.forEach { session ->
            require(session.task_id == taskId)
            val start = Instant.parse(session.started_at)
            val end = session.ended_at?.let(Instant::parse)
            require(end == null || end >= start)
            require(session.pauses.count { it.ended_at == null } <= 1)
            session.pauses.forEach { pause ->
                val pauseStart = Instant.parse(pause.started_at)
                val pauseEnd = pause.ended_at?.let(Instant::parse)
                require(pauseStart >= start && (end == null || pauseStart <= end))
                require(pauseEnd == null || pauseEnd >= pauseStart)
                require(end == null || (pauseEnd != null && pauseEnd <= end))
            }
        }
        require((openSession != null) == (open_task_id == taskId))
    }

    fun netSeconds(now: Instant): Long = sessions.sumOf { session ->
        val start = Instant.parse(session.started_at)
        val end = (session.ended_at?.let(Instant::parse) ?: now).coerceAtLeast(start)
        val pauses = session.pauses.mapNotNull {
            val from = Instant.parse(it.started_at).coerceAtLeast(start)
            val to = (it.ended_at?.let(Instant::parse) ?: end).coerceAtMost(end)
            if (to > from) from to to else null
        }.sortedBy { it.first }
        var paused = Duration.ZERO
        var coveredUntil = start
        pauses.forEach { (from, to) ->
            val uncoveredStart = from.coerceAtLeast(coveredUntil)
            if (to > uncoveredStart) paused = paused.plus(Duration.between(uncoveredStart, to))
            coveredUntil = coveredUntil.coerceAtLeast(to)
        }

        Duration.between(start, end).minus(paused).seconds.coerceAtLeast(0)
    }

    fun concludedSeconds(): Long = copy(sessions = sessions.filter { it.ended_at != null })
        .netSeconds(Instant.parse(server_now))

    fun actions(taskId: String, taskClosed: Boolean): List<String> = when {
        open_task_id != null && open_task_id != taskId -> emptyList()
        openSession == null -> if (taskClosed) emptyList() else listOf("start")
        openSession!!.pauses.any { it.ended_at == null } -> listOf("resume", "finish")
        else -> listOf("pause", "finish")
    }
}

@Serializable
internal data class WorkPending(val requestId: String, val taskId: String, val action: String) {
    fun validate(): WorkPending = apply {
        UUID.fromString(requestId)
        UUID.fromString(taskId)
        require(action in listOf("start", "pause", "resume", "finish"))
    }
}

internal interface WorkPendingStore {
    fun read(): WorkPending?
    fun write(pending: WorkPending)
    fun clear()
}

internal interface WorkClockApi {
    suspend fun state(taskId: String): WorkState
    suspend fun action(pending: WorkPending)
}

internal class WorkActionRejected(val reason: String) : Exception(reason)

internal class WorkActionConfirmedStateUnavailable(cause: Exception) : Exception(
    "Timbratura confermata dal server e diario aggiornato. Stato attuale non disponibile: " +
        "comandi disabilitati finché l'aggiornamento dal server non riesce.",
    cause
)

internal class WorkActionUnconfirmed(reason: String) : Exception(
    "Il server ha rifiutato questa riprova: $reason " +
        "L'esito del tentativo precedente resta non confermato. Identificativo conservato: " +
        "riprova o contatta l'assistenza, senza cancellare i dati dell'app."
)

internal class WorkClock(
    private val store: WorkPendingStore,
    private val api: WorkClockApi,
    private val mutex: Mutex = Mutex()
) {
    fun pending() = store.read()?.validate()
    suspend fun state(taskId: String) = api.state(taskId).validate(taskId)

    suspend fun act(taskId: String, action: String, retry: Boolean = false): WorkState {
        check(mutex.tryLock()) { "Timbratura già in corso. Attendi e aggiorna." }
        try {
            val previous = pending()
            val request = if (retry) {
                checkNotNull(previous) { "Nessuna timbratura da riprovare." }
            } else {
                check(previous == null) { "Risolvi prima la timbratura con esito non confermato." }
                WorkPending(UUID.randomUUID().toString(), taskId, action).validate()
            }
            store.write(request)
            try {
                api.action(request)
            } catch (e: WorkActionRejected) {
                // A rollback on a retry cannot disprove a commit before an earlier lost response.
                if (previous != null) throw WorkActionUnconfirmed(e.reason)
                store.clear()
                throw e
            }
            // Only a verified receipt resolves earlier uncertainty, independently of read access.
            store.clear()
            return try {
                state(taskId)
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                throw WorkActionConfirmedStateUnavailable(e)
            }
        } finally {
            mutex.unlock()
        }
    }
}
