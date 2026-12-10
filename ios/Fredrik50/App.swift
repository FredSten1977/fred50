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
        TabView {
            HomeView().tabItem { Label("Hjem", systemImage: "house") }
            SongsView().tabItem { Label("Låter", systemImage: "music.note.list") }
            MemoriesView().tabItem { Label("Minner", systemImage: "photo.on.rectangle") }
            WallView().tabItem { Label("Wall", systemImage: "bubble.left.and.bubble.right") }
            if store.isHost {
                HostView().tabItem { Label("Vert", systemImage: "megaphone") }
            } else {
                InfoView().tabItem { Label("Praktisk", systemImage: "mappin.and.ellipse") }
            }
        }
    }
}
