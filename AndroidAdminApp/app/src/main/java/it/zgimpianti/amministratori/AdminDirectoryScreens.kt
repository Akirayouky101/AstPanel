package it.zgimpianti.amministratori

import android.graphics.BitmapFactory
import android.location.Geocoder
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Search
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import org.osmdroid.events.MapEventsReceiver
import org.osmdroid.tileprovider.tilesource.TileSourceFactory
import org.osmdroid.util.GeoPoint
import org.osmdroid.views.MapView
import org.osmdroid.views.overlay.MapEventsOverlay
import org.osmdroid.views.overlay.Marker
import java.io.IOException
import java.util.Locale

@Composable
fun DirectoryScreen(state: AdminState, onRefresh: (DirectoryKind) -> Unit, onEdit: (JsonObject?) -> Unit) {
    val kind = state.directoryKind
    var query by rememberSaveable(kind) { mutableStateOf("") }
    var category by rememberSaveable(kind) { mutableStateOf("") }
    var status by rememberSaveable(kind) { mutableStateOf("") }
    val rows = remember(state.directoryRecords, query, category, status, kind) {
        filterDirectory(state.directoryRecords, query, category, status, kind)
    }
    val categories = if (kind == DirectoryKind.CLIENTS) clientTypes else state.directoryRecords
        .map { it.text("categoria") }.filter { it.isNotBlank() }.distinct().sorted()
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(horizontal = 20.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            AdminHeading(kind.title, if (kind == DirectoryKind.CLIENTS) "Contatti, sedi e riferimenti" else "Anagrafiche, contatti e prodotti")
            if (kind == DirectoryKind.CLIENTS) {
                val records = state.directoryRecords
                Text("${records.size} totali - ${records.count { it.text("tipo_cliente") == "privato" }} privati")
                Text("${records.count { it.text("tipo_cliente") in listOf("azienda", "associazione", "condominio", "comune") }} aziende / enti - ${records.count { it.text("tipo_cliente") == "struttura" }} strutture")
                Text("Lavorazioni attive: ${state.activeTasks ?: "Non disponibile"}")
            } else {
                val records = state.directoryRecords
                val average = if (records.isEmpty()) 0 else kotlin.math.round(records.sumOf { it.number("giorni_consegna") ?: 0.0 } / records.size).toInt()
                Text("${records.size} totali - ${records.count { it.flag("attivo") }} attivi - ${categories.size} categorie")
                Text("Consegna media: $average giorni")
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { onEdit(null) }, enabled = !state.busy) { Text("Nuovo ${kind.singular}") }
                OutlinedButton(onClick = { onRefresh(kind) }, enabled = !state.busy) { Text("Aggiorna") }
            }
        }
        item {
            OutlinedTextField(query, { query = it }, label = { Text("Cerca nome, contatti o codice") },
                leadingIcon = { Icon(Icons.Default.Search, null) }, shape = RoundedCornerShape(14.dp),
                modifier = Modifier.fillMaxWidth(), singleLine = true)
            ChoiceField(if (kind == DirectoryKind.CLIENTS) "Tipo" else "Categoria", category,
                listOf("") + categories, !state.busy) { category = it }
            if (kind == DirectoryKind.SUPPLIERS) ChoiceField("Stato", status, listOf("", "attivo", "inattivo"), !state.busy) { status = it }
            TextButton(onClick = { query = ""; category = ""; status = "" }) { Text("Azzera filtri") }
            Text("${rows.size} risultati", style = MaterialTheme.typography.labelLarge)
        }
        if (rows.isEmpty()) item { AdminFeedback("Nessuna anagrafica trovata.", error = false) }
        items(rows, key = { it.text("id") }) { record ->
            Card(onClick = { onEdit(record) }, enabled = !state.busy, modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(16.dp), colors = CardDefaults.cardColors(containerColor = Color.White),
                border = BorderStroke(1.dp, AdminColors.Line)) {
                Row(Modifier.padding(16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (kind == DirectoryKind.SUPPLIERS && record.text("logo_url").isNotBlank()) SupplierLogoImage(record.text("logo_url"))
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(record.displayName(), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                        Text(if (kind == DirectoryKind.CLIENTS) record.text("tipo_cliente")
                            else "${record.text("categoria")} - ${if (record.flag("attivo")) "Attivo" else "Inattivo"}")
                        for (key in listOf("codice_fornitore", "email", "telefono", "citta", "settore")) {
                            if (record.text(key).isNotBlank()) Text(record.text(key), style = MaterialTheme.typography.bodyMedium)
                        }
                        if (kind == DirectoryKind.SUPPLIERS) Text("Consegna: ${record.text("giorni_consegna")} giorni")
                    }
                }
            }
        }
    }
}

