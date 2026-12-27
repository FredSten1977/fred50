import Foundation

/// Klient mot backend på Cloudflare (backend/ i repoet).
enum APIError: LocalizedError {
    case server(String)
    case status(Int)
    var errorDescription: String? {
        switch self {
        case .server(let m): return m
        case .status(let s): return "Noe gikk galt (\(s)). Prøv igjen."
        }
    }
}

struct OK: Decodable {}

extension Error {
    /// Sant når et kall ble avbrutt av appen selv, for eksempel fordi gjesten byttet fane
    /// mens Hjem lastet, eller fordi en ny oppdatering erstattet den forrige. Det er ingen
    /// ekte feil, så den skal ikke vises for gjesten (iOS kaller den bare «avbrutt»).
    var isCancellation: Bool {
        if self is CancellationError { return true }
        if let u = self as? URLError, u.code == .cancelled { return true }
        let ns = self as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }
}

final class API {
    static let shared = API()
    static let baseURL = "https://fred50-api.pintoholding.workers.dev"

    private let tokenKey = "fredrik50.token"
    var token: String? {
        get { UserDefaults.standard.string(forKey: tokenKey) }
        set { UserDefaults.standard.set(newValue, forKey: tokenKey) }
    }

    let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    /// Full adresse for en sti fra serveren, f.eks. /media/abc.jpg.
    func url(_ path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if path.hasPrefix("http") { return URL(string: path) }
        return URL(string: Self.baseURL + path)
    }

    func request<T: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil, as type: T.Type = T.self) async throws -> T {
        var req = URLRequest(url: URL(string: Self.baseURL + path)!)
        req.httpMethod = method
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        req.setValue(String(appBuildNumber), forHTTPHeaderField: "X-App-Build")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return try await send(req)
    }

    /// Rå svar fra serveren (f.eks. HTML eller JSON som skal lagres som fil).
    func data(_ path: String) async throws -> Data {
        var req = URLRequest(url: URL(string: Self.baseURL + path)!)
        req.timeoutInterval = 120
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        req.setValue(String(appBuildNumber), forHTTPHeaderField: "X-App-Build")
        let (data, res) = try await URLSession.shared.data(for: req)
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if let e = try? JSONDecoder().decode([String: String].self, from: data), let m = e["error"] { throw APIError.server(m) }
            throw APIError.status(status)
        }
        return data
    }

    /// Laster opp et bilde eller en video og gir nøkkelen tilbake.
    func upload(_ media: PickedMedia) async throws -> UploadedMedia {
        var req = URLRequest(url: URL(string: Self.baseURL + "/media")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        req.setValue(String(appBuildNumber), forHTTPHeaderField: "X-App-Build")
        req.setValue(media.contentType, forHTTPHeaderField: "Content-Type")
        // Til minnefilmen: når det ble tatt, og hvor lang videoen er.
        if let taken = media.takenAt { req.setValue(ISO8601DateFormatter().string(from: taken), forHTTPHeaderField: "X-Taken-At") }
        if let d = media.duration { req.setValue(String(format: "%.1f", d), forHTTPHeaderField: "X-Duration") }
        req.httpBody = media.data
        return try await send(req)
    }

    private func send<T: Decodable>(_ req: URLRequest) async throws -> T {
        let (data, res) = try await URLSession.shared.data(for: req)
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if let e = try? JSONDecoder().decode([String: String].self, from: data), let m = e["error"] { throw APIError.server(m) }
            throw APIError.status(status)
        }
        return try decoder.decode(T.self, from: data)
    }
}

struct UploadedMedia: Decodable {
    let key: String
    let kind: String
}

/// «for 5 min siden» fra en ISO-dato fra serveren.
func relativeTime(_ iso: String) -> String {
    let f = ISO8601DateFormatter()
    guard let d = f.date(from: iso) else { return "" }
    let r = RelativeDateTimeFormatter()
    r.locale = Locale(identifier: "nb_NO")
    r.unitsStyle = .short
    return r.localizedString(for: d, relativeTo: Date())
}
