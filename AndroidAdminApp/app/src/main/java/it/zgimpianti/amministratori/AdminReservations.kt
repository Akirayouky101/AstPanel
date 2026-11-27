package it.zgimpianti.amministratori

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.text.NumberFormat
import java.time.OffsetDateTime
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.util.Locale

@Serializable
data class WarehouseReservation(
    val id: String,
    @SerialName("prodotto_id") val productId: String,
    @SerialName("quantita_impegnata") val quantity: Double,
    @SerialName("tipo_impegno") val type: String,
    @SerialName("stato") val status: String,
    @SerialName("preventivo_id") val quotationId: String? = null,
    @SerialName("lavorazione_id") val taskId: String? = null,
    @SerialName("kit_id") val kitId: String? = null,
    val note: String? = null,
    @SerialName("created_at") val createdAt: String? = null,
    @SerialName("completed_at") val completedAt: String? = null,
    @SerialName("components") val product: ReservationProduct? = null,
    @SerialName("preventivi") val quotation: ReservationQuotation? = null,
    @SerialName("tasks") val task: ReservationTask? = null,
    @SerialName("kits") val kit: ReservationKit? = null
) {
    val productName get() = product?.nome?.takeIf { it.isNotBlank() } ?: "Prodotto non disponibile"
    val groupKey get() = when {
        type == "kit" && kitId != null -> "kit_$kitId"
        type == "lavorazione" && taskId != null -> "task_$taskId"
        type == "preventivo" && quotationId != null -> "quotation_$quotationId"
        else -> "other_$id"
    }
    val groupTitle get() = when {
        type == "kit" && kitId != null -> "Kit: ${kit?.code?.takeIf { it.isNotBlank() } ?: kitId.take(8)}"
        type == "lavorazione" && taskId != null -> "Lavorazione: ${task?.title?.takeIf { it.isNotBlank() } ?: "LAV-${taskId.take(8)}"}"
        type == "preventivo" && quotationId != null -> "Preventivo: ${quotation?.number?.takeIf { it.isNotBlank() } ?: quotationId.take(8)}"
        else -> "Impegno generico"
    }
}

@Serializable
data class ReservationProduct(val id: String, val nome: String? = null, val codice: String? = null,
    @SerialName("unita_misura") val unit: String? = null)
@Serializable
data class ReservationQuotation(@SerialName("numero") val number: String? = null,
    @SerialName("cliente_nome") val clientName: String? = null)
@Serializable
data class ReservationTask(val id: String, @SerialName("titolo") val title: String? = null)
@Serializable
data class ReservationKit(@SerialName("codice_kit") val code: String? = null)
@Serializable
data class ReservationResponse(val records: List<WarehouseReservation>)

data class ReservationStats(val active: Int, val quotations: Int, val tasks: Int, val products: Int)
fun reservationStats(records: List<WarehouseReservation>): ReservationStats {
    val active = records.filter { it.status == "attivo" }
    return ReservationStats(active.size, active.count { it.type == "preventivo" },
        active.count { it.type == "lavorazione" }, active.map { it.productId }.toSet().size)
}

fun filterReservations(records: List<WarehouseReservation>, search: String, type: String, status: String) =
    records.filter { record ->
        (type.isBlank() || record.type == type) && (status.isBlank() || record.status == status) &&
            (search.isBlank() || record.product?.nome.orEmpty().contains(search.trim(), true) ||
                record.product?.codice.orEmpty().contains(search.trim(), true))
    }

fun reservationStatus(status: String) = when (status) {
    "attivo" -> "Attivo"
    "completato" -> "Completato"
    "annullato" -> "Annullato"
    else -> status
}

fun reservationType(type: String) = when (type) {
    "preventivo" -> "Preventivo"
    "lavorazione" -> "Lavorazione"
    "kit" -> "Kit"
    else -> "Altro"
}

fun reservationDate(value: String?): String {
    if (value.isNullOrBlank()) return "Data non disponibile"
    return try {
        OffsetDateTime.parse(value).atZoneSameInstant(java.time.ZoneId.systemDefault())
            .format(DateTimeFormatter.ofPattern("dd/MM/yyyy HH:mm", Locale.ITALY))
    } catch (_: DateTimeParseException) {
        value
    }
}

fun reservationQuantity(value: Double): String = NumberFormat.getNumberInstance(Locale.ITALY).apply {
    maximumFractionDigits = 2
}.format(value)
