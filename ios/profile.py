peer = "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/"
screen, header = peer+"PeerInfoScreen.swift", peer+"PeerInfoHeaderNode.swift"
settings = peer+"PeerInfoSettingsItems.swift"
actions = peer+"PeerInfoScreenSettingsActions.swift"
shared = "submodules/TelegramUI/Sources/SharedAccountContext.swift"
sub(settings,r'    if let tonState = data.tonState \{.*?\n    \}\n','')
sub(settings,r'        if WalletConfiguration\.with\(appConfiguration: context\.currentAppConfiguration\.with \{ \$0 \}\)\.isAvailable \{\n            let balanceText: NSAttributedString.*?\n        \}', '''        items[.wallet]!.append(PeerInfoScreenDisclosureItem(id: 0, text: presentationData.strings.Settings_Money, icon: PresentationResourcesSettings.money, action: {
            interaction.openSettings(.wallet)
        }))''')


def patch_wallet_actions(source, push_wallet):
    # 13.3 also opens the wallet inside a refresh callback. Only replace
    # the two adjacent cases ending at the switch's final top-level push.
    pattern = (
        r'^        case \.ton:\n(?:            .*\n|\n)+'
        r'        case \.wallet:\n(?:            .*\n|\n)*'
        r'            ' + re.escape(push_wallet) + r'(?=\n        \}\n    \}$)'
    )
    sub(source, pattern, '        case .ton, .wallet:\n            ' + push_wallet, flags=re.M)


patch_wallet_actions(actions, 'push(self.context.sharedContext.makeWalletScreen(context: self.context))')
sub(shared,r'(?:    public func makeWalletScreen\(context: AccountContext, opensCollectibles: Bool\) -> ViewController \{).*?\n    \}', '''    public func makeWalletScreen(context: AccountContext, opensCollectibles: Bool) -> ViewController {
        return XGWalletHost(context: context, collections: opensCollectibles)
    }''')
replace(header,"var walletBalance: ComponentView<Empty>?", """var walletBalance: UIStackView?
    var xgCards: [SGWalletCard] = []
    private var xgRenderedCards: [SGWalletCard] = []
    @objc private func xgSelectBalance(_ button: UIButton) {
        self.openWallet?(button.tag)
    }""")
replace(header,"var openWallet: (() -> Void)?","var openWallet: ((Int) -> Void)?")
sub(header,r'        let currentWalletBalance: Int64\?\n.*?\n        let musicHeight:', '''        let currentWalletBalance = self.isSettings ? nil : self.xgCards.first?.balance
        let musicHeight:''')
sub(header,r'        if let currentWalletBalance \{\n            let balance = self.walletBalance .*?(?=            let balanceFrame: CGRect)', '''        if currentWalletBalance != nil {
            let balance = self.walletBalance ?? UIStackView()
            balance.spacing = 6
            balance.axis = .horizontal
            balance.distribution = .fillProportionally
            self.walletBalance = balance
            if self.xgRenderedCards != self.xgCards || balance.arrangedSubviews.isEmpty {
                self.xgRenderedCards = self.xgCards
                for view in balance.arrangedSubviews { view.removeFromSuperview() }
                for card in self.xgCards {
                    let stars = card.kind == .stars
                    let value = stars ? String(card.balance) : sgFormatGram(card.balance)
                    var config = UIButton.Configuration.plain()
                    config.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 9, bottom: 2, trailing: 9)
                    config.imagePadding = 3
                    config.image = xgBalanceGlyph(stars)
                    config.title = value + " ›"
                    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                        var result = attributes
                        result.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                        return result
                    }
                    let b = UIButton(configuration: config, primaryAction: nil)
                    b.tag = Int(card.kind.rawValue)
                    b.accessibilityLabel = value + (stars ? " Stars" : " GRAM")
                    b.titleLabel?.adjustsFontSizeToFitWidth = true
                    b.titleLabel?.minimumScaleFactor = 0.6
                    b.layer.cornerRadius = 11
                    b.addTarget(self, action: #selector(self.xgSelectBalance(_:)), for: .touchUpInside)
                    balance.addArrangedSubview(b)
                }
            }
            let balanceTextColor: UIColor = self.isAvatarExpanded || hasBackground ? .white : presentationData.theme.list.itemPrimaryTextColor
            for case let b as UIButton in balance.arrangedSubviews {
                if b.configuration?.baseForegroundColor != balanceTextColor {
                    b.configuration?.baseForegroundColor = balanceTextColor
                }
                b.tintColor = balanceTextColor
                b.backgroundColor = contentButtonBackgroundColor
            }
            let balanceSize = CGSize(width: min(max(1, width - stripLeft - stripRight - 32), balance.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width), height: 22)
''')
sub(header,r'            if let balanceView = balance.view \{\n                balanceView.isAccessibilityElement = true.*?                balanceView.accessibilityTraits = .button', '''            if let balanceView = self.walletBalance {''')
write(header,read(header).replace('self.walletBalance?.view','self.walletBalance').replace('balance.view?.','balance.'))
sub(screen,r'        self.headerNode.openWallet = \{.*?\n        \}\n',r'''        self.headerNode.openWallet = { [weak self] kind in
            guard let self else { return }
            let target = self.peerId.id._internalGetInt64Value()
            self.context.sharedContext.openExternalUrl(context: self.context, urlContext: .generic, url: "xg://card?id=\(target)&kind=\(kind)", forceExternal: false, presentationData: self.presentationData, navigationController: self.controller?.navigationController as? NavigationController, dismissInput: {})
        }
''')
replace(screen,"    private let walletStickersPreloadDisposable = MetaDisposable()",'''    private let walletStickersPreloadDisposable = MetaDisposable()
    private let xgCardsDisposable = MetaDisposable()

    func refreshXGCards() {
        guard self.peerId.namespace == Namespaces.Peer.CloudUser else { return }
        self.xgCardsDisposable.set((sgGetWalletCards(account: self.context.account, peerId: self.peerId)
        |> deliverOnMainQueue).start(next: { [weak self] cards in
            guard let self else { return }
            self.headerNode.xgCards = cards.cards.sorted { $0.kind.rawValue < $1.kind.rawValue }
            self.requestLayout(animated: true)
        }, error: { [weak self] _ in
            self?.headerNode.xgCards = []
            self?.requestLayout()
        }))
    }''')
