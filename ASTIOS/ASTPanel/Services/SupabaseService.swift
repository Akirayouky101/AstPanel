import Foundation

private struct AuthUser: Decodable {
    let id: UUID
}

private struct AuthResponse: Decodable {
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int
    let user: AuthUser

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case user
    }
}

private struct SupabaseErrorResponse: Decodable {
    let message: String?
    let msg: String?
    let errorDescription: String?

    enum CodingKeys: String, CodingKey {
        case message
        case msg
        case errorDescription = "error_description"
    }

    var bestMessage: String? {
        message ?? msg ?? errorDescription
    }
}

private struct TeamIDResponse: Decodable {
    let id: UUID
}

private struct ProcurementStatusResponse: Decodable {
    let stato: String?
}

private struct AppSettingResponse: Decodable {
    let key: String
    let value: String?
}

struct AdminDashboardData: Sendable {
    let metrics: [AdminMetric]
}

@MainActor
final class SupabaseService {
    private let session = URLSession.shared
    private var currentSession: StoredSession?

    func signIn(email: String, password: String) async throws -> AdminProfile {
        var components = URLComponents(
            url: SupabaseConfiguration.baseURL.appending(path: "auth/v1/token"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "grant_type", value: "password")]

        var request = makeRequest(url: components.url!, method: "POST")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": email,
            "password": password
        ])

        let response: AuthResponse = try await send(request)
        let newSession = makeSession(from: response)
        let profile = try await loadProfile(userID: response.user.id, accessToken: newSession.accessToken)
        try requireAdmin(profile)
        try KeychainSessionStore.save(newSession)
        currentSession = newSession
        return profile
    }

    func restoreSession() async throws -> AdminProfile? {
        guard let stored = try KeychainSessionStore.read() else {
            return nil
        }

        let active = stored.expiresAt > Date().addingTimeInterval(60)
            ? stored
            : try await refresh(stored)
        let userID = try await loadAuthenticatedUserID(accessToken: active.accessToken)
        let profile = try await loadProfile(userID: userID, accessToken: active.accessToken)
        try requireAdmin(profile)
        currentSession = active
        return profile
    }

    func signOut() async throws {
        let active = try await validSession()
        var request = makeRequest(url: SupabaseConfiguration.baseURL.appending(path: "auth/v1/logout"), method: "POST")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")

        do {
            _ = try await sessionData(for: request)
        } catch {
            try KeychainSessionStore.delete()
            currentSession = nil
            throw error
        }

        try KeychainSessionStore.delete()
        currentSession = nil
    }

    func loadDashboard() async throws -> AdminDashboardData {
        let active = try await validSession()
        async let users = countRows(in: "users", session: active)
        async let clients = countRows(in: "clients", session: active)
        async let tasks = countRows(in: "tasks", session: active)
        async let requests = countRows(in: "requests", session: active)

        let metrics = try await [
            AdminMetric(title: "Utenti", value: users, symbol: "person.2", tint: "blue"),
            AdminMetric(title: "Clienti", value: clients, symbol: "person.crop.rectangle", tint: "green"),
            AdminMetric(title: "Lavorazioni", value: tasks, symbol: "wrench.and.screwdriver", tint: "orange"),
            AdminMetric(title: "Richieste", value: requests, symbol: "tray", tint: "purple")
        ]
        return AdminDashboardData(metrics: metrics)
    }

    func loadWarehouseRecords(
        from table: String,
        select: String = "*",
        filters: [String: String] = [:],
        orderBy: String? = nil,
        ascending: Bool = false,
        limit: Int = 300
    ) async throws -> [[String: Any]] {
        let active = try await validSession()
        var query = [URLQueryItem(name: "select", value: select)]
        query.append(contentsOf: filters.map { URLQueryItem(name: $0.key, value: "eq.\($0.value)") })
        if let orderBy {
            query.append(URLQueryItem(name: "order", value: "\(orderBy).\(ascending ? "asc" : "desc")"))
        }
        query.append(URLQueryItem(name: "limit", value: String(limit)))

        var request = makeRequest(url: restURL(table, query: query), method: "GET")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await sessionData(for: request)
        guard let records = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw SupabaseServiceError.invalidResponse
        }
        return records
    }

    func insertWarehouseRecord(into table: String, values: [String: Any]) async throws {
        let active = try await validSession()
        var request = makeRequest(url: restURL(table), method: "POST")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: values)
        let (data, _) = try await sessionData(for: request)
        guard let inserted = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !inserted.isEmpty else {
            throw SupabaseServiceError.noRowsChanged
        }
    }

    func loadMaintenanceSheets() async throws -> [AdminMaintenanceSheet] {
        let active = try await validSession()
        let url = restURL("verifiche_manutenzione", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "data_verifica.desc,updated_at.desc")
        ])
        var request = makeRequest(url: url, method: "GET")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        return try await send(request)
    }

    func saveMaintenanceSheet(
        id: UUID?,
        payload: AdminMaintenanceSheetPayload
    ) async throws {
        let active = try await validSession()
        let query = id.map {
            [URLQueryItem(name: "id", value: "eq.\($0.uuidString)")]
        } ?? []
        var request = makeRequest(
            url: restURL("verifiche_manutenzione", query: query),
            method: id == nil ? "POST" : "PATCH"
        )
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONEncoder().encode(payload)
        let saved: [TeamIDResponse] = try await send(request)
        guard saved.count == 1 else {
            throw SupabaseServiceError.noRowsChanged
        }
    }

    func deleteMaintenanceSheet(id: UUID) async throws {
        let active = try await validSession()
        let url = restURL("verifiche_manutenzione", query: [
            URLQueryItem(name: "id", value: "eq.\(id.uuidString)")
        ])
        var request = makeRequest(url: url, method: "DELETE")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        let deleted: [TeamIDResponse] = try await send(request)
        guard !deleted.isEmpty else {
            throw SupabaseServiceError.noRowsChanged
        }
    }

    func loadVerifications(for sector: String) async throws -> [AdminVerification] {
        let active = try await validSession()
        let url = restURL("verifiche", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "settore", value: "eq.\(sector)"),
            URLQueryItem(name: "order", value: "data_verifica.desc,created_at.desc")
        ])
        var request = makeRequest(url: url, method: "GET")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        return try await send(request)
    }

    func saveVerification(id: UUID?, values: [String: Any]) async throws {
        let active = try await validSession()
        let query = id.map {
            [URLQueryItem(name: "id", value: "eq.\($0.uuidString)")]
        } ?? []
        var request = makeRequest(
            url: restURL("verifiche", query: query),
            method: id == nil ? "POST" : "PATCH"
        )
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: values)
        let changed: [TeamIDResponse] = try await send(request)
        guard changed.count == 1 else {
            throw SupabaseServiceError.noRowsChanged
        }
    }

    func deleteVerification(id: UUID) async throws {
        let active = try await validSession()
        let url = restURL("verifiche", query: [
            URLQueryItem(name: "id", value: "eq.\(id.uuidString)")
        ])
        var request = makeRequest(url: url, method: "DELETE")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        let deleted: [TeamIDResponse] = try await send(request)
        guard !deleted.isEmpty else {
            throw SupabaseServiceError.noRowsChanged
        }
    }

    func loadAppSetting(key: String) async throws -> String? {
        let active = try await validSession()
        let url = restURL("app_settings", query: [
            URLQueryItem(name: "select", value: "key,value"),
            URLQueryItem(name: "key", value: "eq.\(key)")
        ])
        var request = makeRequest(url: url, method: "GET")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        let settings: [AppSettingResponse] = try await send(request)
        return settings.first?.value
    }

    func saveAppSetting(key: String, value: String) async throws {
        let active = try await validSession()
        let url = restURL("app_settings", query: [
            URLQueryItem(name: "key", value: "eq.\(key)")
        ])
        var request = makeRequest(url: url, method: "PATCH")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["value": value])
        let changed: [AppSettingResponse] = try await send(request)
        guard changed.count == 1 else {
            throw SupabaseServiceError.noRowsChanged
        }
    }

    func loadVehicles() async throws -> [AdminVehicle] {
        let active = try await validSession()
        let url = restURL("vehicles", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "nome.asc")
        ])
        var request = makeRequest(url: url, method: "GET")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        return try await send(request)
    }

    func saveVehicle(id: UUID?, values: [String: Any]) async throws {
        let active = try await validSession()
        let query = id.map {
            [URLQueryItem(name: "id", value: "eq.\($0.uuidString)")]
        } ?? []
        var request = makeRequest(
            url: restURL("vehicles", query: query),
            method: id == nil ? "POST" : "PATCH"
        )
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: values)
        let changed: [TeamIDResponse] = try await send(request)
        guard changed.count == 1 else {
            throw SupabaseServiceError.noRowsChanged
        }
    }

    func loadTechnicalReports() async throws -> [AdminTechnicalReport] {
        let active = try await validSession()
        let url = restURL("relazioni_tecniche", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "data_intervento.desc,created_at.desc")
        ])
        var request = makeRequest(url: url, method: "GET")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        return try await send(request)
    }

    func saveTechnicalReport(id: UUID?, values: [String: Any]) async throws {
        let active = try await validSession()
        let query = id.map {
            [URLQueryItem(name: "id", value: "eq.\($0.uuidString)")]
        } ?? []
        var request = makeRequest(
            url: restURL("relazioni_tecniche", query: query),
            method: id == nil ? "POST" : "PATCH"
        )
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: values)
        let changed: [TeamIDResponse] = try await send(request)
        guard changed.count == 1 else {
            throw SupabaseServiceError.noRowsChanged
        }
    }

    func deleteTechnicalReport(id: UUID) async throws {
        let active = try await validSession()
        let url = restURL("relazioni_tecniche", query: [
            URLQueryItem(name: "id", value: "eq.\(id.uuidString)")
        ])
        var request = makeRequest(url: url, method: "DELETE")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        let deleted: [TeamIDResponse] = try await send(request)
        guard !deleted.isEmpty else {
            throw SupabaseServiceError.noRowsChanged
        }
    }

    func loadTasks() async throws -> [AdminTask] {
        let active = try await validSession()
        let select = """
        *,client:clients(id,ragione_sociale,indirizzo,citta,cap),\
        assigned_user:users!tasks_assigned_user_id_fkey(id,nome,cognome),\
        assigned_team:teams(id,nome),\
        task_assignments(user_id,ore_assegnate,ruolo_assegnazione,users(id,nome,cognome,ruolo))
        """
        var allTasks: [AdminTask] = []
        var offset = 0
        let pageSize = 200

        while true {
            var components = URLComponents(
                url: SupabaseConfiguration.baseURL.appending(path: "rest/v1/tasks"),
                resolvingAgainstBaseURL: false
            )!
            components.queryItems = [
                URLQueryItem(name: "select", value: select),
                URLQueryItem(name: "order", value: "created_at.desc")
            ]

            var request = makeRequest(url: components.url!, method: "GET")
            request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue("\(offset)-\(offset + pageSize - 1)", forHTTPHeaderField: "Range")
            let page: [AdminTask] = try await send(request, convertSnakeCase: true)
            allTasks.append(contentsOf: page)
            guard page.count == pageSize else {
                return allTasks
            }
            offset += pageSize
            guard offset < 5_000 else {
                throw SupabaseServiceError.taskLimitReached
            }
        }
    }

    func loadTaskWorkSummary(taskID: UUID) async throws -> TaskWorkSummary {
        let active = try await validSession()
        var request = makeRequest(
            url: SupabaseConfiguration.baseURL.appending(path: "rest/v1/rpc/task_work_admin_summary"),
            method: "POST"
        )
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["p_task_id": taskID.uuidString])
        let (data, _) = try await sessionData(for: request)
        return try TaskWorkSummary.decode(data)
    }

    func updateTaskStatus(_ task: AdminTask, to status: String) async throws {
        let active = try await validSession()
        let progress: Int
        switch status {
        case "da_fare":
            progress = 0
        case "in_corso":
            let existing = task.progresso ?? 0
            progress = existing == 0 ? 25 : existing
        case "completato":
            progress = 100
        default:
            progress = task.progresso ?? 0
        }

        var components = URLComponents(
            url: SupabaseConfiguration.baseURL.appending(path: "rest/v1/tasks"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "id", value: "eq.\(task.id.uuidString)")]

        var request = makeRequest(url: components.url!, method: "PATCH")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "stato": status,
            "progresso": progress
        ])
        _ = try await sessionData(for: request)
    }

    func updateTaskVisibility(_ task: AdminTask, isVisible: Bool) async throws {
        let active = try await validSession()
        let url = restURL("tasks", query: [URLQueryItem(name: "id", value: "eq.\(task.id.uuidString)")])
        var request = makeRequest(url: url, method: "PATCH")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["visibile": isVisible])
        let changed: [TeamIDResponse] = try await send(request)
        guard changed.count == 1 else {
            throw SupabaseServiceError.noRowsChanged
        }
    }

    func createTaskAtomically(id: UUID, values: [String: Any]) async throws {
        let active = try await validSession()
        var request = makeRequest(url: restURL("rpc/admin_create_task"), method: "POST")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "p_id": id.uuidString,
            "p_data": values
        ])
        let _: AdminTask = try await send(request, convertSnakeCase: true)
    }

    func createAppleTaskAtomically(id: UUID, values: [String: Any], assignedUserIDs: [UUID]) async throws {
        let active = try await validSession()
        var request = makeRequest(url: restURL("rpc/apple_admin_create_task"), method: "POST")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "p_id": id.uuidString,
            "p_values": values,
            "p_user_ids": assignedUserIDs.map(\.uuidString)
        ])
        let _: TeamIDResponse = try await send(request)
    }

    func saveTask(id: UUID, values: [String: Any], assignedUserIDs: [UUID]) async throws {
        let active = try await validSession()
        let url = restURL("tasks", query: [URLQueryItem(name: "id", value: "eq.\(id.uuidString)")])
        var request = makeRequest(url: url, method: "PATCH")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: values)
        let changed: [TeamIDResponse] = try await send(request)
        guard changed.count == 1 else {
            throw SupabaseServiceError.noRowsChanged
        }

        let taskID = id
        let assignmentURL = restURL("task_assignments", query: [
            URLQueryItem(name: "task_id", value: "eq.\(taskID.uuidString)")
        ])
        var deleteAssignments = makeRequest(url: assignmentURL, method: "DELETE")
        deleteAssignments.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        deleteAssignments.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        _ = try await sessionData(for: deleteAssignments)

        guard !assignedUserIDs.isEmpty else { return }
        let assignments = assignedUserIDs.map { userID in
            [
                "task_id": taskID.uuidString,
                "user_id": userID.uuidString,
                "ore_assegnate": values["ore_stimate"] ?? NSNull()
            ] as [String: Any]
        }
        var insertAssignments = makeRequest(url: restURL("task_assignments"), method: "POST")
        insertAssignments.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        insertAssignments.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        insertAssignments.httpBody = try JSONSerialization.data(withJSONObject: assignments)
        _ = try await sessionData(for: insertAssignments)
    }

    func deleteTask(id: UUID) async throws {
        let active = try await validSession()
        let url = restURL("tasks", query: [URLQueryItem(name: "id", value: "eq.\(id.uuidString)")])
        var request = makeRequest(url: url, method: "DELETE")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        let deleted: [TeamIDResponse] = try await send(request)
        guard !deleted.isEmpty else {
            throw SupabaseServiceError.noRowsChanged
        }
    }

    func loadClients() async throws -> [AdminClient] {
        let active = try await validSession()
        var allClients: [AdminClient] = []
        var offset = 0
        let pageSize = 200

        while true {
            var components = URLComponents(
                url: SupabaseConfiguration.baseURL.appending(path: "rest/v1/clients"),
                resolvingAgainstBaseURL: false
            )!
            components.queryItems = [
                URLQueryItem(name: "select", value: "id,ragione_sociale,tipo_cliente,indirizzo,citta,provincia,cap,telefono,email,pec,partita_iva,codice_fiscale,note,stato"),
                URLQueryItem(name: "order", value: "ragione_sociale.asc")
            ]

            var request = makeRequest(url: components.url!, method: "GET")
            request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue("\(offset)-\(offset + pageSize - 1)", forHTTPHeaderField: "Range")
            let page: [AdminClient] = try await send(request, convertSnakeCase: true)
            allClients.append(contentsOf: page)
            guard page.count == pageSize else { return allClients }
            offset += pageSize
            guard offset < 5_000 else {
                throw SupabaseServiceError.clientLimitReached
            }
        }
    }

    func saveClient(id: UUID?, values: [String: Any]) async throws {
        let active = try await validSession()
        let isUpdate = id != nil
        var url = SupabaseConfiguration.baseURL.appending(path: "rest/v1/clients")
        if let id {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "id", value: "eq.\(id.uuidString)")]
            guard let updatedURL = components.url else {
                throw SupabaseServiceError.invalidResponse
            }
            url = updatedURL
        }

        var request = makeRequest(url: url, method: isUpdate ? "PATCH" : "POST")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: values)
        _ = try await sessionData(for: request)
    }

    func loadUsers() async throws -> [AdminUser] {
        let active = try await validSession()
        let url = restURL("users", query: [
            URLQueryItem(name: "select", value: "id,nome,cognome,email,ruolo,telefono,stato,first_login"),
            URLQueryItem(name: "order", value: "nome.asc,cognome.asc")
        ])
        var request = makeRequest(url: url, method: "GET")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        return try await send(request, convertSnakeCase: true)
    }

    func saveUser(id: UUID?, values: [String: Any]) async throws -> String? {
        let active = try await validSession()
        var request = makeRequest(
            url: SupabaseConfiguration.webBaseURL.appending(path: "api/admin-users"),
            method: "POST"
        )
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "action": id == nil ? "create" : "update",
            "id": id?.uuidString as Any? ?? NSNull(),
            "user": values
        ])
        let (data, _) = try await sessionData(for: request)
        let response = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return response?["temporaryPassword"] as? String
    }

    func deleteUser(id: UUID) async throws {
        let active = try await validSession()
        var request = makeRequest(
            url: SupabaseConfiguration.webBaseURL.appending(path: "api/admin-users"),
            method: "POST"
        )
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "action": "delete",
            "id": id.uuidString
        ])
        _ = try await sessionData(for: request)
    }

    func loadTeams() async throws -> [AdminTeam] {
        let active = try await validSession()
        let url = restURL("teams", query: [
            URLQueryItem(name: "select", value: "id,nome,descrizione,colore,team_members(user_id,ruolo_squadra,users(id,nome,cognome,ruolo))"),
            URLQueryItem(name: "order", value: "nome.asc")
        ])
        var request = makeRequest(url: url, method: "GET")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        return try await send(request, convertSnakeCase: true)
    }

    func saveTeam(id: UUID?, name: String, description: String, color: String, memberIDs: [UUID]) async throws {
        let active = try await validSession()
        let teamValues: [String: Any] = [
            "nome": name,
            "descrizione": description.nullable,
            "colore": color
        ]

        let teamID: UUID
        if let id {
            teamID = id
            let url = restURL("teams", query: [URLQueryItem(name: "id", value: "eq.\(id.uuidString)")])
            var request = makeRequest(url: url, method: "PATCH")
            request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
            request.httpBody = try JSONSerialization.data(withJSONObject: teamValues)
            _ = try await sessionData(for: request)
        } else {
            var request = makeRequest(url: restURL("teams"), method: "POST")
            request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue("return=representation", forHTTPHeaderField: "Prefer")
            request.httpBody = try JSONSerialization.data(withJSONObject: teamValues)
            let teamResponse: [TeamIDResponse] = try await send(request)
            guard let createdID = teamResponse.first?.id else {
                throw SupabaseServiceError.invalidResponse
            }
            teamID = createdID
        }

        let membershipURL = restURL("team_members", query: [
            URLQueryItem(name: "team_id", value: "eq.\(teamID.uuidString)")
        ])
        var deleteRequest = makeRequest(url: membershipURL, method: "DELETE")
        deleteRequest.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        deleteRequest.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        _ = try await sessionData(for: deleteRequest)

        guard !memberIDs.isEmpty else { return }
        let assignments = memberIDs.map { [
            "team_id": teamID.uuidString,
            "user_id": $0.uuidString
        ] }
        var membersRequest = makeRequest(url: restURL("team_members"), method: "POST")
        membersRequest.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        membersRequest.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        membersRequest.httpBody = try JSONSerialization.data(withJSONObject: assignments)
        _ = try await sessionData(for: membersRequest)
    }

    func deleteTeam(id: UUID) async throws {
        let active = try await validSession()
        let url = restURL("teams", query: [URLQueryItem(name: "id", value: "eq.\(id.uuidString)")])
        var request = makeRequest(url: url, method: "DELETE")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        _ = try await sessionData(for: request)
    }

    func loadSuppliers() async throws -> [AdminSupplier] {
        let active = try await validSession()
        let url = restURL("fornitori", query: [
            URLQueryItem(name: "select", value: "id,ragione_sociale,partita_iva,codice_fornitore,categoria,email,telefono,cellulare,pec,indirizzo,citta,cap,provincia,nazione,giorni_consegna,iban,note,attivo"),
            URLQueryItem(name: "order", value: "ragione_sociale.asc")
        ])
        var request = makeRequest(url: url, method: "GET")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        return try await send(request, convertSnakeCase: true)
    }

    func saveSupplier(id: UUID?, values: [String: Any]) async throws {
        let active = try await validSession()
        let url: URL
        if let id {
            url = restURL("fornitori", query: [URLQueryItem(name: "id", value: "eq.\(id.uuidString)")])
        } else {
            url = restURL("fornitori")
        }
        var request = makeRequest(url: url, method: id == nil ? "POST" : "PATCH")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: values)
        _ = try await sessionData(for: request)
    }

    func loadProcurementRecords(for kind: ProcurementKind) async throws -> [ProcurementRecord] {
        let active = try await validSession()
        let url = restURL(kind.table, query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "\(kind.orderColumn).desc")
        ])
        var request = makeRequest(url: url, method: "GET")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        return try await send(request, convertSnakeCase: true)
    }

    func loadProcurementLines(for recordID: UUID, kind: ProcurementKind) async throws -> [ProcurementLine] {
        let active = try await validSession()
        let url = restURL(kind.itemsTable, query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: kind.foreignKey, value: "eq.\(recordID.uuidString)"),
            URLQueryItem(name: "order", value: "created_at.asc")
        ])
        var request = makeRequest(url: url, method: "GET")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        return try await send(request, convertSnakeCase: true)
    }

    func saveProcurement(
        id: UUID?,
        kind: ProcurementKind,
        values: [String: Any],
        lines: [[String: Any]]
    ) async throws {
        let active = try await validSession()
        let recordID: UUID
        let url = restURL(kind.table, query: id.map {
            [URLQueryItem(name: "id", value: "eq.\($0.uuidString)")]
        } ?? [])

        if id != nil {
            var request = makeRequest(url: url, method: "PATCH")
            request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue("return=representation", forHTTPHeaderField: "Prefer")
            request.httpBody = try JSONSerialization.data(withJSONObject: values)
            let updated: [ProcurementRecord] = try await send(request, convertSnakeCase: true)
            guard let record = updated.first else {
                throw SupabaseServiceError.noRowsChanged
            }
            recordID = record.id
        } else {
            var payload = values
            payload["numero"] = try await generateProcurementNumber(for: kind, session: active)
            var request = makeRequest(url: url, method: "POST")
            request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue("return=representation", forHTTPHeaderField: "Prefer")
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let inserted: [ProcurementRecord] = try await send(request, convertSnakeCase: true)
            guard let record = inserted.first else {
                throw SupabaseServiceError.invalidResponse
            }
            recordID = record.id
        }

        let existingLines = try await loadProcurementLines(for: recordID, kind: kind)
        let linePayload = lines.map { line -> [String: Any] in
            var values = line
            values[kind.foreignKey] = recordID.uuidString
            return values
        }

        var insertedLineIDs: [UUID] = []
        if !linePayload.isEmpty {
            var linesRequest = makeRequest(url: restURL(kind.itemsTable), method: "POST")
            linesRequest.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
            linesRequest.setValue("return=representation", forHTTPHeaderField: "Prefer")
            linesRequest.httpBody = try JSONSerialization.data(withJSONObject: linePayload)
            let insertedLines: [TeamIDResponse] = try await send(linesRequest)
            guard insertedLines.count == linePayload.count else {
                throw SupabaseServiceError.invalidResponse
            }
            insertedLineIDs = insertedLines.map(\.id)
        }

        guard !existingLines.isEmpty else { return }
        let oldLineFilter = "in.(\(existingLines.map { $0.id.uuidString }.joined(separator: ",")))"
        let itemURL = restURL(kind.itemsTable, query: [URLQueryItem(name: "id", value: oldLineFilter)])
        var deleteRequest = makeRequest(url: itemURL, method: "DELETE")
        deleteRequest.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        deleteRequest.setValue("return=representation", forHTTPHeaderField: "Prefer")

        do {
            let removedLines: [TeamIDResponse] = try await send(deleteRequest)
            guard removedLines.count == existingLines.count else {
                throw SupabaseServiceError.noRowsChanged
            }
        } catch {
            guard !insertedLineIDs.isEmpty else { throw error }
            let insertedFilter = "in.(\(insertedLineIDs.map(\.uuidString).joined(separator: ",")))"
            let rollbackURL = restURL(kind.itemsTable, query: [URLQueryItem(name: "id", value: insertedFilter)])
            var rollbackRequest = makeRequest(url: rollbackURL, method: "DELETE")
            rollbackRequest.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
            rollbackRequest.setValue("return=representation", forHTTPHeaderField: "Prefer")
            do {
                let rolledBackLines: [TeamIDResponse] = try await send(rollbackRequest)
                guard rolledBackLines.count == insertedLineIDs.count else {
                    throw SupabaseServiceError.procurementLineRollbackFailed
                }
            } catch {
                throw SupabaseServiceError.procurementLineRollbackFailed
            }
            throw error
        }
    }

    func deleteProcurement(id: UUID, kind: ProcurementKind) async throws {
        let active = try await validSession()
        let url = restURL(kind.table, query: [URLQueryItem(name: "id", value: "eq.\(id.uuidString)")])
        var request = makeRequest(url: url, method: "DELETE")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        let deleted: [TeamIDResponse] = try await send(request)
        guard !deleted.isEmpty else {
            throw SupabaseServiceError.noRowsChanged
        }
    }

    func updateProcurementStatus(
        id: UUID,
        kind: ProcurementKind,
        status: String,
        profile: AdminProfile?
    ) async throws {
        let active = try await validSession()
        guard kind.safeStatusActions.contains(status) else {
            throw SupabaseServiceError.invalidProcurementStatus
        }

        let currentURL = restURL(kind.table, query: [
            URLQueryItem(name: "select", value: "stato"),
            URLQueryItem(name: "id", value: "eq.\(id.uuidString)")
        ])
        var currentRequest = makeRequest(url: currentURL, method: "GET")
        currentRequest.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        let current: [ProcurementStatusResponse] = try await send(currentRequest, convertSnakeCase: true)
        guard let currentStatus = current.first?.stato,
              kind.statusActions(from: currentStatus).contains(status) else {
            throw SupabaseServiceError.invalidProcurementStatus
        }
        if kind == .internalOrders, status == "approvato", profile == nil {
            throw SupabaseServiceError.approvalProfileRequired
        }

        var values: [String: Any] = ["stato": status]
        if kind == .internalOrders, status == "approvato", let profile {
            values["approvato_da"] = profile.id.uuidString
            values["approvato_da_nome"] = profile.displayName
            values["approvato_tramite"] = "pannello"
            values["data_approvazione"] = ISO8601DateFormatter().string(from: Date())
        }

        let url = restURL(kind.table, query: [
            URLQueryItem(name: "id", value: "eq.\(id.uuidString)"),
            URLQueryItem(name: "stato", value: "eq.\(currentStatus)")
        ])
        var request = makeRequest(url: url, method: "PATCH")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: values)
        let updated: [ProcurementRecord] = try await send(request, convertSnakeCase: true)
        guard !updated.isEmpty else {
            throw SupabaseServiceError.noRowsChanged
        }
    }

    private func generateProcurementNumber(for kind: ProcurementKind, session active: StoredSession) async throws -> String {
        guard let function = kind.numberFunction else {
            throw SupabaseServiceError.unsupportedProcurementAction
        }
        var request = makeRequest(
            url: SupabaseConfiguration.baseURL.appending(path: "rest/v1/rpc/\(function)"),
            method: "POST"
        )
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = Data("{}".utf8)
        let number: String = try await send(request)
        guard !number.isEmpty else {
            throw SupabaseServiceError.invalidResponse
        }
        return number
    }

    func loadRequests() async throws -> [AdminRequest] {
        let active = try await validSession()
        let url = restURL("requests", query: [
            URLQueryItem(name: "select", value: "id,user_id,tipo,titolo,descrizione,stato,priorita,risposta,risposto_il,created_at,user:users!user_id(id,nome,cognome,email)"),
            URLQueryItem(name: "order", value: "created_at.desc")
        ])
        var request = makeRequest(url: url, method: "GET")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        return try await send(request, convertSnakeCase: true)
    }

    func respondToRequest(id: UUID, status: String, response: String) async throws {
        let active = try await validSession()
        let authUserID = try await loadAuthenticatedUserID(accessToken: active.accessToken)
        let profile = try await loadProfile(userID: authUserID, accessToken: active.accessToken)
        let url = restURL("requests", query: [URLQueryItem(name: "id", value: "eq.\(id.uuidString)")])
        var request = makeRequest(url: url, method: "PATCH")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "stato": status,
            "risposta": response.nullable,
            "risposto_da": profile.id.uuidString,
            "risposto_il": ISO8601DateFormatter().string(from: Date())
        ])
        _ = try await sessionData(for: request)
    }

    func loadCommunications() async throws -> [AdminCommunication] {
        let active = try await validSession()
        let url = restURL("communications", query: [
            URLQueryItem(name: "select", value: "*,publisher:users!pubblicato_da(email)"),
            URLQueryItem(name: "order", value: "created_at.desc")
        ])
        var request = makeRequest(url: url, method: "GET")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        return try await send(request, convertSnakeCase: true)
    }

    func saveCommunication(id: UUID?, values: [String: Any]) async throws {
        let active = try await validSession()
        var payload = values
        if id == nil {
            let authUserID = try await loadAuthenticatedUserID(accessToken: active.accessToken)
            let profile = try await loadProfile(userID: authUserID, accessToken: active.accessToken)
            payload["pubblicato_da"] = profile.id.uuidString
        }
        let url = restURL(
            "communications",
            query: id.map { [URLQueryItem(name: "id", value: "eq.\($0.uuidString)")] } ?? []
        )
        var request = makeRequest(url: url, method: id == nil ? "POST" : "PATCH")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        _ = try await sessionData(for: request)
    }

    func deleteCommunication(id: UUID) async throws {
        let active = try await validSession()
        let url = restURL("communications", query: [URLQueryItem(name: "id", value: "eq.\(id.uuidString)")])
        var request = makeRequest(url: url, method: "DELETE")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        _ = try await sessionData(for: request)
    }

    func uploadCommunicationAttachment(_ upload: CommunicationUpload) async throws -> CommunicationAttachment {
        let active = try await validSession()
        let fileExtension = URL(fileURLWithPath: upload.name).pathExtension
        let objectName = UUID().uuidString + (fileExtension.isEmpty ? "" : ".\(fileExtension)")
        let objectPath = "communications/\(objectName)"
        let url = SupabaseConfiguration.baseURL
            .appending(path: "storage/v1/object/communications-attachments")
            .appending(path: objectPath)
        var request = makeRequest(url: url, method: "POST")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(upload.mimeType, forHTTPHeaderField: "Content-Type")
        request.setValue("3600", forHTTPHeaderField: "cache-control")
        request.httpBody = upload.data
        _ = try await sessionData(for: request)
        let publicURL = SupabaseConfiguration.baseURL
            .appending(path: "storage/v1/object/public/communications-attachments")
            .appending(path: objectPath)
        return CommunicationAttachment(
            path: objectPath,
            url: publicURL.absoluteString,
            name: upload.name,
            size: upload.data.count,
            type: upload.mimeType
        )
    }

    func loadTimeEntries(
        from startDate: String,
        through endDate: String,
        userID: UUID? = nil,
        type: String? = nil,
        daily: Bool = true,
        includeOpen: Bool = false
    ) async throws -> [AdminTimeEntry] {
        let active = try await validSession()
        var query = [
            URLQueryItem(name: "select", value: daily ? "*" : "*,user:users!user_id(id,nome,cognome,email)"),
            URLQueryItem(name: "order", value: "data.desc,ora_ingresso.desc")
        ]
        if includeOpen {
            query.append(URLQueryItem(name: "or", value: "(and(data.gte.\(startDate),data.lte.\(endDate)),and(ora_ingresso.not.is.null,ora_uscita.is.null,stato.neq.rejected))"))
        } else {
            query.append(URLQueryItem(name: daily ? "giorno" : "data", value: "gte.\(startDate)"))
            query.append(URLQueryItem(name: daily ? "giorno" : "data", value: "lte.\(endDate)"))
        }
        if let userID {
            query.append(URLQueryItem(name: "user_id", value: "eq.\(userID.uuidString)"))
        }
        if let type {
            query.append(URLQueryItem(name: "tipo", value: "eq.\(type)"))
        }
        var entries: [AdminTimeEntry] = []
        var offset = 0
        let pageSize = 200
        while true {
            var request = makeRequest(url: restURL(daily ? "timbrature_giornaliere" : "timbrature", query: query), method: "GET")
            request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue("\(offset)-\(offset + pageSize - 1)", forHTTPHeaderField: "Range")
            let page: [AdminTimeEntry] = try await send(request, convertSnakeCase: true)
            entries.append(contentsOf: page)
            guard page.count == pageSize else { return entries }
            offset += pageSize
            guard offset < 5_000 else {
                throw SupabaseServiceError.timeEntryLimitReached
            }
        }
    }

    func reviewTimeEntry(id: UUID, status: String, rejectionReason: String?) async throws {
        let active = try await validSession()
        let authUserID = try await loadAuthenticatedUserID(accessToken: active.accessToken)
        let profile = try await loadProfile(userID: authUserID, accessToken: active.accessToken)
        let url = restURL("timbrature", query: [URLQueryItem(name: "id", value: "eq.\(id.uuidString)")])
        var request = makeRequest(url: url, method: "PATCH")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "stato": status,
            "approved_by": profile.id.uuidString,
            "approved_at": ISO8601DateFormatter().string(from: Date()),
            "rejection_reason": rejectionReason?.nullable ?? NSNull()
        ])
        _ = try await sessionData(for: request)
    }

    func createManualTimeEntry(values: [String: Any]) async throws {
        let active = try await validSession()
        let authUserID = try await loadAuthenticatedUserID(accessToken: active.accessToken)
        let profile = try await loadProfile(userID: authUserID, accessToken: active.accessToken)
        var payload = values
        payload["stato"] = "approved"
        payload["calcolo_versione"] = 2
        payload["approved_by"] = profile.id.uuidString
        payload["approved_at"] = ISO8601DateFormatter().string(from: Date())
        var request = makeRequest(url: restURL("timbrature"), method: "POST")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        _ = try await sessionData(for: request)
    }

    func loadOfficeTimeEntries(for date: String) async throws -> [AdminTimeEntry] {
        let active = try await validSession()
        let authUserID = try await loadAuthenticatedUserID(accessToken: active.accessToken)
        let profile = try await loadProfile(userID: authUserID, accessToken: active.accessToken)
        let entries = try await loadTimeEntries(from: date, through: date, userID: profile.id, daily: false, includeOpen: true)
        guard entries.filter({ $0.oraIngresso != nil && $0.oraUscita == nil && $0.stato != "rejected" }).count <= 1 else {
            throw SupabaseServiceError.invalidResponse
        }
        return entries
    }

    func clockIn(date: String, time: String) async throws {
        let active = try await validSession()
        let authUserID = try await loadAuthenticatedUserID(accessToken: active.accessToken)
        let profile = try await loadProfile(userID: authUserID, accessToken: active.accessToken)
        var request = makeRequest(url: restURL("timbrature"), method: "POST")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "user_id": profile.id.uuidString,
            "data": date,
            "ora_ingresso": time,
            "ingresso_at": ISO8601DateFormatter().string(from: Date()),
            "calcolo_versione": 2,
            "pausa_minuti": 0,
            "tipo": "normale",
            "stato": "approved"
        ])
        _ = try await sessionData(for: request)
    }

    func updateOfficeTimeEntry(id: UUID, field: String, time: String) async throws {
        guard ["pausa_inizio", "pausa_fine", "ora_uscita"].contains(field) else {
            throw SupabaseServiceError.invalidResponse
        }
        let active = try await validSession()
        let authUserID = try await loadAuthenticatedUserID(accessToken: active.accessToken)
        let profile = try await loadProfile(userID: authUserID, accessToken: active.accessToken)
        var query = [
            URLQueryItem(name: "id", value: "eq.\(id.uuidString)"),
            URLQueryItem(name: "ora_uscita", value: "is.null"),
            URLQueryItem(name: "select", value: "id"),
            URLQueryItem(name: "user_id", value: "eq.\(profile.id.uuidString)")
        ]
        if field == "pausa_inizio" || field == "pausa_fine" {
            query += [
                URLQueryItem(name: "pausa_inizio", value: field == "pausa_inizio" ? "is.null" : "not.is.null"),
                URLQueryItem(name: "pausa_fine", value: "is.null")
            ]
        }
        let url = restURL("timbrature", query: query)
        var request = makeRequest(url: url, method: "PATCH")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        let timestampField = field == "ora_uscita" ? "uscita_at" : "\(field)_at"
        request.httpBody = try JSONSerialization.data(withJSONObject:
            [timestampField: ISO8601DateFormatter().string(from: Date())])
        let rows: [[String: String]] = try await send(request)
        guard rows.count == 1 else { throw SupabaseServiceError.invalidResponse }
    }

    private func restURL(_ table: String, query: [URLQueryItem] = []) -> URL {
        var components = URLComponents(
            url: SupabaseConfiguration.baseURL.appending(path: "rest/v1/\(table)"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = query.isEmpty ? nil : query
        return components.url!
    }

    private func validSession() async throws -> StoredSession {
        if let currentSession, currentSession.expiresAt > Date().addingTimeInterval(60) {
            return currentSession
        }
        guard let stored = try KeychainSessionStore.read() else {
            throw SupabaseServiceError.sessionExpired
        }
        let active = stored.expiresAt > Date().addingTimeInterval(60)
            ? stored
            : try await refresh(stored)
        currentSession = active
        return active
    }

    private func refresh(_ oldSession: StoredSession) async throws -> StoredSession {
        var components = URLComponents(
            url: SupabaseConfiguration.baseURL.appending(path: "auth/v1/token"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "grant_type", value: "refresh_token")]

        var request = makeRequest(url: components.url!, method: "POST")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "refresh_token": oldSession.refreshToken
        ])
        let response: AuthResponse = try await send(request)
        let renewed = makeSession(from: response)
        try KeychainSessionStore.save(renewed)
        return renewed
    }

    private func loadAuthenticatedUserID(accessToken: String) async throws -> UUID {
        let url = SupabaseConfiguration.baseURL.appending(path: "auth/v1/user")
        var request = makeRequest(url: url, method: "GET")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let user: AuthUser = try await send(request)
        return user.id
    }

    private func loadProfile(userID: UUID, accessToken: String) async throws -> AdminProfile {
        var components = URLComponents(
            url: SupabaseConfiguration.baseURL.appending(path: "rest/v1/users"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "select", value: "id,nome,cognome,ruolo,email"),
            URLQueryItem(name: "auth_id", value: "eq.\(userID.uuidString)")
        ]

        var request = makeRequest(url: components.url!, method: "GET")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let profiles: [AdminProfile] = try await send(request)
        guard let profile = profiles.first else {
            throw SupabaseServiceError.profileNotFound
        }
        return profile
    }

    private func countRows(in table: String, session: StoredSession) async throws -> Int {
        var components = URLComponents(
            url: SupabaseConfiguration.baseURL.appending(path: "rest/v1/\(table)"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "select", value: "id")]

        var request = makeRequest(url: components.url!, method: "HEAD")
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("0-0", forHTTPHeaderField: "Range")
        request.setValue("count=exact", forHTTPHeaderField: "Prefer")
        let (_, response) = try await sessionData(for: request)
        guard let contentRange = response.value(forHTTPHeaderField: "Content-Range"),
              let total = contentRange.split(separator: "/").last,
              let count = Int(total) else {
            throw SupabaseServiceError.invalidCountResponse(table)
        }
        return count
    }

    private func requireAdmin(_ profile: AdminProfile) throws {
        let adminRoles = ["titolare", "segreteria", "tecnico"]
        guard adminRoles.contains(profile.ruolo.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else {
            throw SupabaseServiceError.adminRequired
        }
    }

    private func makeSession(from response: AuthResponse) -> StoredSession {
        StoredSession(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(response.expiresIn))
        )
    }

    private func makeRequest(url: URL, method: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(SupabaseConfiguration.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func send<Response: Decodable>(
        _ request: URLRequest,
        convertSnakeCase: Bool = false
    ) async throws -> Response {
        let (data, _) = try await sessionData(for: request)
        do {
            let decoder = JSONDecoder()
            if convertSnakeCase {
                decoder.keyDecodingStrategy = .convertFromSnakeCase
            }
            return try decoder.decode(Response.self, from: data)
        } catch {
            throw SupabaseServiceError.invalidResponse
        }
    }

    private func sessionData(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw SupabaseServiceError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let body = try? JSONDecoder().decode(SupabaseErrorResponse.self, from: data)
            throw SupabaseServiceError.httpError(
                status: httpResponse.statusCode,
                message: body?.bestMessage
            )
        }
        return (data, httpResponse)
    }
}

