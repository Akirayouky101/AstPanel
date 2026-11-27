package it.zgimpianti.dipendenti

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import it.zgimpianti.dipendenti.data.VerificationRow
import it.zgimpianti.dipendenti.data.VerificationSheet
import org.apache.poi.hssf.usermodel.HSSFWorkbook
import org.apache.poi.ss.usermodel.DataFormatter
import org.xmlpull.v1.XmlPullParser
import org.xmlpull.v1.XmlPullParserFactory
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.Locale
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

internal data class VerificationImport(val sheetId: String?, val name: String, val rows: List<VerificationRow>)

internal object VerificationDocuments {
    const val MAX_FILE_BYTES = 10 * 1024 * 1024
    private const val MAX_EXPANDED_BYTES = 40 * 1024 * 1024

    fun parseExcel(bytes: ByteArray): List<VerificationImport> {
        require(bytes.size <= MAX_FILE_BYTES) { "File troppo grande: massimo 10 MB." }
        val books = if (bytes.take(2) == listOf(0x50.toByte(), 0x4b.toByte())) readXlsx(bytes)
        else {
            require(bytes.take(4) == listOf(0xd0.toByte(), 0xcf.toByte(), 0x11.toByte(), 0xe0.toByte())) { "Seleziona un file Excel .xlsx o .xls valido." }
            HSSFWorkbook(ByteArrayInputStream(bytes)).use { book ->
                require(book.numberOfSheets <= 100) { "Troppi fogli nel file Excel (massimo 100)." }
                val formatter = DataFormatter(Locale.ITALIAN)
                book.map { sheet ->
                    require(sheet.lastRowNum <= 20000) { "Troppe righe nel file Excel." }
                    sheet.sheetName to (0..sheet.lastRowNum).map { index ->
                        (0..5).map { column -> formatter.formatCellValue(sheet.getRow(index)?.getCell(column)) }
                    }
                }
            }
        }
        val imports = books.filter { it.first != "RIEPILOGO" }.map { (name, cells) ->
            val hasId = cells.firstOrNull()?.firstOrNull() == "SCHEDA_ID"
            val id = if (hasId) cells.firstOrNull()?.getOrNull(1)?.takeIf { it.isNotBlank() } else null
            val header = cells.getOrNull(if (hasId) 1 else 0).orEmpty()
            require(header.getOrNull(1)?.uppercase(Locale.ROOT) == "UBICAZIONE") { "Foglio '$name': usa il formato Excel esportato dalle Verifiche." }
            val rows = cells.drop(if (hasId) 2 else 1).filter { r -> r.any { it.isNotBlank() } }.map { r ->
                fun cell(index: Int) = r.getOrNull(index).orEmpty().trim()
                if (cell(0) == "---") VerificationRow().with("tipo", "divisore").with("testo", cell(1).uppercase(Locale.ITALIAN))
                else {
                    val poles = cell(3).removeSuffix(".0")
                    require(poles.isBlank() || poles.toIntOrNull() in 1..6) { "Foglio '$name': numero poli non valido (${cell(3)})." }
                    val result = cell(5).uppercase(Locale.ROOT)
                    require(result in listOf("", "OK", "NON OK")) { "Foglio '$name': esito non valido ($result)." }
                    VerificationRow().with("ubicazione", cell(1).uppercase(Locale.ITALIAN))
                        .with("marca", cell(2)).with("npoli", poles)
                        .with("codice", cell(4).uppercase(Locale.ITALIAN)).with("esito", result)
                }
            }
            require(rows.size <= 20000) { "Troppe righe nel foglio '$name'." }
            VerificationImport(id, name, rows)
        }
        require(imports.isNotEmpty()) { "Nessun foglio Verifiche trovato." }
        require(imports.mapNotNull { it.sheetId }.distinct().size == imports.mapNotNull { it.sheetId }.size) { "Il file contiene schede duplicate: correggi gli ID prima di importare." }
        return imports
    }

