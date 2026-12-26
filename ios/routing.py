urls="submodules/TelegramUI/Sources/OpenUrl.swift"
replace("submodules/UrlHandling/Sources/UrlHandling.swift",'    "telegram.me",\n    "t.me", "telegram.dog"\n]', '    "xerogram.me", "www.xerogram.me"\n]')
replace(urls,'["t.me", "telegram.me", "telegram.dog"]','["xerogram.me", "www.xerogram.me"]')
write(urls, read(urls).replace("https://t.me", "https://xerogram.me"))
replace(urls, '    if forceExternal || url.lowercased().hasPrefix("tel:")', '''    if xgRouteLink(url, context: context, navigation: navigationController) { return }
    if forceExternal || url.lowercased().hasPrefix("tel:")''')
for rel in ["submodules/TextFormat/Sources/GenerateTextEntities.swift", "submodules/UrlWhitelist/Sources/UrlWhitelist.swift"]:
    replace(rel, '    "t.me",\n    "telegram.me",\n', '    "t.me",\n    "telegram.me",\n    "xerogram.me",\n')
links = "submodules/TelegramUI/Sources/Chat/ChatControllerOpenLinkContextMenu.swift"
replace(links,'if host == "t.me" || host == "telegram.me" || host == "telegram.dog" {','if host == "xerogram.me" || host == "www.xerogram.me" {')
menu = "submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift"
replace(menu, 'if WalletConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 }).isAvailable, !isScheduledMessages,', 'if !isScheduledMessages,')
replace(menu, "                        controller.transferAnimationWillStart = { [weak self] id in", """                        controller.xgConfigure(stars: false)
                        controller.transferAnimationWillStart = { [weak self] id in""")
chat = "submodules/TelegramUI/Sources/ChatController.swift"
replace(chat, "guard WalletConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 }).isAvailable else {\n                                self.refreshWalletAvailability", 'guard transactionId.hasPrefix("d:") || WalletConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 }).isAvailable else {\n                                self.refreshWalletAvailability')
replace("submodules/TextFormat/Sources/GenerateTextEntities.swift", 'if url.scheme != "tg" {', 'if url.scheme != "tg" && url.scheme?.lowercased() != "xg" {')
panel = "submodules/AttachmentUI/Sources/AttachmentPanel.swift"
for prefix in ["name = strings", "accessibilityTitle = self.presentationData.strings"]:
    replace(panel, prefix+".Attachment_Money", prefix+'.baseLanguageCode.hasPrefix("ru") ? "Деньги" : '+prefix.split(" = ")[1]+'.Attachment_Money')
replace("submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter+Messages.swift",
        '            updatedState.addDisplayAlert(text, isDropAuth: type.hasPrefix("AUTH_KEY_DROP_"))',
        '''            if type != "SESSION_TOO_FRESH" || xgShowFreshWarning(account: accountPeerId, popup: true) {
                updatedState.addDisplayAlert(text, isDropAuth: type.hasPrefix("AUTH_KEY_DROP_"))
            }''')

# The text-field shortcut is available even when the attachment menu omits
# its gift tab because the server has no subscription plans for this peer.
chat_load = "submodules/TelegramUI/Sources/Chat/ChatControllerLoadDisplayNode.swift"
replace(chat_load, "                self.presentAttachmentMenu(subject: .gift)", """
                let state = self.presentationInterfaceState
                guard let user = state.renderedPeer?.peer as? TelegramUser, user.id == peerId,
                      !user.isDeleted, user.botInfo == nil, !user.flags.contains(.isSupport),
                      state.disallowedGifts != TelegramDisallowedGifts.All,
                      !PremiumConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 }).isPremiumDisabled else {
                    return
                }
                if case .scheduledMessages = state.subject {
                    return
                }
                guard self.context.starsContext != nil else {
                    let text = self.presentationData.strings.baseLanguageCode.hasPrefix("ru") ? "Подарки временно недоступны." : "Gifts are temporarily unavailable."
                    self.present(textAlertController(context: self.context, title: nil, text: text, actions: [
                        TextAlertAction(type: .defaultAction, title: self.presentationData.strings.Common_OK, action: {})
                    ]), in: .window(.root))
                    return
                }
                if state.premiumGiftOptions.isEmpty {
                    let controller = self.context.sharedContext.makeGiftOptionsController(
                        context: self.context, peerId: peerId, premiumOptions: [],
                        hasBirthday: state.hasBirthdayToday, completion: { [weak self] in
                            self?.hintPlayNextOutgoingGift()
                        })
                    self.push(controller)
                } else {
                    self.presentAttachmentMenu(subject: .gift)
                }""")
