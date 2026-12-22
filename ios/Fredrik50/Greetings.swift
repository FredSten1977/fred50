import PhotosUI
import SwiftUI

/// En hilsen til Fredrik. Gjesten ser bare sin egen; verten får hele boken (backend håndhever det).
struct Greeting: Decodable, Identifiable, Equatable {
    let id: Int
    let text: String
    let createdAt: String
    let updatedAt: String
    let guestName: String?
    /// Bilder og video i hilsenen, i rekkefølgen gjesten valgte. Mangler fra eldre backend.
    let media: [GreetingMedia]?
    var attachments: [GreetingMedia] { media ?? [] }
}

/// Et bilde eller en video som ligger i en hilsen på serveren.
struct GreetingMedia: Decodable, Equatable, Hashable {
    let key: String
    /// "image" eller "video".
    let type: String
    let url: String
    var isVideo: Bool { type == "video" }
}

/// Vedlegg i skjemaet: enten et som allerede er lagret, eller et nytt som lastes opp når gjesten lagrer.
enum GreetingAttachment: Identifiable {
    case saved(GreetingMedia)
    case picked(UUID, PickedMedia)

    var id: String {
        switch self {
        case .saved(let m): m.key
        case .picked(let id, _): id.uuidString
        }
    }

    var isVideo: Bool {
        switch self {
        case .saved(let m): m.isVideo
        case .picked(_, let p): p.isVideo
        }
    }

    var isNew: Bool { if case .picked = self { return true }; return false }
}

/// Flest bilder og videoer i én hilsen (samme grense som backend).
let maxGreetingMedia = 10

extension Store {
    func loadMyGreeting() async -> Greeting?? {
        struct R: Decodable { let greeting: Greeting? }
        var out: Greeting??
        await run { out = .some((try await API.shared.request("GET", "/greetings/mine") as R).greeting) }
        return out
    }

    /// Laster opp nye bilder og videoer én etter én, og lagrer så hilsenen med alle vedleggene i valgt rekkefølge.
    /// `progress` får (nummer, antall) for filen som lastes opp nå.
    func saveGreeting(_ text: String, attachments: [GreetingAttachment], progress: (Int, Int) -> Void) async -> Greeting? {
        struct R: Decodable { let greeting: Greeting }
        var out: Greeting?
        await run {
            let total = attachments.filter(\.isNew).count
            var done = 0
            var keys: [String] = []
            for a in attachments {
                switch a {
                case .saved(let m): keys.append(m.key)
                case .picked(_, let p):
                    done += 1
                    progress(done, total)
                    keys.append(try await API.shared.upload(p).key)
                }
            }
            out = (try await API.shared.request("POST", "/greetings/mine", body: ["text": text, "media_keys": keys]) as R).greeting
        }
        return out
    }

    func withdrawGreeting() async -> Bool {
        await run { _ = try await API.shared.request("DELETE", "/greetings/mine", as: OK.self) }
    }

    func loadGreetingBook() async {
        struct R: Decodable { let greetings: [Greeting] }
        await run { greetings = (try await API.shared.request("GET", "/greetings") as R).greetings }
    }
}

/// Lås-merket som viser at bare Fredrik får lese hilsenen.
struct OnlyFredrikNotice: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.fill").font(.system(size: 18))
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text("Bare Fredrik får lese den").font(.system(size: 16, weight: .semibold))
                Text("Ingen andre gjester kan se hilsenen din. Den legges i Fredriks hilsenbok, sammen med hilsenene fra alle som vil skrive til ham.")
                    .font(.system(size: 14)).opacity(0.85)
            }
        }
        .oliveCard()
    }
}

struct GreetingWriteView: View {
    @EnvironmentObject var store: Store
    @State private var mine: Greeting?
    @State private var loaded = false
    @State private var editing = false
    @State private var draft = ""
    @State private var attachments: [GreetingAttachment] = []
    @State private var saving = false
    @State private var uploadStatus: String?
    @State private var confirmWithdraw = false

