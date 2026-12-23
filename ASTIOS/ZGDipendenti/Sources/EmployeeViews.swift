import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

enum EmployeePalette {
    static let ink = Color(red: 48 / 255, green: 37 / 255, blue: 31 / 255)
    static let muted = Color(red: 120 / 255, green: 104 / 255, blue: 92 / 255)
    static let canvas = Color(red: 248 / 255, green: 243 / 255, blue: 237 / 255)
    static let line = Color(red: 229 / 255, green: 217 / 255, blue: 205 / 255)
    static let accent = Color(red: 117 / 255, green: 71 / 255, blue: 47 / 255)
    static let accentBright = Color(red: 232 / 255, green: 197 / 255, blue: 163 / 255)
    static let accentSoft = Color(red: 241 / 255, green: 226 / 255, blue: 211 / 255)
    static let success = accent
}

private struct AssignedVehicleHomeCard: View {
    let vehicle: EmployeeVehicle

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "car.fill")
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(EmployeePalette.accent, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 4) {
                Text("MEZZO IN CARICO")
                    .font(.caption.bold())
                    .foregroundStyle(EmployeePalette.accent)
                Text(vehicle.name)
                    .font(.headline)
                    .foregroundStyle(EmployeePalette.ink)
                Text("\(vehicle.plate) · \(vehicle.ownership == "noleggio" ? "A noleggio" : "Aziendale")")
                    .font(.subheadline)
                    .foregroundStyle(EmployeePalette.muted)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(EmployeePalette.muted)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(EmployeePalette.accent.opacity(0.2), lineWidth: 1))
    }
}

private struct EmployeeVehicleAssignmentDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let vehicle: EmployeeVehicle

    var body: some View {
        NavigationStack {
            List {
                Section("Mezzo assegnato a te") {
                    LabeledContent("Stato", value: "In tuo carico")
                    LabeledContent("Mezzo", value: vehicle.name)
                    LabeledContent("Targa", value: vehicle.plate)
                    LabeledContent("Categoria", value: vehicle.ownership == "noleggio" ? "A noleggio" : "Aziendale")
                    LabeledContent("Tipo", value: vehicle.type)
                    if let brand = vehicle.brand, !brand.isEmpty {
                        LabeledContent("Marca e modello", value: [brand, vehicle.model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " "))
                    }
                }
                Section("Presa in carico") {
                    LabeledContent("Data", value: vehicle.assignmentStartDate.flatMap { $0.isEmpty ? nil : $0 } ?? "Non disponibile")
                    LabeledContent("Ora", value: vehicle.assignmentStartTime.map { String($0.prefix(5)) }.flatMap { $0.isEmpty ? nil : $0 } ?? "Non disponibile")
                    if let destination = vehicle.destination, !destination.isEmpty {
                        LabeledContent("Destinazione", value: destination)
                    }
                    if let kilometers = vehicle.startingKilometers {
                        LabeledContent("Km alla presa", value: "\(kilometers)")
                    }
                    if let note = vehicle.assignmentNote, !note.isEmpty {
                        LabeledContent("Note", value: note)
                    }
                }
            }
            .navigationTitle("Dettaglio mezzo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Chiudi") { dismiss() }
                }
            }
        }
    }
}

struct EmployeeRootView: View {
    @EnvironmentObject private var store: EmployeeAppStore

    var body: some View {
        Group {
            if store.isLoading && store.profile == nil {
                ProgressView("Caricamento account…")
            } else if store.profile == nil {
                EmployeeLoginView()
            } else if store.profile?.firstLogin == true {
                EmployeePasswordChangeView()
            } else {
                EmployeeMainView()
            }
        }
        .background(EmployeePalette.canvas.ignoresSafeArea())
    }
}

private struct EmployeeLoginView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @State private var email = ""
    @State private var password = ""
    @FocusState private var focusedField: Field?

    private enum Field { case email, password }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 32)
            Image("zg_official_logo_transparent")
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 280, maxHeight: 110)
                .accessibilityLabel("ZG Impianti")
            Text("ZG Dipendenti")
                .font(.largeTitle.bold())
                .foregroundStyle(EmployeePalette.ink)
                .padding(.top, 22)
            Text("Accedi con il tuo account aziendale")
                .font(.subheadline)
                .foregroundStyle(EmployeePalette.muted)
                .padding(.top, 7)

            VStack(spacing: 14) {
                TextField("Email aziendale", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focusedField, equals: .email)
                    .onSubmit { focusedField = .password }
                    .employeeField()
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($focusedField, equals: .password)
                    .onSubmit { Task { await signIn() } }
                    .employeeField()
            }
            .padding(.top, 34)

            if let error = store.errorMessage {
                Label(error, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 14)
            }

            Button { Task { await signIn() } } label: {
                HStack(spacing: 10) {
                    if store.isLoading { ProgressView().tint(.white) }
                    Text(store.isLoading ? "Accesso…" : "Accedi")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 54)
            }
            .buttonStyle(.borderedProminent)
            .tint(EmployeePalette.accent)
            .disabled(store.isLoading || email.isEmpty || password.isEmpty)
            .padding(.top, 19)
            Spacer(minLength: 40)
        }
        .padding(.horizontal, 26)
        .frame(maxWidth: 430)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func signIn() async {
        focusedField = nil
        await store.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
    }
}

private struct EmployeePasswordChangeView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @State private var password = ""
    @State private var confirmation = ""
    @State private var validationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "lock.rotation")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(EmployeePalette.accent)
            Text("Crea una nuova password")
                .font(.title.bold())
                .foregroundStyle(EmployeePalette.ink)
            Text("Per proteggere l'account, aggiorna la password temporanea prima di continuare.")
                .font(.subheadline)
                .foregroundStyle(EmployeePalette.muted)
            SecureField("Nuova password", text: $password)
                .textContentType(.newPassword)
                .employeeField()
            SecureField("Conferma password", text: $confirmation)
                .textContentType(.newPassword)
                .employeeField()
            if let message = validationError ?? store.errorMessage {
                Text(message).font(.footnote).foregroundStyle(.red)
            }
            Button {
                Task {
                    validationError = nil
                    guard password.count >= 8 else {
                        validationError = "La password deve contenere almeno 8 caratteri."
                        return
                    }
                    guard password == confirmation else {
                        validationError = "Le password non coincidono."
                        return
                    }
                    if await store.changeOwnPassword(password) {
                        password = ""
                        confirmation = ""
                    }
                }
            } label: {
                HStack {
                    if store.isSaving { ProgressView().tint(.white) }
                    Text(store.isSaving ? "Aggiornamento…" : "Aggiorna password").font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
            .tint(EmployeePalette.accent)
            .disabled(store.isSaving || password.isEmpty || confirmation.isEmpty)
        }
        .padding(24)
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct EmployeeMainView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: EmployeeTab = .today
    @State private var servicesPath = NavigationPath()
    @State private var showingAttendanceChanges = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Image("zg_official_logo_transparent")
                    .resizable().scaledToFit().frame(width: 170, height: 50)
                    .accessibilityLabel("ZG Impianti")
                HStack {
                    Spacer()
                    Button {
                        servicesPath = NavigationPath([EmployeeServiceRoute.profile])
                        selection = .services
                    } label: {
                        if let photo = store.profile?.fotoProfilo, let url = URL(string: photo), !photo.isEmpty {
                            AsyncImage(url: url) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                profileGlyph
                            }
                            .frame(width: 36, height: 36)
                            .clipShape(Circle())
                        } else {
                            profileGlyph
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Apri profilo")
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 58)
            .background(EmployeePalette.canvas)

            if let error = store.attendanceChangesError, store.attendanceChangesUnread.isEmpty {
                HStack {
                    Text(error).font(.caption).foregroundStyle(.red)
                    Button("Riprova") { Task { await store.refreshAttendanceChanges() } }
                }.padding(.horizontal, 16)
            }
            TabView(selection: $selection) {
                EmployeeTodayView(selection: $selection)
                    .tag(EmployeeTab.today)
                    .tabItem { Label("Oggi", systemImage: "house.fill") }
                EmployeeTasksParityView()
                    .tag(EmployeeTab.tasks)
                    .tabItem { Label("Lavori", systemImage: "list.bullet.clipboard") }
                EmployeeAlertsView()
                    .tag(EmployeeTab.alerts)
                    .tabItem { Label("Avvisi", systemImage: "bell.fill") }
                EmployeeServicesView(path: $servicesPath)
                    .tag(EmployeeTab.services)
                    .tabItem { Label("Servizi", systemImage: "square.grid.2x2.fill") }
                    .badge(store.attendanceChangesUnread.count + store.attendanceEventsUnread.count)
            }
            .tint(EmployeePalette.accent)
        }
        .task {
            await store.refreshAttendanceChanges()
            showingAttendanceChanges = !store.attendanceChangesUnread.isEmpty || !store.attendanceEventsUnread.isEmpty
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { break }
                await store.refreshAttendanceChanges()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await store.refreshAttendanceChanges()
                    showingAttendanceChanges = !store.attendanceChangesUnread.isEmpty || !store.attendanceEventsUnread.isEmpty
                }
            }
        }
        .sheet(isPresented: $showingAttendanceChanges) {
            EmployeeAttendanceChangesAlert {
                showingAttendanceChanges = false
                servicesPath = NavigationPath([EmployeeServiceRoute.attendanceChanges])
                selection = .services
            }
        }
        .onChange(of: store.pushDestination, initial: true) { _, route in
            guard let route else { return }
            switch route {
            case .today: selection = .today
            case .tasks: selection = .tasks
            case .alerts: selection = .alerts
            case .requests: servicesPath = NavigationPath([EmployeeServiceRoute.requests]); selection = .services
            case .internalMessages: servicesPath = NavigationPath([EmployeeServiceRoute.internalMessages]); selection = .services
            }
            store.pushDestination = nil
        }
    }

    private var profileGlyph: some View {
        Text(store.profile?.displayName.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased() ?? "")
            .font(.caption.bold())
            .foregroundStyle(EmployeePalette.accent)
            .frame(width: 36, height: 36)
            .background(EmployeePalette.accentSoft, in: Circle())
    }
}

private enum EmployeeTab: Hashable { case today, tasks, alerts, services }
private enum EmployeeServiceRoute: Hashable {
    case attendance, attendanceChanges, calendar, requests, vehicles, delivery, verifications, internalMessages, profile
}

