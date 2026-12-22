import SwiftUI

// Golf-repair dagen etter festen. Hemmelig: serveren svarer 404 på /golf for alle som ikke
// er invitert, så appen viser ingenting for dem. Inviterte får et kort på Hjem; Golf-fanen
// kommer først når de har sagt bindende ja. Verten styrer alt fra Vert › Golf-repair.

/// Pasientjournalen Fredrik skriver for hver deltaker. Tomme felt vises ikke.
struct GolfJournal: Codable, Equatable {
    var diagnosis: String
    var prognosis: String
    var treatment: String
    static let empty = GolfJournal(diagnosis: "", prognosis: "", treatment: "")
}

struct GolfPlayer: Decodable, Identifiable, Equatable {
    let id: Int
    let name: String
    let photoUrl: String?
    /// nil til Fredrik har skrevet journalen. Valgfri, så appen tåler eldre backend.
    var journal: GolfJournal?
}

/// Et lag Fredrik har satt. id er lagnummeret (1–8) og endres ikke når folk flyttes.
struct GolfTeam: Decodable, Identifiable, Equatable {
    let id: Int
    let name: String
    let players: [GolfPlayer]
    var title: String { name.isEmpty ? "Lag \(id)" : name }
}

/// Det gjesten får se. busText og program kommer når Fredrik har valgt å vise dem.
/// Lagene og banen kommer først når Fredrik kunngjør dem på bussen.
struct GolfState: Decodable, Equatable {
    let status: String          // invited | accepted
    let seats: Int
    let seatsTaken: Int
    let title: String
    let whenText: String
    let meetText: String
    let inviteText: String
    let deadline: String
    /// Det gjesten betaler selv (greenfee, drikke på bussen). Valgfri, så appen tåler eldre backend.
    var costText: String?
    /// Omtrentlig greenfee, f.eks. «ca. 800 kr». Tom til Fredrik vet beløpet.
    var greenfee: String?
    var course: String?
    var busText: String?
    var program: String?
    var players: [GolfPlayer]?
    /// nil til Fredrik kunngjør lagene. Valgfrie, så appen tåler eldre backend.
    var teams: [GolfTeam]?
    var myTeamId: Int?
    var teamsAnnounced: Bool?
    var courseRevealed: Bool?
    /// Friskmeldingene etter golfturen. Kommer først når Fredrik har sendt dem.
    var discharges: [GolfDischarge]?
    /// Resultatlisten med vinnerlaget. Kommer først når Fredrik har kåret vinneren (GolfScore.swift).
    var result: GolfResult?
    /// Legevakten søndag morgen. Kommer først når den har åpnet (se Legevakt.swift).
    var legevakt: Legevakt?
    /// Sant når Fredrik har åpnet legevakten («Meld inn skade»). Valgfri, så appen tåler eldre backend.
    var injuriesOpen: Bool?
    var isAccepted: Bool { status == "accepted" }
}

struct GolfInfo: Decodable, Equatable {
    var title: String
    var whenText: String
    var meetText: String
    var inviteText: String
    var deadline: String
    var costText: String
    var greenfee: String
    var course: String
    var busText: String
    var program: String
    var revealDetails: Bool
    /// Settes med «Kunngjør», ikke med Lagre. Valgfrie, så appen tåler eldre backend.
    var teamsAnnounced: Bool?
    var courseRevealed: Bool?
    /// Viser «Meld inn skade» for laget. Valgfri, så appen tåler eldre backend.
    var injuriesOpen: Bool?
}

struct GolfInvite: Decodable, Identifiable, Equatable {
    let guestId: Int
    let name: String
    let photoUrl: String?
    let status: String          // selected | invited | accepted | declined
    var journal: GolfJournal?
    var id: Int { guestId }
}

struct GolfAdmin: Decodable, Equatable {
    struct Counts: Decodable, Equatable { let selected, invited, accepted, declined: Int }
    let info: GolfInfo
    let seats: Int
    let counts: Counts
    let invites: [GolfInvite]
    var teams: [GolfTeam]?
    /// Valgfri, så appen tåler eldre backend.
    var legevakt: Legevakt?
    /// Antall skademeldinger. Valgfri, så appen tåler eldre backend.
    var injuries: Int?
    /// Blodprøven på bussen (Blodprove.swift).
    var blodprove: BlodproveAdmin?
    /// Lagscore og vinner (GolfScore.swift). Valgfri, så appen tåler eldre backend.
    var scores: GolfScoresAdmin?
}

extension Store {
    /// nil når gjesten ikke er invitert (serveren svarer 404) eller har takket nei.
    func loadGolf() async {
        struct R: Decodable { let golf: GolfState }
        do {
            golf = (try await API.shared.request("GET", "/golf") as R).golf
        } catch APIError.server, APIError.status(404) {
            golf = nil
        } catch {}
        if golf?.isAccepted != true, selectedTab == .golf { selectedTab = .home }
        if golf?.injuriesOpen == true { await loadGolfInjuries() }
    }

    /// Bindende ja eller nei. Ja åpner Golf-fanen.
    func respondGolf(accept: Bool) async -> Bool {
        struct R: Decodable { let golf: GolfState? }
        return await run {
            var body: [String: Any] = ["answer": accept ? "accept" : "decline"]
            if accept { body["binding_confirmed"] = true }
            golf = (try await API.shared.request("POST", "/golf/respond", body: body) as R).golf
            if golf?.isAccepted == true { selectedTab = .golf }
        }
    }

    // MARK: Meld inn skade

    func loadGolfInjuries() async {
        do {
            golfInjuries = try await API.shared.request("GET", "/golf/injuries")
        } catch APIError.status(404), APIError.server("Fant ikke siden") {
            golfInjuries = nil
        } catch {}
    }

    /// Laster opp bildet og melder inn skaden. Sant når det gikk.
    func reportInjury(media: PickedMedia, patientId: Int?, caption: String) async -> Bool {
        await run {
            let key = try await API.shared.upload(media).key
            var body: [String: Any] = ["media_key": key, "caption": caption]
            if let patientId { body["patient_id"] = patientId }
            golfInjuries = try await API.shared.request("POST", "/golf/injuries", body: body)
        }
    }

    func deleteInjury(_ id: Int) async {
        await run { golfInjuries = try await API.shared.request("DELETE", "/golf/injuries/\(id)") }
        if isHost { await loadGolfAdmin() }
    }

    // MARK: Verten

    func loadGolfAdmin() async {
        await run { golfAdmin = try await API.shared.request("GET", "/golf/admin") }
    }

