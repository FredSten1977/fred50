import SwiftUI

// Lagscore og vinner av golf-repair. Scoren føres i en annen app under runden; etterpå
// taster Fredrik inn én sluttscore per lag her. Høyest poengsum vinner, og lag med lik
// poengsum deler plassen. Deltakerne ser ingenting før han kårer vinneren; serveren sender
// ikke scoren før det.

struct GolfStanding: Decodable, Identifiable, Equatable {
    let id: Int
    let name: String
    let score: Int?
    let rank: Int?
    let winner: Bool
    let players: [GolfPlayer]
}

/// Resultatlisten i Golf-fanen. Kommer først når Fredrik har kåret vinneren.
struct GolfResult: Decodable, Equatable {
    let announcedAt: String
    let teams: [GolfStanding]
    let winnerTeamIds: [Int]
    let myTeamId: Int?
}

/// Vertens oversikt: alle lag, også de uten score.
struct GolfScoresAdmin: Decodable, Equatable {
    let announcedAt: String?
    let teams: [GolfStanding]
    let winnerTeamIds: [Int]
}

extension Store {
    private struct ScoresResponse: Decodable { let scores: GolfScoresAdmin }

    /// nil fjerner scoren til laget.
    func saveGolfScore(team: Int, _ score: Int?) async -> Bool {
        await run {
            let body: [String: Any] = ["score": score.map { $0 as Any } ?? NSNull()]
            golfAdmin?.scores = (try await API.shared.request("POST", "/golf/admin/scores/\(team)", body: body) as ScoresResponse).scores
        }
    }

    /// Kårer vinneren (on: true) eller trekker kåringen tilbake uten varsel (on: false).
    /// test: true gir bare Fredrik et varsel, og ingenting blir synlig for deltakerne.
    func announceGolfWinner(on: Bool = true, test: Bool = false) async -> Bool {
        await run {
            golfAdmin?.scores = (try await API.shared.request("POST", "/golf/admin/winner", body: ["on": on, "test": test]) as ScoresResponse).scores
        }
    }
}

// MARK: - Golf-fanen

/// Øverst i Golf-fanen når vinneren er kåret: vinnerlaget og hele listen.
struct GolfResultSection: View {
    @EnvironmentObject var store: Store
    let result: GolfResult

    private var winners: [GolfStanding] { result.teams.filter(\.winner) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            winnerCard
            Heading(text: "Resultatliste", size: 20)
            GolfStandingsList(teams: result.teams, myTeamId: result.myTeamId)
        }
    }

    private var winnerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("🏆").font(.system(size: 34)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(winners.count > 1 ? "DELT SEIER · FRISKEST AV ALLE" : "VINNER · FRISKEST AV ALLE")
                        .font(.system(size: 12, weight: .semibold)).tracking(2).opacity(0.85)
                    Text(winners.map(\.name).joined(separator: " og "))
                        .font(Theme.title(26).weight(.bold)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if let score = winners.first?.score {
                Text("\(score) poeng").font(.system(size: 17, weight: .semibold).monospacedDigit())
            }
            let players = winners.flatMap(\.players)
            if !players.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8, alignment: .top)], alignment: .leading, spacing: 12) {
                    ForEach(players) { p in
                        VStack(spacing: 5) {
                            GuestAvatar(name: p.name, photoUrl: p.photoUrl, size: 56, zoomable: false)
                                .overlay(Circle().stroke(Color.white, lineWidth: 2.5))
                                .shadow(color: Clinic.greenDark.opacity(0.5), radius: 4, y: 3)
                            Text(p.name)
                                .font(.system(size: 13, weight: .semibold)).multilineTextAlignment(.center)
                                .lineLimit(2).minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            if let mine = result.myTeamId, result.winnerTeamIds.contains(mine) {
                Text("Det er laget ditt! Gratulerer med full bedring.")
                    .font(.system(size: 14, weight: .semibold))
            }
        }
        .clinicHeroCard()
        .accessibilityElement(children: .combine)
    }
}

