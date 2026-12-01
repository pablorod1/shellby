import AppKit
import GhosttyKit
import ShellbyCore
import UserNotifications

/// Orquesta pestañas y paneles: los crea, cierra, divide y selecciona, y aplica los eventos
/// de Ghostty y de Claude Code.
final class WorkspaceController: NSObject, GhosttyRuntimeDelegate {
    let workspace: Workspace
    let container: TerminalContainerView
    weak var window: NSWindow?
    /// Abre el buscador rápido (lo pone el AppDelegate).
    var onToggleSwitcher: (() -> Void)?

    private var hookListener: IPC.Listener?
    private var configWatcher: FileWatcher?
    private let notifications = Notifier()

    init(workspace: Workspace) {
        self.workspace = workspace
        self.container = TerminalContainerView()
        super.init()
        GhosttyRuntime.shared.delegate = self

        hookListener = IPC.Listener { [weak self] event in self?.handle(event) }
        if hookListener == nil { NSLog("[Shellby] no se pudo abrir el socket \(Paths.socketPath)") }

        configWatcher = FileWatcher(path: Paths.projectsFile) { [weak self] in self?.workspace.reloadConfig() }
        notifications.onActivate = { [weak self] paneID in
            NSApp.activate(ignoringOtherApps: true)
            guard let self, let (tab, pane) = self.workspace.locate(paneID: paneID) else { return }
            self.select(tab.id)
            self.focus(pane, in: tab)
        }
    }

    // MARK: - Paneles

    private func makePane(cwd: String, command: String?, context: ghostty_surface_context_e) -> Pane? {
        guard let app = GhosttyRuntime.shared.app else { return nil }
        let id = UUID()
        var spec = SurfaceSpec(workingDirectory: cwd)
        // Cada panel tiene su id: así dos `claude` en splits no se pisan el estado.
        spec.env["SHELLBY_TAB_ID"] = id.uuidString
        spec.env["TERM_PROGRAM"] = "Shellby"
        if let command, !command.isEmpty { spec.initialInput = command + "\n" }
        let view = TerminalSurfaceView(app: app, paneID: id, spec: spec, context: context)
        guard view.surface != nil else { return nil }
        view.onFocus = { [weak self] v in self?.paneDidFocus(v) }
        return Pane(id: id, view: view, pwd: cwd)
    }

    private func paneDidFocus(_ view: TerminalSurfaceView) {
        guard let (tab, pane) = workspace.locate(view: view), tab.focusedPaneID != pane.id else { return }
        tab.focusedPaneID = pane.id
        updatePlacement(tab)
        tab.content.relayout()
    }

    private func focus(_ pane: Pane, in tab: TerminalTab) {
        tab.focusedPaneID = pane.id
        tab.content.relayout()
        if workspace.selectedID == tab.id { window?.makeFirstResponder(pane.view) }
    }

    private func updatePlacement(_ tab: TerminalTab) {
        let placement = workspace.grouper.place(tab.pwd)
        if tab.placement != placement { tab.placement = placement }
    }

    // MARK: - Pestañas

    @discardableResult
    func newTab(cwd: String? = nil, command: String? = nil, title: String? = nil, select: Bool = true) -> TerminalTab? {
        let dir = cwd ?? workspace.selected?.pwd ?? workspace.config.root
        guard let pane = makePane(cwd: dir, command: command, context: GHOSTTY_SURFACE_CONTEXT_TAB) else { return nil }
        let tab = TerminalTab(id: UUID(), pane: pane, placement: workspace.grouper.place(dir), customTitle: title)
        tab.content.onRatioChange = { [weak tab] id, ratio in
            guard let tab else { return }
            tab.root = tab.root.settingRatio(id, ratio)
            tab.content.relayout()
        }
        workspace.tabs.append(tab)
        container.add(tab.content)
        if select || workspace.selectedID == nil { self.select(tab.id) }
        return tab
    }

