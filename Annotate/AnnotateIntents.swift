import AppIntents
import UniformTypeIdentifiers

// Shortcuts actions. Each one is a thin wrapper that runs an `AnnotateCommand`.
//
// Xcode extracts action metadata at build time and only accepts literals in titles, display
// representations, and parameter summaries, so these can't reuse `displayName`.
// `AnnotateIntentsTests` checks every enum case has a display representation.
//
// Every action lists `AppIntent` itself, not only `AnnotateCommandIntent` or
// `AnnotateCaptureIntent`. Nothing in the app names these types, and in an optimized build the
// compiler drops a type whose only stated conformance is to one of those internal protocols.
// Shortcuts then can't find the action by name and fails with ActionNotFound. CI checks a
// Release build with `scripts/ci/check_app_intents_types.py`.

/// An action that runs one `AnnotateCommand` in the running app.
protocol AnnotateCommandIntent: AppIntent {
    var command: AnnotateCommand { get throws }
}

extension AnnotateCommandIntent {
    @MainActor
    func perform() async throws -> some IntentResult {
        // A bad parameter fails right away, without waiting for launch.
        let command = try self.command
        let appDelegate = try await AppDelegate.launched()
        command.run(on: appDelegate)
        return .result()
    }
}

enum AnnotateIntentError: Error, Equatable, CustomLocalizedStringResourceConvertible {
    case appNotReady
    case unknownColorSlot
    case screenRecordingOff
    /// Capture Area's picker closed before an area was picked.
    case captureCancelled
    /// Capture Area couldn't open its picker, most likely because one is already open.
    case captureAreaUnavailable
    /// The capture produced no image, or the image went nowhere. `detail` says which.
    case captureFailed(detail: String)

    /// The error a Shortcuts action shows for a capture that threw `error`.
    init(capturing error: Error) {
        switch error {
        case CaptureError.screenRecordingOff: self = .screenRecordingOff
        case CaptureError.cancelled: self = .captureCancelled
        case CaptureError.pickerUnavailable: self = .captureAreaUnavailable
        case is CaptureError: self = .captureFailed(detail: CaptureProblem.failed.detail)
        default: self = .captureFailed(detail: CaptureProblem.undelivered(error: error).detail)
        }
    }

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .appNotReady:
            return "Annotate is still starting up. Try again in a moment."
        case .unknownColorSlot:
            return "Choose a color slot from 1 to \(PaletteSlot.allCases.count)."
        case .screenRecordingOff:
            return "Annotate needs Screen Recording permission to capture. Turn it on in Annotate's Settings, in the Capture pane."
        case .captureCancelled:
            return "Capture Area was cancelled before an area was picked."
        case .captureAreaUnavailable:
            return "Annotate couldn't start Capture Area. If an area is already being picked, finish or cancel it first."
        case .captureFailed(let detail):
            return "\(detail)"
        }
    }
}

struct ToggleOverlayIntent: AppIntent, AnnotateCommandIntent {
    static let title: LocalizedStringResource = "Toggle Overlay"
    static let description = IntentDescription(
        "Opens the annotation overlay on the display under the pointer, or closes it if it's open.")

    var command: AnnotateCommand { .toggle }
}

struct ShowOverlayIntent: AppIntent, AnnotateCommandIntent {
    static let title: LocalizedStringResource = "Show Overlay"
    static let description = IntentDescription(
        "Opens the annotation overlay on the display under the pointer, leaving Always-On mode.")

    var command: AnnotateCommand { .show }
}

struct HideOverlayIntent: AppIntent, AnnotateCommandIntent {
    static let title: LocalizedStringResource = "Hide Overlay"
    static let description = IntentDescription(
        "Closes the annotation overlay on every display, leaving Always-On mode.")

    var command: AnnotateCommand { .hide }
}

struct SelectToolIntent: AppIntent, AnnotateCommandIntent {
    static let title: LocalizedStringResource = "Select Tool"
    static let description = IntentDescription(
        "Selects an annotation tool and opens the overlay.")

    @Parameter(title: "Tool")
    var tool: ToolType

