package it.zgimpianti.amministratori

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.horizontalScroll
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
import java.io.ByteArrayOutputStream
import java.util.UUID

internal val warehouseProductCategories = listOf("Componentistica", "Materiali", "Accessori", "Antifurto", "Antintrusione",
    "Antincendio", "Automazione", "Citofonia", "Climatizzazione", "Elettrico", "Manodopera", "Nebbiogeno", "Servizi", "SIM", "UPS", "Vestiario", "Videosorveglianza")

@Composable
internal fun WarehouseProductForm(
    product: WarehouseProduct?,
    suppliers: List<JsonObject>,
    mode: String,
    scannedBarcode: String,
    busy: Boolean,
    dismiss: () -> Unit,
    run: (String, JsonObject, (JsonObject) -> Unit) -> Unit,
    done: () -> Unit
) {
    val editing = mode == "edit"
    val addingSize = mode == "size"
    var draft by remember {
        mutableStateOf(when {
            addingSize && product != null -> WarehouseProductDraft.from(product).copy(
                name = wpBaseName(product.name),
                code = "", barcode = "", aliases = "", minimum = "0", serial = false)
            editing && product != null -> WarehouseProductDraft.from(product).let {
                if (product.category == "Vestiario") it.copy(name = wpBaseName(product.name)) else it
            }
            else -> WarehouseProductDraft(barcode = scannedBarcode)
        })
    }
    var newSize by remember { mutableStateOf("") }
    var editingSize by remember { mutableStateOf(product?.let { wpSize(it.name) }.orEmpty()) }
    var supplierSearch by remember { mutableStateOf("") }
    var choosingSupplier by remember { mutableStateOf(false) }
    var creatingSupplier by remember { mutableStateOf(false) }
    var localBusy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val disabled = busy || localBusy
    val imagePicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null && !disabled) scope.launch {
            localBusy = true
            error = null
            val result = runCatching { withContext(Dispatchers.IO) { warehouseProductJpeg(context, uri) } }
            localBusy = false
            result.onSuccess { bytes ->
                run("products-photo-upload", buildJsonObject { put("base64", Base64.encodeToString(bytes, Base64.NO_WRAP)) }) {
                    draft = draft.copy(photo = it.wpText("photo_url"))
                }
            }.onFailure { error = it.message ?: "Impossibile leggere la foto selezionata." }
        }
    }
    AdminFormDialog(when { editing -> "Modifica prodotto"; addingSize -> "Aggiungi taglia"; else -> "Nuovo prodotto" },
        "Prezzi esenti IVA · quantità fisiche intere", disabled, dismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (addingSize) WarehouseProductField("Nuova taglia", newSize, !disabled) { newSize = it }
            WarehouseProductField("Nome prodotto *", draft.name, !disabled) { draft = draft.copy(name = it) }
            if (editing && draft.category == "Vestiario") WarehouseProductField("Taglia", editingSize, !disabled) { editingSize = it }
            WarehouseProductField("Descrizione", draft.description, !disabled) { draft = draft.copy(description = it) }
            if (!addingSize) WarehouseProductChoice("Categoria", draft.category,
                (warehouseProductCategories + draft.category).distinct().map { it to it }) {
                if (!disabled) draft = draft.copy(category = it, variants = if (it == "Vestiario") draft.variants else emptyList())
            }
            WarehouseProductField("Codice prodotto", draft.code, !disabled) { draft = draft.copy(code = it) }
            WarehouseProductField("Barcode principale (vuoto = automatico)", draft.barcode, !disabled) { draft = draft.copy(barcode = it) }
            WarehouseScanner(onScan = { if (!disabled) draft = draft.copy(barcode = it) }, onError = { error = it }, enabled = !disabled)
            WarehouseProductField("Barcode secondari (uno per riga)", draft.aliases, !disabled, singleLine = false) { draft = draft.copy(aliases = it) }
            Text("Scansione secondario:")
            WarehouseScanner(onScan = { if (!disabled) draft = draft.copy(aliases = (draft.aliasList() + it).joinToString("\n")) }, onError = { error = it }, enabled = !disabled)
            WarehouseProductField("Unità di misura * (pz, mt, kg, lt, conf…)", draft.unit, !disabled) { draft = draft.copy(unit = it) }
            WarehouseProductField("Prezzo acquisto €", draft.price, !disabled) { draft = draft.copy(price = it) }
            WarehouseProductField("Scorta minima (quantità libera)", draft.minimum, !disabled) { draft = draft.copy(minimum = it) }
            if (!editing && (draft.category != "Vestiario" || addingSize))
                WarehouseProductField("Giacenza iniziale intera", draft.initialStock, !disabled) { draft = draft.copy(initialStock = it) }
            if (editing) Text("La giacenza si modifica solo registrando carichi o scarichi, per mantenere lo storico.")
            Row { Checkbox(draft.serial, { draft = draft.copy(serial = it) }, enabled = !disabled); Text("Richiede numero seriale") }
            if (!editing && !addingSize && draft.category == "Vestiario") {
                Text("Taglie", fontWeight = FontWeight.Bold)
                Text("Ogni taglia è un prodotto autonomo nello stesso gruppo. I barcode principali possono essere condivisi nel gruppo.")
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    listOf("XS", "S", "M", "L", "XL", "XXL", "3XL").forEach { size ->
                        FilterChip(draft.variants.any { it.size == size }, enabled = !disabled,
                            onClick = {
                                draft = draft.copy(variants = if (draft.variants.any { it.size == size }) draft.variants.filterNot { it.size == size }
                                    else draft.variants + WarehouseProductVariantDraft(size))
                            }, label = { Text(size) })
                    }
                }
                draft.variants.forEachIndexed { index, variant ->
                    HorizontalDivider()
                    WarehouseProductField("Taglia ${index + 1}", variant.size, !disabled) { value ->
                        draft = draft.copy(variants = draft.variants.mapIndexed { i, row -> if (i == index) row.copy(size = value) else row })
                    }
                    WarehouseProductField("Barcode taglia ${variant.size}", variant.barcode, !disabled) { value ->
                        draft = draft.copy(variants = draft.variants.mapIndexed { i, row -> if (i == index) row.copy(barcode = value) else row })
                    }
                    WarehouseScanner(onScan = { value ->
                        if (!disabled) draft = draft.copy(variants = draft.variants.mapIndexed { i, row -> if (i == index) row.copy(barcode = value) else row })
                    }, onError = { error = it }, enabled = !disabled)
                    WarehouseProductField("Giacenza taglia ${variant.size}", variant.stock, !disabled) { value ->
                        draft = draft.copy(variants = draft.variants.mapIndexed { i, row -> if (i == index) row.copy(stock = value) else row })
                    }
                    TextButton(enabled = !disabled, onClick = { draft = draft.copy(variants = draft.variants.filterIndexed { i, _ -> i != index }) }) { Text("Rimuovi taglia") }
                }
                OutlinedButton(enabled = !disabled && draft.variants.size < 100, onClick = { draft = draft.copy(variants = draft.variants + WarehouseProductVariantDraft()) }) { Text("Aggiungi taglia personalizzata") }
                if (draft.aliasList().isNotEmpty()) Text("Per più taglie, lascia vuoti i barcode secondari e aggiungili dopo alla singola taglia.", color = AdminColors.Error)
            }
            HorizontalDivider()
            Text("Fornitori, prezzi e codici", fontWeight = FontWeight.Bold)
            draft.suppliers.forEachIndexed { index, link ->
                Text(suppliers.find { it.wpText("id") == link.id }?.wpText("ragione_sociale") ?: link.id, fontWeight = FontWeight.Bold)
                Row {
                    RadioButton(link.primary, enabled = !disabled, onClick = {
                        draft = draft.copy(suppliers = draft.suppliers.map { it.copy(primary = it.id == link.id) })
                    })
                    Text("Principale")
                }
                WarehouseProductField("Prezzo acquisto fornitore €", link.price, !disabled) { value ->
                    draft = draft.copy(suppliers = draft.suppliers.mapIndexed { i, row -> if (i == index) row.copy(price = value) else row })
                }
                WarehouseProductField("Codice articolo del fornitore", link.code, !disabled) { value ->
                    draft = draft.copy(suppliers = draft.suppliers.mapIndexed { i, row -> if (i == index) row.copy(code = value) else row })
                }
                TextButton(enabled = !disabled, onClick = {
                    val remaining = draft.suppliers.filterNot { it.id == link.id }
                    draft = draft.copy(suppliers = if (link.primary) remaining.mapIndexed { i, row -> row.copy(primary = i == 0) } else remaining)
                }) { Text("Rimuovi fornitore") }
                HorizontalDivider()
            }
            Text("Il prezzo del fornitore principale diventa il prezzo acquisto del prodotto.", style = MaterialTheme.typography.bodySmall)
            OutlinedButton(enabled = !disabled && draft.suppliers.size < 100, onClick = { choosingSupplier = !choosingSupplier }) { Text("Associa fornitore dalla rubrica") }
            if (choosingSupplier) {
                WarehouseProductField("Cerca fornitore (nome o codice)", supplierSearch, !disabled) { supplierSearch = it }
                val choices = suppliers.filter {
                    it.wpText("attivo") != "false" &&
                    draft.suppliers.none { link -> link.id == it.wpText("id") } &&
                        (supplierSearch.isBlank() || "${it.wpText("ragione_sociale")} ${it.wpText("codice_fornitore")}".contains(supplierSearch, true))
                }
                if (choices.isEmpty()) Text("Nessun fornitore disponibile. Gestire la rubrica nella sezione Fornitori.")
                choices.forEach { row -> TextButton(enabled = !disabled, onClick = {
                    draft = draft.copy(suppliers = draft.suppliers + WarehouseProductSupplierDraft(row.wpText("id"),
                        price = if (draft.suppliers.isEmpty()) draft.price else "0", primary = draft.suppliers.isEmpty()))
                    choosingSupplier = false; supplierSearch = ""
                }) { Text("${row.wpText("ragione_sociale")} · ${row.wpText("codice_fornitore")}") } }
                TextButton(enabled = !disabled, onClick = { creatingSupplier = true }) { Text("Nuovo fornitore nella rubrica") }
            }
            HorizontalDivider()
            Text("Foto prodotto", fontWeight = FontWeight.Bold)
            if (draft.photo.isNotBlank()) AsyncImage(draft.photo, "Foto prodotto", Modifier.fillMaxWidth().height(160.dp))
            WarehouseProductField("URL foto HTTPS", draft.photo, !disabled) { draft = draft.copy(photo = it) }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(enabled = !disabled, onClick = { imagePicker.launch("image/*") }) { Text("Carica foto") }
                TextButton(enabled = !disabled && draft.photo.isNotBlank(), onClick = { draft = draft.copy(photo = "") }) { Text("Rimuovi foto") }
            }
            if (localBusy) LinearProgressIndicator(Modifier.fillMaxWidth())
            error?.let { Text(it, color = AdminColors.Error) }
            Button(enabled = !disabled, modifier = Modifier.fillMaxWidth(), onClick = {
                error = draft.error(editing, addingSize)
                if (addingSize && newSize.isBlank()) error = "Inserire la nuova taglia."
                if (!editing && !addingSize && draft.variants.isNotEmpty() && draft.aliasList().isNotEmpty())
                    error = "Associare i barcode secondari alle singole taglie dopo la creazione."
                if (error == null) {
                    val finalDraft = when {
                        addingSize -> draft.copy(name = "${wpBaseName(draft.name.trim())} - Tg. ${newSize.trim()}")
                        editing && draft.category == "Vestiario" && editingSize.isNotBlank() ->
                            draft.copy(name = "${wpBaseName(draft.name.trim())} - Tg. ${editingSize.trim()}")
                        else -> draft
                    }
                    run("products-save", buildJsonObject {
                        put("product", finalDraft.payload()); put("initial_stock", wpInteger(draft.initialStock) ?: 0)
                        if (editing && product != null) { put("id", product.id); put("expected", product.expected) }
                        if (addingSize && product != null) {
                            put("source_id", product.id); put("expected", product.expected)
                            put("group_id", product.raw.wpText("gruppo_taglia_id").ifBlank { UUID.randomUUID().toString() })
                        }
                        if (!editing && !addingSize) put("variants", draft.variantPayload())
                    }) { done() }
                }
            }) { Text(if (editing) "Salva modifiche" else if (addingSize) "Aggiungi taglia" else "Crea prodotto") }
        }
    }
    if (creatingSupplier) WarehouseProductSupplierCreate(disabled, { creatingSupplier = false }, run) { supplier ->
        draft = draft.copy(suppliers = draft.suppliers + WarehouseProductSupplierDraft(supplier.wpText("id"),
            price = if (draft.suppliers.isEmpty()) draft.price else "0", primary = draft.suppliers.isEmpty()))
        creatingSupplier = false
        choosingSupplier = false
    }
}

