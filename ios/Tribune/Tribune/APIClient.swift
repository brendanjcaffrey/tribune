import Foundation

enum APIFileType {
    case epub
    case source
}

enum APIClient {
    private static let authPath = "/auth"
    private static let newslettersPath = "/newsletters"
    private static let readPath = "/read"
    private static let unreadPath = "/unread"
    private static let progressPath = "/progress"
    private static let defaultTimeoutInterval = 2.5

    private static func getToken() throws -> String? {
        return try AuthToken.read()
    }

    static func hasToken() -> Bool {
        do {
            let token = try getToken()
            return token != nil && token != ""
        } catch {
            return false
        }
    }

    // POST /auth
    static func signIn(username: String, password: String) async throws -> String {
        let url = AppConfig.baseURL.appending(path: authPath)
        var req = URLRequest(url: url, timeoutInterval: Self.defaultTimeoutInterval)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = formURLEncoded([
            "username": username,
            "password": password
        ]).data(using: .utf8)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else { throw APIError.badStatus(code) }

        let auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        try AuthToken.store(auth.jwt)
        return auth.jwt
    }

    // PUT /auth
    static func renewAuth() async throws -> String {
        guard let stored = try getToken() else {
            throw APIError.notAuthorized
        }
        let url = AppConfig.baseURL.appending(path: authPath)
        var req = URLRequest(url: url, timeoutInterval: Self.defaultTimeoutInterval)
        req.httpMethod = "PUT"
        req.setValue("Bearer \(stored)", forHTTPHeaderField: "Authorization")

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else {
            // only drop the cached token if the server explicitly rejected it
            if code == 401 || code == 403 {
                try? AuthToken.delete()
            }
            throw APIError.badStatus(code)
        }

        let refreshed = try JSONDecoder().decode(AuthResponse.self, from: data)
        try AuthToken.store(refreshed.jwt)
        return refreshed.jwt
    }

    static func signOut() {
        try? AuthToken.delete()
    }

    // GET /newsletters
    static func getNewsletters() async throws -> NewslettersResponse {
        guard let stored = try getToken() else {
            throw APIError.notAuthorized
        }
        let url = AppConfig.baseURL.appending(path: newslettersPath)
        var req = URLRequest(url: url, timeoutInterval: Self.defaultTimeoutInterval)
        req.httpMethod = "GET"
        req.setValue("Bearer \(stored)", forHTTPHeaderField: "Authorization")

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else {
            throw APIError.badStatus(code)
        }

        return try Self.buildDecoder().decode(NewslettersResponse.self, from: data)
    }

    static func searchContent(query: String) async throws -> [ContentSearchHit] {
        guard let stored = try getToken() else { throw APIError.notAuthorized }
        var components = URLComponents(
            url: AppConfig.baseURL.appending(path: "/search"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "query", value: query)]
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        var req = URLRequest(url: components.url!, timeoutInterval: 30)
        req.setValue("Bearer \(stored)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else { throw APIError.badStatus(code) }
        return try JSONDecoder().decode(ContentSearchResponse.self, from: data).result
    }

    static func getNewslettersAfter(newsletter: Newsletter) async throws -> NewslettersResponse {
        guard let stored = try getToken() else {
            throw APIError.notAuthorized
        }
        var components = URLComponents()
        components.scheme = AppConfig.apiProtocol
        if AppConfig.apiHost.contains(":") {
            let parts = AppConfig.apiHost.split(separator: ":").map(String.init)
            guard parts.count == 2 else { fatalError("couldn't split \(AppConfig.apiHost) into host and port") }
            guard let port = parts.last.flatMap(Int.init) else { fatalError("couldn't parse port from \(AppConfig.apiHost)") }
            components.host = String(parts.first!)
            components.port = port
        } else {
            components.host = AppConfig.apiHost
        }
        components.path = newslettersPath
        components.queryItems = [
            URLQueryItem(name: "after_timestamp", value: newsletter.updatedAt),
            URLQueryItem(name: "after_id", value: String(newsletter.id))
        ]
        // the server is interpreting +00 at the end of the timestamp as [space]00, so let's replace that ourselves
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")

        var req = URLRequest(url: components.url!, timeoutInterval: Self.defaultTimeoutInterval)
        req.httpMethod = "GET"
        req.setValue("Bearer \(stored)", forHTTPHeaderField: "Authorization")

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else {
            throw APIError.badStatus(code)
        }

        return try Self.buildDecoder().decode(NewslettersResponse.self, from: data)
    }

    static func getNewslettersBefore(updatedAt: String, id: Int) async throws -> NewslettersResponse {
        guard let stored = try getToken() else {
            throw APIError.notAuthorized
        }
        var components = URLComponents(url: AppConfig.baseURL.appending(path: newslettersPath), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "before_timestamp", value: updatedAt),
            URLQueryItem(name: "before_id", value: String(id))
        ]
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")

        var req = URLRequest(url: components.url!, timeoutInterval: Self.defaultTimeoutInterval)
        req.httpMethod = "GET"
        req.setValue("Bearer \(stored)", forHTTPHeaderField: "Authorization")

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else {
            throw APIError.badStatus(code)
        }

        return try Self.buildDecoder().decode(NewslettersResponse.self, from: data)
    }

