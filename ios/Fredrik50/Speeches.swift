import SwiftUI

// «Hold en tale»: gjestene melder seg på, toastmaster godkjenner, setter opp
// kjøreplanen og styrer talene på festkvelden. Hvem som skal tale, er en
// overraskelse: gjestene ser bare sin egen påmelding og hvem som taler nå.

enum SpeechPart: String, CaseIterable, Identifiable {
    case starter, main, dessert, late
    var id: String { rawValue }
    var title: String {
        switch self {
        case .starter: return "Forrett"
        case .main: return "Hovedrett"
        case .dessert: return "Dessert"
        case .late: return "Senere"
        }
    }
    static func title(_ raw: String?) -> String { SpeechPart(rawValue: raw ?? "")?.title ?? "" }
}

/// En tale. Feltene som er valgfrie, sendes bare til den som får se dem.
struct Speech: Decodable, Identifiable, Equatable {
    let id: Int
    let coSpeakers: String
    let minutes: Int
    /// Om taleren trenger lyd/video. nil = ikke oppgitt (påmeldt med et eldre bygg).
    let avNeeds: Bool?
    let avDetails: String?
    let part: String
    let status: String
    let startedAt: String?
    let endedAt: String?
    let relation: String?
    let note: String?
    let reply: String?
    let speakerName: String?

    var isLive: Bool { startedAt != nil && endedAt == nil }
    var isDone: Bool { endedAt != nil }
    var isActive: Bool { status != "declined" && endedAt == nil }
    var who: String { [speakerName ?? "", coSpeakers].filter { !$0.isEmpty }.joined(separator: " ") }
    /// «Trenger lyd/video: …», «Uten lyd/video» eller tomt hvis ikke oppgitt.
    var avText: String {
        switch avNeeds {
        case true?:
            let d = (avDetails ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return d.isEmpty ? "Trenger lyd/video" : "Trenger lyd/video: \(d)"
        case false?: return "Uten lyd/video"
        case nil: return ""
        }
    }
}

struct LiveSpeech: Decodable, Equatable {
    let id: Int
    let speakerName: String
    let coSpeakers: String
    let minutes: Int
    let startedAt: String?
    var who: String { coSpeakers.isEmpty ? speakerName : "\(speakerName) \(coSpeakers)" }
}

struct NextSpeech: Decodable, Equatable {
    let id: Int
    let speakerName: String
    let coSpeakers: String
    var who: String { coSpeakers.isEmpty ? speakerName : "\(speakerName) \(coSpeakers)" }
}

struct SpeechLiveState: Decodable, Equatable {
    let started: Bool
    let finished: Bool
    let current: LiveSpeech?
    let remaining: Int
    let nextIsMe: Bool
    let next: NextSpeech?
}

struct SpeechState: Decodable {
    let role: String
    let canManage: Bool
    let toastmaster: String?
    let mine: [Speech]
    let program: [Speech]
    let pending: [Speech]
    let pendingCount: Int
    let totalMinutes: Int?
    let live: SpeechLiveState
    let now: String

