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

public enum SGApiMoneyPrivacy {
    case everybody
    case contacts
    case nobody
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

// account.privacyRules — only the rules vector is read (chats/users after it are not needed),
// collapsed to the three choices the Android screen offers.
private func sgParseMoneyPrivacy(_ buffer: Buffer) -> SGApiMoneyPrivacy? {
    let reader = BufferReader(buffer)
    guard let signature = reader.readInt32(), signature == sgSig(0x50a04e45) else {
        return nil
    }
    guard let vector = reader.readInt32(), vector == sgVectorSignature, let count = reader.readInt32(), count >= 0, count <= 1000 else {
        return nil
    }
    var allowAll = false
    var allowContacts = false
    for _ in 0 ..< Int(count) {
        guard let rule = reader.readInt32() else {
            return nil
        }
        switch UInt32(bitPattern: rule) {
        case 0x65427b82:
            allowAll = true
        case 0xfffe1bac:
            allowContacts = true
        case 0xf888fa1a, 0x8b73e763, 0xf7e8d89b, 0xece9814b, 0x21461b5d, 0xf6a5f82f:
            break
        case 0xb8905fb2, 0xe4621141, 0x6b134e8e, 0x41c87565:
            guard let inner = reader.readInt32(), inner == sgVectorSignature, let n = reader.readInt32(), n >= 0, n <= 100000 else {
                return nil
            }
            for _ in 0 ..< Int(n) {
                guard reader.readInt64() != nil else {
                    return nil
                }
            }
        default:
            return nil
        }
    }
    if allowAll {
        return .everybody
    } else if allowContacts {
        return .contacts
    } else {
        return .nobody
    }
}

public func sgApiGetMoneyPrivacy() -> (FunctionDescription, Buffer, DeserializeFunctionResponse<SGApiMoneyPrivacy>) {
    let buffer = Buffer()
    buffer.appendInt32(sgSig(0x7d6e382c))
    return (FunctionDescription(name: "sgcard.getMoneyPrivacy", parameters: []), buffer, DeserializeFunctionResponse { (buffer: Buffer) -> SGApiMoneyPrivacy? in
        return sgParseMoneyPrivacy(buffer)
    })
}

public func sgApiSetMoneyPrivacy(_ value: SGApiMoneyPrivacy) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<SGApiMoneyPrivacy>) {
    let buffer = Buffer()
    buffer.appendInt32(sgSig(0xf59b65ff))
    buffer.appendInt32(sgVectorSignature)
    switch value {
    case .everybody:
        buffer.appendInt32(1)
        buffer.appendInt32(sgSig(0x184b35ce))
    case .contacts:
        buffer.appendInt32(2)
        buffer.appendInt32(sgSig(0x0d09e07b))
        buffer.appendInt32(sgSig(0xd66b66c9))
    case .nobody:
        buffer.appendInt32(1)
        buffer.appendInt32(sgSig(0xd66b66c9))
    }
    return (FunctionDescription(name: "sgcard.setMoneyPrivacy", parameters: []), buffer, DeserializeFunctionResponse { (buffer: Buffer) -> SGApiMoneyPrivacy? in
        return sgParseMoneyPrivacy(buffer)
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
