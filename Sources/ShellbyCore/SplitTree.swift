import Foundation
import CoreGraphics

public enum SplitAxis: Equatable {
    /// Paneles uno al lado del otro (divisor vertical).
    case horizontal
    /// Paneles uno encima del otro (divisor horizontal).
    case vertical
}

public enum SplitDirection {
    case right, down, left, up

    public var axis: SplitAxis { self == .right || self == .left ? .horizontal : .vertical }
    /// El panel nuevo va después (derecha/abajo) o antes (izquierda/arriba).
    public var newGoesSecond: Bool { self == .right || self == .down }
}

/// Árbol binario de paneles. Las hojas son ids de `Pane`.
public indirect enum SplitNode: Equatable {
    case leaf(UUID)
    case split(id: UUID, axis: SplitAxis, ratio: Double, first: SplitNode, second: SplitNode)

    public var leaves: [UUID] {
        switch self {
        case .leaf(let id): return [id]
        case .split(_, _, _, let a, let b): return a.leaves + b.leaves
        }
    }

    public func contains(_ pane: UUID) -> Bool { leaves.contains(pane) }

    /// Divide la hoja `target` y coloca `new` según la dirección.
    public func inserting(_ new: UUID, at target: UUID, direction: SplitDirection) -> SplitNode {
        switch self {
        case .leaf(let id) where id == target:
            let newLeaf = SplitNode.leaf(new)
            return .split(id: UUID(), axis: direction.axis, ratio: 0.5,
                          first: direction.newGoesSecond ? self : newLeaf,
                          second: direction.newGoesSecond ? newLeaf : self)
        case .leaf:
            return self
        case .split(let id, let axis, let ratio, let a, let b):
            return .split(id: id, axis: axis, ratio: ratio,
                          first: a.inserting(new, at: target, direction: direction),
                          second: b.inserting(new, at: target, direction: direction))
        }
    }

    /// Quita una hoja; su hermano ocupa el sitio del padre. nil si era la última.
    public func removing(_ pane: UUID) -> SplitNode? {
        switch self {
        case .leaf(let id): return id == pane ? nil : self
        case .split(let id, let axis, let ratio, let a, let b):
            let na = a.removing(pane), nb = b.removing(pane)
            switch (na, nb) {
            case (nil, nil): return nil
            case (let x?, nil): return x
            case (nil, let y?): return y
            case (let x?, let y?): return .split(id: id, axis: axis, ratio: ratio, first: x, second: y)
            }
        }
    }

    public func settingRatio(_ splitID: UUID, _ value: Double) -> SplitNode {
        switch self {
        case .leaf: return self
        case .split(let id, let axis, let ratio, let a, let b):
            let r = id == splitID ? min(max(value, 0.08), 0.92) : ratio
            return .split(id: id, axis: axis, ratio: r, first: a.settingRatio(splitID, value), second: b.settingRatio(splitID, value))
        }
    }

    /// Reparte el espacio en proporción al número de paneles de cada lado.
    public func equalized() -> SplitNode {
        switch self {
        case .leaf: return self
        case .split(let id, let axis, _, let a, let b):
            let ea = a.equalized(), eb = b.equalized()
            let na = Double(a.count(along: axis)), nb = Double(b.count(along: axis))
            return .split(id: id, axis: axis, ratio: na / (na + nb), first: ea, second: eb)
        }
    }

    private func count(along axis: SplitAxis) -> Int {
        switch self {
        case .leaf: return 1
        case .split(_, let ax, _, let a, let b):
            return ax == axis ? a.count(along: axis) + b.count(along: axis) : max(a.count(along: axis), b.count(along: axis))
        }
    }

    /// El split más cercano a `pane` que divide en `axis`, y si el panel está en su primer lado.
    public func nearestSplit(containing pane: UUID, axis: SplitAxis) -> (id: UUID, ratio: Double, paneIsFirst: Bool)? {
        guard case .split(let id, let ax, let ratio, let a, let b) = self else { return nil }
        if a.contains(pane) {
            if let deeper = a.nearestSplit(containing: pane, axis: axis) { return deeper }
            return ax == axis ? (id, ratio, true) : nil
        }
        if b.contains(pane) {
            if let deeper = b.nearestSplit(containing: pane, axis: axis) { return deeper }
            return ax == axis ? (id, ratio, false) : nil
        }
        return nil
    }

    // MARK: Layout

    public struct Divider {
        public let splitID: UUID
        public let axis: SplitAxis
        public let frame: CGRect
        /// Rectángulo total del split (para convertir arrastre en ratio).
        public let container: CGRect
    }

    /// Calcula los rectángulos de cada panel y de cada divisor.
    public func layout(in rect: CGRect, divider: CGFloat, frames: inout [UUID: CGRect], dividers: inout [Divider]) {
        switch self {
        case .leaf(let id):
            frames[id] = rect.integral
        case .split(let id, let axis, let ratio, let a, let b):
            switch axis {
            case .horizontal:
                let w = (rect.width - divider) * ratio
                let left = CGRect(x: rect.minX, y: rect.minY, width: w, height: rect.height)
                let div = CGRect(x: left.maxX, y: rect.minY, width: divider, height: rect.height)
                let right = CGRect(x: div.maxX, y: rect.minY, width: rect.maxX - div.maxX, height: rect.height)
                dividers.append(Divider(splitID: id, axis: axis, frame: div, container: rect))
                a.layout(in: left, divider: divider, frames: &frames, dividers: &dividers)
                b.layout(in: right, divider: divider, frames: &frames, dividers: &dividers)
            case .vertical:
                // AppKit: y crece hacia arriba; el "primero" va arriba.
                let h = (rect.height - divider) * ratio
                let top = CGRect(x: rect.minX, y: rect.maxY - h, width: rect.width, height: h)
                let div = CGRect(x: rect.minX, y: top.minY - divider, width: rect.width, height: divider)
                let bottom = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: div.minY - rect.minY)
                dividers.append(Divider(splitID: id, axis: axis, frame: div, container: rect))
                a.layout(in: top, divider: divider, frames: &frames, dividers: &dividers)
                b.layout(in: bottom, divider: divider, frames: &frames, dividers: &dividers)
            }
        }
    }
}
