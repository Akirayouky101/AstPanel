import SwiftUI
import VisionKit

struct EmployeeDeliveryView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @State private var code = ""
    @State private var scannerPresented = false
    @State private var verified: [String: Int] = [:]
    @State private var deliveredSerials: [String: String] = [:]
    @State private var confirmationPresented = false
    @State private var successMessage: String?

    private var isComplete: Bool {
        !store.kitComponents.isEmpty && store.kitComponents.allSatisfy { component in
            (verified[component.id] ?? 0) >= component.quantity &&
            (!component.serialRequired || !(deliveredSerials[component.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    var body: some View {
        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    SectionTitle(title: "Consegna kit", subtitle: "Scansiona il codice e verifica i componenti.")
                    HStack(spacing: 10) {
                        TextField("Codice kit o QR consegna", text: $code)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
                        Button { Task { await findKit() } } label: {
                            Image(systemName: "magnifyingglass").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.borderedProminent).tint(EmployeePalette.accent)
                        .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isLoading)
                    }
                    Button { scannerPresented = true } label: {
                        Label("Scansiona QR o codice", systemImage: "qrcode.viewfinder")
                            .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .buttonStyle(.bordered)
                    .tint(EmployeePalette.accent)
                    .disabled(!DataScannerViewController.isSupported || !DataScannerViewController.isAvailable)

                    if let error = store.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundStyle(.red)
                    }
                    if let successMessage {
                        Label(successMessage, systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(EmployeePalette.success)
                    }
                    if let kit = store.kit {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(kit.name).font(.title3.bold()).foregroundStyle(EmployeePalette.ink)
                            Text("Codice \(kit.code ?? "—") · Destinatario \(kit.recipientName ?? "non specificato")")
                                .font(.caption).foregroundStyle(EmployeePalette.muted)
                            Text("Verifica tutti i componenti prima di confermare la consegna.")
                                .font(.caption).foregroundStyle(EmployeePalette.muted)
                        }
                        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white, in: RoundedRectangle(cornerRadius: 15))

                        ForEach(store.kitComponents) { component in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(component.name).font(.subheadline.weight(.semibold)).foregroundStyle(EmployeePalette.ink)
                                        Text(component.code.isEmpty ? "Componente" : component.code)
                                            .font(.caption).foregroundStyle(EmployeePalette.muted)
                                    }
                                    Spacer()
                                    Text("\(verified[component.id] ?? 0)/\(component.quantity)")
                                        .font(.subheadline.bold().monospacedDigit())
                                        .foregroundStyle((verified[component.id] ?? 0) >= component.quantity ? EmployeePalette.success : EmployeePalette.muted)
                                }
                                Stepper("Quantità verificata", value: Binding(
                                    get: { verified[component.id] ?? 0 },
                                    set: { verified[component.id] = min(max($0, 0), component.quantity) }
                                ), in: 0...component.quantity)
                                if component.serialRequired {
                                    TextField("Seriale consegnato", text: Binding(
                                        get: { deliveredSerials[component.id] ?? "" },
                                        set: { deliveredSerials[component.id] = $0 }
                                    ))
                                    .textInputAutocapitalization(.characters)
                                    .padding(11).background(EmployeePalette.canvas, in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                            .padding(15).background(.white, in: RoundedRectangle(cornerRadius: 15))
                        }
                        Button { confirmationPresented = true } label: {
                            HStack {
                                if store.isSaving { ProgressView().tint(.white) }
                                Text(store.isSaving ? "Registrazione…" : "Conferma consegna")
                            }
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                        }
                        .buttonStyle(.borderedProminent).tint(EmployeePalette.accent)
                        .disabled(!isComplete || store.isSaving)
                    }
                }
                .padding(18)
            }
            .background(EmployeePalette.canvas)
            .navigationTitle("Consegne kit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .sheet(isPresented: $scannerPresented) {
                EmployeeCodeScanner { value in
                    scannerPresented = false
                    code = value
                    Task { await findKit() }
                }
                .ignoresSafeArea()
            }
            .confirmationDialog("Confermi la consegna di \(store.kit?.name ?? "questo kit")?", isPresented: $confirmationPresented) {
                Button("Conferma consegna") {
                    Task {
                        if await store.confirmKitDelivery() {
                            successMessage = "Consegna registrata."
                            code = ""
                            verified = [:]
                            deliveredSerials = [:]
                        }
                    }
                }
                Button("Annulla", role: .cancel) { }
            }
        }
    }

    private func findKit() async {
        successMessage = nil
        verified = [:]
        deliveredSerials = [:]
        _ = await store.findKit(code: code)
    }
}

private struct EmployeeCodeScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr, .code128, .ean13, .ean8, .upce])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: true,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ uiViewController: DataScannerViewController, context: Context) { }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onCode: (String) -> Void
        private var handled = false

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !handled else { return }
            for item in addedItems {
                if case .barcode(let barcode) = item, let value = barcode.payloadStringValue {
                    handled = true
                    dataScanner.stopScanning()
                    onCode(value)
                    return
                }
            }
        }
    }
}
