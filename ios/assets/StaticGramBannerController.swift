import UIKit
import AVFoundation
import UniformTypeIdentifiers
import SwiftSignalKit
import TelegramCore
import AccountContext

func sgBannerController(context: AccountContext) -> UIViewController {
    return SGBannerController(context: context)
}

private final class SGBannerController: UIViewController, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private let context: AccountContext
    private let ru: Bool
    private let banner = SGProfileBannerView(frame: .zero)
    private let request = MetaDisposable()
    private let choose = UIButton(type: .system)
    private let remove = UIButton(type: .system)
    private let progress = UIActivityIndicatorView(style: .medium)
    private var videoExport: AVAssetExportSession?

    init(context: AccountContext) {
        self.context = context
        self.ru = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode.hasPrefix("ru")
        super.init(nibName: nil, bundle: nil)
        self.modalPresentationStyle = .formSheet
    }

    required init?(coder: NSCoder) { return nil }

    deinit {
        self.request.dispose()
        self.videoExport?.cancelExport()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = .systemGroupedBackground
        let title = UILabel()
        title.text = self.ru ? "Баннер профиля" : "Profile Banner"
        title.font = .preferredFont(forTextStyle: .title1)
        title.textAlignment = .center
        let stage = UIView()
        stage.backgroundColor = UIColor(red: 0.21, green: 0.06, blue: 0.13, alpha: 1)
        stage.layer.cornerRadius = 24
        stage.clipsToBounds = true
        self.banner.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.banner.frame = stage.bounds
        self.banner.setBanner(sgProfileBanner(self.context.account.peerId))
        stage.addSubview(self.banner)
        stage.heightAnchor.constraint(equalTo: stage.widthAnchor, multiplier: 0.65).isActive = true

        self.choose.setTitle(self.ru ? "Выбрать фото или видео" : "Choose Photo or Video", for: .normal)
        self.choose.addTarget(self, action: #selector(self.openPicker), for: .touchUpInside)
        self.remove.setTitle(self.ru ? "Убрать баннер" : "Remove Banner", for: .normal)
        self.remove.addTarget(self, action: #selector(self.removePressed), for: .touchUpInside)
        self.remove.isHidden = self.banner.banner == nil
        let close = UIButton(type: .system)
        close.setTitle(self.ru ? "Закрыть" : "Close", for: .normal)
        close.addTarget(self, action: #selector(self.close), for: .touchUpInside)
        for button in [self.choose, self.remove, close] {
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        }

        let stack = UIStackView(arrangedSubviews: [title, stage, self.choose, self.remove, close, self.progress])
        stack.axis = .vertical
        stack.spacing = 12
        self.progress.hidesWhenStopped = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: self.view.safeAreaLayoutGuide.bottomAnchor, constant: -16)
        ])
    }

    @objc private func close() {
        self.dismiss(animated: true)
    }

    @objc private func openPicker() {
        guard UIImagePickerController.isSourceTypeAvailable(.photoLibrary) else { return }
        let picker = UIImagePickerController()
        picker.sourceType = .photoLibrary
        picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
        picker.videoMaximumDuration = 15
        picker.delegate = self
        self.present(picker, animated: true)
    }

    @objc private func removePressed() {
        let alert = UIAlertController(title: self.ru ? "Убрать баннер?" : "Remove Banner?", message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: self.ru ? "Отмена" : "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: self.ru ? "Убрать" : "Remove", style: .destructive, handler: { [weak self] _ in
            self?.save("banner none")
        }))
        self.present(alert, animated: true)
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true) { [weak self] in
            guard let self else { return }
            if let image = info[.originalImage] as? UIImage {
                let maxSide = max(image.size.width, image.size.height)
                guard maxSide > 0 else { self.failed(); return }
                let ratio = min(1.0, 1920 / maxSide)
                let size = CGSize(width: max(1, image.size.width * ratio), height: max(1, image.size.height * ratio))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                    image.draw(in: CGRect(origin: .zero, size: size))
                }
                guard let data = scaled.jpegData(compressionQuality: 0.86), data.count <= 5 * 1024 * 1024 else { self.failed(); return }
                self.upload(data, fileName: "banner.jpg", mime: "image/jpeg", attributes: [])
            } else if let url = info[.mediaURL] as? URL {
                self.prepareVideo(url)
            } else {
                self.failed()
            }
        }
    }

    private func prepareVideo(_ url: URL) {
        let asset = AVURLAsset(url: url)
        let duration = CMTimeGetSeconds(asset.duration)
        guard duration.isFinite, duration > 0, duration <= 15.0,
              let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1280x720),
              export.supportedFileTypes.contains(.mp4) else {
            self.failed(self.ru ? "Выберите видео до 15 секунд." : "Choose a video up to 15 seconds long.")
            return
        }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        export.outputURL = output
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
        export.fileLengthLimit = 10 * 1024 * 1024
        self.videoExport = export
        self.setBusy(true)
        export.exportAsynchronously { [weak self] in
            let data: Data?
            let size = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if export.status == .completed, size > 0, size <= 10 * 1024 * 1024 {
                data = try? Data(contentsOf: output)
            } else {
                data = nil
            }
            try? FileManager.default.removeItem(at: output)
            DispatchQueue.main.async {
                guard let self else { return }
                self.videoExport = nil
                guard let data else { self.failed(); return }
                self.upload(data, fileName: "banner.mp4", mime: "video/mp4", attributes: [])
            }
        }
    }

    private func upload(_ data: Data, fileName: String, mime: String, attributes: [TelegramMediaFileAttribute]) {
        self.setBusy(true)
        let account = self.context.account
        self.request.set((standaloneUploadedFile(postbox: account.postbox, network: account.network, peerId: account.peerId,
            text: "", source: .data(data), mimeType: mime, attributes: [.FileName(fileName: fileName)] + attributes, hintFileIsLarge: false)
        |> deliverOnMainQueue).start(next: { [weak self] event in
            guard let self, case let .result(.media(reference)) = event else { return }
            guard let file = reference.media as? TelegramMediaFile, let document = file.resource as? CloudDocumentMediaResource else {
                self.failed()
                return
            }
            self.save("banner \(document.fileId) \(document.accessHash)")
        }, error: { [weak self] _ in self?.failed() }))
    }

    private func save(_ query: String) {
        self.setBusy(true)
        self.request.set((sgAppearanceCommand(engine: self.context.engine, accountPeerId: self.context.account.peerId, query: query)
        |> deliverOnMainQueue).start(next: { [weak self] reply in
            if reply == "ok" {
                self?.dismiss(animated: true)
            } else {
                self?.failed(reply)
            }
        }, error: { [weak self] error in
            if case let .rejected(message) = error { self?.failed(message) }
            else { self?.failed() }
        }))
    }

    private func setBusy(_ busy: Bool) {
        self.choose.isEnabled = !busy
        self.remove.isEnabled = !busy
        if busy { self.progress.startAnimating() }
        else { self.progress.stopAnimating() }
    }

    private func failed(_ message: String? = nil) {
        self.setBusy(false)
        let text = message ?? (self.ru ? "Не удалось обновить баннер." : "Could not update the banner.")
        let alert = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        self.present(alert, animated: true)
    }
}
