import Foundation
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext

private extension XGMoneyPrivacyMode {
    func title(ru: Bool) -> String {
        switch self {
        case .everybody: return ru ? "Все" : "Everybody"
        case .contacts: return ru ? "Контакты" : "Contacts"
        case .nobody: return ru ? "Никто" : "Nobody"
        }
    }
}

struct XGMoneyPrivacyState: Equatable {
    var mode: XGMoneyPrivacyMode?
    var busy = false
    var failed = false

    func title(_ strings: PresentationStrings) -> String {
        return strings.baseLanguageCode.hasPrefix("ru") ? "Деньги" : "Money"
    }

    func label(_ strings: PresentationStrings) -> String {
        let ru = strings.baseLanguageCode.hasPrefix("ru")
        if let mode = self.mode { return mode.title(ru: ru) }
        if self.failed { return ru ? "Ошибка загрузки" : "Failed to load" }
        return strings.Channel_NotificationLoading
    }
}

// Both controllers observe the same confirmed value, even after navigating back.
final class XGMoneyPrivacyModel {
    private let account: Account
    private let request = MetaDisposable()
    private var current = XGMoneyPrivacyState()
    private let promise = ValuePromise(XGMoneyPrivacyState(), ignoreRepeated: true)
    var state: Signal<XGMoneyPrivacyState, NoError> { return self.promise.get() }

    init(account: Account) {
        self.account = account
        self.refresh()
    }

    deinit {
        self.request.dispose()
    }

    func refresh() {
        self.perform(xgGetMoneyPrivacy(account: self.account))
    }

    func select(_ mode: XGMoneyPrivacyMode) {
        guard let current = self.current.mode, current != mode else { return }
        self.perform(xgSetMoneyPrivacy(account: self.account, mode: mode))
    }

    private func perform(_ signal: Signal<XGMoneyPrivacyMode, SGMoneyError>) {
        guard !self.current.busy else { return }
        self.current.busy = true
        self.current.failed = false
        self.promise.set(self.current)
        self.request.set((signal |> deliverOnMainQueue).start(next: { [weak self] mode in
            guard let self else { return }
            self.current = XGMoneyPrivacyState(mode: mode)
            self.promise.set(self.current)
        }, error: { [weak self] _ in
            guard let self else { return }
            self.current.busy = false
            self.current.failed = true
            self.promise.set(self.current)
        }))
    }
}

private enum XGMoneyPrivacyEntry: ItemListNodeEntry {
    case header(String)
    case option(XGMoneyPrivacyMode, String, Bool, Bool)
    case info(String)
    case retry(String)

    var section: ItemListSectionId { return 0 }

    var stableId: Int32 {
        switch self {
        case .header: return 0
        case let .option(mode, _, _, _): return 1 + Int32(mode.rawValue)
        case .info: return 4
        case .retry: return 5
        }
    }

    static func < (lhs: XGMoneyPrivacyEntry, rhs: XGMoneyPrivacyEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let model = arguments as! XGMoneyPrivacyModel
        switch self {
        case let .header(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, multiline: true, sectionId: self.section)
        case let .option(mode, text, checked, enabled):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: text, style: .left, checked: checked, enabled: enabled, zeroSeparatorInsets: false, sectionId: self.section, action: {
                model.select(mode)
            })
        case let .info(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .retry(text):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: text, kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                model.refresh()
            })
        }
    }
}

func xgMoneyPrivacyController(context: AccountContext, model: XGMoneyPrivacyModel) -> ViewController {
    model.refresh()
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, model.state)
    |> map { presentation, state -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let strings = presentation.strings
        let ru = strings.baseLanguageCode.hasPrefix("ru")
        let data = ItemListPresentationData(presentation)
        let activity = state.busy ? ItemListNavigationButton(content: .none, style: .activity, enabled: true, action: {}) : nil
        let controller = ItemListControllerState(presentationData: data, title: .text(state.title(strings)), leftNavigationButton: nil, rightNavigationButton: activity, backNavigationButton: ItemListBackButton(title: strings.Common_Back), animateChanges: false)
        var entries: [XGMoneyPrivacyEntry] = [
            .header(ru ? "Кто может отправлять мне деньги?" : "Who can send me money?")
        ]
        for mode in XGMoneyPrivacyMode.allCases {
            entries.append(.option(mode, mode.title(ru: ru), state.mode == mode, state.mode != nil && !state.busy))
        }
        if state.failed {
            entries.append(.info(ru ? "Не удалось обновить настройку." : "Could not update this setting."))
            entries.append(.retry(ru ? "Загрузить снова" : "Reload"))
        } else {
            entries.append(.info(ru
                ? "Настройка действует для переводов звёзд и GRAM. Индивидуальные исключения сохраняются и продолжают действовать при любом выборе."
                : "This setting applies to Stars and GRAM transfers. Individual exceptions are kept and still apply to every option."))
        }
        let list = ItemListNodeState(presentationData: data, entries: entries, style: .blocks, animateChanges: false)
        return (controller, (list, model))
    }
    return ItemListController(context: context, state: signal)
}
