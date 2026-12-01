import Foundation

/// Dónde cae un directorio: grupo (Trabajo, Clientes…) y repositorio/proyecto dentro del grupo.
public struct Placement: Equatable, Hashable {
    public var group: String
    /// Nombre del repo git o del proyecto declarado. nil si el directorio no está en ninguno.
    public var project: String?
    public var projectPath: String?

    public init(group: String, project: String? = nil, projectPath: String? = nil) {
        self.group = group
        self.project = project
        self.projectPath = projectPath
    }

    public static let otherGroup = "Otros"
}

public final class Grouper {
    public private(set) var config: ProjectsConfig
    private var gitRootCache: [String: String?] = [:]
    private let lock = NSLock()

    public init(config: ProjectsConfig) { self.config = config }

    public func update(config: ProjectsConfig) {
        lock.lock(); defer { lock.unlock() }
        self.config = config
    }

    public func place(_ rawPath: String) -> Placement {
        let path = normalize(rawPath)

        // 1. Proyectos declarados: gana el prefijo más largo.
        if let p = config.projects
            .filter({ path == $0.path || path.hasPrefix($0.path + "/") })
            .max(by: { $0.path.count < $1.path.count }) {
            return Placement(group: p.group ?? groupName(forPath: p.path), project: p.name, projectPath: p.path)
        }

        // 2. Automático: grupo = carpeta de primer nivel bajo root; proyecto = raíz git.
        let group = groupName(forPath: path)
        if let repo = gitRoot(for: path) {
            return Placement(group: group, project: (repo as NSString).lastPathComponent, projectPath: repo)
        }
        return Placement(group: group)
    }

    public func groupName(forPath path: String) -> String {
        let root = normalize(config.root)
        guard path.hasPrefix(root + "/") else { return Placement.otherGroup }
        let rest = path.dropFirst(root.count + 1)
        guard let first = rest.split(separator: "/").first.map(String.init) else { return Placement.otherGroup }
        if let named = config.groupNames[first] { return named }
        // Sin renombrado: capitalizamos la carpeta ("blog" → "Blog").
        return first.prefix(1).uppercased() + first.dropFirst()
    }

    /// Orden estable de grupos: primero `group_order`, luego alfabético, "Otros" al final.
    public func sortGroups(_ groups: [String]) -> [String] {
        let order = config.groupOrder
        return groups.sorted { a, b in
            if a == Placement.otherGroup { return false }
            if b == Placement.otherGroup { return true }
            let ia = order.firstIndex(of: a) ?? Int.max
            let ib = order.firstIndex(of: b) ?? Int.max
            if ia != ib { return ia < ib }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
    }

    public func gitRoot(for path: String) -> String? {
        lock.lock()
        if let cached = gitRootCache[path] { lock.unlock(); return cached }
        lock.unlock()

        var dir = path
        var found: String?
        let fm = FileManager.default
        while dir != "/" && !dir.isEmpty {
            if fm.fileExists(atPath: dir + "/.git") { found = dir; break }
            if dir == Paths.home { break }
            dir = (dir as NSString).deletingLastPathComponent
        }
        lock.lock(); gitRootCache[path] = found; lock.unlock()
        return found
    }

    private func normalize(_ path: String) -> String {
        var p = Paths.expand(path)
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }
}
