import SwiftUI

struct EmployeeIntroTiming {
    static let duration = 3.5
    let progress: Double
    var opacity: Double { clamp((1 - progress) / 0.15) }
    var contentOpacity: Double { clamp((progress - 0.85) / 0.15) }
    var labelOpacity: Double { clamp((progress - 0.18) / 0.2) }
    var labelOffset: Double { (1 - clamp(progress / 0.5)) * 8 }
    var logoReveal: Double { Self.ease(clamp((progress - 0.08) / 0.48)) }
    var logoScale: Double { 0.88 + 0.12 * logoReveal }
    var logoOffset: Double { (1 - logoReveal) * 14 }
    var lineReveal: Double { Self.ease(clamp(progress / 0.75)) }
    var backdropReveal: Double { Self.ease(clamp(progress / 0.65)) }
    var backdropScale: Double { 1.02 - 0.02 * backdropReveal }
    var titleOpacity: Double { clamp((progress - 0.05) / 0.22) }
    var titleScale: Double { 0.94 + 0.06 * titleOpacity }

    private func clamp(_ value: Double) -> Double { min(1, max(0, value)) }

    static func ease(_ value: Double) -> Double {
        var low = 0.0
        var high = 1.0
        for _ in 0..<24 {
            let t = (low + high) / 2
            let x = 3 * (1 - t) * (1 - t) * t * 0.4 + 3 * (1 - t) * t * t * 0.2 + t * t * t
            if x < value { low = t } else { high = t }
        }
        let t = (low + high) / 2
        return 3 * (1 - t) * t * t + t * t * t
    }
}

struct EmployeeIntroView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onFinish: () -> Void
    var onContentReveal: (Double) -> Void = { _ in }
    @State private var startedAt = Date()

    var body: some View {
        TimelineView(.animation) { context in
            let progress = min(1, max(0, context.date.timeIntervalSince(startedAt) / EmployeeIntroTiming.duration))
            let timing = EmployeeIntroTiming(progress: reduceMotion ? 1 : progress)
            ZStack {
                luminarieBackdrop(timing: timing)
                    .accessibilityHidden(true)
                VStack(spacing: 24) {
                    VStack(spacing: 12) {
                        Text("INSTALLAZIONE LUMINARIE")
                            .font(.system(size: 19, weight: .bold, design: .rounded))
                            .tracking(1.5)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .foregroundStyle(Color(red: 0.98, green: 0.83, blue: 0.57))
                            .opacity(reduceMotion ? 1 : timing.titleOpacity)
                            .scaleEffect(reduceMotion ? 1 : timing.titleScale)
                        Text("ZG DIPENDENTI")
                            .font(.caption.weight(.semibold))
                            .tracking(3)
                            .foregroundStyle(.white.opacity(0.82))
                            .opacity(reduceMotion ? 1 : timing.labelOpacity)
                            .offset(y: reduceMotion ? 0 : timing.labelOffset)
                    }
                    Image("zg_official_logo_transparent")
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 360)
                        .frame(height: 160)
                        .accessibilityLabel("ZG Impianti")
                        .opacity(reduceMotion ? 1 : timing.logoReveal)
                        .scaleEffect(reduceMotion ? 1 : timing.logoScale)
                        .offset(y: reduceMotion ? 0 : timing.logoOffset)
                    ZStack {
                        Capsule()
                            .fill(LinearGradient(
                                colors: [.clear, Color(red: 0.98, green: 0.83, blue: 0.57), .clear],
                                startPoint: .leading, endPoint: .trailing
                            ))
                            .frame(width: 120 * timing.lineReveal, height: 2)
                        Circle().fill(Color(red: 0.98, green: 0.83, blue: 0.57))
                            .frame(width: 6, height: 6).opacity(timing.lineReveal)
                    }
                    .frame(width: 120, height: 12)
                }
                .padding(.horizontal, 32)
                VStack {
                    Spacer()
                    Text("Tocca per continuare")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.12), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 1))
                        .padding(24)
                }
            }
            .opacity(reduceMotion ? 1 : timing.opacity)
            .onChange(of: progress) { _, _ in
                onContentReveal(reduceMotion ? 0 : timing.contentOpacity)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onFinish)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onFinish() }
        .task {
            startedAt = Date()
            do {
                try await Task.sleep(for: .seconds(reduceMotion ? 0.3 : EmployeeIntroTiming.duration))
                guard !Task.isCancelled else { return }
                onFinish()
            } catch {
                if !(error is CancellationError) {
                    assertionFailure("Intro timer failed: \(error)")
                }
            }
        }
    }

    private func luminarieBackdrop(timing: EmployeeIntroTiming) -> some View {
        GeometryReader { geometry in
            LuminarieInstallationScene()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .scaleEffect(reduceMotion ? 1 : timing.backdropScale)
                .opacity(reduceMotion ? 1 : timing.backdropReveal)
        }
        .ignoresSafeArea()
    }
}

