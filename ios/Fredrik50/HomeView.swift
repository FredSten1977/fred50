import SwiftUI

/// Hjem: kortstabel med lakksegl, preget «50», nedtelling i hevede ruter og
/// kort som kan sveipes. Fargene er de samme som ellers i appen; det er
/// formen (bevel, skygger og dybde) som gir 3D-følelsen.
struct HomeView: View {
    @EnvironmentObject var store: Store
    @State private var declineText = ""
    @State private var askDecline = false
    @State private var showMyPhoto = false
    @State private var showPhotoPrompt = false
    /// Gjesten (id) som allerede har fått spørsmålet om profilbilde, så det bare kommer én gang.
    @AppStorage("f50.photoPromptGuestId") private var photoPromptGuestId = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                    .padding(.horizontal, 22)

                InvitationDeck(askDecline: $askDecline)
                    .padding(.horizontal, 22)
                    .padding(.top, 8)
                    .padding(.bottom, 14)

                VStack(alignment: .leading, spacing: 14) {
                    if store.notificationsDenied {
                        NotificationsOffCard()
                    }
                    GolfInviteCard()
                    if askDecline {
                        declineCard
                    } else if store.rsvp == .declined {
                        Text("Du er meldt av, og Fredrik har fått meldingen din. Ombestemmer du deg, trykker du «Jeg kommer!».")
                            .font(.system(size: 15)).bevelCard()
                    }
                    SpeechLiveCard()
                    // Til gjesten har lagt inn et bilde av seg selv. Ligger over sveipekortene
                    // så det synes uten å skrolle. Etterpå byttes bildet via avataren øverst.
                    if store.guest?.photoUrl == nil && store.rsvp != .declined {
                        MyPhotoCard()
                    }
                }
                .padding(.horizontal, 22)

                carousel

