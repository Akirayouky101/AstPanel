package it.zgimpianti.dipendenti

import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import kotlinx.coroutines.CancellationException
import java.io.File
import java.util.UUID

// Restored activity state must not bypass the check after a new process launch.
private val appUpdateLaunchId = UUID.randomUUID().toString()

@Composable
internal fun AppUpdateGate(
    latestReleaseLoader: suspend (Context) -> AppRelease? = AppUpdateRepository::latestRelease,
    content: @Composable () -> Unit
) {
    val context = LocalContext.current
    var checkAttempt by remember { mutableStateOf(0) }
    var permissionRevision by remember { mutableStateOf(0) }
    var release by remember { mutableStateOf<AppRelease?>(null) }
    var apk by remember { mutableStateOf<File?>(null) }
    var noUpdateFound by remember { mutableStateOf(false) }
    var passedLaunchId by rememberSaveable { mutableStateOf<String?>(null) }
    val openApp = passedLaunchId == appUpdateLaunchId
    var checking by remember { mutableStateOf(true) }
    var progress by remember { mutableStateOf(0) }
    var status by remember { mutableStateOf("Verifica aggiornamenti in corso...") }
    var failure by remember { mutableStateOf<String?>(null) }
    var installerLaunched by remember { mutableStateOf(false) }
    val loadingTransition = rememberInfiniteTransition(label = "update-search")
    val dotPhase by loadingTransition.animateFloat(
        initialValue = 0f, targetValue = 3f,
        animationSpec = infiniteRepeatable(tween(750), repeatMode = RepeatMode.Restart),
        label = "update-search-dots"
    )
    val dots = dotPhase.toInt().coerceIn(0, 2) + 1

    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        permissionRevision++
        if (release?.let { AppUpdateRepository.installedVersionCode(context) >= it.versionCode } == true) {
            checkAttempt++
        }
    }
    LaunchedEffect(checkAttempt) {
        if (openApp) return@LaunchedEffect
        checking = true
        failure = null
        release = null
        apk = null
        noUpdateFound = false
        passedLaunchId = null
        progress = 0
        status = "Verifica aggiornamenti in corso..."
        try {
            val latest = latestReleaseLoader(context)
            if (latest == null) {
                noUpdateFound = true
            } else {
                release = latest
                status = "Download aggiornamento ${latest.versionName}..."
                apk = AppUpdateRepository.download(context, latest) { progress = it }
                progress = 100
                status = "Aggiornamento pronto per l'installazione."
                installerLaunched = false
            }
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            failure = error.message ?: "Impossibile verificare l'aggiornamento."
        } finally {
            checking = false
        }
    }

    LaunchedEffect(noUpdateFound, checkAttempt) {
        if (noUpdateFound) {
            kotlinx.coroutines.delay(900)
            passedLaunchId = appUpdateLaunchId
        }
    }

    LaunchedEffect(apk, permissionRevision) {
        val file = apk ?: return@LaunchedEffect
        if (!AppUpdateRepository.canInstallPackages(context) || installerLaunched) return@LaunchedEffect
        installerLaunched = true
        runCatching { AppUpdateRepository.install(context, file) }
            .onFailure { failure = it.message ?: "Impossibile avviare l'installazione." }
    }

    if (openApp) {
        content()
        return
    }

    BackHandler { }
    Dialog(onDismissRequest = { }) {
        Card(shape = RoundedCornerShape(22.dp)) {
            Column(
                Modifier.fillMaxWidth().padding(horizontal = 26.dp, vertical = 24.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                when {
                    checking && release == null -> {
                        CircularProgressIndicator(color = EmployeeColors.Primary)
                        AnimatedContent(targetState = dots, label = "update-search-copy") { count ->
                            Text(
                                "Ricerca di aggiornamenti in corso" + ".".repeat(count),
                                fontSize = 17.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center
                            )
                        }
                    }
                    noUpdateFound -> {
                        Text("✓", fontSize = 34.sp, fontWeight = FontWeight.Bold, color = EmployeeColors.Success)
                        Text("Non ci sono nuovi aggiornamenti", fontSize = 17.sp,
                            fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                    }
                    release != null && apk == null -> {
                        Text("Aggiornamento disponibile", fontSize = 18.sp,
                            fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                        Text("Versione ${release!!.versionName}", textAlign = TextAlign.Center)
                        LinearProgressIndicator(progress = { progress / 100f }, modifier = Modifier.fillMaxWidth())
                        Text("Download in corso · $progress%", fontSize = 13.sp, textAlign = TextAlign.Center)
                    }
                    apk != null && !AppUpdateRepository.canInstallPackages(context) -> {
                        Text("Aggiornamento obbligatorio", fontSize = 18.sp,
                            fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                        Text("Abilita l'installazione per completare l'aggiornamento.", textAlign = TextAlign.Center)
                        Button(onClick = { AppUpdateRepository.requestInstallPermission(context) }) {
                            Text("Abilita installazione")
                        }
                    }
                    apk != null -> {
                        Text("Aggiornamento obbligatorio", fontSize = 18.sp,
                            fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                        Text("Versione ${release?.versionName} pronta. Installa per continuare.", textAlign = TextAlign.Center)
                        Button(onClick = {
                            runCatching { AppUpdateRepository.install(context, apk!!) }
                                .onFailure { failure = it.message ?: "Impossibile avviare l'installazione." }
                        }) { Text("Installa aggiornamento") }
                    }
                    else -> {
                        Text("Verifica aggiornamento non riuscita", fontSize = 18.sp,
                            fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                    }
                }
                failure?.let { Text(it, textAlign = TextAlign.Center, color = EmployeeColors.Error) }
                if (failure != null) {
                    TextButton(onClick = { checkAttempt++ }, colors = ButtonDefaults.textButtonColors(contentColor = EmployeeColors.Primary)) {
                        Text("Riprova verifica e download")
                    }
                }
            }
        }
    }
}
