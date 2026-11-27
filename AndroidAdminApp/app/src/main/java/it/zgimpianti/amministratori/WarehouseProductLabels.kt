package it.zgimpianti.amministratori

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.pdf.PdfDocument
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.FileOutputStream
import java.io.IOException

internal data class WarehouseProductLabel(val name: String, val code: String, val barcode: String)
internal fun wpLabelGrid(format: String): Pair<Int, Int> = when (format) { "singola" -> 1 to 1; "3x5" -> 3 to 5; "4x8" -> 4 to 8; else -> 2 to 4 }
internal fun wpLabelPages(count: Int, copies: Int, format: String): Int {
    val (columns, rows) = wpLabelGrid(format)
    return (count * copies + columns * rows - 1) / (columns * rows)
}

@Composable
internal fun WarehouseProductLabels(products: List<WarehouseProduct>, busy: Boolean, dismiss: () -> Unit) {
    var format by remember { mutableStateOf("2x4") }
    var type by remember { mutableStateOf("barcode") }
    var copies by remember { mutableStateOf("1") }
    var selectedCode by remember { mutableStateOf(products.singleOrNull()?.barcode.orEmpty()) }
    var error by remember { mutableStateOf<String?>(null) }
    var exporting by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val labels = products.map { WarehouseProductLabel(it.name, it.code, if (products.size == 1) selectedCode else it.barcode) }
    val invalidCode = remember(labels, type) {
        labels.firstNotNullOfOrNull { label ->
            runCatching {
                if (type != "qr") warehouseCodeBitmap(label.barcode, false).recycle()
                if (type != "barcode") warehouseCodeBitmap(label.barcode, true).recycle()
            }.exceptionOrNull()?.let { "${label.name}: ${it.message ?: "Codice non stampabile"}" }
        }
    }
    val exportImage = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("image/png")) { uri ->
        if (uri != null && labels.size == 1) scope.launch {
            exporting = true
            runCatching {
                withContext(Dispatchers.IO) {
                    val bitmap = Bitmap.createBitmap(1400, 1000, Bitmap.Config.ARGB_8888)
                    try {
                        val canvas = Canvas(bitmap)
                        canvas.drawColor(Color.WHITE)
                        drawWarehouseProductLabel(canvas, RectF(0f, 0f, 1400f, 1000f), labels.single(), type)
                        context.contentResolver.openOutputStream(uri)?.use { check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
                            ?: error("Destinazione non disponibile.")
                    } finally { bitmap.recycle() }
                }
            }.onFailure { error = "Esportazione non riuscita: ${it.message}" }
            exporting = false
        }
    }
    AdminFormDialog("Barcode, QR ed etichette", "${products.size} prodotti selezionati", busy || exporting, dismiss) {
        LazyColumn(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
          item {
           Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            WarehouseProductChoice("Formato A4", format, listOf("singola" to "Singola", "2x4" to "2×4 (8)", "3x5" to "3×5 (15)", "4x8" to "4×8 (32)")) { format = it }
            WarehouseProductChoice("Codice", type, listOf("barcode" to "Barcode", "qr" to "QR", "entrambi" to "QR + Barcode")) { type = it }
            OutlinedTextField(copies, { copies = it }, label = { Text("Copie per prodotto (1–50)") }, enabled = !busy && !exporting)
            if (products.size == 1) WarehouseProductChoice("Valore", selectedCode,
                (listOf(products.single().barcode) + products.single().aliases).distinct().map { it to it }) { selectedCode = it }
            val amount = copies.toIntOrNull()?.takeIf { it in 1..50 }
            if (amount != null) Text("${wpLabelPages(products.size, amount, format)} pagine A4 · ${products.size * amount} etichette")
            invalidCode?.let { Text(it, color = AdminColors.Error) }
            error?.let { Text(it, color = AdminColors.Error) }
            Button(enabled = !busy && !exporting && amount != null && products.isNotEmpty() && invalidCode == null, onClick = {
                runCatching { warehouseProductPrintLabels(context, labels, amount ?: 1, format, type) }
                    .onFailure { error = "Stampa non riuscita: ${it.message}" }
            }) { Text("Stampa etichette / Salva PDF") }
            if (products.size == 1) {
                OutlinedButton(enabled = !busy && !exporting && invalidCode == null, onClick = { exportImage.launch("etichetta-prodotto.png") }) { Text("Salva immagine PNG") }
                OutlinedButton(enabled = !busy && invalidCode == null, onClick = {
                    runCatching { warehousePrint(context, products.single().name, listOf(products.single().code),
                        buildList { if (type != "qr") add(selectedCode to false); if (type != "barcode") add(selectedCode to true) }) }
                        .onFailure { error = it.message }
                }) { Text("Stampa codice singolo") }
            }
            Text("Anteprima", fontWeight = FontWeight.Bold)
           }
          }
          itemsIndexed(labels, key = { index, _ -> index }) { _, label ->
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(label.name, fontWeight = FontWeight.Bold)
                Text(label.code)
                if (invalidCode == null) {
                    if (type != "barcode") WarehouseCodeImage(label.barcode, qr = true)
                    if (type != "qr") WarehouseCodeImage(label.barcode)
                }
                Text(label.barcode)
                HorizontalDivider()
            }
          }
        }
    }
}

