import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import AccountContext
import EmojiStatusComponent
import EmojiStatusSelectionComponent
import EntityKeyboard

final class SGCardsController: ViewController {
    private let owner: EnginePeer
    var saved: ((SGWalletCard) -> Void)?
    private let pickerData = Promise<StickerPickerInput>()
    private let front = UIButton(type: .system)
    private let context: AccountContext
    private let peerId: EnginePeer.Id
    private let ru: Bool
    private let request = MetaDisposable()
    private var data: SGWalletCards?
    private var item: SGWalletCard?
    private var kind = SGWalletCardKind.gram
    private var busy = true
    private var selectedSticker: Int?
    private var stickerViews: [ComponentView<Empty>] = []
    private lazy var ownGifts = ProfileGiftsContext(account: self.context.account, peerId: self.context.account.peerId)
    private let giftsRequest = MetaDisposable()

    private lazy var stage = XGCardFace(context: self.context)
    private let available = UILabel()
    private let actions = UIStackView()
    private let background = UIButton(type: .system)
    private let sticker = UIButton(type: .system)
    private let save = UIButton(type: .system)
    private let drop = UIButton(type: .system)

    init(context: AccountContext, owner: EnginePeer, kind: SGWalletCardKind) {
        self.owner = owner
        self.peerId = owner.id
        self.kind = kind
        self.context = context
        self.ru = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode.hasPrefix("ru")
        super.init(navigationBarPresentationData: nil)
    }

    required init(coder: NSCoder) { preconditionFailure() }

    deinit {
        self.request.dispose()
        self.giftsRequest.dispose()
    }

