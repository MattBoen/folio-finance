// Folio Film 01: "Money, made simple."
// A real 3D render (SceneKit): a titanium iPhone with the actual app playing on its screen, physically based light,
// depth of field, soft lifestyle backdrops, Apple-style type. Look inspired by the iPhone X launch film: airy pastels,
// macro detail, one calm idea per shot.
//
// Build:  swiftc -O film01.swift -o film01
// Stills: ./film01 stills 1.0 6.0 9.5        (writes out/film01_<t>.png for review)
// Film:   ./film01 render                    (writes out/Folio Film 01.mp4)
import AppKit
import AVFoundation
import SceneKit
import CoreImage
import CoreText

let root = "/Users/mattboen/FinanceClient/marketing"
let W = 1080, H = 1920, FPS = 30
let DUR = 24.0

// ── Palette ─────────────────────────────────────────────────────────────
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
let ink = rgb(0x14141B), inkSoft = rgb(0x6E6E7A)
let mist = (rgb(0xF4F2FC), rgb(0xE4E3F8))          // lavender mist, top → bottom
let sky = (rgb(0xFBFBFE), rgb(0xE6EDFA))           // airy white → sky
let indigo = rgb(0x5B5CE6), violet = rgb(0x8B5CF6)

// ── Easing ──────────────────────────────────────────────────────────────
func clamp(_ x: Double, _ a: Double = 0, _ b: Double = 1) -> Double { min(max(x, a), b) }
func smooth(_ x: Double) -> Double { let t = clamp(x); return t * t * t * (t * (t * 6 - 15) + 10) }
func easeOut(_ x: Double) -> Double { let t = clamp(x); return 1 - pow(1 - t, 3) }
func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
func mixV(_ a: SCNVector3, _ b: SCNVector3, _ t: Double) -> SCNVector3 {
    SCNVector3(CGFloat(mix(Double(a.x), Double(b.x), t)), CGFloat(mix(Double(a.y), Double(b.y), t)), CGFloat(mix(Double(a.z), Double(b.z), t)))
}

// ── Images ──────────────────────────────────────────────────────────────
let ci = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
func bitmap(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(ctx)
    return ctx.makeImage()!
}
func vgradient(_ ctx: CGContext, _ w: Int, _ h: Int, _ top: NSColor, _ bottom: NSColor) {
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [bottom.cgColor, top.cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: h), options: [])
}
func blur(_ img: CGImage, _ r: Double) -> CGImage {
    let input = CIImage(cgImage: img).clampedToExtent()
    let out = input.applyingGaussianBlur(sigma: r).cropped(to: CGRect(x: 0, y: 0, width: img.width, height: img.height))
    return ci.createCGImage(out, from: out.extent)!
}
struct Rng { var s: UInt64; mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 33) / Double(1 << 31) } }

/// Out-of-focus light, like a long lens at f/1.4: a soft wash, then glowing discs.
func bokeh(top: NSColor, bottom: NSColor, wash: [NSColor], lights: [NSColor], seed: UInt64) -> CGImage {
    let w = 1300, h = 2300
    var r = Rng(s: seed)
    let base = bitmap(w, h) { ctx in
        vgradient(ctx, w, h, top, bottom)
        for _ in 0..<26 {
            let c = wash[Int(r.next() * Double(wash.count)) % wash.count]
            let rad = 120 + r.next() * 380
            ctx.setFillColor(c.withAlphaComponent(0.35 + r.next() * 0.35).cgColor)
            ctx.fillEllipse(in: CGRect(x: r.next() * Double(w) - rad / 2, y: r.next() * Double(h) - rad / 2, width: rad, height: rad))
        }
    }
    let soft = blur(base, 90)
    let discs = bitmap(w, h) { ctx in
        for _ in 0..<34 {
            let c = lights[Int(r.next() * Double(lights.count)) % lights.count]
            let rad = 40 + r.next() * 120
            let x = r.next() * Double(w), y = r.next() * Double(h)
            let a = 0.18 + r.next() * 0.32
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [c.withAlphaComponent(a * 0.75).cgColor, c.withAlphaComponent(a).cgColor, c.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 0.82, 1])!
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: rad, options: [])
        }
    }
    let soft2 = blur(discs, 5)
    return bitmap(w, h) { ctx in
        ctx.draw(soft, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setBlendMode(.screen)
        ctx.draw(soft2, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
}
func airy(_ top: NSColor, _ bottom: NSColor) -> CGImage {
    let w = 1300, h = 2300
    let base = bitmap(w, h) { ctx in
        vgradient(ctx, w, h, top, bottom)
        // a soft lilac pool of light low behind the product
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [rgb(0xD9D4FA, 0.75).cgColor, rgb(0xD9D4FA, 0).cgColor] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: w / 2, y: h / 3), startRadius: 0, endCenter: CGPoint(x: w / 2, y: h / 3), endRadius: 1000, options: [])
    }
    return base
}

