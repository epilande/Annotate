import Cocoa

final class QuickPickerView: NSView {
    enum Mode: Equatable {
        case color
        case width
        case fontSize
        case counterSize
    }

    static let widthOptions: [CGFloat] = [1, 2, 3, 5, 8, 12, 16, 24]
    static let fontSizeOptions: [CGFloat] = [12, 18, 24, 32, 44, 60, 80, 120]
    static let counterSizeOptions: [CGFloat] = {
        let count = 8
        let span = counterFontSizeRange.upperBound - counterFontSizeRange.lowerBound
        return (0..<count).map {
            (counterFontSizeRange.lowerBound + span * CGFloat($0) / CGFloat(count - 1)).rounded()
        }
    }()

    /// Large enough that the digit caption can sit in the trailing-bottom corner
    /// without colliding with the swatch or the selected ring.
    static let cellSize: CGFloat = 50
    static let padding: CGFloat = 12
    static let commitAnimationDuration: TimeInterval = 0.16
    private static let commitAnimationKey = "quick-picker-commit"
    static let digitFontSize: CGFloat = 10
    static let digitFontWeight: NSFont.Weight = .medium
    static let colorSwatchDiameter: CGFloat = 27
    static let selectedColorSwatchDiameter: CGFloat = 29
    static let sizeDotMinDiameter: CGFloat = 8
    static let sizeDotMaxDiameter: CGFloat = 28
    static let swatchVerticalNudge: CGFloat = 3
    static let selectionRingOutset: CGFloat = 3
    static let selectionRingLineWidth: CGFloat = 2
    static let digitTrailingInset: CGFloat = 2
    static let digitBottomInset: CGFloat = 2
    /// Air between the caption box and the swatch fill / selected ring. The
    /// caption box comes from live font metrics, so this is kept at 1 to leave
    /// ~1.5pt of headroom in the tightest (selected ring) case; if the clearance
    /// test goes red on a new macOS, re-tune the insets rather than delete it.
    static let digitClearance: CGFloat = 1

