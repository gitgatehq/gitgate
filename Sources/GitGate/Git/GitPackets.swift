import Foundation

/* Git's stateless RPC wraps each HTTP request in length-prefixed packets.
   Keep the final body immutable between review and dispatch. */
enum GitPackets {
    static let invalid = GateError("Réponse ou requête Git invalide.")
    static let flush = Data("0000".utf8)

    static func size(_ header: Data) throws -> Int {
        guard header.count == 4, header.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let n = Int(String(decoding: header, as: UTF8.self), radix: 16),
              n == 0 || (5...65520).contains(n) else { throw invalid }
        return n
    }

    static func next(_ data: inout Data) throws -> Data? {
        let n = try size(data.prefix(4))
        guard n <= data.count else { throw invalid }
        if n == 0 { data.removeFirst(4); return nil }
        let payload = data.dropFirst(4).prefix(n - 4)
        data.removeFirst(n)
        return payload
    }

    static func packet(_ line: String) throws -> Data {
        guard line.utf8.count <= 65516 else { throw invalid }
        return Data((String(format: "%04x", line.utf8.count + 4) + line).utf8)
    }

    static func updates(_ body: Data) throws -> [PushUpdate] {
        var rest = body
        var changes: [PushUpdate] = []
        var seen = Set<String>()
        while let packet = try next(&rest) {
            let fields = packet.split(separator: 0, omittingEmptySubsequences: false)
            guard fields.count == 1 || (changes.isEmpty && fields.count == 2),
                  changes.count < 128, var line = String(data: fields[0], encoding: .utf8) else { throw invalid }
            if line.hasSuffix("\n") { line.removeLast() }
            let parts = line.components(separatedBy: " ")
            guard parts.count == 3, parts[0].wholeMatch(of: /[0-9a-f]{40}([0-9a-f]{24})?/) != nil,
                  parts[1].count == parts[0].count, parts[1].wholeMatch(of: /[0-9a-f]+/) != nil,
                  parts[2].hasPrefix("refs/heads/") || parts[2].hasPrefix("refs/tags/"),
                  parts[2].unicodeScalars.allSatisfy({ !$0.properties.isBidiControl && $0.value > 32 }),
                  seen.insert(parts[2]).inserted else { throw invalid }
            changes.append(PushUpdate(ref: parts[2], before: parts[0], after: parts[1]))
        }
        guard !changes.isEmpty, rest.isEmpty || rest.starts(with: "PACK".utf8) else { throw invalid }
        return changes
    }

    static func refs(_ advertisement: Data) throws -> [String] {
        var rest = advertisement
        var result: [String] = []
        var head: String?
        while let packet = try next(&rest) {
            let fields = packet.split(separator: 0)
            guard let raw = fields.first, let text = String(data: raw, encoding: .utf8) else { throw invalid }
            if fields.count == 2 {
                let caps = String(decoding: fields[1], as: UTF8.self).split(whereSeparator: \.isWhitespace)
                if let sym = caps.first(where: { $0.hasPrefix("symref=HEAD:") }) {
                    head = String(sym.dropFirst("symref=HEAD:".count))
                }
            }
            let line = text.trimmingCharacters(in: .newlines)
            guard !line.contains("\n"), !line.contains("\r") else { throw invalid }
            if line.hasPrefix("shallow ") || line.hasSuffix(" capabilities^{}") { continue }
            result.append(line.hasSuffix(" HEAD") ? head.map { "@\($0) HEAD" } ?? line : line)
        }
        return result
    }
}