    func select(_ id: UUID?) {
        guard let id, let tab = workspace.tab(for: id) else { return }
        workspace.selectedID = id
        tab.needsAttention = false
        for p in tab.panes where p.claude?.status == .done { p.claude?.status = .idle }
        container.show(tab)
        tab.panes.forEach { notifications.clear(tabID: $0.id) }
    }

    func close(_ id: UUID, confirmIfBusy: Bool = true) {
        guard let tab = workspace.tab(for: id) else { return }
        if confirmIfBusy && tab.panes.contains(where: { $0.view.needsConfirmQuit }) {
            guard confirm("¿Cerrar «\(tab.displayTitle)»?", "Hay un proceso en marcha en esta pestaña y se terminará.") else { return }
        }
        let order = workspace.visualOrder
        let idx = order.firstIndex { $0.id == id } ?? 0
        workspace.tabs.removeAll { $0.id == id }
        container.remove(tab.content)
        for p in tab.panes {
            p.view.freeSurface()
            notifications.clear(tabID: p.id)
        }

        if workspace.selectedID == id {
            let remaining = order.filter { $0.id != id }
            if remaining.isEmpty {
                workspace.selectedID = nil
                newTab()
            } else {
                select(remaining[min(idx, remaining.count - 1)].id)
            }
        }
    }

    private func confirm(_ title: String, _ text: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "Cerrar")
        alert.addButton(withTitle: "Cancelar")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func selectRelative(_ delta: Int) {
        let order = workspace.visualOrder
        guard !order.isEmpty else { return }
        let idx = order.firstIndex { $0.id == workspace.selectedID } ?? 0
        select(order[(idx + delta + order.count) % order.count].id)
    }

    /// Abre todas las pestañas de un proyecto de projects.toml.
    func open(project: ProjectSpec) {
        let specs = project.tabs.isEmpty ? [TabSpec()] : project.tabs
        var first: TerminalTab?
        for spec in specs {
            let t = newTab(cwd: project.resolvedCwd(for: spec), command: spec.command, title: spec.title, select: false)
            if first == nil { first = t }
        }
        if let first { select(first.id) }
    }

    func resume(session: ClaudeSessionInfo) {
        // Si ya está abierta en algún panel, vamos a él.
        if let (tab, pane) = workspace.activeClaudePanes.first(where: { $0.1.claude?.sessionId == session.id }) {
            select(tab.id)
            focus(pane, in: tab)
            return
        }
        newTab(cwd: session.cwd, command: "claude --resume \(session.id)", title: nil)
    }

    // MARK: - Splits

    func split(_ direction: SplitDirection) {
        guard let tab = workspace.selected else { return }
        split(tab: tab, from: tab.focused, direction: direction)
    }

    private func split(tab: TerminalTab, from pane: Pane, direction: SplitDirection) {
        guard let new = makePane(cwd: pane.pwd, command: nil, context: GHOSTTY_SURFACE_CONTEXT_SPLIT) else { return }
        tab.zoomedPaneID = nil
        tab.panes.append(new)
        tab.root = tab.root.inserting(new.id, at: pane.id, direction: direction)
        tab.content.addPane(new.view)
        tab.content.relayout()
        focus(new, in: tab)
    }

    func closePane(_ pane: Pane, in tab: TerminalTab, confirmIfBusy: Bool) {
        guard tab.panes.count > 1 else { return close(tab.id, confirmIfBusy: confirmIfBusy) }
        if confirmIfBusy && pane.view.needsConfirmQuit {
            guard confirm("¿Cerrar este panel?", "Hay un proceso en marcha y se terminará.") else { return }
        }
        let leaves = tab.root.leaves
        let idx = leaves.firstIndex(of: pane.id) ?? 0
        tab.root = tab.root.removing(pane.id) ?? .leaf(tab.panes.first { $0.id != pane.id }!.id)
        tab.panes.removeAll { $0.id == pane.id }
        if tab.zoomedPaneID == pane.id { tab.zoomedPaneID = nil }
        tab.content.removePane(pane.view)
        pane.view.freeSurface()
        notifications.clear(tabID: pane.id)
        if tab.focusedPaneID == pane.id {
            let remaining = tab.root.leaves
            if let next = tab.pane(remaining[min(idx, remaining.count - 1)]) { focus(next, in: tab) }
        }
        updatePlacement(tab)
        tab.content.relayout()
    }

