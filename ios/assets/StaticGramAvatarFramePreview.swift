import UIKit
import TelegramCore

public final class SGAvatarFramePreview: UIView {
    private let ring = SGAvatarFrameView(frame: .zero)
    private let avatar: UIView

    public var selection: SGAvatarFrame? {
        didSet { self.setNeedsLayout() }
    }

    public init(avatar: UIView) {
        self.avatar = avatar
        super.init(frame: .zero)
        self.isUserInteractionEnabled = false
        self.addSubview(self.avatar)
        self.addSubview(self.ring)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        let side = min(self.bounds.width, self.bounds.height)
        let avatarSide = side * (self.selection.map { sgAvatarU($0.style) } ?? 45.0) / 50.0
        let center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        self.avatar.frame = CGRect(x: center.x - avatarSide / 2, y: center.y - avatarSide / 2, width: avatarSide, height: avatarSide)
        self.ring.frame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        self.ring.isHidden = self.selection == nil
        if let frame = self.selection, side > 0 {
            self.ring.update(look: SGFrameLook(style: frame.style, params: frame.params), pixelSide: Int((side * UIScreen.main.scale).rounded(.up)))
        }
    }
}
