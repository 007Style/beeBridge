import AppKit

// MARK: - StatusIconRenderer

/// Generates an NSImage of a bee icon with a colored status dot overlay.
enum StatusIconRenderer {

    /// Returns a 22×22 NSImage — a simple bee glyph with a colored dot at bottom-right.
    static func makeIcon(for color: StatusColor) -> NSImage {
        let size = NSSize(width: 22, height: 22)
        let image = NSImage(size: size, flipped: false) { rect in
            // Draw bee body using an SF Symbol as a placeholder (honeybee)
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            if let bee = NSImage(systemSymbolName: "hare.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                bee.draw(in: CGRect(x: 2, y: 4, width: 14, height: 14))
            }

            // Draw colored status dot (8×8) at bottom-right
            let dotRect = CGRect(x: 13, y: 1, width: 8, height: 8)
            let dotColor: NSColor = {
                switch color {
                case .red:    return NSColor.systemRed
                case .yellow: return NSColor.systemYellow
                case .green:  return NSColor.systemGreen
                }
            }()
            dotColor.setFill()
            NSBezierPath(ovalIn: dotRect).fill()

            // Dot border
            NSColor.white.withAlphaComponent(0.8).setStroke()
            let borderPath = NSBezierPath(ovalIn: dotRect.insetBy(dx: 0.5, dy: 0.5))
            borderPath.lineWidth = 0.5
            borderPath.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }
}
