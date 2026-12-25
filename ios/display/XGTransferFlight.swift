import UIKit

/// A destination lives exactly as long as its bubble. Neither the window nor the
/// controller is retained while an outgoing message is waiting for layout.
public final class XGTransferFlight {
    public struct Key: Hashable {
        private let account: ObjectIdentifier
        private let peer: Int64
        private let operation: String
        public init(account: AnyObject, peer: Int64, operation: String) {
            self.account = ObjectIdentifier(account)
            self.peer = peer
            self.operation = operation
        }
    }

    private static let targets = NSHashTable<XGTransferFlight>.weakObjects()
    private let key: Key
    private weak var card: UIView?
    private let landed: () -> Void

    public init(key: Key, card: UIView, landed: @escaping () -> Void) {
        self.key = key
        self.card = card
        self.landed = landed
        Self.targets.add(self)
    }

    public static func send(key: Key, image: UIImage, origin: CGPoint, window: UIWindow) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        func seek(_ retries: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + (retries == 12 ? 0.32 : 0.08)) { [weak window] in
                guard let window, window.isKeyWindow, !UIAccessibility.isReduceMotionEnabled else { return }
                let matches = targets.allObjects.filter { target in
                    guard target.key == key, let card = target.card, card.window === window,
                          !card.isHidden, card.bounds.width > 0 else { return false }
                    return window.bounds.contains(card.convert(CGPoint(x: card.bounds.midX, y: 35), to: window))
                }
                guard matches.count == 1, let target = matches.first, let card = target.card else {
                    if matches.isEmpty && retries > 0 { seek(retries - 1) }
                    return
                }
                let endpoint = card.convert(CGPoint(x: card.bounds.midX, y: 35), to: window)
                let sprite = UIImageView(image: image)
                sprite.contentMode = .scaleAspectFit
                sprite.bounds.size = CGSize(width: 40, height: 40)
                sprite.center = endpoint
                window.addSubview(sprite)
                let arc = UIBezierPath()
                arc.move(to: origin)
                arc.addQuadCurve(to: endpoint, controlPoint: CGPoint(x: (origin.x + endpoint.x) / 2 + 54, y: max(48, min(origin.y, endpoint.y) - 112)))
                let travel = CAKeyframeAnimation(keyPath: "position")
                travel.path = arc.cgPath
                let turn = CABasicAnimation(keyPath: "transform.rotation.y")
                turn.fromValue = 0
                turn.toValue = Double.pi * 2
                let scale = CAKeyframeAnimation(keyPath: "transform.scale")
                scale.values = [1, 1.75, 1]
                let group = CAAnimationGroup()
                group.duration = 0.48
                let animations: [CAAnimation] = [travel, turn, scale]
                for animation in animations { animation.duration = group.duration }
                group.animations = animations
                group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                sprite.layer.add(group, forKey: "flight")
                DispatchQueue.main.asyncAfter(deadline: .now() + group.duration) { [weak target, weak window] in
                    sprite.removeFromSuperview()
                    guard let target, let window, let card = target.card, card.window === window,
                          !UIAccessibility.isReduceMotionEnabled else { return }
                    let center = CGPoint(x: card.bounds.midX, y: 35)
                    let actual = card.convert(center, to: window)
                    guard hypot(actual.x - endpoint.x, actual.y - endpoint.y) < 16 else { return }
                    target.landed()
                    for i in 0 ..< 10 {
                        let angle = CGFloat(i) * .pi / 5
                        let spark = UIImageView(image: UIImage(systemName: "sparkle"))
                        spark.tintColor = .white
                        spark.frame.size = CGSize(width: 10, height: 10)
                        spark.center = center
                        card.addSubview(spark)
                        UIView.animate(withDuration: 0.42, animations: {
                            spark.center = CGPoint(x: center.x + cos(angle) * 51, y: center.y + sin(angle) * 32)
                            spark.alpha = 0
                        }, completion: { _ in spark.removeFromSuperview() })
                    }
                }
            }
        }
        seek(12)
    }
}
