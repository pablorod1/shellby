import AppKit
import GhosttyKit
import ShellbyCore

/// Recibe las acciones de libghostty que afectan a pestañas y ventana.
protocol GhosttyRuntimeDelegate: AnyObject {
    func ghosttyNewTab(from view: TerminalSurfaceView?)
    func ghosttyCloseTab(_ view: TerminalSurfaceView)
    func ghosttyCloseSurface(_ view: TerminalSurfaceView, processAlive: Bool)
    func ghosttyNewSplit(from view: TerminalSurfaceView, direction: ghostty_action_split_direction_e)
    func ghosttyGotoSplit(from view: TerminalSurfaceView, direction: ghostty_action_goto_split_e)
    func ghosttyResizeSplit(from view: TerminalSurfaceView, amount: UInt16, direction: ghostty_action_resize_split_direction_e)
    func ghosttyEqualizeSplits(from view: TerminalSurfaceView)
    func ghosttyToggleZoom(from view: TerminalSurfaceView)
    func ghosttyToggleCommandPalette()
    func ghosttyGotoTab(_ index: Int32)
    func ghosttySetTitle(_ view: TerminalSurfaceView, title: String)
    func ghosttySetPwd(_ view: TerminalSurfaceView, pwd: String)
    func ghosttyNotification(_ view: TerminalSurfaceView, title: String, body: String)
    func ghosttyBell(_ view: TerminalSurfaceView)
    func ghosttyToggleFullscreen()
    func ghosttyQuit()
}

/// Envoltorio de `ghostty_app_t`. Un único runtime para toda la app.
final class GhosttyRuntime {
    static let shared = GhosttyRuntime()

    private(set) var app: ghostty_app_t?
    private(set) var config: ghostty_config_t?
    weak var delegate: GhosttyRuntimeDelegate?

    private var tickScheduled = false
    private let tickLock = NSLock()

    private init() {}

