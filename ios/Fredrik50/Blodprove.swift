import SwiftUI

// Blodprøven søndag (golf-repair), en del av legevakten.
// 1. Om morgenen svarer pasientene på noen spørsmål om formen og får en laboratorierapport.
// 2. Ved bussdøra åpner verten gjetningen: de gjetter promillen fra lørdagen og blåser.
//    Verten taster inn målingen.
// 3. Verten viser resultatene: gjetning mot måling, hvem som var nærmest, og resepten
//    (fordelen i konkurransen) til de tre med høyest måling.
// Tippingen: mens gjetningen er åpen, tipper hver deltaker hvem andre som får høyest måling.
// Riktig vinner gir 2 mulligans, riktig andreplass 1. Låses ved første måling.
// Hemmeligholdet styres av serveren: før verten åpner gjetningen, får appen ingen felt om
// promille, måling eller resept. Appen sier aldri noe om hvem som kan kjøre.

struct BlodproveOption: Decodable, Equatable, Identifiable {
    let key: String
    let label: String
    var id: String { key }
}

struct LabValue: Decodable, Equatable, Identifiable {
    let name: String
    let value: String
    let ref: String
    /// "H", "L", "!!" eller nil.
    let flag: String?
    var id: String { name }
}

struct LabDiagnosis: Decodable, Equatable {
    let title: String
    let text: String
}

struct BlodproveResult: Decodable, Equatable, Identifiable {
    let id: Int
    let name: String
    let photoUrl: String?
    let guess: Double?
    let measured: Double?
    let miss: Double?
    let prescriptionRank: Int?
    let prescription: String?
    let closest: Bool
    let diagnosis: LabDiagnosis
}

struct LabReport: Decodable, Equatable {
    /// Kommer bare etter at pasienten har gjettet.
    var guess: Double?
    let sleepHours: Int?
    let headache: Int?
    let wayHome: String?
    let wayHomeLabel: String?
    let lastDrink: String?
    let lastDrinkLabel: String?
    let answeredAt: String?
    let lab: [LabValue]
    let diagnosis: LabDiagnosis
    var result: BlodproveResult?
    let disclaimer: String
}

/// En deltaker man kan tippe på.
struct BetPick: Decodable, Equatable, Identifiable {
    let id: Int
    let name: String
    let photoUrl: String?
}

/// Hvem en deltaker tippet på, og hva det ga.
struct BetResult: Decodable, Equatable, Identifiable {
    let id: Int
    let name: String
    let photoUrl: String?
    let betOnId: Int
    let betOnName: String
    /// Plassen til den man tippet på (1 = høyest måling), nil om ikke målt.
    let betOnPlace: Int?
    let mulligans: Int
}

/// Samlet antall mulligans for én person: resepten pluss tippingen.
struct MulliganTotal: Decodable, Equatable, Identifiable {
    let id: Int
    let name: String
    let photoUrl: String?
    let prescription: Int
    let bet: Int
    let total: Int
}

struct Blodprove: Decodable, Equatable {
    struct Options: Decodable, Equatable {
        let wayHome: [BlodproveOption]
        let lastDrink: [BlodproveOption]
    }
    let taken: Int
    let patients: Int
    let options: Options
    let mine: LabReport?
    /// nil til verten åpner gjetningen. false når du har blåst.
    var guessOpen: Bool?
    var revealed: Bool?
    var results: [BlodproveResult]?
    /// Tipset ditt. Feltene om tipping kommer først når verten har åpnet gjetningen.
    var bet: BetPick?
    var betOpen: Bool?
    var betPrizes: [Int]?
    /// Bare mens tippingen er åpen.
    var betOptions: [BetPick]?
    var bets: [BetResult]?
    var mulligans: [MulliganTotal]?
}

/// Vertens oversikt (kommer i GET /golf/admin).
struct BlodproveAdmin: Decodable, Equatable {
    struct Sample: Decodable, Equatable, Identifiable {
        let id: Int
        let name: String
        let photoUrl: String?
        let answeredAt: String?
        let guess: Double?
        let measured: Double?
        let measuredAt: String?
        var betOnId: Int?
        var betOnName: String?
    }
    let guessOpenAt: String?
    let revealedAt: String?
    let prizes: [String]
    let samples: [Sample]
    let results: [BlodproveResult]
    var betLocked: Bool?
    var bets: [BetResult]?
    var mulligans: [MulliganTotal]?
}

