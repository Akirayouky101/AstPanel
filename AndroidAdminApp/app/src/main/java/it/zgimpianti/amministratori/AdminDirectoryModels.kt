package it.zgimpianti.amministratori

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

enum class DirectoryKind(val title: String, val singular: String, val action: String) {
    CLIENTS("Clienti", "cliente", "clients"),
    SUPPLIERS("Fornitori", "fornitore", "suppliers")
}

enum class DirectoryFieldType { TEXT, EMAIL, PHONE, INTEGER, DECIMAL }

data class DirectoryField(
    val key: String, val label: String, val group: String,
    val type: DirectoryFieldType = DirectoryFieldType.TEXT
)

val clientTypes = listOf("azienda", "privato", "condominio", "associazione", "comune",
    "amministratore_condominio", "scuola", "struttura", "luogo")

private fun field(key: String, label: String, group: String, type: DirectoryFieldType = DirectoryFieldType.TEXT) =
    DirectoryField(key, label, group, type)

val clientFields = listOf(
    field("ragione_sociale", "Denominazione / ragione sociale *", "Anagrafica"),
    field("nome", "Nome", "Persona"),
    field("cognome", "Cognome", "Persona"),
    field("nome_referente", "Nome referente", "Referente"),
    field("cognome_referente", "Cognome referente", "Referente"),
    field("settore", "Settore", "Anagrafica"),
    field("telefono", "Telefono", "Contatti", DirectoryFieldType.PHONE),
    field("telefono_referente", "Cellulare / telefono referente", "Contatti", DirectoryFieldType.PHONE),
    field("email", "Email", "Contatti", DirectoryFieldType.EMAIL),
    field("pec", "PEC", "Dati fiscali", DirectoryFieldType.EMAIL),
    field("partita_iva", "Partita IVA", "Dati fiscali"),
    field("codice_fiscale", "Codice fiscale", "Dati fiscali"),
    field("nome_amministratore", "Nome amministratore", "Amministratore"),
    field("cognome_amministratore", "Cognome amministratore", "Amministratore"),
    field("telefono_amministratore", "Telefono amministratore", "Amministratore", DirectoryFieldType.PHONE),
    field("email_amministratore", "Email amministratore", "Amministratore", DirectoryFieldType.EMAIL),
    field("pec_amministratore", "PEC amministratore", "Amministratore", DirectoryFieldType.EMAIL),
    field("indirizzo", "Indirizzo operativo", "Sede operativa"),
    field("citta", "Citta", "Sede operativa"),
    field("provincia", "Provincia", "Sede operativa"),
    field("cap", "CAP", "Sede operativa"),
    field("sede_legale_indirizzo", "Indirizzo legale / amministrativo", "Sede legale / amministrativa"),
    field("sede_legale_citta", "Citta sede legale", "Sede legale / amministrativa"),
    field("sede_legale_provincia", "Provincia sede legale", "Sede legale / amministrativa"),
    field("sede_legale_cap", "CAP sede legale", "Sede legale / amministrativa"),
    field("latitudine", "Latitudine", "Posizione", DirectoryFieldType.DECIMAL),
    field("longitudine", "Longitudine", "Posizione", DirectoryFieldType.DECIMAL),
    field("note", "Note", "Note e riferimenti"),
    field("rif_preventivo", "Riferimento preventivo (interno)", "Note e riferimenti")
)

val supplierFields = listOf(
    field("ragione_sociale", "Ragione sociale *", "Anagrafica"),
    field("codice_fornitore", "Codice fornitore", "Anagrafica"),
    field("categoria", "Categoria", "Anagrafica"),
    field("partita_iva", "Partita IVA", "Dati fiscali"),
    field("codice_fiscale", "Codice fiscale", "Dati fiscali"),
    field("email", "Email", "Contatti", DirectoryFieldType.EMAIL),
    field("pec", "PEC", "Contatti", DirectoryFieldType.EMAIL),
    field("telefono", "Telefono", "Contatti", DirectoryFieldType.PHONE),
    field("cellulare", "Cellulare", "Contatti", DirectoryFieldType.PHONE),
    field("referente_commerciale", "Referente commerciale", "Referente commerciale"),
    field("referente_email", "Email referente (ordini)", "Referente commerciale", DirectoryFieldType.EMAIL),
    field("referente_telefono", "Telefono referente", "Referente commerciale", DirectoryFieldType.PHONE),
    field("email_ufficio", "Email ufficio amministrativo", "Ufficio amministrativo", DirectoryFieldType.EMAIL),
    field("indirizzo", "Indirizzo", "Indirizzo"),
    field("citta", "Citta", "Indirizzo"),
    field("cap", "CAP", "Indirizzo"),
    field("provincia", "Provincia", "Indirizzo"),
    field("giorni_consegna", "Giorni di consegna", "Condizioni"),
    field("iban", "IBAN", "Condizioni"),
    field("note", "Note", "Note")
).map { if (it.key == "giorni_consegna") it.copy(type = DirectoryFieldType.INTEGER) else it }

