import SwiftUI

/// Byggnummeret til denne appen (CURRENT_PROJECT_VERSION), eller 0 hvis det mangler.
let appBuildNumber: Int = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0

/// Sjekker om dette bygget er eldre enn det eldste verten tillater.
/// Svarer ikke serveren, virker appen som vanlig: bare et klart svar kan sperre.
@MainActor
final class UpdateGate: ObservableObject {
    @Published private(set) var minBuild: Int?
    @Published private(set) var testflightURL = URL(string: "https://testflight.apple.com/join/bbCuApZf")!

    var isOutdated: Bool {
        guard let minBuild, appBuildNumber > 0 else { return false }
        return appBuildNumber < minBuild
    }

    struct Info: Decodable { let minBuild: Int?; let testflightUrl: String? }

    func check() async {
        do {
            let info: Info = try await API.shared.request("GET", "/app/version")
            minBuild = info.minBuild
            if let s = info.testflightUrl, let u = URL(string: s), u.scheme == "https" { testflightURL = u }
        } catch {
            // Ingen kontakt eller eldre backend: ingen sperre.
            minBuild = nil
        }
    }
}

/// Dekker hele appen når bygget er for gammelt. Verten sperres aldri (se RootView).
struct UpdateRequiredView: View {
    @EnvironmentObject var gate: UpdateGate
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 20)
            Stamp(size: 96)
            Heading(text: "Du må oppdatere appen", size: 28).multilineTextAlignment(.center)
            Text("Det har kommet en ny versjon av Fredrik 50. Trykk på knappen under, og så «Oppdater» i TestFlight. Så er du tilbake med en gang.")
                .font(.system(size: 15)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Button {
                // Gjestelenken åpner Fredrik 50 i TestFlight-appen, med «Oppdater»-knappen.
                openURL(gate.testflightURL)
            } label: {
                Label("Oppdater i TestFlight", systemImage: "arrow.down.circle").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButton(color: Theme.red))
            Text("Tips: Slå på «Automatiske oppdateringer» for Fredrik 50 i TestFlight, så skjer dette av seg selv neste gang.")
                .font(.system(size: 13)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Text("Du har bygg \(appBuildNumber). Eldste som virker er \(gate.minBuild ?? 0).")
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.cream.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
    }
}

// MARK: Verten styrer grensen

struct GuestBuild: Decodable, Identifiable {
    let id: Int
    let name: String
    let appBuild: Int?
    let appSeenAt: String?
}

struct AppBuilds: Decodable {
    let minBuild: Int?
    let guests: [GuestBuild]
}

struct AppUpdateAdminView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var gate: UpdateGate
    @State private var builds: AppBuilds?
    @State private var chosen = appBuildNumber
    @State private var busy = false

    var body: some View {
        Screen(title: "Krev oppdatering") {
            VStack(alignment: .leading, spacing: 8) {
                Text(statusText).font(.system(size: 16, weight: .semibold))
                Text("Gjester med et eldre bygg får en skjerm som sier at de må oppdatere, med en knapp til TestFlight. Du sperres aldri selv. Skjermen virker bare for dem som har bygg 35 eller nyere; eldre bygg må oppdatere selv.")
                    .font(.system(size: 13)).foregroundStyle(Theme.muted)
            }.card()

            VStack(alignment: .leading, spacing: 12) {
                Stepper(value: $chosen, in: 1...max(appBuildNumber, 1)) {
                    Text("Eldste tillatte bygg: \(chosen)").font(.system(size: 15, weight: .semibold))
                }
                Text("Du har selv bygg \(appBuildNumber), så grensen kan ikke være høyere enn det.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                Button("Krev bygg \(chosen) eller nyere") { Task { await save(chosen) } }
                    .buttonStyle(PrimaryButton(color: Theme.red))
                    .disabled(busy || appBuildNumber == 0)
                if builds?.minBuild != nil {
                    Button("Skru av kravet") { Task { await save(nil) } }
                        .buttonStyle(OutlineButton())
                        .disabled(busy)
                }
            }.card()

            if let builds {
                Heading(text: "Gjestenes bygg", size: 18)
                Text(summary(builds)).font(.system(size: 13)).foregroundStyle(Theme.muted)
                ForEach(builds.guests) { g in
                    HStack {
                        Text(g.name).font(.system(size: 15))
                        Spacer()
                        Text(g.appBuild.map { "bygg \($0)" } ?? "eldre / ukjent")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(isBehind(g) ? Theme.red : Theme.muted)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private var statusText: String {
        guard let m = builds?.minBuild else { return "Ingen krav nå. Alle bygg virker." }
        return "Nå kreves bygg \(m) eller nyere."
    }

    private func isBehind(_ g: GuestBuild) -> Bool {
        (g.appBuild ?? 0) < (builds?.minBuild ?? chosen)
    }

    private func summary(_ b: AppBuilds) -> String {
        let limit = b.minBuild ?? chosen
        let behind = b.guests.filter { ($0.appBuild ?? 0) < limit }.count
        return "\(behind) av \(b.guests.count) gjester har eldre bygg enn \(limit) (eller har ikke åpnet appen siden bygg 35)."
    }

    private func load() async {
        await store.run {
            let b: AppBuilds = try await API.shared.request("GET", "/app/builds")
            builds = b
            if let m = b.minBuild { chosen = min(m, max(appBuildNumber, 1)) }
        }
    }

    private func save(_ value: Int?) async {
        busy = true
        defer { busy = false }
        let ok = await store.run {
            let v: Any = value.map { $0 as Any } ?? NSNull()
            _ = try await API.shared.request("POST", "/app/min-build", body: ["min_build": v], as: OK.self)
        }
        if ok {
            await load()
            await gate.check()
        }
    }
}
