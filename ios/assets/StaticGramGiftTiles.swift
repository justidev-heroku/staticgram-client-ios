import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

public struct SGGiftTileSize: Equatable {
    public static let regular = SGGiftTileSize(width: 1, height: 1)
    public let width: Int32
    public let height: Int32

    public init(width: Int32, height: Int32) {
        self.width = min(3, max(1, width))
        self.height = min(2, max(1, height))
    }
}

public enum SGGiftTilesError: Error {
    case unavailable
}

public func sgGetGiftTileSizes(account: Account, peerId: EnginePeer.Id) -> Signal<[StarGiftReference: SGGiftTileSize], SGGiftTilesError> {
    return account.postbox.transaction { transaction -> Api.InputPeer? in
        if peerId == account.peerId { return .inputPeerSelf }
        return transaction.getPeer(peerId).flatMap { apiInputPeer($0) }
    }
    |> castError(SGGiftTilesError.self)
    |> mapToSignal { inputPeer -> Signal<[StarGiftReference: SGGiftTileSize], SGGiftTilesError> in
        guard let inputPeer else { return .fail(.unavailable) }
        return account.network.request(sgApiGetGiftTileSizes(peer: inputPeer), automaticFloodWait: false)
        |> mapError { _ in SGGiftTilesError.unavailable }
        |> map { tiles in
            var sizes: [StarGiftReference: SGGiftTileSize] = [:]
            for tile in tiles {
                let key: StarGiftReference
                switch tile.key {
                case let .message(id): key = .message(messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id))
                case let .saved(id): key = .peer(peerId: peerId, id: id)
                }
                sizes[key] = SGGiftTileSize(width: tile.width, height: tile.height)
            }
            return sizes
        }
    }
    |> timeout(20, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.unavailable))
}

public func sgSaveGiftTileSizes(account: Account, peerId: EnginePeer.Id, sizes: [StarGiftReference: SGGiftTileSize]) -> Signal<Bool, SGGiftTilesError> {
    return account.postbox.transaction { transaction -> (Api.InputPeer, [(Api.InputSavedStarGift, Int32, Int32)])? in
        let inputPeer: Api.InputPeer?
        if peerId == account.peerId {
            inputPeer = .inputPeerSelf
        } else {
            inputPeer = transaction.getPeer(peerId).flatMap { apiInputPeer($0) }
        }
        guard let inputPeer else { return nil }
        var tiles: [(Api.InputSavedStarGift, Int32, Int32)] = []
        for (reference, size) in sizes where size != .regular {
            guard let input = reference.apiStarGiftReference(transaction: transaction) else { return nil }
            tiles.append((input, size.width, size.height))
        }
        return (inputPeer, tiles)
    }
    |> castError(SGGiftTilesError.self)
    |> mapToSignal { request -> Signal<Bool, SGGiftTilesError> in
        guard let (inputPeer, tiles) = request else { return .fail(.unavailable) }
        return account.network.request(sgApiSaveGiftTileSizes(peer: inputPeer, tiles: tiles), automaticFloodWait: false)
        |> mapError { _ in SGGiftTilesError.unavailable }
    }
    |> timeout(20, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.unavailable))
}
