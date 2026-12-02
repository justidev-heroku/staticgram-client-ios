import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import AccountContext

private enum SGStarsReceiptEntry: ItemListNodeEntry {
    case amount(String)
    case detail(Int32, String, String)
    case literal(Int32, String, String)
    case copy(String, String)

    var section: ItemListSectionId { return 0 }

    var stableId: Int32 {
        switch self {
        case .amount: return 0
        case let .detail(id, _, _), let .literal(id, _, _): return id
        case .copy: return 10
        }
    }

    static func < (lhs: SGStarsReceiptEntry, rhs: SGStarsReceiptEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        switch self {
        case let .amount(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .detail(_, title, value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, disclosureStyle: .none, action: nil)
        case let .literal(_, title, value):
            return ItemListTextItem(presentationData: presentationData, text: .plain(title + "\n" + value), sectionId: self.section)
        case let .copy(title, value):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                UIPasteboard.general.string = value
            })
        }
    }
}

func staticGramStarsReceiptController(context: AccountContext, receipt: SGStarsTransferReceipt, peer: String?, timestamp: Int32) -> ViewController {
    let signal = context.sharedContext.presentationData
    |> map { presentation -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let ru = presentation.strings.baseLanguageCode.hasPrefix("ru")
        let title = ru ? "Чек перевода звёзд" : "Stars Transfer Receipt"
        let amount = receipt.amount.formatted() + " ★"
        var entries: [SGStarsReceiptEntry] = [
            .amount(amount),
            .detail(1, ru ? "Операция" : "Transfer", receipt.outgoing ? (ru ? "Отправлено" : "Sent") : (ru ? "Получено" : "Received"))
        ]
        if let peer, !peer.isEmpty {
            entries.append(.detail(2, receipt.outgoing ? (ru ? "Кому" : "To") : (ru ? "От кого" : "From"), peer))
        }
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let dateText = DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short)
        entries.append(.detail(3, ru ? "Дата" : "Date", dateText))
        if let comment = receipt.comment, !comment.isEmpty {
            entries.append(.literal(4, ru ? "Комментарий" : "Comment", comment))
        }
        if !receipt.transactionId.isEmpty {
            entries.append(.literal(5, ru ? "ID операции" : "Transaction ID", receipt.transactionId))
            entries.append(.copy(ru ? "Скопировать ID" : "Copy Transaction ID", receipt.transactionId))
        }
        let listPresentation = ItemListPresentationData(presentation)
        return (ItemListControllerState(presentationData: listPresentation, title: .text(title), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentation.strings.Common_Back)),
            (ItemListNodeState(presentationData: listPresentation, entries: entries, style: .blocks, animateChanges: false), ()))
    }
    return ItemListController(context: context, state: signal)
}