    func saveGolfInfo(_ i: GolfInfo) async -> Bool {
        await run {
            golfAdmin = try await API.shared.request("POST", "/golf/admin/info", body: [
                "title": i.title, "when_text": i.whenText, "meet_text": i.meetText, "invite_text": i.inviteText,
                "deadline": i.deadline, "cost_text": i.costText, "greenfee": i.greenfee, "course": i.course, "bus_text": i.busText, "program": i.program,
                "reveal_details": i.revealDetails, "injuries_open": i.injuriesOpen ?? false,
            ])
        }
    }

    func selectGolfGuest(_ id: Int) async {
        await run { golfAdmin = try await API.shared.request("POST", "/golf/admin/invitees", body: ["guest_ids": [id]]) }
    }

    func removeGolfGuest(_ id: Int) async {
        await run { golfAdmin = try await API.shared.request("DELETE", "/golf/admin/invitees/\(id)") }
    }

    func saveGolfJournal(guestId: Int, _ j: GolfJournal) async -> Bool {
        await run {
            golfAdmin = try await API.shared.request("POST", "/golf/admin/journal/\(guestId)", body: [
                "diagnosis": j.diagnosis, "prognosis": j.prognosis, "treatment": j.treatment,
            ])
        }
    }

    /// Lagene Fredrik har satt: lagnummer → (navn, spillere). Erstatter alle lag.
    func saveGolfTeams(_ teams: [(id: Int, name: String, guestIds: [Int])]) async -> Bool {
        await run {
            golfAdmin = try await API.shared.request("POST", "/golf/admin/teams", body: [
                "teams": teams.map { ["id": $0.id, "name": $0.name, "guest_ids": $0.guestIds] as [String: Any] },
            ])
        }
    }

    /// Kunngjør lagene eller avslør banen («teams» | «course»). on: false skjuler igjen uten varsel.
    func announceGolf(_ what: String, on: Bool = true) async -> Bool {
        await run {
            golfAdmin = try await API.shared.request("POST", "/golf/admin/announce", body: ["what": what, "on": on])
        }
    }

    func sendGolfInvites() async -> Int? {
        struct R: Decodable { let sent: Int }
        var sent: Int?
        await run {
            sent = (try await API.shared.request("POST", "/golf/admin/send") as R).sent
            golfAdmin = try await API.shared.request("GET", "/golf/admin")
        }
        return sent
    }
}

// MARK: - Invitasjonen på Hjem

/// Vises øverst på Hjem for den som har fått invitasjonen, men ikke svart.
struct GolfInviteCard: View {
    @EnvironmentObject var store: Store
    @State private var open = false

    var body: some View {
        if let g = store.golf, !g.isAccepted {
            Button { open = true } label: {
                HStack(spacing: 14) {
                    Image(systemName: "cross.case.fill").font(.system(size: 30))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("TIMEINNKALLING").font(.system(size: 12, weight: .semibold)).tracking(2).opacity(0.8)
                        Text("Du er innkalt til behandling").font(Theme.title(20).weight(.semibold))
                        Text("Fra Dr. Fredrik, bare til deg. Trykk for å åpne.").font(.system(size: 14)).opacity(0.85)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .clinicHeroCard()
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $open) { GolfInviteView(golf: g) }
        }
    }
}

struct GolfInviteView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let golf: GolfState
    @State private var confirmYes = false
    @State private var confirmNo = false

    var body: some View {
        Screen(title: golf.title, eyebrow: "Timeinnkalling · konfidensielt", background: Clinic.background, eyebrowColor: Clinic.green) {
            HoldTheDateCard(golf: golf)

            ClinicReferral(text: golf.inviteText, stamp: "Innkalt")

            GolfCostLine(golf: golf)

            Text("Timen er bindende. \(max(golf.seats - golf.seatsTaken, 0)) av \(golf.seats) senger er ledige.")
                .font(.system(size: 14)).foregroundStyle(Theme.muted)

            Button("Jeg møter til behandling") { confirmYes = true }
                .buttonStyle(PrimaryButton(color: Clinic.green))
                .disabled(golf.seatsTaken >= golf.seats)
            Button("Nei takk, jeg er frisk") { confirmNo = true }
                .buttonStyle(OutlineButton())
        }
        .confirmationDialog("Bindende timeavtale", isPresented: $confirmYes, titleVisibility: .visible) {
            Button("Ja, sett meg opp") {
                Task { if await store.respondGolf(accept: true) { dismiss() } }
            }
        } message: {
            Text("Timen kan ikke avbestilles etterpå. Dr. Fredrik bestiller transport og seng til deg.")
        }
        .confirmationDialog("Avbestille timen?", isPresented: $confirmNo, titleVisibility: .visible) {
            Button("Avbestill", role: .destructive) {
                Task { if await store.respondGolf(accept: false) { dismiss() } }
            }
        } message: {
            Text("Innkallingen forsvinner, og sengen går til neste på ventelisten.")
        }
    }
}

