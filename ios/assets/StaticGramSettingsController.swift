import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext

// StaticGram: Settings > StaticGram. Badges, avatar frames, profile banners and member tag colors on/off,
// the badges list sync, the server address and the connection diagnostics (assets/StaticGramSettings.swift).

private final class SGSettingsArguments {
    let toggle: (SGSettingKey, Bool) -> Void
    let refreshBadges: () -> Void
    let copyDiagnostics: () -> Void
    let clearDiagnostics: () -> Void
    let shareFailedResponse: () -> Void

    init(toggle: @escaping (SGSettingKey, Bool) -> Void, refreshBadges: @escaping () -> Void, copyDiagnostics: @escaping () -> Void, clearDiagnostics: @escaping () -> Void, shareFailedResponse: @escaping () -> Void) {
        self.toggle = toggle
        self.refreshBadges = refreshBadges
        self.copyDiagnostics = copyDiagnostics
        self.clearDiagnostics = clearDiagnostics
        self.shareFailedResponse = shareFailedResponse
    }
}

private enum SGSettingsSection: Int32 {
    case badges
    case frames
    case server
    case diagnostics
}

private enum SGSettingsEntry: ItemListNodeEntry {
    case header(Int32, SGSettingsSection, String)
    case toggle(Int32, SGSettingsSection, SGSettingKey, String, Bool, Bool)
    case info(Int32, SGSettingsSection, String, String)
    case action(Int32, SGSettingsSection, SGSettingsActionKind, String)
    case footer(Int32, SGSettingsSection, String)

    var section: ItemListSectionId {
        switch self {
        case let .header(_, section, _), let .toggle(_, section, _, _, _, _), let .info(_, section, _, _), let .action(_, section, _, _), let .footer(_, section, _):
            return section.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case let .header(id, _, _), let .toggle(id, _, _, _, _, _), let .info(id, _, _, _), let .action(id, _, _, _), let .footer(id, _, _):
            return id
        }
    }

