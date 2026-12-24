replace("submodules/TelegramApi/swift_scheme.tl",
        "messageActionGramTransfer#9329ea33",
        "messageActionSgStarsTransfer#ff0e4d1d flags:# outgoing:flags.1?true stars:long transaction_id:string comment:flags.0?string = MessageAction;\n"
        "messageActionGramTransfer#9329ea33")
replace("submodules/TelegramCore/Sources/ApiUtils/StoreMessage_Telegram.swift",
        ".messageActionGiftTon, .messageActionGramTransfer,", ".messageActionGiftTon, .messageActionSgStarsTransfer, .messageActionGramTransfer,")
replace("submodules/TelegramCore/Sources/ApiUtils/TelegramMediaAction.swift",
        "    case let .messageActionGramTransfer(messageActionGramTransferData):\n",
        "    case let .messageActionSgStarsTransfer(data):\n"
        "        let direction = (data.flags & (1 << 1)) == 0 ? \"+\" : \"−\"\n"
        "        var lines = [\"\\(direction)\\(data.stars) ★\"]\n"
        "        if let comment = data.comment, !comment.isEmpty {\n"
        "            lines.append(comment)\n"
        "        }\n"
        "        if !data.transactionId.isEmpty {\n"
        "            lines.append(\"#\\(data.transactionId)\")\n"
        "        }\n"
        "        let receipt = SGStarsTransferReceipt(amount: data.stars, outgoing: (data.flags & (1 << 1)) != 0, transactionId: data.transactionId, comment: data.comment)\n"
        "        return TelegramMediaAction(action: .customText(text: lines.joined(separator: \"\\n\"), entities: [], additionalAttributes: .init(attributes: [], sgStarsReceipt: receipt)))\n"
        "    case let .messageActionGramTransfer(messageActionGramTransferData):\n")

# ---------------------------------------------------------------- Native Stars receipt from a service message
actions = "submodules/TelegramCore/Sources/SyncCore/SyncCore_TelegramMediaAction.swift"
replace(actions, "public enum TelegramMediaActionType: PostboxCoding, Equatable {\n",
        "public struct SGStarsTransferReceipt: Equatable {\n"
        "    public let amount: Int64\n"
        "    public let outgoing: Bool\n"
        "    public let transactionId: String\n"
        "    public let comment: String?\n"
        "}\n\n"
        "public enum TelegramMediaActionType: PostboxCoding, Equatable {\n")
replace(actions,
        "        public init(attributes: [(NSRange, NSAttributedString.Key, Any)]) {\n"
        "            self.attributes = attributes\n"
        "        }\n"
        "        \n"
        "        public static func ==(lhs: CustomTextAttributes, rhs: CustomTextAttributes) -> Bool {\n"
        "            return true\n",
        "        public var sgStarsReceipt: SGStarsTransferReceipt?\n"
        "        public init(attributes: [(NSRange, NSAttributedString.Key, Any)], sgStarsReceipt: SGStarsTransferReceipt? = nil) {\n"
        "            self.attributes = attributes\n"
        "            self.sgStarsReceipt = sgStarsReceipt\n"
        "        }\n"
        "        \n"
        "        public static func ==(lhs: CustomTextAttributes, rhs: CustomTextAttributes) -> Bool {\n"
        "            return lhs.sgStarsReceipt == rhs.sgStarsReceipt\n")
replace(actions,
        '            self = .customText(text: decoder.decodeStringForKey("text", orElse: ""), entities: decoder.decodeObjectArrayWithDecoderForKey("ent"), additionalAttributes: nil)\n',
        '            let attributes: CustomTextAttributes?\n'
        '            if let amount = decoder.decodeOptionalInt64ForKey("sgStarsReceiptAmount") {\n'
        '                let receipt = SGStarsTransferReceipt(amount: amount, outgoing: decoder.decodeBoolForKey("sgStarsReceiptOutgoing", orElse: false), transactionId: decoder.decodeStringForKey("sgStarsReceiptId", orElse: ""), comment: decoder.decodeOptionalStringForKey("sgStarsReceiptComment"))\n'
        '                attributes = CustomTextAttributes(attributes: [], sgStarsReceipt: receipt)\n'
        '            } else {\n'
        '                attributes = nil\n'
        '            }\n'
        '            self = .customText(text: decoder.decodeStringForKey("text", orElse: ""), entities: decoder.decodeObjectArrayWithDecoderForKey("ent"), additionalAttributes: attributes)\n')
replace(actions,
        '        case let .customText(text, entities, _):\n'
        '            encoder.encodeInt32(16, forKey: "_rawValue")\n'
        '            encoder.encodeString(text, forKey: "text")\n'
        '            encoder.encodeObjectArray(entities, forKey: "ent")\n',
        '        case let .customText(text, entities, attributes):\n'
        '            encoder.encodeInt32(16, forKey: "_rawValue")\n'
        '            encoder.encodeString(text, forKey: "text")\n'
        '            encoder.encodeObjectArray(entities, forKey: "ent")\n'
        '            if let receipt = attributes?.sgStarsReceipt {\n'
        '                encoder.encodeInt64(receipt.amount, forKey: "sgStarsReceiptAmount")\n'
        '                encoder.encodeBool(receipt.outgoing, forKey: "sgStarsReceiptOutgoing")\n'
        '                encoder.encodeString(receipt.transactionId, forKey: "sgStarsReceiptId")\n'
        '                if let comment = receipt.comment {\n'
        '                    encoder.encodeString(comment, forKey: "sgStarsReceiptComment")\n'
        '                }\n'
        '            }\n')
replace("submodules/TelegramUI/Sources/ChatController.swift",
        "                        case let .paymentSent(currency, _, _, _, _):\n",
        "                        case let .customText(_, _, additionalAttributes) where additionalAttributes?.sgStarsReceipt != nil:\n"
        "                            if let receipt = additionalAttributes?.sgStarsReceipt {\n"
        "                                let peerTitle = message.peers[message.id.peerId].map { EnginePeer($0).debugDisplayTitle }\n"
        "                                self.push(xeroGramStarsReceiptController(context: self.context, receipt: receipt, peer: peerTitle, timestamp: message.timestamp))\n"
        "                                return true\n"
        "                            }\n"
        "                        case let .paymentSent(currency, _, _, _, _):\n")