    var body: some View {
        Screen(title: "Skriv en hilsen", eyebrow: "Til Fredrik") {
            Text("En skriftlig tale til Fredrik. Si det du vil, så langt eller kort du vil, og legg gjerne ved bilder og video. Du kan endre den helt frem til festen.")
                .font(.system(size: 15)).foregroundStyle(Theme.muted)
            OnlyFredrikNotice()
            if !loaded {
                ProgressView().frame(maxWidth: .infinity)
            } else if let mine, !editing {
                saved(mine)
            } else {
                form
            }
        }
        .task {
            if let r = await store.loadMyGreeting() { mine = r; resetDraft() }
            loaded = true
        }
        .confirmationDialog("Trekke hilsenen?", isPresented: $confirmWithdraw, titleVisibility: .visible) {
            Button("Trekk hilsenen", role: .destructive) {
                Task {
                    if await store.withdrawGreeting() { mine = nil; resetDraft(); editing = false }
                }
            }
        } message: {
            Text("Den tas ut av Fredriks hilsenbok, men blir tatt vare på i minneboken hans.")
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topLeading) {
                if draft.isEmpty {
                    Text("Kjære Fredrik …")
                        .font(Theme.title(18)).foregroundStyle(Theme.muted)
                        .padding(.horizontal, 5).padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $draft)
                    .font(Theme.title(18))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 260)
            }
            .field()
            GreetingAttachmentsField(attachments: $attachments)
            Button {
                saving = true
                hideKeyboard()
                Task {
                    let g = await store.saveGreeting(draft, attachments: attachments) { n, total in
                        uploadStatus = total == 1 ? "Laster opp …" : "Laster opp \(n) av \(total) …"
                    }
                    if let g { mine = g; resetDraft(); editing = false }
                    saving = false
                    uploadStatus = nil
                }
            } label: {
                Group {
                    if saving {
                        HStack(spacing: 10) {
                            ProgressView().tint(Theme.cream)
                            if let uploadStatus { Text(uploadStatus) }
                        }
                    } else {
                        Label(mine == nil ? "Legg hilsenen i Fredriks bok" : "Lagre endringene", systemImage: "book.closed")
                    }
                }.frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButton(color: Theme.red))
            .disabled(saving || (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty))
            MemoryBookNotice()
            if mine != nil {
                Button("Avbryt") { resetDraft(); editing = false; hideKeyboard() }
                    .buttonStyle(OutlineButton())
            }
        }
    }

    private func saved(_ g: Greeting) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Ligger i Fredriks hilsenbok", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.red)
                if !g.text.isEmpty {
                    Text(g.text).font(Theme.title(17)).lineSpacing(4)
                }
                ForEach(g.attachments, id: \.key) { m in
                    RemoteMedia(path: m.url, type: m.type, height: 200, zoomable: true)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Text("Sist endret \(relativeTime(g.updatedAt))").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }.card()
            Button { editing = true } label: { Label("Skriv den om", systemImage: "pencil").frame(maxWidth: .infinity) }
                .buttonStyle(PrimaryButton())
            Button("Trekk hilsenen") { confirmWithdraw = true }
                .buttonStyle(OutlineButton(color: Theme.red))
        }
    }

    /// Skjemaet tilbake til det som er lagret.
    private func resetDraft() {
        draft = mine?.text ?? ""
        attachments = (mine?.attachments ?? []).map { .saved($0) }
    }
}

/// Bilder og video i hilsenen: små ruter som kan fjernes, og en knapp som henter flere fra Bilder.
private struct GreetingAttachmentsField: View {
    @Binding var attachments: [GreetingAttachment]
    @State private var items: [PhotosPickerItem] = []
    @State private var loading = false
    @State private var error: String?

    private var remaining: Int { maxGreetingMedia - attachments.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(attachments) { a in
                            AttachmentTile(attachment: a) {
                                attachments.removeAll { $0.id == a.id }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            if remaining > 0 {
                PhotosPicker(selection: $items, maxSelectionCount: remaining, selectionBehavior: .ordered,
                             matching: .any(of: [.images, .videos])) {
                    Label(loading ? "Gjør klar …" : (attachments.isEmpty ? "Legg ved bilder eller video" : "Legg ved flere"),
                          systemImage: "photo.on.rectangle.angled")
                        .font(.system(size: 14, weight: .semibold))
                        .softButtonFace(minHeight: 40)
                }
                .disabled(loading)
            }
            if let error {
                Text(error).font(.system(size: 13)).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Opptil \(maxGreetingMedia) bilder og videoer. Video kan være opptil \(Int(MediaLoader.maxVideoSeconds / 60)) minutter.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
        }
        .onChange(of: items) {
            guard !items.isEmpty else { return }
            let picked = items
            items = []
            loading = true
            error = nil
            Task {
                for item in picked {
                    do {
                        let media = try await MediaLoader.load(item)
                        if attachments.count < maxGreetingMedia { attachments.append(.picked(UUID(), media)) }
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                loading = false
            }
        }
    }
}

private struct AttachmentTile: View {
    let attachment: GreetingAttachment
    let remove: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            preview
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    if attachment.isVideo {
                        Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                            .padding(6).background(.black.opacity(0.55), in: Circle())
                            .foregroundStyle(.white).padding(6)
                    }
                }
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(Theme.cream, Theme.ink)
            }
            .padding(4)
            .accessibilityLabel(attachment.isVideo ? "Fjern videoen" : "Fjern bildet")
        }
    }

