import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import TelegramUIPreferences
import AccountContext
import AvatarNode
import EmojiStatusComponent
import PeerInfoPanes

public func staticGramSettingsController(context: AccountContext) -> ViewController {
    return SGAppearanceController(context: context)
}

private final class SGAppearanceController: ViewController {
    private let context: AccountContext
    private let ru: Bool
    private let hero = UIView()
    private let aura = CAGradientLayer()
    private let banner = SGProfileBannerView(frame: .zero)
    private let avatar = AvatarNode(font: avatarPlaceholderFont(size: 42))
    private let badgeView = ComponentView<Empty>()
    private let name = UILabel()
    private let identity = UIStackView()
    private let badgeButton = UIButton(type: .custom)
    private let editBadge = UIButton(type: .system)
    private let editBanner = UIButton(type: .system)
    private let profileSwitch = UISwitch()
    private let updates = DisposableSet()

    private lazy var preview = SGAvatarFramePreview(avatar: self.avatar.view)

    init(context: AccountContext) {
        self.context = context
        self.ru = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode.hasPrefix("ru")
        super.init(navigationBarPresentationData: nil)
    }

    required init(coder: NSCoder) { preconditionFailure() }
    deinit { self.updates.dispose() }

    private func tr(_ russian: String, _ english: String) -> String { return self.ru ? russian : english }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = UIColor(red: 0.045, green: 0.025, blue: 0.05, alpha: 1.0)
        let header = UILabel()
        header.text = "StaticGram"
        header.textAlignment = .center
        header.textColor = .white
        header.font = .preferredFont(forTextStyle: .title2)
        header.adjustsFontForContentSizeCategory = true
        let back = UIButton(type: .system)
        back.setImage(UIImage(systemName: "chevron.backward"), for: .normal)
        back.tintColor = .white
        back.backgroundColor = UIColor.white.withAlphaComponent(0.10)
        back.layer.cornerRadius = 22
        back.accessibilityLabel = self.tr("Назад", "Back")
        back.addTarget(self, action: #selector(self.close), for: .touchUpInside)
        let titleRow = UIView()
        for view in [back, header] {
            view.translatesAutoresizingMaskIntoConstraints = false
            titleRow.addSubview(view)
        }
        NSLayoutConstraint.activate([
            titleRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            back.leadingAnchor.constraint(equalTo: titleRow.leadingAnchor),
            back.centerYAnchor.constraint(equalTo: titleRow.centerYAnchor),
            back.widthAnchor.constraint(equalToConstant: 44),
            back.heightAnchor.constraint(equalToConstant: 44),
            header.centerXAnchor.constraint(equalTo: titleRow.centerXAnchor),
            header.centerYAnchor.constraint(equalTo: titleRow.centerYAnchor)
        ])

        self.hero.clipsToBounds = true
        self.hero.layer.cornerRadius = 36
        self.hero.backgroundColor = UIColor(red: 0.14, green: 0.03, blue: 0.10, alpha: 1)
        self.aura.type = .radial
        self.aura.startPoint = CGPoint(x: 0.53, y: 0.27)
        self.aura.endPoint = CGPoint(x: 1.0, y: 0.83)
        self.aura.colors = [
            UIColor(red: 0.68, green: 0.17, blue: 0.29, alpha: 1).cgColor,
            UIColor(red: 0.22, green: 0.05, blue: 0.18, alpha: 1).cgColor,
            UIColor(red: 0.08, green: 0.03, blue: 0.09, alpha: 1).cgColor
        ]
        self.hero.layer.addSublayer(self.aura)
        self.hero.addSubview(self.banner)
        self.hero.addSubview(self.preview)
        self.name.textColor = .white
        self.name.textAlignment = .center
        self.name.font = .preferredFont(forTextStyle: .title2)
        self.name.adjustsFontForContentSizeCategory = true
        self.name.adjustsFontSizeToFitWidth = true
        self.badgeButton.addTarget(self, action: #selector(self.openBadge), for: .touchUpInside)
        self.badgeButton.accessibilityLabel = self.tr("Мой бейдж", "My Badge")
        self.identity.axis = .horizontal
        self.identity.alignment = .center
        self.identity.spacing = 4
        self.identity.addArrangedSubview(self.name)
        self.identity.addArrangedSubview(self.badgeButton)
        self.hero.addSubview(self.identity)
        self.identity.translatesAutoresizingMaskIntoConstraints = false
        let badgeWidth = self.badgeButton.widthAnchor.constraint(equalToConstant: 44)
        badgeWidth.priority = .defaultHigh
        badgeWidth.isActive = true
        self.badgeButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        let aspect = self.hero.heightAnchor.constraint(equalTo: self.hero.widthAnchor, multiplier: 0.76)
        aspect.priority = .defaultHigh
        NSLayoutConstraint.activate([
            self.hero.heightAnchor.constraint(greaterThanOrEqualToConstant: 240),
            self.hero.heightAnchor.constraint(lessThanOrEqualToConstant: 380),
            aspect,
            self.identity.centerXAnchor.constraint(equalTo: self.hero.centerXAnchor),
            self.identity.leadingAnchor.constraint(greaterThanOrEqualTo: self.hero.leadingAnchor, constant: 18),
            self.identity.trailingAnchor.constraint(lessThanOrEqualTo: self.hero.trailingAnchor, constant: -18),
            self.identity.bottomAnchor.constraint(equalTo: self.hero.bottomAnchor, constant: -18)
        ])

        self.setup(self.editBadge, title: self.tr("Мой бейдж", "My Badge"), icon: "sparkle", action: #selector(self.openBadge))
        self.setup(self.editBanner, title: self.tr("Изменить баннер", "Edit Banner"), icon: "photo.on.rectangle", action: #selector(self.openBanner))
        let frame = UIButton(type: .system)
        self.setup(frame, title: self.tr("Выбрать рамку", "Choose Frame"), icon: "circle.hexagongrid", action: #selector(self.openFrames))
        let money = UIButton(type: .system)
        self.setup(money, title: self.tr("Карточки балансов", "Balance Cards"), icon: "creditcard", action: #selector(self.openCards))
        let parameters = UIButton(type: .system)
        self.setup(parameters, title: self.tr("Параметры и диагностика", "Preferences and Diagnostics"), icon: "gearshape", action: #selector(self.openPreferences))

        let profileLabel = UILabel()
        profileLabel.text = "Profile v2"
        profileLabel.textColor = .white
        profileLabel.font = .preferredFont(forTextStyle: .headline)
        self.profileSwitch.onTintColor = UIColor(red: 0.75, green: 0.20, blue: 0.34, alpha: 1)
        self.profileSwitch.accessibilityLabel = "Profile v2"
        self.profileSwitch.addTarget(self, action: #selector(self.updateProfileV2), for: .valueChanged)
        let profileRow = UIStackView(arrangedSubviews: [profileLabel, self.profileSwitch])
        profileRow.alignment = .center
        profileRow.isLayoutMarginsRelativeArrangement = true
        profileRow.layoutMargins = UIEdgeInsets(top: 8, left: 18, bottom: 8, right: 14)
        profileRow.backgroundColor = UIColor.white.withAlphaComponent(0.09)
        profileRow.layer.cornerRadius = 24
        profileRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 54).isActive = true

        let scroll = UIScrollView()
        let stack = UIStackView(arrangedSubviews: [titleRow, self.hero, frame, self.editBadge, self.editBanner, money, profileRow, parameters])
        stack.axis = .vertical
        stack.spacing = 10
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        ])

        let account = self.context.account
        self.updates.add((self.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId))
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else { return }
            self.name.text = peer?.debugDisplayTitle ?? "StaticGram"
            self.avatar.setPeer(context: self.context, theme: self.context.sharedContext.currentPresentationData.with { $0 }.theme, peer: peer, displayDimensions: CGSize(width: 192, height: 192))
        }))
        self.updates.add((self.context.sharedContext.accountManager.sharedData(keys: Set([ApplicationSpecificSharedDataKeys.experimentalUISettings]))
        |> deliverOnMainQueue).start(next: { [weak self] view in
            let settings = view.entries[ApplicationSpecificSharedDataKeys.experimentalUISettings]?.get(ExperimentalUISettings.self) ?? .defaultSettings
            self?.profileSwitch.setOn(settings.profileV2, animated: false)
        }))
        for event in [sgBadgesDidUpdateNotification, sgSettingsDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(self.refresh), name: event, object: nil)
        }
        self.refresh()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        self.aura.frame = self.hero.bounds
        self.banner.frame = self.hero.bounds
        let side = min(self.hero.bounds.width * 0.52, self.hero.bounds.height * 0.67)
        self.preview.frame = CGRect(x: (self.hero.bounds.width - side) / 2, y: self.hero.bounds.height * 0.10, width: side, height: side)
        self.badgeView.view?.center = CGPoint(x: self.badgeButton.bounds.midX, y: self.badgeButton.bounds.midY)
    }