    func closeFocusedPane() {
        guard let tab = workspace.selected else { return }
        closePane(tab.focused, in: tab, confirmIfBusy: true)
    }

    func toggleZoom() {
        guard let tab = workspace.selected, tab.panes.count > 1 else { return }
        tab.zoomedPaneID = tab.zoomedPaneID == nil ? tab.focusedPaneID : nil
        tab.content.relayout()
        window?.makeFirstResponder(tab.focused.view)
    }

    func equalize() {
        guard let tab = workspace.selected else { return }
        tab.root = tab.root.equalized()
        tab.content.relayout()
    }

    /// Mueve el foco al panel vecino en una dirección (o al anterior/siguiente).
    func gotoPane(_ direction: ghostty_action_goto_split_e) {
        guard let tab = workspace.selected, tab.panes.count > 1 else { return }
        let leaves = tab.root.leaves
        let current = tab.focusedPaneID
        var target: UUID?
        switch direction {
        case GHOSTTY_GOTO_SPLIT_PREVIOUS, GHOSTTY_GOTO_SPLIT_NEXT:
            let i = leaves.firstIndex(of: current) ?? 0
            let d = direction == GHOSTTY_GOTO_SPLIT_NEXT ? 1 : -1
            target = leaves[(i + d + leaves.count) % leaves.count]
        default:
            let from = tab.focused.view.frame
            let candidates = tab.panes.filter { $0.id != current }.compactMap { p -> (UUID, CGFloat)? in
                let f = p.view.frame
                let ok: Bool
                switch direction {
                case GHOSTTY_GOTO_SPLIT_LEFT: ok = f.maxX <= from.minX + 2
                case GHOSTTY_GOTO_SPLIT_RIGHT: ok = f.minX >= from.maxX - 2
                case GHOSTTY_GOTO_SPLIT_UP: ok = f.minY >= from.maxY - 2
                default: ok = f.maxY <= from.minY + 2
                }
                guard ok else { return nil }
                let dx = f.midX - from.midX, dy = f.midY - from.midY
                return (p.id, dx * dx + dy * dy)
            }
            target = candidates.min { $0.1 < $1.1 }?.0
        }
        if let target, let pane = tab.pane(target) { focus(pane, in: tab) }
    }

    private func resize(tab: TerminalTab, pane: Pane, amount: UInt16, direction: ghostty_action_resize_split_direction_e) {
        let axis: SplitAxis = (direction == GHOSTTY_RESIZE_SPLIT_LEFT || direction == GHOSTTY_RESIZE_SPLIT_RIGHT) ? .horizontal : .vertical
        guard let near = tab.root.nearestSplit(containing: pane.id, axis: axis) else { return }
        let size = axis == .horizontal ? tab.content.bounds.width : tab.content.bounds.height
        guard size > 0 else { return }
        let delta = Double(amount) / Double(size)
        // RIGHT/DOWN agranda el primer lado (mueve el divisor hacia allí).
        let grow = direction == GHOSTTY_RESIZE_SPLIT_RIGHT || direction == GHOSTTY_RESIZE_SPLIT_DOWN
        tab.root = tab.root.settingRatio(near.id, near.ratio + (grow ? delta : -delta))
        tab.content.relayout()
    }

    // MARK: - Eventos de Claude Code (hooks + HUD)

