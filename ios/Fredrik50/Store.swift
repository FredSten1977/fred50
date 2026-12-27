import SwiftUI
import UserNotifications

struct Guest: Codable, Equatable, Identifiable {
    let id: Int
    let name: String
    let plusOne: Bool
    let isHost: Bool
    var rsvp: String
    var code: String?
    var isToastmaster: Bool?
    /// Fredriks 2–3 setninger om gjesten (vises i gjestelisten). Valgfri, så appen tåler eldre backend.
    var bio: String?
    /// Profilbildet gjesten har lastet opp selv (/media/…). nil = initialer.
    var photoUrl: String?
    var firstName: String { name.components(separatedBy: " ").first ?? name }
}

enum RSVP: String { case coming, declined }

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
    /// Forfatterens profilbilde. Valgfri, så appen tåler en backend uten profilbilder.
    var authorPhotoUrl: String?
    var likes: Int
    var liked: Bool
    let mine: Bool
    /// Valgfri, så appen tåler en backend uten kommentarer.
    var comments: [PostComment]?
}

struct PostComment: Decodable, Identifiable {
    let id: Int
    let postId: Int
    let text: String
    let createdAt: String
    let author: String
    var authorPhotoUrl: String?
    let mine: Bool
    /// Verten kan slette alle kommentarer, gjester bare sine egne.
    let canDelete: Bool
}

struct Memory: Decodable, Identifiable {
    let id: Int
    let year: Int?          // nil = uten årstall, vises bare under «Alle»
    let text: String
    let mediaUrl: String?
    let mediaType: String?
    let author: String
    var authorPhotoUrl: String?
    let mine: Bool
}

struct HostMessage: Decodable, Identifiable {
    let id: Int
    let kind: String
    let text: String
    let isRead: Int
    let createdAt: String
    let guestName: String?
    /// Svaret fra verten (nil til han har svart).
    let reply: String?
    let repliedAt: String?
    let replyRead: Int?
    var kindLabel: String { kind == "decline" ? "Avmelding" : "Melding" }
    var hasUnseenReply: Bool { reply != nil && replyRead == 0 }
}

struct Broadcast: Decodable, Identifiable {
    let id: Int
    let title: String
    let body: String
    let createdAt: String
}

enum AppTab: Hashable { case home, songs, memories, wall, golf, last }

/// All data kommer fra backend på Cloudflare. Gjesten forblir innlogget (token lagres på telefonen).
@MainActor
final class Store: ObservableObject {
    @Published var selectedTab: AppTab = .home
    /// Settes når gjesten trykker på et push-varsel med svar fra Fredrik.
    @Published var openMessages = false
    @Published var guest: Guest?
    @Published var envelopeOpened = false
    @Published var songs = SongsResponse.empty
    @Published var posts: [Post] = []
    @Published var memories: [Memory] = []
    @Published var messages: [HostMessage] = []
    @Published var broadcasts: [Broadcast] = []
    @Published var guests: [Guest] = []
    /// Gjestelisten alle ser (uten koder og uten de som har meldt seg av).
    @Published var guestList: [Guest] = []
    @Published var speeches: SpeechState?
    /// Hilsenboken (bare verten får den fra serveren).
    @Published var greetings: [Greeting] = []
    /// Golf-repair: bare satt for inviterte gjester (serveren svarer 404 for alle andre).
    @Published var golf: GolfState?
    /// Vertens oversikt over golf-repair.
    @Published var golfAdmin: GolfAdmin?
    /// «Meld inn skade»: bildene laget sender inn på festkvelden. Bare for verten og de som har sagt ja.
    @Published var golfInjuries: GolfInjuries?
    /// Serverens klokke minus telefonens, så nedtellingen stemmer selv om klokkene er litt ulike.
    @Published var clockOffset: TimeInterval = 0
    @Published var error: String?
    /// Sant når gjesten har sagt nei til varsler. Da vises et kort på Hjem med vei til Innstillinger.
    @Published var notificationsDenied = false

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
    var isToastmaster: Bool { guest?.isToastmaster ?? false }
    /// nil når gjesten ikke har svart ennå (også gamle «kanskje»-svar), så ingen knapp er valgt.
    var rsvp: RSVP? { RSVP(rawValue: guest?.rsvp ?? "") }

    private func save(_ g: Guest) {
        guest = g
        if let data = try? JSONEncoder().encode(g) { UserDefaults.standard.set(data, forKey: guestKey) }
    }