@Composable
private fun SupplierLogoImage(data: Any) {
    var failed by remember(data) { mutableStateOf(false) }
    Column {
        AsyncImage(data, "Logo fornitore", modifier = Modifier.size(72.dp), contentScale = ContentScale.Fit,
            onError = { failed = true }, onSuccess = { failed = false })
        if (failed) Text("Logo non disponibile", style = MaterialTheme.typography.labelSmall)
    }
}

@Composable
fun DirectoryFormScreen(state: AdminState, model: AdminViewModel) {
    val context = LocalContext.current
    val kind = state.directoryKind
    val draft = state.directoryDraft
    var confirmDelete by remember { mutableStateOf(false) }
    val logoPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) model.selectLogo {
            withContext(Dispatchers.IO) {
                val type = context.contentResolver.getType(uri)
                require(type in listOf("image/jpeg", "image/png", "image/webp")) { "Scegliere un logo JPEG, PNG o WebP." }
                val bytes = context.contentResolver.openInputStream(uri)?.use { stream ->
                    val buffer = ByteArray(2 * 1024 * 1024 + 1)
                    var size = 0
                    while (size < buffer.size) {
                        val read = stream.read(buffer, size, buffer.size - size)
                        if (read < 0) break
                        size += read
                    }
                    buffer.copyOf(size)
                }
                    ?: throw IOException("Impossibile leggere il logo.")
                require(bytes.isNotEmpty() && bytes.size <= 2 * 1024 * 1024) { "Il logo deve avere dimensione massima di 2 MB." }
                val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
                require(options.outWidth in 1..8192 && options.outHeight in 1..8192) { "Immagine non valida o troppo grande (massimo 8192 pixel per lato)." }
                SupplierLogo(Base64.encodeToString(bytes, Base64.NO_WRAP), requireNotNull(type))
            }
        }
    }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).imePadding().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (kind == DirectoryKind.CLIENTS) {
            ChoiceField("Tipo cliente", draft.text("tipo_cliente"), clientTypes, !state.busy) { model.updateDirectoryField("tipo_cliente", it) }
            ClientRelationship(state, model)
        } else {
            AccessSwitch("Fornitore attivo", draft.flag("attivo"), !state.busy, model::setSupplierActive)
            Text("Logo", style = MaterialTheme.typography.titleMedium)
            if (!state.removeSupplierLogo) {
                val selected = state.supplierLogo
                if (selected != null) SupplierLogoImage(Base64.decode(selected.base64, Base64.DEFAULT))
                else if (draft.text("logo_url").isNotBlank()) SupplierLogoImage(draft.text("logo_url"))
            }
            OutlinedButton(onClick = { logoPicker.launch(arrayOf("image/jpeg", "image/png", "image/webp")) }, enabled = !state.busy) { Text("Scegli logo (max 2 MB)") }
            if (state.supplierLogo != null || draft.text("logo_url").isNotBlank())
                TextButton(onClick = model::removeLogo, enabled = !state.busy && !state.removeSupplierLogo) { Text("Rimuovi logo") }
            if (state.removeSupplierLogo) Text("Il logo verra rimosso al salvataggio.")
        }
        val fields = if (kind == DirectoryKind.CLIENTS) visibleClientFields(draft) else supplierFields
        fields.groupBy { it.group }.forEach { (group, grouped) ->
            HorizontalDivider()
            Text(group, style = MaterialTheme.typography.titleMedium)
            if (group == "Sede legale / amministrativa") {
                AccessSwitch("Coincide con la sede operativa", state.sameLegalAddress, !state.busy, model::sameLegalAddress)
            }
            grouped.forEach { field ->
                val enabled = !state.busy && !(group == "Sede legale / amministrativa" && state.sameLegalAddress)
                OutlinedTextField(draft.text(field.key), { model.updateDirectoryField(field.key, it) },
                    label = { Text(field.label) }, enabled = enabled, modifier = Modifier.fillMaxWidth(),
                    minLines = if (field.key == "note") 3 else 1,
                    keyboardOptions = KeyboardOptions(keyboardType = when (field.type) {
                        DirectoryFieldType.EMAIL -> KeyboardType.Email
                        DirectoryFieldType.PHONE -> KeyboardType.Phone
                        DirectoryFieldType.DECIMAL -> KeyboardType.Decimal
                        DirectoryFieldType.INTEGER -> KeyboardType.Number
                        else -> KeyboardType.Text
                    }))
            }
            if (group == "Sede operativa") {
                OutlinedButton(onClick = {
                    model.searchAddress { query ->
                        withContext(Dispatchers.IO) {
                            if (!Geocoder.isPresent()) throw IllegalArgumentException("Ricerca indirizzi non disponibile su questo dispositivo. Usare la mappa o le coordinate.")
                            @Suppress("DEPRECATION")
                            val addresses = Geocoder(context, Locale.ITALY).getFromLocationName(query, 5).orEmpty()
                            addresses.map { address ->
                                AddressCandidate(address.getAddressLine(0).orEmpty(), address.latitude, address.longitude,
                                    listOfNotNull(address.thoroughfare, address.subThoroughfare).joinToString(" ").ifBlank { query },
                                    address.locality.orEmpty(),
                                    address.subAdminArea?.takeIf { it.length == 2 }?.uppercase(Locale.ITALY).orEmpty(),
                                    address.postalCode.orEmpty())
                            }
                        }
                    }
                }, enabled = !state.busy, modifier = Modifier.fillMaxWidth()) { Text("Cerca indirizzo sulla mappa") }
            }
            if (group == "Posizione") {
                Text("Tocca la mappa o trascina il segnaposto. Le coordinate sono modificabili anche senza mappa.",
                    style = MaterialTheme.typography.bodySmall)
                ClientPositionMap(draft.number("latitudine"), draft.number("longitudine"), !state.busy, model::setCoordinates)
                TextButton(onClick = {
                    model.updateDirectoryField("latitudine", "")
                    model.updateDirectoryField("longitudine", "")
                }, enabled = !state.busy) { Text("Cancella posizione") }
            }
        }
        Button(onClick = model::saveDirectory, enabled = !state.busy, shape = RoundedCornerShape(14.dp),
            modifier = Modifier.fillMaxWidth().height(56.dp)) { Text("Salva ${kind.singular}") }
        if (state.directoryEditingId != null) {
            if (kind == DirectoryKind.SUPPLIERS) OutlinedButton(onClick = model::openSupplierProducts, enabled = !state.busy,
                modifier = Modifier.fillMaxWidth()) { Text("Prodotti associati") }
            Text("Creato: ${draft.text("created_at")}", style = MaterialTheme.typography.bodySmall)
            Text("Aggiornato: ${draft.text("updated_at")}", style = MaterialTheme.typography.bodySmall)
            OutlinedButton(onClick = { confirmDelete = true }, enabled = !state.busy, modifier = Modifier.fillMaxWidth()) {
                Text("Elimina ${kind.singular}", color = MaterialTheme.colorScheme.error)
            }
        }
    }
    if (confirmDelete) AlertDialog(
        onDismissRequest = { confirmDelete = false },
        title = { Text("Eliminare ${draft.displayName()}?") },
        text = { Text("Operazione definitiva. Eventuali collegamenti con lavorazioni, ordini o altri dati possono impedirla.") },
        confirmButton = { TextButton(onClick = { confirmDelete = false; model.deleteDirectory() }) { Text("Elimina") } },
        dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("Annulla") } }
    )
    if (state.addressCandidates.isNotEmpty()) AlertDialog(
        onDismissRequest = model::dismissAddresses,
        title = { Text("Scegli indirizzo") },
        text = {
            LazyColumn {
                items(state.addressCandidates) { candidate ->
                    TextButton(onClick = { model.selectAddress(candidate) }) { Text(candidate.label) }
                }
            }
        },
        confirmButton = { TextButton(onClick = model::dismissAddresses) { Text("Annulla") } }
    )
}

