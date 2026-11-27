import SwiftUI
import UIKit

struct EmployeeTaskSignatureView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @Environment(\.dismiss) private var dismiss
    let task: EmployeeTask
    let onReport: (String?) -> Void
    @State private var strokes: [[CGPoint]] = []
    @State private var activeStroke: [CGPoint] = []
    @State private var isSigning = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 15) {
                Text(task.title).font(.headline).foregroundStyle(EmployeePalette.ink)
                Text("Chiedi al cliente di firmare nel riquadro.")
                    .font(.subheadline).foregroundStyle(EmployeePalette.muted)

                GeometryReader { geometry in
                    ZStack(alignment: .center) {
                        Canvas { context, size in
                            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
                            for stroke in strokes + [activeStroke] where stroke.count > 1 {
                                var path = Path()
                                path.move(to: CGPoint(x: stroke[0].x * size.width, y: stroke[0].y * size.height))
                                for point in stroke.dropFirst() {
                                    path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
                                }
                                context.stroke(path, with: .color(EmployeePalette.ink), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                            }
                        }
                        if strokes.isEmpty && activeStroke.isEmpty {
                            Text("Firma cliente").font(.caption).foregroundStyle(EmployeePalette.muted.opacity(0.7))
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(EmployeePalette.line, lineWidth: 1))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            activeStroke.append(CGPoint(x: value.location.x / max(geometry.size.width, 1),
                                                        y: value.location.y / max(geometry.size.height, 1)))
                        }
                        .onEnded { _ in
                            if activeStroke.count > 1 { strokes.append(activeStroke) }
                            activeStroke = []
                        })
                }
                .frame(height: 230)

                Button("Cancella firma") { strokes = []; activeStroke = [] }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(EmployeePalette.accent)

                if let error = store.errorMessage { Text(error).font(.footnote).foregroundStyle(.red) }

                Button {
                    Task { await saveSignature() }
                } label: {
                    HStack {
                        if isSigning { ProgressView().tint(.white) }
                        Text(isSigning ? "Salvataggio…" : "Conferma firma e genera PDF")
                    }
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.borderedProminent).tint(EmployeePalette.accent)
                .disabled(strokes.isEmpty || isSigning)
            }
            .padding(20)
            .navigationTitle("Firma cliente")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
            }
        }
    }

    private func saveSignature() async {
        guard let data = renderSignature() else { return }
        isSigning = true
        let result = await store.signTask(task, signaturePNG: data)
        isSigning = false
        guard result.0 else { return }
        onReport(result.1)
        dismiss()
    }

    private func renderSignature() -> Data? {
        let canvasSize = CGSize(width: 1200, height: 690)
        let renderer = UIGraphicsImageRenderer(size: canvasSize)
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: canvasSize))
            let graphics = context.cgContext
            graphics.setStrokeColor(UIColor(red: 0.10, green: 0.15, blue: 0.20, alpha: 1).cgColor)
            graphics.setLineWidth(4)
            graphics.setLineCap(.round)
            graphics.setLineJoin(.round)
            for stroke in strokes where stroke.count > 1 {
                graphics.beginPath()
                graphics.move(to: CGPoint(x: stroke[0].x * canvasSize.width, y: stroke[0].y * canvasSize.height))
                for point in stroke.dropFirst() {
                    graphics.addLine(to: CGPoint(x: point.x * canvasSize.width, y: point.y * canvasSize.height))
                }
                graphics.strokePath()
            }
        }
        return image.pngData()
    }
}