                VStack(alignment: .leading, spacing: 18) {
                    if let latest = store.broadcasts.first {
                        PinnedNote(time: relativeTime(latest.createdAt), text: latest.body)
                    }

                    if !store.isHost {
                        MessageHostCard()
                    }

                    let photos = store.posts.filter { $0.mediaType == "image" }.prefix(6)
                    if !photos.isEmpty {
                        Button { store.selectedTab = .wall } label: {
                            HStack(alignment: .firstTextBaseline) {
                                Text("Bildeveggen").font(Theme.title(20).weight(.semibold))
                                Spacer()
                                Text("Se alle").font(.system(size: 13)).foregroundStyle(Theme.muted)
                            }
                            .foregroundStyle(Theme.ink)
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                            ForEach(Array(photos)) { p in
                                RemoteMedia(path: p.mediaUrl, type: p.mediaType, height: 110, zoomable: true)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .shadow(color: Theme.ink.opacity(0.25), radius: 6, y: 4)
                            }
                        }
                    }

                    Button("Logg ut") { store.logout() }
                        .font(.footnote).foregroundStyle(Theme.muted).padding(.top, 4)
                }
                .padding(.horizontal, 22)
            }
            .padding(.top, 20)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.cream.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .task {
            await store.loadPosts()
            await store.loadBroadcasts()
            if !store.isHost { await store.loadMessages() }
            await askForPhotoOnce()
        }
        .sheet(isPresented: $showPhotoPrompt) { PhotoPromptSheet().environmentObject(store) }
        .navigationDestination(isPresented: $store.openMessages) { GuestMessagesView() }
        .speechPolling()
        .refreshable {
            await store.loadSpeeches()
            await store.refreshMe()
            await store.loadPosts()
            await store.loadBroadcasts()
            if !store.isHost { await store.loadMessages() }
        }
    }

    /// Gjester uten profilbilde får spørsmålet én gang, rett etter innlogging.
    private func askForPhotoOnce() async {
        guard let me = store.guest, me.photoUrl == nil, store.rsvp != .declined,
              photoPromptGuestId != me.id else { return }
        try? await Task.sleep(for: .milliseconds(600))
        photoPromptGuestId = me.id
        showPhotoPrompt = true
    }

    // MARK: Toppen

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                // Eget profilbilde alltid synlig med kameramerke: trykk for å legge inn, bytte eller fjerne det.
                Button { showMyPhoto = true } label: {
                    HStack(spacing: 10) {
                        GuestAvatar(name: store.guest?.name ?? "", photoUrl: store.guest?.photoUrl, size: 48, zoomable: false)
                            .overlay(alignment: .bottomTrailing) { CameraBadge(size: 22).offset(x: 4, y: 4) }
                        if store.guest?.photoUrl == nil {
                            Text("Legg til bilde")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.red)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.guest?.photoUrl == nil ? "Legg til profilbilde" : "Bytt profilbilde")
                VStack(alignment: .leading, spacing: 4) {
                    Text("VELKOMMEN, \((store.guest?.firstName ?? "").uppercased())")
                        .font(.system(size: 12, weight: .semibold)).tracking(3)
                        .foregroundStyle(Theme.brown)
                    Text("Fredrik\nfyller")
                        .font(Theme.title(34).weight(.bold))
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Fredrik fyller 50")
            }
            Spacer()
            EmbossedFifty()
        }
        .sheet(isPresented: $showMyPhoto) {
            VStack(alignment: .leading, spacing: 16) {
                MyPhotoCard()
                Button("Ferdig") { showMyPhoto = false }
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
            .padding(22)
            .foregroundStyle(Theme.ink)
            .background(Theme.cream.ignoresSafeArea())
            .presentationDetents([.medium])
            .environmentObject(store)
        }
    }

    // MARK: Avmelding

    private var declineCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SYND DU IKKE KAN KOMME").font(Theme.title(20)).tracking(1)
            Text("For å melde deg av må du sende Fredrik en melding. Den går bare til ham.")
                .font(.system(size: 14)).foregroundStyle(Theme.muted)
            TextField("Melding til Fredrik", text: $declineText, prompt: fieldPrompt("Melding til Fredrik (påkrevd)"), axis: .vertical)
                .lineLimit(3...6).padding(10)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
            Button("Send og meld meg av") {
                Task {
                    if await store.setRSVP(.declined, message: declineText) {
                        askDecline = false
                        declineText = ""
                    }
                }
            }
            .buttonStyle(RaisedButton(color: Theme.red))
            .disabled(declineText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(declineText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
            Button("Avbryt") { askDecline = false }.font(.system(size: 14)).foregroundStyle(Theme.muted)
        }
        .bevelCard()
    }

    // MARK: Kortene som sveipes

    private var carousel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Bli med på festen").font(Theme.title(20).weight(.semibold))
                Spacer()
                Text("Sveip").font(.system(size: 12)).foregroundStyle(Theme.brown)
            }
            .padding(.horizontal, 22)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    // Hilsenboken og talen først, så gjestene ser dem uten å sveipe.
                    if !store.isHost {
                        NavigationLink { GreetingWriteView() } label: {
                            FeatureTile(icon: "book.closed", title: "Skriv en hilsen",
                                        subtitle: "I Fredriks hilsenbok. Bare han får lese den.")
                        }
                        .buttonStyle(.plain)
                        .tilt()
                        NavigationLink { SpeechSignupView() } label: {
                            FeatureTile(icon: "mic", title: "Hold en tale", subtitle: speechSubtitle)
                        }
                        .buttonStyle(.plain)
                        .tilt()
                    }
                    Button { store.selectedTab = .songs } label: { FestlistaTile() }
                        .buttonStyle(.plain)
                        .tilt()
                    Button { store.selectedTab = .memories } label: {
                        FeatureTile(icon: "photo.on.rectangle", title: "Del et minne",
                                    subtitle: store.memories.isEmpty ? "Bilder fra før" : "\(store.memories.count) minner")
                    }
                    .buttonStyle(.plain)
                    .tilt()
                    Button { store.selectedTab = .wall } label: {
                        FeatureTile(icon: "bubble.left.and.bubble.right", title: "Wall",
                                    subtitle: store.posts.isEmpty ? "Skriv til alle gjestene" : "\(store.posts.count) innlegg")
                    }
                    .buttonStyle(.plain)
                    .tilt()
                    NavigationLink { GuestListView() } label: {
                        FeatureTile(icon: "person.3", title: "Gjestelisten", subtitle: "Hvem kommer, med Fredriks ord om hver")
                    }
                    .buttonStyle(.plain)
                    .tilt()
                    // Golf-fanen har tatt plassen til Praktisk i fanemenyen.
                    if !store.isHost && store.golf?.isAccepted == true {
                        NavigationLink { InfoView() } label: {
                            FeatureTile(icon: "mappin.and.ellipse", title: "Praktisk", subtitle: "Tid, sted og det du trenger å vite")
                        }
                        .buttonStyle(.plain)
                        .tilt()
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 4)
                .padding(.bottom, 22)
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    private var speechSubtitle: String {
        guard let mine = store.speeches?.myActive else { return "Meld deg på hos toastmaster" }
        return mine.status == "approved" ? "Du står på kjøreplanen" : "Påmeldt, venter på toastmaster"
    }
}

