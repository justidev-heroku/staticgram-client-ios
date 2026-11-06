import Foundation
import UIKit
import CoreImage
import QuartzCore

// StaticGram: avatar frames (Android AvatarFrames / FrameRenderer, frames-demo/CONTRACT.md), animated.
// Styles inferno / pixel / solitaire / cosmos / frost and the v3 neko / angel / devil with their settings (palette, metal, gem, gempos,
// toggles, glow, speed, anim), drawn with CoreGraphics in a 100u box around a photo of sgAvatarU(style) u
// radius. Everything blurred or shadowed is pre-rendered once per look and size (static layers, rotating
// layers, the 16-frame inferno flame strip, sprites); a loop of frames (3 s at speed 1, 48 frames, pixel art
// 24 states) is composited from them off the main thread and cached, so animating only swaps layer contents.
// One shared display link at 30 fps drives at most sgFrameMaxAnimated visible views; the others, offscreen
// views, anim=0, Low Power Mode and Reduce Motion show the static frame (phase 0, full resolution).
// The frame is shown only where the avatar can show a story ring and only while there is no story ring (the
// story ring wins); the photo shrinks like it does for a story ring (StaticGramAvatarFramesNode.swift).

private let sgTau: CGFloat = CGFloat.pi * 2.0
private let sgPi: CGFloat = CGFloat.pi

// Loop length in seconds at speed 1 (Android FrameRenderer.LOOP).
private let sgFrameLoopSeconds: Double = 3.0
// Frames animate in at most this many views at once (Android AvatarFrames.MAX_ANIMATED).
private let sgFrameMaxAnimated: Int = 6
// Pixel side cap of the animation frames (the static frame keeps the full resolution).
private let sgFrameAnimMaxSide: Int = 200
private let sgFrameLoopFrames: Int = 48
private let sgFramePixelStates: Int = 24
private let sgFrameInfernoStrip: Int = 16

private struct SGFrameRng {
    private var s: UInt32

    init(_ seed: UInt32) {
        self.s = seed
    }

    mutating func next() -> CGFloat {
        self.s = self.s &* 1664525 &+ 1013904223
        return CGFloat(self.s) / 4294967296.0
    }
}

private let sgInfernoPalettes: [String] = ["fire", "blue", "green", "purple", "pink"]
private let sgPixelPalettes: [String] = ["rainbow", "pastel", "neon", "mono", "gold"]
private let sgMetals: [String] = ["platinum", "gold", "rose", "black"]
private let sgGems: [String] = ["diamond", "ruby", "emerald", "sapphire", "amethyst", "none"]
private let sgCosmosPalettes: [String] = ["violet", "blue", "red", "teal", "gold"]
private let sgFrostPalettes: [String] = ["ice", "snow", "aurora", "rose"]
private let sgNekoPalettes: [String] = ["pink", "black", "white", "ginger", "lilac"]
private let sgAngelPalettes: [String] = ["gold", "silver", "rose", "sky"]
private let sgDevilPalettes: [String] = ["red", "purple", "black", "green"]

private let sgInfernoPal: [[UInt32]] = [
    [0xff2800, 0xc81400, 0x780000, 0xff7800, 0xff5000, 0xff3c00, 0xfff096, 0xffbe28, 0xff8c00, 0xff6e00, 0xffd36b, 0xfff3c4, 0xffb347, 0xfff1a8, 0xff7b00],
    [0x0050ff, 0x0028c8, 0x000a78, 0x0096ff, 0x006eff, 0x0050ff, 0xd2f5ff, 0x5ac8ff, 0x008cff, 0x0078ff, 0x8fd0ff, 0xe6f6ff, 0x7fc8ff, 0xe8f8ff, 0x2a7bff],
    [0x28c800, 0x148c00, 0x005000, 0x78ff28, 0x50dc14, 0x28b400, 0xe6ffaa, 0xaaff50, 0x64dc00, 0x5ae600, 0xc8ff7a, 0xf2ffd8, 0xb4ff6a, 0xefffc8, 0x4cd600],
    [0x9600ff, 0x6400c8, 0x3c0078, 0xbe50ff, 0xa032ff, 0x821ee6, 0xf5d2ff, 0xdc96ff, 0xb45aff, 0xaa3cff, 0xe0b0ff, 0xf8eaff, 0xd39bff, 0xf6e6ff, 0x9b30ff],
    [0xff0078, 0xc8005a, 0x78003c, 0xff5aaa, 0xff3c96, 0xff2882, 0xffe1f0, 0xffa0d2, 0xff64b4, 0xff46a0, 0xffb3dc, 0xfff0f8, 0xff9fd2, 0xffe6f3, 0xff3fa0]
]
private let sgPixelPal: [[UInt32]] = [
    [0xff004d, 0xff77a8, 0xffa300, 0xffec27, 0x00e436, 0x29adff, 0x83769c, 0xffec27, 0xff77a8],
    [0xffb3c7, 0xffd6a5, 0xfdffb6, 0xcaffbf, 0x9bf6ff, 0xa0c4ff, 0xbdb2ff, 0xfdffb6, 0xffb3c7],
    [0xff00ff, 0x00ffff, 0x39ff14, 0xffff00, 0xff3131, 0xbc13fe, 0x00b3ff, 0x39ff14, 0xff00ff],
    [0xffffff, 0xd9d9d9, 0xb3b3b3, 0x8c8c8c, 0x666666, 0x8c8c8c, 0xd9d9d9, 0xffffff, 0xb3b3b3],
    [0xfff1a8, 0xffd84a, 0xf4b400, 0xc98a00, 0x8a5a00, 0xc98a00, 0xffd84a, 0xffd84a, 0xfff1a8]
]
private let sgMetalPal: [[UInt32]] = [
    [0x7d8189, 0xffffff, 0xa3a7ae, 0xeef0f3, 0x6f737b, 0xffffff, 0x959aa2, 0xf6f7f9, 0x7d8189, 0xf4f5f7, 0xd9dde3, 0xffffff, 0x7b7f86],
    [0x8a6a1f, 0xfff3b0, 0xb8892b, 0xf7e08a, 0x7a5a14, 0xfff3b0, 0xa67c22, 0xfbe9a6, 0x8a6a1f, 0xfff1c2, 0xe8cf86, 0xfff6d0, 0x8a6a1f],
    [0x8a4f4a, 0xffe1d6, 0xb9786d, 0xf6c9bb, 0x7a4440, 0xffe1d6, 0xa86a60, 0xfad6ca, 0x8a4f4a, 0xffe4da, 0xeec0b3, 0xfff0ea, 0x8a4f4a],
    [0x111113, 0x6b6d73, 0x1f2023, 0x4a4c52, 0x0b0b0c, 0x7a7c82, 0x1a1b1e, 0x505258, 0x111113, 0x9a9ca3, 0x3a3b40, 0x8a8c92, 0x0d0d0f]
]
private let sgGemPal: [[UInt32]] = [
    [0x5a6273, 0xffffff, 0xffffff, 0xe8f0ff, 0xffe3f3, 0xffffff, 0xfff4d6, 0xe6ecf5, 0xffffff, 0xf3e6ff, 0xffffff, 0xc9d0da, 0xe8f0ff],
    [0x5a0414, 0xff6f8f, 0xffd0dc, 0xff9fb5, 0xffe6ec, 0xff8aa5, 0xffd0dc, 0xffb3c4, 0xffe6ec, 0xff9fb5, 0xffb3c4, 0xc0143c, 0xffc0cf],
    [0x003d22, 0x5cf0a0, 0xc8ffe0, 0x8af5be, 0xe6fff1, 0x6fe8a8, 0xc8ffe0, 0xa8f5cf, 0xe6fff1, 0x8af5be, 0xa8f5cf, 0x0f8a50, 0xc0ffe0],
    [0x0a1a66, 0x6fa8ff, 0xcfe0ff, 0x9fc0ff, 0xe6efff, 0x7fa8ff, 0xcfe0ff, 0xb0ccff, 0xe6efff, 0x9fc0ff, 0xb0ccff, 0x1f4fc0, 0xc8dcff],
    [0x2e0e5a, 0xc89bff, 0xeedcff, 0xd6b3ff, 0xf6ecff, 0xc39bff, 0xeedcff, 0xdcc0ff, 0xf6ecff, 0xd6b3ff, 0xdcc0ff, 0x6a2fc0, 0xe6d0ff]
]
private let sgCosmosPal: [[UInt32]] = [
    [0x2a0b52, 0x8f2bd1, 0xff4fa3, 0x3b0f73, 0xffc8f0, 0xffb3f0, 0xffe6c7, 0xff8fb1, 0x6a1b9a, 0xffd6aa, 0xff9ad5],
    [0x071a4a, 0x1f5fd1, 0x4fd1ff, 0x0d2a73, 0xbee1ff, 0x9fdcff, 0xe6f4ff, 0x6fb7ff, 0x1a3a9a, 0xc8e6ff, 0x7fc4ff],
    [0x4a0710, 0xc21f2f, 0xff8a4f, 0x6b0f1a, 0xffd2be, 0xffb39a, 0xfff0d0, 0xff8a5f, 0x8a1a1a, 0xffdcb4, 0xff7a5a],
    [0x052e2e, 0x118a7e, 0x4fffd6, 0x0b4a4a, 0xbefff0, 0x9ffff0, 0xe8fff9, 0x5fe0c8, 0x0e5a5a, 0xc8fff0, 0x5fffe0],
    [0x3a2306, 0xb07a12, 0xffd36b, 0x5a3a0a, 0xffecbe, 0xffe3a0, 0xfff6dc, 0xffc860, 0x8a5a10, 0xffe6b4, 0xffcf70]
]
private let sgFrostPal: [[UInt32]] = [
    [0xffffff, 0xbfe3ff, 0xf2f9ff, 0x9fd0ff, 0xffffff, 0xcbe8ff, 0xffffff, 0xa0d2ff, 0xd2ebff, 0xe1f0ff, 0x285a96, 0xd7e9f8, 0xeef6fd, 0xebf6ff, 0xbee1ff, 0x4678af, 0x3c78be, 0x3a6e9e],
    [0xffffff, 0xe6e9ee, 0xffffff, 0xd5dae2, 0xffffff, 0xeceff3, 0xffffff, 0xdce1eb, 0xf0f2f8, 0xf5f6fa, 0x505a6e, 0xe3e6ec, 0xf6f7fa, 0xf5f6fa, 0xd8dce4, 0x6e788c, 0x788296, 0x5a6478],
    [0xb8ffe9, 0x6ff7c8, 0x9fd8ff, 0xc7a8ff, 0xb8ffe9, 0x7fe0ff, 0xb8ffe9, 0x78ffd2, 0xaaffe1, 0xd7fff5, 0x1e6e64, 0xd2f5ec, 0xeefcf8, 0xdcfff4, 0xa0f0dc, 0x3c8c8c, 0x50c8b4, 0x2e7a72],
    [0xffffff, 0xffd1e6, 0xfff2f8, 0xffb3d6, 0xffffff, 0xffd9ea, 0xffffff, 0xffb4d7, 0xffdceb, 0xffebf5, 0x8c3c6e, 0xf6dbe8, 0xfdf0f6, 0xfff0f7, 0xffc8e1, 0xaf5a82, 0xc85a96, 0x9a4a72]
]