enum Promille {
    /// 0.8 → "0,80 ‰"
    static func text(_ v: Double) -> String {
        String(format: "%.2f ‰", v).replacingOccurrences(of: ".", with: ",")
    }

    /// "0,75" eller "0.75" → 0.75. Tom tekst → nil.
    static func parse(_ s: String) -> Double?? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if t.isEmpty { return .some(nil) }
        guard let v = Double(t), v >= 0, v <= 5 else { return nil }
        return .some(v)
    }
}

extension Store {
    private struct BlodproveResponse: Decodable { let blodprove: Blodprove }
    private struct BlodproveAdminResponse: Decodable { let blodprove: BlodproveAdmin }

    private func refreshAdminIfHost() async throws {
        if isHost { golfAdmin = try await API.shared.request("GET", "/golf/admin") }
    }

    func sendBlodprove(sleepHours: Int, headache: Int, wayHome: String, lastDrink: String) async -> Bool {
        await run {
            let body: [String: Any] = ["sleep_hours": sleepHours, "headache": headache, "way_home": wayHome, "last_drink": lastDrink]
            let b = (try await API.shared.request("POST", "/golf/blodprove", body: body) as BlodproveResponse).blodprove
            golf?.legevakt?.blodprove = b
            try await refreshAdminIfHost()
        }
    }

    func sendPromilleGuess(_ guess: Double) async -> Bool {
        await run {
            let b = (try await API.shared.request("POST", "/golf/blodprove/guess", body: ["guess": guess]) as BlodproveResponse).blodprove
            golf?.legevakt?.blodprove = b
            try await refreshAdminIfHost()
        }
    }

    /// Tipset på hvem som får høyest måling. nil fjerner tipset.
    func sendBet(_ guestId: Int?) async -> Bool {
        await run {
            let body: [String: Any] = ["guest_id": guestId.map { $0 as Any } ?? NSNull()]
            let b = (try await API.shared.request("POST", "/golf/blodprove/bet", body: body) as BlodproveResponse).blodprove
            golf?.legevakt?.blodprove = b
            try await refreshAdminIfHost()
        }
    }

    /// Verten ved bussdøra. nil fjerner målingen.
    func saveMeasurement(guestId: Int, _ measured: Double?) async -> Bool {
        await run {
            let body: [String: Any] = ["measured": measured.map { $0 as Any } ?? NSNull()]
            let b = (try await API.shared.request("POST", "/golf/admin/blodprove/\(guestId)/measure", body: body) as BlodproveAdminResponse).blodprove
            golfAdmin?.blodprove = b
        }
    }

    func setBlodproveGuessing(_ open: Bool) async -> Bool {
        await run {
            let b = (try await API.shared.request("POST", "/golf/admin/blodprove/guessing", body: ["open": open]) as BlodproveAdminResponse).blodprove
            golfAdmin?.blodprove = b
        }
    }

    func setBlodproveRevealed(_ revealed: Bool) async -> Bool {
        await run {
            let b = (try await API.shared.request("POST", "/golf/admin/blodprove/reveal", body: ["revealed": revealed]) as BlodproveAdminResponse).blodprove
            golfAdmin?.blodprove = b
            await loadGolf()
        }
    }

    func saveBlodprovePrizes(_ prizes: [String]) async -> Bool {
        await run {
            let b = (try await API.shared.request("POST", "/golf/admin/blodprove/prizes", body: ["prizes": prizes]) as BlodproveAdminResponse).blodprove
            golfAdmin?.blodprove = b
        }
    }
}

// MARK: - Pasientens side

/// Skjemaet, laboratorierapporten, gjetningen og fasiten. Står under akuttlisten.
struct BlodprovePanel: View {
    @EnvironmentObject var store: Store
    let blodprove: Blodprove
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Heading(text: "Laboratoriet", size: 20)
            if blodprove.guessOpen == true { GuessCard(current: blodprove.mine?.guess) }
            if blodprove.betOpen != nil && blodprove.revealed != true { BetCard(blodprove: blodprove) }
            if let mine = blodprove.mine, !editing {
                LabReportCard(report: mine, waiting: blodprove.guessOpen == false && blodprove.revealed != true)
                if blodprove.revealed != true {
                    Button("Endre svarene") { editing = true }.buttonStyle(OutlineButton())
                }
            } else if blodprove.revealed != true {
                BlodproveForm(options: blodprove.options, existing: blodprove.mine) { editing = false }
            }
            Text("\(blodprove.taken) av \(blodprove.patients) har tatt blodprøven.")
                .font(.system(size: 13)).foregroundStyle(Theme.muted)
            if let results = blodprove.results { BlodproveResults(results: results) }
            if let bets = blodprove.bets { BetResults(bets: bets, mulligans: blodprove.mulligans ?? []) }
        }
    }
}