    var myActive: Speech? { mine.first { $0.isActive } }
    var myLatest: Speech? { mine.first }
    /// Sant når den som taler nå, er meg.
    var iAmSpeaking: Bool { live.current.map { c in mine.contains { $0.id == c.id } } ?? false }
}

// MARK: - Nedtelling

/// Viser tid igjen av en tale. Går i minus (rødt) når tiden er ute.
struct SpeechTimer: View {
    @EnvironmentObject var store: Store
    let startedAt: String?
    let minutes: Int
    var size: CGFloat = 40

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = remaining(at: ctx.date)
            Text(format(left))
                .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(left < 0 ? Theme.red : Theme.ink)
                .accessibilityLabel(left < 0 ? "Tiden er ute" : "\(Int(left) / 60) minutter og \(Int(left) % 60) sekunder igjen")
        }
    }

    private func remaining(at date: Date) -> TimeInterval {
        guard let s = startedAt, let start = ISO8601DateFormatter().date(from: s) else { return TimeInterval(minutes * 60) }
        let elapsed = date.addingTimeInterval(store.clockOffset).timeIntervalSince(start)
        return TimeInterval(minutes * 60) - elapsed
    }

    private func format(_ t: TimeInterval) -> String {
        let s = Int(abs(t).rounded(.down))
        return (t < 0 ? "−" : "") + String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Live-kort på Hjem

/// «Nå taler» for alle, «Du er neste» bare for den det gjelder, og en snarvei for toastmaster.
struct SpeechLiveCard: View {
    @EnvironmentObject var store: Store

    var body: some View {
        if let s = store.speeches {
            VStack(spacing: 10) {
                if s.canManage && s.role == "toastmaster" {
                    NavigationLink { ToastmasterView() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "mic").font(.title2)
                            VStack(alignment: .leading) {
                                Text("Du er toastmaster").font(.system(size: 13)).opacity(0.85)
                                Text(s.pendingCount > 0 ? "\(s.pendingCount) taler venter på deg" : "Styr talene").font(.system(size: 15, weight: .semibold))
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .oliveCard(padding: 14)
                    }
                }
                if s.iAmSpeaking, let c = s.live.current {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DET ER DIN TUR").font(Theme.title(20)).tracking(1).foregroundStyle(Theme.red)
                        Text("Tid igjen").font(.system(size: 13)).foregroundStyle(Theme.muted)
                        SpeechTimer(startedAt: c.startedAt, minutes: c.minutes, size: 56)
                    }.card()
                } else if s.live.nextIsMe {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("DU ER NESTE!").font(Theme.title(20)).tracking(1)
                        Text(s.live.current != nil ? "Gjør deg klar. Toastmaster roper deg opp når denne talen er ferdig." : "Gjør deg klar. Toastmaster roper deg opp.")
                            .font(.system(size: 14))
                    }
                    .redCard(padding: 14)
                }
                if let c = s.live.current, !s.iAmSpeaking {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("NÅ TALER").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.red)
                        HStack(alignment: .firstTextBaseline) {
                            Text(c.who).font(Theme.title(24))
                            Spacer()
                            SpeechTimer(startedAt: c.startedAt, minutes: c.minutes, size: 22)
                        }
                        if s.live.remaining > 0 {
                            Text(s.live.next.map { "Neste: \($0.who)" } ?? "Neste: en overraskelse")
                                .font(.system(size: 14)).foregroundStyle(Theme.muted)
                        }
                    }.card()
                } else if s.live.started && !s.live.finished && s.live.current == nil && !s.live.nextIsMe {
                    Text("Pause i talene. Flere kommer!").font(.system(size: 15)).card()
                }
            }
        }
    }
}

/// Henter talene jevnlig mens appen er åpen: ofte under talene, sjelden ellers.
struct SpeechPolling: ViewModifier {
    @EnvironmentObject var store: Store
    func body(content: Content) -> some View {
        content.task {
            while !Task.isCancelled {
                await store.loadSpeeches()
                let live = (store.speeches?.live.started ?? false) && !(store.speeches?.live.finished ?? true)
                try? await Task.sleep(for: .seconds(live ? 5 : 60))
            }
        }
    }
}
extension View { func speechPolling() -> some View { modifier(SpeechPolling()) } }

// MARK: - Gjesten: meld deg på

struct SpeechSignupView: View {
    @EnvironmentObject var store: Store
    @State private var coSpeakers = ""
    @State private var relation = ""
    @State private var avNeeds: Bool? = nil
    @State private var avDetails = ""
    @State private var part: SpeechPart = .main
    @State private var note = ""
    @State private var sending = false
    @State private var confirmWithdraw = false

