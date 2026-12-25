import SwiftUI

struct BrowserLogin: View {
    let client: OAuthClient
    let scope: Scope
    let complete: (String, OAuthSession) throws -> Void
    @Binding var busy: Bool
    @Binding var error: String?
    @State private var login: OAuthLogin?
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let login {
                if let code = login.code {
                    Text("Saisissez ce code sur github.com/login/device")
                    HStack {
                        Text(code).font(.title2.monospaced().bold()).tracking(2).textSelection(.enabled)
                        Button("Copier") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(code, forType: .string)
                        }.buttonStyle(.link)
                        Spacer()
                        Link("Ouvrir GitHub ↗", destination: URL(string: "https://github.com/login/device")!)
                    }
                }
                HStack {
                    ProgressView().controlSize(.small)
                    Text("En attente de \(client.name)…").foregroundStyle(.secondary)
                    Spacer()
                    Button("Annuler", action: cancel).keyboardShortcut(.cancelAction)
                }
            } else {
                if client.provider == .forgejo {
                    Label("Forgejo peut accorder tous les droits de votre compte. Le choix des dépôts limite uniquement GitGate.",
                          systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(Palette.apricot).fixedSize(horizontal: false, vertical: true)
                }
                Button(action: start) {
                    HStack {
                        Image(systemName: "person.crop.circle")
                        Text("Continuer avec " + client.name)
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.callout)
                    }
                    .fontWeight(.semibold).padding(.horizontal, 14).frame(height: 40)
                    .foregroundStyle(.black).background(.white, in: .rect(cornerRadius: 9))
                }.buttonStyle(.plain)
            }
        }
        .onDisappear { cancel() }
    }

    private func cancel() {
        task?.cancel()
        login?.cancel()
        login = nil
        busy = false
    }

    private func start() {
        guard let anchor = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }), !busy else { return }
        let flow = OAuthLogin(client: client, host: scope.host, anchor: anchor)
        login = flow
        busy = true
        error = nil
        task = Task {
            defer { if login === flow { login = nil; busy = false } }
            do {
                let session = try await flow.login()
                let draft = Credential(scope: scope, repositories: [], account: "", provider: client.provider, oauth: client)
                let account = try await client.provider.prepare(draft, token: session.access).account
                try Task.checkCancellation()
                try complete(account, session)
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