/// Tippingen ved bussdøra: hvem andre får høyest måling? Låses ved første måling.
struct BetCard: View {
    @EnvironmentObject var store: Store
    let blodprove: Blodprove
    @State private var sending: Int?

    private var prizes: [Int] { blodprove.betPrizes ?? [2, 1] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("TIPPING").font(.system(size: 12, weight: .semibold)).tracking(2).foregroundStyle(Clinic.label)
            Text("Hvem blåser høyest?").font(Theme.title(21).weight(.semibold))
            Text("Tipp én av de andre. Riktig vinner gir \(Self.mulligans(prizes.first ?? 2)), riktig andreplass \(Self.mulligans(prizes.count > 1 ? prizes[1] : 1)).")
                .font(.system(size: 13)).foregroundStyle(Theme.muted)
            if blodprove.betOpen == true, let options = blodprove.betOptions {
                VStack(spacing: 0) {
                    ForEach(Array(options.enumerated()), id: \.element.id) { i, o in
                        option(o)
                        if i < options.count - 1 { Divider().overlay(Theme.line) }
                    }
                }
                Text("Du kan bytte til den første målingen er tastet inn.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            } else if let b = blodprove.bet {
                Text("Ditt tips: \(b.name). Tippingen er låst.").font(.system(size: 14, weight: .semibold)).foregroundStyle(Clinic.green)
            } else {
                Text("Tippingen er låst. Du rakk ikke å tippe.").font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
        }
        .clinicCard()
    }

    private func option(_ o: BetPick) -> some View {
        let chosen = blodprove.bet?.id == o.id
        return Button {
            sending = o.id
            Task {
                _ = await store.sendBet(chosen ? nil : o.id)
                sending = nil
            }
        } label: {
            HStack(spacing: 12) {
                GuestAvatar(name: o.name, photoUrl: o.photoUrl, size: 34, zoomable: false)
                Text(o.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer()
                if sending == o.id {
                    ProgressView()
                } else {
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20)).foregroundStyle(chosen ? Clinic.green : Theme.muted)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(sending != nil)
    }

    static func mulligans(_ n: Int) -> String { n == 1 ? "1 mulligan" : "\(n) mulligans" }
}

/// Utfallet av tippingen og samlet antall mulligans per person.
struct BetResults: View {
    @EnvironmentObject var store: Store
    let bets: [BetResult]
    let mulligans: [MulliganTotal]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !bets.isEmpty {
                Heading(text: "Tippingen", size: 20)
                VStack(spacing: 0) {
                    ForEach(Array(bets.enumerated()), id: \.element.id) { i, b in
                        HStack(spacing: 12) {
                            GuestAvatar(name: b.name, photoUrl: b.photoUrl, size: 34, zoomable: false)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name(b.id, b.name)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                Text("Tippet \(b.betOnName)\(place(b.betOnPlace))").font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            Spacer()
                            Text(b.mulligans > 0 ? "+\(b.mulligans)" : "–")
                                .font(.system(size: 16, weight: .bold).monospacedDigit())
                                .foregroundStyle(b.mulligans > 0 ? Clinic.green : Theme.muted)
                        }
                        .padding(.vertical, 6)
                        if i < bets.count - 1 { Divider().overlay(Theme.line) }
                    }
                }
                .clinicCard()
            }
            if !mulligans.isEmpty {
                Heading(text: "Mulligans i dag", size: 20)
                Text("Resepten og tippingen lagt sammen.").font(.system(size: 13)).foregroundStyle(Theme.muted)
                VStack(spacing: 0) {
                    ForEach(Array(mulligans.enumerated()), id: \.element.id) { i, m in
                        HStack(spacing: 12) {
                            GuestAvatar(name: m.name, photoUrl: m.photoUrl, size: 34, zoomable: false)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name(m.id, m.name)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                Text("℞ \(m.prescription) · tipping \(m.bet)").font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Text("\(m.total)").font(.system(size: 20, weight: .bold).monospacedDigit()).foregroundStyle(Clinic.cross)
                        }
                        .padding(.vertical, 6)
                        .accessibilityElement(children: .combine)
                        if i < mulligans.count - 1 { Divider().overlay(Theme.line) }
                    }
                }
                .clinicCard()
            }
        }
    }

    private func name(_ id: Int, _ name: String) -> String { id == store.guest?.id ? "\(name) (deg)" : name }

    private func place(_ p: Int?) -> String {
        switch p {
        case 1: return " 🥇"
        case 2: return " 🥈"
        case nil: return " (ikke målt)"
        default: return ""
        }
    }
}

/// Spørsmålene om formen. Ingenting om promille her.
struct BlodproveForm: View {
    @EnvironmentObject var store: Store
    let options: Blodprove.Options
    let existing: LabReport?
    var done: () -> Void
    @State private var sleep = 6
    @State private var headache = 3
    @State private var wayHome: String?
    @State private var lastDrink: String?
    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("🩸").font(.system(size: 30))
                VStack(alignment: .leading, spacing: 2) {
                    Text("BLODPRØVE").font(.system(size: 12, weight: .semibold)).tracking(2).foregroundStyle(Theme.muted)
                    Text("Fyll ut før prøvetaking").font(Theme.title(21).weight(.semibold))
                }
            }
            Stepper("Søvn i natt: \(sleep) timer", value: $sleep, in: 0...14)
                .font(.system(size: 15, weight: .semibold))
            VStack(alignment: .leading, spacing: 8) {
                Text("Hodepine").font(.system(size: 15, weight: .semibold))
                HStack(spacing: 8) {
                    ForEach(1...5, id: \.self) { n in
                        Button("\(n)") { headache = n }.buttonStyle(ChipButton(on: headache == n))
                    }
                }
                Text("1 er klar i toppen, 5 er hammer og meisel.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            chips("Hvordan kom du deg hjem?", options.wayHome, $wayHome)
            chips("Hva var det siste du drakk?", options.lastDrink, $lastDrink)
            Button {
                guard let w = wayHome, let d = lastDrink else { return }
                sending = true
                Task {
                    if await store.sendBlodprove(sleepHours: sleep, headache: headache, wayHome: w, lastDrink: d) { done() }
                    sending = false
                }
            } label: {
                if sending { ProgressView().tint(Theme.cream) } else { Text("Send til laboratoriet") }
            }
            .buttonStyle(RaisedButton(color: Clinic.green))
            .disabled(wayHome == nil || lastDrink == nil || sending)
            .opacity(wayHome == nil || lastDrink == nil ? 0.5 : 1)
        }
        .clinicCard()
        .onAppear {
            if let e = existing {
                sleep = e.sleepHours ?? sleep
                headache = e.headache ?? headache
                wayHome = e.wayHome
                lastDrink = e.lastDrink
            }
        }
    }

