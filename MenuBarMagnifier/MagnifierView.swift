import Cocoa

/// Draws the circular magnifier lens with crosshair, border ring, and drop shadow.
///
/// The view does **not** perform screen capture itself. Instead, it draws
/// whatever image is stored in `cachedCaptureImage`, which is set externally
/// by `MagnifierController` after each async ScreenCaptureKit capture.
final class MagnifierView: NSView {

    // MARK: - Configuration

    /// Radius (in points) of the screen area captured around the cursor.
    /// A smaller value produces stronger magnification.
    /// Zoom factor ≈ `MagnifierWindow.diameter / (captureRadius * 2)`.
    let captureRadius: CGFloat    = 27

    /// Width of the white border ring surrounding the lens.
    private let borderWidth: CGFloat      = 3.5

    /// Length of each crosshair arm measured from the gap to the tip.
    private let crosshairLength: CGFloat  = 16

    /// Gap between the center point and the start of each crosshair arm.
    private let crosshairGap: CGFloat     = 5

    // MARK: - State

    /// The most recently captured image at original (un-zoomed) resolution.
    /// Used by `MagnifierController.copyToClipboard()` on deactivation.
    private(set) var lastCapturedImage: NSImage?

    /// Cached CGImage delivered by the async capture pipeline.
    /// Setting this automatically triggers a redraw via `needsDisplay`.
    var cachedCaptureImage: CGImage? {
        didSet { needsDisplay = true }
    }

    // MARK: - NSView Overrides

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Clear background (fully transparent)
        ctx.clear(bounds)

        // 2. Draw drop shadow beneath the border ring (before clipping)
        drawDropShadow(in: ctx)

        // 3. Clip to a circle and draw the captured screen content
        ctx.saveGState()
        let innerBounds = bounds.insetBy(dx: borderWidth, dy: borderWidth)
        ctx.addEllipse(in: innerBounds)
        ctx.clip()

