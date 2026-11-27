import SwiftUI
import UniformTypeIdentifiers

struct EmployeeInternalCommunicationsView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @State private var selectedThread: EmployeeInternalThread?
    @State private var composingNew = false

    private var canUse: Bool {
        ["titolare", "segreteria", "tecnico"].contains(store.profile?.ruolo.lowercased() ?? "")
    }

    var body: some View {
        Group {
            Group {
                if !canUse {
                    ContentUnavailableView("Accesso riservato", systemImage: "lock.fill",
                        description: Text("Comunicazioni riservate a Titolare, Segreteria e Tecnico."))
                } else if store.isLoading && store.internalThreads.isEmpty {
                    ProgressView("Caricamento conversazioni…")
                } else if store.internalThreads.isEmpty {
                    ContentUnavailableView("Nessuna comunicazione", systemImage: "bubble.left.and.bubble.right",
                        description: Text("Apri una conversazione con l’ufficio."))
                } else {
                    List(store.internalThreads) { thread in
                        Button { selectedThread = thread } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(thread.subject).font(.headline).foregroundStyle(EmployeePalette.ink)
                                    Spacer()
                                    if thread.unread > 0 {
                                        Text("\(thread.unread)").font(.caption.bold()).foregroundStyle(.white)
                                            .padding(.horizontal, 8).padding(.vertical, 4)
                                            .background(EmployeePalette.accent, in: Capsule())
                                    }
                                }
                                Text(thread.creator).font(.caption).foregroundStyle(EmployeePalette.muted)
                                if thread.hasDraft {
                                    Text("Bozza").font(.caption.bold()).foregroundStyle(EmployeePalette.accent)
                                }
                            }
                            .padding(.vertical, 5)
                        }
                        .listRowBackground(Color.white)
                    }
                    .listStyle(.insetGrouped)
                    .refreshable { await store.loadHome() }
                }
            }
            .background(EmployeePalette.canvas)
            .navigationTitle("Comunicazioni Interne")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if canUse {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { composingNew = true } label: { Image(systemName: "square.and.pencil") }
                            .accessibilityLabel("Nuova comunicazione")
                    }
                }
            }
            .navigationDestination(item: $selectedThread) { thread in
                EmployeeInternalThreadView(thread: thread)
            }
            .sheet(isPresented: $composingNew) {
                EmployeeInternalComposer(threadID: nil, isNewThread: true, title: "", messageText: "")
            }
        }
        .task { await store.loadHome() }
    }
}

private struct EmployeeInternalThreadView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @Environment(\.openURL) private var openURL
    let thread: EmployeeInternalThread
    @State private var draft: EmployeeInternalDraft?
    @State private var composing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle(title: thread.subject, subtitle: "Aperta da \(thread.creator)")
                ForEach(store.internalMessages) { message in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(message.sender).font(.caption.bold()).foregroundStyle(EmployeePalette.ink)
                            Spacer()
                            Text(message.publishedAt.replacingOccurrences(of: "T", with: " ").prefix(16))
                                .font(.caption2).foregroundStyle(EmployeePalette.muted)
                        }
                        Text(message.body).font(.body).foregroundStyle(EmployeePalette.ink)
                        ForEach(message.attachments) { file in
                            Button {
                                Task {
                                    do { try await openURL(store.internalAttachmentURL(path: file.path)) }
                                    catch { store.errorMessage = error.localizedDescription }
                                }
                            } label: {
                                Label(file.name, systemImage: "paperclip").font(.caption).foregroundStyle(EmployeePalette.accent)
                            }
                        }
                    }
                    .padding(15).frame(maxWidth: .infinity, alignment: .leading)
                    .background(message.senderID == store.profile?.id ? EmployeePalette.accentSoft : .white,
                                in: RoundedRectangle(cornerRadius: 15))
                }
                if let error = store.errorMessage { Text(error).font(.footnote).foregroundStyle(.red) }
                Button { composing = true } label: {
                    Label(thread.hasDraft ? "Riprendi bozza" : "Rispondi", systemImage: "arrowshape.turn.up.left.fill")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent).tint(EmployeePalette.accent)
            }
            .padding(18)
        }
        .background(EmployeePalette.canvas)
        .navigationTitle("Conversazione")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.loadInternalMessages(threadID: thread.id)
            if thread.hasDraft { draft = await store.loadInternalDraft(threadID: thread.id) }
        }
        .sheet(isPresented: $composing) {
            EmployeeInternalComposer(threadID: thread.id,
                isNewThread: draft?.isNewThread ?? false,
                title: draft?.subject ?? "", messageText: draft?.body ?? "", messageID: draft?.id,
                attachments: draft?.attachments ?? [])
        }
    }
}

