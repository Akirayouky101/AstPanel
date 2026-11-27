package it.zgimpianti.amministratori

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Key
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun StatusMessage(message: String, error: Boolean = false) {
    Box(Modifier.padding(horizontal = 16.dp)) { AdminFeedback(message, error) }
}

@Composable
fun LoadingScreen() {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
}

@Composable
fun LoginScreen(busy: Boolean, onLogin: (String, String) -> Unit) {
    var email by rememberSaveable { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).imePadding()
        .padding(horizontal = 24.dp, vertical = 32.dp), verticalArrangement = Arrangement.Center) {
        Image(painterResource(R.drawable.zg_official_logo_transparent), "ZG Impianti S.R.L.",
            Modifier.fillMaxWidth().height(68.dp), contentScale = ContentScale.Fit)
        Spacer(Modifier.height(40.dp))
        Text("Il tuo ufficio,\novunque.", color = AdminColors.Ink, fontSize = 36.sp, lineHeight = 42.sp, fontWeight = FontWeight.Bold)
        Text("Anagrafiche, attivita e gestione. Tutto qui.", color = AdminColors.Muted, fontSize = 16.sp,
            modifier = Modifier.padding(top = 12.dp, bottom = 24.dp))
        OutlinedTextField(email, { email = it }, label = { Text("Email") }, singleLine = true,
            leadingIcon = { Icon(Icons.Default.Email, null, tint = AdminColors.Primary) },
            shape = RoundedCornerShape(14.dp),
            colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = AdminColors.Line),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email), enabled = !busy, modifier = Modifier.fillMaxWidth())
        Spacer(Modifier.height(14.dp))
        PasswordField(password, { password = it }, "Password", !busy)
        Spacer(Modifier.height(22.dp))
        Button(onClick = { onLogin(email, password); password = "" }, enabled = !busy && email.isNotBlank() && password.isNotBlank(),
            shape = RoundedCornerShape(14.dp), modifier = Modifier.fillMaxWidth().height(56.dp)) {
            if (busy) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp, color = Color.White)
            else Text("Accedi", fontSize = 16.sp, fontWeight = FontWeight.Bold)
        }
        Text("ZG Amministratori · Accesso riservato agli utenti abilitati dall'ufficio.",
            Modifier.padding(top = 16.dp), color = AdminColors.Muted, style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
fun AccessBlockedScreen(busy: Boolean, onRetry: () -> Unit) {
    Column(Modifier.fillMaxSize().padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        AdminHeading("Accesso non disponibile")
        Text("I dati sono nascosti finche il server non conferma sessione, ruolo e abilitazione. Se l'accesso e stato revocato, richiedere la riattivazione dal pannello web.")
        Button(onClick = onRetry, enabled = !busy) { Text("Verifica di nuovo") }
    }
}

@Composable
fun PasswordField(value: String, onChange: (String) -> Unit, label: String, enabled: Boolean) {
    var visible by remember { mutableStateOf(false) }
    OutlinedTextField(
        value, onChange, label = { Text(label) }, singleLine = true, enabled = enabled,
        visualTransformation = if (visible) VisualTransformation.None else PasswordVisualTransformation(),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
        leadingIcon = { Icon(Icons.Default.Lock, null, tint = AdminColors.Primary) },
        shape = RoundedCornerShape(14.dp),
        colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = AdminColors.Line),
        trailingIcon = {
            IconButton(onClick = { visible = !visible }) {
                Icon(if (visible) Icons.Default.VisibilityOff else Icons.Default.Visibility, if (visible) "Nascondi password" else "Mostra password")
            }
        },
        modifier = Modifier.fillMaxWidth()
    )
}

