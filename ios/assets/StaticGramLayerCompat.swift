import Foundation

// StaticGram: layer 229 objects for a layer 228 client.
//
// The client is generated for API layer 228 (Telegram-iOS release-12.9.2), the StaticGram server and the
// Android client speak layer 229. A response is parsed as a whole: one object with a constructor the client
// does not know drops the entire reply (MTRequestMessageService answers TL_PARSING_ERROR and resends the
// request every 2 s forever). messages.getDialogs carries the last message, user and chat of every dialog, so
// a single such object in any dialog keeps the chat list loading for good.
//
// These are the layer 229 data constructors the server may send in messages, users, link previews and typing
// updates that the 228 schema lacks. Each one is read in its 229 layout (Android TLRPC readParams) and mapped
// onto the closest 228 object, so the surrounding reply parses. Registered from Api0.swift (apply_patches.py).

func sgRegisterLayerCompatParsers(_ dict: inout [Int32 : (BufferReader) -> Any?]) {
    // messageActionStarGiftUnique (229): the 228 layout + flags.17 name_hidden (no data) and
    // flags.18 message:TextWithEntities at the end.
    dict[Int32(bitPattern: 0x7e1c1187)] = { sgParseMessageActionStarGiftUnique229($0) }
    // messageActionChatJoinedViaCommunity community_id:long -> "joined the group"
    dict[Int32(bitPattern: 0x4a8bfe80)] = { reader -> Any? in
        guard let _ = reader.readInt64() else {
            return nil
        }
        return Api.MessageAction.messageActionChatJoinedByRequest
    }
    // userStatusHidden (no fields) -> recently
    dict[Int32(bitPattern: 0xcf7d64b1)] = { _ -> Any? in
        return Api.UserStatus.userStatusRecently(Api.UserStatus.Cons_userStatusRecently(flags: 0))
    }
    // webPageUrlPending url:string -> a link without a preview
    dict[Int32(bitPattern: 0xd41a5167)] = { reader -> Any? in
        guard let url = parseString(reader) else {
            return nil
        }
        return Api.WebPage.webPageEmpty(Api.WebPage.Cons_webPageEmpty(flags: 1 << 0, id: 0, url: url))
    }
    // sendMessageTextDraftAction (229): flags:# can_stop:flags.0 keep_on_stop:flags.1 random_id:long text:TextWithEntities
    dict[Int32(bitPattern: 0x3630b85a)] = { reader -> Any? in
        guard let _ = reader.readInt32(), let randomId = reader.readInt64(), let signature = reader.readInt32() else {
            return nil
        }
        guard let text = Api.parse(reader, signature: signature) as? Api.TextWithEntities else {
            return nil
        }
        return Api.SendMessageAction.sendMessageTextDraftAction(Api.SendMessageAction.Cons_sendMessageTextDraftAction(randomId: randomId, text: text))
    }
    // sendMessageRichMessageDraftAction (229): flags:# ... random_id:long rich_message:RichMessage
    dict[Int32(bitPattern: 0x52564893)] = { reader -> Any? in
        guard let _ = reader.readInt32(), let randomId = reader.readInt64(), let signature = reader.readInt32() else {
            return nil
        }
        guard let richMessage = Api.parse(reader, signature: signature) as? Api.RichMessage else {
            return nil
        }
        return Api.SendMessageAction.sendMessageRichMessageDraftAction(Api.SendMessageAction.Cons_sendMessageRichMessageDraftAction(randomId: randomId, richMessage: richMessage))
    }
    // Older / Android-only updates the server may still put into a difference; read past them (nothing for
    // a user account to apply) as updateConfig.
    // updateUserPhoto user_id:long date:int photo:UserProfilePhoto previous:Bool
    dict[Int32(bitPattern: 0xf227868c)] = { reader -> Any? in
        guard let _ = reader.readInt64(), let _ = reader.readInt32(), let photoSignature = reader.readInt32(), let _ = Api.parse(reader, signature: photoSignature) as? Api.UserProfilePhoto, let boolSignature = reader.readInt32(), let _ = Api.parse(reader, signature: boolSignature) as? Api.Bool else {
            return nil
        }
        return Api.Update.updateConfig
    }
    // updateTranscribeAudio flags:# pending:flags.0 transcription_id:long text:string
    dict[Int32(bitPattern: 0x88617090)] = { reader -> Any? in
        guard let _ = reader.readInt32(), let _ = reader.readInt64(), let _ = parseString(reader) else {
            return nil
        }
        return Api.Update.updateConfig
    }
    // updateBotSubscriptionExpire user_id:long payload:string until_date:int qts:int
    dict[Int32(bitPattern: 0xa8ae3eb1)] = { reader -> Any? in
        guard let _ = reader.readInt64(), let _ = parseString(reader), let _ = reader.readInt32(), let _ = reader.readInt32() else {
            return nil
        }
        return Api.Update.updateConfig
    }
    // sendMessageStopDraftAction random_id:long -> cancel
    dict[Int32(bitPattern: 0xfbf902b0)] = { reader -> Any? in
        guard let _ = reader.readInt64() else {
            return nil
        }
        return Api.SendMessageAction.sendMessageCancelAction
    }
}

