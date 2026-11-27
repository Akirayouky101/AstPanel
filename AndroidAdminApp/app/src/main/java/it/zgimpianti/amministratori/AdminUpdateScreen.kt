package it.zgimpianti.amministratori

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import kotlinx.coroutines.delay
import androidx.lifecycle.compose.collectAsStateWithLifecycle

@Composable
internal fun AdminUpdateGate(model: AdminUpdateViewModel, content: @Composable () -> Unit) {
    val state by model.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    var installerStarted by rememberSaveable { mutableStateOf(false) }
    var launchPassed by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(state.stage) {
        if (state.stage == UpdateStage.READY && !launchPassed) {
            delay(900)
            launchPassed = true
        }
    }
    val installer = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        model.installerFailed("Installazione non completata. Installa l'aggiornamento per continuare.")
    }
    fun install() {
        val apk = state.apk ?: return
        try {
            installerStarted = true
            installer.launch(installIntent(context, apk))
        } catch (_: ActivityNotFoundException) {
            model.installerFailed("Installatore Android non disponibile sul dispositivo.")
        } catch (_: SecurityException) {
            model.installerFailed("Installazione non autorizzata. Verificare le impostazioni del dispositivo.")
        }
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        if (context.packageManager.canRequestPackageInstalls()) install()
        else model.installerFailed("Permesso di installazione non concesso. Abilitalo per aggiornare l'app.")
    }
    LaunchedEffect(state.apk) {
        if (state.apk != null && !installerStarted && context.packageManager.canRequestPackageInstalls()) install()
    }
    if (state.stage == UpdateStage.READY && launchPassed) {
        content()
        return
    }
    BackHandler {}
    val transition = rememberInfiniteTransition(label = "update-search")
    val phase by transition.animateFloat(0f, 3f, infiniteRepeatable(tween(750), repeatMode = RepeatMode.Restart), label = "update-search-dots")
    Surface(Modifier.fillMaxSize(), color = AdminColors.Canvas) {}
    Dialog(onDismissRequest = {}) {
        Card(shape = RoundedCornerShape(22.dp), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 26.dp, vertical = 24.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            when (state.stage) {
                UpdateStage.CHECKING -> {
                    CircularProgressIndicator(color = AdminColors.Primary)
                    AnimatedContent(targetState = phase.toInt().coerceIn(0, 2) + 1, label = "update-search-copy") { count ->
                        Text("Ricerca di aggiornamenti in corso" + ".".repeat(count), fontSize = 17.sp,
                            fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                    }
                }
                UpdateStage.DOWNLOADING -> {
                    Text("Aggiornamento disponibile", fontSize = 18.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                    Text("Versione ${state.release?.name}", textAlign = TextAlign.Center)
                    LinearProgressIndicator(progress = { state.progress / 100f }, modifier = Modifier.fillMaxWidth())
                    Text("Download in corso · ${state.progress}%", fontSize = 13.sp, textAlign = TextAlign.Center)
                }
                UpdateStage.INSTALL -> {
                    Text("Aggiornamento obbligatorio", fontSize = 18.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                    Text(if (context.packageManager.canRequestPackageInstalls())
                        "Versione ${state.release?.name} pronta. Installa per continuare."
                        else "Abilita l'installazione per completare l'aggiornamento.", textAlign = TextAlign.Center)
                    Button(onClick = {
                        if (context.packageManager.canRequestPackageInstalls()) install()
                        else try {
                            permission.launch(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")))
                        } catch (_: ActivityNotFoundException) {
                            model.installerFailed("Impostazioni installazione non disponibili sul dispositivo.")
                        } catch (_: SecurityException) {
                            model.installerFailed("Il dispositivo non permette di modificare le autorizzazioni di installazione.")
                        }
                    }) { Text("Installa aggiornamento") }
                }
                UpdateStage.ERROR -> {
                    Text("Impossibile completare il controllo aggiornamenti.", fontSize = 18.sp,
                        fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                    Button(onClick = model::check) { Text("Riprova") }
                }
                UpdateStage.READY -> {
                    Text("✓", fontSize = 34.sp, fontWeight = FontWeight.Bold, color = AdminColors.Success)
                    Text("Non ci sono nuovi aggiornamenti", fontSize = 17.sp,
                        fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                }
            }
            state.error?.let { Text(it, color = AdminColors.Error, textAlign = TextAlign.Center) }
        }
        }
    }
}
