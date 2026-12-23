package it.zgimpianti.dipendenti

import android.os.Bundle
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.compose.BackHandler
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.key
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.draw.clip
import coil.compose.AsyncImage
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Assignment
import androidx.compose.material.icons.filled.CalendarToday
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.AddCircle
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.FactCheck
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import it.zgimpianti.dipendenti.data.VerificationRepository
import it.zgimpianti.dipendenti.data.TaskIntervention
import it.zgimpianti.dipendenti.data.TaskSchedule
import it.zgimpianti.dipendenti.data.nextTaskSchedule
import it.zgimpianti.dipendenti.data.taskInterventionLabel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.DirectionsCar
import androidx.compose.material.icons.filled.Inventory2
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Close
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import it.zgimpianti.dipendenti.data.EmployeeProfile
import it.zgimpianti.dipendenti.data.EmployeeTask
import it.zgimpianti.dipendenti.data.EmployeeVehicle
import it.zgimpianti.dipendenti.data.InventoryComponent
import it.zgimpianti.dipendenti.data.SupabaseRepository
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

private val Forest = EmployeeColors.Primary
private val Ink = EmployeeColors.Ink
private val Muted = EmployeeColors.Muted
private val Canvas = EmployeeColors.Canvas
private val Line = EmployeeColors.Line
internal const val LOGIN_PREFERENCES_NAME = "login-preferences"
internal const val LOGIN_EMAIL_KEY = "email"

class MainActivity : ComponentActivity() {
    private var requestPushTarget by mutableStateOf<RequestPushTarget?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        requestPushTarget = RequestPushNotifications.targetFromIntent(intent)
        RequestPushNotifications.ensureChannel(this)
        val showIntro = appIntroLaunchState.claim(savedInstanceState != null)
        setContent {
            EmployeeTheme {
                AppUpdateGate {
                    val introEdition = when (ActiveSeasonalTheme) {
                        SeasonalTheme.CHRISTMAS -> AppIntroEdition.CHRISTMAS
                        SeasonalTheme.AUTUMN -> AppIntroEdition.LUMINARIE
                        SeasonalTheme.HALLOWEEN -> AppIntroEdition.HALLOWEEN
                        SeasonalTheme.STANDARD -> AppIntroEdition.OFFICIAL
                    }
                    AppIntro(showIntro, introEdition) {
                        EmployeeApp(requestPushTarget, onPushHandled = { requestPushTarget = null })
                    }
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        requestPushTarget = RequestPushNotifications.targetFromIntent(intent)
    }
}

@Composable
private fun EmployeeApp(pushTarget: RequestPushTarget?, onPushHandled: () -> Unit) {
    var employee by remember { mutableStateOf<EmployeeProfile?>(null) }
    var tasks by remember { mutableStateOf<List<EmployeeTask>>(emptyList()) }
    var tasksLoading by remember { mutableStateOf(false) }
    var tasksError by remember { mutableStateOf<String?>(null) }
    var loading by remember { mutableStateOf(true) }
    var startupError by remember { mutableStateOf<String?>(null) }
    var sessionRestoreError by remember { mutableStateOf<String?>(null) }
    var restoreAttempt by remember { mutableStateOf(0) }
    var operationError by remember { mutableStateOf<String?>(null) }
    var attendanceRevision by remember { mutableStateOf(0) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    fun reloadTasks(employeeId: String) {
        scope.launch {
            tasksLoading = true
            tasksError = null
            runCatching { SupabaseRepository.loadTasks(employeeId) }
                .onSuccess { if (employee?.id == employeeId) tasks = it }
                .onFailure { if (employee?.id == employeeId) tasksError = it.userMessage() }
            if (employee?.id == employeeId) tasksLoading = false
        }
    }

    LaunchedEffect(restoreAttempt) {
        loading = true
        startupError = null
        sessionRestoreError = null
        if (BuildConfig.IS_ISOLATED_BUILD && !BuildConfig.IS_ISOLATED_BACKEND_CONFIGURED) {
            employee = null
            loading = false
            return@LaunchedEffect
        }
        try {
            employee = SupabaseRepository.currentEmployee()
        } catch (failure: Throwable) {
            val message = failure.userMessage()
            val hasSession = runCatching { SupabaseRepository.hasActiveSession() }
                .getOrElse {
                    sessionRestoreError = it.userMessage()
                    true
                }
            if (hasSession) sessionRestoreError = message else startupError = message
        }
        loading = false
    }

    LaunchedEffect(employee?.id) {
        val employeeId = employee?.id ?: return@LaunchedEffect
        reloadTasks(employeeId)
    }

    Surface(modifier = Modifier.fillMaxSize(), color = Canvas) {
        when {
            loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = Forest)
            }
            employee == null && sessionRestoreError != null -> SessionRestoreScreen(
                error = sessionRestoreError.orEmpty(),
                onRetry = { restoreAttempt++ },
                onSwitchAccount = {
                    scope.launch {
                        runCatching { RequestPushNotifications.signOut(context) }
                            .onSuccess {
                                context.getSharedPreferences(LOGIN_PREFERENCES_NAME, Context.MODE_PRIVATE)
                                    .edit().remove(LOGIN_EMAIL_KEY).apply()
                                sessionRestoreError = null
                                startupError = null
                            }
                            .onFailure { sessionRestoreError = it.userMessage() }
                    }
                }
            )
            employee == null -> LoginScreen(
                initialError = startupError,
                onSignIn = { email, password, onResult ->
                    scope.launch {
                        runCatching { SupabaseRepository.signIn(email, password) }
                            .onSuccess {
                                employee = it
                                startupError = null
                                sessionRestoreError = null
                                onResult(null)
                            }
                            .onFailure { onResult(it.loginErrorMessage()) }
                    }
                }
            )
            employee!!.requiresPasswordChange -> PasswordChangeScreen(
                onSave = { password, onResult ->
                    scope.launch {
                        runCatching { SupabaseRepository.changeOwnPassword(password) }
                            .onSuccess {
                                employee = employee?.copy(requiresPasswordChange = false)
                                startupError = null
                                onResult(null)
                            }
                            .onFailure { onResult(it.userMessage()) }
                    }
                },
                error = startupError
            )
            else -> {
                EmployeeHome(
                    employee = employee!!,
                    tasks = tasks,
                    tasksLoading = tasksLoading,
                    tasksError = tasksError,
                    onTasksChanged = { updatedTasks -> tasks = updatedTasks },
                    onRefresh = { reloadTasks(employee!!.id) },
                    attendanceRevision = attendanceRevision,
                    onAttendanceChanged = { attendanceRevision++ },
                    onPhotoChanged = { url -> employee = employee?.copy(photoUrl = url) },
                    pushTarget = pushTarget,
                    onPushHandled = onPushHandled,
                    pushSetup = { RequestPushSetup(employee!!.id) },
                    operationError = operationError,
                    onSignOut = {
                        scope.launch {
                            operationError = null
                            runCatching { RequestPushNotifications.signOut(context) }
                                .onSuccess {
                                    context.getSharedPreferences(LOGIN_PREFERENCES_NAME, Context.MODE_PRIVATE)
                                        .edit().remove(LOGIN_EMAIL_KEY).apply()
                                    employee = null
                                    tasks = emptyList()
                                    tasksLoading = false
                                    tasksError = null
                                }
                                .onFailure { operationError = it.userMessage() }
                        }
                    }
                )
                UnifiedClockReminderHost(employee!!, attendanceRevision, onAttendanceChanged = { attendanceRevision++ })
            }
        }
    }
}

@Composable
internal fun PasswordChangeScreen(error: String?, onSave: (String, (String?) -> Unit) -> Unit) {
    var password by rememberSaveable { mutableStateOf("") }
    var confirmation by rememberSaveable { mutableStateOf("") }
    var localError by remember(error) { mutableStateOf(error) }
    var saving by remember { mutableStateOf(false) }
    Column(
        modifier = Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).imePadding().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 24.dp),
        verticalArrangement = Arrangement.Center
) {
        Text("Crea una nuova password", color = Ink, fontSize = 28.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(8.dp))
        Text("Per proteggere l'account, aggiorna la password temporanea prima di continuare.", color = Muted, fontSize = 14.sp)
        Spacer(Modifier.height(22.dp))
        OutlinedTextField(password, { password = it; localError = null }, modifier = Modifier.fillMaxWidth(), label = { Text("Nuova password") }, singleLine = true, visualTransformation = PasswordVisualTransformation())
        Spacer(Modifier.height(10.dp))
        OutlinedTextField(confirmation, { confirmation = it; localError = null }, modifier = Modifier.fillMaxWidth(), label = { Text("Conferma password") }, singleLine = true, visualTransformation = PasswordVisualTransformation())
        if (!localError.isNullOrBlank()) Text(localError.orEmpty(), color = Color(0xFFB42318), fontSize = 13.sp, modifier = Modifier.padding(top = 10.dp))
        Spacer(Modifier.height(18.dp))
        Button(
            onClick = {
                when {
                    password.length < 8 -> localError = "La password deve contenere almeno 8 caratteri"
                    password != confirmation -> localError = "Le password non coincidono"
                    else -> {
                        saving = true
                        onSave(password) { result -> localError = result; saving = false }
                    }
                }
            },
            enabled = !saving && password.isNotBlank() && confirmation.isNotBlank(),
            modifier = Modifier.fillMaxWidth().height(52.dp)
        ) {
            if (saving) CircularProgressIndicator(Modifier.size(19.dp), strokeWidth = 2.dp, color = Color.White)
            else Text("Aggiorna password")
        }
    }
}