let bgMist = airy(mist.0, mist.1)
let bgSky = airy(sky.0, sky.1)
let bgMorning = bokeh(top: rgb(0xFBE3CF), bottom: rgb(0xF1C4A7), wash: [rgb(0xF6B48C), rgb(0xFCE9D8), rgb(0xE9A7A0)], lights: [rgb(0xFFF6EA), rgb(0xFFD9B0)], seed: 7)
let bgGarden = bokeh(top: rgb(0xE3EEDB), bottom: rgb(0x9DBE95), wash: [rgb(0x6F9C6A), rgb(0xC9DFBE), rgb(0x4E7D57)], lights: [rgb(0xFFFBEA), rgb(0xE8F5D8)], seed: 21)
let bgEvening = bokeh(top: rgb(0x2A2747), bottom: rgb(0x14142A), wash: [rgb(0x3B3570), rgb(0x6B3A5E), rgb(0x1F2B55)], lights: [rgb(0xFFC979), rgb(0xFF9E6B), rgb(0xFFE7B8)], seed: 33)

// Environment for reflections: dim studio with big soft boxes, so titanium and glass catch long highlights.
let envMap = bitmap(2048, 1024) { ctx in
    vgradient(ctx, 2048, 1024, NSColor(white: 0.80, alpha: 1), NSColor(white: 0.34, alpha: 1))
    ctx.setFillColor(NSColor(white: 1, alpha: 1).cgColor)
    ctx.fill(CGRect(x: 300, y: 760, width: 520, height: 160))
    ctx.fill(CGRect(x: 1250, y: 620, width: 180, height: 300))
    ctx.setFillColor(rgb(0xDCD6FF).cgColor)
    ctx.fill(CGRect(x: 1700, y: 500, width: 260, height: 220))
}

// ── Recordings ──────────────────────────────────────────────────────────
final class Clip {
    let gen: AVAssetImageGenerator
    init(_ path: String) {
        gen = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60)
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)
    }
    func frame(_ t: Double) -> CGImage { try! gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) }
}
let tour = Clip("\(root)/clips/tour.mov")
let bills = Clip("\(root)/clips/bills.mov")

// ── The phone (meters; iPhone 15 Pro is 70.6 × 146.6 × 8.25 mm) ─────────
let PW: CGFloat = 0.0706, PH: CGFloat = 0.1466, PD: CGFloat = 0.00825
let scene = SCNScene()
scene.lightingEnvironment.contents = envMap
scene.lightingEnvironment.intensity = 2.4

let phone = SCNNode()
scene.rootNode.addChildNode(phone)

let bodyPath = NSBezierPath(roundedRect: NSRect(x: -PW / 2, y: -PH / 2, width: PW, height: PH), xRadius: 0.0115, yRadius: 0.0115)
bodyPath.flatness = 0.00005
let body = SCNShape(path: bodyPath, extrusionDepth: PD)
body.chamferRadius = 0.0018
body.chamferMode = .both
let titanium = SCNMaterial()
titanium.lightingModel = .physicallyBased
titanium.diffuse.contents = rgb(0xC4C1BA)
titanium.metalness.contents = 1.0
titanium.roughness.contents = 0.26
body.materials = [titanium]
phone.addChildNode(SCNNode(geometry: body))

// black glass front (bezel)
let glass = SCNPlane(width: PW - 0.0016, height: PH - 0.0016)
glass.cornerRadius = 0.0108
let glassMat = SCNMaterial()
glassMat.lightingModel = .physicallyBased
glassMat.diffuse.contents = NSColor(white: 0.01, alpha: 1)
glassMat.metalness.contents = 0.0
glassMat.roughness.contents = 0.06
glass.materials = [glassMat]
let glassNode = SCNNode(geometry: glass)
glassNode.position = SCNVector3(0, 0, PD / 2 + 0.00005)
phone.addChildNode(glassNode)