/// Lagene etter plassering, med poeng. Brukes både i Golf-fanen og hos verten.
struct GolfStandingsList: View {
    let teams: [GolfStanding]
    var myTeamId: Int?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(teams.enumerated()), id: \.element.id) { i, t in
                row(t)
                if i < teams.count - 1 { Divider().overlay(Theme.line) }
            }
        }
        .clinicCard()
    }

    private func row(_ t: GolfStanding) -> some View {
        HStack(spacing: 12) {
            Text(t.winner ? "🏆" : t.rank.map { "\($0)." } ?? "–")
                .font(.system(size: 15, weight: .bold).monospacedDigit())
                .foregroundStyle(Theme.muted).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.id == myTeamId ? "\(t.name) (ditt lag)" : t.name)
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                if !t.players.isEmpty {
                    HStack(spacing: 6) {
                        HStack(spacing: -8) {
                            ForEach(t.players.prefix(5)) { p in
                                GuestAvatar(name: p.name, photoUrl: p.photoUrl, size: 24, zoomable: false)
                                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                            }
                        }
                        Text(t.players.map { $0.name.components(separatedBy: " ").first ?? $0.name }.joined(separator: ", "))
                            .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                }
            }
            Spacer()
            Text(t.score.map(String.init) ?? "–")
                .font(.system(size: 18, weight: .bold).monospacedDigit())
                .foregroundStyle(t.winner ? Clinic.green : Theme.ink)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Verten

/// Vert › Golf-repair: tast inn sluttscoren per lag og kår vinneren.
struct GolfScoreAdminSection: View {
    @EnvironmentObject var store: Store
    let admin: GolfScoresAdmin
    @State private var inputs: [Int: String] = [:]
    @State private var saved: Set<Int> = []
    @State private var confirmAnnounce = false
    @State private var confirmUndo = false

    var body: some View {
        Heading(text: "Lagscore og vinner", size: 20)
        Text(status).font(.system(size: 14)).foregroundStyle(Theme.muted)

        if admin.teams.isEmpty {
            Text("Sett lagene først.").font(.system(size: 14)).foregroundStyle(Theme.muted)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(admin.teams.sorted { $0.id < $1.id }.enumerated()), id: \.element.id) { i, t in
                    scoreRow(t)
                    if i < admin.teams.count - 1 { Divider().overlay(Theme.line) }
                }
            }
            .card()

            if !admin.winnerTeamIds.isEmpty {
                Text(admin.announcedAt == nil ? "Forhåndsvisning, bare for deg til du kårer vinneren:" : "Slik ser deltakerne det:")
                    .font(.system(size: 13)).foregroundStyle(Theme.muted)
                GolfStandingsList(teams: admin.teams.filter { $0.score != nil })
            }

            if admin.announcedAt == nil {
                Button("Kår vinneren") { confirmAnnounce = true }
                    .buttonStyle(RaisedButton(color: Theme.red))
                    .disabled(admin.winnerTeamIds.isEmpty)
                Button("Send prøvevarsel til meg selv") { Task { _ = await store.announceGolfWinner(test: true) } }
                    .buttonStyle(OutlineButton())
                    .disabled(admin.winnerTeamIds.isEmpty)
            } else {
                Button("Skjul resultatet igjen") { confirmUndo = true }
                    .buttonStyle(OutlineButton())
            }
        }
        Color.clear.frame(height: 0)
            .onAppear { for t in admin.teams { inputs[t.id] = t.score.map(String.init) ?? "" } }
            .confirmationDialog("Kåre vinneren nå?", isPresented: $confirmAnnounce, titleVisibility: .visible) {
                Button("Kår \(winnerNames)") { Task { _ = await store.announceGolfWinner() } }
            } message: {
                Text("De som er med på golfturen får et varsel («Vinneren er kåret 🏆») og ser resultatlisten. Du kan rette scoren etterpå.")
            }
            .confirmationDialog("Skjule resultatet?", isPresented: $confirmUndo, titleVisibility: .visible) {
                Button("Skjul", role: .destructive) { Task { _ = await store.announceGolfWinner(on: false) } }
            } message: {
                Text("Resultatlisten forsvinner for deltakerne. Ingen får varsel.")
            }
    }

    private var winnerNames: String {
        admin.teams.filter(\.winner).map(\.name).joined(separator: " og ")
    }

    private var status: String {
        let scored = admin.teams.filter { $0.score != nil }.count
        if admin.announcedAt != nil { return "Vinneren er kåret. Deltakerne ser resultatlisten. Endrer du en score, ser de den nye med en gang." }
        return "Tast inn sluttscoren fra golfappen. Høyest poengsum vinner, likt gir delt plass. \(scored) av \(admin.teams.count) lag har score. Ingen ser noe før du kårer vinneren."
    }

    private func scoreRow(_ t: GolfStanding) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(t.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(t.players.isEmpty ? "Ingen spillere" : t.players.map { $0.name.components(separatedBy: " ").first ?? $0.name }.joined(separator: ", "))
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer()
            if changed(t) {
                Button("Lagre") { save(t.id) }
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Clinic.green)
            } else if saved.contains(t.id) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Clinic.green)
            }
            TextField("Poeng", text: Binding(get: { inputs[t.id] ?? "" }, set: { inputs[t.id] = $0; saved.remove(t.id) }))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                .frame(width: 80)
                .padding(.vertical, 6).padding(.horizontal, 8)
                .background(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
        }
        .padding(.vertical, 8)
    }

    private func save(_ id: Int) {
        let raw = (inputs[id] ?? "").trimmingCharacters(in: .whitespaces)
        let score: Int? = raw.isEmpty ? nil : Int(raw)
        if !raw.isEmpty && score == nil { store.error = "Skriv inn poengsummen som et helt tall"; return }
        Task { if await store.saveGolfScore(team: id, score) { saved.insert(id) } }
    }

    /// Sant når feltet er endret og ikke lagret.
    private func changed(_ t: GolfStanding) -> Bool {
        let raw = (inputs[t.id] ?? "").trimmingCharacters(in: .whitespaces)
        return raw != (t.score.map(String.init) ?? "")
    }
}