    static func <(lhs: SGSettingsEntry, rhs: SGSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! SGSettingsArguments
        switch self {
        case let .header(_, _, text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .toggle(_, _, key, title, value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, enabled: enabled, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggle(key, value)
            })
        case let .info(_, _, title, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: label, sectionId: self.section, style: .blocks, disclosureStyle: .none, action: nil)
        case let .action(_, _, kind, title):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: kind == .destructive ? .destructive : .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                switch kind {
                case .refreshBadges:
                    arguments.refreshBadges()
                case .copyDiagnostics:
                    arguments.copyDiagnostics()
                case .shareFailedResponse:
                    arguments.shareFailedResponse()
                case .destructive:
                    arguments.clearDiagnostics()
                }
            })
        case let .footer(_, _, text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

private enum SGSettingsActionKind: Equatable {
    case refreshBadges
    case copyDiagnostics
    case shareFailedResponse
    case destructive
}

private struct SGSettingsState: Equatable {
    var copied: Bool
}

private func sgText(_ ru: Bool, _ ruText: String, _ enText: String) -> String {
    return ru ? ruText : enText
}

private func sgFormatTime(_ timestamp: Double) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "dd.MM HH:mm:ss"
    return formatter.string(from: Date(timeIntervalSince1970: timestamp))
}

private func sgDiagnosticsReport(accountPeerId: EnginePeer.Id) -> String {
    let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
    let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? ""
    let sync = sgBadgesSyncInfo()
    var lines: [String] = []
    lines.append("StaticGram iOS \(version) (\(build)), API layer \(sgClientApiLayer)")
    lines.append("account \(accountPeerId.id._internalGetInt64Value())")
    lines.append("server \(sgServerStatusText())")
    lines.append("badges \(sync.badgeCount), frames \(sync.frameCount), banners \(sync.bannerCount), last sync \(sync.lastSync.map(sgFormatTime) ?? "never")\(sync.lastError.map { ", error \($0)" } ?? "")")
    if let failed = sgFailedResponseInfo() {
        lines.append("unparsable reply: \(failed.request), \(failed.size) B, \(sgFormatTime(failed.date))")
    }
    let entries = sgDiagEntries()
    if entries.isEmpty {
        lines.append("no problems recorded")
    } else {
        for entry in entries.reversed() {
            lines.append("\(sgFormatTime(entry.lastDate)) x\(entry.count) \(entry.text)")
        }
    }
    return lines.joined(separator: "\n")
}

private func sgSettingsEntries(presentationData: PresentationData, state: SGSettingsState, accountPeerId: EnginePeer.Id) -> [SGSettingsEntry] {
    let ru = presentationData.strings.baseLanguageCode.hasPrefix("ru")
    var entries: [SGSettingsEntry] = []

    let showBadges = sgSetting(.showBadges)
    entries.append(.header(0, .badges, sgText(ru, "БЕЙДЖИ", "BADGES")))
    entries.append(.toggle(1, .badges, .showBadges, sgText(ru, "Показывать бейджи", "Show Badges"), showBadges, true))
    entries.append(.toggle(2, .badges, .badgesInMessages, sgText(ru, "Бейджи в сообщениях", "Badges in Messages"), sgSetting(.badgesInMessages), showBadges))
    entries.append(.toggle(3, .badges, .badgeOverStatus, sgText(ru, "Бейдж вместо эмодзи-статуса", "Badge Over Emoji Status"), sgSetting(.badgeOverStatus), showBadges))

    let sync = sgBadgesSyncInfo()
    let ownBadge = sgBadgeFileId(accountPeerId) != nil
    entries.append(.info(4, .badges, sgText(ru, "Мой бейдж", "My Badge"), ownBadge ? sgText(ru, "есть", "set") : sgText(ru, "нет", "none")))
    let syncLabel: String
    if sync.isFetching {
        syncLabel = sgText(ru, "загрузка…", "loading…")
    } else if let error = sync.lastError {
        syncLabel = sgText(ru, "ошибка: ", "error: ") + error
    } else if let lastSync = sync.lastSync {
        syncLabel = "\(sync.badgeCount) · \(sgFormatTime(lastSync))"
    } else {
        syncLabel = "\(sync.badgeCount)"
    }
    entries.append(.info(5, .badges, sgText(ru, "Список бейджей", "Badges List"), syncLabel))
    entries.append(.action(6, .badges, .refreshBadges, sgText(ru, "Обновить бейджи сейчас", "Refresh Badges Now")))
    entries.append(.footer(7, .badges, sgText(ru,
        "Бейдж показывается после имени в чатах, профиле, контактах и сообщениях. Где у имени одно место под значок (автор сообщения, список участников), «Бейдж вместо эмодзи-статуса» показывает бейдж даже при установленном статусе. Список обновляется раз в 5 минут.",
        "The badge is shown after the name in chats, profiles, contacts and messages. Where a name has a single icon slot (message authors, member lists), \"Badge Over Emoji Status\" shows the badge even when an emoji status is set. The list refreshes every 5 minutes.")))

    let showFrames = sgSetting(.avatarFrames)
    entries.append(.header(10, .frames, sgText(ru, "ОФОРМЛЕНИЕ", "APPEARANCE")))
    entries.append(.toggle(11, .frames, .avatarFrames, sgText(ru, "Рамки аватаров", "Avatar Frames"), showFrames, true))
    entries.append(.toggle(12, .frames, .animateAvatarFrames, sgText(ru, "Анимация рамок", "Animated Frames"), sgSetting(.animateAvatarFrames), showFrames))
    entries.append(.toggle(13, .frames, .profileBanners, sgText(ru, "Баннеры профиля", "Profile Banners"), sgSetting(.profileBanners), true))
    entries.append(.toggle(14, .frames, .memberTagColors, sgText(ru, "Цвета тегов участников", "Member Tag Colors"), sgSetting(.memberTagColors), true))
    entries.append(.footer(15, .frames, sgText(ru,
        "Для экономии заряда выключите анимацию рамок. В режиме энергосбережения и с «Уменьшением движения» рамки и так статичны.",
        "Turn off frame animation to save battery. With Low Power Mode or Reduce Motion the frames are static anyway.")))

    entries.append(.header(20, .server, sgText(ru, "ПОДКЛЮЧЕНИЕ", "CONNECTION")))
    entries.append(.info(21, .server, sgText(ru, "Сервер", "Server"), sgServerStatusText()))
    entries.append(.info(22, .server, sgText(ru, "Слой API клиента", "Client API Layer"), "\(sgClientApiLayer)"))

    let diagnostics = sgDiagEntries()
    entries.append(.header(30, .diagnostics, sgText(ru, "ДИАГНОСТИКА", "DIAGNOSTICS")))
    if diagnostics.isEmpty {
        entries.append(.info(31, .diagnostics, sgText(ru, "Проблем не найдено", "No problems recorded"), ""))
    } else {
        var id: Int32 = 31
        for entry in diagnostics.reversed().prefix(12) {
            entries.append(.info(id, .diagnostics, entry.text, "x\(entry.count) \(sgFormatTime(entry.lastDate))"))
            id += 1
        }
    }
    if let failed = sgFailedResponseInfo() {
        entries.append(.info(48, .diagnostics, sgText(ru, "Нечитаемый ответ", "Unparsable Reply"), "\(failed.request) · \(max(1, failed.size / 1024)) KB"))
        entries.append(.action(49, .diagnostics, .shareFailedResponse, sgText(ru, "Отправить ответ сервера (.bin)", "Share Server Reply (.bin)")))
    }
    entries.append(.action(50, .diagnostics, .copyDiagnostics, state.copied ? sgText(ru, "Скопировано", "Copied") : sgText(ru, "Скопировать отчёт", "Copy Report")))
    if !diagnostics.isEmpty || sgFailedResponseInfo() != nil {
        entries.append(.action(51, .diagnostics, .destructive, sgText(ru, "Очистить", "Clear")))
    }
    entries.append(.footer(52, .diagnostics, sgText(ru,
        "Здесь видно, почему не загружаются чаты: незнакомые объекты сервера (TL), ошибки запросов (в том числе те, что MTProto повторяет сам) и ответ, который клиент не смог разобрать. Отправьте отчёт и файл ответа разработчику.",
        "Shows why chats do not load: server objects this client does not know (TL), request errors (including those MTProto retries by itself) and a reply the client could not parse. Send the report and the reply file to the developer.")))
    return entries
}

func staticGramSettingsController(context: AccountContext) -> ViewController {
    let initialState = SGSettingsState(copied: false)
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((SGSettingsState) -> SGSettingsState) -> Void = { f in
        statePromise.set(stateValue.modify { f($0) })
    }
    let tick = ValuePromise<Int>(0, ignoreRepeated: false)
    let tickValue = Atomic<Int>(value: 0)
    let refreshUI: () -> Void = {
        tick.set(tickValue.modify { $0 + 1 })
    }

    var presentControllerImpl: ((UIViewController) -> Void)?

    let arguments = SGSettingsArguments(toggle: { key, value in
        // posts sgSettingsDidChangeNotification: open chat lists and chats re-lay out on it
        sgSetSetting(key, value)
        refreshUI()
    }, refreshBadges: {
        sgRefreshBadgesNow()
        refreshUI()
        for delay in [1.5, 4.0, 10.0] {
            Queue.mainQueue().after(delay, {
                refreshUI()
            })
        }
    }, copyDiagnostics: {
        UIPasteboard.general.string = sgDiagnosticsReport(accountPeerId: context.account.peerId)
        updateState { state in
            var state = state
            state.copied = true
            return state
        }
        Queue.mainQueue().after(2.0, {
            updateState { state in
                var state = state
                state.copied = false
                return state
            }
        })
    }, clearDiagnostics: {
        sgDiagClear()
        sgClearFailedResponse()
        refreshUI()
    }, shareFailedResponse: {
        guard let failed = sgFailedResponseInfo() else {
            return
        }
        presentControllerImpl?(UIActivityViewController(activityItems: [failed.fileURL], applicationActivities: nil))
    })

    let notifications: Signal<Void, NoError> = Signal { subscriber in
        let center = NotificationCenter.default
        var tokens: [NSObjectProtocol] = []
        for name in [sgBadgesDidUpdateNotification, sgSettingsDidChangeNotification, sgDiagnosticsDidChangeNotification] {
            tokens.append(center.addObserver(forName: name, object: nil, queue: OperationQueue.main, using: { _ in
                subscriber.putNext(Void())
            }))
        }
        subscriber.putNext(Void())
        return ActionDisposable {
            for token in tokens {
                center.removeObserver(token)
            }
        }
    }

    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, statePromise.get(), tick.get(), notifications)
    |> map { presentationData, state, _, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text("StaticGram"), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: sgSettingsEntries(presentationData: presentationData, state: state, accountPeerId: context.account.peerId), style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentControllerImpl = { [weak controller] presented in
        guard let controller else {
            return
        }
        // the share sheet is a popover on iPad
        presented.popoverPresentationController?.sourceView = controller.view
        presented.popoverPresentationController?.sourceRect = CGRect(x: controller.view.bounds.midX, y: controller.view.bounds.midY, width: 1.0, height: 1.0)
        controller.present(presented, animated: true, completion: nil)
    }
    return controller
}
