import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import AvatarNode

func sgFrameController(context: AccountContext) -> UIViewController {
    return SGFrameController(context: context)
}

private final class SGFrameController: UIViewController {
    private struct Style {
        let id: String
        let name: String
        let russian: String
        let hue: CGFloat
        let options: [(String, [String])]
    }

    private static let styles: [Style] = [
        Style(id: "inferno", name: "Inferno", russian: "Пламя", hue: 0.02, options: [("palette", ["fire", "blue", "green", "purple", "pink"]), ("embers", ["1", "0"])]),
        Style(id: "pixel", name: "Pixel", russian: "Пиксель", hue: 0.56, options: [("palette", ["rainbow", "pastel", "neon", "mono", "gold"]), ("stars", ["1", "0"])]),
        Style(id: "solitaire", name: "Solitaire", russian: "Солитер", hue: 0.11, options: [("metal", ["platinum", "gold", "rose", "black"]), ("gem", ["diamond", "ruby", "emerald", "sapphire", "amethyst", "none"]), ("gempos", ["bottom", "top", "right"])]),
        Style(id: "cosmos", name: "Cosmos", russian: "Космос", hue: 0.73, options: [("palette", ["violet", "blue", "red", "teal", "gold"]), ("planet", ["1", "0"]), ("meteors", ["1", "0"])]),
        Style(id: "frost", name: "Frost", russian: "Иней", hue: 0.52, options: [("palette", ["ice", "snow", "aurora", "rose"]), ("snow", ["1", "0"]), ("cap", ["1", "0"])]),
        Style(id: "neko", name: "Neko", russian: "Нэко", hue: 0.89, options: [("palette", ["pink", "black", "white", "ginger", "lilac"]), ("whiskers", ["1", "0"]), ("paw", ["1", "0"])]),
        Style(id: "angel", name: "Angel", russian: "Ангел", hue: 0.13, options: [("palette", ["gold", "silver", "rose", "sky"]), ("wings", ["1", "0"]), ("sparkle", ["1", "0"])]),
        Style(id: "devil", name: "Devil", russian: "Дьявол", hue: 0.96, options: [("palette", ["red", "purple", "black", "green"]), ("tail", ["1", "0"]), ("pulse", ["1", "0"])]),
        Style(id: "none", name: "No Frame", russian: "Без рамки", hue: 0.93, options: [])
    ]

    private let context: AccountContext
    private let ru: Bool
    private let avatar = AvatarNode(font: avatarPlaceholderFont(size: 44))
    private let gradient = CAGradientLayer()
    private let illustration = UIView()
    private let name = UILabel()
    private let options = UIButton(type: .system)
    private let save = UIButton(type: .system)
    private let selectionRow = UIStackView()
    private let requests = MetaDisposable()
    private var allowed = Set<String>()
    private var settings: [String: [String: String]] = [:]
    private var selectedStyle: String
    private let original: SGAvatarFrame?
    private var busy = true

    private lazy var preview = SGAvatarFramePreview(avatar: self.avatar.view)

    init(context: AccountContext) {
        self.context = context
        self.ru = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode.hasPrefix("ru")
        let current = sgAvatarFrame(context.account.peerId)
        self.original = current
        self.selectedStyle = current?.style ?? "none"
        if let current { self.settings[current.style] = current.params }
        super.init(nibName: nil, bundle: nil)
        self.modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) {
        return nil
    }

