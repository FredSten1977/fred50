import PhotosUI
import SwiftUI

// Friskmeldingen etter golf-repair. Fredrik skriver en tittel (og en kort tekst) til hver
// deltaker og legger inn ett lagbilde per lag. Ingen ser noe før han trykker «Send»; da får
// deltakerne et varsel, og friskmeldingen ligger øverst i Golf-fanen. Serveren styrer hvem
// som ser hva, så gjester som ikke er med på golf-repair får aldri dataene.

struct GolfDischargeTeam: Decodable, Equatable {
    let id: Int
    let name: String
    let photoUrl: String?
}

struct GolfDischarge: Decodable, Identifiable, Equatable {
    let guestId: Int
    let name: String
    let photoUrl: String?
    var title: String
    var note: String
    let team: GolfDischargeTeam?
    var id: Int { guestId }
}

struct GolfDischargeAdmin: Decodable, Equatable {
    let sentAt: String?
    let discharges: [GolfDischarge]
    let teams: [GolfDischargeTeam]
}

extension Store {
    func loadGolfDischarges() async -> GolfDischargeAdmin? {
        var r: GolfDischargeAdmin?
        _ = await run { r = try await API.shared.request("GET", "/golf/admin/discharges") }
        return r
    }

    func saveGolfDischarge(guestId: Int, title: String, note: String) async -> GolfDischargeAdmin? {
        var r: GolfDischargeAdmin?
        _ = await run { r = try await API.shared.request("POST", "/golf/admin/discharges/\(guestId)", body: ["title": title, "note": note]) }
        return r
    }

    func setGolfTeamPhoto(team: Int, _ media: PickedMedia) async -> GolfDischargeAdmin? {
        var r: GolfDischargeAdmin?
        _ = await run {
            let key = try await API.shared.upload(media).key
            r = try await API.shared.request("POST", "/golf/admin/team-photo/\(team)", body: ["media_key": key])
        }
        return r
    }

    func removeGolfTeamPhoto(team: Int) async -> GolfDischargeAdmin? {
        var r: GolfDischargeAdmin?
        _ = await run { r = try await API.shared.request("DELETE", "/golf/admin/team-photo/\(team)") }
        return r
    }

    /// test: true gir bare Fredrik et varsel, og ingenting blir synlig for deltakerne.
    func sendGolfDischarges(test: Bool) async -> GolfDischargeAdmin? {
        var r: GolfDischargeAdmin?
        _ = await run { r = try await API.shared.request("POST", "/golf/admin/discharges-send", body: ["test": test]) }
        return r
    }

    func unsendGolfDischarges() async -> GolfDischargeAdmin? {
        var r: GolfDischargeAdmin?
        _ = await run { r = try await API.shared.request("DELETE", "/golf/admin/discharges-send") }
        return r
    }
}

// MARK: - Golf-fanen

/// Øverst i Golf-fanen når Fredrik har sendt friskmeldingene: din egen, og de andres.
struct GolfDischargeSection: View {
    @EnvironmentObject var store: Store
    let golf: GolfState
    @State private var open: GolfDischarge?

    var body: some View {
        if let all = golf.discharges, !all.isEmpty {
            VStack(alignment: .leading, spacing: 16) { content(all) }
                .sheet(item: $open) { d in
                    GolfDischargeView(discharge: d, winner: d.team.map { golf.result?.winnerTeamIds.contains($0.id) ?? false } ?? false)
                }
        }
    }

