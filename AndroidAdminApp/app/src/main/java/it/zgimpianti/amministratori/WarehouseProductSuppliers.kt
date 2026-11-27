package it.zgimpianti.amministratori

import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*

@Composable
internal fun WarehouseProductSupplierCreate(busy: Boolean, dismiss: () -> Unit,
    run: (String, JsonObject, (JsonObject) -> Unit) -> Unit, done: (JsonObject) -> Unit) {
    var name by remember { mutableStateOf("") }
    var vat by remember { mutableStateOf("") }
    var phone by remember { mutableStateOf("") }
    var email by remember { mutableStateOf("") }
    var city by remember { mutableStateOf("") }
    var logo by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    AdminFormDialog("Nuovo fornitore", "Salvato nella rubrica comune", busy, dismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            OutlinedTextField(name, { name = it }, label = { Text("Ragione sociale *") }, enabled = !busy)
            OutlinedTextField(vat, { vat = it }, label = { Text("Partita IVA") }, enabled = !busy)
            OutlinedTextField(phone, { phone = it }, label = { Text("Telefono") }, enabled = !busy)
            OutlinedTextField(email, { email = it }, label = { Text("Email") }, enabled = !busy)
            OutlinedTextField(city, { city = it }, label = { Text("Città") }, enabled = !busy)
            OutlinedTextField(logo, { logo = it }, label = { Text("URL logo HTTPS (opzionale)") }, enabled = !busy)
            Text("È possibile caricare o cambiare il logo da Prodotti → Loghi fornitori.")
            error?.let { Text(it, color = AdminColors.Error) }
            Button(enabled = !busy, onClick = {
                if (name.isBlank()) error = "Inserire la ragione sociale."
                else run("products-supplier-create", buildJsonObject { put("supplier", buildJsonObject {
                    put("ragione_sociale", name); put("partita_iva", vat); put("telefono", phone)
                    put("email", email); put("citta", city); put("logo_url", logo)
                }) }) { response -> (response["supplier"] as? JsonObject)?.let(done) }
            }) { Text("Crea e associa al prodotto") }
        }
    }
}

@Composable
internal fun WarehouseProductSuppliers(suppliers: List<JsonObject>, busy: Boolean, dismiss: () -> Unit,
    run: (String, JsonObject, (JsonObject) -> Unit) -> Unit) {
    var query by remember { mutableStateOf("") }
    var selected by remember { mutableStateOf<JsonObject?>(null) }
    var removing by remember { mutableStateOf<JsonObject?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var localBusy by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        val supplier = selected
        if (uri != null && supplier != null) scope.launch {
            localBusy = true
            val result = runCatching { withContext(Dispatchers.IO) { warehouseProductJpeg(context, uri) } }
            localBusy = false
            result.onSuccess { bytes ->
                run("products-supplier-logo", buildJsonObject {
                    put("id", supplier.wpText("id")); put("expected_logo", supplier.wpText("logo_url"))
                    put("base64", Base64.encodeToString(bytes, Base64.NO_WRAP))
                }) { selected = null }
            }.onFailure { error = "Logo non leggibile: ${it.message}" }
        }
    }
    AdminFormDialog("Loghi fornitori", "Rubrica comune · ${suppliers.size} fornitori", busy || localBusy, dismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            OutlinedTextField(query, { query = it }, label = { Text("Cerca fornitore") }, enabled = !busy && !localBusy)
            error?.let { Text(it, color = AdminColors.Error) }
            if (localBusy) LinearProgressIndicator(Modifier.fillMaxWidth())
            suppliers.filter { it.wpText("ragione_sociale").contains(query, true) }.forEach { supplier ->
                Text(supplier.wpText("ragione_sociale"), fontWeight = FontWeight.Bold)
                if (supplier.wpText("logo_url").isNotBlank()) AsyncImage(supplier.wpText("logo_url"), "Logo fornitore", Modifier.size(72.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(enabled = !busy && !localBusy, onClick = { selected = supplier; picker.launch("image/*") }) { Text("Carica / cambia logo") }
                    TextButton(enabled = !busy && !localBusy && supplier.wpText("logo_url").isNotBlank(), onClick = { removing = supplier }) { Text("Rimuovi") }
                }
                HorizontalDivider()
            }
        }
    }
    val remove = removing
    if (remove != null && !LocalWarehouseChecking.current) AlertDialog(onDismissRequest = { if (!busy) removing = null },
        title = { Text("Rimuovere il logo?") }, text = { Text(remove.wpText("ragione_sociale")) },
        confirmButton = { TextButton(enabled = !busy, onClick = {
            run("products-supplier-logo", buildJsonObject {
                put("id", remove.wpText("id")); put("expected_logo", remove.wpText("logo_url")); put("logo_url", "")
            }) { removing = null }
        }) { Text("Rimuovi") } }, dismissButton = { TextButton(enabled = !busy, onClick = { removing = null }) { Text("Annulla") } })
}
