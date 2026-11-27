package it.zgimpianti.amministratori

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.serialization.json.JsonObject
import kotlin.math.roundToInt

internal data class SitePerson(val id: String, val name: String, val role: String, val assignments: Set<String>, val hours: Double)

internal data class AdminSite(val raw: JsonObject) {
    val children get() = raw.wkRows("children")
    val assignments get() = raw.wkRows("assignments") + children.flatMap { it.wkRows("assignments") }
    val materials get() = raw.wkRows("components") + children.flatMap { it.wkRows("components") }
    val client get() = raw["clients"] as? JsonObject
    val hoursParent get() = raw.wkRows("assignments").sumOf { it.wpNumber("ore_assegnate") }
    val hoursChildren get() = children.flatMap { it.wkRows("assignments") }.sumOf { it.wpNumber("ore_assegnate") }
    val hours get() = (hoursParent + hoursChildren).takeIf { it != 0.0 } ?: raw.wpNumber("ore_stimate")
    val progress get() = ((listOf(raw) + children).sumOf { it.wpNumber("progresso") } / (children.size + 1)).roundToInt()
    val materialCost get() = materials.sumOf {
        val product = it["components"] as? JsonObject
        (product?.wpNumber("prezzo_unitario") ?: 0.0) * it.wpNumber("quantita").let { quantity -> if (quantity == 0.0) 1.0 else quantity }
    }
    val people: List<SitePerson> get() {
        val people = linkedMapOf<String, SitePerson>()
        assignments.forEach { assignment ->
            val id = assignment.text("user_id")
            if (id.isBlank()) return@forEach
            val user = assignment["users"] as? JsonObject
            val previous = people[id]
            people[id] = SitePerson(id,
                previous?.name ?: "${user?.text("nome").orEmpty()} ${user?.text("cognome").orEmpty()}".trim(),
                previous?.role ?: user?.text("ruolo").orEmpty(),
                (previous?.assignments ?: emptySet()) + listOf(assignment.text("ruolo_assegnazione")).filter { it.isNotBlank() },
                (previous?.hours ?: 0.0) + assignment.wpNumber("ore_assegnate"))
        }
        val assigned = raw.text("assigned_user_id")
        val user = raw["users"] as? JsonObject
        if (assigned.isNotBlank() && assigned !in people) {
            people[assigned] = SitePerson(assigned,
                "${user?.text("nome").orEmpty()} ${user?.text("cognome").orEmpty()}".trim(),
                user?.text("ruolo").orEmpty(), setOf("assegnato"), raw.wpNumber("ore_stimate"))
        }
        return people.values.toList()
    }
}

internal fun filterSites(sites: List<AdminSite>, query: String, state: String, priority: String): List<AdminSite> =
    sites.filter { site ->
        val text = "${site.raw.text("titolo")} ${site.client?.text("ragione_sociale").orEmpty()} ${site.client?.text("citta").orEmpty()}"
        text.contains(query.trim(), true) && (state.isBlank() || site.raw.text("stato") == state) &&
            (priority.isBlank() || site.raw.text("priorita") == priority)
    }

private fun siteState(value: String) = when (value) {
    "da_fare" -> "Da fare"
    "in_corso" -> "In corso"
    "revisione" -> "Revisione"
    "completato" -> "Completato"
    "annullato" -> "Annullato"
    else -> value
}

