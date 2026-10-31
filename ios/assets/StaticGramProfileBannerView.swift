import Foundation
import UIKit
import AVFoundation
import Display
import TelegramCore

// StaticGram: profile banner (Android ProfileBanners / ProfileActivity.drawSgBanner). A badge holder's picture
// or silent looping MP4 from the public profile list (sgProfileBanner, StaticGramBadges.swift) is drawn over
// the profile header background, center-cropped, under a scrim that keeps the name, status and buttons
// readable. The picture is sized for the tallest header seen so it slides up instead of zooming while the
// header collapses. Files are cached by banner id (an id never changes its bytes) in Caches/sg_banners.

private let sgBannerMaxDownload = 11 * 1024 * 1024

private final class SGProfileBannerLoader {
    static let shared = SGProfileBannerLoader()

    private let queue = DispatchQueue(label: "org.staticgram.profileBanners", qos: .userInitiated)
    private let images = NSCache<NSString, UIImage>()
    // main thread only
    private var pending: [String: [(URL?) -> Void]] = [:]
    private var failedAt: [String: Double] = [:]

    init() {
        self.images.totalCostLimit = 24 * 1024 * 1024
    }

    private func directory() -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = caches.appendingPathComponent("sg_banners", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
    }

    func fileUrl(_ banner: SGProfileBanner) -> URL? {
        return self.directory()?.appendingPathComponent(banner.id + (banner.isVideo ? ".mp4" : ".jpg"))
    }

    func cachedImage(_ banner: SGProfileBanner) -> UIImage? {
        return self.images.object(forKey: banner.id as NSString)
    }

    // completion runs on the main thread with the local file (nil on failure); a photo is decoded first.
    func load(_ banner: SGProfileBanner, completion: @escaping (URL?) -> Void) {
        assert(Thread.isMainThread)
        guard let fileUrl = self.fileUrl(banner), let remoteUrl = banner.url else {
            completion(nil)
            return
        }
        if let failed = self.failedAt[banner.id], CFAbsoluteTimeGetCurrent() - failed < 60.0 {
            completion(nil)
            return
        }
        if self.pending[banner.id] != nil {
            self.pending[banner.id]?.append(completion)
            return
        }
        self.pending[banner.id] = [completion]
        let finish: (Bool) -> Void = { [weak self] ok in
            DispatchQueue.main.async {
                guard let self else {
                    return
                }
                if !ok {
                    self.failedAt[banner.id] = CFAbsoluteTimeGetCurrent()
                }
                let callbacks = self.pending.removeValue(forKey: banner.id) ?? []
                for callback in callbacks {
                    callback(ok ? fileUrl : nil)
                }
            }
        }
        let decode: () -> Void = { [weak self] in
            self?.queue.async {
                guard let self else {
                    return
                }
                if banner.isVideo {
                    finish(true)
                    return
                }
                guard let data = try? Data(contentsOf: fileUrl), let image = UIImage(data: data) else {
                    try? FileManager.default.removeItem(at: fileUrl)
                    finish(false)
                    return
                }
                // decode off the main thread
                let decoded = UIGraphicsImageRenderer(size: image.size, format: {
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = image.scale
                    format.opaque = true
                    return format
                }()).image { _ in
                    image.draw(in: CGRect(origin: CGPoint(), size: image.size))
                }
                let cost = Int(decoded.size.width * decoded.scale * decoded.size.height * decoded.scale * 4.0)
                self.images.setObject(decoded, forKey: banner.id as NSString, cost: cost)
                finish(true)
            }
        }
        if let size = (try? FileManager.default.attributesOfItem(atPath: fileUrl.path))?[.size] as? NSNumber, size.intValue > 0 {
            decode()
            return
        }
        var request = URLRequest(url: remoteUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30.0)
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        URLSession.shared.downloadTask(with: request, completionHandler: { location, response, _ in
            guard let location, let response = response as? HTTPURLResponse, response.statusCode == 200 else {
                finish(false)
                return
            }
            let size = ((try? FileManager.default.attributesOfItem(atPath: location.path))?[.size] as? NSNumber)?.intValue ?? 0
            if size <= 0 || size > sgBannerMaxDownload {
                finish(false)
                return
            }
            try? FileManager.default.removeItem(at: fileUrl)
            do {
                try FileManager.default.moveItem(at: location, to: fileUrl)
            } catch {
                finish(false)
                return
            }
            decode()
        }).resume()
    }
}

