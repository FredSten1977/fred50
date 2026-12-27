import SwiftUI

struct HostView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Screen(title: "Vert", eyebrow: "Bare for Fredrik") {
            let g = store.guests.filter { !$0.isHost }
            if !g.isEmpty {
                Text("\(g.filter { $0.rsvp == "coming" }.count) kommer · \(g.filter { $0.rsvp == "declined" }.count) kan ikke · \(g.filter { $0.rsvp == "pending" }.count) har ikke svart")
                    .font(.system(size: 14, weight: .semibold))
            }
            NavigationLink { BroadcastView() } label: { hostRow("Send beskjed", "Push-varsel til alle gjestene", "megaphone") }
            NavigationLink { ApproveView() } label: {
                hostRow("Godkjenn låter", store.songs.pending.isEmpty ? "Velg Early, Sen eller DJ set" : "\(store.songs.pending.count) venter", "checkmark.seal")
            }
            NavigationLink { HostSpeechesView() } label: {
                hostRow("Taler", speechSummary, "mic")
            }
            NavigationLink { InboxView() } label: {
                let unread = store.messages.filter { $0.isRead == 0 }.count
                let unanswered = store.messages.filter { $0.reply == nil }.count
                hostRow("Meldinger til deg", unread > 0 ? "\(unread) nye" : unanswered > 0 ? "\(unanswered) uten svar" : "Les og svar gjestene", "tray")
            }
            NavigationLink { GreetingBookView() } label: {
                hostRow("Hilsenboken", greetingSummary, "book.closed")
            }
            NavigationLink { GuestsView() } label: { hostRow("Gjester og koder", "Legg til gjester, hver får sin kode", "person.2") }
            NavigationLink { GuestListView() } label: { hostRow("Gjestelisten", "Skriv 2–3 setninger om hver gjest", "person.3") }
            NavigationLink { InfoView() } label: { hostRow("Praktisk info", "Slik gjestene ser den", "mappin.and.ellipse") }
            NavigationLink { GolfAdminView() } label: { hostRow("Golf-repair", golfSummary, "cross.case.fill") }
            NavigationLink { AppUpdateAdminView() } label: {
                hostRow("Krev oppdatering", "Eldste app-bygg gjestene får bruke", "arrow.down.app")
            }
            NavigationLink { MemoryBookView() } label: {
                hostRow("Minnebok", "Alt gjestene har skrevet og delt, også det som er slettet", "books.vertical")
            }
        }
        .task {
            await store.loadGuests()
            await store.loadSongs()
            await store.loadMessages()
            await store.loadSpeeches()
            await store.loadGreetingBook()
            await store.loadGolfAdmin()
        }
        .refreshable {
            await store.loadGolfAdmin()
            await store.loadGreetingBook()
            await store.loadSpeeches()
            await store.loadGuests()
            await store.loadSongs()
            await store.loadMessages()
        }
    }
    private var golfSummary: String {
        guard let a = store.golfAdmin else { return "Hemmelig timeinnkalling til utvalgte" }
        return "\(a.counts.accepted) av \(a.seats) pasienter innlagt"
    }
    private var greetingSummary: String {
        switch store.greetings.count {
        case 0: return "Skriftlige hilsener fra gjestene"
        case 1: return "1 hilsen til deg"
        default: return "\(store.greetings.count) hilsener til deg"
        }
    }
    private var speechSummary: String {
        guard let s = store.speeches else { return "Påmelding og toastmaster" }
        let waiting = s.pendingCount > 0 ? " · \(s.pendingCount) venter" : ""
        return "\(s.program.count) på kjøreplanen" + waiting
    }

    private func hostRow(_ t: String, _ s: String, _ icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(Theme.cream)
                .frame(width: 40, height: 40)
                .background(LinearGradient(colors: [Theme.redLight, Theme.red, Theme.redDark],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .bevel(cornerRadius: 12, light: 0.25)
                .shadow(color: Theme.red.opacity(0.35), radius: 4, y: 3)
            VStack(alignment: .leading) {
                Text(t).font(.system(size: 16, weight: .semibold))
                Text(s).font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
            Spacer(); Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
        }
        .foregroundStyle(Theme.ink).card()
    }
}

struct BroadcastView: View {
    @EnvironmentObject var store: Store
    @State private var text = ""
    @State private var important = false
    @State private var sent = false

    var body: some View {
        Screen(title: "Send beskjed") {
            if sent {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Sendt til alle gjestene").font(.system(size: 18, weight: .semibold))
                    Text("De får et varsel på telefonen, og beskjeden vises på Hjem.").font(.system(size: 14)).foregroundStyle(Theme.muted)
                    Button("Send en ny beskjed") { sent = false }.buttonStyle(OutlineButton())
                }.card()
            } else {
                TextField("Beskjed til alle", text: $text, prompt: fieldPrompt("Beskjed til alle"), axis: .vertical).lineLimit(3...8)
                    .field()
                Toggle("Viktig, lyd selv om Fokus er på", isOn: $important).tint(Theme.red)
                Button("Send til alle gjestene") {
                    Task {
                        if await store.broadcast(text, important: important) {
                            sent = true; text = ""; hideKeyboard()
                        }
                    }
                }
                .buttonStyle(PrimaryButton(color: Theme.red))
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !store.broadcasts.isEmpty {
                Heading(text: "Sendt tidligere", size: 18)
                ForEach(store.broadcasts) { b in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(relativeTime(b.createdAt)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
                        Text(b.body).font(.system(size: 15))
                    }.card()
                }
            }
        }
        .task { await store.loadBroadcasts() }
    }
}

struct ApproveView: View {
    @EnvironmentObject var store: Store
    @State private var listening: Song?
    var body: some View {
        Screen(title: "Godkjenn låter") {
            let pending = store.songs.pending
            Text(pending.isEmpty ? "Alt er behandlet." : "\(pending.count) forslag venter. Velg liste for hver låt.")
                .font(.system(size: 15)).foregroundStyle(Theme.muted)
            ForEach(pending) { s in
                VStack(alignment: .leading, spacing: 10) {
                    SongRow(song: s)
                    Button { listening = s } label: { Label("Lytt på låten", systemImage: "headphones") }
                        .buttonStyle(OutlineButton())
                    HStack(spacing: 6) {
                        ForEach(SongList.allCases) { l in
                            Button(l.short) { Task { await store.decide(s, list: l) } }
                                .buttonStyle(PrimaryButton())
                        }
                        Button("Avvis") { Task { await store.decide(s, list: nil) } }.buttonStyle(OutlineButton(color: Theme.red))
                    }
                }
            }
        }
        .task { await store.loadSongs() }
        .refreshable { await store.loadSongs() }
        .sheet(item: $listening) { s in
            SpotifyPreviewSheet(spotifyId: s.spotifyId, title: s.title, artist: s.artist)
        }
    }
}

struct InboxView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Screen(title: "Meldinger") {
            if store.messages.isEmpty {
                Text("Ingen meldinger ennå.").font(.system(size: 15)).foregroundStyle(Theme.muted)
            } else {
                Text("Svarer du, får gjesten et varsel. Bare gjesten ser svaret.")
                    .font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            ForEach(store.messages) { m in
                InboxMessageCard(message: m)
                    .task { if m.isRead == 0 { await store.markRead(m) } }
            }
        }
        .task { await store.loadMessages() }
        .refreshable { await store.loadMessages() }
    }
}