// Photo radius in u (the box is 100u).
private func sgAvatarU(_ style: String) -> CGFloat {
    switch style {
    case "inferno":
        return 36.0
    case "pixel":
        return 10.4 * 100.0 / 30.0
    case "solitaire":
        return 40.5
    case "neko", "angel", "devil":
        return sgV3AvatarU
    default:
        return 38.5
    }
}

struct SGFrameLook {
    let style: String
    let palette: Int
    let gem: Int
    let gemPos: Int
    let toggle1: Bool
    let toggle2: Bool
    let glow: Int
    let g: CGFloat
    let speed: Double
    let anim: Bool

    init(style: String, params: [String: String]) {
        func index(_ key: String, _ values: [String]) -> Int {
            if let value = params[key], let i = values.firstIndex(of: value) {
                return i
            }
            return 0
        }
        func flag(_ key: String) -> Bool {
            return params[key] != "0"
        }
        self.style = style
        switch style {
        case "inferno":
            self.palette = index("palette", sgInfernoPalettes)
            self.toggle1 = flag("embers")
            self.toggle2 = true
        case "pixel":
            self.palette = index("palette", sgPixelPalettes)
            self.toggle1 = flag("stars")
            self.toggle2 = true
        case "solitaire":
            self.palette = index("metal", sgMetals)
            self.toggle1 = true
            self.toggle2 = true
        case "cosmos":
            self.palette = index("palette", sgCosmosPalettes)
            self.toggle1 = flag("planet")
            self.toggle2 = flag("meteors")
        case "neko":
            self.palette = index("palette", sgNekoPalettes)
            self.toggle1 = flag("whiskers")
            self.toggle2 = flag("paw")
        case "angel":
            self.palette = index("palette", sgAngelPalettes)
            self.toggle1 = flag("wings")
            self.toggle2 = flag("sparkle")
        case "devil":
            self.palette = index("palette", sgDevilPalettes)
            self.toggle1 = flag("tail")
            self.toggle2 = flag("pulse")
        default:
            self.palette = index("palette", sgFrostPalettes)
            self.toggle1 = flag("snow")
            self.toggle2 = flag("cap")
        }
        self.gem = index("gem", sgGems)
        self.gemPos = index("gempos", ["bottom", "top", "right"])
        var glow = 70
        if let value = params["glow"], let parsed = Int(value), parsed >= 0, parsed <= 100 {
            glow = parsed
        }
        self.glow = glow
        self.g = CGFloat(glow) / 70.0
        var speed = 1.0
        if let value = params["speed"], ["0.5", "1", "1.5", "2"].contains(value), let parsed = Double(value) {
            speed = parsed
        }
        self.speed = speed
        self.anim = params["anim"] != "0"
    }

    // Everything that changes the look (speed and anim do not).
    var key: String {
        return "\(self.style)|\(self.palette)|\(self.gem)|\(self.gemPos)|\(self.toggle1)|\(self.toggle2)|\(self.glow)"
    }

    var frameCount: Int {
        return self.style == "pixel" ? sgFramePixelStates : sgFrameLoopFrames
    }
}

private func sgColor(_ rgb: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((rgb >> 16) & 0xff) / 255.0
    let g = CGFloat((rgb >> 8) & 0xff) / 255.0
    let b = CGFloat(rgb & 0xff) / 255.0
    return UIColor(red: r, green: g, blue: b, alpha: max(0.0, min(1.0, alpha))).cgColor
}

private func sgLerpRgb(_ a: UInt32, _ b: UInt32, _ t: CGFloat) -> UInt32 {
    let k = max(0.0, min(1.0, t))
    func channel(_ shift: UInt32) -> UInt32 {
        let ca = CGFloat((a >> shift) & 0xff)
        let cb = CGFloat((b >> shift) & 0xff)
        return UInt32(max(0.0, min(255.0, (ca + (cb - ca) * k).rounded())))
    }
    return (channel(16) << 16) | (channel(8) << 8) | channel(0)
}

private func sgShade(_ rgb: UInt32) -> UInt32 {
    let k: CGFloat = 0.62
    let r = UInt32(CGFloat((rgb >> 16) & 0xff) * k)
    let g = UInt32(CGFloat((rgb >> 8) & 0xff) * k)
    let b = UInt32(CGFloat(rgb & 0xff) * k)
    return (r << 16) | (g << 8) | b
}

private func sgGradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient? {
    return CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: locations)
}

// y-down drawing context of side x side pixels.
private func sgMakeContext(_ side: Int) -> CGContext? {
    guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    context.translateBy(x: 0.0, y: CGFloat(side))
    context.scaleBy(x: 1.0, y: -1.0)
    return context
}

private func sgDrawImage(_ context: CGContext, _ image: CGImage, side: Int, blend: CGBlendMode, alpha: CGFloat) {
    context.saveGState()
    context.translateBy(x: 0.0, y: CGFloat(side))
    context.scaleBy(x: 1.0, y: -1.0)
    context.setBlendMode(blend)
    context.setAlpha(alpha)
    context.draw(image, in: CGRect(x: 0.0, y: 0.0, width: CGFloat(side), height: CGFloat(side)))
    context.restoreGState()
}

// Draws a square image of size x size centred at center (y-down box coordinates), rotated clockwise by rotation.
private func sgDrawSprite(_ context: CGContext, _ image: CGImage?, center: CGPoint, size: CGFloat, rotation: CGFloat = 0.0, alpha: CGFloat = 1.0, blend: CGBlendMode = .normal) {
    guard let image = image, alpha > 0.004, size > 0.0 else {
        return
    }
    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    if rotation != 0.0 {
        context.rotate(by: rotation)
    }
    context.scaleBy(x: 1.0, y: -1.0)
    context.setBlendMode(blend)
    context.setAlpha(min(1.0, alpha))
    context.draw(image, in: CGRect(x: -size / 2.0, y: -size / 2.0, width: size, height: size))
    context.restoreGState()
}

// A whole-box layer rotated around the box centre.
private func sgDrawRotated(_ context: CGContext, _ image: CGImage?, side: Int, angle: CGFloat, alpha: CGFloat = 1.0, blend: CGBlendMode = .normal) {
    let s = CGFloat(side)
    sgDrawSprite(context, image, center: CGPoint(x: s / 2.0, y: s / 2.0), size: s, rotation: angle, alpha: alpha, blend: blend)
}

private func sgLayerImage(_ side: Int, _ draw: (CGContext) -> Void) -> CGImage? {
    guard let context = sgMakeContext(side) else {
        return nil
    }
    draw(context)
    return context.makeImage()
}

private let sgCIContext = CIContext(options: nil)

// Draws into a separate layer, blurs it (CSS filter: blur(radius)) and composites it.
private func sgDrawBlurred(_ context: CGContext, side: Int, radius: CGFloat, blend: CGBlendMode = .normal, alpha: CGFloat = 1.0, _ draw: (CGContext) -> Void) {
    guard let layer = sgMakeContext(side) else {
        return
    }
    draw(layer)
    guard let image = layer.makeImage() else {
        return
    }
    var result = image
    if radius > 0.3, let filter = CIFilter(name: "CIGaussianBlur") {
        let input = CIImage(cgImage: image)
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        if let output = filter.outputImage?.cropped(to: input.extent), let blurred = sgCIContext.createCGImage(output, from: input.extent) {
            result = blurred
        }
    }
    sgDrawImage(context, result, side: side, blend: blend, alpha: alpha)
}

private func sgCircle(_ c: CGPoint, _ r: CGFloat) -> CGRect {
    return CGRect(x: c.x - r, y: c.y - r, width: r * 2.0, height: r * 2.0)
}

private func sgLerpStops(_ colors: [UInt32], _ t: CGFloat) -> UInt32 {
    if colors.count == 1 {
        return colors[0]
    }
    let position = max(0.0, min(1.0, t)) * CGFloat(colors.count - 1)
    let i = min(colors.count - 2, Int(position))
    return sgLerpRgb(colors[i], colors[i + 1], position - CGFloat(i))
}

// Conic gradient (canvas createConicGradient(rot, c, c)) inside the current clip.
private func sgFillConic(_ context: CGContext, center: CGPoint, radius: CGFloat, rot: CGFloat, colors: [UInt32], alpha: CGFloat) {
    let segments = 180
    for i in 0 ..< segments {
        let t0 = CGFloat(i) / CGFloat(segments)
        let t1 = CGFloat(i + 1) / CGFloat(segments)
        let a0 = rot + t0 * sgTau - 0.006
        let a1 = rot + t1 * sgTau + 0.006
        context.beginPath()
        context.move(to: center)
        context.addLine(to: CGPoint(x: center.x + radius * cos(a0), y: center.y + radius * sin(a0)))
        context.addLine(to: CGPoint(x: center.x + radius * cos(a1), y: center.y + radius * sin(a1)))
        context.closePath()
        context.setFillColor(sgColor(sgLerpStops(colors, (t0 + t1) * 0.5), alpha))
        context.fillPath()
    }
}

// Strokes path with a conic gradient.
private func sgStrokeConic(_ context: CGContext, path: CGPath, lineWidth: CGFloat, lineCap: CGLineCap, center: CGPoint, rot: CGFloat, colors: [UInt32], alpha: CGFloat = 1.0) {
    context.saveGState()
    context.addPath(path)
    context.setLineWidth(lineWidth)
    context.setLineCap(lineCap)
    context.replacePathWithStrokedPath()
    context.clip()
    sgFillConic(context, center: center, radius: center.x * 2.0, rot: rot, colors: colors, alpha: alpha)
    context.restoreGState()
}

private func sgStar4Path(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ rot: CGFloat) -> CGPath {
    let k = r * 0.16
    let transform = CGAffineTransform(translationX: x, y: y).rotated(by: rot)
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 0.0, y: -r), transform: transform)
    path.addQuadCurve(to: CGPoint(x: r, y: 0.0), control: CGPoint(x: k, y: -k), transform: transform)
    path.addQuadCurve(to: CGPoint(x: 0.0, y: r), control: CGPoint(x: k, y: k), transform: transform)
    path.addQuadCurve(to: CGPoint(x: -r, y: 0.0), control: CGPoint(x: -k, y: k), transform: transform)
    path.addQuadCurve(to: CGPoint(x: 0.0, y: -r), control: CGPoint(x: -k, y: -k), transform: transform)
    path.closeSubpath()
    return path
}

// frames.js sparkle(): a white 4-point star plus a smaller one at 45 degrees, glowing (a sprite of
// sgSparkleSide px for a star of sgSparkleR px).
private let sgSparkleR: CGFloat = 20.0
private let sgSparkleSide: Int = 72

