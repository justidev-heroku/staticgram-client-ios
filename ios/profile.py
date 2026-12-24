peer = "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/"
screen, header = peer+"PeerInfoScreen.swift", peer+"PeerInfoHeaderNode.swift"
settings = peer+"PeerInfoSettingsItems.swift"
actions = peer+"PeerInfoScreenSettingsActions.swift"
shared = "submodules/TelegramUI/Sources/SharedAccountContext.swift"
sub(settings,r'    if let tonState = data.tonState \{.*?\n    \}\n','')
sub(settings,r'        if WalletConfiguration\.with\(appConfiguration: context\.currentAppConfiguration\.with \{ \$0 \}\)\.isAvailable \{\n            let balanceText: NSAttributedString.*?\n        \}', '''        items[.wallet]!.append(PeerInfoScreenDisclosureItem(id: 0, text: presentationData.strings.Settings_Money, icon: PresentationResourcesSettings.money, action: {
            interaction.openSettings(.wallet)
        }))''')
sub(actions, r'        case \.ton:\n.*?            push\(self.context.sharedContext.makeWalletScreen\(context: self.context\)\)', '''        case .ton, .wallet:
            push(self.context.sharedContext.makeWalletScreen(context: self.context))''')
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
                    config.image = UIImage(systemName: stars ? "star.fill" : "diamond.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))?.withTintColor(stars ? .systemOrange : .systemBlue, renderingMode: .alwaysOriginal)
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