replace(screen,"        self.walletStickersPreloadDisposable.dispose()", "        self.walletStickersPreloadDisposable.dispose()\\n        self.xgCardsDisposable.dispose()".replace("\\n","\n"))
replace(screen, "        self.controllerNode.refreshHasPersonalChannelsIfNeeded()", "        self.controllerNode.refreshXGCards()\n        self.controllerNode.refreshHasPersonalChannelsIfNeeded()")

# Both profile implementations are separate Bazel targets.
v2 = "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/"
vc, vs = [v2 + file + ".swift" for file in ("ProfileScreenComponent","ProfileScreen")]
music = v2 + "PageCore/ProfilePageCore+Music.swift"
for source in (header, music):
    write(source, read(source)+'''
private func xgBalanceGlyph(_ stars: Bool) -> UIImage? {
    guard let image = UIImage(bundleImageName: stars ? "Premium/Stars/StarLarge" : "Wallet/XGCrystal") else { return nil }
    let size = CGSize(width: 17, height: 17)
    return UIGraphicsImageRenderer(size: size).image { _ in
        image.draw(in: CGRect(origin: .zero, size: size))
    }.withRenderingMode(stars ? .alwaysOriginal : .alwaysTemplate)
}
''')
cards = r'''    private let xgRequest = MetaDisposable()
    private(set) var xgCards: [SGWalletCard] = []

    func openXGCard(_ kind: Int) {
        let target = self.peerId.id._internalGetInt64Value()
        self.context.sharedContext.openExternalUrl(context: self.context, urlContext: .generic, url: "xg://card?id=\(target)&kind=\(kind)", forceExternal: false, presentationData: self.presentationData, navigationController: self.navigationController as? NavigationController, dismissInput: {})
    }

    override public func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if self.peerId.namespace == Namespaces.Peer.CloudUser {
            self.xgRequest.set((sgGetWalletCards(account: self.context.account, peerId: self.peerId)
            |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let self else { return }
                self.xgCards = result.cards.sorted { $0.kind.rawValue < $1.kind.rawValue }
                self.relayoutPage()
            }, error: { [weak self] _ in
                self?.xgCards = []
                self?.relayoutPage()
            }))
        }'''
settingsScreen = v2+"Settings/SettingsScreen.swift"
for source in [vs, settingsScreen]:
    if source == vs:
        replace(source, '    override public func viewWillAppear(_ animated: Bool) {\n        super.viewWillAppear(animated)', cards)
    else:
        body = cards.replace("presentationData: self.presentationData,", "presentationData: self.context.sharedContext.currentPresentationData.with { $0 },").replace("self.relayoutPage()", "self.pageView?.pageCoreNeedsUpdate(transition: .immediate)").replace("self?.relayoutPage()", "self?.pageView?.pageCoreNeedsUpdate(transition: .immediate)")
        replace(source, "    deinit {", body+"\n    }\n\n    deinit {")
    replace(source, '    deinit {','    deinit {\n        self.xgRequest.dispose()')