/// «Hold av dagen» som et timekort fra klinikken: det viktigste, øverst i invitasjonen og i Golf-fanen.
/// Behandlingen og transportregelen står fast her, uansett hva invitasjonsteksten sier.
struct HoldTheDateCard: View {
    let golf: GolfState
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ClinicCross(size: 22)
                Text("TIMEKORT · HOLD AV DAGEN").font(.system(size: 12, weight: .bold)).tracking(2).foregroundStyle(Clinic.green)
                Spacer()
            }
            Text(golf.whenText).font(Theme.title(26).weight(.bold))
            row("mappin.and.ellipse", "Oppmøte", golf.meetText)
            row("pills.fill", "Behandling", "Golf og alkohol")
            row("car.side.fill", "Transport", "Pasienten skal ikke kjøre selv")
            if !golf.deadline.isEmpty {
                Label(golf.deadline, systemImage: "hourglass").font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            PulseLine().stroke(Clinic.green.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                .frame(height: 16).accessibilityHidden(true)
        }
        .clinicCard(padding: 20)
    }

    private func row(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).font(.system(size: 14)).foregroundStyle(Clinic.green).frame(width: 20)
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(1.5).foregroundStyle(Clinic.label)
                .frame(width: 92, alignment: .leading)
            Text(text).font(.system(size: 15, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Hva gjesten betaler selv, som én liten linje. Står før «Jeg er med!», fordi påmeldingen er bindende.
struct GolfCostLine: View {
    let golf: GolfState
    var body: some View {
        if let cost = golf.costText, !cost.isEmpty {
            let fee = (golf.greenfee ?? "").isEmpty ? "" : " Greenfee \(golf.greenfee!)."
            Text(cost + fee).font(.system(size: 13)).foregroundStyle(Theme.muted)
        }
    }
}

/// De som har sagt ja, med bilde og fornavn. Trykk på en spiller for å lese pasientjournalen.
struct GolfTeamGrid: View {
    let players: [GolfPlayer]
    @State private var open: GolfPlayer?
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 14) {
            ForEach(players) { p in
                Button { open = p } label: {
                    VStack(spacing: 6) {
                        GuestAvatar(name: p.name, photoUrl: p.photoUrl, size: 62, zoomable: false)
                            .overlay(alignment: .bottomTrailing) {
                                if p.journal != nil {
                                    Image(systemName: "cross.case.fill")
                                        .font(.system(size: 12)).foregroundStyle(.white)
                                        .padding(5).background(Circle().fill(Clinic.cross))
                                }
                            }
                        Text(p.name.components(separatedBy: " ").first ?? p.name)
                            .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint("Åpner pasientjournalen")
            }
        }
        .card()
        .sheet(item: $open) { p in GolfJournalView(player: p) }
    }
}

// MARK: - Pasientjournalen

/// Én deltakers journal, som et skjema fra legevakten.
struct GolfJournalView: View {
    let player: GolfPlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Screen(title: player.name, eyebrow: "Pasientjournal · golf-repair", background: Clinic.background, eyebrowColor: Clinic.green) {
            HStack {
                Spacer()
                GuestAvatar(name: player.name, photoUrl: player.photoUrl, size: 140)
                    .overlay(alignment: .bottomTrailing) { ClinicCross(size: 36).offset(x: -4, y: -4) }
                Spacer()
            }
            VStack(alignment: .leading, spacing: 14) {
                ClinicLetterhead(subtitle: "Pasientjournal · golf-repair")
                HStack {
                    Text(patientNumber(player.id)).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.muted)
                    Spacer()
                    ClinicStamp(text: player.journal == nil ? "Observeres" : "Innlagt", size: 13)
                }
                if let j = player.journal {
                    entry("Diagnose", j.diagnosis)
                    entry("Prognose", j.prognosis)
                    entry("Behandling", j.treatment)
                } else {
                    Text("Journalen er ikke skrevet ennå. Pasienten er under observasjon.")
                        .font(.system(size: 15)).foregroundStyle(Theme.muted)
                }
                HStack {
                    Spacer()
                    Text("Sign. Dr. Fredrik, overlege").font(.system(size: 13, design: .serif).italic()).foregroundStyle(Theme.muted)
                }
            }
            .clinicCard()
            Button("Lukk") { dismiss() }.buttonStyle(OutlineButton())
        }
    }

    @ViewBuilder
    private func entry(_ title: String, _ text: String) -> some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(2).foregroundStyle(Clinic.label)
                Text(text).font(Theme.title(20))
            }
        }
    }
}

/// Din egen journal, øverst i Golf-fanen.
struct MyGolfJournalCard: View {
    let player: GolfPlayer
    @State private var open = false
    var body: some View {
        if let j = player.journal, !j.diagnosis.isEmpty {
            Button { open = true } label: {
                HStack(spacing: 14) {
                    Image(systemName: "cross.case.fill").font(.system(size: 28))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("DIN JOURNAL · \(patientNumber(player.id))").font(.system(size: 12, weight: .semibold)).tracking(2).opacity(0.8)
                        Text(j.diagnosis).font(Theme.title(19).weight(.semibold)).multilineTextAlignment(.leading)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .clinicHeroCard()
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $open) { GolfJournalView(player: player) }
        }
    }
}

/// Verten skriver journalen for én deltaker.
struct GolfJournalEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let invite: GolfInvite
    @State private var j: GolfJournal

    init(invite: GolfInvite) {
        self.invite = invite
        _j = State(initialValue: invite.journal ?? .empty)
    }

    var body: some View {
        Screen(title: invite.name, eyebrow: "Skriv pasientjournal") {
            Text("Bare de som har sagt ja til golf-repair ser journalene. Tomme felt vises ikke.")
                .font(.system(size: 14)).foregroundStyle(Theme.muted)
            field("Diagnose", "F.eks. «Kronisk slice»", $j.diagnosis, lines: 2...5)
            field("Prognose", "F.eks. «Dårlig»", $j.prognosis, lines: 1...3)
            field("Behandling (valgfri)", "F.eks. «Ni hull og en pils, tas med mat»", $j.treatment, lines: 2...5)
            Button("Lagre journalen") {
                Task { if await store.saveGolfJournal(guestId: invite.guestId, j) { dismiss() } }
            }
            .buttonStyle(PrimaryButton(color: Theme.red))
            Button("Avbryt") { dismiss() }.buttonStyle(OutlineButton())
        }
    }

    private func field(_ title: String, _ hint: String, _ text: Binding<String>, lines: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.brown)
            TextField(title, text: text, prompt: fieldPrompt(hint), axis: .vertical).lineLimit(lines).field()
        }
    }
}

// MARK: - Golf-fanen

struct GolfView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Screen(title: store.golf?.title ?? "Golf-repair", eyebrow: "Klinikken · taushetsplikt", background: Clinic.background, eyebrowColor: Clinic.green) {
            if let g = store.golf {
                if let r = g.result { GolfResultSection(result: r) }
                GolfDischargeSection(golf: g)
                // Søndag morgen: legevakten øverst.
                if let l = g.legevakt { LegevaktPanel(legevakt: l) }

                HoldTheDateCard(golf: g)

                if let me = g.players?.first(where: { $0.id == store.guest?.id }) {
                    MyGolfJournalCard(player: me)
                }

                GolfBusReveal(golf: g, myId: store.guest?.id)
                if g.injuriesOpen == true {
                    InjuryReportButton()
                    if let inj = store.golfInjuries {
                        GolfInjuryFeed(injuries: inj.injuries)
                    }
                }

                if let players = g.players {
                    Heading(text: "Innlagte pasienter (\(players.count) av \(g.seats))", size: 20)
                    Text("Trykk på en pasient for å lese journalen.").font(.system(size: 13)).foregroundStyle(Theme.muted)
                    GolfTeamGrid(players: players)
                }

                ClinicReferral(text: g.inviteText, stamp: "Innlagt")

                detail("Pasienttransport", g.busText, "bus.fill")
                detail("Behandlingsplan", g.program, "list.clipboard")

                GolfCostLine(golf: g)

                Text("Taushetsplikt: ikke et ord til de andre gjestene. 🤫")
                    .font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
        }
        .task { await store.loadGolf() }
        .refreshable { await store.loadGolf() }
    }

    @ViewBuilder
    private func detail(_ title: String, _ text: String?, _ icon: String) -> some View {
        if let text, !text.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label(title.uppercased(), systemImage: icon).font(.system(size: 12, weight: .semibold)).tracking(1.5).foregroundStyle(Clinic.green)
                Text(text).font(.system(size: 16))
            }
            .card()
        }
    }
}

