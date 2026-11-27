package it.zgimpianti.dipendenti

import androidx.compose.runtime.Composable
import it.zgimpianti.dipendenti.data.EmployeeProfile
import it.zgimpianti.dipendenti.data.InternalCommunicationsRepository
import it.zgimpianti.dipendenti.data.InternalDraft
import it.zgimpianti.dipendenti.data.InternalMessage
import it.zgimpianti.dipendenti.data.InternalThread

@Composable
internal fun InternalCommunicationsScreen(
    employee: EmployeeProfile, initialThreadId: String? = null,
    onExit: () -> Unit = {}, registerBack: (((() -> Unit)?) -> Unit) = {},
    threadLoader: suspend () -> List<InternalThread> = { InternalCommunicationsRepository.threads() },
    messageLoader: suspend (String) -> List<InternalMessage> = { InternalCommunicationsRepository.messages(it) },
    markRead: suspend (String, String) -> Unit = { thread, time -> InternalCommunicationsRepository.markRead(thread, time) },
    draftLoader: suspend (String) -> InternalDraft? = { InternalCommunicationsRepository.draft(it) }
) {
    InternalCommunicationsContent(employee.id, employee.role, InternalCommunicationsRepository,
        InternalCommunicationsColors(EmployeeColors.Primary, EmployeeColors.PrimarySoft, EmployeeColors.Ink, EmployeeColors.Muted, EmployeeColors.Line),
        heading = { title, subtitle -> SectionHeading(title, subtitle) },
        feedback = { message, retry, error -> FeedbackCard(message, retry, error) },
        initialThreadId = initialThreadId, onExit = onExit, registerBack = registerBack,
        threadLoader = threadLoader, messageLoader = messageLoader, markRead = markRead, draftLoader = draftLoader)
}
