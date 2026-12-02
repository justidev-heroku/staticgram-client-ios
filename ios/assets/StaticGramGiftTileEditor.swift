import UIKit
import TelegramCore

final class SGGiftTileEditor: UIViewController {
    private let preview: UIView
    private let ru: Bool
    private let apply: (SGGiftTileSize) -> Void
    private let dimensions = UILabel()
    private let grid = UIView()
    private let handle = UIButton(type: .system)
    private var size: SGGiftTileSize
    private var dragStart = SGGiftTileSize.regular

    init(preview: UIView, size: SGGiftTileSize, ru: Bool, apply: @escaping (SGGiftTileSize) -> Void) {
        self.preview = preview
        self.size = size
        self.ru = ru
        self.apply = apply
        super.init(nibName: nil, bundle: nil)
        self.modalPresentationStyle = .formSheet
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = .systemGroupedBackground
        let title = UILabel()
        title.text = self.ru ? "Размер подарка" : "Gift Size"
        title.font = .preferredFont(forTextStyle: .title1)
        title.textAlignment = .center
        self.dimensions.font = .monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        self.dimensions.textAlignment = .center
        self.dimensions.accessibilityTraits = .updatesFrequently
        self.grid.backgroundColor = .secondarySystemGroupedBackground
        self.grid.layer.cornerRadius = 20
        self.grid.clipsToBounds = true
        self.grid.addSubview(self.preview)
        self.preview.isUserInteractionEnabled = false
        self.handle.setImage(UIImage(systemName: "arrow.up.left.and.arrow.down.right"), for: .normal)
        self.handle.tintColor = .white
        self.handle.backgroundColor = .systemBlue
        self.handle.layer.cornerRadius = 22
        self.handle.accessibilityLabel = self.ru ? "Изменить размер" : "Resize"
        self.handle.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(self.resize(_:))))
        self.grid.addSubview(self.handle)

        let presets = UIStackView()
        presets.distribution = .fillEqually
        presets.spacing = 4
        for height: Int32 in 1 ... 2 {
            for width: Int32 in 1 ... 3 {
                let button = UIButton(type: .system)
                button.setTitle("\(width)×\(height)", for: .normal)
                button.tag = Int(height * 10 + width)
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
                button.addTarget(self, action: #selector(self.selectPreset(_:)), for: .touchUpInside)
                presets.addArrangedSubview(button)
            }
        }

        let save = UIButton(type: .system)
        save.setTitle(self.ru ? "Применить" : "Apply", for: .normal)
        save.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        save.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        save.addTarget(self, action: #selector(self.save), for: .touchUpInside)
        let cancel = UIButton(type: .system)
        cancel.setTitle(self.ru ? "Отмена" : "Cancel", for: .normal)
        cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        cancel.addTarget(self, action: #selector(self.cancel), for: .touchUpInside)

        let scroll = UIScrollView()
        let stack = UIStackView(arrangedSubviews: [title, self.grid, self.dimensions, presets, save, cancel])
        stack.axis = .vertical
        stack.spacing = 12
        self.grid.heightAnchor.constraint(equalTo: self.grid.widthAnchor, multiplier: 0.66).isActive = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -12),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor)
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        self.layoutGift()
    }

    private func layoutGift() {
        let grid = self.grid.bounds.insetBy(dx: 14, dy: 14)
        let unit = min(grid.width / 3, grid.height / 2)
        guard unit > 0 else { return }
        self.preview.frame = CGRect(x: grid.minX + (grid.width - 3 * unit) / 2, y: grid.minY + (grid.height - 2 * unit) / 2, width: CGFloat(self.size.width) * unit, height: CGFloat(self.size.height) * unit)
        self.handle.frame = CGRect(x: self.preview.frame.maxX - 37, y: self.preview.frame.maxY - 37, width: 44, height: 44)
        self.dimensions.text = "\(self.size.width) × \(self.size.height)"
    }

    @objc private func resize(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began {
            self.dragStart = self.size
        }
        let delta = gesture.translation(in: self.grid)
        let unit = max(1, min((self.grid.bounds.width - 28) / 3, (self.grid.bounds.height - 28) / 2))
        if gesture.state == .cancelled || gesture.state == .failed {
            self.size = self.dragStart
        } else {
            let width = max(1, min(3, CGFloat(self.dragStart.width) + (delta.x / unit).rounded()))
            let height = max(1, min(2, CGFloat(self.dragStart.height) + (delta.y / unit).rounded()))
            self.size = SGGiftTileSize(width: Int32(width), height: Int32(height))
        }
        self.layoutGift()
    }

    @objc private func selectPreset(_ button: UIButton) {
        self.size = SGGiftTileSize(width: Int32(button.tag % 10), height: Int32(button.tag / 10))
        self.layoutGift()
    }

    @objc private func save() {
        self.dismiss(animated: true) { [apply, size] in apply(size) }
    }

    @objc private func cancel() {
        self.dismiss(animated: true)
    }
}
