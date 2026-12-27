import Foundation
import Postbox
import SwiftSignalKit
import MtProtoKit
internal import TelegramApi

public enum XGMoneyPrivacyMode: Int, CaseIterable {
    case everybody
    case contacts
    case nobody
}

// Keep exceptions in their original order, including ones this picker cannot edit.
struct XGMoneyPrivacyRules {
    let mode: XGMoneyPrivacyMode
    private let exceptions: [Api.InputPrivacyRule]

    init?(_ response: Api.account.PrivacyRules, ownId: Int64) {
        guard case let .privacyRules(data) = response, !data.rules.isEmpty else {
            return nil
        }
        var users: [Int64: Api.InputUser] = [ownId: .inputUserSelf]
        for user in data.users {
            if case let .user(value) = user, value.id != ownId, let accessHash = value.accessHash {
                users[value.id] = .inputUser(.init(userId: value.id, accessHash: accessHash))
            }
        }
        func inputUsers(_ ids: [Int64]) -> [Api.InputUser]? {
            var result: [Api.InputUser] = []
            for id in ids {
                guard let user = users[id] else { return nil }
                result.append(user)
            }
            return result
        }

        var all: Bool?
        var contacts: Bool?
        var exceptions: [Api.InputPrivacyRule] = []
        for rule in data.rules {
            switch rule {
            case .privacyValueAllowAll:
                if all == nil { all = true }
            case .privacyValueDisallowAll:
                if all == nil { all = false }
            case .privacyValueAllowContacts:
                if contacts == nil { contacts = true }
            case .privacyValueDisallowContacts:
                if contacts == nil { contacts = false }
            case let .privacyValueAllowUsers(value):
                guard let list = inputUsers(value.users) else { return nil }
                exceptions.append(.inputPrivacyValueAllowUsers(.init(users: list)))
            case let .privacyValueDisallowUsers(value):
                guard let list = inputUsers(value.users) else { return nil }
                exceptions.append(.inputPrivacyValueDisallowUsers(.init(users: list)))
            case let .privacyValueAllowChatParticipants(value):
                exceptions.append(.inputPrivacyValueAllowChatParticipants(.init(chats: value.chats)))
            case let .privacyValueDisallowChatParticipants(value):
                exceptions.append(.inputPrivacyValueDisallowChatParticipants(.init(chats: value.chats)))
            case .privacyValueAllowPremium:
                exceptions.append(.inputPrivacyValueAllowPremium)
            case .privacyValueAllowCloseFriends:
                exceptions.append(.inputPrivacyValueAllowCloseFriends)
            case .privacyValueAllowBots:
                exceptions.append(.inputPrivacyValueAllowBots)
            case .privacyValueDisallowBots:
                exceptions.append(.inputPrivacyValueDisallowBots)
            }
        }
        // "Everyone except contacts" has no equivalent among these three modes.
        guard !(all == true && contacts == false) else { return nil }
        self.mode = all == true ? .everybody : (contacts == true ? .contacts : .nobody)
        self.exceptions = exceptions
    }

    func inputRules(for mode: XGMoneyPrivacyMode) -> [Api.InputPrivacyRule] {
        let base: Api.InputPrivacyRule
        switch mode {
        case .everybody: base = .inputPrivacyValueAllowAll
        case .contacts: base = .inputPrivacyValueAllowContacts
        case .nobody: base = .inputPrivacyValueDisallowAll
        }
        return self.exceptions + [base]
    }
}

private func xgMoneyPrivacyRequest(account: Account, rules: [Api.InputPrivacyRule]? = nil) -> Signal<XGMoneyPrivacyRules, SGMoneyError> {
    let request = rules.map { sgApiSetMoneyPrivacy(rules: $0) } ?? sgApiGetMoneyPrivacy()
    let ownId = account.peerId.id._internalGetInt64Value()
    return account.network.request(request, automaticFloodWait: false, failOnServerErrors: true)
    |> mapError { SGMoneyError.server($0.errorDescription ?? "ERROR") }
    |> mapToSignal { response -> Signal<XGMoneyPrivacyRules, SGMoneyError> in
        guard let parsed = XGMoneyPrivacyRules(response, ownId: ownId) else { return .fail(.parse) }
        return .single(parsed)
    }
    |> timeout(20.0, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.server("TIMEOUT")))
}

public func xgGetMoneyPrivacy(account: Account) -> Signal<XGMoneyPrivacyMode, SGMoneyError> {
    return xgMoneyPrivacyRequest(account: account) |> map { $0.mode }
}

public func xgSetMoneyPrivacy(account: Account, mode: XGMoneyPrivacyMode) -> Signal<XGMoneyPrivacyMode, SGMoneyError> {
    // Refresh immediately before writing so edits on other clients are included.
    return xgMoneyPrivacyRequest(account: account)
    |> mapToSignal { current -> Signal<XGMoneyPrivacyMode, SGMoneyError> in
        if current.mode == mode { return .single(current.mode) }
        return xgMoneyPrivacyRequest(account: account, rules: current.inputRules(for: mode))
        |> map { $0.mode }
    }
}
