import SwiftUI
import UserNotifications

struct Guest: Equatable {
    let code: String
    let name: String
    let plusOne: Bool
    var isHost = false
}

enum RSVP: String { case coming, maybe, declined }

enum SongList: String, CaseIterable, Identifiable {
    case early = "Early liste", late = "Sen liste", dj = "DJ set"
    var id: String { rawValue }
    var subtitle: String {
        switch self {
        case .early: return "Middag og mingling, kl. 17–21"
        case .late: return "Allsang og dansegulv, kl. 21–24"
        case .dj: return "Etter midnatt"
        }
    }
}

struct Song: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var artist: String
    var by: String
    var list: SongList?      // nil = waiting for approval
    var rejected = false
}

struct Post: Identifiable {
    let id = UUID()
    var author: String
    var text: String
    var when: String
    var likes: Int
    var liked = false
    var pinned = false
}

struct Memory: Identifiable {
    let id = UUID()
    var year: Int
    var author: String
    var text: String
}

struct HostMessage: Identifiable {
    let id = UUID()
    var from: String
    var text: String
    var kind: String   // "Avmelding" / "Beskjed"
}

enum AppTab: Hashable { case home, songs, memories, wall, last }

/// Prototype store: example data, kept on the phone. A shared backend replaces this later.
@MainActor
final class Store: ObservableObject {
    // Example invite codes. Real codes come from the guest list on the server.
    static let guests: [Guest] = [
        Guest(code: "2404", name: "Kari Nordmann", plusOne: true),
        Guest(code: "1111", name: "Ola Hansen", plusOne: false),
        Guest(code: "5050", name: "Fredrik", plusOne: false, isHost: true)
    ]

    @Published var selectedTab: AppTab = .home
    @Published var guest: Guest?
    @Published var envelopeOpened = false
    @Published var rsvp: RSVP = .coming
    @Published var songs: [Song] = [
        Song(title: "Dreams", artist: "Fleetwood Mac", by: "Mari", list: .early),
        Song(title: "Vår beste dag", artist: "Hellbillies", by: "Anne", list: .early),
        Song(title: "Dancing in the Dark", artist: "Bruce Springsteen", by: "Ola", list: .late),
        Song(title: "Mr. Brightside", artist: "The Killers", by: "Mari", list: .late),
        Song(title: "One More Time", artist: "Daft Punk", by: "Kari", list: .dj),
        Song(title: "Livin' on a Prayer", artist: "Bon Jovi", by: "Tor", list: nil),
        Song(title: "Jolene", artist: "Dolly Parton", by: "Per", list: nil)
    ]
    @Published var posts: [Post] = [
        Post(author: "Fredrik", text: "Taxi fra Lysaker stasjon går 16.30. Si fra her hvis du vil sitte på!", when: "1 t", likes: 9, pinned: true),
        Post(author: "Kari", text: "Noen som vil øve inn en allsang til middagen? Jeg har teksten klar.", when: "10 min", likes: 12),
        Post(author: "Ola", text: "La nettopp ut bilder fra russetiden under 1995. Beklager, Fredrik.", when: "2 t", likes: 21)
    ]
    @Published var memories: [Memory] = [
        Memory(year: 1995, author: "Ola", text: "Russebussen som stoppet i Sverige. Fredrik var den eneste som husket passet."),
        Memory(year: 2003, author: "Mari", text: "Første konsert sammen. Han kjøpte billettene, jeg kjøpte pølsene.")
    ]
    @Published var inbox: [HostMessage] = [
        HostMessage(from: "Per", text: "Gratulerer! Jeg er dessverre i Bergen den helgen, men skåler for deg.", kind: "Avmelding")
    ]

    private let key = "fredrik50.guestCode"

    init() {
        if let code = UserDefaults.standard.string(forKey: key), let g = Self.guests.first(where: { $0.code == code }) {
            guest = g
            envelopeOpened = true
        }
    }

    var isHost: Bool { guest?.isHost ?? false }

    /// Returns true if the code matches a guest. The code is stored so the app opens logged in next time.
    func login(code: String) -> Bool {
        guard let g = Self.guests.first(where: { $0.code == code }) else { return false }
        UserDefaults.standard.set(code, forKey: key)
        guest = g
        return true
    }

    func logout() {
        UserDefaults.standard.removeObject(forKey: key)
        guest = nil
        envelopeOpened = false
        selectedTab = .home
    }

    func suggest(title: String, artist: String) {
        songs.append(Song(title: title, artist: artist, by: guest?.name.components(separatedBy: " ").first ?? "Gjest", list: nil))
    }

    func approve(_ song: Song, to list: SongList?) {
        guard let i = songs.firstIndex(of: song) else { return }
        if let list { songs[i].list = list } else { songs[i].rejected = true }
    }

    func decline(message: String) {
        rsvp = .declined
        inbox.insert(HostMessage(from: guest?.name ?? "Gjest", text: message, kind: "Avmelding"), at: 0)
    }

    func post(_ text: String) {
        posts.insert(Post(author: guest?.name.components(separatedBy: " ").first ?? "Gjest", text: text, when: "nå", likes: 0), at: posts.firstIndex(where: { !$0.pinned }) ?? 0)
    }

    // MARK: Notifications (local in the prototype; push via APNs comes with the backend)
    func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func broadcast(_ text: String, important: Bool) {
        let content = UNMutableNotificationContent()
        content.title = "Beskjed fra Fredrik"
        content.body = text
        content.sound = .default
        if important { content.interruptionLevel = .timeSensitive }
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content,
                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false))
        UNUserNotificationCenter.current().add(req)
        posts.insert(Post(author: "Fredrik", text: text, when: "nå", likes: 0, pinned: true), at: 0)
    }
}