    private func setup(_ button: UIButton, title: String, icon: String, action: Selector) {
        var config = UIButton.Configuration.filled()
        config.image = UIImage(systemName: icon)
        config.title = title
        config.imagePadding = 12
        config.baseBackgroundColor = UIColor.white.withAlphaComponent(0.09)
        config.baseForegroundColor = .white
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 13, leading: 18, bottom: 13, trailing: 18)
        button.configuration = config
        button.contentHorizontalAlignment = .leading
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    @objc private func refresh() {
        let peerId = self.context.account.peerId
        self.preview.selection = sgAvatarFrame(peerId)
        self.banner.setBanner(sgProfileBanner(peerId))
        let badge = sgBadgeProfile(peerId)
        self.editBadge.isHidden = badge == nil
        self.editBanner.isHidden = badge == nil
        self.badgeButton.isHidden = badge == nil
        if let badge {
            let size = CGSize(width: 26, height: 26)
            let _ = self.badgeView.update(transition: .immediate, component: AnyComponent(EmojiStatusComponent(
                context: self.context, animationCache: self.context.animationCache, animationRenderer: self.context.animationRenderer,
                content: .animation(content: .customEmoji(fileId: badge.documentId), size: size, placeholderColor: UIColor.white.withAlphaComponent(0.1), themeColor: .white, loopMode: .forever),
                size: size, isVisibleForAnimations: true, useSharedAnimation: true, action: nil
            )), environment: {}, containerSize: size)
            if let view = self.badgeView.view {
                view.isUserInteractionEnabled = false
                view.bounds = CGRect(origin: .zero, size: size)
                if view.superview !== self.badgeButton { self.badgeButton.addSubview(view) }
            }
        }
        self.view.setNeedsLayout()
    }

    @objc private func updateProfileV2() {
        let value = self.profileSwitch.isOn
        let _ = self.context.sharedContext.accountManager.transaction { transaction in
            transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { entry in
                var settings = entry?.get(ExperimentalUISettings.self) ?? .defaultSettings
                settings.profileV2 = value
                return EnginePreferencesEntry(settings)
            })
        }.start()
    }

    @objc private func close() {
        if let navigationController = self.navigationController, navigationController.viewControllers.last === self {
            navigationController.popViewController(animated: true)
        } else {
            self.dismiss()
        }
    }

    @objc private func openFrames() { self.present(sgFrameController(context: self.context), animated: true) }
    @objc private func openBanner() { self.present(sgBannerController(context: self.context), animated: true) }
    @objc private func openBadge() { sgOpenBadge(context: self.context, peerId: self.context.account.peerId) }
    @objc private func openCards() { sgOpenWalletCards(context: self.context, peerId: self.context.account.peerId) }
    @objc private func openPreferences() { self.push(staticGramSettingsListController(context: self.context)) }
}