    var body: some View {
        Screen(title: "Hold en tale", eyebrow: "Si noen ord til Fredrik") {
            Text(intro)
                .font(.system(size: 15)).foregroundStyle(Theme.muted)

            if let s = store.speeches {
                SpeechLiveCard()
                if s.canManage && s.role != "toastmaster" {
                    NavigationLink { ToastmasterView() } label: {
                        Label("Styr talene", systemImage: "mic").frame(maxWidth: .infinity)
                    }.buttonStyle(PrimaryButton())
                }
                if let mine = s.myActive {
                    status(mine)
                } else {
                    if let last = s.myLatest, last.status == "declined" {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Talen din ble ikke med denne gangen").font(.system(size: 15, weight: .semibold))
                            if let r = last.reply, !r.isEmpty { Text("«\(r)»").font(.system(size: 14)).foregroundStyle(Theme.muted) }
                        }.card()
                    } else if let last = s.myLatest, last.isDone {
                        Text("Takk for talen! 🥂").font(.system(size: 15, weight: .semibold)).card()
                    }
                    form
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .task { await store.loadSpeeches() }
        .refreshable { await store.loadSpeeches() }
        .confirmationDialog("Trekke talen?", isPresented: $confirmWithdraw, titleVisibility: .visible) {
            Button("Trekk talen", role: .destructive) {
                if let id = store.speeches?.myActive?.id { Task { await store.withdrawSpeech(id) } }
            }
        }
    }

    private var intro: String {
        let who: String
        if let t = store.speeches?.toastmaster { who = "\(t) er toastmaster og" } else { who = "Toastmaster" }
        return "Vil du si noen ord til Fredrik? Meld deg på her. \(who) setter opp rekkefølgen. Hvem som taler, holdes hemmelig til du står der."
    }

    private func status(_ s: Speech) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: s.status == "approved" ? "checkmark.seal.fill" : "clock").foregroundStyle(Theme.red)
                Text(s.status == "approved" ? "Du står på kjøreplanen" : "Venter på toastmaster").font(.system(size: 16, weight: .semibold))
            }
            Text([SpeechPart.title(s.part), s.coSpeakers.isEmpty ? "" : "sammen med \(s.coSpeakers)", s.avText].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 14)).foregroundStyle(Theme.muted)
            if let r = s.reply, !r.isEmpty { Text("«\(r)»").font(.system(size: 14)) }
            Text(s.status == "approved" ? "Du får et varsel på telefonen når du er neste." : "Du får et varsel når toastmaster har svart.")
                .font(.system(size: 13)).foregroundStyle(Theme.muted)
            if !s.isLive {
                Button("Trekk talen") { confirmWithdraw = true }.buttonStyle(OutlineButton(color: Theme.red))
            }
        }.card()
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("MELD DEG PÅ").font(Theme.title(18)).tracking(1)
            field("Hvem er du for Fredrik? (f.eks. barndomsvenn)", $relation)
            field("Taler du sammen med noen? (valgfritt, f.eks. «og Kari»)", $coSpeakers)
            Text("Trenger du lyd eller video?").font(.system(size: 13, weight: .semibold))
            Picker("Lyd/video", selection: $avNeeds) {
                Text("Nei").tag(Bool?.some(false))
                Text("Ja").tag(Bool?.some(true))
            }.pickerStyle(.segmented)
            if avNeeds == true {
                field("Hva trenger du? (f.eks. mikrofon, video på skjerm, musikk)", $avDetails)
            }
            Text("Når passer det?").font(.system(size: 13, weight: .semibold))
            Picker("Når", selection: $part) {
                ForEach(SpeechPart.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            TextField("Lapp til toastmaster", text: $note, prompt: fieldPrompt("Lapp til toastmaster (valgfritt)"), axis: .vertical)
                .lineLimit(2...5).field(padding: 10)
            Button(sending ? "Sender …" : "Meld meg på") {
                sending = true
                Task {
                    if await store.signUpSpeech(coSpeakers: coSpeakers, relation: relation, avNeeds: avNeeds == true, avDetails: avDetails, part: part, note: note) {
                        coSpeakers = ""; relation = ""; note = ""; avNeeds = nil; avDetails = ""; hideKeyboard()
                    }
                    sending = false
                }
            }
            .buttonStyle(PrimaryButton(color: Theme.red))
            .disabled(sending || !canSend)
            .opacity(canSend ? 1 : 0.5)
            if !canSend {
                Text(missingText).font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
        }.card()
    }

    private func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canSend: Bool { !blank(relation) && avNeeds != nil && !(avNeeds == true && blank(avDetails)) }
    private var missingText: String {
        if blank(relation) { return "Fyll inn hvem du er for Fredrik." }
        if avNeeds == nil { return "Svar på om du trenger lyd eller video." }
        return "Skriv hva du trenger av lyd eller video."
    }

    private func field(_ prompt: String, _ text: Binding<String>) -> some View {
        TextField(prompt, text: text, prompt: fieldPrompt(prompt)).field(padding: 10)
    }
}

// MARK: - Toastmaster

struct ToastmasterView: View {
    @EnvironmentObject var store: Store
    @State private var declining: Speech?
    @State private var reply = ""
    @State private var confirmReset = false

