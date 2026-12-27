import Cocoa
import XCTest

@testable import Annotate

@MainActor
final class QuickPickerViewTests: XCTestCase, Sendable {
    func testLaddersMatchPickerContract() {
        XCTAssertEqual(QuickPickerView.widthOptions, [1, 2, 3, 5, 8, 12, 16, 24])
        XCTAssertEqual(QuickPickerView.fontSizeOptions, [12, 18, 24, 32, 44, 60, 80, 120])
        XCTAssertEqual(QuickPickerView.counterSizeOptions, [12, 19, 26, 33, 39, 46, 53, 60])
        XCTAssertEqual(QuickPickerView.counterSizeOptions.first, counterFontSizeRange.lowerBound)
        XCTAssertEqual(QuickPickerView.counterSizeOptions.last, counterFontSizeRange.upperBound)
        XCTAssertEqual(QuickPickerView.fontSizeOptions.first, textAnnotationFontSizeRange.lowerBound)
        XCTAssertEqual(QuickPickerView.fontSizeOptions.last, textAnnotationFontSizeRange.upperBound)
    }

    func testNearestAndSteppedValuesSnapBeforeMovingAndClampAtEnds() {
        XCTAssertEqual(
            QuickPickerView.steppedValue(
                in: QuickPickerView.widthOptions, current: 4.7, direction: 1),
            8)
        XCTAssertEqual(
            QuickPickerView.steppedValue(
                in: QuickPickerView.widthOptions, current: 4.7, direction: -1),
            3)
        XCTAssertEqual(
            QuickPickerView.steppedValue(
                in: QuickPickerView.widthOptions, current: 1, direction: -1),
            1)
        XCTAssertEqual(
            QuickPickerView.steppedValue(
                in: QuickPickerView.widthOptions, current: 24, direction: 1),
            24)
    }

    func testSteppedValueDoesNotInvertOutsideLadder() {
        XCTAssertEqual(
            QuickPickerView.steppedValue(
                in: QuickPickerView.widthOptions, current: 0.5, direction: -1),
            0.5)
        XCTAssertEqual(
            QuickPickerView.steppedValue(
                in: QuickPickerView.fontSizeOptions, current: 12, direction: -1),
            12)
        XCTAssertEqual(
            QuickPickerView.steppedValue(
                in: QuickPickerView.widthOptions, current: 100, direction: 1),
            100)
        XCTAssertEqual(
            QuickPickerView.steppedValue(
                in: QuickPickerView.fontSizeOptions, current: 200, direction: 1),
            200)
    }

    func testCurrentValuesSelectNearestCellsWithoutMutatingThem() {
        let widthPicker = makePicker(mode: .width, currentWidth: 4.7)
        XCTAssertEqual(widthPicker.selectedIndex, 3)
        XCTAssertEqual(widthPicker.selectedWidth, 5)

        let fontPicker = makePicker(mode: .fontSize, currentFontSize: 59)
        XCTAssertEqual(fontPicker.selectedFontSize, 60)

        let counterPicker = makePicker(mode: .counterSize, currentCounterSize: 31)
        XCTAssertEqual(counterPicker.selectedCounterSize, 33)
    }

    func testColorModeExposesAllTenDigitAddressableCells() throws {
        let picker = makePicker(mode: .color, selectedSlot: .slot10)
        XCTAssertEqual(picker.optionCount, 10)
        XCTAssertEqual(picker.selectedIndex, 9)
        XCTAssertEqual(picker.selectedSlot, .slot10)

        picker.select(index: 0)
        XCTAssertEqual(picker.selectedSlot, .slot1)

        picker.select(index: try XCTUnwrap(picker.index(forDigitKey: "0")))
        XCTAssertEqual(picker.selectedSlot, .slot10)
    }