@Composable
fun PasswordScreen(required: Boolean, busy: Boolean, onSave: (String, String) -> Unit) {
    var password by remember { mutableStateOf("") }
    var confirmation by remember { mutableStateOf("") }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).imePadding().padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        if (required) AdminHeading("Primo accesso")
        Text("Scegli una password di almeno 8 caratteri. ${if (required) "Devi cambiarla prima di accedere ai moduli." else ""}")
        PasswordField(password, { password = it }, "Nuova password", !busy)
        PasswordField(confirmation, { confirmation = it }, "Conferma password", !busy)
        Button(onClick = { onSave(password, confirmation); password = ""; confirmation = "" },
            enabled = !busy && password.length >= 8 && password == confirmation,
            shape = RoundedCornerShape(14.dp), modifier = Modifier.fillMaxWidth().height(56.dp)) { Text("Salva password") }
    }
}

@Composable
fun HomeScreen(profile: AdminUser?, onUsers: () -> Unit, onPassword: () -> Unit, onDirectory: (DirectoryKind) -> Unit,
    onReservations: () -> Unit, onWarehouse: (WarehouseModule) -> Unit, onRequests: () -> Unit, onSites: () -> Unit,
    onReports: () -> Unit, onInternalCommunications: () -> Unit, onCalendar: () -> Unit, onHours: () -> Unit, onVehicles: () -> Unit,
    onTasks: () -> Unit) {
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        item {
            AdminHeading("Benvenuto, ${profile?.nome.orEmpty()}", "ZG Amministratori · Il tuo ufficio, ovunque.")
        }
        items(adminAreas) { area ->
            Column {
                AdminHeading(area.title)
                area.modules.forEach { module ->
                    AdminServiceRow(module.title, if (module.available) when (module.title) {
                        "Utenti" -> "Account, ruoli e abilitazioni"
                        "Clienti" -> "Contatti, sedi e riferimenti"
                        "Impegni" -> "Prenotazioni prodotti e disponibilita"
                        "Prodotti" -> "Catalogo, giacenze e movimenti"
                        "Ordini fornitori" -> "Acquisti, ricezioni e seriali"
                        "Kit" -> "Preparazione, picking e consegna"
                        "Richieste" -> "Richieste dei dipendenti e risposte"
                        "Lavorazioni" -> "Elenco e dettagli · Funzioni parziali"
                        "Riepilogo cantieri" -> "Persone, materiali e avanzamento"
                        "Relazioni tecniche" -> "Relazioni e dichiarazioni degli interventi"
                        "Calendario" -> "Blocchi e assenze · Funzioni parziali"
                        "Orari" -> "Registro e approvazioni · Funzioni parziali"
                        "Mezzi" -> "Flotta e assegnazioni · Funzioni parziali"
                        "Comunicazioni interne" -> "Conversazioni riservate con l'ufficio"
                        else -> "Anagrafiche, contatti e prodotti"
                    } else "Da realizzare", moduleIcon(module.title), enabled = module.available, onClick = {
                        when (module.title) {
                            "Clienti" -> onDirectory(DirectoryKind.CLIENTS)
                            "Fornitori" -> onDirectory(DirectoryKind.SUPPLIERS)
                            "Impegni" -> onReservations()
                            "Prodotti" -> onWarehouse(WarehouseModule.PRODUCTS)
                            "Ordini fornitori" -> onWarehouse(WarehouseModule.ORDERS)
                            "Kit" -> onWarehouse(WarehouseModule.KITS)
                            "Richieste" -> onRequests()
                            "Lavorazioni" -> onTasks()
                            "Riepilogo cantieri" -> onSites()
                            "Relazioni tecniche" -> onReports()
                            "Calendario" -> onCalendar()
                            "Orari" -> onHours()
                            "Mezzi" -> onVehicles()
                            "Comunicazioni interne" -> onInternalCommunications()
                            else -> onUsers()
                        }
                    })
                }
            }
        }
        item { AdminServiceRow("Cambia la mia password", "Sicurezza dell'account", Icons.Default.Key, onClick = onPassword) }
    }
}

@Composable
fun ChoiceField(label: String, value: String, options: List<String>, enabled: Boolean, onChange: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box(Modifier.fillMaxWidth()) {
        OutlinedButton(onClick = { expanded = true }, enabled = enabled, modifier = Modifier.fillMaxWidth()) {
            Text("$label: ${value.ifBlank { "Tutti" }}")
        }
        DropdownMenu(expanded, { expanded = false }) {
            options.forEach { option ->
                DropdownMenuItem(text = { Text(option.ifBlank { "Tutti" }) }, onClick = { expanded = false; onChange(option) })
            }
        }
    }
}

