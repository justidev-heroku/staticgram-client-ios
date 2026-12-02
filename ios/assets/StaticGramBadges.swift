import Foundation
import Postbox
import SwiftSignalKit

// StaticGram: exteraStatic badges and avatar frames (Android BadgesController / ApiBadgeSource parity).
// Source: the public profile list GET <sg_badges_api_url>profiles (badges.staticgram.top), the same
// JSON the Android client syncs: [{"id", "type": "USER"|"CHAT", "badge": {"documentId"}, "deleted",
// "frame", "frame_params": {...}, "banner_id", "banner_type"}]. The list is small, so it is fetched whole (no deltas), at most
// every 5 minutes while the UI asks for badges, and kept in UserDefaults so it is ready at launch.

public let sgBadgesDidUpdateNotification = Notification.Name("StaticGramBadgesDidUpdate")

public struct SGBadgeProfile: Equatable {
    public let documentId: Int64
    public let text: String
    public let number: Int64?
    public let canChange: Bool
}

public struct SGAvatarFrame: Equatable {
    public let style: String
    public let params: [String: String]

    public init(style: String, params: [String: String]) {
        self.style = style
        self.params = params
    }
}

// A badge holder's profile banner: a picture or a silent looping MP4, served at <badges api>/api/v1/banners/<id>.
public struct SGProfileBanner: Equatable {
    public let id: String
    public let isVideo: Bool

    public init(id: String, isVideo: Bool) {
        self.id = id
        self.isVideo = isVideo
    }

    public var url: URL? {
        return URL(string: "https://badges.staticgram.top/api/v1/banners/\(self.id)")
    }
}

private final class SGBadgesStore {
    private static let url = URL(string: "https://badges.staticgram.top/api/v1/profiles")!
    private static let defaultsKey = "sg_badges_profiles_v1"
    private static let knownFrames: Set<String> = ["inferno", "pixel", "solitaire", "cosmos", "frost", "neko", "angel", "devil"]

    private let lock = NSLock()
    private var badges: [String: SGBadgeProfile] = [:]
    private var frames: [Int64: SGAvatarFrame] = [:]
    private var banners: [Int64: SGProfileBanner] = [:]
    private var nextFetch: Double = 0.0
    private var fetching = false
    private var refreshQueued = false
    private var lastSync: Double?
    private var lastError: String?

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
        var newBadges: [String: SGBadgeProfile] = [:]
        var newFrames: [Int64: SGAvatarFrame] = [:]
        var newBanners: [Int64: SGProfileBanner] = [:]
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
                newBadges[isChat ? "c\(id)" : "u\(id)"] = SGBadgeProfile(
                    documentId: documentId.int64Value,
                    text: badge["text"] as? String ?? "",
                    number: (profile["number"] as? NSNumber)?.int64Value,
                    canChange: profile["canChangeBadge"] as? Bool ?? false
                )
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
            if !isChat, let kind = profile["banner_type"] as? String, kind == "photo" || kind == "video" {
                var bannerId: String?
                if let value = profile["banner_id"] as? String {
                    bannerId = value
                } else if let value = profile["banner_id"] as? NSNumber {
                    bannerId = value.stringValue
                }
                if let bannerId, !bannerId.isEmpty, bannerId != "0", bannerId.allSatisfy({ $0.isASCII && $0.isNumber }) {
                    newBanners[id] = SGProfileBanner(id: bannerId, isVideo: kind == "video")
                }
            }
        }
        self.lock.lock()
        let changed = newBadges != self.badges || newFrames != self.frames || newBanners != self.banners
        self.badges = newBadges
        self.frames = newFrames
        self.banners = newBanners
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
        URLSession.shared.dataTask(with: request, completionHandler: { [weak self] data, response, error in
            guard let self else {
                return
            }
            var changed = false
            var ok = false
            var failure: String?
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let data, data.count < 16 * 1024 * 1024, statusCode == 200, let result = self.apply(data) {
                ok = true
                changed = result
                if changed {
                    UserDefaults.standard.set(data, forKey: SGBadgesStore.defaultsKey)
                }
            } else if let error {
                failure = error.localizedDescription
            } else if statusCode != 200 {
                failure = "HTTP \(statusCode)"
            } else {
                failure = "bad profile list"
            }
            self.lock.lock()
            self.fetching = false
            if ok {
                self.lastSync = Date().timeIntervalSince1970
                self.lastError = nil
            } else {
                self.nextFetch = CFAbsoluteTimeGetCurrent() + 60.0
                self.lastError = failure
            }
            let again = self.refreshQueued
            self.refreshQueued = false
            if again {
                self.nextFetch = 0.0
            }
            self.lock.unlock()
            if let failure {
                sgDiagNote("badges: \(failure)")
            }
            if changed {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: sgBadgesDidUpdateNotification, object: nil)
                }
            }
            if again {
                self.refreshIfNeeded()
            }
        }).resume()
    }

    func forceRefresh() {
        self.lock.lock()
        if self.fetching {
            self.refreshQueued = true
            self.lock.unlock()
            return
        }
        self.nextFetch = 0.0
        self.lock.unlock()
        self.refreshIfNeeded()
    }

    func syncInfo() -> SGBadgesSyncInfo {
        self.lock.lock()
        let info = SGBadgesSyncInfo(badgeCount: self.badges.count, frameCount: self.frames.count, bannerCount: self.banners.count, lastSync: self.lastSync, lastError: self.lastError, isFetching: self.fetching)
        self.lock.unlock()
        return info
    }

    func badge(_ peerId: PeerId) -> SGBadgeProfile? {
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

    func banner(_ peerId: PeerId) -> SGProfileBanner? {
        self.refreshIfNeeded()
        if peerId.namespace != Namespaces.Peer.CloudUser {
            return nil
        }
        self.lock.lock()
        let value = self.banners[peerId.id._internalGetInt64Value()]
        self.lock.unlock()
        return value
    }
}