// MARK: - Invitasjonen som kortstabel

struct InvitationDeck: View {
    @EnvironmentObject var store: Store
    @Binding var askDecline: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                CalendarBlock()
                VStack(alignment: .leading, spacing: 2) {
                    Text("DU ER INVITERT").font(.system(size: 11, weight: .medium)).tracking(3)
                        .foregroundStyle(Theme.sand)
                    Text("Lørdag kl. 17").font(Theme.title(20))
                    Text("Møllefossen Café").font(.system(size: 14)).foregroundStyle(Theme.sand)
                }
            }
            .padding(.trailing, 70)

            Countdown().padding(.top, 16)

            Text("Hei \(store.guest?.firstName ?? "")\(store.guest?.plusOne == true ? " (+1)" : "")! Kommer du?")
                .font(.system(size: 13)).opacity(0.85)
                .padding(.top, 14).padding(.bottom, 8)

            RSVPToggle(askDecline: $askDecline)
        }
        .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Theme.cream)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [Theme.oliveLight, Theme.ink, Theme.oliveDark],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(alignment: .top) {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .clear, .black.opacity(0.3)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
                }
                .shadow(color: Theme.oliveDark.opacity(0.7), radius: 16, y: 14)
        }
        // Kortene bak: sand og rødt, litt vridd, så det ser ut som en stabel.
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Theme.sand)
                    .padding(.horizontal, 18)
                    .offset(y: 16)
                    .rotationEffect(.degrees(3))
                    .shadow(color: Theme.ink.opacity(0.3), radius: 8, y: 6)
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.redLight, Theme.red, Theme.redDark],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .padding(.horizontal, 8)
                    .offset(y: 8)
                    .rotationEffect(.degrees(-2.5))
                    .shadow(color: Theme.ink.opacity(0.35), radius: 8, y: 6)
            }
        }
        .overlay(alignment: .topTrailing) {
            WaxSeal().offset(x: -14, y: -22)
        }
    }
}

struct CalendarBlock: View {
    var body: some View {
        VStack(spacing: 0) {
            Text("APR").font(.system(size: 10, weight: .bold)).tracking(1.5)
            Text("24").font(Theme.title(28).weight(.bold))
        }
        .foregroundStyle(Theme.red)
        .frame(width: 58, height: 64)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.sand)
                .overlay(alignment: .top) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cream).padding(.bottom, 3)
                }
                .shadow(color: .black.opacity(0.35), radius: 5, y: 4)
        }
        .accessibilityLabel("24. april")
    }
}

/// Nedtelling til lørdag 24. april 2027 kl. 17 (norsk tid).
struct Countdown: View {
    @EnvironmentObject var store: Store
    static let partyStart: Date = {
        var c = DateComponents()
        c.year = 2027; c.month = 4; c.day = 24; c.hour = 17
        c.timeZone = TimeZone(identifier: "Europe/Oslo")
        return Calendar(identifier: .gregorian).date(from: c) ?? .distantFuture
    }()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = max(0, Int(Self.partyStart.timeIntervalSince(ctx.date.addingTimeInterval(store.clockOffset))))
            if left == 0 {
                Text("Festen er i gang!")
                    .font(Theme.title(22).weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(tileBackground)
            } else {
                HStack(spacing: 8) {
                    tile(left / 86_400, "dager", pad: false)
                    tile(left % 86_400 / 3600, "timer")
                    tile(left % 3600 / 60, "min")
                    tile(left % 60, "sek")
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(left / 86_400) dager igjen til festen")
            }
        }
    }