fun JsonObject.text(key: String): String = (get(key) as? JsonPrimitive)?.contentOrNull.orEmpty()
fun JsonObject.flag(key: String): Boolean = (get(key) as? JsonPrimitive)?.booleanOrNull == true
fun JsonObject.number(key: String): Double? = text(key).replace(',', '.').toDoubleOrNull()
fun JsonObject.withText(key: String, value: String): JsonObject = JsonObject(this + (key to JsonPrimitive(value)))
fun JsonObject.displayName(): String = text("ragione_sociale").ifBlank {
    listOf(text("nome"), text("cognome")).filter { it.isNotBlank() }.joinToString(" ")
}

@Serializable
data class DirectoryResponse(val records: List<JsonObject>, val activeTasks: Int? = null)

@Serializable
data class SupplierLogo(val base64: String, val contentType: String)

@Serializable
data class SupplierProduct(
    val id: String,
    val nome: String? = null,
    val descrizione: String? = null,
    val codice: String? = null,
    val barcode: String? = null,
    val categoria: String? = null,
    @kotlinx.serialization.SerialName("quantita_disponibile") val quantity: Double? = null,
    @kotlinx.serialization.SerialName("unita_misura") val unit: String? = null,
    @kotlinx.serialization.SerialName("prezzo_acquisto") val price: Double = 0.0,
    val principale: Boolean = false
)

data class AddressCandidate(val label: String, val latitude: Double, val longitude: Double,
    val street: String, val city: String, val province: String, val postalCode: String)

fun directoryFields(kind: DirectoryKind) = if (kind == DirectoryKind.CLIENTS) clientFields else supplierFields

fun visibleClientFields(draft: JsonObject): List<DirectoryField> {
    val type = draft.text("tipo_cliente")
    return clientFields.filter {
        when (it.group) {
            "Persona" -> type in listOf("privato", "amministratore_condominio")
            "Referente" -> type !in listOf("privato", "amministratore_condominio", "condominio", "scuola")
            "Amministratore" -> type == "condominio"
            else -> it.key != "ragione_sociale" || type != "privato"
        }
    }
}

fun directoryValidation(kind: DirectoryKind, draft: JsonObject): String? {
    val type = draft.text("tipo_cliente")
    if (kind == DirectoryKind.CLIENTS && type !in clientTypes) return "Selezionare un tipo cliente valido."
    val name = if (kind == DirectoryKind.CLIENTS && type == "privato")
        listOf(draft.text("nome"), draft.text("cognome")).joinToString(" ").trim()
        else draft.text("ragione_sociale").trim()
    if (name.isBlank()) return "Il nome / ragione sociale e obbligatorio."
    for (field in directoryFields(kind)) {
        val value = draft.text(field.key).trim()
        if (value.isBlank()) continue
        if (field.type == DirectoryFieldType.EMAIL && !Regex("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$").matches(value))
            return "${field.label}: indirizzo non valido."
        if (field.type == DirectoryFieldType.INTEGER && (value.toIntOrNull() == null || value.toInt() !in 0..3650))
            return "I giorni di consegna devono essere un intero da 0 a 3650."
        if (field.type == DirectoryFieldType.DECIMAL) {
            val number = value.replace(',', '.').toDoubleOrNull()
            val limit = if (field.key == "latitudine") 90 else 180
            if (number == null || !number.isFinite() || kotlin.math.abs(number) > limit)
                return "${field.label}: coordinata non valida."
        }
    }
    if (kind == DirectoryKind.CLIENTS && draft.text("latitudine").isBlank() != draft.text("longitudine").isBlank())
        return "Indicare entrambe le coordinate o nessuna."
    if (kind == DirectoryKind.SUPPLIERS && draft.text("giorni_consegna").isBlank())
        return "Indicare i giorni di consegna (anche 0)."
    return null
}

fun directoryPayload(kind: DirectoryKind, draft: JsonObject): JsonObject = buildJsonObject {
    for (field in directoryFields(kind)) {
        val value = draft.text(field.key).trim()
        when (field.type) {
            DirectoryFieldType.DECIMAL -> put(field.key, value.replace(',', '.').toDoubleOrNull()?.let(::JsonPrimitive) ?: JsonNull)
            DirectoryFieldType.INTEGER -> put(field.key, value.toInt())
            else -> put(field.key, value.takeIf { it.isNotBlank() }?.let(::JsonPrimitive) ?: JsonNull)
        }
    }
    if (kind == DirectoryKind.CLIENTS) {
        put("tipo_cliente", draft.text("tipo_cliente"))
        for (key in listOf("amministratore_id", "comune_id", "azienda_id"))
            put(key, draft.text(key).takeIf { it.isNotBlank() }?.let(::JsonPrimitive) ?: JsonNull)
    } else put("attivo", draft.flag("attivo"))
}

fun filterDirectory(rows: List<JsonObject>, query: String, category: String, status: String, kind: DirectoryKind): List<JsonObject> =
    rows.filter { row ->
        val categoryKey = if (kind == DirectoryKind.CLIENTS) "tipo_cliente" else "categoria"
        (category.isBlank() || row.text(categoryKey) == category) &&
            (kind == DirectoryKind.CLIENTS || status.isBlank() || row.flag("attivo") == (status == "attivo")) &&
            (query.isBlank() || row.values.any { (it as? JsonPrimitive)?.contentOrNull?.contains(query.trim(), true) == true })
    }
