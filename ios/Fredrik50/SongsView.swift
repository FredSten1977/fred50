import SwiftUI

struct SongsView: View {
    @EnvironmentObject var store: Store
    @State private var list: SongList = .late
    @State private var title = ""
    @State private var artist = ""
    @State private var sent = false

    var body: some View {
        Screen(title: "Festlista") {
            Text("Foreslå én sang om gangen. Fredrik godkjenner og velger hvilken liste den passer i.")
                .font(.system(size: 15)).foregroundStyle(Theme.muted)
            VStack(spacing: 8) {
                TextField("Sang", text: $title).padding(12).background(Color.white).overlay(Rectangle().stroke(Theme.line))
                TextField("Artist", text: $artist).padding(12).background(Color.white).overlay(Rectangle().stroke(Theme.line))
                Text("Kun enkeltsanger. Album og spillelister kan ikke foreslås.").font(.caption).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Send forslag til Fredrik") {
                    store.suggest(title: title, artist: artist); title = ""; artist = ""; sent = true
                }
                .buttonStyle(PrimaryButton())
                .disabled(title.isEmpty || artist.isEmpty).opacity(title.isEmpty || artist.isEmpty ? 0.5 : 1)
            }
            ForEach(store.songs.filter { $0.list == nil && !$0.rejected && $0.by == myName }) { s in
                HStack(spacing: 12) {
                    Image(systemName: "clock").foregroundStyle(Theme.red)
                    VStack(alignment: .leading) {
                        Text("Ditt forslag: \(s.title), \(s.artist)").font(.system(size: 15, weight: .semibold))
                        Text("Venter på Fredriks godkjenning").font(.system(size: 13)).foregroundStyle(Theme.muted)
                    }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(Rectangle().stroke(Theme.sand, style: StrokeStyle(lineWidth: 1, dash: [4])))
            }
            HStack(spacing: 0) {
                ForEach(SongList.allCases) { l in
                    Button(l.rawValue) { list = l }
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(list == l ? Theme.ink : .clear)
                        .foregroundStyle(list == l ? Theme.cream : Theme.ink)
                }
            }
            .overlay(Rectangle().stroke(Theme.ink))
            HStack {
                Text(list.subtitle).font(.system(size: 13)).foregroundStyle(Theme.muted)
                Spacer()
                Link("Åpne i Spotify", destination: list.spotifyURL).font(.system(size: 13, weight: .semibold))
            }
            ForEach(Array(store.songs.filter { $0.list == list }.enumerated()), id: \.element.id) { i, s in
                SongRow(song: s, seed: i)
            }
        }
    }

    private var myName: String { store.guest?.name.components(separatedBy: " ").first ?? "" }
}

struct SongRow: View {
    let song: Song
    var seed: Int
    var body: some View {
        HStack(spacing: 12) {
            PhotoTile(seed: seed).frame(width: 44, height: 44)
            VStack(alignment: .leading) {
                Text(song.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text("\(song.artist) · ønsket av \(song.by)").font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
            Spacer()
        }
        .padding(8).background(Theme.card).overlay(Rectangle().stroke(Theme.line))
    }
}