    private func handle(_ event: ShellbyEvent) {
        guard let id = UUID(uuidString: event.tab), let (tab, pane) = workspace.locate(paneID: id) else { return }
        var state = pane.claude ?? ClaudeState(status: .idle)
        if let s = event.sessionId { state.sessionId = s }
        let isVisible = workspace.selectedID == tab.id && NSApp.isActive && (window?.isKeyWindow ?? false)
            && (tab.zoomedPaneID == nil || tab.zoomedPaneID == pane.id)

        switch event.kind {
        case .sessionStart:
            state = ClaudeState(status: .idle, sessionId: event.sessionId)
        case .prompt:
            state.status = .working
            state.message = nil
            state.since = Date()
        case .tool:
            if state.status == .waiting { state.status = .working; state.message = nil }
        case .permission:
            state.status = .waiting
            state.message = event.message
            state.since = Date()
        case .notification:
            if event.notificationType == "permission_prompt" {
                state.status = .waiting
                state.message = event.message ?? state.message
            } else if event.notificationType == "idle_prompt", state.status == .working {
                state.status = .done
            }
        case .stop:
            state.status = .done
            state.message = nil
            state.since = Date()
        case .sessionEnd:
            pane.claude = nil
            return
        case .hud:
            if let c = event.contextPercent { state.contextPercent = c }
            if let m = event.model { state.model = m.replacingOccurrences(of: "Claude ", with: "") }
            if let c = event.costUSD { state.costUSD = c }
        }

        let previous = pane.claude?.status
        pane.claude = state

        // Avisos solo en transiciones relevantes y si no estás mirando esa pestaña.
        guard previous != state.status, !isVisible else { return }
        let name = tab.placement.project ?? tab.displayTitle
        switch state.status {
        case .waiting:
            tab.needsAttention = true
            notifications.post(tabID: pane.id, title: "\(name) · necesita permiso",
                               body: state.message ?? "Claude está esperando tu respuesta")
        case .done:
            tab.needsAttention = true
            notifications.post(tabID: pane.id, title: "\(name) · terminado", body: pane.displayTitle)
        default:
            break
        }
    }

    // MARK: - GhosttyRuntimeDelegate

    func ghosttyNewTab(from view: TerminalSurfaceView?) {
        newTab(cwd: view.flatMap { workspace.locate(view: $0)?.1.pwd })
    }

    func ghosttyCloseTab(_ view: TerminalSurfaceView) {
        guard let (tab, _) = workspace.locate(view: view) else { return }
        close(tab.id)
    }

    func ghosttyCloseSurface(_ view: TerminalSurfaceView, processAlive: Bool) {
        guard let (tab, pane) = workspace.locate(view: view) else { return }
        closePane(pane, in: tab, confirmIfBusy: processAlive)
    }

    func ghosttyNewSplit(from view: TerminalSurfaceView, direction: ghostty_action_split_direction_e) {
        guard let (tab, pane) = workspace.locate(view: view) else { return }
        let d: SplitDirection
        switch direction {
        case GHOSTTY_SPLIT_DIRECTION_DOWN: d = .down
        case GHOSTTY_SPLIT_DIRECTION_LEFT: d = .left
        case GHOSTTY_SPLIT_DIRECTION_UP: d = .up
        default: d = .right
        }
        split(tab: tab, from: pane, direction: d)
    }

    func ghosttyGotoSplit(from view: TerminalSurfaceView, direction: ghostty_action_goto_split_e) {
        gotoPane(direction)
    }

    func ghosttyResizeSplit(from view: TerminalSurfaceView, amount: UInt16, direction: ghostty_action_resize_split_direction_e) {
        guard let (tab, pane) = workspace.locate(view: view) else { return }
        resize(tab: tab, pane: pane, amount: amount, direction: direction)
    }

    func ghosttyEqualizeSplits(from view: TerminalSurfaceView) { equalize() }
    func ghosttyToggleZoom(from view: TerminalSurfaceView) { toggleZoom() }
    func ghosttyToggleCommandPalette() { onToggleSwitcher?() }

    func ghosttyGotoTab(_ index: Int32) {
        switch index {
        case -1: selectRelative(-1)
        case -2: selectRelative(1)
        case -3: select(workspace.visualOrder.last?.id)
        default:
            let order = workspace.visualOrder
            guard index >= 1, !order.isEmpty else { return }
            select(order[min(Int(index) - 1, order.count - 1)].id)
        }
    }

