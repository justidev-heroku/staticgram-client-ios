import Foundation
import SwiftSignalKit
import MtProtoKit
internal import TelegramApi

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

// Records a request being sent and its outcome (success once per kind, errors with their text), passing
// everything on. Errors MTProto retries on its own never get here: see sgInstallRpcFailureObserver.
func sgTraceRpc<T>(_ name: String) -> (Signal<T, MTRpcError>) -> Signal<T, MTRpcError> {
    return { signal in
        return Signal { subscriber in
            sgDiagNote("\(name): sent")
            return signal.start(next: { value in
                sgDiagNote("\(name): ok")
                subscriber.putNext(value)
            }, error: { error in
                sgDiagNote("\(name): error \(error.errorCode) \(error.errorDescription ?? "")")
                subscriber.putError(error)
            }, completed: {
                subscriber.putCompletion()
            })
        }
    }
}

// Same, with the reply described (difference kind and pts), so a sync that never ends shows whether it
// is repeating, failing or never answered.
func sgTraceRpcDescribing<T>(_ name: String, _ describe: @escaping (T) -> String) -> (Signal<T, MTRpcError>) -> Signal<T, MTRpcError> {
    return { signal in
        return Signal { subscriber in
            sgDiagNote("\(name): sent")
            return signal.start(next: { value in
                sgDiagNote("\(name): \(describe(value))")
                subscriber.putNext(value)
            }, error: { error in
                sgDiagNote("\(name): error \(error.errorCode) \(error.errorDescription ?? "")")
                subscriber.putError(error)
            }, completed: {
                subscriber.putCompletion()
            })
        }
    }
}

func sgStatePts(_ state: Api.updates.State) -> Int32 {
    switch state {
    case let .state(data):
        return data.pts
    }
}

func sgDescribeDifference(_ difference: Api.updates.Difference) -> String {
    switch difference {
    case let .difference(data):
        return "difference \(data.newMessages.count) msgs \(data.otherUpdates.count) upd, pts \(sgStatePts(data.state))"
    case let .differenceSlice(data):
        return "slice \(data.newMessages.count) msgs \(data.otherUpdates.count) upd, pts \(sgStatePts(data.intermediateState))"
    case .differenceEmpty:
        return "empty"
    case let .differenceTooLong(data):
        return "tooLong pts \(data.pts)"
    }
}

func sgDescribeChannelDifference(_ difference: Api.updates.ChannelDifference) -> String {
    switch difference {
    case let .channelDifference(data):
        return "\((data.flags & 1) != 0 ? "final" : "more") \(data.newMessages.count) msgs"
    case .channelDifferenceEmpty:
        return "empty"
    case .channelDifferenceTooLong:
        return "tooLong"
    }
}

// MTProto connection status transitions ("Updating..." also comes from here: updating the connection
// context / performing service tasks), only when it changes.
private let sgConnectionLock = NSLock()
private var sgLastConnectionText: String?

func sgDiagNoteConnection(connected: Bool, updatingContext: Bool, serviceTasks: Bool) {
    let text: String
    if !connected {
        text = "MTProto: connecting"
    } else if updatingContext {
        text = "MTProto: updating connection context"
    } else if serviceTasks {
        text = "MTProto: performing service tasks"
    } else {
        text = "MTProto: online"
    }
    sgConnectionLock.lock()
    let changed = sgLastConnectionText != text
    sgLastConnectionText = text
    sgConnectionLock.unlock()
    if changed {
        sgDiagNote(text)
    }
}

// MARK: - MTProto failures

// MTRequestMessageService resends a request by itself on 500 (TL_PARSING_ERROR included: a reply the client
// cannot parse), FLOOD_WAIT, CONNECTION_NOT_INITED and a few more, so the caller never sees those errors and
// the request just never finishes. The observer (MtProtoKit patch, see 4x) reports every error reply with the
// request; an unparsable reply is kept on disk so it can be shared from Settings > StaticGram and decoded.
private let sgFailedResponseInfoKey = "sg_failed_response_v1"

private final class SGFailedResponseStore {
    private let lock = NSLock()
    private var lastSaved: String?

    var fileURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return caches.appendingPathComponent("staticgram-failed-response.bin")
    }

    func save(_ data: Data, request: String) {
        let key = "\(request)#\(data.count)"
        self.lock.lock()
        let same = self.lastSaved == key
        self.lastSaved = key
        self.lock.unlock()
        if same {
            return
        }
        do {
            try data.write(to: self.fileURL, options: .atomic)
            UserDefaults.standard.set(["r": request, "s": data.count, "d": Date().timeIntervalSince1970], forKey: sgFailedResponseInfoKey)
        } catch {
            sgDiagNote("failed response not saved: \(error.localizedDescription)")
        }
    }
}

private let sgFailedResponseStore = SGFailedResponseStore()

public struct SGFailedResponseInfo: Equatable {
    public let request: String
    public let size: Int
    public let date: Double
    public let fileURL: URL
}

public func sgFailedResponseInfo() -> SGFailedResponseInfo? {
    guard let info = UserDefaults.standard.dictionary(forKey: sgFailedResponseInfoKey), let request = info["r"] as? String, let size = info["s"] as? Int, let date = info["d"] as? Double else {
        return nil
    }
    let url = sgFailedResponseStore.fileURL
    if !FileManager.default.fileExists(atPath: url.path) {
        return nil
    }
    return SGFailedResponseInfo(request: request, size: size, date: date, fileURL: url)
}

public func sgClearFailedResponse() {
    UserDefaults.standard.removeObject(forKey: sgFailedResponseInfoKey)
    try? FileManager.default.removeItem(at: sgFailedResponseStore.fileURL)
}

// Installed once from registerLoggingFunctions() (Utils/Log.swift), see 4x.
func sgInstallRpcFailureObserver() {
    MTSetRpcFailureObserver({ description, response in
        var text = description ?? "?"
        if text.count > 160 {
            text = String(text.prefix(160)) + "…"
        }
        if let response, response.count > 0 {
            let name = text.components(separatedBy: "(").first ?? text
            sgFailedResponseStore.save(response, request: name)
            sgDiagNote("MTProto \(text) [reply \(response.count) B saved]")
        } else {
            sgDiagNote("MTProto \(text)")
        }
    })
}

// MARK: - Connection

public let sgClientApiLayer = Int(Serialization().currentLayer())

public func sgServerStatusText() -> String {
    if let ip = sgResolvedServerIp() {
        return "\(ip):\(sgServerPort)"
    }
    if let reserve = sgServerFallbackIps.first {
        return "\(reserve):\(sgServerPort) (reserve)"
    }
    return "-"
}
