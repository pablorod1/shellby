import AppKit
import ShellbyCore

/// Contenido de una pestaña: los paneles de su árbol de splits, divisores y atenuado de los no enfocados.
final class TabContentView: NSView {
    weak var tab: TerminalTab?
    /// Se llama al arrastrar un divisor.
    var onRatioChange: ((UUID, Double) -> Void)?

    static let dividerThickness: CGFloat = 1
    private var dividers: [DividerView] = []
    private var dims: [ObjectIdentifier: NSView] = [:]

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.separatorColor.cgColor
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }

    func addPane(_ view: TerminalSurfaceView) {
        view.autoresizingMask = []
        addSubview(view)
        let dim = PassthroughView()
        dim.wantsLayer = true
        dim.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.28).cgColor
        dim.isHidden = true
        addSubview(dim, positioned: .above, relativeTo: view)
        dims[ObjectIdentifier(view)] = dim
        needsLayout = true
    }

    func removePane(_ view: TerminalSurfaceView) {
        view.removeFromSuperview()
        dims.removeValue(forKey: ObjectIdentifier(view))?.removeFromSuperview()
        needsLayout = true
    }

    /// Visibilidad de toda la pestaña (oclusión para que Ghostty no pinte lo que no se ve).
    func setVisible(_ visible: Bool) {
        guard let tab else { return }
        for p in tab.panes {
            p.view.setVisible(visible && (tab.zoomedPaneID == nil || tab.zoomedPaneID == p.id))
        }
    }

    override func layout() {
        super.layout()
        relayout()
    }

    func relayout() {
        guard let tab else { return }
        var frames: [UUID: CGRect] = [:]
        var divs: [SplitNode.Divider] = []

        if let zoomed = tab.zoomedPaneID {
            frames[zoomed] = bounds
        } else {
            tab.root.layout(in: bounds, divider: Self.dividerThickness, frames: &frames, dividers: &divs)
        }

        let multi = tab.panes.count > 1 && tab.zoomedPaneID == nil
        for p in tab.panes {
            let dim = dims[ObjectIdentifier(p.view)]
            if let f = frames[p.id] {
                if p.view.superview !== self {
                    // Vuelve del zoom: se reinserta (nunca usamos isHidden con Ghostty).
                    addSubview(p.view, positioned: .below, relativeTo: dim)
                    p.view.setVisible(superview != nil)
                }
                if p.view.frame != f { p.view.frame = f }
                dim?.frame = f
                dim?.isHidden = !(multi && p.id != tab.focusedPaneID)
            } else {
                if p.view.superview === self {
                    p.view.removeFromSuperview()
                    p.view.setVisible(false)
                }
                dim?.isHidden = true
            }
        }

        // Reutilizamos las vistas de divisor.
        while dividers.count > divs.count { dividers.removeLast().removeFromSuperview() }
        while dividers.count < divs.count {
            let d = DividerView()
            d.onDrag = { [weak self] id, ratio in self?.onRatioChange?(id, ratio) }
            addSubview(d)
            dividers.append(d)
        }
        for (view, info) in zip(dividers, divs) {
            view.info = info
            // Zona de agarre más ancha que la línea visible.
            let grab: CGFloat = 6
            view.frame = info.axis == .horizontal
                ? info.frame.insetBy(dx: -grab / 2, dy: 0)
                : info.frame.insetBy(dx: 0, dy: -grab / 2)
            addSubview(view, positioned: .above, relativeTo: nil)
        }
    }
}

/// Vista que no intercepta clics (para el atenuado).
final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class DividerView: NSView {
    var info: SplitNode.Divider?
    var onDrag: ((UUID, Double) -> Void)?

    override func resetCursorRects() {
        guard let info else { return }
        addCursorRect(bounds, cursor: info.axis == .horizontal ? .resizeLeftRight : .resizeUpDown)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard let info, let sv = superview else { return }
        let p = sv.convert(event.locationInWindow, from: nil)
        let c = info.container
        let ratio: Double
        switch info.axis {
        case .horizontal: ratio = Double((p.x - c.minX) / c.width)
        case .vertical: ratio = Double((c.maxY - p.y) / c.height)
        }
        onDrag?(info.splitID, ratio)
    }
}
