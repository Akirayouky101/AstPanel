import SwiftUI
import CoreText
import UIKit

struct TechnicalReportsView: View {
    let service: SupabaseService
    let profile: AdminProfile

    @State private var reports: [AdminTechnicalReport] = []
    @State private var searchText = ""
    @State private var typeFilter = ""
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var editorRequest: TechnicalReportEditorRequest?
    @State private var reportToDelete: AdminTechnicalReport?
    @State private var exportedPDF: URL?
    @State private var exportErrorMessage: String?

    private var filteredReports: [AdminTechnicalReport] {
        reports.filter { report in
            (typeFilter.isEmpty || report.tipoDocumento == typeFilter) &&
            [
                report.oggetto, report.clienteNome, report.clienteIndirizzo, report.clienteCitta,
                report.luogoIntervento, report.tecnico, report.tipoDocumento, report.esito,
                report.numero.map(String.init)
            ]
            .compactMap { $0 }
            .contains { $0.localizedCaseInsensitiveContains(searchText) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ASTSectionHeading(
                    title: "Relazioni Tecniche",
                    subtitle: "Relazioni d’intervento e dichiarazioni tecniche."
                )

                ASTTintedSectionCard(
                    title: "Ricerca e filtri",
                    symbol: "line.3.horizontal.decrease.circle",
                    tint: Color(red: 0.02, green: 0.41, blue: 0.63),
                    background: Color(red: 0.92, green: 0.97, blue: 1)
                ) {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(ASTTheme.muted)
                        TextField("Cerca cliente, oggetto, luogo o numero", text: $searchText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(ASTTheme.muted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                    .background(.white, in: RoundedRectangle(cornerRadius: 10))
                    Menu {
                        Button("Tutti i documenti") { typeFilter = "" }
                        Button("Relazioni di lavorazione") { typeFilter = "relazione_lavorazione" }
                        Button("Dichiarazioni tecniche") { typeFilter = "dichiarazione_tecnica" }
                    } label: {
                        HStack {
                            Image(systemName: "doc.text.magnifyingglass")
                                .foregroundStyle(ASTTheme.blue)
                            Text(typeFilter.isEmpty ? "Tutti i documenti" : (typeFilter == "dichiarazione_tecnica" ? "Dichiarazioni tecniche" : "Relazioni di lavorazione"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ASTTheme.ink)
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(ASTTheme.muted)
                        }
                        .padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 10))
                    }
                }

                HStack {
                    Text("\(reports.count) documenti")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ASTTheme.muted)
                    Spacer()
                    Button {
                        editorRequest = TechnicalReportEditorRequest(report: nil)
                    } label: {
                        Label("Nuovo documento", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if isLoading {
                    ProgressView("Caricamento relazioni…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label("Archivio non disponibile", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Riprova") { Task { await load() } }
                    }
                } else if filteredReports.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty && typeFilter.isEmpty ? "Nessun documento registrato" : "Nessun risultato",
                        systemImage: "doc.text",
                        description: Text("Le relazioni tecniche compariranno qui.")
                    )
                    .frame(minHeight: 160)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredReports) { report in
                            reportCard(report)
                        }
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: 1050, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Relazioni Tecniche")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(item: $editorRequest) { request in
            TechnicalReportEditor(
                report: request.report,
                service: service,
                profileID: profile.id,
                onSave: { id, values in
                    try await service.saveTechnicalReport(id: id, values: values)
                    await load()
                }
            )
        }
        .confirmationDialog(
            "Eliminare definitivamente questo documento?",
            isPresented: Binding(
                get: { reportToDelete != nil },
                set: { if !$0 { reportToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Elimina documento", role: .destructive) {
                guard let reportToDelete else { return }
                Task { await delete(reportToDelete) }
            }
        } message: {
            Text(reportToDelete?.oggetto ?? "")
        }
        .sheet(isPresented: Binding(
            get: { exportedPDF != nil },
            set: { if !$0 { exportedPDF = nil } }
        )) {
            if let exportedPDF {
                TechnicalReportShareSheet(url: exportedPDF)
            }
        }
        .alert("PDF non disponibile", isPresented: Binding(
            get: { exportErrorMessage != nil },
            set: { if !$0 { exportErrorMessage = nil } }
        )) {
            Button("OK") { exportErrorMessage = nil }
        } message: {
            Text(exportErrorMessage ?? "")
        }
    }

    private func reportCard(_ report: AdminTechnicalReport) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(report.oggetto)
                        .font(.headline)
                        .foregroundStyle(ASTTheme.ink)
                    Text(report.clienteNome)
                        .font(.subheadline)
                        .foregroundStyle(ASTTheme.muted)
                }
                Spacer()
                if let numero = report.numero {
                    Text("#\(numero)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(ASTTheme.blue)
                }
            }
            Text("\(report.tipoDocumento == "dichiarazione_tecnica" ? "Dichiarazione tecnica" : "Relazione intervento") · \(Self.displayDate(report.dataIntervento))")
                .font(.caption)
                .foregroundStyle(ASTTheme.muted)
            if let result = report.esito, !result.isEmpty {
                Text("Esito: \(result)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ASTTheme.ink)
            }
            HStack {
                Spacer()
                Button {
                    do {
                        exportedPDF = try TechnicalReportPDF.export(report)
                    } catch {
                        exportErrorMessage = error.localizedDescription
                    }
                } label: {
                    Label("PDF", systemImage: "arrow.down.doc")
                }
                .buttonStyle(.bordered)
                Button("Modifica", systemImage: "pencil") {
                    editorRequest = TechnicalReportEditorRequest(report: report)
                }
                .buttonStyle(.bordered)
                Button(role: .destructive) {
                    reportToDelete = report
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Elimina documento")
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 15))
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            reports = try await service.loadTechnicalReports()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ report: AdminTechnicalReport) async {
        defer { reportToDelete = nil }
        do {
            try await service.deleteTechnicalReport(id: report.id)
            await load()
        } catch {
            errorMessage = "Eliminazione non riuscita: \(error.localizedDescription)"
        }
    }

    private static func displayDate(_ value: String) -> String {
        guard let date = dateFormatter.date(from: value) else { return value }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()
}

private struct TechnicalReportEditorRequest: Identifiable {
    let id = UUID()
    let report: AdminTechnicalReport?
}

private struct TechnicalReportEditor: View {
    let report: AdminTechnicalReport?
    let service: SupabaseService
    let profileID: UUID
    let onSave: (UUID?, [String: Any]) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var clients: [AdminClient] = []
    @State private var clientLoadError: String?
    @State private var clientID: String
    @State private var type: String
    @State private var customerName: String
    @State private var address: String
    @State private var city: String
    @State private var postalCode: String
    @State private var province: String
    @State private var phone: String
    @State private var email: String
    @State private var vatNumber: String
    @State private var taxCode: String
    @State private var interventionDate: Date
    @State private var interventionPlace: String
    @State private var subject: String
    @State private var description: String
    @State private var workPerformed: String
    @State private var outcome: String
    @State private var notes: String
    @State private var technician: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(
        report: AdminTechnicalReport?,
        service: SupabaseService,
        profileID: UUID,
        onSave: @escaping (UUID?, [String: Any]) async throws -> Void
    ) {
        self.report = report
        self.service = service
        self.profileID = profileID
        self.onSave = onSave
        _clientID = State(initialValue: report?.clienteID?.uuidString ?? "")
        _type = State(initialValue: report?.tipoDocumento ?? "relazione_lavorazione")
        _customerName = State(initialValue: report?.clienteNome ?? "")
        _address = State(initialValue: report?.clienteIndirizzo ?? "")
        _city = State(initialValue: report?.clienteCitta ?? "")
        _postalCode = State(initialValue: report?.clienteCap ?? "")
        _province = State(initialValue: report?.clienteProvincia ?? "")
        _phone = State(initialValue: report?.clienteTelefono ?? "")
        _email = State(initialValue: report?.clienteEmail ?? "")
        _vatNumber = State(initialValue: report?.clientePartitaIva ?? "")
        _taxCode = State(initialValue: report?.clienteCodiceFiscale ?? "")
        _interventionDate = State(initialValue: Self.dateFormatter.date(from: report?.dataIntervento ?? "") ?? Date())
        _interventionPlace = State(initialValue: report?.luogoIntervento ?? "")
        _subject = State(initialValue: report?.oggetto ?? "")
        _description = State(initialValue: report?.descrizione ?? "")
        _workPerformed = State(initialValue: report?.interventoEseguito ?? "")
        _outcome = State(initialValue: report?.esito ?? "")
        _notes = State(initialValue: report?.note ?? "")
        _technician = State(initialValue: report?.tecnico ?? "")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ASTModalHeader(
                    title: report == nil ? "Nuova Relazione" : "Modifica Relazione",
                    subtitle: "Documento tecnico e dati dell’intervento",
                    symbol: "doc.text",
                    onClose: { dismiss() }
                )

                ScrollView {
                    VStack(spacing: 12) {
                        ASTTintedSectionCard(
                            title: "Documento",
                            symbol: "doc.text",
                            tint: Color(red: 0.02, green: 0.41, blue: 0.63),
                            background: Color(red: 0.92, green: 0.97, blue: 1)
                        ) {
                            Menu {
                                Button("Relazione intervento") { type = "relazione_lavorazione" }
                                Button("Dichiarazione tecnica") { type = "dichiarazione_tecnica" }
                            } label: {
                                reportMenuRow(
                                    label: "Tipo documento",
                                    value: type == "dichiarazione_tecnica" ? "Dichiarazione tecnica" : "Relazione intervento",
                                    symbol: "chevron.down"
                                )
                            }
                            reportField("Oggetto *", text: $subject)
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Data intervento").font(.caption.weight(.semibold)).foregroundStyle(ASTTheme.muted)
                                    DatePicker("Data intervento", selection: $interventionDate, displayedComponents: .date)
                                        .labelsHidden()
                                }
                                Spacer()
                            }
                            HStack(spacing: 10) {
                                reportField("Luogo intervento", text: $interventionPlace)
                                reportField("Tecnico incaricato", text: $technician)
                            }
                        }

                        ASTTintedSectionCard(
                            title: "Dati cliente",
                            symbol: "person.crop.rectangle",
                            tint: Color(red: 0.44, green: 0.28, blue: 0.72),
                            background: Color(red: 0.96, green: 0.93, blue: 1)
                        ) {
                            Menu {
                                Button("Nessun cliente collegato") { clientID = "" }
                                ForEach(clients) { client in
                                    Button(client.ragioneSociale) { clientID = client.id.uuidString }
                                }
                            } label: {
                                reportMenuRow(
                                    label: "Anagrafica clienti",
                                    value: clients.first(where: { $0.id.uuidString == clientID })?.ragioneSociale ?? "Seleziona cliente",
                                    symbol: "person.crop.circle"
                                )
                            }
                            reportField("Ragione sociale / nominativo *", text: $customerName)
                            reportField("Indirizzo", text: $address)
                            HStack(spacing: 10) {
                                reportField("Città", text: $city)
                                reportField("CAP", text: $postalCode)
                                reportField("Provincia", text: $province)
                            }
                            HStack(spacing: 10) {
                                reportField("Telefono", text: $phone)
                                    .keyboardType(.phonePad)
                                reportField("Email", text: $email)
                                    .keyboardType(.emailAddress)
                                    .textInputAutocapitalization(.never)
                            }
                            HStack(spacing: 10) {
                                reportField("Partita IVA", text: $vatNumber)
                                reportField("Codice fiscale", text: $taxCode)
                            }
                            if let clientLoadError {
                                Label("Elenco clienti non disponibile: \(clientLoadError)", systemImage: "exclamationmark.triangle")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }

                        ASTTintedSectionCard(
                            title: "Intervento",
                            symbol: "wrench.and.screwdriver",
                            tint: Color(red: 0.08, green: 0.50, blue: 0.49),
                            background: Color(red: 0.91, green: 0.97, blue: 0.96)
                        ) {
                            reportMultilineField("Situazione riscontrata / premessa", text: $description, minLines: 4)
                            reportMultilineField("Lavorazioni e verifiche eseguite", text: $workPerformed, minLines: 6)
                            reportMultilineField("Esito e dichiarazione conclusiva", text: $outcome, minLines: 4)
                            reportMultilineField("Note, prescrizioni e raccomandazioni", text: $notes, minLines: 3)
                            HStack(spacing: 10) {
                                signaturePlaceholder("Firma del tecnico")
                                signaturePlaceholder("Firma del cliente")
                            }
                            .padding(.top, 8)
                        }

                        if let errorMessage {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.red)
                                .padding(13)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: 820, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .background(Color(red: 0.97, green: 0.97, blue: 0.98))

                HStack(spacing: 12) {
                    Button("Annulla") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ASTTheme.muted)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .disabled(isSaving)
                    Spacer()
                    Button {
                        Task { await save() }
                    } label: {
                        HStack(spacing: 8) {
                            if isSaving { ProgressView().tint(.white) }
                            else { Label("Salva documento", systemImage: "checkmark") }
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(LinearGradient(colors: [ASTTheme.blue, ASTTheme.teal], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(isSaving)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(.white)
                .overlay(alignment: .top) { ASTTheme.border.frame(height: 1) }
            }
            .toolbar(.hidden, for: .navigationBar)
            .task { await loadClients() }
            .onChange(of: clientID) { _, newValue in
                guard report == nil,
                      let client = clients.first(where: { $0.id.uuidString == newValue }) else { return }
                customerName = client.ragioneSociale
                address = client.indirizzo ?? ""
                city = client.citta ?? ""
                postalCode = client.cap ?? ""
                province = client.provincia ?? ""
                phone = client.telefono ?? ""
                email = client.email ?? ""
                vatNumber = client.partitaIva ?? ""
                taxCode = client.codiceFiscale ?? ""
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(18)
    }

    private func reportField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain)
            .padding(11)
            .background(.white, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(ASTTheme.border, lineWidth: 1))
    }

    private func reportMenuRow(label: String, value: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(ASTTheme.muted)
            HStack {
                Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(ASTTheme.ink)
                Spacer()
                Image(systemName: symbol).font(.caption.weight(.bold)).foregroundStyle(ASTTheme.muted)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(ASTTheme.border, lineWidth: 1))
    }

    private func reportMultilineField(_ prompt: String, text: Binding<String>, minLines: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(prompt).font(.caption.weight(.semibold)).foregroundStyle(ASTTheme.muted)
            TextField(prompt, text: text, axis: .vertical)
                .lineLimit(minLines...(minLines + 3))
                .padding(11)
                .background(.white, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(ASTTheme.border, lineWidth: 1))
        }
    }

    private func signaturePlaceholder(_ title: String) -> some View {
        VStack(spacing: 8) {
            Spacer(minLength: 30)
            ASTTheme.border.frame(height: 1)
            Text(title).font(.caption.weight(.medium)).foregroundStyle(ASTTheme.muted)
        }
        .frame(maxWidth: .infinity)
    }

    private func loadClients() async {
        do {
            clients = try await service.loadClients()
        } catch {
            clientLoadError = error.localizedDescription
        }
    }

    private func save() async {
        let trimmedSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCustomer = customerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSubject.isEmpty, !trimmedCustomer.isEmpty else {
            errorMessage = "Oggetto e nome cliente sono obbligatori."
            return
        }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        let values: [String: Any] = [
            "cliente_id": UUID(uuidString: clientID) as Any? ?? NSNull(),
            "tipo_documento": type,
            "data_intervento": Self.dateFormatter.string(from: interventionDate),
            "luogo_intervento": interventionPlace.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "oggetto": trimmedSubject,
            "descrizione": description.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "intervento_eseguito": workPerformed.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "esito": outcome.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "note": notes.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "tecnico": technician.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "cliente_nome": trimmedCustomer,
            "cliente_indirizzo": address.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "cliente_citta": city.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "cliente_cap": postalCode.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "cliente_provincia": province.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "cliente_telefono": phone.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "cliente_email": email.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "cliente_partita_iva": vatNumber.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "cliente_codice_fiscale": taxCode.trimmingCharacters(in: .whitespacesAndNewlines).nullable
        ]
        do {
            try await onSave(report?.id, values)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()
}

private extension String {
    var nullable: Any {
        isEmpty ? NSNull() : self
    }
}

private enum TechnicalReportPDF {
    static func export(_ report: AdminTechnicalReport) throws -> URL {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        let data = renderer.pdfData { context in
            let text = makeContents(report)
            let framesetter = CTFramesetterCreateWithAttributedString(text)
            let textRect = CGRect(x: 42, y: 42, width: page.width - 84, height: page.height - 84)
            let path = CGPath(rect: textRect, transform: nil)
            var location = 0

            while location < text.length {
                context.beginPage()
                let frame = CTFramesetterCreateFrame(
                    framesetter,
                    CFRange(location: location, length: 0),
                    path,
                    nil
                )
                let visibleRange = CTFrameGetVisibleStringRange(frame)
                guard visibleRange.length > 0 else { break }
                context.cgContext.saveGState()
                context.cgContext.translateBy(x: 0, y: page.height)
                context.cgContext.scaleBy(x: 1, y: -1)
                CTFrameDraw(frame, context.cgContext)
                context.cgContext.restoreGState()
                location += visibleRange.length
            }
        }
        let filename = report.oggetto
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "_")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(filename.isEmpty ? "Relazione_Tecnica" : filename).pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func makeContents(_ report: AdminTechnicalReport) -> NSAttributedString {
        let result = NSMutableAttributedString(string: "")
        let title = report.tipoDocumento == "dichiarazione_tecnica"
            ? "Dichiarazione tecnica"
            : "Relazione di intervento"
        append(title, to: result, font: .boldSystemFont(ofSize: 20), color: UIColor(red: 0.09, green: 0.15, blue: 0.33, alpha: 1))
        var metadata: [String] = []
        if let number = report.numero { metadata.append("Numero: \(number)") }
        metadata.append("Data intervento: \(report.dataIntervento)")
        append(metadata.joined(separator: "  •  "), to: result, font: .systemFont(ofSize: 10), color: .darkGray)
        appendSection("Dati cliente", fields: [
            ("Ragione sociale / nominativo", report.clienteNome),
            ("Indirizzo", report.clienteIndirizzo),
            ("Città", report.clienteCitta),
            ("CAP", report.clienteCap),
            ("Provincia", report.clienteProvincia),
            ("Telefono", report.clienteTelefono),
            ("Email", report.clienteEmail),
            ("Partita IVA", report.clientePartitaIva),
            ("Codice fiscale", report.clienteCodiceFiscale)
        ], to: result)
        appendSection("Intervento", fields: [
            ("Luogo intervento", report.luogoIntervento),
            ("Tecnico incaricato", report.tecnico),
            ("Oggetto", report.oggetto),
            ("Situazione riscontrata / premessa", report.descrizione),
            ("Lavorazioni e verifiche eseguite", report.interventoEseguito),
            ("Esito e dichiarazione conclusiva", report.esito),
            ("Note, prescrizioni e raccomandazioni", report.note)
        ], to: result)
        append("\nFirma del tecnico:\t\t\t\tFirma del cliente:", to: result, font: .systemFont(ofSize: 10), color: .darkGray)
        return result
    }

    private static func appendSection(
        _ title: String,
        fields: [(String, String?)],
        to result: NSMutableAttributedString
    ) {
        result.append(NSAttributedString(string: "\n\n\(title)\n", attributes: [
            .font: UIFont.boldSystemFont(ofSize: 14),
            .foregroundColor: UIColor(red: 0.09, green: 0.15, blue: 0.33, alpha: 1)
        ]))
        for (label, value) in fields {
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            result.append(NSAttributedString(string: "\(label): ", attributes: [
                .font: UIFont.boldSystemFont(ofSize: 10),
                .foregroundColor: UIColor.darkGray
            ]))
            result.append(NSAttributedString(string: "\(value)\n", attributes: [
                .font: UIFont.systemFont(ofSize: 10),
                .foregroundColor: UIColor.darkText
            ]))
        }
    }

    private static func append(_ text: String, to result: NSMutableAttributedString, font: UIFont, color: UIColor) {
        result.append(NSAttributedString(string: "\(text)\n", attributes: [
            .font: font,
            .foregroundColor: color
        ]))
    }
}

private struct TechnicalReportShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