// MARK: - Verten: Golf-repair

struct GolfAdminView: View {
    @EnvironmentObject var store: Store
    @State private var info: GolfInfo?
    @State private var saved = false
    @State private var confirmSend = false
    @State private var sentCount: Int?
    @State private var removing: GolfInvite?
    @State private var journalFor: GolfInvite?

    var body: some View {
        Screen(title: "Golf-repair", eyebrow: "Overlegens kontor · bare for Fredrik") {
            if let a = store.golfAdmin {
                Text("\(a.counts.accepted) av \(a.seats) innlagt · \(a.counts.invited) har ikke svart · \(a.counts.declined) avbestilte")
                    .font(.system(size: 14, weight: .semibold))

                NavigationLink { GolfDischargeAdminView() } label: {
                    Label("Friskmeldinger etter golfturen", systemImage: "stethoscope")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(OutlineButton(color: Theme.red))

                invitedSection(a)
                if a.counts.accepted > 0 { GolfBusAdminSection(admin: a) }
                if let l = a.legevakt { LegevaktAdminSection(legevakt: l) }
                injurySection(a)
                if let b = a.blodprove { BlodproveAdminSection(admin: b) }
                if let s = a.scores { GolfScoreAdminSection(admin: s) }
                selectSection(a)
                infoSection
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .task {
            await store.loadGuests()
            await store.loadGolfAdmin()
            info = store.golfAdmin?.info
        }
        .refreshable { await store.loadGolfAdmin() }
        .sheet(item: $journalFor) { inv in GolfJournalEditor(invite: inv).environmentObject(store) }
        .confirmationDialog("Sende innkallingen?", isPresented: $confirmSend, titleVisibility: .visible) {
            Button("Send til \(store.golfAdmin?.counts.selected ?? 0) valgte") {
                Task { sentCount = await store.sendGolfInvites() }
            }
        } message: {
            Text("Bare de valgte får et varsel («Du er innkalt 🩺») og ser innkallingen. Ingen andre merker noe.")
        }
        .confirmationDialog("Fjerne \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible) {
            Button("Fjern", role: .destructive) {
                if let r = removing { Task { await store.removeGolfGuest(r.guestId) } }
            }
        } message: {
            Text(removing?.status == "accepted" ? "Han har sagt ja. Golf-fanen forsvinner for ham, og plassen blir ledig." : "Invitasjonen forsvinner for ham.")
        }
    }

    // Valgte og inviterte, med status.
    @ViewBuilder
    private func invitedSection(_ a: GolfAdmin) -> some View {
        if !a.invites.isEmpty {
            Heading(text: "Innkalt", size: 20)
            ForEach(a.invites) { inv in
                HStack(spacing: 12) {
                    GuestAvatar(name: inv.name, photoUrl: inv.photoUrl, size: 36, zoomable: false)
                    VStack(alignment: .leading) {
                        Text(inv.name).font(.system(size: 15, weight: .semibold))
                        Text(label(inv.status)).font(.system(size: 13)).foregroundStyle(inv.status == "accepted" ? Theme.red : Theme.muted)
                        if let d = inv.journal?.diagnosis, !d.isEmpty {
                            Text("Diagnose: \(d)").font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                    }
                    Spacer()
                    Button { journalFor = inv } label: {
                        Image(systemName: inv.journal == nil ? "cross.case" : "cross.case.fill").font(.system(size: 20))
                    }
                    .foregroundStyle(Theme.red)
                    .accessibilityLabel("Skriv pasientjournal for \(inv.name)")
                    Button { removing = inv } label: { Image(systemName: "xmark.circle").font(.system(size: 20)) }
                        .foregroundStyle(Theme.muted)
                }
                .card()
            }
            Text("Trykk på \(Image(systemName: "cross.case")) for å skrive pasientjournalen. Deltakerne ser den i Golf-fanen.")
                .font(.system(size: 13)).foregroundStyle(Theme.muted)
            if a.counts.selected > 0 {
                Button("Send innkalling til \(a.counts.selected) valgte") { confirmSend = true }
                    .buttonStyle(PrimaryButton(color: Theme.red))
            }
            if let sentCount {
                Text("Sendt til \(sentCount). Du får et varsel når de svarer.").font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
        }
    }

    // «Meld inn skade»: knappen er skjult for laget til Fredrik åpner legevakten.
    @ViewBuilder
    private func injurySection(_ a: GolfAdmin) -> some View {
        Heading(text: "Meld inn skade", size: 20)
        Toggle("Åpne legevakten for laget", isOn: Binding(
            get: { a.info.injuriesOpen ?? false },
            set: { on in
                // Lagrer bare bryteren, ikke tekst du holder på å endre lenger ned.
                var next = a.info
                next.injuriesOpen = on
                info?.injuriesOpen = on
                let toSave = next
                Task { _ = await store.saveGolfInfo(toSave) }
            }
        ))
        .tint(Theme.red)
        Text("Når legevakten er åpen, får de som har sagt ja en knapp i Golf-fanen der de sender inn bilder av hverandre. Bare de og du ser bildene, og ingen får varsel.")
            .font(.system(size: 13)).foregroundStyle(Theme.muted)
        NavigationLink { GolfInjuriesHostView() } label: {
            HStack {
                Label("Skademeldinger (\(a.injuries ?? 0))", systemImage: "bandage")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
            }
            .foregroundStyle(Theme.ink)
            .card()
        }
        .buttonStyle(.plain)
    }

    // Gjester som ikke er valgt ennå.
    @ViewBuilder
    private func selectSection(_ a: GolfAdmin) -> some View {
        let taken = Set(a.invites.map(\.guestId))
        let rest = store.guests.filter { !$0.isHost && !taken.contains($0.id) }
        Heading(text: "Velg pasienter", size: 20)
        Text("Trykk på en gjest for å velge ham. Ingenting sendes før du trykker «Send innkalling».")
            .font(.system(size: 14)).foregroundStyle(Theme.muted)
        ForEach(rest) { g in
            Button { Task { await store.selectGolfGuest(g.id) } } label: {
                HStack(spacing: 12) {
                    GuestAvatar(name: g.name, photoUrl: g.photoUrl, size: 36, zoomable: false)
                    Text(g.name).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Image(systemName: "plus.circle").font(.system(size: 20)).foregroundStyle(Theme.red)
                }
                .foregroundStyle(Theme.ink)
                .card()
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var infoSection: some View {
        if let binding = Binding($info) {
            Heading(text: "Innkallingen", size: 20)
            Text("Timekortet viser alltid «Behandling: Golf og alkohol» og «Pasienten skal ikke kjøre selv», i tillegg til tid og oppmøte.")
                .font(.system(size: 13)).foregroundStyle(Theme.muted)
            Button("Fyll inn forslag til klinikktekst") {
                info?.title = ClinicCopy.title
                info?.inviteText = ClinicCopy.inviteText
            }
            .buttonStyle(OutlineButton(color: Theme.red))
            field("Tittel", binding.title)
            field("Når", binding.whenText)
            field("Oppmøte", binding.meetText)
            field("Invitasjonstekst", binding.inviteText, lines: 4...10)
            field("Svarfrist (valgfri)", binding.deadline)
            field("Dette betaler de selv", binding.costText, lines: 2...4)
            field("Omtrentlig greenfee (valgfri), f.eks. «ca. 800 kr»", binding.greenfee)
            Heading(text: "Dine notater", size: 20)
            Text("Buss og program er skjult for gjestene til du slår på bryteren under. Banen avslører du selv på bussen, under «På bussen».")
                .font(.system(size: 14)).foregroundStyle(Theme.muted)
            field("Golfbane", binding.course, lines: 1...4)
            field("Buss", binding.busText, lines: 2...6)
            field("Program", binding.program, lines: 3...10)
            Toggle("Vis buss og program for de som har sagt ja", isOn: binding.revealDetails).tint(Theme.red)
            Button(saved ? "Lagret" : "Lagre") {
                Task {
                    if let info, await store.saveGolfInfo(info) { saved = true; hideKeyboard() }
                }
            }
            .buttonStyle(PrimaryButton())
            .onChange(of: info) { saved = false }
        }
    }

    private func field(_ title: String, _ text: Binding<String>, lines: ClosedRange<Int> = 1...3) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.brown)
            TextField(title, text: text, prompt: fieldPrompt(title), axis: .vertical).lineLimit(lines).field()
        }
    }

    private func label(_ status: String) -> String {
        switch status {
        case "selected": return "Valgt, ikke sendt"
        case "invited": return "Innkalt, har ikke svart"
        case "accepted": return "Innlagt 🩺"
        case "declined": return "Avbestilte timen"
        default: return status
        }
    }
}

// MARK: - Lag og bane på bussen

/// Det deltakerne ser: lagene og banen når Fredrik har kunngjort dem, ellers en teaser.
struct GolfBusReveal: View {
    let golf: GolfState
    let myId: Int?

    var body: some View {
        if let course = golf.course, !course.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("BEHANDLINGSSTED", systemImage: "flag.fill").font(.system(size: 12, weight: .semibold)).tracking(1.5).foregroundStyle(Clinic.green)
                Text(course).font(Theme.title(24).weight(.bold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }

        if let teams = golf.teams, !teams.isEmpty {
            Heading(text: "Behandlingsteamene", size: 20)
            ForEach(teams) { team in
                ClinicTeamCard(team: team, mine: team.id == golf.myTeamId, myId: myId)
            }
        }

        let waitingTeams = golf.teamsAnnounced != true
        let waitingCourse = golf.courseRevealed != true
        if waitingTeams || waitingCourse {
            let what = waitingTeams && waitingCourse ? "Behandlingsteam og behandlingssted" : waitingTeams ? "Behandlingsteamene" : "Behandlingsstedet"
            Label("\(what) avsløres i sykebussen. 🚑", systemImage: "lock.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Clinic.label)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
        }
    }
}

/// Vertens del: sett lagene, og kunngjør lag og bane på bussen.
struct GolfBusAdminSection: View {
    @EnvironmentObject var store: Store
    let admin: GolfAdmin
    @State private var editing = false
    @State private var confirm: String?

    private var teamsAnnounced: Bool { admin.info.teamsAnnounced == true }
    private var courseRevealed: Bool { admin.info.courseRevealed == true }
    private var teams: [GolfTeam] { (admin.teams ?? []).filter { !$0.players.isEmpty } }

    var body: some View {
        Heading(text: "På bussen", size: 20)
        Text("Lagene og banen er skjult for deltakerne til du kunngjør dem her. Bare de som har sagt ja får et varsel.")
            .font(.system(size: 14)).foregroundStyle(Theme.muted)

        if teams.isEmpty {
            Text("Ingen lag ennå.").font(.system(size: 15)).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
        } else {
            Text(teamsAnnounced ? "Slik ser deltakerne lagene:" : "Forhåndsvisning, bare for deg til du kunngjør lagene:")
                .font(.system(size: 13)).foregroundStyle(Theme.muted)
            ForEach(teams) { t in ClinicTeamCard(team: t, compact: true) }
        }
        Button(teams.isEmpty ? "Sett lagene" : "Endre lagene") { editing = true }
            .buttonStyle(OutlineButton())

        announceRow(what: "teams", done: teamsAnnounced, doLabel: "Kunngjør lagene", doneLabel: "Lagene er kunngjort ✓", ready: !teams.isEmpty,
                    missing: "Sett lagene først.")
        announceRow(what: "course", done: courseRevealed, doLabel: "Avslør banen", doneLabel: "Banen er avslørt ✓", ready: !admin.info.course.trimmingCharacters(in: .whitespaces).isEmpty,
                    missing: "Skriv inn banen under «Dine notater» først.")

        Color.clear.frame(height: 0)
            .sheet(isPresented: $editing) { GolfTeamsEditor(admin: admin).environmentObject(store) }
            .confirmationDialog(confirm == "teams" ? "Kunngjøre lagene nå?" : "Avsløre banen nå?",
                                isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
                Button(confirm == "teams" ? "Kunngjør lagene" : "Avslør banen") {
                    if let c = confirm { Task { _ = await store.announceGolf(c) } }
                }
            } message: {
                Text("Alle som har sagt ja ser det med en gang og får et varsel.")
            }
    }

    @ViewBuilder
    private func announceRow(what: String, done: Bool, doLabel: String, doneLabel: String, ready: Bool, missing: String) -> some View {
        if done {
            HStack {
                Text(doneLabel).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.red)
                Spacer()
                Button("Skjul igjen") { Task { _ = await store.announceGolf(what, on: false) } }
                    .font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            .card()
        } else {
            Button(doLabel) { confirm = what }
                .buttonStyle(PrimaryButton(color: Theme.red))
                .disabled(!ready)
            if !ready { Text(missing).font(.system(size: 13)).foregroundStyle(Theme.muted) }
        }
    }
}

/// Fredrik setter lagene selv: antall lag, navn, og hvem som spiller på hvilket lag.
struct GolfTeamsEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let admin: GolfAdmin
    @State private var count = 4
    @State private var names: [Int: String] = [:]
    @State private var teamOf: [Int: Int] = [:]
    @State private var loaded = false
    @State private var previewing = false

    struct Person: Identifiable { let id: Int; let name: String; let photoUrl: String? }

    /// De som kan stå på et lag: de som har sagt ja, og Fredrik selv.
    private var people: [Person] {
        var list = admin.invites.filter { $0.status == "accepted" }.map { Person(id: $0.guestId, name: $0.name, photoUrl: $0.photoUrl) }
        if let host = store.guests.first(where: { $0.isHost }) ?? (store.guest?.isHost == true ? store.guest : nil) {
            list.insert(Person(id: host.id, name: host.name, photoUrl: host.photoUrl), at: 0)
        }
        return list
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper("Antall lag: \(count)", value: $count, in: 1...8)
                }
                ForEach(1...count, id: \.self) { n in
                    Section {
                        TextField("Navn på lag \(n) (valgfritt)", text: Binding(get: { names[n] ?? "" }, set: { names[n] = $0 }))
                        let members = people.filter { teamOf[$0.id] == n }
                        if members.isEmpty {
                            Text("Ingen spillere ennå").foregroundStyle(Theme.muted)
                        }
                        ForEach(members) { p in row(p) }
                    } header: {
                        Text("Lag \(n)")
                    }
                }
                let rest = people.filter { teamOf[$0.id].map { $0 > count } ?? true }
                if !rest.isEmpty {
                    Section("Uten lag") {
                        ForEach(rest) { p in row(p) }
                    }
                }
                Section {
                    Button {
                        previewing = true
                    } label: {
                        Label("Se lagene slik deltakerne ser dem", systemImage: "eye")
                    }
                    .disabled(previewTeams.isEmpty)
                }
            }
            .navigationTitle("Lagene")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lagre") {
                        Task {
                            let all = people
                            let teams: [(id: Int, name: String, guestIds: [Int])] = (1...count).map { n in
                                (id: n, name: (names[n] ?? "").trimmingCharacters(in: .whitespaces),
                                 guestIds: all.filter { teamOf[$0.id] == n }.map { $0.id })
                            }
                            if await store.saveGolfTeams(teams) { dismiss() }
                        }
                    }
                }
            }
            .sheet(isPresented: $previewing) { preview }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                let existing = admin.teams ?? []
                if let maxId = existing.map(\.id).max() { count = maxId }
                for t in existing {
                    names[t.id] = t.name
                    for p in t.players { teamOf[p.id] = t.id }
                }
            }
        }
    }

    /// Lagene slik de står i redigeringen nå, også før du har lagret.
    private var previewTeams: [GolfTeam] {
        (1...count).compactMap { n in
            let players = people.filter { teamOf[$0.id] == n }.map { GolfPlayer(id: $0.id, name: $0.name, photoUrl: $0.photoUrl) }
            return players.isEmpty ? nil : GolfTeam(id: n, name: (names[n] ?? "").trimmingCharacters(in: .whitespaces), players: players)
        }
    }

    private var preview: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Ikke lagret ennå. Deltakerne ser ingenting før du kunngjør lagene.")
                        .font(.system(size: 13)).foregroundStyle(Theme.muted)
                    ForEach(previewTeams) { ClinicTeamCard(team: $0) }
                }
                .padding(16)
            }
            .background(Clinic.background)
            .navigationTitle("Behandlingsteamene")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { previewing = false } } }
        }
    }

    private func row(_ p: Person) -> some View {
        Menu {
            ForEach(1...count, id: \.self) { n in
                Button {
                    teamOf[p.id] = n
                } label: {
                    if teamOf[p.id] == n { Label(names[n].flatMap { $0.isEmpty ? nil : $0 } ?? "Lag \(n)", systemImage: "checkmark") }
                    else { Text(names[n].flatMap { $0.isEmpty ? nil : $0 } ?? "Lag \(n)") }
                }
            }
            Button("Uten lag") { teamOf[p.id] = nil }
        } label: {
            HStack(spacing: 10) {
                GuestAvatar(name: p.name, photoUrl: p.photoUrl, size: 32, zoomable: false)
                Text(p.name).foregroundStyle(Theme.ink)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").foregroundStyle(Theme.muted)
            }
        }
    }
}

