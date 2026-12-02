import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext
import PromptUI
import PeerInfoPanes

// StaticGram: Settings > Money (port of Android SGMoneyActivity). Custodial GRAM and Stars on the
// StaticGram server: balances, send to a user, send GRAM to an address, who may send me money.
// Network side: TelegramCore/StaticGramMoney.swift.

private enum SGMoneyCurrency: Equatable {
    case gram
    case stars
}

private enum SGMoneyAction: Equatable {
    case refresh
    case walletCards
    case domains
    case collectibles
    case sendGramToUser
    case sendGramToAddress
    case gramHistory
    case sendStarsToUser
    case starsHistory
}

private final class SGMoneyArguments {
    let action: (SGMoneyAction) -> Void
    let setPrivacy: (SGMoneyPrivacy) -> Void

    init(action: @escaping (SGMoneyAction) -> Void, setPrivacy: @escaping (SGMoneyPrivacy) -> Void) {
        self.action = action
        self.setPrivacy = setPrivacy
    }
}

private enum SGMoneySection: Int32 {
    case gram
    case stars
    case privacy
}

private enum SGMoneyEntry: ItemListNodeEntry {
    case header(Int32, SGMoneySection, String)
    case info(Int32, SGMoneySection, String, String)
    case action(Int32, SGMoneySection, SGMoneyAction, String, Bool)
    case privacy(Int32, SGMoneyPrivacy, String, Bool, Bool)
    case footer(Int32, SGMoneySection, String)

    var section: ItemListSectionId {
        switch self {
        case let .header(_, section, _), let .info(_, section, _, _), let .action(_, section, _, _, _), let .footer(_, section, _):
            return section.rawValue
        case .privacy:
            return SGMoneySection.privacy.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case let .header(id, _, _), let .info(id, _, _, _), let .action(id, _, _, _, _), let .privacy(id, _, _, _, _), let .footer(id, _, _):
            return id
        }
    }

