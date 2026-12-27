import XCTest

@testable import Annotate

@MainActor
final class ModelTests: XCTestCase {
    func testToolStrokeWidthMultiplier() {
        XCTAssertEqual(ToolType.highlighter.strokeWidthMultiplier, 4.67)

        for tool in ToolType.allCases where tool != .highlighter {
            XCTAssertEqual(tool.strokeWidthMultiplier, 1)
        }
    }

    func testToolLaydownAlpha() {
        XCTAssertEqual(ToolType.highlighter.laydownAlpha, 0.5)

        for tool in ToolType.allCases where tool != .highlighter {
            XCTAssertEqual(tool.laydownAlpha, 1)
        }
    }

    func testArrow() {
        let start = NSPoint(x: 0, y: 0)
        let end = NSPoint(x: 100, y: 100)
        let color = NSColor.blue
        let lineWidth: CGFloat = 3.0
        let time: CFTimeInterval = 1.0

        let arrow = Arrow(startPoint: start, endPoint: end, color: color, lineWidth: lineWidth, creationTime: time)

        XCTAssertEqual(arrow.startPoint, start)
        XCTAssertEqual(arrow.endPoint, end)
        XCTAssertEqual(arrow.color, color)
        XCTAssertEqual(arrow.lineWidth, lineWidth)
        XCTAssertEqual(arrow.creationTime, time)

        // Test nil creation time
        let arrowNoTime = Arrow(startPoint: start, endPoint: end, color: color, lineWidth: lineWidth)
        XCTAssertNil(arrowNoTime.creationTime)
    }
    
    func testArrowWithLineWidth() {
        let start = NSPoint(x: 0, y: 0)
        let end = NSPoint(x: 50, y: 50)
        let color = NSColor.red
        let lineWidth1: CGFloat = 1.5
        let lineWidth2: CGFloat = 5.0
        
        let arrow1 = Arrow(startPoint: start, endPoint: end, color: color, lineWidth: lineWidth1)
        let arrow2 = Arrow(startPoint: start, endPoint: end, color: color, lineWidth: lineWidth2)
        
        XCTAssertEqual(arrow1.lineWidth, lineWidth1)
        XCTAssertEqual(arrow2.lineWidth, lineWidth2)
        XCTAssertNotEqual(arrow1, arrow2) // Different line widths should make them unequal
    }

    func testRectangle() {
        let start = NSPoint(x: 10, y: 10)
        let end = NSPoint(x: 50, y: 50)
        let color = NSColor.green
        let lineWidth: CGFloat = 2.5
        let time: CFTimeInterval = 2.0

        let rectangle = Rectangle(
            startPoint: start, endPoint: end, color: color, lineWidth: lineWidth, creationTime: time)

        XCTAssertEqual(rectangle.startPoint, start)
        XCTAssertEqual(rectangle.endPoint, end)
        XCTAssertEqual(rectangle.color, color)
        XCTAssertEqual(rectangle.lineWidth, lineWidth)
        XCTAssertEqual(rectangle.creationTime, time)
    }

    func testCircle() {
        let start = NSPoint(x: 100, y: 100)
        let end = NSPoint(x: 200, y: 200)
        let color = NSColor.yellow
        let lineWidth: CGFloat = 4.0
        let time: CFTimeInterval = 3.0

        let circle = Circle(startPoint: start, endPoint: end, color: color, lineWidth: lineWidth, creationTime: time)

        XCTAssertEqual(circle.startPoint, start)
        XCTAssertEqual(circle.endPoint, end)
        XCTAssertEqual(circle.color, color)
        XCTAssertEqual(circle.lineWidth, lineWidth)
        XCTAssertEqual(circle.creationTime, time)
    }