// MARK: - Lagene som avdelinger

/// Et lag som en avdeling på klinikken: avdelingsnummer, lagnavn og et pasientarmbånd per spiller
/// med bilde, fullt navn og pasientnummer. Brukes i Klinikken, hos verten og i forhåndsvisningen.
struct ClinicTeamCard: View {
    let team: GolfTeam
    var mine = false
    var myId: Int? = nil
    /// Mindre bilder og ingen bunntekst, for vertens oversikt.
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 14) {
            HStack(alignment: .top, spacing: 10) {
                ClinicCross(size: compact ? 22 : 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AVDELING \(team.id) · BEHANDLINGSTEAM")
                        .font(.system(size: 11, weight: .bold)).tracking(1.5).foregroundStyle(Clinic.green)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(team.title)
                        .font(Theme.title(compact ? 20 : 26).weight(.bold))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                if mine { ClinicStamp(text: "Ditt team", size: 11).padding(.top, 4) }
            }
            PulseLine().stroke(Clinic.green.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                .frame(height: 12).accessibilityHidden(true)
            if team.players.isEmpty {
                Text("Ingen pasienter innlagt ennå.").font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            VStack(spacing: 8) {
                ForEach(team.players) { p in
                    PatientWristband(player: p, isMe: p.id == myId, compact: compact)
                }
            }
            if !compact {
                HStack {
                    Text(team.players.count == 1 ? "1 pasient innlagt" : "\(team.players.count) pasienter innlagt")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Clinic.label)
                    Spacer()
                    Text("Sign. Dr. Fredrik").font(.system(size: 13, design: .serif).italic()).foregroundStyle(Theme.muted)
                }
            }
        }
        .clinicCard(padding: compact ? 14 : 16)
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(mine ? Clinic.green : .clear, lineWidth: 2.5))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(team.title)\(mine ? ", ditt team" : ""): \(team.players.map(\.name).joined(separator: ", "))")
    }
}

