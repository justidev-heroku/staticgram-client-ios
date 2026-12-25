import Foundation
import Postbox
import SwiftSignalKit
import MtProtoKit
internal import TelegramApi

// XeroGram: "Money" — custodial GRAM + Stars balances on XeroGram servers (port of Android
// SGMoneyActivity). TL lives in TelegramApi/XeroGramMoneyApi.swift.

public let sgNanotonPerGram: Int64 = 1_000_000_000
public let sgMinGramTransfer: Int64 = 10_000_000
public let sgMaxStarsTransfer: Int64 = 1_000_000
public let sgMaxMoneyComment: Int = 256

public struct SGMoneyBalance: Equatable {
    // spendable GRAM = wallet + gram, nanoton
    public let wallet: Int64
    public let gram: Int64

    public var total: Int64 {
        return self.wallet.addingReportingOverflow(self.gram).overflow ? 0 : self.wallet + self.gram
    }
}

public struct SGMoneySendResult: Equatable {
    public let balance: Int64
    public let fee: Int64
    public let replayed: Bool
}

public enum SGMoneyError: Equatable {
    case server(String)
    case userNotFound
    case parse

    public var code: String {
        switch self {
        case let .server(text):
            return text
        case .userNotFound:
            return "USER_ID_INVALID"
        case .parse:
            return "RESPONSE_INVALID"
        }
    }
}

private func sgMoneyError(_ error: MTRpcError) -> SGMoneyError {
    let text = error.errorDescription ?? ""
    return .server(text.isEmpty ? "ERROR_\(error.errorCode)" : text)
}

public func sgFormatGram(_ nanoton: Int64) -> String {
    let negative = nanoton < 0
    let value = nanoton.magnitude
    let whole = value / UInt64(sgNanotonPerGram)
    var fraction = String(value % UInt64(sgNanotonPerGram))
    while fraction.count < 9 {
        fraction = "0" + fraction
    }
    while fraction.hasSuffix("0") {
        fraction.removeLast()
    }
    let body = fraction.isEmpty ? "\(whole)" : "\(whole).\(fraction)"
    return negative ? "-" + body : body
}

// "1.5", "1,5", "0.01" -> nanoton; nil for garbage, more than 9 decimals or overflow.
public func sgParseGram(_ text: String) -> Int64? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: " ", with: "")
    if trimmed.isEmpty {
        return nil
    }
    let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
    if parts.count > 2 {
        return nil
    }
    let wholeText = parts[0].isEmpty ? "0" : String(parts[0])
    var fractionText = parts.count == 2 ? String(parts[1]) : ""
    if fractionText.count > 9 || !wholeText.allSatisfy({ $0.isASCII && $0.isNumber }) || !fractionText.allSatisfy({ $0.isASCII && $0.isNumber }) {
        return nil
    }
    while fractionText.count < 9 {
        fractionText += "0"
    }
    guard let whole = Int64(wholeText), let fraction = Int64(fractionText) else {
        return nil
    }
    let (scaled, overflow1) = whole.multipliedReportingOverflow(by: sgNanotonPerGram)
    let (sum, overflow2) = scaled.addingReportingOverflow(fraction)
    if overflow1 || overflow2 {
        return nil
    }
    return sum
}

public func sgMoneyGramBalance(account: Account) -> Signal<SGMoneyBalance, SGMoneyError> {
    return account.network.request(sgApiGramGetBalance())

    |> mapError(sgMoneyError)
    |> map { result -> SGMoneyBalance in
        return SGMoneyBalance(wallet: result.wallet, gram: result.gram)
    }
}

public func sgMoneySendGram(account: Account, peerId: PeerId, amount: Int64, comment: String, requestKey: String) -> Signal<SGMoneySendResult, SGMoneyError> {
    let userId = peerId.id._internalGetInt64Value()
    return account.network.request(sgApiGramSend(userId: userId, amount: amount, comment: comment, requestKey: requestKey), automaticFloodWait: false)

    |> mapError(sgMoneyError)
    |> map { result -> SGMoneySendResult in
        return SGMoneySendResult(balance: result.wallet, fee: result.fee, replayed: result.replayed)
    }
}

public func sgMoneySendGramToAddress(account: Account, address: String, amount: Int64, comment: String, requestKey: String) -> Signal<SGMoneySendResult, SGMoneyError> {
    return account.network.request(sgApiGramSendToAddress(address: address, amount: amount, comment: comment, requestKey: requestKey), automaticFloodWait: false)

    |> mapError(sgMoneyError)
    |> map { result -> SGMoneySendResult in
        return SGMoneySendResult(balance: result.wallet, fee: result.fee, replayed: result.replayed)
    }
}

