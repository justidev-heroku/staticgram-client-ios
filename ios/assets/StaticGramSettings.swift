import Foundation
import SwiftSignalKit
import MtProtoKit

// StaticGram: client settings (Settings > StaticGram) and connection diagnostics.
//
// Settings are plain booleans in UserDefaults (keys shared with AvatarNode, which reads
// "sg_settings_frames_anim" directly), cached in memory because badges and frames ask for them on every
// cell layout. A change posts sgSettingsDidChangeNotification (main queue); open chat lists and chats
// re-lay out their visible items on it.
//
// Diagnostics keep the last API problems (unknown TL constructors from the layer 229 server, RPC errors of
// the chat list requests) with repeat counts, so a chat list that never loads tells why in
// Settings > StaticGram instead of spinning silently.

public let sgSettingsDidChangeNotification = Notification.Name("StaticGramSettingsDidChange")
public let sgDiagnosticsDidChangeNotification = Notification.Name("StaticGramDiagnosticsDidChange")

public enum SGSettingKey: String, CaseIterable {
    case showBadges = "sg_settings_badges"
    case badgesInMessages = "sg_settings_badges_messages"
    case badgeOverStatus = "sg_settings_badges_over_status"
    case avatarFrames = "sg_settings_frames"
    case animateAvatarFrames = "sg_settings_frames_anim"
    case profileBanners = "sg_settings_banners"
    case memberTagColors = "sg_settings_tag_colors"
}

private final class SGSettingsStore {
    private let lock = NSLock()
    private var values: [SGSettingKey: Bool] = [:]

    init() {
        let defaults = UserDefaults.standard
        for key in SGSettingKey.allCases {
            self.values[key] = (defaults.object(forKey: key.rawValue) as? Bool) ?? true
        }
    }

    func get(_ key: SGSettingKey) -> Bool {
        self.lock.lock()
        let value = self.values[key] ?? true
        self.lock.unlock()
        return value
    }

    func set(_ key: SGSettingKey, _ value: Bool) {
        self.lock.lock()
        let changed = self.values[key] != value
        self.values[key] = value
        self.lock.unlock()
        if !changed {
            return
        }
        UserDefaults.standard.set(value, forKey: key.rawValue)
        let post = {
            NotificationCenter.default.post(name: sgSettingsDidChangeNotification, object: nil)
        }
        if Thread.isMainThread {
            post()
        } else {
            DispatchQueue.main.async(execute: post)
        }
    }
}

private let sgSettingsStore = SGSettingsStore()

public func sgSetting(_ key: SGSettingKey) -> Bool {
    return sgSettingsStore.get(key)
}

public func sgSetSetting(_ key: SGSettingKey, _ value: Bool) {
    sgSettingsStore.set(key, value)
}

// MARK: - Diagnostics

public struct SGDiagnosticsEntry: Equatable {
    public let text: String
    public let count: Int
    public let lastDate: Double
}

private final class SGDiagnosticsStore {
    private static let defaultsKey = "sg_diagnostics_v1"
    private static let maxEntries = 40

    private let lock = NSLock()
    private var entries: [SGDiagnosticsEntry] = []
    private var saveScheduled = false
    private var notifyScheduled = false

    init() {
        if let saved = UserDefaults.standard.array(forKey: SGDiagnosticsStore.defaultsKey) as? [[String: Any]] {
            for item in saved {
                if let text = item["t"] as? String, let count = item["c"] as? Int, let date = item["d"] as? Double {
                    self.entries.append(SGDiagnosticsEntry(text: text, count: count, lastDate: date))
                }
            }
        }
    }

    func note(_ text: String) {
        let now = Date().timeIntervalSince1970
        self.lock.lock()
        var count = 1
        if let index = self.entries.firstIndex(where: { $0.text == text }) {
            count = self.entries[index].count + 1
            self.entries.remove(at: index)
        }
        self.entries.append(SGDiagnosticsEntry(text: text, count: count, lastDate: now))
        if self.entries.count > SGDiagnosticsStore.maxEntries {
            self.entries.removeFirst(self.entries.count - SGDiagnosticsStore.maxEntries)
        }
        let scheduleSave = !self.saveScheduled
        self.saveScheduled = true
        let scheduleNotify = !self.notifyScheduled
        self.notifyScheduled = true
        self.lock.unlock()

        // a failing request repeats every 2 s: write and notify at most once a second / every 3 s
        if scheduleNotify {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: { [weak self] in
                guard let self else {
                    return
                }
                self.lock.lock()
                self.notifyScheduled = false
                self.lock.unlock()
                NotificationCenter.default.post(name: sgDiagnosticsDidChangeNotification, object: nil)
            })
        }
        if scheduleSave {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3.0, execute: { [weak self] in
                self?.save()
            })
        }
    }

    private func save() {
        self.lock.lock()
        self.saveScheduled = false
        let list = self.entries.map { entry -> [String: Any] in
            return ["t": entry.text, "c": entry.count, "d": entry.lastDate]
        }
        self.lock.unlock()
        UserDefaults.standard.set(list, forKey: SGDiagnosticsStore.defaultsKey)
    }

    func all() -> [SGDiagnosticsEntry] {
        self.lock.lock()
        let value = self.entries
        self.lock.unlock()
        return value
    }

    func clear() {
        self.lock.lock()
        self.entries.removeAll()
        self.lock.unlock()
        UserDefaults.standard.removeObject(forKey: SGDiagnosticsStore.defaultsKey)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: sgDiagnosticsDidChangeNotification, object: nil)
        }
    }
}

private let sgDiagnosticsStore = SGDiagnosticsStore()

public func sgDiagNote(_ text: String) {
    sgDiagnosticsStore.note(text)
}

public func sgDiagEntries() -> [SGDiagnosticsEntry] {
    return sgDiagnosticsStore.all()
}

public func sgDiagClear() {
    sgDiagnosticsStore.clear()
}

// TelegramApi logger hook (Utils/Log.swift): an unknown constructor drops the whole reply.
func sgDiagNoteApi(_ text: String) {
    if text.contains("not found") {
        sgDiagNote("TL: \(text) (client layer \(sgClientApiLayer))")
    }
}

// Records the outcome of a request (success once per kind, errors with their text), passing everything on.
func sgTraceRpc<T>(_ name: String) -> (Signal<T, MTRpcError>) -> Signal<T, MTRpcError> {
    return { signal in
        return signal
        |> beforeNext { _ -> Void in
            sgDiagNote("\(name): ok")
        }
        |> `catch` { error -> Signal<T, MTRpcError> in
            sgDiagNote("\(name): error \(error.errorCode) \(error.errorDescription ?? "")")
            return .fail(error)
        }
    }
}

// MARK: - Connection

public let sgClientApiLayer: Int = 228

public func sgServerStatusText() -> String {
    if let ip = sgResolvedServerIp() {
        return "\(ip):\(sgServerPort)"
    }
    if let reserve = sgServerFallbackIps.first {
        return "\(reserve):\(sgServerPort) (reserve)"
    }
    return "-"
}
