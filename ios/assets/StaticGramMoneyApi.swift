import Foundation

// StaticGram: custodial "Money" (Android SGMoneyActivity) — private TL overlay answered only by
// StaticGram servers. Amounts are nanoton for GRAM (1 GRAM = 1e9) and whole stars for Stars.
//   gramwallet.balance#08f07d41 wallet:long gram:long = gramwallet.Balance
//   gramwallet.result#ff0a2275 wallet:long fee:long replayed:Bool = gramwallet.Result
//   gramwallet.getBalance#aa6a9dac = gramwallet.Balance
//   gramwallet.send#270ecb99 user_id:long amount:long comment:string request_key:string = gramwallet.Result
//   gramwallet.sendToAddress#f4fd69e6 flags:# address:string amount:long comment:string request_key:string = gramwallet.Result
//   sgcard.starsResult#704a54d8 balance:long replayed:Bool = sgcard.StarsResult
//   sgcard.sendStars#a9341b5a user_id:InputUser amount:long comment:string request_key:string = sgcard.StarsResult
//   sgcard.getMoneyPrivacy#7d6e382c = account.PrivacyRules
//   sgcard.setMoneyPrivacy#f59b65ff rules:Vector<InputPrivacyRule> = account.PrivacyRules

@inline(__always)
private func sgSig(_ value: UInt32) -> Int32 {
    return Int32(bitPattern: value)
}

private let sgVectorSignature = sgSig(0x1cb5c415)

private func sgReadBool(_ reader: BufferReader) -> Bool? {
    guard let signature = reader.readInt32() else {
        return nil
    }
    if signature == sgSig(0x997275b5) {
        return true
    } else if signature == sgSig(0xbc799737) {
        return false
    }
    return nil
}

public struct SGApiGramBalance {
    public let wallet: Int64
    public let gram: Int64
}

public struct SGApiGramResult {
    public let wallet: Int64
    public let fee: Int64
    public let replayed: Bool
}

public struct SGApiStarsResult {
    public let balance: Int64
    public let replayed: Bool
}

private func sgParseGramResult(_ buffer: Buffer) -> SGApiGramResult? {
    let reader = BufferReader(buffer)
    guard let signature = reader.readInt32(), signature == sgSig(0xff0a2275), let wallet = reader.readInt64(), let fee = reader.readInt64(), let replayed = sgReadBool(reader) else {
        return nil
    }
    return SGApiGramResult(wallet: wallet, fee: fee, replayed: replayed)
}

public func sgApiGramGetBalance() -> (FunctionDescription, Buffer, DeserializeFunctionResponse<SGApiGramBalance>) {
    let buffer = Buffer()
    buffer.appendInt32(sgSig(0xaa6a9dac))
    return (FunctionDescription(name: "gramwallet.getBalance", parameters: []), buffer, DeserializeFunctionResponse { (buffer: Buffer) -> SGApiGramBalance? in
        let reader = BufferReader(buffer)
        guard let signature = reader.readInt32(), signature == sgSig(0x08f07d41), let wallet = reader.readInt64(), let gram = reader.readInt64() else {
            return nil
        }
        return SGApiGramBalance(wallet: wallet, gram: gram)
    })
}

public func sgApiGramSend(userId: Int64, amount: Int64, comment: String, requestKey: String) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<SGApiGramResult>) {
    let buffer = Buffer()
    buffer.appendInt32(sgSig(0x270ecb99))
    buffer.appendInt64(userId)
    buffer.appendInt64(amount)
    serializeString(comment, buffer: buffer, boxed: false)
    serializeString(requestKey, buffer: buffer, boxed: false)
    return (FunctionDescription(name: "gramwallet.send", parameters: [("userId", ConstructorParameterDescription(userId)), ("amount", ConstructorParameterDescription(amount))]), buffer, DeserializeFunctionResponse { (buffer: Buffer) -> SGApiGramResult? in
        return sgParseGramResult(buffer)
    })
}

public func sgApiGramSendToAddress(address: String, amount: Int64, comment: String, requestKey: String) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<SGApiGramResult>) {
    let buffer = Buffer()
    buffer.appendInt32(sgSig(0xf4fd69e6))
    buffer.appendInt32(0)
    serializeString(address, buffer: buffer, boxed: false)
    buffer.appendInt64(amount)
    serializeString(comment, buffer: buffer, boxed: false)
    serializeString(requestKey, buffer: buffer, boxed: false)
    return (FunctionDescription(name: "gramwallet.sendToAddress", parameters: [("address", ConstructorParameterDescription(address)), ("amount", ConstructorParameterDescription(amount))]), buffer, DeserializeFunctionResponse { (buffer: Buffer) -> SGApiGramResult? in
        return sgParseGramResult(buffer)
    })
}

public func sgApiSendStars(user: Api.InputUser, amount: Int64, comment: String, requestKey: String) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<SGApiStarsResult>) {
    let buffer = Buffer()
    buffer.appendInt32(sgSig(0xa9341b5a))
    user.serialize(buffer, true)
    buffer.appendInt64(amount)
    serializeString(comment, buffer: buffer, boxed: false)
    serializeString(requestKey, buffer: buffer, boxed: false)
    return (FunctionDescription(name: "sgcard.sendStars", parameters: [("amount", ConstructorParameterDescription(amount))]), buffer, DeserializeFunctionResponse { (buffer: Buffer) -> SGApiStarsResult? in
        let reader = BufferReader(buffer)
        guard let signature = reader.readInt32(), signature == sgSig(0x704a54d8), let balance = reader.readInt64(), let replayed = sgReadBool(reader) else {
            return nil
        }
        return SGApiStarsResult(balance: balance, replayed: replayed)
    })
}

public func sgApiGetMoneyPrivacy() -> (FunctionDescription, Buffer, DeserializeFunctionResponse<Api.account.PrivacyRules>) {
    let buffer = Buffer()
    buffer.appendInt32(sgSig(0x7d6e382c))
    return (FunctionDescription(name: "sgcard.getMoneyPrivacy", parameters: []), buffer, DeserializeFunctionResponse {
        Api.parse($0) as? Api.account.PrivacyRules
    })
}

public func sgApiSetMoneyPrivacy(rules: [Api.InputPrivacyRule]) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<Api.account.PrivacyRules>) {
    let buffer = Buffer()
    buffer.appendInt32(sgSig(0xf59b65ff))
    buffer.appendInt32(sgVectorSignature)
    buffer.appendInt32(Int32(rules.count))
    for rule in rules {
        rule.serialize(buffer, true)
    }
    return (FunctionDescription(name: "sgcard.setMoneyPrivacy", parameters: []), buffer, DeserializeFunctionResponse {
        Api.parse($0) as? Api.account.PrivacyRules
    })
}

public enum SGApiNftRecipient {
    case user(Api.InputUser)
    case address(String)
}

public func sgApiTransferNft(address: String, recipient: SGApiNftRecipient, requestKey: String) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<Bool>) {
    let buffer = Buffer()
    buffer.appendInt32(0x376c68d3)
    switch recipient {
    case .user: buffer.appendInt32(1)
    case .address: buffer.appendInt32(2)
    }
    serializeString(address, buffer: buffer, boxed: false)
    switch recipient {
    case let .user(user): user.serialize(buffer, true)
    case let .address(to): serializeString(to, buffer: buffer, boxed: false)
    }
    serializeString(requestKey, buffer: buffer, boxed: false)
    return (FunctionDescription(name: "gramwallet.transferNft", parameters: []), buffer, DeserializeFunctionResponse { buffer in
        return sgReadBool(BufferReader(buffer))
    })
}