private let sgBadgesStore = SGBadgesStore()

public struct SGBadgesSyncInfo: Equatable {
    public let badgeCount: Int
    public let frameCount: Int
    public let bannerCount: Int
    public let lastSync: Double?
    public let lastError: String?
    public let isFetching: Bool
}

// The custom emoji document shown as the peer's badge next to its name, if any (Settings > StaticGram > Badges).
public func sgBadgeFileId(_ peerId: PeerId) -> Int64? {
    if !sgSetting(.showBadges) {
        return nil
    }
    return sgBadgesStore.badge(peerId)?.documentId
}

// The badge next to message author names (single status slot), if shown there.
public func sgBadgeFileIdForMessages(_ peerId: PeerId) -> Int64? {
    if !sgSetting(.badgesInMessages) {
        return nil
    }
    return sgBadgeFileId(peerId)
}

// Where a name has one status slot (message authors, member lists): the badge replaces the emoji status.
public func sgBadgePrefersOverStatus() -> Bool {
    return sgSetting(.badgeOverStatus)
}

// The avatar frame of a user, if any (chats and channels have none).
public func sgAvatarFrame(_ peerId: PeerId) -> SGAvatarFrame? {
    if !sgSetting(.avatarFrames) {
        return nil
    }
    return sgBadgesStore.frame(peerId)
}

// The profile banner of a user, if any.
public func sgProfileBanner(_ peerId: PeerId) -> SGProfileBanner? {
    if !sgSetting(.profileBanners) {
        return nil
    }
    return sgBadgesStore.banner(peerId)
}

// Settings > StaticGram: download the profile list now.
public func sgRefreshBadgesNow() {
    sgBadgesStore.forceRefresh()
}

public func sgBadgesSyncInfo() -> SGBadgesSyncInfo {
    return sgBadgesStore.syncInfo()
}


public func sgBadgeProfile(_ peerId: PeerId) -> SGBadgeProfile? {
    return sgBadgesStore.badge(peerId)
}

public enum SGAppearanceCommandError: Error {
    case unavailable
    case rejected(String)
}

public func sgAppearanceCommand(engine: TelegramEngine, accountPeerId: PeerId, query: String) -> Signal<String, SGAppearanceCommandError> {
    return engine.peers.resolvePeerByName(name: "StaticBadgesBot", referrer: nil)
    |> filter { result in
        if case .result = result { return true }
        return false
    }
    |> take(1)
    |> castError(SGAppearanceCommandError.self)
    |> mapToSignal { result -> Signal<String, SGAppearanceCommandError> in
        guard case let .result(peer?) = result, case let .user(user) = peer, user.botInfo != nil else {
            return .fail(.unavailable)
        }
        return engine.messages.requestChatContextResults(botId: peer.id, peerId: accountPeerId, query: query, offset: "")
        |> mapError { _ in SGAppearanceCommandError.unavailable }
        |> mapToSignal { response -> Signal<String, SGAppearanceCommandError> in
            guard let item = response?.results.results.first else { return .fail(.unavailable) }
            let reply: String?
            switch item {
            case let .externalReference(reference): reply = reference.description
            case let .internalReference(reference): reply = reference.description
            }
            guard let reply, !reply.isEmpty else { return .fail(.unavailable) }
            if reply.hasPrefix("error:") || reply.hasPrefix("usage:") {
                return .fail(.rejected(reply))
            }
            if reply == "ok" {
                sgRefreshBadgesNow()
            }
            return .single(reply)
        }
    }
    |> timeout(20, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.unavailable))
}