    func testDigitKeysPickOnlyOptionsThePickerHas() {
        let colors = makePicker(mode: .color)
        XCTAssertEqual((0...9).map { colors.index(forDigitKey: String($0)) }, [9, 0, 1, 2, 3, 4, 5, 6, 7, 8])
        XCTAssertNil(colors.index(forDigitKey: "a"))
        XCTAssertNil(colors.index(forDigitKey: "10"))

        let widths = makePicker(mode: .width)
        XCTAssertEqual(widths.index(forDigitKey: "8"), 7)
        XCTAssertNil(widths.index(forDigitKey: "9"))
        XCTAssertNil(widths.index(forDigitKey: "0"), "Only the tenth option is 0")
    }

    func testTheColorPickerShowsAllTenSwatchesInOneRow() throws {
        let picker = makePicker(mode: .color, selectedSlot: .slot10)
        picker.layoutSubtreeIfNeeded()
        let cells = allSubviews(of: picker).compactMap { $0 as? QuickPickerCellView }

        XCTAssertEqual(cells.map(\.color), factoryPalette)
        XCTAssertEqual(Set(cells.map(\.frame.minY)).count, 1)
        XCTAssertTrue(cells.allSatisfy { picker.bounds.contains($0.frame) })
        let last = try XCTUnwrap(cells.last)
        XCTAssertEqual(last.digit, 0)
        XCTAssertTrue(last.isSelected)
    }

    func testSizePreviewUsesActiveToolLaydownAlpha() {
        let highlighterPicker = makePicker(mode: .width, previewTool: .highlighter)
        let penPicker = makePicker(mode: .width, previewTool: .pen)

        XCTAssertEqual(highlighterPicker.previewLaydownAlpha, ToolType.highlighter.laydownAlpha)
        XCTAssertEqual(penPicker.previewLaydownAlpha, ToolType.pen.laydownAlpha)
    }

    func testPlacementIsAboveCursorAndFlipsBelowNearTopEdge() {
        let bounds = NSRect(x: 0, y: 0, width: 1_000, height: 800)
        let above = QuickPickerView.pickerFrame(
            itemCount: 8, anchor: NSPoint(x: 500, y: 300), within: bounds)
        XCTAssertGreaterThan(above.minY, 300)

        let below = QuickPickerView.pickerFrame(
            itemCount: 8, anchor: NSPoint(x: 500, y: 780), within: bounds)
        XCTAssertLessThan(below.maxY, 780)
    }

    func testPlacementClampsToHorizontalScreenInsets() {
        let bounds = NSRect(x: 0, y: 0, width: 1_000, height: 800)
        let left = QuickPickerView.pickerFrame(
            itemCount: 10, anchor: NSPoint(x: 0, y: 300), within: bounds)
        let right = QuickPickerView.pickerFrame(
            itemCount: 10, anchor: NSPoint(x: 1_000, y: 300), within: bounds)

        XCTAssertEqual(left.minX, 8)
        XCTAssertEqual(right.maxX, bounds.maxX - 8)
    }