@Composable
private fun SessionRestoreScreen(
    error: String,
    onRetry: () -> Unit,
    onSwitchAccount: () -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(Canvas)
            .windowInsetsPadding(WindowInsets.safeDrawing)
            .padding(24.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Image(
            painter = painterResource(R.drawable.zg_official_logo_transparent),
            contentDescription = "ZG Impianti S.R.L.",
            modifier = Modifier.width(210.dp).height(68.dp),
            contentScale = ContentScale.Fit
        )
        Spacer(Modifier.height(28.dp))
        Text("Sessione da ripristinare", color = Ink, fontSize = 24.sp, fontWeight = FontWeight.Bold)
        Text(
            error,
            color = Muted,
            fontSize = 14.sp,
            modifier = Modifier.padding(top = 10.dp, bottom = 20.dp)
        )
        Button(onClick = onRetry, modifier = Modifier.fillMaxWidth().height(52.dp)) {
            Text("Riprova")
        }
        TextButton(onClick = onSwitchAccount, modifier = Modifier.padding(top = 8.dp)) {
            Text("Accedi con un altro account")
        }
    }
}

@Composable
internal fun LoginScreen(
    initialError: String?,
    onSignIn: (String, String, (String?) -> Unit) -> Unit
) {
    val context = LocalContext.current
    val loginPreferences = remember(context) {
        context.getSharedPreferences(LOGIN_PREFERENCES_NAME, Context.MODE_PRIVATE)
    }
    var email by rememberSaveable {
        mutableStateOf(loginPreferences.getString(LOGIN_EMAIL_KEY, "").orEmpty())
    }
    var password by rememberSaveable { mutableStateOf("") }
    var error by remember(initialError) { mutableStateOf(initialError) }
    var submitting by remember { mutableStateOf(false) }
    var passwordVisible by rememberSaveable { mutableStateOf(false) }
    val isolatedBackendUnavailable = BuildConfig.IS_ISOLATED_BUILD && !BuildConfig.IS_ISOLATED_BACKEND_CONFIGURED
    fun submit() {
        if (submitting || email.isBlank() || password.isBlank()) return
        submitting = true
        onSignIn(email.trim(), password) { message ->
            error = message
            submitting = false
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(Canvas)
            .windowInsetsPadding(WindowInsets.safeDrawing)
            .verticalScroll(rememberScrollState())
            .imePadding()
            .padding(horizontal = 24.dp, vertical = 32.dp),
        verticalArrangement = Arrangement.Center
    ) {
        Image(
            painter = painterResource(R.drawable.zg_official_logo_transparent),
            contentDescription = "ZG Impianti S.R.L.",
            modifier = Modifier.fillMaxWidth().height(68.dp),
            contentScale = ContentScale.Fit
        )
        Spacer(Modifier.height(22.dp))
        Row(
            Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    "BUONE FESTE",
                    color = EmployeeColors.Accent,
                    fontSize = 11.sp,
                    letterSpacing = 1.4.sp,
                    fontWeight = FontWeight.Bold
                )
                Text("Pronto per\nla giornata?", color = Ink, fontSize = 30.sp, lineHeight = 36.sp, fontWeight = FontWeight.Bold)
            }
            ChristmasTreeMark(Modifier.size(82.dp, 106.dp))
        }
        Text("Lavori, timbrature e avvisi. Tutto qui.", color = Muted, fontSize = 16.sp, modifier = Modifier.padding(top = 12.dp, bottom = 24.dp))
        if (isolatedBackendUnavailable) {
            FeedbackCard("Backend isolato non configurato. Accesso e salvataggi sono disabilitati; nessuna richiesta verrà inviata in produzione.")
        }

        OutlinedTextField(
            value = email,
            onValueChange = {
                email = it
                loginPreferences.edit().putString(LOGIN_EMAIL_KEY, it).apply()
                error = null
            },
            modifier = Modifier.fillMaxWidth(),
            label = { Text("Email aziendale") },
            leadingIcon = { Icon(Icons.Default.Email, contentDescription = null, tint = Forest) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, imeAction = ImeAction.Next),
            shape = RoundedCornerShape(14.dp),
            colors = OutlinedTextFieldDefaults.colors(
                focusedBorderColor = Forest,
                unfocusedBorderColor = EmployeeColors.Line,
                focusedLabelColor = Forest
            )
        )
        Spacer(Modifier.height(14.dp))
        OutlinedTextField(
            value = password,
            onValueChange = { password = it; error = null },
            modifier = Modifier.fillMaxWidth(),
            label = { Text("Password") },
            leadingIcon = { Icon(Icons.Default.Lock, contentDescription = null, tint = Forest) },
            trailingIcon = {
                IconButton(onClick = { passwordVisible = !passwordVisible }) {
                    Icon(
                        if (passwordVisible) Icons.Default.VisibilityOff else Icons.Default.Visibility,
                        contentDescription = if (passwordVisible) "Nascondi password" else "Mostra password",
                        tint = Muted
                    )
                }
            },
            singleLine = true,
            visualTransformation = if (passwordVisible) VisualTransformation.None else PasswordVisualTransformation(),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { submit() }),
            shape = RoundedCornerShape(14.dp),
            colors = OutlinedTextFieldDefaults.colors(
                focusedBorderColor = Forest,
                unfocusedBorderColor = EmployeeColors.Line,
                focusedLabelColor = Forest
            )
        )
        Spacer(Modifier.height(22.dp))
        Button(
            onClick = ::submit,
            enabled = !isolatedBackendUnavailable && !submitting && email.isNotBlank() && password.isNotBlank(),
            modifier = Modifier.fillMaxWidth().height(56.dp),
            shape = RoundedCornerShape(14.dp),
            colors = ButtonDefaults.buttonColors(containerColor = Forest)
        ) {
            if (submitting) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp, color = Color.White)
            else Text(if (isolatedBackendUnavailable) "Accesso disabilitato" else "Accedi", fontSize = 16.sp, fontWeight = FontWeight.Bold)
        }
    }
    error?.takeIf(String::isNotBlank)?.let { message ->
        val invalidCredentials = message == INVALID_CREDENTIALS_MESSAGE
        AlertDialog(
            onDismissRequest = { error = null },
            title = {
                Text(if (invalidCredentials) "Credenziali errate" else "Accesso non riuscito")
            },
            text = {
                Text(
                    if (invalidCredentials) "Controlla email e password e riprova."
                    else message
                )
            },
            confirmButton = {
                TextButton(onClick = { error = null }) { Text("Ho capito") }
            }
        )
    }
}