    private func tile(_ n: Int, _ label: String, pad: Bool = true) -> some View {
        VStack(spacing: 0) {
            Text(pad ? String(format: "%02d", n) : "\(n)")
                .font(Theme.title(22).weight(.bold)).monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
            Text(label.uppercased()).font(.system(size: 10, weight: .medium)).tracking(1.5)
                .foregroundStyle(Theme.sand)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(tileBackground)
    }

    private var tileBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(LinearGradient(colors: [Theme.oliveTile, Theme.oliveLight], startPoint: .top, endPoint: .bottom))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .black.opacity(0.3)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
    }
}

/// Kommer / Kan ikke som en bryter der en hevet «pute» glir mellom valgene.
struct RSVPToggle: View {
    @EnvironmentObject var store: Store
    @Binding var askDecline: Bool
    @Namespace private var ns

    private var selected: RSVP? {
        if askDecline { return .declined }
        return store.rsvp
    }

    var body: some View {
        HStack(spacing: 0) {
            option("Jeg kommer!", .coming)
            option("Kan ikke", .declined)
        }
        .padding(4)
        .frame(height: 52)
        .background {
            Capsule().fill(Theme.oliveDeep)
                .overlay(Capsule().stroke(Color.black.opacity(0.45), lineWidth: 3).blur(radius: 3).offset(y: 2).mask(Capsule()))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: selected)
    }

    private func option(_ label: String, _ value: RSVP) -> some View {
        let on = selected == value
        return Button {
            if value == .declined {
                if store.rsvp != .declined { askDecline = true }
            } else {
                askDecline = false
                Task { await store.setRSVP(value) }
            }
        } label: {
            Text(label)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(on ? Theme.ink : Theme.sand)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if on {
                        Capsule()
                            .fill(LinearGradient(colors: [.white, Theme.paper], startPoint: .top, endPoint: .bottom))
                            .overlay(alignment: .bottom) {
                                Capsule().strokeBorder(Theme.sand, lineWidth: 1.5).mask(
                                    LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .bottom))
                            }
                            .shadow(color: .black.opacity(0.5), radius: 5, y: 4)
                            .matchedGeometryEffect(id: "pute", in: ns)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - 3D-byggeklosser

/// Stor «50» som ser preget inn i papiret.
struct EmbossedFifty: View {
    var size: CGFloat = 104
    var body: some View {
        Text("50")
            .font(.system(size: size, weight: .black, design: .serif))
            .foregroundStyle(Theme.paperDark)
            .shadow(color: .white, radius: 0, x: -1, y: -1)
            .shadow(color: Theme.sand, radius: 0, x: 1.5, y: 1.5)
            .shadow(color: Theme.ink.opacity(0.22), radius: 6, x: 3, y: 4)
            .frame(height: size * 0.81)
            .accessibilityHidden(true)
    }
}

/// Rødt lakksegl med en preget «F».
struct WaxSeal: View {
    var body: some View {
        ZStack {
            Circle().fill(Theme.redDark).frame(width: 80, height: 80)
            Circle()
                .fill(RadialGradient(colors: [Theme.redLight, Theme.red, Theme.redDark],
                                     center: UnitPoint(x: 0.35, y: 0.3), startRadius: 2, endRadius: 40))
                .frame(width: 70, height: 70)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1).blur(radius: 1))
            Text("F")
                .font(.system(size: 30, weight: .black, design: .serif).italic())
                .foregroundStyle(Theme.redDark)
                .shadow(color: .white.opacity(0.35), radius: 0, y: 1)
                .shadow(color: .black.opacity(0.4), radius: 0, y: -1)
        }
        .rotationEffect(.degrees(-12))
        .shadow(color: .black.opacity(0.45), radius: 9, y: 8)
        .accessibilityHidden(true)
    }
}

/// Vinylplate tegnet med ringer.
struct VinylDisc: View {
    var size: CGFloat = 130
    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.08))
            ForEach(0..<5) { i in
                Circle().stroke(Color.white.opacity(0.07), lineWidth: 1)
                    .padding(size * (0.08 + CGFloat(i) * 0.05))
            }
            Circle().fill(Theme.sand).frame(width: size * 0.28)
            Circle().fill(Theme.cream).frame(width: size * 0.07)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.5), radius: 8, x: -5, y: -5)
        .accessibilityHidden(true)
    }
}

