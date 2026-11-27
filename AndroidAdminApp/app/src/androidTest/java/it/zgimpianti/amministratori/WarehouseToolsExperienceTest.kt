package it.zgimpianti.amministratori

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import com.google.zxing.BinaryBitmap
import com.google.zxing.MultiFormatReader
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class WarehouseToolsExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun generatedWarehouseBarcodeAndUnicodeQrDecodeToExactOriginalValue() {
        val values = listOf("AST-OF-00000001" to false, "{\"id\":\"test\",\"nome\":\"Unit\u00e0 \u96fb\u6c17\"}" to true)
        values.forEach { (text, qr) ->
            val bitmap = warehouseCodeBitmap(text, qr)
            try {
                val pixels = IntArray(bitmap.width * bitmap.height)
                bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
                val decoded = MultiFormatReader().decode(BinaryBitmap(HybridBinarizer(RGBLuminanceSource(bitmap.width, bitmap.height, pixels))))
                assertEquals(text, decoded.text)
            } finally { bitmap.recycle() }
        }
    }

    @Test fun invalidPrintableBarcodeDisplaysExplicitFeedbackAndBusyScannerCannotLaunch() {
        compose.setContent {
            AdminTheme {
                androidx.compose.foundation.layout.Column {
                    WarehouseCodeImage("")
                    WarehouseScanner({ fail("Busy scan") }, { fail(it) }, enabled = false)
                }
            }
        }
        compose.onNodeWithText("Codice non visualizzabile:", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Fotocamera / scanner").assertIsNotEnabled()
    }
}
