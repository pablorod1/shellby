import Foundation

/// Sesión antigua de Claude Code, reanudable con `claude --resume <id>`.
public struct ClaudeSessionInfo: Identifiable, Equatable, Hashable {
    public var id: String
    public var title: String
    public var firstPrompt: String?
    public var cwd: String
    public var gitBranch: String?
    public var modified: Date
    public var sizeBytes: Int

    public init(id: String, title: String, firstPrompt: String?, cwd: String, gitBranch: String?, modified: Date, sizeBytes: Int) {
        self.id = id
        self.title = title
        self.firstPrompt = firstPrompt
        self.cwd = cwd
        self.gitBranch = gitBranch
        self.modified = modified
        self.sizeBytes = sizeBytes
    }
}

public enum SessionIndex {
    /// Lista las `limit` sesiones más recientes. Solo lee cabeza y cola de cada fichero.
    public static func recent(limit: Int = 150, root: String = Paths.claudeProjectsDir) -> [ClaudeSessionInfo] {
        let fm = FileManager.default
        guard let projectDirs = try? fm.contentsOfDirectory(atPath: root) else { return [] }

        var candidates: [(path: String, mtime: Date, size: Int)] = []
        for dir in projectDirs {
            let full = root + "/" + dir
            guard let entries = try? fm.contentsOfDirectory(atPath: full) else { continue }
            for name in entries where name.hasSuffix(".jsonl") {
                let path = full + "/" + name
                guard let attrs = try? fm.attributesOfItem(atPath: path),
                      let mtime = attrs[.modificationDate] as? Date,
                      let size = attrs[.size] as? Int, size > 0 else { continue }
                candidates.append((path, mtime, size))
            }
        }
        candidates.sort { $0.mtime > $1.mtime }

        var out: [ClaudeSessionInfo] = []
        for c in candidates {
            if out.count >= limit { break }
            if let info = parse(path: c.path, mtime: c.mtime, size: c.size) { out.append(info) }
        }
        return out
    }

    static func parse(path: String, mtime: Date, size: Int) -> ClaudeSessionInfo? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let headSize = 256 * 1024
        let head = (try? handle.read(upToCount: headSize)) ?? Data()
        var tail = Data()
        if size > headSize {
            let tailSize = 128 * 1024
            try? handle.seek(toOffset: UInt64(max(headSize, size - tailSize)))
            tail = (try? handle.readToEnd()) ?? Data()
        }

        var cwd: String?
        var branch: String?
        var firstPrompt: String?
        var aiTitle: String?

        func scan(_ data: Data, isTail: Bool) {
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return }
            for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
                if raw.contains("\"type\":\"ai-title\""),
                   let obj = json(raw), let t = obj["aiTitle"] as? String, !t.isEmpty {
                    aiTitle = t // la última gana: el título se actualiza durante la sesión
                    continue
                }
                if isTail { continue }
                guard raw.contains("\"type\":\"user\"") else { continue }
                guard cwd == nil || firstPrompt == nil, let obj = json(raw) else { continue }
                if cwd == nil, let c = obj["cwd"] as? String { cwd = c }
                if branch == nil, let b = obj["gitBranch"] as? String, !b.isEmpty { branch = b }
                if firstPrompt == nil, obj["isMeta"] as? Bool != true,
                   let msg = obj["message"] as? [String: Any] {
                    if let s = msg["content"] as? String { firstPrompt = cleanPrompt(s) }
                    else if let blocks = msg["content"] as? [[String: Any]],
                            let textBlock = blocks.first(where: { $0["type"] as? String == "text" }),
                            let s = textBlock["text"] as? String { firstPrompt = cleanPrompt(s) }
                }
            }
        }
        scan(head, isTail: false)
        if !tail.isEmpty { scan(tail, isTail: true) }

        guard let cwd else { return nil }
        let id = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let title = aiTitle ?? firstPrompt ?? "Sesión sin título"
        return ClaudeSessionInfo(id: id, title: title, firstPrompt: firstPrompt, cwd: cwd, gitBranch: branch, modified: mtime, sizeBytes: size)
    }

    private static func json(_ line: Substring) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Quita etiquetas de comandos (<command-name>…) y recorta.
    static func cleanPrompt(_ s: String) -> String? {
        var t = s
        if t.hasPrefix("<") {
            // Mensajes de sistema/comando: intentamos sacar el nombre del comando.
            if let r = t.range(of: "<command-name>"), let e = t.range(of: "</command-name>") , r.upperBound <= e.lowerBound {
                t = String(t[r.upperBound..<e.lowerBound])
            } else {
                return nil
            }
        }
        t = t.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        return t.count > 120 ? String(t.prefix(120)) + "…" : t
    }
}