    var body: some View {
        Screen(title: "Talene") {
            if let s = store.speeches {
                live(s)
                if !s.pending.isEmpty {
                    Heading(text: "Venter (\(s.pending.count))", size: 18)
                    ForEach(s.pending) { p in pendingCard(p) }
                }
                Heading(text: "Kjøreplan", size: 18)
                let total = s.totalMinutes ?? 0
                Text(s.program.isEmpty ? "Ingen godkjente taler ennå." : "\(s.program.count) taler · \(total) min til sammen")
                    .font(.system(size: 14)).foregroundStyle(Theme.muted)
                ForEach(Array(s.program.enumerated()), id: \.element.id) { i, p in programRow(p, index: i, count: s.program.count) }
                if s.live.started {
                    Button("Nullstill (etter prøvekjøring)") { confirmReset = true }
                        .font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity).padding(.top, 8)
                }
            }
        }
        .speechPolling()
        .refreshable { await store.loadSpeeches() }
        .alert("Ikke denne gangen", isPresented: Binding(get: { declining != nil }, set: { if !$0 { declining = nil } })) {
            TextField("Hilsen til gjesten (valgfritt)", text: $reply)
            Button("Send") {
                if let d = declining { Task { await store.decideSpeech(d.id, approve: false, reply: reply); reply = "" } }
            }
            Button("Avbryt", role: .cancel) { reply = "" }
        } message: {
            Text("\(declining?.who ?? "") får beskjed på telefonen.")
        }
        .confirmationDialog("Nullstille talene?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Nullstill", role: .destructive) { Task { await store.resetSpeeches() } }
        } message: {
            Text("Alle godkjente taler blir «ikke holdt» igjen, slik at du kan starte på nytt.")
        }
    }

    @ViewBuilder private func live(_ s: SpeechState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let c = s.live.current {
                Text("NÅ TALER").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.red)
                HStack(alignment: .firstTextBaseline) {
                    Text(c.who).font(Theme.title(24))
                    Spacer()
                    SpeechTimer(startedAt: c.startedAt, minutes: c.minutes, size: 30)
                }
            } else if s.live.finished {
                Text("Alle talene er holdt 🎉").font(.system(size: 16, weight: .semibold))
            } else {
                Text(s.live.started ? "Pause i talene" : "Talene har ikke startet").font(.system(size: 16, weight: .semibold))
            }
            if let n = s.live.next {
                Text("Neste: \(n.who)").font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            if s.live.remaining > 0 {
                Button(s.live.current == nil ? (s.live.started ? "Start neste tale" : "Start talene") : "Ferdig, start neste") {
                    Task { await store.nextSpeech() }
                }.buttonStyle(PrimaryButton(color: Theme.red))
            }
            if s.live.current != nil {
                Button(s.live.remaining > 0 ? "Ferdig, ta pause" : "Ferdig") { Task { await store.stopSpeech() } }
                    .buttonStyle(OutlineButton())
            }
            if !s.live.started && s.live.remaining > 0 {
                Text("Alle får et varsel når talene starter. Den som er neste, får sitt eget varsel.")
                    .font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
        }.card()
    }

    private func pendingCard(_ p: Speech) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(p.who).font(.system(size: 16, weight: .semibold))
            Text([p.relation ?? "", SpeechPart.title(p.part)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 14)).foregroundStyle(Theme.muted)
            avLine(p, size: 14)
            if let n = p.note, !n.isEmpty { Text("«\(n)»").font(.system(size: 14)) }
            HStack(spacing: 8) {
                Button("Godkjenn") { Task { await store.decideSpeech(p.id, approve: true) } }.buttonStyle(PrimaryButton())
                Button("Ikke nå") { declining = p }.buttonStyle(OutlineButton(color: Theme.red))
            }
        }.card()
    }

    private func programRow(_ p: Speech, index: Int, count: Int) -> some View {
        HStack(spacing: 10) {
            Text("\(index + 1)").font(Theme.title(22)).foregroundStyle(p.isDone ? Theme.muted : Theme.red).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.who).font(.system(size: 15, weight: .semibold)).strikethrough(p.isDone)
                Text([p.relation ?? "", SpeechPart.title(p.part), p.isLive ? "taler nå" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 13)).foregroundStyle(Theme.muted)
                avLine(p, size: 13)
                if let n = p.note, !n.isEmpty { Text("«\(n)»").font(.system(size: 13)) }
            }
            Spacer()
            if !p.isDone && !p.isLive {
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        smallButton("minus") { await store.setSpeechMinutes(p.id, max(1, p.minutes - 1)) }
                        Text("\(p.minutes)m").font(.system(size: 13, weight: .semibold).monospacedDigit()).frame(minWidth: 26)
                        smallButton("plus") { await store.setSpeechMinutes(p.id, min(30, p.minutes + 1)) }
                    }
                    HStack(spacing: 4) {
                        smallButton("arrow.up", disabled: index == 0) { await store.moveSpeech(p.id, by: -1) }
                        smallButton("arrow.down", disabled: index == count - 1) { await store.moveSpeech(p.id, by: 1) }
                    }
                }
            } else {
                Text("\(p.minutes)m").font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.muted)
            }
        }.card()
    }

    private func smallButton(_ icon: String, disabled: Bool = false, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).frame(width: 32, height: 32)
                .softButtonFace(minHeight: 32, radius: 10)
                .frame(width: 32)
        }
        .foregroundStyle(Theme.ink)
        .disabled(disabled).opacity(disabled ? 0.3 : 1)
    }
}

