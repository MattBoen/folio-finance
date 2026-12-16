import SwiftUI

/// The spending wheel: a slim ring of pill-shaped slices sized by what each category cost in total,
/// with a thin dark arc outside the part of a slice you excluded. Tap a slice to select it.
/// The app's Spending tab, Folio Desktop and every widget draw it from this one file.
struct SpendWheel: View {
    struct Slice: Identifiable { var id: String; var total: Double; var mine: Double; var color: Color }
    let slices: [Slice]
    var selected: String? = nil
    var centerTop: String = ""
    var centerBottom: [String] = []
    var onTap: ((String) -> Void)? = nil
    var animateIn = false
    /// Turn off to draw your own text in the middle (the app's Spending screen does).
    var showsCenter = true
    @State private var progress: Double = 1
    /// The slice under the pointer (iPad/Mac trackpad or mouse). Grows like the selected one.
    @State private var hovered: String?
    /// How much the focused slice grows. Same as the Mac page's hover.
    private static let pop = 1.075

    // the geometry, in a 220-unit drawing space: a 16-unit ring (slices are fully rounded, so inset by just under half of it), a gap, then the thin rim
    private static let R = 97.0, r = 81.0, R2 = 102.0, R3 = 106.0, ins = 7.5
    private static let mid = (R + r) / 2
    private struct Piece: Identifiable { var id: String; var s0: Double; var s1: Double; var color: Color; var excl: Double }

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height), k = side / 220, center = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            let pieces = layout(), focus = hovered ?? selected
            let anchor = UnitPoint(x: center.x / max(1, g.size.width), y: center.y / max(1, g.size.height))
            ZStack {
                ForEach(pieces) { p in
                    let dim = selected != nil && selected != p.id && hovered != p.id
                    ZStack {
                    Wedge(s0: p.s0, s1: p.s1, ro: (Self.R - Self.ins) * k, ri: (Self.r + Self.ins) * k, center: center, progress: progress)
                        .fill(p.color)
                        .overlay(Wedge(s0: p.s0, s1: p.s1, ro: (Self.R - Self.ins) * k, ri: (Self.r + Self.ins) * k, center: center, progress: progress)
                            .stroke(p.color, style: StrokeStyle(lineWidth: Self.ins * 2 * k, lineJoin: .round)))
                        .compositingGroup()
                        .opacity(dim ? 0.25 : 1)
                    if p.excl > 0.001 {
                        // the rim lines up with the slice's rounded ends, and covers the excluded share of it
                        let insA = Self.ins / Self.mid, v0 = p.s0 - insA, v1 = p.s1 + insA
                        let e1 = v0 + (v1 - v0) * p.excl
                        let rimMid = (Self.R2 + Self.R3) / 2, cap = (Self.R3 - Self.R2) / 2 / rimMid
                        RimArc(s0: v0 + cap, s1: max(v0 + cap + 0.001, e1 - cap), radius: rimMid * k, center: center, progress: progress)
                            .stroke(Color.primary, style: StrokeStyle(lineWidth: (Self.R3 - Self.R2) * k, lineCap: .round))
                            .opacity(dim ? 0.2 : 0.72)
                    }
                    }
                    // the focused slice (tapped, or under the pointer) grows outward from the middle of the wheel
                    .scaleEffect(focus == p.id ? Self.pop : 1, anchor: anchor)
                    .shadow(color: .black.opacity(focus == p.id ? 0.18 : 0), radius: 4, y: 2)
                    .zIndex(focus == p.id ? 1 : 0)
                }
                if showsCenter, !centerTop.isEmpty || selectedSlice != nil { centerText }
            }
            .animation(.smooth(duration: 0.3), value: selected)
            .animation(.spring(response: 0.38, dampingFraction: 0.62), value: focus)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let pt): let id = sliceAt(pt, center: center, k: k); if id != hovered { hovered = id }
                case .ended: hovered = nil
                }
            }
            .gesture(SpatialTapGesture().onEnded { v in
                guard let onTap, let id = sliceAt(v.location, center: center, k: k) else { return }
                onTap(id)
            }, including: onTap == nil ? .none : .all)   // no tap handler: leave taps to the tile around the wheel
        }
        .onAppear { if animateIn { progress = 0; withAnimation(.smooth(duration: 1.1).delay(0.1)) { progress = 1 } } }
    }

    /// The slice at a point on the wheel, or nil off the ring.
    private func sliceAt(_ pt: CGPoint, center: CGPoint, k: CGFloat) -> String? {
        let dx = pt.x - center.x, dy = pt.y - center.y, dist = (dx * dx + dy * dy).squareRoot()
        guard dist > (Self.r - 12) * k, dist < (Self.R3 + 8) * k else { return nil }
        var ang = atan2(dy, dx) + .pi / 2; if ang < 0 { ang += 2 * .pi }
        let sum = slices.reduce(0) { $0 + $1.total }; guard sum > 0 else { return nil }; var acc = 0.0
        // thin slices are hard to hit, so pick the slice whose middle is nearest the point (within a small tolerance)
        var best: (String, Double)? = nil
        for s in slices { let span = s.total / sum * 2 * .pi, mid = acc + span / 2; acc += span
            var d = abs(ang - mid); d = min(d, 2 * .pi - d); let reach = max(span / 2, 0.07); if d <= reach, best == nil || d < best!.1 { best = (s.id, d) } }
        return best?.0
    }

    private var selectedSlice: Slice? { slices.first { $0.id == selected } }
    private var centerText: some View {
        VStack(spacing: 1) {
            if let s = selectedSlice {
                Text(WF.money(s.mine)).font(.system(size: 24, weight: .bold)).minimumScaleFactor(0.6).lineLimit(1)
                Text(s.id).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Text(centerTop).font(.system(size: 24, weight: .bold)).minimumScaleFactor(0.6).lineLimit(1)
                ForEach(Array(centerBottom.enumerated()), id: \.offset) { i, l in Text(l).font(.system(size: i == 0 ? 11 : 9.5)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7) }
            }
        }.frame(width: 112).contentTransition(.numericText())
    }

    /// Same slicing as the Mac: a small gap between slices, and each slice inset a little so the rounded stroke fills it back out.
    private func layout() -> [Piece] {
        let sum = slices.reduce(0) { $0 + $1.total }; guard sum > 0 else { return [] }
        var ang = -Double.pi / 2; var out: [Piece] = []
        for s in slices {
            let span = s.total / sum * 2 * .pi; defer { ang += span }
            // a gap of about 4 units between slices once their rounded ends are counted
            let gapA = min(4.0 / Self.mid, span * 0.25)
            var s0 = ang + gapA / 2 + Self.ins / Self.mid, s1 = ang + span - gapA / 2 - Self.ins / Self.mid
            // a very small slice becomes a round dot, centered in its own share of the ring
            if s1 - s0 < 0.002 { let m = ang + span / 2; s0 = m - 0.001; s1 = m + 0.001 }
            out.append(Piece(id: s.id, s0: s0, s1: s1, color: s.color, excl: s.total > 0 ? min(1, max(0, (s.total - s.mine) / s.total)) : 0))
        }
        return out
    }
}

