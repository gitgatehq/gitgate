import Foundation
import Testing
@testable import GitGate

@Test func publicClientsOnlyUseTheirRegisteredServer() throws {
    let github = OAuthClient(provider: .github, id: "Iv1.sample")
    let device = try github.request(host: "github.com", fields: [:], device: true)
    #expect(device.url?.absoluteString == "https://github.com/login/device/code")
    #expect(throws: GateError.self) { try github.validate(host: "github.com.example.org") }
    #expect(throws: GateError.self) { try github.validate(host: "github.com:443") }
    #expect(throws: GateError.self) { try OAuthClient(provider: .forgejo, id: "sample").validate(host: "gitlab.com") }
    #expect(throws: GateError.self) { try OAuthClient(provider: .gitlab, id: "").validate(host: "private.org") }
    let request = try github.request(host: "github.com", fields: ["refresh_token": "a+b&c"])
    #expect(request.url?.absoluteString == "https://github.com/login/oauth/access_token")
    #expect(String(decoding: try #require(request.httpBody), as: UTF8.self).contains("a%2Bb%26c"))
}

@Test func pkceBindsCallbackToLoginAndInstance() throws {
    for provider in [Provider.gitlab, .forgejo] {
        let client = OAuthClient(provider: provider, id: "public-client")
        let host = "forge.example.org:9443"
        let challenge = OAuthChallenge()
        let url = try challenge.url(client: client, host: host)
        #expect(url.port == 9443)
        #expect(url.path == (provider == .gitlab ? "/oauth/authorize" : "/login/oauth/authorize"))
        #expect(url.absoluteString.contains("code_challenge_method=S256"))
        #expect(!url.absoluteString.contains(challenge.verifier))
        #expect(url.absoluteString.contains("write_repository") == (provider == .gitlab))
        let callback = OAuthClient.callback + "?state=" + challenge.state + "&code=abc"
        for wrong in [callback + "&state=evil", callback + "&code=extra", callback + "&error=denied",
                      callback.replacingOccurrences(of: "oauth/", with: "wrong/"),
                      OAuthClient.callback + "?state=random&code=abc"] {
            #expect(throws: GateError.self) { try challenge.exchange(URL(string: wrong)!) }
        }
        let fields = try challenge.exchange(URL(string: callback)!)
        #expect(fields["code_verifier"] == challenge.verifier)
        let request = try client.request(host: host, fields: fields)
        #expect(request.url?.path == (provider == .gitlab ? "/oauth/token" : "/login/oauth/access_token"))
        #expect(request.url?.port == 9443)
        #expect(request.url?.query == nil)
        #expect(!String(decoding: try #require(request.httpBody), as: UTF8.self).contains("client_secret"))
    }
}