@Composable
fun UsersScreen(state: AdminState, onRefresh: () -> Unit, onEdit: (AdminUser?) -> Unit, onExport: () -> Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    var role by rememberSaveable { mutableStateOf("") }
    var status by rememberSaveable { mutableStateOf("") }
    val visible = remember(state.users, query, role, status) { filterUsers(state.users, query, role, status) }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(horizontal = 20.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            AdminHeading("Utenti", "Account e abilitazioni")
            Text("${state.users.size} totali - ${state.users.count { it.stato == "attivo" }} attivi - ${state.users.count { it.stato == "sospeso" }} sospesi")
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { onEdit(null) }, enabled = !state.busy) { Text("Nuovo utente") }
                OutlinedButton(onClick = onRefresh, enabled = !state.busy) { Text("Aggiorna") }
            }
            TextButton(onClick = onExport, enabled = !state.busy) { Text("Esporta tutti gli utenti (CSV)") }
        }
        item {
            OutlinedTextField(query, { query = it }, label = { Text("Cerca nome, email o telefono") },
                leadingIcon = { Icon(Icons.Default.Search, null) }, shape = RoundedCornerShape(14.dp),
                singleLine = true, modifier = Modifier.fillMaxWidth())
            ChoiceField("Ruolo", role, listOf("") + userRoles, !state.busy) { role = it }
            ChoiceField("Stato", status, listOf("") + userStatuses, !state.busy) { status = it }
            if (query.isNotBlank() || role.isNotBlank() || status.isNotBlank()) {
                TextButton(onClick = { query = ""; role = ""; status = "" }) { Text("Azzera filtri") }
            }
            Text("${visible.size} risultati", style = MaterialTheme.typography.labelLarge)
        }
        if (visible.isEmpty()) item { AdminFeedback("Nessun utente trovato.", error = false) }
        items(visible, key = { it.id }) { user ->
            Card(onClick = { onEdit(user) }, enabled = !state.busy, modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(16.dp), colors = CardDefaults.cardColors(containerColor = Color.White),
                border = BorderStroke(1.dp, AdminColors.Line)) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(user.displayName, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                    Text("${user.ruolo} - ${user.stato}", color = AdminColors.Primary)
                    if (user.ruolo != "esterno") Text(user.email, color = AdminColors.Muted)
                    if (!user.telefono.isNullOrBlank()) Text(user.telefono, color = AdminColors.Muted)
                    if (user.appEnabled) Text("App amministratori abilitata", style = MaterialTheme.typography.labelMedium)
                    Text("Dettagli e modifica", style = MaterialTheme.typography.labelSmall)
                }
            }
        }
    }
}

