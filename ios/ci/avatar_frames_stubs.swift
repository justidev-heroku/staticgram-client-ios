// CI only: minimal stand-ins for Display / TelegramCore / AvatarNode so the avatar frame sources can be
// type-checked with -warnings-as-errors in seconds, before the long Bazel build.
import UIKit

let UIScreenScale: CGFloat = 3.0

struct PeerId: Equatable {
    let value: Int64
}

struct SGAvatarFrame: Equatable {
    let style: String
    let params: [String: String]
}

func sgAvatarFrame(_ peerId: PeerId) -> SGAvatarFrame? {
    return peerId.value == 0 ? nil : SGAvatarFrame(style: "cosmos", params: [:])
}

struct StoryStats: Equatable {
}

struct StoryPresentationParams: Equatable {
    let lineWidth: CGFloat
}

class AvatarNode {
    final class ContentNode {
        let view = UIView()
    }

    private(set) var storyStats: StoryStats?
    private(set) var storyPresentationParams: StoryPresentationParams?
    var sgFramePeerId: PeerId?
    var sgFrameView: SGAvatarFrameView?
    var bounds: CGRect = CGRect()
    let view = UIView()
    let contentNode = ContentNode()
}