// the live screen
let SW: CGFloat = 0.0660, SH = SW * 2556 / 1179
let screen = SCNPlane(width: SW, height: SH)
screen.cornerRadius = 0.0094
let screenMat = SCNMaterial()
screenMat.lightingModel = .physicallyBased
screenMat.diffuse.contents = NSColor.black
screenMat.emission.contents = tour.frame(3.0)
screenMat.roughness.contents = 0.05
screenMat.metalness.contents = 0.0
screen.materials = [screenMat]
let screenNode = SCNNode(geometry: screen)
screenNode.position = SCNVector3(0, 0, PD / 2 + 0.0001)
phone.addChildNode(screenNode)

// side buttons
for (x, y, h) in [(-PW / 2 - 0.0004, 0.040, 0.0075), (-PW / 2 - 0.0004, 0.026, 0.012), (-PW / 2 - 0.0004, 0.011, 0.012), (PW / 2 + 0.0004, 0.022, 0.019)] as [(CGFloat, CGFloat, CGFloat)] {
    let b = SCNBox(width: 0.0012, height: h, length: 0.0035, chamferRadius: 0.0005)
    b.materials = [titanium]
    let n = SCNNode(geometry: b); n.position = SCNVector3(x, y, 0)
    phone.addChildNode(n)
}

// lights: a soft key from upper left, a cool rim from behind right
let key = SCNNode(); key.light = SCNLight(); key.light!.type = .directional; key.light!.intensity = 900
key.light!.color = NSColor(white: 1, alpha: 1)
key.eulerAngles = SCNVector3(-0.6, -0.5, 0)
scene.rootNode.addChildNode(key)
let rim = SCNNode(); rim.light = SCNLight(); rim.light!.type = .directional; rim.light!.intensity = 700
rim.light!.color = rgb(0xDCD8FF)
rim.eulerAngles = SCNVector3(-0.2, 2.6, 0)
scene.rootNode.addChildNode(rim)
let amb = SCNNode(); amb.light = SCNLight(); amb.light!.type = .ambient; amb.light!.intensity = 120
scene.rootNode.addChildNode(amb)

let camNode = SCNNode()
let cam = SCNCamera()
cam.focalLength = 50
cam.sensorHeight = 24
cam.zNear = 0.005; cam.zFar = 10
cam.wantsDepthOfField = true
cam.fStop = 8
cam.focusDistance = 0.5
cam.apertureBladeCount = 8
cam.focalBlurSampleCount = 24
camNode.camera = cam
scene.rootNode.addChildNode(camNode)

// ── Shots ───────────────────────────────────────────────────────────────
struct Line { let text: String; let size: CGFloat; let weight: NSFont.Weight; let color: NSColor; let y: CGFloat }
struct Look {
    var bg: CGImage
    var bgDrift: CGFloat = 0
    var phoneVisible = true
    var phonePos = SCNVector3(0, 0, 0)
    var phoneRot = SCNVector3(0, 0, 0)
    var camPos = SCNVector3(0, 0, 0.55)
    var camLook = SCNVector3(0, 0, 0)
    var fStop: CGFloat = 8
    var keyYaw: Double = -0.5
    var screen: CGImage? = nil
    var lines: [Line] = []
    var textAlpha: Double = 0
    var textRise: Double = 0
    var endCard = false
    var endProgress: Double = 0
    var fade: Double = 0      // fade to white
    var veil: Double = 0      // soft lavender haze at the top, so words sit on calm
}

/// Words come up softly and leave before the cut.
func textIn(_ u: Double, _ dur: Double, delay: Double = 0.25, out: Double = 0.35) -> (Double, Double) {
    let t = u * dur
    let a = smooth((t - delay) / 0.55) * (1 - smooth((t - (dur - out)) / out))
    return (a, 1 - easeOut((t - delay) / 0.8))
}

