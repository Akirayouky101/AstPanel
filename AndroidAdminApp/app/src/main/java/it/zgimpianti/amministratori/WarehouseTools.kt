package it.zgimpianti.amministratori

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Canvas
import android.graphics.Paint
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
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.unit.dp
import com.google.zxing.BarcodeFormat
import com.google.zxing.MultiFormatWriter
import com.google.zxing.EncodeHintType
import com.google.zxing.WriterException
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import java.io.FileOutputStream
import java.io.IOException

@Composable
internal fun WarehouseScanner(onScan: (String) -> Unit, onError: (String) -> Unit, enabled: Boolean = true) {
    val scanner = rememberLauncherForActivityResult(ScanContract()) { result ->
        result.contents?.let(onScan)
        if (result.originalIntent?.getBooleanExtra("MISSING_CAMERA_PERMISSION", false) == true) {
            onError("Permesso fotocamera non concesso. Usa lo scanner esterno o inserisci il codice.")
        }
    }
    OutlinedButton(enabled = enabled, onClick = {
        try {
            scanner.launch(ScanOptions().setDesiredBarcodeFormats(ScanOptions.ALL_CODE_TYPES)
                .setPrompt("Scansiona barcode o QR").setBeepEnabled(false).setOrientationLocked(false))
        } catch (_: android.content.ActivityNotFoundException) {
            onError("Scanner non disponibile sul dispositivo. Inserisci il codice manualmente.")
        } catch (_: SecurityException) {
            onError("Fotocamera non autorizzata. Verifica le autorizzazioni Android.")
        }
    }) { Text("Fotocamera / scanner") }
}

internal fun warehouseCodeBitmap(value: String, qr: Boolean): Bitmap {
    require(value.isNotBlank()) { "Codice da stampare obbligatorio." }
    val matrix = MultiFormatWriter().encode(value, if (qr) BarcodeFormat.QR_CODE else BarcodeFormat.CODE_128,
        if (qr) 320 else 720, if (qr) 320 else 140, mapOf(EncodeHintType.CHARACTER_SET to "UTF-8"))
    return Bitmap.createBitmap(matrix.width, matrix.height, Bitmap.Config.ARGB_8888).apply {
        setPixels(IntArray(matrix.width * matrix.height) { index ->
            if (matrix[index % matrix.width, index / matrix.width]) Color.BLACK else Color.WHITE
        }, 0, matrix.width, 0, 0, matrix.width, matrix.height)
    }
}

@Composable
internal fun WarehouseCodeImage(value: String, qr: Boolean = false) {
    val result: Pair<ImageBitmap?, String?> = remember(value, qr) {
        try { warehouseCodeBitmap(value, qr).asImageBitmap() to null }
        catch (error: IllegalArgumentException) { null to "Codice non visualizzabile: ${error.message}" }
        catch (error: WriterException) { null to "Codice non visualizzabile: ${error.message}" }
    }
    val image = result.first
    if (image != null) Image(image, if (qr) "QR $value" else "Barcode $value",
        Modifier.fillMaxWidth().height(if (qr) 180.dp else 80.dp))
    else AdminFeedback(result.second ?: "Codice non visualizzabile.")
}

internal fun warehousePrint(context: Context, title: String, lines: List<String>, codes: List<Pair<String, Boolean>> = emptyList()) {
    val manager = context.getSystemService(PrintManager::class.java)
        ?: throw IOException("Servizio stampa Android non disponibile.")
    manager.print(title, object : PrintDocumentAdapter() {
        override fun onLayout(oldAttributes: PrintAttributes?, newAttributes: PrintAttributes?,
            cancellationSignal: CancellationSignal, callback: LayoutResultCallback, extras: Bundle?) {
            if (cancellationSignal.isCanceled) callback.onLayoutCancelled()
            else callback.onLayoutFinished(PrintDocumentInfo.Builder("$title.pdf")
                .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT).build(), true)
        }

        override fun onWrite(pages: Array<out PageRange>, destination: ParcelFileDescriptor,
            cancellationSignal: CancellationSignal, callback: WriteResultCallback) {
            val document = PdfDocument()
            var activePage: PdfDocument.Page? = null
            try {
                if (cancellationSignal.isCanceled) { callback.onWriteCancelled(); return }
                var index = 0
                fun beginPage(): Canvas {
                    if (pages.none { index in it.start..it.end }) return Canvas()
                    val next = document.startPage(PdfDocument.PageInfo.Builder(595, 842, index + 1).create())
                    activePage = next
                    return next.canvas
                }
                var canvas = beginPage()
                var y = 44f
                val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = 11f; color = Color.BLACK }
                fun nextPage() {
                    activePage?.let(document::finishPage)
                    activePage = null
                    index++
                    canvas = beginPage()
                    y = 44f
                }
                fun drawLine(text: String) {
                    if (y > 790f) nextPage()
                    canvas.drawText(text, 32f, y, paint)
                    y += 17f
                }
                paint.isFakeBoldText = true
                drawLine(title)
                paint.isFakeBoldText = false
                for (line in lines) {
                    var remaining = line.replace("\n", " ")
                    if (remaining.isEmpty()) drawLine("")
                    while (remaining.isNotEmpty()) {
                        if (cancellationSignal.isCanceled) {
                            activePage?.let(document::finishPage)
                            activePage = null
                            callback.onWriteCancelled()
                            return
                        }
                        var count = paint.breakText(remaining, true, 531f, null).coerceAtLeast(1)
                        if (count < remaining.length) {
                            val word = remaining.lastIndexOf(' ', count - 1)
                            if (word > 0) count = word
                        }
                        drawLine(remaining.take(count))
                        remaining = remaining.drop(count).trimStart()
                    }
                }
                for ((value, qr) in codes) {
                    val height = if (qr) 170f else 100f
                    if (y + height + 24f > 790f) nextPage()
                    val bitmap = warehouseCodeBitmap(value, qr)
                    canvas.drawBitmap(bitmap, null, android.graphics.RectF(32f, y, if (qr) 202f else 563f, y + height), paint)
                    bitmap.recycle()
                    y += height + 17f
                    drawLine(value)
                }
                activePage?.let(document::finishPage)
                activePage = null
                FileOutputStream(destination.fileDescriptor).use { document.writeTo(it) }
                if (cancellationSignal.isCanceled) callback.onWriteCancelled()
                else callback.onWriteFinished(pages.filter { it.start <= index }.toTypedArray())
            } catch (error: IOException) {
                callback.onWriteFailed("Stampa non riuscita: ${error.message}")
            } catch (error: IllegalArgumentException) {
                callback.onWriteFailed("Codice non stampabile: ${error.message}")
            } catch (error: WriterException) {
                callback.onWriteFailed("Codice non stampabile: ${error.message}")
            } finally {
                activePage?.let(document::finishPage)
                document.close()
            }
        }
    }, PrintAttributes.Builder().setMediaSize(PrintAttributes.MediaSize.ISO_A4).build())
}
