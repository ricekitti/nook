import SwiftUI

/// Island silhouette: flush with the top edge, concave "ears" that flare into the
/// menu bar at the top corners, convex rounded corners at the bottom.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    /// Dynamic Island style: a free-standing rounded pill with no flared ears.
    var pill = false

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        if pill {
            let rad = max(0, min(bottomRadius, h / 2, w / 2))
            // a full capsule draws cleanly only with circular corners
            return Path(roundedRect: r, cornerRadius: rad, style: rad >= min(h, w) / 2 - 0.5 ? .circular : .continuous)
        }
        let tr = max(0, min(topRadius, w / 4))
        let br = max(0, min(bottomRadius, (w - 2 * tr) / 2, h - tr))
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + tr, y: r.minY + tr), control: CGPoint(x: r.minX + tr, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + tr, y: r.maxY - br))
        p.addQuadCurve(to: CGPoint(x: r.minX + tr + br, y: r.maxY), control: CGPoint(x: r.minX + tr, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - tr - br, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - tr, y: r.maxY - br), control: CGPoint(x: r.maxX - tr, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - tr, y: r.minY + tr))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - tr, y: r.minY))
        p.closeSubpath()
        return p
    }
}