private fun drawWarehouseProductLabel(canvas: Canvas, rect: RectF, label: WarehouseProductLabel, type: String) {
    val border = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; color = Color.LTGRAY; strokeWidth = 0.4f }
    canvas.drawRect(rect, border)
    val inset = rect.width() * 0.05f
    val width = rect.width() - inset * 2
    val textSize = minOf(11f * rect.width() / 250f, rect.height() / 12).coerceAtLeast(5f)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK; this.textSize = textSize; textAlign = Paint.Align.CENTER }
    val top = rect.top + inset
    val codeHeight = rect.height() * if (type == "entrambi") 0.46f else 0.62f
    if (type != "barcode") {
        val side = minOf(codeHeight, width)
        val bitmap = warehouseCodeBitmap(label.barcode, true)
        canvas.drawBitmap(bitmap, null, RectF(rect.centerX() - side / 2, top, rect.centerX() + side / 2, top + side), null)
        bitmap.recycle()
    }
    var textTop = top + codeHeight
    if (type != "qr") {
        val bitmap = warehouseCodeBitmap(label.barcode, false)
        val barcodeTop = if (type == "entrambi") top + codeHeight else top
        val height = if (type == "entrambi") rect.height() * 0.18f else codeHeight
        canvas.drawBitmap(bitmap, null, RectF(rect.left + inset, barcodeTop, rect.right - inset, barcodeTop + height), null)
        bitmap.recycle()
        textTop = barcodeTop + height
    }
    val lines = listOf(label.name, label.code, label.barcode)
    lines.forEachIndexed { index, text ->
        paint.isFakeBoldText = index == 0
        val limit = paint.breakText(text, true, width, null)
        val shown = if (limit < text.length && limit > 1) text.take(limit - 1) + "…" else text.take(limit)
        canvas.drawText(shown, rect.centerX(), textTop + textSize * (index + 1.4f), paint)
    }
}

internal fun warehouseProductPrintLabels(context: Context, labels: List<WarehouseProductLabel>, copies: Int, format: String, type: String) {
    require(copies in 1..50 && labels.isNotEmpty()) { "Selezione etichette non valida." }
    val (columns, rows) = wpLabelGrid(format)
    val all = labels.flatMap { label -> List(copies) { label } }
    val chunks = all.chunked(columns * rows)
    val manager = context.getSystemService(PrintManager::class.java) ?: throw IOException("Servizio stampa non disponibile.")
    manager.print("Etichette prodotti", object : PrintDocumentAdapter() {
        override fun onLayout(oldAttributes: PrintAttributes?, newAttributes: PrintAttributes?, cancellationSignal: CancellationSignal,
            callback: LayoutResultCallback, extras: Bundle?) {
            if (cancellationSignal.isCanceled) callback.onLayoutCancelled()
            else callback.onLayoutFinished(PrintDocumentInfo.Builder("etichette-prodotti.pdf")
                .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT).setPageCount(chunks.size).build(), true)
        }
        override fun onWrite(pages: Array<out PageRange>, destination: ParcelFileDescriptor, cancellationSignal: CancellationSignal, callback: WriteResultCallback) {
            val document = PdfDocument()
            try {
                val written = mutableListOf<PageRange>()
                for ((pageIndex, pageLabels) in chunks.withIndex()) {
                    if (cancellationSignal.isCanceled) { callback.onWriteCancelled(); return }
                    if (pages.none { pageIndex in it.start..it.end }) continue
                    val page = document.startPage(PdfDocument.PageInfo.Builder(595, 842, pageIndex + 1).create())
                    val width = 555f / columns
                    val height = 802f / rows
                    pageLabels.forEachIndexed { index, label ->
                        val x = 20 + index % columns * width
                        val y = 20 + index / columns * height
                        drawWarehouseProductLabel(page.canvas, RectF(x, y, x + width, y + height), label, type)
                    }
                    document.finishPage(page)
                    written += PageRange(pageIndex, pageIndex)
                }
                FileOutputStream(destination.fileDescriptor).use { document.writeTo(it) }
                if (cancellationSignal.isCanceled) callback.onWriteCancelled() else callback.onWriteFinished(written.toTypedArray())
            } catch (error: Exception) {
                callback.onWriteFailed("Stampa etichette non riuscita: ${error.message}")
            } finally { document.close() }
        }
    }, PrintAttributes.Builder().setMediaSize(PrintAttributes.MediaSize.ISO_A4).setMinMargins(PrintAttributes.Margins.NO_MARGINS).build())
}