// MARK: - Verten

/// Fredrik ser navn og antall, også de som venter på toastmaster, men ikke hva gjestene
/// har skrevet. Han får varsel når noen melder seg på, og velger toastmaster.
/// Er ingen toastmaster, styrer han talene selv.
struct HostSpeechesView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Group {
            if store.speeches?.canManage == true {
                ToastmasterView()
            } else {
                Screen(title: "Talene") {
                    if let s = store.speeches {
                        Text("Talene er en overraskelse. Du ser hvem som skal tale, men ikke hva de har skrevet til toastmaster.")
                            .font(.system(size: 15)).foregroundStyle(Theme.muted)
                        SpeechLiveCard()
                        Text("\(s.program.count) taler på kjøreplanen\(s.pendingCount > 0 ? " · \(s.pendingCount) venter på toastmaster" : "")")
                            .font(.system(size: 14, weight: .semibold))
                        ForEach(s.program) { p in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.who).font(.system(size: 15, weight: .semibold)).strikethrough(p.isDone)
                                    avLine(p, size: 13)
                                }
                                Spacer()
                                Text(SpeechPart.title(p.part)).font(.system(size: 13)).foregroundStyle(Theme.muted)
                            }.card()
                        }
                        if !s.pending.isEmpty {
                            Heading(text: "Venter på toastmaster (\(s.pending.count))", size: 18)
                            ForEach(s.pending) { p in
                                HStack {
                                    Image(systemName: "clock").foregroundStyle(Theme.red)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.who).font(.system(size: 15, weight: .semibold))
                                        avLine(p, size: 13)
                                    }
                                    Spacer()
                                    Text(SpeechPart.title(p.part)).font(.system(size: 13)).foregroundStyle(Theme.muted)
                                }.card()
                            }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            NavigationLink { ToastmasterPickerView() } label: {
                Label(pickerTitle, systemImage: "person.crop.circle.badge.checkmark")
                    .font(.system(size: 14, weight: .semibold))
                    .softButtonFace(minHeight: 48)
            }
            .foregroundStyle(Theme.ink).padding(.horizontal, 20).padding(.bottom, 8)
        }
        .task { await store.loadSpeeches() }
        .refreshable { await store.loadSpeeches() }
    }
}

extension HostSpeechesView {
    var pickerTitle: String {
        if let t = store.speeches?.toastmaster { return "Toastmaster: \(t)" }
        return "Velg toastmaster"
    }
}

struct ToastmasterPickerView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Screen(title: "Toastmaster") {
            Text("Toastmaster godkjenner talene, setter rekkefølgen og styrer kvelden. Er ingen valgt, gjør du det selv.")
                .font(.system(size: 15)).foregroundStyle(Theme.muted)
            ForEach(store.guests.filter { !$0.isHost }) { g in
                Toggle(isOn: Binding(get: { g.isToastmaster ?? false }, set: { on in Task { await store.setToastmaster(g, on: on) } })) {
                    Text(g.name).font(.system(size: 15, weight: .semibold))
                }
                .tint(Theme.red).card()
            }
        }
        .task { await store.loadGuests() }
    }
}

/// Lyd/video for toastmaster og verten. Ja vises med ikon og farge så det er lett å se.
@ViewBuilder func avLine(_ p: Speech, size: CGFloat) -> some View {
    if p.avNeeds == true {
        Label(p.avText, systemImage: "speaker.wave.2.fill")
            .font(.system(size: size, weight: .semibold)).foregroundStyle(Theme.red)
    } else if p.avNeeds == false {
        Text(p.avText).font(.system(size: size)).foregroundStyle(Theme.muted)
    }
}