private enum class Destination(val label: String) {
    TODAY("Oggi"),
    TASKS("Lavori"),
    COMMUNICATIONS("Avvisi"),
    MORE("Servizi")
}

@Composable
internal fun EmployeeHome(
    employee: EmployeeProfile,
    tasks: List<EmployeeTask>,
    tasksLoading: Boolean,
    tasksError: String?,
    onTasksChanged: (List<EmployeeTask>) -> Unit,
    onRefresh: () -> Unit,
    attendanceRevision: Int,
    onAttendanceChanged: () -> Unit,
    operationError: String?,
    onSignOut: () -> Unit,
    clockContent: @Composable () -> Unit = { TodayAttendanceCard(employee, attendanceRevision, onAttendanceChanged) },
    verificationAccessLoader: suspend () -> Boolean = { VerificationRepository.allowed() },
    onPhotoChanged: (String) -> Unit = {},
    pushTarget: RequestPushTarget? = null,
    onPushHandled: () -> Unit = {},
    pushSetup: @Composable () -> Unit = {}
 ) {
    var page by rememberSaveable { mutableStateOf(Destination.TODAY.name) }
    var pageStack by rememberSaveable { mutableStateOf(listOf<String>()) }
    var taskToOpen by rememberSaveable { mutableStateOf<String?>(null) }
    var internalThreadToOpen by rememberSaveable { mutableStateOf<String?>(null) }
    var confirmSignOut by remember { mutableStateOf(false) }
    var verificationAllowed by remember(employee.id) { mutableStateOf(false) }
    var verificationError by remember { mutableStateOf<String?>(null) }
    var verificationBack by remember { mutableStateOf<(() -> Unit)?>(null) }
    var internalBack by remember { mutableStateOf<(() -> Unit)?>(null) }
    val attendanceProposals = rememberAttendanceProposals(employee.id)
    LaunchedEffect(attendanceProposals.attendanceVersion) {
        if (attendanceProposals.attendanceVersion > 0) onAttendanceChanged()
    }
    LaunchedEffect(pushTarget, employee.id) {
        if (pushTarget?.employeeId == employee.id) {
            pageStack = listOf(Destination.TODAY.name)
            page = when (pushTarget.type) {
                "task" -> Destination.TASKS.name
                "communication" -> if (pushTarget.reason == "internal_thread" && canUseInternalCommunications(employee.role)) {
                    internalThreadToOpen = pushTarget.requestId
                    "INTERNAL_COMMUNICATIONS"
                } else Destination.COMMUNICATIONS.name
                "clock_reminder" -> {
                    RequestPushNotifications.clockTarget.value = pushTarget
                    Destination.TODAY.name
                }
                "approval" -> Destination.MORE.name
                else -> "REQUESTS"
            }
            onPushHandled()
        }
    }
    val accessScope = rememberCoroutineScope()
    suspend fun refreshVerificationAccess() {
        try {
            verificationAllowed = verificationAccessLoader()
            verificationError = null
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            verificationAllowed = false
            verificationError = "Impossibile verificare gli strumenti abilitati: ${e.userMessage()}"
        }
    }
    LaunchedEffect(employee.id) {
        while (true) { refreshVerificationAccess(); delay(30000) }
    }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { accessScope.launch { refreshVerificationAccess() } }
    val isMainPage = Destination.entries.any { it.name == page }
    fun open(destination: String) {
        if (destination != page) {
            pageStack = pageStack + page
            page = destination
        }
    }
    fun goBack() {
        page = pageStack.lastOrNull() ?: Destination.TODAY.name
        pageStack = pageStack.dropLast(1)
    }
    fun openTask(task: EmployeeTask) {
        taskToOpen = task.id
        open(Destination.TASKS.name)
    }
    BackHandler(enabled = page != Destination.TODAY.name) {
        goBack()
    }
    Scaffold(
        containerColor = Canvas,
        contentWindowInsets = WindowInsets.safeDrawing,
        bottomBar = {
            if (page !in setOf("VERIFICATIONS", "INTERNAL_COMMUNICATIONS")) NavigationBar(containerColor = Color.White, tonalElevation = 0.dp) {
                Destination.entries.forEach { destination ->
                    NavigationBarItem(
                        selected = page == destination.name || (!isMainPage && destination == Destination.MORE),
                        onClick = { taskToOpen = null; pageStack = emptyList(); page = destination.name },
                        icon = {
                            BadgedBox(badge = {
                                if (destination == Destination.MORE && (attendanceProposals.pending.isNotEmpty() || attendanceProposals.events.isNotEmpty())) {
                                    Badge { Text((attendanceProposals.pending.size + attendanceProposals.events.size).toString()) }
                                }
                            }) {
                                Icon(
                                    when (destination) {
                                        Destination.TODAY -> Icons.Default.Home
                                        Destination.TASKS -> Icons.AutoMirrored.Filled.Assignment
                                        Destination.COMMUNICATIONS -> Icons.Default.Notifications
                                        Destination.MORE -> Icons.Default.GridView
                                    },
                                    contentDescription = null
                                )
                            }
                        },
                        label = { Text(destination.label) }
                    )
                }
            }
        }
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding)) {
            Row(Modifier.fillMaxWidth().background(Canvas).padding(horizontal = 12.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
                    if (!isMainPage) {
                        IconButton(onClick = {
                            when (page) {
                                "VERIFICATIONS" -> verificationBack?.invoke()
                                "INTERNAL_COMMUNICATIONS" -> internalBack?.invoke()
                                else -> goBack()
                            }
                        }) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, "Indietro")
                        }
                    }
                }
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    Image(
                        painter = painterResource(R.drawable.zg_official_logo_transparent),
                        contentDescription = "ZG Impianti S.R.L.",
                        modifier = Modifier.padding(horizontal = 8.dp).width(170.dp).height(55.dp),
                        contentScale = ContentScale.Fit
                    )
                }
                IconButton(enabled = page !in setOf("VERIFICATIONS", "INTERNAL_COMMUNICATIONS"), onClick = { open("PROFILE") }) {
                    if (employee.photoUrl.isNotBlank()) {
                        AsyncImage(
                            model = employee.photoUrl,
                            contentDescription = "Il mio profilo",
                            modifier = Modifier.size(36.dp).clip(CircleShape),
                            contentScale = ContentScale.Crop
                        )
                    } else Icon(Icons.Default.Person, "Il mio profilo", tint = Ink)
                }
            }
            pushSetup()
            AttendanceChangeAlerts(attendanceProposals) { open("HOUR_CHANGES") }
            key(page) {
                if (page == Destination.TASKS.name) {
                    TasksScreen(
                        employee, tasks, tasksLoading, tasksError, taskToOpen,
                        onTaskOpened = { taskToOpen = null },
                        onRefresh = onRefresh,
                        onTaskUpdated = { updated ->
                            onTasksChanged(tasks.map { if (it.id == updated.id) updated else it })
                        },
                        modifier = Modifier.fillMaxWidth().weight(1f).padding(horizontal = 20.dp).padding(top = 12.dp, bottom = 8.dp)
                    )
                } else Column(Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(top = 12.dp, bottom = 24.dp)) {
                    if (operationError != null) FeedbackCard(operationError)
                    when (page) {
                        Destination.TODAY.name -> TodayScreen(employee, tasks, tasksLoading, tasksError, onOpen = ::open, onOpenTask = ::openTask, onRefresh = onRefresh, clockContent = clockContent)
                        Destination.COMMUNICATIONS.name -> CommunicationsScreen(employee)
                        "CALENDAR" -> CalendarScreen(tasks, tasksLoading, tasksError, onRefresh, ::openTask)
                        "HOURS" -> AttendanceScreen(employee, attendanceRevision, onAttendanceChanged, attendanceProposals)
                        "HOUR_CHANGES" -> AttendanceChangesScreen(employee.id, attendanceProposals)
                        "REQUESTS" -> RequestsScreen(employee)
                        "INTERNAL_COMMUNICATIONS" -> InternalCommunicationsScreen(employee, internalThreadToOpen,
                            onExit = ::goBack, registerBack = { internalBack = it })
                        "VEHICLES" -> VehiclesScreen(employee)
                        "PROFILE" -> ProfileScreen(
                            employee, tasks, onSignOut = { confirmSignOut = true },
                            onPhotoChanged = onPhotoChanged
                        )
                        "DELIVERY" -> DeliveryScreen(employee)
                        "VERIFICATIONS" -> VerificationScreen(employee.id, onExit = ::goBack, registerBack = { verificationBack = it })
                        else -> {
                            if (verificationError != null) FeedbackCard(verificationError!!, onRetry = { accessScope.launch { refreshVerificationAccess() } })
                            MoreScreen(employee, verificationAllowed, onOpen = { destination ->
                                if (destination == "INTERNAL_COMMUNICATIONS") internalThreadToOpen = null
                                open(destination)
                            }, onSignOut = { confirmSignOut = true }, attendancePendingCount = attendanceProposals.pending.size + attendanceProposals.events.size)
                        }
                    }
                }
            }
        }
    }
    if (confirmSignOut) AlertDialog(
        onDismissRequest = { confirmSignOut = false },
        title = { Text("Uscire dall'account?") },
        text = { Text("Tornerai al login e potrai accedere con un altro account inserendo email e password.") },
        confirmButton = { TextButton(onClick = { confirmSignOut = false; onSignOut() }) { Text("Esci") } },
        dismissButton = { TextButton(onClick = { confirmSignOut = false }) { Text("Resta qui") } }
    )
}

