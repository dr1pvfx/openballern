import CoreGraphics

/// A forward-leaning b with a crank and two speed lines. The app icon and
/// SwiftUI wordmark and kit decal draw this same master in top-left coordinates.
enum BallernMark {
    static func draw(in context: CGContext, side: CGFloat, monochrome: Bool = false) {
        context.saveGState()
        defer { context.restoreGState() }
        context.scaleBy(x: side / 64, y: side / 64)
        let white = CGColor(gray: 1, alpha: 1)
        context.setFillColor(white)
        func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, slant: CGFloat) {
            context.move(to: .init(x:x + slant, y:y))
            context.addLine(to: .init(x:x + width + slant, y:y))
            context.addLine(to: .init(x:x + width, y:y + height))
            context.addLine(to: .init(x:x, y:y + height))
            context.closePath()
            context.fillPath()
        }
        bar(6, 18, 12, 4, slant: 1)
        bar(0, 27, 16, 5, slant: 1.3)

        context.setFillColor(monochrome ? white : CGColor(red:1, green:0.38, blue:0.12, alpha:1))
        context.move(to: .init(x:26.6, y:4))
        context.addLine(to: .init(x:38.6, y:4))
        context.addLine(to: .init(x:32.4, y:28))
        context.addLine(to: .init(x:25, y:35))
        context.addLine(to: .init(x:18.6, y:35))
        context.closePath()
        context.fillPath()
        context.addEllipse(in: CGRect(x:18, y:20, width:40, height:40))
        context.addEllipse(in: CGRect(x:28.2, y:30.2, width:19.6, height:19.6))
        context.drawPath(using:.eoFill)

        context.setFillColor(white)
        context.fillEllipse(in: CGRect(x:34.5, y:36.5, width:7, height:7))
        context.setStrokeColor(white)
        context.setLineWidth(2.4)
        context.setLineCap(.round)
        context.move(to: .init(x:38, y:40))
        context.addLine(to: .init(x:41.5, y:34.5))
        context.addLine(to: .init(x:44, y:34.5))
        context.strokePath()
    }
}