private struct EmployeeAlertsView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @State private var filter = "Tutte"
    @State private var deleting: EmployeeCommunication?
    private let filters = ["Tutte", "Da leggere", "Lette", "Archiviate", "Eliminate"]

    private var visibleMessages: [EmployeeCommunication] {
        guard let profile = store.profile else { return [] }
        return store.communications.filter { message in
            let read = message.isRead(by: profile.id)
            let archived = message.isArchived(by: profile.id)
            let deleted = message.isDeleted(by: profile.id)
            if filter == "Da leggere" { return !read && !deleted }
            if filter == "Lette" { return read && !deleted }
            if filter == "Archiviate" { return archived && !deleted }
            if filter == "Eliminate" { return deleted }
            return !deleted
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    SectionTitle(title: "Avvisi", subtitle: "Le comunicazioni della tua azienda.")
                    Picker("Filtro avvisi", selection: $filter) {
                        ForEach(filters, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if store.isLoading && store.communications.isEmpty {
                        ProgressView("Caricamento avvisi…").frame(maxWidth: .infinity).padding(.vertical, 30)
                    } else if visibleMessages.isEmpty {
                        EmptyModuleState(title: "Nessun avviso", message: "Non ci sono comunicazioni in questa vista.", symbol: "bell.slash")
                    } else {
                        ForEach(visibleMessages) { message in
                            EmployeeAlertCard(message: message, employeeID: store.profile?.id ?? "",
                                onRead: { Task { await store.updateCommunication(message, action: .read) } },
                                onUnread: { Task { await store.updateCommunication(message, action: .unread) } },
                                onArchive: { Task { await store.updateCommunication(message, action: message.isArchived(by: store.profile?.id ?? "") ? .restore : .archive) } },
                                onDelete: { deleting = message })
                        }
                    }
                }
                .padding(18)
            }
            .background(EmployeePalette.canvas)
            .refreshable { await store.loadHome() }
            .toolbar(.hidden, for: .navigationBar)
            .confirmationDialog("Eliminare questo avviso?", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }
            ), titleVisibility: .visible) {
                Button("Elimina", role: .destructive) {
                    if let deleting { Task { await store.updateCommunication(deleting, action: .delete) } }
                    deleting = nil
                }
                Button("Annulla", role: .cancel) { deleting = nil }
            }
        }
    }
}

private struct EmployeeAlertCard: View {
    let message: EmployeeCommunication
    let employeeID: String
    let onRead: () -> Void
    let onUnread: () -> Void
    let onArchive: () -> Void
    let onDelete: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: "bell.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(message.isRead(by: employeeID) ? EmployeePalette.muted : EmployeePalette.accent)
                    .frame(width: 38, height: 38)
                    .background(EmployeePalette.accentSoft, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 4) {
                    Text(message.title).font(.headline).foregroundStyle(EmployeePalette.ink)
                    Text("\(message.isRead(by: employeeID) ? "Letto" : "Da leggere") · \(message.priority ?? "normale")")
                        .font(.caption).foregroundStyle(EmployeePalette.muted)
                }
                Spacer(minLength: 4)
                Menu {
                    if message.isRead(by: employeeID) && !message.isArchived(by: employeeID) && !message.isDeleted(by: employeeID) {
                        Button("Segna da leggere", systemImage: "envelope.badge") { onUnread() }
                    }
                    if !message.isDeleted(by: employeeID) {
                        Button(message.isArchived(by: employeeID) ? "Ripristina" : "Archivia", systemImage: "archivebox") { onArchive() }
                        Button("Elimina", systemImage: "trash", role: .destructive) { onDelete() }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.headline)
                        .foregroundStyle(EmployeePalette.muted)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Azioni avviso")
            }
            Text(message.content)
                .font(.subheadline)
                .foregroundStyle(EmployeePalette.ink)
                .lineLimit(expanded ? nil : 3)
            if expanded {
                ForEach(message.attachments) { attachment in
                    if let url = attachment.url, let target = URL(string: url) {
                        Link(destination: target) { Label(attachment.name, systemImage: "paperclip").font(.caption) }
                    } else {
                        Label(attachment.name, systemImage: "paperclip").font(.caption).foregroundStyle(EmployeePalette.muted)
                    }
                }
            }
            Button(expanded ? "Chiudi avviso" : "Leggi avviso") {
                expanded.toggle()
                if expanded && !message.isRead(by: employeeID) { onRead() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(EmployeePalette.accent)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(message.isRead(by: employeeID) ? EmployeePalette.line : EmployeePalette.accent.opacity(0.5), lineWidth: 1))
    }
}

private struct EmployeeServicesView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @Binding var path: NavigationPath

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    SectionTitle(title: "Servizi", subtitle: "Gli strumenti che ti servono, in un solo posto.")
                    EmployeePushSettingsCard()
                    VStack(spacing: 9) {
                        NavigationLink(value: EmployeeServiceRoute.attendance) { ServiceLinkLabel(title: "Orari e timbrature", subtitle: "Il tuo turno e lo storico mensile", symbol: "clock.fill") }
                        NavigationLink(value: EmployeeServiceRoute.attendanceChanges) {
                            ServiceLinkLabel(title: "Orari modificati" + (store.attendanceChangesUnread.isEmpty ? "" : " (\(store.attendanceChangesUnread.count))"),
                                             subtitle: "Le variazioni alle tue timbrature", symbol: "clock.arrow.circlepath")
                        }
                        NavigationLink(value: EmployeeServiceRoute.calendar) { ServiceLinkLabel(title: "Calendario", subtitle: "I lavori e le assenze", symbol: "calendar") }
                        NavigationLink(value: EmployeeServiceRoute.requests) { ServiceLinkLabel(title: "Richieste", subtitle: "Ferie, permessi e materiali", symbol: "plus.circle.fill") }
                        NavigationLink(value: EmployeeServiceRoute.vehicles) { ServiceLinkLabel(title: "Mezzi", subtitle: "Prendi o restituisci un veicolo", symbol: "car.fill") }
                        NavigationLink(value: EmployeeServiceRoute.delivery) { ServiceLinkLabel(title: "Consegne kit", subtitle: "Scansiona e conferma i componenti", symbol: "shippingbox.fill") }
                        if store.verificationAllowed {
                            NavigationLink(value: EmployeeServiceRoute.verifications) { ServiceLinkLabel(title: "Verifiche", subtitle: "Schede, gruppi e verifiche elettriche", symbol: "checkmark.seal.fill") }
                        }
                        if ["titolare", "segreteria", "tecnico"].contains(store.profile?.ruolo.lowercased() ?? "") {
                            NavigationLink(value: EmployeeServiceRoute.internalMessages) { ServiceLinkLabel(title: "Comunicazioni Interne", subtitle: "Messaggi, risposte e allegati", symbol: "bubble.left.and.bubble.right.fill") }
                        }
                        NavigationLink(value: EmployeeServiceRoute.profile) { ServiceLinkLabel(title: "Profilo", subtitle: store.profile?.displayName ?? "", symbol: "person.crop.circle.fill") }
                    }
                    EmployeeLogoutButton()
                    .padding(.top, 7)
                }
                .padding(18)
            }
            .background(EmployeePalette.canvas)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: EmployeeServiceRoute.self) { route in
                Group {
                    switch route {
                    case .attendance: EmployeeAttendanceHistoryView()
                    case .attendanceChanges: EmployeeAttendanceChangesHistory()
                    case .calendar: EmployeeCalendarView()
                    case .requests: EmployeeRequestsView()
                    case .vehicles: EmployeeVehiclesView()
                    case .delivery: EmployeeDeliveryView()
                    case .verifications: EmployeeVerificationsView()
                    case .internalMessages: EmployeeInternalCommunicationsView()
                    case .profile: EmployeeProfileView()
                    }
                }
                .toolbar(.visible, for: .navigationBar)
            }
        }
    }
}

private struct EmployeePushSettingsCard: View {
    @EnvironmentObject private var store: EmployeeAppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(
                store.pushNotificationsEnabled ? "Notifiche attive" : "Notifiche push",
                systemImage: store.pushNotificationsEnabled ? "bell.badge.fill" : "bell"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(store.pushNotificationsEnabled ? EmployeePalette.success : EmployeePalette.ink)
            if let message = store.pushRegistrationMessage {
                Text(message).font(.caption).foregroundStyle(EmployeePalette.muted)
            } else if !store.pushNotificationsEnabled {
                Text("Ricevi aggiornamenti sui lavori, sugli avvisi e sulle timbrature.")
                    .font(.caption).foregroundStyle(EmployeePalette.muted)
            }
            if !store.pushNotificationsEnabled {
                Button(store.pushPermissionDenied ? "Apri impostazioni iPhone" : "Attiva notifiche") {
                    if store.pushPermissionDenied { store.openPushSettings() }
                    else { Task { await store.requestPushNotifications() } }
                }
                .font(.subheadline.weight(.semibold))
                .tint(EmployeePalette.accent)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(EmployeePalette.line, lineWidth: 1))
    }
}

private struct ServiceLink: View {
    let title: String
    let subtitle: String
    let symbol: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { ServiceLinkLabel(title: title, subtitle: subtitle, symbol: symbol) }
            .buttonStyle(.plain)
    }
}

private struct ServiceLinkLabel: View {
    let title: String
    let subtitle: String
    let symbol: String
    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(EmployeePalette.accent)
                .frame(width: 44, height: 44).background(EmployeePalette.accentSoft, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(EmployeePalette.ink)
                Text(subtitle).font(.caption).foregroundStyle(EmployeePalette.muted)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(EmployeePalette.muted)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(EmployeePalette.line, lineWidth: 1))
    }
}

private struct EmployeeCalendarView: View {
    @EnvironmentObject private var store: EmployeeAppStore

    @State private var month = Calendar.employee.dateInterval(of: .month, for: Date())?.start ?? Date()
    @State private var selectedDay = Calendar.employee.startOfDay(for: Date())
    @State private var selectedTask: EmployeeTask?
    private let calendar = Calendar.employee
    private let weekdays = ["L", "M", "M", "G", "V", "S", "D"]

