"""Connect Telegram's native sheet and receipt coordinator to XeroGram transfers."""
wallet = "submodules/TelegramUI/Components/Wallet/WalletSendScreen/Sources/"
screen = wallet + "WalletSendScreen.swift"
field = wallet + "WalletSendAmountField.swift"
animated = wallet + "WalletSendAnimatedAmountField.swift"
flight = "submodules/TelegramUI/Sources/ChatWalletTransferAnimation.swift"
def after(file, marker, extra):
    replace(file, marker, marker + extra)
after(screen, "    public var transferAnimationWillStart: ((String) -> Void)?", """
    fileprivate private(set) var xgStars: Bool?
    public func xgConfigure(stars: Bool) {
        self.xgStars = stars
        self.refreshBalanceOnOpen = false
    }""")
after(screen, "            let attachmentController = environment.controller() as? WalletSendScreen", """
            if self.xgStars == nil, let stars = attachmentController?.xgStars {
                self.xgStars = stars
                self.amountField.xgStars = stars
                self.isCommentPublic = true
            }""")
after(screen, "            self.walletDisposable.dispose()", """
            self.xgBalanceRequest.dispose()
            self.xgTransferRequest.dispose()""")
replace(screen, "        private func send() {", Path(PATCHES, "native/WalletSend.swift").read_text() + """        private func send() {
            if self.xgStars != nil {
                self.xgConfirm()
                return
            }""")
for signature, result in [("func updateFeePreparation()", "return"), ("func resolvePeerAddressIfNeeded()", "return"), ("func validateTransferAmount() -> Bool", "return true"), ("var feeDisplayState: WalletSendFeeDisplayState", "return .hidden")]:
    after(screen, "        private " + signature + " {", "\n            if self.xgStars != nil { " + result + " }")
start = "                let observedWalletContext = component.walletContext"
body = read(screen)
block = body[body.index(start):body.index("\n                }))",body.index(start))+len("\n                }))")]
replace(screen, block, """                if let stars = self.xgStars {
                    self.xgLoadBalance(component, stars: stars)
                } else {
""" + "\n".join("    " + line if line else "" for line in block.splitlines()) + "\n                }")
replace(screen, '            if let titleView = self.title.view {', '''            if let stars = self.xgStars, component.peer != nil {
                if self.xgSelector.superview == nil {
                    self.xgSelector.addTarget(self, action: #selector(self.xgSwitchCurrency), for: .valueChanged)
                    self.addSubview(self.xgSelector)
                }
                self.xgSelector.isEnabled = !self.isSubmittingTransfer && !self.isClosingAfterRegistration
                self.xgSelector.selectedSegmentIndex = stars ? 1 : 0
                let width = min(210.0, titleAvailableWidth)
                transition.setFrame(view: self.xgSelector, frame: CGRect(x: titleInset + floorToScreenPixels((titleAvailableWidth - width) / 2.0), y: headerOriginY + floorToScreenPixels((headerButtonSize.height - 32) / 2.0), width: width, height: 32))
            } else if let titleView = self.title.view {''')
replace(screen, "            let content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = [", "            var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = [")
replace(screen, "            ]\n\n            let alertController = AlertScreen(\n                configuration: AlertScreen.Configuration(dismissOnOutsideTap: false, allowInputInset: true),", """            ]
            if self.xgStars != nil { content.removeLast() }

            let alertController = AlertScreen(
                configuration: AlertScreen.Configuration(dismissOnOutsideTap: false, allowInputInset: true),""")
replace(screen, "self.isCommentPublic = publicCommentState.value", "self.isCommentPublic = self.xgStars != nil || publicCommentState.value")
after(screen, '                        let comment = value.isEmpty ? nil : value', '''
                        if self.xgStars != nil, value.utf16.count > sgMaxMoneyComment {
                            let alert = UIAlertController(title: "Максимум 256 символов", message: nil, preferredStyle: .alert)
                            alert.addAction(UIAlertAction(title: "OK", style: .cancel))
                            self.environment?.controller()?.present(alert, animated: true)
                            return
                        }''')
