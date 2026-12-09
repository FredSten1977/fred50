import SwiftUI

struct MemoriesView: View {
    @EnvironmentObject var store: Store
    @State private var year = 1995
    @State private var adding = false
    @State private var newText = ""
    let years = [1977, 1985, 1995, 2003, 2016, 2027]

    var body: some View {
        Screen(title: "Minner") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(years, id: \.self) { y in
                        Button(String(y)) { year = y }
                            .font(Theme.title(15)).padding(.horizontal, 14).frame(minHeight: 40)
                            .background(year == y ? Theme.ink : Theme.card)
                            .foregroundStyle(year == y ? Theme.cream : Theme.ink)
                            .overlay(Rectangle().stroke(Theme.line))
                    }
                }
            }
            let items = store.memories.filter { $0.year == year }
            if items.isEmpty {
                Text("Ingen minner fra \(String(year)) ennå. Bli den første!").font(.system(size: 15)).foregroundStyle(Theme.muted).card()
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { i, m in
                VStack(alignment: .leading, spacing: 8) {
                    ZStack(alignment: .topLeading) {
                        PhotoTile(seed: i + 1).frame(height: 200)
                        Text(String(m.year)).font(Theme.title(40)).foregroundStyle(Theme.cream).padding(12)
                    }
                    Text(m.text).font(.system(size: 16))
                    Text(m.author).font(.system(size: 13)).foregroundStyle(Theme.muted)
                }.card()
            }
            if adding {
                VStack(spacing: 8) {
                    Text("Bildeopplasting kommer i neste versjon. Skriv minnet ditt her:").font(.caption).foregroundStyle(Theme.muted)
                    TextField("Hva husker du fra \(String(year))?", text: $newText, axis: .vertical).lineLimit(3...6)
                        .padding(10).background(Color.white).overlay(Rectangle().stroke(Theme.line))
                    Button("Legg til") {
                        store.memories.append(Memory(year: year, author: store.guest?.name ?? "", text: newText))
                        newText = ""; adding = false
                    }.buttonStyle(PrimaryButton()).disabled(newText.isEmpty)
                }
            } else {
                Button("Legg til bilde og tekst fra \(String(year))") { adding = true }.buttonStyle(PrimaryButton(color: Theme.red))
            }
        }
    }
}

struct WallView: View {
    @EnvironmentObject var store: Store
    @State private var text = ""
    var body: some View {
        VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Heading(text: "Wallen")
                        ForEach($store.posts) { $p in
                            VStack(alignment: .leading, spacing: 6) {
                                if p.pinned { Text("Festet av Fredrik").font(.system(size: 12, weight: .semibold)).foregroundStyle(p.pinned ? Theme.cream.opacity(0.8) : Theme.red) }
                                Text("\(p.author) · \(p.when)").font(.system(size: 13, weight: .semibold)).opacity(0.8)
                                Text(p.text).font(.system(size: 15))
                                Button { p.liked.toggle(); p.likes += p.liked ? 1 : -1 } label: {
                                    Label("\(p.likes)", systemImage: p.liked ? "heart.fill" : "heart").font(.system(size: 13, weight: .semibold))
                                }
                                .foregroundStyle(p.pinned ? Theme.cream : Theme.red)
                            }
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundStyle(p.pinned ? Theme.cream : Theme.ink)
                            .background(p.pinned ? Theme.ink : Theme.card)
                            .overlay(Rectangle().stroke(Theme.line))
                        }
                    }.padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
                HStack {
                    TextField("Skriv til alle …", text: $text).padding(12).background(Color.white).overlay(Rectangle().stroke(Theme.line))
                    Button { store.post(text); text = ""; hideKeyboard() } label: {
                        Image(systemName: "arrow.up").frame(width: 44, height: 44).background(Theme.red).foregroundStyle(Theme.cream)
                    }.disabled(text.isEmpty).accessibilityLabel("Send")
                }
                .padding(12).background(Theme.card)
            }
            .background(Theme.cream.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
    }
}

struct InfoView: View {
    var body: some View {
        Screen(title: "Lørdag 24. april") {
            Text("Kl. 17.00 · Møllefossen Café\nLilleakerveien 2 E, 0283 Oslo").font(.system(size: 15)).foregroundStyle(Theme.muted)
            Link(destination: URL(string: "https://maps.apple.com/?q=M%C3%B8llefossen%20Caf%C3%A9&address=Lilleakerveien%202E,%200283%20Oslo")!) {
                Label("Vis veien i Kart", systemImage: "map").frame(maxWidth: .infinity)
            }.buttonStyle(PrimaryButton())
            HStack(spacing: 14) {
                Text("4").font(Theme.title(40)).foregroundStyle(Theme.red).frame(width: 50)
                VStack(alignment: .leading) {
                    Text("Din plass, avsløres kl. 17").font(.system(size: 13)).foregroundStyle(Theme.muted)
                    Text("Bord 4, ved vinduet").font(.system(size: 16, weight: .semibold))
                }
            }.card()
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                tile("Engangskamera", "27 bilder hver. Fremkalles søndag kl. 12.")
                tile("Hold en tale", "Meld deg på en tidsluke hos toastmaster.")
                tile("Tidskapsel", "Skriv et brev Fredrik åpner når han fyller 60.")
                tile("Kom deg hjem", "Del taxi med andre som skal samme vei.")
            }
            Text("Disse fire kommer i en senere versjon.").font(.caption).foregroundStyle(Theme.muted)
        }
    }
    private func tile(_ h: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(h).font(.system(size: 15, weight: .semibold))
            Text(b).font(.system(size: 13)).foregroundStyle(Theme.muted)
        }.frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading).card()
    }
}
