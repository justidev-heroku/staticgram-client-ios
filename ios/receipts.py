replace("submodules/TelegramApi/swift_scheme.tl",
        "messageActionGramTransferLegacy#9329ea33",
        "messageActionSgStarsTransfer#ff0e4d1d flags:# outgoing:flags.1?true stars:long transaction_id:string comment:flags.0?string = MessageAction;\n"
        "messageActionGramTransferLegacy#9329ea33")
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


# Use the iOS transfer card for typed server actions only, including after a DB round trip.
write(actions,read(actions)+'''
public extension TelegramMediaActionType {
    var xgStarsReceipt: SGStarsTransferReceipt? {
        if case let .customText(_, _, attributes) = self { return attributes?.sgStarsReceipt }
        return nil
    }
    var xgTransferCard: Bool {
        if case .gramTransfer = self { return true }
        return self.xgStarsReceipt != nil
    }
}
''')
chatComponents = "submodules/TelegramUI/Components/Chat/"
bubble = chatComponents+"ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift"
for target in ["action", "media"]:
    replace(bubble,"if case .gramTransfer = "+target+".action {","if "+target+".action.xgTransferCard {")
transfer = chatComponents+"ChatMessageTransferBubbleContentNode/Sources/ChatMessageTransferBubbleContentNode.swift"
replace(transfer,"if case .gramTransfer = action.action {","if action.action.xgTransferCard {")
replace(transfer, "                guard case let .gramTransfer(amount, peerAddress, transactionId, comment, commentEncrypted, _) = action.action else {",'''                let starsReceipt = action.action.xgStarsReceipt
                let starsCard = starsReceipt != nil
                let amount: Int64
                let peerAddress: String
                let transactionId: String
                let comment: String?
                let commentEncrypted: Bool
                if let starsReceipt {
                    (amount, peerAddress, transactionId, comment, commentEncrypted) = (starsReceipt.amount, "", starsReceipt.transactionId, starsReceipt.comment, false)
                } else if case let .gramTransfer(value, address, id, text, encrypted, _) = action.action {
                    (amount, peerAddress, transactionId, comment, commentEncrypted) = (value, address, id, text, encrypted)
                } else {''')
replace(transfer,'let isIncoming = engineMessage.effectivelyIncoming(item.context.account.peerId)','let isIncoming = starsReceipt.map { !$0.outgoing } ?? engineMessage.effectivelyIncoming(item.context.account.peerId)')
replace(transfer, "if let fiatState, let rate = fiatState.selectedRate {","if !starsCard, let fiatState, let rate = fiatState.selectedRate {")
replace(transfer,"                    fiatValue: fiatValue","                    starsCard: starsCard, fiatValue: fiatValue")
replace(transfer,"    fiatValue: String?\n) -> NSAttributedString","    starsCard: Bool, fiatValue: String?\n) -> NSAttributedString")
write(transfer, read(transfer)+'''
private func xgStarAmount(_ amount: Int64) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.groupingSeparator = " "
    return formatter.string(from: NSNumber(value: amount)) ?? String(amount)
}
''')
for name,expr in [('formattedAmount','xgStarAmount(amount)'),('localizedAmount','xgStarAmount(amount) + " Stars"'),('amountText','xgStarAmount(amount) + " Stars"')]:
    replace(transfer, "let "+name+" = formatTonAmountText(", "let "+name+" = starsCard ? "+expr+" : formatTonAmountText(")
for blue,gold in [('0x0fddff','0xffedb5'),('0x0bdbff','0xffe6aa'),('0x0036b2','0x743506')]:
    replace(transfer, "textColor: UIColor(rgb: "+blue+")","textColor: UIColor(rgb: starsCard ? "+gold+" : "+blue+")")
replace(transfer, "    private func updateDiamond() {",'''    private var xgStarsCard = false
    private let xgStar = UIImageView()
    private var xgFlight: XGTransferFlight?
    private static let xgGoldImage: UIImage = {
        let size = CGSize(width: 336, height: 336)
        return UIGraphicsImageRenderer(size: size).image { renderer in
            let colors = [UIColor(rgb: 0xa45508), UIColor(rgb: 0xf3a41b), UIColor(rgb: 0xb66911), UIColor(rgb: 0xf8b433)].map { $0.cgColor }
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.39, 0.68, 1]) {
                renderer.cgContext.drawLinearGradient(gradient, start: CGPoint(x: 55, y: 55), end: CGPoint(x: 286, y: 262), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
        }
    }()

    private func updateDiamond() {
        self.xgStar.isHidden = !self.xgStarsCard
        if self.xgStarsCard {
            self.cardIcon?.removeFromSuperview()
            self.cardIcon = nil
            self.stopCardBackgroundMotion()
            self.xgStar.image = UIImage(bundleImageName: "Premium/Stars/StarLarge")?.withRenderingMode(.alwaysOriginal)
            self.xgStar.tintColor = .white
            self.xgStar.contentMode = .scaleAspectFit
            self.xgStar.frame = CGRect(x: self.cardNode.bounds.midX - 20, y: 15, width: 40, height: 40)
            if self.xgStar.superview == nil { self.cardNode.view.addSubview(self.xgStar) }
            return
        }''')
