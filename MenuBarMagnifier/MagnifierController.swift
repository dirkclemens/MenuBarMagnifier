import Carbon.HIToolbox
import Cocoa
import ScreenCaptureKit

/// What gets copied to the clipboard when the magnifier is deactivated.
/// Raw values are used for UserDefaults persistence.
enum CaptureMode: String {
    /// Copy the magnified screen region as an image.
    case image
    /// Copy the pixel color at the cursor position as an RGBA string.
    case rgbcolor
    /// Copy the pixel color at the cursor position as a hex string (#RRGGBB).
    case hexColor
}

/// Controls the full lifecycle of the magnifier feature:
/// activation, screen capture, window positioning, and deactivation.
class MagnifierController {

    // MARK: - Private State

    private var magnifierWindow: MagnifierWindow?
    private var globalLeftMouseUpMonitor: Any?
    private var localLeftMouseUpMonitor: Any?
    private var globalRightMouseUpMonitor: Any?
    private var localRightMouseUpMonitor: Any?
    private var escapeKey: EscapeHotKey?

    private var _updateTimer: Timer?
    private var isActive = false

    /// Guards against overlapping async captures.
    private var isCapturing = false

    /// ScreenCaptureKit objects reused across frames to avoid
    /// expensive per-frame content enumeration.
    private var scFilter: SCContentFilter?
    private var scConfig: SCStreamConfiguration?

    private static let captureModeKey = "captureMode"

    /// Determines what is copied to the clipboard on deactivation.
    /// Toggled via the right-click context menu. Persisted across launches.
    var captureMode: CaptureMode = .image {
        didSet {
            UserDefaults.standard.set(captureMode.rawValue, forKey: Self.captureModeKey)
        }
    }

    // MARK: - Init

    init() {
        // Restore persisted capture mode (falls back to .image)
        if let stored = UserDefaults.standard.string(forKey: Self.captureModeKey),
           let mode = CaptureMode(rawValue: stored) {
            captureMode = mode
        }
    }

    // MARK: - Public Interface

