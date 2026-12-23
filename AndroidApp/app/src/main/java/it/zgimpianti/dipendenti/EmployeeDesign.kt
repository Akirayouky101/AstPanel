package it.zgimpianti.dipendenti

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Info
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.Typography
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import it.zgimpianti.dipendenti.data.EmployeeTask
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

internal enum class SeasonalTheme { STANDARD, HALLOWEEN, AUTUMN, CHRISTMAS }

internal val ActiveSeasonalTheme = SeasonalTheme.CHRISTMAS

internal object EmployeeColors {
    val Primary = when (ActiveSeasonalTheme) {
        SeasonalTheme.CHRISTMAS -> Color(0xFF17613B)
        SeasonalTheme.AUTUMN -> Color(0xFF75472F)
        SeasonalTheme.HALLOWEEN -> Color(0xFFB94E16)
        SeasonalTheme.STANDARD -> Color(0xFF006B5E)
    }
    val PrimarySoft = when (ActiveSeasonalTheme) {
        SeasonalTheme.CHRISTMAS -> Color(0xFFE8F1E9)
        SeasonalTheme.AUTUMN -> Color(0xFFF1E2D3)
        SeasonalTheme.HALLOWEEN -> Color(0xFFFFEBDD)
        SeasonalTheme.STANDARD -> Color(0xFFE3F3EE)
    }
    val Accent = if (ActiveSeasonalTheme == SeasonalTheme.CHRISTMAS) Color(0xFFB32635) else Color(0xFFB3261E)
    val AccentSoft = if (ActiveSeasonalTheme == SeasonalTheme.CHRISTMAS) Color(0xFFF9E8EA) else Color(0xFFFFEDEA)
    val Detail = if (ActiveSeasonalTheme == SeasonalTheme.CHRISTMAS) Color(0xFFD4A83F) else Color(0xFFA4E3D0)
    val PrimaryBright = if (ActiveSeasonalTheme == SeasonalTheme.AUTUMN) Color(0xFFE8C5A3) else Detail
    val Success = when (ActiveSeasonalTheme) {
        SeasonalTheme.CHRISTMAS -> Color(0xFF17613B)
        SeasonalTheme.AUTUMN -> Primary
        else -> Color(0xFF006B5E)
    }
    val SuccessSoft = when (ActiveSeasonalTheme) {
        SeasonalTheme.CHRISTMAS -> Color(0xFFE8F1E9)
        SeasonalTheme.AUTUMN -> PrimarySoft
        else -> Color(0xFFE3F3EE)
    }
    val Ink = when (ActiveSeasonalTheme) {
        SeasonalTheme.AUTUMN -> Color(0xFF30251F)
        SeasonalTheme.CHRISTMAS -> Color(0xFF183328)
        else -> Color(0xFF182C35)
    }
    val Muted = when (ActiveSeasonalTheme) {
        SeasonalTheme.AUTUMN -> Color(0xFF78685C)
        SeasonalTheme.CHRISTMAS -> Color(0xFF596D61)
        else -> Color(0xFF53666F)
    }
    val Canvas = when (ActiveSeasonalTheme) {
        SeasonalTheme.AUTUMN -> Color(0xFFF8F3ED)
        SeasonalTheme.CHRISTMAS -> Color(0xFFF6F7F1)
        else -> Color(0xFFF4F6F8)
    }
    val Line = when (ActiveSeasonalTheme) {
        SeasonalTheme.AUTUMN -> Color(0xFFE5D9CD)
        SeasonalTheme.CHRISTMAS -> Color(0xFFDDE7DD)
        else -> Color(0xFFDFE5E9)
    }
    val Error = Accent
    val ErrorSoft = AccentSoft
    val Warning = if (ActiveSeasonalTheme == SeasonalTheme.CHRISTMAS) Color(0xFF805D16) else Color(0xFF895000)
}

@Composable
internal fun EmployeeTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = lightColorScheme(
            primary = EmployeeColors.Primary,
            onPrimary = Color.White,
            primaryContainer = EmployeeColors.PrimarySoft,
            onPrimaryContainer = EmployeeColors.Primary,
            secondary = EmployeeColors.Accent,
            onSecondary = Color.White,
            secondaryContainer = EmployeeColors.AccentSoft,
            onSecondaryContainer = EmployeeColors.Accent,
            tertiary = EmployeeColors.Detail,
            onTertiary = EmployeeColors.Ink,
            tertiaryContainer = Color(0xFFFFF5D7),
            onTertiaryContainer = EmployeeColors.Ink,
            background = EmployeeColors.Canvas,
            onBackground = EmployeeColors.Ink,
            surface = Color.White,
            onSurface = EmployeeColors.Ink,
            surfaceVariant = EmployeeColors.Canvas,
            onSurfaceVariant = EmployeeColors.Muted,
            outline = EmployeeColors.Muted,
            outlineVariant = EmployeeColors.Line,
            error = EmployeeColors.Error,
            errorContainer = EmployeeColors.ErrorSoft
        ),
        typography = Typography(),
        shapes = Shapes(
            small = RoundedCornerShape(12.dp),
            medium = RoundedCornerShape(16.dp),
            large = RoundedCornerShape(24.dp)
        ),
        content = content
    )
}

@Composable
internal fun ChristmasTreeMark(modifier: Modifier = Modifier) {
    Canvas(modifier.semantics { contentDescription = "Albero di Natale con luci calde" }) {
        drawChristmasTree(.5f, .04f, .94f, .90f)
    }
}