    private var monthDays: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let days = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let offset = (calendar.component(.weekday, from: interval.start) + 5) % 7
        var values: [Date?] = Array(repeating: nil, count: offset)
        values += days.map { calendar.date(byAdding: .day, value: $0 - 1, to: interval.start) }
        values += Array(repeating: nil, count: (7 - values.count % 7) % 7)
        return values
    }

    private var selectedTasks: [EmployeeTask] {
        let key = DateFormatter.employeeDay.string(from: selectedDay)
        return store.tasks.filter { $0.calendarDates.contains(key) }
    }

    private var selectedAbsences: [EmployeeCalendarAbsence] {
        store.calendarAbsences.filter {
            $0.applies(to: store.profile?.id ?? "", day: DateFormatter.employeeDay.string(from: selectedDay))
        }
    }

    var body: some View {
        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    Button("Oggi") {
                        selectedDay = calendar.startOfDay(for: Date())
                        month = calendar.dateInterval(of: .month, for: selectedDay)?.start ?? selectedDay
                    }
                    .font(.subheadline.weight(.semibold))
                    HStack {
                        Button { month = calendar.date(byAdding: .month, value: -1, to: month) ?? month } label: {
                            Image(systemName: "chevron.left").frame(width: 42, height: 42)
                        }.buttonStyle(.bordered)
                        Spacer()
                        Text(month.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "it_IT"))).capitalized).font(.headline)
                        Spacer()
                        Button { month = calendar.date(byAdding: .month, value: 1, to: month) ?? month } label: {
                            Image(systemName: "chevron.right").frame(width: 42, height: 42)
                        }.buttonStyle(.bordered)
                    }
                    VStack(spacing: 5) {
                        HStack {
                            ForEach(weekdays.indices, id: \.self) { index in
                                Text(weekdays[index]).font(.caption.bold()).foregroundStyle(EmployeePalette.muted).frame(maxWidth: .infinity)
                            }
                        }
                        ForEach(0..<(monthDays.count / 7), id: \.self) { week in
                            HStack(spacing: 3) {
                                ForEach(0..<7, id: \.self) { weekday in
                                    let date = monthDays[week * 7 + weekday]
                                    if let date {
                                        let selected = calendar.isDate(date, inSameDayAs: selectedDay)
                                        let key = DateFormatter.employeeDay.string(from: date)
                                        let hasWork = store.tasks.contains { $0.calendarDates.contains(key) }
                                        let hasAbsence = store.calendarAbsences.contains {
                                            $0.applies(to: store.profile?.id ?? "", day: key)
                                        }
                                        Button { selectedDay = calendar.startOfDay(for: date) } label: {
                                            VStack(spacing: 3) {
                                                Text("\(calendar.component(.day, from: date))")
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(selected ? .white : EmployeePalette.ink)
                                                HStack(spacing: 3) {
                                                    Circle().fill(hasWork ? (selected ? .white : EmployeePalette.accent) : .clear)
                                                    Circle().fill(hasAbsence ? (selected ? .white : Color.blue) : .clear)
                                                }.frame(width: 11, height: 4)
                                            }
                                            .frame(maxWidth: .infinity, minHeight: 45)
                                            .background(selected ? EmployeePalette.accent : .clear, in: RoundedRectangle(cornerRadius: 11))
                                        }.buttonStyle(.plain)
                                    } else {
                                        Color.clear.frame(maxWidth: .infinity, minHeight: 45)
                                    }
                                }
                            }
                        }
                    }
                    .padding(11)
                    .background(.white, in: RoundedRectangle(cornerRadius: 16))

                    VStack(alignment: .leading, spacing: 10) {
                        Text(selectedDay.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "it_IT"))).capitalized)
                            .font(.headline).foregroundStyle(EmployeePalette.ink)
                        ForEach(selectedAbsences) { absence in
                            Label("\(store.profile?.displayName ?? "") · \(absence.type ?? "Assenza") fino al \(absence.endDate)",
                                  systemImage: "calendar.badge.clock")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.blue)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        }
                        if selectedTasks.isEmpty && selectedAbsences.isEmpty {
                            EmptyModuleState(title: "Nessun lavoro", message: "Non ci sono lavori pianificati per questo giorno.", symbol: "calendar")
                        } else {
                            ForEach(selectedTasks) { task in
                                Button { selectedTask = task } label: { EmployeeTaskCard(task: task) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(EmployeePalette.canvas)
            .navigationTitle("Calendario")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await store.loadHome() }
            .sheet(item: $selectedTask) { EmployeeTaskEditorView(task: $0) }
        }
    }
}

private let attendanceChangeFields: [(String, String)] = [
    ("data", "Data ingresso"), ("data_uscita", "Data uscita"),
    ("ora_ingresso", "Ingresso"), ("ora_uscita", "Uscita"),
    ("pausa_inizio", "Inizio pausa"), ("pausa_fine", "Fine pausa"),
    ("pausa_minuti", "Pausa (minuti)"), ("tipo", "Tipo"), ("note", "Note"), ("stato", "Stato")
]

private func attendanceChangeValue(_ value: EmployeeJSONValue?) -> String {
    switch value {
    case .string(let value): value
    case .number(let value): value.rounded() == value ? String(Int(value)) : String(value)
    default: "—"
    }
}

private func attendanceDisplayValue(_ key: String, _ value: EmployeeJSONValue?) -> String {
    let text = attendanceChangeValue(value)
    if ["data", "data_uscita"].contains(key), text.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
        return text.split(separator: "-").reversed().joined(separator: "/")
    }
    if ["ora_ingresso", "ora_uscita", "pausa_inizio", "pausa_fine"].contains(key),
       text.range(of: #"^\d{2}:\d{2}(:\d{2}(\.\d+)?)?$"#, options: .regularExpression) != nil {
        return String(text.prefix(5))
    }
    return text
}

private struct AttendanceChangeCard: Identifiable {
    let change: EmployeeAttendanceChange
    let index: Int?
    let before: EmployeeJSONValue
    let after: EmployeeJSONValue?
    let decision: [String: EmployeeJSONValue]?
    var id: String { "\(change.id)-\(index.map(String.init) ?? "all")" }
    var status: String { decision?["status"]?.stringValue ?? change.status }
}

private func attendanceChangeCards(_ change: EmployeeAttendanceChange) -> [AttendanceChangeCard]? {
    guard change.kind == "alignment_month" else {
        return [AttendanceChangeCard(change: change, index: nil, before: change.beforeValues,
                                     after: change.afterValues, decision: nil)]
    }
    guard case .array(let before) = change.beforeValues, case .array(let after)? = change.afterValues,
          case .object(let payload)? = change.alignmentPayload, case .array(let operations)? = payload["operations"],
          !before.isEmpty, before.count == after.count, before.count == operations.count else { return nil }
    let decisions: [String: EmployeeJSONValue]
    if case .object(let values)? = payload["shift_decisions"] { decisions = values } else { decisions = [:] }
    return before.indices.map { index in
        let decision: [String: EmployeeJSONValue]?
        if case .object(let value)? = decisions[String(index)] { decision = value } else { decision = nil }
        return AttendanceChangeCard(change: change, index: index, before: before[index],
                                    after: after[index], decision: decision)
    }
}

private func attendanceChangeTimestamp(_ value: String) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let fractional = formatter.date(from: value)
    formatter.formatOptions = [.withInternetDateTime]
    guard let date = fractional ?? formatter.date(from: value) else { return value }
    let display = DateFormatter()
    display.locale = Locale(identifier: "it_IT")
    display.timeZone = TimeZone(identifier: "Europe/Rome")!
    display.dateFormat = "dd/MM/yyyy HH:mm"
    return display.string(from: date)
}