struct FestlistaTile: View {
    var body: some View {
        VStack(alignment: .leading) {
            Text("FESTLISTA").font(.system(size: 11, weight: .medium)).tracking(3)
                .foregroundStyle(Theme.blush)
            Spacer()
            Text("Ønsk deg en sang").font(Theme.title(22)).frame(maxWidth: 120, alignment: .leading)
        }
        .foregroundStyle(Theme.cream)
        .padding(18)
        .frame(width: 200, height: 200, alignment: .leading)
        .background(alignment: .bottomTrailing) {
            VinylDisc().offset(x: 40, y: 40)
        }
        .background {
            LinearGradient(colors: [Theme.redLight, Theme.red, Theme.redDark],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .bevel(cornerRadius: 22, light: 0.25)
        .shadow(color: Theme.red.opacity(0.55), radius: 12, y: 12)
    }
}

struct FeatureTile: View {
    let icon: String
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).font(.system(size: 26)).foregroundStyle(Theme.red)
            Spacer()
            Text(title).font(Theme.title(19))
            Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.brown).lineLimit(2)
        }
        .foregroundStyle(Theme.ink)
        .padding(18)
        .frame(width: 150, height: 200, alignment: .leading)
        .background(LinearGradient(colors: [Theme.card, Theme.paper], startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .bevel(cornerRadius: 22, light: 1, dark: Theme.paperDark)
        .shadow(color: Theme.ink.opacity(0.3), radius: 10, y: 10)
    }
}

/// Beskjed fra verten som en lapp festet med en rød nål.
struct PinnedNote: View {
    let time: String
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Siste beskjed fra Fredrik · \(time)")
                .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.red)
            Text("«\(text)»").font(Theme.title(17).italic()).lineSpacing(3)
        }
        .padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card,
                    in: UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 20,
                                               bottomTrailingRadius: 20, topTrailingRadius: 20, style: .continuous))
        .overlay(UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 20,
                                        bottomTrailingRadius: 20, topTrailingRadius: 20, style: .continuous)
            .stroke(Theme.line, lineWidth: 1))
        .shadow(color: Theme.ink.opacity(0.2), radius: 8, y: 6)
        .overlay(alignment: .topLeading) {
            Circle()
                .fill(RadialGradient(colors: [Theme.redLight, Theme.red, Theme.redDark],
                                     center: UnitPoint(x: 0.35, y: 0.3), startRadius: 1, endRadius: 10))
                .frame(width: 18, height: 18)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 3)
                .offset(x: 18, y: -9)
        }
    }
}

extension View {
    /// Kortene i karusellen vippes litt i 3D når de glir inn og ut av skjermen.
    func tilt() -> some View {
        scrollTransition(.interactive, axis: .horizontal) { content, phase in
            content
                .rotation3DEffect(.degrees(phase.value * -14), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                .scaleEffect(1 - abs(phase.value) * 0.06)
        }
    }
}

/// Kortet på Hjem som åpner samtalen med Fredrik, med antall nye svar.
/// Vises når varsler er slått av, så gjesten ikke går glipp av beskjeder fra Fredrik.
/// Knappen åpner appens varslingsinnstillinger; kortet forsvinner når varsler er på.
struct NotificationsOffCard: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "bell.slash").font(.title2).foregroundStyle(Theme.red)
                Text("Varsler er slått av").font(.system(size: 16, weight: .semibold))
            }
            Text("Slå på varsler, så får du med deg beskjeder og overraskelser fra Fredrik før festen.")
                .font(.system(size: 14)).foregroundStyle(Theme.muted)
            Button("Slå på varsler") { store.openNotificationSettings() }
                .buttonStyle(RaisedButton(color: Theme.red))
        }
        .foregroundStyle(Theme.ink)
        .bevelCard()
    }
}

