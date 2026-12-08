# MenuBarMagnifier – macOS Menu Bar Magnifier

A macOS utility that lives in the menu bar and provides a circular magnifying
lens (similar to the loupe in the macOS color picker). On mouse-button release
the magnified area or the pixel color is copied to the clipboard.

---

## Screenshots

![screenshot](./screenshot.png)

---

## How It Works

1. Launch the app → it appears as an icon in the menu bar (no Dock icon).
2. **Left-click** the icon → context menu (activate, capture mode, settings, quit).
3. **Right-click** the icon → activates the magnifier immediately.
4. The magnifier lens follows the cursor; the system cursor is hidden.
5. Move the mouse over the area you want to inspect.
6. **Release the mouse button** → the magnifier disappears and the result
   is copied to the system clipboard (image or color, depending on mode).
7. **Press Escape** → cancels the magnifier without copying anything.

---

## Updates

The app tells you when a new version is available, with a link to the download. “Check for
Updates…” in the menu checks right away.

## Capture Modes

The context menu lets you switch between three clipboard modes:

| Mode | Menu item | Clipboard content |
|------|-----------|-------------------|
| **Image** (default) | 􁂮 Copy Image | The magnified screen region as a bitmap image |
| **Color (RGBA)** | 􀝥 Copy Color (RGBA) | Pixel color as `rgba(R, G, B, A)` or `rgb(R, G, B)` (0–255) |
| **Color (Hex)** | 􀝝 Copy Color (Hex) | Pixel color as `#RRGGBB` or `#RRGGBBAA` |

- The active mode is indicated by a checkmark (✓) in the menu.
- The selected mode is **persisted across app launches** via `UserDefaults`.
- For both color modes, the alpha component is only included when the pixel
  is not fully opaque (A < 255).

---

## Menu Items

| Item | Description |
|------|-------------|
| 􀊫 Activate Magnifier | Starts the magnifier lens |
| 􁂮 Copy Image | Sets capture mode to image |
| 􀝥 Copy Color (RGBA) | Sets capture mode to RGBA string |
| 􀝝 Copy Color (Hex) | Sets capture mode to hex string |
| Launch at Login | Toggles auto-launch via `SMAppService` |
| 􀆨 Quit | Terminates the app |

---

## Architecture

```
MenuBarMagnifierApp (@main, SwiftUI App)
  └── AppDelegate (NSApplicationDelegateAdaptor)
        ├── NSStatusItem         → Menu bar icon (left-click / right-click)
        └── MagnifierController  → Activation, timer, event monitoring, async capture
              └── MagnifierWindow      → NSWindow (borderless, floating, transparent)
                    └── MagnifierView        → NSView (drawing: ring, crosshair, image)
```

### Capture Pipeline (ScreenCaptureKit)

```
Timer (60 fps)
  → updateMagnifier()
      → window.update(mouseLocation:)      // Reposition window on cursor
      → captureAsync(mouseLocation:)        // Start async Task (only if previous finished)
          → SCScreenshotManager.captureImage()   // Runs off the main thread
          → MainActor: view.cachedCaptureImage = image
              → needsDisplay = true → draw() renders the cached image
```

The `SCContentFilter` and `SCStreamConfiguration` are created once when the
magnifier is activated. Only the `sourceRect` is updated per frame. An
`isCapturing` flag prevents overlapping captures.

---

## Source Files

| File | Description |
|------|-------------|
| `MenuBarMagnifierApp.swift` | `@main` SwiftUI App + AppDelegate (menu bar setup) |
| `MagnifierController.swift` | Lifecycle control, event monitoring, async screen capture |
| `MagnifierWindow.swift` | Transparent borderless floating window |
| `MagnifierView.swift` | Circular lens rendering (NSView) |

---

## Xcode Project Setup

### Step 1 – Create a New Project

1. Xcode → **File → New → Project**
2. Platform: **macOS** → Template: **App**
3. Settings:
   - Product Name: `MenuBarMagnifier`
   - Interface: **SwiftUI**
   - Language: **Swift**

### Step 2 – Info.plist

The following keys are configured:

```xml
<!-- Menu-bar-only app, no Dock icon -->
<key>LSUIElement</key>
<true/>

<!-- Usage description for the screen recording permission dialog -->
<key>NSScreenCaptureUsageDescription</key>
<string>MenuBarMagnifier needs screen recording permission to capture
and magnify the screen content under the cursor.</string>

<key>NSPrincipalClass</key>
<string>NSApplication</string>
```

### Step 3 – Disable App Sandbox

1. Target → **Signing & Capabilities**
2. Remove **App Sandbox** (click the **–** button)

> ⚠️ The sandbox must be disabled so that ScreenCaptureKit can capture
> content from other applications.

### Step 4 – Build & Run

1. **⌘R** – build and run.
2. On first launch grant **Screen Recording** permission:
   - System Settings → Privacy & Security → Screen Recording
   - Enable the toggle for MenuBarMagnifier
   - Restart the app

---

## Configuration

In `MagnifierView.swift`:

```swift
let captureRadius: CGFloat    = 27   // Capture radius in pt (smaller = more zoom)
private let borderWidth: CGFloat      = 3.5  // White border ring width
private let crosshairLength: CGFloat  = 16   // Crosshair arm length
private let crosshairGap: CGFloat     = 5    // Gap around center point
```

In `MagnifierWindow.swift`:

```swift
static let diameter: CGFloat = 220  // Overall lens size in points
```

**Zoom factor:** `diameter / (captureRadius × 2)` → default ≈ **4×**

---

## System Requirements

- macOS 14 Sonoma or later
- Screen Recording permission (System Settings)

---

## Download

A ready-to-run build is available on the [Releases](https://github.com/dirkclemens/MenuBarMagnifier/releases/latest) page as `MenuBarMagnifier.dmg` (ad-hoc signed, universal: Apple Silicon and Intel). Since it isn't notarized by Apple, macOS blocks it on first launch. Remove the quarantine flag before opening:

```bash
xattr -dr com.apple.quarantine /Applications/MenuBarMagnifier.app
```

Alternatively, right-click the app in Finder and choose "Open".

---

## Known Limitations

- **Multi-Monitor:** The Y-coordinate conversion is optimized for the primary
  display. Configurations with monitors above the main screen may show a
  slight offset.
- **App Store:** Not compatible (requires disabled sandbox).
- **Protected Content:** DRM-protected content (e.g. streaming video) will
  appear black in the capture (macOS security measure).
- **First Frames:** The first 1–2 frames after activation may show the
  fallback view while the `SCContentFilter` is being built asynchronously.
- **Escape Key:** Requires accessibility or input monitoring permissions on
  some macOS versions to receive global key events.

## License

This project is licensed under the [PolyForm Noncommercial License 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0) — see [LICENSE](LICENSE) for details. Free for noncommercial use; commercial use requires a separate license from the author.
