import UIKit
import simd

/// Turns scene points into screen points.
struct Projector {
    var view: simd_float4x4
    var size: CGSize
    var focal: Float

    init(camera: simd_float4x4, size: CGSize, verticalFieldOfView: Float) {
        view = camera.inverse
        self.size = size
        focal = Float(size.height) / 2 / tan(verticalFieldOfView * .pi / 360)
    }
    /// Screen position and distance in front of the camera. Nil when behind it.
    func point(_ p: SIMD3<Float>) -> (CGPoint, Float)? {
        let v = view * SIMD4(p, 1), depth = -v.z
        guard depth > 0.02 else { return nil }
        return (CGPoint(x: size.width / 2 + CGFloat(v.x / depth * focal), y: size.height / 2 - CGFloat(v.y / depth * focal)), depth)
    }
    func pixels(_ radius: Float, at depth: Float) -> CGFloat { CGFloat(radius / depth * focal) }
}

/// Orbits, names and the pointer, drawn over the 3D view so that they stay sharp at any zoom.
final class MapOverlay: UIView {
    struct Label { var id: String; var text: String; var point: CGPoint; var radius: CGFloat; var rank: Int; var color: UIColor }

    private var labels: [String: UILabel] = [:]
    private var lines: [String: (whole: CAShapeLayer, trail: CAShapeLayer)] = [:]
    private let pointer = CAShapeLayer()
    private let lineLayer = CALayer()
    /// The free part of the screen, where names may go.
    var insetTop: CGFloat = 0, insetBottom: CGFloat = 0
    /// Places inside it where names may not go.
    var reserved: [CGRect] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(lineLayer)
        pointer.fillColor = nil
        pointer.lineWidth = 2
        pointer.actions = ["path": NSNull(), "position": NSNull(), "strokeColor": NSNull()]
        layer.addSublayer(pointer)
    }
    required init?(coder: NSCoder) { nil }

    func drawOrbits(_ paths: [SpaceScene.Path], projector: Projector, hiddenBy bodies: [(id: String, point: CGPoint, radius: CGFloat, depth: Float)], selected: String, color: (String) -> UIColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let live = Set(paths.map(\.id))
        for (id, l) in lines where !live.contains(id) {
            l.whole.removeFromSuperlayer()
            l.trail.removeFromSuperlayer()
            lines[id] = nil
        }
        // Only large discs hide a line; dots don't.
        let covers = bodies.filter { $0.radius > 7 }
        let edge = CGRect(origin: .zero, size: projector.size).insetBy(dx: -600, dy: -600)
        for path in paths {
            let pair = lines[path.id] ?? {
                let p = (whole: CAShapeLayer(), trail: CAShapeLayer())
                for l in [p.whole, p.trail] { l.fillColor = nil; l.lineCap = .round; l.lineJoin = .round; lineLayer.addSublayer(l) }
                lines[path.id] = p
                return p
            }()
            let whole = CGMutablePath(), trail = CGMutablePath()
            var open = false
            let n = path.points.count, trailEnd = n / 3
            for i in 0...(path.closed ? n : n - 1) {
                guard let (q, depth) = projector.point(path.points[i % n]), edge.contains(q),
                      !covers.contains(where: { hypot(q.x - $0.point.x, q.y - $0.point.y) < $0.radius && (depth > $0.depth || $0.id == path.id) }) else { open = false; continue }
                if open { whole.addLine(to: q); if i <= trailEnd { trail.addLine(to: q) } } else { whole.move(to: q); if i <= trailEnd { trail.move(to: q) } }
                open = true
            }
            let isSelected = path.id == selected
            let c = color(path.id)
            pair.whole.path = whole
            pair.trail.path = trail
            pair.whole.strokeColor = c.withAlphaComponent(isSelected ? 0.55 : path.isFaint ? 0.07 : 0.22).cgColor
            pair.trail.strokeColor = c.withAlphaComponent(isSelected ? 0.95 : path.isFaint ? 0.16 : 0.42).cgColor
            pair.whole.lineWidth = isSelected ? 1.5 : 1
            pair.trail.lineWidth = isSelected ? 2 : 1.2
        }
        CATransaction.commit()
    }

    func drawLabels(_ wanted: [Label], selected: String) {
        var taken = reserved, shown: Set<String> = []
        let area = bounds.inset(by: UIEdgeInsets(top: insetTop, left: 4, bottom: insetBottom, right: 4))
        for l in wanted.sorted(by: { ($0.id == selected ? -1 : $0.rank, $0.id) < ($1.id == selected ? -1 : $1.rank, $1.id) }) {
            let view = labels[l.id] ?? make(l)
            let size = view.bounds.size
            var spot: CGRect?
            for place in 0..<3 {
                let r = switch place {
                case 0: CGRect(x: l.point.x + l.radius + 6, y: l.point.y - size.height / 2, width: size.width, height: size.height)
                case 1: CGRect(x: l.point.x - l.radius - 6 - size.width, y: l.point.y - size.height / 2, width: size.width, height: size.height)
                default: CGRect(x: l.point.x - size.width / 2, y: l.point.y + l.radius + 5, width: size.width, height: size.height)
                }
                if area.contains(r), !taken.contains(where: { $0.intersects(r.insetBy(dx: -3, dy: -1)) }) { spot = r; break }
            }
            guard let spot else { continue }
            taken.append(spot)
            shown.insert(l.id)
            // Whole points keep the letters crisp.
            view.center = CGPoint(x: spot.midX.rounded(), y: spot.midY.rounded())
            view.textColor = l.id == selected ? l.color : UIColor(hex: "#FFF6E8").withAlphaComponent(l.rank <= 1 ? 0.95 : 0.75)
            view.isHidden = false
        }
        for (id, v) in labels where !shown.contains(id) { v.isHidden = true }
    }

    private func make(_ l: Label) -> UILabel {
        let v = UILabel()
        let base = UIFont.preferredFont(forTextStyle: l.rank <= 1 ? .subheadline : .footnote)
        v.font = .systemFont(ofSize: min(base.pointSize, 24), weight: l.rank <= 1 ? .semibold : .medium)
        v.text = l.text
        v.sizeToFit()
        // A dark edge keeps names readable over bright worlds.
        v.layer.shadowColor = UIColor.black.cgColor
        v.layer.shadowOpacity = 1
        v.layer.shadowRadius = 2.5
        v.layer.shadowOffset = .zero
        v.isAccessibilityElement = false
        addSubview(v)
        labels[l.id] = v
        return v
    }
    /// Changes a name that is already showing, such as one with a distance that counts down.
    func setText(_ text: String, for id: String) {
        guard let v = labels[id], v.text != text else { return }
        v.text = text
        v.sizeToFit()
    }
    func resetLabels() { labels.values.forEach { $0.removeFromSuperview() }; labels = [:] }

    private let pins = CAShapeLayer(), chosenPin = CAShapeLayer()
    func drawPins(_ points: [(CGPoint, Bool)], color: UIColor) {
        if pins.superlayer == nil { for l in [pins, chosenPin] { l.actions = ["path": NSNull()]; layer.insertSublayer(l, at: 0) } }
        for (l, chosen) in [(pins, false), (chosenPin, true)] {
            let path = CGMutablePath(), r: CGFloat = chosen ? 4.5 : 3
            for (p, c) in points where c == chosen { path.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
            l.path = path
            l.fillColor = chosen ? color.cgColor : UIColor.white.withAlphaComponent(0.9).cgColor
            l.strokeColor = UIColor.black.withAlphaComponent(0.6).cgColor
            l.lineWidth = 1
        }
    }

    /// The ring that shows what "this" means. It closes in while someone holds their finger down.
    func drawPointer(at p: CGPoint?, radius: CGFloat, color: UIColor, isHeld: Bool) {
        guard let p else { pointer.path = nil; return }
        let r = max(radius + 7, 15) + (isHeld ? 0 : 3)
        pointer.lineWidth = isHeld ? 3.5 : 1.75
        pointer.strokeColor = color.cgColor
        pointer.path = CGPath(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2), transform: nil)
    }
}