    private func chips(_ title: String, _ list: [BlodproveOption], _ value: Binding<String?>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold))
            FlowChips(items: list, selected: value)
        }
    }
}

/// Enkel flyt av valgknapper over flere linjer.
private struct FlowChips: View {
    let items: [BlodproveOption]
    @Binding var selected: String?
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 8)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(items) { o in
                Button(o.label) { selected = o.key }
                    .buttonStyle(ChipButton(on: selected == o.key))
            }
        }
    }
}

/// Laboratorierapporten med analyser, flagg og diagnose.
struct LabReportCard: View {
    let report: LabReport
    /// Har blåst, venter på at verten viser svaret.
    var waiting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ClinicLetterhead(subtitle: "Laboratoriet · blodprøve")
            HStack {
                Text("LABORATORIERAPPORT").font(.system(size: 11, weight: .semibold)).tracking(2).foregroundStyle(Clinic.label)
                Spacer()
                Text(report.result == nil ? "Foreløpig svar" : "Endelig svar")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Clinic.green)
            }
            VStack(spacing: 0) {
                ForEach(report.lab) { v in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(v.name).font(.system(size: 14, weight: .semibold))
                            Text("Ref.: \(v.ref)").font(.system(size: 11)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Text(v.value).font(.system(size: 14).monospacedDigit()).multilineTextAlignment(.trailing)
                        Text(v.flag ?? "").font(.system(size: 13, weight: .heavy)).foregroundStyle(Clinic.cross).frame(width: 22)
                    }
                    .padding(.vertical, 6)
                    Divider().overlay(Theme.line)
                }
                if let r = report.result, let m = r.measured {
                    HStack {
                        Text("Fasit fra bussdøra").font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Text(Promille.text(m)).font(.system(size: 14, weight: .bold).monospacedDigit())
                    }
                    .padding(.vertical, 6)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("DIAGNOSE").font(.system(size: 11, weight: .semibold)).tracking(2).foregroundStyle(Clinic.label)
                Text(report.diagnosis.title).font(Theme.title(20).weight(.semibold))
                Text(report.diagnosis.text).font(.system(size: 14))
            }
            if let rx = report.result?.prescription {
                Text("℞ Resept: \(rx)")
                    .font(.system(size: 15, weight: .bold))
                    .clinicHeroCard(padding: 12, radius: 14)
            }
            if waiting {
                Text("Prøven er analysert. Svaret kommer snart.").font(.system(size: 13, weight: .semibold)).foregroundStyle(Clinic.green)
            }
            Text(report.disclaimer).font(.system(size: 11)).foregroundStyle(Theme.muted)
        }
        .clinicCard()
    }
}