func look(_ t: Double) -> Look {
    switch t {
    case ..<2.6:   // 1. Macro: the camera glides across your net worth as it counts up. Shallow focus, light on glass.
        let u = t / 2.6
        var l = Look(bg: bgMist)
        l.phoneRot = SCNVector3(0.0, -0.22, 0)
        let look = mixV(SCNVector3(-0.024, 0.0315, 0.004), SCNVector3(-0.004, 0.0315, 0.004), smooth(u))
        l.camLook = look
        l.camPos = SCNVector3(look.x + 0.034, look.y - 0.010, look.z + 0.072 - 0.006 * CGFloat(smooth(u)))
        l.fStop = 1.4
        l.keyYaw = -1.0 + 1.2 * smooth(u)
        l.screen = tour.frame(min(2.98 + t * 0.62, 4.6))
        return l
    case ..<4.8:   // 2. The promise.
        let u = (t - 2.6) / 2.2
        var l = Look(bg: bgMist)
        l.phoneVisible = false
        l.lines = [Line(text: "Money,", size: 132, weight: .semibold, color: ink, y: 0.455),
                   Line(text: "made simple.", size: 132, weight: .semibold, color: ink, y: 0.545)]
        (l.textAlpha, l.textRise) = textIn(u, 2.2, delay: 0.15, out: 0.3)
        return l
    case ..<8.8:   // 3. The product. Turns to face you as every number counts up.
        let u = (t - 4.8) / 4.0
        var l = Look(bg: bgSky)
        l.phonePos = mixV(SCNVector3(0, -0.02, 0), SCNVector3(0, 0.0, 0), easeOut(u * 1.3))
        l.phoneRot = mixV(SCNVector3(0.32, 0.95, -0.06), SCNVector3(0.04, 0.12, 0), easeOut(u * 1.15))
        l.camPos = mixV(SCNVector3(0, 0.005, 0.47), SCNVector3(0, 0.0, 0.43), smooth(u))
        l.fStop = 6
        l.screen = tour.frame(min(2.95 + (t - 4.8) * 1.0, 4.95))
        return l
    case ..<11.4:  // 4. Payday.
        let u = (t - 8.8) / 2.6
        var l = Look(bg: bgMorning, bgDrift: CGFloat(u))
        l.phoneRot = SCNVector3(0.16 - 0.06 * u, 0.30 - 0.12 * u, -0.10)
        l.phonePos = SCNVector3(0.004, -0.008, 0)
        l.camPos = SCNVector3(0, 0.012, 0.50 - 0.03 * smooth(u))
        l.camLook = SCNVector3(0, 0.012, 0)
        l.fStop = 5.6
        l.screen = tour.frame(min(34.62 + (t - 8.8), 36.1))
        l.lines = [Line(text: "Payday.", size: 112, weight: .semibold, color: .white, y: 0.115)]
        (l.textAlpha, l.textRise) = textIn(u, 2.6)
        return l
    case ..<14.0:  // 5. Rent, handled.
        let u = (t - 11.4) / 2.6
        var l = Look(bg: bgGarden, bgDrift: CGFloat(u))
        l.phoneRot = SCNVector3(0.10, -0.20 + 0.10 * u, 0.05)
        l.phonePos = SCNVector3(-0.004, -0.008, 0)
        l.camPos = SCNVector3(0, 0.012, 0.50 - 0.03 * smooth(u))
        l.camLook = SCNVector3(0, 0.012, 0)
        l.fStop = 5.6
        l.screen = bills.frame(min(2.25 + (t - 11.4), 4.4))
        l.lines = [Line(text: "Rent, handled.", size: 112, weight: .semibold, color: .white, y: 0.115)]
        (l.textAlpha, l.textRise) = textIn(u, 2.6)
        return l
    case ..<16.6:  // 6. Dinner with friends.
        let u = (t - 14.0) / 2.6
        var l = Look(bg: bgEvening, bgDrift: CGFloat(u))
        l.phoneRot = SCNVector3(0.14, 0.22 - 0.1 * u, -0.05)
        l.phonePos = SCNVector3(0.002, -0.008, 0)
        l.camPos = SCNVector3(0, 0.012, 0.50 - 0.03 * smooth(u))
        l.camLook = SCNVector3(0, 0.012, 0)
        l.fStop = 5.6
        l.screen = tour.frame(min(6.55 + (t - 14.0) * 1.05, 8.4))
        l.lines = [Line(text: "Dinner with friends.", size: 104, weight: .semibold, color: .white, y: 0.115)]
        (l.textAlpha, l.textRise) = textIn(u, 2.6)
        return l
    case ..<19.4:  // 7. Still ahead. The phone tips back a little; the top of the screen falls away into blur.
        let u = (t - 16.6) / 2.8
        var l = Look(bg: bgMist)
        l.phoneRot = SCNVector3(-0.35, 0.0, 0)
        let target = SCNVector3(0.016, -0.0403, 0.0195)
        l.camLook = mixV(SCNVector3(0.012, -0.036, 0.018), target, smooth(u))
        l.camPos = mixV(SCNVector3(0.050, -0.026, 0.150), SCNVector3(0.044, -0.031, 0.122), smooth(u))
        l.fStop = 1.2
        l.screen = tour.frame(min(3.3 + (t - 16.6) * 0.9, 4.95))
        l.veil = 1
        l.lines = [Line(text: "Still ahead.", size: 118, weight: .semibold, color: ink, y: 0.13)]
        (l.textAlpha, l.textRise) = textIn(u, 2.8)
        return l
    case ..<20.8:  // 8. Let go: the phone turns away into light.
        let u = (t - 19.4) / 1.4
        var l = Look(bg: bgSky)
        l.phoneRot = mixV(SCNVector3(0.04, 0.1, 0), SCNVector3(0.25, -0.9, 0.05), smooth(u))
        l.phonePos = mixV(SCNVector3(0, 0, 0), SCNVector3(0, 0.01, -0.05), smooth(u))
        l.camPos = SCNVector3(0, 0, 0.45)
        l.fStop = 6
        l.screen = tour.frame(4.95)
        l.fade = smooth((u - 0.45) / 0.55)
        return l
    default:       // 9. Folio.
        var l = Look(bg: bgSky)
        l.phoneVisible = false
        l.endCard = true
        l.endProgress = t - 20.8
        return l
    }
}