    func testTextAnnotation() {
        let text = "Test Text"
        let position = NSPoint(x: 50, y: 50)
        let color = NSColor.green
        let fontSize: CGFloat = 18.0

        let annotation = TextAnnotation(
            text: text,
            position: position,
            color: color,
            fontSize: fontSize,
            hasBackground: true,
            creationTime: 1.5)

        XCTAssertEqual(annotation.text, text)
        XCTAssertEqual(annotation.position, position)
        XCTAssertEqual(annotation.color, color)
        XCTAssertEqual(annotation.fontSize, fontSize)
        XCTAssertTrue(annotation.hasBackground)
        XCTAssertEqual(annotation.creationTime, 1.5)

        var changedBackground = annotation
        changedBackground.hasBackground = false
        XCTAssertNotEqual(annotation, changedBackground)

        let emptyAnnotation = TextAnnotation(
            text: "", position: .zero, color: .black, fontSize: 12.0)
        XCTAssertTrue(emptyAnnotation.text.isEmpty)
        XCTAssertFalse(emptyAnnotation.hasBackground)
        XCTAssertNil(emptyAnnotation.creationTime)
    }

    func testAutoWidthLabelFollowsItsTextUpToTheMaximumWidth() {
        let short = TextAnnotation(
            text: "Short", position: .zero, color: .black, fontSize: 18, maxWidth: 200)
        let natural = "Short".size(withAttributes: [.font: NSFont.systemFont(ofSize: 18)])
        XCTAssertEqual(short.textSize().width, natural.width, accuracy: 0.001)
        XCTAssertEqual(short.textSize().height, natural.height, accuracy: 0.001)

        let long = TextAnnotation(
            text: "A sentence long enough to need more than one line at this width",
            position: .zero, color: .black, fontSize: 18, maxWidth: 200)
        XCTAssertLessThanOrEqual(long.textSize().width, 200)
        XCTAssertGreaterThan(long.textSize().height, natural.height * 2)
    }

    func testFixedWidthWinsOverTheMaximumWidth() {
        let annotation = TextAnnotation(
            text: "Short", position: .zero, color: .black, fontSize: 18,
            wrapWidth: 300, maxWidth: 120)
        XCTAssertEqual(annotation.textSize().width, 300)
        XCTAssertEqual(annotation.layoutWidth, 300)
    }

    func testLineBreaksMakeTheLabelTaller() {
        let oneLine = TextAnnotation(text: "One", position: .zero, color: .black, fontSize: 18)
        let twoLines = TextAnnotation(text: "One\nTwo", position: .zero, color: .black, fontSize: 18)
        XCTAssertEqual(twoLines.textSize().height, oneLine.textSize().height * 2, accuracy: 0.001)
    }

    func testPinTextTopMovesOnlyTheBottomEdge() {
        var annotation = TextAnnotation(
            text: "One", position: NSPoint(x: 40, y: 100), color: .black, fontSize: 18)
        let top = annotation.textTop
        annotation.text = "One\nTwo\nThree"
        annotation.pinTextTop(to: top)
        XCTAssertEqual(annotation.textTop, top, accuracy: 0.001)
        XCTAssertEqual(annotation.position.x, 40)
        XCTAssertLessThan(annotation.position.y, 100)
    }

    func testCounterAnnotation() {
        let position = NSPoint(x: 50, y: 50)
        let color = NSColor.blue
        let number = 3
        let time: CFTimeInterval = 1.5

        let counter = CounterAnnotation(
            number: number,
            position: position,
            color: color,
            creationTime: time
        )

        XCTAssertEqual(counter.number, number)
        XCTAssertEqual(counter.position, position)
        XCTAssertEqual(counter.color, color)
        XCTAssertEqual(counter.creationTime, time)

        let counterNoTime = CounterAnnotation(
            number: number,
            position: position,
            color: color
        )
        XCTAssertNil(counterNoTime.creationTime)

        let counterCopy = CounterAnnotation(
            number: number,
            position: position,
            color: color,
            creationTime: time
        )
        XCTAssertEqual(counter, counterCopy)

        let differentCounter = CounterAnnotation(
            number: number + 1,
            position: position,
            color: color,
            creationTime: time
        )
        XCTAssertNotEqual(counter, differentCounter)
    }