@Composable
internal fun AdminSitesScreen(data: JsonObject, busy: Boolean, refresh: () -> Unit) {
    val sites = data.wkRows("sites").map(::AdminSite)
    var search by rememberSaveable { mutableStateOf("") }
    var state by rememberSaveable { mutableStateOf("") }
    var priority by rememberSaveable { mutableStateOf("") }
    var selected by remember { mutableStateOf<AdminSite?>(null) }
    val visible = filterSites(sites, search, state, priority)
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            AdminHeading("Riepilogo cantieri", "Lavorazioni madre, persone, materiali e avanzamento.")
            Text("${sites.size} cantieri · ${sites.count { it.raw.text("stato") == "in_corso" }} in corso")
            Text("${wpQuantity(sites.sumOf { it.hours })} ore · ${sites.flatMap { it.people }.map { it.id }.toSet().size} persone")
            TextButton(onClick = refresh, enabled = !busy) { Text("Aggiorna") }
            OutlinedTextField(search, { search = it }, label = { Text("Cerca cantiere o cliente") },
                singleLine = true, enabled = !busy, modifier = Modifier.fillMaxWidth())
            val states = listOf("", "da_fare", "in_corso", "revisione", "completato", "annullato")
            ChoiceField("Stato", siteState(state), states.map(::siteState), !busy) { label ->
                state = states.first { siteState(it) == label }
            }
            ChoiceField("Priorita", priority, listOf("", "alta", "media", "bassa"), !busy) { priority = it }
        }
        if (visible.isEmpty()) item { Text("Nessun cantiere trovato.") }
        items(visible, key = { it.raw.text("id") }) { site ->
            Surface(Modifier.fillMaxWidth().clickable(enabled = !busy) { selected = site }, tonalElevation = 2.dp) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(site.raw.text("titolo"), fontWeight = FontWeight.Bold)
                    Text("${site.client?.text("ragione_sociale").orEmpty().ifBlank { "Nessun cliente" }} ${site.client?.text("citta").orEmpty()}")
                    Text("${siteState(site.raw.text("stato"))} · Priorita ${site.raw.text("priorita")}")
                    Text("Avanzamento medio ${site.progress}%")
                    LinearProgressIndicator(progress = { (site.progress / 100f).coerceIn(0f, 1f) }, modifier = Modifier.fillMaxWidth())
                    Text("${wpQuantity(site.hours)} ore · ${site.people.size} persone · ${site.children.size} interventi")
                    if (site.raw.text("scadenza").isNotBlank()) Text("Scadenza: ${site.raw.text("scadenza")}")
                }
            }
        }
    }
    selected?.let { site ->
        AlertDialog(onDismissRequest = { selected = null },
            title = { Text(site.raw.text("titolo")) },
            text = {
                Column(Modifier.heightIn(max = 480.dp).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("${siteState(site.raw.text("stato"))} · Priorita ${site.raw.text("priorita")}")
                    Text("${site.client?.text("ragione_sociale").orEmpty()} ${site.client?.text("citta").orEmpty()}")
                    Text("${wpQuantity(site.hours)} ore · ${site.people.size} persone · ${site.children.size} interventi · ${site.progress}%")
                    if (site.hoursParent > 0 && site.hoursChildren > 0)
                        Text("Padre: ${wpQuantity(site.hoursParent)}h · Interventi: ${wpQuantity(site.hoursChildren)}h")
                    if (site.raw.wpNumber("costo_stimato") != 0.0) Text("Costo stimato: €${wpQuantity(site.raw.wpNumber("costo_stimato"))}")
                    if (site.materialCost > 0) Text("Costo materiali: €${"%.2f".format(java.util.Locale.ITALY, site.materialCost)}")
                    listOf("data_inizio" to "Inizio", "scadenza" to "Scadenza", "data_completamento" to "Completato").forEach { (key, label) ->
                        if (site.raw.text(key).isNotBlank()) Text("$label: ${site.raw.text(key)}")
                    }
                    if (site.raw.text("descrizione").isNotBlank()) Text("Descrizione: ${site.raw.text("descrizione")}")
                    Text("Team", fontWeight = FontWeight.Bold)
                    if (site.people.isEmpty()) Text("Nessuna persona assegnata")
                    site.people.forEach { person ->
                        Text("${person.name.ifBlank { "Utente non disponibile" }} · ${person.role} · ${person.assignments.joinToString()} · ${wpQuantity(person.hours)}h")
                    }
                    if (site.children.isNotEmpty()) Text("Interventi collegati", fontWeight = FontWeight.Bold)
                    site.children.forEach { child ->
                        val hours = child.wkRows("assignments").sumOf { it.wpNumber("ore_assegnate") }
                            .takeIf { it != 0.0 } ?: child.wpNumber("ore_stimate")
                        Text("${child.text("titolo")} · ${siteState(child.text("stato"))} · ${wpQuantity(hours)}h · ${child.text("progresso")}%")
                        if (child.text("data_inizio").isNotBlank() || child.text("scadenza").isNotBlank())
                            Text("Dal ${child.text("data_inizio")} al ${child.text("scadenza")}")
                        val names = child.wkRows("assignments").mapNotNull { it["users"] as? JsonObject }
                            .joinToString { "${it.text("nome")} ${it.text("cognome")}".trim() }
                        if (names.isNotBlank()) Text(names)
                    }
                    if (site.materials.isNotEmpty()) Text("Materiali", fontWeight = FontWeight.Bold)
                    val materialLines = site.raw.wkRows("components").map { it to false } +
                        site.children.flatMap { it.wkRows("components") }.map { it to true }
                    materialLines.forEach { (line, child) ->
                        val product = line["components"] as? JsonObject
                        val quantity = line.wpNumber("quantita").let { if (it == 0.0) 1.0 else it }
                        val cost = quantity * (product?.wpNumber("prezzo_unitario") ?: 0.0)
                        Text("${product?.text("nome").orEmpty().ifBlank { "Prodotto non disponibile" }}${if (child) " (intervento)" else ""} · ${product?.text("categoria").orEmpty()} · ${wpQuantity(quantity)} ${product?.text("unita_misura").orEmpty().ifBlank { "pz" }} · €${"%.2f".format(java.util.Locale.ITALY, cost)}")
                    }
                    if (site.raw.text("note_progresso").isNotBlank()) Text("Note progresso: ${site.raw.text("note_progresso")}")
                }
            },
            confirmButton = { TextButton(onClick = { selected = null }) { Text("Chiudi") } })
    }
}
