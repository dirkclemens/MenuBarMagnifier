//
//  MenuBarMagnifierApp.swift
//  MenuBarMagnifier
//

import AboutKit
import SwiftUI
import UpdateKit
import Cocoa
import ServiceManagement

/// SwiftUI app entry point.
/// Uses an `NSApplicationDelegateAdaptor` to bridge into AppKit for
/// the status bar item and magnifier lifecycle management.
/// The `Settings` scene is intentionally empty — this is a menu-bar-only app.
@main
struct MenuBarMagnifierApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        Updater.shared.start(.app)
    }

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

/// AppKit delegate that sets up the menu bar status item and
/// routes user interactions to the `MagnifierController`.
///
/// - **Left-click** → shows a context menu with "Activate Magnifier" and "Quit".
/// - **Right-click** on the status item → activates the magnifier immediately.
class AppDelegate: NSObject, NSApplicationDelegate {

    /// The menu bar status item (magnifying glass icon).
    private var statusItem: NSStatusItem!

    /// Manages the magnifier window, screen capture, and event monitoring.
    private let magnifierController = MagnifierController()

    var launchAtLoginKey = "launchAtLogin"
    var loginAtLaunchMode: Bool {
        get { UserDefaults.standard.bool(forKey: launchAtLoginKey) }
        set { UserDefaults.standard.set(newValue, forKey: launchAtLoginKey) }
    }
    
    // MARK: - NSApplicationDelegate

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Run as a background-only app (no Dock icon, no main window)
        NSApp.setActivationPolicy(.accessory)
        setupStatusBar()
    }

    // MARK: - Status Bar Setup

    /// Creates the menu bar status item with an SF Symbol icon.
    /// The button is configured to respond to both left and right mouse-up events.
    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "magnifyingglass",
                accessibilityDescription: String(localized: "Magnifier")
            )
            button.imageScaling = .scaleProportionallyDown
            button.action = #selector(statusItemClicked)
            button.target = self
            // Receive both left-click and right-click events
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        // Note: statusItem.menu is NOT set here. Setting it would override
        // the button action and prevent left-click from working.
        // The menu is attached on-demand in showMenu().
    }

    // MARK: - Click Handling

    /// Routes status item clicks: left-click activates the magnifier,
    /// right-click shows the context menu.
    @objc func statusItemClicked(_ sender: AnyObject?) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .leftMouseUp {
            showMenu()
            return
        }
        if event.type == .rightMouseUp {
            activateMagnifier()
            return
        }
    }

    /// Temporarily attaches and shows the context menu on the status item.
    /// The menu is removed again immediately so subsequent left-clicks
    /// continue to trigger the button action instead of opening the menu.
    private func showMenu() {
        statusItem.menu = buildMenu()
        statusItem.button?.performClick(nil)
        DispatchQueue.main.async { [weak self] in
            self?.statusItem.menu = nil
        }
    }

    // MARK: - Menu Construction

    /// Builds the right-click context menu.
    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let activateItem = NSMenuItem(
            title: String(localized: "Activate Magnifier"),
            action: #selector(activateMagnifier),
            keyEquivalent: ""
        )
        activateItem.target = self
        activateItem.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        menu.addItem(activateItem)

        menu.addItem(NSMenuItem.separator())

        // Capture mode toggle: image vs. color
        let imageItem = NSMenuItem(
            title: String(localized: "Copy Image"),
            action: #selector(setModeImage),
            keyEquivalent: ""
        )
        imageItem.target = self
        imageItem.image = NSImage(systemSymbolName: "photo.tv", accessibilityDescription: nil)
        imageItem.state = magnifierController.captureMode == .image ? .on : .off
        menu.addItem(imageItem)

        let colorItem = NSMenuItem(
            title: String(localized: "Copy Color (RGBA)"),
            action: #selector(setModeColor),
            keyEquivalent: ""
        )
        colorItem.target = self
        colorItem.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: nil)
        colorItem.state = magnifierController.captureMode == .rgbcolor ? .on : .off
        menu.addItem(colorItem)

        let hexItem = NSMenuItem(
            title: String(localized: "Copy Color (Hex)"),
            action: #selector(setModeHexColor),
            keyEquivalent: ""
        )
        hexItem.target = self
        hexItem.image = NSImage(systemSymbolName: "hexagon", accessibilityDescription: nil)
        hexItem.state = magnifierController.captureMode == .hexColor ? .on : .off
        menu.addItem(hexItem)
        menu.addItem(NSMenuItem.separator())
        
        let launchAtLoginItem = NSMenuItem(
            title: String(localized: "Launch at Login"),
            action: #selector(launchAtLogin),
            keyEquivalent: ""
        )
        launchAtLoginItem.target = self
        launchAtLoginItem.state = loginAtLaunchMode ? .on : .off
        menu.addItem(launchAtLoginItem)

        menu.addItem(NSMenuItem.separator())

        let aboutItem = NSMenuItem(
            title: String(localized: "About MenuBarMagnifier"),
            action: #selector(showAbout),
            keyEquivalent: ""
        )
        aboutItem.target = self
        menu.addItem(aboutItem)

        let updateItem = NSMenuItem(
            title: String(localized: "Check for Updates…"),
            action: #selector(checkForUpdates),
            keyEquivalent: ""
        )
        updateItem.target = self
        menu.addItem(updateItem)

        let quitItem = NSMenuItem(
            title: String(localized: "Quit"),
            action: #selector(quitApp),
            keyEquivalent: ""
        )
        quitItem.target = self
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        menu.addItem(quitItem)

        return menu
    }

    // MARK: - Actions

    /// Delegates magnifier activation to the controller.
    @objc private func activateMagnifier() {
        magnifierController.activate()
    }
    
    @objc private func launchAtLogin() {
        do {
            if loginAtLaunchMode {
                try SMAppService.mainApp.unregister()
                loginAtLaunchMode = false
            } else {
                try SMAppService.mainApp.register()
                loginAtLaunchMode = true
            }
        } catch {
            print("Failed to toggle launch at login: \(error)")
        }
    }

    /// Sets capture mode to image (magnified area → clipboard).
    @objc private func setModeImage() {
        magnifierController.captureMode = .image
    }

    /// Sets capture mode to color (center pixel RGBA → clipboard).
    @objc private func setModeColor() {
        magnifierController.captureMode = .rgbcolor
    }

    /// Sets capture mode to hex color (center pixel #RRGGBB → clipboard).
    @objc private func setModeHexColor() {
        magnifierController.captureMode = .hexColor
    }

    @objc private func checkForUpdates() {
        Updater.shared.checkNow()
    }

    @objc private func showAbout() {
        AboutWindowController.shared.show(.app)
    }

    /// Quits the app. Uses a custom action instead of `terminate:` directly
    /// to prevent macOS from auto-decorating the menu item with a system icon.
    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
