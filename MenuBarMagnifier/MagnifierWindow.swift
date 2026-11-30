import Cocoa

/// Transparent, borderless floating window that hosts the magnifier view.
///
/// The window is configured to:
/// - Float above all other windows (screen-saver level)
/// - Be fully transparent with no shadow of its own
/// - Pass through all mouse events (`ignoresMouseEvents = true`)
/// - Follow the cursor across all Spaces and full-screen apps
final class MagnifierWindow: NSWindow {

    // MARK: - Constants

    /// Diameter of the magnifier window in points.
    /// Together with `MagnifierView.captureRadius` this determines
    /// the zoom factor: `diameter / (captureRadius * 2)`.
    static let diameter: CGFloat = 220

    // MARK: - Subviews

    /// The magnifier view that draws the lens content.
    let magnifierView: MagnifierView

    // MARK: - Init

    init() {
        let frame = NSRect(
            x: 0, y: 0,
            width: MagnifierWindow.diameter,
            height: MagnifierWindow.diameter
        )
        magnifierView = MagnifierView(frame: frame)

        super.init(
            contentRect: frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )

        // Window configuration
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        isOpaque = false                   // Allow transparency
        backgroundColor = .clear           // No background fill
        ignoresMouseEvents = true          // Let mouse events pass through
        hasShadow = false                  // Shadow is drawn by MagnifierView
        collectionBehavior = [
            .canJoinAllSpaces,             // Visible on all Spaces
            .fullScreenAuxiliary,          // Visible over full-screen apps
            .transient                     // Not managed by Mission Control
            //.stationary                    // Don't move with Mission Control animations
            //.ignoresCycle                  // Skip when cycling windows with Cmd+Tab
        ]

        contentView = magnifierView
    }

    // MARK: - Positioning

    /// Centers the window on the given mouse location (in screen coordinates).
    func update(mouseLocation: NSPoint) {
        let diameter = MagnifierWindow.diameter
        let origin = CGPoint(
            x: mouseLocation.x - diameter / 2,
            y: mouseLocation.y - diameter / 2
        )
        setFrameOrigin(origin)
    }
}