public func sgMoneySendStars(account: Account, peerId: PeerId, amount: Int64, comment: String, requestKey: String) -> Signal<SGMoneySendResult, SGMoneyError> {
    return account.postbox.transaction { transaction -> Api.InputUser? in
        return transaction.getPeer(peerId).flatMap(apiInputUser)
    }
    |> castError(SGMoneyError.self)
    |> mapToSignal { inputUser -> Signal<SGMoneySendResult, SGMoneyError> in
        guard let inputUser = inputUser else {
            return .fail(.userNotFound)
        }
        return account.network.request(sgApiSendStars(user: inputUser, amount: amount, comment: comment, requestKey: requestKey), automaticFloodWait: false)

        |> mapError(sgMoneyError)
        |> map { result -> SGMoneySendResult in
            return SGMoneySendResult(balance: result.balance, fee: 0, replayed: result.replayed)
        }
    }
}

// Human text for server error codes (texts mirror the Android client).
public func sgMoneyErrorText(_ error: SGMoneyError, russian: Bool) -> String {
    let code = error.code
    func t(_ ru: String, _ en: String) -> String {
        return russian ? ru : en
    }
    if code.hasPrefix("SESSION_TOO_FRESH") {
        guard let minutes = xgWaitMinutes(code) else {
            return t("На новом устройстве переводы временно недоступны. Попробуйте позже.", "Transfers are temporarily unavailable on this new device. Try again later.")
        }
        let wait = russian ? "\(minutes / 60) ч \(minutes % 60) мин" : "\(minutes / 60) h \(minutes % 60) min"
        return t("После входа на новом устройстве переводы временно недоступны. Осталось \(wait). Можно отправить с устройства, где вы вошли раньше.", "Transfers are temporarily unavailable on this new device. Try again in \(wait) or use your earlier device.")
    }
    if code.hasPrefix("STARS_TRANSFER_COMMENT_PRICE_") || code.hasPrefix("GRAM_TRANSFER_COMMENT_PRICE_") {
        let price = code.components(separatedBy: "_").last ?? ""
        return t("Получатель берёт \(price) за комментарий. Отправьте без комментария.", "The recipient charges \(price) for a comment. Send without a comment.")
    }
    switch code {
    case "MONEY_TRANSFER_FORBIDDEN":
        return t("Пользователь запретил переводы.", "This user doesn't accept transfers.")
    case "BALANCE_TOO_LOW":
        return t("Недостаточно средств.", "Insufficient balance.")
    case "GRAM_AMOUNT_TOO_SMALL":
        return t("Минимальная сумма — 0.01 GRAM.", "The minimum amount is 0.01 GRAM.")
    case "STARS_AMOUNT_INVALID":
        return t("Неверное количество звёзд.", "Invalid amount of stars.")
    case "WALLET_CARD_COMMENT_TOO_LONG":
        return t("Комментарий слишком длинный (до 256 символов).", "The comment is too long (256 characters max).")
    case "GRAM_EXTERNAL_ADDRESS_UNSUPPORTED":
        return t("Переводы на внешние адреса пока недоступны.", "Transfers to external addresses are not available yet.")
    case "ADDRESS_INVALID", "WALLET_ADDRESS_INVALID", "GRAM_ADDRESS_INVALID":
        return t("Неверный адрес.", "Invalid address.")
    case "USER_IS_BOT":
        return t("Ботам переводить нельзя.", "You can't send money to bots.")
    case "USER_ID_INVALID":
        return t("Пользователь не найден.", "User not found.")
    case "RESPONSE_INVALID":
        return t("Сервер вернул неожиданный ответ.", "Unexpected server response.")
    default:
        return code
    }
}

public enum SGNftRecipient {
    case user(EnginePeer.Id)
    case address(String)
}

public func sgTransferNft(account: Account, address: String, recipient: SGNftRecipient, requestKey: String) -> Signal<Bool, SGMoneyError> {
    let recipientSignal: Signal<SGApiNftRecipient?, NoError>
    switch recipient {
    case let .user(user):
        recipientSignal = account.postbox.transaction { transaction in
            return transaction.getPeer(user).flatMap(apiInputUser).map(SGApiNftRecipient.user)
        }
    case let .address(destination):
        recipientSignal = .single(.address(destination))
    }
    return recipientSignal
    |> castError(SGMoneyError.self)
    |> mapToSignal { input -> Signal<Bool, SGMoneyError> in
        guard let input else { return .fail(.userNotFound) }
        return account.network.request(sgApiTransferNft(address: address, recipient: input, requestKey: requestKey), automaticFloodWait: false)
        |> mapError(sgMoneyError)
    }
    |> timeout(20, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.parse))
}

// A single rejection can arrive as both a method error and an MTProto popup.
// Pair opposite events only. A second attempt can still report its own error.
private let xgFreshEvents = Atomic<[PeerId: (popup: Bool, time: TimeInterval)]>(value: [:])
public func xgShowFreshWarning(account: PeerId, popup: Bool) -> Bool {
    let now = ProcessInfo.processInfo.systemUptime
    var show = true
    let _ = xgFreshEvents.modify { events in
        var live = events.filter { now - $0.value.time < 4 }
        if let last = live[account], last.popup != popup {
            live.removeValue(forKey: account)
            show = false
        } else {
            live[account] = (popup, now)
        }
        return live
    }
    return show
}
