import AppKit
import SwiftUI
import Observation
import ShellbyCore

/// Elemento del buscador rápido.
struct SwitcherItem: Identifiable {
    enum Kind: Int { case tab = 0, project, folder, session, action }

    let id: String
    let kind: Kind
    let icon: String
    let title: String
    let detail: String?
    var tint: Color = .secondary
    var status: ClaudeStatus?
    let run: () -> Void

    var kindLabel: String {
        switch kind {
        case .tab: return "Pestaña"
        case .project: return "Proyecto"
        case .folder: return "Carpeta"
        case .session: return "Sesión"
        case .action: return "Acción"
        }
    }
}

@Observable
final class SwitcherModel {
    var query = "" { didSet { selection = 0 } }
    var selection = 0
    var allItems: [SwitcherItem] = []

    var results: [SwitcherItem] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            // Sin búsqueda: pestañas, proyectos, sesiones recientes y acciones.
            let tabs = allItems.filter { $0.kind == .tab }
            let projects = allItems.filter { $0.kind == .project }
            let sessions = allItems.filter { $0.kind == .session }.prefix(6)
            let actions = allItems.filter { $0.kind == .action }
            return tabs + projects + sessions + actions
        }
        let kindBonus: [SwitcherItem.Kind: Int] = [.tab: 12, .project: 10, .folder: 6, .session: 4, .action: 8]
        return allItems
            .compactMap { item -> (SwitcherItem, Int)? in
                guard let s = FuzzyMatch.best(query, title: item.title, detail: item.detail) else { return nil }
                return (item, s + (kindBonus[item.kind] ?? 0))
            }
            .sorted { $0.1 > $1.1 }
            .prefix(60)
            .map(\.0)
    }

    func move(_ delta: Int) {
        let n = results.count
        guard n > 0 else { return }
        selection = (selection + delta + n) % n
    }
}

/// Panel flotante tipo ⌘P: pestañas, proyectos, repos, sesiones de Claude y acciones.
final class QuickSwitcher {
    private let controller: WorkspaceController
    private let sessions: SessionsModel
    private let actions: () -> [SwitcherItem]
    private var panel: SwitcherPanel?
    private let model = SwitcherModel()
    private var cachedFolders: [String] = []

    init(controller: WorkspaceController, sessions: SessionsModel, actions: @escaping () -> [SwitcherItem]) {
        self.controller = controller
        self.sessions = sessions
        self.actions = actions
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let folders = Self.scanRepos(root: controller.workspace.config.root)
            DispatchQueue.main.async { self?.cachedFolders = folders }
        }
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        guard let parent = controller.window else { return }
        sessions.refresh()
        model.allItems = buildItems()
        model.query = ""
        model.selection = 0

        let panel = self.panel ?? makePanel()
        self.panel = panel
        let width: CGFloat = 640, height: CGFloat = 440
        let pf = parent.frame
        panel.setFrame(NSRect(x: pf.midX - width / 2, y: pf.maxY - height - pf.height * 0.14, width: width, height: height), display: true)
        if panel.parent == nil { parent.addChildWindow(panel, ordered: .above) }
        panel.makeKeyAndOrderFront(nil)

    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        if let tab = controller.workspace.selected {
            controller.window?.makeKeyAndOrderFront(nil)
            controller.window?.makeFirstResponder(tab.focused.view)
        }
    }

    fileprivate func runSelected() {
        let r = model.results
        guard r.indices.contains(model.selection) else { return }
        let item = r[model.selection]
        hide()
        item.run()
    }

    private func makePanel() -> SwitcherPanel {
        let p = SwitcherPanel(contentRect: .zero, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovable = false
        p.hasShadow = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.standardWindowButton(.closeButton)?.isHidden = true
        p.standardWindowButton(.miniaturizeButton)?.isHidden = true
        p.standardWindowButton(.zoomButton)?.isHidden = true
        p.onResign = { [weak self] in self?.hide() }
        let host = NSHostingView(rootView: SwitcherView(
            model: model,
            onPick: { [weak self] item in
                self?.hide()
                item.run()
            },
            onSubmit: { [weak self] in self?.runSelected() },
            onCancel: { [weak self] in self?.hide() }))
        p.contentView = host
        return p
    }

    // MARK: Datos

    private func buildItems() -> [SwitcherItem] {
        let ws = controller.workspace
        var items: [SwitcherItem] = []
        let ctl = controller

        for tab in ws.visualOrder {
            let detail = [tab.placement.group, tab.placement.project, tab.panes.count > 1 ? "\(tab.panes.count) paneles" : nil]
                .compactMap { $0 }.joined(separator: " · ")
            items.append(SwitcherItem(id: "tab-\(tab.id)", kind: .tab, icon: "terminal", title: tab.displayTitle,
                                      detail: detail, tint: groupColor(tab.placement.group), status: tab.claude?.status) {
                ctl.select(tab.id)
            })
        }
        for p in ws.config.projects {
            let tabs = p.tabs.map { $0.title ?? $0.command ?? "shell" }.joined(separator: ", ")
            let group = p.group ?? ws.grouper.groupName(forPath: p.path)
            items.append(SwitcherItem(id: "proj-\(p.path)", kind: .project, icon: "play.rectangle", title: p.name,
                                      detail: "\(group) · \(tabs)", tint: groupColor(group)) { ctl.open(project: p) })
        }
        for f in cachedFolders {
            let place = ws.grouper.place(f)
            items.append(SwitcherItem(id: "dir-\(f)", kind: .folder, icon: "folder", title: (f as NSString).lastPathComponent,
                                      detail: Paths.abbreviate(f), tint: groupColor(place.group)) {
                ctl.newTab(cwd: f)
            })
        }
        for s in sessions.sessions.prefix(120) {
            let place = ws.grouper.place(s.cwd)
            let when = RelativeDateTimeFormatter().localizedString(for: s.modified, relativeTo: Date())
            items.append(SwitcherItem(id: "sess-\(s.id)", kind: .session, icon: "sparkle", title: s.title,
                                      detail: "\(place.project ?? (s.cwd as NSString).lastPathComponent) · \(when)",
                                      tint: Color(red: 0.85, green: 0.47, blue: 0.34)) { ctl.resume(session: s) })
        }
        items += actions()
        return items
    }

    /// Repos git hasta dos niveles bajo la raíz (~/Dev/x y ~/Dev/x/y).
    static func scanRepos(root: String) -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        func children(_ dir: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: dir)) ?? [])
                .filter { !$0.hasPrefix(".") && $0 != "node_modules" }
                .map { dir + "/" + $0 }
                .filter { var d: ObjCBool = false; return fm.fileExists(atPath: $0, isDirectory: &d) && d.boolValue }
        }
        for a in children(root) {
            if fm.fileExists(atPath: a + "/.git") { out.append(a); continue }
            for b in children(a) where fm.fileExists(atPath: b + "/.git") { out.append(b) }
        }
        return out.sorted()
    }
}

