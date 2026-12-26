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

# Distinguish the result of requestMainWebView from other .generic sources.
web = "submodules/WebUI/Sources/WebAppController.swift"
shutil.copyfile(Path(PATCHES, "native/XGSystemWebAppLaunch.swift"),
                path("submodules/WebUI/Sources/XGSystemWebAppLaunch.swift"))
replace(web, "    let isOnramp: Bool\n", "    let isOnramp: Bool\n    let xgMainLaunch: Bool\n")
replace(web, "        isOnramp: Bool = false\n    ) {",
        "        isOnramp: Bool = false,\n        xgMainLaunch: Bool = false\n    ) {")
replace(web, "        self.isOnramp = isOnramp\n", "        self.isOnramp = isOnramp\n        self.xgMainLaunch = xgMainLaunch\n")
replace(web, "    private let isOnramp: Bool\n", "    private let isOnramp: Bool\n    private let xgMainLaunch: Bool\n")
replace(web, "        self.isOnramp = params.isOnramp\n", "        self.isOnramp = params.isOnramp\n        self.xgMainLaunch = params.xgMainLaunch\n")
open_web = "submodules/TelegramUI/Sources/Chat/ChatControllerOpenWebApp.swift"
profile_call, = (line for line in read(open_web).splitlines()
                 if "let params = WebAppParameters(source: source," in line and "url: result.url" in line)
replace(open_web, profile_call, profile_call.removesuffix(")") + ", xgMainLaunch: url.isEmpty && !isInline)")

replace(web, "        private var keepAliveDisposable: Disposable?", """
        private var xgLaunch = XGSystemWebAppLaunch()
        private let xgConfigRequest = MetaDisposable()
        private var keepAliveDisposable: Disposable?""")
replace(web, "            self.keepAliveDisposable?.dispose()", """            self.xgConfigRequest.dispose()
            self.keepAliveDisposable?.dispose()""")
replace(web, "        private func load(url: URL) {", """
        private func xgRegisteredAddress(_ config: AppConfiguration) -> String? {
            guard let controller = self.controller, controller.botId.namespace == Namespaces.Peer.CloudUser,
                  case let .dictionary(root)? = config.data,
                  case let .dictionary(apps)? = root["xg_system_web_apps"],
                  case let .string(address)? = apps[String(controller.botId.id._internalGetInt64Value())]
            else { return nil }
            return address
        }

        private func xgIsRegisteredMenu(_ address: String) -> Bool {
            return self.controller?.source == .menu && XGSystemWebAppLaunch.matches(
                address, registered: self.xgRegisteredAddress(self.context.currentAppConfiguration.with { $0 }))
        }

        private func xgLaunchError(_ url: URL) {
            Queue.mainQueue().async { [weak self] in
                guard let self, let controller = self.controller else { return }
                let ru = self.presentationData.strings.baseLanguageCode.hasPrefix("ru")
                let alert = textAlertController(context: self.context, title: nil,
                    text: ru ? "Не удалось подтвердить адрес мини-приложения." : "Could not verify the Mini App address.",
                    actions: [
                        TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel,
                                        action: { [weak controller] in controller?.dismiss() }),
                        TextAlertAction(type: .defaultAction, title: ru ? "Повторить" : "Retry",
                                        action: { [weak self] in self?.xgRetryLaunch(url) })
                    ])
                controller.present(alert, in: .window(.root))
            }
        }

        private func xgRetryLaunch(_ url: URL) {
            self.xgConfigRequest.set((self.context.engine.accountData.refreshedAppConfiguration()
            |> map { Optional($0) }
            |> timeout(8.0, queue: .mainQueue(), alternate: .single(nil))
            |> deliverOnMainQueue).start(next: { [weak self] config in
                guard let self else { return }
                guard let config else {
                    self.xgLaunchError(url)
                    return
                }
                self.load(url: url, systemEntry: true, configuration: config)
            }))
        }

        private func load(url: URL, systemEntry: Bool = false, configuration: AppConfiguration? = nil) {
            self.xgLaunch = XGSystemWebAppLaunch()
            if systemEntry {
                let config = configuration ?? self.context.currentAppConfiguration.with { $0 }
                let address = self.xgRegisteredAddress(config)
                if (address != nil || isTelegramMeLink(url.absoluteString)) &&
                    !self.xgLaunch.prepare(url, registered: address) {
                    self.xgLaunchError(url)
                    return
                }
            }""")
replace(web, """                self.queryId = controller.queryId
                if let parsedUrl = URL(string: url) {
                    self.load(url: parsedUrl)""", """                self.queryId = controller.queryId
                if let parsedUrl = URL(string: url) {
                    self.load(url: parsedUrl, systemEntry: controller.xgMainLaunch)""")
# A registered two-component path must not be reinterpreted as /username/app.
replace(web, "if let url = controller.url, isTelegramMeLink(url), let internalUrl =",
        "if let url = controller.url, isTelegramMeLink(url), !self.xgIsRegisteredMenu(url), let internalUrl =")
sub(web, r"strongSelf\.load\(url: parsedUrl\)(?=\s+if let keepAliveSignal = result\.keepAliveSignal)",
    "strongSelf.load(url: parsedUrl, systemEntry: strongSelf.controller?.source == .menu)")
replace(web, """            if let url = navigationAction.request.url?.absoluteString {
                if isTelegramMeLink(url) || isTelegraPhLink(url) {""", """            if self.xgLaunch.consume(navigationAction.request.url,
                    mainFrame: navigationAction.targetFrame?.isMainFrame == true,
                    initial: navigationAction.navigationType == .other,
                    method: navigationAction.request.httpMethod) {
                decisionHandler(.allow)
                return
            }
            if let url = navigationAction.request.url?.absoluteString {
                if isTelegramMeLink(url) || isTelegraPhLink(url) {""")
