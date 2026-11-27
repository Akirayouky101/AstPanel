import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var authStore: AuthStore
    @State private var email = ""
    @State private var password = ""

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [ASTTheme.navy, Color(red: 0.08, green: 0.24, blue: 0.43), ASTTheme.teal.opacity(0.9)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
                .ignoresSafeArea()

            Circle()
                .fill(.white.opacity(0.045))
                .frame(width: 410)
                .offset(x: 390, y: -360)
                .accessibilityHidden(true)

            Circle()
                .stroke(.white.opacity(0.08), lineWidth: 1)
                .frame(width: 560)
                .offset(x: -430, y: 360)
                .accessibilityHidden(true)

            VStack(spacing: 30) {
                VStack(spacing: 16) {
                    ASTBrandMark(size: 76)

                    VStack(spacing: 7) {
                        Text("AST Panel")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .tracking(-0.8)
                            .foregroundStyle(ASTTheme.ink)
                        Text("GESTIONE AZIENDALE")
                            .font(.caption.weight(.bold))
                            .tracking(2.1)
                            .foregroundStyle(ASTTheme.muted)
                    }
                }

                VStack(alignment: .leading, spacing: 17) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Email")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ASTTheme.ink)
                        TextField("nome@azienda.it", text: $email)
                            .textContentType(.emailAddress)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 15)
                            .padding(.vertical, 14)
                            .background(ASTTheme.canvas, in: RoundedRectangle(cornerRadius: 13))
                            .overlay {
                                RoundedRectangle(cornerRadius: 13)
                                    .stroke(ASTTheme.border, lineWidth: 1)
                            }
                            .accessibilityLabel("Email")
                            .onSubmit { submit() }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Password")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ASTTheme.ink)
                        SecureField("Inserisci la password", text: $password)
                            .textContentType(.password)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 14)
                            .background(ASTTheme.canvas, in: RoundedRectangle(cornerRadius: 13))
                            .overlay {
                                RoundedRectangle(cornerRadius: 13)
                                    .stroke(ASTTheme.border, lineWidth: 1)
                            }
                            .accessibilityLabel("Password")
                            .onSubmit { submit() }
                    }

                    if let error = authStore.errorMessage {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .foregroundStyle(.red)
                            .padding(12)
                            .background(.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button(action: submit) {
                        HStack {
                            Spacer()
                            if authStore.isLoading {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Text("Accedi al pannello")
                                    .fontWeight(.semibold)
                                Image(systemName: "arrow.right")
                                    .font(.subheadline.weight(.semibold))
                            }
                            Spacer()
                        }
                        .padding(.vertical, 15)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(
                        LinearGradient(
                            colors: [ASTTheme.blue, ASTTheme.teal],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        in: RoundedRectangle(cornerRadius: 14)
                    )
                    .disabled(authStore.isLoading || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                    .opacity(authStore.isLoading || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty ? 0.58 : 1)
                }
                .frame(maxWidth: 440)

                Label("Accesso riservato agli amministratori", systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(ASTTheme.muted)
            }
            .padding(38)
            .background(.white, in: RoundedRectangle(cornerRadius: 30))
            .overlay {
                RoundedRectangle(cornerRadius: 30)
                    .stroke(.white.opacity(0.8), lineWidth: 1)
            }
            .shadow(color: ASTTheme.navy.opacity(0.24), radius: 45, x: 0, y: 24)
            .frame(maxWidth: 540)
            .padding()
        }
        .preferredColorScheme(.light)
    }

    private func submit() {
        Task {
            await authStore.signIn(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password
            )
        }
    }
}