private struct EmployeeInternalComposer: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @Environment(\.dismiss) private var dismiss
    let threadID: String?
    let isNewThread: Bool
    @State var title: String
    @State var messageText: String
    @State var messageID: String?
    @State private var status: String?
    @State private var attachments: [EmployeeInternalAttachment]
    @State private var originalAttachments: [EmployeeInternalAttachment]
    @State private var uploads: [EmployeeInternalUpload] = []
    @State private var showingFileImporter = false
    @State private var isLoadingFiles = false

    private static let supportedTypes = [
        "jpg", "jpeg", "png", "webp", "gif", "pdf", "txt", "doc", "docx", "xls", "xlsx"
    ].compactMap { UTType(filenameExtension: $0) }

    init(threadID: String?, isNewThread: Bool, title: String, messageText: String,
         messageID: String? = nil, attachments: [EmployeeInternalAttachment] = []) {
        self.threadID = threadID
        self.isNewThread = isNewThread
        _title = State(initialValue: title)
        _messageText = State(initialValue: messageText)
        _messageID = State(initialValue: messageID)
        _attachments = State(initialValue: attachments)
        _originalAttachments = State(initialValue: attachments)
    }

    var body: some View {
        NavigationStack {
            Form {
                if isNewThread {
                    TextField("Oggetto", text: $title).lineLimit(1)
                } else if let subject = title.nonEmpty {
                    Section("Oggetto") { Text(subject) }
                }
                Section("Messaggio") {
                    TextField("Scrivi il messaggio…", text: $messageText, axis: .vertical).lineLimit(6...14)
                }
                Section("Allegati") {
                    Button {
                        showingFileImporter = true
                    } label: {
                        Label("Aggiungi foto o documenti", systemImage: "paperclip")
                    }
                    .disabled(store.isSaving || isLoadingFiles || attachments.count + uploads.count >= 5)
                    ForEach(attachments) { attachment in
                        HStack {
                            Label(attachment.name, systemImage: "doc")
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Button("Rimuovi", role: .destructive) {
                                attachments.removeAll { $0.id == attachment.id }
                            }
                            .font(.caption)
                            .disabled(store.isSaving)
                        }
                    }
                    ForEach(Array(uploads.enumerated()), id: \.offset) { index, upload in
                        HStack {
                            Label(upload.name, systemImage: "doc")
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Button("Rimuovi", role: .destructive) {
                                uploads.remove(at: index)
                            }
                            .font(.caption)
                            .disabled(store.isSaving)
                        }
                    }
                    Text("Massimo 5 allegati, 10 MB ciascuno.")
                        .font(.caption)
                        .foregroundStyle(EmployeePalette.muted)
                    if isLoadingFiles { ProgressView("Lettura allegati…") }
                }
                if let status { Text(status).font(.footnote).foregroundStyle(EmployeePalette.muted) }
                if let error = store.errorMessage { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            .navigationTitle(isNewThread ? "Nuova comunicazione" : "Risposta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
                ToolbarItemGroup(placement: .confirmationAction) {
                    Button("Bozza") { Task { await submit(saveAsDraft: true) } }
                        .disabled(store.isSaving || isLoadingFiles || messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Invia") { Task { await submit(saveAsDraft: false) } }
                        .fontWeight(.bold)
                        .disabled(store.isSaving || isLoadingFiles || messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (isNewThread && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: Self.supportedTypes,
                allowsMultipleSelection: true,
                onCompletion: handleFileImport
            )
        }
    }

    private func submit(saveAsDraft: Bool) async {
        let id = messageID ?? UUID().uuidString.lowercased()
        status = saveAsDraft ? "Salvataggio bozza…" : "Invio in corso…"
        if let result = await store.sendInternalMessage(threadID: threadID, messageID: id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            body: messageText.trimmingCharacters(in: .whitespacesAndNewlines),
            existingAttachments: attachments,
            originalAttachments: originalAttachments,
            uploads: uploads,
            saveAsDraft: saveAsDraft) {
            messageID = id
            attachments = result.attachments
            if !saveAsDraft { dismiss() }
            else {
                status = "Bozza salvata."
                uploads = []
                originalAttachments = attachments
                if threadID == nil { dismiss() }
            }
            if !saveAsDraft && threadID == nil { await store.loadInternalMessages(threadID: result.threadID) }
        } else {
            status = nil
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            store.errorMessage = error.localizedDescription
        case .success(let urls):
            let uniqueURLs = urls.uniquedByStandardizedPath
            guard attachments.count + uploads.count + uniqueURLs.count <= 5 else {
                store.errorMessage = "Puoi allegare al massimo 5 file."
                return
            }
            isLoadingFiles = true
            Task {
                defer { isLoadingFiles = false }
                do {
                    var imported: [EmployeeInternalUpload] = []
                    for url in uniqueURLs {
                        imported.append(try await Self.readUpload(from: url))
                    }
                    guard attachments.count + uploads.count + imported.count <= 5 else {
                        throw EmployeeServiceError.requestFailed("Puoi allegare al massimo 5 file.")
                    }
                    uploads.append(contentsOf: imported)
                    store.errorMessage = nil
                } catch {
                    store.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private static func readUpload(from url: URL) async throws -> EmployeeInternalUpload {
        guard let type = UTType(filenameExtension: url.pathExtension),
              let mimeType = mimeType(for: type) else {
            throw EmployeeServiceError.requestFailed("Formato non supportato. Scegli una foto, un PDF, un documento Word/Excel o un file di testo.")
        }
        return try await Task.detached(priority: .userInitiated) {
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            if let fileSize, fileSize > 10 * 1024 * 1024 {
                throw EmployeeServiceError.requestFailed("Ogni allegato deve essere tra 1 byte e 10 MB.")
            }
            let data = try Data(contentsOf: url)
            guard !data.isEmpty, data.count <= 10 * 1024 * 1024 else {
                throw EmployeeServiceError.requestFailed("Ogni allegato deve essere tra 1 byte e 10 MB.")
            }
            let name = url.lastPathComponent
            guard name.count <= 200 else {
                throw EmployeeServiceError.requestFailed("Nome allegato troppo lungo.")
            }
            return EmployeeInternalUpload(name: name, mimeType: mimeType, data: data)
        }.value
    }

    private static func mimeType(for type: UTType) -> String? {
        let supported: [UTType: String] = [
            .jpeg: "image/jpeg", .png: "image/png", .webP: "image/webp", .gif: "image/gif",
            .pdf: "application/pdf", .plainText: "text/plain"
        ]
        if let mimeType = supported[type] { return mimeType }
        return switch type.identifier {
        case "com.microsoft.word.doc": "application/msword"
        case "org.openxmlformats.wordprocessingml.document":
            "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        case "com.microsoft.excel.xls": "application/vnd.ms-excel"
        case "org.openxmlformats.spreadsheetml.sheet":
            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        default: nil
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

private extension Array where Element == URL {
    var uniquedByStandardizedPath: [URL] {
        var seen = Set<String>()
        return filter { seen.insert($0.standardizedFileURL.path).inserted }
    }
}
