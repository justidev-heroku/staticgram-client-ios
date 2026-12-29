import UIKit
import UIKitRuntimeUtils
import Display
import TelegramCore
import SwiftSignalKit
import AccountContext
import QrCode
import QrCodeUI
import ComponentFlow
import EmojiStatusComponent
import WalletContext
import WalletSendScreen

@discardableResult
func xgRouteLink(_ raw: String, context: AccountContext, navigation: NavigationController?) -> Bool {
    guard let link = XGLink.parse(raw) else { return false }
    let id: Int64
    switch link {
    case let .account(value), let .card(value, _): id = value
    case .invalid: return true
    }
    let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(id))
    let source = navigation?.topViewController
    let hadSource = source != nil
    let presentGlobally = navigation == nil
    func open(_ peer: EnginePeer) {
        guard peer.id == peerId else { return }
        if case let .card(_, rawKind) = link {
            guard let kind = SGWalletCardKind(rawValue: rawKind) else { return }
            let controller = XGWalletHost(context: context, collections: false, profile: peer, kind: kind)
            if let navigation { navigation.pushViewController(controller) }
            else { context.sharedContext.presentGlobalController(controller, nil) }
            return
        }
        Task { @MainActor [weak navigation, weak source] in
            guard let info = await context.sharedContext.makePeerInfoController(
                context: context, updatedPresentationData: nil, peer: peer, mode: .generic,
                avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil
            ) else { return }
            if presentGlobally {
                context.sharedContext.presentGlobalController(info, nil)
            } else {
                // Peer lookup and Profile V2 creation can both outlive the source screen.
                guard let navigation, !navigation.isBeingDismissed,
                      !hadSource || source != nil, navigation.topViewController === source else { return }
                navigation.pushViewController(info)
            }
        }
    }
    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).startStandalone(next: { peer in
        if let peer { open(peer) }
        else {
            let _ = (context.engine.peers.updatedRemotePeer(peer: .user(id: id, accessHash: 0)) |> deliverOnMainQueue).startStandalone(next: open, error: { _ in
                navigation?.topViewController?.xgMessage("Профиль недоступен")
            })
        }
    })
    return true
}

final class XGGiftIcon: UIView {
    private var components: [ComponentView<Empty>] = []
    private let gradient = CAGradientLayer()
    init(context: AccountContext, gift: StarGift, side: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        clipsToBounds = true
        isUserInteractionEnabled = false
        layer.cornerRadius = side * 0.26
        gradient.frame = bounds
        gradient.type = .radial
        gradient.startPoint = CGPoint(x: 0.5,y: 0.5)
        gradient.endPoint = CGPoint(x: 1,y: 1)
        layer.addSublayer(gradient)
        func add(_ file: TelegramMediaFile, _ x: CGFloat, _ y: CGFloat, _ scale: CGFloat, _ opacity: CGFloat) {
            let item = ComponentView<Empty>()
            let size = CGSize(width: scale * side, height: scale * side)
            let _ = item.update(transition: .immediate, component: AnyComponent(EmojiStatusComponent(
                context: context, animationCache: context.animationCache, animationRenderer: context.animationRenderer,
                content: .animation(content: .file(file: file), size: size, placeholderColor: .clear, themeColor: .white, loopMode: .count(1)),
                size: size, isVisibleForAnimations: true, useSharedAnimation: true, action: nil
            )), environment: {}, containerSize: size)
            components.append(item)
            if let v = item.view {
                v.bounds = CGRect(origin: .zero,size: size)
                v.center = CGPoint(x: side * x,y: side * y)
                v.alpha = opacity
                addSubview(v)
            }
        }
        switch gift {
        case let .generic(item): add(item.file,0.5,0.5,0.86,1)
        case let .unique(item):
            var model: TelegramMediaFile?
            for attr in item.attributes {
                switch attr {
                case let .model(_,file,_,_): model = file
                case let .backdrop(_,_,a,b,_,_,_): gradient.colors = [a,b].map { UIColor(rgb: UInt32(bitPattern: $0)).cgColor }
                case let .pattern(_,file,_):
                    for x in [CGFloat(0.16),0.84] { for y in [CGFloat(0.16),0.84] { add(file,x,y,0.2,0.4) } }
                default: break
                }
            }
            if let model { add(model,0.5,0.5,0.76,1) }
        }
    }
    required init?(coder: NSCoder) { return nil }
}

