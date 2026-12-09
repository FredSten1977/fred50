import SwiftUI
import UserNotifications

struct Guest: Codable, Equatable, Identifiable {
    let id: Int
    let name: String
    let plusOne: Bool
    let isHost: Bool
    var rsvp: String
    var code: String?
    var firstName: String { name.components(separatedBy: " ").first ?? name }
}

enum RSVP: String { case coming, maybe, declined }

enum SongList: String, CaseIterable, Identifiable {
    case early, late, dj
    var id: String { rawValue }
    var title: String {
        switch self {
        case .early: return "Early liste"
        case .late: return "Sen liste"
        case .dj: return "DJ set"
        }
    }
    var short: String {
        switch self {
        case .early: return "Early"
        case .late: return "Sen"
        case .dj: return "DJ set"
        }
    }
    var subtitle: String {
        switch self {
        case .early: return "Middag og mingling, kl. 17–21"
        case .late: return "Allsang og dansegulv, kl. 21–24"
        case .dj: return "Etter midnatt"
        }
    }
}

struct Track: Decodable, Identifiable, Equatable {
    let spotifyId: String
    let title: String
    let artist: String
    let album: String
    let imageUrl: String?
    let durationMs: Int
    let url: String
    var id: String { spotifyId }
}

struct Song: Decodable, Identifiable, Equatable {
    let id: Int
    let guestId: Int
    let spotifyId: String
    let title: String
    let artist: String
    let imageUrl: String?
    let status: String
    let list: String?
    let guestName: String?
    var by: String { guestName?.components(separatedBy: " ").first ?? "" }
    var spotifyURL: URL { URL(string: "https://open.spotify.com/track/\(spotifyId)")! }
}

struct SongsResponse: Decodable {
    var lists: [String: [Song]]
    var mine: [Song]
    var pending: [Song]
    static let empty = SongsResponse(lists: [:], mine: [], pending: [])
}

struct Post: Decodable, Identifiable {
    let id: Int
    let guestId: Int
    let text: String
    let mediaUrl: String?
    let mediaType: String?
    var pinned: Bool
    let createdAt: String
    let author: String
    var likes: Int
    var liked: Bool
    let mine: Bool
}

struct Memory: Decodable, Identifiable {
    let id: Int
    let year: Int
    let text: String
    let mediaUrl: String?
    let mediaType: String?
    let author: String
    let mine: Bool
}

struct HostMessage: Decodable, Identifiable {
    let id: Int
    let kind: String
    let text: String
    let isRead: Int
    let createdAt: String
    let guestName: String?
    var kindLabel: String { kind == "decline" ? "Avmelding" : "Melding" }
}

struct Broadcast: Decodable, Identifiable {
    let id: Int
    let title: String
    let body: String
    let createdAt: String
}

enum AppTab: Hashable { case home, songs, memories, wall, last }

/// All data kommer fra backend på Cloudflare. Gjesten forblir innlogget (token lagres på telefonen).
@MainActor
final class Store: ObservableObject {
    @Published var selectedTab: AppTab = .home
    @Published var guest: Guest?
    @Published var envelopeOpened = false
    @Published var songs = SongsResponse.empty
    @Published var posts: [Post] = []
    @Published var memories: [Memory] = []
    @Published var messages: [HostMessage] = []
    @Published var broadcasts: [Broadcast] = []
    @Published var guests: [Guest] = []
    @Published var error: String?

    private let api = API.shared
    private let guestKey = "fredrik50.guest"
    private var pushToken: String?

    init() {
        if api.token != nil, let data = UserDefaults.standard.data(forKey: guestKey),
           let g = try? JSONDecoder().decode(Guest.self, from: data) {
            guest = g
            envelopeOpened = true
            Task { await refreshMe() }
        }
    }

    var isHost: Bool { guest?.isHost ?? false }
    var rsvp: RSVP { RSVP(rawValue: guest?.rsvp ?? "") ?? .coming }

    private func save(_ g: Guest) {
        guest = g
        if let data = try? JSONEncoder().encode(g) { UserDefaults.standard.set(data, forKey: guestKey) }
    }