/// A ring segment from angle s0 to s1 that grows around the ring as `progress` goes 0 → 1.
private struct Wedge: Shape {
    var s0: Double, s1: Double, ro: CGFloat, ri: CGFloat, center: CGPoint, progress: Double
    var animatableData: Double { get { progress } set { progress = newValue } }
    func path(in rect: CGRect) -> Path {
        let end = min(s1, -Double.pi / 2 + progress * 2 * .pi)
        var p = Path(); guard end > s0 else { return p }
        func pt(_ rad: CGFloat, _ a: Double) -> CGPoint { CGPoint(x: center.x + rad * CGFloat(cos(a)), y: center.y + rad * CGFloat(sin(a))) }
        p.move(to: pt(ro, s0))
        p.addArc(center: center, radius: ro, startAngle: .radians(s0), endAngle: .radians(end), clockwise: false)
        p.addLine(to: pt(ri, end))
        p.addArc(center: center, radius: ri, startAngle: .radians(end), endAngle: .radians(s0), clockwise: true)
        p.closeSubpath()
        return p
    }
}

/// The thin dark arc outside a slice: just the centerline, stroked thick with round ends.
private struct RimArc: Shape {
    var s0: Double, s1: Double, radius: CGFloat, center: CGPoint, progress: Double
    var animatableData: Double { get { progress } set { progress = newValue } }
    func path(in rect: CGRect) -> Path {
        let end = min(s1, -Double.pi / 2 + progress * 2 * .pi)
        var p = Path(); guard end > s0 else { return p }
        p.addArc(center: center, radius: radius, startAngle: .radians(s0), endAngle: .radians(end), clockwise: false)
        return p
    }
}
