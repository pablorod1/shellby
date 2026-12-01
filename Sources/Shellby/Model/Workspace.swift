import AppKit
import Observation
import ShellbyCore

enum ClaudeStatus: Int, Equatable, Comparable {
    case idle = 0     // sesión abierta esperando tu prompt
    case done = 1     // terminó el turno
    case working = 2  // procesando
    case waiting = 3  // pide permiso / necesita respuesta

    static func < (a: ClaudeStatus, b: ClaudeStatus) -> Bool { a.rawValue < b.rawValue }
}

struct ClaudeState: Equatable {
    var status: ClaudeStatus
    var sessionId: String?
    var message: String?
    var contextPercent: Double?
    var model: String?
    var costUSD: Double?
    var since = Date()
}

/// Un terminal (superficie de Ghostty). Una pestaña tiene uno o varios paneles en splits.
@Observable
final class Pane: Identifiable {
    let id: UUID
    @ObservationIgnored let view: TerminalSurfaceView
    var title = ""
    var pwd: String
    var claude: ClaudeState?

    init(id: UUID, view: TerminalSurfaceView, pwd: String) {
        self.id = id
        self.view = view
        self.pwd = pwd
    }

    var displayTitle: String {
        let t = title.trimmingCharacters(in: .whitespaces)
        // Claude Code pone "✳ <tarea>" (o un spinner) como título; lo dejamos limpio.
        if let first = t.unicodeScalars.first, !CharacterSet.alphanumerics.contains(first),
           !"/~.…".unicodeScalars.contains(first) {
            let cleaned = String(t.drop(while: { !$0.isLetter && !$0.isNumber })).trimmingCharacters(in: .whitespaces)
            if !cleaned.isEmpty { return cleaned }
        }
        // La integración de shell pone la ruta como título ("…/Dev/x"): usamos la carpeta.
        let looksLikePath = t.hasPrefix("/") || t.hasPrefix("~") || t.hasPrefix("…") || t.hasPrefix("...")
        if !t.isEmpty && !looksLikePath { return t }
        return pwd == Paths.home ? "~" : (pwd as NSString).lastPathComponent
    }
}

@Observable
final class TerminalTab: Identifiable {
    let id: UUID
    @ObservationIgnored let content: TabContentView

    var panes: [Pane]
    var root: SplitNode
    var focusedPaneID: UUID
    var zoomedPaneID: UUID?
    var customTitle: String?
    var placement: Placement
    /// Pasó algo (terminó, pide permiso, campana) mientras no la mirabas.
    var needsAttention = false

    init(id: UUID, pane: Pane, placement: Placement, customTitle: String? = nil) {
        self.id = id
        self.panes = [pane]
        self.root = .leaf(pane.id)
        self.focusedPaneID = pane.id
        self.placement = placement
        self.customTitle = customTitle
        self.content = TabContentView()
        content.tab = self
        content.addPane(pane.view)
    }

    var focused: Pane { panes.first { $0.id == focusedPaneID } ?? panes[0] }
    var pwd: String { focused.pwd }
    func pane(_ id: UUID) -> Pane? { panes.first { $0.id == id } }

    /// Estado de Claude más urgente entre los paneles (esperando > trabajando > terminado > idle).
    var claude: ClaudeState? {
        panes.compactMap(\.claude).max { $0.status < $1.status }
    }

    var claudePane: Pane? {
        panes.filter { $0.claude != nil }.max { $0.claude!.status < $1.claude!.status }
    }

    var displayTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        // Si un panel tiene Claude activo, su título (la tarea) es lo más útil.
        if let p = claudePane, p.claude?.status != .idle { return p.displayTitle }
        return focused.displayTitle
    }
}

struct TabGroup: Identifiable {
    var id: String { name }
    let name: String
    let projects: [ProjectBucket]
    var tabCount: Int { projects.reduce(0) { $0 + $1.tabs.count } }
}

struct ProjectBucket: Identifiable {
    var id: String { (name ?? "") + "|" + (path ?? "") }
    let name: String?
    let path: String?
    let tabs: [TerminalTab]
}

@Observable
final class Workspace {
    var tabs: [TerminalTab] = []
    var selectedID: UUID?
    var config: ProjectsConfig
    var configError: String?
    var collapsedGroups: Set<String> = []

    @ObservationIgnored let grouper: Grouper

    init() {
        let (config, error) = ProjectsConfig.loadOrCreate()
        self.config = config
        self.configError = error
        self.grouper = Grouper(config: config)
    }

    var selected: TerminalTab? { tabs.first { $0.id == selectedID } }

    func tab(for id: UUID) -> TerminalTab? { tabs.first { $0.id == id } }

    func locate(paneID: UUID) -> (TerminalTab, Pane)? {
        for t in tabs { if let p = t.pane(paneID) { return (t, p) } }
        return nil
    }

    func locate(view: TerminalSurfaceView) -> (TerminalTab, Pane)? {
        for t in tabs { if let p = t.panes.first(where: { $0.view === view }) { return (t, p) } }
        return nil
    }

    /// Pestañas agrupadas por grupo → proyecto, en orden estable.
    var groups: [TabGroup] {
        let byGroup = Dictionary(grouping: tabs, by: { $0.placement.group })
        return grouper.sortGroups(Array(byGroup.keys)).map { name in
            let groupTabs = byGroup[name] ?? []
            var order: [String] = []
            var buckets: [String: (String?, String?, [TerminalTab])] = [:]
            for t in groupTabs {
                let key = t.placement.projectPath ?? ""
                if buckets[key] == nil { order.append(key); buckets[key] = (t.placement.project, t.placement.projectPath, []) }
                buckets[key]!.2.append(t)
            }
            let projects = order.map { k in ProjectBucket(name: buckets[k]!.0, path: buckets[k]!.1, tabs: buckets[k]!.2) }
            return TabGroup(name: name, projects: projects)
        }
    }

    /// Orden visual (el de la sidebar): lo usan ⌘1…⌘9 y ⌘⇧[ ].
    var visualOrder: [TerminalTab] {
        groups.flatMap { $0.projects.flatMap(\.tabs) }
    }

    var activeClaudePanes: [(TerminalTab, Pane)] {
        tabs.flatMap { t in t.panes.filter { $0.claude != nil }.map { (t, $0) } }
    }

    func reloadConfig() {
        let (config, error) = ProjectsConfig.loadOrCreate()
        self.config = config
        self.configError = error
        grouper.update(config: config)
        for t in tabs { t.placement = grouper.place(t.pwd) }
    }
}