/// Gjetningen ved bussdøra. Vises bare når serveren sier at den er åpen.
struct GuessCard: View {
    @EnvironmentObject var store: Store
    let current: Double?
    @State private var guess = 0.5
    @State private var sending = false
    @State private var sent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PRØVETAKING").font(.system(size: 12, weight: .semibold)).tracking(2).opacity(0.8)
            Text("Hva var promillen din i går?").font(Theme.title(21).weight(.semibold))
            Text("Gjett før du blåser. Nærmest fasiten vinner.").font(.system(size: 13)).opacity(0.85)
            Text(Promille.text(guess))
                .font(.system(size: 34, weight: .bold).monospacedDigit())
                .frame(maxWidth: .infinity)
            Slider(value: $guess, in: 0...3, step: 0.05).tint(Theme.cream)
            Button {
                sending = true
                Task {
                    sent = await store.sendPromilleGuess((guess * 100).rounded() / 100)
                    sending = false
                }
            } label: {
                if sending { ProgressView().tint(Clinic.green) } else { Text(current == nil ? "Lever gjetningen" : "Endre gjetningen") }
            }
            .buttonStyle(OutlineButton(color: Clinic.green))
            .disabled(sending)
            if let c = current {
                Text("Levert: \(Promille.text(c)). Gå og blås.").font(.system(size: 14, weight: .semibold))
            }
        }
        .clinicHeroCard()
        .onAppear { if let c = current { guess = c } }
    }
}

/// Fasiten: nærmest først, med resept og medaljer.
struct BlodproveResults: View {
    @EnvironmentObject var store: Store
    let results: [BlodproveResult]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading(text: "Fasiten", size: 20)
            Text("Nærmest gjetning øverst. ℞ er resept på en fordel i konkurransen.")
                .font(.system(size: 13)).foregroundStyle(Theme.muted)
            VStack(spacing: 0) {
                ForEach(Array(results.enumerated()), id: \.element.id) { i, r in
                    row(i + 1, r)
                    if i < results.count - 1 { Divider().overlay(Theme.line) }
                }
            }
            .clinicCard()
        }
    }

    private func row(_ rank: Int, _ r: BlodproveResult) -> some View {
        let isMe = r.id == store.guest?.id
        return HStack(spacing: 12) {
            Text(r.closest ? "🎯" : "\(rank)")
                .font(.system(size: 15, weight: .bold).monospacedDigit())
                .foregroundStyle(Theme.muted).frame(width: 24)
            GuestAvatar(name: r.name, photoUrl: r.photoUrl, size: 38, zoomable: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(isMe ? "\(r.name) (deg)" : r.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(r.diagnosis.title).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1)
                Text(detail(r)).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.muted)
                if let rx = r.prescription {
                    Text("℞ \(rx)").font(.system(size: 13, weight: .bold)).foregroundStyle(Clinic.cross)
                }
            }
            Spacer()
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ r: BlodproveResult) -> String {
        let g = r.guess.map(Promille.text) ?? "ingen"
        let m = r.measured.map(Promille.text) ?? "–"
        return "Gjettet \(g) · Målt \(m)"
    }
}

// MARK: - Vertens side

/// Bussdøra: åpne gjetningen, tast inn målinger raskt, skriv resepten og vis resultatene.
struct BlodproveAdminSection: View {
    @EnvironmentObject var store: Store
    let admin: BlodproveAdmin
    @State private var inputs: [Int: String] = [:]
    @State private var prizes: [String] = ["", "", ""]
    @State private var saved: Set<Int> = []
    @FocusState private var focused: Int?