    static var parameterSummary: some ParameterSummary {
        Summary("Select \(\.$tool)")
    }

    var command: AnnotateCommand { .tool(tool) }

    init() {}

    init(tool: ToolType) {
        self.tool = tool
    }
}

struct SetColorIntent: AppIntent, AnnotateCommandIntent {
    static let title: LocalizedStringResource = "Set Color"
    static let description = IntentDescription(
        "Sets the annotation color to a palette slot, 1 to 10, as numbered in the color picker. Edit the slots' colors in Annotate's Settings, in the Tools pane. Doesn't open the overlay.")

    // Xcode only extracts literal bounds, so a test ties them to the palette.
    @Parameter(title: "Slot", inclusiveRange: (1, 10))
    var slot: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Set color to slot \(\.$slot)")
    }

    var command: AnnotateCommand {
        get throws {
            guard let paletteSlot = PaletteSlot(rawValue: slot) else { throw AnnotateIntentError.unknownColorSlot }
            return .color(paletteSlot)
        }
    }

    init() {}

    init(slot: Int) {
        self.slot = slot
    }
}

struct ClearAnnotationsIntent: AppIntent, AnnotateCommandIntent {
    static let title: LocalizedStringResource = "Clear Annotations"
    static let description = IntentDescription(
        "Clears the annotations on every open overlay. Clear can be undone in the overlay.")

    var command: AnnotateCommand { .clear }
}

struct SetToolbarIntent: AppIntent, AnnotateCommandIntent {
    static let title: LocalizedStringResource = "Set Toolbar"
    static let description = IntentDescription(
        "Shows or hides the overlay toolbar. Doesn't open the overlay.")

    @Parameter(title: "State", default: .toggle)
    var state: CommandSwitch

    static var parameterSummary: some ParameterSummary {
        Summary("Set toolbar to \(\.$state)")
    }

    var command: AnnotateCommand { .toolbar(state) }

    init() {}

    init(state: CommandSwitch) {
        self.state = state
    }
}

struct SetFadeModeIntent: AppIntent, AnnotateCommandIntent {
    static let title: LocalizedStringResource = "Set Fade Mode"
    static let description = IntentDescription(
        "Turns Fade mode on or off. With it off, annotations persist until cleared.")

    @Parameter(title: "State", default: .toggle)
    var state: CommandSwitch

    static var parameterSummary: some ParameterSummary {
        Summary("Set fade mode to \(\.$state)")
    }

    var command: AnnotateCommand { .fade(state) }

    init() {}

    init(state: CommandSwitch) {
        self.state = state
    }
}

struct SetBoardIntent: AppIntent, AnnotateCommandIntent {
    static let title: LocalizedStringResource = "Set Board"
    static let description = IntentDescription(
        "Shows or hides the whiteboard (the blackboard in Dark Mode) behind annotations.")

    @Parameter(title: "State", default: .toggle)
    var state: CommandSwitch

    static var parameterSummary: some ParameterSummary {
        Summary("Set board to \(\.$state)")
    }

    var command: AnnotateCommand { .board(state) }

    init() {}

    init(state: CommandSwitch) {
        self.state = state
    }
}

// MARK: - Pickers

extension ToolType: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tool"

    static let caseDisplayRepresentations: [ToolType: DisplayRepresentation] = [
        .pen: "Pen",
        .arrow: "Arrow",
        .line: "Line",
        .highlighter: "Highlighter",
        .rectangle: "Rectangle",
        .circle: "Oval",
        .filledRectangle: "Filled Rectangle",
        .filledCircle: "Filled Oval",
        .redact: "Redact",
        .text: "Text",
        .counter: "Counter",
        .select: "Select",
        .eraser: "Eraser",
    ]
}

extension CommandSwitch: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "State"

    static let caseDisplayRepresentations: [CommandSwitch: DisplayRepresentation] = [
        .on: "On",
        .off: "Off",
        .toggle: "Toggle",
    ]
}

// MARK: - Capture