    // GET /newsletters/:id/:type
    static func getNewsletterFile(type: APIFileType, id: Int) async throws -> Data {
        guard let stored = try getToken() else {
            throw APIError.notAuthorized
        }
        let url = AppConfig.baseURL.appending(path: newslettersPath).appending(path: "/\(id)/\(type)")
        var req = URLRequest(url: url, timeoutInterval: Self.defaultTimeoutInterval)
        req.httpMethod = "GET"
        req.setValue("Bearer \(stored)", forHTTPHeaderField: "Authorization")

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else {
            throw APIError.badStatus(code)
        }

        return data
    }

    // PUT /newsletters/:id/read
    static func newsletterRead(id: Int) async throws {
        guard let stored = try getToken() else {
            throw APIError.notAuthorized
        }
        let url = AppConfig.baseURL.appending(path: newslettersPath).appending(path: "\(id)")
            .appending(path: readPath)
        var req = URLRequest(url: url, timeoutInterval: Self.defaultTimeoutInterval)
        req.httpMethod = "PUT"
        req.setValue("Bearer \(stored)", forHTTPHeaderField: "Authorization")

        let (_, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else {
            throw APIError.badStatus(code)
        }
    }

    // PUT /newsletters/:id/unread
    static func newsletterUnread(id: Int) async throws {
        guard let stored = try getToken() else {
            throw APIError.notAuthorized
        }
        let url = AppConfig.baseURL.appending(path: newslettersPath).appending(path: "\(id)")
            .appending(path: unreadPath)
        var req = URLRequest(url: url, timeoutInterval: Self.defaultTimeoutInterval)
        req.httpMethod = "PUT"
        req.setValue("Bearer \(stored)", forHTTPHeaderField: "Authorization")

        let (_, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else {
            throw APIError.badStatus(code)
        }
    }

    // DELETE /newsletters/:id
    static func deleteNewsletter(id: Int) async throws {
        guard let stored = try getToken() else {
            throw APIError.notAuthorized
        }
        let url = AppConfig.baseURL.appending(path: newslettersPath).appending(path: "\(id)")
        var req = URLRequest(url: url, timeoutInterval: Self.defaultTimeoutInterval)
        req.httpMethod = "DELETE"
        req.setValue("Bearer \(stored)", forHTTPHeaderField: "Authorization")

        let (_, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else {
            throw APIError.badStatus(code)
        }
    }

    // PUT /newsletters/:id/progress
    static func newsletterProgress(id: Int, progress: String) async throws {
        guard let stored = try getToken() else {
            throw APIError.notAuthorized
        }
        let url = AppConfig.baseURL.appending(path: newslettersPath).appending(path: "\(id)").appending(path: "progress")
        var req = URLRequest(url: url, timeoutInterval: Self.defaultTimeoutInterval)
        req.httpMethod = "PUT"
        req.setValue("Bearer \(stored)", forHTTPHeaderField: "Authorization")
        req.setValue(
            "application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = formURLEncoded([
            "progress": progress
        ]).data(using: .utf8)

        let (_, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else {
            throw APIError.badStatus(code)
        }
    }

    private static func formURLEncoded(_ params: [String: String]) -> String {
        params.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
            return "\(k)=\(v)"
        }
        .joined(separator: "&")
    }

    private static func buildDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let dateString = try container.decode(String.self)
            if let date = formatter.date(from: dateString) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container,
                                                   debugDescription: "Invalid date: \(dateString)")
        }
        return decoder
    }
}
