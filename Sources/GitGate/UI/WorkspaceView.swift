import SwiftUI

struct WorkspaceView: View {
    @Bindable var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 213)
            Rectangle().fill(Ink.line).frame(width: 1)
            VStack(spacing: 0) {
                bar
                Hairline()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        heading
                        switch store.tab {
                        case .access: AccessView(store: store)
                        case .identities: IdentitiesView(store: store)
                        }
                    }
                    .padding(.horizontal, 32).padding(.top, 29).padding(.bottom, 32)
                }.id(store.tab).scrollBounceBehavior(.basedOnSize)
            }
        }
        .background(Ink.canvas).ignoresSafeArea(.container, edges: .top)
        .preferredColorScheme(.dark).tint(Ink.mint).foregroundStyle(Ink.text)
        .font(.system(size: 14))
        .sheet(item: $store.editor) { editor in
            Group {
                switch editor {
                case .token(let item): TokenEditor(store: store, item: item)
                case .identity(let item): IdentityEditor(store: store, item: item)
                case .global: GlobalEditor(store: store)
                case .settings: SettingsView(store: store)
                case .repository(let row): RepoDetails(store: store, row: row)
                }
            }.background(Ink.panel).tint(Ink.mint).foregroundStyle(Ink.text).preferredColorScheme(.dark)
        }
        .alert("GitGate", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if store.editor == nil && !store.scanning { store.refresh() }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                GateMark().fill(Ink.mint, style: FillStyle(eoFill: true)).frame(width: 30, height: 30)
                Text("GitGate").font(.system(size: 25, weight: .bold)).tracking(-1)
            }.padding(.leading, 10).padding(.top, 51).padding(.bottom, 29)

            Menu {
                Button("All organizations") { store.filter = "" }
                Divider()
                ForEach(store.organizations, id: \.self) { org in Button(org) { store.filter = org } }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "building.2").foregroundStyle(Ink.muted)
                    Text(store.filter.isEmpty ? "All organizations" : store.filter).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Ink.muted)
                }.padding(.horizontal, 11).frame(height: 39).panel()
            }.buttonStyle(.plain).menuIndicator(.hidden).disabled(store.organizations.isEmpty).padding(.bottom, 22)
            ForEach(Tab.allCases, id: \.self) { tab in
                nav(tab.rawValue, icon: tab.icon, active: store.tab == tab) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { store.tab = tab }
                }
            }
            Spacer()
            nav("Settings", icon: "gearshape", active: false) { store.editor = .settings }
        }.padding(.horizontal, 12).padding(.bottom, 15).background(Ink.side)
    }

    private func nav(_ text: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 17)).frame(width: 20)
                    .foregroundStyle(active ? Ink.mint : Ink.muted)
                Text(text).font(.system(size: 15, weight: active ? .semibold : .regular))
                Spacer()
            }.padding(.horizontal, 12).frame(height: 42)
                .background(active ? Ink.selected : Color.clear).hovering().clipShape(.rect(cornerRadius: 8))
        }.buttonStyle(.plain).padding(.bottom, 4)
    }

    private var bar: some View {
        HStack(spacing: 11) {
            Image(systemName: "laptopcomputer").font(.system(size: 16)).foregroundStyle(Ink.muted)
            Text("This Mac").fontWeight(.medium)
            Spacer()
            if store.scanning { ProgressView().controlSize(.small) }
            Button { store.editor = .settings } label: {
                HStack(spacing: 8) {
                    Circle().fill(store.connected ? Ink.mint : Ink.muted).frame(width: 7, height: 7)
                    Text(store.connected ? "Git connected" : "Disconnected")
                }
            }.buttonStyle(.plain)
            Rectangle().fill(Ink.outline).frame(width: 1, height: 15).padding(.horizontal, 5)
            Button { store.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.plain).help("Refresh  ⌘R")
        }.padding(.horizontal, 32).frame(height: 55).background(Ink.canvas)
    }

    private var heading: some View {
        HStack {
            Text(store.tab.rawValue).font(.system(size: 32, weight: .semibold)).tracking(-0.9)
            Spacer()
            switch store.tab {
            case .access:
                if store.connected || !store.config.credentials.isEmpty {
                    Button { store.editor = .token(nil) } label: { Label("Add access", systemImage: "plus") }
                }
            case .identities:
                Button { store.editor = .identity(nil) } label: { Label("Add identity", systemImage: "plus") }
            }
        }.buttonStyle(ActionStyle(primary: true))
    }
}