replace(screen, 'let showBalance = (hasAmount || hasPositiveBalance) && !hasZeroBalance', 'let showBalance = self.xgStars != nil || ((hasAmount || hasPositiveBalance) && !hasZeroBalance)')
replace(screen, 'let showDeposit = hasZeroBalance || isInsufficient || (!hasAmount && !hasPositiveBalance)', 'let showDeposit = self.xgStars == nil && (hasZeroBalance || isInsufficient || (!hasAmount && !hasPositiveBalance))')
replace(screen, '            if let balance = self.walletBalance {', '''            if self.xgStars == true, let balance = self.walletBalance {
                formattedBalance = String(balance / sgNanotonPerGram) + " Stars"
            } else if self.xgStars != nil && self.walletBalance == nil && !self.walletIsLoading {
                formattedBalance = "Недоступен"
            } else if let balance = self.walletBalance {''')
replace(screen, '            let amountTitle: String\n            if self.amount > 0 {', '''            let amountTitle: String
            if self.xgStars == true {
                amountTitle = self.amount > 0 ? String(self.amount / sgNanotonPerGram) + " Stars" : "Stars"
            } else if self.amount > 0 {''')
replace(screen, 'let hasRecipient = !self.recipientAddress.isEmpty', 'let hasRecipient = self.xgStars != nil ? self.xgDraft != nil : !self.recipientAddress.isEmpty')
replace(screen, '                && self.walletInfo != nil', '                && (self.xgStars != nil || self.walletInfo != nil)')
replace(screen, '                    background: ButtonComponent.Background(\n                        style: .glass,\n                        color: theme.list.itemCheckColors.fillColor,\n                        foreground: theme.list.itemCheckColors.foregroundColor,\n                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)', '''                    background: ButtonComponent.Background(
                        style: .glass,
                        color: self.xgStars == true ? UIColor(rgb: 0xee9700) : theme.list.itemCheckColors.fillColor,
                        foreground: theme.list.itemCheckColors.foregroundColor,
                        pressedColor: (self.xgStars == true ? UIColor(rgb: 0xee9700) : theme.list.itemCheckColors.fillColor).withMultipliedAlpha(0.9)''')
replace(screen, 'let presentationId = "pending:', 'let presentationId = self.xgStars != nil ? transferId : "pending:')
replace(screen, 'controller?.peerTransferSubmission != nil else', '(self.xgStars != nil || controller?.peerTransferSubmission != nil) else')
replace(screen, 'let stillExists = component.walletContext', 'let stillExists = self.xgStars != nil || component.walletContext')
after(field, '    var gramIcon = ComponentView<Empty>()', '\n    var xgStars = false')
replace(field, 'suffixText = "GRAM"', 'suffixText = self.xgStars ? "Stars" : "GRAM"')
after(field, '    private func replaceText(in range: NSRange, with string: String) -> Bool {', '''
        if self.xgStars && !string.utf8.allSatisfy({ (48...57).contains($0) }) { return false }''')
replace(wallet + "WalletSendAmountCanvas.swift", 'numericCharacters + "GRAM" + currencyCode', 'numericCharacters + "GRAMStars" + currencyCode')

# Hold on to the original view during the sheet -> overlay -> bubble hand-off.
premium = "submodules/TelegramUI/Components/Premium/"
diamond = premium + "PremiumDiamondComponent/Sources/PremiumDiamondComponent.swift"
# Telegram custom emoji 5848021027782661221. The amount field reserves 44 pt.
shutil.copyfile(Path(PATCHES, "assets/XeroStar.tgs"), path("Telegram/Telegram-iOS/Resources/XeroStar.tgs"))
after(premium + "PremiumDiamondComponent/BUILD", '        "//submodules/ComponentFlow",', """
        "//submodules/AnimatedStickerNode:AnimatedStickerNode",
        "//submodules/TelegramAnimatedStickerNode:TelegramAnimatedStickerNode",""")
