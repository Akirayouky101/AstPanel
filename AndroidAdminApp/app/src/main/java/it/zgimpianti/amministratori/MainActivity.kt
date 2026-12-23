package it.zgimpianti.amministratori

import android.os.Bundle
import android.content.Intent
import android.content.ClipData
import androidx.core.content.FileProvider
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kotlinx.coroutines.delay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.flow.MutableStateFlow
import java.io.IOException
import java.io.File
import java.util.UUID
import it.zgimpianti.dipendenti.InternalCommunicationsContent
import it.zgimpianti.dipendenti.InternalCommunicationsColors

class MainActivity : ComponentActivity() {
    private val pendingPush = MutableStateFlow<Triple<String, String, String>?>(null)

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        acceptPushIntent(intent)
    }

    private fun acceptPushIntent(intent: Intent?) {
        val user = intent?.getStringExtra(AdminPush.USER_EXTRA)
        val request = intent?.getStringExtra(AdminPush.REQUEST_EXTRA)
        val thread = intent?.getStringExtra(AdminPush.INTERNAL_EXTRA)
        if (!user.isNullOrBlank()) {
            if (!thread.isNullOrBlank()) pendingPush.value = Triple(user, thread, "admin_internal")
            else if (!request.isNullOrBlank()) pendingPush.value = Triple(user, request, "admin_request")
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        acceptPushIntent(intent)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        enableEdgeToEdge()
        val showIntro = appIntroLaunchState.claim(savedInstanceState != null)
        setContent {
            AdminTheme {
                val context = LocalContext.current
                val updates: AdminUpdateViewModel = viewModel(factory = viewModelFactory {
                    initializer { AdminUpdateViewModel(AndroidAdminUpdates(context.applicationContext)) }
                })
                AdminUpdateGate(updates) {
                    val edition = when (ActiveSeasonalTheme) {
                        SeasonalTheme.AUTUMN -> AppIntroEdition.AUTUMN
                        SeasonalTheme.HALLOWEEN -> AppIntroEdition.HALLOWEEN
                        SeasonalTheme.STANDARD -> AppIntroEdition.OFFICIAL
                    }
                    AppIntro(showIntro, edition) {
                        val model: AdminViewModel = viewModel(factory = viewModelFactory {
                            initializer {
                                val repository = SupabaseAdminRepository()
                                AdminViewModel(repository) { AdminPush.signOut(context.applicationContext, repository) }
                            }
                        })
                        val repository = model.repository
                        val state by model.state.collectAsStateWithLifecycle()
                        val push by pendingPush.collectAsStateWithLifecycle()
                        LaunchedEffect(state.gate, state.profile?.id, state.busy, push) {
                            val target = push ?: return@LaunchedEffect
                            if (state.gate == AccessGate.READY && !state.busy) {
                                pendingPush.value = null
                                if (state.profile?.id == target.first) {
                                    if (target.third == "admin_internal") model.openInternalCommunications(target.second)
                                    else model.openRequests(target.second)
                                }
                            }
                        }
                        val owner = LocalLifecycleOwner.current
                        LaunchedEffect(owner, model) {
                            owner.lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
                                model.refreshAccess(hideUntilChecked = true)
                                while (true) {
                                    delay(30_000)
                                    if (model.state.value.gate != AccessGate.BLOCKED) model.refreshAccess()
                                }
                            }
                        }
                        BackHandler(state.gate == AccessGate.READY && state.page != AdminPage.HOME) { model.back() }
                        Surface(Modifier.fillMaxSize(), color = AdminColors.Canvas) {
                            AdminApp(state, model, repository)
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun AdminApp(state: AdminState, model: AdminViewModel, pushRepository: AdminRepository? = null) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle, state.page, state.gate) {
        if (state.page == AdminPage.HOURS && state.gate == AccessGate.READY) {
            lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
                while (true) delay(if (model.refreshHoursLive()) 60_000 else 1_000)
            }
        }
    }
    var confirmSignOut by remember { mutableStateOf(false) }
    var internalBack by remember { mutableStateOf<(() -> Unit)?>(null) }
    var calendarKitId by remember { mutableStateOf<String?>(null) }
    var refreshAfterKit by remember { mutableStateOf(false) }
    LaunchedEffect(state.page, state.busy, refreshAfterKit) {
        if (state.page != AdminPage.WAREHOUSE && state.page != AdminPage.CALENDAR) calendarKitId = null
        if (state.page == AdminPage.CALENDAR && refreshAfterKit && !state.busy) {
            refreshAfterKit = false
            model.openCalendar()
        }
    }
    val form = state.gate == AccessGate.READY && state.page in listOf(
        AdminPage.USER_FORM, AdminPage.DIRECTORY_FORM, AdminPage.SUPPLIER_PRODUCTS, AdminPage.PASSWORD)
    val export = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/csv")) { uri ->
        if (uri != null) model.exportUsers { csv ->
            withContext(Dispatchers.IO) {
                val stream = context.contentResolver.openOutputStream(uri)
                    ?: throw IOException("Impossibile aprire il documento selezionato.")
                stream.bufferedWriter(Charsets.UTF_8).use { it.write(csv) }
            }
        }
    }
    var hoursExport by rememberSaveable { mutableStateOf<List<String>?>(null) }
    val hoursExportLauncher = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/csv")) { uri ->
        val filters = hoursExport
        hoursExport = null
        if (uri != null && filters != null) model.exportHours(filters[0], filters[1], filters[2], filters[3], filters[4]) { csv ->
            withContext(Dispatchers.IO) {
                val stream = context.contentResolver.openOutputStream(uri)
                    ?: throw IOException("Impossibile aprire il documento selezionato.")
                stream.bufferedWriter(Charsets.UTF_8).use { it.write(csv) }
            }
        }
    }
    Scaffold(
        containerColor = AdminColors.Canvas,
        contentWindowInsets = WindowInsets.safeDrawing
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding)) {
            if (state.gate != AccessGate.LOGIN) AdminHeader(
                back = state.gate == AccessGate.READY && state.page != AdminPage.HOME,
                busy = state.busy, onBack = { if (state.page == AdminPage.INTERNAL_COMMUNICATIONS) internalBack?.invoke() ?: model.back() else model.back() },
                onSignOut = if (state.gate in listOf(AccessGate.READY, AccessGate.PASSWORD, AccessGate.BLOCKED))
                    { { confirmSignOut = true } } else null)
            if (state.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
            if (!form && state.gate != AccessGate.LOGIN) state.error?.let { StatusMessage(it, error = true) }
            if (!form) state.notice?.let { StatusMessage(it) }
            if (state.gate == AccessGate.READY && state.profile != null && pushRepository != null)
                AdminPushSetup(state.profile, pushRepository)
            Box(Modifier.weight(1f).then(if (form) Modifier.clearAndSetSemantics {} else Modifier)) {
                if (state.page in listOf(AdminPage.WAREHOUSE, AdminPage.REQUESTS, AdminPage.SITES, AdminPage.TASKS, AdminPage.REPORTS, AdminPage.INTERNAL_COMMUNICATIONS, AdminPage.CALENDAR, AdminPage.HOURS, AdminPage.VEHICLES) && state.gate in listOf(AccessGate.READY, AccessGate.CHECKING)) {
                    val checking = state.gate == AccessGate.CHECKING
                    CompositionLocalProvider(LocalWarehouseChecking provides checking) {
                        WarehouseAccessShield(checking) {
                            when {
                                state.page == AdminPage.REQUESTS -> AdminRequestsScreen(state.requestsData, state.busy, { model.openRequests() }, model::decideRequest, state.requestsOpenId)
                                state.page == AdminPage.SITES -> AdminSitesScreen(state.sitesData, state.busy, model::openSites)
                                state.page == AdminPage.TASKS -> AdminTasksScreen(state.tasksData, state.busy, state.error, model::openTasks, model::updateTask, model::loadTaskCreateOptions, state.taskCreatePending, model::setTaskCreatePending, model.repository::taskWorkSummary)
                                state.page == AdminPage.CALENDAR -> AdminCalendarScreen(state.calendarData, state.busy, model::openCalendar, model::runCalendar, state.error,
                                    state.tasksData, model::prepareCalendarTaskCreation, state.taskCreatePending,
                                    model::setTaskCreatePending, model::createCalendarTask,
                                    calendarKitId, state.warehouseData, model::runWarehouse,
                                    { calendarKitId = null }, { calendarKitId = null; refreshAfterKit = true })
                                state.page == AdminPage.HOURS -> AdminHoursScreen(state.hoursData, state.hoursStart, state.hoursEnd, state.busy, model::openHours, model::decideHours, model::createHours, model::historyHours, model::deleteHours, state.error,
                                    { start, end, search, type, status ->
                                        hoursExport = listOf(start, end, search, type, status)
                                        hoursExportLauncher.launch("orari_${start}_${end}.csv")
                                    }, state.hoursLive, { model.refreshHoursLive() }, state.hoursDataStale, model::editHours,
                                    { start, end, search, type, status ->
                                        model.exportHours(start, end, search, type, status,
                                            "Scegli l'app e completa l'invio; l'app non puo confermarlo.") { csv ->
                                            val file = withContext(Dispatchers.IO) {
                                                val directory = File(context.cacheDir, "internal-attachments")
                                                if (!directory.exists() && !directory.mkdirs()) throw IOException("Impossibile creare la cache allegati.")
                                                File(directory, "orari_${start}_${end}_${UUID.randomUUID()}.csv").also {
                                                    it.writeText(csv, Charsets.UTF_8)
                                                }
                                            }
                                            val uri = FileProvider.getUriForFile(context, "${context.packageName}.updates", file)
                                            val intent = Intent(Intent.ACTION_SEND).apply {
                                                this.type = "text/csv"
                                                putExtra(Intent.EXTRA_SUBJECT, "Resoconto orari $start - $end")
                                                putExtra(Intent.EXTRA_STREAM, uri)
                                                clipData = ClipData.newRawUri("Resoconto orari", uri)
                                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                            }
                                            context.startActivity(Intent.createChooser(intent, "Condividi resoconto"))
                                        }
                                    })
                                state.page == AdminPage.VEHICLES -> AdminVehiclesScreen(state.vehiclesData, state.busy, state.error, model::openVehicles, model::vehicleDetails, model::completeVehicleAssignment, model::saveVehicle, model::editVehicleAssignment, model::addVehicleMaintenance, { vehicleId, documentId -> model.openVehicleDocument(context, vehicleId, documentId) })
                                state.page == AdminPage.REPORTS -> AdminReportsScreen(state.reportsData, state.busy, state.error, model::openReports,
                                    model::saveReport, model::deleteReport, model::createReportClient)
                                state.page == AdminPage.INTERNAL_COMMUNICATIONS && state.profile != null -> {
                                    val service = remember(model.repository) { AdminInternalCommunications(model.repository) }
                                    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp)) {
                                        InternalCommunicationsContent(state.profile.id, state.profile.ruolo, service,
                                            InternalCommunicationsColors(AdminColors.Primary, AdminColors.PrimarySoft, AdminColors.Ink, AdminColors.Muted, AdminColors.Line),
                                            heading = { title, subtitle -> AdminHeading(title, subtitle) },
                                            feedback = { message, retry, error ->
                                                AdminFeedback(message, error)
                                                if (retry != null) TextButton(onClick = retry) { Text("Riprova") }
                                            }, initialThreadId = state.internalOpenId, onExit = model::back, registerBack = { internalBack = it })
                                    }
                                }
                                state.warehouseModule == WarehouseModule.ORDERS -> WarehouseOrdersScreen(state.warehouseData, state.busy, model::runWarehouse)
                                state.warehouseModule == WarehouseModule.PRODUCTS -> WarehouseProductsScreen(state.warehouseData, state.busy, model::runWarehouse)
                                else -> WarehouseKitsScreen(state.warehouseData, state.busy, model::runWarehouse,
                                    onScheduleTask = { kitId -> calendarKitId = kitId; model.openCalendar() })
                            }
                        }
                    }
                } else {
                when (state.gate) {
                    AccessGate.STARTING, AccessGate.CHECKING -> LoadingScreen()
                    AccessGate.LOGIN -> LoginScreen(state.busy, model::signIn)
                    AccessGate.BLOCKED -> AccessBlockedScreen(state.busy) { model.refreshAccess() }
                    AccessGate.PASSWORD -> PasswordScreen(true, state.busy, model::changePassword)
                    AccessGate.READY -> when (state.page) {
                        AdminPage.HOME -> HomeScreen(state.profile, model::openUsers, model::openPassword, model::openDirectory, model::openReservations, model::openWarehouse, { model.openRequests() }, model::openSites, model::openReports, { model.openInternalCommunications() }, model::openCalendar, { model.openHours() }, model::openVehicles, model::openTasks)
                        AdminPage.USERS, AdminPage.USER_FORM -> UsersScreen(state, model::openUsers, model::editUser) { export.launch("utenti.csv") }
                        AdminPage.DIRECTORY, AdminPage.DIRECTORY_FORM, AdminPage.SUPPLIER_PRODUCTS -> DirectoryScreen(state, model::openDirectory, model::editDirectory)
                        AdminPage.PASSWORD -> HomeScreen(state.profile, model::openUsers, model::openPassword, model::openDirectory, model::openReservations, model::openWarehouse, { model.openRequests() }, model::openSites, model::openReports, { model.openInternalCommunications() }, model::openCalendar, { model.openHours() }, model::openVehicles, model::openTasks)
                        AdminPage.RESERVATIONS -> ReservationsScreen(state, model)
                        AdminPage.WAREHOUSE -> Unit
                        AdminPage.REQUESTS -> Unit
                        AdminPage.SITES -> Unit
                        AdminPage.TASKS -> Unit
                        AdminPage.REPORTS -> Unit
                        AdminPage.INTERNAL_COMMUNICATIONS -> Unit
                        AdminPage.CALENDAR -> Unit
                        AdminPage.HOURS -> Unit
                        AdminPage.VEHICLES -> Unit
                    }
                }
                }
            }
            if (form) {
                val title = when (state.page) {
                    AdminPage.USER_FORM -> if (state.editing == null) "Nuovo utente" else "Modifica utente"
                    AdminPage.DIRECTORY_FORM -> if (state.directoryEditingId == null) "Nuovo ${state.directoryKind.singular}" else "Modifica ${state.directoryKind.singular}"
                    AdminPage.SUPPLIER_PRODUCTS -> "Prodotti associati"
                    else -> "Cambia password"
                }
                val subtitle = when (state.page) {
                    AdminPage.USER_FORM -> state.editing?.displayName ?: "Anagrafica e abilitazioni"
                    AdminPage.DIRECTORY_FORM, AdminPage.SUPPLIER_PRODUCTS -> state.directoryDraft.displayName().ifBlank { state.directoryKind.title }
                    else -> "ZG Amministratori"
                }
                AdminFormDialog(title, subtitle, state.busy, model::back) {
                    Column(Modifier.fillMaxSize()) {
                        if (state.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                        state.error?.let { StatusMessage(it, true) }
                        state.notice?.let { StatusMessage(it) }
                        Box(Modifier.weight(1f)) {
                            when (state.page) {
                                AdminPage.USER_FORM -> UserFormScreen(state, model::saveUser, model::deleteUser, model::setAppAccess, model::setVerificationAccess)
                                AdminPage.DIRECTORY_FORM -> DirectoryFormScreen(state, model)
                                AdminPage.SUPPLIER_PRODUCTS -> SupplierProductsScreen(state, model::openSupplierProducts)
                                else -> PasswordScreen(false, state.busy, model::changePassword)
                            }
                        }
                    }
                }
            }
            if ((state.gate == AccessGate.LOGIN || (state.gate == AccessGate.READY && state.page == AdminPage.WAREHOUSE)) && state.error != null) {
                val invalidCredentials = state.error == "Email o password non corrette."
                val warehouseSaved = state.page == AdminPage.WAREHOUSE && state.warehouseMutationSucceeded
                AlertDialog(onDismissRequest = model::dismissError,
                    title = { Text(if (warehouseSaved) "Operazione completata con avvisi" else if (state.page == AdminPage.WAREHOUSE) "Operazione non riuscita" else if (invalidCredentials) "Credenziali errate" else "Accesso non riuscito") },
                    text = { Text(if (warehouseSaved) "${state.notice}\n\n${state.error}" else if (invalidCredentials) "Controlla email e password e riprova." else state.error) },
                    confirmButton = { TextButton(onClick = model::dismissError) { Text("Ho capito") } })
            }
            if (confirmSignOut && state.gate in listOf(AccessGate.READY, AccessGate.PASSWORD, AccessGate.BLOCKED)) {
                AlertDialog(onDismissRequest = { confirmSignOut = false },
                    title = { Text("Uscire dall'account?") },
                    text = { Text("Tornerai al login e potrai accedere con un altro account inserendo email e password.") },
                    confirmButton = { TextButton(onClick = { confirmSignOut = false; model.signOut() }, enabled = !state.busy) { Text("Esci") } },
                    dismissButton = { TextButton(onClick = { confirmSignOut = false }) { Text("Resta qui") } })
            }
        }
    }
    state.temporaryPassword?.takeIf { state.gate == AccessGate.READY }?.let { password ->
        AlertDialog(
            onDismissRequest = {},
            title = { Text("Account creato") },
            text = { Text("Password temporanea:\n\n$password\n\nAnnotarla ora e comunicarla all'utente tramite un canale sicuro. Sara richiesto il cambio al primo accesso.") },
            confirmButton = { TextButton(onClick = model::dismissTemporaryPassword) { Text("Ho annotato la password") } }
        )
    }
    state.accessDialog?.let { message ->
        AlertDialog(
            onDismissRequest = model::dismissAccessDialog,
            title = { Text("Abilitazione richiesta") },
            text = { Text(message) },
            confirmButton = { TextButton(onClick = model::dismissAccessDialog) { Text("Ho capito") } }
        )
    }
}