    @ViewBuilder
    private func content(_ all: [GolfDischarge]) -> some View {
        if let mine = all.first(where: { $0.guestId == store.guest?.id }) {
            Button { open = mine } label: {
                HStack(spacing: 14) {
                    Image(systemName: "stethoscope").font(.system(size: 28))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("DU ER FRISKMELDT").font(.system(size: 12, weight: .semibold)).tracking(2).opacity(0.8)
                        Text(mine.title).font(Theme.title(20).weight(.semibold)).multilineTextAlignment(.leading)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .clinicHeroCard()
            }
            .buttonStyle(.plain)
        }
        let others = all.filter { $0.guestId != store.guest?.id }
        if !others.isEmpty {
            Heading(text: "Friskmeldinger", size: 20)
            VStack(spacing: 0) {
                ForEach(others) { d in
                    Button { open = d } label: {
                        HStack(spacing: 12) {
                            GuestAvatar(name: d.name, photoUrl: d.photoUrl, size: 40, zoomable: false)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name).font(.system(size: 15, weight: .semibold))
                                Text(d.title).font(.system(size: 14)).foregroundStyle(Theme.muted).lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .card()
        }
    }
}

/// Selve friskmeldingen: lagbilde, tittel og Fredriks tekst, som et skjema fra legevakten.
struct GolfDischargeView: View {
    let discharge: GolfDischarge
    var preview = false
    /// Sant når laget hans vant golf-repair (og vinneren er kåret).
    var winner = false
    @Environment(\.dismiss) private var dismiss
    @State private var zoom = false

    var body: some View {
        Screen(title: discharge.name, eyebrow: preview ? "Forhåndsvisning · bare du ser dette" : "Friskmelding · golf-repair", background: Clinic.background, eyebrowColor: Clinic.green) {
            if let team = discharge.team, let url = API.shared.url(team.photoUrl) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let img): img.resizable().scaledToFit()
                    case .failure: EmptyView()
                    default: ProgressView().frame(maxWidth: .infinity, minHeight: 200).background(Theme.line)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .onTapGesture { zoom = true }
                .accessibilityLabel("Lagbilde av \(team.name)")
                .accessibilityAddTraits(.isButton)
                .fullScreenCover(isPresented: $zoom) { ZoomableImageViewer(url: url, caption: team.name) }
            } else {
                HStack {
                    Spacer()
                    GuestAvatar(name: discharge.name, photoUrl: discharge.photoUrl, size: 120)
                    Spacer()
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                ClinicLetterhead(subtitle: "Epikrise · golf-repair")
                Text("FRISKMELDT")
                    .font(.system(size: 22, weight: .heavy)).tracking(4).foregroundStyle(Clinic.cross)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Clinic.cross, lineWidth: 3))
                    .rotationEffect(.degrees(-4))
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                Text(discharge.title).font(Theme.title(26).weight(.bold)).fixedSize(horizontal: false, vertical: true)
                if !discharge.note.isEmpty {
                    Text(discharge.note).font(.system(size: 16)).fixedSize(horizontal: false, vertical: true)
                }
                if let team = discharge.team {
                    Label(team.name, systemImage: "person.3.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(Clinic.label)
                    if winner {
                        Text("🏆 Vinnerlaget · friskest av alle").font(.system(size: 15, weight: .bold)).foregroundStyle(Clinic.green)
                    }
                }
                HStack {
                    Text(patientNumber(discharge.guestId)).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.muted)
                    Spacer()
                    Text("Sign. Dr. Fredrik, overlege").font(.system(size: 15, design: .serif).italic()).foregroundStyle(Theme.muted)
                }
            }
            .clinicCard()

            Button("Lukk") { dismiss() }.buttonStyle(OutlineButton())
        }
    }
}

// MARK: - Verten

/// Vert › Golf-repair › Friskmeldinger. Lagbilder, titler og utsending.
struct GolfDischargeAdminView: View {
    @EnvironmentObject var store: Store
    @State private var admin: GolfDischargeAdmin?
    @State private var editing: GolfDischarge?
    @State private var confirmSend = false
    @State private var confirmUnsend = false
    @State private var message: String?

