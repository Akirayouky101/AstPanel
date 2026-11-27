package it.zgimpianti.dipendenti.data

import android.util.Base64
import io.github.jan.supabase.auth.auth
import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.postgrest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import it.zgimpianti.dipendenti.BuildConfig
import java.net.HttpURLConnection
import java.net.URL

internal data class VerificationRow(val values: JsonObject = buildJsonObject {
    put("ubicazione", ""); put("marca", ""); put("npoli", ""); put("codice", ""); put("esito", "")
}) {
    fun text(key: String): String = values[key]?.jsonPrimitive?.contentOrNull.orEmpty()
    val divider: Boolean get() = text("tipo") == "divisore"
    fun with(key: String, value: String) = copy(values = JsonObject(values + (key to JsonPrimitive(value))))
}

internal data class VerificationSheet(
    val id: String,
    val place: String,
    val panel: String,
    val date: String?,
    val groupId: String?,
    val rows: List<VerificationRow>,
    val updatedAt: String = ""
)

internal data class VerificationGroup(val id: String, val name: String, val parentId: String?, val notes: String)
internal data class VerificationArchive(val sheets: List<VerificationSheet>, val groups: List<VerificationGroup>, val activeRoundId: String? = null)

internal object VerificationRepository {
    private val client get() = SupabaseRepository.client

    suspend fun allowed(): Boolean = client.postgrest.rpc("can_access_verifiche").decodeAs<Boolean>()

    suspend fun requireAccess() {
        check(allowed()) { "Accesso Verifiche non abilitato o revocato. Contatta l'ufficio." }
    }

    suspend fun load(): VerificationArchive {
        requireAccess()
        val snapshot = client.postgrest.rpc("get_active_verifiche_archive").decodeAs<JsonObject>()
        val groups = snapshot.getValue("groups").jsonArray.map { value ->
            val it = value.jsonObject
            VerificationGroup(it.text("id"), it.text("nome"), it.nullable("parent_id"), it.text("note"))
        }
        val sheets = snapshot.getValue("sheets").jsonArray.map { sheet(it.jsonObject) }.sortedByDescending { it.updatedAt }
        requireAccess()
        return VerificationArchive(sheets, groups, snapshot.nullable("active_round_id"))
    }

    private suspend fun allRows(table: String): List<JsonObject> {
        val result = mutableListOf<JsonObject>()
        var afterId: String? = null
        do {
            val cursor = afterId
            val page = client.from(table).select {
                order("id", io.github.jan.supabase.postgrest.query.Order.ASCENDING)
                limit(500)
                if (cursor != null) filter { gt("id", cursor) }
            }.decodeList<JsonObject>()
            result.addAll(page)
            afterId = page.lastOrNull()?.text("id")
        } while (page.size == 500)
        return result
    }

    suspend fun save(value: VerificationSheet): VerificationSheet {
        requireAccess()
        val payload = buildJsonObject {
            put("id", value.id); put("luogo", value.place); put("quadro", value.panel)
            put("data_verifica", value.date?.let(::JsonPrimitive) ?: JsonNull)
            put("gruppo_id", value.groupId?.let(::JsonPrimitive) ?: JsonNull)
            put("righe", JsonArray(value.rows.map { it.values }))
        }
        val result = client.postgrest.rpc("save_active_verifiche_sheet", buildJsonObject {
            put("sheet_id", value.id)
            put("expected_updated_at", value.updatedAt)
            put("sheet_data", payload)
        }).decodeAs<JsonObject>()
        return sheet(result)
    }

    suspend fun delete(value: VerificationSheet) {
        requireAccess()
        val removed = client.from("schede_verifica").delete {
            filter { eq("id", value.id); eq("updated_at", value.updatedAt) }; select()
        }.decodeList<JsonObject>()
        check(removed.size == 1) { "Scheda modificata o accesso revocato. Ricarica l'archivio." }
    }

