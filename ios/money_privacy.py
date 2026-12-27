"""Install the Money row alongside Gifts in Telegram-iOS 13.3 SettingsUI."""

privacy = "submodules/SettingsUI/Sources/Privacy and Security/PrivacyAndSecurityController.swift"

replace(privacy, "    let openGiftsPrivacy: () -> Void\n",
        "    let openGiftsPrivacy: () -> Void\n    let openMoneyPrivacy: () -> Void\n")
replace(privacy, "openGiftsPrivacy: @escaping () -> Void) {",
        "openMoneyPrivacy: @escaping () -> Void, openGiftsPrivacy: @escaping () -> Void) {")
replace(privacy, "        self.openGiftsPrivacy = openGiftsPrivacy",
        "        self.openGiftsPrivacy = openGiftsPrivacy\n        self.openMoneyPrivacy = openMoneyPrivacy")

replace(privacy, "    case giftsAutoSavePrivacy(PresentationTheme, String, String)\n",
        "    case giftsAutoSavePrivacy(PresentationTheme, String, String)\n"
        "    case moneyPrivacy(PresentationTheme, String, String)\n")
replace(privacy, ".giftsAutoSavePrivacy, .selectivePrivacyInfo:",
        ".giftsAutoSavePrivacy, .moneyPrivacy, .selectivePrivacyInfo:")

# The list compares entries by stableId. Make space between Gifts and Birthday.
for stable_id in reversed(range(16, 34)):
    replace(privacy, f"                return {stable_id}\n", f"                return {stable_id + 1}\n")
replace(privacy, "            case .birthdayPrivacy:\n",
        "            case .moneyPrivacy:\n                return 16\n            case .birthdayPrivacy:\n")

replace(privacy, "            case let .selectivePrivacyInfo(lhsTheme, lhsText):",
        """            case let .moneyPrivacy(lhsTheme, lhsText, lhsValue):
                if case let .moneyPrivacy(rhsTheme, rhsText, rhsValue) = rhs {
                    return lhsTheme === rhsTheme && lhsText == rhsText && lhsValue == rhsValue
                }
                return false
            case let .selectivePrivacyInfo(lhsTheme, lhsText):""")
replace(privacy, "            case let .selectivePrivacyInfo(_, text):",
        """            case let .moneyPrivacy(_, text, value):
                return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: text, label: value, sectionId: self.section, style: .blocks, action: {
                    arguments.openMoneyPrivacy()
                })
            case let .selectivePrivacyInfo(_, text):""")

replace(privacy, "private struct PrivacyAndSecurityControllerState: Equatable {",
        "private struct PrivacyAndSecurityControllerState: Equatable {\n"
        "    var moneyPrivacy = XGMoneyPrivacyState()")
# Both loaded and loading branches get the independent sgcard value.
replace(privacy, "        entries.append(.birthdayPrivacy(",
        "        entries.append(.moneyPrivacy(presentationData.theme, state.moneyPrivacy.title(presentationData.strings), state.moneyPrivacy.label(presentationData.strings)))\n"
        "        entries.append(.birthdayPrivacy(", count=2)
replace(privacy, "    let actionsDisposable = DisposableSet()",
        """    let actionsDisposable = DisposableSet()
    let moneyPrivacy = XGMoneyPrivacyModel(account: context.account)
    actionsDisposable.add(moneyPrivacy.state.start(next: { value in
        updateState { state in
            var state = state
            state.moneyPrivacy = value
            return state
        }
    }))""")
replace(privacy, "    }, openGiftsPrivacy: { [currentInfoDisposable] in",
        """    }, openMoneyPrivacy: {
        pushControllerImpl?(xgMoneyPrivacyController(context: context, model: moneyPrivacy), true)
    }, openGiftsPrivacy: { [currentInfoDisposable] in""")