private func sgSparkleSprite(_ glow: UInt32) -> CGImage? {
    return sgLayerImage(sgSparkleSide) { context in
        let m = CGFloat(sgSparkleSide) / 2.0
        context.setShadow(offset: .zero, blur: sgSparkleR * 1.6, color: sgColor(glow))
        context.addPath(sgStar4Path(m, m, sgSparkleR, 0.0))
        context.setFillColor(sgColor(0xffffff))
        context.fillPath()
        context.addPath(sgStar4Path(m, m, sgSparkleR * 0.55, sgPi / 4.0))
        context.setFillColor(sgColor(0xffffff, 0.85))
        context.fillPath()
    }
}

private func sgDrawSparkle(_ context: CGContext, _ sprite: CGImage?, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ rot: CGFloat, alpha: CGFloat) {
    if alpha <= 0.01 || r <= 0.0 {
        return
    }
    sgDrawSprite(context, sprite, center: CGPoint(x: x, y: y), size: CGFloat(sgSparkleSide) * r / sgSparkleR, rotation: rot, alpha: alpha)
}

// Removes everything under the photo (the canvas draws the photo over these layers).
private func sgClearPhoto(_ context: CGContext, center: CGPoint, radius: CGFloat) {
    context.saveGState()
    context.setBlendMode(.clear)
    context.fillEllipse(in: sgCircle(center, radius))
    context.restoreGState()
}

// ------------------------------------------------------------------ pre-rendered parts of one look and size

private final class SGFrameParts {
    let look: SGFrameLook
    let side: Int
    let s: CGFloat
    let u: CGFloat
    let c: CGPoint
    var strip: [CGImage] = []
    var under: CGImage?
    var over: CGImage?
    var rot1: CGImage?
    var rot2: CGImage?
    var sprite: CGImage?
    var glowDot: CGImage?
    var planet: CGImage?
    var planetSide: CGFloat = 0.0
    var metalDisc: CGImage?
    var metalClip: CGPath?
    var facets: [CGPath] = []
    var jewel: CGPoint = .zero
    var earOuter: CGPath?
    var earInner: CGPath?
    var halo: CGImage?

    init(look: SGFrameLook, side: Int, stripCount: Int) {
        self.look = look
        self.side = side
        self.s = CGFloat(side)
        self.u = self.s / 100.0
        self.c = CGPoint(x: self.s / 2.0, y: self.s / 2.0)
        switch look.style {
        case "inferno":
            sgBuildInferno(self, stripCount: stripCount)
        case "pixel":
            break
        case "solitaire":
            sgBuildSolitaire(self)
        case "cosmos":
            sgBuildCosmos(self)
        case "neko":
            sgBuildNeko(self)
        case "angel":
            sgBuildAngel(self)
        case "devil":
            sgBuildDevil(self)
        default:
            sgBuildFrost(self)
        }
    }

    // The whole frame at loop phase p (0..1).
    func draw(_ context: CGContext, phase p: CGFloat) {
        switch self.look.style {
        case "inferno":
            sgDrawInferno(context, self, p)
        case "pixel":
            sgDrawPixel(context, self, state: min(sgFramePixelStates - 1, max(0, Int(floor(p * CGFloat(sgFramePixelStates) + 0.001)))))
        case "solitaire":
            sgDrawSolitaire(context, self, p)
        case "cosmos":
            sgDrawCosmos(context, self, p)
        case "neko":
            sgDrawNeko(context, self, p)
        case "angel":
            sgDrawAngel(context, self, p)
        case "devil":
            sgDrawDevil(context, self, p)
        default:
            sgDrawFrost(context, self, p)
        }
    }
}

// ------------------------------------------------------------------ inferno

private let sgEmbers: [(CGFloat, CGFloat)] = {
    var r = SGFrameRng(11)
    var result: [(CGFloat, CGFloat)] = []
    for _ in 0 ..< 16 {
        let th0 = r.next() * sgTau
        let off = r.next()
        result.append((th0, off))
    }
    return result
}()

private func sgInfernoFlame(_ th: CGFloat, _ k: CGFloat, _ w: CGFloat) -> CGFloat {
    let v1: CGFloat = 0.42 * sin(9.0 * th - 2.0 * w + k)
    let v2: CGFloat = 0.33 * sin(14.0 * th + 3.0 * w + 2.0 * k)
    let v3: CGFloat = 0.25 * sin(23.0 * th - 5.0 * w + 1.0 + k)
    let up: CGFloat = 1.0 + 0.55 * max(0.0, -sin(th))
    return pow(max(0.0, v1 + v2 + v3 + 0.45) / 1.45, 1.6) * up
}

// The three additive flame layers (blurred) at loop phase p, with the photo disc cut out.
private func sgInfernoFlames(_ L: SGFrameParts, _ p: CGFloat) -> CGImage? {
    let side = L.side
    let u = L.u
    let c = L.c
    let a = 36.0 * u
    let g = L.look.g
    let w = sgTau * p
    let P = sgInfernoPal[max(0, min(sgInfernoPal.count - 1, L.look.palette))]
    return sgLayerImage(side) { context in
        func layer(_ base: CGFloat, _ amp: CGFloat, _ k: CGFloat, _ colors: [CGColor], _ locations: [CGFloat], _ blur: CGFloat) {
            sgDrawBlurred(context, side: side, radius: blur, blend: .plusLighter) { l in
                let path = CGMutablePath()
                for i in 0 ... 240 {
                    let th = CGFloat(i) / 240.0 * sgTau
                    let r = a + base + amp * sgInfernoFlame(th, k, w)
                    let point = CGPoint(x: c.x + r * cos(th), y: c.y + r * sin(th))
                    if i == 0 {
                        path.move(to: point)
                    } else {
                        path.addLine(to: point)
                    }
                }
                path.closeSubpath()
                path.addEllipse(in: sgCircle(c, a - 2.0 * u))
                l.addPath(path)
                l.clip(using: .evenOdd)
                if let gradient = sgGradient(colors, locations) {
                    l.drawRadialGradient(gradient, startCenter: c, startRadius: a - 2.0 * u, endCenter: c, endRadius: a + base + amp * 1.5, options: [])
                }
            }
        }
        layer(4.0 * u, 12.0 * u, 0.0, [sgColor(P[0], 0.9 * g), sgColor(P[1], 0.55 * g), sgColor(P[2], 0.0)], [0.0, 0.55, 1.0], 2.2 * u)
        layer(3.0 * u, 9.0 * u, 1.7, [sgColor(P[3], 0.95), sgColor(P[4], 0.5), sgColor(P[5], 0.0)], [0.0, 0.5, 1.0], 1.2 * u)
        layer(1.5 * u, 5.0 * u, 3.1, [sgColor(P[6], 1.0), sgColor(P[7], 0.7), sgColor(P[8], 0.0)], [0.0, 0.45, 1.0], 0.6 * u)
        sgClearPhoto(context, center: c, radius: a)
    }
}

private func sgBuildInferno(_ L: SGFrameParts, stripCount: Int) {
    let side = L.side
    let u = L.u
    let c = L.c
    let a = 36.0 * u
    let g = L.look.g
    let P = sgInfernoPal[max(0, min(sgInfernoPal.count - 1, L.look.palette))]
    var strip: [CGImage] = []
    let count = max(1, stripCount)
    for i in 0 ..< count {
        if let image = sgInfernoFlames(L, CGFloat(i) / CGFloat(count)) {
            strip.append(image)
        }
    }
    L.strip = strip
    L.over = sgLayerImage(side) { context in
        // heat glow over the photo edge
        context.saveGState()
        context.addEllipse(in: sgCircle(c, a))
        context.clip()
        if let gradient = sgGradient([sgColor(P[9], 0.0), sgColor(P[9], 0.5 * g)], [0.0, 1.0]) {
            context.drawRadialGradient(gradient, startCenter: c, startRadius: a * 0.7, endCenter: c, endRadius: a, options: [])
        }
        context.restoreGState()
        sgDrawBlurred(context, side: side, radius: 0.8 * u) { l in
            l.setStrokeColor(sgColor(P[10]))
            l.setLineWidth(2.2 * u)
            l.strokeEllipse(in: sgCircle(c, a))
        }
        context.setStrokeColor(sgColor(P[11]))
        context.setLineWidth(0.8 * u)
        context.strokeEllipse(in: sgCircle(c, a + 0.3 * u))
    }
    // a soft dot for the ember glow
    L.glowDot = sgLayerImage(32) { context in
        let center = CGPoint(x: 16.0, y: 16.0)
        if let gradient = sgGradient([sgColor(P[14], 0.9), sgColor(P[14], 0.35), sgColor(P[14], 0.0)], [0.0, 0.45, 1.0]) {
            context.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: 16.0, options: [])
        }
    }
}

private func sgDrawInferno(_ context: CGContext, _ L: SGFrameParts, _ p: CGFloat) {
    let side = L.side
    let u = L.u
    let c = L.c
    let a = 36.0 * u
    let n = L.strip.count
    if n > 1 {
        // cross-fade of the two nearest flame frames (additive: the weights sum to an exact blend)
        let f = p * CGFloat(n)
        let i0 = Int(floor(f)) % n
        let i1 = (i0 + 1) % n
        let mix = f - floor(f)
        sgDrawImage(context, L.strip[i0], side: side, blend: .plusLighter, alpha: 1.0 - mix)
        if mix > 0.004 {
            sgDrawImage(context, L.strip[i1], side: side, blend: .plusLighter, alpha: mix)
        }
    } else if let first = L.strip.first {
        sgDrawImage(context, first, side: side, blend: .normal, alpha: 1.0)
    }
    if let over = L.over {
        sgDrawImage(context, over, side: side, blend: .normal, alpha: 1.0)
    }
    if !L.look.toggle1 {
        return
    }
    let P = sgInfernoPal[max(0, min(sgInfernoPal.count - 1, L.look.palette))]
    for i in 0 ..< sgEmbers.count {
        let (th0, off) = sgEmbers[i]
        let q = (p * CGFloat(1 + i % 2) + off).truncatingRemainder(dividingBy: 1.0)
        let alpha = sin(sgPi * q)
        if alpha <= 0.01 {
            continue
        }
        let th = th0 + 0.25 * sin(sgTau * q)
        let d = a + (3.0 + q * 13.0) * u
        let point = CGPoint(x: c.x + d * cos(th), y: c.y + d * sin(th) - q * 4.0 * u)
        let r = (0.6 + 0.6 * (1.0 - q)) * u
        sgDrawSprite(context, L.glowDot, center: point, size: (r + 2.0 * u) * 2.0, alpha: alpha * min(1.0, L.look.g))
        context.setFillColor(sgColor(i % 3 != 0 ? P[12] : P[13], alpha))
        context.fillEllipse(in: sgCircle(point, r))
    }
}

// ------------------------------------------------------------------ pixel

