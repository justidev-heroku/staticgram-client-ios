import Display
import SwiftSignalKit
import TelegramCore
import PresentationDataUtils
import AccountContext

public func sgOpenMoneyPrivacySettings(
    context: AccountContext,
    focusOnItemTag: SelectivePrivacyEntryTag? = nil,
    push: @escaping (ViewController) -> Void,
    present: @escaping (ViewController) -> Void,
    updated: @escaping (SelectivePrivacySettings) -> Void = { _ in }
) -> Disposable {
    return (sgMoneyPrivacy(account: context.account)
    |> deliverOnMainQueue).start(next: { settings in
        updated(settings)
        push(selectivePrivacySettingsController(context: context, kind: .moneyTransfers, current: settings,
            focusOnItemTag: focusOnItemTag, updated: { saved, _, _, _ in updated(saved) }))
    }, error: { _ in
        let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
        let ru = strings.baseLanguageCode.hasPrefix("ru")
        present(textAlertController(context: context, title: nil,
            text: ru ? "Не удалось загрузить правила переводов." : "Could not load money transfer privacy.",
            actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]))
    })
}