final class XGWalletHost: ViewController, UITableViewDelegate, UITableViewDataSource {
    private let context: AccountContext
    private let profile: EnginePeer?
    private var owner: EnginePeer?
    private var kind: SGWalletCardKind
    private var cards: [SGWalletCard] = []
    private var faces: [XGCardFace] = []
    private var purchased = false
    private let header = UIView(), pageBox = UIView()
    private let pager = UIScrollView()
    private var profileFlight: XGProfileFlight?
    private var profileBlur: UIVisualEffectView?
    private var profileDim: UIView?
    private var profileBlurAnimator: UIViewPropertyAnimator?
    private var profileVisible = false
    private var pendingRebuild = false

    func prepareProfileTransition(flight: XGProfileFlight, cards: [SGWalletCard]) {
        guard isPreview else { return }
        original = cards
        profileFlight = flight
        navigationPresentation = .flatModal
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard profileFlight != nil else { return }
        profileVisible = true
        view.layoutIfNeeded()
        beginProfileIfReady()
    }

    private func beginProfileIfReady() {
        guard profileVisible, let flight = profileFlight, !flight.started, view.window != nil,
              !view.bounds.isEmpty else { return }
        if !faces.isEmpty {
            guard faces.indices.contains(pages.currentPage), !faces[pages.currentPage].bounds.isEmpty else { return }
        }
        animateProfile(out: false)
    }

    private func installProfileBackdrop() {
        view.backgroundColor = .clear
        view.isOpaque = false
        view.disablesInteractiveModalDismiss = true
        let blur = UIVisualEffectView(effect: nil)
        let dim = UIView()
        let theme = context.sharedContext.currentPresentationData.with { $0 }.theme
        for layer in [blur, dim] as [UIView] {
            layer.frame = view.bounds
            layer.isUserInteractionEnabled = false
            view.addSubview(layer)
        }
        profileBlur = blur
        profileDim = dim
        dim.backgroundColor = .black
        dim.alpha = 0
        if !UIAccessibility.isReduceTransparencyEnabled {
            let effect = makeCustomZoomBlurEffect(isLight: theme.rootController.keyboardColor == .light)
                ?? UIBlurEffect(style: .systemMaterialDark)
            let animator = UIViewPropertyAnimator(duration: 1.0, curve: .linear) { [weak blur] in
                blur?.effect = effect
            }
            animator.startAnimation()
            animator.pauseAnimation()
            animator.fractionComplete = 0
            profileBlurAnimator = animator
        }
        for item in [heading, back, menu, pageBox, pages, caption, main, share, transfer] as [UIView] {
            item.alpha = 0
        }
    }

