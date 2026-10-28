import Foundation
import UIKit
import Display
import TelegramCore

// StaticGram: the avatar frame of an AvatarNode (renderer and animation: StaticGramAvatarFrames.swift).
// Only AvatarNodes that can show a story ring get a frame, and only while no story ring is shown (the ring
// wins); the photo shrinks by the story ring's room.

private func sgAvatarFramePixelSide(_ side: CGFloat) -> Int {
    return max(16, min(1200, Int(ceil(side * UIScreenScale))))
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
            return
        }
        let scale = self.sgFrameAvatarScale(size: size, lineWidth: lineWidth)
        let side = sgAvatarFrameBoxSide(style: frameInfo.style, photoDiameter: size.width * scale)
        let frameView: SGAvatarFrameView
        if let current = self.sgFrameView {
            frameView = current
        } else {
            frameView = SGAvatarFrameView(frame: CGRect())
            self.sgFrameView = frameView
            self.view.insertSubview(frameView, aboveSubview: self.contentNode.view)
        }
        frameView.frame = CGRect(x: (size.width - side) * 0.5, y: (size.height - side) * 0.5, width: side, height: side)
        frameView.update(look: SGFrameLook(style: frameInfo.style, params: frameInfo.params), pixelSide: sgAvatarFramePixelSide(side))
    }
}