/// Én melding fra en gjest, med Fredriks svar under og knapp for å svare.
struct InboxMessageCard: View {
    @EnvironmentObject var store: Store
    let message: HostMessage
    @State private var writing = false
    @State private var text = ""
    @State private var sending = false

    var body: some View {
        let m = message
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(m.kindLabel) · \(m.guestName ?? "")").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.red)
                Spacer()
                Text(relativeTime(m.createdAt)).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            Text(m.text).font(.system(size: 15))

            if let reply = m.reply, !writing {
                MessageBubble(label: "Ditt svar · \(relativeTime(m.repliedAt ?? m.createdAt))", text: reply, fromHost: true)
                    .padding(.top, 4)
                Text(m.replyRead == 1 ? "Sett" : "Ikke sett ennå")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            if writing {
                TextField("Svar til \(firstName(m))", text: $text, prompt: fieldPrompt("Svar til \(firstName(m)) …"), axis: .vertical)
                    .lineLimit(2...6).field()
                HStack {
                    Button(m.reply == nil ? "Send svar" : "Send nytt svar") {
                        sending = true
                        Task {
                            if await store.reply(to: m, text) { writing = false; text = ""; hideKeyboard() }
                            sending = false
                        }
                    }
                    .buttonStyle(PrimaryButton(color: Theme.red))
                    .disabled(sending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Avbryt") { writing = false; text = "" }.buttonStyle(OutlineButton())
                }
            } else {
                Button { text = m.reply ?? ""; writing = true } label: {
                    Label(m.reply == nil ? "Svar \(firstName(m))" : "Endre svaret", systemImage: "arrowshape.turn.up.left")
                }
                .buttonStyle(OutlineButton(color: Theme.red))
                .padding(.top, 4)
            }
        }
        .card()
        .overlay(alignment: .topLeading) { if m.isRead == 0 { Circle().fill(Theme.red).frame(width: 8, height: 8).offset(x: -3, y: -3) } }
    }

    private func firstName(_ m: HostMessage) -> String {
        (m.guestName ?? "gjesten").components(separatedBy: " ").first ?? "gjesten"
    }
}

struct GuestsView: View {
    @EnvironmentObject var store: Store
    @State private var name = ""
    @State private var plusOne = false
    @State private var created: Guest?
    @State private var renaming: Guest?
    @State private var newName = ""