    /// Activates the magnifier (called from the menu bar).
    func activate() {
        guard !isActive else { return }

        // Ensure screen capture permission before proceeding
        guard ensureScreenCapturePermission() else { return }

        // Short delay so the mouseUp event from the menu bar click
        // doesn't immediately deactivate the magnifier.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.startMagnifier()
        }
    }

    // MARK: - Start / Stop

    private func startMagnifier() {
        isActive = true

        // Hide the system cursor while the magnifier is visible
        NSCursor.hide()

        // Create and display the magnifier window
        let window = MagnifierWindow()
        magnifierWindow = window
        window.orderFrontRegardless()

        // Build ScreenCaptureKit filter & config once (async)
        prepareSCKitObjects()

        // 60 fps timer to reposition the window and trigger captures
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.updateMagnifier()
        }
        RunLoop.main.add(timer, forMode: .common)
        _updateTimer = timer

        // Left mouseUp – deactivate (copy to clipboard)
        globalLeftMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            DispatchQueue.main.async { self?.deactivate() }
        }
        localLeftMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            DispatchQueue.main.async { self?.deactivate() }
            return event
        }

        // Right mouseUp – cancel (no clipboard copy)
        globalRightMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .rightMouseUp) { [weak self] _ in
            DispatchQueue.main.async { self?.cancel() }
        }
        localRightMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseUp) { [weak self] event in
            DispatchQueue.main.async { self?.cancel() }
            return event
        }

        // Escape – cancel (no clipboard copy)
        escapeKey = EscapeHotKey { [weak self] in self?.cancel() }

        // Perform an immediate first update
        updateMagnifier()
    }

    /// Deactivates the magnifier and copies the result to the clipboard.
    private func deactivate() {
        guard isActive else { return }
        isActive = false
        copyToClipboard()
        teardown()
    }

    /// Cancels the magnifier without copying anything to the clipboard.
    private func cancel() {
        guard isActive else { return }
        isActive = false
        teardown()
    }

    /// Shared cleanup: stops timer, removes monitors, hides window, restores cursor.
    private func teardown() {
        // Stop the update timer
        _updateTimer?.invalidate()
        _updateTimer = nil

        // Remove all event monitors
        for monitorKeyPath in [
            \MagnifierController.globalLeftMouseUpMonitor,
            \MagnifierController.localLeftMouseUpMonitor,
            \MagnifierController.globalRightMouseUpMonitor,
            \MagnifierController.localRightMouseUpMonitor,
        ] {
            if let monitor = self[keyPath: monitorKeyPath] {
                NSEvent.removeMonitor(monitor)
                self[keyPath: monitorKeyPath] = nil
            }
        }

        // Give the Escape key back to the other apps
        escapeKey = nil

        // Hide and release the magnifier window
        magnifierWindow?.orderOut(nil)
        magnifierWindow = nil

        // Release ScreenCaptureKit resources
        scFilter = nil
        scConfig = nil

        // Restore the system cursor
        NSCursor.unhide()
    }

    // MARK: - Per-Frame Update

    /// Called ~60 times/sec: repositions the window and triggers an async capture.
    private func updateMagnifier() {
        guard let window = magnifierWindow else { return }
        let mouseLocation = NSEvent.mouseLocation

        // Center the magnifier window on the cursor
        window.update(mouseLocation: mouseLocation)

        // Fire an async capture (skipped if the previous one is still in flight)
        captureAsync(mouseLocation: mouseLocation)
    }

    // MARK: - Async Screen Capture (ScreenCaptureKit)

    /// Prepares the SCContentFilter and SCStreamConfiguration once per session.
    /// The filter is built asynchronously; the first 1–2 frames may show the
    /// fallback view until it's ready.
    private func prepareSCKitObjects() {
        guard let view = magnifierWindow?.magnifierView,
              let mainScreen = NSScreen.main else { return }

        // Configuration: output size matches the capture area at Retina resolution
        let config = SCStreamConfiguration()
        let side = view.captureRadius * 2
        config.width  = Int(side * mainScreen.backingScaleFactor)
        config.height = Int(side * mainScreen.backingScaleFactor)
        config.showsCursor = false
        scConfig = config

        // Build the content filter asynchronously
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(
                    false, onScreenWindowsOnly: false
                )
                guard let displayID = mainScreen.deviceDescription[
                    NSDeviceDescriptionKey("NSScreenNumber")
                ] as? CGDirectDisplayID,
                      let scDisplay = content.displays.first(where: { $0.displayID == displayID })
                else { return }

                // Exclude the magnifier window itself from the capture
                let ownWindowID = await MainActor.run {
                    self.magnifierWindow?.windowNumber ?? 0
                }
                let excludedWindows = content.windows.filter {
                    $0.windowID == UInt32(ownWindowID)
                }

                let filter = SCContentFilter(
                    display: scDisplay, excludingWindows: excludedWindows
                )
                await MainActor.run {
                    self.scFilter = filter
                }
            } catch {
                // Filter unavailable – the view will show its fallback state
            }
        }
    }

    /// Captures the screen region around the cursor asynchronously.
    /// Uses a boolean flag to prevent multiple captures from queuing up.
    private func captureAsync(mouseLocation: NSPoint) {
        guard !isCapturing,
              let filter = scFilter,
              let config = scConfig,
              let view = magnifierWindow?.magnifierView,
              let mainScreen = NSScreen.main else { return }

        isCapturing = true

        // Convert AppKit coordinates (bottom-left origin) to Quartz (top-left origin)
        let screenH = mainScreen.frame.height
        let radius = view.captureRadius
        var capRect = CGRect(
            x: mouseLocation.x - radius,
            y: screenH - mouseLocation.y - radius,
            width: radius * 2,
            height: radius * 2
        )

        // Clamp to screen bounds so edges and the menu bar are captured correctly.
        // Without clamping, ScreenCaptureKit ignores or blacks out regions
        // that extend beyond the display area.
        let screenBounds = CGRect(origin: .zero, size: CGSize(width: mainScreen.frame.width, height: screenH))
        capRect = capRect.intersection(screenBounds)
        guard !capRect.isNull else { isCapturing = false; return }

        // Adjust output size to match the (possibly smaller) clamped rect
        let scale = mainScreen.backingScaleFactor
        config.width  = max(1, Int(capRect.width  * scale))
        config.height = max(1, Int(capRect.height * scale))
        config.sourceRect = capRect

        Task {
            do {
                let image = try await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                )
                // Deliver the captured image back on the main thread for display
                await MainActor.run {
                    self.magnifierWindow?.magnifierView.cachedCaptureImage = image
                    self.isCapturing = false
                }
            } catch {
                await MainActor.run {
                    self.isCapturing = false
                }
            }
        }
    }

    // MARK: - Clipboard

    /// Copies either the captured image or the center pixel color to the
    /// clipboard, depending on the current `captureMode`.
    private func copyToClipboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        switch captureMode {
        case .image:
            guard let image = magnifierWindow?.magnifierView.lastCapturedImage else { return }
            pasteboard.writeObjects([image])

        case .rgbcolor:
            guard let color = magnifierWindow?.magnifierView.centerPixelColor() else { return }
            let r = Int(round(color.r * 255))
            let g = Int(round(color.g * 255))
            let b = Int(round(color.b * 255))
            let a = Int(round(color.a * 255))
            let colorString: NSString
            if a < 255 {
                colorString = "rgba(\(r), \(g), \(b), \(a))" as NSString
            } else {
                colorString = "rgb(\(r), \(g), \(b))" as NSString
            }
            pasteboard.writeObjects([colorString])

        case .hexColor:
            guard let color = magnifierWindow?.magnifierView.centerPixelColor() else { return }
            let r = Int(round(color.r * 255))
            let g = Int(round(color.g * 255))
            let b = Int(round(color.b * 255))
            let a = Int(round(color.a * 255))
            let hexString: NSString
            if a < 255 {
                hexString = String(format: "#%02X%02X%02X%02X", r, g, b, a) as NSString
            } else {
                hexString = String(format: "#%02X%02X%02X", r, g, b) as NSString
            }
            pasteboard.writeObjects([hexString])
        }
    }

    // MARK: - Permissions

    /// Checks (and if needed requests) screen capture permission.
    /// Returns `true` if permission is already granted.
    @discardableResult
    private func ensureScreenCapturePermission() -> Bool {
        if #available(macOS 10.15, *) {
            guard CGPreflightScreenCaptureAccess() else {
                CGRequestScreenCaptureAccess()
                showPermissionAlert()
                return false
            }
        }
        return true
    }

    /// Shows an alert explaining how to grant screen capture permission.
    private func showPermissionAlert() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Screen Recording Permission Required")
        alert.informativeText =
            String(localized: "MenuBarMagnifier needs screen recording permission to display the magnified screen content.\n\nOpen System Settings → Privacy & Security → Screen Recording and enable the toggle for MenuBarMagnifier.\n\nThen restart the app.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Cancel"))

        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            let url = URL(string:
                "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
            )!
            NSWorkspace.shared.open(url)
        }
    }
}

/// Claims the Escape key system-wide for as long as the object lives. Unlike a global
/// `NSEvent` key monitor, a hot key needs no accessibility or input monitoring permission.
private final class EscapeHotKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action

        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let address = UInt(bitPattern: userData)
            // Carbon delivers hot keys on the main thread.
            MainActor.assumeIsolated {
                let pointer = UnsafeMutableRawPointer(bitPattern: address)!
                let key = Unmanaged<EscapeHotKey>.fromOpaque(pointer).takeUnretainedValue()
                // Deferred: the action releases this object, which removes this handler.
                DispatchQueue.main.async(execute: key.action)
            }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)

        let id = EventHotKeyID(signature: OSType(0x4D61_676E), id: 1) // "Magn"
        let status = RegisterEventHotKey(UInt32(kVK_Escape), 0, id, GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr {
            NSLog("Could not register the Escape key: %d", status)
        }
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}