private struct EmployeeAttendanceChangeDetails: View {
    let change: EmployeeAttendanceChange
    var card: AttendanceChangeCard? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(change.kind == "alignment_month" ? "Mese: \(change.day.prefix(7))" :
                change.day.split(separator: "-").reversed().joined(separator: "/")).font(.headline)
            Text(attendanceProposalStatus(card?.status ?? change.status)).fontWeight(.semibold)
            if change.kind == "create" { Text("Proposta di inserimento di un turno") }
            if change.kind == "delete" { Text("Proposta di eliminazione del turno") }
            if change.kind == "decision" { Text("Proposta di decisione sulla timbratura") }
            if let sourceName = change.sourceName, !sourceName.isEmpty {
                Text("Allineamento con \(sourceName)").fontWeight(.semibold).foregroundStyle(EmployeePalette.accent)
            }
            if change.kind == "alignment_month", change.sourceName != nil {
                Text("Se sono previsti turni nuovi del campione, deve prima accettarli.")
            }
            scheduleCard("Orario precedente", value: card?.before ?? change.beforeValues, highlighted: false)
            if let after = card?.after ?? change.afterValues {
                scheduleCard((card?.status ?? change.status) == "accepted" ? "Nuovo orario approvato" : "Nuovo orario proposto",
                             value: after, highlighted: true)
            }
            if case .object(let requested)? = change.requestedValues, !requested.isEmpty {
                Text("Orari richiesti").fontWeight(.semibold)
                ForEach(attendanceChangeFields.filter { requested[$0.0] != nil }, id: \.0) { field in
                    Text("\(field.1): \(attendanceChangeValue(requested[field.0]))")
                }
            }
            Text("Motivo: \(change.reason)").font(.caption).foregroundStyle(EmployeePalette.muted)
            if let note = card?.decision?["note"]?.stringValue ?? (card == nil ? change.employeeNote : nil), !note.isEmpty {
                Text("Nota: \(note)").font(.caption)
            }
            Text(change.createdAt.map { "Modificato il \(attendanceChangeTimestamp($0))" } ?? "Data modifica non disponibile")
                .font(.caption).foregroundStyle(EmployeePalette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func scheduleCard(_ title: String, value: EmployeeJSONValue, highlighted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.bold()).foregroundStyle(highlighted ? .green : .red)
            switch value {
            case .array(let rows):
                if rows.isEmpty { Text("Nessuna timbratura").foregroundStyle(EmployeePalette.muted) }
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider() }
                    scheduleRow(row, index: index, showNumber: rows.count > 1)
                }
            case .object:
                scheduleRow(value, index: 0, showNumber: false)
            default:
                Text("Dati non disponibili").foregroundStyle(EmployeePalette.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(highlighted ? Color.green.opacity(0.10) : Color.red.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private func scheduleRow(_ value: EmployeeJSONValue, index: Int, showNumber: Bool) -> some View {
        if case .object(let row) = value {
            if case .bool(true)? = row["missing"] {
                Text("Turno \(index + 1): nessuna timbratura\(row["data"] == nil ? "" : " (\(attendanceChangeValue(row["data"])))")")
            } else {
                if showNumber { Text("Turno \(index + 1)").fontWeight(.semibold) }
                let fields = attendanceChangeFields.filter { row[$0.0] != nil }
                if fields.isEmpty { Text("Dati non disponibili") }
                ForEach(fields, id: \.0) { field in
                    HStack(alignment: .top) {
                        Text(field.1).foregroundStyle(EmployeePalette.muted).frame(maxWidth: .infinity, alignment: .leading)
                        Text(attendanceDisplayValue(field.0, row[field.0])).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
                    }.font(.caption)
                }
            }
        } else {
            Text("Turno \(index + 1): dati non disponibili")
        }
    }
}

private func attendanceProposalStatus(_ status: String) -> String {
    switch status {
    case "pending": "Da approvare"
    case "requested": "Richiesta inviata"
    case "revision_requested": "Revisione richiesta"
    case "accepted": "Approvata"
    case "cancelled": "Annullata"
    default: status
    }
}

private func attendanceHistoryValue(_ value: EmployeeJSONValue) -> String {
    let rows: [EmployeeJSONValue]
    switch value {
    case .array(let array): rows = array
    case .object: rows = [value]
    default: return "—"
    }
    if rows.isEmpty { return "Nessuna timbratura" }
    return rows.map { value in
        guard case .object(let row) = value else { return "—" }
        if case .bool(true)? = row["missing"] { return "Nessuna timbratura" }
        return attendanceChangeFields.filter { row[$0.0] != nil }.map {
            "\($0.1): \(attendanceChangeValue(row[$0.0]))"
        }.joined(separator: " · ")
    }.joined(separator: " | ")
}

private struct EmployeeAttendanceEventHistory: View {
    let events: [EmployeeAttendanceHistoryEvent]
    private let labels = ["requested": "Richiesta", "proposed": "Proposta", "revision_requested": "Rifiutata",
                          "accepted": "Accettata", "cancelled": "Annullata", "kept": "Turno mantenuto",
                          "deleted_snapshot": "Storico del turno eliminato"]
    var body: some View {
        if !events.isEmpty {
            DisclosureGroup("Cronologia") {
                ForEach(events) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(labels[event.action] ?? event.action) · \(attendanceChangeTimestamp(event.createdAt))").fontWeight(.semibold)
                        if let before = event.detail["before"] { Text("Prima: \(attendanceHistoryValue(before))") }
                        if let before = event.detail["row"] { Text("Prima: \(attendanceHistoryValue(before))") }
                        if let after = event.detail["after"] { Text("Dopo: \(attendanceHistoryValue(after))") }
                        if case .array(let history)? = event.detail["history"] {
                            ForEach(Array(history.enumerated()), id: \.offset) { _, value in
                                if case .object(let row) = value {
                                    Text("Storico \(attendanceChangeValue(row["campo_modificato"])): \(attendanceChangeValue(row["valore_vecchio"])) → \(attendanceChangeValue(row["valore_nuovo"])) · \(attendanceChangeValue(row["motivo"]))")
                                }
                            }
                        }
                        if case .object(let values)? = event.detail["values"], !values.isEmpty {
                            Text("Richiesto: \(attendanceHistoryValue(.object(values)))")
                        }
                        if let note = event.detail["note"]?.stringValue, !note.isEmpty { Text("Motivo dipendente: \(note)") }
                        if let reason = event.detail["reason"]?.stringValue, !reason.isEmpty { Text("Motivo ufficio: \(reason)") }
                    }
                }
            }
        }
    }
}

private func attendanceProposalAcceptanceMessage(_ message: String) -> String {
    let normalized = message.lowercased()
    if normalized.contains("timbratura è cambiata") ||
        normalized.contains("timbratura è stata aggiornata") ||
        normalized.contains("proposta superata") {
        return "Questa proposta è superata perché la timbratura è stata aggiornata. Chiedi all'ufficio una nuova proposta."
    }
    return message.hasPrefix("Conferma non riuscita") ? message : "Conferma non riuscita: \(message)"
}

private struct EmployeeAttendanceChangesAlert: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @Environment(\.dismiss) private var dismiss
    @State private var acceptanceErrors: [String: String] = [:]
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text("Modifiche orari in sospeso").font(.headline).padding(16)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(store.attendanceChangesUnread) { change in
                        if let cards = attendanceChangeCards(change) {
                            ForEach(cards) { card in
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(change.kind == "alignment_month" ? "Allineamento mensile · \(change.day.prefix(7))" :
                                        "Giornata \(change.day)").fontWeight(.semibold)
                                    EmployeeAttendanceChangeDetails(change: change, card: card)
                                    if change.status == "pending" && card.decision == nil {
                                        Button {
                                            Task { await accept(change, card: card) }
                                        } label: {
                                            if store.attendanceChangesSaving {
                                                HStack { ProgressView(); Text("Conferma in corso…") }
                                            } else {
                                                Text("Accetta")
                                            }
                                        }
                                        .disabled(store.attendanceChangesSaving)
                                        if let error = acceptanceErrors[card.id] {
                                            Text(error).font(.footnote).foregroundStyle(.red)
                                        }
                                    }
                                }
                                Divider()
                            }
                        } else {
                            Text("Dettagli dei turni non disponibili. Contatta l'ufficio.")
                                .foregroundStyle(.red)
                        }
                    }
                    ForEach(store.attendanceEventsUnread) { event in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Giornata \(event.day): l'ufficio ha chiuso la pratica. Controlla l'esito di ogni turno nello storico.").fontWeight(.semibold)
                            Text("Motivo: \(attendanceChangeValue(event.detail["reason"]))")
                            Button("Ho letto") { Task { await store.acknowledgeAttendanceEvent(event) } }
                        }
                        Divider()
                    }
                    if acceptanceErrors.isEmpty, let error = store.attendanceChangesError {
                        Text(error).foregroundStyle(.red)
                    }
                }.padding(18)
            }
            HStack {
                Button("Continua") { dismiss() }
                Spacer()
                Button("Apri modifiche", action: onOpen)
            }.padding(16)
        }
    }

    private func accept(_ change: EmployeeAttendanceChange, card: AttendanceChangeCard) async {
        guard !store.attendanceChangesSaving else { return }
        acceptanceErrors[card.id] = nil
        let success: Bool
        if let index = card.index {
            success = await store.decideAttendanceShift(change, index: index, accept: true)
        } else {
            success = await store.acceptAttendanceChange(change)
        }
        if !success {
            acceptanceErrors[card.id] = attendanceProposalAcceptanceMessage(
                store.attendanceChangesError ?? "Riprova."
            )
        }
    }
}

private struct EmployeeAttendanceChangesHistory: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @State private var month = Calendar.employee.dateInterval(of: .month, for: Date())?.start ?? Date()
    @State private var reviewing: AttendanceChangeCard?
    @State private var acceptanceErrors: [String: String] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SectionTitle(title: "Orari modificati", subtitle: "Le variazioni alle tue timbrature.")
                ForEach(store.attendanceEventsUnread) { event in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Giornata \(event.day): l'ufficio ha chiuso la pratica. Controlla l'esito di ogni turno nello storico.")
                        Text("Motivo: \(attendanceChangeValue(event.detail["reason"]))")
                        Button("Ho letto") { Task { await store.acknowledgeAttendanceEvent(event) } }
                    }
                }
                HStack {
                    Button { shift(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    Spacer()
                    Text(month.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "it_IT"))).capitalized)
                    Spacer()
                    Button { shift(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                }
                if store.attendanceChangesLoading {
                    ProgressView("Caricamento modifiche…")
                } else if let error = store.attendanceChangesHistoryError {
                    Text(error).foregroundStyle(.red)
                    Button("Riprova") { Task { await store.loadAttendanceChangesHistory(month: month) } }
                } else if store.attendanceChangesHistory.isEmpty && store.legacyAttendanceHistory.isEmpty {
                    Text("Nessuna modifica in questo mese.")
                } else {
                    ForEach(["Pratiche in sospeso", "Pratiche approvate", "Pratiche chiuse"], id: \.self) { section in
                        let changes = store.attendanceChangesHistory.filter { change in
                            switch section {
                            case "Pratiche in sospeso": ["pending", "requested", "revision_requested"].contains(change.status)
                            case "Pratiche approvate": change.status == "accepted"
                            default: change.status == "cancelled"
                            }
                        }
                        if !changes.isEmpty { Text(section).font(.headline) }
                        ForEach(changes) { change in
                            if let cards = attendanceChangeCards(change) {
                            ForEach(cards) { card in
                            VStack(alignment: .leading) {
                                Text("Modifica orario").font(.headline)
                                EmployeeAttendanceChangeDetails(change: change, card: card)
                                if card.index == nil || card.index == 0 {
                                    EmployeeAttendanceEventHistory(events: store.attendanceHistoryEvents[change.id] ?? [])
                                }
                                if change.status == "pending" && card.decision == nil {
                                    HStack {
                                        Button {
                                            Task { await accept(change, card: card) }
                                        } label: {
                                            if store.attendanceChangesSaving {
                                                HStack { ProgressView(); Text("Conferma in corso…") }
                                            } else {
                                                Text("Accetta")
                                            }
                                        }
                                        Button("Rifiuta con motivo") { reviewing = card }
                                    }.disabled(store.attendanceChangesSaving)
                                    if let error = acceptanceErrors[card.id] {
                                        Text(error).font(.footnote).foregroundStyle(.red)
                                    }
                                }
                            }.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 16))
                            }
                            } else {
                                Text("Dettagli dei turni non disponibili. Contatta l'ufficio.").foregroundStyle(.red)
                            }
                        }
                    }
                    if !store.legacyAttendanceHistory.isEmpty {
                        Text("Storico precedente").font(.headline)
                        ForEach(store.legacyAttendanceHistory) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Giornata \(entry.day) · \(attendanceChangeTimestamp(entry.createdAt ?? ""))").fontWeight(.semibold)
                                if let name = entry.sourceName, !name.isEmpty { Text("Allineamento con \(name)") }
                                Text("Prima: \(attendanceHistoryValue(entry.beforeValues))")
                                Text("Dopo: \(attendanceHistoryValue(entry.afterValues))")
                                if let reason = entry.reason, !reason.isEmpty { Text("Motivo: \(reason)") }
                                ForEach(Array(entry.history.enumerated()), id: \.offset) { _, row in
                                    Text("Storico \(attendanceChangeValue(row["campo_modificato"])): \(attendanceChangeValue(row["valore_vecchio"])) → \(attendanceChangeValue(row["valore_nuovo"])) · \(attendanceChangeValue(row["motivo"]))")
                                }
                            }.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 16))
                        }
                    }
                }
                if let error = store.attendanceChangesError { Text(error).foregroundStyle(.red) }
            }.padding(18)
        }
        .background(EmployeePalette.canvas)
        .navigationTitle("Orari modificati")
        .task(id: month) { await store.loadAttendanceChangesHistory(month: month) }
        .refreshable { await store.loadAttendanceChangesHistory(month: month) }
        .sheet(item: $reviewing) { card in
            EmployeeAttendanceCorrectionView(attendanceID: card.change.attendanceID, proposal: card.change,
                initial: attendanceCorrectionValues(card.after ?? card.before), shiftIndex: card.index) {
                Task { await store.loadAttendanceChangesHistory(month: month) }
            }
        }
    }

    private func shift(_ amount: Int) {
        month = Calendar.employee.date(byAdding: .month, value: amount, to: month) ?? month
    }

    private func accept(_ change: EmployeeAttendanceChange, card: AttendanceChangeCard) async {
        guard !store.attendanceChangesSaving else { return }
        acceptanceErrors[card.id] = nil
        let success: Bool
        if let index = card.index {
            success = await store.decideAttendanceShift(change, index: index, accept: true)
        } else {
            success = await store.acceptAttendanceChange(change)
        }
        if success {
            await store.loadAttendanceHistory(month: month)
            await store.loadAttendanceChangesHistory(month: month)
        } else {
            acceptanceErrors[card.id] = attendanceProposalAcceptanceMessage(
                store.attendanceChangesError ?? "Riprova."
            )
        }
    }
}

