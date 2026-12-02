import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import AccountContext
import PresentationDataUtils
import EmojiStatusComponent
import EmojiStatusSelectionComponent
import EntityKeyboard

public func sgOpenBadge(context: AccountContext, peerId: EnginePeer.Id) {
    guard let badge = sgBadgeProfile(peerId) else { return }
    context.sharedContext.presentGlobalController(SGBadgeController(context: context, peerId: peerId, badge: badge), nil)
}

private final class SGBadgeController: ViewController {
    private let context: AccountContext
    private let badge: SGBadgeProfile
    private let isOwner: Bool
    private let ru: Bool
    private var documentId: Int64
    private let emoji = ComponentView<Empty>()
    private let gradient = CAGradientLayer()
    private let emojiButton = UIButton(type: .custom)
    private let caption = UITextField()
    private let submit = UIButton(type: .system)
    private let request = MetaDisposable()
    private var busy = false

    init(context: AccountContext, peerId: EnginePeer.Id, badge: SGBadgeProfile) {
        self.context = context
        self.badge = badge
        self.isOwner = peerId == context.account.peerId
        self.ru = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode.hasPrefix("ru")
        self.documentId = badge.documentId
        super.init(navigationBarPresentationData: nil)
    }

    required init(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.request.dispose()
    }