@Test @MainActor func onlyConfiguredHostsDiscoverPublicRepositories() throws {
    try withWorkspace { workspace, repo in
        let config = Configuration(oauthClients: ["gitlab.com": OAuthClient(provider: .gitlab, id: "test")])
        try workspace.save(config)
        try workspace.git.connect(true, to: workspace.includeURL)
        let git = workspace.git
        for host in ["gitlab.com", "gitlab.com.other.org", "other.org"] {
            let url = "https://" + host + "/nested/team/project.git"
            let resolved = try git.run(["ls-remote", "--get-url", url], in: repo)
            let expected = host == "gitlab.com" ? url.replacingOccurrences(of: "https:", with: "gitgate:") : url
            #expect(resolved == expected + "\n")
        }
        let request = try AccessRequest(remote: "gitgate://gitlab.com/nested/team/project.git")
        let (_, refs) = try RemoteTransport.discover(request, workspace: workspace, push: false, interactive: false) { access in
            #expect(access.item == nil)
            return Data("anonymous".utf8)
        }
        #expect(refs == Data("anonymous".utf8))
        #expect(throws: GateError.self) {
            try RemoteTransport.discover(request, workspace: workspace, push: true, interactive: false) { _ in
                Issue.record("Push must never be anonymous")
                return Data()
            }
        }
        #expect(throws: GateError.self) {
            try RemoteTransport.discover(request, workspace: workspace, push: false, interactive: false) { _ in
                throw HTTPSAccess.AuthenticationRequired()
            }
        }
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["GITGATE_KEYCHAIN_TEST"] == "1"))
@MainActor func oauthRotationUsesOnlyPrivateKeychain() throws {
    try withWorkspace { workspace, _ in
        let store = Store(workspace: workspace, helper: true)
        try store.activate([.https])
        for (provider, host) in [(Provider.github, "github.com"), (.gitlab, "gitlab.com"), (.forgejo, "forge.example.org")] {
            let scope = try Scope(host + "/team")
            let client = OAuthClient(provider: provider, id: "public-id")
            let item = Credential(scope: scope, repositories: [], account: "test", provider: provider, oauth: client)
            let original = try OAuthSession(.init(access_token: "expired", refresh_token: "refresh-test", expires_in: 1, error: nil))
            try store.replace(nil, with: item, token: original.encoded())
            defer { try? Keychain.remove(item) }
            var calls = 0
            func refresh(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
                calls += 1
                let url = try #require(request.url)
                #expect(url.host == host)
                #expect(String(decoding: try #require(request.httpBody), as: UTF8.self).contains("refresh_token=refresh-test"))
                let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                return (Data(#"{"access_token":"new-access","refresh_token":"rotated-test","expires_in":3600}"#.utf8), response)
            }
            for _ in 0..<2 { #expect(try workspace.accessToken(item, exchange: refresh) == Data("new-access".utf8)) }
            #expect(calls == 1)
            let saved = try JSONDecoder().decode(OAuthSession.self, from: Keychain.read(item))
            #expect(saved.refresh == "rotated-test")
            let json = try String(contentsOf: workspace.configURL, encoding: .utf8)
            #expect(!json.contains("refresh-test") && !json.contains("new-access") && !json.contains("rotated-test"))
            var manual = item
            manual.oauth = nil
            #expect(throws: Keychain.MissingItem.self) { try Keychain.read(manual) }
            let request = try AccessRequest(remote: "gitgate://" + host + "/team/web.git")
            #expect(try TransportAccess.resolve(request: request, workspace: workspace, interactive: false) == item)
            try store.remove(item)
            #expect(throws: Keychain.MissingItem.self) { try Keychain.read(item) }
        }
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["GITGATE_KEYCHAIN_TEST"] == "1"))
@MainActor func differentAccountOnlyOverridesRejectedRepository() throws {
    try withWorkspace { workspace, _ in
        let store = Store(workspace: workspace, helper: true)
        try store.activate([.https])
        let request = try AccessRequest(remote: "gitgate://github.com/team/web.git")
        let initial = Credential(scope: request.target.scope, repositories: [], account: "original")
        try store.replace(nil, with: initial, token: "original-value")
        defer { for item in store.config.credentials { try? Keychain.remove(item) } }
        let alternate = Credential(scope: request.target.scope, repositories: [], account: "another")
        try store.saveAccess(alternate, secret: "another-value", replacing: initial, request: request)
        let sibling = try AccessRequest(remote: "gitgate://github.com/team/api.git")
        #expect(store.config.credential(for: sibling.target) == initial)
        #expect(store.config.credential(for: request.target)?.repositories == ["web"])
        #expect(store.config.credential(for: request.target)?.account == "another")
    }
}

@Test func publicServicesAreReadyWithoutLocalConfiguration() throws {
    let config = Configuration()
    try config.validate()
    #expect(config.oauthClients == nil)
    #expect(config.clients.count == 2)
    #expect(config.clients["github.com"]?.provider == .github)
    #expect(config.clients["gitlab.com"]?.provider == .gitlab)
    let custom = OAuthClient(provider: .gitlab, id: "self-hosted")
    let mixed = Configuration(oauthClients: ["gitlab.com": custom, "git.example.org": custom])
    #expect(mixed.clients["gitlab.com"] == config.clients["gitlab.com"])
    #expect(mixed.clients["git.example.org"] == custom)
}
