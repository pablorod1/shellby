import Foundation

/// JSON que Claude Code pasa por stdin al comando de `statusLine`.
public struct StatusLineInput: Decodable {
    public struct Workspace: Decodable {
        public var current_dir: String?
        public var project_dir: String?
    }
    public struct Model: Decodable {
        public var id: String?
        public var display_name: String?
    }
    public struct ContextWindow: Decodable {
        public struct CurrentUsage: Decodable {
            public var input_tokens: Int?
            public var cache_creation_input_tokens: Int?
            public var cache_read_input_tokens: Int?
        }
        public var context_window_size: Int?
        public var used_percentage: Double?
        public var current_usage: CurrentUsage?
    }
    public struct Cost: Decodable {
        public var total_cost_usd: Double?
        public var total_lines_added: Int?
        public var total_lines_removed: Int?
    }
    public struct RateLimits: Decodable {
        public struct Window: Decodable {
            public var used_percentage: Double?
            public var resets_at: Double?
        }
        public var five_hour: Window?
        public var seven_day: Window?
    }

    public var session_id: String?
    public var cwd: String?
    public var workspace: Workspace?
    public var model: Model?
    public var context_window: ContextWindow?
    public var cost: Cost?
    public var rate_limits: RateLimits?

    /// Porcentaje de contexto usado, nativo o calculado.
    public var contextPercent: Double? {
        if let p = context_window?.used_percentage { return p }
        guard let cw = context_window, let size = cw.context_window_size, size > 0, let u = cw.current_usage else { return nil }
        let used = (u.input_tokens ?? 0) + (u.cache_creation_input_tokens ?? 0) + (u.cache_read_input_tokens ?? 0)
        return Double(used) / Double(size) * 100
    }

    public var rateLimitSnapshot: RateLimitSnapshot? {
        guard let rl = rate_limits, rl.five_hour?.used_percentage != nil || rl.seven_day?.used_percentage != nil else { return nil }
        func w(_ x: RateLimits.Window?) -> RateLimitSnapshot.Window? {
            guard let x, x.used_percentage != nil else { return nil }
            return .init(usedPercentage: x.used_percentage, resetsAt: x.resets_at.map(StatusLine.normalizeEpoch))
        }
        return RateLimitSnapshot(updatedAt: Date().timeIntervalSince1970, fiveHour: w(rl.five_hour), sevenDay: w(rl.seven_day))
    }
}

public enum StatusLine {
    public struct Git: Equatable {
        public var branch: String
        public var dirty: Bool
        public init(branch: String, dirty: Bool) { self.branch = branch; self.dirty = dirty }
    }

    static func normalizeEpoch(_ v: Double) -> Double { v > 1e12 ? v / 1000 : v }

    // Paleta truecolor sobria (se lee bien en fondo oscuro y claro).
    static let dim = "\u{1B}[2m"
    static let reset = "\u{1B}[0m"
    static let bold = "\u{1B}[1m"
    static func rgb(_ r: Int, _ g: Int, _ b: Int) -> String { "\u{1B}[38;2;\(r);\(g);\(b)m" }
    static let accent = rgb(217, 119, 87)       // naranja Claude
    static let green = rgb(110, 190, 120)
    static let amber = rgb(230, 175, 70)
    static let red = rgb(230, 95, 90)
    static let muted = rgb(140, 140, 150)
    static let sep = " \(dim)│\(reset) "

    static func color(for percent: Double) -> String {
        percent >= 80 ? red : percent >= 50 ? amber : green
    }

    public static func bar(_ percent: Double, cells: Int) -> String {
        let p = max(0, min(100, percent))
        let filled = Int((p / 100 * Double(cells)).rounded())
        return color(for: p) + String(repeating: "█", count: filled) + reset
            + dim + String(repeating: "░", count: max(0, cells - filled)) + reset
    }

    public static func countdown(to date: Date, now: Date = Date()) -> String {
        let s = max(0, Int(date.timeIntervalSince(now)))
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        if d > 0 { return "\(d)d\(h)h" }
        if h > 0 { return "\(h)h\(m)m" }
        return "\(m)m"
    }

    public static func render(_ input: StatusLineInput, git: Git?, now: Date = Date()) -> String {
        var parts: [String] = []

        let model = input.model?.display_name
            .map { $0.replacingOccurrences(of: "Claude ", with: "") }
            ?? input.model?.id.map(Pricing.displayName) ?? "Claude"
        parts.append("\(accent)◆\(reset) \(bold)\(model)\(reset)")

        let dir = input.workspace?.project_dir ?? input.workspace?.current_dir ?? input.cwd ?? ""
        var where_ = (dir as NSString).lastPathComponent
        if let git {
            where_ += " \(muted)\(git.branch)\(git.dirty ? "*" : "")\(reset)"
        }
        if !where_.isEmpty { parts.append(where_) }

        if let ctx = input.contextPercent {
            parts.append("\(muted)ctx\(reset) \(bar(ctx, cells: 8)) \(Int(ctx.rounded()))%")
        }
        if let w = input.rate_limits?.five_hour, let p = w.used_percentage {
            var s = "\(muted)5h\(reset) \(bar(p, cells: 6)) \(Int(p.rounded()))%"
            if let r = w.resets_at {
                s += " \(dim)↻\(countdown(to: Date(timeIntervalSince1970: normalizeEpoch(r)), now: now))\(reset)"
            }
            parts.append(s)
        }
        if let w = input.rate_limits?.seven_day, let p = w.used_percentage {
            parts.append("\(muted)sem\(reset) \(bar(p, cells: 6)) \(Int(p.rounded()))%")
        }
        if let cost = input.cost?.total_cost_usd, cost > 0 {
            parts.append(String(format: "\(muted)$%.2f\(reset)", cost))
        }
        return parts.joined(separator: sep)
    }

    /// Rama y estado sin lanzar procesos salvo un `git status` muy acotado.
    public static func gitInfo(for dir: String) -> Git? {
        var d = dir
        let fm = FileManager.default
        while !d.isEmpty && d != "/" {
            let gitPath = d + "/.git"
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: gitPath, isDirectory: &isDir) {
                var headPath = gitPath + "/HEAD"
                if !isDir.boolValue, let txt = try? String(contentsOfFile: gitPath, encoding: .utf8),
                   let r = txt.range(of: "gitdir: ") {
                    // worktree: .git es un fichero que apunta al gitdir real
                    let gd = txt[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                    headPath = (gd.hasPrefix("/") ? gd : d + "/" + gd) + "/HEAD"
                }
                guard let head = try? String(contentsOfFile: headPath, encoding: .utf8) else { return nil }
                let h = head.trimmingCharacters(in: .whitespacesAndNewlines)
                let branch = h.hasPrefix("ref: refs/heads/") ? String(h.dropFirst(16)) : String(h.prefix(7))
                return Git(branch: branch, dirty: isDirty(d))
            }
            d = (d as NSString).deletingLastPathComponent
        }
        return nil
    }

    private static func isDirty(_ dir: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir, "--no-optional-locks", "status", "--porcelain", "-uno"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return !data.isEmpty
    }
}
