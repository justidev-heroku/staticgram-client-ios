import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

private func sgDecodeMoneyPrivacy(account: Account, response: Api.account.PrivacyRules) -> Signal<SelectivePrivacySettings, SGMoneyError> {
    return account.postbox.transaction { transaction -> SelectivePrivacySettings? in
        let rules: [Api.PrivacyRule]
        let users: [Api.User]
        let chats: [Api.Chat]
        switch response {
        case let .privacyRules(data):
            (rules, users, chats) = (data.rules, data.users, data.chats)
        }
        var peers: [PeerId: SelectivePrivacyPeer] = [:]
        for user in users {
            let peer = TelegramUser(user: user)
            peers[peer.id] = SelectivePrivacyPeer(peer: peer, participantCount: nil)
        }
        for chat in chats {
            if let peer = parseTelegramGroupOrChannel(chat: chat) {
                let count: Int32?
                if case let .channel(channel) = chat { count = channel.participantsCount }
                else { count = nil }
                peers[peer.id] = SelectivePrivacyPeer(peer: peer, participantCount: count)
            }
        }
        for rule in rules {
            let ids: [Int64]
            let namespaces: [PeerId.Namespace]
            switch rule {
            case let .privacyValueAllowUsers(values):
                ids = values.users
                namespaces = [Namespaces.Peer.CloudUser]
            case let .privacyValueDisallowUsers(values):
                ids = values.users
                namespaces = [Namespaces.Peer.CloudUser]
            case let .privacyValueAllowChatParticipants(values):
                ids = values.chats
                namespaces = [Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel]
            case let .privacyValueDisallowChatParticipants(values):
                ids = values.chats
                namespaces = [Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel]
            default:
                continue
            }
            for id in ids {
                let keys = namespaces.map { PeerId(namespace: $0, id: PeerId.Id._internalFromInt64Value(id)) }
                if !keys.contains(where: { peers[$0] != nil }) {
                    guard let peer = keys.compactMap({ transaction.getPeer($0) }).first else { return nil }
                    peers[peer.id] = SelectivePrivacyPeer(peer: peer, participantCount: nil)
                }
            }
        }
        updatePeersCustom(transaction: transaction, peers: peers.values.map { $0.peer }, update: { current, updated in
            if let current = current as? TelegramUser, current.accessHash != nil,
               let updated = updated as? TelegramUser, updated.accessHash == nil {
                return current
            }
            return updated
        })
        return SelectivePrivacySettings(apiRules: rules, peers: peers)
    }
    |> castError(SGMoneyError.self)
    |> mapToSignal { settings -> Signal<SelectivePrivacySettings, SGMoneyError> in
        guard let settings else { return .fail(.parse) }
        return .single(settings)
    }
}

public func sgMoneyPrivacy(account: Account) -> Signal<SelectivePrivacySettings, SGMoneyError> {
    return account.network.request(sgApiGetMoneyPrivacy(), automaticFloodWait: false)
    |> mapError { SGMoneyError.server($0.errorDescription ?? "MONEY_PRIVACY_UNAVAILABLE") }
    |> mapToSignal { sgDecodeMoneyPrivacy(account: account, response: $0) }
    |> timeout(20, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.parse))
}

public func sgMoneySetPrivacy(account: Account, settings: SelectivePrivacySettings) -> Signal<SelectivePrivacySettings, SGMoneyError> {
    return account.postbox.transaction { transaction -> [Api.InputPrivacyRule]? in
        let people: [PeerId: SelectivePrivacyPeer]
        switch settings {
        case let .enableEveryone(disableFor):
            people = disableFor
        case let .enableContacts(enableFor, disableFor, _, _):
            people = enableFor.merging(disableFor, uniquingKeysWith: { first, _ in first })
        case let .disableEveryone(enableFor, _, _, _):
            people = enableFor
        }
        for (id, value) in people where id.namespace == Namespaces.Peer.CloudUser {
            if id != account.peerId,
               transaction.getPeer(id).flatMap(apiInputUser) == nil,
               apiInputUser(value.peer) == nil {
                return nil
            }
        }
        return apiSelectivePrivacyRules(transaction: transaction, settings: settings, fallbackPeers: people, accountPeerId: account.peerId)
    }
    |> castError(SGMoneyError.self)
    |> mapToSignal { rules -> Signal<SelectivePrivacySettings, SGMoneyError> in
        guard let rules else { return .fail(.userNotFound) }
        return account.network.request(sgApiSetMoneyPrivacy(rules: rules), automaticFloodWait: false)
        |> mapError { SGMoneyError.server($0.errorDescription ?? "MONEY_PRIVACY_UNAVAILABLE") }
        |> mapToSignal { sgDecodeMoneyPrivacy(account: account, response: $0) }
    }
    |> timeout(20, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.parse))
}
