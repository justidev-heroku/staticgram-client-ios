import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramPresentationData
import PresentationDataUtils
import TelegramUpdateUI

// StaticGram: small TelegramUI helpers (APNs environment, sg://update).

// APNs environment of the installed build. A sideloaded / re-signed build carries a development profile
// (aps-environment = development) and gets sandbox device tokens; registering them as production makes the
// server's APNs sender (gramsrv nativepush, account.registerDevice token_type 1, app_sandbox) push to the
// wrong gateway. App Store / no profile = production.
let sgApsSandbox: Bool = {
    #if DEBUG
    return true
    #else
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let data = try? Data(contentsOf: url) else {
        return false
    }
    guard let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8), options: [], in: start.lowerBound ..< data.endIndex) else {
        return false
    }
    let plistData = data.subdata(in: start.lowerBound ..< end.upperBound)
    guard let plist = (try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)) as? [String: Any], let entitlements = plist["Entitlements"] as? [String: Any] else {
        return false
    }
    return (entitlements["aps-environment"] as? String) == "development"
    #endif
}()

// sg://update and sg:update (Android LaunchActivity checkAppUpdate): asks the server for an update now.
func sgIsUpdateCheckUrl(_ url: String) -> Bool {
    let lower = url.lowercased()
    return lower == "sg:update" || lower == "sg://update" || lower.hasPrefix("sg://update/") || lower.hasPrefix("sg://update?") || lower.hasPrefix("sg:update?")
}

func sgOpenAppUpdateCheck(context: AccountContext) {
    let _ = (sgCheckAppUpdate(account: context.account)
    |> deliverOnMainQueue).start(next: { result in
        if case let .response(.some(info)) = result {
            let controller = updateInfoController(context: context, appUpdateInfo: info)
            context.sharedContext.mainWindow?.present(controller, on: .update)
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let ru = presentationData.strings.baseLanguageCode.hasPrefix("ru")
        if case .unavailable = result {
            context.sharedContext.presentGlobalController(textAlertController(context: context, title: nil, text: ru ? "Не удалось проверить обновление." : "Could not check for an update.", actions: [
                TextAlertAction(type: .genericAction, title: ru ? "Повторить" : "Try Again", action: { sgOpenAppUpdateCheck(context: context) }),
                TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Cancel, action: {})
            ]), nil)
            return
        }
        let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
        let text = ru ? "У вас последняя версия StaticGram (\(version))." : "You have the latest version of StaticGram (\(version))."
        context.sharedContext.presentGlobalController(textAlertController(context: context, title: nil, text: text, actions: [
            TextAlertAction(type: .genericAction, title: ru ? "Страница загрузки" : "Download page", action: {
                context.sharedContext.applicationBindings.openUrl("https://dl.staticgram.top/")
            }),
            TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
        ]), nil)
    })
}
