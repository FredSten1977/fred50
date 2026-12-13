import SwiftUI

struct HostView: View {
    var body: some View {
        Screen(title: "Vert") {
            NavigationLink { BroadcastView() } label: { hostRow("Send beskjed", "Push-varsel til gjestene", "megaphone") }
            NavigationLink { ApproveView() } label: { hostRow("Godkjenn låter", "Velg Early, Sen eller DJ set", "checkmark.seal") }
            NavigationLink { InboxView() } label: { hostRow("Meldinger til deg", "Avmeldinger og private meldinger", "tray") }
            NavigationLink { InfoView() } label: { hostRow("Praktisk info", "Slik gjestene ser den", "mappin.and.ellipse") }
        }
    }
    private func hostRow(_ t: String, _ s: String, _ icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title2).foregroundStyle(Theme.red).frame(width: 32)
            VStack(alignment: .leading) {
                Text(t).font(.system(size: 16, weight: .semibold))
                Text(s).font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
            Spacer(); Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
        }
        .foregroundStyle(Theme.ink).card()
    }
}

struct BroadcastView: View {
    @EnvironmentObject var store: Store
    @State private var group = "Alle"
    @State private var text = "Taxi fra Lysaker stasjon går 16.30. Si fra på Wallen om du vil sitte på!"
    @State private var important = true
    @State private var sent = false
    let groups = [("Alle", 42), ("Kommer", 38), ("Ikke svart", 6), ("Velg gjester", 5)]

    var body: some View {
        Screen(title: "Send beskjed") {
            if sent {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Sendt til \(count) gjester").font(.system(size: 18, weight: .semibold))
                    Text("Lås telefonen nå, så ser du varslet om 5 sekunder.").font(.system(size: 14)).foregroundStyle(Theme.muted)
                    Button("Send en ny beskjed") { sent = false }.buttonStyle(OutlineButton())
                }.card()
            } else {
                Text("Til").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted)
                FlowRow(items: groups.map(\.0), selected: $group)
                TextField("Beskjed", text: $text, axis: .vertical).lineLimit(3...8).padding(12)
                    .background(Color.white).overlay(Rectangle().stroke(Theme.line))
                Toggle("Viktig, lyd selv om Fokus er på", isOn: $important).tint(Theme.red)
                Button("Send til \(count) gjester") {
                    store.broadcast(text, important: important); sent = true
                }
                .buttonStyle(PrimaryButton(color: Theme.red))
                Text("I prototypen sendes varslet bare til denne telefonen.").font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }
    private var count: Int { groups.first { $0.0 == group }?.1 ?? 0 }
}

struct FlowRow: View {
    let items: [String]
    @Binding var selected: String
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
            ForEach(items, id: \.self) { i in
                Button(i) { selected = i }
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(selected == i ? Theme.ink : .clear)
                    .foregroundStyle(selected == i ? Theme.cream : Theme.ink)
                    .overlay(Rectangle().stroke(Theme.ink))
            }
        }
    }
}

struct ApproveView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Screen(title: "Godkjenn låter") {
            let pending = store.songs.filter { $0.list == nil && !$0.rejected }
            Text(pending.isEmpty ? "Alt er behandlet." : "\(pending.count) forslag venter. Velg liste for hver sang.")
                .font(.system(size: 15)).foregroundStyle(Theme.muted)
            ForEach(Array(pending.enumerated()), id: \.element.id) { i, s in
                VStack(alignment: .leading, spacing: 10) {
                    SongRow(song: s, seed: i)
                    HStack(spacing: 6) {
                        ForEach(SongList.allCases) { l in
                            Button(l == .early ? "Early" : l == .late ? "Sen" : "DJ set") { withAnimation { store.approve(s, to: l) } }
                                .buttonStyle(PrimaryButton())
                        }
                        Button("Avvis") { withAnimation { store.approve(s, to: nil) } }.buttonStyle(OutlineButton(color: Theme.red))
                    }
                }
            }
        }
    }
}

struct InboxView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Screen(title: "Meldinger") {
            ForEach(store.inbox) { m in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(m.kind) · \(m.from)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.red)
                    Text(m.text).font(.system(size: 15))
                }.card()
            }
        }
    }
}