// ── Rendering ───────────────────────────────────────────────────────────
let device = MTLCreateSystemDefaultDevice()!
let renderer = SCNRenderer(device: device, options: nil)
renderer.scene = scene
renderer.pointOfView = camNode
let iconImg: CGImage = {
    let img = NSImage(contentsOfFile: "/Users/mattboen/FinanceClient/ios/FolioFinance/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png")!
    var r = CGRect(origin: .zero, size: img.size)
    return img.cgImage(forProposedRect: &r, context: nil, hints: nil)!
}()

func drawText(_ ctx: CGContext, _ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, centerY: CGFloat, alpha: CGFloat, gradient: Bool = false) {
    guard alpha > 0.001 else { return }
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let para = NSMutableParagraphStyle(); para.alignment = .center
    let attr = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color.withAlphaComponent(color.alphaComponent * alpha), .paragraphStyle: para, .kern: -size * 0.022])
    let b = attr.boundingRect(with: NSSize(width: CGFloat(W) - 80, height: 1000), options: [.usesLineFragmentOrigin])
    let rect = NSRect(x: 40, y: CGFloat(H) - centerY - b.height / 2, width: CGFloat(W) - 80, height: b.height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    if color == .white {
        let sh = NSShadow(); sh.shadowColor = NSColor(white: 0, alpha: 0.28 * alpha); sh.shadowBlurRadius = 30; sh.shadowOffset = .zero
        sh.set()
    }
    if gradient {
        // Brand word filled with the icon's indigo → violet.
        ctx.saveGState()
        let textImg = bitmap(W, H) { c in
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor.white, .paragraphStyle: para, .kern: -size * 0.022]).draw(with: rect, options: [.usesLineFragmentOrigin])
            NSGraphicsContext.restoreGraphicsState()
        }
        ctx.clip(to: CGRect(x: 0, y: 0, width: W, height: H), mask: textImg)
        ctx.setAlpha(alpha)
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [indigo.cgColor, violet.cgColor] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: rect.midX - 200, y: rect.midY), end: CGPoint(x: rect.midX + 200, y: rect.midY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    } else {
        attr.draw(with: rect, options: [.usesLineFragmentOrigin])
    }
    NSGraphicsContext.restoreGraphicsState()
}