    static var digitFont: NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: digitFontSize, weight: digitFontWeight)
    }

    static func digitLabel(for digit: Int, selected: Bool) -> NSAttributedString {
        NSAttributedString(
            string: String(digit),
            attributes: [
                .font: digitFont,
                .foregroundColor: selected ? NSColor.labelColor : NSColor.secondaryLabelColor
            ])
    }

    static func digitRect(for digit: Int, in bounds: NSRect) -> NSRect {
        let size = digitLabel(for: digit, selected: false).size()
        return NSRect(
            x: bounds.maxX - digitTrailingInset - size.width,
            y: bounds.minY + digitBottomInset,
            width: size.width,
            height: size.height)
    }

    static func swatchCenter(in bounds: NSRect) -> NSPoint {
        NSPoint(x: bounds.midX, y: bounds.midY + swatchVerticalNudge)
    }

    static func swatchRect(in bounds: NSRect, diameter: CGFloat) -> NSRect {
        let center = swatchCenter(in: bounds)
        return NSRect(
            x: center.x - diameter / 2,
            y: center.y - diameter / 2,
            width: diameter,
            height: diameter)
    }

    static func sizeDotDiameter(value: CGFloat, in range: ClosedRange<CGFloat>) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        let fraction = span > 0 ? (value - range.lowerBound) / span : 0
        return sizeDotMinDiameter + fraction * (sizeDotMaxDiameter - sizeDotMinDiameter)
    }

    static func selectionRingOuterRadius(for diameter: CGFloat) -> CGFloat {
        diameter / 2 + selectionRingOutset + selectionRingLineWidth / 2
    }

    /// Whether the shortcut caption stays outside the swatch fill and, when
    /// selected, the white ring — including `digitClearance` of air.
    static func digitClearsSwatchChrome(
        digit: Int,
        swatchDiameter: CGFloat,
        selected: Bool,
        in bounds: NSRect = NSRect(x: 0, y: 0, width: cellSize, height: cellSize)
    ) -> Bool {
        let caption = digitRect(for: digit, in: bounds)
        let chromeRadius = selected
            ? selectionRingOuterRadius(for: swatchDiameter)
            : swatchDiameter / 2
        return !circleIntersects(
            caption,
            center: swatchCenter(in: bounds),
            radius: chromeRadius + digitClearance)
    }

    private static func circleIntersects(_ rect: NSRect, center: NSPoint, radius: CGFloat) -> Bool {
        let closest = NSPoint(
            x: min(max(center.x, rect.minX), rect.maxX),
            y: min(max(center.y, rect.minY), rect.maxY))
        let dx = closest.x - center.x
        let dy = closest.y - center.y
        return dx * dx + dy * dy < radius * radius
    }

    /// The number key that picks the option at `index`: 1 to 9, then 0 for the tenth, as on the
    /// keyboard.
    static func digit(forIndex index: Int) -> Int {
        (index + 1) % 10
    }

    /// The option a number key picks, or nil for a key that isn't a digit or has no option here.
    func index(forDigitKey key: String) -> Int? {
        guard let digit = Int(key) else { return nil }
        return (0..<optionCount).first { Self.digit(forIndex: $0) == digit }
    }

    let mode: Mode
    private(set) var selectedIndex: Int

    var selectedSlot: PaletteSlot? {
        guard mode == .color, PaletteSlot.allCases.indices.contains(selectedIndex) else { return nil }
        return PaletteSlot.allCases[selectedIndex]
    }

    var selectedWidth: CGFloat? {
        selectedValue(for: .width, in: Self.widthOptions)
    }

    var selectedFontSize: CGFloat? {
        selectedValue(for: .fontSize, in: Self.fontSizeOptions)
    }

    var selectedCounterSize: CGFloat? {
        selectedValue(for: .counterSize, in: Self.counterSizeOptions)
    }

    var optionCount: Int {
        mode == .color ? PaletteSlot.allCases.count : options.count
    }
    var previewLaydownAlpha: CGFloat {
        previewTool.laydownAlpha
    }

    private let palette: PaletteStore
    private let previewTool: ToolType
    private var cells: [QuickPickerCellView] = []
    private var glass: NSVisualEffectView!

    private var options: [CGFloat] {
        switch mode {
        case .color:
            return []
        case .width:
            return Self.widthOptions
        case .fontSize:
            return Self.fontSizeOptions
        case .counterSize:
            return Self.counterSizeOptions
        }
    }

    init(
        mode: Mode,
        anchor: NSPoint,
        within placementBounds: NSRect,
        palette: PaletteStore,
        currentWidth: CGFloat,
        currentFontSize: CGFloat = defaultTextAnnotationFontSize,
        currentCounterSize: CGFloat = defaultCounterFontSize,
        previewTool: ToolType
    ) {
        self.mode = mode
        self.palette = palette
        self.previewTool = previewTool

        switch mode {
        case .color:
            selectedIndex = PaletteSlot.allCases.firstIndex(of: palette.selectedSlot) ?? 0
        case .width:
            selectedIndex = Self.nearestIndex(in: Self.widthOptions, to: currentWidth)
        case .fontSize:
            selectedIndex = Self.nearestIndex(in: Self.fontSizeOptions, to: currentFontSize)
        case .counterSize:
            selectedIndex = Self.nearestIndex(in: Self.counterSizeOptions, to: currentCounterSize)
        }

        let frame = Self.pickerFrame(
            itemCount: Self.itemCount(for: mode),
            anchor: anchor,
            within: placementBounds)
        super.init(frame: frame)

        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        layer?.masksToBounds = true

        let glass = NSVisualEffectView(frame: bounds)
        glass.autoresizingMask = [.width, .height]
        glass.material = .hudWindow
        glass.blendingMode = .withinWindow
        glass.state = .active
        addSubview(glass)
        self.glass = glass

        buildCells()
        refreshSelection()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    static func nearestIndex(in options: [CGFloat], to value: CGFloat) -> Int {
        options.indices.min { abs(options[$0] - value) < abs(options[$1] - value) } ?? 0
    }

    static func steppedValue(in options: [CGFloat], current: CGFloat, direction: Int) -> CGFloat {
        guard !options.isEmpty else { return current }
        if let first = options.first, current < first, direction < 0 {
            return current
        }
        if let last = options.last, current > last, direction > 0 {
            return current
        }
        let currentIndex = nearestIndex(in: options, to: current)
        let steppedIndex = max(0, min(options.count - 1, currentIndex + direction))
        return options[steppedIndex]
    }

    /// How far a picker keeps from the edges of the bounds it is placed in.
    static let boundsInset: CGFloat = 8

    static func pickerSize(for mode: Mode) -> NSSize {
        pickerSize(itemCount: itemCount(for: mode))
    }

    private static func pickerSize(itemCount: Int) -> NSSize {
        NSSize(width: padding * 2 + cellSize * CGFloat(itemCount), height: padding * 2 + cellSize)
    }

    private static func itemCount(for mode: Mode) -> Int {
        mode == .color ? PaletteSlot.allCases.count : options(for: mode).count
    }

    static func pickerFrame(itemCount: Int, anchor: NSPoint, within bounds: NSRect) -> NSRect {
        let size = pickerSize(itemCount: itemCount)
        let insetBounds = bounds.insetBy(dx: boundsInset, dy: boundsInset)

        var origin = NSPoint(x: anchor.x - size.width / 2, y: anchor.y + 28)
        if origin.y + size.height > insetBounds.maxY {
            origin.y = anchor.y - size.height - 28
        }

        if size.width <= insetBounds.width {
            origin.x = max(insetBounds.minX, min(origin.x, insetBounds.maxX - size.width))
        } else {
            origin.x = insetBounds.midX - size.width / 2
        }
        if size.height <= insetBounds.height {
            origin.y = max(insetBounds.minY, min(origin.y, insetBounds.maxY - size.height))
        } else {
            origin.y = insetBounds.midY - size.height / 2
        }

        return NSRect(origin: origin, size: size)
    }

    func index(at pointInSuperview: NSPoint) -> Int? {
        let local = convert(pointInSuperview, from: superview)
        let cellsRect = NSRect(
            x: Self.padding,
            y: Self.padding,
            width: CGFloat(optionCount) * Self.cellSize,
            height: Self.cellSize)
        guard cellsRect.contains(local) else { return nil }
        let index = Int((local.x - Self.padding) / Self.cellSize)
        return (0..<optionCount).contains(index) ? index : nil
    }

    @discardableResult
    func select(at pointInSuperview: NSPoint) -> Bool {
        guard let index = index(at: pointInSuperview) else { return false }
        select(index: index)
        return true
    }

    func select(index: Int) {
        guard (0..<optionCount).contains(index), index != selectedIndex else { return }
        selectedIndex = index
        refreshSelection()
    }

    func updateSelection(mouseInSuperview point: NSPoint) {
        guard let index = index(at: point) else { return }
        select(index: index)
    }

    func animateCommittedSelection(completion: @escaping () -> Void) {
        guard cells.indices.contains(selectedIndex), let layer = cells[selectedIndex].layer else {
            completion()
            return
        }

        let animation = CAKeyframeAnimation(keyPath: "transform.scale")
        animation.values = [1, 1.18, 1]
        animation.keyTimes = [0, 0.45, 1]
        animation.duration = Self.commitAnimationDuration
        animation.timingFunctions = [
            CAMediaTimingFunction(name: .easeOut),
            CAMediaTimingFunction(name: .easeIn),
        ]
        layer.add(animation, forKey: Self.commitAnimationKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.commitAnimationDuration) {
            completion()
        }
    }

    private static func options(for mode: Mode) -> [CGFloat] {
        switch mode {
        case .color:
            return []
        case .width:
            return widthOptions
        case .fontSize:
            return fontSizeOptions
        case .counterSize:
            return counterSizeOptions
        }
    }

    private func selectedValue(for expectedMode: Mode, in options: [CGFloat]) -> CGFloat? {
        guard mode == expectedMode, options.indices.contains(selectedIndex) else { return nil }
        return options[selectedIndex]
    }

    private func buildCells() {
        for index in 0..<optionCount {
            let cell = QuickPickerCellView(
                frame: NSRect(
                    x: Self.padding + CGFloat(index) * Self.cellSize,
                    y: Self.padding,
                    width: Self.cellSize,
                    height: Self.cellSize))
            cell.digit = Self.digit(forIndex: index)
            cell.mode = mode
            cell.color = mode == .color ? palette.color(of: PaletteSlot.allCases[index]) : palette.selectedColor
            cell.value = mode == .color ? 0 : options[index]
            cell.valueRange = mode == .color ? 0...1 : (options.first ?? 0)...(options.last ?? 1)
            cell.laydownAlpha = previewTool.laydownAlpha
            glass.addSubview(cell)
            cells.append(cell)
        }
    }

    /// Redraws the picker from the palette, after a slot's color changed while it was open.
    func refreshColors() {
        cells.forEach { $0.removeFromSuperview() }
        cells = []
        buildCells()
        refreshSelection()
    }

    private func refreshSelection() {
        for (index, cell) in cells.enumerated() {
            cell.isSelected = index == selectedIndex
        }
    }
}