internal fun DrawScope.drawChristmasTree(
    centerFraction: Float,
    topFraction: Float,
    treeWidthFraction: Float,
    treeHeightFraction: Float,
    alpha: Float = 1f
) {
    val centerX = size.width * centerFraction
    val top = size.height * topFraction
    val treeWidth = size.width * treeWidthFraction
    val treeHeight = size.height * treeHeightFraction
    val green = Color(0xFF17613B).copy(alpha = alpha)
    val darkGreen = Color(0xFF0F4D31).copy(alpha = alpha)
    val gold = Color(0xFFFFD36C)

    fun tier(apex: Float, base: Float, halfWidth: Float, color: Color) {
        val branch = Path().apply {
            moveTo(centerX, top + treeHeight * apex)
            lineTo(centerX - treeWidth * halfWidth, top + treeHeight * base)
            quadraticTo(centerX, top + treeHeight * (base - .035f), centerX + treeWidth * halfWidth, top + treeHeight * base)
            close()
        }
        drawPath(branch, color)
    }

    tier(.35f, .79f, .47f, darkGreen)
    tier(.20f, .59f, .38f, green)
    tier(.08f, .39f, .28f, darkGreen)
    tier(.01f, .23f, .17f, green)
    drawRect(
        Color(0xFF76502D).copy(alpha = alpha),
        Offset(centerX - treeWidth * .065f, top + treeHeight * .74f),
        androidx.compose.ui.geometry.Size(treeWidth * .13f, treeHeight * .15f)
    )

    val starCenter = Offset(centerX, top + treeHeight * .035f)
    drawCircle(gold.copy(alpha = .24f * alpha), treeWidth * .09f, starCenter)
    val star = Path()
    repeat(10) { point ->
        val angle = -PI / 2 + point * PI / 5
        val radius = treeWidth * if (point % 2 == 0) .052f else .023f
        val x = starCenter.x + cos(angle).toFloat() * radius
        val y = starCenter.y + sin(angle).toFloat() * radius
        if (point == 0) star.moveTo(x, y) else star.lineTo(x, y)
    }
    star.close()
    drawPath(star, gold.copy(alpha = alpha))

    val lights = listOf(
        .45f to .27f, .56f to .32f, .37f to .40f, .63f to .45f,
        .29f to .53f, .49f to .55f, .71f to .57f, .39f to .66f, .61f to .70f
    )
    lights.forEachIndexed { index, (x, y) ->
        val center = Offset(centerX + (x - .5f) * treeWidth, top + y * treeHeight)
        val radius = treeWidth * .043f
        drawCircle(gold.copy(alpha = .26f * alpha), radius * 2.4f, center)
        drawCircle(gold.copy(alpha = alpha), radius, center)
        drawCircle(Color.White.copy(alpha = .9f * alpha), radius * .32f, center - Offset(radius * .2f, radius * .2f))
        if (index % 3 == 1) {
            val ornament = Offset(center.x + treeWidth * .105f, center.y + treeHeight * .055f)
            drawCircle(Color(0xFFB32635).copy(alpha = .95f * alpha), radius * .72f, ornament)
        }
    }
}

@Composable
internal fun SectionHeading(title: String, subtitle: String? = null) {
    Column(Modifier.padding(bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(title, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
        if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = EmployeeColors.Muted)
    }
}

@Composable
internal fun FeedbackCard(message: String, onRetry: (() -> Unit)? = null, isError: Boolean = true) {
    Surface(
        Modifier.fillMaxWidth().padding(vertical = 8.dp),
        shape = RoundedCornerShape(16.dp),
        color = if (isError) EmployeeColors.ErrorSoft else EmployeeColors.SuccessSoft
    ) {
        Column(Modifier.padding(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.Info, null, tint = if (isError) EmployeeColors.Error else EmployeeColors.Success)
                Spacer(Modifier.width(12.dp))
                Text(message, color = if (isError) EmployeeColors.Error else EmployeeColors.Success, style = MaterialTheme.typography.bodyMedium)
            }
            if (onRetry != null) TextButton(onClick = onRetry) { Text("Riprova") }
        }
    }
}

@Composable
internal fun ServiceRow(title: String, detail: String, icon: ImageVector, onClick: () -> Unit) {
    Surface(
        onClick = onClick,
        modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp),
        shape = RoundedCornerShape(16.dp),
        color = Color.White,
        border = BorderStroke(1.dp, EmployeeColors.Line)
    ) {
        Row(
            Modifier.heightIn(min = 80.dp).padding(16.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Surface(shape = RoundedCornerShape(12.dp), color = EmployeeColors.PrimarySoft) {
                Icon(icon, null, Modifier.padding(12.dp).size(24.dp), tint = EmployeeColors.Primary)
            }
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(title, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                Text(detail, color = EmployeeColors.Muted, fontSize = 13.sp)
            }
            Icon(Icons.Default.ChevronRight, null, tint = EmployeeColors.Muted)
        }
    }
}

internal val EmployeeTask.isFinished: Boolean
    get() = status in setOf("completato", "completata", "annullato", "annullata")

internal fun tasksForDay(tasks: List<EmployeeTask>, date: LocalDate): List<EmployeeTask> =
    tasks.filter { !it.isFinished && (date.toString() in it.calendarDates || it.status in setOf("in_corso", "in-corso")) }
        .sortedWith(compareBy<EmployeeTask> { if (it.status in setOf("in_corso", "in-corso")) 0 else 1 }
            .thenBy { it.startTime.ifBlank { "99:99" } }.thenBy { it.title })

internal fun displayDate(value: String): String =
    value.take(10).let { date ->
        runCatching { LocalDate.parse(date).format(DateTimeFormatter.ofPattern("d MMM yyyy", Locale.ITALIAN)) }
            .getOrDefault(value)
    }