final class SwitcherPanel: NSPanel {
    var onResign: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func resignKey() {
        super.resignKey()
        onResign?()
    }
}

private struct SwitcherView: View {
    @Bindable var model: SwitcherModel
    let onPick: (SwitcherItem) -> Void
    let onSubmit: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(.secondary)
                SearchField(text: $model.query, placeholder: "Pestañas, proyectos, carpetas, sesiones…",
                            onMove: { model.move($0) }, onSubmit: onSubmit, onCancel: onCancel)
                    .frame(height: 24)
                Text("esc").font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).stroke(Color.primary.opacity(0.15)))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            Divider().opacity(0.6)

            let results = model.results
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { i, item in
                            SwitcherRow(item: item, selected: i == model.selection)
                                .contentShape(Rectangle())
                                .onTapGesture { onPick(item) }
                                .onHover { if $0 { model.selection = i } }
                        }
                        if results.isEmpty {
                            Text("Sin resultados").font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 30)
                        }
                    }
                    .padding(6)
                }
                .scrollIndicators(.never)
                .onChange(of: model.selection) { _, s in
                    if results.indices.contains(s) { proxy.scrollTo(results[s].id) }
                }
            }
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08)))
    }
}

private struct SwitcherRow: View {
    let item: SwitcherItem
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(item.tint.opacity(0.16)).frame(width: 26, height: 26)
                if let status = item.status {
                    ClaudeGlyph(status: status)
                } else {
                    Image(systemName: item.icon).font(.system(size: 12, weight: .medium)).foregroundStyle(item.tint)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 13)).lineLimit(1)
                if let d = item.detail, !d.isEmpty {
                    Text(d).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(item.kindLabel).font(.system(size: 10.5)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.accentColor.opacity(0.22) : .clear))
    }
}

/// NSTextField nativo: actualiza la búsqueda en cada tecla y traduce ↑ ↓ ↩ esc (y ⌃N/⌃P).
private struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onMove: (Int) -> Void
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 17)
        f.placeholderString = placeholder
        f.delegate = context.coordinator
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        DispatchQueue.main.async { f.window?.makeFirstResponder(f) }
        return f
    }

    func updateNSView(_ f: NSTextField, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text { f.stringValue = text }
        if f.window?.firstResponder != f.currentEditor() {
            DispatchQueue.main.async { f.window?.makeFirstResponder(f) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchField
        init(parent: SearchField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            guard let f = note.object as? NSTextField else { return }
            parent.text = f.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            switch sel {
            case #selector(NSResponder.moveUp(_:)): parent.onMove(-1); return true
            case #selector(NSResponder.moveDown(_:)): parent.onMove(1); return true
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit(); return true
            case #selector(NSResponder.cancelOperation(_:)): parent.onCancel(); return true
            default:
                if let e = NSApp.currentEvent, e.modifierFlags.contains(.control), let c = e.charactersIgnoringModifiers {
                    if c == "n" || c == "j" { parent.onMove(1); return true }
                    if c == "p" || c == "k" { parent.onMove(-1); return true }
                }
                return false
            }
        }
    }
}
