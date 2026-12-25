import CoreGraphics
import SauberCore

/// One rectangle of the treemap, ready to draw.
nonisolated struct DiskMapBlock: Sendable, Equatable {
    enum Look: Sendable, Hashable {
        /// The dark ground a top-level folder's blocks sit on. With `header` it has a strip
        /// at the top with the folder's name; `showsSize` adds its size on the right.
        case well(header: Bool, showsSize: Bool)
        /// A block in one state.
        case leaf(SafetyState)
    }

    var rect: CGRect
    var look: Look
    var radius: CGFloat
    /// The ids that lead from the folder on show to the node a click on this block means.
    var path: [String]
    /// The label, if it fits. Empty for none.
    var title: String
    var bytes: Int64
}

/// The outline of a node, for showing that it is selected.
nonisolated struct DiskMapArea: Sendable, Equatable {
    var path: [String]
    var rect: CGRect
    var radius: CGFloat
}

/// A folder laid out as a treemap: what to draw, and what a click at a point means.
nonisolated struct DiskMapDrawing: Sendable, Equatable {
    var blocks: [DiskMapBlock] = []
    var areas: [DiskMapArea] = []

    /// The node under a point: the deepest block there, or nil in the gaps.
    func hit(_ point: CGPoint) -> [String]? {
        blocks.last { $0.rect.contains(point) }?.path
    }

    /// Where to draw the outline of the node at `path`.
    func outline(of path: [String]) -> [DiskMapArea] {
        path.isEmpty ? [] : areas.filter { $0.path == path }
    }
}

/// Turns a folder into the blocks of the Disk Map.
///
/// Three levels show at a time. The folders directly inside are wells with a header strip.
/// What is in them are blocks coloured by state, and a block that holds more than one state
/// is divided once more. A folder that is all in one state is always one block: the map
/// divides a folder only to show where the part that can be cleared is.
nonisolated enum DiskMapLayout {
    /// Sizes from the design, in points.
    static let wellInset: CGFloat = 2
    static let headerHeight: CGFloat = 22
    static let headerMinWidth: CGFloat = 84
    static let headerMinHeight: CGFloat = 58
    static let headerSizeMinWidth: CGFloat = 124
    static let labelMinWidth: CGFloat = 50
    static let labelMinHeight: CGFloat = 21
    static let sizeLabelMinHeight: CGFloat = 38
    /// Anything thinner than this is not drawn.
    static let smallest: CGFloat = 1.5

    static func drawing(of folder: DiskMapNode, in size: CGSize) -> DiskMapDrawing {
        var d = DiskMapDrawing()
        guard size.width > 0, size.height > 0 else { return d }
        var top = folder.sortedChildren.filter { $0.bytes > 0 }
        // A folder whose children are not listed yet still shows what it is made of.
        if top.isEmpty, folder.bytes > 0 { top = folder.parts() }
        let synthetic = folder.sortedChildren.allSatisfy { $0.bytes <= 0 }
        let cells = Treemap.squarify(top.map { Double($0.bytes) }, in: CGRect(origin: .zero, size: size))
        for (node, cell) in zip(top, cells) {
            let ground = cell.insetBy(dx: wellInset, dy: wellInset)
            guard ground.width >= smallest, ground.height >= smallest else { continue }
            let path = synthetic ? [] : [node.id]
            let inside = contents(of: node, namesLargest: false)
            d.areas.append(DiskMapArea(path: path, rect: ground.insetBy(dx: -1, dy: -1), radius: 9))
            if inside.nodes.isEmpty {
                d.blocks.append(DiskMapBlock(
                    rect: ground, look: .leaf(node.uniformState ?? node.dominantState), radius: 7, path: path,
                    title: node.name, bytes: node.bytes))
                continue
            }
            let header = ground.width >= headerMinWidth && ground.height >= headerMinHeight
            d.blocks.append(DiskMapBlock(
                rect: ground, look: .well(header: header, showsSize: ground.width >= headerSizeMinWidth), radius: 8,
                path: path, title: node.title, bytes: node.bytes))
            if header {
                let room = CGRect(
                    x: ground.minX + 2, y: ground.minY + headerHeight, width: ground.width - 4,
                    height: ground.height - headerHeight - 2)
                lay(inside, in: room, level: 2, path: path, fallback: nil, into: &d)
            } else {
                // Too small for a header: the first block carries the folder's name instead.
                lay(inside, in: ground.insetBy(dx: 1, dy: 1), level: 2, path: path, fallback: node.name, into: &d)
            }
        }
        return d
    }

    /// What a node is drawn as when it is divided: its children, or, where those are not
    /// listed, its shares by state. Empty for a node that is drawn as one block.
    private static func contents(of node: DiskMapNode, namesLargest: Bool) -> (nodes: [DiskMapNode], synthetic: Bool) {
        guard node.isMixed else { return ([], false) }
        let listed = node.sortedChildren.filter { $0.bytes > 0 }
        if !listed.isEmpty { return (listed, false) }
        return (node.parts(largestName: namesLargest ? node.name : ""), true)
    }

    private static func lay(
        _ inside: (nodes: [DiskMapNode], synthetic: Bool), in room: CGRect, level: Int, path: [String],
        fallback: String?, into d: inout DiskMapDrawing
    ) {
        guard room.width > 0, room.height > 0 else { return }
        let cells = Treemap.squarify(inside.nodes.map { Double($0.bytes) }, in: room)
        var fallback = fallback
        for (node, cell) in zip(inside.nodes, cells) {
            let inner = cell.insetBy(dx: 1, dy: 1)
            // Shares by state are not nodes of their own: a click on one means the folder.
            let nodePath = inside.synthetic ? path : path + [node.id]
            // Below the third level a folder is no longer divided by its children, only by state.
            let deeper: (nodes: [DiskMapNode], synthetic: Bool) = level < 3
                ? contents(of: node, namesLargest: true)
                : (node.isMixed ? node.parts(largestName: node.name) : [], true)
            if deeper.nodes.isEmpty {
                var name = node.name
                if let first = fallback {
                    name = first
                    fallback = nil
                }
                guard inner.width >= smallest, inner.height >= smallest else { continue }
                d.blocks.append(DiskMapBlock(
                    rect: inner, look: .leaf(node.uniformState ?? node.dominantState), radius: 4, path: nodePath,
                    title: name, bytes: node.bytes))
                if !inside.synthetic {
                    d.areas.append(DiskMapArea(path: nodePath, rect: cell.insetBy(dx: -1, dy: -1), radius: 6))
                }
            } else {
                guard inner.width > 0, inner.height > 0 else { continue }
                if !inside.synthetic {
                    d.areas.append(DiskMapArea(path: nodePath, rect: cell.insetBy(dx: -1, dy: -1), radius: 8))
                }
                lay(deeper, in: inner, level: level + 1, path: nodePath, fallback: nil, into: &d)
            }
        }
    }
}
