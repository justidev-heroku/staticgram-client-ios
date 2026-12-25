import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import ComponentFlow
import EmojiStatusComponent
import WalletContext

extension SGWalletCardKind {
    var unit: String { self == .gram ? "GRAM" : "Stars" }
    var tint: UIColor { self == .gram ? .systemBlue : UIColor(rgb: 0xf6a90d) }
    var glyph: UIImage? {
        UIImage(bundleImageName: self == .stars ? "Premium/Stars/StarLarge" : "Wallet/XGCrystal")?.withRenderingMode(self == .stars ? .alwaysOriginal : .alwaysTemplate)
    }
    // Text attachments and graphics contexts do not inherit UIImageView.tintColor.
    var inlineGlyph: UIImage? {
        self == .gram ? glyph?.withTintColor(tint, renderingMode: .alwaysOriginal) : glyph
    }
    func format(_ value: Int64) -> String {
        let parts = (self == .gram ? sgFormatGram(value) : String(value)).split(separator: ".")
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = " "
        let whole = formatter.string(from: NSNumber(value: Int64(parts[0]) ?? 0)) ?? String(parts[0])
        return (parts[0] == "-0" ? "-0" : whole) + (parts.count > 1 ? "," + parts[1] : "")
    }
    func rubRate(_ context: AccountContext) -> Double? {
        let config = context.currentAppConfiguration.with { $0 }.data
        let rates = context.walletContext?.stateValue.fiat.rates.currentValue
        let rub = rates?[.rub]
        let result: Double
        if self == .gram {
            result = rub?.unitsPerGram ?? 0
        } else {
            let usd = config?["stars_usd_sell_rate_x1000"] as? Double ?? config?["stars_usd_withdraw_rate_x1000"] as? Double ?? 0
            result = usd / 100000 * (rub?.unitsPerUsd ?? 0)
        }
        return result.isFinite && result > 0 ? result : nil
    }
    func fiat(_ value: Int64, rate: Double?) -> String? {
        guard let rate else { return nil }
        let format = NumberFormatter()
        format.locale = Locale(identifier: "ru_RU")
        format.numberStyle = .currency
        format.currencyCode = "RUB"
        return format.string(from: NSNumber(value: Double(value) / (self == .gram ? 1e9 : 1) * rate)).map { "≈ " + $0 }
    }
}