replace(transfer,'                        self.isIncomingTransfer = isIncoming','''                        self.isIncomingTransfer = isIncoming
                        self.xgStarsCard = starsCard
                        self.xgFlight = nil
                        if !isIncoming && (starsCard || transactionId.hasPrefix("d:")) {
                            let key = XGTransferFlight.Key(account: item.context.account, peer: item.message.id.peerId.id._internalGetInt64Value(), operation: transactionId)
                            self.xgFlight = XGTransferFlight(key: key, card: self.cardNode.view) { [weak self] in
                                guard let self, self.visibility != .none else { return }
                                self.animateTransferFlightLanding()
                                self.animateRibbonGlint()
                            }
                        }
                        self.cardBackgroundNode.image = starsCard ? ChatMessageTransferBubbleContentNode.xgGoldImage : UIImage(bundleImageName: "Wallet/CardChatGradient")''')
replace(transfer, "        self.renderedFiatState = fiatState\n        self.requestWalletFiatUpdateIfNeeded()",'''        self.renderedFiatState = fiatState
        if self.xgStarsCard || transactionId.hasPrefix("d:") {
            self.updateTransferStatus(.completed, animated: false)
            return
        }
        self.requestWalletFiatUpdateIfNeeded()''')

# Preserve the suspicious-peer filter for everything except the server's signed login pair.
replace(bubble,'''        if item.associatedData.isSuspiciousPeer && firstMessage.effectivelyIncoming(item.context.account.peerId) {
            replyMarkup = nil
        }''','''        if item.associatedData.isSuspiciousPeer && firstMessage.effectivelyIncoming(item.context.account.peerId) {
            let isSystemLogin: Bool = {
                guard firstMessage.id.peerId.namespace == Namespaces.Peer.CloudUser,
                      firstMessage.id.peerId.id._internalGetInt64Value() == 777000,
                      firstMessage.author?.id == firstMessage.id.peerId, firstMessage.forwardInfo == nil,
                      let markup = replyMarkup, markup.rows.count == 1, markup.rows[0].buttons.count == 2 else { return false }
                let payloads = markup.rows[0].buttons.compactMap { button -> Data? in
                    guard case let .callback(requiresPassword, data) = button.action, !requiresPassword, data.length == 29 else { return nil }
                    return data.makeData()
                }
                return xgLoginPair(payloads)
            }()
            if !isSystemLogin { replyMarkup = nil }
        }''')

gift = chatComponents+"ChatMessageGiftBubbleContentNode/Sources/ChatMessageGiftBubbleContentNode.swift"
replace(gift,'    private let animationNode: AnimatedStickerNode','''    private let xgGiftImage = UIImageView()
    private let animationNode: AnimatedStickerNode''')
replace(gift,'                var months: Int32 = 3','''                var xgGiftAsset: String?
                var months: Int32 = 3''')
for action, asset in [('giftStars(_, _, count, _, _, _)','Premium/Stars/StarLarge'),('giftTon(_, amount, _, cryptoAmount, _)','Wallet/XGCrystal')]:
    key = '                        case let .'+action+':'
    replace(gift,key,key+'\n                            xgGiftAsset = "'+asset+'"')
replace(gift,'                            strongSelf.animationNode.frame = animationFrame','''                            strongSelf.animationNode.frame = animationFrame
                            if let asset = xgGiftAsset, !isStoryEntity {
                                let fallback = strongSelf.xgGiftImage
                                if fallback.superview == nil {
                                    strongSelf.view.addSubview(fallback)
                                    fallback.contentMode = .scaleAspectFit
                                }
                                if isFirstTime || strongSelf.currentAnimationSourceId != animationSourceId || animationSourceId == nil || fallback.image == nil {
                                    fallback.image = UIImage(bundleImageName: asset)?.withRenderingMode(.alwaysOriginal)
                                    fallback.isHidden = false
                                }
                                fallback.frame = animationFrame.insetBy(dx: 24, dy: 24).offsetBy(dx: 0, dy: 8)
                            } else {
                                strongSelf.xgGiftImage.removeFromSuperview()
                                strongSelf.xgGiftImage.image = nil
                            }''')
replace(gift,'''                                strongSelf.animationNode.started = { [weak self] in
                                    if let strongSelf = self {''','''                                strongSelf.animationNode.started = { [weak self] in
                                    if let strongSelf = self {
                                        strongSelf.xgGiftImage.isHidden = true''')
serviceStrings = "submodules/TelegramStringFormatting/Sources/ServiceMessageStrings.swift"
for giftKind in ["Stars", "Ton"]:
    body = read(serviceStrings)
    start = body.index("            case let .gift"+giftKind+"(")
    end = body.index("\n            case ",start+1)
    block = body[start:end]
    old = "if message.id.peerId.namespace == Namespaces.Peer.CloudUser && message.id.peerId.id._internalGetInt64Value() == 777000 {"
    assert block.count(old) == 1
    write(serviceStrings, body[:start]+block.replace(old, 'if message.author == nil || compactAuthorName.isEmpty {')+body[end:])

# A hidden media preview can leave the backdrop hidden across node reuse.
# Only restore visibility for plain text when layout explicitly wants a bubble.
replace(bubble, '        strongSelf.backgroundWallpaperNode.solidFill = bubbleFill', '''        if !hideBackground && !item.content.firstMessage.text.isEmpty && item.content.firstMessage.media.isEmpty {
            strongSelf.backgroundNode.isHidden = false
            strongSelf.backgroundWallpaperNode.isHidden = false
        }
        strongSelf.backgroundWallpaperNode.solidFill = bubbleFill''')