    func testCounterAnnotationDefaultSizePreservesOriginalGeometry() {
        let counter = CounterAnnotation(number: 1, position: .zero, color: .red)
        XCTAssertEqual(counter.fontSize, defaultCounterFontSize)
        XCTAssertEqual(counter.radius, 15, accuracy: 0.0001)
        XCTAssertEqual(counter.strokeWidth, 2.5, accuracy: 0.0001)
    }

    func testCounterAnnotationRadiusAndStrokeScaleWithFontSize() {
        let base = CounterAnnotation(number: 1, position: .zero, color: .red)
        let doubled = CounterAnnotation(
            number: 1, position: .zero, color: .red, fontSize: defaultCounterFontSize * 2)
        XCTAssertEqual(doubled.radius, base.radius * 2, accuracy: 0.0001)
        XCTAssertEqual(doubled.strokeWidth, base.strokeWidth * 2, accuracy: 0.0001)
    }

    func testCounterAnnotationEqualityIncludesFontSize() {
        let base = CounterAnnotation(number: 1, position: .zero, color: .red, fontSize: 20)
        let sameSize = CounterAnnotation(number: 1, position: .zero, color: .red, fontSize: 20)
        let biggerSize = CounterAnnotation(number: 1, position: .zero, color: .red, fontSize: 40)
        XCTAssertEqual(base, sameSize)
        XCTAssertNotEqual(base, biggerSize)
    }

    func testCounterAnnotationDefaultsToBorderedAndEqualityIncludesStyle() {
        let bordered = CounterAnnotation(number: 1, position: .zero, color: .red)
        let filled = CounterAnnotation(number: 1, position: .zero, color: .red, style: .filled)
        XCTAssertEqual(bordered.style, .bordered)
        XCTAssertNotEqual(bordered, filled)
    }

