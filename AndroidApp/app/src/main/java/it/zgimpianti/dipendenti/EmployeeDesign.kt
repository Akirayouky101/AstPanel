package it.zgimpianti.dipendenti

import androidx.compose.foundation.BorderStroke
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import it.zgimpianti.dipendenti.data.EmployeeTask
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

internal enum class SeasonalTheme { STANDARD, HALLOWEEN, AUTUMN }

internal val ActiveSeasonalTheme = SeasonalTheme.AUTUMN

internal object EmployeeColors {
    val Primary = when (ActiveSeasonalTheme) {
        SeasonalTheme.AUTUMN -> Color(0xFF75472F)
        SeasonalTheme.HALLOWEEN -> Color(0xFFB94E16)
        SeasonalTheme.STANDARD -> Color(0xFF006B5E)
    }
    val PrimarySoft = when (ActiveSeasonalTheme) {
        SeasonalTheme.AUTUMN -> Color(0xFFF1E2D3)
        SeasonalTheme.HALLOWEEN -> Color(0xFFFFEBDD)
        SeasonalTheme.STANDARD -> Color(0xFFE3F3EE)
    }
    val PrimaryBright = if (ActiveSeasonalTheme == SeasonalTheme.AUTUMN) Color(0xFFE8C5A3) else Color(0xFFA4E3D0)
    val Success = if (ActiveSeasonalTheme == SeasonalTheme.AUTUMN) Primary else Color(0xFF006B5E)
    val SuccessSoft = if (ActiveSeasonalTheme == SeasonalTheme.AUTUMN) PrimarySoft else Color(0xFFE3F3EE)
    val Ink = if (ActiveSeasonalTheme == SeasonalTheme.AUTUMN) Color(0xFF30251F) else Color(0xFF182C35)
    val Muted = if (ActiveSeasonalTheme == SeasonalTheme.AUTUMN) Color(0xFF78685C) else Color(0xFF53666F)
    val Canvas = if (ActiveSeasonalTheme == SeasonalTheme.AUTUMN) Color(0xFFF8F3ED) else Color(0xFFF4F6F8)
    val Line = if (ActiveSeasonalTheme == SeasonalTheme.AUTUMN) Color(0xFFE5D9CD) else Color(0xFFDFE5E9)
    val Error = Color(0xFFB3261E)
    val ErrorSoft = Color(0xFFFFEDEA)
    val Warning = Color(0xFF895000)
}

@Composable
internal fun EmployeeTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = lightColorScheme(
            primary = EmployeeColors.Primary,
            onPrimary = Color.White,
            primaryContainer = EmployeeColors.PrimarySoft,
            onPrimaryContainer = EmployeeColors.Primary,
            secondary = EmployeeColors.Ink,
            secondaryContainer = EmployeeColors.PrimarySoft,
            onSecondaryContainer = EmployeeColors.Primary,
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
