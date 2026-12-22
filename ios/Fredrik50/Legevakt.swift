import SwiftUI

// Legevakten søndag morgen (golf-repair). Kl. 09:00 får laget varselet «Legevakten er åpen».
// Hver pasient melder dagsformen fra 1 til 10, og akuttlisten viser de dårligste øverst.
// Serveren sender legevakt først når den har åpnet, og bare til dem som har sagt ja.
// Verten ser den alltid under Vert › Golf-repair, og kan teste den før søndagen.

struct LegevaktPatient: Decodable, Identifiable, Equatable {
    let id: Int
    let name: String
    let photoUrl: String?
    /// nil til pasienten har meldt seg.
    let score: Int?
}

struct Legevakt: Decodable, Equatable {
    let opensAt: String
    let open: Bool
    let myScore: Int?
    let patients: [LegevaktPatient]
    /// Bare for verten: når varselet gikk ut.
    var notifiedAt: String?
    /// Blodprøven (Blodprove.swift). Valgfri, så appen tåler eldre backend.
    var blodprove: Blodprove?
}

/// Triage etter dagsform: 1 er verst.
enum Triage {
    static func label(_ score: Int) -> String {
        switch score {
        case ...2: return "Kritisk"
        case 3...4: return "Alvorlig"
        case 5...6: return "Under observasjon"
        case 7...8: return "Lettere skadet"
        default: return "Friskmeldt"
        }
    }

    static func color(_ score: Int) -> Color {
        switch score {
        case ...3: return Theme.red
        case 4...6: return Theme.brown
        default: return Theme.oliveTile
        }
    }
}

extension Store {
    /// Meld dagsformen. Oppdaterer både Golf-fanen og vertens side.
    func reportCondition(_ score: Int) async -> Bool {
        struct R: Decodable { let legevakt: Legevakt }
        return await run {
            let l = (try await API.shared.request("POST", "/golf/legevakt", body: ["score": score]) as R).legevakt
            golf?.legevakt = l
            if isHost { golfAdmin = try await API.shared.request("GET", "/golf/admin") }
        }
    }

    /// Sender «Legevakten er åpen» bare til verten selv.
    func sendLegevaktTest() async -> Bool {
        struct R: Decodable { let ok: Bool }
        return await run { _ = try await API.shared.request("POST", "/golf/admin/legevakt/test") as R }
    }
}

/// Dagsform-velgeren og akuttlisten. Brukes øverst i Golf-fanen og på vertens side.
struct LegevaktPanel: View {
    @EnvironmentObject var store: Store
    let legevakt: Legevakt
    @State private var sending: Int?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("🚑").font(.system(size: 30))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("LEGEVAKTEN ER ÅPEN").font(.system(size: 12, weight: .semibold)).tracking(2).opacity(0.8)
                        Text("Hvordan er formen i dag?").font(Theme.title(21).weight(.semibold))
                    }
                }
                Text("1 er kritisk, 10 er frisk som en fisk. Du kan endre det utover morgenen.")
                    .font(.system(size: 13)).opacity(0.85)
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(1...10, id: \.self) { n in scoreButton(n) }
                }
                if let my = legevakt.myScore {
                    Text("Du er meldt inn: \(my) · \(Triage.label(my))")
                        .font(.system(size: 14, weight: .semibold))
                }
            }
            .redCard()

            Heading(text: "Akuttlisten", size: 20)
            Text("De dårligste står øverst.").font(.system(size: 13)).foregroundStyle(Theme.muted)
            VStack(spacing: 0) {
                ForEach(Array(legevakt.patients.enumerated()), id: \.element.id) { i, p in
                    row(rank: i + 1, p)
                    if i < legevakt.patients.count - 1 { Divider().overlay(Theme.line) }
                }
            }
            .card()

            if let b = legevakt.blodprove { BlodprovePanel(blodprove: b) }
        }
    }

    private func scoreButton(_ n: Int) -> some View {
        let picked = legevakt.myScore == n
        return Button {
            sending = n
            Task {
                _ = await store.reportCondition(n)
                sending = nil
            }
        } label: {
            ZStack {
                Text("\(n)").font(.system(size: 18, weight: .bold)).opacity(sending == n ? 0 : 1)
                if sending == n { ProgressView().tint(Theme.red) }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(picked ? Theme.red : Theme.cream)
            .background(picked ? Theme.cream : Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(sending != nil)
        .accessibilityLabel("Dagsform \(n)")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func row(rank: Int, _ p: LegevaktPatient) -> some View {
        let isMe = p.id == store.guest?.id
        return HStack(spacing: 12) {
            Text(p.score == nil ? "–" : "\(rank)")
                .font(.system(size: 15, weight: .bold).monospacedDigit())
                .foregroundStyle(Theme.muted)
                .frame(width: 22)
            GuestAvatar(name: p.name, photoUrl: p.photoUrl, size: 38, zoomable: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(isMe ? "\(p.name) (deg)" : p.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(p.score.map(Triage.label) ?? "Ikke meldt ennå")
                    .font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
            Spacer()
            if let s = p.score {
                Text("\(s)")
                    .font(.system(size: 17, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Triage.color(s)))
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

/// Vertens del av Golf-repair-siden: status for varselet, testvarsel og listen.
struct LegevaktAdminSection: View {
    @EnvironmentObject var store: Store
    let legevakt: Legevakt
    @State private var testSent = false

    var body: some View {
        Heading(text: "Legevakten søndag morgen", size: 20)
        Text(status).font(.system(size: 14)).foregroundStyle(Theme.muted)
        Button(testSent ? "Testvarsel sendt til deg" : "Send testvarsel til meg") {
            Task { testSent = await store.sendLegevaktTest() }
        }
        .buttonStyle(OutlineButton())
        Text("Under ser du det laget ser når legevakten har åpnet. Du kan melde din egen form for å prøve.")
            .font(.system(size: 13)).foregroundStyle(Theme.muted)
        LegevaktPanel(legevakt: legevakt)
    }

    private var status: String {
        if legevakt.notifiedAt != nil { return "Varselet «Legevakten er åpen» er sendt til laget." }
        return "Kl. 09:00 søndag 25. april får alle som har sagt ja varselet «Legevakten er åpen». Før det ser de ingenting av dette. Testvarselet går bare til deg."
    }
}