final class SGProfileBannerView: UIView {
    private let imageView = UIImageView()
    private let scrimLayer = CAGradientLayer()
    private var playerLayer: AVPlayerLayer?
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var refWidth: CGFloat = 0.0
    private var refHeight: CGFloat = 0.0
    private(set) var banner: SGProfileBanner?
    private(set) var isReady = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.clipsToBounds = true
        self.isUserInteractionEnabled = false
        self.imageView.contentMode = .scaleAspectFill
        self.imageView.clipsToBounds = true
        self.addSubview(self.imageView)
        self.scrimLayer.colors = [
            UIColor(white: 0.0, alpha: 0.4).cgColor,
            UIColor(white: 0.0, alpha: 0.08).cgColor,
            UIColor(white: 0.0, alpha: 0.12).cgColor,
            UIColor(white: 0.0, alpha: 0.55).cgColor
        ]
        self.scrimLayer.locations = [0.0, 0.3, 0.55, 1.0]
        self.layer.addSublayer(self.scrimLayer)
        self.alpha = 0.0
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func setTint(_ color: UIColor?) {
        let bottom: UIColor
        let mid: UIColor
        if let color {
            bottom = UIColor(white: 0.0, alpha: 0.7).mixedWith(color.withAlphaComponent(0.78), alpha: 0.65)
            mid = color.withAlphaComponent(0.18)
        } else {
            bottom = UIColor(white: 0.0, alpha: 0.55)
            mid = UIColor(white: 0.0, alpha: 0.12)
        }
        self.scrimLayer.colors = [UIColor(white: 0.0, alpha: 0.4).cgColor, UIColor(white: 0.0, alpha: 0.08).cgColor, mid.cgColor, bottom.cgColor]
    }

    func setBanner(_ banner: SGProfileBanner?) {
        if self.banner == banner {
            return
        }
        self.banner = banner
        self.isReady = false
        self.imageView.image = nil
        self.stopVideo()
        self.alpha = 0.0
        guard let banner else {
            return
        }
        if !banner.isVideo, let image = SGProfileBannerLoader.shared.cachedImage(banner) {
            self.show(image: image)
            return
        }
        SGProfileBannerLoader.shared.load(banner, completion: { [weak self] fileUrl in
            guard let self, self.banner == banner, let fileUrl else {
                return
            }
            if banner.isVideo {
                self.startVideo(fileUrl)
            } else if let image = SGProfileBannerLoader.shared.cachedImage(banner) {
                self.show(image: image)
            }
        })
    }

    private func show(image: UIImage) {
        self.imageView.image = image
        self.becameReady()
    }

    private func becameReady() {
        self.isReady = true
        self.layoutMedia()
        UIView.animate(withDuration: 0.2, animations: {
            self.alpha = 1.0
        })
    }

    private func startVideo(_ url: URL) {
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        self.looper = AVPlayerLooper(player: player, templateItem: item)
        let playerLayer = AVPlayerLayer(player: player)
        playerLayer.videoGravity = .resizeAspectFill
        self.layer.insertSublayer(playerLayer, below: self.scrimLayer)
        self.player = player
        self.playerLayer = playerLayer
        if self.window != nil {
            player.play()
        }
        self.becameReady()
    }

    private func stopVideo() {
        self.player?.pause()
        self.looper?.disableLooping()
        self.looper = nil
        self.player = nil
        self.playerLayer?.removeFromSuperlayer()
        self.playerLayer = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window != nil {
            self.player?.play()
        } else {
            self.player?.pause()
        }
    }

    // trackHeight: the header is at its regular height (not pulled down / expanded), remember the tallest one.
    func update(size: CGSize, trackHeight: Bool) {
        if size.width != self.refWidth {
            self.refWidth = size.width
            self.refHeight = 0.0
        }
        if trackHeight {
            self.refHeight = max(self.refHeight, size.height)
        }
        self.layoutMedia()
    }

    private func layoutMedia() {
        let bounds = self.bounds
        let w = bounds.width
        let h = bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.scrimLayer.frame = bounds
        if w > 0.0, h > 0.0 {
            // aspect fill of the tallest header seen, anchored at the bottom: the picture slides up while the header collapses
            let refH = max(h, self.refHeight)
            let mediaFrame = CGRect(x: 0.0, y: h - refH, width: w, height: refH)
            self.imageView.frame = mediaFrame
            self.playerLayer?.frame = mediaFrame
        }
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.layoutMedia()
    }
}

// The peer the profile header is laid out for: a banner holder without a profile color (and without a gift
// backdrop) gets the neutral profile color 7, so the header draws white text and tinted buttons like over a
// colored background; the banner covers the color itself.
func sgBannerHeaderPeer(_ peer: EnginePeer?, hasBanner: Bool) -> EnginePeer? {
    guard hasBanner, let peer, case let .user(user) = peer, peer.effectiveProfileColor == nil else {
        return peer
    }
    return .user(user.withUpdatedProfileColor(PeerNameColor(rawValue: 7)))
}