    private func tr(_ russian: String, _ english: String) -> String {
        return self.ru ? russian : english
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let background = UIColor(red: 0.06, green: 0.03, blue: 0.06, alpha: 1.0)
        self.view.backgroundColor = background
        self.gradient.colors = [UIColor(red: 0.48, green: 0.09, blue: 0.20, alpha: 1.0).cgColor, background.cgColor]
        self.gradient.startPoint = CGPoint(x: 0.2, y: 0.0)
        self.gradient.endPoint = CGPoint(x: 0.8, y: 0.72)
        self.view.layer.insertSublayer(self.gradient, at: 0)

        let scroll = UIScrollView()
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(scroll)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        let close = self.button(self.tr("Закрыть", "Close"), action: #selector(self.closePressed))
        let title = UILabel()
        title.text = self.badge.number.map { self.tr("Бейдж #\($0)", "Badge #\($0)") } ?? self.tr("Бейдж StaticGram", "StaticGram Badge")
        title.textColor = .white
        title.font = .preferredFont(forTextStyle: .largeTitle)
        title.textAlignment = .center
        title.adjustsFontForContentSizeCategory = true
        stack.addArrangedSubview(close)
        stack.addArrangedSubview(title)

        self.emojiButton.heightAnchor.constraint(equalToConstant: 146).isActive = true
        self.emojiButton.accessibilityLabel = self.tr("Эмодзи бейджа", "Badge Emoji")
        self.emojiButton.addTarget(self, action: #selector(self.chooseEmoji), for: .touchUpInside)
        self.emojiButton.isEnabled = self.isOwner && self.badge.canChange
        stack.addArrangedSubview(self.emojiButton)
        self.updateEmoji()

        self.caption.text = self.badge.text
        self.caption.textColor = .white
        self.caption.font = .preferredFont(forTextStyle: .body)
        self.caption.textAlignment = .center
        self.caption.placeholder = self.tr("Подпись бейджа", "Badge Caption")
        self.caption.backgroundColor = UIColor.white.withAlphaComponent(0.10)
        self.caption.layer.cornerRadius = 16
        self.caption.keyboardAppearance = .dark
        self.caption.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        if self.isOwner && self.badge.canChange {
            stack.addArrangedSubview(self.caption)
            stack.addArrangedSubview(self.button(self.tr("Выбрать эмодзи", "Choose Emoji"), action: #selector(self.chooseEmoji)))
            if self.defaultDocumentId != nil {
                stack.addArrangedSubview(self.button(self.tr("Сбросить", "Reset"), action: #selector(self.resetDraft)))
            }
            self.configure(self.submit, title: self.tr("Применить", "Apply"), action: #selector(self.savePressed))
            self.submit.backgroundColor = .white
            self.submit.setTitleColor(.black, for: .normal)
            stack.addArrangedSubview(self.submit)
        } else if !self.badge.text.isEmpty {
            let text = UILabel()
            text.text = self.badge.text
            text.textAlignment = .center
            text.textColor = .white
            text.font = .preferredFont(forTextStyle: .body)
            text.numberOfLines = 0
            stack.addArrangedSubview(text)
        }
        if self.isOwner {
            stack.addArrangedSubview(self.button(self.tr("Передать бейдж", "Transfer Badge"), action: #selector(self.transferPressed)))
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48)
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        self.gradient.frame = self.view.bounds
        self.emoji.view?.center = CGPoint(x: self.emojiButton.bounds.midX, y: self.emojiButton.bounds.midY)
    }

    private func updateEmoji() {
        let size = CGSize(width: 108, height: 108)
        let _ = self.emoji.update(transition: .immediate, component: AnyComponent(EmojiStatusComponent(
            context: self.context,
            animationCache: self.context.animationCache,
            animationRenderer: self.context.animationRenderer,
            content: .animation(content: .customEmoji(fileId: self.documentId), size: size, placeholderColor: UIColor.white.withAlphaComponent(0.15), themeColor: .white, loopMode: .forever),
            size: size,
            isVisibleForAnimations: true,
            useSharedAnimation: true,
            action: nil
        )), environment: {}, containerSize: size)
        if let view = self.emoji.view {
            view.isUserInteractionEnabled = false
            view.bounds = CGRect(origin: .zero, size: size)
            view.center = CGPoint(x: self.emojiButton.bounds.midX, y: self.emojiButton.bounds.midY)
            if view.superview !== self.emojiButton {
                self.emojiButton.addSubview(view)
            }
        }
        self.view.setNeedsLayout()
    }

    private func button(_ title: String, action: Selector) -> UIButton {
        let button = UIButton(type: .system)
        self.configure(button, title: title, action: action)
        return button
    }

    private func configure(_ button: UIButton, title: String, action: Selector) {
        button.setTitle(title, for: .normal)
        button.tintColor = .white
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        button.backgroundColor = UIColor.white.withAlphaComponent(0.10)
        button.layer.cornerRadius = 26
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private var defaultDocumentId: Int64? {
        return (self.context.getAppConfigValue("sg_badges_default_document_id") as? String).flatMap { Int64($0) }
    }

    @objc private func closePressed() {
        self.dismiss()
    }

    @objc private func resetDraft() {
        guard let id = self.defaultDocumentId else { return }
        self.documentId = id
        self.caption.text = ""
        self.updateEmoji()
    }

    @objc private func chooseEmoji() {
        guard !self.busy else { return }
        self.view.endEditing(true)
        let context = self.context
        let fileId = self.documentId
        let picker = EmojiStatusSelectionController(context: context, mode: .backgroundSelection(completion: { [weak self] file in
            guard let self, let file, file.fileId.id != 0 else { return }
            self.documentId = file.fileId.id
            self.updateEmoji()
        }), sourceView: self.emojiButton, emojiContent: EmojiPagerContentComponent.emojiInputData(
            context: context,
            animationCache: context.animationCache,
            animationRenderer: context.animationRenderer,
            isStandalone: false,
            subject: .status,
            hasTrending: false,
            topReactionItems: [],
            areUnicodeEmojiEnabled: false,
            areCustomEmojiEnabled: true,
            chatPeerId: context.account.peerId,
            selectedItems: [EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)],
            topStatusTitle: self.tr("Эмодзи бейджа", "Badge Emoji")
        ), currentSelection: fileId, destinationItemView: { [weak self] in self?.emoji.view })
        self.present(picker, in: .window(.root))
    }

    @objc private func savePressed() {
        let text = (self.caption.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.unicodeScalars.count <= 70, text.rangeOfCharacter(from: .newlines) == nil else {
            self.showError(self.tr("Введите до 70 символов в одну строку.", "Enter up to 70 characters on one line."))
            return
        }
        self.run("badge \(self.documentId) \(text)") { [weak self] result in
            if result == "ok" {
                self?.dismiss()
            }
        }
    }

    @objc private func transferPressed() {
        let strings = self.context.sharedContext.currentPresentationData.with { $0 }.strings
        let controller = textAlertController(context: self.context, title: self.tr("Передать бейдж", "Transfer Badge"), text: self.tr("Поделитесь ссылкой только с получателем. Бейдж получит тот, кто первым примет передачу.", "Share the link only with the recipient. The first person to claim it receives the badge."), actions: [
            TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: self.tr("Создать ссылку", "Create Link"), action: { [weak self] in
                self?.run("transfer_init") { [weak self] response in
                    guard let self, response.hasPrefix("token:") else {
                        self?.showError(response)
                        return
                    }
                    let token = response.dropFirst("token:".count)
                    guard !token.isEmpty, token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
                          let url = URL(string: "https://staticgram.top/StaticBadgesBot?start=claim_\(token)") else { return }
                    let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    share.popoverPresentationController?.sourceView = self.view
                    share.popoverPresentationController?.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
                    self.present(share, animated: true)
                }
            })
        ])
        self.present(controller, in: .window(.root))
    }

    private func run(_ query: String, completed: @escaping (String) -> Void) {
        guard !self.busy else { return }
        self.busy = true
        self.submit.isEnabled = false
        self.request.set((sgAppearanceCommand(engine: self.context.engine, accountPeerId: self.context.account.peerId, query: query)
        |> deliverOnMainQueue).start(next: { [weak self] reply in
            self?.busy = false
            self?.submit.isEnabled = true
            completed(reply)
        }, error: { [weak self] error in
            guard let self else { return }
            self.busy = false
            self.submit.isEnabled = true
            switch error {
            case .unavailable: self.showError(self.tr("Сервис бейджей недоступен.", "Badge service unavailable."))
            case let .rejected(message): self.showError(message)
            }
        }))
    }

    private func showError(_ text: String) {
        let strings = self.context.sharedContext.currentPresentationData.with { $0 }.strings
        self.present(textAlertController(context: self.context, title: nil, text: text, actions: [
            TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})
        ]), in: .window(.root))
    }
}
