import Foundation

/// Una pestaña declarada en `projects.toml`.
public struct TabSpec: Equatable, Hashable {
    public var title: String?
    /// Se escribe en el shell al abrir la pestaña (el shell sigue vivo si el comando termina).
    public var command: String?
    /// Subdirectorio relativo al proyecto, o ruta absoluta.
    public var cwd: String?

    public init(title: String? = nil, command: String? = nil, cwd: String? = nil) {
        self.title = title
        self.command = command
        self.cwd = cwd
    }
}

public struct ProjectSpec: Equatable, Hashable, Identifiable {
    public var id: String { path }
    public var name: String
    public var group: String?
    /// Ruta ya expandida (sin ~).
    public var path: String
    public var tabs: [TabSpec]

    public init(name: String, group: String? = nil, path: String, tabs: [TabSpec] = []) {
        self.name = name
        self.group = group
        self.path = path
        self.tabs = tabs
    }

    public func resolvedCwd(for tab: TabSpec) -> String {
        guard let cwd = tab.cwd, !cwd.isEmpty else { return path }
        let expanded = Paths.expand(cwd)
        return expanded.hasPrefix("/") ? expanded : (path as NSString).appendingPathComponent(expanded)
    }
}

public struct ProjectsConfig: Equatable {
    /// Carpeta raíz para la agrupación automática (por defecto ~/Dev).
    public var root: String
    /// Renombrado de carpetas de primer nivel a grupos: "acme-cloud" → "Acme".
    public var groupNames: [String: String]
    /// Orden de los grupos en la sidebar. Los no listados van después, alfabéticamente.
    public var groupOrder: [String]
    public var projects: [ProjectSpec]

    public init(root: String = Paths.home + "/Dev", groupNames: [String: String] = [:], groupOrder: [String] = [], projects: [ProjectSpec] = []) {
        self.root = root
        self.groupNames = groupNames
        self.groupOrder = groupOrder
        self.projects = projects
    }

    public static func parse(_ text: String) throws -> ProjectsConfig {
        let doc = try TOML.parse(text)
        var config = ProjectsConfig()

        if let settings = doc["settings"]?.table {
            if let root = settings["root"]?.string { config.root = Paths.expand(root) }
            if let order = settings["group_order"]?.array {
                config.groupOrder = order.compactMap(\.string)
            }
        }
        if let groups = doc["groups"]?.table {
            for (folder, name) in groups {
                if let name = name.string { config.groupNames[folder] = name }
            }
        }
        for entry in doc["project"]?.array ?? [] {
            guard let t = entry.table, let path = t["path"]?.string else { continue }
            let expanded = Paths.expand(path)
            let tabs: [TabSpec] = (t["tab"]?.array ?? []).compactMap { tv in
                guard let tt = tv.table else { return nil }
                return TabSpec(title: tt["title"]?.string, command: tt["command"]?.string, cwd: tt["cwd"]?.string)
            }
            config.projects.append(ProjectSpec(
                name: t["name"]?.string ?? (expanded as NSString).lastPathComponent,
                group: t["group"]?.string,
                path: expanded,
                tabs: tabs
            ))
        }
        return config
    }

    /// Carga ~/.config/shellby/projects.toml. Si no existe, escribe la plantilla.
    public static func loadOrCreate() -> (ProjectsConfig, error: String?) {
        let path = Paths.projectsFile
        if !FileManager.default.fileExists(atPath: path) {
            Paths.ensureDir(Paths.configDir)
            try? defaultTemplate.write(toFile: path, atomically: true, encoding: .utf8)
        }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return (ProjectsConfig(), "No se pudo leer \(path)")
        }
        do {
            return (try parse(text), nil)
        } catch {
            return (ProjectsConfig(), "projects.toml: \(error)")
        }
    }

    public static let defaultTemplate = """
    # Shellby — grupos, proyectos y pestañas
    # Se recarga solo al guardar.

    [settings]
    root = "~/Dev"                       # las carpetas de primer nivel bajo root son los grupos
    # group_order = ["Trabajo", "Clientes", "Personal"]

    [groups]                             # carpeta → nombre del grupo (opcional)
    # "acme-cloud" = "Acme"
    # personal = "Personal"

    # Cada [[project]] es un layout que se abre de golpe desde Proyectos o ⌘P.
    # [[project]]
    # name = "Mi app"
    # group = "Trabajo"
    # path = "~/Dev/trabajo/mi-app"
    #
    # [[project.tab]]
    # title = "dev"
    # command = "npm run dev"
    #
    # [[project.tab]]
    # title = "claude"
    # command = "claude"

    """
}
