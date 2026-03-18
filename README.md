# MenuBarMagnifier – macOS MenuBar Lupe

Eine macOS-App, die als MenuBar-Utility läuft und eine kreisförmige Lupe
(ähnlich der Lupe im macOS-Farbwähler) anzeigt. Mit Mausklick-Release wird
der vergrößerte Bereich in die Zwischenablage kopiert.

---

## Funktionsweise

1. App starten → erscheint als Symbol in der MenuBar (kein Dock-Icon)
2. **Linksklick** auf das Lupensymbol → Lupe wird sofort aktiviert
3. **Rechtsklick** → Kontextmenü mit „Lupe aktivieren" und „Beenden"
4. Lupe erscheint, Mauszeiger wird ausgeblendet
5. Maus über den gewünschten Bereich bewegen
6. **Maustaste loslassen** → Lupe verschwindet, Capture wird in die Zwischenablage kopiert

---

## Architektur

```
MenuBarMagnifierApp (@main, SwiftUI App)
  └── AppDelegate (NSApplicationDelegateAdaptor)
        ├── NSStatusItem         → MenuBar-Icon (Linksklick / Rechtsklick)
        └── MagnifierController  → Aktivierung, Timer, Event-Monitoring, async Capture
              └── MagnifierWindow      → NSWindow (borderless, floating, transparent)
                    └── MagnifierView        → NSView (Zeichnen: Ring, Fadenkreuz, Bild)
```

### Capture-Pipeline (ScreenCaptureKit)

```
Timer (60 fps)
  → updateMagnifier()
      → window.update(mouseLocation:)      // Fenster positionieren
      → captureAsync(mouseLocation:)        // async Task starten (nur wenn vorheriger fertig)
          → SCScreenshotManager.captureImage()   // off-main-thread
          → MainActor: view.cachedCaptureImage = image
              → needsDisplay = true → draw() verwendet cached image
```

Der SCContentFilter und die SCStreamConfiguration werden einmalig bei `startMagnifier()`
erstellt. Nur `sourceRect` wird pro Frame aktualisiert. Ein `isCapturing`-Flag verhindert,
dass mehrere Captures gleichzeitig laufen.

---

## Bugfix-Dokumentation

### Problem: App hängt nach Aktivierung (Deadlock)

**Symptom:** Nach Klick auf „Lupe aktivieren" passiert nichts sichtbar. Die App hängt
und kann nur über Xcode (Stop) beendet werden.

**Ursache:** In `MagnifierView.captureScreenSCK()` wurde ScreenCaptureKit **synchron**
auf dem Main Thread aufgerufen:

```swift
// ❌ DEADLOCK — alter Code
let semaphore = DispatchSemaphore(value: 0)
Task {
    result = try await SCScreenshotManager.captureImage(...)
    semaphore.signal()
}
semaphore.wait()  // ← blockiert Main Thread
```

`SCShareableContent.excludingDesktopWindows()` und `SCScreenshotManager.captureImage()`
dispatchen intern Arbeit auf den **Main Thread**. Da dieser durch `semaphore.wait()` blockiert
ist, kann die async Task nie abschließen → **klassischer Deadlock**.

Dies wurde 60× pro Sekunde durch den Timer ausgelöst, aber bereits der erste Aufruf hing.

**Lösung:**
- Capture-Logik aus `MagnifierView.draw()` in `MagnifierController` verschoben
- Async `Task {}` ohne Semaphore — Ergebnis wird via `@MainActor` in
  `view.cachedCaptureImage` geschrieben
- `draw()` zeichnet das zuletzt gecachete Bild (fire-and-forget Muster)
- `isCapturing`-Flag verhindert Überflutung der async Queue

### Weitere Fixes

| Problem | Fix |
|---------|-----|
| `WindowGroup { EmptyView() }` öffnete leeres Fenster | → `Settings { EmptyView() }` |
| `statusItem.menu = buildMenu()` in `setupStatusBar()` blockierte Linksklick-Action | → Menu wird nur on-demand in `showMenu()` gesetzt |
| `CGWindowListCreateImage` nicht verfügbar ab macOS 26 | → Vollständig auf ScreenCaptureKit umgestellt |

---

## Xcode-Projekt einrichten

### Schritt 1 – Neues Projekt erstellen

1. Xcode öffnen → **File → New → Project**
2. Plattform: **macOS** → Template: **App**
3. Einstellungen:
   - Product Name: `MenuBarMagnifier`
   - Interface: **SwiftUI**
   - Language: **Swift**

---

### Schritt 2 – Quelldateien

| Datei | Beschreibung |
|-------|-------------|
| `MenuBarMagnifierApp.swift` | `@main` SwiftUI App + AppDelegate (MenuBar) |
| `MagnifierController.swift` | Steuerlogik, Event-Monitoring, async Capture |
| `MagnifierWindow.swift` | Transparentes Floating-Fenster |
| `MagnifierView.swift` | Kreisförmige Lupendarstellung (NSView) |

---

### Schritt 3 – Info.plist

Folgende Keys sind konfiguriert:

```xml
<key>LSUIElement</key>
<true/>

<key>NSScreenCaptureUsageDescription</key>
<string>MagnifierApp benötigt die Bildschirmaufnahme-Berechtigung...</string>

<key>NSPrincipalClass</key>
<string>NSApplication</string>
```

---

### Schritt 4 – App Sandbox deaktivieren

1. Target → **Signing & Capabilities**
2. **App Sandbox** entfernen (–)

> ⚠️ Ohne deaktivierte Sandbox kann ScreenCaptureKit keine Inhalte anderer Apps erfassen.

---

### Schritt 5 – Build & Run

1. **⌘R** – App bauen und starten
2. Bei erstem Start: **Bildschirmaufnahme-Berechtigung** erteilen
   - Systemeinstellungen → Datenschutz & Sicherheit → Bildschirmaufnahme
   - MenuBarMagnifier aktivieren
   - App neu starten

---

## Konfiguration

In `MagnifierView.swift`:

```swift
let captureRadius: CGFloat    = 27   // Erfassungsradius (kleiner = mehr Zoom)
private let borderWidth: CGFloat      = 3.5  // Randbreite
private let crosshairLength: CGFloat  = 16   // Fadenkreuz-Armlänge
private let crosshairGap: CGFloat     = 5    // Lücke in Fadenkreuzmitte
```

In `MagnifierWindow.swift`:

```swift
static let diameter: CGFloat = 220  // Gesamtgröße der Lupe in Punkten
```

**Zoom-Faktor:** `diameter / (captureRadius × 2)` → bei Standardwerten ≈ **4×**

---

## Systemvoraussetzungen

- macOS 15.0+ (Sequoia) / getestet mit Deployment Target macOS 26
- ScreenCaptureKit Framework
- Bildschirmaufnahme-Berechtigung (Systemeinstellungen)
- Deaktivierte App Sandbox

---

## Bekannte Einschränkungen

- **Multi-Monitor:** Die Y-Koordinaten-Konversion ist auf den Hauptmonitor
  optimiert. Multi-Monitor-Konfigurationen können leichte Versätze zeigen.
- **App Store:** Nicht kompatibel (erfordert deaktivierte Sandbox).
- **Geschützte Inhalte:** DRM-geschützte Inhalte erscheinen schwarz (macOS-Sicherheit).
- **Erste Frames:** Die ersten 1–2 Frames nach Aktivierung zeigen ggf. den Fallback,
  bis der SCContentFilter asynchron erstellt wurde.
