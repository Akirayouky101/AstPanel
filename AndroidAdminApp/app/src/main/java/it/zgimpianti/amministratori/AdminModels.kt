package it.zgimpianti.amministratori

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

val userRoles = listOf("titolare", "tecnico", "segreteria", "dipendente", "esterno", "admin", "amministratore")
val userStatuses = listOf("attivo", "inattivo", "sospeso")

@Serializable
data class AdminUser(
    val id: String,
    val nome: String,
    val cognome: String,
    val email: String,
    val telefono: String? = null,
    val ruolo: String,
    val stato: String,
    @SerialName("first_login") val firstLogin: Boolean = false,
    @SerialName("created_at") val createdAt: String? = null,
    @SerialName("updated_at") val updatedAt: String? = null,
    @SerialName("admin_app_enabled") val appEnabled: Boolean = false
) {
    val displayName get() = "$nome $cognome".trim()
    val canEnableApp get() = ruolo.lowercase() != "esterno" && stato.lowercase() == "attivo"
}

@Serializable
data class UserInput(
    val nome: String = "",
    val cognome: String = "",
    val email: String = "",
    val telefono: String = "",
    val ruolo: String = "dipendente",
    val stato: String = "attivo",
    val password: String = ""
) {
    fun validationError(editing: Boolean): String? = when {
        nome.isBlank() || cognome.isBlank() -> "Nome e cognome sono obbligatori."
        ruolo !in userRoles -> "Selezionare un ruolo valido."
        stato !in userStatuses -> "Selezionare uno stato valido."
        ruolo != "esterno" && !Regex("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$").matches(email.trim()) -> "Inserire un'email valida."
        editing && password.isNotEmpty() && password.length < 8 -> "La password deve contenere almeno 8 caratteri."
        else -> null
    }

    companion object {
        fun from(user: AdminUser) = UserInput(user.nome, user.cognome, user.email, user.telefono.orEmpty(), user.ruolo, user.stato)
    }
}

@Serializable
data class VerificationAccess(val canManage: Boolean, val enabled: Boolean)

data class UserSaveResult(val temporaryPassword: String?)

data class AdminModule(val title: String, val available: Boolean = false)
data class AdminArea(val title: String, val modules: List<AdminModule>)

val adminAreas = listOf(
    AdminArea("Anagrafica", listOf(AdminModule("Utenti", true), AdminModule("Clienti", true), AdminModule("Fornitori", true))),
    AdminArea("Operativo", listOf("Lavorazioni", "Relazioni tecniche", "Riepilogo cantieri", "Calendario", "Orari", "Mezzi", "Richieste", "Comunicazioni").map { AdminModule(it, it in setOf("Lavorazioni", "Richieste", "Riepilogo cantieri", "Relazioni tecniche", "Calendario", "Orari", "Mezzi")) }),
    AdminArea("Commerciale", listOf("Ordini interni", "Contabilita").map { AdminModule(it) }),
    AdminArea("Magazzino", listOf("Prodotti", "Ordini fornitori", "Impegni", "Kit").map { AdminModule(it, true) }),
    AdminArea("Titolare", listOf(AdminModule("Comunicazioni interne", true)))
)

fun filterUsers(users: List<AdminUser>, query: String, role: String, status: String): List<AdminUser> =
    users.filter {
        (role.isBlank() || it.ruolo.equals(role, true)) &&
            (status.isBlank() || it.stato.equals(status, true)) &&
            (query.isBlank() || "${it.displayName} ${it.email} ${it.telefono.orEmpty()}".contains(query.trim(), true))
    }

internal fun csvCell(value: String): String {
    val safe = if (value.trimStart().firstOrNull() in listOf('=', '+', '-', '@') ||
        value.trimStart(' ').firstOrNull() in listOf('\t', '\r', '\n')) "'$value" else value
    return "\"${safe.replace("\"", "\"\"")}\""
}

fun usersCsv(users: List<AdminUser>): String {
    val rows = listOf(listOf("Nome", "Cognome", "Email", "Ruolo", "Stato", "Telefono")) +
        users.map { listOf(it.nome, it.cognome, it.email, it.ruolo, it.stato, it.telefono.orEmpty()) }
    return "\uFEFF" + rows.joinToString("\r\n") { row -> row.joinToString(",") { csvCell(it) } } + "\r\n"
}
