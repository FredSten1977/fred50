import SwiftUI
import UserNotifications

@main
struct Fredrik50App: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = Store()
    @StateObject private var updateGate = UpdateGate()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(updateGate)
                .task { await updateGate.check() }
                .tint(Theme.red)
                // Designet er lyst (krem, papir, oliven). I mørk modus blir systemets
                // hjelpetekster og felter nesten usynlige, så appen holdes alltid lys.
                .preferredColorScheme(.light)
                .onAppear { appDelegate.store = store }
                // Tilbake i appen (f.eks. fra Innstillinger): sjekk varsler og send token på nytt.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        Task { await updateGate.check() }
                    }
                    if phase == .active, store.guest != nil {
                        Task { await store.enablePush() }
                    }
                }
                .alert("Obs", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(store.error ?? "")
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var updateGate: UpdateGate
    var body: some View {
        Group {
            // Verten sperres aldri, så Fredrik alltid kan skru av kravet igjen.
            if updateGate.isOutdated && !store.isHost {
                UpdateRequiredView()
            } else if store.guest == nil {
                LoginView()
            } else if !store.envelopeOpened {
                EnvelopeView()
            } else {
                MainTabs()
            }
        }
        .animation(.easeInOut, value: store.guest?.id)
        .animation(.easeInOut, value: store.envelopeOpened)
        .animation(.easeInOut, value: updateGate.isOutdated)
    }
}

struct MainTabs: View {
    @EnvironmentObject var store: Store
    var body: some View {
        TabView(selection: $store.selectedTab) {
            TabRoot { HomeView() }.tabItem { Label("Hjem", systemImage: "house") }.tag(AppTab.home)
            TabRoot { SongsView() }.tabItem { Label("Låter", systemImage: "music.note.list") }.tag(AppTab.songs)
            TabRoot { MemoriesView() }.tabItem { Label("Minner", systemImage: "photo.on.rectangle") }.tag(AppTab.memories)
            TabRoot { WallView() }.tabItem { Label("Wall", systemImage: "bubble.left.and.bubble.right") }.tag(AppTab.wall)
            if store.isHost {
                TabRoot { HostView() }.tabItem { Label("Vert", systemImage: "megaphone") }.tag(AppTab.last)
            } else if store.golf?.isAccepted == true {
                // Golf-repair (hemmelig): plassen til Praktisk, som da ligger som et kort på Hjem.
                // Seks faner ville gitt «Mer», og da ville Golf-fanen gjemt seg der.
                TabRoot { GolfView() }.tabItem { Label("Klinikken", systemImage: "cross.case.fill") }.tag(AppTab.golf)
            } else {
                TabRoot { InfoView() }.tabItem { Label("Praktisk", systemImage: "mappin.and.ellipse") }.tag(AppTab.last)
            }
        }
        .onChange(of: store.selectedTab) { hideKeyboard() }
    }
}

extension AppDelegate {
    /// Stående overalt, men liggende er lov mens en video vises i fullskjerm.
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.allowed
    }
}