    func testFilledCounterNumberIsBlackOnlyOnLightPaletteColors() {
        let lightColors: [NSColor] = [.systemYellow, .cyan, .white]
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
                for color in factoryPalette {
                    let expected: NSColor = lightColors.contains(color) ? .black : .white
                    let numberColor = CounterAnnotation.filledNumberColor(on: color)
                    XCTAssertEqual(numberColor, expected, "\(color) in \(appearance.rawValue)")
                }
            }
        }
    }

    func testCounterToolFontSizeDefaultsAndPersists() {
        let defaults = TestUserDefaults.create()
        XCTAssertEqual(defaults.settings[.counterFontSize], defaultCounterFontSize)
        defaults.settings[.counterFontSize] = 42
        XCTAssertEqual(defaults.settings[.counterFontSize], 42)
    }

    func testToolType() {
        let tools: [ToolType] = [.pen, .arrow, .highlighter, .rectangle, .circle, .text]
        XCTAssertEqual(tools.count, 6)  // Ensure we have all tool types

        // Test each tool type is unique
        var uniqueTools = Set<String>()
        for tool in tools {
            let toolString = String(describing: tool)
            XCTAssertFalse(uniqueTools.contains(toolString))
            uniqueTools.insert(toolString)
        }
    }

    func testToolTypeRawValueRoundTrip() {
        for tool in ToolType.allCases {
            XCTAssertEqual(ToolType(rawValue: tool.rawValue), tool)
        }
        XCTAssertNil(ToolType(rawValue: "notATool"))
    }

    func testDefaultToolOptionRawValueRoundTrip() {
        XCTAssertEqual(DefaultToolOption(rawValue: "lastUsed"), .lastUsed)
        XCTAssertEqual(DefaultToolOption(rawValue: "rectangle"), .tool(.rectangle))
        XCTAssertEqual(DefaultToolOption.lastUsed.rawValue, "lastUsed")
        XCTAssertEqual(DefaultToolOption.tool(.rectangle).rawValue, "rectangle")
        XCTAssertNil(DefaultToolOption(rawValue: "notATool"))
    }

    func testLastUsedToolDefaultsAndPersists() {
        let defaults = TestUserDefaults.create()
        XCTAssertEqual(defaults.settings[.lastUsedTool], .pen, "Should fall back to .pen when nothing is saved")

        defaults.settings[.lastUsedTool] = .highlighter
        XCTAssertEqual(defaults.settings[.lastUsedTool], .highlighter)
    }

    func testDefaultToolOptionDefaultsAndPersists() {
        let defaults = TestUserDefaults.create()
        XCTAssertEqual(defaults.settings[.defaultTool], .lastUsed, "Should default to .lastUsed when nothing is saved")

        defaults.settings[.defaultTool] = .tool(.counter)
        XCTAssertEqual(defaults.settings[.defaultTool], .tool(.counter))

        defaults.settings[.defaultTool] = .lastUsed
        XCTAssertEqual(defaults.settings[.defaultTool], .lastUsed)
    }

    func testLineWithLineWidth() {
        let start = NSPoint(x: 10, y: 20)
        let end = NSPoint(x: 50, y: 60)
        let color = NSColor.green
        let lineWidth: CGFloat = 2.0
        let time: CFTimeInterval = 1.5
        
        let line = Line(startPoint: start, endPoint: end, color: color, lineWidth: lineWidth, creationTime: time)
        
        XCTAssertEqual(line.startPoint, start)
        XCTAssertEqual(line.endPoint, end)
        XCTAssertEqual(line.color, color)
        XCTAssertEqual(line.lineWidth, lineWidth)
        XCTAssertEqual(line.creationTime, time)
    }
    
    func testDrawingPathWithLineWidth() {
        let points = [
            TimedPoint(point: NSPoint(x: 0, y: 0), timestamp: 0.0),
            TimedPoint(point: NSPoint(x: 10, y: 10), timestamp: 0.1),
            TimedPoint(point: NSPoint(x: 20, y: 20), timestamp: 0.2)
        ]
        let color = NSColor.blue
        let lineWidth: CGFloat = 3.5
        
        let path = DrawingPath(points: points, color: color, lineWidth: lineWidth)
        
        XCTAssertEqual(path.points.count, 3)
        XCTAssertEqual(path.color, color)
        XCTAssertEqual(path.lineWidth, lineWidth)
    }
    
    func testShapeEqualityWithLineWidth() {
        let start = NSPoint(x: 0, y: 0)
        let end = NSPoint(x: 100, y: 100)
        let color = NSColor.red
        
        // Test that shapes with different line widths are not equal
        let rect1 = Rectangle(startPoint: start, endPoint: end, color: color, lineWidth: 2.0)
        let rect2 = Rectangle(startPoint: start, endPoint: end, color: color, lineWidth: 5.0)
        XCTAssertNotEqual(rect1, rect2)
        
        let circle1 = Circle(startPoint: start, endPoint: end, color: color, lineWidth: 2.0)
        let circle2 = Circle(startPoint: start, endPoint: end, color: color, lineWidth: 5.0)
        XCTAssertNotEqual(circle1, circle2)
        
        let line1 = Line(startPoint: start, endPoint: end, color: color, lineWidth: 2.0)
        let line2 = Line(startPoint: start, endPoint: end, color: color, lineWidth: 5.0)
        XCTAssertNotEqual(line1, line2)
        
        // Test that shapes with same line widths are equal (all other properties equal)
        let rect3 = Rectangle(startPoint: start, endPoint: end, color: color, lineWidth: 3.0)
        let rect4 = Rectangle(startPoint: start, endPoint: end, color: color, lineWidth: 3.0)
        XCTAssertEqual(rect3, rect4)
    }
}