    /// Kjører en handling og viser feilen i appen hvis den feiler.
    /// Avbrutte kall (fanebytte, ny oppdatering) er ingen ekte feil og vises ikke.
    @discardableResult
    func run(_ op: () async throws -> Void) async -> Bool {
        do { try await op(); return true } catch {
            if !error.isCancellation { self.error = error.localizedDescription }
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
            await loadGolf()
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
            await loadGolf()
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
        greetings = []
        golf = nil
        golfAdmin = nil
        golfInjuries = nil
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

    /// Verten svarer på en melding. Gjesten får svaret som push.
    func reply(to m: HostMessage, _ text: String) async -> Bool {
        let ok = await run { _ = try await api.request("POST", "/messages/\(m.id)/reply", body: ["text": text], as: OK.self) }
        await loadMessages()
        return ok
    }

    /// Antall svar fra Fredrik som gjesten ikke har sett.
    var unseenReplies: Int { isHost ? 0 : messages.filter(\.hasUnseenReply).count }

    /// Gjesten har åpnet meldingene sine og sett svarene.
    func markRepliesSeen() async {
        guard unseenReplies > 0 else { return }
        _ = try? await api.request("POST", "/messages/replies/seen", as: OK.self)
        await loadMessages()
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

    func comment(on p: Post, text: String) async -> Bool {
        struct R: Decodable { let comment: PostComment }
        var made: PostComment?
        let ok = await run { made = (try await api.request("POST", "/posts/\(p.id)/comments", body: ["text": text]) as R).comment }
        if let made, let i = posts.firstIndex(where: { $0.id == p.id }) {
            posts[i].comments = (posts[i].comments ?? []) + [made]
        }
        return ok
    }

    func deleteComment(_ c: PostComment) async {
        let ok = await run { _ = try await api.request("DELETE", "/comments/\(c.id)", as: OK.self) }
        if ok, let i = posts.firstIndex(where: { $0.id == c.postId }) {
            posts[i].comments?.removeAll { $0.id == c.id }
        }
    }

    func deletePost(_ p: Post) async {
        await run { _ = try await api.request("DELETE", "/posts/\(p.id)", as: OK.self) }
        await loadPosts()
    }

    func deleteMemory(_ m: Memory) async {
        await run { _ = try await api.request("DELETE", "/memories/\(m.id)", as: OK.self) }
        await loadMemories()
    }

    func loadMemories() async {
        struct R: Decodable { let memories: [Memory] }
        await run { memories = (try await api.request("GET", "/memories") as R).memories }
    }

    func addMemory(year: Int?, text: String, media: PickedMedia?) async -> Bool {
        let ok = await run {
            var body: [String: Any] = ["year": year ?? NSNull(), "text": text]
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

    /// Verten retter navnet på en gjest. Koden er den samme, så gjesten er fortsatt logget inn.
    func renameGuest(_ g: Guest, to name: String) async -> Bool {
        let ok = await run { _ = try await api.request("POST", "/guests/\(g.id)/name", body: ["name": name], as: GuestResponse.self) }
        if ok {
            await loadGuests()
            if g.id == guest?.id { await refreshMe() }
        }
        return ok
    }

    // MARK: Gjestelisten

    func loadGuestList() async {
        struct R: Decodable { let guests: [Guest] }
        await run { guestList = (try await api.request("GET", "/guestlist") as R).guests }
    }

    /// Verten skriver eller endrer beskrivelsen av en gjest. Tom tekst fjerner den.
    func setBio(_ g: Guest, _ bio: String) async -> Bool {
        let ok = await run { _ = try await api.request("POST", "/guests/\(g.id)/bio", body: ["bio": bio], as: GuestResponse.self) }
        if ok { await loadGuestList() }
        return ok
    }

    // MARK: Profilbilde

    /// Laster opp bildet og setter det som gjestens profilbilde (det gamle slettes på serveren).
    func setPhoto(_ media: PickedMedia) async -> Bool {
        let ok = await run {
            let key = try await api.upload(media).key
            let r: GuestResponse = try await api.request("POST", "/me/photo", body: ["media_key": key])
            save(r.guest)
        }
        if ok { await refreshAfterPhotoChange() }
        return ok
    }

    func removePhoto() async {
        let ok = await run {
            let r: GuestResponse = try await api.request("DELETE", "/me/photo")
            save(r.guest)
        }
        if ok { await refreshAfterPhotoChange() }
    }

    /// Verten laster opp et profilbilde for en gjest som ikke har gjort det selv.
    func setPhoto(_ media: PickedMedia, for g: Guest) async -> Bool {
        let ok = await run {
            let key = try await api.upload(media).key
            _ = try await api.request("POST", "/guests/\(g.id)/photo", body: ["media_key": key], as: GuestResponse.self)
        }
        if ok { await refreshAfterPhotoChange() }
        return ok
    }

    /// Verten fjerner profilbildet til en gjest.
    func removePhoto(for g: Guest) async {
        let ok = await run { _ = try await api.request("DELETE", "/guests/\(g.id)/photo", as: GuestResponse.self) }
        if ok { await refreshAfterPhotoChange() }
    }

    /// Bildet vises i gjestelisten og ved navnet i Wall, så de lastes på nytt.
    private func refreshAfterPhotoChange() async {
        await loadGuestList()
        await loadPosts()
    }

    // MARK: Hold en tale

    func loadSpeeches() async {
        do { apply(try await api.request("GET", "/speeches")) } catch {}
    }

    private func apply(_ s: SpeechState) {
        speeches = s
        if let server = ISO8601DateFormatter().date(from: s.now) { clockOffset = server.timeIntervalSinceNow }
    }

    /// Kaller et tale-endepunkt som svarer med hele tilstanden.
    @discardableResult
    private func speechCall(_ method: String, _ path: String, body: [String: Any]? = nil) async -> Bool {
        await run { apply(try await api.request(method, path, body: body)) }
    }

    func signUpSpeech(coSpeakers: String, relation: String, avNeeds: Bool, avDetails: String, part: SpeechPart, note: String) async -> Bool {
        await speechCall("POST", "/speeches", body: [
            "co_speakers": coSpeakers, "relation": relation, "av_needs": avNeeds, "av_details": avNeeds ? avDetails : "",
            "part": part.rawValue, "note": note,
        ])
    }

    func withdrawSpeech(_ id: Int) async { _ = await speechCall("DELETE", "/speeches/\(id)") }

    func decideSpeech(_ id: Int, approve: Bool, reply: String = "") async {
        _ = await speechCall("POST", "/speeches/\(id)/decision", body: ["approve": approve, "reply": reply])
    }

    func setSpeechMinutes(_ id: Int, _ minutes: Int) async {
        _ = await speechCall("POST", "/speeches/\(id)/edit", body: ["minutes": minutes])
    }

    func moveSpeech(_ id: Int, by offset: Int) async {
        guard var ids = speeches?.program.map(\.id), let i = ids.firstIndex(of: id) else { return }
        let j = i + offset
        guard ids.indices.contains(j) else { return }
        ids.swapAt(i, j)
        _ = await speechCall("POST", "/speeches/order", body: ["ids": ids])
    }

    func nextSpeech() async { _ = await speechCall("POST", "/speeches/next") }
    func stopSpeech() async { _ = await speechCall("POST", "/speeches/stop") }
    func resetSpeeches() async { _ = await speechCall("POST", "/speeches/reset") }

    func setToastmaster(_ g: Guest, on: Bool) async {
        await run { _ = try await api.request("POST", "/guests/\(g.id)/toastmaster", body: ["on": on], as: OK.self) }
        await loadGuests()
        await loadSpeeches()
    }

    // MARK: Push

    /// Spør om lov til varsler første gang, og registrerer iPhonen hos serveren hver gang
    /// appen åpnes eller kommer tilbake i forgrunnen. Slik fanges også gjester som har slått
    /// på varsler i Innstillinger etterpå, eller som har fått nytt token.
    func enablePush() async {
        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            status = await center.notificationSettings().authorizationStatus
        }
        notificationsDenied = status == .denied
        switch status {
        case .authorized, .provisional, .ephemeral:
            UIApplication.shared.registerForRemoteNotifications()
        default: break
        }
    }

    /// Åpner appens varslingsinnstillinger (eller appens side i Innstillinger på eldre iOS).
    func openNotificationSettings() {
        let urlString: String
        if #available(iOS 17.4, *) {
            urlString = UIApplication.openNotificationSettingsURLString
        } else {
            urlString = UIApplication.openSettingsURLString
        }
        if let url = URL(string: urlString) { UIApplication.shared.open(url) }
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
