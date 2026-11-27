package it.zgimpianti.amministratori

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Logout
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties

internal enum class SeasonalTheme { STANDARD, HALLOWEEN, AUTUMN }
internal val ActiveSeasonalTheme = SeasonalTheme.AUTUMN

internal object AdminColors {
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
internal fun AdminTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = lightColorScheme(
            primary = AdminColors.Primary, onPrimary = Color.White,
            primaryContainer = AdminColors.PrimarySoft, onPrimaryContainer = AdminColors.Primary,
            secondary = AdminColors.Ink, secondaryContainer = AdminColors.PrimarySoft,
            onSecondaryContainer = AdminColors.Primary, background = AdminColors.Canvas,
            onBackground = AdminColors.Ink, surface = Color.White, onSurface = AdminColors.Ink,
            surfaceVariant = AdminColors.Canvas, onSurfaceVariant = AdminColors.Muted,
            outline = AdminColors.Muted, outlineVariant = AdminColors.Line,
            error = AdminColors.Error, errorContainer = AdminColors.ErrorSoft
        ),
        typography = Typography(),
        shapes = Shapes(small = RoundedCornerShape(12.dp), medium = RoundedCornerShape(16.dp), large = RoundedCornerShape(24.dp)),
        content = content
    )
}

@Composable
internal fun AdminHeading(title: String, subtitle: String? = null) {
    Column(Modifier.padding(bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(title, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
        subtitle?.let { Text(it, style = MaterialTheme.typography.bodyMedium, color = AdminColors.Muted) }
    }
}

@Composable
internal fun AdminFeedback(message: String, error: Boolean = true) {
    Surface(Modifier.fillMaxWidth().padding(vertical = 8.dp), shape = RoundedCornerShape(16.dp),
        color = if (error) AdminColors.ErrorSoft else AdminColors.SuccessSoft) {
        Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
            val color = if (error) AdminColors.Error else AdminColors.Success
            Icon(Icons.Default.Info, null, tint = color)
            Spacer(Modifier.width(12.dp))
            Text(message, color = color, style = MaterialTheme.typography.bodyMedium)
        }
    }
}

@Composable
internal fun AdminServiceRow(title: String, detail: String, icon: ImageVector, enabled: Boolean = true, onClick: () -> Unit) {
    Surface(onClick = onClick, enabled = enabled, modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp),
        shape = RoundedCornerShape(16.dp), color = Color.White, border = BorderStroke(1.dp, AdminColors.Line)) {
        Row(Modifier.heightIn(min = 80.dp).padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
            Surface(shape = RoundedCornerShape(12.dp), color = AdminColors.PrimarySoft) {
                Icon(icon, null, Modifier.padding(12.dp).size(24.dp), tint = AdminColors.Primary)
            }
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(title, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                Text(detail, color = AdminColors.Muted, fontSize = 13.sp)
            }
            Icon(if (enabled) Icons.Default.ChevronRight else Icons.Default.Lock, null, tint = AdminColors.Muted)
        }
    }
}

@Composable
internal fun AdminHeader(back: Boolean, busy: Boolean, onBack: () -> Unit, onSignOut: (() -> Unit)?) {
    Row(Modifier.fillMaxWidth().background(AdminColors.Canvas).padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
            if (back) IconButton(onClick = onBack, enabled = !busy) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, "Indietro")
            }
        }
        Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
            Image(painterResource(R.drawable.zg_official_logo_transparent), "ZG Impianti S.R.L.",
                Modifier.padding(horizontal = 8.dp).width(170.dp).height(55.dp), contentScale = ContentScale.Fit)
        }
        Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
            if (onSignOut != null) IconButton(onClick = onSignOut, enabled = !busy) {
                Icon(Icons.AutoMirrored.Filled.Logout, "Esci", tint = AdminColors.Ink)
            }
        }
    }
}

@Composable
internal fun AdminFormDialog(title: String, subtitle: String, busy: Boolean, onDismiss: () -> Unit, content: @Composable () -> Unit) {
    Dialog(onDismissRequest = { if (!busy) onDismiss() }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.widthIn(max = 560.dp).fillMaxWidth().padding(horizontal = 12.dp, vertical = 24.dp).heightIn(max = 760.dp),
            shape = RoundedCornerShape(20.dp), color = Color.White, shadowElevation = 0.dp) {
            WarehouseAccessShield(LocalWarehouseChecking.current) {
            Column {
                Row(Modifier.fillMaxWidth().background(AdminColors.Ink)
                    .padding(start = 20.dp, end = 8.dp, top = 16.dp, bottom = 16.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(title, color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                        Text(subtitle, color = AdminColors.PrimarySoft, fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    IconButton(onClick = onDismiss, enabled = !busy) { Icon(Icons.Default.Close, "Chiudi", tint = Color.White) }
                }
                Box(Modifier.weight(1f, fill = false)) { content() }
            }
            }
        }
    }
}

internal val LocalWarehouseChecking = staticCompositionLocalOf { false }

@Composable
internal fun WarehouseAccessShield(checking: Boolean, content: @Composable () -> Unit) {
    Box {
        Box(if (checking) Modifier.alpha(0f).clearAndSetSemantics {} else Modifier) { content() }
        if (checking) Surface(Modifier.matchParentSize().clickable(enabled = true, onClick = {}),
            color = AdminColors.Canvas) {
            Box(contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        }
    }
}

internal fun moduleIcon(title: String): ImageVector = when (title) {
    "Impegni" -> Icons.Default.Inventory2
    "Utenti" -> Icons.Default.People
    "Clienti" -> Icons.Default.Business
    "Fornitori" -> Icons.Default.LocalShipping
    "Calendario" -> Icons.Default.CalendarToday
    "Orari" -> Icons.Default.Schedule
    "Mezzi" -> Icons.Default.DirectionsCar
    "Prodotti", "Kit", "Impegni" -> Icons.Default.Inventory2
    "Ordini fornitori" -> Icons.Default.ShoppingCart
    "Comunicazioni", "Comunicazioni interne", "Richieste" -> Icons.Default.Email
    else -> Icons.Default.GridView
}