    private func animateProfile(out: Bool) {
        guard let flight = profileFlight, !flight.closing else { return }
        if out && !flight.active && pager.bounds.width > 0 && !cards.isEmpty {
            let position = (pager.contentOffset.x / pager.bounds.width).rounded()
            let index = min(cards.count - 1, max(0, Int(position)))
            select(index)
            pages.currentPage = index
            pager.setContentOffset(pager.contentOffset, animated: false)
        }
        header.isUserInteractionEnabled = false
        menu.isEnabled = false
        let face = faces.indices.contains(pages.currentPage) ? faces[pages.currentPage] : nil
        flight.animate(in: view, kind: kind, face: face, out: out, update: { [weak self] background, neighbors, offset in
            guard let self else { return }
            self.profileBlurAnimator?.fractionComplete = background * (2.0 / 3.0)
            self.profileDim?.alpha = background * (self.profileBlurAnimator == nil ? 1.0 : 0.58)
            let controls = max(0, (background - 0.4) / 0.6)
            self.heading.alpha = controls
            self.back.alpha = controls
            self.menu.alpha = controls
            self.pageBox.alpha = neighbors
            self.caption.alpha = neighbors
            self.pages.alpha = neighbors
            for button in [self.main, self.share, self.transfer] {
                button.alpha = controls
                button.transform = CGAffineTransform(translationX: 0, y: offset * (80 + self.view.safeAreaInsets.bottom))
            }
        }, completion: { [weak self] in
            guard let self else { return }
            if out {
                if let navigation = self.navigationController as? NavigationController {
                    navigation.setViewControllers(navigation.viewControllers.filter { $0 !== self }, animated: false)
                } else {
                    self.dismiss()
                }
            } else {
                self.header.isUserInteractionEnabled = true
                self.menu.isEnabled = true
                if self.pendingRebuild {
                    self.pendingRebuild = false
                    self.rebuild()
                }
                self.view.setNeedsLayout()
            }
        })
    }
    private let pages = UIPageControl()
    private let caption = UILabel(), heading = UILabel()
    private let history = UITableView(frame: .zero, style: .insetGrouped)
    private let tabs = UISegmentedControl(items: ["Транзакции","Коллекции"])
    private lazy var nft = SGCollectiblesController(context: self.context)
    private lazy var back = xgButton("",self,#selector(closeScreen),symbol: "chevron.left")
    private lazy var scanner = xgButton("",self,#selector(scan),symbol: "viewfinder")
    private lazy var menu = xgButton("",self,#selector(options),symbol: "ellipsis.circle")
    private lazy var main = xgButton("",self,#selector(primary))
    private lazy var domains = xgButton("Домены .ton     ›",self,#selector(openDomains))
    private lazy var share = xgButton("",self,#selector(shareCard),symbol: "square.and.arrow.up")
    private lazy var transfer = xgButton("",self,#selector(chooseTarget))
    private var transactions: [StarsContext.State.Transaction] = []
    private var transactionsContext: StarsTransactionsContext?
    private let historyRequest = MetaDisposable(), cardRequest = MetaDisposable(), actionRequest = MetaDisposable()
    private let observers = DisposableSet()
    private var more = false
    private var original: [SGWalletCard] = []
    private var personal: [SGWalletCardKind:Int64] = [:]
    private var isPreview: Bool { profile != nil }
    private var own: Bool { owner?.id == context.account.peerId }
    private var link: String? {
        guard let owner, cards.contains(where: { $0.kind == kind }) else { return nil }
        return "xg://card?id=\(owner.id.id._internalGetInt64Value())&kind=\(kind.rawValue)"
    }
    init(context: AccountContext, collections: Bool, profile: EnginePeer? = nil, kind: SGWalletCardKind = .gram) {
        self.context = context
        self.profile = profile
        self.owner = profile
        self.kind = kind
        super.init(navigationBarPresentationData: nil)
        tabs.selectedSegmentIndex = collections ? 1 : 0
    }
    required init(coder: NSCoder) { preconditionFailure() }
    deinit {
        profileBlurAnimator?.stopAnimation(true)
        balanceRequest.dispose(); historyRequest.dispose(); cardRequest.dispose(); actionRequest.dispose(); observers.dispose()
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        if profileFlight != nil {
            installProfileBackdrop()
        } else if isPreview {
            let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
            blur.frame = view.bounds
            blur.autoresizingMask = [.flexibleWidth,.flexibleHeight]
            view.addSubview(blur)
            view.backgroundColor = .black
        }
        heading.text = isPreview ? owner?.debugDisplayTitle : "Деньги"
        heading.textAlignment = .center
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.textColor = isPreview ? .white : .label
        caption.numberOfLines = 0
        caption.textAlignment = .center
        caption.textColor = isPreview ? .lightGray : .secondaryLabel
        caption.text = "Загружаем карточки…"
        caption.font = .preferredFont(forTextStyle: .subheadline)
        for v in [back,heading,scanner,menu] { view.addSubview(v) }
        back.accessibilityLabel = "Назад"
        scanner.accessibilityLabel = "Сканировать QR"
        menu.accessibilityLabel = "Действия с картой"
        share.accessibilityLabel = "Поделиться"
        transfer.accessibilityLabel = "Перевести"
        for b in [back,scanner,menu,share,transfer] { b.tintColor = isPreview ? .white : .label }
        scanner.isHidden = isPreview
        pageBox.clipsToBounds = true
        transfer.setImage(UIImage(bundleImageName: "Chat/Input/Text/SendIcon")?.withRenderingMode(.alwaysTemplate), for: .normal)
        pager.disablesInteractiveTransitionGestureRecognizer = true
        pager.isDirectionalLockEnabled = true
        pager.isPagingEnabled = true
        pager.clipsToBounds = false
        pager.showsHorizontalScrollIndicator = false
        pager.delegate = self
        pageBox.addSubview(pager)
        pages.addTarget(self,action: #selector(pageChanged),for: .valueChanged)
        pages.hidesForSinglePage = true
        pages.pageIndicatorTintColor = .systemGray
        pages.currentPageIndicatorTintColor = isPreview ? .white : .systemBlue
        tabs.addTarget(self,action: #selector(showTab),for: .valueChanged)
        if isPreview {
            view.addSubview(header)
            header.addSubview(share)
            header.addSubview(transfer)
        } else {
            history.delegate = self
            history.dataSource = self
            history.tableHeaderView = header
            history.rowHeight = 72
            history.backgroundColor = .clear
            view.addSubview(history)
            header.addSubview(domains)
            domains.backgroundColor = .secondarySystemGroupedBackground
            domains.tintColor = .label
            header.addSubview(tabs)
            addChild(nft)
            view.addSubview(nft.view)
            nft.didMove(toParent: self)
            nft.tableView.backgroundColor = .clear
            showTab()
        }
        for v in [pageBox,caption,pages,main] { header.addSubview(v) }
        main.isEnabled = false
        if profile == nil {
            observers.add((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
                self?.owner = peer
                self?.rebuild()
            }))
            if let stars = context.starsContext {
                observers.add((stars.state |> deliverOnMainQueue).start(next: { [weak self] state in
                    guard let state else { return }
                    self?.personal[.stars] = state.balance.value
                    self?.rebuild()
                }))
            }
        }
        if profileFlight != nil { rebuild() }
        if let wallet = context.walletContext {
            observers.add((wallet.state |> deliverOnMainQueue).start(next: { [weak self] _ in self?.rebuild() }))
        }
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }
    private let balanceRequest = MetaDisposable()
    private func refresh() {
        if !isPreview {
            balanceRequest.set((sgMoneyGramBalance(account: context.account) |> deliverOnMainQueue).start(next: { [weak self] result in
                self?.personal[.gram] = result.total
                self?.rebuild()
            }))
            loadTransactions()
        }
        cardRequest.set((sgGetWalletCards(account: context.account,peerId: profile?.id ?? context.account.peerId) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            self.original = result.cards
            self.purchased = result.purchased
            self.rebuild()
        }, error: { [weak self] _ in
            guard let self, self.profileFlight == nil else { return }
            self.original = []
            self.rebuild()
        }))
    }
    private func rebuild() {
        guard let owner else { return }
        if profileFlight?.active == true {
            pendingRebuild = true
            return
        }
        var result: [SGWalletCard] = []
        for currency in [SGWalletCardKind.gram,.stars] {
            let saved = original.first(where: { $0.kind == currency })
            if !isPreview, let balance = personal[currency] {
                result.append(SGWalletCard(kind: currency, background: saved?.background, stickers: saved?.stickers ?? [], balance: balance))
            } else if let saved { result.append(saved) }
        }
        if !result.isEmpty && !result.contains(where: { $0.kind == kind }) && isPreview {
            kind = result[0].kind
        }
        cards = result
        faces.forEach { $0.removeFromSuperview() }
        faces = cards.map { card in
            let face = XGCardFace(context: context)
            face.render(card,peer: owner)
            face.qr.tag = Int(card.kind.rawValue)
            face.qr.addTarget(self,action: #selector(showQR(_:)),for: .touchUpInside)
            let tap = UITapGestureRecognizer(target: self,action: #selector(enlarge(_:)))
            tap.cancelsTouchesInView = false
            face.addGestureRecognizer(tap)
            pager.addSubview(face)
            return face
        }
        pages.numberOfPages = faces.count
        caption.text = cards.isEmpty ? "Карты недоступны" : (isPreview && own ? "Ваши карточки видны всем,\nкто открывает ваш профиль." : nil)
        updateButtons()
        view.setNeedsLayout()
    }
    private func updateButtons() {
        pages.currentPage = cards.firstIndex(where: { $0.kind == kind }) ?? 0
        main.setTitle(isPreview && own && purchased ? "Настроить мои карточки" : "Отправить " + kind.unit, for: .normal)
        main.isEnabled = cards.contains(where: { $0.kind == kind })
        main.backgroundColor = kind.tint
        main.tintColor = kind == .gram ? .white : .black
        share.isEnabled = link != nil
        transfer.isEnabled = main.isEnabled
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        profileBlur?.frame = view.bounds
        profileDim?.frame = view.bounds
        let b = view.bounds.inset(by: view.safeAreaInsets)
        let w = min(620,b.width), x = b.midX - w/2
        back.frame = CGRect(x: x+4,y: b.minY,width: 44,height: 48)
        menu.frame = CGRect(x: x+w-48,y: b.minY,width: 44,height: 48)
        scanner.frame = menu.frame.offsetBy(dx: -44,dy: 0)
        heading.frame = CGRect(x: x+80,y: b.minY,width: max(1,w-160),height: 48)
        let body = CGRect(x: x,y: b.minY+48,width: w,height: max(1,b.height-48))
        let h = min(w*0.52, max(85, min(body.height * (isPreview ? 0.52 : 0.32), body.height - (isPreview ? 90 : 290))))
        let step = min(w*0.865,h/0.608+14)
        let cardY = isPreview ? max(4,(body.height-h)/2-12) : 14
        let headerHeight = isPreview ? body.height : h+214
        if isPreview { header.frame = body }
        else {
            history.frame = body
            history.contentInsetAdjustmentBehavior = .never
            let frame = CGRect(x: 0,y: 0,width: w,height: headerHeight)
            if header.frame.size != frame.size { header.frame = frame; history.tableHeaderView = header }
            nft.view.frame = CGRect(x: body.minX,y: body.minY+headerHeight,width: w,height: max(0,body.height-headerHeight))
            domains.frame = CGRect(x: 16,y: h+100,width: w-32,height: 48)
            tabs.frame = CGRect(x: 16,y: h+162,width: w-32,height: 38)
        }
        pageBox.frame = CGRect(x: 0,y: cardY,width: w,height: h)
        pager.frame = CGRect(x: (w-step)/2,y: 0,width: step,height: h)
        for (i, face) in faces.enumerated() where face.superview === pager {
            face.frame = CGRect(x: CGFloat(i)*step+7,y: 0,width: step-14,height: h)
        }
        pager.contentSize = CGSize(width: step * CGFloat(faces.count),height: h)
        if !pager.isDragging && !pager.isDecelerating {
            pager.contentOffset = CGPoint(x: step*CGFloat(pages.currentPage),y: 0)
        }
        caption.frame = isPreview && !faces.isEmpty ? CGRect(x: 14,y: 0,width: w-28,height: min(80,cardY)) : pageBox.frame
        pages.frame = CGRect(x: 0,y: cardY+h,width: w,height: 24)
        main.frame = CGRect(x: 16,y: isPreview ? headerHeight-60 : h+40,width: w-(isPreview ? 148 : 32),height: 48)
        share.frame = CGRect(x: w-122,y: headerHeight-60,width: 50,height: 48)
        transfer.frame = share.frame.offsetBy(dx: 56,dy: 0)
        beginProfileIfReady()
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard profileFlight != nil, scrollView === pager, cards.count == 2, pager.bounds.width > 0 else { return }
        let fraction = min(1, max(0, pager.contentOffset.x / pager.bounds.width))
        func blend(_ first: UIColor, _ second: UIColor) -> UIColor {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            var x: CGFloat = 0, y: CGFloat = 0, z: CGFloat = 0, w: CGFloat = 0
            guard first.resolvedColor(with: self.traitCollection).getRed(&r, green: &g, blue: &b, alpha: &a),
                  second.resolvedColor(with: self.traitCollection).getRed(&x, green: &y, blue: &z, alpha: &w) else {
                return fraction < 0.5 ? first : second
            }
            return UIColor(red: r + (x-r)*fraction, green: g + (y-g)*fraction,
                           blue: b + (z-b)*fraction, alpha: a + (w-a)*fraction)
        }
        main.backgroundColor = blend(cards[0].kind.tint, cards[1].kind.tint)
        main.tintColor = blend(.white, .black)
    }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { scrollViewDidEndDecelerating(scrollView) }
    }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        scrollViewDidEndDecelerating(scrollView)
    }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if scrollView === pager { select(Int((pager.contentOffset.x / max(1,pager.frame.width)).rounded())) }
    }
    @objc private func pageChanged() {
        if profileFlight == nil || UIAccessibility.isReduceMotionEnabled {
            select(pages.currentPage)
        }
        pager.setContentOffset(CGPoint(x: pager.frame.width*CGFloat(pages.currentPage), y: 0),animated: true)
    }
    private func select(_ index: Int) {
        guard cards.indices.contains(index), kind != cards[index].kind else { return }
        kind = cards[index].kind
        updateButtons()
        if !isPreview { loadTransactions() }
    }
    @objc private func enlarge(_ tap: UITapGestureRecognizer) {
        guard !isPreview, let face = tap.view as? XGCardFace, !face.qr.bounds.contains(tap.location(in: face.qr)), let owner else { return }
        push(XGWalletHost(context: context,collections: false,profile: owner,kind: kind))
    }
    @objc private func closeScreen() {
        if profileFlight != nil { animateProfile(out: true) } else { dismiss() }
    }
    @objc private func openDomains() { present(sgDomainsController(context: context),animated: true) }
    @objc private func primary() { if isPreview && own && purchased { edit() } else { chooseTarget() } }
    @objc private func options() {
        var items: [(String,() -> Void)] = []
        if own && purchased { items.append(("Настроить мои карточки", { [weak self] in self?.edit() })) }
        if link != nil { items.append(("Поделиться картой", { [weak self] in self?.shareCard() })) }
        items.append(("Обновить", { [weak self] in self?.refresh() }))
        xgChoose("Карточки",source: menu,items)
    }
    private func edit() {
        guard let owner, own && purchased else { return }
        let editor = SGCardsController(context: context, owner: owner, kind: kind)
        editor.saved = { [weak self] _ in self?.refresh() }
        push(editor)
    }
    @objc private func shareCard() {
        guard let link else { return }
        let vc = UIActivityViewController(activityItems: [link],applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = isPreview ? share : menu
        present(vc,animated: true)
    }
    @objc private func showQR(_ button: UIButton) {
        guard let position = cards.firstIndex(where: { Int($0.kind.rawValue) == button.tag }) else { return }
        select(position)
        guard let link, let matrix = qrCodeMatrix(string: link,ecl: "M") else { return }
        let side = CGFloat(matrix.size + 8) * 8
        let image = UIGraphicsImageRenderer(size: CGSize(width: side,height: side)).image { output in
            UIColor.white.setFill()
            output.fill(CGRect(x: 0,y: 0,width: side,height: side))
            UIColor.black.setFill()
            for y in 0..<matrix.size { for x in 0..<matrix.size where matrix[x,y] {
                output.fill(CGRect(x: (x+4)*8,y: (y+4)*8,width: 8,height: 8))
            } }
        }
        let vc = XGQRPreview(image: image,link: link)
        present(vc,animated: true)
    }
    @objc private func scan() {
        let vc = QrCodeScanScreen(context: context,subject: .customValidated(info: "Наведите камеру на QR-код карты или кошелька",validate: { value in
            if case .card? = XGLink.parse(value) { return true }
            return XGPayment.address(value)
        }))
        vc.completion = { [weak self,weak vc] raw in
            guard let self, let raw else { return }
            vc?.dismiss()
            Queue.mainQueue().after(0.35) { [weak self] in
                guard let self else { return }
                if XGPayment.address(raw) { self.sendTo(peer: nil,address: raw) }
                else { xgRouteLink(raw,context: self.context,navigation: self.navigationController as? NavigationController) }
            }
        }
        push(vc)
    }
    @objc private func chooseTarget() {
        if !own, let profile { sendTo(peer: profile); return }
        if kind == .stars { contacts(); return }
        xgChoose("Отправить GRAM",source: main,[
            ("Пользователю", { [weak self] in self?.contacts() }),
            ("На адрес или .ton", { [weak self] in self?.askAddress() })
        ])
    }
    private func contacts() {
        let picker = context.sharedContext.makeContactSelectionController(ContactSelectionControllerParams(context: context, title: { _ in "Получатель" }))
        present(picker,animated: true)
        actionRequest.set((picker.result |> take(1) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, let (choices,_,_,_,_,_) = result, let first = choices.first, case let .peer(peer,_,_) = first else { return }
            Queue.mainQueue().after(0.35) { [weak self] in self?.sendTo(peer: peer) }
        }))
    }
    private func askAddress() {
        let alert = UIAlertController(title: "Адрес получателя",message: nil,preferredStyle: .alert)
        alert.addTextField { field in
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.placeholder = "имя.ton / UQ…"
        }
        alert.addAction(UIAlertAction(title: "Отмена",style: .cancel))
        alert.addAction(UIAlertAction(title: "Продолжить",style: .default) { [weak self,weak alert] _ in
            guard let self, let raw = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            if XGPayment.address(raw) { self.sendTo(peer: nil,address: raw); return }
            guard raw.lowercased().hasSuffix(".ton"), let name = sgNormalizeDomainName(raw) else { self.xgMessage("Проверьте адрес"); return }
            self.actionRequest.set((SGDomains(account: self.context.account).resolve(name) |> deliverOnMainQueue).start(next: { [weak self] address in
                self?.sendTo(peer: nil,address: address)
            }, error: { [weak self] _ in self?.xgMessage("Домен недоступен") }))
        })
        present(alert,animated: true)
    }
    private func sendTo(peer: EnginePeer?, address: String? = nil) {
        if let peer {
            guard case let .user(user) = peer, user.botInfo == nil, peer.id != context.account.peerId else { xgMessage("Выберите другого получателя"); return }
        } else if !XGPayment.address(address ?? "") { xgMessage("Проверьте адрес"); return }
        guard let wallet = context.walletContext else { xgMessage("Кошелёк недоступен"); return }
        let form: WalletSendScreen
        let sent: () -> Void = { [weak self] in self?.refresh() }
        if let peer {
            form = WalletSendScreen(context: context, peer: peer, walletContext: wallet, refreshBalanceOnOpen: false, completed: sent)
        } else if let address {
            form = WalletSendScreen(context: context, walletContext: wallet, address: address, refreshBalanceOnOpen: false, completed: sent)
        } else { return }
        form.xgConfigure(stars: address == nil && kind == .stars)
        push(form)
    }
    @objc private func showTab() {
        let collections = tabs.selectedSegmentIndex == 1
        nft.view.isHidden = !collections
        history.isScrollEnabled = !collections
        history.setContentOffset(.zero,animated: false)
        history.reloadData()
    }
    private func loadTransactions() {
        let currency = kind
        let feed = context.engine.payments.peerStarsTransactionsContext(subject: .peer(peerId: context.account.peerId,ton: kind == .gram),mode: .all)
        transactionsContext = feed
        transactions = []
        more = false
        history.reloadData()
        historyRequest.set((feed.state |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self, self.kind == currency else { return }
            self.transactions = state.transactions
            self.more = state.canLoadMore && !state.isLoading
            self.history.reloadData()
        }))
    }
    func tableView(_ tableView: UITableView,numberOfRowsInSection section: Int) -> Int {
        return tabs.selectedSegmentIndex == 0 ? max(1,transactions.count + (more ? 1 : 0)) : 0
    }
    func tableView(_ tableView: UITableView,cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle,reuseIdentifier: nil)
        guard transactions.indices.contains(indexPath.row) else {
            cell.textLabel?.text = more ? "Загрузить ещё" : "Нет операций"
            return cell
        }
        let tx = transactions[indexPath.row]
        let value = tx.count.amount.value
        let amount = UILabel()
        let price = NSMutableAttributedString(string: (value > 0 ? "+" : "") + kind.format(value) + " ")
        let symbol = NSTextAttachment()
        symbol.image = kind.inlineGlyph
        symbol.bounds = CGRect(x: 0,y: -3,width: 18,height: 18)
        price.append(NSAttributedString(attachment: symbol))
        amount.attributedText = price
        amount.accessibilityLabel = kind.format(value) + " " + kind.unit
        amount.font = .monospacedDigitSystemFont(ofSize: 15,weight: .semibold)
        amount.textColor = value > 0 ? .systemGreen : .systemRed
        amount.adjustsFontSizeToFitWidth = true
        amount.minimumScaleFactor = 0.6
        amount.sizeToFit()
        amount.frame.size.width = min(amount.frame.width,tableView.bounds.width*0.4)
        cell.accessoryView = amount
        if case let .peer(peer) = tx.peer { cell.textLabel?.text = peer.debugDisplayTitle }
        else { cell.textLabel?.text = tx.title ?? kind.unit }
        let date = DateFormatter.localizedString(from: Date(timeIntervalSince1970: TimeInterval(tx.date)),dateStyle: .short,timeStyle: .short)
        cell.detailTextLabel?.numberOfLines = 2
        cell.detailTextLabel?.textColor = .secondaryLabel
        cell.detailTextLabel?.text = [tx.title ?? tx.description,date].compactMap { $0 }.joined(separator: "\n")
        if let gift = tx.starGift {
            cell.imageView?.image = UIGraphicsImageRenderer(size: CGSize(width: 46,height: 46)).image { _ in }
            cell.imageView?.addSubview(XGGiftIcon(context: context,gift: gift,side: 46))
        } else {
            cell.imageView?.image = kind.glyph
            cell.imageView?.tintColor = kind.tint
        }
        return cell
    }
    func tableView(_ tableView: UITableView,didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath,animated: true)
        if transactions.indices.contains(indexPath.row), let owner {
            let screen = context.sharedContext.makeStarsTransactionScreen(context: context,transaction: transactions[indexPath.row],peer: owner)
            present(screen,in: .window(.root))
        } else if more { transactionsContext?.loadMore() }
    }
}


private final class XGQRPreview: UIViewController {
    private let image: UIImage
    private let link: String
    init(image: UIImage,link: String) {
        self.image = image
        self.link = link
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { return nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        let qr = UIImageView(image: image)
        qr.layer.magnificationFilter = .nearest
        qr.layer.minificationFilter = .nearest
        qr.contentMode = .scaleAspectFit
        qr.layer.cornerRadius = 24
        qr.clipsToBounds = true
        let share = xgButton("Поделиться",self,#selector(exportCode(_:)),symbol: "square.and.arrow.up")
        let close = xgButton("Закрыть",self,#selector(closePreview))
        let stack = UIStackView(arrangedSubviews: [qr,share,close])
        stack.axis = .vertical
        stack.spacing = 12
        view.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let width = stack.widthAnchor.constraint(equalToConstant: 320)
        width.priority = .defaultHigh
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([width, stack.widthAnchor.constraint(lessThanOrEqualTo: guide.widthAnchor,constant: -44),
            stack.centerXAnchor.constraint(equalTo: guide.centerXAnchor), stack.centerYAnchor.constraint(equalTo: guide.centerYAnchor),
            stack.heightAnchor.constraint(lessThanOrEqualTo: guide.heightAnchor),qr.heightAnchor.constraint(equalTo: qr.widthAnchor)])
    }
    @objc private func closePreview() { dismiss(animated: true) }
    @objc private func exportCode(_ sender: UIButton) {
        let vc = UIActivityViewController(activityItems: [image,link],applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = sender
        present(vc,animated: true)
    }
}