    fun excel(sheets: List<VerificationSheet>): ByteArray {
        require(sheets.isNotEmpty()) { "Nessuna scheda selezionata." }
        val out = ByteArrayOutputStream()
        ZipOutputStream(out).use { zip ->
            fun entry(name: String, value: String) {
                zip.putNextEntry(ZipEntry(name)); zip.write(value.toByteArray()); zip.closeEntry()
            }
            val ns = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
            entry("[Content_Types].xml", """<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>${sheets.indices.joinToString("") { """<Override PartName="/xl/worksheets/sheet${it + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>""" }}</Types>""")
            entry("_rels/.rels", """<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>""")
            entry("xl/workbook.xml", """<workbook xmlns="$ns" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>${sheets.indices.joinToString("") { """<sheet name="Verifica ${it + 1}" sheetId="${it + 1}" r:id="rId${it + 1}"/>""" }}</sheets></workbook>""")
            entry("xl/_rels/workbook.xml.rels", """<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${sheets.indices.joinToString("") { """<Relationship Id="rId${it + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${it + 1}.xml"/>""" }}</Relationships>""")
            sheets.forEachIndexed { index, sheet ->
                var number = 0
                val rows = listOf(listOf("SCHEDA_ID", sheet.id), listOf("#", "UBICAZIONE", "MARCA", "N° POLI", "CODICE", "ESITO")) +
                    sheet.rows.map { row ->
                        if (row.divider) listOf("---", row.text("testo"), "", "", "", "")
                        else listOf((++number).toString(), row.text("ubicazione"), row.text("marca"), row.text("npoli"), row.text("codice"), row.text("esito"))
                    }
                val xml = rows.mapIndexed { r, cells ->
                    """<row r="${r + 1}">${cells.mapIndexed { c, value -> """<c r="${('A'.code + c).toChar()}${r + 1}" t="inlineStr"><is><t xml:space="preserve">${escape(value)}</t></is></c>""" }.joinToString("")}</row>"""
                }.joinToString("")
                entry("xl/worksheets/sheet${index + 1}.xml", """<worksheet xmlns="$ns"><cols><col min="2" max="5" width="24" customWidth="1"/></cols><sheetData>$xml</sheetData></worksheet>""")
            }
        }
        return out.toByteArray()
    }

    private fun escape(text: String) = text.filter { it >= ' ' || it in "\n\r\t" }
        .replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;").replace("'", "&apos;")

    private fun parser(bytes: ByteArray): XmlPullParser = XmlPullParserFactory.newInstance().newPullParser().apply {
        setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES, true)
        setInput(ByteArrayInputStream(bytes), "UTF-8")
    }

    private fun readXlsx(bytes: ByteArray): List<Pair<String, List<List<String>>>> {
        val files = mutableMapOf<String, ByteArray>()
        var size = 0
        ZipInputStream(ByteArrayInputStream(bytes)).use { zip ->
            var entry = zip.nextEntry
            var count = 0
            while (entry != null) {
                require(++count < 2000) { "Archivio Excel troppo complesso." }
                require(!entry.name.contains("..")) { "Percorso Excel non valido." }
                val buffer = ByteArrayOutputStream()
                val chunk = ByteArray(8192)
                var n = zip.read(chunk)
                while (n != -1) {
                    size += n
                    require(size <= MAX_EXPANDED_BYTES) { "File Excel espanso troppo grande." }
                    buffer.write(chunk, 0, n); n = zip.read(chunk)
                }
                require(entry.name !in files) { "Voci duplicate nel file Excel." }
                files[entry.name] = buffer.toByteArray()
                zip.closeEntry(); entry = zip.nextEntry
            }
        }
        fun xml(path: String) = parser(files[path] ?: error("File Excel incompleto: $path"))
        val strings = mutableListOf<String>()
        files["xl/sharedStrings.xml"]?.let { data ->
            val p = parser(data)
            var text = StringBuilder()
            while (p.eventType != XmlPullParser.END_DOCUMENT) {
                require(p.eventType != XmlPullParser.DOCDECL) { "DTD non consentito nei file Excel." }
                if (p.eventType == XmlPullParser.START_TAG && p.name == "si") text = StringBuilder()
                if (p.eventType == XmlPullParser.START_TAG && p.name == "t") text.append(p.nextText())
                if (p.eventType == XmlPullParser.END_TAG && p.name == "si") strings.add(text.toString())
                p.nextToken()
            }
        }
        val rels = mutableMapOf<String, String>()
        val rel = xml("xl/_rels/workbook.xml.rels")
        while (rel.eventType != XmlPullParser.END_DOCUMENT) {
            require(rel.eventType != XmlPullParser.DOCDECL) { "DTD non consentito." }
            if (rel.eventType == XmlPullParser.START_TAG && rel.name == "Relationship") {
                val target = rel.getAttributeValue(null, "Target")
                require(rel.getAttributeValue(null, "TargetMode") != "External" && !target.contains("..")) { "Collegamenti Excel esterni non supportati." }
                rels[rel.getAttributeValue(null, "Id")] = if (target.startsWith("/")) target.drop(1) else "xl/$target"
            }
            rel.nextToken()
        }
        val book = xml("xl/workbook.xml")
        val sheets = mutableListOf<Pair<String, String>>()
        while (book.eventType != XmlPullParser.END_DOCUMENT) {
            require(book.eventType != XmlPullParser.DOCDECL) { "DTD non consentito." }
            if (book.eventType == XmlPullParser.START_TAG && book.name == "sheet") {
                val id = book.getAttributeValue("http://schemas.openxmlformats.org/officeDocument/2006/relationships", "id")
                sheets.add(book.getAttributeValue(null, "name") to (rels[id] ?: error("Foglio Excel senza relazione.")))
            }
            book.nextToken()
        }
        return sheets.map { (name, path) ->
            val rows = mutableListOf<List<String>>()
            val p = xml(path)
            var cells = MutableList(6) { "" }
            var column = 0
            var type: String? = null
            var text = ""
            while (p.eventType != XmlPullParser.END_DOCUMENT) {
                require(p.eventType != XmlPullParser.DOCDECL) { "DTD non consentito." }
                if (p.eventType == XmlPullParser.START_TAG) when (p.name) {
                    "row" -> { require(rows.size < 20002) { "Troppe righe nel foglio '$name'." }; cells = MutableList(6) { "" } }
                    "c" -> {
                        val ref = p.getAttributeValue(null, "r").orEmpty().takeWhile { it.isLetter() }
                        column = ref.fold(0) { n, char -> n * 26 + (char.uppercaseChar() - 'A' + 1) } - 1
                        type = p.getAttributeValue(null, "t"); text = ""
                    }
                    "v", "t" -> text += p.nextText()
                }
                if (p.eventType == XmlPullParser.END_TAG) when (p.name) {
                    "c" -> if (column in 0..5) {
                        cells[column] = if (type == "s") strings.getOrNull(text.toIntOrNull() ?: -1)
                            ?: error("Testo condiviso Excel non valido.") else text
                    }
                    "row" -> rows.add(cells)
                }
                p.nextToken()
            }
            name to rows
        }
    }

    fun pdf(sheets: List<VerificationSheet>, logo: Bitmap?, stamp: Bitmap? = null): ByteArray {
        require(sheets.isNotEmpty()) { "Nessuna scheda selezionata." }
        val output = ByteArrayOutputStream()
        val doc = PdfDocument()
        try {
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = 9f; color = Color.BLACK }
            var pageNumber = 0
            sheets.forEach { sheet ->
                var page: PdfDocument.Page? = null
                var canvas: Canvas? = null
                var y = 0f
                val lefts = listOf(30f, 58f, 236f, 332f, 380f, 500f)
                val widths = listOf(28f, 178f, 96f, 48f, 120f, 65f)
                fun lines(value: String, width: Float): List<String> {
                    val result = mutableListOf<String>()
                    value.split('\n').forEach { part ->
                        var remaining = part
                        do {
                            val length = paint.breakText(remaining, true, width - 10, null).coerceAtLeast(1).coerceAtMost(remaining.length)
                            result.add(remaining.take(length)); remaining = remaining.drop(length)
                        } while (remaining.isNotEmpty())
                    }
                    return result
                }
                paint.textSize = 10f
                val headerLines = listOf("Luogo: ${sheet.place}", "Quadro: ${sheet.panel}", "Data verifica: ${sheet.date.orEmpty()}").flatMap { line ->
                    lines(line, 535f).also {
                        require(it.size <= 10) { "Luogo o quadro troppo lunghi per l'intestazione PDF: abbrevia il testo." }
                    }
                }
                fun finish() {
                    page?.let { p ->
                        canvas?.drawText("ZG Impianti S.R.L. - Pagina $pageNumber", 30f, 818f, paint)
                        doc.finishPage(p)
                    }
                    page = null
                }
                fun start() {
                    finish()
                    page = doc.startPage(PdfDocument.PageInfo.Builder(595, 842, ++pageNumber).create())
                    canvas = page!!.canvas
                    logo?.let { canvas!!.drawBitmap(it, null, RectF(30f, 22f, 180f, 68f), null) }
                    paint.textSize = 16f; paint.typeface = Typeface.DEFAULT_BOLD
                    canvas!!.drawText("SCHEDA DI VERIFICA", 240f, 52f, paint)
                    paint.textSize = 10f; paint.typeface = Typeface.DEFAULT
                    y = 90f
                    headerLines.forEach { canvas!!.drawText(it, 30f, y, paint); y += 13 }
                    paint.textSize = 9f
                    paint.color = Color.rgb(0, 107, 94); canvas!!.drawRect(30f, y, 565f, y + 25, paint)
                    paint.color = Color.WHITE; paint.typeface = Typeface.DEFAULT_BOLD
                    listOf("#", "UBICAZIONE", "MARCA", "POLI", "CODICE", "ESITO").forEachIndexed { i, title -> canvas!!.drawText(title, lefts[i] + 4, y + 16, paint) }
                    y += 25; paint.color = Color.BLACK; paint.typeface = Typeface.DEFAULT
                }
                start()
                var number = 0
                sheet.rows.forEach { row ->
                    val values = if (row.divider) listOf(row.text("testo"))
                    else listOf((++number).toString(), row.text("ubicazione"), row.text("marca"), row.text("npoli"), row.text("codice"), row.text("esito"))
                    val wrapped = values.mapIndexed { i, value -> lines(value, if (row.divider) 535f else widths[i]) }
                    var offset = 0
                    val lineCount = wrapped.maxOf { it.size }
                    val rowHeight = lineCount * 12f + 10f
                    if (y + rowHeight > 748 && rowHeight <= 500) start()
                    while (offset < lineCount) {
                        if (748f - y < 23f) start()
                        val count = minOf(lineCount - offset, ((748f - y - 10f) / 12f).toInt().coerceAtLeast(1))
                        val height = count * 12f + 10f
                        paint.color = if (row.divider) Color.rgb(225, 237, 234) else Color.rgb(243, 246, 248)
                        canvas!!.drawRect(30f, y, 565f, y + height, paint)
                        paint.color = Color.BLACK
                        wrapped.forEachIndexed { index, texts -> texts.drop(offset).take(count).forEachIndexed { l, text ->
                            canvas!!.drawText(text, (if (row.divider) 30f else lefts[index]) + 4, y + 14 + l * 12, paint)
                        } }
                        y += height + 1
                        offset += count
                        if (offset < lineCount) start()
                    }
                }
                if (y + 65 > 795) start()
                canvas!!.drawText("Firma del verificatore:", 30f, y + 28, paint)
                stamp?.let { image ->
                    val ratio = minOf(170f / image.width, 50f / image.height)
                    canvas!!.drawBitmap(image, null, RectF(180f, y + 8, 180f + image.width * ratio, y + 8 + image.height * ratio), null)
                }
                finish()
            }
            doc.writeTo(output)
        } finally { doc.close() }
        return output.toByteArray()
    }
}
