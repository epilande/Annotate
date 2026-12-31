import Foundation

/// One end of a box side: the lower or the higher coordinate.
enum BoxSide: Hashable {
    case min, max

    var opposite: BoxSide { self == .min ? .max : .min }
}

/// A handle on a single selected annotation.
enum ResizeHandle: Hashable {
    /// A label's side handles. They only change its width: the text rewraps, the height follows
    /// the content, and the font size stays where it is.
    case left, right
    /// A corner or an edge of a rectangle, oval or redaction. An edge leaves out the axis it
    /// doesn't change, so its right edge is `x: .max, y: nil`.
    case box(x: BoxSide?, y: BoxSide?)
    /// The ends of a line or arrow, named for the stored point each one moves.
    case start, end

    static func corner(x: BoxSide, y: BoxSide) -> Self { .box(x: x, y: y) }

    var isLabelSide: Bool { self == .left || self == .right }
}

/// Where a handle is drawn and where a press grabs it.
struct HandleSpot: Equatable {
    let handle: ResizeHandle
    let center: NSPoint
    let hitRect: NSRect

    /// Visible size of a handle square. Small on purpose: they must not bury the annotation.
    static let size: CGFloat = 7
    /// Grabbing a few pixels outside a square still starts the drag.
    static let hitSlop: CGFloat = 5

    /// The square drawn for this handle.
    var rect: NSRect { Self.square(at: center, reach: Self.size / 2) }

    private static let hitReach = size / 2 + hitSlop

    private static func square(at center: NSPoint, reach: CGFloat) -> NSRect {
        NSRect(x: center.x - reach, y: center.y - reach, width: reach * 2, height: reach * 2)
    }

    /// Both sides of a label's selection box.
    static func onLabel(_ box: NSRect) -> [Self] {
        [(ResizeHandle.left, box.minX), (.right, box.maxX)].map { handle, x in
            let center = NSPoint(x: x, y: box.midY)
            return Self(handle: handle, center: center, hitRect: square(at: center, reach: hitReach))
        }
    }

    /// The corners and edge midpoints of a shape's selection box. The hit areas share each side in
    /// thirds, so they never overlap and the middle of a small shape still moves it. An edge too
    /// short to fit its square between the corners has no handle.
    static func onShape(_ box: NSRect) -> [Self] {
        var sides: [(x: BoxSide?, y: BoxSide?)] = [(.min, .min), (.max, .min), (.min, .max), (.max, .max)]
        if box.width / 3 >= size { sides += [(nil, .min), (nil, .max)] }
        if box.height / 3 >= size { sides += [(.min, nil), (.max, nil)] }
        return sides.map { side in
            let x = span(side.x, from: box.minX, to: box.maxX)
            let y = span(side.y, from: box.minY, to: box.maxY)
            return Self(
                handle: .box(x: side.x, y: side.y),
                center: NSPoint(x: x.center, y: y.center),
                hitRect: NSRect(x: x.low, y: y.low, width: x.high - x.low, height: y.high - y.low))
        }
    }

    /// Both ends of a line or arrow. Along its longer axis they share its selection box in thirds,
    /// so the middle of a short line still moves it.
    static func onLine(from start: NSPoint, to end: NSPoint, padding: CGFloat) -> [Self] {
        let isHorizontal = abs(end.x - start.x) >= abs(end.y - start.y)
        func along(_ point: NSPoint) -> CGFloat { isHorizontal ? point.x : point.y }
        let low = min(along(start), along(end)) - padding
        let high = max(along(start), along(end)) + padding
        let startSide: BoxSide = along(start) <= along(end) ? .min : .max

        return [(ResizeHandle.start, start, startSide), (.end, end, startSide.opposite)].map { handle, center, side in
            var hitRect = square(at: center, reach: hitReach)
            let third = (high - low) / 3
            // How far the square reaches past its third, toward the other end.
            let excess = side == .min
                ? max(along(center) + hitReach - (low + third), 0)
                : max(high - third - (along(center) - hitReach), 0)
            if isHorizontal {
                hitRect.size.width -= excess
                if side == .max { hitRect.origin.x += excess }
            } else {
                hitRect.size.height -= excess
                if side == .max { hitRect.origin.y += excess }
            }
            return Self(handle: handle, center: center, hitRect: hitRect)
        }
    }