    deinit {
        self.requests.dispose()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = UIColor(white: 0.03, alpha: 1)
        self.gradient.startPoint = CGPoint(x: 0.2, y: 0.0)
        self.gradient.endPoint = CGPoint(x: 0.8, y: 0.85)
        self.view.layer.insertSublayer(self.gradient, at: 0)

        let title = UILabel()
        title.text = self.ru ? "Рамка аватара" : "Avatar Frame"
        title.textColor = .white
        title.textAlignment = .center
        title.font = .preferredFont(forTextStyle: .title2)
        title.adjustsFontForContentSizeCategory = true

        let close = self.makeButton(self.ru ? "Закрыть" : "Close")
        close.addTarget(self, action: #selector(self.close), for: .touchUpInside)
        self.name.textColor = .white
        self.name.textAlignment = .center
        self.name.font = .preferredFont(forTextStyle: .largeTitle)
        self.name.adjustsFontForContentSizeCategory = true
        self.illustration.addSubview(self.preview)
        self.illustration.heightAnchor.constraint(equalTo: self.illustration.widthAnchor, multiplier: 0.72).isActive = true
        for direction: UISwipeGestureRecognizer.Direction in [.left, .right] {
            let recognizer = UISwipeGestureRecognizer(target: self, action: #selector(self.swipe(_:)))
            recognizer.direction = direction
            self.illustration.addGestureRecognizer(recognizer)
        }

        let strip = UIScrollView()
        strip.showsHorizontalScrollIndicator = false
        self.selectionRow.spacing = 8
        self.selectionRow.translatesAutoresizingMaskIntoConstraints = false
        strip.addSubview(self.selectionRow)
        NSLayoutConstraint.activate([
            self.selectionRow.topAnchor.constraint(equalTo: strip.contentLayoutGuide.topAnchor),
            self.selectionRow.bottomAnchor.constraint(equalTo: strip.contentLayoutGuide.bottomAnchor),
            self.selectionRow.leadingAnchor.constraint(equalTo: strip.contentLayoutGuide.leadingAnchor),
            self.selectionRow.trailingAnchor.constraint(equalTo: strip.contentLayoutGuide.trailingAnchor),
            self.selectionRow.heightAnchor.constraint(equalTo: strip.frameLayoutGuide.heightAnchor),
            strip.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
        for (index, style) in Self.styles.enumerated() {
            let button = UIButton(type: .system)
            let title = self.ru ? style.russian : style.name
            self.styleButton(button, title: title)
            var configuration = UIButton.Configuration.plain()
            configuration.title = title
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .preferredFont(forTextStyle: .headline)
                return attributes
            }
            button.configuration = configuration
            button.tag = index
            button.addTarget(self, action: #selector(self.selectFrameStyle(_:)), for: .touchUpInside)
            self.selectionRow.addArrangedSubview(button)
        }
        self.styleButton(self.options, title: self.ru ? "Настроить рамку" : "Customize Frame")
        self.options.showsMenuAsPrimaryAction = true
        self.styleButton(self.save, title: self.ru ? "Применить" : "Apply")
        self.save.backgroundColor = .white
        self.save.tintColor = .black
        self.save.addTarget(self, action: #selector(self.apply), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [close, title, self.illustration, self.name, strip, self.options, self.save])
        stack.axis = .vertical
        stack.spacing = 12
        let scroll = UIScrollView()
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
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor)
        ])

        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId))
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else { return }
            self.avatar.setPeer(context: self.context, theme: self.context.sharedContext.currentPresentationData.with { $0 }.theme, peer: peer, displayDimensions: CGSize(width: 192, height: 192))
        })
        self.refresh()
        self.request("frames") { [weak self] answer in
            self?.allowed = Set(answer.split(separator: ",").map(String.init))
            self?.refresh()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        self.gradient.frame = self.view.bounds
        self.preview.frame = self.illustration.bounds.insetBy(dx: 4, dy: 4)
    }

    private func makeButton(_ title: String) -> UIButton {
        let button = UIButton(type: .system)
        self.styleButton(button, title: title)
        return button
    }

    private func styleButton(_ button: UIButton, title: String) {
        button.setTitle(title, for: .normal)
        button.tintColor = .white
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        button.backgroundColor = UIColor.white.withAlphaComponent(0.10)
        button.layer.cornerRadius = 24
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
    }

    private func refresh() {
        guard let style = Self.styles.first(where: { $0.id == self.selectedStyle }) else { return }
        let params = self.settings[style.id] ?? [:]
        self.name.text = self.ru ? style.russian : style.name
        let colors = [UIColor(hue: style.hue, saturation: 0.72, brightness: 0.42, alpha: 1).cgColor, UIColor(white: 0.03, alpha: 1).cgColor]
        if let previous = self.gradient.colors, !UIAccessibility.isReduceMotionEnabled {
            let animation = CABasicAnimation(keyPath: "colors")
            animation.fromValue = previous
            animation.toValue = colors
            animation.duration = 0.28
            self.gradient.add(animation, forKey: "colors")
        }
        self.gradient.colors = colors
        self.preview.selection = style.id == "none" ? nil : SGAvatarFrame(style: style.id, params: params)
        self.options.isHidden = style.id == "none"
        self.options.menu = self.optionsMenu(style, params: params)
        let valid = self.allowed.contains(style.id) || (style.id == "none" && self.original != nil)
        self.save.isEnabled = !self.busy && valid && self.preview.selection != self.original
        self.save.alpha = self.save.isEnabled ? 1 : 0.5
        for case let button as UIButton in self.selectionRow.arrangedSubviews {
            let active = Self.styles[button.tag].id == style.id
            button.layer.borderWidth = active ? 2 : 0
            button.layer.borderColor = UIColor.white.cgColor
            button.accessibilityTraits = active ? [.button, .selected] : .button
        }
    }

    private func optionsMenu(_ style: Style, params: [String: String]) -> UIMenu {
        let common = [("anim", ["1", "0"]), ("speed", ["1", "0.5", "1.5", "2"]), ("glow", ["70", "0", "25", "50", "100"])]
        let names = ["palette": "Палитра", "anim": "Анимация", "speed": "Скорость", "glow": "Свечение", "metal": "Металл", "gem": "Камень", "gempos": "Положение камня", "embers": "Искры", "stars": "Звёзды", "planet": "Планета", "meteors": "Метеоры", "snow": "Снег", "cap": "Шапка", "whiskers": "Усы", "paw": "Лапка", "wings": "Крылья", "sparkle": "Блеск", "tail": "Хвост", "pulse": "Пульсация"]
        return UIMenu(children: (style.options + common).map { key, values in
            var displayedValues = values
            if let current = params[key], !values.contains(current), key == "glow", let number = Int(current), (0 ... 100).contains(number) {
                displayedValues.append(current)
            }
            return UIMenu(title: self.ru ? names[key, default: key] : key.capitalized, children: displayedValues.map { value in
                let shownValue = value == "0" || value == "1"
                    ? (key == "glow" || key == "speed" ? value : value == "1" ? (self.ru ? "Вкл." : "On") : (self.ru ? "Выкл." : "Off"))
                    : value.capitalized
                return UIAction(title: shownValue, state: (params[key] ?? values.first) == value ? .on : .off) { [weak self] _ in
                    self?.settings[style.id, default: [:]][key] = value
                    self?.refresh()
                }
            })
        })
    }

    @objc private func selectFrameStyle(_ button: UIButton) {
        self.selectedStyle = Self.styles[button.tag].id
        self.refresh()
    }

    @objc private func swipe(_ recognizer: UISwipeGestureRecognizer) {
        guard let index = Self.styles.firstIndex(where: { $0.id == self.selectedStyle }) else { return }
        let offset = recognizer.direction == .left ? 1 : -1
        self.selectedStyle = Self.styles[(index + offset + Self.styles.count) % Self.styles.count].id
        self.refresh()
    }

    @objc private func apply() {
        let style = self.selectedStyle
        let params = self.settings[style] ?? [:]
        let suffix = params.keys.sorted().compactMap { key -> String? in
            guard let value = params[key], key.allSatisfy({ $0.isASCII && $0.isLetter }),
                  value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") }) else { return nil }
            return "\(key)=\(value)"
        }
        self.request((["frame", style] + suffix).joined(separator: " ")) { [weak self] answer in
            if answer == "ok" {
                self?.dismiss(animated: true)
            }
        }
    }

    @objc private func close() {
        self.dismiss(animated: true)
    }

    private func request(_ query: String, completed: @escaping (String) -> Void) {
        self.busy = true
        self.refresh()
        self.requests.set((sgAppearanceCommand(engine: self.context.engine, accountPeerId: self.context.account.peerId, query: query)
        |> deliverOnMainQueue).start(next: { [weak self] answer in
            self?.busy = false
            completed(answer)
        }, error: { [weak self] error in
            guard let self else { return }
            self.busy = false
            self.refresh()
            let text: String
            switch error {
            case .unavailable: text = self.ru ? "Не удалось связаться с сервером." : "Could not reach the server."
            case let .rejected(message): text = message
            }
            let alert = UIAlertController(title: nil, message: text, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            self.present(alert, animated: true)
        }))
    }
}
