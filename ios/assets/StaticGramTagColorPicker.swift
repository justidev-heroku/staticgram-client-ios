import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PeerInfoData
import PresentationDataUtils

public func sgPresentMemberTagColorPicker(context: AccountContext, channel: TelegramChannel, member: PeerInfoMember) {
    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
    let ru = strings.baseLanguageCode.hasPrefix("ru")
    let choices: [(String, UInt32)] = [
        (ru ? "Красный" : "Red", 0xe94e67),
        (ru ? "Оранжевый" : "Orange", 0xed873d),
        (ru ? "Зелёный" : "Green", 0x47a961),
        (ru ? "Синий" : "Blue", 0x4789e9),
        (ru ? "Фиолетовый" : "Purple", 0x9a6be6),
        (ru ? "Розовый" : "Pink", 0xde6bac)
    ]
    let current = sgMemberTagColor(account: context.account, channel: channel, userId: member.id)
    func save(_ color: UInt32?) {
        let _ = (sgSetMemberTagColor(account: context.account, channel: channel, member: member.peer, color: color)
        |> deliverOnMainQueue).start(error: { error in
            let description: String
            switch error {
            case let .server(code): description = code
            case .unavailable: description = ru ? "Не удалось сохранить цвет." : "Could not save the color."
            }
            context.sharedContext.presentGlobalController(textAlertController(context: context, title: nil, text: description, actions: [
                TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})
            ]), nil)
        })
    }
    var actions = choices.map { title, value in
        TextAlertAction(type: .genericAction, title: current == value ? "✓ \(title)" : title, action: { save(value) })
    }
    actions.append(TextAlertAction(type: .genericAction, title: ru ? "Цвет по умолчанию" : "Default Color", action: { save(nil) }))
    actions.append(TextAlertAction(type: .defaultAction, title: strings.Common_Cancel, action: {}))
    context.sharedContext.presentGlobalController(textAlertController(context: context, title: ru ? "Цвет тега" : "Tag Color", text: member.rank ?? "", actions: actions, actionLayout: .vertical), nil)
}
