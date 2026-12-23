import Foundation

extension SongList {
    /// Fredrik's playlists in Spotify. Approved songs are added here (via the Spotify Web API once the backend is in place).
    var spotifyURL: URL {
        switch self {
        case .early: return URL(string: "https://open.spotify.com/playlist/6XAdE8Ar93M129mgEzJfVp")!  // Fred50 Rolig
        case .late: return URL(string: "https://open.spotify.com/playlist/5Ejcjv1g4rhinejXI1grNs")!   // Fred50 fest
        case .dj: return URL(string: "https://open.spotify.com/playlist/7bseuB2jDFZwudh2sJ1g0r")!     // Fred50 set
        }
    }
}
