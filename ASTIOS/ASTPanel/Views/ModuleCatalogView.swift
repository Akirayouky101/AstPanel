import SwiftUI

struct ModuleCatalogView: View {
    let area: AdminArea
    let service: SupabaseService
    let profile: AdminProfile

    private let columns = [
        GridItem(.adaptive(minimum: 240, maximum: 380), spacing: 16)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ASTSectionHeading(title: area.rawValue, subtitle: "Seleziona una funzione")

                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(area.modules) { module in
                        NavigationLink {
                            AdminModuleDestinationView(module: module, service: service, profile: profile)
                        } label: {
                            HStack(spacing: 15) {
                                Image(systemName: module.symbol)
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(area.tint)
                                    .frame(width: 48, height: 48)
                                    .background(area.tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 15))

                                VStack(alignment: .leading, spacing: 5) {
                                    Text(module.name)
                                        .font(.headline)
                                        .foregroundStyle(ASTTheme.ink)
                                        .multilineTextAlignment(.leading)
                                    Text("Apri modulo")
                                        .font(.caption)
                                        .foregroundStyle(ASTTheme.muted)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(ASTTheme.muted.opacity(0.7))
                            }
                            .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
                            .astCard(padding: 16)
                            .contentShape(RoundedRectangle(cornerRadius: ASTTheme.cardRadius))
                        }
                        .buttonStyle(.plain)
                    }

                }
            }
            .padding(28)
            .frame(maxWidth: 1200, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ASTTheme.canvas)
        .navigationTitle(area.rawValue)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AdminModuleDestinationView: View {
    let module: AdminModule
    let service: SupabaseService
    let profile: AdminProfile

    @ViewBuilder
    var body: some View {
        switch module.name {
        case "Lavorazioni":
            TaskManagementView(service: service)
        case "Calendario":
            TaskCalendarView(service: service)
        case "Clienti":
            ClientManagementView(service: service)
        case "Utenti":
            UserManagementView(service: service)
        case "Preventivi":
            ProcurementManagementView(kind: .quotes, service: service, profile: profile)
        case "Ordini interni":
            ProcurementManagementView(kind: .internalOrders, service: service, profile: profile)
        case "Ordini Fornitori":
            ProcurementManagementView(kind: .supplierOrders, service: service, profile: profile)
        case "Preventivi fornitori":
            ProcurementManagementView(kind: .supplierQuotes, service: service, profile: profile)
        case "Confronto preventivi":
            SupplierQuoteComparisonView(service: service)
        case "Squadre":
            TeamManagementView(service: service)
        case "Fornitori":
            SupplierManagementView(service: service)
        case "Richieste":
            RequestManagementView(service: service)
        case "Comunicazioni":
            CommunicationManagementView(service: service)
        case "Orari":
            TimeManagementView(service: service)
        case "Timbratura ufficio":
            OfficeTimeClockView(profile: profile, service: service)
        case "Prodotti":
            WarehouseProductsView(service: service)
        case "Kit":
            WarehouseKitsView(service: service)
        case "Movimenti Operatori":
            WarehouseOperatorMovementsView(service: service)
        case "Danni Lavorazione":
            WarehouseDamageView(service: service, profile: profile)
        case "Resi Fornitori":
            WarehouseSupplierReturnsView(service: service)
        case "Kiosk Magazzino":
            WarehouseKioskView(service: service)
        case "Vendita al Banco":
            WarehouseCounterSalesView(service: service)
        case "Impegni":
            WarehouseCommitmentsView(service: service)
        case "Manutenzione Tecnoalarm":
            MaintenanceVerificationView(service: service, profile: profile)
        case "Relazioni Tecniche":
            TechnicalReportsView(service: service, profile: profile)
        case "Riepilogo Cantieri":
            SiteSummaryView(service: service)
        case "Mezzi":
            VehicleManagementView(service: service, profile: profile)
        case "Vestiario":
            recordList(
                title: module.name,
                subtitle: "Assegnazioni e articoli consegnati ai dipendenti.",
                table: "vestiario_assegnazioni",
                relatedTable: "vestiario_items",
                relatedForeignKey: "assegnazione_id",
                warning: "Consultazione disponibile. La creazione modifica testata e righe in tabelle distinte e resta disabilitata senza una transazione server verificata."
            )
        case "Comune", "Azienda", "Privato":
            AdminVerificationManagementView(
                sector: module.name.lowercased(),
                service: service,
                profile: profile
            )
        case "Progetti":
            recordList(
                title: module.name,
                subtitle: "Progetti tecnici e stato di installazione.",
                table: "progetti",
                relatedTable: "progetti_componenti",
                relatedForeignKey: "progetto_id",
                warning: "Consultazione di progetti e componenti. Modifiche a progetto, dispositivi e checklist coinvolgono più tabelle e non sono eseguite dal client."
            )
        case "Aziende":
            recordList(
                title: module.name,
                subtitle: "Anagrafiche delle aziende collegate al gestionale.",
                table: "aziende",
                warning: "Consultazione disponibile. Creazione e modifica dell’anagrafica aziendale restano da collaudare con i permessi RLS effettivi."
            )
        case "Contabilità":
            recordList(
                title: module.name,
                subtitle: "Movimenti previsti e registrati per competenza.",
                table: "contabilita_movimenti",
                warning: "Archivio in sola lettura nell’app: movimenti e saldi finanziari richiedono collaudo dei permessi e dei riepiloghi prima di abilitare modifiche."
            )
        case "Storico audit":
            recordList(
                title: module.name,
                subtitle: "Eventi registrati dal sistema.",
                table: "audit_log",
                warning: "Lo storico è consultabile ma non modificabile dall’app."
            )
        case "Analytics":
            AdminAnalyticsView(service: service)
        case "Pannello Utente":
            AdminProfilePanelView(profile: profile)
        case "Impostazioni":
            ApprovalEmailSettingView(service: service)
        case "SuperUser":
            ModuleBoundaryView(
                title: module.name,
                explanation: "Gli strumenti SuperUser non sono esposti nell’app iPad. Ruoli elevati, gestione credenziali e operazioni globali devono restare su endpoint server autorizzati e non possono essere simulati con controlli nella sola interfaccia."
            )
        case "Verifica Rapida":
            ModuleBoundaryView(
                title: module.name,
                explanation: "Nel repository non è disponibile uno schema backend distinto né un flusso web identificabile per questa voce. Non invio scritture a tabelle di verifiche con un tipo non previsto."
            )
        case "Richieste Google Cal":
            ModuleBoundaryView(
                title: module.name,
                explanation: "La richiesta dipende dall’integrazione Google Calendar, che non espone nel repository una tabella o un endpoint amministrativo utilizzabile dal client. La schermata evita di mostrare una falsa conferma di sincronizzazione."
            )
        default:
            NativeModulePlaceholderView(module: module)
        }
    }

    private func recordList(
        title: String,
        subtitle: String,
        table: String,
        relatedTable: String? = nil,
        relatedForeignKey: String? = nil,
        filters: [String: String] = [:],
        warning: String
    ) -> some View {
        WarehouseRecordListScreen(
            title: title,
            subtitle: subtitle,
            table: table,
            service: service,
            relatedTable: relatedTable,
            relatedForeignKey: relatedForeignKey,
            blockedAction: warning,
            filters: filters
        )
    }
}

struct NativeModulePlaceholderView: View {
    let module: AdminModule

    var body: some View {
        ContentUnavailableView {
            Label(module.name, systemImage: module.symbol)
        } description: {
            Text("Questa funzione è inclusa nel percorso di sviluppo dell’app iPad. La schermata nativa verrà aggiunta in una fase successiva.")
        }
        .navigationTitle(module.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
