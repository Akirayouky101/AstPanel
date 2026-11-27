import SwiftUI

struct ApprovalEmailSettingView: View {
    let service: SupabaseService

    @State private var email = ""
    @State private var originalEmail = ""
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var successMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ASTSectionHeading(
                    title: "Impostazioni",
                    subtitle: "Configurazione amministrativa disponibile in sicurezza su iPad."
                )

                VStack(alignment: .leading, spacing: 16) {
                    Label("Approvazione ordini interni", systemImage: "envelope.badge")
                        .font(.headline)
                        .foregroundStyle(ASTTheme.ink)

                    Text("Indirizzo email destinatario delle richieste di approvazione.")
                        .font(.subheadline)
                        .foregroundStyle(ASTTheme.muted)

                    TextField("email@example.com", text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                        .disabled(isLoading || isSaving)

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                    if let successMessage {
                        Label(successMessage, systemImage: "checkmark.circle")
                            .font(.callout)
                            .foregroundStyle(.green)
                    }

                    HStack {
                        Button("Ricarica") { Task { await load() } }
                            .buttonStyle(.bordered)
                            .disabled(isLoading || isSaving)
                        Spacer()
                        Button(isSaving ? "Salvataggio…" : "Salva impostazione") {
                            Task { await save() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isLoading || isSaving || email == originalEmail)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white, in: RoundedRectangle(cornerRadius: 18))

                WarehouseNotice(
                    text: "Le altre chiavi globali e le credenziali d’integrazione non vengono lette né esposte nell’app. Per modificarle serve una schermata specifica che distingua parametri pubblici e segreti custoditi lato server."
                )
            }
            .padding(24)
            .frame(maxWidth: 850, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Impostazioni")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        successMessage = nil
        defer { isLoading = false }
        do {
            guard let value = try await service.loadAppSetting(key: "email_approvazione") else {
                errorMessage = "Impostazione non presente. Verifica l’installazione dello schema app_settings."
                return
            }
            email = value
            originalEmail = value
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() async {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedEmail.isEmpty || Self.isValidEmail(trimmedEmail) else {
            errorMessage = "Inserisci un indirizzo email valido o lascia vuoto per disattivare le notifiche."
            return
        }
        isSaving = true
        errorMessage = nil
        successMessage = nil
        defer { isSaving = false }
        do {
            try await service.saveAppSetting(key: "email_approvazione", value: trimmedEmail)
            email = trimmedEmail
            originalEmail = trimmedEmail
            successMessage = "Impostazione salvata."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static func isValidEmail(_ value: String) -> Bool {
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domainParts = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        return domainParts.count >= 2 && domainParts.allSatisfy { !$0.isEmpty }
    }
}
