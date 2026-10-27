import Foundation
import UIKit
import CoreImage
import Display
import TelegramCore

// StaticGram: avatar frames (Android AvatarFrames / FrameRenderer, frames-demo/CONTRACT.md), static version.
// Styles inferno / pixel / solitaire / cosmos / frost with their settings (palette, metal, gem, gempos,
// toggles, glow), drawn with CoreGraphics in a 100u box around a photo of avatarU(style) u radius, at the
// first frame of the Android animation. The frame is shown only where the avatar can show a story ring and
// only while there is no story ring (the story ring wins); the photo shrinks like it does for a story ring.

private let sgTau: CGFloat = CGFloat.pi * 2.0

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
    default:
        return 38.5
    }
}

private struct SGFrameLook {
    let style: String
    let palette: Int
    let gem: Int
    let gemPos: Int
    let toggle1: Bool
    let toggle2: Bool
    let g: CGFloat

    init(_ frame: SGAvatarFrame) {
        let params = frame.params
        func index(_ key: String, _ values: [String]) -> Int {
            if let value = params[key], let i = values.firstIndex(of: value) {
                return i
            }
            return 0
        }
        func flag(_ key: String) -> Bool {
            return params[key] != "0"
        }
        self.style = frame.style
        switch frame.style {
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
        self.g = CGFloat(glow) / 70.0
    }

    var key: String {
        return "\(self.style)|\(self.palette)|\(self.gem)|\(self.gemPos)|\(self.toggle1)|\(self.toggle2)|\(Int(self.g * 70.0))"
    }
}

private func sgColor(_ rgb: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((rgb >> 16) & 0xff) / 255.0
    let g = CGFloat((rgb >> 8) & 0xff) / 255.0
    let b = CGFloat(rgb & 0xff) / 255.0
    return UIColor(red: r, green: g, blue: b, alpha: max(0.0, min(1.0, alpha))).cgColor
}

private func sgLerpRgb(_ a: UInt32, _ b: UInt32, _ t: CGFloat) -> UInt32 {
    func channel(_ shift: UInt32) -> UInt32 {
        let ca = CGFloat((a >> shift) & 0xff)
        let cb = CGFloat((b >> shift) & 0xff)
        return UInt32(max(0.0, min(255.0, (ca + (cb - ca) * t).rounded())))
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

private func sgSparkle(_ context: CGContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ rot: CGFloat, glow: UInt32, alpha: CGFloat) {
    if alpha <= 0.01 || r <= 0.0 {
        return
    }
    context.saveGState()
    context.setAlpha(min(1.0, alpha))
    context.setShadow(offset: .zero, blur: r * 1.6, color: sgColor(glow))
    context.addPath(sgStar4Path(x, y, r, rot))
    context.setFillColor(sgColor(0xffffff))
    context.fillPath()
    context.addPath(sgStar4Path(x, y, r * 0.55, rot + CGFloat.pi / 4.0))
    context.setFillColor(sgColor(0xffffff, 0.85))
    context.fillPath()
    context.restoreGState()
}

// Removes everything under the photo (the canvas draws the photo over these layers).
private func sgClearPhoto(_ context: CGContext, center: CGPoint, radius: CGFloat) {
    context.saveGState()
    context.setBlendMode(.clear)
    context.fillEllipse(in: sgCircle(center, radius))
    context.restoreGState()
}

// ------------------------------------------------------------------ styles

private func sgDrawInferno(_ context: CGContext, side: Int, look: SGFrameLook) {
    let s = CGFloat(side)
    let u = s / 100.0
    let c = CGPoint(x: s / 2.0, y: s / 2.0)
    let a = 36.0 * u
    let g = look.g
    let P = sgInfernoPal[max(0, min(sgInfernoPal.count - 1, look.palette))]
    func flame(_ th: CGFloat, _ k: CGFloat) -> CGFloat {
        let v1: CGFloat = 0.42 * sin(9.0 * th + k)
        let v2: CGFloat = 0.33 * sin(14.0 * th + 2.0 * k)
        let v3: CGFloat = 0.25 * sin(23.0 * th + 1.0 + k)
        let v: CGFloat = v1 + v2 + v3
        let up: CGFloat = 1.0 + 0.55 * max(0.0, -sin(th))
        return pow(max(0.0, v + 0.45) / 1.45, 1.6) * up
    }
    func layer(_ base: CGFloat, _ amp: CGFloat, _ k: CGFloat, _ colors: [CGColor], _ locations: [CGFloat], _ blur: CGFloat) {
        sgDrawBlurred(context, side: side, radius: blur, blend: .plusLighter) { l in
            let path = CGMutablePath()
            for i in 0 ... 240 {
                let th = CGFloat(i) / 240.0 * sgTau
                let r = a + base + amp * flame(th, k)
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

    if look.toggle1 {
        var r = SGFrameRng(11)
        for i in 0 ..< 16 {
            let th0 = r.next() * sgTau
            let q = r.next()
            let th = th0 + 0.25 * sin(sgTau * q)
            let d = a + (3.0 + q * 13.0) * u
            context.saveGState()
            context.setShadow(offset: .zero, blur: 2.0 * u, color: sgColor(P[14]))
            context.setFillColor(sgColor(i % 3 != 0 ? P[12] : P[13], sin(CGFloat.pi * q)))
            context.fillEllipse(in: sgCircle(CGPoint(x: c.x + d * cos(th), y: c.y + d * sin(th) - q * 4.0 * u), (0.6 + 0.6 * (1.0 - q)) * u))
            context.restoreGState()
        }
    }
}

private func sgDrawPixel(_ context: CGContext, side: Int, look: SGFrameLook) {
    let s = CGFloat(side)
    let n = 30
    let cell = s / CGFloat(n)
    let cc = CGFloat(n) / 2.0
    let ra: CGFloat = 12.4
    let P = sgPixelPal[max(0, min(sgPixelPal.count - 1, look.palette))]
    let outline: UInt32 = 0x120a1f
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
                var color = P[((x + y) / 3) % 7]
                if d < ra - 0.6 {
                    color = sgShade(color)
                }
                fill(x, y, sgColor(color))
            } else if (d >= ra + 1.1 && d < ra + 2.05) || (d >= ra - 2.5 && d < ra - 1.6) {
                fill(x, y, sgColor(outline))
            }
        }
    }
    if look.toggle1 {
        let stars: [(Int, Int, Bool)] = [(3, 4, true), (26, 3, true), (27, 26, false), (3, 26, false)]
        for (x, y, on) in stars {
            let color = sgColor(on ? P[7] : P[8])
            for (i, j) in [(0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)] {
                fill(x + i, y + j, color)
            }
            if on {
                let white = sgColor(0xffffff, 0.9)
                for (i, j) in [(0, 0), (2, 0), (-2, 0), (0, 2), (0, -2)] {
                    fill(x + i, y + j, white)
                }
            }
        }
    }
    context.restoreGState()
}

private func sgDrawDiamond(_ context: CGContext, _ x: CGFloat, _ y: CGFloat, _ R: CGFloat, M: [UInt32], G: [UInt32]) {
    let n = 8
    let rt = R * 0.52
    context.saveGState()
    context.translateBy(x: x, y: y)
    context.saveGState()
    context.setShadow(offset: .zero, blur: R * 0.6, color: sgColor(0x000000, 0.55))
    context.setFillColor(sgColor(M[10]))
    context.fillEllipse(in: sgCircle(.zero, R * 1.22))
    context.restoreGState()
    let bezel = CGMutablePath()
    bezel.addEllipse(in: sgCircle(.zero, R * 1.13))
    context.saveGState()
    context.addPath(bezel)
    context.setLineWidth(R * 0.18)
    context.replacePathWithStrokedPath()
    context.clip()
    if let gradient = sgGradient([sgColor(M[11]), sgColor(M[12])], [0.0, 1.0]) {
        context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: -R * 1.2), end: CGPoint(x: 0.0, y: R * 1.2), options: [])
    }
    context.restoreGState()
    func point(_ r: CGFloat, _ angle: CGFloat) -> CGPoint {
        return CGPoint(x: r * cos(angle), y: r * sin(angle))
    }
    for i in 0 ..< n {
        let a0 = CGFloat(i) / CGFloat(n) * sgTau - CGFloat.pi / 2.0
        let a1 = CGFloat(i + 1) / CGFloat(n) * sgTau - CGFloat.pi / 2.0
        let am = (a0 + a1) / 2.0
        let lum: CGFloat = 0.5 + 0.5 * cos(am * 3.0 + 0.6)
        context.beginPath()
        context.move(to: point(R, a0))
        context.addLine(to: point(R, am))
        context.addLine(to: point(rt, a0))
        context.closePath()
        context.setFillColor(sgColor(sgLerpRgb(G[0], G[1], lum)))
        context.fillPath()
        context.beginPath()
        context.move(to: point(R, am))
        context.addLine(to: point(R, a1))
        context.addLine(to: point(rt, a1))
        context.addLine(to: point(rt, a0))
        context.closePath()
        context.setFillColor(sgColor(G[2 + (i + 3) % 8], 0.4 + 0.6 * (1.0 - lum)))
        context.fillPath()
    }
    let table = CGMutablePath()
    for i in 0 ..< n {
        let angle = CGFloat(i) / CGFloat(n) * sgTau - CGFloat.pi / 2.0
        if i == 0 {
            table.move(to: point(rt, angle))
        } else {
            table.addLine(to: point(rt, angle))
        }
    }
    table.closeSubpath()
    context.saveGState()
    context.addPath(table)
    context.clip()
    if let gradient = sgGradient([sgColor(G[10]), sgColor(G[11])], [0.0, 1.0]) {
        context.drawLinearGradient(gradient, start: CGPoint(x: -rt, y: -rt), end: CGPoint(x: rt, y: rt), options: [])
    }
    context.restoreGState()
    context.addPath(table)
    context.setStrokeColor(sgColor(0x5a6473, 0.5))
    context.setLineWidth(R * 0.06)
    context.strokePath()
    context.restoreGState()
}

private func sgDrawSolitaire(_ context: CGContext, side: Int, look: SGFrameLook) {
    let s = CGFloat(side)
    let u = s / 100.0
    let c = CGPoint(x: s / 2.0, y: s / 2.0)
    let a = 40.5 * u
    let r1 = a + 0.6 * u
    let r2 = a + 4.6 * u
    let M = sgMetalPal[max(0, min(sgMetalPal.count - 1, look.palette))]
    let hasGem = look.gem >= 0 && look.gem < sgGemPal.count
    let gemAngle: CGFloat
    switch look.gemPos {
    case 1:
        gemAngle = -CGFloat.pi / 2.0
    case 2:
        gemAngle = 0.0
    default:
        gemAngle = CGFloat.pi / 2.0
    }
    let inner = CGMutablePath()
    let outer = CGMutablePath()
    if hasGem {
        inner.addArc(center: c, radius: r1, startAngle: gemAngle + 0.19, endAngle: gemAngle - 0.19 + sgTau, clockwise: false)
        outer.addArc(center: c, radius: r2, startAngle: gemAngle + 0.23, endAngle: gemAngle - 0.23 + sgTau, clockwise: false)
    } else {
        inner.addEllipse(in: sgCircle(c, r1))
        outer.addEllipse(in: sgCircle(c, r2))
    }
    let metal = Array(M[0 ..< 9])
    for (path, width) in [(inner as CGPath, 1.7 * u), (outer as CGPath, 0.9 * u)] {
        context.saveGState()
        context.setShadow(offset: .zero, blur: 1.5 * u, color: sgColor(0x000000, 0.45))
        context.addPath(path)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setStrokeColor(sgColor(M[2]))
        context.strokePath()
        context.restoreGState()
        sgStrokeConic(context, path: path, lineWidth: width, lineCap: .round, center: c, rot: 0.0, colors: metal)
    }
    for angle in [-CGFloat.pi * 0.82, -CGFloat.pi * 0.18] {
        context.setFillColor(sgColor(M[9]))
        context.fillEllipse(in: sgCircle(CGPoint(x: c.x + r2 * cos(angle), y: c.y + r2 * sin(angle)), 1.1 * u))
    }
    if hasGem {
        let d = (r1 + r2) / 2.0 + 1.2 * u
        sgDrawDiamond(context, c.x + d * cos(gemAngle), c.y + d * sin(gemAngle), 5.4 * u, M: M, G: sgGemPal[look.gem])
    }
}

private func sgDrawCosmos(_ context: CGContext, side: Int, look: SGFrameLook) {
    let s = CGFloat(side)
    let u = s / 100.0
    let c = CGPoint(x: s / 2.0, y: s / 2.0)
    let a = 38.5 * u
    let g = look.g
    let P = sgCosmosPal[max(0, min(sgCosmosPal.count - 1, look.palette))]
    let neb: [UInt32] = [P[0], P[1], P[2], P[3], P[0]]
    let colors = neb + Array(neb[1...]) + Array(neb[1...])
    let ring1 = CGMutablePath()
    ring1.addEllipse(in: sgCircle(c, a + 3.0 * u))
    sgDrawBlurred(context, side: side, radius: 3.5 * u, alpha: min(1.0, g)) { l in
        sgStrokeConic(l, path: ring1, lineWidth: 12.0 * u, lineCap: .butt, center: c, rot: 0.0, colors: colors)
    }
    let ring2 = CGMutablePath()
    ring2.addEllipse(in: sgCircle(c, a + 2.5 * u))
    sgDrawBlurred(context, side: side, radius: 1.2 * u, blend: .plusLighter, alpha: 0.6) { l in
        sgStrokeConic(l, path: ring2, lineWidth: 4.0 * u, lineCap: .butt, center: c, rot: 1.0, colors: colors)
    }
    sgClearPhoto(context, center: c, radius: a)
    context.setStrokeColor(sgColor(P[4], 0.75))
    context.setLineWidth(0.7 * u)
    context.strokeEllipse(in: sgCircle(c, a + 0.2 * u))

    var r = SGFrameRng(3)
    for _ in 0 ..< 42 {
        let angle = r.next() * sgTau
        let d = a + (0.5 + r.next() * 10.5) * u
        let big = r.next() < 0.18
        let o = r.next()
        let tw = 0.5 + 0.5 * sin(sgTau * o)
        let x = c.x + d * cos(angle)
        let y = c.y + d * sin(angle)
        if big {
            sgSparkle(context, x, y, (1.2 + 2.6 * tw) * u, 0.0, glow: P[5], alpha: 0.5 + 0.5 * tw)
        } else {
            context.setFillColor(sgColor(0xffffff, 0.35 + 0.65 * tw))
            context.fillEllipse(in: sgCircle(CGPoint(x: x, y: y), (0.35 + 0.45 * r.next()) * u))
        }
    }

    if look.toggle1 {
        let pr = a + 5.0 * u
        let center = CGPoint(x: c.x, y: c.y - pr)
        func ringHalf(_ start: CGFloat, _ alpha: CGFloat) {
            let path = CGMutablePath()
            let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: -0.4).scaledBy(x: 6.2 * u, y: 1.9 * u)
            path.addArc(center: .zero, radius: 1.0, startAngle: start, endAngle: start + CGFloat.pi, clockwise: false, transform: transform)
            context.addPath(path)
            context.setStrokeColor(sgColor(P[9], alpha))
            context.setLineWidth(0.8 * u)
            context.strokePath()
        }
        ringHalf(CGFloat.pi, 0.9)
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

private func sgDrawFlake(_ context: CGContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ rot: CGFloat, alpha: CGFloat, glow: CGColor) {
    context.saveGState()
    context.translateBy(x: x, y: y)
    context.rotate(by: rot)
    context.setAlpha(alpha)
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
    context.restoreGState()
}

private func sgDrawFrost(_ context: CGContext, side: Int, look: SGFrameLook) {
    let s = CGFloat(side)
    let u = s / 100.0
    let c = CGPoint(x: s / 2.0, y: s / 2.0)
    let a = 38.5 * u
    let rr = a + 1.5 * u
    let g = look.g
    let P = sgFrostPal[max(0, min(sgFrostPal.count - 1, look.palette))]

    // cold tint on the photo edge
    context.saveGState()
    context.addEllipse(in: sgCircle(c, a))
    context.clip()
    if let gradient = sgGradient([sgColor(P[8], 0.0), sgColor(P[8], min(0.75, 0.45 * g))], [0.0, 1.0]) {
        context.drawRadialGradient(gradient, startCenter: c, startRadius: a * 0.7, endCenter: c, endRadius: a, options: [])
    }
    context.restoreGState()

    // ice ring
    let ring = CGMutablePath()
    ring.addEllipse(in: sgCircle(c, rr))
    context.saveGState()
    context.setShadow(offset: .zero, blur: 5.0 * u, color: sgColor(P[7], min(1.0, 0.8 * g)))
    context.addPath(ring)
    context.setLineWidth(3.6 * u)
    context.setStrokeColor(sgColor(P[1]))
    context.strokePath()
    context.restoreGState()
    sgStrokeConic(context, path: ring, lineWidth: 3.6 * u, lineCap: .butt, center: c, rot: 0.0, colors: Array(P[0 ..< 7]))
    context.setStrokeColor(sgColor(P[15], 0.55))
    context.setLineWidth(0.5 * u)
    context.strokeEllipse(in: sgCircle(c, rr + 1.9 * u))

    // frost crystals
    var r = SGFrameRng(21)
    context.saveGState()
    context.setStrokeColor(sgColor(P[9], 0.95))
    context.setLineCap(.round)
    context.setLineWidth(0.55 * u)
    context.setShadow(offset: .zero, blur: 1.0 * u, color: sgColor(P[10], 0.6))
    for _ in 0 ..< 26 {
        let angle = r.next() * sgTau
        let len = (2.5 + r.next() * 5.0) * u
        if look.toggle2 && angle > 3.75 && angle < 5.65 {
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

    if look.toggle2 {
        // snow cap: union of blobs along the top arc, then icicles over the photo
        let a0 = CGFloat.pi * 1.2
        let a1 = CGFloat.pi * 1.8
        func capPath(_ scale: CGFloat, _ dy: CGFloat) -> CGPath {
            var rc = SGFrameRng(4)
            let path = CGMutablePath()
            for i in 0 ... 11 {
                let k = CGFloat(i) / 11.0
                let angle = a0 + (a1 - a0) * k
                let wave: CGFloat = 3.2 * sin(CGFloat.pi * k)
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
            let angle = CGFloat.pi * k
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

    if look.toggle1 {
        var rf = SGFrameRng(9)
        let glow = sgColor(P[16], 0.9)
        for _ in 0 ..< 9 {
            let x0 = rf.next() * s
            let off = rf.next()
            let size = (1.6 + rf.next() * 1.8) * u
            let q = off
            let sway: CGFloat = sin(sgTau * (q + off))
            let x: CGFloat = x0 + sway * 3.0 * u
            let y = -5.0 * u + q * (s + 10.0 * u)
            let dx = x - c.x
            let dy = y - c.y
            if sqrt(dx * dx + dy * dy) < a - 2.0 * u {
                continue
            }
            sgDrawFlake(context, x, y, size, sgTau * q / 6.0, alpha: 0.95, glow: glow)
        }
    }
}

private func sgRenderFrameImage(_ look: SGFrameLook, pixelSide: Int) -> CGImage? {
    guard let context = sgMakeContext(pixelSide) else {
        return nil
    }
    switch look.style {
    case "inferno":
        sgDrawInferno(context, side: pixelSide, look: look)
    case "pixel":
        sgDrawPixel(context, side: pixelSide, look: look)
    case "solitaire":
        sgDrawSolitaire(context, side: pixelSide, look: look)
    case "cosmos":
        sgDrawCosmos(context, side: pixelSide, look: look)
    default:
        sgDrawFrost(context, side: pixelSide, look: look)
    }
    return context.makeImage()
}

private let sgFrameCache = NSCache<NSString, UIImage>()
private let sgFrameQueue = DispatchQueue(label: "org.staticgram.avatarFrames", qos: .userInitiated)

// Box side (points) of the frame around a photo of the given diameter.
func sgAvatarFrameBoxSide(style: String, photoDiameter: CGFloat) -> CGFloat {
    return ceil(photoDiameter * 0.5 * 100.0 / sgAvatarU(style))
}

private func sgAvatarFramePixelSide(_ side: CGFloat) -> Int {
    return max(16, min(1200, Int(ceil(side * UIScreenScale))))
}

func sgAvatarFrameKey(_ frame: SGAvatarFrame, side: CGFloat) -> String {
    return "\(SGFrameLook(frame).key)|\(sgAvatarFramePixelSide(side))"
}

func sgAvatarFrameImage(_ frame: SGAvatarFrame, side: CGFloat, key: String, completion: @escaping (UIImage?) -> Void) -> UIImage? {
    if let image = sgFrameCache.object(forKey: key as NSString) {
        return image
    }
    let look = SGFrameLook(frame)
    let pixelSide = sgAvatarFramePixelSide(side)
    sgFrameQueue.async {
        var image: UIImage?
        if let cached = sgFrameCache.object(forKey: key as NSString) {
            image = cached
        } else if let cgImage = sgRenderFrameImage(look, pixelSide: pixelSide) {
            let rendered = UIImage(cgImage: cgImage, scale: CGFloat(pixelSide) / max(1.0, side), orientation: .up)
            sgFrameCache.setObject(rendered, forKey: key as NSString)
            image = rendered
        }
        let result = image
        DispatchQueue.main.async {
            completion(result)
        }
    }
    return nil
}

extension AvatarNode {
    func sgCurrentAvatarFrame() -> SGAvatarFrame? {
        guard self.storyStats == nil, self.storyPresentationParams != nil, let peerId = self.sgFramePeerId else {
            return nil
        }
        if self.bounds.width < 16.0 {
            return nil
        }
        return sgAvatarFrame(peerId)
    }

    // Photo scale while a frame is shown: the same room a story ring takes.
    func sgFrameAvatarScale(size: CGSize, lineWidth: CGFloat) -> CGFloat {
        if size.width <= 0.0 || self.sgCurrentAvatarFrame() == nil {
            return 1.0
        }
        return max(0.75, (size.width - lineWidth * 4.0) / size.width)
    }

    func sgUpdateFrame(size: CGSize, lineWidth: CGFloat) {
        guard size.width > 0.0, let frameInfo = self.sgCurrentAvatarFrame() else {
            if let frameView = self.sgFrameView {
                self.sgFrameView = nil
                frameView.removeFromSuperview()
            }
            self.sgFrameKey = nil
            return
        }
        let scale = self.sgFrameAvatarScale(size: size, lineWidth: lineWidth)
        let side = sgAvatarFrameBoxSide(style: frameInfo.style, photoDiameter: size.width * scale)
        let frameView: UIImageView
        if let current = self.sgFrameView {
            frameView = current
        } else {
            frameView = UIImageView()
            frameView.isUserInteractionEnabled = false
            frameView.contentMode = .scaleToFill
            self.sgFrameView = frameView
            self.view.insertSubview(frameView, aboveSubview: self.contentNode.view)
        }
        frameView.frame = CGRect(x: (size.width - side) * 0.5, y: (size.height - side) * 0.5, width: side, height: side)
        let key = sgAvatarFrameKey(frameInfo, side: side)
        if self.sgFrameKey != key {
            self.sgFrameKey = key
            frameView.image = sgAvatarFrameImage(frameInfo, side: side, key: key, completion: { [weak self, weak frameView] image in
                guard let self, let frameView, self.sgFrameKey == key else {
                    return
                }
                frameView.image = image
            })
        }
    }
}