after(diamond, 'import ComponentFlow', '\nimport AnimatedStickerNode\nimport TelegramAnimatedStickerNode')
after(diamond, '        private let diamondLayer = InteractiveDiamondLayer(backgroundStars: false)', """
        private var xgStar: DefaultAnimatedStickerNodeImpl?

        public func xgCurrency(stars: Bool, visible: Bool, size: CGSize, width: CGFloat = 42.0) {
            self.diamondLayer.isHidden = stars
            guard stars && visible else {
                self.xgStar?.visibility = false
                self.xgStar?.view.removeFromSuperview()
                self.xgStar = nil
                return
            }
            let starSize = CGSize(width: width, height: width)
            let star: DefaultAnimatedStickerNodeImpl
            if let current = self.xgStar {
                star = current
            } else {
                star = DefaultAnimatedStickerNodeImpl()
                let pixels = Int(starSize.width * UIScreen.main.scale)
                star.automaticallyLoadFirstFrame = true
                star.setup(source: AnimatedStickerNodeLocalFileSource(name: "XeroStar"),
                           width: pixels, height: pixels,
                           playbackMode: UIAccessibility.isReduceMotionEnabled ? .still(.start) : .loop,
                           mode: .direct(cachePathPrefix: nil))
                star.view.isUserInteractionEnabled = false
                self.addSubview(star.view)
                self.xgStar = star
            }
            star.frame = CGRect(x: (size.width - starSize.width) * 0.5,
                                y: (size.height - starSize.height) * 0.5,
                                width: starSize.width, height: starSize.height)
            star.updateLayout(size: starSize)
            star.visibility = true
        }
""")
after(diamond, "        public func spin(_ velocity: Float, decay: Float) {", """
            if let star = self.xgStar?.view, !UIAccessibility.isReduceMotionEnabled {
                let turn = CABasicAnimation(keyPath: "transform.rotation.y")
                turn.fromValue = 0.0
                turn.toValue = velocity < 0 ? -Double.pi * 2.0 : Double.pi * 2.0
                turn.duration = 0.55
                turn.timingFunction = CAMediaTimingFunction(name: .easeOut)
                star.layer.add(turn, forKey: "xgStarTurn")
            }""")
replace(animated, "        if let view = self.gramIcon.view as? InteractiveDiamondComponent.View, view.superview == nil {", """        (self.gramIcon.view as? InteractiveDiamondComponent.View)?.xgCurrency(
            stars: self.xgStars, visible: isVisible && self.isApplicationInForeground,
            size: self.gramAnimationSize
        )
        if let view = self.gramIcon.view as? InteractiveDiamondComponent.View, view.superview == nil {""")
after(flight, 'final class ChatWalletTransferAnimation {', '''
    private static func xgReceipt(_ id: String) -> Bool {
        return id.hasPrefix("d:") || id.hasPrefix("sgcard:")
    }''')
after(flight, '            guard message.id.peerId == self.peerId else { return false }', '''
            if ChatWalletTransferAnimation.xgReceipt(self.id) {
                guard !message.flags.contains(.Incoming) else { return false }
                return message.media.contains { media in
                    guard let action = media as? TelegramMediaAction else { return false }
                    if let receipt = action.action.xgStarsReceipt {
                        return receipt.outgoing && self.id.hasPrefix("sgcard:") && receipt.transactionId == self.id
                    }
                    guard case let .gramTransfer(_, _, id, _, _, _) = action.action else { return false }
                    return self.id.hasPrefix("d:") && id == self.id
                }
            }''')
replace(flight, '              id.hasPrefix("pending:"), self.flights', '              (id.hasPrefix("pending:") || Self.xgReceipt(id)), self.flights', count=2)
for state in ('state','wallet.stateValue'):
    replace(flight, '              let transaction = '+state+'.transactions.items.first(where: { $0.presentationId == id }),\n              transaction.status != .failed', '              Self.xgReceipt(id) || '+state+'.transactions.items.contains(where: { $0.presentationId == id && $0.status != .failed })')
replace(flight, "transaction != nil || hasPending else", "transaction != nil || hasPending || Self.xgReceipt(id) else")
replace(flight, "now - flight.createdAt >= 0.5", "now - flight.createdAt >= (Self.xgReceipt(id) ? 1.5 : 0.5)")

# The native receipt can open a fresh send sheet without passing through the
# attachment menu. Keep the same server for XeroGram receipts only.
transactionScreen = "submodules/TelegramUI/Components/Wallet/WalletTransactionScreen/Sources/WalletTransactionScreen.swift"
replace(transactionScreen, "            sendScreen.navigationPresentation = .modal", '''            if self.transaction?.id.hasPrefix("d:") == true {
                sendScreen.xgConfigure(stars: false)
            }
            sendScreen.navigationPresentation = .modal''')