        if let cgImage = cachedCaptureImage {
            // Store the image for clipboard export (at original capture resolution)
            lastCapturedImage = NSImage(
                cgImage: cgImage,
                size: NSSize(width: captureRadius * 2, height: captureRadius * 2)
            )

            // Draw the captured image scaled to fill the lens.
            // NSView's CGContext and ctx.draw() share the same bottom-left
            // coordinate origin, so no manual flip is needed.
            ctx.draw(cgImage, in: bounds)

        } else {
            // Fallback: dark circle shown while the first capture is still loading
            NSColor(white: 0.15, alpha: 0.9).setFill()
            NSBezierPath(ovalIn: innerBounds).fill()

            // Centered hint text
            let attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: NSColor.white.withAlphaComponent(0.7),
                .font: NSFont.systemFont(ofSize: 9, weight: .medium)
            ]
            let str = String(localized: "No Access") as NSString
            let strSize = str.size(withAttributes: attrs)
            let strRect = CGRect(
                x: bounds.midX - strSize.width / 2,
                y: bounds.midY - strSize.height / 2,
                width: strSize.width,
                height: strSize.height
            )
            str.draw(in: strRect, withAttributes: attrs)
        }

        ctx.restoreGState()  // Remove circular clip

        // 4. White border ring on top of the captured content
        drawBorderRing(in: ctx)

        // 5. Crosshair overlay
        drawCrosshair(in: ctx)
    }

    // MARK: - Color Extraction

    /// RGBA color components in 0.0–1.0 range.
    struct PixelColor {
        let r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat
    }

    /// Reads the color of the center pixel from `cachedCaptureImage`.
    /// Returns `nil` if no capture is available.
    func centerPixelColor() -> PixelColor? {
        guard let cgImage = cachedCaptureImage else { return nil }

        let w = cgImage.width
        let h = cgImage.height
        let cx = w / 2
        let cy = h / 2

        // Render the center pixel into a 1×1 RGBA bitmap
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx = CGContext(
            data: nil, width: 1, height: 1,
            bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo.rawValue
        ) else { return nil }

        // Draw only the center pixel into the 1×1 context
        ctx.draw(cgImage, in: CGRect(x: -cx, y: -cy, width: w, height: h))

        guard let data = ctx.data else { return nil }
        let ptr = data.bindMemory(to: UInt8.self, capacity: 4)

        // Un-premultiply alpha to get true RGB values
        let a = CGFloat(ptr[3]) / 255.0
        guard a > 0 else { return PixelColor(r: 0, g: 0, b: 0, a: 0) }
        let r = CGFloat(ptr[0]) / 255.0 / a
        let g = CGFloat(ptr[1]) / 255.0 / a
        let b = CGFloat(ptr[2]) / 255.0 / a
        return PixelColor(r: min(r, 1), g: min(g, 1), b: min(b, 1), a: a)
    }

    // MARK: - Drawing Helpers

    /// Draws a soft drop shadow beneath the lens border.
    ///
    /// Technique: fill a white ellipse with shadow enabled, then erase the
    /// white fill using `.clear` blend mode — only the shadow remains.
    private func drawDropShadow(in ctx: CGContext) {
        ctx.saveGState()
        let shadowColor = NSColor.black.withAlphaComponent(0.45).cgColor
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 8, color: shadowColor)

        // Draw filled ellipse so CoreGraphics generates a shadow
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: bounds.insetBy(dx: borderWidth / 2, dy: borderWidth / 2))
        ctx.restoreGState()

        // Erase the white fill — we only want the shadow underneath
        ctx.setBlendMode(.clear)
        ctx.fillEllipse(in: bounds.insetBy(dx: borderWidth / 2, dy: borderWidth / 2))
        ctx.setBlendMode(.normal)
    }

    /// Draws a two-layer border ring: dark outer stroke for contrast,
    /// white inner stroke as the main visible border.
    private func drawBorderRing(in ctx: CGContext) {
        let ringRect = bounds.insetBy(dx: borderWidth / 2, dy: borderWidth / 2)

        // Dark outer ring for contrast against light backgrounds
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.25).cgColor)
        ctx.setLineWidth(borderWidth + 1.5)
        ctx.addEllipse(in: ringRect)
        ctx.strokePath()

        // White main border ring
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(borderWidth)
        ctx.addEllipse(in: ringRect)
        ctx.strokePath()
    }

    /// Draws a crosshair with a gap in the center and a small center dot.
    /// A subtle shadow makes the crosshair visible on both light and dark content.
    private func drawCrosshair(in ctx: CGContext) {
        let cx = bounds.midX
        let cy = bounds.midY

        ctx.saveGState()
        // Subtle shadow so the white crosshair is visible on bright backgrounds
        ctx.setShadow(offset: .zero, blur: 2.5,
                      color: NSColor.black.withAlphaComponent(0.6).cgColor)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.2)
        ctx.setLineCap(.round)

        // Horizontal arms (left and right of center gap)
        ctx.move(to: CGPoint(x: cx - crosshairLength, y: cy))
        ctx.addLine(to: CGPoint(x: cx - crosshairGap,   y: cy))
        ctx.move(to: CGPoint(x: cx + crosshairGap,   y: cy))
        ctx.addLine(to: CGPoint(x: cx + crosshairLength, y: cy))

        // Vertical arms (below and above center gap)
        ctx.move(to: CGPoint(x: cx, y: cy - crosshairLength))
        ctx.addLine(to: CGPoint(x: cx, y: cy - crosshairGap))
        ctx.move(to: CGPoint(x: cx, y: cy + crosshairGap))
        ctx.addLine(to: CGPoint(x: cx, y: cy + crosshairLength))

        ctx.strokePath()

        // Small center dot
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - 1.5, y: cy - 1.5, width: 3, height: 3))

        ctx.restoreGState()
    }
}
