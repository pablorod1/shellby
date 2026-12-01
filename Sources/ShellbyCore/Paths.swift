import Foundation

public enum Paths {
    public static let home = FileManager.default.homeDirectoryForCurrentUser.path

    /// ~/.config/shellby — configuración editable a mano.
    public static var configDir: String { home + "/.config/shellby" }
    public static var projectsFile: String { configDir + "/projects.toml" }
    public static var ghosttyConfigFile: String { configDir + "/ghostty.conf" }

    /// ~/Library/Application Support/Shellby — estado y caché.
    public static var supportDir: String { home + "/Library/Application Support/Shellby" }
    /// Socket datagram por el que llegan hooks y HUD. Ruta corta: el límite de sun_path es 104 bytes.
    public static var socketPath: String { supportDir + "/s.sock" }
    public static var usageSnapshotFile: String { supportDir + "/rate-limits.json" }
    public static var usageCacheFile: String { supportDir + "/usage-cache.json" }

    public static var claudeProjectsDir: String { home + "/.claude/projects" }

    public static func expand(_ path: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        return path
    }

    public static func abbreviate(_ path: String) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    public static func ensureDir(_ path: String) {
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }
}
