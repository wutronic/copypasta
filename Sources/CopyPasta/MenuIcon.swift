import AppKit

/// Menu bar version of the app logo: a rounded square with the "C" cut out.
/// It is a template image, so macOS tints it for light and dark menu bars.
enum MenuIcon {
    static let image: NSImage = make(size: 18)

    static func make(size: CGFloat) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let s = size / 400   // coordinates below are measured on the 400 px logo
            ctx.scaleBy(x: s, y: s)

            // Squircle
            ctx.addPath(CGPath(roundedRect: CGRect(x: 14, y: 14, width: 372, height: 372),
                               cornerWidth: 96, cornerHeight: 96, transform: nil))
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()

            // "C": cut the outer shape out, then fill the inside back in (open on the right)
            ctx.setBlendMode(.clear)
            ctx.addPath(roundedRect(CGRect(x: 92, y: 88, width: 210, height: 222), left: 80, right: 22))
            ctx.fillPath()
            ctx.setBlendMode(.normal)
            ctx.addPath(roundedRect(CGRect(x: 158, y: 152, width: 160, height: 94), left: 22, right: 0))
            ctx.fillPath()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "CopyPasta"
        return img
    }

    /// Rect with one corner radius for the left corners and another for the right corners.
    private static func roundedRect(_ r: CGRect, left: CGFloat, right: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.minX + left, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: right)
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: right)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: left)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: left)
        p.closeSubpath()
        return p
    }
}
