import Foundation
import Testing
@testable import GitGate

@Test func sidebarGroupsRemoteNamespacesAndKeepsLocalFolders() {
    func project(_ name: String, _ url: String? = nil) -> Repository {
        Repository(directory: URL(fileURLWithPath: "/projects/" + name),
                   remote: url == nil ? nil : "origin", target: url.flatMap(Destination.init(remote:)),
                   author: "", email: "")
    }
    let local = project("local")
    let web = project("web", "https://example.org/team/web.git")
    let api = project("api", "git@example.org:team/api.git")
    let nested = project("app", "gitgate://example.org/team/mobile/app.git")
    let other = project("mirror", "file:///mirror")
    let groups = ProjectGroup.sections(for: [local, web, nested, other, api])
    #expect(groups.map(\.title) == ["team", "team/mobile", "Autres", "Locaux"])
    #expect(groups.map(\.rows) == [[web, api], [nested], [other], [local]])
    #expect(web.title == "team/web")

    let mirror = project("mirror", "https://second.org/team/web.git")
    let separate = ProjectGroup.sections(for: [web, mirror])
    #expect(separate.map(\.title) == ["team · example.org", "team · second.org"])
    #expect(separate.first?.id == groups.first?.id)
    #expect(ProjectGroup.sections(for: []).isEmpty)
}
