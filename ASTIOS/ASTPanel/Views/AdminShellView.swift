import SwiftUI

struct AdminShellView: View {
    @EnvironmentObject private var authStore: AuthStore
    @State private var selectedArea: AdminArea? = .overview
    @State private var modulePath: [AdminModule] = []
    @State private var isMenuPresented = false
    @State private var isNewTaskPresented = false

    let profile: AdminProfile

    var body: some View {
        ZStack {
            NavigationStack(path: $modulePath) {
                Group {
                    if let area = selectedArea {
                        if area == .overview {
                            DashboardView(profile: profile, service: authStore.service)
                        } else {
                            ModuleCatalogView(area: area, service: authStore.service, profile: profile)
                        }
                    } else {
                        DashboardView(profile: profile, service: authStore.service)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            isMenuPresented = true
                        } label: {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(ASTTheme.ink)
                        }
                        .accessibilityLabel("Apri menu")
                    }
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 1) {
                            Text(modulePath.isEmpty && selectedArea == .overview ? "Buongiorno 👋" : selectedArea?.rawValue ?? "AST Panel")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(ASTTheme.ink)
                            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized)
                                .font(.caption2)
                                .foregroundStyle(ASTTheme.muted)
                        }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if modulePath.isEmpty && selectedArea == .overview {
                            Button {
                                openModule(AdminArea.operations, name: "Lavorazioni")
                            } label: {
                                Label("Tutte le lavorazioni", systemImage: "list.bullet")
                                    .labelStyle(.titleAndIcon)
                            }
                            .font(.caption.weight(.semibold))

                            Button {
                                isNewTaskPresented = true
                            } label: {
                                Label("Nuova lavorazione", systemImage: "plus")
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.borderedProminent)
                        }
                        Menu {
                            Text(profile.displayName)
                            Text(profile.ruolo.capitalized)
                            Divider()
                            Button("Pannello Utente", systemImage: "person.crop.circle") {
                                openModule(.system, name: "Pannello Utente")
                            }
                            Button("Logout", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                                Task { await authStore.signOut() }
                            }
                            .disabled(authStore.isLoading)
                        } label: {
                            Text(profile.firstName.prefix(1).uppercased())
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(
                                    LinearGradient(colors: [ASTTheme.blue, ASTTheme.purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: Circle()
                                )
                        }
                        .accessibilityLabel("Menu account")
                    }
                }
                .navigationDestination(for: AdminModule.self) { module in
                    AdminModuleDestinationView(module: module, service: authStore.service, profile: profile)
                }
                .navigationDestination(isPresented: $isNewTaskPresented) {
                    TaskManagementView(service: authStore.service, openComposerInitially: true)
                }
            }

            if isMenuPresented {
                GeometryReader { geometry in
                    ZStack {
                        Color.black.opacity(0.60)
                            .background(.ultraThinMaterial.opacity(0.55))
                            .ignoresSafeArea()
                            .onTapGesture { isMenuPresented = false }

                        WebMenuView(
                            onClose: { isMenuPresented = false },
                            onSelect: { area, module in
                                selectedArea = area == .account ? .system : area
                                modulePath = module.map { [$0] } ?? []
                                isMenuPresented = false
                            },
                            onLogout: {
                                isMenuPresented = false
                                Task { await authStore.signOut() }
                            }
                        )
                        .frame(
                            width: min(geometry.size.width - 32, 1_024),
                            height: min(geometry.size.height - 72, 900)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                        .shadow(color: .black.opacity(0.24), radius: 32, y: 18)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .transition(.opacity)
                .zIndex(2)
            }
        }
        .tint(ASTTheme.blue)
        .background(ASTTheme.canvas)
        .alert("Sessione", isPresented: Binding(
            get: { authStore.errorMessage != nil },
            set: { if !$0 { authStore.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {
                authStore.errorMessage = nil
            }
        } message: {
            Text(authStore.errorMessage ?? "")
        }
    }

    private func openModule(_ area: AdminArea, name: String) {
        guard let module = area.modules.first(where: { $0.name == name }) else { return }
        selectedArea = area
        modulePath = [module]
    }
}