/// A Shortcuts action that captures and passes the PNG to the next action. It runs the same
/// capture the menu does, so the image also goes where After Capture says, and the overlay and
/// the notification report it. There is no `annotate://` link for capture
/// (`AnnotateCommand.runsFromLinks`).
protocol AnnotateCaptureIntent: AppIntent {
    var scope: CaptureScope { get }
}

extension AnnotateCaptureIntent {
    /// The command the menu and the overlay shortcut run for the same capture.
    var command: AnnotateCommand { .capture(scope) }

    /// Captures in the running app and returns the PNG as a file.
    @MainActor
    func captureFile(temporaryDirectory: URL = FileManager.default.temporaryDirectory) async throws -> IntentFile {
        let appDelegate = try await AppDelegate.launched()
        let image: CapturedImage
        do {
            image = try await appDelegate.captureForShortcuts(scope)
        } catch let cancellation as CancellationError {
            throw cancellation
        } catch {
            throw AnnotateIntentError(capturing: error)
        }
        return try CaptureIntentFile.make(
            for: image, temporaryDirectory: temporaryDirectory, shareableFolder: appDelegate.captureDefaultFolder)
    }
}

/// The file a capture action returns.
enum CaptureIntentFile {
    /// The saved file when it is in `shareableFolder`, the default capture folder. Otherwise,
    /// as with After Capture set to Copy to clipboard or a folder chosen in Settings, the PNG
    /// goes to a temporary file, never into the capture folder, which the system removes once
    /// the shortcut is done with it. Both carry the saved file's name, or the name a saved
    /// capture would have.
    ///
    /// Shortcuts gets a file through a sandbox extension Annotate issues for it. Annotate reaches
    /// the default folder through its Pictures entitlement, and that extension works. A chosen
    /// folder is reached through the folder chooser or its security-scoped bookmark, and
    /// Shortcuts rejects an extension for a file there ("scope is neither usable nor
    /// self-consistent") and silently drops the file, even though Annotate itself can still
    /// read it. So readability here decides nothing; the folder does.
    static func make(for image: CapturedImage, temporaryDirectory: URL, shareableFolder: URL?) throws -> IntentFile {
        if let saved = image.savedFile, let shareableFolder, isFile(saved, in: shareableFolder),
            FileManager.default.isReadableFile(atPath: saved.path)
        {
            return IntentFile(fileURL: saved, filename: saved.lastPathComponent, type: .png)
        }
        let name =
            image.savedFile?.lastPathComponent ?? FileSink.fileName(FileSink.baseName(for: image.capturedAt), attempt: 1)
        let temporary = temporaryDirectory.appendingPathComponent("Annotate-\(UUID().uuidString).png", isDirectory: false)
        do {
            try image.png.write(to: temporary, options: .withoutOverwriting)
        } catch {
            throw AnnotateIntentError.captureFailed(
                detail: "Annotate couldn't hand the image to Shortcuts. \(error.localizedDescription)")
        }
        var file = IntentFile(fileURL: temporary, filename: name, type: .png)
        file.removedOnCompletion = true
        return file
    }

    /// Whether `file` sits directly in `folder`, comparing real paths.
    static func isFile(_ file: URL, in folder: URL) -> Bool {
        file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
            == folder.resolvingSymlinksInPath().standardizedFileURL.path
    }
}

struct CaptureScreenIntent: AppIntent, AnnotateCaptureIntent {
    static let title: LocalizedStringResource = "Capture Screen"
    static let description = IntentDescription(
        "Captures the display with its annotations as a PNG and passes it on. Also saves it, copies it, or both, as After Capture says in Annotate's Settings.")

    var scope: CaptureScope { .screen }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        .result(value: try await captureFile())
    }
}

struct CaptureAreaIntent: AppIntent, AnnotateCaptureIntent {
    static let title: LocalizedStringResource = "Capture Area"
    static let description = IntentDescription(
        "Opens the overlay so you can drag out part of the display, then captures it with its annotations as a PNG and passes it on. Also saves it, copies it, or both, as After Capture says in Annotate's Settings. Fails if the pick is cancelled.")

    var scope: CaptureScope { .area }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        .result(value: try await captureFile())
    }
}
