import AppKit
import GhosttyKit
import ShellbyCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var workspace: Workspace!
    private var controller: WorkspaceController!
    private var windowController: MainWindowController!
    private let usage = UsageModel()
    private let sessions = SessionsModel()
    private var switcher: QuickSwitcher!

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard GhosttyRuntime.shared.start() else {
            let alert = NSAlert()
            alert.messageText = "No se pudo iniciar libghostty"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        workspace = Workspace()
        controller = WorkspaceController(workspace: workspace)
        windowController = MainWindowController(controller: controller, usage: usage, sessions: sessions)
        NSApp.mainMenu = buildMenu()
        switcher = QuickSwitcher(controller: controller, sessions: sessions) { [weak self] in self?.switcherActions() ?? [] }
        controller.onToggleSwitcher = { [weak self] in self?.switcher.toggle() }

        controller.newTab(cwd: workspace.config.root)
        windowController.showWindow(nil)
        windowController.ensureComfortableSize()
        NSApp.activate(ignoringOtherApps: true)

        usage.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [sessions] in sessions.refresh() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let workspace else { return .terminateNow }
        let busy = workspace.tabs.filter { t in t.panes.contains { $0.view.needsConfirmQuit } || t.claude?.status == .working }
        guard !busy.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "¿Salir de Shellby?"
        alert.informativeText = "\(busy.count) pestaña(s) tienen procesos en marcha:\n"
            + busy.prefix(6).map { "• " + $0.displayTitle }.joined(separator: "\n")
        alert.addButton(withTitle: "Salir")
        alert.addButton(withTitle: "Cancelar")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        workspace?.tabs.forEach { $0.panes.forEach { $0.view.freeSurface() } }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windowController?.showWindow(nil)
        return true
    }

    // MARK: - Acciones de menú

    @objc func newTab(_ sender: Any?) { controller.newTab() }
    @objc func closeTab(_ sender: Any?) { if let id = workspace.selectedID { controller.close(id) } }
    @objc func closePane(_ sender: Any?) { controller.closeFocusedPane() }
    @objc func splitRight(_ sender: Any?) { controller.split(.right) }
    @objc func splitDown(_ sender: Any?) { controller.split(.down) }
    @objc func nextPane(_ sender: Any?) { controller.gotoPane(GHOSTTY_GOTO_SPLIT_NEXT) }
    @objc func previousPane(_ sender: Any?) { controller.gotoPane(GHOSTTY_GOTO_SPLIT_PREVIOUS) }
    @objc func toggleZoom(_ sender: Any?) { controller.toggleZoom() }
    @objc func equalizePanes(_ sender: Any?) { controller.equalize() }
    @objc func showSwitcher(_ sender: Any?) { switcher.toggle() }

    private func switcherActions() -> [SwitcherItem] {
        let c = controller!
        func a(_ id: String, _ icon: String, _ title: String, _ detail: String, _ run: @escaping () -> Void) -> SwitcherItem {
            SwitcherItem(id: "act-" + id, kind: .action, icon: icon, title: title, detail: detail, run: run)
        }
        return [
            a("newtab", "plus", "Nueva pestaña", "⌘T", { c.newTab() }),
            a("splitr", "rectangle.split.2x1", "Dividir a la derecha", "⌘D", { c.split(.right) }),
            a("splitd", "rectangle.split.1x2", "Dividir hacia abajo", "⌘⇧D", { c.split(.down) }),
            a("zoom", "arrow.up.left.and.arrow.down.right", "Ampliar/restaurar panel", "⌘⇧↩", { c.toggleZoom() }),
            a("equal", "equal.square", "Igualar paneles", "⌃⌘=", { c.equalize() }),
            a("sidebar", "sidebar.left", "Mostrar/ocultar barra lateral", "⌘B", { [weak self] in self?.windowController.toggleSidebar() }),
            a("projects", "square.and.pencil", "Editar projects.toml", "⌘,", { [weak self] in self?.editProjects(nil) }),
            a("ghostty", "slider.horizontal.3", "Config de Ghostty", "⌥⌘,", { [weak self] in self?.editGhosttyConfig(nil) }),
            a("reload", "arrow.clockwise", "Recargar configuración", "⇧⌘,", { [weak self] in self?.reloadConfig(nil) }),
        ]
    }
    @objc func nextTab(_ sender: Any?) { controller.selectRelative(1) }
    @objc func previousTab(_ sender: Any?) { controller.selectRelative(-1) }
    @objc func toggleSidebar(_ sender: Any?) { windowController.toggleSidebar() }
    @objc func editProjects(_ sender: Any?) { NSWorkspace.shared.open(URL(fileURLWithPath: Paths.projectsFile)) }
    @objc func editGhosttyConfig(_ sender: Any?) {
        let path = Paths.ghosttyConfigFile
        if !FileManager.default.fileExists(atPath: path) {
            Paths.ensureDir(Paths.configDir)
            try? """
            # Config de Ghostty solo para Shellby (se carga después de ~/.config/ghostty/config).
            # Referencia: https://ghostty.org/docs/config/reference
            # font-family = "JetBrains Mono"
            # font-size = 13
            # theme = "Catppuccin Mocha"
            # window-padding-x = 10

            """.write(toFile: path, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }
    @objc func reloadConfig(_ sender: Any?) {
        GhosttyRuntime.shared.reloadConfig()
        workspace.reloadConfig()
    }
    @objc func refreshUsage(_ sender: Any?) {
        usage.refresh()
        sessions.refresh(force: true)
    }

    private func buildMenu() -> NSMenu {
        let main = NSMenu()

        func item(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            if let target { i.target = target } else if action != nil && action != #selector(NSText.copy(_:)) {
                i.target = nil
            }
            return i
        }

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Acerca de Shellby", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(item("Editar proyectos…", #selector(editProjects(_:)), ",", target: self))
        appMenu.addItem(item("Config de Ghostty…", #selector(editGhosttyConfig(_:)), ",", [.command, .option], target: self))
        appMenu.addItem(item("Recargar configuración", #selector(reloadConfig(_:)), ",", [.command, .shift], target: self))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Ocultar Shellby", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Salir de Shellby", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(submenu("Shellby", appMenu))

        let file = NSMenu(title: "Archivo")
        file.addItem(item("Nueva pestaña", #selector(newTab(_:)), "t", target: self))
        file.addItem(item("Cerrar panel", #selector(closePane(_:)), "w", target: self))
        file.addItem(item("Cerrar pestaña", #selector(closeTab(_:)), "w", [.command, .option], target: self))
        file.addItem(.separator())
        file.addItem(item("Dividir a la derecha", #selector(splitRight(_:)), "d", target: self))
        file.addItem(item("Dividir hacia abajo", #selector(splitDown(_:)), "d", [.command, .shift], target: self))
        file.addItem(.separator())
        file.addItem(item("Ir a…", #selector(showSwitcher(_:)), "p", target: self))
        main.addItem(submenu("Archivo", file))

        let edit = NSMenu(title: "Edición")
        edit.addItem(item("Copiar", #selector(TerminalSurfaceView.copy(_:)), "c"))
        edit.addItem(item("Pegar", #selector(TerminalSurfaceView.paste(_:)), "v"))
        edit.addItem(item("Seleccionar todo", #selector(NSResponder.selectAll(_:)), "a"))
        edit.addItem(.separator())
        edit.addItem(item("Limpiar pantalla", #selector(TerminalSurfaceView.clearScreen(_:)), "k"))
        main.addItem(submenu("Edición", edit))

        let view = NSMenu(title: "Visualización")
        view.addItem(item("Mostrar/ocultar barra lateral", #selector(toggleSidebar(_:)), "b", target: self))
        view.addItem(.separator())
        view.addItem(item("Aumentar texto", #selector(TerminalSurfaceView.increaseFontSize(_:)), "+"))
        view.addItem(item("Reducir texto", #selector(TerminalSurfaceView.decreaseFontSize(_:)), "-"))
        view.addItem(item("Tamaño original", #selector(TerminalSurfaceView.resetFontSize(_:)), "0"))
        view.addItem(.separator())
        view.addItem(item("Actualizar consumo y sesiones", #selector(refreshUsage(_:)), "r", [.command, .shift], target: self))
        view.addItem(withTitle: "Pantalla completa", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
            .keyEquivalentModifierMask = [.command, .control]
        main.addItem(submenu("Visualización", view))

        let window = NSMenu(title: "Ventana")
        window.addItem(item("Pestaña siguiente", #selector(nextTab(_:)), "]", [.command, .shift], target: self))
        window.addItem(item("Pestaña anterior", #selector(previousTab(_:)), "[", [.command, .shift], target: self))
        window.addItem(.separator())
        window.addItem(item("Panel siguiente", #selector(nextPane(_:)), "]", target: self))
        window.addItem(item("Panel anterior", #selector(previousPane(_:)), "[", target: self))
        window.addItem(item("Ampliar/restaurar panel", #selector(toggleZoom(_:)), "\r", [.command, .shift], target: self))
        window.addItem(item("Igualar paneles", #selector(equalizePanes(_:)), "=", [.command, .control], target: self))
        window.addItem(.separator())
        window.addItem(withTitle: "Minimizar", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        main.addItem(submenu("Ventana", window))
        NSApp.windowsMenu = window

        return main
    }

    private func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        menu.title = title
        item.submenu = menu
        return item
    }
}