    static func <(lhs: SGMoneyEntry, rhs: SGMoneyEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! SGMoneyArguments
        switch self {
        case let .header(_, _, text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .info(_, _, title, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: label, sectionId: self.section, style: .blocks, disclosureStyle: .none, action: nil)
        case let .action(_, _, action, title, enabled):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: enabled ? .generic : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                if enabled {
                    arguments.action(action)
                }
            })
        case let .privacy(_, value, title, checked, enabled):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: title, style: .left, checked: checked, enabled: enabled, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.setPrivacy(value)
            })
        case let .footer(_, _, text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

private enum SGMoneyLoad<T: Equatable>: Equatable {
    case loading
    case loaded(T)
    case failed(String)
}

private struct SGMoneyState: Equatable {
    var gram: SGMoneyLoad<SGMoneyBalance> = .loading
    var privacy: SGMoneyLoad<SGMoneyPrivacy> = .loading
    var sending: Bool = false
    var savingPrivacy: Bool = false
}

private func sgT(_ ru: Bool, _ ruText: String, _ enText: String) -> String {
    return ru ? ruText : enText
}

private func sgMoneyEntries(presentationData: PresentationData, state: SGMoneyState, stars: StarsAmount?, hasStarsContext: Bool, hasTonContext: Bool) -> [SGMoneyEntry] {
    let ru = presentationData.strings.baseLanguageCode.hasPrefix("ru")
    var entries: [SGMoneyEntry] = []

    let gramLabel: String
    switch state.gram {
    case .loading:
        gramLabel = "…"
    case let .loaded(balance):
        gramLabel = "\(sgFormatGram(balance.total)) GRAM"
    case let .failed(text):
        gramLabel = text
    }
    entries.append(.action(-1, .gram, .walletCards, sgT(ru, "Карточки балансов", "Balance Cards"), true))
    entries.append(.action(7, .gram, .domains, sgT(ru, "Домены .ton", ".ton Domains"), true))
    entries.append(.action(8, .gram, .collectibles, sgT(ru, "Коллекционные NFT", "Collectibles"), true))
    entries.append(.header(0, .gram, "GRAM"))
    entries.append(.info(1, .gram, sgT(ru, "Баланс", "Balance"), gramLabel))
    entries.append(.action(2, .gram, .sendGramToUser, sgT(ru, "Отправить пользователю", "Send to User"), !state.sending))
    entries.append(.action(3, .gram, .sendGramToAddress, sgT(ru, "Отправить на адрес", "Send to Address"), !state.sending))
    if hasTonContext {
        entries.append(.action(4, .gram, .gramHistory, sgT(ru, "История операций", "Transactions"), true))
    }
    entries.append(.action(5, .gram, .refresh, sgT(ru, "Обновить", "Refresh"), true))
    entries.append(.footer(6, .gram, sgT(ru,
        "Перевод пользователю StaticGram приходит мгновенно и без комиссии. Минимум 0.01 GRAM.",
        "Transfers to StaticGram users are instant and free. Minimum 0.01 GRAM.")))

    entries.append(.header(10, .stars, sgT(ru, "ЗВЁЗДЫ", "STARS")))
    entries.append(.info(11, .stars, sgT(ru, "Баланс", "Balance"), stars.map { "\($0.value) ⭐️" } ?? (hasStarsContext ? "…" : "—")))
    entries.append(.action(12, .stars, .sendStarsToUser, sgT(ru, "Отправить звёзды пользователю", "Send Stars to User"), !state.sending))
    if hasStarsContext {
        entries.append(.action(13, .stars, .starsHistory, sgT(ru, "История операций", "Transactions"), true))
    }

    entries.append(.header(20, .privacy, sgT(ru, "КТО МОЖЕТ ПЕРЕВОДИТЬ МНЕ ДЕНЬГИ", "WHO CAN SEND ME MONEY")))
    var current: SGMoneyPrivacy?
    if case let .loaded(value) = state.privacy {
        current = value
    }
    let enabled = current != nil && !state.savingPrivacy
    entries.append(.privacy(21, .everybody, sgT(ru, "Все", "Everybody"), current == .everybody, enabled))
    entries.append(.privacy(22, .contacts, sgT(ru, "Мои контакты", "My Contacts"), current == .contacts, enabled))
    entries.append(.privacy(23, .nobody, sgT(ru, "Никто", "Nobody"), current == .nobody, enabled))
    let privacyFooter: String
    if case let .failed(text) = state.privacy {
        privacyFooter = sgT(ru, "Не удалось загрузить: ", "Failed to load: ") + text
    } else {
        privacyFooter = sgT(ru, "Относится и к GRAM, и к звёздам.", "Applies to both GRAM and Stars.")
    }
    entries.append(.footer(24, .privacy, privacyFooter))
    return entries
}

public func staticGramMoneyController(context: AccountContext) -> ViewController {
    let statePromise = ValuePromise(SGMoneyState(), ignoreRepeated: true)
    let stateValue = Atomic(value: SGMoneyState())
    let updateState: ((inout SGMoneyState) -> Void) -> Void = { f in
        statePromise.set(stateValue.modify { state in
            var state = state
            f(&state)
            return state
        })
    }

    var pushImpl: ((ViewController) -> Void)?
    var presentImpl: ((ViewController) -> Void)?
    var presentUIKitImpl: ((UIViewController) -> Void)?

    let presentationData: () -> PresentationData = {
        return context.sharedContext.currentPresentationData.with { $0 }
    }
    let isRussian: () -> Bool = {
        return presentationData().strings.baseLanguageCode.hasPrefix("ru")
    }

    let balanceDisposable = MetaDisposable()
    let privacyDisposable = MetaDisposable()
    let actionDisposable = MetaDisposable()

    let reloadBalance: () -> Void = {
        updateState { $0.gram = .loading }
        balanceDisposable.set((sgMoneyGramBalance(account: context.account)
        |> deliverOnMainQueue).start(next: { balance in
            updateState { $0.gram = .loaded(balance) }
        }, error: { error in
            updateState { $0.gram = .failed(sgMoneyErrorText(error, russian: isRussian())) }
        }))
        context.starsContext?.load(force: true)
    }
    let reloadPrivacy: () -> Void = {
        privacyDisposable.set((sgMoneyPrivacy(account: context.account)
        |> deliverOnMainQueue).start(next: { value in
            updateState { $0.privacy = .loaded(value) }
        }, error: { error in
            updateState { $0.privacy = .failed(sgMoneyErrorText(error, russian: isRussian())) }
        }))
    }

    let showAlert: (String?, String) -> Void = { title, text in
        presentImpl?(textAlertController(context: context, title: title, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData().strings.Common_OK, action: {})]))
    }

    // amount -> comment -> confirmation -> request
    let askAmountAndSend: (SGMoneyCurrency, String, @escaping (Int64, String) -> Signal<SGMoneySendResult, SGMoneyError>) -> Void = { currency, recipient, perform in
        let ru = isRussian()
        let unit = currency == .gram ? "GRAM" : sgT(ru, "звёзд", "Stars")
        presentImpl?(promptController(context: context, text: sgT(ru, "Сумма", "Amount") + " (\(unit))", subtitle: recipient, value: nil, placeholder: currency == .gram ? "0.01" : "1", characterLimit: 24, apply: { value in
            guard let value else {
                return
            }
            let amount: Int64?
            switch currency {
            case .gram:
                amount = sgParseGram(value)
            case .stars:
                amount = Int64(value.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            guard let amount, amount > 0 else {
                showAlert(nil, sgT(ru, "Неверная сумма.", "Invalid amount."))
                return
            }
            if currency == .gram && amount < sgMinGramTransfer {
                showAlert(nil, sgMoneyErrorText(.server("GRAM_AMOUNT_TOO_SMALL"), russian: ru))
                return
            }
            if currency == .stars && amount > sgMaxStarsTransfer {
                showAlert(nil, sgMoneyErrorText(.server("STARS_AMOUNT_INVALID"), russian: ru))
                return
            }
            let amountText = currency == .gram ? "\(sgFormatGram(amount)) GRAM" : "\(amount) ⭐️"
            Queue.mainQueue().after(0.35, {
                presentImpl?(promptController(context: context, text: sgT(ru, "Комментарий (необязательно)", "Comment (optional)"), subtitle: amountText, value: nil, characterLimit: sgMaxMoneyComment, displayCharacterLimit: true, apply: { comment in
                    guard let comment else {
                        return
                    }
                    let comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
                    let text = sgT(ru, "Отправить \(amountText) → \(recipient)?", "Send \(amountText) to \(recipient)?") + (comment.isEmpty ? "" : "\n«\(comment)»")
                    Queue.mainQueue().after(0.35, {
                        presentImpl?(textAlertController(context: context, title: sgT(ru, "Подтверждение", "Confirm"), text: text, actions: [
                            TextAlertAction(type: .genericAction, title: presentationData().strings.Common_Cancel, action: {}),
                            TextAlertAction(type: .defaultAction, title: sgT(ru, "Отправить", "Send"), action: {
                                updateState { $0.sending = true }
                                actionDisposable.set((perform(amount, comment)
                                |> deliverOnMainQueue).start(next: { result in
                                    updateState { $0.sending = false }
                                    reloadBalance()
                                    let done = result.replayed ? sgT(ru, "Этот перевод уже был выполнен.", "This transfer was already made.") : sgT(ru, "Отправлено: \(amountText)", "Sent: \(amountText)")
                                    let fee = result.fee > 0 ? sgT(ru, "\nКомиссия: \(sgFormatGram(result.fee)) GRAM", "\nFee: \(sgFormatGram(result.fee)) GRAM") : ""
                                    showAlert(nil, done + fee)
                                }, error: { error in
                                    updateState { $0.sending = false }
                                    showAlert(nil, sgMoneyErrorText(error, russian: ru))
                                }))
                            })
                        ]))
                    })
                }))
            })
        }))
    }

    let pickUser: (@escaping (EnginePeer) -> Void) -> Void = { completion in
        let controller = context.sharedContext.makeContactSelectionController(ContactSelectionControllerParams(context: context, title: { strings in
            return strings.baseLanguageCode.hasPrefix("ru") ? "Кому" : "Recipient"
        }))
        pushImpl?(controller)
        let _ = (controller.result
        |> take(1)
        |> deliverOnMainQueue).start(next: { result in
            guard let (peers, _, _, _, _, _) = result, let first = peers.first, case let .peer(peer, _, _) = first, case let .user(user) = peer else {
                return
            }
            if user.botInfo != nil {
                showAlert(nil, sgMoneyErrorText(.server("USER_IS_BOT"), russian: isRussian()))
                return
            }
            Queue.mainQueue().after(0.4, {
                completion(peer)
            })
        })
    }

    let arguments = SGMoneyArguments(action: { action in
        let ru = isRussian()
        switch action {
        case .collectibles:
            presentUIKitImpl?(sgCollectiblesController(context: context))
        case .domains:
            presentUIKitImpl?(sgDomainsController(context: context))
        case .walletCards:
            sgOpenWalletCards(context: context, peerId: context.account.peerId)
        case .refresh:
            reloadBalance()
            reloadPrivacy()
        case .sendGramToUser:
            pickUser { peer in
                askAmountAndSend(.gram, peer.debugDisplayTitle, { amount, comment in
                    return sgMoneySendGram(account: context.account, peerId: peer.id, amount: amount, comment: comment)
                })
            }
        case .sendStarsToUser:
            pickUser { peer in
                askAmountAndSend(.stars, peer.debugDisplayTitle, { amount, comment in
                    return sgMoneySendStars(account: context.account, peerId: peer.id, amount: amount, comment: comment)
                })
            }
        case .sendGramToAddress:
            presentImpl?(promptController(context: context, text: sgT(ru, "Адрес получателя", "Recipient Address"), value: nil, placeholder: "UQ…", characterLimit: 128, apply: { value in
                guard let address = value?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty else {
                    return
                }
                let short = address.count > 14 ? String(address.prefix(6)) + "…" + String(address.suffix(6)) : address
                Queue.mainQueue().after(0.35, {
                    askAmountAndSend(.gram, short, { amount, comment in
                        return sgMoneySendGramToAddress(account: context.account, address: address, amount: amount, comment: comment)
                    })
                })
            }))
        case .gramHistory:
            if let tonContext = context.tonContext {
                pushImpl?(context.sharedContext.makeStarsTransactionsScreen(context: context, starsContext: tonContext))
            }
        case .starsHistory:
            if let starsContext = context.starsContext {
                pushImpl?(context.sharedContext.makeStarsTransactionsScreen(context: context, starsContext: starsContext))
            }
        }
    }, setPrivacy: { value in
        guard case let .loaded(current) = stateValue.with({ $0.privacy }), current != value else {
            return
        }
        updateState {
            $0.savingPrivacy = true
            $0.privacy = .loaded(value)
        }
        privacyDisposable.set((sgMoneySetPrivacy(account: context.account, value: value)
        |> deliverOnMainQueue).start(next: { saved in
            updateState {
                $0.savingPrivacy = false
                $0.privacy = .loaded(saved)
            }
        }, error: { error in
            updateState {
                $0.savingPrivacy = false
                $0.privacy = .loaded(current)
            }
            showAlert(nil, sgMoneyErrorText(error, russian: isRussian()))
        }))
    })

    let starsBalance: Signal<StarsAmount?, NoError>
    if let starsContext = context.starsContext {
        starsBalance = starsContext.state
        |> map { state -> StarsAmount? in
            return state?.balance
        }
        |> distinctUntilChanged
    } else {
        starsBalance = .single(nil)
    }

    let hasStarsContext = context.starsContext != nil
    let hasTonContext = context.tonContext != nil
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, statePromise.get(), starsBalance)
    |> map { presentationData, state, stars -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let ru = presentationData.strings.baseLanguageCode.hasPrefix("ru")
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(sgT(ru, "Деньги", "Money")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: sgMoneyEntries(presentationData: presentationData, state: state, stars: stars, hasStarsContext: hasStarsContext, hasTonContext: hasTonContext), style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }
    |> afterDisposed {
        balanceDisposable.dispose()
        privacyDisposable.dispose()
        actionDisposable.dispose()
    }

    let controller = ItemListController(context: context, state: signal)
    pushImpl = { [weak controller] pushed in
        controller?.push(pushed)
    }
    presentUIKitImpl = { [weak controller] presented in
        controller?.present(presented, animated: true)
    }
    presentImpl = { [weak controller] presented in
        controller?.present(presented, in: .window(.root))
    }
    reloadBalance()
    reloadPrivacy()
    return controller
}