private struct LuminarieInstallationScene: View {
    private let bulbs = 0..<9

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.08, green: 0.15, blue: 0.24),
                        Color(red: 0.20, green: 0.30, blue: 0.39),
                        Color(red: 0.47, green: 0.47, blue: 0.48)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                RadialGradient(
                    colors: [Color(red: 0.97, green: 0.70, blue: 0.38).opacity(0.24), .clear],
                    center: UnitPoint(x: 0.52, y: 0.28),
                    startRadius: 4,
                    endRadius: size.width * 0.7
                )

                Canvas { context, canvasSize in
                    drawBuilding(in: &context, size: canvasSize)
                    drawLightCable(in: &context, size: canvasSize)
                    drawInstallation(in: &context, size: canvasSize)
                }

                ForEach(bulbs, id: \.self) { index in
                    let x = 0.07 + CGFloat(index) * 0.107
                    let offset = (x - 0.5) / 0.5
                    let curve = 0.73 - 0.14 * (1 - offset * offset)
                    Circle()
                        .fill(Color(red: 1, green: 0.83, blue: 0.49))
                        .frame(width: max(5, size.width * 0.012), height: max(5, size.width * 0.012))
                        .shadow(color: Color(red: 1, green: 0.75, blue: 0.35).opacity(0.9), radius: 11)
                        .position(x: size.width * x, y: size.height * curve)
                }

                LinearGradient(
                    colors: [.clear, .clear, Color(red: 0.05, green: 0.10, blue: 0.16).opacity(0.32)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .clipped()
        }
        .ignoresSafeArea()
    }

    private func drawBuilding(in context: inout GraphicsContext, size: CGSize) {
        let width = size.width
        let height = size.height
        let wallColor = Color(red: 0.15, green: 0.22, blue: 0.28)
        let roofColor = Color(red: 0.11, green: 0.17, blue: 0.23)

        let wall = Path(roundedRect: CGRect(
            x: width * 0.04, y: height * 0.72,
            width: width * 0.92, height: height * 0.34
        ), cornerRadius: width * 0.012)
        context.fill(wall, with: .color(wallColor))

        var roof = Path()
        roof.move(to: CGPoint(x: width * 0.015, y: height * 0.73))
        roof.addLine(to: CGPoint(x: width * 0.5, y: height * 0.61))
        roof.addLine(to: CGPoint(x: width * 0.985, y: height * 0.73))
        roof.closeSubpath()
        context.fill(roof, with: .color(roofColor))

        for index in 0..<5 {
            let window = Path(roundedRect: CGRect(
                x: width * (0.12 + Double(index) * 0.15),
                y: height * 0.79,
                width: width * 0.075,
                height: height * 0.105
            ), cornerRadius: width * 0.008)
            context.fill(window, with: .color(Color(red: 0.91, green: 0.68, blue: 0.37).opacity(0.56)))
        }
    }

    private func drawInstallation(in context: inout GraphicsContext, size: CGSize) {
        let width = size.width
        let height = size.height
        let railColor = Color(red: 0.77, green: 0.56, blue: 0.34)
        let personColor = Color(red: 0.94, green: 0.48, blue: 0.24)
        let strokeWidth = max(2, width * 0.009)

        var ladder = Path()
        ladder.move(to: CGPoint(x: width * 0.73, y: height * 0.98))
        ladder.addLine(to: CGPoint(x: width * 0.69, y: height * 0.59))
        ladder.move(to: CGPoint(x: width * 0.84, y: height * 0.98))
        ladder.addLine(to: CGPoint(x: width * 0.75, y: height * 0.59))
        for step in 0..<7 {
            let fraction = Double(step) / 7
            let y = height * (0.94 - fraction * 0.31)
            let leftX = width * (0.734 - fraction * 0.032)
            let rightX = width * (0.838 - fraction * 0.075)
            ladder.move(to: CGPoint(x: leftX, y: y))
            ladder.addLine(to: CGPoint(x: rightX, y: y))
        }
        context.stroke(
            ladder,
            with: .color(railColor),
            style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
        )

        let headCenter = CGPoint(x: width * 0.71, y: height * 0.59)
        let head = Path(ellipseIn: CGRect(
            x: headCenter.x - width * 0.017,
            y: headCenter.y - height * 0.027,
            width: width * 0.034,
            height: height * 0.045
        ))
        context.fill(head, with: .color(Color(red: 0.92, green: 0.73, blue: 0.56)))
        let helmet = Path(roundedRect: CGRect(
            x: headCenter.x - width * 0.024,
            y: headCenter.y - height * 0.034,
            width: width * 0.05,
            height: height * 0.017
        ), cornerRadius: height * 0.01)
        context.fill(helmet, with: .color(Color(red: 0.98, green: 0.72, blue: 0.25)))

        var worker = Path()
        worker.move(to: CGPoint(x: width * 0.71, y: height * 0.63))
        worker.addLine(to: CGPoint(x: width * 0.72, y: height * 0.73))
        worker.move(to: CGPoint(x: width * 0.715, y: height * 0.65))
        worker.addLine(to: CGPoint(x: width * 0.675, y: height * 0.61))
        worker.addLine(to: CGPoint(x: width * 0.65, y: height * 0.59))
        worker.move(to: CGPoint(x: width * 0.72, y: height * 0.65))
        worker.addLine(to: CGPoint(x: width * 0.755, y: height * 0.59))
        worker.move(to: CGPoint(x: width * 0.72, y: height * 0.73))
        worker.addLine(to: CGPoint(x: width * 0.70, y: height * 0.79))
        worker.move(to: CGPoint(x: width * 0.72, y: height * 0.73))
        worker.addLine(to: CGPoint(x: width * 0.77, y: height * 0.78))
        context.stroke(
            worker,
            with: .color(personColor),
            style: StrokeStyle(lineWidth: strokeWidth * 1.7, lineCap: .round, lineJoin: .round)
        )
    }

    private func drawLightCable(in context: inout GraphicsContext, size: CGSize) {
        var cable = Path()
        cable.move(to: CGPoint(x: -size.width * 0.04, y: size.height * 0.73))
        cable.addQuadCurve(
            to: CGPoint(x: size.width * 1.04, y: size.height * 0.73),
            control: CGPoint(x: size.width * 0.5, y: size.height * 0.45)
        )
        context.stroke(
            cable,
            with: .color(Color(red: 0.10, green: 0.14, blue: 0.18)),
            style: StrokeStyle(lineWidth: max(1, size.width * 0.003), lineCap: .round)
        )
    }
}
