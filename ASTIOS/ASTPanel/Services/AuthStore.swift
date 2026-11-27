import Combine
import Foundation

@MainActor
final class AuthStore: ObservableObject {
    @Published private(set) var profile: AdminProfile?
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    let service = SupabaseService()

    func restoreSession() async {
        guard profile == nil, !isLoading else {
            return
        }
        isLoading = true
        defer { isLoading = false }

        do {
            profile = try await service.restoreSession()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signIn(email: String, password: String) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            profile = try await service.signIn(email: email, password: password)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() async {
        errorMessage = nil
        do {
            try await service.signOut()
            profile = nil
        } catch {
            profile = nil
            errorMessage = error.localizedDescription
        }
    }
}
