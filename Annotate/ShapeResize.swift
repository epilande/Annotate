import Foundation

/// One end of a box side: the lower or the higher coordinate.
enum BoxSide: Hashable {
    case min, max
}

/// A handle on the dashed box around a single selected annotation.
enum ResizeHandle: Hashable {
    /// A label's side handles. They only change its width: the text rewraps, the height follows
    /// the content, and the font size stays where it is.
    case left, right
    /// A corner of a rectangle, oval or redaction.
    case corner(x: BoxSide, y: BoxSide)

    static let labelSides: [ResizeHandle] = [.left, .right]
    static let corners: [ResizeHandle] = [
        .corner(x: .min, y: .min), .corner(x: .max, y: .min),
        .corner(x: .min, y: .max), .corner(x: .max, y: .max),
    ]

    var isCorner: Bool {
        if case .corner = self { return true }
        return false
    }

    /// Visible size of a handle square. Small on purpose: they must not bury the annotation.
    static let size: CGFloat = 7
    /// Grabbing a few pixels outside a square still starts the drag.
    static let hitSlop: CGFloat = 5

    /// The square drawn for this handle on the selection box `box`.
    func rect(in box: NSRect) -> NSRect {
        let center = center(in: box)
        return NSRect(
            x: center.x - Self.size / 2,
            y: center.y - Self.size / 2,
            width: Self.size,
            height: Self.size)
    }

    /// Where a press grabs this handle. A corner reaches at most a third of the way into each
    /// side, so the middle of a small shape still moves it and its corners never overlap.
    func hitRect(in box: NSRect) -> NSRect {
        let full = rect(in: box).insetBy(dx: -Self.hitSlop, dy: -Self.hitSlop)
        guard isCorner else { return full }
        let inner = box.insetBy(dx: box.width / 3, dy: box.height / 3)
        let center = center(in: box)
        let minX = center.x < box.midX ? full.minX : max(full.minX, inner.maxX)
        let maxX = center.x < box.midX ? min(full.maxX, inner.minX) : full.maxX
        let minY = center.y < box.midY ? full.minY : max(full.minY, inner.maxY)
        let maxY = center.y < box.midY ? min(full.maxY, inner.minY) : full.maxY
        return NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func center(in box: NSRect) -> NSPoint {
        switch self {
        case .left: NSPoint(x: box.minX, y: box.midY)
        case .right: NSPoint(x: box.maxX, y: box.midY)
        case let .corner(x, y):
            NSPoint(x: x == .min ? box.minX : box.maxX, y: y == .min ? box.minY : box.maxY)
        }
    }
}

/// Resizes a shape stored as two opposite points, from one of its corners. Every result comes from
/// the shape as it was at mouse down plus the pointer's whole travel, so nothing builds up between
/// drag events and a modifier can change mid-drag.
struct BoxResize {
    /// The two points as stored at mouse down, in either order on each axis.
    let start: NSPoint
    let end: NSPoint
    /// The corner grabbed at mouse down.
    let x: BoxSide
    let y: BoxSide

    /// No side gets shorter than this.
    static let minimumSide: CGFloat = 4

    struct Result: Equatable {
        var start: NSPoint
        var end: NSPoint
        /// The corner the pointer holds now, which differs from the grabbed one after a flip.
        var handle: ResizeHandle
    }

    /// Moves the grabbed corner by `travel`. The opposite corner stays put, or the center does with
    /// `fromCenter`. `keepsAspect` keeps the ratio the shape had at mouse down.
    func applying(travel: NSPoint, keepsAspect: Bool, fromCenter: Bool) -> Result {
        // A press that hasn't moved changes nothing, even on a shape below the minimum size.
        guard travel != .zero else {
            return Result(start: start, end: end, handle: .corner(x: x, y: y))
        }
        var horizontal = Axis(start: start.x, end: end.x, side: x, travel: travel.x, fromCenter: fromCenter)
        var vertical = Axis(start: start.y, end: end.y, side: y, travel: travel.y, fromCenter: fromCenter)
        if keepsAspect {
            // A side below the minimum counts as the minimum, so a flat shape keeps a usable ratio
            // and one with no size at all resizes as a square.
            let width = max(horizontal.originalLength, Self.minimumSide)
            let height = max(vertical.originalLength, Self.minimumSide)
            let scale = max(
                horizontal.length / width,
                vertical.length / height,
                Self.minimumSide / min(width, height))
            horizontal.length = width * scale
            vertical.length = height * scale
        }
        let (startX, endX) = horizontal.points
        let (startY, endY) = vertical.points
        return Result(
            start: NSPoint(x: startX, y: startY),
            end: NSPoint(x: endX, y: endY),
            handle: .corner(x: horizontal.heldSide, y: vertical.heldSide))
    }

    /// The resize along one axis.
    private struct Axis {
        let originalLength: CGFloat
        /// The new length, always positive. `heldSide` says which way it runs.
        var length: CGFloat
        /// The side the pointer is on now.
        let heldSide: BoxSide
        /// The coordinate that stays put: the opposite side, or the center.
        private let anchor: CGFloat
        private let fromCenter: Bool
        private let startIsGrabbed: Bool

        init(start: CGFloat, end: CGFloat, side: BoxSide, travel: CGFloat, fromCenter: Bool) {
            startIsGrabbed = side == .max ? start > end : start <= end
            let grabbed = startIsGrabbed ? start : end
            let opposite = startIsGrabbed ? end : start
            self.fromCenter = fromCenter
            anchor = fromCenter ? (start + end) / 2 : opposite
            originalLength = abs(end - start)

            let reach = grabbed + travel - anchor
            heldSide = reach == 0 ? side : (reach > 0 ? .max : .min)
            length = max(abs(reach) * (fromCenter ? 2 : 1), BoxResize.minimumSide)
        }

        /// The new start and end. Whichever of them was grabbed is the one that moves.
        var points: (start: CGFloat, end: CGFloat) {
            let reach = (heldSide == .max ? 1 : -1) * (fromCenter ? length / 2 : length)
            let held = anchor + reach
            let other = fromCenter ? anchor - reach : anchor
            return startIsGrabbed ? (held, other) : (other, held)
        }
    }
}
