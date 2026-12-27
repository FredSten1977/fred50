import SwiftUI

struct SongsView: View {
    @EnvironmentObject var store: Store
    @State private var list: SongList = .late
    @State private var query = ""
    @State private var results: [Track] = []
    @State private var searching = false
    @State private var sentTitle: String?
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        Screen(title: "Festlista", eyebrow: "Ønsk deg en sang") {
            Text("Søk opp én låt i Spotify og send den til Fredrik. Han godkjenner og velger hvilken liste den passer i.")
                .font(.system(size: 15)).foregroundStyle(Theme.muted)

            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                TextField("Søk etter låt eller artist", text: $query, prompt: fieldPrompt("Søk etter låt eller artist"))
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if searching { ProgressView() }
                if !query.isEmpty {
                    Button { query = ""; results = [] } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }
                }
            }
            .field()
            .shadow(color: Theme.ink.opacity(0.12), radius: 6, y: 4)
            .onChange(of: query) { search() }

            if let sentTitle {
                Label("«\(sentTitle)» er sendt til Fredrik", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
            }

            ForEach(results) { t in
                TrackRow(imageURL: t.imageUrl, title: t.title, subtitle: "\(t.artist) · \(t.album)") {
                    Button("Foreslå") {
                        Task {
                            if await store.suggest(t) {
                                sentTitle = t.title; query = ""; results = []; hideKeyboard()
                            }
                        }
                    }
                    .buttonStyle(ChipButton(on: true, minHeight: 36))
                }
            }

            let waiting = store.songs.mine.filter { $0.status == "pending" }
            ForEach(waiting) { s in
                HStack(spacing: 12) {
                    Image(systemName: "clock").foregroundStyle(Theme.red)
                    VStack(alignment: .leading) {
                        Text("Ditt forslag: \(s.title), \(s.artist)").font(.system(size: 15, weight: .semibold))
                        Text("Venter på Fredriks godkjenning").font(.system(size: 13)).foregroundStyle(Theme.muted)
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.paper.opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Theme.sand, style: StrokeStyle(lineWidth: 1.5, dash: [5])))
            }

            SlidingPicker(options: SongList.allCases.map { ($0.title, $0) }, selection: $list)
                .padding(.top, 4)
            HStack {
                Text(list.subtitle).font(.system(size: 13)).foregroundStyle(Theme.muted)
                Spacer()
                Link("Åpne i Spotify", destination: list.spotifyURL).font(.system(size: 13, weight: .semibold))
            }
            let songs = store.songs.lists[list.rawValue] ?? []
            if songs.isEmpty {
                Text("Ingen låter her ennå.").font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            ForEach(songs) { s in SongRow(song: s) }
        }
        .task { await store.loadSongs() }
        .refreshable { await store.loadSongs() }
    }

    /// Søker litt etter at gjesten har sluttet å skrive.
    private func search() {
        searchTask?.cancel()
        sentTitle = nil
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { results = []; return }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            if Task.isCancelled { return }
            searching = true
            defer { searching = false }
            do {
                let r = try await store.search(q)
                if !Task.isCancelled { results = r }
            } catch {
                if !Task.isCancelled, !error.isCancellation { store.error = error.localizedDescription }
            }
        }
    }
}

struct TrackRow<Trailing: View>: View {
    let imageURL: String?
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: imageURL.flatMap(URL.init(string:))) { img in
                img.resizable().scaledToFill()
            } placeholder: { Theme.line }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            trailing
        }
        .bevelCard(padding: 10, radius: 16)
    }
}

struct SongRow: View {
    let song: Song
    @State private var listening = false
    var body: some View {
        TrackRow(imageURL: song.imageUrl, title: song.title, subtitle: "\(song.artist) · ønsket av \(song.by)") {
            Button { listening = true } label: { Image(systemName: "play.circle").font(.title2) }
                .accessibilityLabel("Lytt på \(song.title)")
        }
        .sheet(isPresented: $listening) {
            SpotifyPreviewSheet(spotifyId: song.spotifyId, title: song.title, artist: song.artist)
        }
    }
}