    /// Kjører en handling og viser feilen i appen hvis den feiler.
    @discardableResult
    func run(_ op: () async throws -> Void) async -> Bool {
        do { try await op(); return true } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    // MARK: Innlogging

    struct LoginResponse: Decodable { let token: String; let guest: Guest }
    struct GuestResponse: Decodable { let guest: Guest }

    /// Sant hvis koden finnes. Token lagres, så appen åpner innlogget neste gang.
    func login(code: String) async throws -> Bool {
        do {
            let r: LoginResponse = try await api.request("POST", "/login", body: ["code": code])
            api.token = r.token
            save(r.guest)
            await enablePush()
            return true
        } catch APIError.server {
            return false
        }
    }

    func refreshMe() async {
        do {
            let r: GuestResponse = try await api.request("GET", "/me")
            save(r.guest)
            await enablePush()
        } catch APIError.status(401), APIError.server("Du må logge inn") {
            logout()
        } catch {}
    }

    func logout() {
        api.token = nil
        UserDefaults.standard.removeObject(forKey: guestKey)
        guest = nil
        envelopeOpened = false
        selectedTab = .home
    }

    // MARK: Svar og meldinger

    func setRSVP(_ value: RSVP, message: String? = nil) async -> Bool {
        await run {
            var body: [String: Any] = ["status": value.rawValue]
            if let message { body["message"] = message }
            let r: GuestResponse = try await api.request("POST", "/rsvp", body: body)
            save(r.guest)
        }
    }

    func sendMessage(_ text: String) async -> Bool {
        await run { _ = try await api.request("POST", "/messages", body: ["text": text], as: OK.self) }
    }

    func loadMessages() async {
        struct R: Decodable { let messages: [HostMessage] }
        await run { messages = (try await api.request("GET", "/messages") as R).messages }
    }

    func markRead(_ m: HostMessage) async {
        _ = try? await api.request("POST", "/messages/\(m.id)/read", as: OK.self)
    }

    // MARK: Låter

    func search(_ q: String) async throws -> [Track] {
        struct R: Decodable { let tracks: [Track] }
        let query = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return (try await api.request("GET", "/spotify/search?q=\(query)") as R).tracks
    }

    func loadSongs() async {
        await run { songs = try await api.request("GET", "/songs") }
    }

    func suggest(_ t: Track) async -> Bool {
        let ok = await run { _ = try await api.request("POST", "/songs", body: ["spotify_id": t.spotifyId], as: OK.self) }
        await loadSongs()
        return ok
    }

    func decide(_ s: Song, list: SongList?) async {
        await run { _ = try await api.request("POST", "/songs/\(s.id)/decision", body: ["list": list?.rawValue ?? NSNull()], as: OK.self) }
        await loadSongs()
    }

    // MARK: Wall og minner

    func loadPosts() async {
        struct R: Decodable { let posts: [Post] }
        await run { posts = (try await api.request("GET", "/posts") as R).posts }
    }

    func post(text: String, media: PickedMedia?) async -> Bool {
        let ok = await run {
            var body: [String: Any] = ["text": text]
            if let media { body["media_key"] = try await api.upload(media).key }
            _ = try await api.request("POST", "/posts", body: body, as: OK.self)
        }
        await loadPosts()
        return ok
    }

    func toggleLike(_ p: Post) async {
        struct R: Decodable { let liked: Bool; let likes: Int }
        guard let i = posts.firstIndex(where: { $0.id == p.id }) else { return }
        if let r: R = try? await api.request("POST", "/posts/\(p.id)/like") {
            posts[i].liked = r.liked
            posts[i].likes = r.likes
        }
    }

    func deletePost(_ p: Post) async {
        await run { _ = try await api.request("DELETE", "/posts/\(p.id)", as: OK.self) }
        await loadPosts()
    }

    func loadMemories() async {
        struct R: Decodable { let memories: [Memory] }
        await run { memories = (try await api.request("GET", "/memories") as R).memories }
    }

    func addMemory(year: Int, text: String, media: PickedMedia?) async -> Bool {
        let ok = await run {
            var body: [String: Any] = ["year": year, "text": text]
            if let media { body["media_key"] = try await api.upload(media).key }
            _ = try await api.request("POST", "/memories", body: body, as: OK.self)
        }
        await loadMemories()
        return ok
    }

    // MARK: Verten

    func loadBroadcasts() async {
        struct R: Decodable { let broadcasts: [Broadcast] }
        await run { broadcasts = (try await api.request("GET", "/broadcasts") as R).broadcasts }
    }

    func broadcast(_ text: String, important: Bool) async -> Bool {
        let ok = await run { _ = try await api.request("POST", "/broadcasts", body: ["body": text, "important": important], as: OK.self) }
        await loadBroadcasts()
        return ok
    }

    func loadGuests() async {
        struct R: Decodable { let guests: [Guest] }
        await run { guests = (try await api.request("GET", "/guests") as R).guests }
    }

    func addGuest(name: String, plusOne: Bool) async -> Guest? {
        var created: Guest?
        await run {
            let r: GuestResponse = try await api.request("POST", "/guests", body: ["name": name, "plus_one": plusOne])
            created = r.guest
        }
        await loadGuests()
        return created
    }

    // MARK: Push

    func enablePush() async {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if granted { UIApplication.shared.registerForRemoteNotifications() }
    }

    func registerDevice(token: Data) async {
        let hex = token.map { String(format: "%02x", $0) }.joined()
        pushToken = hex
        guard api.token != nil else { return }
        #if DEBUG
        let env = "sandbox"
        #else
        let env = "production"
        #endif
        _ = try? await api.request("POST", "/devices", body: ["token": hex, "environment": env], as: OK.self)
    }
}