private extension String {
    var nullable: Any {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? NSNull() : value
    }
}

private enum SupabaseServiceError: LocalizedError {
    case adminRequired
    case profileNotFound
    case sessionExpired
    case invalidResponse
    case invalidCountResponse(String)
    case taskLimitReached
    case clientLimitReached
    case timeEntryLimitReached
    case noRowsChanged
    case invalidProcurementStatus
    case unsupportedProcurementAction
    case approvalProfileRequired
    case procurementLineRollbackFailed
    case httpError(status: Int, message: String?)

    var errorDescription: String? {
        switch self {
        case .adminRequired:
            "Questo account non ha i permessi di amministrazione."
        case .profileNotFound:
            "Il profilo utente non è presente nel gestionale."
        case .sessionExpired:
            "La sessione è scaduta. Accedi di nuovo."
        case .invalidResponse:
            "Il server ha restituito una risposta non valida."
        case .invalidCountResponse(let table):
            "Impossibile leggere il conteggio della tabella \(table)."
        case .taskLimitReached:
            "Il numero di lavorazioni supera il limite di caricamento. Restringi i filtri e riprova."
        case .clientLimitReached:
            "Il numero di clienti supera il limite di caricamento. Restringi i filtri e riprova."
        case .timeEntryLimitReached:
            "L’intervallo selezionato contiene troppe timbrature. Restringi le date o seleziona un dipendente."
        case .noRowsChanged:
            "Nessun record è stato modificato. Verifica i permessi e aggiorna l’elenco."
        case .invalidProcurementStatus:
            "Lo stato richiesto non è previsto per questo modulo."
        case .unsupportedProcurementAction:
            "Questa azione non è disponibile perché la configurazione del modulo non è verificata."
        case .approvalProfileRequired:
            "Per approvare o ratificare un ordine serve un profilo amministrativo valido."
        case .procurementLineRollbackFailed:
            "Non è stato possibile completare o annullare la sostituzione delle righe. Verifica il record prima di riprovare."
        case .httpError(let status, let message):
            message ?? "Richiesta al servizio non riuscita (HTTP \(status))."
        }
    }
}