    var body: some View {
        Screen(title: "Friskmeldinger", eyebrow: "Etter golf-repair · bare for Fredrik") {
            if let a = admin {
                status(a)
                teamsSection(a)
                dischargesSection(a)
                sendSection(a)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .task { admin = await store.loadGolfDischarges() }
        .refreshable { if let a = await store.loadGolfDischarges() { admin = a } }
        .sheet(item: $editing) { d in
            GolfDischargeEditor(discharge: d) { updated in admin = updated }.environmentObject(store)
        }
        .confirmationDialog("Sende friskmeldingene?", isPresented: $confirmSend, titleVisibility: .visible) {
            Button("Send til \(recipients) deltakere") {
                Task {
                    if let a = await store.sendGolfDischarges(test: false) { admin = a; message = "Sendt. Deltakerne har fått et varsel." }
                }
            }
        } message: {
            Text("Alle som har fått en tittel, får varselet «Du er friskmeldt 🩺» og ser friskmeldingene i Golf-fanen. Ingen andre gjester merker noe.")
        }
        .confirmationDialog("Skjule friskmeldingene igjen?", isPresented: $confirmUnsend, titleVisibility: .visible) {
            Button("Skjul", role: .destructive) {
                Task { if let a = await store.unsendGolfDischarges() { admin = a; message = nil } }
            }
        } message: {
            Text("De forsvinner fra Golf-fanen. Ingen får varsel. Du kan sende dem på nytt senere.")
        }
    }

    private var recipients: Int {
        (admin?.discharges ?? []).filter { !$0.title.isEmpty && $0.guestId != store.guest?.id }.count
    }

    @ViewBuilder
    private func status(_ a: GolfDischargeAdmin) -> some View {
        let written = a.discharges.filter { !$0.title.isEmpty }.count
        if a.sentAt != nil {
            Label("Sendt. Deltakerne ser friskmeldingene i Golf-fanen.", systemImage: "checkmark.seal.fill")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.red)
        } else {
            Text("\(written) av \(a.discharges.count) har fått tittel. Ingen ser noe før du sender.")
                .font(.system(size: 14, weight: .semibold))
        }
    }

    @ViewBuilder
    private func teamsSection(_ a: GolfDischargeAdmin) -> some View {
        Heading(text: "Lagbilder", size: 20)
        if a.teams.isEmpty {
            Text("Når lagene er satt opp, kan du legge inn ett bilde per lag her.")
                .font(.system(size: 14)).foregroundStyle(Theme.muted)
        } else {
            ForEach(a.teams, id: \.id) { t in
                TeamPhotoRow(team: t) { updated in admin = updated }
            }
        }
    }

    @ViewBuilder
    private func dischargesSection(_ a: GolfDischargeAdmin) -> some View {
        Heading(text: "Titler", size: 20)
        Text("Trykk på en deltaker for å skrive tittelen, f.eks. «Dagens mirakel». Uten tittel får han ingen friskmelding.")
            .font(.system(size: 14)).foregroundStyle(Theme.muted)
        if a.discharges.isEmpty {
            Text("Ingen har sagt ja ennå.").font(.system(size: 14)).foregroundStyle(Theme.muted)
        }
        ForEach(a.discharges) { d in
            Button { editing = d } label: {
                HStack(spacing: 12) {
                    GuestAvatar(name: d.name, photoUrl: d.photoUrl, size: 36, zoomable: false)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.name).font(.system(size: 15, weight: .semibold))
                        Text(d.title.isEmpty ? "Ingen tittel ennå" : d.title)
                            .font(.system(size: 13)).foregroundStyle(d.title.isEmpty ? Theme.muted : Theme.red).lineLimit(1)
                        if let team = d.team {
                            Text(team.name).font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }
                    }
                    Spacer()
                    Image(systemName: d.title.isEmpty ? "square.and.pencil" : "checkmark.seal.fill").foregroundStyle(Theme.red)
                }
                .foregroundStyle(Theme.ink)
                .card()
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func sendSection(_ a: GolfDischargeAdmin) -> some View {
        let any = a.discharges.contains { !$0.title.isEmpty }
        Heading(text: "Send", size: 20)
        Button("Send en prøve til meg") {
            Task { if let r = await store.sendGolfDischarges(test: true) { admin = r; message = "Prøven er sendt. Bare du fikk varselet." } }
        }
        .buttonStyle(OutlineButton())
        .disabled(!any)
        if a.sentAt == nil {
            Button("Send friskmeldinger til \(recipients)") { confirmSend = true }
                .buttonStyle(PrimaryButton(color: Theme.red))
                .disabled(recipients == 0)
        } else {
            Button("Skjul friskmeldingene igjen") { confirmUnsend = true }
                .buttonStyle(OutlineButton(color: Theme.red))
        }
        if let message {
            Text(message).font(.system(size: 14)).foregroundStyle(Theme.muted)
        }
    }
}

/// Ett lag med bildet sitt, og knapp for å velge eller bytte.
private struct TeamPhotoRow: View {
    @EnvironmentObject var store: Store
    let team: GolfDischargeTeam
    let onChange: (GolfDischargeAdmin) -> Void
    @State private var item: PhotosPickerItem?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(team.name).font(.system(size: 15, weight: .semibold))
            if let url = API.shared.url(team.photoUrl) {
                AsyncImage(url: url) { img in img.resizable().scaledToFit() } placeholder: { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            HStack(spacing: 8) {
                PhotosPicker(selection: $item, matching: .images) {
                    Label(busy ? "Laster opp …" : (team.photoUrl == nil ? "Velg lagbilde" : "Bytt bilde"), systemImage: "photo.badge.plus")
                        .font(.system(size: 14, weight: .semibold))
                        .softButtonFace(color: Theme.red, minHeight: 38)
                }
                .disabled(busy)
                if team.photoUrl != nil {
                    Button("Fjern") {
                        busy = true
                        Task { if let r = await store.removeGolfTeamPhoto(team: team.id) { onChange(r) }; busy = false }
                    }
                    .font(.system(size: 14)).foregroundStyle(Theme.muted)
                    .disabled(busy)
                }
            }
        }
        .card()
        .onChange(of: item) {
            guard let item else { return }
            busy = true
            Task {
                if let picked = try? await MediaLoader.load(item), let r = await store.setGolfTeamPhoto(team: team.id, picked) { onChange(r) }
                self.item = nil
                busy = false
            }
        }
    }
}

/// Fredrik skriver tittel og tekst for én deltaker, med forhåndsvisning.
struct GolfDischargeEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let discharge: GolfDischarge
    let onSave: (GolfDischargeAdmin) -> Void
    @State private var title: String
    @State private var note: String
    @State private var preview = false

    private static let suggestions = ["Dagens mirakel", "Bør ikke behandles igjen", "Kronisk, men stabil", "Utskrevet mot legens råd", "Medisinsk gåte"]

    init(discharge: GolfDischarge, onSave: @escaping (GolfDischargeAdmin) -> Void) {
        self.discharge = discharge
        self.onSave = onSave
        _title = State(initialValue: discharge.title)
        _note = State(initialValue: discharge.note)
    }

    var body: some View {
        Screen(title: discharge.name, eyebrow: "Skriv friskmelding") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Tittel").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.brown)
                TextField("Tittel", text: $title, prompt: fieldPrompt("F.eks. «Dagens mirakel»"), axis: .vertical).lineLimit(1...3).field()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.suggestions, id: \.self) { s in
                        Button(s) { title = s }
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Capsule().fill(Theme.paper))
                            .foregroundStyle(Theme.red)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Tekst (valgfri)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.brown)
                TextField("Tekst", text: $note, prompt: fieldPrompt("F.eks. «Traff fairway én gang. Legen er sjokkert.»"), axis: .vertical)
                    .lineLimit(3...8).field()
            }
            Button("Forhåndsvis") { preview = true }
                .buttonStyle(OutlineButton())
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Lagre") {
                Task {
                    if let r = await store.saveGolfDischarge(guestId: discharge.guestId, title: title, note: note) {
                        onSave(r)
                        dismiss()
                    }
                }
            }
            .buttonStyle(PrimaryButton(color: Theme.red))
            Button("Avbryt") { dismiss() }.buttonStyle(OutlineButton())
        }
        .sheet(isPresented: $preview) {
            GolfDischargeView(
                discharge: GolfDischarge(guestId: discharge.guestId, name: discharge.name, photoUrl: discharge.photoUrl,
                                         title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                         note: note.trimmingCharacters(in: .whitespacesAndNewlines), team: discharge.team),
                preview: true
            )
        }
    }
}