/// Pasientarmbåndet: bilde, fullt navn og pasientnummer, med strekkode i enden.
/// Gjester uten profilbilde får initialene sine (GuestAvatar).
struct PatientWristband: View {
    let player: GolfPlayer
    var isMe = false
    var compact = false

    var body: some View {
        let size: CGFloat = compact ? 40 : 52
        HStack(spacing: 12) {
            GuestAvatar(name: player.name, photoUrl: player.photoUrl, size: size, zoomable: !compact)
                .overlay(Circle().stroke(Color.white, lineWidth: 2.5))
                .shadow(color: Clinic.greenDark.opacity(0.25), radius: 3, y: 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(isMe ? "\(player.name) (deg)" : player.name)
                    .font(.system(size: compact ? 15 : 17, weight: .semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(2).minimumScaleFactor(0.85)
                Text(patientNumber(player.id))
                    .font(.system(size: 10, weight: .medium, design: .monospaced)).tracking(1).foregroundStyle(Clinic.label)
            }
            Spacer(minLength: 6)
            WristbandBarcode(seed: player.id).frame(width: 30, height: compact ? 20 : 26)
        }
        .padding(.leading, 5).padding(.trailing, 14).padding(.vertical, 5)
        .background(Capsule(style: .continuous).fill(Clinic.background))
        .overlay(Capsule(style: .continuous).stroke(Clinic.band, lineWidth: 1.5))
    }
}

/// Pynt: en strekkode som er lik for samme pasient hver gang.
struct WristbandBarcode: View {
    let seed: Int
    var body: some View {
        Canvas { ctx, size in
            var v = UInt64(truncatingIfNeeded: seed) &* 2_654_435_761 &+ 97
            var x: CGFloat = 0
            while x < size.width {
                v = v &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let w = min(CGFloat((v >> 33) % 3 + 1), size.width - x)
                ctx.fill(Path(CGRect(x: x, y: 0, width: w, height: size.height)), with: .color(Theme.ink.opacity(0.7)))
                x += w + CGFloat((v >> 41) % 2 + 1)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Meld inn skade

struct GolfPatient: Decodable, Identifiable, Equatable {
    let id: Int
    let name: String
    let photoUrl: String?
    var firstName: String { name.components(separatedBy: " ").first ?? name }
}

struct GolfInjury: Decodable, Identifiable, Equatable {
    let id: Int
    let reporter: String
    let patient: GolfPatient?
    let mediaUrl: String
    let mediaType: String
    let caption: String
    let createdAt: String
    let mine: Bool
    let canDelete: Bool
}

/// Svaret fra /golf/injuries. Er legevakten stengt, er listene tomme for alle utenom Fredrik.
struct GolfInjuries: Decodable, Equatable {
    let open: Bool
    let patients: [GolfPatient]
    let injuries: [GolfInjury]
}

/// Den hemmelige knappen i Golf-fanen på festkvelden.
struct InjuryReportButton: View {
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "bandage.fill").font(.system(size: 28))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Meld inn skade").font(Theme.title(20).weight(.semibold))
                    Text("Dokumenter skaden med bilde. Bare pasientene ser det.").font(.system(size: 14)).opacity(0.85)
                }
                Spacer()
                Image(systemName: "camera.fill")
            }
            .clinicHeroCard()
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $open) { InjuryReportView() }
    }
}

/// Skjemaet: bilde, hvem det gjelder og en kort diagnose.
struct InjuryReportView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var media: PickedMedia?
    @State private var patientId: Int?
    @State private var caption = ""
    @State private var saving = false