    @ViewBuilder private var preview: some View {
        switch attachment {
        case .picked(_, let p):
            if let img = p.preview {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                videoPlaceholder
            }
        case .saved(let m):
            if m.isVideo {
                videoPlaceholder
            } else {
                AsyncImage(url: API.shared.url(m.url)) { phase in
                    if case .success(let img) = phase { img.resizable().scaledToFill() } else { Theme.line }
                }
            }
        }
    }

    private var videoPlaceholder: some View {
        ZStack {
            Theme.ink.opacity(0.85)
            Image(systemName: "video.fill").font(.system(size: 26)).foregroundStyle(Theme.cream)
        }
    }
}

/// Hilsenboken: bare for verten. Bla side for side, som i en bok.
struct GreetingBookView: View {
    @EnvironmentObject var store: Store
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                cover.tag(0)
                ForEach(Array(store.greetings.enumerated()), id: \.element.id) { i, g in
                    GreetingPage(greeting: g, number: i + 1, total: store.greetings.count).tag(i + 1)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            if !store.greetings.isEmpty {
                HStack {
                    Button { withAnimation { page = max(0, page - 1) } } label: { Image(systemName: "chevron.left") }
                        .disabled(page == 0)
                    Spacer()
                    Text(page == 0 ? "Forside" : "Side \(page) av \(store.greetings.count)")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { withAnimation { page = min(store.greetings.count, page + 1) } } label: { Image(systemName: "chevron.right") }
                        .disabled(page >= store.greetings.count)
                }
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.red)
                .padding(.horizontal, 32).padding(.vertical, 12)
            }
        }
        .background(Theme.cream.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .navigationTitle("Hilsenboken")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadGreetingBook() }
    }

    private var cover: some View {
        VStack(spacing: 18) {
            Spacer()
            Text("HILSENER TIL").font(.system(size: 13, weight: .semibold)).tracking(4).opacity(0.8)
            Text("Fredrik").font(Theme.title(46).weight(.bold))
            Text("50").font(Theme.title(64).weight(.bold)).foregroundStyle(Theme.blush)
            Text(coverLine).font(Theme.title(17)).multilineTextAlignment(.center).opacity(0.9)
            Spacer()
            if !store.greetings.isEmpty {
                Label("Sveip for å bla", systemImage: "hand.draw").font(.system(size: 13)).opacity(0.7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
        .oliveCard(padding: 0, radius: 24)
        .padding(.horizontal, 22).padding(.vertical, 20)
    }

    private var coverLine: String {
        switch store.greetings.count {
        case 0: return "Ingen har skrevet ennå.\nHilsenene dukker opp her etter hvert."
        case 1: return "1 hilsen fra en som ville skrive til deg"
        default: return "\(store.greetings.count) hilsener fra dem som ville skrive til deg"
        }
    }
}

private struct GreetingPage: View {
    let greeting: Greeting
    let number: Int
    let total: Int

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Kjære Fredrik,").font(Theme.title(22).italic()).foregroundStyle(Theme.brown)
                if !greeting.text.isEmpty {
                    Text(greeting.text).font(Theme.title(18)).lineSpacing(6)
                        .textSelection(.enabled)
                }
                ForEach(greeting.attachments, id: \.key) { m in
                    VStack(spacing: 8) {
                        RemoteMedia(path: m.url, type: m.type, height: 260, zoomable: true)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        // Hilsenboken er bare for verten, så her kan originalen alltid lagres.
                        OriginalDownloadButton(path: m.url, isVideo: m.isVideo)
                    }
                }
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Hilsen").font(Theme.title(15).italic()).foregroundStyle(Theme.muted)
                    Text(greeting.guestName ?? "").font(Theme.title(20).weight(.semibold)).foregroundStyle(Theme.red)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, 8)
            }
            .padding(26)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(LinearGradient(colors: [Theme.card, Theme.paper], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(alignment: .leading) {
            // Bokryggen: en mørk skygge langs venstre kant.
            LinearGradient(colors: [Theme.ink.opacity(0.18), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 14)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .allowsHitTesting(false)
        }
        .bevel(cornerRadius: 24, light: 1, dark: Theme.paperDark)
        .shadow(color: Theme.ink.opacity(0.22), radius: 10, y: 8)
        .padding(.horizontal, 22).padding(.vertical, 20)
    }
}