    /// Where a handle sits along one axis of its box, and how far a press can be from it. It stays
    /// in its own third of the side: `nil` is the middle one.
    private static func span(
        _ side: BoxSide?, from low: CGFloat, to high: CGFloat
    ) -> (center: CGFloat, low: CGFloat, high: CGFloat) {
        let third = (high - low) / 3
        let center = side.map { $0 == .min ? low : high } ?? (low + high) / 2
        return (
            center,
            side == .min ? center - hitReach : max(center - hitReach, side == .max ? high - third : low + third),
            side == .max ? center + hitReach : min(center + hitReach, side == .min ? low + third : high - third)
        )
    }
}

extension NSPoint {
    /// This point turned around `anchor` to the nearest 45 degree angle, at the same distance.
    func snappedToStraightLine(from anchor: NSPoint) -> NSPoint {
        let dx = x - anchor.x
        let dy = y - anchor.y
        let distance = hypot(dx, dy)
        guard distance > 0 else { return anchor }
        let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        return NSPoint(x: anchor.x + distance * cos(angle), y: anchor.y + distance * sin(angle))
    }
}

/// Moves one end of a line or arrow. Like `BoxResize`, every result comes from mouse down.
struct EndpointMove {
    let start: NSPoint
    let end: NSPoint
    /// Which of the two was grabbed.
    let movesStart: Bool

    /// Moves the grabbed end by `travel`. `snaps` turns the line to the nearest 45 degree angle
    /// around the other end, as Shift does when drawing one.
    func applying(travel: NSPoint, snaps: Bool) -> (start: NSPoint, end: NSPoint) {
        // A press that hasn't moved changes nothing, even with Shift down.
        guard travel != .zero else { return (start, end) }
        let grabbed = movesStart ? start : end
        let fixed = movesStart ? end : start
        var moved = NSPoint(x: grabbed.x + travel.x, y: grabbed.y + travel.y)
        if snaps { moved = moved.snappedToStraightLine(from: fixed) }
        return movesStart ? (moved, fixed) : (fixed, moved)
    }
}

/// Resizes a shape stored as two opposite points, from a corner or an edge. Every result
/// comes from the shape as it was at mouse down plus the pointer's whole travel, so nothing builds up
/// between drag events and a modifier can change mid-drag.
struct BoxResize {
    /// The two points as stored at mouse down, in either order on each axis.
    let start: NSPoint
    let end: NSPoint
    /// The sides grabbed at mouse down: both for a corner, one for an edge.
    let x: BoxSide?
    let y: BoxSide?

    /// No side gets shorter than this.
    static let minimumSide: CGFloat = 4

    struct Result: Equatable {
        var start: NSPoint
        var end: NSPoint
        /// The handle the pointer holds now, which differs from the grabbed one after a flip.
        var handle: ResizeHandle
    }

    /// Moves the grabbed sides by `travel`. The opposite ones stay put, or the center does with
    /// `fromCenter`. `keepsAspect` keeps the ratio the shape had at mouse down. An edge changes one
    /// axis only, so it ignores that.
    func applying(travel: NSPoint, keepsAspect: Bool, fromCenter: Bool) -> Result {
        // A press that hasn't moved changes nothing, even on a shape below the minimum size.
        guard (x != nil && travel.x != 0) || (y != nil && travel.y != 0) else {
            return Result(start: start, end: end, handle: .box(x: x, y: y))
        }
        var horizontal = x.map {
            Axis(start: start.x, end: end.x, side: $0, travel: travel.x, fromCenter: fromCenter)
        }
        var vertical = y.map {
            Axis(start: start.y, end: end.y, side: $0, travel: travel.y, fromCenter: fromCenter)
        }
        if keepsAspect, let freeX = horizontal, let freeY = vertical {
            // A side below the minimum counts as the minimum, so a flat shape keeps a usable ratio
            // and one with no size at all resizes as a square.
            let width = max(freeX.originalLength, Self.minimumSide)
            let height = max(freeY.originalLength, Self.minimumSide)
            let scale = max(
                freeX.length / width,
                freeY.length / height,
                Self.minimumSide / min(width, height))
            horizontal?.length = width * scale
            vertical?.length = height * scale
        }
        let (startX, endX) = horizontal?.points ?? (start.x, end.x)
        let (startY, endY) = vertical?.points ?? (start.y, end.y)
        return Result(
            start: NSPoint(x: startX, y: startY),
            end: NSPoint(x: endX, y: endY),
            handle: .box(x: horizontal?.heldSide, y: vertical?.heldSide))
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
