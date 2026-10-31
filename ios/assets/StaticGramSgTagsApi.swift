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