    var body: some View {
        Screen(title: "Gjester") {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Navn på gjest", text: $name, prompt: fieldPrompt("Navn på gjest")).field()
                Toggle("Kan ta med følge (+1)", isOn: $plusOne).tint(Theme.red)
                Button("Legg til og lag kode") {
                    Task {
                        if let g = await store.addGuest(name: name, plusOne: plusOne) {
                            created = g; name = ""; plusOne = false; hideKeyboard()
                        }
                    }
                }
                .buttonStyle(PrimaryButton())
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let created, let code = created.code {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(created.name) har fått koden").font(.system(size: 14)).foregroundStyle(Theme.muted)
                    Text(code).font(Theme.title(36)).foregroundStyle(Theme.red).textSelection(.enabled)
                    ShareLink(item: "Hei \(created.firstName)! Du er invitert til Fredrik 50. Last ned appen fra TestFlight og logg inn med koden \(code).") {
                        Label("Del invitasjonen", systemImage: "square.and.arrow.up")
                    }
                }.card()
            }
            ForEach(store.guests) { g in
                HStack {
                    VStack(alignment: .leading) {
                        Text(g.name + (g.plusOne ? " (+1)" : "")).font(.system(size: 15, weight: .semibold))
                        Text(label(g.rsvp)).font(.system(size: 13)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Text(g.code ?? "").font(.system(size: 17, weight: .semibold).monospacedDigit()).textSelection(.enabled)
                    Button { newName = g.name; renaming = g } label: {
                        Image(systemName: "pencil").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.red).padding(.leading, 6)
                    }
                    .accessibilityLabel("Endre navn på \(g.name)")
                }.card()
            }
        }
        .task { await store.loadGuests() }
        .alert("Endre navn", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { g in
            TextField("Navn", text: $newName).textInputAutocapitalization(.words)
            Button("Avbryt", role: .cancel) {}
            Button("Lagre") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty, name != g.name else { return }
                Task { _ = await store.renameGuest(g, to: name) }
            }
        } message: { _ in
            Text("Koden er den samme, så gjesten trenger ikke logge inn på nytt.")
        }
    }

    private func label(_ rsvp: String) -> String {
        switch rsvp {
        case "coming": return "Kommer"
        case "declined": return "Kan ikke"
        default: return "Har ikke svart"
        }
    }
}

struct FlowRow: View {
    let items: [String]
    @Binding var selected: String
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
            ForEach(items, id: \.self) { i in
                Button { selected = i } label: { Text(i).frame(maxWidth: .infinity) }
                    .buttonStyle(ChipButton(on: selected == i))
            }
        }
    }
}
