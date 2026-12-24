import Foundation

public struct SGApiCardSticker {
    public let gift: Api.StarGift?
    public let document: Api.Document?
    public let x: Double
    public let y: Double
    public let scale: Double
    public let rotation: Double
}

public struct SGApiWalletCard {
    public let kind: Int32
    public let background: Api.StarGift?
    public let stickers: [SGApiCardSticker]
    public let balance: Int64
}

public struct SGApiWalletCards {
    public let purchased: Bool
    public let cards: [SGApiWalletCard]
    public let availableStars: Int64?
}

public struct SGApiInputCardSticker {
    public enum Media {
        case gift(String)
        case document(Api.InputDocument)
    }
    public let media: Media
    public let x: Double
    public let y: Double
    public let scale: Double
    public let rotation: Double

    public init(media: Media, x: Double, y: Double, scale: Double, rotation: Double) {
        self.media = media
        self.x = x
        self.y = y
        self.scale = scale
        self.rotation = rotation
    }
}

private func sgParseCard(_ reader: BufferReader) -> SGApiWalletCard? {
    guard reader.readInt32() == 0x70632282, let flags = reader.readInt32(), (flags & ~1) == 0,
          let kind = reader.readInt32(), kind == 0 || kind == 1 else { return nil }
    var background: Api.StarGift?
    if flags & 1 != 0 {
        guard let signature = reader.readInt32(), let gift = Api.parse(reader, signature: signature) as? Api.StarGift else { return nil }
        background = gift
    }
    guard reader.readInt32() == 0x1cb5c415, let count = reader.readInt32(), (0 ... 12).contains(count) else { return nil }
    var stickers: [SGApiCardSticker] = []
    for _ in 0 ..< count {
        guard reader.readInt32() == Int32(bitPattern: 0xae3e8045), let flags = reader.readInt32(),
              flags == 1 || flags == 2 else { return nil }
        var gift: Api.StarGift?
        var document: Api.Document?
        if flags == 1 {
            guard let signature = reader.readInt32(), let value = Api.parse(reader, signature: signature) as? Api.StarGift else { return nil }
            gift = value
        } else {
            guard let signature = reader.readInt32(), let value = Api.parse(reader, signature: signature) as? Api.Document else { return nil }
            document = value
        }
        guard let x = reader.readDouble(), let y = reader.readDouble(), let scale = reader.readDouble(), let rotation = reader.readDouble(),
              (0 ... 1).contains(x), (0 ... 1).contains(y), (0.05 ... 1).contains(scale), (-180 ... 180).contains(rotation) else { return nil }
        stickers.append(SGApiCardSticker(gift: gift, document: document, x: x, y: y, scale: scale, rotation: rotation))
    }
    guard let balance = reader.readInt64(), balance >= 0 else { return nil }
    return SGApiWalletCard(kind: kind, background: background, stickers: stickers, balance: balance)
}

public func sgApiGetWalletCards(user: Api.InputUser) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<SGApiWalletCards>) {
    let buffer = Buffer()
    buffer.appendInt32(Int32(bitPattern: 0xa4ea727d))
    user.serialize(buffer, true)
    return (FunctionDescription(name: "sgcard.getCards", parameters: []), buffer, DeserializeFunctionResponse { buffer in
        let reader = BufferReader(buffer)
        guard reader.readInt32() == Int32(bitPattern: 0x81f8a95e), let flags = reader.readInt32(), (flags & ~3) == 0,
              reader.readInt32() == 0x1cb5c415, let count = reader.readInt32(), (0 ... 2).contains(count) else { return nil }
        var cards: [SGApiWalletCard] = []
        for _ in 0 ..< count {
            guard let card = sgParseCard(reader) else { return nil }
            cards.append(card)
        }
        guard reader.readInt32() == 0x1cb5c415, let userCount = reader.readInt32(), (0 ... 50).contains(userCount) else { return nil }
        for _ in 0 ..< userCount {
            guard let signature = reader.readInt32(), Api.parse(reader, signature: signature) is Api.User else { return nil }
        }
        var availableStars: Int64?
        if flags & 2 != 0 {
            guard let value = reader.readInt64() else { return nil }
            availableStars = value
        }
        return SGApiWalletCards(purchased: flags & 1 != 0, cards: cards, availableStars: availableStars)
    })
}

public func sgApiSaveWalletCard(kind: Int32, background: String?, stickers: [SGApiInputCardSticker]) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<SGApiWalletCard>) {
    let buffer = Buffer()
    buffer.appendInt32(0x68500e80)
    buffer.appendInt32(background == nil ? 0 : 1)
    buffer.appendInt32(kind)
    if let background { serializeString(background, buffer: buffer, boxed: false) }
    buffer.appendInt32(0x1cb5c415)
    buffer.appendInt32(Int32(stickers.count))
    for sticker in stickers {
        buffer.appendInt32(0x44d6c962)
        switch sticker.media {
        case let .gift(slug):
            buffer.appendInt32(1)
            serializeString(slug, buffer: buffer, boxed: false)
        case let .document(document):
            buffer.appendInt32(2)
            document.serialize(buffer, true)
        }
        serializeDouble(sticker.x, buffer: buffer, boxed: false)
        serializeDouble(sticker.y, buffer: buffer, boxed: false)
        serializeDouble(sticker.scale, buffer: buffer, boxed: false)
        serializeDouble(sticker.rotation, buffer: buffer, boxed: false)
    }
    return (FunctionDescription(name: "sgcard.saveCard", parameters: []), buffer, DeserializeFunctionResponse { sgParseCard(BufferReader($0)) })
}