@Composable
private fun TasksScreen(
    employee: EmployeeProfile,
    tasks: List<EmployeeTask>,
    loading: Boolean,
    error: String?,
    initialTaskId: String?,
    onTaskOpened: () -> Unit,
    onRefresh: () -> Unit,
    onTaskUpdated: (EmployeeTask) -> Unit,
    modifier: Modifier = Modifier
) {
    var selectedFilter by rememberSaveable { mutableStateOf("Attivi") }
    var search by rememberSaveable { mutableStateOf("") }
    val listState = rememberLazyListState()
    var editingTask by remember { mutableStateOf<EmployeeTask?>(null) }
    var interventions by remember { mutableStateOf<List<TaskIntervention>>(emptyList()) }
    var interventionsLoading by remember { mutableStateOf(false) }
    var interventionsError by remember { mutableStateOf<String?>(null) }
    var interventionsReload by remember { mutableStateOf(0) }
    var signingTask by remember { mutableStateOf<EmployeeTask?>(null) }
    var managingComponentsTask by remember { mutableStateOf<EmployeeTask?>(null) }
    var inventoryComponents by remember { mutableStateOf<List<InventoryComponent>>(emptyList()) }
    var componentsLoading by remember { mutableStateOf(false) }
    var componentsSaving by remember { mutableStateOf(false) }
    var componentsError by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    var signing by remember { mutableStateOf(false) }
    var saveError by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val context = androidx.compose.ui.platform.LocalContext.current
    val filters = listOf("Attivi", "Da fare", "In corso", "Completate", "Tutte")
    LaunchedEffect(initialTaskId, tasks) {
        tasks.firstOrNull { it.id == initialTaskId }?.let {
            editingTask = it
            saveError = null
            onTaskOpened()
        }
    }
    LaunchedEffect(editingTask?.id, interventionsReload) {
        val selectedTask = editingTask ?: return@LaunchedEffect
        val rootTaskId = selectedTask.parentTaskId ?: selectedTask.id
        interventions = emptyList()
        interventionsError = null
        interventionsLoading = true
        try {
            interventions = SupabaseRepository.loadTaskInterventions(rootTaskId)
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            interventionsError = e.userMessage()
        } finally {
            interventionsLoading = false
        }
    }
    val query = search.trim()
    val filteredTasks = remember(tasks, selectedFilter, query) {
        tasks.filter { task ->
            (when (selectedFilter) {
                "Attivi" -> !task.isFinished
                "Da fare" -> task.status == "da_fare"
                "In corso" -> task.status == "in_corso" || task.status == "in-corso"
                "Completate" -> task.status in setOf("completato", "completata")
                else -> true
            }) && (query.isBlank() || listOf(task.title, task.clientName, task.description, task.clientCity)
                .any { it.contains(query, ignoreCase = true) })
        }
    }

    Column(modifier.fillMaxSize()) {
        SectionHeading("I tuoi lavori", "Apri un lavoro per aggiornarlo.")
        OutlinedTextField(
            value = search,
            onValueChange = { search = it },
            modifier = Modifier.fillMaxWidth(),
            placeholder = { Text("Cerca lavoro o cliente") },
            leadingIcon = { Icon(Icons.Default.Search, null) },
            trailingIcon = { if (search.isNotEmpty()) IconButton(onClick = { search = "" }) { Icon(Icons.Default.Close, "Cancella ricerca") } },
            singleLine = true,
            shape = RoundedCornerShape(16.dp)
        )
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(if (loading) "Caricamento..." else if (error != null) "Lavori da aggiornare" else "${filteredTasks.size} lavori", color = Muted, modifier = Modifier.weight(1f))
            TextButton(onClick = onRefresh, enabled = !loading) { Icon(Icons.Default.Refresh, null, Modifier.size(18.dp)); Text(" Aggiorna") }
        }
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            filters.forEach { filter ->
                FilterChip(selected = selectedFilter == filter, onClick = { selectedFilter = filter }, label = { Text(filter) })
            }
        }
        Spacer(Modifier.height(8.dp))
        LazyColumn(
            state = listState,
            modifier = Modifier.weight(1f).fillMaxWidth().testTag("task-list"),
            verticalArrangement = Arrangement.spacedBy(0.dp)
        ) {
            when {
                loading -> item(key = "loading") {
                    CircularProgressIndicator(color = Forest, modifier = Modifier.padding(12.dp).size(24.dp), strokeWidth = 2.dp)
                }
                error != null -> item(key = "error") { FeedbackCard(error, onRetry = onRefresh) }
                filteredTasks.isEmpty() -> item(key = "empty") {
                    FeedbackCard("Nessun lavoro in questa vista. Prova un altro filtro o una ricerca diversa.", isError = false)
                }
                else -> items(filteredTasks, key = EmployeeTask::id) { task ->
                    TaskCard(
                        task = task,
                        onClick = { saveError = null; editingTask = task },
                        onSign = { saveError = null; signingTask = task },
                        onReport = { runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(task.pdfReportUrl))) }.onFailure { saveError = "Impossibile aprire il PDF: ${it.userMessage()}" } }
                    )
                }
            }
        }
    }
        if (saveError != null && editingTask == null && signingTask == null) FeedbackCard(saveError.orEmpty())

        editingTask?.let { task ->
            TaskUpdateDialog(
                task = task,
                workClockContent = { TaskWorkClockPanel(employee.id, task) },
                interventionState = TaskInterventionPresentationState(
                    interventions, interventionsLoading, interventionsError,
                    onRetry = { interventionsReload++ }
                ),
                saving = saving,
                error = saveError,
                onDismiss = { if (!saving) editingTask = null },
                onManageComponents = {
                    managingComponentsTask = task
                    componentsLoading = true
                    componentsError = null
                    scope.launch {
                        runCatching { SupabaseRepository.loadInventoryComponents() }
                            .onSuccess { inventoryComponents = it }
                            .onFailure { componentsError = it.userMessage() }
                        componentsLoading = false
                    }
                },
                onSave = { notes, startTime, endTime ->
                    saving = true
                    saveError = null
                    scope.launch {
                        runCatching { SupabaseRepository.updateTaskDetails(task, notes, startTime, endTime) }
                            .onSuccess {
                                onTaskUpdated(task.copy(progressNotes = notes, startTime = startTime, endTime = endTime))
                                editingTask = null
                            }
                            .onFailure { saveError = it.userMessage() }
                        saving = false
                    }
                }
            )
        }

    managingComponentsTask?.let { task ->
        TaskComponentsDialog(
            task = task,
            inventory = inventoryComponents,
            loading = componentsLoading,
            saving = componentsSaving,
            error = componentsError,
            onDismiss = { if (!componentsSaving) managingComponentsTask = null },
            onSave = { rowId, componentId, quantity ->
                componentsSaving = true
                componentsError = null
                scope.launch {
                    runCatching {
                        SupabaseRepository.saveTaskComponent(task.id, rowId, componentId, quantity)
                        SupabaseRepository.loadTasks(employee.id).firstOrNull { it.id == task.id }
                            ?: error("Lavorazione non trovata dopo l'aggiornamento")
                    }.onSuccess { updatedTask ->
                        onTaskUpdated(updatedTask)
                        editingTask = updatedTask
                        managingComponentsTask = updatedTask
                    }.onFailure { componentsError = it.userMessage() }
                    componentsSaving = false
                }
            },
            onRemove = { rowId ->
                componentsSaving = true
                componentsError = null
                scope.launch {
                    runCatching {
                        SupabaseRepository.removeTaskComponent(rowId)
                        SupabaseRepository.loadTasks(employee.id).firstOrNull { it.id == task.id }
                            ?: error("Lavorazione non trovata dopo la rimozione")
                    }.onSuccess { updatedTask ->
                        onTaskUpdated(updatedTask)
                        editingTask = updatedTask
                        managingComponentsTask = updatedTask
                    }.onFailure { componentsError = it.userMessage() }
                    componentsSaving = false
                }
            }
        )
    }

    signingTask?.let { task ->
        SignatureDialog(
            task = task,
            saving = signing,
            error = saveError,
            onDismiss = { if (!signing) signingTask = null },
            onSave = { signature ->
                signing = true
                scope.launch {
                    runCatching { SupabaseRepository.saveTaskSignature(task, signature) }
                        .onSuccess { reportUrl ->
                            onTaskUpdated(task.copy(pdfReportUrl = reportUrl.orEmpty()))
                            signingTask = null
                        }
                        .onFailure { saveError = it.userMessage() }
                    signing = false
                }
            }
        )
    }
}