    suspend fun saveGroup(id: String?, name: String, parent: String?, notes: String = "") {
        requireAccess()
        require(name.isNotBlank()) { "Inserisci il nome del gruppo." }
        val payload = buildJsonObject {
            put("nome", name.trim()); put("parent_id", parent?.let(::JsonPrimitive) ?: JsonNull); put("note", notes)
        }
        if (id == null) client.from("gruppi_schede").insert(payload)
        else {
            check(client.from("gruppi_schede").update(payload) { filter { eq("id", id) }; select() }
                .decodeList<JsonObject>().size == 1) { "Gruppo non aggiornato. Ricarica." }
        }
    }

    suspend fun deleteGroup(id: String) {
        requireAccess()
        check(client.from("gruppi_schede").delete { filter { eq("id", id) }; select() }
            .decodeList<JsonObject>().size == 1) { "Gruppo non eliminato. Ricarica." }
    }

    suspend fun merge(target: VerificationSheet, source: VerificationSheet, deleteSource: Boolean, prepend: Boolean) {
        requireAccess()
        client.postgrest.rpc("merge_verifiche_sheets", buildJsonObject {
            put("target_id", target.id); put("source_id", source.id)
            put("target_version", target.updatedAt); put("source_version", source.updatedAt)
            put("delete_source", deleteSource)
            put("prepend_rows", prepend)
        })
    }

    suspend fun sendEmail(sheets: List<VerificationSheet>, pdf: ByteArray, email: String, subject: String) {
        requireAccess()
        val token = client.auth.currentSessionOrNull()?.accessToken ?: error("Sessione scaduta.")
        withContext(Dispatchers.IO) {
            val connection = URL("${BuildConfig.SUPABASE_URL}/functions/v1/dynamic-responder").openConnection() as HttpURLConnection
            try {
                connection.requestMethod = "POST"
                connection.connectTimeout = 20000; connection.readTimeout = 60000
                connection.doOutput = true
                connection.setRequestProperty("Authorization", "Bearer $token")
                connection.setRequestProperty("apikey", BuildConfig.SUPABASE_PUBLISHABLE_KEY)
                connection.setRequestProperty("Content-Type", "application/json")
                val body = buildJsonObject {
                    put("tipo", "verifica"); put("to", email); put("oggetto", subject)
                    put("nSchede", sheets.size)
                    put("schede", JsonArray(sheets.map { buildJsonObject { put("luogo", it.place); put("quadro", it.panel) } }))
                    put("allegato", Base64.encodeToString(pdf, Base64.NO_WRAP))
                    put("nomeAllegato", "Verifiche_ZG.pdf")
                }
                connection.outputStream.use { it.write(body.toString().toByteArray()) }
                val code = connection.responseCode
                val text = (if (code in 200..299) connection.inputStream else connection.errorStream)?.bufferedReader()?.use { it.readText() }.orEmpty()
                val result = Json.parseToJsonElement(text) as? JsonObject ?: error("Risposta email non valida.")
                check(code in 200..299 && result["success"]?.jsonPrimitive?.content == "true") { result.text("error").ifBlank { "Invio email non riuscito ($code)." } }
            } finally { connection.disconnect() }
        }
    }

    private fun sheet(row: JsonObject) = VerificationSheet(
        row.text("id"), row.text("luogo"), row.text("quadro"), row.nullable("data_verifica"),
        row.nullable("gruppo_id"), (row["righe"] as? JsonArray)?.map {
            VerificationRow(it as? JsonObject ?: error("Riga verifica non valida."))
        } ?: error("Formato righe verifica non valido."), row.text("updated_at")
    )
    private fun JsonObject.text(key: String) = this[key]?.jsonPrimitive?.contentOrNull.orEmpty()
    private fun JsonObject.nullable(key: String) = this[key]?.takeUnless { it == JsonNull }?.jsonPrimitive?.contentOrNull
}
