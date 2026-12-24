import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

public enum SGWalletCardKind: Int32 {
    case gram = 0
    case stars = 1
}

public struct SGWalletCardSticker: Equatable {
    public enum Media: Equatable {
        case gift(StarGift.UniqueGift)
        case document(TelegramMediaFile)
    }

    public let media: Media
    public var x: Double
    public var y: Double
    public var scale: Double
    public var rotation: Double

    public init(media: Media, x: Double = 0.63, y: Double = 0.35, scale: Double = 0.23, rotation: Double = 0) {
        self.media = media
        self.x = x
        self.y = y
        self.scale = scale
        self.rotation = rotation
    }
}

public struct SGWalletCard: Equatable {
    public let kind: SGWalletCardKind
    public var background: StarGift.UniqueGift?
    public var stickers: [SGWalletCardSticker]
    public let balance: Int64
    public init(kind: SGWalletCardKind, background: StarGift.UniqueGift? = nil, stickers: [SGWalletCardSticker] = [], balance: Int64) {
        self.kind = kind
        self.background = background
        self.stickers = stickers
        self.balance = balance
    }
}

public struct SGWalletCards: Equatable {
    public let purchased: Bool
    public let cards: [SGWalletCard]
    public let availableStars: Int64?

    public init(purchased: Bool, cards: [SGWalletCard], availableStars: Int64?) {
        self.purchased = purchased
        self.cards = cards
        self.availableStars = availableStars
    }
}

private func sgWalletCard(_ card: SGApiWalletCard) -> SGWalletCard? {
    func uniqueGift(_ input: Api.StarGift?) -> StarGift.UniqueGift? {
        guard let input, case let .unique(gift)? = StarGift(apiStarGift: input) else { return nil }
        return gift
    }
    guard let kind = SGWalletCardKind(rawValue: card.kind) else { return nil }
    let stickers = card.stickers.compactMap { sticker -> SGWalletCardSticker? in
        guard sticker.x.isFinite, sticker.y.isFinite, sticker.rotation.isFinite, sticker.scale.isFinite else { return nil }
        let media: SGWalletCardSticker.Media
        if let gift = uniqueGift(sticker.gift) {
            media = .gift(gift)
        } else if let document = sticker.document, let file = telegramMediaFileFromApiDocument(document, altDocuments: nil) {
            media = .document(file)
        } else {
            return nil
        }
        return SGWalletCardSticker(media: media, x: sticker.x, y: sticker.y, scale: sticker.scale, rotation: sticker.rotation)
    }
    guard stickers.count == card.stickers.count else { return nil }
    return SGWalletCard(kind: kind, background: uniqueGift(card.background), stickers: stickers, balance: card.balance)
}

public func sgGetWalletCards(account: Account, peerId: EnginePeer.Id) -> Signal<SGWalletCards, SGMoneyError> {
    return account.postbox.transaction { transaction -> Api.InputUser? in
        if peerId == account.peerId { return .inputUserSelf }
        return transaction.getPeer(peerId).flatMap(apiInputUser)
    }
    |> castError(SGMoneyError.self)
    |> mapToSignal { user -> Signal<SGWalletCards, SGMoneyError> in
        guard let user else { return .fail(.userNotFound) }
        return account.network.request(sgApiGetWalletCards(user: user), automaticFloodWait: false)
        |> mapError { SGMoneyError.server($0.errorDescription ?? "WALLET_CARDS_UNAVAILABLE") }
        |> map { SGWalletCards(purchased: $0.purchased, cards: $0.cards.compactMap(sgWalletCard), availableStars: $0.availableStars) }
    }
    |> timeout(20, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.parse))
}

public func sgSaveWalletCard(account: Account, card: SGWalletCard) -> Signal<SGWalletCard, SGMoneyError> {
    guard card.stickers.count <= 12 else { return .fail(.parse) }
    var stickers: [SGApiInputCardSticker] = []
    for sticker in card.stickers {
        guard (0 ... 1).contains(sticker.x), (0 ... 1).contains(sticker.y),
              (0.05 ... 0.6).contains(sticker.scale), (-180 ... 180).contains(sticker.rotation) else { return .fail(.parse) }
        let media: SGApiInputCardSticker.Media
        switch sticker.media {
        case let .gift(gift):
            media = .gift(gift.slug)
        case let .document(file):
            guard let resource = file.resource as? CloudDocumentMediaResource else { return .fail(.parse) }
            media = .document(.inputDocument(.init(id: resource.fileId, accessHash: resource.accessHash, fileReference: Buffer(data: resource.fileReference ?? Data()))))
        }
        stickers.append(SGApiInputCardSticker(media: media, x: sticker.x, y: sticker.y, scale: sticker.scale, rotation: sticker.rotation))
    }
    return account.network.request(sgApiSaveWalletCard(kind: card.kind.rawValue, background: card.background?.slug, stickers: stickers), automaticFloodWait: false)
    |> mapError { SGMoneyError.server($0.errorDescription ?? "WALLET_CARDS_UNAVAILABLE") }
    |> mapToSignal { result -> Signal<SGWalletCard, SGMoneyError> in
        guard let card = sgWalletCard(result) else { return .fail(.parse) }
        return .single(card)
    }
    |> timeout(20, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.parse))
}