private func attendanceCorrectionValues(_ value: EmployeeJSONValue) -> [String: String] {
        guard case .object(let object) = value else { return [:] }
        return Dictionary(uniqueKeysWithValues: ["ora_ingresso", "ora_uscita", "pausa_inizio", "pausa_fine"].map {
            ($0, String((object[$0]?.stringValue ?? "").prefix(5)))
        })
    }

private struct EmployeeAttendanceCorrectionView: View {
        @EnvironmentObject private var store: EmployeeAppStore
        @Environment(\.dismiss) private var dismiss
        let attendanceID: String?
        let proposal: EmployeeAttendanceChange?
        let initial: [String: String]
        let shiftIndex: Int?
        let onSaved: () -> Void
        @State private var values: [String: String]
        @State private var note = ""
        @State private var error: String?
        private var isAlignment: Bool {
            if case .some(.array(_)) = proposal?.beforeValues { return true }
            if let kind = proposal?.kind, ["create", "delete", "decision"].contains(kind) { return true }
            return false
        }
        private var fields: [(String, String)] {
            isAlignment ? [] : [("ora_ingresso", "Ingresso"), ("ora_uscita", "Uscita"),
                                ("pausa_inizio", "Inizio pausa"), ("pausa_fine", "Fine pausa")]
        }

        init(attendanceID: String?, proposal: EmployeeAttendanceChange?, initial: [String: String],
             shiftIndex: Int? = nil, onSaved: @escaping () -> Void) {
            self.attendanceID = attendanceID
            self.proposal = proposal
            self.initial = initial
            self.shiftIndex = shiftIndex
            self.onSaved = onSaved
            _values = State(initialValue: initial)
        }

        var body: some View {
            NavigationStack {
                Form {
                    Text(isAlignment ? "Descrivi nella nota i turni e gli orari da rivedere." :
                        "Inserisci gli orari corretti e, se necessario, una nota.")
                    ForEach(fields, id: \.0) { key, label in
                        TextField("\(label) (HH:mm)", text: Binding(
                            get: { values[key] ?? "" }, set: { values[key] = $0 }))
                            .keyboardType(.numbersAndPunctuation)
                    }
                    TextField(proposal != nil || isAlignment ? "Motivo obbligatorio" : "Nota facoltativa", text: $note, axis: .vertical)
                    if let error { Text(error).foregroundStyle(.red) }
                    if let error = store.attendanceChangesError { Text(error).foregroundStyle(.red) }
                    Button("Invia") { submit() }.disabled(store.attendanceChangesSaving)
                }
                .navigationTitle(proposal == nil ? "Richiedi correzione" : "Rifiuta proposta")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } } }
            }
        }

        private func submit() {
            var changed: [String: Any] = [:]
            for (key, _) in fields {
                let value = (values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if value == (initial[key] ?? "") { continue }
                if value.isEmpty { changed[key] = NSNull(); continue }
                guard value.range(of: #"^(?:[01]\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) != nil else {
                    error = "Usa il formato HH:mm per gli orari."
                    return
                }
                changed[key] = value
            }
            if proposal != nil && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                error = "Inserisci il motivo del rifiuto."
                return
            }
            guard !changed.isEmpty || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                error = "Modifica un orario oppure inserisci una nota."
                return
            }
            error = nil
            Task {
                let success: Bool
                if let shiftIndex, let proposal {
                    success = await store.decideAttendanceShift(proposal, index: shiftIndex, accept: false,
                                                                note: note.trimmingCharacters(in: .whitespacesAndNewlines))
                } else {
                    success = await store.requestAttendanceCorrection(attendanceID: attendanceID, proposal: proposal,
                                                                      values: changed, note: note)
                }
                if success {
                    onSaved()
                    dismiss()
                }
            }
        }
    }

private struct EmployeeAttendanceHistoryView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var month = Calendar.employee.dateInterval(of: .month, for: Date())?.start ?? Date()
    @State private var report: EmployeeAttendancePDF?
    @State private var reportFilename = ""
    @State private var exportingReport = false
    @State private var preparingReport = false
    @State private var reportError: String?
    @State private var correction: EmployeeAttendance?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SectionTitle(title: "Orari e timbrature", subtitle: "Il turno di oggi e il tuo storico.")
                EmployeeAttendancePanel()
                HStack {
                    Button { shiftMonth(-1) } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    }.accessibilityLabel("Mese precedente")
                    Spacer()
                    Text(month.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "it_IT"))).capitalized)
                        .font(.headline).foregroundStyle(EmployeePalette.ink)
                    Spacer()
                    Button { shiftMonth(1) } label: {
                        Image(systemName: "chevron.right").frame(width: 44, height: 44)
                    }.accessibilityLabel("Mese successivo")
                }
                .padding(.top, 8)
                Button {
                    let selectedMonth = month
                    Task {
                        preparingReport = true
                        reportError = nil
                        defer { preparingReport = false }
                        do {
                            let (name, entries) = try await store.attendanceReport(month: selectedMonth)
                            report = EmployeeAttendancePDF(data: makeEmployeeAttendancePDF(
                                name: name, month: selectedMonth, entries: entries))
                            reportFilename = "orari_" + String(DateFormatter.employeeDay.string(from: selectedMonth).prefix(7))
                            exportingReport = true
                        } catch {
                            reportError = "Impossibile preparare il PDF: \(error.localizedDescription)"
                        }
                    }
                } label: {
                    Label(preparingReport ? "Preparazione PDF…" : "Scarica report PDF", systemImage: "square.and.arrow.down")
                }
                .disabled(preparingReport)
                if let reportError { Text(reportError).font(.caption).foregroundStyle(.red) }
                if let error = store.attendanceHistoryError {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        Button("Riprova") { Task { await store.loadAttendanceHistory(month: month) } }
                    }
                    .font(.subheadline).padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white, in: RoundedRectangle(cornerRadius: 16))
                } else if !store.attendanceHistoryLoading {
                    EmployeeAttendanceMonthSummary(summary: EmployeeAttendanceSummary(store.attendanceHistory))
                }
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Dettaglio mensile").font(.headline).foregroundStyle(EmployeePalette.ink)
                        Text("Registro timbrature approvate e in attesa")
                            .font(.caption).foregroundStyle(EmployeePalette.muted)
                    }
                    Spacer()
                    if !store.attendanceHistoryLoading && store.attendanceHistoryError == nil {
                        Text("\(store.attendanceHistory.count)").font(.title3.bold()).foregroundStyle(EmployeePalette.accent)
                    }
                }
                if store.attendanceHistoryLoading {
                    ProgressView("Caricamento timbrature…").frame(maxWidth: .infinity).padding(16)
                } else if store.attendanceHistoryError == nil {
                    if store.attendanceHistory.isEmpty {
                        Text("Nessuna timbratura questo mese.")
                            .font(.subheadline).foregroundStyle(EmployeePalette.muted)
                            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                            .background(.white, in: RoundedRectangle(cornerRadius: 16))
                    }
                    ForEach(store.attendanceHistory, id: \.reportID) { entry in
                        EmployeeAttendanceHistoryCard(entry: entry)
                        Button("Richiedi correzione") { correction = entry }
                    }
                }
            }
            .padding(18)
        }
        .background(EmployeePalette.canvas)
        .navigationTitle("Orari e timbrature")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(isPresented: $exportingReport, document: report, contentType: .pdf,
                      defaultFilename: reportFilename) { result in
            if case .failure(let error) = result {
                reportError = "Impossibile salvare il PDF: \(error.localizedDescription)"
            }
        }
        .sheet(item: $correction) { entry in
            EmployeeAttendanceCorrectionView(attendanceID: entry.id, proposal: nil,
                initial: ["ora_ingresso": EmployeeAttendance.clockLabel(entry.checkIn),
                          "ora_uscita": EmployeeAttendance.clockLabel(entry.checkOut),
                          "pausa_inizio": EmployeeAttendance.clockLabel(entry.breakStart),
                          "pausa_fine": EmployeeAttendance.clockLabel(entry.breakEnd)]) {}
        }
        .task(id: month) {
            while !Task.isCancelled {
                await store.refreshAttendance()
                await store.refreshClockReminder()
                await store.loadAttendanceHistory(month: month)
                do { try await Task.sleep(for: .seconds(30)) } catch { break }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await reload() } }
        }
        .refreshable { await reload() }
    }

    private func reload() async {
        await store.refreshAttendance()
        await store.refreshClockReminder()
        await store.loadAttendanceHistory(month: month)
    }

    private func shiftMonth(_ amount: Int) {
        month = Calendar.employee.date(byAdding: .month, value: amount, to: month) ?? month
    }
}

