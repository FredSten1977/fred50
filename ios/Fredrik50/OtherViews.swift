import SwiftUI

struct MemoriesView: View {
    @EnvironmentObject var store: Store
    @State private var filter: Int?          // nil = alle år
    @State private var adding = false
    @State private var year: Int? = 1995   // nil = uten årstall
    @State private var newText = ""
    @State private var media: PickedMedia?
    @State private var saving = false
    @State private var confirmDelete: Memory?
    let allYears = Array((1976...2027).reversed())

    var body: some View {
        Screen(title: "Minner", eyebrow: "50 år med Fredrik") {
            Text("Bilder, videoer og historier fra Fredriks 50 år. Velg året minnet er fra, eller «Uten årstall» hvis du ikke husker.")
                .font(.system(size: 15)).foregroundStyle(Theme.muted)

            if adding {
                VStack(alignment: .leading, spacing: 10) {
                    Text("NYTT MINNE").font(Theme.title(18)).tracking(1)
                    Picker("År", selection: $year) {
                        Text("Uten årstall").tag(Int?.none)
                        ForEach(allYears, id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                    }
                    .pickerStyle(.wheel).frame(height: 110)
                    MediaPickerField(media: $media)
                    TextField("Minne", text: $newText, prompt: fieldPrompt(year.map { "Hva husker du fra \(String($0))?" } ?? "Hva husker du?"), axis: .vertical).lineLimit(3...6)
                        .field(padding: 10)
                    HStack {
                        Button(saving ? (media?.isVideo == true ? "Laster opp video …" : "Lagrer …") : "Legg til") {
                            saving = true
                            Task {
                                if await store.addMemory(year: year, text: newText, media: media) {
                                    newText = ""; media = nil; adding = false; filter = year; hideKeyboard()  // uten årstall → «Alle»
                                }
                                saving = false
                            }
                        }
                        .buttonStyle(PrimaryButton())
                        .disabled(saving || (newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && media == nil))
                        Button("Avbryt") { adding = false }.buttonStyle(OutlineButton())
                    }
                    MemoryBookNotice()
                }.card()
            } else {
                Button("Legg til bilde, video og tekst") { adding = true }.buttonStyle(PrimaryButton(color: Theme.red))
            }

            let years = Array(Set(store.memories.compactMap(\.year))).sorted()
            if !years.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("Alle", on: filter == nil) { filter = nil }
                        ForEach(years, id: \.self) { y in chip(String(y), on: filter == y) { filter = y } }
                    }
                    .padding(.vertical, 6).padding(.horizontal, 2)
                }
            }
            let items = store.memories.filter { filter == nil || $0.year == filter }
            if items.isEmpty && !adding {
                Text("Ingen minner ennå. Bli den første!").font(.system(size: 15)).foregroundStyle(Theme.muted).card()
            }
            ForEach(items) { m in
                VStack(alignment: .leading, spacing: 8) {
                    ZStack(alignment: .topLeading) {
                        Group {
                            if m.mediaUrl != nil {
                                RemoteMedia(path: m.mediaUrl, type: m.mediaType, height: 220, zoomable: true)
                            } else {
                                PhotoTile(seed: m.year ?? m.id).frame(height: 90)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        if let y = m.year {
                            Text(String(y)).font(Theme.title(40)).foregroundStyle(Theme.cream).shadow(radius: 4).padding(12)
                                .allowsHitTesting(false)  // så avspillingsknappene på video kan trykkes
                        }
                    }
                    if store.isHost, let path = m.mediaUrl {
                        OriginalDownloadButton(path: path, isVideo: m.mediaType == "video")
                    }
                    if !m.text.isEmpty { Text(m.text).font(.system(size: 16)) }
                    HStack {
                        GuestAvatar(name: m.author, photoUrl: m.authorPhotoUrl, size: 24)
                        Text(m.author).font(.system(size: 13)).foregroundStyle(Theme.muted)
                        Spacer()
                        if m.mine || store.isHost {
                            Menu {
                                Button("Slett", systemImage: "trash", role: .destructive) { confirmDelete = m }
                            } label: { Image(systemName: "ellipsis").padding(6) }
                            .foregroundStyle(Theme.red)
                            .accessibilityLabel("Mer")
                        }
                    }
                }.card()
            }
        }
        .confirmationDialog("Slette minnet?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible, presenting: confirmDelete) { m in
            Button("Slett", role: .destructive) { Task { await store.deleteMemory(m) } }
            Button("Avbryt", role: .cancel) {}
        } message: { m in
            Text(deleteMessage(media: m.mediaType, mine: m.mine, author: m.author))
        }
        .task { await store.loadMemories() }
        .refreshable { await store.loadMemories() }
    }

    private func chip(_ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .buttonStyle(ChipButton(on: on))
    }
}

