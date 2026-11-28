// Folio video maker: turns simulator recordings into vertical TikTok / Reels videos.
//
// Two looks:
//   "ad"     – Apple-launch style: black, a realistic iPhone that turns in, light sweep, close-up pushes, word cards, end card.
//   "native" – looks like a creator's own screen recording: full-height screen on a soft wash, TikTok-style text labels.
//
// Usage: swiftc -O makead.swift -o makead && ./makead spec.json [name-prefix]
// The spec lists sources (recordings), the icon, the output folder and the segments. See marketing/week1.json.
import AVFoundation
import AppKit
import QuartzCore

struct Focus: Decodable { let x: Double; let y: Double; let scale: Double; let from: Double?; let to: Double? }
struct SegSpec: Decodable {
    let type: String            // card | clip | still | end
    let lines: [String]?        // card lines / end card lines
    let size: Double?           // card font size
    let dur: Double?
    let src: String?
    let a: Double?; let b: Double?   // clip range in the source, seconds
    let at: Double?             // still: source time to freeze
    let caption: String?
    let focus: Focus?
}
struct VideoSpec: Decodable { let name: String; let style: String; let intro: Bool?; let segments: [SegSpec] }
struct Spec: Decodable { let sources: [String: String]; let icon: String; let outDir: String; let videos: [VideoSpec] }

let spec = try! JSONDecoder().decode(Spec.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let only = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil
let icon = NSImage(contentsOfFile: spec.icon)!
let W: CGFloat = 1080, H: CGFloat = 1920
let begin = AVCoreAnimationBeginTimeAtZero
let easeOut = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
let easeInOut = CAMediaTimingFunction(controlPoints: 0.65, 0, 0.35, 1)
func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }

func anim(_ key: String, _ values: [Any], _ times: [Double], start: Double, dur: Double, timing: CAMediaTimingFunction? = nil) -> CAKeyframeAnimation {
    let a = CAKeyframeAnimation(keyPath: key)
    a.values = values
    a.keyTimes = times.map { NSNumber(value: $0) }
    a.beginTime = start <= 0 ? begin : start
    a.duration = dur
    a.isRemovedOnCompletion = false
    a.fillMode = .both
    if let timing { a.timingFunctions = Array(repeating: timing, count: max(values.count - 1, 1)) }
    return a
}
/// Shows a layer only between start and start+dur (fades in/out quickly), and hides it outside that window.
func window(_ l: CALayer, start: Double, dur: Double, fade: Double = 0.12) {
    let f = min(fade / dur, 0.3)
    l.opacity = 0
    l.add(anim("opacity", [0, 0, 1, 1, 0, 0], [0, 0.0001, f, 1 - f, 0.9999, 1], start: start, dur: dur), forKey: "window")
}

/// Text drawn into a bitmap (text layers don't render in video export).
func textImage(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, width: CGFloat, pill: NSColor? = nil) -> (CGImage, CGSize) {
    let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineSpacing = -size * 0.06
    let str = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: para, .kern: -size * 0.015])
    let padX: CGFloat = pill == nil ? 0 : size * 0.55, padY: CGFloat = pill == nil ? 0 : size * 0.32
    let b = str.boundingRect(with: NSSize(width: width - padX * 2, height: 2000), options: [.usesLineFragmentOrigin])
    let w = pill == nil ? width : ceil(b.width) + padX * 2, h = ceil(b.height) + padY * 2 + 8
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w), pixelsHigh: Int(h), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: w, height: h)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    if let pill {
        pill.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: w, height: h), xRadius: size * 0.42, yRadius: size * 0.42).fill()
    }
    str.draw(with: NSRect(x: padX, y: padY + 4, width: w - padX * 2, height: ceil(b.height)), options: [.usesLineFragmentOrigin])
    NSGraphicsContext.restoreGraphicsState()
    return (rep.cgImage!, CGSize(width: w, height: h))
}
func textLayer(_ s: String, size: CGFloat, weight: NSFont.Weight = .bold, color: NSColor = .white, centerY: CGFloat, pill: NSColor? = nil, width: CGFloat = W - 120) -> CALayer {
    let (img, sz) = textImage(s, size: size, weight: weight, color: color, width: width, pill: pill)
    let l = CALayer()
    l.contents = img
    l.frame = CGRect(x: (W - sz.width) / 2, y: centerY - sz.height / 2, width: sz.width, height: sz.height)
    if pill != nil { l.shadowColor = NSColor.black.cgColor; l.shadowOpacity = 0.18; l.shadowRadius = 12; l.shadowOffset = CGSize(width: 0, height: 4) }
    return l
}