    func ghosttySetTitle(_ view: TerminalSurfaceView, title: String) {
        guard let (_, pane) = workspace.locate(view: view), pane.title != title else { return }
        pane.title = title
    }

    func ghosttySetPwd(_ view: TerminalSurfaceView, pwd: String) {
        guard let (tab, pane) = workspace.locate(view: view) else { return }
        let path = pwd.hasPrefix("file://") ? (URL(string: pwd)?.path ?? pwd) : pwd
        guard pane.pwd != path else { return }
        pane.pwd = path
        if pane.id == tab.focusedPaneID { updatePlacement(tab) }
    }

    func ghosttyNotification(_ view: TerminalSurfaceView, title: String, body: String) {
        guard let (tab, pane) = workspace.locate(view: view) else { return }
        // Si hay hooks de Claude activos en el panel, ya avisamos por ahí.
        if pane.claude != nil { return }
        if workspace.selectedID == tab.id && NSApp.isActive { return }
        tab.needsAttention = true
        notifications.post(tabID: pane.id, title: title.isEmpty ? tab.displayTitle : title, body: body)
    }

    func ghosttyBell(_ view: TerminalSurfaceView) {
        guard let (tab, _) = workspace.locate(view: view), workspace.selectedID != tab.id else { return }
        tab.needsAttention = true
    }

    func ghosttyToggleFullscreen() { window?.toggleFullScreen(nil) }
    func ghosttyQuit() { NSApp.terminate(nil) }
}

/// Contenedor de las pestañas. Todas viven aquí; solo la seleccionada es visible.
/// SwiftUI nunca toca estas vistas: así el render de Ghostty no compite con la sidebar.
final class TerminalContainerView: NSView {
    private weak var current: TabContentView?

    override init(frame: NSRect) {
        super.init(frame: frame == .zero ? NSRect(x: 0, y: 0, width: 1000, height: 780) : frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Las pestañas no visibles se sacan de la jerarquía (Ghostty no lleva bien isHidden).
    func add(_ content: TabContentView) {
        content.autoresizingMask = [.width, .height]
        content.setVisible(false)
    }

    func remove(_ content: TabContentView) {
        content.removeFromSuperview()
        if current === content { current = nil }
    }

    func show(_ tab: TerminalTab) {
        let content = tab.content
        if current !== content {
            if let old = current {
                old.setVisible(false)
                old.removeFromSuperview()
            }
            content.frame = bounds
            addSubview(content)
            content.relayout()
            content.setVisible(true)
            current = content
        }
        window?.makeFirstResponder(tab.focused.view)
    }
}

/// Vigila un fichero (también si el editor lo reemplaza al guardar).
final class FileWatcher {
    private var source: DispatchSourceFileSystemObject?
    private let path: String
    private let onChange: () -> Void

    init(path: String, onChange: @escaping () -> Void) {
        self.path = path
        self.onChange = onChange
        start()
    }

    private func start() {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.start() }
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename, .extend], queue: .main)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = src.data
            self.onChange()
            if flags.contains(.delete) || flags.contains(.rename) {
                src.cancel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.start() }
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    deinit { source?.cancel() }
}

/// Notificaciones nativas. Al pulsar una, salta a su pestaña.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onActivate: ((UUID) -> Void)?
    private let available = Bundle.main.bundleIdentifier != nil

    override init() {
        super.init()
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func post(tabID: UUID, title: String, body: String) {
        guard available else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["tab": tabID.uuidString]
        content.threadIdentifier = tabID.uuidString
        let req = UNNotificationRequest(identifier: tabID.uuidString + "-" + UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func clear(tabID: UUID) {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { list in
            let ids = list.filter { $0.request.content.threadIdentifier == tabID.uuidString }.map(\.request.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let s = response.notification.request.content.userInfo["tab"] as? String, let id = UUID(uuidString: s) {
            DispatchQueue.main.async { self.onActivate?(id) }
        }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