    var body: some View {
        Screen(title: "Meld inn skade", eyebrow: "Legevakten · skademelding", background: Clinic.background, eyebrowColor: Clinic.green) {
            MediaPickerField(media: $media)

            Text("Hvem er pasienten?").font(.system(size: 13, weight: .semibold)).foregroundStyle(Clinic.label)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(store.golfInjuries?.patients ?? []) { p in
                        Button { patientId = patientId == p.id ? nil : p.id } label: {
                            VStack(spacing: 4) {
                                GuestAvatar(name: p.name, photoUrl: p.photoUrl, size: 52, zoomable: false)
                                    .overlay(Circle().stroke(Clinic.green, lineWidth: patientId == p.id ? 3 : 0))
                                Text(p.firstName).font(.system(size: 12, weight: patientId == p.id ? .bold : .regular)).lineLimit(1)
                            }
                            .frame(width: 62)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(patientId == p.id ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }

            TextField("Diagnose", text: $caption, prompt: fieldPrompt("Diagnose (valgfri), f.eks. «Akutt dansegulv-skade»"), axis: .vertical)
                .lineLimit(1...4).field()

            Button(saving ? (media?.isVideo == true ? "Laster opp video …" : "Sender …") : "Send til legevakten") {
                guard let media else { return }
                saving = true
                Task {
                    if await store.reportInjury(media: media, patientId: patientId, caption: caption) { dismiss() }
                    saving = false
                }
            }
            .buttonStyle(PrimaryButton(color: Clinic.green))
            .disabled(media == nil || saving)
            Button("Avbryt") { dismiss() }.buttonStyle(OutlineButton())
        }
        .task { if store.golfInjuries == nil { await store.loadGolfInjuries() } }
    }
}

/// Skadeprotokollen: alle meldingene, nyeste først.
struct GolfInjuryFeed: View {
    @EnvironmentObject var store: Store
    let injuries: [GolfInjury]
    @State private var deleting: GolfInjury?

    var body: some View {
        Heading(text: "Skadeprotokollen", size: 20)
        if injuries.isEmpty {
            Text("Ingen skader meldt ennå. Legen anser det som et tidsspørsmål.")
                .font(.system(size: 14)).foregroundStyle(Theme.muted)
        }
        ForEach(injuries) { x in
            VStack(alignment: .leading, spacing: 10) {
                RemoteMedia(path: x.mediaUrl, type: x.mediaType, height: 260, zoomable: true)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                HStack(spacing: 10) {
                    if let p = x.patient {
                        GuestAvatar(name: p.name, photoUrl: p.photoUrl, size: 30, zoomable: false)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(x.patient.map { "Pasient: \($0.name)" } ?? "Ukjent pasient")
                            .font(.system(size: 15, weight: .semibold))
                        Text("Meldt inn av \(x.mine ? "deg" : x.reporter) · \(relativeTime(x.createdAt))")
                            .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    if x.canDelete {
                        Button { deleting = x } label: { Image(systemName: "trash").font(.system(size: 17)) }
                            .foregroundStyle(Theme.muted)
                            .accessibilityLabel("Slett skademeldingen")
                    }
                }
                if !x.caption.isEmpty {
                    Text(x.caption).font(Theme.title(18))
                }
            }
            .card()
        }
        .confirmationDialog("Slette bildet?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Slett", role: .destructive) {
                if let d = deleting { Task { await store.deleteInjury(d.id) } }
            }
        } message: {
            Text("Bildet forsvinner for hele laget.")
        }
    }
}

/// Fredriks oversikt over skademeldingene. Han ser dem også når legevakten er stengt, og kan slette alle.
struct GolfInjuriesHostView: View {
    @EnvironmentObject var store: Store
    @State private var reporting = false

    var body: some View {
        Screen(title: "Skademeldinger", eyebrow: "Golf-repair · legevakten") {
            if let inj = store.golfInjuries {
                Text(inj.open ? "Legevakten er åpen. Laget ser bildene." : "Legevakten er stengt. Bare du ser bildene nå.")
                    .font(.system(size: 14, weight: .semibold))
                Button("Meld inn skade selv") { reporting = true }.buttonStyle(PrimaryButton(color: Theme.red))
                GolfInjuryFeed(injuries: inj.injuries)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .task { await store.loadGolfInjuries() }
        .refreshable { await store.loadGolfInjuries() }
        .sheet(isPresented: $reporting) { InjuryReportView().environmentObject(store) }
    }
}

// MARK: - Klinikkpreg

/// Golf-repair er dag 2 og har egne farger: sykehushvitt, mint og golfgrønt.
/// Rødt brukes bare på kors, stempler og det som er akutt (legevakten).
enum Clinic {
    static let background = Color(red: 0.953, green: 0.969, blue: 0.965) // #f3f7f6
    static let green = Color(red: 0.184, green: 0.490, blue: 0.388)      // #2f7d63
    static let greenLight = Color(red: 0.247, green: 0.639, blue: 0.498) // #3fa37f
    static let greenDark = Color(red: 0.122, green: 0.369, blue: 0.290)  // #1f5e4a
    static let band = Color(red: 0.498, green: 0.796, blue: 0.706)      // #7fcbb4
    static let label = Color(red: 0.310, green: 0.561, blue: 0.494)      // #4f8f7e
    static let cross = Color(red: 0.816, green: 0.192, blue: 0.176)      // #d0312d
}

/// Forslag til tekst som Fredrik kan fylle inn i Vert › Golf-repair og rette på før han lagrer.
enum ClinicCopy {
    static let title = "Golf-repair"
    static let inviteText = "Dr. Fredrik har gått gjennom lørdagen din og kaller deg inn til behandling dagen derpå. Diagnose: lørdagen. Resten er underlagt taushetsplikt, også overfor de andre gjestene."
}

/// Pasientnummeret i journalen, f.eks. «PAS.NR. 50-012».
func patientNumber(_ id: Int) -> String { String(format: "PAS.NR. 50-%03d", id) }

/// Hvitt kors på rød flate, klinikkens merke.
struct ClinicCross: View {
    var size: CGFloat = 24
    var body: some View {
        Image(systemName: "cross.fill")
            .font(.system(size: size * 0.55, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(Clinic.cross))
            .accessibilityHidden(true)
    }
}

/// EKG-kurve: flat linje med ett hjerteslag på midten.
struct PulseLine: Shape {
    func path(in r: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [
            (0.36, 0), (0.40, -0.18), (0.44, 0), (0.48, 0), (0.50, 0.3), (0.54, -0.5),
            (0.57, 0.45), (0.60, 0), (0.67, 0), (0.71, -0.2), (0.75, 0), (1, 0),
        ]
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        for (x, y) in points { p.addLine(to: CGPoint(x: r.minX + r.width * x, y: r.midY + r.height * y)) }
        return p
    }
}

/// Brevhodet på klinikkens skjemaer: kors, navn og EKG-kurve.
struct ClinicLetterhead: View {
    var subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                ClinicCross(size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("DR. FREDRIKS KLINIKK").font(.system(size: 12, weight: .bold)).tracking(2).foregroundStyle(Clinic.green)
                    Text(subtitle).font(.system(size: 12, design: .serif).italic()).foregroundStyle(Theme.muted)
                }
                Spacer()
            }
            PulseLine().stroke(Clinic.green.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                .frame(height: 14).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Et rødt stempel, som på et skjema.
struct ClinicStamp: View {
    let text: String
    var size: CGFloat = 16
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: size, weight: .heavy, design: .monospaced)).tracking(2)
            .foregroundStyle(Clinic.cross)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Clinic.cross, lineWidth: 2.5))
            .rotationEffect(.degrees(-7))
            .opacity(0.85)
            .accessibilityHidden(true)
    }
}

/// Invitasjonsteksten som en henvisning fra klinikken, med stempel i hjørnet.
struct ClinicReferral: View {
    let text: String
    let stamp: String
    var body: some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ClinicLetterhead(subtitle: "Henvisning til golf-repair")
                Text(text).font(.system(size: 16)).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .center) {
                    ClinicStamp(text: stamp, size: 13)
                    Spacer()
                    Text("Sign. Dr. Fredrik, overlege").font(.system(size: 13, design: .serif).italic()).foregroundStyle(Theme.muted)
                }
            }
            .clinicCard()
        }
    }
}

extension View {
    /// Grønt, hevet kort i golf-repair, i stedet for det røde festkortet.
    func clinicHeroCard(padding: CGFloat = 16, radius: CGFloat = 20) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
            .background(LinearGradient(colors: [Clinic.greenLight, Clinic.green, Clinic.greenDark],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .bevel(cornerRadius: radius, light: 0.25)
            .shadow(color: Clinic.greenDark.opacity(0.4), radius: 12, y: 10)
    }

    /// Hvitt journalark med rød stripe øverst, hevet som de andre kortene.
    func clinicCard(padding: CGFloat = 16, radius: CGFloat = 20) -> some View {
        self.padding(padding)
            .padding(.top, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Theme.ink)
            .background(Color.white)
            .overlay(alignment: .top) { Rectangle().fill(Clinic.band).frame(height: 6) }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .bevel(cornerRadius: radius, light: 1, dark: Theme.paperDark)
            .shadow(color: Theme.ink.opacity(0.22), radius: 10, y: 8)
    }
}