prefs = "submodules/TelegramUIPreferences/Sources/ExperimentalUISettings.swift"
for flag in ("settingsV2", "profileV2"):
    replace(prefs, flag+": false,", flag+": true,")
    replace(prefs, 'forKey: "'+flag+'") ?? false', 'forKey: "'+flag+'") ?? true')
replace(prefs, "settingsV2: Bool = false", "settingsV2: Bool = true")

rows = v2+"Settings/SettingsRowViews.swift"
replace(rows, "f.walletAvailable = WalletConfiguration.with(appConfiguration: appConfiguration).isAvailable", "f.walletAvailable = true")
replace(rows, "f.walletBalanceNano = settings.walletBalance", "f.walletBalanceNano = nil")
replace(rows, "    if let tonState = data.tonState {\n        f.tonValue = tonState.balance.value\n    }", "")
patch_wallet_actions(v2+"Settings/SettingsActions.swift", 'self.trimPush(context.sharedContext.makeWalletScreen(context: context))')
replace(settingsScreen,'    var isRefreshingWalletAvailability = false','')

core = v2+"PageCore/ProfilePageCore.swift"
layout = v2+"PageCore/ProfilePageCore+Layout.swift"
replace(core, 'final class ProfilePageCore {', 'final class ProfilePageCore: NSObject {')
replace(core, '    init() {', '    override init() {')
for source in [vc, core]:
    replace(source, 'var balancePillView: ProfileHeaderPillView?', 'var balancePillView: UIStackView?')
replace(layout, 'guard let context = self.context, let presentationData = self.presentationData else {',
        'guard let context = self.context, self.presentationData != nil else {')
replace(layout, '        let dateTimeFormat = presentationData.dateTimeFormat\n', '')
sub(layout, r'        var balanceAmount: String\?.*?\n        \}', '''        let xgCards = (self.controller as? ProfileScreen)?.xgCards ?? (self.controller as? SettingsScreen)?.xgCards ?? []
        if !xgCards.isEmpty {
            input.balancePillSize = CGSize(width: min(max(1, bandWidth - 32), CGFloat(xgCards.count) * 112), height: 24)
        }''')
sub(layout, r'        let balance = balanceAmount.map .*?\n        \}', '')
replace(layout, 'balance: balance, gradient: gradient, isDark: theme.overallDarkAppearance', 'cards: xgCards, colors: colors')
replace(core, '    var balancePillView: UIStackView?', '''    var balancePillView: UIStackView?
    var xgShown: [SGWalletCard] = []''')
sub(music, r'    func updateBalancePill\(frame: CGRect\?.*?\n    \}', '''    func updateBalancePill(frame: CGRect?, cards: [SGWalletCard], colors: ProfileHeaderView.Colors, transition: ComponentTransition) {
        guard let frame, !cards.isEmpty else {
            self.balancePillView?.removeFromSuperview()
            self.balancePillView = nil
            self.xgShown = []
            return
        }
        let view = self.balancePillView ?? UIStackView()
        var pillTransition = transition
        if self.balancePillView == nil {
            if let island = self.musicIslandView, island.superview === self.pageContentView {
                self.pageContentView.insertSubview(view, aboveSubview: island)
            } else {
                self.insertIntoPageContent(view)
            }
            self.balancePillView = view
            pillTransition = .immediate
        }
        if self.xgShown != cards {
            self.xgShown = cards
            view.spacing = 6
            view.distribution = .fillEqually
            for item in view.arrangedSubviews { item.removeFromSuperview() }
            for card in cards {
                let stars = card.kind == .stars
                let value = stars ? String(card.balance) : sgFormatGram(card.balance)
                let button = UIButton(type: .custom)
                button.tag = Int(card.kind.rawValue)
                button.setImage(xgBalanceGlyph(stars), for: .normal)
                button.setTitle(" " + value + " ›", for: .normal)
                button.accessibilityLabel = value + (stars ? " Stars" : " GRAM")
                button.titleLabel?.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
                button.titleLabel?.adjustsFontSizeToFitWidth = true
                button.titleLabel?.minimumScaleFactor = 0.55
                button.layer.cornerRadius = frame.height / 2
                button.addTarget(self, action: #selector(self.xgTap(_:)), for: .touchUpInside)
                view.addArrangedSubview(button)
            }
        }
        for case let button as UIButton in view.arrangedSubviews {
            button.tintColor = colors.pillText
            button.backgroundColor = colors.pillFill
            button.setTitleColor(colors.pillText, for: .normal)
        }
        pillTransition.setFrame(view: view, frame: frame)
    }

    @objc private func xgTap(_ sender: UIButton) {
        (self.controller as? ProfileScreen)?.openXGCard(sender.tag)
        (self.controller as? SettingsScreen)?.openXGCard(sender.tag)
    }''')