    func testHitTestingSelectsOnlyCellsAndIgnoresOutsideClicks() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1_000, height: 800))
        let picker = makePicker(mode: .width)
        container.addSubview(picker)

        let secondCell = NSPoint(
            x: picker.frame.minX + QuickPickerView.padding + QuickPickerView.cellSize * 1.5,
            y: picker.frame.minY + QuickPickerView.padding + QuickPickerView.cellSize / 2)
        XCTAssertTrue(picker.select(at: secondCell))
        XCTAssertEqual(picker.selectedIndex, 1)
        XCTAssertFalse(picker.select(at: NSPoint(x: picker.frame.minX - 1, y: picker.frame.midY)))
        XCTAssertEqual(picker.selectedIndex, 1)
    }

    func testDigitsUseVibrantSemanticLabelColorsInsteadOfFixedDarkCaptions() {
        XCTAssertEqual(QuickPickerView.digitFont.pointSize, 10)
        XCTAssertEqual(QuickPickerView.digitFontSize, 10)
        XCTAssertEqual(QuickPickerView.digitFontWeight, .medium)
        XCTAssertTrue(QuickPickerDigitView().allowsVibrancy)
    }

    func testShortcutDigitsStayClearOfSwatchAndSelectionRing() {
        let bounds = NSRect(
            x: 0, y: 0,
            width: QuickPickerView.cellSize,
            height: QuickPickerView.cellSize)

        for digit in 0...9 {
            XCTAssertTrue(
                QuickPickerView.digitClearsSwatchChrome(
                    digit: digit,
                    swatchDiameter: QuickPickerView.colorSwatchDiameter,
                    selected: false,
                    in: bounds),
                "Unselected swatch \(digit) should leave air between the caption and the circle")
            XCTAssertTrue(
                QuickPickerView.digitClearsSwatchChrome(
                    digit: digit,
                    swatchDiameter: QuickPickerView.selectedColorSwatchDiameter,
                    selected: true,
                    in: bounds),
                "Selected swatch \(digit) should keep the caption off the selection ring")
        }

        XCTAssertTrue(
            QuickPickerView.digitClearsSwatchChrome(
                digit: 8,
                swatchDiameter: QuickPickerView.sizeDotMaxDiameter,
                selected: true,
                in: bounds),
            "The largest size-dot should also keep the caption off the ring")
    }

    func testShortcutDigitLayoutPinsCaptionToTheTrailingBottomCorner() {
        let bounds = NSRect(
            x: 0, y: 0,
            width: QuickPickerView.cellSize,
            height: QuickPickerView.cellSize)
        let caption = QuickPickerView.digitRect(for: 1, in: bounds)

        XCTAssertEqual(caption.maxX, bounds.maxX - QuickPickerView.digitTrailingInset, accuracy: 0.001)
        XCTAssertEqual(caption.minY, QuickPickerView.digitBottomInset, accuracy: 0.001)
        XCTAssertLessThan(caption.maxX, bounds.maxX)
        XCTAssertGreaterThan(caption.minX, bounds.midX)

        for digit in 0...9 {
            XCTAssertEqual(
                QuickPickerView.digitLabel(for: digit, selected: true).size(),
                QuickPickerView.digitLabel(for: digit, selected: false).size(),
                "Digit \(digit) should occupy the same box selected and unselected")
        }
    }

    func testEveryPickerModeCaptionsCellsWithTheirNumberKeys() {
        let modes: [QuickPickerView.Mode] = [.color, .width, .fontSize, .counterSize]
        for mode in modes {
            let picker = makePicker(mode: mode)
            let cells = allSubviews(of: picker).compactMap { $0 as? QuickPickerCellView }
            XCTAssertEqual(cells.count, picker.optionCount, "\(mode) should draw one cell per option")
            XCTAssertEqual(
                cells.map(\.digit),
                Array([1, 2, 3, 4, 5, 6, 7, 8, 9, 0].prefix(picker.optionCount)),
                "\(mode) should label cells with digit shortcuts")
        }
    }

    private func allSubviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }

    private func makePicker(
        mode: QuickPickerView.Mode,
        selectedSlot: PaletteSlot = .slot1,
        currentWidth: CGFloat = 3,
        currentFontSize: CGFloat = defaultTextAnnotationFontSize,
        currentCounterSize: CGFloat = defaultCounterFontSize,
        previewTool: ToolType = .pen
    ) -> QuickPickerView {
        let palette = PaletteStore(settings: TestUserDefaults.create().settings)
        palette.select(selectedSlot)
        TestUserDefaults.removeSuite()
        return QuickPickerView(
            mode: mode,
            anchor: NSPoint(x: 500, y: 300),
            within: NSRect(x: 0, y: 0, width: 1_000, height: 800),
            palette: palette,
            currentWidth: currentWidth,
            currentFontSize: currentFontSize,
            currentCounterSize: currentCounterSize,
            previewTool: previewTool)
    }
}
