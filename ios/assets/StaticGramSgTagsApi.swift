import Foundation

// StaticGram: sgtags.* (gramsrv third_party/td/_schema/sgtags.tl), member tag colors. A private TL overlay
// that only StaticGram servers answer; Telegram participant/message objects stay unchanged.
//   sgtags.tagColor#2401dfec user_id:long color:int = sgtags.TagColor
//   sgtags.tagColors#5d1ebc4d colors:Vector<sgtags.TagColor> = sgtags.TagColors
//   sgtags.getTagColors#0a30a2bd peer:InputPeer = sgtags.TagColors

public struct SGApiTagColor {
    public let userId: Int64
    // 0xRRGGBB
    public let color: Int32
}

public func sgApiGetTagColors(peer: Api.InputPeer) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<[SGApiTagColor]>) {
    let buffer = Buffer()
    buffer.appendInt32(0x0a30a2bd)
    peer.serialize(buffer, true)
    return (FunctionDescription(name: "sgtags.getTagColors", parameters: [("peer", ConstructorParameterDescription(peer))]), buffer, DeserializeFunctionResponse { (buffer: Buffer) -> [SGApiTagColor]? in
        let reader = BufferReader(buffer)
        guard let signature = reader.readInt32(), signature == 0x5d1ebc4d else {
            return nil
        }
        guard let vectorSignature = reader.readInt32(), vectorSignature == 0x1cb5c415, let count = reader.readInt32(), count >= 0, count <= 100000 else {
            return nil
        }
        var result: [SGApiTagColor] = []
        for _ in 0 ..< Int(count) {
            guard let itemSignature = reader.readInt32(), itemSignature == 0x2401dfec, let userId = reader.readInt64(), let color = reader.readInt32() else {
                return nil
            }
            result.append(SGApiTagColor(userId: userId, color: color))
        }
        return result
    })
}

public func sgApiSetTagColor(peer: Api.InputPeer, participant: Api.InputPeer, color: Int32?) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<Bool>) {
    let buffer = Buffer()
    buffer.appendInt32(Int32(bitPattern: 0xd31e06b5))
    buffer.appendInt32(color == nil ? 0 : 1)
    peer.serialize(buffer, true)
    participant.serialize(buffer, true)
    if let color {
        buffer.appendInt32(color)
    }
    return (FunctionDescription(name: "sgtags.setTagColor", parameters: []), buffer, DeserializeFunctionResponse { buffer in
        guard let signature = BufferReader(buffer).readInt32() else { return nil }
        switch UInt32(bitPattern: signature) {
        case 0x997275b5: return true
        case 0xbc799737: return false
        default: return nil
        }
    })
}
