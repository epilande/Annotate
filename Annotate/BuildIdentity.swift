import AppKit

extension NSUserInterfaceItemIdentifier {
    /// The disabled "Dev build" row at the top of the status menu in Debug builds.
    static let buildIdentityHeader = Self("statusMenu.buildIdentity")
}

/// Which checkout a Debug build came from, so several builds running side by side can be told
/// apart (#130). `scripts/stamp_build_info.sh` writes the keys into the built Info.plist. Release
/// builds have no identity and show no badge, header, or build details.
struct BuildIdentity: Equatable, Sendable {
    static let branchKey = "AnnotateGitBranch"
    static let commitKey = "AnnotateGitCommit"
    static let dateKey = "AnnotateBuildDate"

    /// Nil on a detached HEAD.
    var branch: String?
    /// Short SHA. Nil when the build had no git checkout.
    var commit: String?
    var date: Date?

    init(branch: String? = nil, commit: String? = nil, date: Date? = nil) {
        self.branch = branch
        self.commit = commit
        self.date = date
    }

    /// Reads the stamped keys, ignoring any that are missing or empty.
    init(infoDictionary: [String: Any]?) {
        func value(_ key: String) -> String? {
            guard let string = infoDictionary?[key] as? String, !string.isEmpty else { return nil }
            return string
        }
        self.init(
            branch: value(Self.branchKey),
            commit: value(Self.commitKey),
            date: value(Self.dateKey).flatMap { ISO8601DateFormatter().date(from: $0) })
    }

    /// This build's identity: always set in Debug, even when nothing was stamped (a SwiftPM
    /// build has no Info.plist), and nil in Release.
    static let current: BuildIdentity? = {
        #if DEBUG
        BuildIdentity(infoDictionary: Bundle.main.infoDictionary)
        #else
        nil
        #endif
    }()

    /// Where the build came from: "branch @ sha", just the SHA on a detached HEAD, or nil.
    var source: String? {
        switch (branch, commit) {
        case let (branch?, commit?): "\(branch) @ \(commit)"
        case let (nil, commit?): commit
        case let (branch?, nil): branch
        case (nil, nil): nil
        }
    }

    /// "Dev build · branch @ sha", or "Dev build" when nothing was stamped.
    var title: String {
        source.map { "Dev build · \($0)" } ?? "Dev build"
    }

    /// "Built <date and time>", or nil when no date was stamped.
    var builtText: String? {
        date.map { "Built \($0.formatted(date: .abbreviated, time: .shortened))" }
    }

    /// The title and, when stamped, the build date, as About and Settings show them.
    var lines: [String] {
        [title, builtText].compactMap { $0 }
    }
}

// MARK: - About panel

extension BuildIdentity {
    /// Options for `orderFrontStandardAboutPanel(options:)`: the build lines as the panel's
    /// credits when `identity` is set. Release builds keep SwiftUI's own About item, which
    /// passes no options.
    static func aboutPanelOptions(for identity: BuildIdentity?) -> [NSApplication.AboutPanelOptionKey: Any] {
        guard let identity else { return [:] }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let credits = NSAttributedString(
            string: identity.lines.joined(separator: "\n"),
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph,
            ])
        return [.credits: credits]
    }
}

// MARK: - Status item

extension BuildIdentity {
    static let badgeColor = NSColor.systemOrange
    /// The badge dot in the 18 pt status icon: bottom right, on the ring and clear of the
    /// pencil, which runs from bottom left to top right.
    static let badgeRect = NSRect(x: 11, y: 0, width: 7, height: 7)
    /// Cleared around the dot so it reads as a badge on any ring color.
    static let badgeGap: CGFloat = 1.5

    /// `icon` with an orange dot in its bottom right corner when `identity` is set, otherwise
    /// `icon` itself, so Release keeps today's icon.
    static func statusIcon(_ icon: NSImage, badgedFor identity: BuildIdentity?) -> NSImage {
        guard identity != nil else { return icon }
        let size = icon.size
        // Drawn on demand, like `CaptureConfirmation.statusIcon(ringColor:)`, so the badge stays
        // sharp at any backing scale and the orange follows the menu bar's appearance.
        let badged = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // The clear gap erases only the icon, inside a layer of its own.
            context.saveGState()
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            icon.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: badgeRect.insetBy(dx: -badgeGap, dy: -badgeGap)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            badgeColor.setFill()
            NSBezierPath(ovalIn: badgeRect).fill()
            context.endTransparencyLayer()
            context.restoreGState()
            return true
        }
        badged.isTemplate = false
        // VoiceOver keeps the icon's own description; the status item's tooltip names the build.
        badged.accessibilityDescription = icon.accessibilityDescription
        return badged
    }

    /// The rows the status menu starts with: a disabled title and a separator when `identity`
    /// is set, none in Release.
    static func statusMenuHeader(for identity: BuildIdentity?) -> [NSMenuItem] {
        guard let identity else { return [] }
        let header = NSMenuItem(title: identity.title, action: nil, keyEquivalent: "")
        header.identifier = .buildIdentityHeader
        header.isEnabled = false
        header.toolTip = identity.builtText
        return [header, .separator()]
    }
}