final class XGCardFace: UIView {
    private let context: AccountContext
    private let gradient = CAGradientLayer()
    private let gloss = CAGradientLayer()
    private let icon = UIImageView()
    private let name = UILabel(), number = UILabel(), amount = UILabel(), value = UILabel()
    let qr = UIButton(type: .system)
    let decoration = UIView()
    private let stars = CAShapeLayer()
    private var components: [ComponentView<Empty>] = []
    private var layoutItems: [(UIView, CGFloat, CGFloat, CGFloat, CGFloat)] = []
    init(context: AccountContext) {
        self.context = context
        super.init(frame: .zero)
        clipsToBounds = true
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = UIColor.white.withAlphaComponent(0.23).cgColor
        layer.addSublayer(gradient)
        gloss.type = .radial
        gloss.colors = [UIColor.white.withAlphaComponent(0.26).cgColor, UIColor.clear.cgColor]
        gloss.startPoint = CGPoint(x: 0.23,y: 0.5)
        gloss.endPoint = CGPoint(x: 0.68,y: 1.1)
        layer.addSublayer(gloss)
        stars.fillColor = UIColor.white.withAlphaComponent(0.64).cgColor
        layer.addSublayer(stars)
        addSubview(decoration)
        decoration.isUserInteractionEnabled = false
        for label in [name, number, amount, value] {
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.4
            label.textColor = .white
            addSubview(label)
        }
        number.numberOfLines = 2
        number.textAlignment = .center
        icon.contentMode = .scaleAspectFit
        icon.tintColor = .white
        addSubview(icon)
        qr.setImage(UIImage(systemName: "qrcode"), for: .normal)
        qr.tintColor = .darkGray
        qr.backgroundColor = UIColor(white: 1, alpha: 0.91)
        qr.accessibilityLabel = "QR"
        addSubview(qr)
    }
    required init?(coder: NSCoder) { return nil }
    func render(_ card: SGWalletCard, peer: EnginePeer, editing: Bool = false) {
        let blue = card.kind == .gram
        var palette: [UInt32] = blue ? [0x129ffe,0x0167d4,0x0b9fff,0x0065dc] : [0xdc8716,0xb3660d,0xf5a715,0xb36a14]
        for (view,_,_,_,_) in layoutItems { view.removeFromSuperview() }
        layoutItems.removeAll()
        components.removeAll()
        if let gift = card.background {
            for attribute in gift.attributes {
                switch attribute {
                case let .backdrop(_, _, inner, outer, _, _, _):
                    palette = [UInt32(bitPattern: outer), UInt32(bitPattern: inner), UInt32(bitPattern: outer)]
                case let .pattern(_, file, _):
                    for i in 0..<12 {
                        append(file, CGFloat(i % 4) * 0.26 + (i / 4 == 1 ? 0.14 : 0.08), CGFloat(i / 4) * 0.36 + 0.13, i % 2 == 0 ? 0.11 : 0.08, CGFloat(i % 3 - 1) * 0.32, 0.2)
                    }
                default: break
                }
            }
        }
        gradient.colors = palette.map { UIColor(rgb: $0).cgColor }
        gradient.startPoint = CGPoint(x: 0, y: 0.2)
        gradient.endPoint = CGPoint(x: 1, y: 0.8)
        if !editing {
            for item in card.stickers {
                let file: TelegramMediaFile?
                switch item.media {
                case let .document(doc): file = doc
                case let .gift(gift):
                    file = gift.attributes.compactMap { a -> TelegramMediaFile? in
                        if case let .model(_, doc, _, _) = a { return doc }
                        return nil
                    }.first
                }
                if let file { append(file, item.x, item.y, item.scale, item.rotation * .pi / 180, 1) }
            }
        }
        icon.image = card.kind.glyph
        name.text = peer.debugDisplayTitle.uppercased()
        let id = String(peer.id.id._internalGetInt64Value())
        let prefix = blue ? "GRAM" : "STAR"
        number.text = "\(prefix) \(id.prefix(4))\n\(id.dropFirst(4).prefix(4)) \(id.dropFirst(8))"
        number.textColor = UIColor.black.withAlphaComponent(0.42)
        amount.text = card.kind.format(card.balance) + " " + card.kind.unit.uppercased()
        value.textColor = blue ? UIColor(rgb: 0xaff6ff) : UIColor(rgb: 0xffefc6)
        value.text = card.kind.fiat(card.balance, rate: card.kind.rubRate(context))
        qr.isUserInteractionEnabled = !editing
        setNeedsLayout()
    }
    private func append(_ file: TelegramMediaFile, _ x: CGFloat, _ y: CGFloat, _ scale: CGFloat, _ angle: CGFloat, _ opacity: CGFloat) {
        let component = ComponentView<Empty>()
        let size = CGSize(width: 96, height: 96)
        let _ = component.update(transition: .immediate, component: AnyComponent(EmojiStatusComponent(
            context: context, animationCache: context.animationCache, animationRenderer: context.animationRenderer,
            content: .animation(content: .file(file: file), size: size, placeholderColor: .clear, themeColor: .white, loopMode: .count(1)),
            size: size, isVisibleForAnimations: true, useSharedAnimation: true, action: nil
        )), environment: {}, containerSize: size)
        components.append(component)
        if let view = component.view {
            view.alpha = opacity
            decoration.addSubview(view)
            layoutItems.append((view,x,y,scale,angle))
        }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        guard w > 0 else { return }
        layer.cornerRadius = w * 0.078
        gradient.frame = bounds
        gloss.frame = bounds
        decoration.frame = bounds
        for (view,x,y,scale,angle) in layoutItems {
            view.bounds = CGRect(x: 0,y: 0,width: 96,height: 96)
            view.center = CGPoint(x: x*w,y: y*h)
            let s = w * scale / 96
            view.transform = CGAffineTransform(rotationAngle: angle).scaledBy(x: s, y: s)
        }
        let path = UIBezierPath()
        for (x,y) in [(0.08,0.68),(0.20,0.635),(0.74,0.34),(0.83,0.89),(0.69,0.72),(0.78,0.56)] {
            let point = CGPoint(x: w*x, y: h*y)
            for i in 0..<8 {
                let r = w * (i % 2 == 0 ? 0.011 : 0.002)
                let angle = CGFloat(i) * .pi / 4
                let p = CGPoint(x: point.x + cos(angle)*r, y: point.y + sin(angle)*r)
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.close()
        }
        stars.path = path.cgPath
        amount.font = .systemFont(ofSize: w * 0.069, weight: .semibold)
        amount.frame = CGRect(x: w*0.17,y: h*0.33,width: w*0.52,height: h*0.16)
        icon.frame = CGRect(x: w*0.069,y: h*0.35,width: w*0.082,height: h*0.12)
        value.font = .systemFont(ofSize: w*0.042,weight: .medium)
        value.frame = CGRect(x: w*0.072,y: h*0.48,width: w*0.61,height: h*0.10)
        name.font = .monospacedSystemFont(ofSize: w*0.036,weight: .semibold)
        name.frame = CGRect(x: w*0.072,y: h*0.815,width: w*0.82,height: h*0.11)
        number.font = .monospacedSystemFont(ofSize: w*0.027,weight: .medium)
        number.bounds = CGRect(x: 0,y: 0,width: w*0.28,height: w*0.08)
        number.center = CGPoint(x: w*0.937,y: h*0.5)
        number.transform = CGAffineTransform(rotationAngle: .pi/2)
        qr.frame = CGRect(x: w*0.72,y: h*0.36,width: w*0.145,height: h*0.18)
        qr.layer.cornerRadius = w*0.024
    }
}
