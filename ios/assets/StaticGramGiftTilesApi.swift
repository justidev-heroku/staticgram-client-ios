import Foundation

public enum SGApiGiftTileKey: Hashable {
    case message(Int32)
    case saved(Int64)
}

public struct SGApiGiftTileSize {
    public let key: SGApiGiftTileKey
    public let width: Int32
    public let height: Int32
}

public func sgApiGetGiftTileSizes(peer: Api.InputPeer) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<[SGApiGiftTileSize]>) {
    let buffer = Buffer()
    buffer.appendInt32(0x347dacd5)
    peer.serialize(buffer, true)
    return (FunctionDescription(name: "sggifts.getTileSizes", parameters: []), buffer, DeserializeFunctionResponse { buffer in
        let reader = BufferReader(buffer)
        guard reader.readInt32() == 0x4ebacdd8, reader.readInt32() == 0x1cb5c415,
              let count = reader.readInt32(), (0 ... 100).contains(count) else { return nil }
        var result: [SGApiGiftTileSize] = []
        for _ in 0 ..< count {
            guard reader.readInt32() == Int32(bitPattern: 0xe654f510), let flags = reader.readInt32() else { return nil }
            let key: SGApiGiftTileKey
            switch flags {
            case 1:
                guard let id = reader.readInt32() else { return nil }
                key = .message(id)
            case 2:
                guard let id = reader.readInt64() else { return nil }
                key = .saved(id)
            default:
                return nil
            }
            guard let width = reader.readInt32(), (1 ... 3).contains(width),
                  let height = reader.readInt32(), (1 ... 2).contains(height) else { return nil }
            result.append(SGApiGiftTileSize(key: key, width: width, height: height))
        }
        return result
    })
}

public func sgApiSaveGiftTileSizes(peer: Api.InputPeer, tiles: [(Api.InputSavedStarGift, Int32, Int32)]) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<Bool>) {
    let buffer = Buffer()
    buffer.appendInt32(Int32(bitPattern: 0xfc50fd2f))
    peer.serialize(buffer, true)
    buffer.appendInt32(0x1cb5c415)
    buffer.appendInt32(Int32(tiles.count))
    for (gift, width, height) in tiles {
        buffer.appendInt32(0x08b711b1)
        gift.serialize(buffer, true)
        buffer.appendInt32(width)
        buffer.appendInt32(height)
    }
    return (FunctionDescription(name: "sggifts.saveTileSizes", parameters: []), buffer, DeserializeFunctionResponse { buffer in
        guard let signature = BufferReader(buffer).readInt32() else { return nil }
        switch UInt32(bitPattern: signature) {
        case 0x997275b5: return true
        case 0xbc799737: return false
        default: return nil
        }
    })
}
