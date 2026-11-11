import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

// StaticGram: member tag colors (Android MemberTagColors). A color picked for a participant's tag in a
// megagroup lives on the server (sgtags.getTagColors, see TelegramApi/StaticGramSgTagsApi.swift); it is fetched
// per chat at most every 5 min while messages of the chat are laid out and kept in UserDefaults, so it is
// ready at the next launch. sgMemberTagColorsDidUpdateNotification makes open chats re-layout their messages.

public let sgMemberTagColorsDidUpdateNotification = Notification.Name("StaticGramMemberTagColorsDidUpdate")

private final class SGMemberTagColorsStore {
    private static let defaultsKey = "sg_member_tag_colors_v1"
    // a fresh pick shows within 5 min (was 30 s: a getTagColors request per open chat every 30 s while
    // messages lay out); Settings > StaticGram turns the colors off entirely
    private static let reloadInterval: Double = 300.0

    private let lock = NSLock()
    // "<account peer id>:<channel id>" -> user id -> 0xRRGGBB
    private var colors: [String: [Int64: UInt32]] = [:]
    private var lastLoad: [String: Double] = [:]

    init() {
        if let saved = UserDefaults.standard.dictionary(forKey: SGMemberTagColorsStore.defaultsKey) as? [String: [String: NSNumber]] {
            for (key, map) in saved {
                var chat: [Int64: UInt32] = [:]
                for (userId, color) in map {
                    if let id = Int64(userId) {
                        chat[id] = UInt32(truncatingIfNeeded: color.int64Value) & 0xffffff
                    }
                }
                self.colors[key] = chat
            }
        }
    }

    private func save() {
        var out: [String: [String: NSNumber]] = [:]
        for (key, map) in self.colors where !map.isEmpty {
            var chat: [String: NSNumber] = [:]
            for (userId, color) in map {
                chat["\(userId)"] = NSNumber(value: color)
            }
            out[key] = chat
        }
        UserDefaults.standard.set(out, forKey: SGMemberTagColorsStore.defaultsKey)
    }

    func color(account: Account, channel: TelegramChannel, userId: PeerId) -> UInt32? {
        guard case .group = channel.info, sgSetting(.memberTagColors) else {
            return nil
        }
        let key = "\(account.peerId.id._internalGetInt64Value()):\(channel.id.id._internalGetInt64Value())"
        let now = CFAbsoluteTimeGetCurrent()
        self.lock.lock()
        let value = self.colors[key]?[userId.id._internalGetInt64Value()]
        var shouldLoad = false
        if now - (self.lastLoad[key] ?? 0.0) > SGMemberTagColorsStore.reloadInterval {
            self.lastLoad[key] = now
            shouldLoad = true
        }
        self.lock.unlock()
        if shouldLoad, let inputPeer = apiInputPeer(channel) {
            let _ = (account.network.request(sgApiGetTagColors(peer: inputPeer))
            |> map(Optional.init)
            |> `catch` { _ -> Signal<[SGApiTagColor]?, NoError> in
                return .single(nil)
            }).start(next: { [weak self] result in
                guard let self, let result else {
                    return
                }
                var map: [Int64: UInt32] = [:]
                for item in result {
                    map[item.userId] = UInt32(bitPattern: item.color) & 0xffffff
                }
                self.lock.lock()
                let changed = (self.colors[key] ?? [:]) != map
                if changed {
                    self.colors[key] = map
                    self.save()
                }
                self.lock.unlock()
                if changed {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: sgMemberTagColorsDidUpdateNotification, object: nil)
                    }
                }
            })
        }
        return value
    }
}

private let sgMemberTagColorsStore = SGMemberTagColorsStore()

// The tag color (0xRRGGBB) a participant of a megagroup picked or was given, if any.
public func sgMemberTagColor(account: Account, channel: TelegramChannel, userId: PeerId) -> UInt32? {
    return sgMemberTagColorsStore.color(account: account, channel: channel, userId: userId)
}

// StaticGram: sg://update, an on-demand help.getAppUpdate (the 12 h poll is managedAppUpdateInfo).
public func sgCheckAppUpdate(account: Account) -> Signal<AppUpdateInfo?, NoError> {
    return account.network.request(Api.functions.help.getAppUpdate(source: ""))
    |> map { result -> AppUpdateInfo? in
        return AppUpdateInfo(apiAppUpdate: result)
    }
    |> `catch` { _ -> Signal<AppUpdateInfo?, NoError> in
        return .single(nil)
    }
}
