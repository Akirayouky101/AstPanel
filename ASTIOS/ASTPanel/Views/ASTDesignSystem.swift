import SwiftUI

enum ASTTheme {
    static let navy = Color(red: 0.055, green: 0.12, blue: 0.24)
    static let blue = Color(red: 0.40, green: 0.49, blue: 0.92)
    static let purple = Color(red: 0.47, green: 0.28, blue: 0.72)
    static let blueLight = Color(red: 0.89, green: 0.94, blue: 1.00)
    static let canvas = Color(red: 0.95, green: 0.965, blue: 0.985)
    static let ink = Color(red: 0.10, green: 0.15, blue: 0.24)
    static let muted = Color(red: 0.40, green: 0.46, blue: 0.55)
    static let border = Color(red: 0.89, green: 0.91, blue: 0.94)
    static let teal = Color(red: 0.06, green: 0.58, blue: 0.55)
    static let orange = Color(red: 0.91, green: 0.48, blue: 0.17)

    static let cardRadius: CGFloat = 20
}

struct ASTCard: ViewModifier {
    var padding: CGFloat = 20

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(.white, in: RoundedRectangle(cornerRadius: ASTTheme.cardRadius))
            .overlay {
                RoundedRectangle(cornerRadius: ASTTheme.cardRadius)
                    .stroke(ASTTheme.border.opacity(0.8), lineWidth: 1)
            }
            .shadow(color: ASTTheme.navy.opacity(0.035), radius: 12, x: 0, y: 4)
    }
}

extension View {
    func astCard(padding: CGFloat = 20) -> some View {
        modifier(ASTCard(padding: padding))
    }
}

struct ASTBrandMark: View {
    var size: CGFloat = 42

    var body: some View {
        Image(systemName: "shield.lefthalf.filled")
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(
                    colors: [ASTTheme.blue, ASTTheme.purple],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: size * 0.29)
            )
            .shadow(color: ASTTheme.blue.opacity(0.20), radius: 9, x: 0, y: 4)
            .accessibilityHidden(true)
    }
}

struct ASTSectionHeading: View {
    let title: String
    var subtitle: String? = nil
    var trailing: AnyView? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(ASTTheme.ink)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(ASTTheme.muted)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

struct ASTPill: View {
    let title: String
    let symbol: String
    var tint: Color = ASTTheme.blue

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(tint.opacity(0.10), in: Capsule())
    }
}

struct ASTModalHeader: View {
    let title: String
    let subtitle: String
    let symbol: String
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.17), in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Chiudi")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(
            LinearGradient(
                colors: [Color(red: 0.40, green: 0.49, blue: 0.92), Color(red: 0.46, green: 0.29, blue: 0.64)],
                startPoint: .leading,
                endPoint: .trailing
            )
        )
    }
}

struct ASTTintedSectionCard<Content: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    let background: Color
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [background, background.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 13)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13)
                .stroke(tint.opacity(0.22), lineWidth: 1.5)
        }
    }
}