    var body: some View {
        Heading(text: "Blodprøven på bussen", size: 20)
        Text(status).font(.system(size: 14)).foregroundStyle(Theme.muted)

        Button(admin.guessOpenAt == nil ? "Åpne gjetningen (ved bussdøra)" : "Lukk gjetningen") {
            Task { _ = await store.setBlodproveGuessing(admin.guessOpenAt == nil) }
        }
        .buttonStyle(OutlineButton())

        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(admin.samples.enumerated()), id: \.element.id) { i, s in
                measureRow(s)
                if i < admin.samples.count - 1 { Divider().overlay(Theme.line) }
            }
        }
        .card()
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Lagre og neste") { saveFocused() }.fontWeight(.semibold)
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("Resepten til de tre med høyest måling").font(.system(size: 15, weight: .semibold))
            Text("Laget ser den først når du viser resultatene.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            ForEach(0..<3, id: \.self) { i in
                TextField("Plass \(i + 1)", text: $prizes[i], prompt: fieldPrompt("Plass \(i + 1)")).field()
            }
            Button("Lagre resepten") { Task { _ = await store.saveBlodprovePrizes(prizes) } }
                .buttonStyle(OutlineButton())
                .disabled(prizes.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty } || prizes == admin.prizes)
        }

        Button(admin.revealedAt == nil ? "Vis resultatene for laget" : "Skjul resultatene igjen") {
            Task { _ = await store.setBlodproveRevealed(admin.revealedAt == nil) }
        }
        .buttonStyle(RaisedButton(color: admin.revealedAt == nil ? Theme.red : Theme.ink))

        if !admin.results.isEmpty {
            Text("Forhåndsvisning, bare for deg til du viser den:").font(.system(size: 13)).foregroundStyle(Theme.muted)
            BlodproveResults(results: admin.results)
            if let bets = admin.bets { BetResults(bets: bets, mulligans: admin.mulligans ?? []) }
        }
        Color.clear.frame(height: 0)
            .onAppear {
                prizes = admin.prizes
                for s in admin.samples { inputs[s.id] = s.measured.map(Self.edit) ?? "" }
            }
    }

    private var status: String {
        let measured = admin.samples.filter { $0.measured != nil }.count
        if admin.revealedAt != nil { return "Resultatene vises for laget." }
        if admin.guessOpenAt != nil && admin.betLocked != true && measured == 0 {
            let bets = admin.samples.filter { $0.betOnId != nil }.count
            return "Gjetningen og tippingen er åpen. \(bets) har tippet. Tippingen låses når du taster inn første måling."
        }
        if admin.guessOpenAt != nil { return "Gjetningen er åpen. \(measured) av \(admin.samples.count) har blåst. Laget ser ingen tall før du viser resultatene." }
        return "Laget vet ingenting om promille før du åpner gjetningen. Gjør det når de går på bussen, og tast inn målingen når hver har blåst."
    }

    private static func edit(_ v: Double) -> String {
        String(format: "%.2f", v).replacingOccurrences(of: ".", with: ",")
    }

    private func measureRow(_ s: BlodproveAdmin.Sample) -> some View {
        HStack(spacing: 10) {
            GuestAvatar(name: s.name, photoUrl: s.photoUrl, size: 34, zoomable: false)
            VStack(alignment: .leading, spacing: 1) {
                Text(s.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(s.guess.map { "Gjettet \(Promille.text($0))" } ?? "Har ikke gjettet")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                Text(s.betOnName.map { "Tipper \($0)" } ?? "Har ikke tippet")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer()
            if saved.contains(s.id) { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.oliveTile) }
            TextField("0,00", text: Binding(get: { inputs[s.id] ?? "" }, set: { inputs[s.id] = $0; saved.remove(s.id) }))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                .frame(width: 70)
                .field(padding: 8)
                .focused($focused, equals: s.id)
            Text("‰").foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 6)
    }

    /// Lagrer feltet som er i fokus og hopper til neste person.
    private func saveFocused() {
        guard let id = focused else { return }
        let ids = admin.samples.map(\.id)
        let next = ids.firstIndex(of: id).flatMap { $0 + 1 < ids.count ? ids[$0 + 1] : nil }
        focused = next
        guard let parsed = Promille.parse(inputs[id] ?? "") else {
            store.error = "Skriv en promille mellom 0 og 5, for eksempel 0,45."
            return
        }
        Task { if await store.saveMeasurement(guestId: id, parsed) { saved.insert(id) } }
    }
}
