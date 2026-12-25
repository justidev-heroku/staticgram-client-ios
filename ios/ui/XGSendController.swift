import UIKit
import TelegramCore
import SwiftSignalKit
import AccountContext
import Display
import AttachmentUI
import WalletContext

func xgButton(_ title: String, _ target: AnyObject, _ selector: Selector, symbol: String? = nil) -> UIButton {
    let b = UIButton(type: .system)
    b.setTitle(title, for: .normal)
    b.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
    b.titleLabel?.adjustsFontSizeToFitWidth = true
    if let symbol { b.setImage(UIImage(systemName: symbol), for: .normal) }
    b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    b.layer.cornerRadius = 22
    b.addTarget(target, action: selector, for: .touchUpInside)
    return b
}

extension UIViewController {
    func xgMessage(_ title: String, _ message: String? = nil) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        present(alert, animated: true)
    }
    func xgChoose(_ title: String, source: UIView, _ actions: [(String, () -> Void)]) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for (text, run) in actions { alert.addAction(UIAlertAction(title: text, style: .default) { _ in run() }) }
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        alert.popoverPresentationController?.sourceView = source
        alert.popoverPresentationController?.sourceRect = source.bounds
        present(alert, animated: true)
    }
}

final class XGSendController: ViewController, AttachmentContainable {
    var requestAttachmentMenuExpansion: () -> Void = {}
    var updateNavigationStack: (@escaping ([AttachmentContainable]) -> ([AttachmentContainable], AttachmentMediaPickerContext?)) -> Void = { _ in }
    var parentController: () -> ViewController? = { nil }
    var updateTabBarAlpha: (CGFloat, ContainedViewLayoutTransition) -> Void = { _, _ in }
    var updateTabBarVisibility: (Bool, ContainedViewLayoutTransition) -> Void = { _, _ in }
    var cancelPanGesture: () -> Void = {}
    var isContainerPanning: () -> Bool = { false }
    var isContainerExpanded: () -> Bool = { false }
    var allowsCollapsing: Bool { !busy && !amount.isFirstResponder && !note.isFirstResponder }
    var mediaPickerContext: AttachmentMediaPickerContext?
    var isMinimized = false
    var sent: (() -> Void)?
    private let context: AccountContext
    private let peer: EnginePeer?
    private let address: String?
    private let embedded: Bool
    private let tabs = UISegmentedControl(items: ["Stars","GRAM"])
    private let amount = UITextField(), note = UITextField()
    private let unit = UILabel(), available = UILabel(), receiver = UILabel(), detail = UILabel()
    private let icon = UIImageView()
    private let scroll = UIScrollView()
    private lazy var swap = xgButton("",self,#selector(toggleRub))
    private lazy var send = xgButton("Отправить",self,#selector(confirm))
    private var kind: SGWalletCardKind
    private var rubles = false
    private var rate: Double?
    private var busy = false
    private var balances: [SGWalletCardKind: Int64] = [:]
    private var keys: [XGPayment: String] = [:]
    private let requests = DisposableSet()
    private let operation = MetaDisposable()

    init(context: AccountContext, peer: EnginePeer?, kind: SGWalletCardKind, embedded: Bool = false, address: String? = nil) {
        self.context = context
        self.peer = peer
        self.kind = kind
        self.embedded = embedded
        self.address = address
        super.init(navigationBarPresentationData: nil)
    }
    required init(coder: NSCoder) { preconditionFailure() }
    deinit { requests.dispose(); operation.dispose(); NotificationCenter.default.removeObserver(self) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .secondarySystemGroupedBackground
        let close = xgButton("Закрыть",self,#selector(cancel))
        close.isHidden = embedded
        tabs.selectedSegmentIndex = kind == .gram ? 1 : 0
        for (index, currency) in [SGWalletCardKind.stars, .gram].enumerated() {
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: UIColor.label]
            let text = currency.unit as NSString
            let size = CGSize(width: ceil(text.size(withAttributes: attrs).width) + 26, height: 24)
            let image = UIGraphicsImageRenderer(size: size).image { _ in
                currency.inlineGlyph?.draw(in: CGRect(x: 0, y: 1, width: 22, height: 22))
                text.draw(at: CGPoint(x: 26, y: 3), withAttributes: attrs)
            }
            tabs.setImage(image.withRenderingMode(.alwaysOriginal), forSegmentAt: index)
        }
        tabs.isHidden = address != nil
        tabs.addTarget(self, action: #selector(changeKind), for: .valueChanged)
        receiver.text = peer?.debugDisplayTitle ?? "Адрес кошелька"
        receiver.font = .systemFont(ofSize: 18, weight: .semibold)
        detail.text = address ?? peer.map { "ID " + String($0.id.id._internalGetInt64Value()) }
        detail.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        detail.numberOfLines = 2
        detail.lineBreakMode = .byCharWrapping
        let initials = UILabel()
        initials.text = peer.map { String($0.debugDisplayTitle.prefix(1)).uppercased() } ?? "@"
        initials.textAlignment = .center
        initials.backgroundColor = .systemBlue
        initials.textColor = .white
        initials.layer.cornerRadius = 21
        initials.clipsToBounds = true
        initials.widthAnchor.constraint(equalToConstant: 42).isActive = true
        initials.heightAnchor.constraint(equalToConstant: 42).isActive = true
        let names = UIStackView(arrangedSubviews: [receiver,detail])
        names.axis = .vertical
        let panel = UIStackView(arrangedSubviews: [initials,names])
        panel.alignment = .center
        panel.spacing = 12
        panel.isLayoutMarginsRelativeArrangement = true
        panel.layoutMargins = UIEdgeInsets(top: 12,left: 14,bottom: 12,right: 14)
        panel.backgroundColor = .systemGroupedBackground
        panel.layer.cornerRadius = 28
        icon.contentMode = .scaleAspectFit
        icon.widthAnchor.constraint(equalToConstant: 38).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 42).isActive = true
        amount.placeholder = "0"
        amount.textAlignment = .center
        amount.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        amount.widthAnchor.constraint(greaterThanOrEqualToConstant: 38).isActive = true
        amount.font = .monospacedDigitSystemFont(ofSize: 48, weight: .semibold)
        amount.adjustsFontSizeToFitWidth = true
        amount.minimumFontSize = 14
        amount.accessibilityLabel = "Сумма"
        unit.font = .systemFont(ofSize: 26,weight: .semibold)
        unit.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [icon,amount,unit])
        row.spacing = 8
        row.alignment = .center
        row.heightAnchor.constraint(equalToConstant: 74).isActive = true
        let centered = UIView()
        row.translatesAutoresizingMaskIntoConstraints = false
        centered.addSubview(row)
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: centered.centerXAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: centered.leadingAnchor),
            row.topAnchor.constraint(equalTo: centered.topAnchor),
            row.bottomAnchor.constraint(equalTo: centered.bottomAnchor)
        ])
        note.placeholder = "Комментарий (необязательно)"
        note.textAlignment = .center
        note.backgroundColor = .tertiarySystemFill
        note.layer.cornerRadius = 22
        note.heightAnchor.constraint(equalToConstant: 44).isActive = true
        for input in [amount,note] {
            input.addTarget(self, action: #selector(update), for: .editingChanged)
            input.addTarget(self, action: #selector(editing), for: .editingDidBegin)
            let bar = UIToolbar()
            bar.items = [UIBarButtonItem(barButtonSystemItem: .flexibleSpace,target: nil,action: nil),UIBarButtonItem(barButtonSystemItem: .done,target: self,action: #selector(done))]
            bar.sizeToFit()
            input.inputAccessoryView = bar
        }
        available.textColor = .secondaryLabel
        available.textAlignment = .center
        available.numberOfLines = 2
        available.font = .preferredFont(forTextStyle: .subheadline)
        swap.backgroundColor = .tertiarySystemFill
        let stack = UIStackView(arrangedSubviews: [close,tabs,panel,centered,swap,note,available,send])
        stack.axis = .vertical
        stack.spacing = 16
        stack.setCustomSpacing(32, after: panel)
        scroll.keyboardDismissMode = .interactive
        view.addSubview(scroll)
        scroll.addSubview(stack)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: guide.topAnchor), scroll.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: guide.trailingAnchor), scroll.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor,constant: 16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor,constant: embedded ? -110 : -24),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor,constant: -36)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(keyboard(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        requests.add((sgMoneyGramBalance(account: context.account) |> deliverOnMainQueue).start(next: { [weak self] result in
            self?.balances[.gram] = result.total
            self?.update()
        }, error: { [weak self] _ in self?.update() }))
        requests.add((sgGetWalletCards(account: context.account, peerId: context.account.peerId) |> deliverOnMainQueue).start(next: { [weak self] data in
            self?.balances[.stars] = data.availableStars ?? data.cards.first(where: { $0.kind == .stars })?.balance
            self?.update()
        }))
        if let peer {
            let service = SGDomains(account: context.account)
            requests.add((context.engine.wallet.getUserAddresses(userIds: [peer.id]) |> deliverOnMainQueue).start(next: { [weak self] entries in
                guard let self, let addr = entries.first(where: { $0.userId == peer.id })?.address, !addr.isEmpty else { return }
                self.detail.text = addr
                self.requests.add((service.primaryDomain(address: addr) |> deliverOnMainQueue).start(next: { [weak self] domain in
                    if let name = sgNormalizeDomainName(domain) { self?.detail.text = name + ".ton" }
                }))
            }))
        }
        if let wallet = context.walletContext {
            requests.add((wallet.state |> deliverOnMainQueue).start(next: { [weak self] _ in self?.update() }))
        }
        changeKind()
    }
    @objc private func keyboard(_ notification: Notification) {
        guard let rect = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        scroll.contentInset.bottom = scroll.bounds.intersection(scroll.convert(rect, from: nil)).height
        if let field = [amount,note].first(where: { $0.isFirstResponder }) {
            scroll.scrollRectToVisible(field.convert(field.bounds, to: scroll).insetBy(dx: 0,dy: -22), animated: true)
        }
    }
    @objc private func editing() { requestAttachmentMenuExpansion() }
    @objc private func done() { view.endEditing(true) }
    @objc private func cancel() { if !busy { dismiss(animated: true) } }
    @objc private func changeKind() {
        kind = tabs.selectedSegmentIndex == 1 ? .gram : .stars
        rubles = false
        rate = kind.rubRate(context)
        amount.text = ""
        update()
    }
    @objc private func toggleRub() {
        guard rate != nil else { return }
        rubles.toggle()
        amount.text = ""
        update()
        amount.becomeFirstResponder()
    }
    private var payment: XGPayment? {
        guard let raw = amount.text, let value = XGPayment.parse(raw, stars: kind == .stars, rubleRate: rubles ? rate : nil),
              let balance = balances[kind], value <= balance, let target = address ?? peer.map({ String($0.id.id._internalGetInt64Value()) }),
              (note.text ?? "").utf16.count <= sgMaxMoneyComment else { return nil }
        return XGPayment(target: target,stars: kind == .stars,amount: value,comment: note.text ?? "")
    }
    @objc private func update() {
        let key: UIKeyboardType = kind == .stars && !rubles ? .numberPad : .decimalPad
        if amount.keyboardType != key { amount.keyboardType = key; amount.reloadInputViews() }
        amount.invalidateIntrinsicContentSize()
        icon.image = kind.glyph
        icon.tintColor = kind.tint
        unit.text = rubles ? "₽" : kind.unit
        unit.textColor = kind.tint
        detail.textColor = kind.tint
        let value = XGPayment.parse(amount.text ?? "", stars: kind == .stars, rubleRate: rubles ? rate : nil) ?? 0
        if !rubles { rate = kind.rubRate(context) }
        swap.isHidden = rate == nil
        let converted = rubles ? kind.format(value) + " " + kind.unit : kind.fiat(value,rate: rate) ?? ""
        swap.setTitle(converted + " ⇅", for: .normal)
        available.text = balances[kind].map { "Баланс  " + kind.format($0) + " " + kind.unit } ?? "Баланс пока недоступен"
        if let balance = balances[kind], value > balance { available.text = "Недостаточно средств" }
        if (note.text ?? "").utf16.count > sgMaxMoneyComment { available.text = "Максимум 256 символов" }
        send.setImage(busy ? UIImage(systemName: "clock") : nil, for: .normal)
        send.backgroundColor = kind.tint
        send.tintColor = kind == .gram ? .white : .black
        send.setTitle(busy ? "Отправляем…" : "Отправить " + (value > 0 ? kind.format(value) + " " : "") + kind.unit, for: .normal)
        send.isEnabled = !busy && payment != nil
        send.alpha = send.isEnabled || busy ? 1 : 0.45
        isModalInPresentation = busy
        for v in [amount as UIControl,note,tabs,swap] { v.isEnabled = !busy }
    }
    @objc private func confirm() {
        guard !busy, let draft = payment else { return }
        done()
        let title = "Отправить " + kind.format(draft.amount) + " " + kind.unit + "?"
        let alert = UIAlertController(title: title,message: [receiver.text,detail.text,draft.comment].compactMap { $0 }.joined(separator: "\n"),preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Отмена",style: .cancel))
        alert.addAction(UIAlertAction(title: "Отправить",style: .default) { [weak self] _ in self?.submit(draft) })
        present(alert,animated: true)
    }
    private func submit(_ draft: XGPayment) {
        guard !busy, draft == payment else { return }
        let key = keys[draft] ?? UUID().uuidString
        keys[draft] = key
        let request: Signal<SGMoneySendResult, SGMoneyError>
        if let address, !draft.stars && XGPayment.address(address) {
            request = sgMoneySendGramToAddress(account: context.account, address: address, amount: draft.amount, comment: draft.comment, requestKey: key)
        } else if let peer, peer.id != context.account.peerId, case let .user(user) = peer, user.botInfo == nil {
            if draft.stars {
                request = sgMoneySendStars(account: context.account, peerId: peer.id, amount: draft.amount, comment: draft.comment, requestKey: key)
            } else {
                request = sgMoneySendGram(account: context.account, peerId: peer.id, amount: draft.amount, comment: draft.comment, requestKey: key)
            }
        } else { return }
        busy = true
        update()
        operation.set((request |> timeout(30,queue: Queue.concurrentDefaultQueue(),alternate: .fail(.parse)) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            self.send.setImage(nil, for: .normal)
            if self.embedded, !result.replayed, let window = self.icon.window, let image = self.icon.image, let peer = self.peer {
                let account = self.context.account
                let operation = xgFlightID(sender: account.peerId.id._internalGetInt64Value(), key: key, stars: draft.stars)
                let origin = self.icon.convert(CGPoint(x: self.icon.bounds.midX, y: self.icon.bounds.midY), to: window)
                XGTransferFlight.send(key: .init(account: account, peer: peer.id.id._internalGetInt64Value(), operation: operation), image: image, origin: origin, window: window)
            }
            self.context.starsContext?.load(force: true)
            self.context.tonContext?.load(force: true)
            self.send.setTitle("Отправлено",for: .normal)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            UIView.animate(withDuration: self.embedded || UIAccessibility.isReduceMotionEnabled ? 0 : 0.35, animations: {
                self.icon.transform = CGAffineTransform(translationX: 0, y: -56).scaledBy(x: 1.5,y: 1.5)
                self.icon.alpha = 0
            }, completion: { _ in
                self.isModalInPresentation = false
                if self.embedded { self.sent?() } else { self.dismiss(completion: self.sent) }
            })
        }, error: { [weak self] error in
            guard let self else { return }
            self.busy = false
            self.update()
            if error.code.hasPrefix("SESSION_TOO_FRESH"), !xgShowFreshWarning(account: self.context.account.peerId, popup: false) { return }
            self.xgMessage(error == .parse ? "Статус неизвестен. Проверьте историю. Повтор в этой форме использует тот же номер операции." : sgMoneyErrorText(error,russian: true))
        }))
    }
}