struct MessageHostCard: View {
    @EnvironmentObject var store: Store

    var body: some View {
        NavigationLink { GuestMessagesView() } label: {
            HStack(spacing: 12) {
                Image(systemName: store.unseenReplies > 0 ? "envelope.badge" : "envelope")
                    .font(.title2).foregroundStyle(Theme.red)
                VStack(alignment: .leading) {
                    Text("Send melding til Fredrik").font(.system(size: 15, weight: .semibold))
                    Text(subtitle).font(.system(size: 13))
                        .foregroundStyle(store.unseenReplies > 0 ? Theme.red : Theme.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
            }
            .foregroundStyle(Theme.ink)
        }
        .bevelCard()
    }

    private var subtitle: String {
        switch store.unseenReplies {
        case 0: return store.messages.isEmpty ? "Bare han ser den" : "Bare han ser dem, og han kan svare deg"
        case 1: return "Nytt svar fra Fredrik"
        case let n: return "\(n) nye svar fra Fredrik"
        }
    }
}

/// Gjestens samtale med Fredrik: skriv en ny melding og se svarene hans.
struct GuestMessagesView: View {
    @EnvironmentObject var store: Store
    @State private var text = ""
    @State private var sent = false

    var body: some View {
        Screen(title: "Til Fredrik", eyebrow: "Meldinger") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Bare Fredrik ser meldingene dine. Svarer han, får du et varsel.")
                    .font(.system(size: 14)).foregroundStyle(Theme.muted)
                TextField("Skriv til Fredrik", text: $text, prompt: fieldPrompt("Skriv til Fredrik …"), axis: .vertical)
                    .lineLimit(3...6).field()
                Button("Send") {
                    Task {
                        if await store.sendMessage(text) {
                            text = ""; sent = true; hideKeyboard()
                            await store.loadMessages()
                        }
                    }
                }
                .buttonStyle(PrimaryButton())
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if sent {
                    Text("Sendt! Fredrik har fått meldingen.").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.red)
                }
            }
            .bevelCard()

            if !store.messages.isEmpty {
                Heading(text: "Samtalen", size: 20)
            }
            ForEach(store.messages) { m in
                VStack(alignment: .leading, spacing: 10) {
                    MessageBubble(label: "Du · \(relativeTime(m.createdAt))", text: m.text, fromHost: false)
                    if let reply = m.reply {
                        MessageBubble(label: "Fredrik · \(relativeTime(m.repliedAt ?? m.createdAt))", text: reply, fromHost: true,
                                      isNew: m.hasUnseenReply)
                    } else {
                        Text("Fredrik har ikke svart ennå").font(.system(size: 12)).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.loadMessages()
            await store.markRepliesSeen()
        }
        .refreshable {
            await store.loadMessages()
            await store.markRepliesSeen()
        }
    }
}

/// Én melding i samtalen. Gjestens til venstre, Fredriks svar til høyre i rødt.
struct MessageBubble: View {
    let label: String
    let text: String
    let fromHost: Bool
    var isNew = false

    var body: some View {
        VStack(alignment: fromHost ? .trailing : .leading, spacing: 4) {
            HStack(spacing: 6) {
                if isNew { Circle().fill(Theme.red).frame(width: 7, height: 7) }
                Text(label).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(fromHost ? Theme.red : Theme.muted)
            }
            Text(text).font(.system(size: 15))
                .foregroundStyle(fromHost ? Theme.cream : Theme.ink)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(fromHost
                        ? LinearGradient(colors: [Theme.redLight, Theme.red, Theme.redDark], startPoint: .topLeading, endPoint: .bottomTrailing)
                        : LinearGradient(colors: [.white, Theme.paper], startPoint: .top, endPoint: .bottom))
                }
                .bevel(cornerRadius: 16, light: fromHost ? 0.25 : 1, dark: fromHost ? .black.opacity(0.3) : Theme.paperDark)
                .shadow(color: (fromHost ? Theme.red : Theme.ink).opacity(0.2), radius: 5, y: 4)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: fromHost ? .trailing : .leading)
        .padding(fromHost ? .leading : .trailing, 40)
    }
}
