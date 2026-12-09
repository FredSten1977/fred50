import SwiftUI
import UserNotifications

@main
struct Fredrik50App: App {
    @StateObject private var store = Store()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(Theme.red)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Group {
            if store.guest == nil {
                LoginView()
            } else if !store.envelopeOpened {
                EnvelopeView()
            } else {
                MainTabs()
            }
        }
        .animation(.easeInOut, value: store.guest?.code)
        .animation(.easeInOut, value: store.envelopeOpened)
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
            } else {
                TabRoot { InfoView() }.tabItem { Label("Praktisk", systemImage: "mappin.and.ellipse") }.tag(AppTab.last)
            }
        }
        .onChange(of: store.selectedTab) { hideKeyboard() }
    }
}