private struct EmployeeAttendancePDF: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private func makeEmployeeAttendancePDF(name: String, month: Date, entries: [EmployeeAttendance]) -> Data {
    let page = CGRect(x: 0, y: 0, width: 595, height: 842)
    let renderer = UIGraphicsPDFRenderer(bounds: page)
    let summary = EmployeeAttendanceSummary(entries)
    func hours(_ value: Double) -> String {
        String(format: "%.2f h", locale: Locale(identifier: "it_IT"), value)
    }
    var lines = [
        "Report orari - " + month.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "it_IT"))),
        "Dipendente: \(name)",
        "Riepilogo delle timbrature approvate",
        "Ordinarie \(hours(summary.ordinaryHours))   Straordinarie \(hours(summary.overtimeHours))   Festive \(hours(summary.festiveHours))",
        "Notturne \(hours(summary.nightHours)) (di cui festive \(hours(summary.festiveNightHours)))   Totale \(hours(summary.totalHours))"
    ]
    if summary.hours.unverifiedRows > 0 {
        lines.append("Da verificare: \(summary.hours.unverifiedRows) intervalli, \(hours(summary.hours.unverifiedHours)) non ripartite.")
    }
    lines.append("Dettaglio mensile")
    if entries.isEmpty { lines.append("Nessuna timbratura nel mese.") }
    for entry in entries {
        lines.append("\(entry.reportDay) - \(entry.type ?? "normale") - \(entry.approvalLabel)")
        lines.append("Turno: \(entry.date) \(EmployeeAttendance.clockLabel(entry.checkIn)) - \(entry.exitDate ?? entry.date) \(EmployeeAttendance.clockLabel(entry.checkOut))")
        lines.append("Pausa: \(EmployeeAttendance.clockLabel(entry.breakStart)) - \(EmployeeAttendance.clockLabel(entry.breakEnd)) (\(entry.breakMinutes ?? 0) min)   Ore del giorno: \(entry.reportHours.map(hours) ?? "—")")
    }
    return renderer.pdfData { context in
        let font = UIFont.systemFont(ofSize: 11)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
        var y: CGFloat = 40
        context.beginPage()
        for line in lines {
            let text = line as NSString
            let bounds = text.boundingRect(with: CGSize(width: 515, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil)
            let height = max(17, ceil(bounds.height) + 3)
            if y + height > 802 { context.beginPage(); y = 40 }
            text.draw(in: CGRect(x: 40, y: y, width: 515, height: height), withAttributes: attributes)
            y += height
        }
    }
}

private struct EmployeeAttendanceMonthSummary: View {
    let summary: EmployeeAttendanceSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Riepilogo approvato").font(.headline).foregroundStyle(EmployeePalette.ink)
            summaryLine("Ore ordinarie", value: hours(summary.ordinaryHours), color: EmployeePalette.accent)
            summaryLine("Straordinarie", value: hours(summary.overtimeHours), color: EmployeePalette.accent)
            summaryLine("Ore festive", value: hours(summary.festiveHours), color: EmployeePalette.accent)
            summaryLine("Ore notturne · 22:00–06:00", value: hours(summary.nightHours), color: EmployeePalette.accent)
            Text("Di cui notturne festive: \(hours(summary.festiveNightHours)), già comprese nelle festive.")
                .font(.caption).foregroundStyle(EmployeePalette.muted)
            if summary.hours.unverifiedRows > 0 {
                Text("\(summary.hours.unverifiedRows) intervalli da verificare: \(hours(summary.hours.unverifiedHours)) non ripartite per fascia.")
                    .font(.caption).foregroundStyle(.orange)
            }
            summaryLine("Permessi / ferie", value: "\(summary.leaveDays) gg", color: EmployeePalette.accent)
            summaryLine("Totale ore", value: hours(summary.totalHours), color: EmployeePalette.ink)
        }
        .padding(16)
        .background(.white, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(EmployeePalette.line, lineWidth: 1))
    }

    private func hours(_ value: Double) -> String {
        String(format: "%.1f h", locale: Locale(identifier: "it_IT"), value)
    }

    private func summaryLine(_ title: String, value: String, color: Color) -> some View {
        HStack {
            Text(title).font(.subheadline).foregroundStyle(EmployeePalette.ink)
            Spacer()
            Text(value).font(.headline).foregroundStyle(color)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(color.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(color.opacity(0.16), lineWidth: 1))
    }
}

private struct EmployeeAttendanceHistoryCard: View {
    let entry: EmployeeAttendance

    private var stateColor: Color {
        switch entry.approvalLabel {
        case "Approvata": EmployeePalette.success
        case "Rifiutata": .red
        default: .orange
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(dateLabel(entry.reportDay)).font(.subheadline.bold()).foregroundStyle(EmployeePalette.ink)
                Text((entry.type ?? "normale").capitalized).font(.caption).foregroundStyle(EmployeePalette.muted)
                Text(!(entry.breakEnd ?? "").isEmpty ? "Pausa \(entry.breakMinutes ?? 0) min" : "Nessuna pausa automatica")
                    .font(.caption).foregroundStyle(EmployeePalette.muted)
                if entry.reportDay != entry.date {
                    Text("Turno iniziato il \(dateLabel(entry.date))").font(.caption).foregroundStyle(EmployeePalette.muted)
                }
                if !(entry.breakStart ?? "").isEmpty {
                    Text(EmployeeAttendance.clockLabel(entry.breakStart) +
                         ((entry.breakEnd ?? "").isEmpty ? "" : " - \(EmployeeAttendance.clockLabel(entry.breakEnd))"))
                        .font(.caption2).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                Text("\(EmployeeAttendance.clockLabel(entry.checkIn).ifEmpty("--:--")) - \(EmployeeAttendance.clockLabel(entry.checkOut).ifEmpty("--:--"))")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(EmployeePalette.ink)
                if let exit = entry.exitDate, exit != entry.date {
                    Text("Uscita \(dateLabel(exit))").font(.caption).foregroundStyle(EmployeePalette.muted)
                }
                if let hours = entry.reportHours, hours > 0 {
                    Text(String(format: "%.2f h", locale: Locale(identifier: "it_IT"), hours))
                        .font(.subheadline.bold()).foregroundStyle(EmployeePalette.accent)
                }
                Text(entry.approvalLabel).font(.caption.bold()).foregroundStyle(stateColor)
            }
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(EmployeePalette.line, lineWidth: 1))
    }

    private func dateLabel(_ day: String) -> String {
        guard let date = DateFormatter.employeeDay.date(from: day) else { return day }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "it_IT")
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "dd/MM/yyyy"
        return formatter.string(from: date)
    }
}

private extension DateFormatter {
    static let employeeDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

private extension Calendar {
    static var employee: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

private struct EmployeeRequestsView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @State private var showingNewRequest = false
    @State private var requestType = "ferie"
    @State private var title = ""
    @State private var description = ""
    @State private var startDate = ""
    @State private var endDate = ""