private func sgParseMessageActionStarGiftUnique229(_ reader: BufferReader) -> Api.MessageAction? {
    guard let flags = reader.readInt32() else {
        return nil
    }
    let has: (Int) -> Bool = { bit in
        return Int(flags) & (1 << bit) != 0
    }
    guard let giftSignature = reader.readInt32(), let gift = Api.parse(reader, signature: giftSignature) as? Api.StarGift else {
        return nil
    }
    var canExportAt: Int32?
    if has(3) {
        guard let value = reader.readInt32() else {
            return nil
        }
        canExportAt = value
    }
    var transferStars: Int64?
    if has(4) {
        guard let value = reader.readInt64() else {
            return nil
        }
        transferStars = value
    }
    var fromId: Api.Peer?
    if has(6) {
        guard let signature = reader.readInt32(), let value = Api.parse(reader, signature: signature) as? Api.Peer else {
            return nil
        }
        fromId = value
    }
    var peer: Api.Peer?
    var savedId: Int64?
    if has(7) {
        guard let signature = reader.readInt32(), let value = Api.parse(reader, signature: signature) as? Api.Peer, let saved = reader.readInt64() else {
            return nil
        }
        peer = value
        savedId = saved
    }
    var resaleAmount: Api.StarsAmount?
    if has(8) {
        guard let signature = reader.readInt32(), let value = Api.parse(reader, signature: signature) as? Api.StarsAmount else {
            return nil
        }
        resaleAmount = value
    }
    var canTransferAt: Int32?
    if has(9) {
        guard let value = reader.readInt32() else {
            return nil
        }
        canTransferAt = value
    }
    var canResellAt: Int32?
    if has(10) {
        guard let value = reader.readInt32() else {
            return nil
        }
        canResellAt = value
    }
    var dropOriginalDetailsStars: Int64?
    if has(12) {
        guard let value = reader.readInt64() else {
            return nil
        }
        dropOriginalDetailsStars = value
    }
    var canCraftAt: Int32?
    if has(15) {
        guard let value = reader.readInt32() else {
            return nil
        }
        canCraftAt = value
    }
    if has(18) {
        // message:TextWithEntities, not in the 228 model: read past it
        guard let signature = reader.readInt32(), let _ = Api.parse(reader, signature: signature) as? Api.TextWithEntities else {
            return nil
        }
    }
    // bits 17 / 18 mean nothing to the 228 model
    let flags228 = flags & ~Int32((1 << 17) | (1 << 18))
    return Api.MessageAction.messageActionStarGiftUnique(Api.MessageAction.Cons_messageActionStarGiftUnique(flags: flags228, gift: gift, canExportAt: canExportAt, transferStars: transferStars, fromId: fromId, peer: peer, savedId: savedId, resaleAmount: resaleAmount, canTransferAt: canTransferAt, canResellAt: canResellAt, dropOriginalDetailsStars: dropOriginalDetailsStars, canCraftAt: canCraftAt))
}