// The 30x30 art of state idx (12 stripe steps x 2 star phases = 24 states per loop).
private func sgDrawPixel(_ context: CGContext, _ L: SGFrameParts, state idx: Int) {
    let n = 30
    let cell = L.s / CGFloat(n)
    let cc = CGFloat(n) / 2.0
    let ra: CGFloat = 12.4
    let P = sgPixelPal[max(0, min(sgPixelPal.count - 1, L.look.palette))]
    let g = L.look.g
    let outline: UInt32 = 0x120a1f
    var pal: [UInt32] = []
    for i in 0 ..< 7 {
        if g < 1.0 {
            pal.append(sgLerpRgb(P[i], sgShade(P[i]), (1.0 - g) * 0.6))
        } else {
            pal.append(sgLerpRgb(P[i], 0xffffff, (g - 1.0) * 0.45))
        }
    }
    let step = idx / 2
    // the photo is a circle: fill the strip between it and the stepped inner outline
    context.saveGState()
    context.setStrokeColor(sgColor(outline))
    context.setLineWidth(0.55 * cell)
    context.strokeEllipse(in: sgCircle(L.c, (ra - 2.0 + 0.25) * cell))
    context.restoreGState()
    context.saveGState()
    context.setShouldAntialias(false)
    func fill(_ x: Int, _ y: Int, _ color: CGColor) {
        context.setFillColor(color)
        context.fill(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell + 0.02, height: cell + 0.02))
    }
    for y in 0 ..< n {
        for x in 0 ..< n {
            let dx = CGFloat(x) + 0.5 - cc
            let dy = CGFloat(y) + 0.5 - cc
            let d = sqrt(dx * dx + dy * dy)
            if d >= ra - 1.6 && d < ra + 1.1 {
                var color = pal[(((x + y) / 3 - step) % 7 + 7) % 7]
                if d < ra - 0.6 {
                    color = sgShade(color)
                }
                fill(x, y, sgColor(color))
            } else if (d >= ra + 1.1 && d < ra + 2.05) || (d >= ra - 2.5 && d < ra - 1.6) {
                fill(x, y, sgColor(outline))
            }
        }
    }
    if L.look.toggle1 {
        let stars: [(Int, Int, Int)] = [(3, 4, 0), (26, 3, 6), (27, 26, 12), (3, 26, 18)]
        for (x, y, o) in stars {
            let on = ((idx + o) % 24) < 12
            let big = ((2 * idx + o) % 24) < 12
            let color: UInt32 = on ? P[7] : P[8]
            for (i, j) in [(0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)] {
                fill(x + i, y + j, sgColor(color))
            }
            if big {
                for (i, j) in [(0, 0), (2, 0), (-2, 0), (0, 2), (0, -2)] {
                    if i == 0 && j == 0 {
                        fill(x, y, sgColor(sgLerpRgb(color, 0xffffff, 0.9)))
                    } else {
                        fill(x + i, y + j, sgColor(0xffffff, 0.9))
                    }
                }
            }
        }
    }
    context.restoreGState()
}

// ------------------------------------------------------------------ solitaire

private func sgGemAngle(_ L: SGFrameParts) -> CGFloat {
    switch L.look.gemPos {
    case 1:
        return -sgPi / 2.0
    case 2:
        return 0.0
    default:
        return sgPi / 2.0
    }
}

private func sgHasGem(_ L: SGFrameParts) -> Bool {
    return L.look.gem >= 0 && L.look.gem < sgGemPal.count
}

// The two metal lines (inner 1.7u, outer 0.9u), open at the gem.
private func sgSolitaireArcs(_ L: SGFrameParts) -> [(CGPath, CGFloat)] {
    let u = L.u
    let c = L.c
    let a = 40.5 * u
    let r1 = a + 0.6 * u
    let r2 = a + 4.6 * u
    let gemAngle = sgGemAngle(L)
    let inner = CGMutablePath()
    let outer = CGMutablePath()
    if sgHasGem(L) {
        inner.addArc(center: c, radius: r1, startAngle: gemAngle + 0.19, endAngle: gemAngle - 0.19 + sgTau, clockwise: false)
        outer.addArc(center: c, radius: r2, startAngle: gemAngle + 0.23, endAngle: gemAngle - 0.23 + sgTau, clockwise: false)
    } else {
        inner.addEllipse(in: sgCircle(c, r1))
        outer.addEllipse(in: sgCircle(c, r2))
    }
    return [(inner as CGPath, 1.7 * u), (outer as CGPath, 0.9 * u)]
}

private func sgBuildSolitaire(_ L: SGFrameParts) {
    let side = L.side
    let u = L.u
    let c = L.c
    let a = 40.5 * u
    let r1 = a + 0.6 * u
    let r2 = a + 4.6 * u
    let M = sgMetalPal[max(0, min(sgMetalPal.count - 1, L.look.palette))]
    let gemAngle = sgGemAngle(L)
    let arcs = sgSolitaireArcs(L)
    // under: the line shadows (the live metal lines cover the dark lines drawn with them)
    L.under = sgLayerImage(side) { context in
        for (path, width) in arcs {
            context.saveGState()
            context.setShadow(offset: .zero, blur: 1.5 * u, color: sgColor(0x000000, min(0.8, 0.45 * max(0.6, L.look.g))))
            context.addPath(path)
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setStrokeColor(sgColor(M[0]))
            context.strokePath()
            context.restoreGState()
        }
    }
    // the rotating shine: a conic disc, drawn through the stroked lines
    L.metalDisc = sgLayerImage(side) { context in
        sgFillConic(context, center: c, radius: L.s, rot: 0.0, colors: Array(M[0 ..< 9]), alpha: 1.0)
    }
    let clip = CGMutablePath()
    for (path, width) in arcs {
        clip.addPath(path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10.0))
    }
    L.metalClip = clip
    // over: accent dots and the gem bezel
    if sgHasGem(L) {
        let off = (r1 + r2) / 2.0 + (L.look.gemPos == 0 ? 1.2 * u : 0.0)
        L.jewel = CGPoint(x: c.x + off * cos(gemAngle), y: c.y + off * sin(gemAngle))
    }
    let jewel = L.jewel
    let R = 5.4 * u
    L.over = sgLayerImage(side) { context in
        for angle in [gemAngle + 0.68 * sgPi, gemAngle - 0.68 * sgPi] {
            context.setFillColor(sgColor(M[9]))
            context.fillEllipse(in: sgCircle(CGPoint(x: c.x + r2 * cos(angle), y: c.y + r2 * sin(angle)), 1.1 * u))
        }
        if !sgHasGem(L) {
            return
        }
        context.saveGState()
        context.translateBy(x: jewel.x, y: jewel.y)
        context.saveGState()
        context.setShadow(offset: .zero, blur: R * 0.6, color: sgColor(0x000000, 0.55))
        context.setFillColor(sgColor(M[10]))
        context.fillEllipse(in: sgCircle(.zero, R * 1.22))
        context.restoreGState()
        let bezel = CGMutablePath()
        bezel.addEllipse(in: sgCircle(.zero, R * 1.13))
        context.addPath(bezel)
        context.setLineWidth(R * 0.18)
        context.replacePathWithStrokedPath()
        context.clip()
        if let gradient = sgGradient([sgColor(M[11]), sgColor(M[12])], [0.0, 1.0]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: -R * 1.2), end: CGPoint(x: 0.0, y: R * 1.2), options: [])
        }
        context.restoreGState()
    }
    if sgHasGem(L) {
        // facet paths (live colours), in box coordinates
        let rt = R * 0.52
        func point(_ r: CGFloat, _ angle: CGFloat) -> CGPoint {
            return CGPoint(x: jewel.x + r * cos(angle), y: jewel.y + r * sin(angle))
        }
        var facets: [CGPath] = []
        for i in 0 ..< 8 {
            let a0 = CGFloat(i) / 8.0 * sgTau - sgPi / 2.0
            let a1 = CGFloat(i + 1) / 8.0 * sgTau - sgPi / 2.0
            let am = (a0 + a1) / 2.0
            let tri = CGMutablePath()
            tri.move(to: point(R, a0))
            tri.addLine(to: point(R, am))
            tri.addLine(to: point(rt, a0))
            tri.closeSubpath()
            let quad = CGMutablePath()
            quad.move(to: point(R, am))
            quad.addLine(to: point(R, a1))
            quad.addLine(to: point(rt, a1))
            quad.addLine(to: point(rt, a0))
            quad.closeSubpath()
            facets.append(tri)
            facets.append(quad)
        }
        L.facets = facets
        L.sprite = sgSparkleSprite(sgGemPal[L.look.gem][12])
    }
}

private func sgDrawSolitaire(_ context: CGContext, _ L: SGFrameParts, _ p: CGFloat) {
    let side = L.side
    let u = L.u
    if let under = L.under {
        sgDrawImage(context, under, side: side, blend: .normal, alpha: 1.0)
    }
    if let clip = L.metalClip {
        context.saveGState()
        context.addPath(clip)
        context.clip(using: .winding)
        sgDrawRotated(context, L.metalDisc, side: side, angle: sgTau * p)
        context.restoreGState()
    }
    if let over = L.over {
        sgDrawImage(context, over, side: side, blend: .normal, alpha: 1.0)
    }
    if L.facets.count != 16 || !sgHasGem(L) {
        return
    }
    let G = sgGemPal[L.look.gem]
    for i in 0 ..< 8 {
        let am = (CGFloat(i) + 0.5) / 8.0 * sgTau - sgPi / 2.0
        let lum: CGFloat = 0.5 + 0.5 * cos(am * 3.0 + sgTau * p + 0.6)
        context.addPath(L.facets[i * 2])
        context.setFillColor(sgColor(sgLerpRgb(G[0], G[1], lum)))
        context.fillPath()
        context.addPath(L.facets[i * 2 + 1])
        context.setFillColor(sgColor(G[2 + (i + 3) % 8], 0.4 + 0.6 * (1.0 - lum)))
        context.fillPath()
    }
    // table
    let R = 5.4 * u
    let rt = R * 0.52
    let jewel = L.jewel
    let table = CGMutablePath()
    for i in 0 ..< 8 {
        let angle = CGFloat(i) / 8.0 * sgTau - sgPi / 2.0
        let point = CGPoint(x: jewel.x + rt * cos(angle), y: jewel.y + rt * sin(angle))
        if i == 0 {
            table.move(to: point)
        } else {
            table.addLine(to: point)
        }
    }
    table.closeSubpath()
    context.saveGState()
    context.addPath(table)
    context.clip()
    if let gradient = sgGradient([sgColor(G[10]), sgColor(G[11])], [0.0, 1.0]) {
        context.drawLinearGradient(gradient, start: CGPoint(x: jewel.x - rt, y: jewel.y - rt), end: CGPoint(x: jewel.x + rt, y: jewel.y + rt), options: [])
    }
    context.restoreGState()
    context.addPath(table)
    context.setStrokeColor(sgColor(0x5a6473, 0.5))
    context.setLineWidth(R * 0.06)
    context.strokePath()
    // the flash
    let f = max(0.0, sin(sgPi * min(1.0, max(0.0, (p - 0.35) / 0.3))))
    let k = min(1.3, max(0.4, L.look.g))
    sgDrawSparkle(context, L.sprite, jewel.x + 1.6 * u, jewel.y - 1.8 * u, (1.0 + 7.0 * f) * u * k, sgPi * p, alpha: f)
}