@Composable
private fun WarehouseProductField(label: String, value: String, enabled: Boolean, singleLine: Boolean = true, change: (String) -> Unit) {
    OutlinedTextField(value, change, Modifier.fillMaxWidth(), enabled = enabled, label = { Text(label) }, singleLine = singleLine)
}

internal fun warehouseProductJpeg(context: Context, uri: Uri): ByteArray {
    val resolver = context.contentResolver
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) } ?: error("Foto non leggibile.")
    require(bounds.outWidth > 0 && bounds.outHeight > 0) { "Formato immagine non supportato." }
    var sample = 1
    while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 2048) sample *= 2
    val options = BitmapFactory.Options().apply { inSampleSize = sample }
    var bitmap = resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) } ?: error("Decodifica foto non riuscita.")
    try {
        val orientation = resolver.openInputStream(uri)?.use { ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL) }
        val matrix = Matrix().apply {
            when (orientation) {
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> postScale(-1f, 1f)
                ExifInterface.ORIENTATION_ROTATE_180 -> postRotate(180f)
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> postScale(1f, -1f)
                ExifInterface.ORIENTATION_TRANSPOSE -> { postRotate(90f); postScale(-1f, 1f) }
                ExifInterface.ORIENTATION_ROTATE_90 -> postRotate(90f)
                ExifInterface.ORIENTATION_TRANSVERSE -> { postRotate(270f); postScale(-1f, 1f) }
                ExifInterface.ORIENTATION_ROTATE_270 -> postRotate(270f)
            }
        }
        if (!matrix.isIdentity) {
            val transformed = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
            if (transformed !== bitmap) { bitmap.recycle(); bitmap = transformed }
        }
        return ByteArrayOutputStream().use { output ->
            check(bitmap.compress(Bitmap.CompressFormat.JPEG, 85, output)) { "Compressione foto non riuscita." }
            output.toByteArray().also { require(it.size <= 4 * 1024 * 1024) { "Foto troppo grande (massimo 4 MB)." } }
        }
    } finally { bitmap.recycle() }
}
