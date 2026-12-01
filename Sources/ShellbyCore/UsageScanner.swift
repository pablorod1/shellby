import Foundation

/// Lee incrementalmente los JSONL de ~/.claude/projects y agrega tokens/coste por día y modelo.
/// Solo procesa bytes nuevos en cada pasada; la primera lee los ficheros de los últimos `days` días.
public final class UsageScanner {
    public struct Summary: Equatable {
        /// Clave: "yyyy-MM-dd" en hora local.
        public var byDay: [String: TokenUsage] = [:]
        /// Clave: día → modelo.
        public var byDayModel: [String: [String: TokenUsage]] = [:]
        /// Por proyecto (cwd) hoy.
        public var todayByCwd: [String: TokenUsage] = [:]
        public var lastScan: Date?

        public init() {}

        public func day(_ date: Date) -> TokenUsage { byDay[UsageScanner.dayKey(date)] ?? TokenUsage() }

        public func lastDays(_ n: Int, until date: Date = Date()) -> [(String, TokenUsage)] {
            (0..<n).reversed().map { offset in
                let d = Calendar.current.date(byAdding: .day, value: -offset, to: date)!
                let key = UsageScanner.dayKey(d)
                return (key, byDay[key] ?? TokenUsage())
            }
        }
    }

    private struct FileState {
        var offset: UInt64
        var seenIds: Set<String>
    }

    private let root: String
    private let days: Int
    private var files: [String: FileState] = [:]
    public private(set) var summary = Summary()

    public init(root: String = Paths.claudeProjectsDir, days: Int = 8) {
        self.root = root
        self.days = days
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    public static func dayKey(_ date: Date) -> String { dayFormatter.string(from: date) }

    /// Ejecutar fuera del hilo principal.
    @discardableResult
    public func scan() -> Summary {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: URL(fileURLWithPath: root),
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return summary }

        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let mtime = values.contentModificationDate, mtime >= cutoff,
                  let size = values.fileSize else { continue }
            let path = url.path
            var state = files[path] ?? FileState(offset: 0, seenIds: [])
            if UInt64(size) < state.offset { state = FileState(offset: 0, seenIds: []) } // reescrito
            if UInt64(size) == state.offset { continue }
            state.offset = ingest(path: path, from: state.offset, seen: &state.seenIds, cutoff: cutoff)
            files[path] = state
        }
        summary.lastScan = Date()
        return summary
    }

    private struct Line: Decodable {
        struct Message: Decodable {
            struct Usage: Decodable {
                struct CacheCreation: Decodable {
                    var ephemeral_5m_input_tokens: Int?
                    var ephemeral_1h_input_tokens: Int?
                }
                var input_tokens: Int?
                var output_tokens: Int?
                var cache_creation_input_tokens: Int?
                var cache_read_input_tokens: Int?
                var cache_creation: CacheCreation?
            }
            var id: String?
            var model: String?
            var usage: Usage?
        }
        var message: Message?
        var timestamp: String?
        var requestId: String?
        var cwd: String?
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let needleAssistant = Array(#""type":"assistant""#.utf8)
    private static let needleUsage = Array(#""usage""#.utf8)

    /// Devuelve el nuevo offset (justo tras el último salto de línea completo).
    private func ingest(path: String, from offset: UInt64, seen: inout Set<String>, cutoff: Date) -> UInt64 {
        guard let handle = FileHandle(forReadingAtPath: path) else { return offset }
        defer { try? handle.close() }
        do { try handle.seek(toOffset: offset) } catch { return offset }
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return offset }

        let decoder = JSONDecoder()
        var consumed = 0
        let today = Self.dayKey(Date())

        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            let count = raw.count
            var start = 0
            while start < count {
                guard let nl = memchr(base + start, 0x0A, count - start) else { break }
                let end = base.distance(to: UnsafeRawPointer(nl))
                let len = end - start
                defer { start = end + 1; consumed = start }
                guard len > 40 else { continue }
                let linePtr = base + start
                guard Self.needleAssistant.withUnsafeBytes({ memmem(linePtr, len, $0.baseAddress, $0.count) }) != nil,
                      Self.needleUsage.withUnsafeBytes({ memmem(linePtr, len, $0.baseAddress, $0.count) }) != nil
                else { continue }

                let lineData = Data(bytes: linePtr, count: len)
                guard let line = try? decoder.decode(Line.self, from: lineData),
                      let msg = line.message, let usage = msg.usage, let model = msg.model,
                      model.hasPrefix("claude-"),
                      let ts = line.timestamp, let date = Self.isoFormatter.date(from: ts), date >= cutoff
                else { continue }

                let dedupe = (msg.id ?? "") + ":" + (line.requestId ?? "")
                if dedupe != ":" {
                    if seen.contains(dedupe) { continue }
                    seen.insert(dedupe)
                }

                var u = TokenUsage()
                u.input = usage.input_tokens ?? 0
                u.output = usage.output_tokens ?? 0
                u.cacheRead = usage.cache_read_input_tokens ?? 0
                if let cc = usage.cache_creation {
                    u.cacheWrite5m = cc.ephemeral_5m_input_tokens ?? 0
                    u.cacheWrite1h = cc.ephemeral_1h_input_tokens ?? 0
                } else {
                    u.cacheWrite5m = usage.cache_creation_input_tokens ?? 0
                }
                u.messages = 1
                if let p = Pricing.price(for: model) {
                    u.costUSD = (Double(u.input) * p.input
                        + Double(u.output) * p.output
                        + Double(u.cacheRead) * p.cacheRead
                        + Double(u.cacheWrite5m) * p.cacheWrite5m
                        + Double(u.cacheWrite1h) * p.cacheWrite1h) / 1_000_000
                }

                let day = Self.dayKey(date)
                summary.byDay[day, default: TokenUsage()] += u
                summary.byDayModel[day, default: [:]][model, default: TokenUsage()] += u
                if day == today, let cwd = line.cwd {
                    summary.todayByCwd[cwd, default: TokenUsage()] += u
                }
            }
        }
        return offset + UInt64(consumed)
    }
}

/// Snapshot de límites del plan escrito por `shellbyctl hud` (datos oficiales de Claude Code).
public struct RateLimitSnapshot: Codable, Equatable {
    public struct Window: Codable, Equatable {
        public var usedPercentage: Double?
        /// Epoch en segundos.
        public var resetsAt: Double?

        public init(usedPercentage: Double?, resetsAt: Double?) {
            self.usedPercentage = usedPercentage
            self.resetsAt = resetsAt
        }

        public var resetDate: Date? { resetsAt.map { Date(timeIntervalSince1970: $0) } }
    }

    public var updatedAt: Double
    public var fiveHour: Window?
    public var sevenDay: Window?

    public init(updatedAt: Double, fiveHour: Window?, sevenDay: Window?) {
        self.updatedAt = updatedAt
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
    }

    public static func load(from path: String = Paths.usageSnapshotFile) -> RateLimitSnapshot? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONDecoder().decode(RateLimitSnapshot.self, from: data)
    }

    public func save(to path: String = Paths.usageSnapshotFile) {
        Paths.ensureDir((path as NSString).deletingLastPathComponent)
        guard let data = try? JSONEncoder().encode(self) else { return }
        let tmp = path + ".tmp"
        FileManager.default.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: 0o600])
        _ = rename(tmp, path)
    }
}