// ------------------------------------------------------------------ cosmos

private struct SGCosmosStar {
    let angle: CGFloat
    let d: CGFloat
    let big: Bool
    let o: CGFloat
    let r: CGFloat
}

private let sgCosmosStars: [SGCosmosStar] = {
    var r = SGFrameRng(3)
    var result: [SGCosmosStar] = []
    for _ in 0 ..< 42 {
        let angle = r.next() * sgTau
        let d = 0.5 + r.next() * 10.5
        let big = r.next() < 0.18
        let o = r.next()
        var radius: CGFloat = 0.0
        if !big {
            radius = 0.35 + 0.45 * r.next()
        }
        result.append(SGCosmosStar(angle: angle, d: d, big: big, o: o, r: radius))
    }
    return result
}()

private func sgBuildCosmos(_ L: SGFrameParts) {
    let side = L.side
    let u = L.u
    let c = L.c
    let a = 38.5 * u
    let g = L.look.g
    let P = sgCosmosPal[max(0, min(sgCosmosPal.count - 1, L.look.palette))]
    let neb: [UInt32] = [P[0], P[1], P[2], P[3], P[0]]
    let colors = neb + Array(neb[1...]) + Array(neb[1...])
    L.rot1 = sgLayerImage(side) { context in
        let ring = CGMutablePath()
        ring.addEllipse(in: sgCircle(c, a + 3.0 * u))
        sgDrawBlurred(context, side: side, radius: 3.5 * u, alpha: min(1.0, 0.35 + 0.65 * g)) { l in
            sgStrokeConic(l, path: ring, lineWidth: 12.0 * u, lineCap: .butt, center: c, rot: 0.0, colors: colors)
        }
        sgClearPhoto(context, center: c, radius: a)
    }
    L.rot2 = sgLayerImage(side) { context in
        let ring = CGMutablePath()
        ring.addEllipse(in: sgCircle(c, a + 2.5 * u))
        sgDrawBlurred(context, side: side, radius: 1.2 * u) { l in
            sgStrokeConic(l, path: ring, lineWidth: 4.0 * u, lineCap: .butt, center: c, rot: 1.0, colors: colors)
        }
        sgClearPhoto(context, center: c, radius: a)
    }
    L.over = sgLayerImage(side) { context in
        context.setStrokeColor(sgColor(P[4], 0.75))
        context.setLineWidth(0.7 * u)
        context.strokeEllipse(in: sgCircle(c, a + 0.2 * u))
    }
    L.sprite = sgSparkleSprite(P[5])
    // ringed planet: back half of the ring, the planet, front half
    let ps = max(4, Int(ceil(18.0 * u)))
    L.planetSide = CGFloat(ps)
    L.planet = sgLayerImage(ps) { context in
        let center = CGPoint(x: CGFloat(ps) / 2.0, y: CGFloat(ps) / 2.0)
        func ringHalf(_ start: CGFloat, _ alpha: CGFloat) {
            let path = CGMutablePath()
            let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: -0.4).scaledBy(x: 6.2 * u, y: 1.9 * u)
            path.addArc(center: .zero, radius: 1.0, startAngle: start, endAngle: start + sgPi, clockwise: false, transform: transform)
            context.addPath(path)
            context.setStrokeColor(sgColor(P[9], alpha))
            context.setLineWidth(0.8 * u)
            context.strokePath()
        }
        ringHalf(sgPi, 0.9)
        context.saveGState()
        context.setShadow(offset: .zero, blur: 4.0 * u * max(0.3, g), color: sgColor(P[10]))
        context.setFillColor(sgColor(P[7]))
        context.fillEllipse(in: sgCircle(center, 3.4 * u))
        context.restoreGState()
        context.saveGState()
        context.addEllipse(in: sgCircle(center, 3.4 * u))
        context.clip()
        if let gradient = sgGradient([sgColor(P[6]), sgColor(P[7]), sgColor(P[8])], [0.06, 0.5, 1.0]) {
            context.drawRadialGradient(gradient, startCenter: CGPoint(x: center.x - 1.2 * u, y: center.y - 1.2 * u), startRadius: 0.3 * u, endCenter: center, endRadius: 3.6 * u, options: [.drawsAfterEndLocation])
        }
        context.restoreGState()
        ringHalf(0.0, 0.95)
    }
}

private func sgDrawCosmos(_ context: CGContext, _ L: SGFrameParts, _ p: CGFloat) {
    let side = L.side
    let u = L.u
    let c = L.c
    let a = 38.5 * u
    sgDrawRotated(context, L.rot1, side: side, angle: sgTau * p / 3.0)
    sgDrawRotated(context, L.rot2, side: side, angle: -sgTau * p / 3.0, alpha: min(1.0, 0.6 * L.look.g), blend: .plusLighter)
    if let over = L.over {
        sgDrawImage(context, over, side: side, blend: .normal, alpha: 1.0)
    }
    for i in 0 ..< sgCosmosStars.count {
        let star = sgCosmosStars[i]
        let tw = 0.5 + 0.5 * sin(sgTau * (CGFloat(1 + i % 3) * p + star.o))
        let d = a + star.d * u
        let x = c.x + d * cos(star.angle)
        let y = c.y + d * sin(star.angle)
        if star.big {
            sgDrawSparkle(context, L.sprite, x, y, (1.2 + 2.6 * tw) * u, 0.0, alpha: 0.5 + 0.5 * tw)
        } else {
            context.setFillColor(sgColor(0xffffff, 0.35 + 0.65 * tw))
            context.fillEllipse(in: sgCircle(CGPoint(x: x, y: y), star.r * u))
        }
    }
    if L.look.toggle1 {
        let angle = sgTau * p - sgPi / 2.0
        let pr = a + 5.0 * u
        sgDrawSprite(context, L.planet, center: CGPoint(x: c.x + pr * cos(angle), y: c.y + pr * sin(angle)), size: L.planetSide)
    }
    if L.look.toggle2 {
        let q = (p - 0.55) / 0.2
        if q > 0.0 && q < 1.0 {
            let an = -2.4 + q * 0.9
            let d = a + 9.0 * u
            let sv = sin(sgPi * q)
            // the tail: an arc fading in towards the head
            context.saveGState()
            context.setLineWidth(0.8 * u)
            context.setLineCap(.butt)
            let segments = 12
            for j in 0 ..< segments {
                let t0 = CGFloat(j) / CGFloat(segments)
                let t1 = CGFloat(j + 1) / CGFloat(segments)
                context.beginPath()
                context.addArc(center: c, radius: d, startAngle: an - 0.6 + 0.6 * t0, endAngle: an - 0.6 + 0.6 * t1, clockwise: false)
                context.setStrokeColor(sgColor(0xffffff, 0.9 * t1 * sv))
                context.strokePath()
            }
            context.restoreGState()
            sgDrawSparkle(context, L.sprite, c.x + d * cos(an), c.y + d * sin(an), 2.2 * u, 0.0, alpha: sv)
        }
    }
}

// ------------------------------------------------------------------ frost

private struct SGFrostFlake {
    let x: CGFloat
    let off: CGFloat
    let size: CGFloat
}

private let sgFrostFlakes: [SGFrostFlake] = {
    var r = SGFrameRng(9)
    var result: [SGFrostFlake] = []
    for _ in 0 ..< 9 {
        let x = r.next()
        let off = r.next()
        let size = 1.6 + r.next() * 1.8
        result.append(SGFrostFlake(x: x, off: off, size: size))
    }
    return result
}()

private let sgFlakeR: CGFloat = 16.0
private let sgFlakeSide: Int = 48

private func sgFlakeSprite(glow: CGColor) -> CGImage? {
    return sgLayerImage(sgFlakeSide) { context in
        let m = CGFloat(sgFlakeSide) / 2.0
        let r = sgFlakeR
        context.translateBy(x: m, y: m)
        context.setStrokeColor(sgColor(0xffffff))
        context.setLineWidth(r * 0.22)
        context.setLineCap(.round)
        context.setShadow(offset: .zero, blur: r * 0.7, color: glow)
        for _ in 0 ..< 6 {
            context.rotate(by: sgTau / 6.0)
            context.move(to: .zero)
            context.addLine(to: CGPoint(x: 0.0, y: -r))
            context.move(to: CGPoint(x: 0.0, y: -r * 0.55))
            context.addLine(to: CGPoint(x: r * 0.28, y: -r * 0.8))
            context.move(to: CGPoint(x: 0.0, y: -r * 0.55))
            context.addLine(to: CGPoint(x: -r * 0.28, y: -r * 0.8))
        }
        context.strokePath()
    }
}

