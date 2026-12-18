import SwiftUI

struct IdentitiesView: View {
    @Bindable var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "person.crop.circle").font(.system(size: 28, weight: .light))
                .frame(width: 46, height: 46).foregroundStyle(Ink.mint).background(Ink.raised, in: .rect(cornerRadius: 11))
            let author = store.global
            let values = [author.name, author.email].filter { !$0.isEmpty }.joined(separator: "  ·  ")
            TitleRow(name: "Default identity", subtitle: values.isEmpty ? "No global identity set" : values)
            Button("Edit") { store.editor = .global }.buttonStyle(ActionStyle())
        }.padding(.horizontal, 21).frame(height: 86).panel()

        if store.profiles.isEmpty {
            Text("Add an identity to use a different commit name or email for an organization.")
                .foregroundStyle(Ink.muted)
        } else {
            VStack(spacing: 14) {
                ForEach(store.profiles) { identity in
                    let expanded = store.expanded == identity.id
                    let repositories = store.knownRepositories(for: identity)
                    let count = repositories.count
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 16) {
                            Button {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.19)) {
                                    store.expanded = expanded ? nil : identity.id
                                }
                            } label: {
                                HStack(spacing: 15) {
                                    monogram(identity)
                                    if expanded {
                                        Text(identity.name).font(.system(size: 21, weight: .semibold)).tracking(-0.4)
                                    } else {
                                        TitleRow(name: identity.name, subtitle: identity.email)
                                    }
                                    Spacer(minLength: 0)
                                    Text("\(count) \(count == 1 ? "repository" : "repositories")")
                                        .foregroundStyle(Ink.muted).font(.system(size: 13))
                                    Image(systemName: "chevron.down").rotationEffect(.degrees(expanded ? 180 : 0))
                                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
                                }.contentShape(.rect)
                            }.buttonStyle(.plain)
                            Button("Edit") { store.editor = .identity(identity) }.buttonStyle(ActionStyle())
                        }.padding(.horizontal, 21).frame(height: 80).hovering()
                        if expanded {
                            VStack(alignment: .leading, spacing: 16) {
                                Hairline()
                                HStack {
                                    attribute("Git name", identity.author)
                                    attribute("Git email", identity.email)
                                }
                                Hairline()
                                Text(store.connected ? "Automatically applied to" : "Applies when Git is connected")
                                    .foregroundStyle(Ink.muted)
                                ForEach(identity.scopes, id: \.self) { scope in
                                    let matched = repositories.filter { $0.scope == scope }
                                    HStack(spacing: 12) {
                                        ServerMark(size: 17)
                                        Text(scope.path + "/*").font(.system(size: 14, design: .monospaced))
                                        Spacer()
                                        Text("\(matched.count) repos").foregroundStyle(Ink.muted)
                                    }
                                }
                            }.padding(.horizontal, 21).padding(.bottom, 22)
                        }
                    }.panel()
                }
            }
        }
    }

    private func attribute(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).foregroundStyle(Ink.muted)
            Text(value).font(.system(size: 16, weight: .medium)).textSelection(.enabled)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func monogram(_ profile: Identity) -> some View {
        let tones = [Ink.mint, Color(hex: 0xc3b2fb), Color(hex: 0xe59ca3), Ink.amber, Color(hex: 0xb1c7f7)]
        let tone = tones[profile.name.utf8.reduce(0) { $0 + Int($1) } % tones.count]
        return Text(String(profile.name.prefix(1)).uppercased())
            .font(.system(size: 19, weight: .semibold)).foregroundStyle(tone)
            .frame(width: 43, height: 43)
            .background(tone.opacity(0.16), in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.09)))
    }
}