    private func tr(_ russian: String, _ english: String) -> String {
        return self.ru ? russian : english
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = UIColor(white: 0.045, alpha: 1)
        let title = UILabel()
        title.text = self.tr("Карточки балансов", "Balance Cards")
        title.font = .preferredFont(forTextStyle: .title1)
        title.textAlignment = .center
        title.textColor = .white
        let close = UIButton(type: .system)
        self.setup(close, self.tr("Закрыть", "Close"), #selector(self.close))

        let tabs = UISegmentedControl(items: ["GRAM", self.tr("Звёзды", "Stars")])
        tabs.selectedSegmentIndex = Int(self.kind.rawValue)
        tabs.selectedSegmentTintColor = UIColor(white: 0.28, alpha: 1)
        tabs.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .normal)
        tabs.addTarget(self, action: #selector(self.switchCard(_:)), for: .valueChanged)

        self.stage.heightAnchor.constraint(equalTo: self.stage.widthAnchor, multiplier: 0.608).isActive = true
        self.stage.decoration.isUserInteractionEnabled = true
        self.available.font = .preferredFont(forTextStyle: .subheadline)
        self.available.textColor = UIColor.white.withAlphaComponent(0.73)
        self.available.textAlignment = .center

        self.setup(self.background, self.tr("Фон из подарка", "Gift Background"), #selector(self.pickBackground))
        self.setup(self.sticker, self.tr("Добавить стикер", "Add Sticker"), #selector(self.pickSticker))
        self.setup(self.front, self.tr("На передний план", "Bring to Front"), #selector(self.raiseSticker))
        self.setup(self.drop, self.tr("Удалить выбранный стикер", "Remove Selected Sticker"), #selector(self.removeSticker))
        self.setup(self.save, self.tr("Применить", "Apply"), #selector(self.apply))
        self.save.backgroundColor = .white
        self.save.tintColor = .black
        self.actions.axis = .vertical
        self.actions.spacing = 10
        for button in [self.background, self.sticker, self.front, self.drop, self.save] { self.actions.addArrangedSubview(button) }

        let scroll = UIScrollView()
        let stack = UIStackView(arrangedSubviews: [close, title, tabs, self.stage, self.available, self.actions])
        stack.axis = .vertical
        stack.spacing = 16
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -12),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor)
        ])

        self.showCard()
        self.request.set((sgGetWalletCards(account: self.context.account, peerId: self.peerId)
        |> deliverOnMainQueue).start(next: { [weak self] data in
            self?.data = data
            self?.busy = false
            self?.showCard()
        }, error: { [weak self] _ in
            guard let self else { return }
            self.busy = false
            self.showCard()
            self.alert(self.tr("Не удалось загрузить карточки.", "Could not load balance cards."))
        }))
    }

    private func setup(_ button: UIButton, _ text: String, _ selector: Selector) {
        button.setTitle(text, for: .normal)
        button.tintColor = .white
        button.backgroundColor = UIColor.white.withAlphaComponent(0.1)
        button.layer.cornerRadius = 24
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        button.addTarget(self, action: selector, for: .touchUpInside)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        self.layoutStickers()
    }

    private func showCard() {
        self.selectedSticker = nil
        self.item = self.data?.cards.first(where: { $0.kind == self.kind })
        self.refresh()
    }

    private func refresh() {
        if let item = self.item { self.stage.render(item, peer: self.owner, editing: true) }
        self.stage.isHidden = self.item == nil
        self.available.text = (self.kind == .stars ? self.data?.availableStars : nil).map { self.tr("Доступно для перевода: \($0) ★", "Available to send: \($0) ★") }
        self.available.isHidden = self.available.text == nil
        let editing = self.peerId == self.context.account.peerId && self.data?.purchased == true && self.item != nil
        self.actions.isHidden = !editing
        self.background.isEnabled = !self.busy
        self.sticker.isEnabled = !self.busy && (self.item?.stickers.count ?? 0) < 12
        self.drop.isEnabled = !self.busy && self.selectedSticker != nil
        self.front.isEnabled = self.drop.isEnabled
        self.save.isEnabled = !self.busy && self.item != self.data?.cards.first(where: { $0.kind == self.kind })
        self.drawStickers()
    }

    @objc private func raiseSticker() {
        guard let index = self.selectedSticker, var card = self.item, card.stickers.indices.contains(index) else { return }
        let sticker = card.stickers.remove(at: index)
        card.stickers.append(sticker)
        self.item = card
        self.selectedSticker = card.stickers.count - 1
        self.refresh()
    }

    private func drawStickers() {
        for view in self.stickerViews {
            view.view?.removeFromSuperview()
        }
        self.stickerViews = []
        guard let item = self.item else { return }
        let canEdit = !self.busy && self.peerId == self.context.account.peerId && self.data?.purchased == true
        for (index, sticker) in item.stickers.enumerated() {
            let file: TelegramMediaFile?
            switch sticker.media {
            case let .document(document): file = document
            case let .gift(gift):
                file = gift.attributes.compactMap { attribute -> TelegramMediaFile? in
                    if case let .model(_, file, _, _) = attribute { return file }
                    return nil
                }.first
            }
            let component = ComponentView<Empty>()
            self.stickerViews.append(component)
            guard let file else { continue }
            let size = CGSize(width: 128, height: 128)
            let _ = component.update(transition: .immediate, component: AnyComponent(EmojiStatusComponent(
                context: self.context,
                animationCache: self.context.animationCache,
                animationRenderer: self.context.animationRenderer,
                content: .animation(content: .file(file: file), size: size, placeholderColor: UIColor.white.withAlphaComponent(0.1), themeColor: .white, loopMode: .forever),
                size: size, isVisibleForAnimations: true, useSharedAnimation: true, action: nil
            )), environment: {}, containerSize: size)
            if let view = component.view {
                self.stage.decoration.addSubview(view)
                view.isUserInteractionEnabled = canEdit
                view.tag = index
                if canEdit {
                    view.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(self.moveSticker(_:))))
                    view.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(self.scaleSticker(_:))))
                    view.addGestureRecognizer(UIRotationGestureRecognizer(target: self, action: #selector(self.rotateSticker(_:))))
                    view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.selectSticker(_:))))
                }
            }
        }
        self.layoutStickers()
    }

    private func layoutStickers() {
        guard let item = self.item else { return }
        for (index, sticker) in item.stickers.enumerated() {
            guard index < self.stickerViews.count, let view = self.stickerViews[index].view else { continue }
            let side = self.stage.bounds.width * sticker.scale
            view.bounds = CGRect(x: 0, y: 0, width: 128, height: 128)
            view.center = CGPoint(x: self.stage.bounds.width * sticker.x, y: self.stage.bounds.height * sticker.y)
            view.transform = CGAffineTransform(rotationAngle: sticker.rotation * .pi / 180).scaledBy(x: side / 128, y: side / 128)
            view.layer.borderColor = UIColor.white.cgColor
            view.layer.borderWidth = index == self.selectedSticker ? 2 : 0
        }
    }

    @objc private func close() {
        guard !self.busy else { return }
        guard self.item != self.data?.cards.first(where: { $0.kind == self.kind }) else { self.dismiss(); return }
        let alert = UIAlertController(title: tr("Сбросить изменения?", "Discard changes?"), message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: tr("Сбросить", "Discard"), style: .destructive) { [weak self] _ in self?.dismiss() })
        alert.addAction(UIAlertAction(title: tr("Отмена", "Cancel"), style: .cancel))
        self.present(alert, animated: true)
    }

    @objc private func switchCard(_ tabs: UISegmentedControl) {
        if let item = self.item, item != self.data?.cards.first(where: { $0.kind == self.kind }) {
            tabs.selectedSegmentIndex = Int(self.kind.rawValue)
            self.alert(self.tr("Сохрани изменения перед сменой карточки.", "Save changes before switching cards."))
            return
        }
        self.kind = tabs.selectedSegmentIndex == 1 ? .stars : .gram
        self.showCard()
    }

    @objc private func moveSticker(_ gesture: UIPanGestureRecognizer) {
        guard let index = gesture.view?.tag, let stickers = self.item?.stickers, stickers.indices.contains(index) else { return }
        let delta = gesture.translation(in: self.stage)
        self.item?.stickers[index].x = min(1, max(0, stickers[index].x + delta.x / max(1, self.stage.bounds.width)))
        self.item?.stickers[index].y = min(1, max(0, stickers[index].y + delta.y / max(1, self.stage.bounds.height)))
        gesture.setTranslation(.zero, in: self.stage)
        self.selectSticker(gesture)
        let discard = self.drop.bounds.insetBy(dx: -8, dy: -10).contains(gesture.location(in: self.drop))
        self.drop.backgroundColor = discard ? .systemRed : UIColor.white.withAlphaComponent(0.1)
        if discard && gesture.state == .ended { self.removeSticker() }
    }

    @objc private func scaleSticker(_ gesture: UIPinchGestureRecognizer) {
        guard let index = gesture.view?.tag, let stickers = self.item?.stickers, stickers.indices.contains(index) else { return }
        self.item?.stickers[index].scale = min(0.6, max(0.05, stickers[index].scale * gesture.scale))
        gesture.scale = 1
        self.selectSticker(gesture)
    }

    @objc private func rotateSticker(_ gesture: UIRotationGestureRecognizer) {
        guard let index = gesture.view?.tag, let stickers = self.item?.stickers, stickers.indices.contains(index) else { return }
        self.item?.stickers[index].rotation = min(180, max(-180, stickers[index].rotation + gesture.rotation * 180 / .pi))
        gesture.rotation = 0
        self.selectSticker(gesture)
    }

    @objc private func selectSticker(_ gesture: UIGestureRecognizer) {
        self.selectedSticker = gesture.view?.tag
        self.drop.isEnabled = self.selectedSticker != nil && !self.busy
        self.front.isEnabled = self.drop.isEnabled
        self.save.isEnabled = !self.busy && self.item != self.data?.cards.first(where: { $0.kind == self.kind })
        self.layoutStickers()
    }

    @objc private func removeSticker() {
        guard let index = self.selectedSticker else { return }
        self.item?.stickers.remove(at: index)
        self.selectedSticker = nil
        self.refresh()
    }

    @objc private func pickBackground() { self.pickGift(asBackground: true) }

    @objc private func pickSticker() {
        let picker = UIAlertController(title: self.tr("Добавить стикер", "Add Sticker"), message: nil, preferredStyle: .alert)
        picker.addAction(UIAlertAction(title: self.tr("Коллекционный подарок", "Collectible Gift"), style: .default, handler: { [weak self] _ in self?.pickGift(asBackground: false) }))
        picker.addAction(UIAlertAction(title: self.tr("Стикеры", "Stickers"), style: .default) { [weak self] _ in self?.pickPackSticker() })
        picker.addAction(UIAlertAction(title: self.tr("Эмодзи", "Emoji"), style: .default, handler: { [weak self] _ in self?.pickEmoji() }))
        picker.addAction(UIAlertAction(title: self.tr("Отмена", "Cancel"), style: .cancel))
        self.present(picker, animated: true)
    }

    private func pickGift(asBackground: Bool, after previousCount: Int? = nil) {
        self.giftsRequest.set((self.ownGifts.state
        |> filter { state in
            if case let .ready(canLoadMore, _) = state.dataState {
                return previousCount.map { state.gifts.count > $0 || !canLoadMore } ?? true
            }
            return false
        }
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else { return }
            let picker = UIAlertController(title: self.tr("Коллекционные подарки", "Collectible Gifts"), message: nil, preferredStyle: .actionSheet)
            for entry in state.gifts {
                guard case let .unique(gift) = entry.gift else { continue }
                picker.addAction(UIAlertAction(title: "\(gift.title) #\(gift.number)", style: .default) { [weak self] _ in
                    if asBackground { self?.item?.background = gift }
                    else { self?.item?.stickers.append(SGWalletCardSticker(media: .gift(gift))) }
                    self?.refresh()
                })
            }
            if asBackground {
                picker.addAction(UIAlertAction(title: self.tr("Стандартный фон", "Default Background"), style: .default) { [weak self] _ in
                    self?.item?.background = nil
                    self?.refresh()
                })
            }
            if case .ready(true, _) = state.dataState {
                picker.addAction(UIAlertAction(title: self.tr("Загрузить ещё", "Load More"), style: .default) { [weak self] _ in
                    guard let self else { return }
                    self.pickGift(asBackground: asBackground, after: state.gifts.count)
                    self.ownGifts.loadMore()
                })
            }
            picker.addAction(UIAlertAction(title: self.tr("Отмена", "Cancel"), style: .cancel))
            picker.popoverPresentationController?.sourceView = asBackground ? self.background : self.sticker
            self.present(picker, animated: true)
        }))
    }

    private func pickPackSticker() {
        let stickerItems = EmojiPagerContentComponent.stickerInputData(
            context: self.context,
            animationCache: self.context.animationCache,
            animationRenderer: self.context.animationRenderer,
            stickerNamespaces: [Namespaces.ItemCollection.CloudStickerPacks],
            stickerOrderedItemListCollectionIds: [Namespaces.OrderedItemList.CloudSavedStickers, Namespaces.OrderedItemList.CloudRecentStickers, Namespaces.OrderedItemList.CloudAllPremiumStickers],
            chatPeerId: self.context.account.peerId,
            hasSearch: true,
            hasTrending: false,
            forceHasPremium: true
        )

        let signal = stickerItems
        |> deliverOnMainQueue
        |> map { stickers -> StickerPickerInput in
            return StickerPickerInputData(emoji: nil, stickers: stickers, gifs: nil)
        }

        self.pickerData.set(signal)
        let picker = self.context.sharedContext.makeStickerPickerScreen(context: self.context, inputData: self.pickerData, completion: { [weak self] file in
            guard let self, (self.item?.stickers.count ?? 12) < 12 else { return }
            self.item?.stickers.append(SGWalletCardSticker(media: .document(file.media)))
            self.refresh()
        })
        self.present(picker, in: .window(.root))
    }

    private func pickEmoji() {
        let context = self.context
        let picker = EmojiStatusSelectionController(context: context, mode: .backgroundSelection(completion: { [weak self] file in
            guard let self, let file else { return }
            self.item?.stickers.append(SGWalletCardSticker(media: .document(file)))
            self.refresh()
        }), sourceView: self.sticker, emojiContent: EmojiPagerContentComponent.emojiInputData(
            context: context, animationCache: context.animationCache, animationRenderer: context.animationRenderer,
            isStandalone: false, subject: .status, hasTrending: false, topReactionItems: [], areUnicodeEmojiEnabled: false,
            areCustomEmojiEnabled: true, chatPeerId: context.account.peerId, selectedItems: [], topStatusTitle: self.tr("Эмодзи", "Emoji")
        ), currentSelection: nil, destinationItemView: { nil })
        self.present(picker, in: .window(.root))
    }

    @objc private func apply() {
        guard let item = self.item, !self.busy else { return }
        self.busy = true
        self.refresh()
        self.request.set((sgSaveWalletCard(account: self.context.account, card: item)
        |> deliverOnMainQueue).start(next: { [weak self] card in
            guard let self, let data = self.data else { return }
            self.saved?(card)
            self.data = SGWalletCards(purchased: data.purchased, cards: data.cards.map { $0.kind == card.kind ? card : $0 }, availableStars: data.availableStars)
            self.busy = false
            self.showCard()
        }, error: { [weak self] error in
            self?.busy = false
            self?.refresh()
            self?.alert(error.code)
        }))
    }

    private func alert(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        self.present(alert, animated: true)
    }
}