private func sgBuildFrost(_ L: SGFrameParts) {
    let side = L.side
    let u = L.u
    let c = L.c
    let a = 38.5 * u
    let rr = a + 1.5 * u
    let g = L.look.g
    let P = sgFrostPal[max(0, min(sgFrostPal.count - 1, L.look.palette))]
    let cap = L.look.toggle2
    // under: cold tint on the photo edge
    L.under = sgLayerImage(side) { context in
        context.addEllipse(in: sgCircle(c, a))
        context.clip()
        if let gradient = sgGradient([sgColor(P[8], 0.0), sgColor(P[8], min(0.75, 0.45 * g))], [0.0, 1.0]) {
            context.drawRadialGradient(gradient, startCenter: c, startRadius: a * 0.7, endCenter: c, endRadius: a, options: [])
        }
    }
    // rotating ice ring with its glow
    L.rot1 = sgLayerImage(side) { context in
        let ring = CGMutablePath()
        ring.addEllipse(in: sgCircle(c, rr))
        if g > 0.01 {
            context.saveGState()
            context.setShadow(offset: .zero, blur: 5.0 * u, color: sgColor(P[7], min(1.0, 0.8 * g)))
            context.addPath(ring)
            context.setLineWidth(3.6 * u)
            context.setStrokeColor(sgColor(P[1]))
            context.strokePath()
            context.restoreGState()
        }
        sgStrokeConic(context, path: ring, lineWidth: 3.6 * u, lineCap: .butt, center: c, rot: 0.0, colors: Array(P[0 ..< 7]))
    }
    // over: outline, crystals, snow cap, icicles
    L.over = sgLayerImage(side) { context in
        context.setStrokeColor(sgColor(P[15], 0.55))
        context.setLineWidth(0.5 * u)
        context.strokeEllipse(in: sgCircle(c, rr + 1.9 * u))

        var r = SGFrameRng(21)
        context.saveGState()
        context.setStrokeColor(sgColor(P[9], 0.95))
        context.setLineCap(.round)
        context.setLineWidth(0.55 * u)
        context.setShadow(offset: .zero, blur: 1.0 * u, color: sgColor(P[10], 0.6))
        for _ in 0 ..< 26 {
            let angle = r.next() * sgTau
            let len = (2.5 + r.next() * 5.0) * u
            if cap && angle > 3.75 && angle < 5.65 {
                continue
            }
            let d0 = rr + 1.2 * u
            let x0 = c.x + d0 * cos(angle)
            let y0 = c.y + d0 * sin(angle)
            let dx = cos(angle)
            let dy = sin(angle)
            context.move(to: CGPoint(x: x0, y: y0))
            context.addLine(to: CGPoint(x: x0 + dx * len, y: y0 + dy * len))
            for sign in [1.0, -1.0] as [CGFloat] {
                let bx = x0 + dx * len * 0.5
                let by = y0 + dy * len * 0.5
                let ba = angle + sign * 0.7
                context.move(to: CGPoint(x: bx, y: by))
                context.addLine(to: CGPoint(x: bx + cos(ba) * len * 0.4, y: by + sin(ba) * len * 0.4))
            }
        }
        context.strokePath()
        context.restoreGState()

        if !cap {
            return
        }
        // snow cap: union of blobs along the top arc, then icicles over the photo
        let a0 = sgPi * 1.2
        let a1 = sgPi * 1.8
        func capPath(_ scale: CGFloat, _ dy: CGFloat) -> CGPath {
            var rc = SGFrameRng(4)
            let path = CGMutablePath()
            for i in 0 ... 11 {
                let k = CGFloat(i) / 11.0
                let angle = a0 + (a1 - a0) * k
                let wave: CGFloat = 3.2 * sin(sgPi * k)
                let br: CGFloat = (2.6 + wave + rc.next() * 0.8) * u
                let d = rr + 1.2 * u + 0.4 * br
                path.addEllipse(in: sgCircle(CGPoint(x: c.x + d * cos(angle), y: c.y + d * sin(angle) + dy), br * scale))
            }
            return path
        }
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0.0, height: -1.2 * u), blur: 3.0 * u, color: sgColor(0x001431, 0.5))
        context.addPath(capPath(1.0, 0.0))
        context.setFillColor(sgColor(P[11]))
        context.fillPath(using: .winding)
        context.restoreGState()
        context.saveGState()
        context.addPath(capPath(0.92, -0.9 * u))
        context.clip(using: .winding)
        if let gradient = sgGradient([sgColor(0xffffff), sgColor(P[12])], [0.0, 1.0]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: c.y - rr - 10.0 * u), end: CGPoint(x: 0.0, y: c.y - rr + 4.0 * u), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        context.restoreGState()
        let icicles: [(CGFloat, CGFloat)] = [(1.32, 4.5), (1.42, 6.5), (1.5, 3.5), (1.57, 7.5), (1.66, 5.0), (1.73, 3.5)]
        for (k, len) in icicles {
            let angle = sgPi * k
            let x = c.x + (rr - 1.5 * u) * cos(angle)
            let y = c.y + (rr - 1.5 * u) * sin(angle)
            context.saveGState()
            context.beginPath()
            context.move(to: CGPoint(x: x - 1.2 * u, y: y - 0.5 * u))
            context.addLine(to: CGPoint(x: x + 1.2 * u, y: y - 0.5 * u))
            context.addLine(to: CGPoint(x: x, y: y + len * u))
            context.closePath()
            context.clip()
            if let gradient = sgGradient([sgColor(P[13], 0.95), sgColor(P[14], 0.4)], [0.0, 1.0]) {
                context.drawLinearGradient(gradient, start: CGPoint(x: x, y: y), end: CGPoint(x: x, y: y + len * u), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            context.restoreGState()
        }
    }
    L.sprite = sgFlakeSprite(glow: sgColor(P[16], 0.9))
}

private func sgDrawFrost(_ context: CGContext, _ L: SGFrameParts, _ p: CGFloat) {
    let side = L.side
    let s = L.s
    let u = L.u
    let c = L.c
    let a = 38.5 * u
    let rr = a + 1.5 * u
    if let under = L.under {
        sgDrawImage(context, under, side: side, blend: .normal, alpha: 1.0)
    }
    sgDrawRotated(context, L.rot1, side: side, angle: sgTau * p)
    if let over = L.over {
        sgDrawImage(context, over, side: side, blend: .normal, alpha: 1.0)
    }
    if L.look.toggle2 {
        // a drip of light running down one icicle
        let dq = (p * 2.0).truncatingRemainder(dividingBy: 1.0)
        let angle = sgPi * 1.57
        let ix = c.x + (rr - 1.5 * u) * cos(angle)
        let iy = c.y + (rr - 1.5 * u) * sin(angle)
        context.setFillColor(sgColor(0xffffff, sin(sgPi * dq)))
        context.fillEllipse(in: sgCircle(CGPoint(x: ix, y: iy + dq * 7.0 * u), 0.7 * u))
    }
    if L.look.toggle1 {
        for flake in sgFrostFlakes {
            let size = flake.size * u
            let q = (p + flake.off).truncatingRemainder(dividingBy: 1.0)
            let x = flake.x * s + sin(sgTau * (q + flake.off)) * 3.0 * u
            let y = -5.0 * u + q * (s + 10.0 * u)
            let dx = x - c.x
            let dy = y - c.y
            let inside = sqrt(dx * dx + dy * dy) < a - 2.0 * u
            sgDrawSprite(context, L.sprite, center: CGPoint(x: x, y: y), size: CGFloat(sgFlakeSide) * size / sgFlakeR, rotation: sgTau * q / 6.0, alpha: inside ? 140.0 / 255.0 : 242.0 / 255.0)
        }
    }
}

// ------------------------------------------------------------------ v3 shared (neko / angel / devil, frames-v3/frames.js)

// Photo radius of the v3 styles: smaller, so ears, halo, wings and horns fit the box.
private let sgV3AvatarU: CGFloat = 34.0

private func sgV3Palette(_ palettes: [[UInt32]], _ index: Int) -> [UInt32] {
    return palettes[max(0, min(palettes.count - 1, index))]
}

// A stroked circle with an optional glow (Android FrameRenderer.glowRing).
private func sgGlowRing(_ L: SGFrameParts, r: CGFloat, width: CGFloat, color: UInt32, glow: UInt32, glowBlur: CGFloat) -> CGImage? {
    let g = L.look.g
    let c = L.c
    return sgLayerImage(L.side) { context in
        if g > 0.01 {
            context.setShadow(offset: .zero, blur: glowBlur * g, color: sgColor(glow, min(1.0, 0.7 * g)))
        }
        context.setLineWidth(width)
        context.setStrokeColor(sgColor(color))
        context.strokeEllipse(in: sgCircle(c, r))
    }
}

// ------------------------------------------------------------------ v3 neko

// ear, ring (ear edge), inner ear / paw pads, glow, whiskers, light-theme outline
private let sgNekoPal: [[UInt32]] = [
    [0x2b2b33, 0xffb3d1, 0xff9ec4, 0xff96c8, 0xffe1ee, 0xd06a96],
    [0x16161a, 0x4a4a56, 0xff9ec4, 0x9a9ab4, 0xd8d8e6, 0x2a2a32],
    [0xf6f6f8, 0xffffff, 0xffc4d8, 0xffffff, 0xffffff, 0x9a9aa6],
    [0xe07a26, 0xffb066, 0xffd0a8, 0xff9a3c, 0xfff0dc, 0xb05a14],
    [0x7a5ac4, 0xc9b3ff, 0xf0c8ff, 0xb08cff, 0xf4ecff, 0x6a4ab4]
]

private func sgNekoEarPath(_ u: CGFloat, inner: Bool) -> CGPath {
    let path = CGMutablePath()
    if inner {
        path.move(to: CGPoint(x: -5.0 * u, y: 1.0 * u))
        path.addQuadCurve(to: CGPoint(x: 1.0 * u, y: -11.0 * u), control: CGPoint(x: -2.0 * u, y: -9.0 * u))
        path.addQuadCurve(to: CGPoint(x: 5.5 * u, y: 1.0 * u), control: CGPoint(x: 5.0 * u, y: -5.0 * u))
    } else {
        path.move(to: CGPoint(x: -10.0 * u, y: 3.0 * u))
        path.addQuadCurve(to: CGPoint(x: 1.0 * u, y: -17.0 * u), control: CGPoint(x: -4.0 * u, y: -14.0 * u))
        path.addQuadCurve(to: CGPoint(x: 10.0 * u, y: 3.0 * u), control: CGPoint(x: 7.0 * u, y: -8.0 * u))
    }
    path.closeSubpath()
    return path
}

private func sgBuildNeko(_ L: SGFrameParts) {
    let u = L.u
    let c = L.c
    let a = sgV3AvatarU * u
    let P = sgV3Palette(sgNekoPal, L.look.palette)
    L.rot1 = sgGlowRing(L, r: a + 1.6 * u, width: 2.4 * u, color: P[1], glow: P[3], glowBlur: 3.0 * u)
    let whiskers = L.look.toggle1
    L.over = sgLayerImage(L.side) { context in
        if whiskers {
            context.setLineCap(.round)
            context.setLineWidth(0.8 * u)
            context.setStrokeColor(sgColor(P[4]))
            for s in [-1.0, 1.0] as [CGFloat] {
                for k in [-1.0, 0.0, 1.0] as [CGFloat] {
                    context.move(to: CGPoint(x: c.x + s * (a + 3.0 * u), y: c.y + 4.0 * u + k * 3.0 * u))
                    context.addLine(to: CGPoint(x: c.x + s * (a + 10.0 * u), y: c.y + 3.0 * u + k * 4.5 * u))
                }
            }
            context.strokePath()
        }
    }
    L.earOuter = sgNekoEarPath(u, inner: false)
    L.earInner = sgNekoEarPath(u, inner: true)
}

private func sgDrawNeko(_ context: CGContext, _ L: SGFrameParts, _ p: CGFloat) {
    let side = L.side
    let u = L.u
    let c = L.c
    let a = sgV3AvatarU * u
    let P = sgV3Palette(sgNekoPal, L.look.palette)
    // the right ear twitches twice per loop
    let tw = pow(max(0.0, sin(sgTau * p * 2.0)), 8.0) * 0.25
    if let earOuter = L.earOuter, let earInner = L.earInner {
        for s in [-1.0, 1.0] as [CGFloat] {
            let base = -sgPi / 2.0 + s * 0.62
            context.saveGState()
            context.translateBy(x: c.x + a * cos(base), y: c.y + a * sin(base))
            context.rotate(by: base + sgPi / 2.0 + (s > 0.0 ? tw : 0.0))
            context.addPath(earOuter)
            context.setFillColor(sgColor(P[0]))
            context.fillPath()
            context.addPath(earOuter)
            context.setLineWidth(1.4 * u)
            context.setStrokeColor(sgColor(P[1]))
            context.strokePath()
            context.addPath(earInner)
            context.setFillColor(sgColor(P[2]))
            context.fillPath()
            context.restoreGState()
        }
    }
    if let rot1 = L.rot1 {
        sgDrawImage(context, rot1, side: side, blend: .normal, alpha: 1.0)
    }
    if let over = L.over {
        sgDrawImage(context, over, side: side, blend: .normal, alpha: 1.0)
    }
    if L.look.toggle2 {
        let py = c.y + a + 2.5 * u + sin(sgTau * p) * 0.6 * u
        context.setFillColor(sgColor(0x000000, 0.5))
        context.fillEllipse(in: CGRect(x: c.x - 5.4 * u, y: py - 3.6 * u, width: 10.8 * u, height: 8.2 * u))
        context.setFillColor(sgColor(0xffffff))
        context.fillEllipse(in: CGRect(x: c.x - 5.0 * u, y: py - 4.0 * u, width: 10.0 * u, height: 8.0 * u))
        context.setFillColor(sgColor(P[2]))
        context.fillEllipse(in: CGRect(x: c.x - 2.2 * u, y: py - 0.9 * u, width: 4.4 * u, height: 3.4 * u))
        context.fillEllipse(in: sgCircle(CGPoint(x: c.x - 2.6 * u, y: py - 2.2 * u), 0.9 * u))
        context.fillEllipse(in: sgCircle(CGPoint(x: c.x, y: py - 2.8 * u), 0.9 * u))
        context.fillEllipse(in: sgCircle(CGPoint(x: c.x + 2.6 * u, y: py - 2.2 * u), 0.9 * u))
    }
}

