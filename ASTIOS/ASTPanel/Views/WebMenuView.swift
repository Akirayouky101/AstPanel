import SwiftUI

struct WebMenuView: View {
    let onClose: () -> Void
    let onSelect: (AdminArea, AdminModule?) -> Void
    let onLogout: () -> Void

    private let columns = [
        GridItem(.adaptive(minimum: 235, maximum: 360), spacing: 14)
    ]

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(AdminArea.allCases.filter { $0 != .overview }) { area in
                        WebMenuCategoryCard(
                            area: area,
                            onSelect: { module in select(area: area, module: module) },
                            onLogout: {
                                onLogout()
                            }
                        )
                    }
                }
                .padding(20)
            }
            .background(Color(red: 0.97, green: 0.97, blue: 0.98))
        }
        .background(.white)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("🛡️")
                .font(.system(size: 24))
            VStack(alignment: .leading, spacing: 2) {
                Text("AST Panel")
                    .font(.headline.weight(.bold))
                Text("Seleziona una sezione")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 11))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Chiudi menu")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.400, green: 0.494, blue: 0.918),
                    Color(red: 0.463, green: 0.294, blue: 0.635)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }

    private func select(area: AdminArea, module: AdminModule?) {
        onSelect(area, module)
    }
}

private struct WebMenuCategoryCard: View {
    let area: AdminArea
    let onSelect: (AdminModule) -> Void
    let onLogout: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Image(systemName: area.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(area.tint)
                    .frame(width: 36, height: 36)
                    .background(area.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                Text(area.rawValue)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(area.tint.opacity(0.95))
                Spacer(minLength: 0)
            }

            VStack(spacing: 2) {
                ForEach(area.modules) { module in
                    Button {
                        if module.name == "Logout" {
                            onLogout()
                        } else {
                            onSelect(module)
                        }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: module.symbol)
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 15)
                            Text(module.name)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .opacity(0.45)
                        }
                        .foregroundStyle(module.name == "Logout" ? Color(red: 0.80, green: 0.19, blue: 0.22) : ASTTheme.ink.opacity(0.72))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(area.tint.opacity(0.045), in: RoundedRectangle(cornerRadius: 17))
        .overlay {
            RoundedRectangle(cornerRadius: 17)
                .stroke(area.tint.opacity(0.16), lineWidth: 1.5)
        }
    }
}
