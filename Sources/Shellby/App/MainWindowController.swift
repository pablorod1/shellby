import AppKit
import SwiftUI

final class MainWindowController: NSWindowController, NSWindowDelegate {
    let controller: WorkspaceController
    private let splitVC = NSSplitViewController()

    init(controller: WorkspaceController, usage: UsageModel, sessions: SessionsModel) {
        self.controller = controller

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.setFrameAutosaveName("ShellbyMain")
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 600, height: 360)
        window.title = "Shellby"

        let sidebar = NSHostingController(rootView: SidebarView(
            controller: controller, workspace: controller.workspace, usage: usage, sessions: sessions))
        sidebar.sizingOptions = []
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 210
        sidebarItem.maximumThickness = 420
        sidebarItem.canCollapse = true
        sidebarItem.allowsFullHeightLayout = true
        sidebarItem.titlebarSeparatorStyle = .none

        let termVC = NSViewController()
        termVC.view = controller.container
        let contentItem = NSSplitViewItem(viewController: termVC)
        contentItem.titlebarSeparatorStyle = .none

        splitVC.addSplitViewItem(sidebarItem)
        splitVC.addSplitViewItem(contentItem)
        splitVC.splitView.autosaveName = "ShellbySplit"
        splitVC.splitView.dividerStyle = .thin

        super.init(window: window)
        window.contentViewController = splitVC
        window.delegate = self
        controller.window = window
        // contentViewController encoge la ventana a su tamaño mínimo: restauramos el guardado o uno cómodo.
        if !window.setFrameUsingName("ShellbyMain") {
            let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let size = NSSize(width: min(1280, screen.width * 0.85), height: min(820, screen.height * 0.85))
            window.setFrame(NSRect(origin: .zero, size: size), display: false)
            window.center()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Llamar tras showWindow: si la ventana quedó al mínimo (primer arranque), la agrandamos.
    func ensureComfortableSize() {
        guard let window, window.frame.width < 760 || window.frame.height < 480 else { return }
        let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: min(1280, screen.width * 0.85), height: min(820, screen.height * 0.85))
        window.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                               width: size.width, height: size.height), display: true)
    }

    func toggleSidebar() {
        splitVC.toggleSidebar(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if let tab = controller.workspace.selected {
            tab.needsAttention = false
            window?.makeFirstResponder(tab.focused.view)
        }
    }
}