// ------------------------------------------------------------------ v3 angel

// halo light, halo mid, halo glow, ring, wing edge
private let sgAngelPal: [[UInt32]] = [
    [0xfff6c9, 0xffcf33, 0xffd84d, 0xfff4c2, 0xd9e4ff],
    [0xffffff, 0xb9c0cc, 0xe6ecf5, 0xf2f4f7, 0xd2d8e2],
    [0xffe6ef, 0xff8fb8, 0xffb3cf, 0xffe0ea, 0xffd6e6],
    [0xe6f6ff, 0x6cbcff, 0x9fd8ff, 0xdff2ff, 0xcfe8ff]
]

private func sgAngelWing(_ L: SGFrameParts, _ s: CGFloat, _ P: [UInt32]) -> CGImage? {
    let u = L.u
    let c = L.c
    let g = L.look.g
    return sgLayerImage(L.side) { context in
        context.translateBy(x: c.x + s * (sgV3AvatarU - 3.0) * u, y: c.y - 4.0 * u)
        for i in 0 ..< 4 {
            let k = CGFloat(i)
            context.saveGState()
            context.translateBy(x: s * (5.0 + k * 3.2) * u, y: (-4.0 + k * 3.4) * u)
            context.rotate(by: s * (0.5 + k * 0.25))
            let half = (9.5 - k * 1.4) * u
            let rect = CGRect(x: -half, y: -3.2 * u, width: half * 2.0, height: 6.4 * u)
            context.saveGState()
            if g > 0.01 {
                context.setShadow(offset: .zero, blur: 4.0 * u * g, color: sgColor(P[4], min(1.0, 0.8 * g)))
            }
            context.setFillColor(sgColor(0xffffff))
            context.fillEllipse(in: rect)
            context.restoreGState()
            context.setLineWidth(0.5 * u)
            context.setStrokeColor(sgColor(P[4]))
            context.strokeEllipse(in: rect)
            context.restoreGState()
        }
    }
}