func renderFrame(_ t: Double, into ctx: CGContext) {
    let l = look(t)
    // background (slow drift for parallax)
    let bw = CGFloat(l.bg.width), bh = CGFloat(l.bg.height)
    let s = max(CGFloat(W) / bw, CGFloat(H) / bh) * 1.06
    let dx = (CGFloat(W) - bw * s) / 2 + (l.bgDrift - 0.5) * 30
    ctx.draw(l.bg, in: CGRect(x: dx, y: (CGFloat(H) - bh * s) / 2, width: bw * s, height: bh * s))

    if l.phoneVisible {
        phone.position = l.phonePos
        phone.eulerAngles = l.phoneRot
        camNode.position = l.camPos
        camNode.look(at: l.camLook, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        cam.fStop = l.fStop
        key.eulerAngles = SCNVector3(-0.6, CGFloat(l.keyYaw), 0)
        let d = sqrt(pow(Double(l.camPos.x - l.camLook.x), 2) + pow(Double(l.camPos.y - l.camLook.y), 2) + pow(Double(l.camPos.z - l.camLook.z), 2))
        cam.focusDistance = CGFloat(d)
        if let sc = l.screen { screenMat.emission.contents = sc }
        scene.background.contents = NSColor.clear
        let img = renderer.snapshot(atTime: t, with: CGSize(width: W, height: H), antialiasingMode: .multisampling4X)
        var r = CGRect(x: 0, y: 0, width: W, height: H)
        if let cg = img.cgImage(forProposedRect: &r, context: nil, hints: nil) {
            // soft contact shadow under the phone
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
        }
    }

    if l.veil > 0 {
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [mist.0.withAlphaComponent(0.92 * CGFloat(l.veil)).cgColor, mist.0.withAlphaComponent(0.75 * CGFloat(l.veil)).cgColor, mist.0.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 0.45, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: Double(H) * 0.62), options: [])
    }
    for line in l.lines {
        drawText(ctx, line.text, size: line.size, weight: line.weight, color: line.color, centerY: line.y * CGFloat(H) + CGFloat(l.textRise) * 34, alpha: CGFloat(l.textAlpha))
    }

    if l.fade > 0 {
        ctx.setFillColor(rgb(0xFBFBFE, CGFloat(l.fade)).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    }

    if l.endCard {
        let p = l.endProgress
        ctx.setFillColor(rgb(0xFBFBFE).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        // icon settles in
        let ia = easeOut((p - 0.1) / 0.6), isz = CGFloat(300) * CGFloat(0.9 + 0.1 * ia)
        let ir = CGRect(x: (CGFloat(W) - isz) / 2, y: CGFloat(H) - 700 - isz / 2, width: isz, height: isz)
        ctx.saveGState()
        ctx.setAlpha(CGFloat(ia))
        ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 50, color: rgb(0x5B5CE6, 0.30).cgColor)
        ctx.addPath(CGPath(roundedRect: ir, cornerWidth: isz * 0.225, cornerHeight: isz * 0.225, transform: nil))
        ctx.setFillColor(NSColor.white.cgColor); ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.setAlpha(CGFloat(ia))
        ctx.addPath(CGPath(roundedRect: ir, cornerWidth: isz * 0.225, cornerHeight: isz * 0.225, transform: nil))
        ctx.clip()
        ctx.draw(iconImg, in: ir)
        ctx.restoreGState()
        let a1 = easeOut((p - 0.45) / 0.6), a2 = easeOut((p - 0.7) / 0.6), a3 = easeOut((p - 0.95) / 0.6)
        drawText(ctx, "Folio", size: 150, weight: .bold, color: ink, centerY: 1000 + CGFloat(1 - a1) * 30, alpha: CGFloat(a1), gradient: true)
        drawText(ctx, "Money, made simple.", size: 60, weight: .semibold, color: ink, centerY: 1118 + CGFloat(1 - a2) * 26, alpha: CGFloat(a2))
        drawText(ctx, "Coming soon on the App Store", size: 42, weight: .medium, color: inkSoft, centerY: 1196 + CGFloat(1 - a3) * 22, alpha: CGFloat(a3))
    }
}

func newContext() -> CGContext {
    CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
}

let args = CommandLine.arguments
if args.count > 1 && args[1] == "stills" {
    for s in args.dropFirst(2) {
        let t = Double(s)!
        let ctx = newContext()
        renderFrame(t, into: ctx)
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(root)/out/film01_\(s).png"))
        print("still", s)
    }
} else {
    let url = URL(fileURLWithPath: "\(root)/out/Folio Film 01.mp4")
    try? FileManager.default.removeItem(at: url)
    let writer = try! AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 24_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
    ])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H,
    ])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    let frames = Int(DUR * Double(FPS))
    for i in 0..<frames {
        let t = Double(i) / Double(FPS)
        while !input.isReadyForMoreMediaData { usleep(2000) }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: W, height: H, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        renderFrame(t, into: ctx)
        CVPixelBufferUnlockBaseAddress(pb!, [])
        adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(FPS)))
        if i % 60 == 0 { print("frame", i, "/", frames) }
    }
    input.markAsFinished()
    let sem = DispatchSemaphore(value: 0)
    writer.finishWriting { sem.signal() }
    sem.wait()
    print("done", writer.status == .completed ? "ok" : "FAILED \(String(describing: writer.error))")
}
