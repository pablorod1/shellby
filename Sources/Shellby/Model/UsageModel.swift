import Foundation
import Observation
import ShellbyCore

/// Consumo de Claude: límites oficiales del plan (vía HUD) + estimación local desde los JSONL.
@Observable
final class UsageModel {
    var rateLimits: RateLimitSnapshot?
    var summary = UsageScanner.Summary()
    var scanning = false

    @ObservationIgnored private let scanner = UsageScanner()
    @ObservationIgnored private let queue = DispatchQueue(label: "shellby.usage", qos: .utility)
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var watcher: FileWatcher?

    func start() {
        rateLimits = RateLimitSnapshot.load()
        Paths.ensureDir(Paths.supportDir)
        if !FileManager.default.fileExists(atPath: Paths.usageSnapshotFile) {
            FileManager.default.createFile(atPath: Paths.usageSnapshotFile, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        watcher = FileWatcher(path: Paths.usageSnapshotFile) { [weak self] in
            if let s = RateLimitSnapshot.load() { self?.rateLimits = s }
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 10
    }

    func refresh() {
        guard !scanning else { return }
        scanning = true
        queue.async { [scanner] in
            let s = scanner.scan()
            DispatchQueue.main.async {
                if s != self.summary { self.summary = s }
                self.scanning = false
            }
        }
    }

    var today: TokenUsage { summary.day(Date()) }
    var week: TokenUsage {
        summary.lastDays(7).reduce(into: TokenUsage()) { $0 += $1.1 }
    }
}

@Observable
final class SessionsModel {
    var sessions: [ClaudeSessionInfo] = []
    var loading = false
    @ObservationIgnored private var lastLoad: Date?

    func refresh(force: Bool = false) {
        if loading { return }
        if !force, let last = lastLoad, Date().timeIntervalSince(last) < 20 { return }
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let list = SessionIndex.recent(limit: 200)
            DispatchQueue.main.async {
                self.sessions = list
                self.loading = false
                self.lastLoad = Date()
            }
        }
    }
}