struct WallView: View {
    @EnvironmentObject var store: Store
    @State private var text = ""
    @State private var media: PickedMedia?
    @State private var sending = false
    @State private var attaching = false
    @State private var confirmDelete: Post?
    @State private var confirmDeleteComment: PostComment?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ScreenHeader(title: "Wallen", eyebrow: "Hils på de andre")
                    MemoryBookNotice()
                    if store.posts.isEmpty {
                        Text("Ingen innlegg ennå. Si hei til de andre gjestene!").font(.system(size: 15)).foregroundStyle(Theme.muted)
                    }
                    ForEach(store.posts) { p in
                        VStack(alignment: .leading, spacing: 6) {
                            if p.pinned { Text("Festet av Fredrik").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.cream.opacity(0.8)) }
                            HStack(spacing: 8) {
                                GuestAvatar(name: p.author, photoUrl: p.authorPhotoUrl, size: 32)
                                Text("\(p.author) · \(relativeTime(p.createdAt))").font(.system(size: 13, weight: .semibold)).opacity(0.8)
                            }
                            if p.mediaUrl != nil {
                                RemoteMedia(path: p.mediaUrl, type: p.mediaType, zoomable: true)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            if !p.text.isEmpty { Text(p.text).font(.system(size: 15)) }
                            HStack {
                                Button { Task { await store.toggleLike(p) } } label: {
                                    Label("\(p.likes)", systemImage: p.liked ? "heart.fill" : "heart").font(.system(size: 13, weight: .semibold))
                                }
                                .padding(.trailing, 10)
                                Label("\(p.comments?.count ?? 0)", systemImage: "bubble.left").font(.system(size: 13, weight: .semibold))
                                    .accessibilityLabel("\(p.comments?.count ?? 0) kommentarer")
                                Spacer()
                                if p.mine || store.isHost {
                                    Menu {
                                        Button("Slett", systemImage: "trash", role: .destructive) { confirmDelete = p }
                                    } label: { Image(systemName: "ellipsis").padding(6) }
                                    .accessibilityLabel("Mer")
                                }
                            }
                            .foregroundStyle(p.pinned ? Theme.cream : Theme.red)
                            PostComments(post: p) { confirmDeleteComment = $0 }
                        }
                        .wallCard(pinned: p.pinned)
                    }
                }
                .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await store.loadPosts() }

            VStack(spacing: 8) {
                if attaching || media != nil { MediaPickerField(media: $media) }
                HStack {
                    Button { attaching.toggle() } label: {
                        Image(systemName: "photo").frame(width: 44, height: 44)
                            .softButtonFace(minHeight: 44, radius: 22)
                            .frame(width: 44)
                    }.accessibilityLabel("Legg til bilde eller video")
                    TextField("Skriv til alle", text: $text, prompt: fieldPrompt("Skriv til alle …"), axis: .vertical).lineLimit(1...4)
                        .field()
                    Button {
                        sending = true
                        Task {
                            if await store.post(text: text, media: media) {
                                text = ""; media = nil; attaching = false; hideKeyboard()
                            }
                            sending = false
                        }
                    } label: {
                        Group { if sending { ProgressView().tint(Theme.cream) } else { Image(systemName: "arrow.up") } }
                            .frame(width: 44, height: 44).foregroundStyle(Theme.cream)
                            .background(Circle().fill(LinearGradient(colors: [Theme.redLight, Theme.red, Theme.redDark],
                                                                     startPoint: .topLeading, endPoint: .bottomTrailing)))
                            .bevel(cornerRadius: 22, light: 0.25)
                            .shadow(color: Theme.red.opacity(0.45), radius: 6, y: 4)
                    }
                    .disabled(sending || (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && media == nil))
                    .accessibilityLabel("Send")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background {
                LinearGradient(colors: [Theme.card, Theme.paper], startPoint: .top, endPoint: .bottom)
                    .overlay(alignment: .top) { Rectangle().fill(Color.white).frame(height: 1) }
                    .shadow(color: Theme.ink.opacity(0.15), radius: 8, y: -4)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .background(Theme.cream.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .confirmationDialog("Slette innlegget?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible, presenting: confirmDelete) { p in
            Button("Slett", role: .destructive) { Task { await store.deletePost(p) } }
            Button("Avbryt", role: .cancel) {}
        } message: { p in
            Text(deleteMessage(media: p.mediaType, mine: p.mine, author: p.author))
        }
        .confirmationDialog("Slette kommentaren?", isPresented: Binding(get: { confirmDeleteComment != nil }, set: { if !$0 { confirmDeleteComment = nil } }),
                            titleVisibility: .visible, presenting: confirmDeleteComment) { c in
            Button("Slett", role: .destructive) { Task { await store.deleteComment(c) } }
            Button("Avbryt", role: .cancel) {}
        } message: { c in
            Text((c.mine ? "Kommentaren din" : "Kommentaren fra \(c.author)") + " forsvinner for alle, men blir tatt vare på i Fredriks minnebok.")
        }
        .task { await store.loadPosts() }
    }
}

/// Kommentarene under et innlegg på Wall, og feltet for å skrive en ny.
/// Lange tråder viser de tre siste til gjesten trykker «Vis alle».
private struct PostComments: View {
    @EnvironmentObject var store: Store
    let post: Post
    let onDelete: (PostComment) -> Void
    @State private var showAll = false
    @State private var text = ""
    @State private var sending = false
    @FocusState private var focused: Bool

    private static let collapsedCount = 3

    var body: some View {
        let all = post.comments ?? []
        let shown = showAll ? all : Array(all.suffix(Self.collapsedCount))
        VStack(alignment: .leading, spacing: 8) {
            if !all.isEmpty { Divider().overlay(post.pinned ? Theme.cream.opacity(0.3) : Theme.line) }
            if all.count > shown.count {
                Button("Vis alle \(all.count) kommentarene") { showAll = true }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(post.pinned ? Theme.cream : Theme.red)
            }
            ForEach(shown) { c in
                HStack(alignment: .top, spacing: 6) {
                    GuestAvatar(name: c.author, photoUrl: c.authorPhotoUrl, size: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(c.author) · \(relativeTime(c.createdAt))").font(.system(size: 12, weight: .semibold)).opacity(0.7)
                        Text(c.text).font(.system(size: 14))
                    }
                    Spacer(minLength: 0)
                    if c.canDelete {
                        Menu {
                            Button("Slett kommentar", systemImage: "trash", role: .destructive) { onDelete(c) }
                        } label: { Image(systemName: "ellipsis").font(.system(size: 12)).padding(4).opacity(0.6) }
                        .accessibilityLabel("Mer om kommentaren")
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("Skriv en kommentar …", text: $text, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.system(size: 14))
                    .focused($focused)
                    .foregroundStyle(Theme.ink)
                    .field(padding: 8)
                if focused || !trimmed.isEmpty {
                    Button { send() } label: {
                        Group { if sending { ProgressView() } else { Image(systemName: "arrow.up.circle.fill").font(.system(size: 28)) } }
                    }
                    .foregroundStyle(post.pinned ? Theme.cream : Theme.red)
                    .disabled(sending || trimmed.isEmpty)
                    .accessibilityLabel("Send kommentar")
                }
            }
        }
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func send() {
        sending = true
        Task {
            if await store.comment(on: post, text: trimmed) {
                text = ""
                showAll = true
                focused = false
            }
            sending = false
        }
    }
}

struct InfoView: View {
    var body: some View {
        Screen(title: "Lørdag 24. april", eyebrow: "Praktisk info") {
            Text("Kl. 17.00 · Møllefossen Café\nLilleakerveien 2 E, 0283 Oslo").font(.system(size: 15)).foregroundStyle(Theme.muted)
            Link(destination: URL(string: "https://maps.apple.com/?q=M%C3%B8llefossen%20Caf%C3%A9&address=Lilleakerveien%202E,%200283%20Oslo")!) {
                Label("Vis veien i Kart", systemImage: "map").frame(maxWidth: .infinity)
            }.buttonStyle(PrimaryButton())
            HStack(spacing: 14) {
                Text("4").font(Theme.title(34).weight(.bold)).foregroundStyle(Theme.red)
                    .frame(width: 58, height: 64)
                    .background {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.sand)
                            .overlay(alignment: .top) {
                                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cream).padding(.bottom, 3)
                            }
                            .shadow(color: .black.opacity(0.3), radius: 5, y: 4)
                    }
                VStack(alignment: .leading) {
                    Text("Din plass, avsløres kl. 17").font(.system(size: 13)).foregroundStyle(Theme.muted)
                    Text("Bord 4, ved vinduet").font(.system(size: 16, weight: .semibold))
                }
            }.card()
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                NavigationLink { SpeechSignupView() } label: {
                    tile("Hold en tale", "Meld deg på hos toastmaster. Hvem som taler, er en overraskelse.")
                }.foregroundStyle(Theme.ink)
                NavigationLink { GreetingWriteView() } label: {
                    tile("Skriv en hilsen", "En skriftlig tale til Fredrik. Bare han får lese den.", icon: "lock.fill")
                }.foregroundStyle(Theme.ink)
            }
        }
    }
    private func tile(_ h: String, _ b: String, icon: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(h).font(.system(size: 15, weight: .semibold))
                if let icon { Image(systemName: icon).font(.system(size: 12)).foregroundStyle(Theme.red) }
            }
            Text(b).font(.system(size: 13)).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
        }.frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading).card()
    }
}

/// Tekst i bekreftelsen før sletting. Bildet eller videoen slettes også fra lagringen.
private func deleteMessage(media: String?, mine: Bool, author: String) -> String {
    let what = media == "video" ? "Videoen og teksten" : media != nil ? "Bildet og teksten" : "Teksten"
    let whose = mine ? "" : " fra \(author)"
    return "\(what)\(whose) forsvinner for alle, men blir tatt vare på i Fredriks minnebok."
}

private extension View {
    /// Innlegg på Wall: festede innlegg er mørke oliven-kort, resten lyse papirkort.
    @ViewBuilder func wallCard(pinned: Bool) -> some View {
        if pinned { oliveCard(padding: 14) } else { bevelCard(padding: 14) }
    }
}
