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
sub(menu, r'                    case \.money:\n.*?(?=                    case \.audio:)', '''                    case .money:
                        guard let peer = strongSelf.presentationInterfaceState.renderedPeer?.peer.flatMap(EnginePeer.init) else { return true }
                        let controller = XGSendController(context: strongSelf.context, peer: peer, kind: .gram, embedded: true)
                        controller.sent = { [weak self, weak attachmentController] in
                            attachmentController?.dismiss(animated: true)
                            self?.scrollToEndOfHistory()
                        }
                        completion(controller, nil)
                        strongSelf.controllerNavigationDisposable.set(nil)
                        return true
''')
chat = "submodules/TelegramUI/Sources/ChatController.swift"
replace(chat, "guard WalletConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 }).isAvailable else {\n                                self.present(UndoOverlayController", 'guard transactionId.hasPrefix("d:") || WalletConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 }).isAvailable else {\n                                self.present(UndoOverlayController')
replace("submodules/TextFormat/Sources/GenerateTextEntities.swift", 'if url.scheme != "tg" {', 'if url.scheme != "tg" && url.scheme?.lowercased() != "xg" {')
panel = "submodules/AttachmentUI/Sources/AttachmentPanel.swift"
for prefix in ["name = strings", "accessibilityTitle = self.presentationData.strings"]:
    replace(panel, prefix+".Attachment_Money", prefix+'.baseLanguageCode.hasPrefix("ru") ? "Деньги" : '+prefix.split(" = ")[1]+'.Attachment_Money')
replace("submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter+Messages.swift",
        '            updatedState.addDisplayAlert(text, isDropAuth: type.hasPrefix("AUTH_KEY_DROP_"))',
        '''            if type != "SESSION_TOO_FRESH" || xgShowFreshWarning(account: accountPeerId, popup: true) {
                updatedState.addDisplayAlert(text, isDropAuth: type.hasPrefix("AUTH_KEY_DROP_"))
            }''')