final class QuickPickerCellView: NSView {
    var digit = 0 {
        didSet { digitView.digit = digit }
    }
    var mode: QuickPickerView.Mode = .color
    var color: NSColor = .white
    var value: CGFloat = 0
    var valueRange: ClosedRange<CGFloat> = 0...1
    var laydownAlpha: CGFloat = 1
    var isSelected = false {
        didSet {
            digitView.isSelected = isSelected
            needsDisplay = true
        }
    }

    private let digitView = QuickPickerDigitView(frame: .zero)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        digitView.frame = bounds
        digitView.autoresizingMask = [.width, .height]
        addSubview(digitView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let diameter =
            mode == .color
            ? (isSelected
                ? QuickPickerView.selectedColorSwatchDiameter
                : QuickPickerView.colorSwatchDiameter)
            : QuickPickerView.sizeDotDiameter(value: value, in: valueRange)

        let dotRect = QuickPickerView.swatchRect(in: bounds, diameter: diameter)
        let dot = NSBezierPath(ovalIn: dotRect)
        let fillColor = mode == .color ? color : color.withAlphaComponent(laydownAlpha)
        fillColor.setFill()
        dot.fill()

        if isSelected {
            NSColor.white.withAlphaComponent(0.95).setStroke()
            let ring = NSBezierPath(
                ovalIn: dotRect.insetBy(
                    dx: -QuickPickerView.selectionRingOutset,
                    dy: -QuickPickerView.selectionRingOutset))
            ring.lineWidth = QuickPickerView.selectionRingLineWidth
            ring.stroke()
        }
    }
}

final class QuickPickerDigitView: NSView {
    var digit = 0 {
        didSet { needsDisplay = true }
    }
    var isSelected = false {
        didSet { needsDisplay = true }
    }

    override var allowsVibrancy: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let label = QuickPickerView.digitLabel(for: digit, selected: isSelected)
        label.draw(at: QuickPickerView.digitRect(for: digit, in: bounds).origin)
    }
}