@Composable
fun UserFormScreen(
    state: AdminState,
    onSave: (UserInput) -> Unit,
    onDelete: (AdminUser) -> Unit,
    onAppAccess: (AdminUser, Boolean) -> Unit,
    onVerificationAccess: (AdminUser, Boolean) -> Unit
) {
    val user = state.editing
    // I dati anagrafici sopravvivono alla rotazione; le password restano solo in memoria.
    var nome by rememberSaveable(user?.id) { mutableStateOf(user?.nome.orEmpty()) }
    var cognome by rememberSaveable(user?.id) { mutableStateOf(user?.cognome.orEmpty()) }
    var email by rememberSaveable(user?.id) { mutableStateOf(user?.email.orEmpty()) }
    var phone by rememberSaveable(user?.id) { mutableStateOf(user?.telefono.orEmpty()) }
    var role by rememberSaveable(user?.id) { mutableStateOf(user?.ruolo ?: "dipendente") }
    var status by rememberSaveable(user?.id) { mutableStateOf(user?.stato ?: "attivo") }
    var password by remember(user?.id) { mutableStateOf("") }
    var confirmDelete by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).imePadding().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        OutlinedTextField(nome, { nome = it }, label = { Text("Nome *") }, enabled = !state.busy, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(cognome, { cognome = it }, label = { Text("Cognome *") }, enabled = !state.busy, modifier = Modifier.fillMaxWidth())
        if (role != "esterno") {
            OutlinedTextField(email, { email = it }, label = { Text("Email di accesso *") }, enabled = !state.busy,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email), singleLine = true, modifier = Modifier.fillMaxWidth())
        }
        ChoiceField("Ruolo", role, userRoles, !state.busy) {
            if (role == "esterno" && it != "esterno") email = ""
            role = it
        }
        ChoiceField("Stato", status, userStatuses, !state.busy) { status = it }
        OutlinedTextField(phone, { phone = it }, label = { Text("Telefono") }, enabled = !state.busy, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone), modifier = Modifier.fillMaxWidth())
        if (user != null && user.ruolo != "esterno" && role != "esterno") {
            PasswordField(password, { password = it }, "Nuova password (facoltativa)", !state.busy)
        }
        Button(onClick = { onSave(UserInput(nome.trim(), cognome.trim(), email.trim(), phone.trim(), role, status, password)); password = "" },
            enabled = !state.busy, shape = RoundedCornerShape(14.dp), modifier = Modifier.fillMaxWidth().height(56.dp)) { Text("Salva utente") }
        if (user == null) {
            Text("Per gli utenti con accesso viene generata una password temporanea. Le abilitazioni si gestiscono dopo il salvataggio.")
        } else {
            if (user.ruolo == "esterno" && role != "esterno") Text("Verra creato un account con password temporanea.")
            if (user.ruolo != "esterno" && role == "esterno") Text("Salvando come esterno, le credenziali di accesso verranno eliminate.")
            HorizontalDivider()
            Text("Abilitazioni salvate immediatamente", style = MaterialTheme.typography.titleMedium)
            Text("I controlli usano ruolo e stato gia salvati, non le modifiche ancora da confermare.", style = MaterialTheme.typography.bodySmall)
            AccessSwitch("App amministratori", user.appEnabled, !state.busy && (user.canEnableApp || user.appEnabled)) { onAppAccess(user, it) }
            if (!user.canEnableApp) Text("Richiede un utente attivo con credenziali. Per un esterno, salva prima un ruolo con accesso.", style = MaterialTheme.typography.bodySmall)
            Text("Il flag concede accesso completo all'app, inclusa la gestione delle abilitazioni, indipendentemente dal ruolo.", style = MaterialTheme.typography.bodySmall)
            if (user.ruolo != "esterno") {
                state.verificationError?.let { StatusMessage("Abilitazione Verifiche non caricata: $it", true) }
                state.verification?.takeIf { it.canManage }?.let {
                    AccessSwitch("Verifiche (web e app dipendenti)", it.enabled, !state.busy) { enabled -> onVerificationAccess(user, enabled) }
                }
            }
            HorizontalDivider()
            Text("Creato: ${user.createdAt.orEmpty()}", style = MaterialTheme.typography.bodySmall)
            Text("Aggiornato: ${user.updatedAt ?: "Non disponibile"}", style = MaterialTheme.typography.bodySmall)
            OutlinedButton(onClick = { confirmDelete = true }, enabled = !state.busy && user.id != state.profile?.id, modifier = Modifier.fillMaxWidth()) {
                Text("Elimina utente", color = MaterialTheme.colorScheme.error)
            }
        }
    }
    if (confirmDelete && user != null) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text("Eliminare ${user.displayName}?") },
            text = { Text("L'operazione elimina profilo e credenziali. Se ci sono lavorazioni o altri dati collegati, potrebbe essere necessario disattivare l'utente invece di eliminarlo.") },
            confirmButton = { TextButton(onClick = { confirmDelete = false; onDelete(user) }) { Text("Elimina") } },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("Annulla") } }
        )
    }
}

@Composable
fun AccessSwitch(label: String, checked: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(label, Modifier.weight(1f))
        Switch(checked = checked, onCheckedChange = onChange, enabled = enabled)
    }
}