@Composable
internal fun TodayScreen(
    employee: EmployeeProfile,
    tasks: List<EmployeeTask>,
    tasksLoading: Boolean,
    tasksError: String?,
    onOpen: (String) -> Unit,
    onOpenTask: (EmployeeTask) -> Unit,
    onRefresh: () -> Unit,
    clockContent: @Composable () -> Unit
) {
    var assignedVehicles by remember(employee.id) { mutableStateOf<List<EmployeeVehicle>>(emptyList()) }
    var vehicleLoadError by remember(employee.id) { mutableStateOf<String?>(null) }
    var selectedVehicle by remember { mutableStateOf<EmployeeVehicle?>(null) }
    LaunchedEffect(employee.id) {
        try {
            assignedVehicles = SupabaseRepository.loadVehicles(employee.id).filter {
                it.assignmentId != null && it.assignedUserId == employee.id
            }
            vehicleLoadError = null
        } catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            vehicleLoadError = "Impossibile caricare il mezzo assegnato: ${failure.userMessage()}"
        }
    }
    val date = LocalDate.now()
    val displayDate = date.format(DateTimeFormatter.ofPattern("EEEE d MMMM", Locale.ITALIAN))
        .replaceFirstChar { it.titlecase(Locale.ITALIAN) }
    val todaysTasks = tasksForDay(tasks, date)

    Text(displayDate, color = Muted, fontSize = 14.sp)
    Text("Ciao, ${employee.firstName.ifBlank { employee.displayName }}", color = Ink, fontSize = 30.sp, lineHeight = 36.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 4.dp, bottom = 20.dp))
    clockContent()
    if (assignedVehicles.isNotEmpty()) {
        Spacer(Modifier.height(16.dp))
        assignedVehicles.forEach { vehicle ->
            Surface(
                onClick = { selectedVehicle = vehicle },
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(18.dp),
                color = Color.White,
                border = BorderStroke(1.dp, Forest.copy(alpha = 0.22f))
            ) {
                Row(
                    Modifier.fillMaxWidth().padding(16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    Icon(Icons.Default.DirectionsCar, null, tint = Forest, modifier = Modifier.size(30.dp))
                    Column(Modifier.weight(1f)) {
                        Text("MEZZO IN CARICO", color = Forest, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                        Text(vehicle.name, color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                        Text(
                            "${vehicle.plate} · ${if (vehicle.ownership == "noleggio") "A noleggio" else "Aziendale"}",
                            color = Muted, fontSize = 13.sp
                        )
                    }
                    Icon(Icons.Default.ChevronRight, null, tint = Muted)
                }
            }
            Spacer(Modifier.height(8.dp))
        }
    }
    vehicleLoadError?.let { FeedbackCard(it, isError = true) }
    Spacer(Modifier.height(24.dp))
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
        Text("I lavori di oggi", color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        TextButton(onClick = { onOpen("CALENDAR") }) { Text("Calendario") }
    }
    Spacer(Modifier.height(8.dp))
    when {
        tasksLoading -> CircularProgressIndicator(color = Forest, modifier = Modifier.size(24.dp), strokeWidth = 2.dp)
        tasksError != null -> FeedbackCard(tasksError, onRetry = onRefresh)
        todaysTasks.isEmpty() -> FeedbackCard("Non hai lavori pianificati per oggi.", isError = false)
        else -> todaysTasks.take(3).forEach { task -> TaskCard(task, onClick = { onOpenTask(task) }) }
    }
    TextButton(onClick = { onOpen(Destination.TASKS.name) }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
        Text(if (todaysTasks.size > 3) "Vedi tutti i lavori (${todaysTasks.size} oggi)" else "Vedi tutti i tuoi lavori")
        Icon(Icons.Default.ChevronRight, null)
    }
    Spacer(Modifier.height(20.dp))
    Text("Ti serve altro?", color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold)
    Spacer(Modifier.height(12.dp))
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        QuickAction("Richieste", Icons.Default.AddCircle, Modifier.weight(1f)) { onOpen("REQUESTS") }
        QuickAction("Mezzi", Icons.Default.DirectionsCar, Modifier.weight(1f)) { onOpen("VEHICLES") }
        QuickAction("Consegne", Icons.Default.Inventory2, Modifier.weight(1f)) { onOpen("DELIVERY") }
    }
    selectedVehicle?.let { vehicle ->
        AlertDialog(
            onDismissRequest = { selectedVehicle = null },
            title = { Text("Mezzo in carico") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Hai in carico questo mezzo.")
                    Text("Mezzo: ${vehicle.name}")
                    Text("Targa: ${vehicle.plate}")
                    Text("Categoria: ${if (vehicle.ownership == "noleggio") "A noleggio" else "Aziendale"}")
                    Text("Tipo: ${vehicle.type.ifBlank { "Non disponibile" }}")
                    val makeModel = listOf(vehicle.brand, vehicle.model).filter(String::isNotBlank).joinToString(" ")
                    if (makeModel.isNotBlank()) Text("Marca e modello: $makeModel")
                    Text("Presa in carico: ${vehicle.assignmentStartDate?.takeIf(String::isNotBlank) ?: "Non disponibile"} · ${vehicle.assignmentStartTime?.takeIf(String::isNotBlank)?.take(5) ?: "Non disponibile"}")
                    vehicle.assignmentDestination?.takeIf(String::isNotBlank)?.let { Text("Destinazione: $it") }
                    vehicle.startingKilometers?.takeIf(String::isNotBlank)?.let { Text("Km alla presa: $it") }
                    vehicle.assignmentNote?.takeIf(String::isNotBlank)?.let { Text("Note: $it") }
                }
            },
            confirmButton = { TextButton(onClick = { selectedVehicle = null }) { Text("Chiudi") } }
        )
    }
}

