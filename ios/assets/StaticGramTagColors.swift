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

    func apply(account: Account, channel: TelegramChannel, userId: PeerId, color: UInt32?) {
        let key = "\(account.peerId.id._internalGetInt64Value()):\(channel.id.id._internalGetInt64Value())"
        self.lock.lock()
        self.colors[key, default: [:]][userId.id._internalGetInt64Value()] = color
        self.lastLoad[key] = CFAbsoluteTimeGetCurrent()
        self.save()
        self.lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: sgMemberTagColorsDidUpdateNotification, object: nil)
        }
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
                guard self.lastLoad[key] == now else {
                    self.lock.unlock()
                    return
                }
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

public enum SGTagColorError: Error {
    case unavailable
    case server(String)
}

public func sgSetMemberTagColor(account: Account, channel: TelegramChannel, member: EnginePeer, color: UInt32?) -> Signal<Never, SGTagColorError> {
    guard case .group = channel.info, let peer = apiInputPeer(channel),
          let participant = apiInputPeer(member._asPeer()), color.map({ $0 <= 0xffffff }) ?? true else {
        return .fail(.unavailable)
    }
    return account.network.request(sgApiSetTagColor(peer: peer, participant: participant, color: color.map { Int32($0) }), automaticFloodWait: false)
    |> mapError { SGTagColorError.server($0.errorDescription ?? "TAG_COLOR_UNAVAILABLE") }
    |> mapToSignal { applied -> Signal<Never, SGTagColorError> in
        guard applied else { return .fail(.unavailable) }
        sgMemberTagColorsStore.apply(account: account, channel: channel, userId: member.id, color: color)
        return .complete()
    }
}

public enum SGAppUpdateCheckResult {
    case response(AppUpdateInfo?)
    case unavailable
}

public func sgCheckAppUpdate(account: Account) -> Signal<SGAppUpdateCheckResult, NoError> {
    return account.network.request(Api.functions.help.getAppUpdate(source: ""), automaticFloodWait: false)
    |> map { SGAppUpdateCheckResult.response(AppUpdateInfo(apiAppUpdate: $0)) }
    |> `catch` { _ -> Signal<SGAppUpdateCheckResult, NoError> in .single(.unavailable) }
    |> timeout(20, queue: Queue.concurrentDefaultQueue(), alternate: .single(.unavailable))
}

public func sgPeriodicAppUpdates(account: Account, foreground: Signal<Bool, NoError>) -> Signal<AppUpdateInfo?, NoError> {
    return foreground
    |> distinctUntilChanged
    |> mapToSignal { active -> Signal<AppUpdateInfo?, NoError> in
        guard active else { return .complete() }
        let poll = sgCheckAppUpdate(account: account)
        |> mapToSignal { result -> Signal<AppUpdateInfo?, NoError> in
            if case let .response(info) = result { return .single(info) }
            return .complete()
        }
        let interval: Signal<AppUpdateInfo?, NoError> = .complete() |> suspendAwareDelay(600, queue: Queue.concurrentDefaultQueue())
        return (poll |> then(interval)) |> restart
    }
}