    @discardableResult
    func start() -> Bool {
        guard let cfg = makeConfig() else { return false }
        config = cfg

        var runtime = ghostty_runtime_config_s(
            userdata: Unmanaged.passUnretained(self).toOpaque(),
            supports_selection_clipboard: false,
            wakeup_cb: { ud in GhosttyRuntime.wakeup(ud) },
            action_cb: { app, target, action in GhosttyRuntime.action(app, target: target, action: action) },
            read_clipboard_cb: { ud, loc, state, mimes, len, list in
                GhosttyRuntime.readClipboard(ud, location: loc, state: state, mimes: mimes, mimesLen: len, list: list)
            },
            confirm_read_clipboard_cb: { ud, confirm, state, request in
                GhosttyRuntime.confirmReadClipboard(ud, confirm: confirm, state: state, request: request)
            },
            write_clipboard_cb: { ud, loc, content, len, confirm in
                GhosttyRuntime.writeClipboard(ud, location: loc, content: content, len: len, confirm: confirm)
            },
            close_surface_cb: { ud, processAlive in GhosttyRuntime.closeSurface(ud, processAlive: processAlive) }
        )
        guard let app = ghostty_app_new(&runtime, cfg) else { return false }
        self.app = app
        ghostty_app_set_focus(app, NSApp.isActive)

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            if let app = self?.app { ghostty_app_set_focus(app, true) }
        }
        nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            if let app = self?.app { ghostty_app_set_focus(app, false) }
        }
        nc.addObserver(forName: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            if let app = self?.app { ghostty_app_keyboard_changed(app) }
        }
        return true
    }

    /// Config de Ghostty: la del usuario (~/.config/ghostty/config) + ~/.config/shellby/ghostty.conf.
    private func makeConfig() -> ghostty_config_t? {
        guard let cfg = ghostty_config_new() else { return nil }
        ghostty_config_load_default_files(cfg)
        if FileManager.default.fileExists(atPath: Paths.ghosttyConfigFile) {
            ghostty_config_load_file(cfg, Paths.ghosttyConfigFile)
        }
        ghostty_config_load_recursive_files(cfg)
        ghostty_config_finalize(cfg)

        let diags = ghostty_config_diagnostics_count(cfg)
        for i in 0..<diags {
            let d = ghostty_config_get_diagnostic(cfg, i)
            NSLog("[Shellby] ghostty config: %@", String(cString: d.message))
        }
        return cfg
    }

    func reloadConfig() {
        guard let app, let cfg = makeConfig() else { return }
        ghostty_app_update_config(app, cfg)
        if let old = config { ghostty_config_free(old) }
        config = cfg
    }

    func tick() {
        tickLock.lock(); tickScheduled = false; tickLock.unlock()
        if let app { ghostty_app_tick(app) }
    }

    // MARK: - Callbacks C

    private static func runtime(_ ud: UnsafeMutableRawPointer?) -> GhosttyRuntime {
        Unmanaged<GhosttyRuntime>.fromOpaque(ud!).takeUnretainedValue()
    }

    private static func surfaceView(_ ud: UnsafeMutableRawPointer?) -> TerminalSurfaceView? {
        guard let ud else { return nil }
        return Unmanaged<TerminalSurfaceView>.fromOpaque(ud).takeUnretainedValue()
    }

    private static func surfaceView(from surface: ghostty_surface_t?) -> TerminalSurfaceView? {
        guard let surface, let ud = ghostty_surface_userdata(surface) else { return nil }
        return Unmanaged<TerminalSurfaceView>.fromOpaque(ud).takeUnretainedValue()
    }

    /// Puede llegar desde cualquier hilo; agrupamos ticks para no saturar la cola principal.
    static func wakeup(_ ud: UnsafeMutableRawPointer?) {
        let rt = runtime(ud)
        rt.tickLock.lock()
        let already = rt.tickScheduled
        rt.tickScheduled = true
        rt.tickLock.unlock()
        if !already { DispatchQueue.main.async { rt.tick() } }
    }

    static func action(_ app: ghostty_app_t, target: ghostty_target_s, action: ghostty_action_s) -> Bool {
        guard let ud = ghostty_app_userdata(app) else { return false }
        let rt = runtime(ud)
        let view: TerminalSurfaceView? = target.tag == GHOSTTY_TARGET_SURFACE ? surfaceView(from: target.target.surface) : nil
        let delegate = rt.delegate

        switch action.tag {
        case GHOSTTY_ACTION_NEW_TAB, GHOSTTY_ACTION_NEW_WINDOW:
            delegate?.ghosttyNewTab(from: view)
            return true

        case GHOSTTY_ACTION_CLOSE_TAB:
            guard let view else { return false }
            delegate?.ghosttyCloseTab(view)
            return true

        case GHOSTTY_ACTION_NEW_SPLIT:
            guard let view else { return false }
            delegate?.ghosttyNewSplit(from: view, direction: action.action.new_split)
            return true

        case GHOSTTY_ACTION_GOTO_SPLIT:
            guard let view else { return false }
            delegate?.ghosttyGotoSplit(from: view, direction: action.action.goto_split)
            return true

        case GHOSTTY_ACTION_RESIZE_SPLIT:
            guard let view else { return false }
            let r = action.action.resize_split
            delegate?.ghosttyResizeSplit(from: view, amount: r.amount, direction: r.direction)
            return true

        case GHOSTTY_ACTION_EQUALIZE_SPLITS:
            guard let view else { return false }
            delegate?.ghosttyEqualizeSplits(from: view)
            return true

        case GHOSTTY_ACTION_TOGGLE_SPLIT_ZOOM:
            guard let view else { return false }
            delegate?.ghosttyToggleZoom(from: view)
            return true

        case GHOSTTY_ACTION_TOGGLE_COMMAND_PALETTE:
            delegate?.ghosttyToggleCommandPalette()
            return true

        case GHOSTTY_ACTION_GOTO_TAB:
            delegate?.ghosttyGotoTab(action.action.goto_tab.rawValue)
            return true

        case GHOSTTY_ACTION_SET_TITLE:
            guard let view else { return false }
            delegate?.ghosttySetTitle(view, title: String(cString: action.action.set_title.title))
            return true

        case GHOSTTY_ACTION_PWD:
            guard let view else { return false }
            delegate?.ghosttySetPwd(view, pwd: String(cString: action.action.pwd.pwd))
            return true

        case GHOSTTY_ACTION_DESKTOP_NOTIFICATION:
            guard let view else { return false }
            let n = action.action.desktop_notification
            delegate?.ghosttyNotification(view,
                                          title: String(cString: n.title),
                                          body: String(cString: n.body))
            return true

        case GHOSTTY_ACTION_RING_BELL:
            guard let view else { return false }
            delegate?.ghosttyBell(view)
            return true

        case GHOSTTY_ACTION_MOUSE_SHAPE:
            view?.setCursorShape(action.action.mouse_shape)
            return true

        case GHOSTTY_ACTION_MOUSE_VISIBILITY:
            NSCursor.setHiddenUntilMouseMoves(action.action.mouse_visibility == GHOSTTY_MOUSE_HIDDEN)
            return true

        case GHOSTTY_ACTION_CELL_SIZE:
            let s = action.action.cell_size
            view?.cellSize = NSSize(width: Double(s.width), height: Double(s.height))
            return true

        case GHOSTTY_ACTION_OPEN_URL:
            let u = action.action.open_url
            let ptr = u.url
            let data = Data(bytes: ptr, count: Int(u.len))
            if let s = String(data: data, encoding: .utf8) {
                let url = URL(string: s) ?? URL(fileURLWithPath: (s as NSString).expandingTildeInPath)
                NSWorkspace.shared.open(url)
            }
            return true

        case GHOSTTY_ACTION_TOGGLE_FULLSCREEN:
            delegate?.ghosttyToggleFullscreen()
            return true

        case GHOSTTY_ACTION_RELOAD_CONFIG:
            rt.reloadConfig()
            return true

        case GHOSTTY_ACTION_QUIT:
            delegate?.ghosttyQuit()
            return true

        case GHOSTTY_ACTION_CLOSE_WINDOW, GHOSTTY_ACTION_CLOSE_ALL_WINDOWS:
            NSApp.keyWindow?.performClose(nil)
            return true

        case GHOSTTY_ACTION_CONFIG_CHANGE, GHOSTTY_ACTION_COLOR_CHANGE, GHOSTTY_ACTION_RENDERER_HEALTH,
             GHOSTTY_ACTION_MOUSE_OVER_LINK, GHOSTTY_ACTION_SCROLLBAR, GHOSTTY_ACTION_SELECTION_CHANGED,
             GHOSTTY_ACTION_INITIAL_SIZE, GHOSTTY_ACTION_SIZE_LIMIT, GHOSTTY_ACTION_KEY_SEQUENCE,
             GHOSTTY_ACTION_KEY_TABLE, GHOSTTY_ACTION_SECURE_INPUT, GHOSTTY_ACTION_COMMAND_FINISHED,
             GHOSTTY_ACTION_PROGRESS_REPORT, GHOSTTY_ACTION_SHOW_CHILD_EXITED:
            return true

        default:
            // Inspector, ventanas flotantes…: no soportado.
            return false
        }
    }

    // MARK: Portapapeles

    private static func pasteboard(_ loc: ghostty_clipboard_e) -> NSPasteboard? {
        switch loc {
        case GHOSTTY_CLIPBOARD_STANDARD: return .general
        case GHOSTTY_CLIPBOARD_SELECTION: return NSPasteboard(name: .init("com.shellby.selection"))
        default: return nil
        }
    }

    private static func pasteboardData(_ pb: NSPasteboard, mime: String) -> Data? {
        switch mime {
        case "text/plain":
            if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
                return Data(urls.map { $0.path.replacingOccurrences(of: " ", with: "\\ ") }.joined(separator: " ").utf8)
            }
            return pb.string(forType: .string).map { Data($0.utf8) }
        case "text/html": return pb.data(forType: .html)
        case "image/png": return pb.data(forType: .png)
        default: return nil
        }
    }

    static func readClipboard(_ ud: UnsafeMutableRawPointer?, location: ghostty_clipboard_e, state: UnsafeMutableRawPointer,
                              mimes: UnsafePointer<UnsafePointer<CChar>>?, mimesLen: Int, list: Bool) -> ghostty_clipboard_read_result_e {
        guard let view = surfaceView(ud), let surface = view.surface, let pb = pasteboard(location) else {
            return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED
        }
        var contents: [(String, Data)] = []
        if let mimes {
            for i in 0..<mimesLen {
                let mime = String(cString: mimes[i])
                if let data = pasteboardData(pb, mime: mime) { contents.append((mime, data)) }
            }
        }
        let available = list ? ["text/plain"].filter { pasteboardData(pb, mime: $0) != nil } : []
        if contents.isEmpty && !list { return GHOSTTY_CLIPBOARD_READ_UNAVAILABLE }
        complete(surface, contents: contents, available: available, state: state, confirmed: false)
        return GHOSTTY_CLIPBOARD_READ_STARTED
    }

    /// Pegados "peligrosos" (con saltos de línea en modo no bracketed, etc.) piden confirmación.
    static func confirmReadClipboard(_ ud: UnsafeMutableRawPointer?, confirm: UnsafePointer<ghostty_clipboard_confirm_s>,
                                     state: UnsafeMutableRawPointer, request: ghostty_clipboard_request_e) {
        guard let view = surfaceView(ud), let surface = view.surface else { return }
        let c = confirm.pointee
        var reps: [(String, Data)] = []
        if let list = c.contents {
            for i in 0..<c.contents_len {
                let item = list[i]
                reps.append((String(cString: item.mime), Data(bytes: item.data, count: item.len)))
            }
        }
        guard request == GHOSTTY_CLIPBOARD_REQUEST_PASTE,
              let text = reps.first(where: { $0.0 == "text/plain" }).flatMap({ String(data: $0.1, encoding: .utf8) }) else {
            ghostty_surface_deny_clipboard_request(surface, state)
            return
        }
        let alert = NSAlert()
        alert.messageText = "¿Pegar este texto?"
        alert.informativeText = "Contiene saltos de línea o caracteres de control que podrían ejecutarse al pegar.\n\n"
            + String(text.prefix(400)) + (text.count > 400 ? "…" : "")
        alert.addButton(withTitle: "Pegar")
        alert.addButton(withTitle: "Cancelar")
        if alert.runModal() == .alertFirstButtonReturn {
            complete(surface, contents: reps, available: [], state: state, confirmed: true)
        } else {
            ghostty_surface_deny_clipboard_request(surface, state)
        }
    }

    private static func complete(_ surface: ghostty_surface_t, contents: [(String, Data)], available: [String],
                                 state: UnsafeMutableRawPointer, confirmed: Bool) {
        var cStrings: [UnsafeMutablePointer<CChar>] = []
        var buffers: [UnsafeMutableRawPointer] = []
        defer {
            cStrings.forEach { free($0) }
            buffers.forEach { $0.deallocate() }
        }
        var cContents: [ghostty_clipboard_content_s] = []
        for (mime, data) in contents {
            guard let m = strdup(mime) else { continue }
            cStrings.append(m)
            let buf = UnsafeMutableRawPointer.allocate(byteCount: max(data.count, 1), alignment: 1)
            buffers.append(buf)
            data.withUnsafeBytes { if let b = $0.baseAddress { buf.copyMemory(from: b, byteCount: $0.count) } }
            cContents.append(ghostty_clipboard_content_s(mime: m, data: buf.assumingMemoryBound(to: CChar.self), len: data.count))
        }
        var cAvailable: [UnsafePointer<CChar>] = []
        for a in available {
            guard let s = strdup(a) else { continue }
            cStrings.append(s)
            cAvailable.append(UnsafePointer(s))
        }
        cContents.withUnsafeBufferPointer { cb in
            cAvailable.withUnsafeBufferPointer { ab in
                var done = ghostty_clipboard_complete_s(
                    contents: cb.baseAddress, contents_len: cb.count,
                    available: ab.baseAddress, available_len: ab.count,
                    confirmed: confirmed, remember: false)
                ghostty_surface_complete_clipboard_request(surface, &done, state)
            }
        }
    }

    static func writeClipboard(_ ud: UnsafeMutableRawPointer?, location: ghostty_clipboard_e,
                               content: UnsafePointer<ghostty_clipboard_content_s>, len: Int, confirm: Bool) {
        // Escrituras que exigen confirmación (OSC 52 desde programas remotos) se ignoran.
        guard !confirm, len > 0, let pb = pasteboard(location) else { return }
        var items: [(NSPasteboard.PasteboardType, Data)] = []
        for i in 0..<len {
            let c = content[i]
            let mime = c.mime, data = c.data
            let type: NSPasteboard.PasteboardType?
            switch String(cString: mime) {
            case "text/plain": type = .string
            case "text/html": type = .html
            case "image/png": type = .png
            default: type = nil
            }
            if let type { items.append((type, Data(bytes: data, count: c.len))) }
        }
        guard !items.isEmpty else { return }
        pb.declareTypes(items.map(\.0), owner: nil)
        for (type, data) in items { pb.setData(data, forType: type) }
    }

    static func closeSurface(_ ud: UnsafeMutableRawPointer?, processAlive: Bool) {
        guard let view = surfaceView(ud) else { return }
        DispatchQueue.main.async {
            GhosttyRuntime.shared.delegate?.ghosttyCloseSurface(view, processAlive: processAlive)
        }
    }
}