@Composable
private fun ClientRelationship(state: AdminState, model: AdminViewModel) {
    val type = state.directoryDraft.text("tipo_cliente")
    val relation = when (type) {
        "condominio" -> Triple("amministratore_id", "Amministratore", "amministratore_condominio")
        "scuola", "luogo" -> Triple("comune_id", "Comune di riferimento", "comune")
        "struttura" -> Triple("azienda_id", "Azienda di riferimento", "azienda")
        else -> return
    }
    var showPicker by remember(type) { mutableStateOf(false) }
    var search by remember(type) { mutableStateOf("") }
    val selected = state.directoryRecords.find { it.text("id") == state.directoryDraft.text(relation.first) }
    Text(relation.second, style = MaterialTheme.typography.titleMedium)
    if (selected != null) Text(selected.displayName())
    else if (state.directoryDraft.text(relation.first).isNotBlank()) Text("Collegamento: ${state.directoryDraft.text(relation.first)}")
    OutlinedButton(onClick = { search = ""; showPicker = true }, enabled = !state.busy) { Text("Seleziona ${relation.second.lowercase()}") }
    if (state.directoryDraft.text(relation.first).isNotBlank())
        TextButton(onClick = { model.linkDirectory(relation.first, null) }, enabled = !state.busy) { Text("Rimuovi collegamento") }
    Text(if (type == "struttura") "I dati amministrativi vuoti vengono compilati dall'azienda e restano modificabili."
        else "Puoi selezionare un'anagrafica oppure compilare manualmente i contatti.", style = MaterialTheme.typography.bodySmall)
    if (showPicker) AlertDialog(
        onDismissRequest = { showPicker = false },
        title = { Text(relation.second) },
        text = {
            Column {
                OutlinedTextField(search, { search = it }, label = { Text("Cerca anagrafica") }, modifier = Modifier.fillMaxWidth())
                val candidates = state.directoryRecords.filter { it.text("id") != state.directoryEditingId }
                val preferred = candidates.filter { it.text("tipo_cliente") == relation.third }
                val pool = if (type != "struttura" && preferred.isEmpty()) candidates else preferred
                val visible = pool.filter { search.isBlank() || it.displayName().contains(search, true) ||
                    it.text("email").contains(search, true) }
                LazyColumn(Modifier.heightIn(max = 320.dp)) {
                    if (visible.isEmpty()) item { Text("Nessuna anagrafica trovata.") }
                    items(visible, key = { it.text("id") }) { row ->
                        TextButton(onClick = { model.linkDirectory(relation.first, row); showPicker = false }) {
                            Text(row.displayName())
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = { showPicker = false }) { Text("Annulla") } }
    )
}

@Composable
private fun ClientPositionMap(latitude: Double?, longitude: Double?, enabled: Boolean, onSelect: (Double, Double) -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val select by rememberUpdatedState(onSelect)
    val canSelect by rememberUpdatedState(enabled)
    val map = remember {
        org.osmdroid.config.Configuration.getInstance().apply {
            userAgentValue = "${BuildConfig.APPLICATION_ID}/${BuildConfig.VERSION_NAME}"
            osmdroidBasePath = java.io.File(context.cacheDir, "maps")
            osmdroidTileCache = java.io.File(context.cacheDir, "maps/tiles")
        }
        MapView(context).apply {
            setTileSource(TileSourceFactory.MAPNIK)
            setMultiTouchControls(true)
            controller.setZoom(if (latitude != null && longitude != null) 16.0 else 5.0)
            controller.setCenter(GeoPoint(latitude ?: 42.5, longitude ?: 12.5))
            overlays.add(MapEventsOverlay(object : MapEventsReceiver {
                override fun singleTapConfirmedHelper(point: GeoPoint): Boolean {
                    if (canSelect) select(point.latitude, point.longitude)
                    return true
                }
                override fun longPressHelper(point: GeoPoint) = singleTapConfirmedHelper(point)
            }))
            setOnTouchListener { view, _ -> view.parent?.requestDisallowInterceptTouchEvent(true); false }
        }
    }
    val marker = remember(map) {
        Marker(map).apply {
            setAnchor(Marker.ANCHOR_CENTER, Marker.ANCHOR_BOTTOM)
            title = "Posizione cliente"
            setOnMarkerDragListener(object : Marker.OnMarkerDragListener {
                override fun onMarkerDrag(marker: Marker) {}
                override fun onMarkerDragStart(marker: Marker) {}
                override fun onMarkerDragEnd(marker: Marker) {
                    if (canSelect) select(marker.position.latitude, marker.position.longitude)
                }
            })
        }
    }
    DisposableEffect(map, owner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) map.onResume()
            if (event == Lifecycle.Event.ON_PAUSE) map.onPause()
        }
        owner.lifecycle.addObserver(observer)
        if (owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) map.onResume()
        onDispose { owner.lifecycle.removeObserver(observer); map.onPause(); map.onDetach() }
    }
    AndroidView(factory = { map }, modifier = Modifier.fillMaxWidth().height(280.dp), update = {
        marker.isDraggable = enabled
        if (latitude != null && longitude != null && latitude.isFinite() && longitude.isFinite() &&
            kotlin.math.abs(latitude) <= 90 && kotlin.math.abs(longitude) <= 180) {
            val point = GeoPoint(latitude, longitude)
            if (!it.overlays.contains(marker)) it.overlays.add(marker)
            if (marker.position != point) {
                marker.position = point
                it.controller.setCenter(point)
            }
        } else it.overlays.remove(marker)
        it.invalidate()
    })
    Text("© OpenStreetMap contributors - mappa online", style = MaterialTheme.typography.labelSmall)
}

@Composable
fun SupplierProductsScreen(state: AdminState, onRefresh: () -> Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    val products = state.supplierProducts.filter {
        listOf(it.nome, it.descrizione, it.codice, it.barcode, it.categoria).any { value -> value?.contains(query, true) == true }
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Text("${products.size} prodotti")
            OutlinedTextField(query, { query = it }, label = { Text("Cerca prodotto o codice") }, modifier = Modifier.fillMaxWidth())
            OutlinedButton(onClick = onRefresh, enabled = !state.busy) { Text("Aggiorna prodotti") }
        }
        if (products.isEmpty()) item { AdminFeedback("Nessun prodotto associato trovato.", error = false) }
        items(products, key = { it.id }) { product ->
            Card(Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp), colors = CardDefaults.cardColors(containerColor = Color.White),
                border = BorderStroke(1.dp, AdminColors.Line)) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(product.descrizione?.takeIf { it.isNotBlank() } ?: product.nome.orEmpty(), style = MaterialTheme.typography.titleMedium)
                    Text(if (product.principale) "Fornitore principale" else "Fornitore secondario")
                    product.codice?.let { Text("Codice: $it") }
                    product.barcode?.let { Text("Barcode: $it") }
                    product.categoria?.let { Text("Categoria: $it") }
                    Text("Disponibili: ${product.quantity ?: 0.0} ${product.unit ?: "pz"}")
                    Text("Acquisto: ${String.format(Locale.ITALY, "%.2f", product.price)} EUR")
                }
            }
        }
    }
}