@Composable
private fun QuickAction(label: String, icon: androidx.compose.ui.graphics.vector.ImageVector, modifier: Modifier, onClick: () -> Unit) {
    Surface(onClick = onClick, modifier = modifier, shape = RoundedCornerShape(16.dp), color = Color.White, border = BorderStroke(1.dp, Line)) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 18.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(icon, contentDescription = null, tint = Forest, modifier = Modifier.size(26.dp))
            Spacer(Modifier.height(10.dp))
            Text(label, color = Ink, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
internal fun TaskCard(
    task: EmployeeTask,
    onClick: (() -> Unit)? = null,
    onSign: (() -> Unit)? = null,
    onReport: (() -> Unit)? = null
) {
    val priorityColor = if (task.priority.lowercase() == "alta") EmployeeColors.Error else Muted
    val isTaskComplete = task.status.lowercase() in setOf("completato", "completata")
    val taskStatusColor = if (isTaskComplete) EmployeeColors.Success else Forest
    Surface(
        modifier = Modifier.fillMaxWidth().padding(bottom = 10.dp).then(if (onClick != null) Modifier.clickable { onClick() } else Modifier),
        shape = RoundedCornerShape(20.dp),
        color = Color.White,
        border = BorderStroke(1.dp, Line)
    ) {
        Column(Modifier.padding(18.dp)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Surface(color = if (isTaskComplete) EmployeeColors.SuccessSoft else EmployeeColors.PrimarySoft, shape = RoundedCornerShape(8.dp)) {
                    Text(task.status.replace('_', ' ').replace('-', ' ').replaceFirstChar { it.titlecase(Locale.ITALIAN) }, color = taskStatusColor, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp))
                }
                if (task.priority.lowercase() == "alta") Text("Priorità alta", color = priorityColor, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            }
            Spacer(Modifier.height(12.dp))
            Text(task.title, color = Ink, fontSize = 18.sp, lineHeight = 24.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            task.parentTaskId?.let {
                Text("${taskInterventionLabel(task.visitKind, task.title)} · Lavorazione principale: $it", color = Forest, fontSize = 12.sp,
                    modifier = Modifier.padding(top = 4.dp))
            }
            if (task.clientName.isNotBlank()) {
                Text(task.clientName, color = Muted, fontSize = 14.sp, modifier = Modifier.padding(top = 4.dp))
            }
            val address = listOf(task.clientAddress, task.clientCity).filter(String::isNotBlank).joinToString(", ")
            if (address.isNotBlank()) Text(address, color = Muted, fontSize = 13.sp, modifier = Modifier.padding(top = 4.dp))
            val taskSchedules = task.schedules.ifEmpty {
                task.calendarDates.map { TaskSchedule(it, task.startTime.take(5), task.endTime.take(5)) }
            }
            val upcoming = nextTaskSchedule(taskSchedules)
            if (upcoming != null) {
                val hours = listOf(upcoming.startTime, upcoming.endTime).filter(String::isNotBlank).joinToString(" - ")
                Text(
                    "Prossimo intervento · ${displayDate(upcoming.date)}${if (hours.isNotBlank()) " · $hours" else ""}",
                    color = Ink, fontSize = 13.sp, fontWeight = FontWeight.Medium, modifier = Modifier.padding(top = 10.dp)
                )
            } else if (!task.isFinished && taskSchedules.isEmpty()) {
                Text("Prossimo intervento non programmato", color = Muted, fontSize = 13.sp, modifier = Modifier.padding(top = 10.dp))
            }
            Spacer(Modifier.height(10.dp))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text("Avanzamento", color = Muted, fontSize = 12.sp)
                Text("${task.progress.coerceIn(0, 100)}%", color = Ink, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
            Spacer(Modifier.height(5.dp))
            LinearProgressIndicator(
                progress = { task.progress.coerceIn(0, 100) / 100f },
                modifier = Modifier.fillMaxWidth(),
                color = Forest,
                trackColor = Line
            )
            if (onClick != null) {
                Row(Modifier.fillMaxWidth().padding(top = 16.dp), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    Text("Apri lavoro", color = Forest, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                    Icon(Icons.Default.ChevronRight, null, tint = Forest, modifier = Modifier.size(20.dp))
                }
            }
            if (task.status in setOf("completato", "completata")) {
                Spacer(Modifier.height(8.dp))
                if (task.pdfReportUrl.isNotBlank() && onReport != null) {
                    TextButton(onClick = onReport) { Text("Apri report PDF", color = Forest) }
                } else if (onSign != null) {
                    TextButton(onClick = onSign) { Text("Firma cliente e genera PDF", color = Forest) }
                }
            }
        }
    }
}

@Composable
internal fun MoreScreen(employee: EmployeeProfile, verificationAllowed: Boolean, onOpen: (String) -> Unit, onSignOut: () -> Unit, attendancePendingCount: Int = 0) {
    SectionHeading("Servizi", "Gli strumenti che ti servono, in un solo posto.")
    ServiceRow("Orari e timbrature", "Il tuo turno e lo storico mensile", Icons.Default.Schedule) { onOpen("HOURS") }
    ServiceRow("Orari modificati${if (attendancePendingCount > 0) " ($attendancePendingCount)" else ""}", "Le variazioni alle tue timbrature", Icons.Default.Schedule) { onOpen("HOUR_CHANGES") }
    ServiceRow("Calendario", "I lavori dei prossimi giorni", Icons.Default.CalendarToday) { onOpen("CALENDAR") }
    ServiceRow("Richieste", "Ferie, permessi e materiali", Icons.Default.AddCircle) { onOpen("REQUESTS") }
    ServiceRow("Mezzi", "Prendi o restituisci un veicolo", Icons.Default.DirectionsCar) { onOpen("VEHICLES") }
    ServiceRow("Consegne kit", "Scansiona e conferma i componenti", Icons.Default.Inventory2) { onOpen("DELIVERY") }
    if (verificationAllowed) ServiceRow("Verifiche", "Schede, gruppi e verifiche elettriche", Icons.Default.FactCheck) { onOpen("VERIFICATIONS") }
    ServiceRow("Profilo", employee.displayName, Icons.Default.Person) { onOpen("PROFILE") }
    if (canUseInternalCommunications(employee.role)) {
        SectionHeading("Titolare", "Il filo diretto con l'ufficio.")
        ServiceRow("Comunicazioni Interne", "Messaggi, risposte e allegati", Icons.Default.Notifications) { onOpen("INTERNAL_COMMUNICATIONS") }
    }
    Spacer(Modifier.height(12.dp))
    HorizontalDivider(color = Line)
    TextButton(onClick = onSignOut, modifier = Modifier.fillMaxWidth().padding(top = 8.dp)) { Text("Esci dall'account", color = EmployeeColors.Error) }
}

@Composable
internal fun SummaryTile(label: String, value: String, modifier: Modifier = Modifier) {
    Surface(modifier, shape = RoundedCornerShape(12.dp), color = Color.White) {
        Column(Modifier.padding(14.dp)) {
            Text(value, color = Forest, fontSize = 22.sp, fontWeight = FontWeight.Bold)
            Text(label, color = Muted, fontSize = 12.sp)
        }
    }
}

private const val INVALID_CREDENTIALS_MESSAGE = "Credenziali errate"

internal fun Throwable.loginErrorMessage(): String {
    val authError = generateSequence(this) { it.cause }
        .mapNotNull(Throwable::message)
        .joinToString(" ")
        .lowercase(Locale.ROOT)
    val invalidCredentials = listOf(
        "invalid login credentials",
        "invalid_credentials",
        "invalid_grant",
        "email or password",
        "wrong password",
        "invalid password"
    ).any(authError::contains)
    return if (invalidCredentials) INVALID_CREDENTIALS_MESSAGE else userMessage()
}

private fun Throwable.userMessage(): String =
    message?.takeIf(String::isNotBlank) ?: "Non è stato possibile completare l'operazione. Riprova."
