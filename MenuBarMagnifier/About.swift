import AboutKit
import Foundation

extension AboutConfiguration {
    /// Contents of the “About MenuBarMagnifier” window (AboutKit).
    static let app = AboutConfiguration(
        tagline: "A magnifying loupe in the menu bar – copy the magnified area or the color of a pixel.",
        links: [
            .sourceCode(URL(string: "https://github.com/dirkclemens/MenuBarMagnifier")!),
            .website(URL(string: "https://www.adcore.de/public/MenuBarMagnifier/landing.html")!),
            .feedback(URL(string: "https://github.com/dirkclemens/MenuBarMagnifier/issues")!)
        ],
        license: "PolyForm Noncommercial 1.0.0",
        publisher: "adcore.de",
        copyright: "© 2026 Dirk Clemens"
    )
}
