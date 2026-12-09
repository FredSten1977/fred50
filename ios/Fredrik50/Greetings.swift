import SwiftUI

/// En hilsen til Fredrik. Gjesten ser bare sin egen; verten får hele boken (backend håndhever det).
struct Greeting: Decodable, Identifiable, Equatable {
    let id: Int
    let text: String
    let createdAt: String
    let updatedAt: String
    let guestName: String?
}

extension Store {
    func loadMyGreeting() async -> Greeting?? {
        struct R: Decodable { let greeting: Greeting? }
        var out: Greeting??
        await run { out = .some((try await API.shared.request("GET", "/greetings/mine") as R).greeting) }
        return out
    }

    func saveGreeting(_ text: String) async -> Greeting? {
        struct R: Decodable { let greeting: Greeting }
        var out: Greeting?
        await run { out = (try await API.shared.request("POST", "/greetings/mine", body: ["text": text]) as R).greeting }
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
    @State private var saving = false
    @State private var confirmWithdraw = false

    var body: some View {
        Screen(title: "Skriv en hilsen", eyebrow: "Til Fredrik") {
            Text("En skriftlig tale til Fredrik. Si det du vil, så langt eller kort du vil. Du kan skrive den om helt frem til festen.")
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
            if let r = await store.loadMyGreeting() { mine = r; draft = r?.text ?? "" }
            loaded = true
        }
        .confirmationDialog("Trekke hilsenen?", isPresented: $confirmWithdraw, titleVisibility: .visible) {
            Button("Trekk hilsenen", role: .destructive) {
                Task {
                    if await store.withdrawGreeting() { mine = nil; draft = ""; editing = false }
                }
            }
        } message: {
            Text("Den tas ut av Fredriks hilsenbok.")
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topLeading) {
                if draft.isEmpty {
                    Text("Kjære Fredrik …")
                        .font(Theme.title(18)).foregroundStyle(Theme.muted.opacity(0.7))
                        .padding(.horizontal, 5).padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $draft)
                    .font(Theme.title(18))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 260)
            }
            .field()
            Button {
                saving = true
                Task {
                    if let g = await store.saveGreeting(draft) { mine = g; editing = false; hideKeyboard() }
                    saving = false
                }
            } label: {
                Group {
                    if saving { ProgressView().tint(Theme.cream) } else {
                        Label(mine == nil ? "Legg hilsenen i Fredriks bok" : "Lagre endringene", systemImage: "book.closed")
                    }
                }.frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButton(color: Theme.red))
            .disabled(saving || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if mine != nil {
                Button("Avbryt") { draft = mine?.text ?? ""; editing = false; hideKeyboard() }
                    .buttonStyle(OutlineButton())
            }
        }
    }

    private func saved(_ g: Greeting) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Ligger i Fredriks hilsenbok", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.red)
                Text(g.text).font(Theme.title(17)).lineSpacing(4)
                Text("Sist endret \(relativeTime(g.updatedAt))").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }.card()
            Button { editing = true } label: { Label("Skriv den om", systemImage: "pencil").frame(maxWidth: .infinity) }
                .buttonStyle(PrimaryButton())
            Button("Trekk hilsenen") { confirmWithdraw = true }
                .buttonStyle(OutlineButton(color: Theme.red))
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
                Text(greeting.text).font(Theme.title(18)).lineSpacing(6)
                    .textSelection(.enabled)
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