func metal(_ frame: CGRect, radius: CGFloat) -> CALayer {
    // Natural titanium: cool greys with a bright edge, like iPhone 15 Pro.
    let g = CAGradientLayer()
    g.frame = frame
    g.colors = [NSColor(white: 0.78, alpha: 1), NSColor(white: 0.46, alpha: 1), NSColor(white: 0.68, alpha: 1), NSColor(white: 0.36, alpha: 1), NSColor(white: 0.62, alpha: 1)].map(\.cgColor)
    g.locations = [0, 0.25, 0.5, 0.75, 1]
    g.startPoint = CGPoint(x: 0, y: 0); g.endPoint = CGPoint(x: 1, y: 1)
    g.cornerRadius = radius
    return g
}

func render(_ v: VideoSpec) {
    let out = URL(fileURLWithPath: spec.outDir).appendingPathComponent(v.name + ".mp4")
    try? FileManager.default.removeItem(at: out)
    var assets: [String: AVURLAsset] = [:]
    func asset(_ k: String) -> AVURLAsset { if let a = assets[k] { return a }; let a = AVURLAsset(url: URL(fileURLWithPath: spec.sources[k]!)); assets[k] = a; return a }

    let comp = AVMutableComposition()
    let track = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
    let filler = asset(spec.sources.keys.sorted().first!).tracks(withMediaType: .video)[0]
    let natural = filler.naturalSize

    struct Placed { let s: SegSpec; let start: Double; let dur: Double }
    var placed: [Placed] = []
    var cursor = 0.0
    for s in v.segments {
        switch s.type {
        case "clip":
            let src = asset(s.src!).tracks(withMediaType: .video)[0]
            try! track.insertTimeRange(CMTimeRange(start: t(s.a!), end: t(s.b!)), of: src, at: t(cursor))
            placed.append(Placed(s: s, start: cursor, dur: s.b! - s.a!)); cursor += s.b! - s.a!
        case "still":
            let src = asset(s.src!).tracks(withMediaType: .video)[0]
            let frame = CMTimeRange(start: t(s.at!), duration: CMTime(value: 1, timescale: 30))
            try! track.insertTimeRange(frame, of: src, at: t(cursor))
            track.scaleTimeRange(CMTimeRange(start: t(cursor), duration: frame.duration), toDuration: t(s.dur!))
            placed.append(Placed(s: s, start: cursor, dur: s.dur!)); cursor += s.dur!
        default:
            try! track.insertTimeRange(CMTimeRange(start: t(0.3), duration: t(s.dur!)), of: filler, at: t(cursor))
            placed.append(Placed(s: s, start: cursor, dur: s.dur!)); cursor += s.dur!
        }
    }
    let total = cursor

    let vc = AVMutableVideoComposition()
    vc.renderSize = CGSize(width: W, height: H)
    vc.frameDuration = CMTime(value: 1, timescale: 30)
    let ins = AVMutableVideoCompositionInstruction()
    // Use the edit's real length: rounding in the cut points can make it differ slightly from the sum.
    ins.timeRange = CMTimeRange(start: .zero, duration: comp.duration)
    let li = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
    li.setTransform(CGAffineTransform(scaleX: W / natural.width, y: H / natural.height), at: .zero)
    ins.layerInstructions = [li]
    vc.instructions = [ins]

    let parent = CALayer(); parent.frame = CGRect(x: 0, y: 0, width: W, height: H); parent.isGeometryFlipped = true
    let videoLayer = CALayer()
    let ad = v.style == "ad"

    // ── Stage: the screen and what holds it ──
    let camera = CALayer(); camera.frame = parent.bounds          // close-up pushes
    let device = CALayer(); device.frame = parent.bounds          // 3D turn-in
    var screenRect: CGRect
    if ad {
        parent.backgroundColor = NSColor.black.cgColor
        let glow = CAGradientLayer()
        glow.type = .radial
        glow.colors = [NSColor(red: 0.32, green: 0.38, blue: 0.98, alpha: 0.50).cgColor, NSColor(red: 0.50, green: 0.32, blue: 0.90, alpha: 0.16).cgColor, NSColor.clear.cgColor]
        glow.locations = [0, 0.45, 1]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5); glow.endPoint = CGPoint(x: 1, y: 1)
        glow.frame = CGRect(x: -320, y: 280, width: W + 640, height: 1700)
        parent.addSublayer(glow)
        if let first = placed.first(where: { $0.s.type == "clip" || $0.s.type == "still" }) {
            glow.add(anim("opacity", [0, 0, 1], [0, 0.0001, 1], start: begin + first.start, dur: 1.0), forKey: "in")
        }

        let screenH: CGFloat = 1440
        let screenW = screenH * natural.width / natural.height
        screenRect = CGRect(x: (W - screenW) / 2, y: 390, width: screenW, height: screenH)
        let r = screenW * 0.137
        let frameRect = screenRect.insetBy(dx: -24, dy: -24)
        // floor shadow
        let shadow = CALayer()
        shadow.frame = frameRect
        shadow.cornerRadius = r + 24
        shadow.backgroundColor = NSColor.black.cgColor
        shadow.shadowColor = NSColor.black.cgColor; shadow.shadowOpacity = 0.9; shadow.shadowRadius = 50; shadow.shadowOffset = CGSize(width: 0, height: 40)
        device.addSublayer(shadow)
        // side buttons (behind the frame, peeking out)
        for (x, y, h) in [(frameRect.minX - 7, frameRect.minY + 230, 70.0), (frameRect.minX - 7, frameRect.minY + 350, 120.0), (frameRect.minX - 7, frameRect.minY + 500, 120.0), (frameRect.maxX - 3, frameRect.minY + 400, 190.0)] {
            device.addSublayer(metal(CGRect(x: x, y: y, width: 10, height: CGFloat(h)), radius: 4))
        }
        // titanium band, black bezel, then the screen
        device.addSublayer(metal(frameRect, radius: r + 24))
        let inner = CALayer()
        inner.frame = screenRect.insetBy(dx: -15, dy: -15)
        inner.cornerRadius = r + 15
        inner.backgroundColor = NSColor(white: 0.02, alpha: 1).cgColor
        device.addSublayer(inner)
        videoLayer.frame = screenRect
        videoLayer.cornerRadius = r
        videoLayer.masksToBounds = true
        device.addSublayer(videoLayer)
        // glass: a soft diagonal glare that sweeps across once when the phone turns in
        let glass = CALayer(); glass.frame = screenRect; glass.cornerRadius = r; glass.masksToBounds = true
        let glare = CAGradientLayer()
        glare.colors = [NSColor(white: 1, alpha: 0).cgColor, NSColor(white: 1, alpha: 0.28).cgColor, NSColor(white: 1, alpha: 0).cgColor]
        glare.locations = [0.35, 0.5, 0.65]
        glare.startPoint = CGPoint(x: 0, y: 0); glare.endPoint = CGPoint(x: 1, y: 1)
        glare.frame = CGRect(x: -screenW * 1.5, y: -screenH * 0.2, width: screenW * 1.4, height: screenH * 1.4)
        glass.addSublayer(glare)
        let still = CAGradientLayer()   // faint permanent reflection
        still.colors = [NSColor(white: 1, alpha: 0.07).cgColor, NSColor(white: 1, alpha: 0).cgColor]
        still.startPoint = CGPoint(x: 0, y: 0); still.endPoint = CGPoint(x: 0.6, y: 0.5)
        still.frame = glass.bounds
        glass.addSublayer(still)
        device.addSublayer(glass)

        if v.intro ?? true, let first = placed.first(where: { $0.s.type == "clip" || $0.s.type == "still" }) {
            let s = begin + first.start
            var p = CATransform3DIdentity; p.m34 = -1.0 / 2200
            let turned = CATransform3DRotate(CATransform3DRotate(CATransform3DTranslate(p, 0, 260, -200), -0.62, 0, 1, 0), 0.16, 1, 0, 0)
            device.add(anim("transform", [NSValue(caTransform3D: turned), NSValue(caTransform3D: p)], [0, 1], start: s, dur: 1.1, timing: easeOut), forKey: "turn")
            device.add(anim("opacity", [0, 0, 1], [0, 0.0001, 1], start: s, dur: 0.3), forKey: "fade")
            glare.add(anim("transform.translation.x", [0, screenW * 3.2], [0, 1], start: s + 0.35, dur: 1.3, timing: easeInOut), forKey: "sweep")
        }
    } else {
        // Native: a soft lavender wash like the app's own background, the screen full height.
        let bg = CAGradientLayer()
        bg.frame = parent.bounds
        bg.colors = [NSColor(red: 0.80, green: 0.84, blue: 0.98, alpha: 1), NSColor(red: 0.89, green: 0.84, blue: 0.97, alpha: 1), NSColor(red: 0.84, green: 0.93, blue: 0.97, alpha: 1)].map(\.cgColor)
        bg.startPoint = CGPoint(x: 0, y: 0); bg.endPoint = CGPoint(x: 1, y: 1)
        parent.addSublayer(bg)
        let screenH = H
        let screenW = screenH * natural.width / natural.height
        screenRect = CGRect(x: (W - screenW) / 2, y: 0, width: screenW, height: screenH)
        videoLayer.frame = screenRect
        device.addSublayer(videoLayer)
    }
    camera.addSublayer(device)
    parent.addSublayer(camera)
    if ad {
        // A soft black band behind captions, so words stay readable when a close-up pushes the screen up under them.
        let band = CAGradientLayer()
        band.frame = CGRect(x: 0, y: 0, width: W, height: 470)
        band.colors = [NSColor(white: 0, alpha: 0.92).cgColor, NSColor(white: 0, alpha: 0.75).cgColor, NSColor(white: 0, alpha: 0).cgColor]
        band.locations = [0, 0.6, 1]
        band.startPoint = CGPoint(x: 0.5, y: 0); band.endPoint = CGPoint(x: 0.5, y: 1)
        parent.addSublayer(band)
    }

    // Close-up pushes: zoom the camera onto a point of the screen, then ease back out.
    var camKeys: [(Double, CATransform3D)] = [(0, CATransform3DIdentity)]
    for p in placed {
        guard let f = p.s.focus else { continue }
        let P = CGPoint(x: screenRect.minX + screenRect.width * f.x, y: screenRect.minY + screenRect.height * f.y)
        let C = CGPoint(x: W / 2, y: H / 2)
        let Q = CGPoint(x: W / 2, y: ad ? 1040 : 960)     // where the point should land
        let s = CGFloat(f.scale)
        let tx = Q.x - C.x - s * (P.x - C.x), ty = Q.y - C.y - s * (P.y - C.y)
        let zoomed = CATransform3DConcat(CATransform3DMakeScale(s, s, 1), CATransform3DMakeTranslation(tx, ty, 0))
        let from = f.from ?? 0.15, to = f.to ?? 0.85
        let a = p.start + p.dur * from, b = p.start + p.dur * to
        // Held for the whole segment when from = 0 / to = 1 (loops), otherwise ease in and back out.
        if from <= 0.001 { camKeys.append((p.start + 0.0005, zoomed)) } else { camKeys.append((p.start + 0.001, CATransform3DIdentity)); camKeys.append((a, zoomed)) }
        if to >= 0.999 { camKeys.append((p.start + p.dur - 0.0005, zoomed)) } else { camKeys.append((b, zoomed)); camKeys.append((min(b + 0.45, p.start + p.dur - 0.001), CATransform3DIdentity)) }
    }
    camKeys.sort { $0.0 < $1.0 }
    if camKeys.count > 1, camKeys[1].0 <= 0.001 { camKeys.removeFirst(); camKeys[0].0 = 0 }
    camKeys.append((total, camKeys.last!.1))
    camera.add(anim("transform", camKeys.map { NSValue(caTransform3D: $0.1) }, camKeys.map { $0.0 / total }, start: 0, dur: total, timing: easeInOut), forKey: "focus")

    // ── Words ──
    for p in placed {
        let s = begin + p.start, d = p.dur
        switch p.s.type {
        case "card":
            let card = CALayer(); card.frame = parent.bounds; card.backgroundColor = NSColor.black.cgColor
            let size = CGFloat(p.s.size ?? 140)
            let lines = p.s.lines ?? []
            let lh = size * 1.1
            for (i, line) in lines.enumerated() {
                let y = H / 2 - CGFloat(lines.count - 1) * lh / 2 + CGFloat(i) * lh
                let l = textLayer(line, size: size, centerY: y)
                let delay = Double(i) * 0.1
                l.add(anim("opacity", [0, 0, 1, 1], [0, 0.0001, 0.35, 1], start: s + delay, dur: min(0.5, d)), forKey: "o")
                l.add(anim("transform.translation.y", [36, 0], [0, 1], start: s + delay, dur: 0.6, timing: easeOut), forKey: "y")
                l.add(anim("transform.scale", [0.96, 1.0], [0, 1], start: s + delay, dur: 0.8, timing: easeOut), forKey: "s")
                card.addSublayer(l)
            }
            window(card, start: s, dur: d, fade: 0.0005)
            parent.addSublayer(card)
        case "clip", "still":
            guard let cap = p.s.caption, !cap.isEmpty else { break }
            let l: CALayer
            if ad {
                l = textLayer(cap, size: 76, centerY: 210)
            } else {
                l = textLayer(cap, size: 58, weight: .bold, color: .black, centerY: 330, pill: NSColor.white, width: W - 160)
            }
            l.add(anim("transform.translation.y", [24, 0], [0, 1], start: s, dur: 0.5, timing: easeOut), forKey: "y")
            window(l, start: s, dur: d, fade: 0.14)
            parent.addSublayer(l)
        case "end":
            let card = CALayer(); card.frame = parent.bounds; card.backgroundColor = NSColor.black.cgColor
            let iconSize: CGFloat = 290
            let iconL = CALayer()
            iconL.frame = CGRect(x: (W - iconSize) / 2, y: 560, width: iconSize, height: iconSize)
            var r = CGRect(origin: .zero, size: icon.size)
            iconL.contents = icon.cgImage(forProposedRect: &r, context: nil, hints: nil)
            iconL.cornerRadius = iconSize * 0.225; iconL.masksToBounds = true
            iconL.add(anim("opacity", [0, 0, 1], [0, 0.0001, 1], start: s + 0.08, dur: 0.4), forKey: "o")
            iconL.add(anim("transform.scale", [0.82, 1.0], [0, 1], start: s + 0.08, dur: 0.75, timing: easeOut), forKey: "s")
            card.addSublayer(iconL)
            let lines = p.s.lines ?? ["Folio", "Your money, beautifully clear.", "Coming soon to the App Store"]
            let styles: [(CGFloat, NSFont.Weight, NSColor, CGFloat)] = [(130, .bold, .white, 975), (54, .semibold, NSColor(white: 0.86, alpha: 1), 1105), (42, .medium, NSColor(white: 0.55, alpha: 1), 1185)]
            for (i, line) in lines.enumerated() where i < styles.count {
                let st = styles[i]
                let l = textLayer(line, size: st.0, weight: st.1, color: st.2, centerY: st.3)
                let delay = 0.28 + Double(i) * 0.16
                l.add(anim("opacity", [0, 0, 1], [0, 0.0001, 1], start: s + delay, dur: 0.45), forKey: "o")
                l.add(anim("transform.translation.y", [28, 0], [0, 1], start: s + delay, dur: 0.6, timing: easeOut), forKey: "y")
                card.addSublayer(l)
            }
            window(card, start: s, dur: d, fade: 0.0005)
            parent.addSublayer(card)
        default: break
        }
    }

    vc.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: videoLayer, in: parent)
    let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality)!
    export.videoComposition = vc
    export.outputURL = out
    export.outputFileType = .mp4
    let sem = DispatchSemaphore(value: 0)
    export.exportAsynchronously { sem.signal() }
    sem.wait()
    print(v.name, export.status == .completed ? "ok" : "FAILED \(String(describing: export.error))", String(format: "%.1fs", total))
}

for v in spec.videos where only == nil || v.name.hasPrefix(only!) { render(v) }