private func sgBuildAngel(_ L: SGFrameParts) {
    let u = L.u
    let c = L.c
    let g = L.look.g
    let a = sgV3AvatarU * u
    let P = sgV3Palette(sgAngelPal, L.look.palette)
    L.rot1 = sgGlowRing(L, r: a + 1.2 * u, width: 1.2 * u, color: P[3], glow: P[2], glowBlur: 4.0 * u)
    if L.look.toggle1 {
        L.under = sgAngelWing(L, -1.0, P)
        L.over = sgAngelWing(L, 1.0, P)
    }
    // halo centred at the box centre: drawn moved up per frame
    L.halo = sgLayerImage(L.side) { context in
        let rect = CGRect(x: c.x - 15.0 * u, y: c.y - 4.0 * u, width: 30.0 * u, height: 8.0 * u)
        if g > 0.01 {
            context.saveGState()
            context.setShadow(offset: .zero, blur: 8.0 * u * g, color: sgColor(P[2], min(1.0, g)))
            context.setLineWidth(2.6 * u)
            context.setStrokeColor(sgColor(P[1]))
            context.strokeEllipse(in: rect)
            context.restoreGState()
        }
        context.saveGState()
        context.addEllipse(in: rect)
        context.setLineWidth(2.6 * u)
        context.replacePathWithStrokedPath()
        context.clip()
        if let gradient = sgGradient([sgColor(P[1]), sgColor(P[0]), sgColor(P[1])], [0.0, 0.5, 1.0]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: c.x - 16.0 * u, y: 0.0), end: CGPoint(x: c.x + 16.0 * u, y: 0.0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        context.restoreGState()
    }
    L.sprite = sgSparkleSprite(P[2])
}

private func sgDrawAngel(_ context: CGContext, _ L: SGFrameParts, _ p: CGFloat) {
    let side = L.side
    let u = L.u
    let c = L.c
    let a = sgV3AvatarU * u
    if L.look.toggle1 {
        // wings flap around their roots and stay outside the photo
        let fl = sin(sgTau * p) * 0.12
        let px = (sgV3AvatarU - 3.0) * u
        let py = c.y - 4.0 * u
        context.saveGState()
        context.addRect(CGRect(x: 0.0, y: 0.0, width: L.s, height: L.s))
        context.addEllipse(in: sgCircle(c, a))
        context.clip(using: .evenOdd)
        for s in [-1.0, 1.0] as [CGFloat] {
            guard let wing = s < 0.0 ? L.under : L.over else {
                continue
            }
            context.saveGState()
            context.translateBy(x: c.x + s * px, y: py)
            context.rotate(by: s * fl)
            context.translateBy(x: -(c.x + s * px), y: -py)
            sgDrawImage(context, wing, side: side, blend: .normal, alpha: 1.0)
            context.restoreGState()
        }
        context.restoreGState()
    }
    if let rot1 = L.rot1 {
        sgDrawImage(context, rot1, side: side, blend: .normal, alpha: 1.0)
    }
    let hy = c.y - a - 3.0 * u + sin(sgTau * p) * 1.2 * u
    if let halo = L.halo {
        context.saveGState()
        context.translateBy(x: 0.0, y: hy - c.y)
        sgDrawImage(context, halo, side: side, blend: .normal, alpha: 1.0)
        context.restoreGState()
    }
    if L.look.toggle2 {
        let sv = sin(sgTau * p)
        sgDrawSparkle(context, L.sprite, c.x + 13.0 * u * cos(sgTau * p), hy + 3.5 * u * sv, 2.4 * u, 0.0, alpha: max(0.0, sv))
    }
}

// ------------------------------------------------------------------ v3 devil

// ring dark, ring bright, ring accent, horn base, horn tip, tail, glow
private let sgDevilPal: [[UInt32]] = [
    [0x7a0010, 0xff2a2a, 0xff7a1a, 0x8a0012, 0xff3b30, 0xd0101e, 0xff2a1a],
    [0x3a0a5a, 0xb02aff, 0xff4fd8, 0x4a0a6a, 0xc04aff, 0x8a1ad0, 0xb02aff],
    [0x111111, 0x5a5a62, 0xff2a2a, 0x0a0a0c, 0x55555e, 0x2a2a30, 0xff2a1a],
    [0x0a4a10, 0x3aff4a, 0xc8ff3a, 0x0a5a14, 0x4aff5a, 0x20b030, 0x3aff4a]
]

private func sgBuildDevil(_ L: SGFrameParts) {
    let side = L.side
    let u = L.u
    let c = L.c
    let g = L.look.g
    let a = sgV3AvatarU * u
    let r = a + 1.8 * u
    let P = sgV3Palette(sgDevilPal, L.look.palette)
    // rotating fire ring
    L.rot1 = sgLayerImage(side) { context in
        let ring = CGMutablePath()
        ring.addEllipse(in: sgCircle(c, r))
        sgStrokeConic(context, path: ring, lineWidth: 2.0 * u, lineCap: .butt, center: c, rot: 0.0, colors: [P[0], P[1], P[2], P[1], P[0]])
    }
    // glow of the ring, pulsed by alpha
    L.rot2 = sgLayerImage(side) { context in
        sgDrawBlurred(context, side: side, radius: 4.0 * u) { l in
            l.setLineWidth(3.5 * u)
            l.setStrokeColor(sgColor(P[6], min(1.0, 0.9 * g)))
            l.strokeEllipse(in: sgCircle(c, r))
        }
    }
    // horns
    L.over = sgLayerImage(side) { context in
        for s in [-1.0, 1.0] as [CGFloat] {
            context.saveGState()
            context.translateBy(x: c.x + s * 13.0 * u, y: c.y - a + 3.0 * u)
            let horn = CGMutablePath()
            horn.move(to: CGPoint(x: -4.5 * u, y: 2.0 * u))
            horn.addQuadCurve(to: CGPoint(x: s * 7.0 * u, y: -15.0 * u), control: CGPoint(x: s * -2.0 * u, y: -8.0 * u))
            horn.addQuadCurve(to: CGPoint(x: 4.5 * u, y: 2.0 * u), control: CGPoint(x: s * 2.0 * u, y: -6.0 * u))
            horn.closeSubpath()
            if g > 0.01 {
                context.saveGState()
                context.setShadow(offset: .zero, blur: 4.0 * u * g, color: sgColor(P[6], min(1.0, 0.8 * g)))
                context.addPath(horn)
                context.setFillColor(sgColor(P[3]))
                context.fillPath()
                context.restoreGState()
            }
            context.saveGState()
            context.addPath(horn)
            context.clip()
            if let gradient = sgGradient([sgColor(P[3]), sgColor(P[4])], [0.0, 1.0]) {
                context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 2.0 * u), end: CGPoint(x: s * 6.0 * u, y: -15.0 * u), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            context.restoreGState()
            if P[3] == 0x0a0a0c {
                context.addPath(horn)
                context.setLineWidth(0.5 * u)
                context.setStrokeColor(sgColor(P[6], 0.7))
                context.strokePath()
            }
            context.restoreGState()
        }
    }
}

private func sgDrawDevil(_ context: CGContext, _ L: SGFrameParts, _ p: CGFloat) {
    let side = L.side
    let u = L.u
    let c = L.c
    let a = sgV3AvatarU * u
    let P = sgV3Palette(sgDevilPal, L.look.palette)
    let pulse: CGFloat = L.look.toggle2 ? 0.55 + 0.45 * (0.5 + 0.5 * sin(sgTau * p * 2.0)) : 1.0
    if let rot2 = L.rot2 {
        sgDrawImage(context, rot2, side: side, blend: .normal, alpha: pulse)
    }
    sgDrawRotated(context, L.rot1, side: side, angle: -sgTau * p)
    if let over = L.over {
        sgDrawImage(context, over, side: side, blend: .normal, alpha: 1.0)
    }
    if L.look.toggle1 {
        // swinging tail with an arrow tip
        let sw = sin(sgTau * p) * 2.5 * u
        let x0 = c.x + a * 0.7
        let y0 = c.y + a * 0.72
        context.saveGState()
        context.move(to: CGPoint(x: x0, y: y0))
        context.addCurve(to: CGPoint(x: x0 + 10.0 * u + sw, y: y0 - 8.0 * u), control1: CGPoint(x: x0 + 8.0 * u, y: y0 + 10.0 * u), control2: CGPoint(x: x0 + 14.0 * u + sw, y: y0 - 2.0 * u))
        context.setLineWidth(1.6 * u)
        context.setLineCap(.round)
        context.setStrokeColor(sgColor(P[5]))
        context.strokePath()
        context.restoreGState()
        let tx = x0 + 10.0 * u + sw
        let ty = y0 - 8.0 * u
        context.move(to: CGPoint(x: tx, y: ty - 3.5 * u))
        context.addLine(to: CGPoint(x: tx + 3.0 * u, y: ty + 1.5 * u))
        context.addLine(to: CGPoint(x: tx - 3.0 * u, y: ty + 1.5 * u))
        context.closePath()
        context.setFillColor(sgColor(P[1]))
        context.fillPath()
    }
}

// ------------------------------------------------------------------ frames and caches

// count frames of one loop (phase i / count); count 1 = the static frame (phase 0).
private func sgRenderFrames(_ look: SGFrameLook, pixelSide: Int, count: Int) -> [CGImage] {
    let parts = SGFrameParts(look: look, side: pixelSide, stripCount: count <= 1 ? 1 : sgFrameInfernoStrip)
    var images: [CGImage] = []
    for i in 0 ..< max(1, count) {
        autoreleasepool {
            if let context = sgMakeContext(pixelSide) {
                parts.draw(context, phase: CGFloat(i) / CGFloat(max(1, count)))
                if let image = context.makeImage() {
                    images.append(image)
                }
            }
        }
    }
    return images
}

private final class SGFrameImages {
    let images: [CGImage]

    init(_ images: [CGImage]) {
        self.images = images
    }
}

private let sgFrameCache: NSCache<NSString, SGFrameImages> = {
    let cache = NSCache<NSString, SGFrameImages>()
    cache.totalCostLimit = 64 * 1024 * 1024
    return cache
}()
private let sgFramePosterQueue = DispatchQueue(label: "org.staticgram.avatarFrames", qos: .userInitiated)
private let sgFrameAnimationQueue = DispatchQueue(label: "org.staticgram.avatarFrames.anim", qos: .utility)
// main thread only
private var sgFramePending: [String: [([CGImage]?) -> Void]] = [:]

// Cached frames of a look (main thread); nil = rendering, completion is called on the main thread.
private func sgFrameImages(_ look: SGFrameLook, pixelSide: Int, count: Int, key: String, completion: @escaping ([CGImage]?) -> Void) -> [CGImage]? {
    if let cached = sgFrameCache.object(forKey: key as NSString) {
        return cached.images
    }
    if sgFramePending[key] != nil {
        sgFramePending[key]?.append(completion)
        return nil
    }
    sgFramePending[key] = [completion]
    let queue = count <= 1 ? sgFramePosterQueue : sgFrameAnimationQueue
    queue.async {
        let images = sgRenderFrames(look, pixelSide: pixelSide, count: count)
        let box = SGFrameImages(images)
        let cost = max(1, images.count * pixelSide * pixelSide * 4)
        DispatchQueue.main.async {
            if !box.images.isEmpty {
                sgFrameCache.setObject(box, forKey: key as NSString, cost: cost)
            }
            let callbacks = sgFramePending.removeValue(forKey: key) ?? []
            for callback in callbacks {
                callback(box.images.isEmpty ? nil : box.images)
            }
        }
    }
    return nil
}

// Box side (points) of the frame around a photo of the given diameter.
func sgAvatarFrameBoxSide(style: String, photoDiameter: CGFloat) -> CGFloat {
    return ceil(photoDiameter * 0.5 * 100.0 / sgAvatarU(style))
}

// ------------------------------------------------------------------ view and the shared display link

final class SGAvatarFrameView: UIView {
    private var look: SGFrameLook?
    private var posterKey: String?
    private var animKey: String?
    private var animSide: Int = 0
    private var poster: CGImage?
    private var frames: [CGImage]?
    private var framesRequested = false
    private var shownIndex: Int = -1
    fileprivate private(set) var isAnimating = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.layer.contentsGravity = .resize
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // pixelSide: the frame box in pixels at the screen scale.
    func update(look: SGFrameLook, pixelSide: Int) {
        self.look = look
        let posterKey = "\(look.key)|\(pixelSide)"
        if self.posterKey != posterKey {
            self.posterKey = posterKey
            let cached = sgFrameImages(look, pixelSide: pixelSide, count: 1, key: posterKey, completion: { [weak self] images in
                guard let self = self, self.posterKey == posterKey else {
                    return
                }
                self.poster = images?.first
                self.refreshContents()
            })
            self.poster = cached?.first
        }
        let animSide = min(sgFrameAnimMaxSide, max(16, (pixelSide + 7) / 8 * 8))
        let animKey = "\(look.key)|a\(animSide)"
        if self.animKey != animKey {
            self.animKey = animKey
            self.animSide = animSide
            self.frames = nil
            self.framesRequested = false
            if self.isAnimating {
                self.requestFrames()
            }
        }
        self.refreshContents()
        SGAvatarFrameAnimator.shared.viewChanged(self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        SGAvatarFrameAnimator.shared.viewChanged(self)
    }

    fileprivate var wantsAnimation: Bool {
        return self.window != nil && (self.look?.anim ?? false)
    }

    fileprivate func setAnimating(_ value: Bool) {
        if self.isAnimating == value {
            return
        }
        self.isAnimating = value
        if value {
            self.requestFrames()
        }
        self.refreshContents()
    }

    private func requestFrames() {
        guard self.frames == nil, !self.framesRequested, let look = self.look, let animKey = self.animKey else {
            return
        }
        self.framesRequested = true
        let cached = sgFrameImages(look, pixelSide: self.animSide, count: look.frameCount, key: animKey, completion: { [weak self] images in
            guard let self = self, self.animKey == animKey else {
                return
            }
            self.frames = images
            self.refreshContents()
        })
        if let cached = cached {
            self.frames = cached
        }
    }

    fileprivate func tick(time: Double) {
        guard self.isAnimating, let frames = self.frames, !frames.isEmpty, let look = self.look else {
            return
        }
        let loop = (time * look.speed).truncatingRemainder(dividingBy: sgFrameLoopSeconds) / sgFrameLoopSeconds
        let index = min(frames.count - 1, max(0, Int(loop * Double(frames.count))))
        if index != self.shownIndex {
            self.shownIndex = index
            self.layer.contents = frames[index]
        }
    }

    private func refreshContents() {
        self.shownIndex = -1
        if self.isAnimating, let frames = self.frames, !frames.isEmpty {
            self.tick(time: CACurrentMediaTime())
        } else {
            self.layer.contents = self.poster ?? self.frames?.first
        }
    }

    // In a window, not hidden and inside the window bounds.
    fileprivate func isOnScreen() -> Bool {
        guard let window = self.window, !self.bounds.isEmpty else {
            return false
        }
        var current: UIView? = self
        while let view = current {
            if view.isHidden || view.alpha < 0.01 {
                return false
            }
            current = view.superview
        }
        return window.bounds.intersects(self.convert(self.bounds, to: window))
    }
}

private final class SGWeakFrameView {
    weak var view: SGAvatarFrameView?

    init(_ view: SGAvatarFrameView) {
        self.view = view
    }
}

private final class SGAvatarFrameAnimator: NSObject {
    static let shared = SGAvatarFrameAnimator()

    private var views: [SGWeakFrameView] = []
    private var displayLink: CADisplayLink?
    private var ticks: Int = 0
    private var needsSlots = true
    private var observers: [NSObjectProtocol] = []

    override init() {
        super.init()
        let center = NotificationCenter.default
        self.observers.append(center.addObserver(forName: NSNotification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: OperationQueue.main, using: { [weak self] _ in
            self?.motionChanged()
        }))
        self.observers.append(center.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: OperationQueue.main, using: { [weak self] _ in
            self?.motionChanged()
        }))
        // Settings > StaticGram > Animated frames (TelegramCore sgSettingsDidChangeNotification, same name)
        self.observers.append(center.addObserver(forName: Notification.Name("StaticGramSettingsDidChange"), object: nil, queue: OperationQueue.main, using: { [weak self] _ in
            guard let self else {
                return
            }
            self.animationSetting = SGAvatarFrameAnimator.readAnimationSetting()
            self.motionChanged()
        }))
    }

    // read on every display link tick: cached, refreshed on the settings notification
    private var animationSetting: Bool = SGAvatarFrameAnimator.readAnimationSetting()

    private static func readAnimationSetting() -> Bool {
        return (UserDefaults.standard.object(forKey: "sg_settings_frames_anim") as? Bool) ?? true
    }

    private var motionAllowed: Bool {
        return self.animationSetting && !ProcessInfo.processInfo.isLowPowerModeEnabled && !UIAccessibility.isReduceMotionEnabled
    }

    func viewChanged(_ view: SGAvatarFrameView) {
        let index = self.views.firstIndex(where: { $0.view === view })
        if view.wantsAnimation {
            if index == nil {
                self.views.append(SGWeakFrameView(view))
            }
        } else {
            if let index = index {
                self.views.remove(at: index)
            }
            view.setAnimating(false)
        }
        self.needsSlots = true
        self.updateLink()
    }

    private func motionChanged() {
        self.needsSlots = true
        if !self.motionAllowed {
            for item in self.views {
                item.view?.setAnimating(false)
            }
        }
        self.updateLink()
    }

    private func updateLink() {
        self.views.removeAll(where: { $0.view == nil })
        if !self.views.isEmpty && self.motionAllowed {
            if let displayLink = self.displayLink {
                displayLink.isPaused = false
            } else {
                let displayLink = CADisplayLink(target: self, selector: #selector(self.displayLinkEvent(_:)))
                if #available(iOS 15.0, *) {
                    displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 15.0, maximum: 30.0, preferred: 30.0)
                } else {
                    displayLink.preferredFramesPerSecond = 30
                }
                displayLink.add(to: RunLoop.main, forMode: RunLoop.Mode.common)
                self.displayLink = displayLink
            }
        } else {
            self.displayLink?.isPaused = true
        }
    }

    // At most sgFrameMaxAnimated visible views animate, in registration order.
    private func assignSlots() {
        self.views.removeAll(where: { $0.view == nil })
        var count = 0
        for item in self.views {
            guard let view = item.view else {
                continue
            }
            let animate = count < sgFrameMaxAnimated && view.wantsAnimation && view.isOnScreen()
            if animate {
                count += 1
            }
            view.setAnimating(animate)
        }
    }

    @objc private func displayLinkEvent(_ displayLink: CADisplayLink) {
        if !self.motionAllowed || self.views.isEmpty {
            self.motionChanged()
            return
        }
        self.ticks += 1
        if self.needsSlots || self.ticks % 15 == 0 {
            self.needsSlots = false
            self.assignSlots()
        }
        let time = CACurrentMediaTime()
        for item in self.views {
            item.view?.tick(time: time)
        }
    }
}
