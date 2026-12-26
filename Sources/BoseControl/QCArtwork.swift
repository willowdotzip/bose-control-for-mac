import AppKit

/// Monochrome templates let AppKit supply the menu bar tint and SwiftUI
/// use the same shapes for battery levels, including the low-charge colour.
enum QCArtwork {
    static let left = template(width: 11, height: 14) { bud($0) }
    static let right = template(width: 11, height: 14) { bud($0, mirroredAt: 11) }
    static let pair = template(width: 24, height: 16) { context in
        context.translateBy(x: 0, y: 1)
        bud(context)
        bud(context, mirroredAt: 24)
    }

    static let chargingCase = template(width: 14, height: 14) { context in
        let shell = CGRect(x: 0, y: 1, width: 14, height: 12)
        context.addPath(CGPath(roundedRect: shell, cornerWidth: 4.5, cornerHeight: 4.5, transform: nil))
        context.fillPath()
        context.clear(CGRect(x: 0, y: 5, width: 14, height: 1.3))
        context.setBlendMode(.clear)
        context.fillEllipse(in: CGRect(x: 6, y: 8, width: 2, height: 2))
    }

    private static func template(width: CGFloat, height: CGFloat, draw: @escaping (CGContext) -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            draw(context)
            return true
        }
        image.isTemplate = true
        return image
    }

    // The two sides share a single silhouette. Leave the stability band
    // and silicone tip separated by negative space even at menu bar size.
    private static func bud(_ context: CGContext, mirroredAt width: CGFloat? = nil) {
        context.saveGState()
        defer { context.restoreGState() }
        if let width {
            context.translateBy(x: width, y: 0)
            context.scaleBy(x: -1, y: 1)
        }
        context.move(to: CGPoint(x: 1.8, y: 1.5))
        context.addCurve(to: CGPoint(x: 8.3, y: 1.8), control1: CGPoint(x: 3.6, y: -0.6), control2: CGPoint(x: 6.8, y: -0.4))
        context.addCurve(to: CGPoint(x: 6.6, y: 9.1), control1: CGPoint(x: 10.1, y: 4.5), control2: CGPoint(x: 7, y: 6))
        context.addLine(to: CGPoint(x: 6.1, y: 11.6))
        context.addCurve(to: CGPoint(x: 0.9, y: 11.6), control1: CGPoint(x: 5.6, y: 14.7), control2: CGPoint(x: 1.2, y: 14.7))
        context.addCurve(to: CGPoint(x: 1.8, y: 1.5), control1: CGPoint(x: 0.4, y: 8.1), control2: CGPoint(x: -1, y: 4.7))
        context.fillPath()

        context.move(to: CGPoint(x: 9.9, y: 6.2))
        context.addCurve(to: CGPoint(x: 7.8, y: 10.4), control1: CGPoint(x: 12.1, y: 7.5), control2: CGPoint(x: 10.2, y: 11.5))
        context.addQuadCurve(to: CGPoint(x: 9.9, y: 6.2), control: CGPoint(x: 8, y: 8.1))
        context.fillPath()

        context.setBlendMode(.clear)
        context.setLineCap(.round)
        context.setLineWidth(1.3)
        context.move(to: CGPoint(x: 2, y: 5.5))
        context.addQuadCurve(to: CGPoint(x: 5.8, y: 2.1), control: CGPoint(x: 2.1, y: 1.8))
        context.strokePath()
        context.fillEllipse(in: CGRect(x: 2.6, y: 10.4, width: 1.7, height: 1.7))
    }
}
