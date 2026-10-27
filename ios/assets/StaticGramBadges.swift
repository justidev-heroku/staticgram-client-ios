import Foundation
import Postbox

// StaticGram: exteraStatic badges and avatar frames (Android BadgesController / ApiBadgeSource parity).
// Source: the public profile list GET <sg_badges_api_url>profiles (badges.staticgram.top), the same
// JSON the Android client syncs: [{"id", "type": "USER"|"CHAT", "badge": {"documentId"}, "deleted",
// "frame", "frame_params": {...}}]. The list is small, so it is fetched whole (no deltas), at most
// every 5 minutes while the UI asks for badges, and kept in UserDefaults so it is ready at launch.

public let sgBadgesDidUpdateNotification = Notification.Name("StaticGramBadgesDidUpdate")

public struct SGAvatarFrame: Equatable {
    public let style: String
    public let params: [String: String]

    public init(style: String, params: [String: String]) {
        self.style = style
        self.params = params
    }
}

private final class SGBadgesStore {
    private static let url = URL(string: "https://badges.staticgram.top/api/v1/profiles")!
    private static let defaultsKey = "sg_badges_profiles_v1"
    private static let knownFrames: Set<String> = ["inferno", "pixel", "solitaire", "cosmos", "frost"]

    private let lock = NSLock()
    private var badges: [String: Int64] = [:]
    private var frames: [Int64: SGAvatarFrame] = [:]
    private var nextFetch: Double = 0.0
    private var fetching = false

    init() {
        if let data = UserDefaults.standard.data(forKey: SGBadgesStore.defaultsKey) {
            let _ = self.apply(data)
        }
    }

    private static func key(_ peerId: PeerId) -> String? {
        let id = peerId.id._internalGetInt64Value()
        if peerId.namespace == Namespaces.Peer.CloudUser {
            return "u\(id)"
        } else if peerId.namespace == Namespaces.Peer.CloudChannel || peerId.namespace == Namespaces.Peer.CloudGroup {
            return "c\(id)"
        } else {
            return nil
        }
    }

    // Returns nil when the data is not a profile list, otherwise whether anything changed.
    private func apply(_ data: Data) -> Bool? {
        guard let list = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [Any] else {
            return nil
        }
        var newBadges: [String: Int64] = [:]
        var newFrames: [Int64: SGAvatarFrame] = [:]
        for item in list {
            guard let profile = item as? [String: Any], let idNumber = profile["id"] as? NSNumber else {
                continue
            }
            if let deleted = profile["deleted"] as? Bool, deleted {
                continue
            }
            let id = idNumber.int64Value
            let isChat = (profile["type"] as? String) == "CHAT"
            if let badge = profile["badge"] as? [String: Any], let documentId = badge["documentId"] as? NSNumber, documentId.int64Value != 0 {
                newBadges[isChat ? "c\(id)" : "u\(id)"] = documentId.int64Value
            }
            if !isChat, let style = profile["frame"] as? String, SGBadgesStore.knownFrames.contains(style) {
                var params: [String: String] = [:]
                if let rawParams = profile["frame_params"] as? [String: Any] {
                    for (key, value) in rawParams {
                        if let value = value as? String {
                            params[key] = value
                        }
                    }
                }
                newFrames[id] = SGAvatarFrame(style: style, params: params)
            }
        }
        self.lock.lock()
        let changed = newBadges != self.badges || newFrames != self.frames
        self.badges = newBadges
        self.frames = newFrames
        self.lock.unlock()
        return changed
    }

    private func refreshIfNeeded() {
        let now = CFAbsoluteTimeGetCurrent()
        self.lock.lock()
        if self.fetching || now < self.nextFetch {
            self.lock.unlock()
            return
        }
        self.fetching = true
        self.nextFetch = now + 300.0
        self.lock.unlock()

        var request = URLRequest(url: SGBadgesStore.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15.0)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request, completionHandler: { [weak self] data, response, _ in
            guard let self else {
                return
            }
            var changed = false
            var ok = false
            if let data, data.count < 16 * 1024 * 1024, let response = response as? HTTPURLResponse, response.statusCode == 200, let result = self.apply(data) {
                ok = true
                changed = result
                if changed {
                    UserDefaults.standard.set(data, forKey: SGBadgesStore.defaultsKey)
                }
            }
            self.lock.lock()
            self.fetching = false
            if !ok {
                self.nextFetch = CFAbsoluteTimeGetCurrent() + 60.0
            }
            self.lock.unlock()
            if changed {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: sgBadgesDidUpdateNotification, object: nil)
                }
            }
        }).resume()
    }

    func badge(_ peerId: PeerId) -> Int64? {
        self.refreshIfNeeded()
        guard let key = SGBadgesStore.key(peerId) else {
            return nil
        }
        self.lock.lock()
        let value = self.badges[key]
        self.lock.unlock()
        return value
    }

    func frame(_ peerId: PeerId) -> SGAvatarFrame? {
        self.refreshIfNeeded()
        if peerId.namespace != Namespaces.Peer.CloudUser {
            return nil
        }
        self.lock.lock()
        let value = self.frames[peerId.id._internalGetInt64Value()]
        self.lock.unlock()
        return value
    }
}

private let sgBadgesStore = SGBadgesStore()

// The custom emoji document shown as the peer's badge next to its name, if any.
public func sgBadgeFileId(_ peerId: PeerId) -> Int64? {
    return sgBadgesStore.badge(peerId)
}

// The avatar frame of a user, if any (chats and channels have none).
public func sgAvatarFrame(_ peerId: PeerId) -> SGAvatarFrame? {
    return sgBadgesStore.frame(peerId)
}