    var body: some View {
        Group {
            List {
                Section {
                    Button { showingNewRequest = true } label: {
                        Label("Nuova richiesta", systemImage: "plus.circle.fill")
                            .font(.headline).foregroundStyle(EmployeePalette.accent)
                    }
                }
                Section("Le tue richieste") {
                    if store.requests.isEmpty {
                        Text("Non hai ancora inviato richieste.").foregroundStyle(EmployeePalette.muted)
                    } else {
                        ForEach(store.requests) { request in
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    Text(request.title).font(.headline).foregroundStyle(EmployeePalette.ink)
                                    Spacer()
                                    Text((request.status ?? "pendente").capitalized)
                                        .font(.caption.weight(.bold)).foregroundStyle(EmployeePalette.accent)
                                }
                                Text("\(request.type.capitalized) · \(request.startDate ?? "Data non indicata")")
                                    .font(.caption).foregroundStyle(EmployeePalette.muted)
                                if let description = request.description, !description.isEmpty {
                                    Text(description).font(.subheadline).foregroundStyle(EmployeePalette.ink)
                                }
                                if let response = request.response, !response.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Risposta dell’ufficio").font(.caption.bold()).foregroundStyle(EmployeePalette.accent)
                                        Text(response).font(.subheadline).foregroundStyle(EmployeePalette.ink)
                                    }
                                    .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(EmployeePalette.accentSoft.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                            .padding(.vertical, 5)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(EmployeePalette.canvas)
            .navigationTitle("Richieste")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .sheet(isPresented: $showingNewRequest) { requestForm }
        }
    }

    private var requestForm: some View {
        NavigationStack {
            Form {
                Section("Dettagli richiesta") {
                    Picker("Categoria", selection: $requestType) {
                        Text("Ferie").tag("ferie")
                        Text("Permesso").tag("permesso")
                        Text("Materiale").tag("materiale")
                        Text("Altro").tag("altro")
                    }
                    TextField("Titolo", text: $title)
                    TextField("Descrizione", text: $description, axis: .vertical).lineLimit(3...6)
                }
                Section("Periodo facoltativo") {
                    TextField("Data inizio · AAAA-MM-GG", text: $startDate)
                        .textInputAutocapitalization(.never)
                    TextField("Data fine · AAAA-MM-GG", text: $endDate)
                        .textInputAutocapitalization(.never)
                }
                if let error = store.errorMessage {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Nuova richiesta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { showingNewRequest = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.isSaving ? "Invio…" : "Invia") {
                        Task {
                            let created = await store.createRequest(type: requestType, title: title,
                                description: description, startDate: startDate.isEmpty ? nil : startDate,
                                endDate: endDate)
                            if created { showingNewRequest = false; title = ""; description = ""; startDate = ""; endDate = "" }
                        }
                    }
                    .disabled(store.isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct EmployeeVehiclesView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @State private var selectedVehicle: EmployeeVehicle?
    @State private var returningVehicle: EmployeeVehicle?

    var body: some View {
        Group {
            List {
                if let error = store.vehicleError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Button("Riprova") { Task { _ = await store.refreshVehicles() } }
                    }
                }
                if store.isLoadingVehicles && store.vehicles.isEmpty {
                    ProgressView("Caricamento mezzi…")
                } else if store.vehicles.isEmpty && store.vehicleError == nil {
                    Text("Nessun mezzo disponibile.").foregroundStyle(EmployeePalette.muted)
                }
                ForEach(["aziendale", "noleggio"], id: \.self) { ownership in
                    let vehicles = store.vehicles.filter { $0.ownership == ownership }
                    if !vehicles.isEmpty {
                        Section(ownership == "noleggio" ? "Mezzi a noleggio (\(vehicles.count))" : "Mezzi aziendali (\(vehicles.count))") {
                            ForEach(vehicles) { vehicle in
                                VStack(alignment: .leading, spacing: 9) {
                                    HStack {
                                        Label(vehicle.name, systemImage: "car.fill").font(.headline)
                                        Spacer()
                                        Text(vehicle.status == "disponibile" ? "Disponibile" : "In uso")
                                            .font(.caption.bold())
                                            .foregroundStyle(vehicle.status == "disponibile" ? EmployeePalette.success : EmployeePalette.muted)
                                    }
                                    Text(vehicle.ownership == "noleggio" ? "A NOLEGGIO" : "AZIENDALE")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(vehicle.ownership == "noleggio" ? .purple : EmployeePalette.accent)
                                    Text([vehicle.plate, vehicle.brand, vehicle.model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(EmployeePalette.muted)
                                    if let name = vehicle.assignedUserName {
                                        Text("In uso da \(name)").font(.caption).foregroundStyle(EmployeePalette.muted)
                                    }
                                    if vehicle.assignedUserID == store.profile?.id, vehicle.assignmentID != nil {
                                        Button("Restituisci") { returningVehicle = vehicle }
                                            .font(.subheadline.weight(.semibold)).foregroundStyle(EmployeePalette.accent)
                                            .confirmationDialog("Confermi la restituzione di \(vehicle.name)?", isPresented: Binding(
                                                get: { returningVehicle?.id == vehicle.id },
                                                set: { if !$0 && returningVehicle?.id == vehicle.id { returningVehicle = nil } }
                                            ), titleVisibility: .visible) {
                                                Button("Conferma restituzione") {
                                                    Task { _ = await store.finishVehicle(vehicle) }
                                                    returningVehicle = nil
                                                }
                                                Button("Annulla", role: .cancel) { returningVehicle = nil }
                                            } message: {
                                                Text("\(vehicle.ownership == "noleggio" ? "Mezzo a noleggio" : "Mezzo aziendale") · \(vehicle.plate)")
                                            }
                                    } else if vehicle.status == "disponibile" {
                                        Button("Prendi in carico") { selectedVehicle = vehicle }
                                            .font(.subheadline.weight(.semibold)).foregroundStyle(EmployeePalette.accent)
                                            .confirmationDialog("Prendere in carico \(vehicle.name)?", isPresented: Binding(
                                                get: { selectedVehicle?.id == vehicle.id },
                                                set: { if !$0 && selectedVehicle?.id == vehicle.id { selectedVehicle = nil } }
                                            ), titleVisibility: .visible) {
                                                Button("Conferma presa") {
                                                    Task { _ = await store.takeVehicle(vehicle) }
                                                    selectedVehicle = nil
                                                }
                                                Button("Annulla", role: .cancel) { selectedVehicle = nil }
                                            } message: {
                                                Text("\(vehicle.ownership == "noleggio" ? "Mezzo a noleggio" : "Mezzo aziendale") · \(vehicle.plate)")
                                            }
                                    }
                                }
                                .padding(.vertical, 5)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(EmployeePalette.canvas)
            .navigationTitle("Mezzi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .disabled(store.isSaving)
            .overlay {
                if store.isSaving {
                    ProgressView("Registrazione…")
                        .padding(16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .task { _ = await store.refreshVehicles() }
            .refreshable { _ = await store.refreshVehicles() }
        }
    }
}

struct SectionTitle: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.bold()).foregroundStyle(EmployeePalette.ink)
            Text(subtitle).font(.subheadline).foregroundStyle(EmployeePalette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 3)
    }
}

struct EmptyModuleState: View {
    let title: String
    let message: String
    let symbol: String
    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 26, weight: .medium)).foregroundStyle(EmployeePalette.muted)
            Text(title).font(.headline).foregroundStyle(EmployeePalette.ink)
            Text(message).font(.subheadline).multilineTextAlignment(.center).foregroundStyle(EmployeePalette.muted)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 32)
    }
}

private struct EmployeeTodayView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @Binding var selection: EmployeeTab
    @State private var servicePath = NavigationPath()
    @State private var showingCalendar = false
    @State private var selectedVehicle: EmployeeVehicle?
    @State private var selectedTask: EmployeeTask?

    private var todaysTasks: [EmployeeTask] {
        let today = DateFormatter.employeeDay.string(from: Date())
        return store.tasks.filter { !$0.isFinished && ($0.calendarDates.contains(today) || (($0.status ?? "").contains("corso"))) }
            .sorted {
                let firstInProgress = ($0.status ?? "").contains("corso")
                let secondInProgress = ($1.status ?? "").contains("corso")
                if firstInProgress != secondInProgress { return firstInProgress }
                return ($0.startTime ?? "99:99") < ($1.startTime ?? "99:99")
            }
    }

    var body: some View {
        NavigationStack(path: $servicePath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "it_IT"))).capitalized)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(EmployeePalette.muted)
                        Text("Ciao, \(store.profile?.nome ?? "")")
                            .font(.largeTitle.bold())
                            .foregroundStyle(EmployeePalette.ink)
                    }
                    EmployeeAttendancePanel()
                    if let vehicle = store.vehicles.first(where: {
                        $0.assignmentID != nil && $0.assignedUserID == store.profile?.id
                    }) {
                        Button { selectedVehicle = vehicle } label: {
                            AssignedVehicleHomeCard(vehicle: vehicle)
                        }
                        .buttonStyle(.plain)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("I lavori di oggi")
                                .font(.title3.bold())
                                .foregroundStyle(EmployeePalette.ink)
                            Spacer()
                            Button("Calendario") { showingCalendar = true }
                                .font(.subheadline.weight(.semibold)).foregroundStyle(EmployeePalette.accent)
                        }
                        if store.isLoading && store.tasks.isEmpty {
                            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 14)
                        } else if todaysTasks.isEmpty {
                            Text("Non hai lavori pianificati per oggi.")
                                .font(.subheadline).foregroundStyle(EmployeePalette.success)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(15)
                                .background(EmployeePalette.success.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                        } else {
                            ForEach(todaysTasks.prefix(3)) { task in
                                Button { selectedTask = task } label: { EmployeeTaskCard(task: task) }
                                    .buttonStyle(.plain)
                            }
                        }
                        Button { selection = .tasks } label: {
                            HStack {
                                Text(todaysTasks.count > 3 ? "Vedi tutti i lavori (\(todaysTasks.count) oggi)" : "Vedi tutti i tuoi lavori")
                                Spacer()
                                Image(systemName: "chevron.right")
                            }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(EmployeePalette.accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                        }
                    }
                    VStack(alignment: .leading, spacing: 11) {
                        Text("Ti serve altro?").font(.title3.bold()).foregroundStyle(EmployeePalette.ink)
                        HStack(spacing: 8) {
                            EmployeeQuickAction(title: "Richieste", symbol: "plus.circle.fill") { openService(.requests) }
                            EmployeeQuickAction(title: "Mezzi", symbol: "car.fill") { openService(.vehicles) }
                            EmployeeQuickAction(title: "Consegne", symbol: "shippingbox.fill") { openService(.delivery) }
                        }
                    }
                }
                .padding(20)
            }
            .background(EmployeePalette.canvas)
            .refreshable { await store.loadHome() }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $selectedVehicle) { vehicle in
                EmployeeVehicleAssignmentDetailSheet(vehicle: vehicle)
            }
            .sheet(isPresented: $showingCalendar) {
                NavigationStack { EmployeeCalendarView() }
            }
            .sheet(item: $selectedTask) { EmployeeTaskEditorView(task: $0) }
            .navigationDestination(for: EmployeeServiceRoute.self) { route in
                Group {
                    switch route {
                    case .attendance: EmployeeAttendanceHistoryView()
                    case .attendanceChanges: EmployeeAttendanceChangesHistory()
                    case .calendar: EmployeeCalendarView()
                    case .requests: EmployeeRequestsView()
                    case .vehicles: EmployeeVehiclesView()
                    case .delivery: EmployeeDeliveryView()
                    case .verifications: EmployeeVerificationsView()
                    case .internalMessages: EmployeeInternalCommunicationsView()
                    case .profile: EmployeeProfileView()
                    }
                }
                .toolbar(.visible, for: .navigationBar)
            }
            .task {
                while !Task.isCancelled {
                    await store.refreshAttendance()
                    await store.refreshClockReminder()
                    do { try await Task.sleep(for: .seconds(30)) } catch { break }
                }
            }
        }
    }

    private func openService(_ route: EmployeeServiceRoute) {
        servicePath.append(route)
    }
}

private struct EmployeeAttendancePanel: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @State private var confirmClockOut = false
    @State private var checkingVehicleAssignments = false
    @State private var confirmingAttendanceID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let error = store.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.red.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
            }
            HStack(spacing: 9) {
                Image(systemName: "clock.fill").foregroundStyle(EmployeePalette.accentBright)
                Text(!store.attendanceAvailable ? "Timbrature" : store.calendarAbsence?.type ?? store.shiftState.title)
                    .font(.headline).foregroundStyle(.white)
                Spacer()
                Text(Date.now.formatted(date: .omitted, time: .shortened))
                    .font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(.white.opacity(0.85))
            }
            if !store.attendanceAvailable {
                if let error = store.attendanceError {
                    Text("Impossibile verificare le timbrature: \(error)")
                        .font(.subheadline).foregroundStyle(.white)
                    Button("Riprova") { Task { await store.refreshAttendance() } }
                        .buttonStyle(.bordered).tint(.white)
                } else {
                    ProgressView("Verifica timbrature…").tint(.white).foregroundStyle(.white)
                }
            } else if let absence = store.calendarAbsence {
                Text("Non devi timbrare durante questo periodo.").font(.title3.bold()).foregroundStyle(.white)
                Text("Valida fino al \(displayDay(absence.endDate))")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.85))
            } else {
                Text(shiftDetail).font(.system(size: 27, weight: .bold)).foregroundStyle(.white)
                Text(shiftInstruction).font(.subheadline).foregroundStyle(.white.opacity(0.8))
                if let attendance = store.attendance {
                    if let start = attendance.breakStart, let end = attendance.breakEnd, !end.isEmpty {
                        Text("Pausa \(EmployeeAttendance.clockLabel(start)) – \(EmployeeAttendance.clockLabel(end)) · \(attendance.breakMinutes ?? 0) min")
                            .font(.caption).foregroundStyle(.white.opacity(0.8))
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if let hours = attendance.elapsedHours(at: context.date) {
                            Text("\(store.shiftState == .finished ? "Ore nette" : "Stima ore nette") · \(Int(hours))h \(Int(hours * 60) % 60)m")
                                .font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.8))
                            if hours >= 20 && (attendance.checkOut ?? "").isEmpty {
                                Text("Turno aperto da oltre 20 ore: verifica con l'ufficio una eventuale uscita dimenticata.")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        } else {
                            Text("Ore non disponibili: formato orario non valido")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                if let reminder = store.clockReminder, reminder.matches(store.attendance) {
                    Label(reminder.title, systemImage: "bell.badge.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(EmployeePalette.accentBright)
                    HStack {
                        Button("Rimanda 15 min") { Task { await store.clockReminderAction("snooze") } }
                        Button("Disattiva oggi") { Task { await store.clockReminderAction("mute_today") } }
                    }
                    .font(.caption.weight(.semibold)).buttonStyle(.bordered).tint(.white)
                }
                if store.openAttendance.count > 1 {
                    Text("Risultano \(store.openAttendance.count) turni aperti. Seleziona quello da gestire.")
                        .font(.caption).foregroundStyle(.white.opacity(0.85))
                    Picker("Turno aperto", selection: Binding(
                        get: { store.attendance?.id ?? "" },
                        set: { store.selectAttendance($0) }
                    )) {
                        ForEach(store.openAttendance) { entry in
                            Text("\(entry.date) · \(EmployeeAttendance.clockLabel(entry.checkIn))").tag(entry.id)
                        }
                    }
                    .tint(.white)
                    .disabled(store.isSaving || checkingVehicleAssignments || confirmClockOut)
                }
                if store.shiftState == .working, (store.attendance?.breakStart ?? "").isEmpty {
                    Button {
                        Task { await store.startBreak() }
                    } label: {
                        Text("Inizio pausa").font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.5), lineWidth: 1))
                    .disabled(store.isSaving || store.isLoading)
                }
                Button {
                    if store.shiftState == .working {
                        checkingVehicleAssignments = true
                        Task {
                            if await store.refreshVehicles() {
                                confirmingAttendanceID = store.attendance?.id
                                confirmClockOut = true
                            }
                            checkingVehicleAssignments = false
                        }
                    }
                    else { Task { await store.performPrimaryShiftAction() } }
                } label: {
                    HStack(spacing: 9) {
                        if store.isSaving || checkingVehicleAssignments { ProgressView().tint(EmployeePalette.ink) }
                        Text(checkingVehicleAssignments ? "Verifica mezzo…" : store.isSaving ? "Registrazione…" : store.shiftState.actionTitle)
                    }
                    .font(.headline)
                    .foregroundStyle(EmployeePalette.ink)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(EmployeePalette.accentBright, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(store.isSaving || store.isLoading || checkingVehicleAssignments)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EmployeePalette.ink, in: RoundedRectangle(cornerRadius: 20))
        .confirmationDialog("Confermi l’uscita dal turno?", isPresented: $confirmClockOut, titleVisibility: .visible) {
            Button(assignedVehicles.isEmpty ? "Conferma uscita" : "Timbra comunque", role: .destructive) {
                guard store.attendance?.id == confirmingAttendanceID, store.shiftState == .working else {
                    store.errorMessage = "Il turno è cambiato. Verifica le timbrature prima di confermare l'uscita."
                    return
                }
                Task { await store.performPrimaryShiftAction() }
            }
            Button("Continua a lavorare", role: .cancel) { }
        } message: {
            Text("Turno \(store.attendance?.date ?? "") · ingresso \(EmployeeAttendance.clockLabel(store.attendance?.checkIn))." +
                 (assignedVehicles.isEmpty ? "" :
                  "\nPrima di timbrare l’uscita, ricorda di chiudere l’assegnazione del mezzo: " +
                  assignedVehicles.map { "\($0.name) (\($0.plate))" }.joined(separator: ", ") + "."))
        }
    }

    private var assignedVehicles: [EmployeeVehicle] {
        store.vehicles.filter { $0.assignmentID != nil && $0.assignedUserID == store.profile?.id }
    }

    private func displayDay(_ day: String) -> String {
        guard let date = DateFormatter.employeeDay.date(from: day) else { return day }
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "dd/MM/yyyy"
        return formatter.string(from: date)
    }

    private var shiftInstruction: String {
        switch store.shiftState {
        case .notStarted: "Registra l'ingresso quando inizi il turno."
        case .working: "Timbra inizio e fine pausa quando la fai. Nessuna pausa automatica."
        case .onBreak: "Premi qui quando riprendi il lavoro."
        case .finished: "Ingresso \(EmployeeAttendance.clockLabel(store.attendance?.checkIn)) · Uscita \(EmployeeAttendance.clockLabel(store.attendance?.checkOut))"
        }
    }

    private var shiftDetail: String {
        switch store.shiftState {
        case .notStarted: "Buon lavoro.\nInizia da qui."
        case .working: "Ingresso \(store.attendance?.date ?? "") alle \(EmployeeAttendance.clockLabel(store.attendance?.checkIn))"
        case .onBreak: "Pausa dalle \(EmployeeAttendance.clockLabel(store.attendance?.breakStart))"
        case .finished: "A presto!"
        }
    }
}

private struct EmployeeQuickAction: View {
    let title: String
    let symbol: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 23, weight: .semibold)).foregroundStyle(EmployeePalette.accent)
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(EmployeePalette.ink).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 78)
            .background(.white, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(EmployeePalette.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

private struct EmployeeTasksView: View {
    @EnvironmentObject private var store: EmployeeAppStore

    var body: some View {
        NavigationStack {
            Group {
                if store.tasks.isEmpty && store.isLoading {
                    ProgressView("Caricamento lavori…")
                } else if store.tasks.isEmpty {
                    ContentUnavailableView("Nessun lavoro", systemImage: "wrench.and.screwdriver", description: Text("Le lavorazioni assegnate compariranno qui."))
                } else {
                    List(store.tasks) { task in EmployeeTaskCard(task: task).listRowSeparator(.hidden).listRowBackground(Color.clear) }
                        .listStyle(.plain)
                        .refreshable { await store.loadHome() }
                }
            }
            .background(EmployeePalette.canvas)
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

private struct EmployeeTaskCard: View {
    let task: EmployeeTask

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text((task.status ?? "da_fare").replacingOccurrences(of: "_", with: " ").capitalized)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(EmployeePalette.accent)
                Spacer()
                if let deadline = task.deadline, !deadline.isEmpty {
                    Text(String(deadline.prefix(10))).font(.caption).foregroundStyle(EmployeePalette.muted)
                }
            }
            Text(task.title).font(.headline).foregroundStyle(EmployeePalette.ink)
            if let parent = task.parentTaskID, !parent.isEmpty {
                Text("Rientro · Lavorazione principale: \(parent)")
                    .font(.caption).foregroundStyle(EmployeePalette.accent)
            }
            if !task.plannedTime.isEmpty {
                Label(task.plannedTime, systemImage: "clock")
                    .font(.caption).foregroundStyle(EmployeePalette.muted)
            }
            if let client = task.client?.name, !client.isEmpty {
                Label(client, systemImage: "building.2").font(.subheadline).foregroundStyle(EmployeePalette.muted)
            }
            if let description = task.description, !description.isEmpty {
                Text(description).font(.subheadline).foregroundStyle(EmployeePalette.muted).lineLimit(3)
            }
            ProgressView(value: Double(task.progress ?? 0), total: 100).tint(EmployeePalette.accent)
            Text("\(task.progress ?? 0)% completato").font(.caption).foregroundStyle(EmployeePalette.muted)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(EmployeePalette.line, lineWidth: 1))
    }
}

private struct EmployeeProfileView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @State private var selectedPhoto: PhotosPickerItem?

    var body: some View {
        Group {
            Form {
                Section {
                    HStack(spacing: 14) {
                        profileAvatar
                        VStack(alignment: .leading, spacing: 3) {
                            Text(store.profile?.displayName ?? "").font(.headline)
                            Text(store.profile?.ruolo.capitalized ?? "").font(.caption).foregroundStyle(EmployeePalette.muted)
                        }
                        Spacer()
                        PhotosPicker(selection: $selectedPhoto, matching: .images) {
                            Image(systemName: "camera.fill").foregroundStyle(EmployeePalette.accent)
                        }
                        .accessibilityLabel("Cambia foto profilo")
                    }
                    .padding(.vertical, 5)
                }
                Section("Account") {
                    LabeledContent("Nome", value: store.profile?.displayName ?? "")
                    LabeledContent("Ruolo", value: store.profile?.ruolo.capitalized ?? "")
                }
                Section {
                    EmployeeLogoutButton()
                }
            }
            .navigationTitle("Profilo")
            .onChange(of: selectedPhoto) { _, item in
                guard let item else { return }
                Task { await upload(item) }
            }
            .overlay {
                if store.isSaving { ProgressView().padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)) }
            }
        }
    }

    @ViewBuilder
    private var profileAvatar: some View {
        if let value = store.profile?.fotoProfilo, let url = URL(string: value) {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                initials
            }
            .frame(width: 58, height: 58).clipShape(Circle())
        } else { initials }
    }

    private var initials: some View {
        Text(store.profile?.displayName.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased() ?? "")
            .font(.headline.bold()).foregroundStyle(EmployeePalette.accent)
            .frame(width: 58, height: 58).background(EmployeePalette.accentSoft, in: Circle())
    }

    private func upload(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                store.errorMessage = "Immagine non valida. Scegline un'altra."
                return
            }
            let scale = min(1, 400 / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let resized = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            guard let jpeg = resized.jpegData(compressionQuality: 0.78) else {
                store.errorMessage = "Impossibile preparare la foto."
                return
            }
            _ = await store.uploadProfilePhoto(jpeg)
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }
}

private struct EmployeeLogoutButton: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @State private var showingConfirmation = false

    var body: some View {
        Button(role: .destructive) { showingConfirmation = true } label: {
            Label("Esci dall’account", systemImage: "rectangle.portrait.and.arrow.right")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .confirmationDialog("Vuoi uscire dall'account?", isPresented: $showingConfirmation, titleVisibility: .visible) {
            Button("Esci", role: .destructive) { Task { await store.signOut() } }
            Button("Annulla", role: .cancel) { }
        }
    }
}

private extension View {
    func employeeField() -> some View {
        padding(15)
            .background(.white, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.black.opacity(0.1), lineWidth: 1))
    }
}
