"""Patch the native Telegram editor to handle StaticGram's money privacy key."""


def apply_money_privacy_patches(read, write, replace, copy_asset):
    core = "submodules/TelegramCore/Sources/TelegramEngine/Privacy/UpdatedAccountPrivacySettings.swift"
    copy_asset("StaticGramMoneyPrivacy.swift", "submodules/TelegramCore/Sources/StaticGramMoneyPrivacy.swift")
    replace(core,
            "private func apiInputUsers(transaction: Transaction, peerIds: [PeerId]) -> [Api.InputUser] {",
            "private func apiInputUsers(transaction: Transaction, peerIds: [PeerId], fallbackPeers: [PeerId: SelectivePrivacyPeer], accountPeerId: PeerId?) -> [Api.InputUser] {")
    replace(core,
            "        if let peer = transaction.getPeer(peerId), let inputUser = apiInputUser(peer) {\n"
            "            result.append(inputUser)\n        }",
            "        if peerId == accountPeerId {\n"
            "            result.append(.inputUserSelf)\n"
            "        } else if let inputUser = transaction.getPeer(peerId).flatMap(apiInputUser) ?? fallbackPeers[peerId].flatMap({ apiInputUser($0.peer) }) {\n"
            "            result.append(inputUser)\n        }")
    source = read(core)
    start = source.index("        var rules: [Api.InputPrivacyRule] = []", source.index("func _internal_updateSelectiveAccountPrivacySettings"))
    end = source.index("        return account.network.request", start)
    body = "\n".join(line[4:] if line.startswith("    ") else line for line in source[start:end].splitlines())
    for name in ("enablePeers", "disablePeers"):
        body = body.replace(f"peerIds: {name}.users)", f"peerIds: {name}.users, fallbackPeers: fallbackPeers, accountPeerId: accountPeerId)")
    source = source[:start] + "        let rules = apiSelectivePrivacyRules(transaction: transaction, settings: settings)\n" + source[end:]
    anchor = "func _internal_updateSelectiveAccountPrivacySettings("
    source = source.replace(anchor,
                            "func apiSelectivePrivacyRules(transaction: Transaction, settings: SelectivePrivacySettings, fallbackPeers: [PeerId: SelectivePrivacyPeer] = [:], accountPeerId: PeerId? = nil) -> [Api.InputPrivacyRule] {\n"
                            + body + "\n    return rules\n}\n\n" + anchor, 1)
    write(core, source)

    replace("submodules/AccountContext/Sources/PeerSelectionController.swift",
            "    case giftsAutoSave\n}", "    case giftsAutoSave\n    case moneyTransfers\n}")

    settings = "submodules/SettingsUI/Sources/Privacy and Security/"
    editor = settings + "SelectivePrivacySettingsController.swift"
    copy_asset("StaticGramMoneyPrivacyController.swift", settings + "StaticGramMoneyPrivacyController.swift")
    replace(editor,
            "        case .giftsAutoSave:\n            settingTitle",
            "        case .moneyTransfers:\n"
            "            let ru = presentationData.strings.baseLanguageCode.hasPrefix(\"ru\")\n"
            "            settingTitle = ru ? \"Кто может отправлять мне деньги\" : \"Who Can Send Me Money\"\n"
            "            settingInfoText = ru ? \"Правило действует для переводов GRAM и звёзд.\" : \"Applies to GRAM and Stars transfers.\"\n"
            "            disableForText = presentationData.strings.Privacy_GroupsAndChannels_NeverAllow\n"
            "            enableForText = presentationData.strings.Privacy_GroupsAndChannels_AlwaysAllow\n"
            "        case .giftsAutoSave:\n            settingTitle")
    replace(editor,
            "    var permisisonsEnabled = true\n",
            "    var permisisonsEnabled = true\n"
            "    if case .moneyTransfers = kind, state.saving { permisisonsEnabled = false }\n")
    for direction in ("Always", "Never"):
        replace(editor,
                f"                case .giftsAutoSave:\n                    title = strings.Privacy_Gifts_{direction}Allow_Title\n",
                f"                case .moneyTransfers:\n                    title = strings.Privacy_GroupsAndChannels_{direction}Allow_Title\n"
                f"                case .giftsAutoSave:\n                    title = strings.Privacy_Gifts_{direction}Allow_Title\n")
    replace(editor,
            "        case .giftsAutoSave:\n            title = presentationData.strings.Privacy_Gifts\n",
            "        case .moneyTransfers:\n            title = presentationData.strings.baseLanguageCode.hasPrefix(\"ru\") ? \"Деньги\" : \"Money\"\n"
            "        case .giftsAutoSave:\n            title = presentationData.strings.Privacy_Gifts\n")
    replace(editor, "    let actionsDisposable = DisposableSet()\n",
            "    let actionsDisposable = DisposableSet()\n"
            "    let moneySaveDisposable = MetaDisposable()\n"
            "    actionsDisposable.add(moneySaveDisposable)\n"
            "    var saveMoneyImpl: (() -> Void)?\n")
    replace(editor,
            "        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(title), leftNavigationButton: nil, rightNavigationButton: nil,",
            "        let saveMoneyButton: ItemListNavigationButton?\n"
            "        if case .moneyTransfers = kind {\n"
            "            saveMoneyButton = ItemListNavigationButton(content: state.saving ? .none : .text(presentationData.strings.Common_Done), style: state.saving ? .activity : .bold, enabled: !state.saving && state != initialState, action: { saveMoneyImpl?() })\n"
            "        } else {\n"
            "            saveMoneyButton = nil\n"
            "        }\n"
            "        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(title), leftNavigationButton: nil, rightNavigationButton: saveMoneyButton,")
    replace(editor,
            "        if let settings = settings, !wasSaving {\n            let settingsToApply",
            "        if let settings = settings, !wasSaving {\n"
            "            if case .moneyTransfers = kind {\n"
            "                moneySaveDisposable.set((sgMoneySetPrivacy(account: context.account, settings: settings) |> deliverOnMainQueue).start(next: { saved in\n"
            "                    updated(saved, nil, nil, nil)\n"
            "                    dismissImpl?()\n"
            "                }, error: { _ in\n"
            "                    updateState { $0.withUpdatedSaving(false) }\n"
            "                    let ru = strings.baseLanguageCode.hasPrefix(\"ru\")\n"
            "                    presentControllerImpl?(textAlertController(context: context, title: nil, text: ru ? \"Не удалось сохранить правила переводов. Попробуйте ещё раз.\" : \"Could not save money transfer privacy. Try again.\", actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]), nil)\n"
            "                }))\n"
            "                return\n"
            "            }\n"
            "            let settingsToApply")
    replace(editor, "            case .giftsAutoSave:\n                type = .giftsAutoSave\n",
            "            case .giftsAutoSave:\n                type = .giftsAutoSave\n"
            "            case .moneyTransfers:\n                return\n")
    replace(editor,
            "    let controller = ItemListController(context: context, state: signal)\n    controller.willDisappear =",
            "    let controller = ItemListController(context: context, state: signal)\n"
            "    saveMoneyImpl = { update(true) }\n"
            "    if case .moneyTransfers = kind {\n"
            "        controller.attemptNavigation = { _ in\n"
            "            let state = stateValue.with { $0 }\n"
            "            if state.saving { return false }\n"
            "            if state != initialState {\n"
            "                update(true)\n"
            "                return false\n"
            "            }\n"
            "            return true\n"
            "        }\n"
            "    }\n"
            "    controller.willDisappear =")
    replace(editor,
            "    controller.willDisappear = { [weak controller] _ in\n",
            "    controller.willDisappear = { [weak controller] _ in\n"
            "        if case .moneyTransfers = kind { return }\n")

    overview = settings + "PrivacyAndSecurityController.swift"
    replace(overview, "    let openGiftsPrivacy: () -> Void\n",
            "    let openGiftsPrivacy: () -> Void\n    let openMoneyPrivacy: () -> Void\n")
    replace(overview, "openGiftsPrivacy: @escaping () -> Void) {",
            "openGiftsPrivacy: @escaping () -> Void, openMoneyPrivacy: @escaping () -> Void) {")
    replace(overview, "        self.openGiftsPrivacy = openGiftsPrivacy\n",
            "        self.openGiftsPrivacy = openGiftsPrivacy\n        self.openMoneyPrivacy = openMoneyPrivacy\n")
    replace(overview, "    case giftsAutoSavePrivacy(PresentationTheme, String, String)\n",
            "    case giftsAutoSavePrivacy(PresentationTheme, String, String)\n"
            "    case moneyPrivacy(PresentationTheme, String, String)\n")
    replace(overview, ".savedMusicPrivacy, .giftsAutoSavePrivacy, .selectivePrivacyInfo:",
            ".savedMusicPrivacy, .giftsAutoSavePrivacy, .moneyPrivacy, .selectivePrivacyInfo:")
    replace(overview, "            case .giftsAutoSavePrivacy:\n                return 15\n",
            "            case .giftsAutoSavePrivacy:\n                return 15\n"
            "            case .moneyPrivacy:\n                return 34\n")
    replace(overview, "            case let .giftsAutoSavePrivacy(lhsTheme, lhsText, lhsValue):\n",
            "            case let .moneyPrivacy(lhsTheme, lhsText, lhsValue):\n"
            "                if case let .moneyPrivacy(rhsTheme, rhsText, rhsValue) = rhs {\n"
            "                    return lhsTheme === rhsTheme && lhsText == rhsText && lhsValue == rhsValue\n"
            "                }\n"
            "                return false\n"
            "            case let .giftsAutoSavePrivacy(lhsTheme, lhsText, lhsValue):\n")
    replace(overview,
            "    static func <(lhs: PrivacyAndSecurityEntry, rhs: PrivacyAndSecurityEntry) -> Bool {\n"
            "        return lhs.stableId < rhs.stableId\n",
            "    static func <(lhs: PrivacyAndSecurityEntry, rhs: PrivacyAndSecurityEntry) -> Bool {\n"
            "        func sortIndex(_ entry: PrivacyAndSecurityEntry) -> Int32 {\n"
            "            if case .moneyPrivacy = entry { return 31 }\n"
            "            return entry.stableId * 2\n"
            "        }\n"
            "        return sortIndex(lhs) < sortIndex(rhs)\n")
    replace(overview, "            case let .giftsAutoSavePrivacy(_, text, value):\n",
            "            case let .moneyPrivacy(_, text, value):\n"
            "                return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: text, label: value, sectionId: self.section, style: .blocks, action: { arguments.openMoneyPrivacy() })\n"
            "            case let .giftsAutoSavePrivacy(_, text, value):\n")
    replace(overview, "private func privacyAndSecurityControllerEntries(\n",
            "private enum SGMoneyPrivacyOverview: Equatable {\n"
            "    case loading\n"
            "    case value(SelectivePrivacySettings)\n"
            "    case unavailable\n"
            "}\n\n"
            "private func privacyAndSecurityControllerEntries(\n")
    replace(overview, "    privacySettings: AccountPrivacySettings?,\n    accessChallengeData:",
            "    privacySettings: AccountPrivacySettings?,\n    moneyPrivacy: SGMoneyPrivacyOverview,\n    accessChallengeData:")
    replace(overview,
            "    entries.append(.privacyHeader(presentationData.theme, presentationData.strings.PrivacySettings_PrivacyTitle))\n",
            "    let ru = presentationData.strings.baseLanguageCode.hasPrefix(\"ru\")\n"
            "    let moneyPrivacyValue: String\n"
            "    switch moneyPrivacy {\n"
            "    case .loading: moneyPrivacyValue = presentationData.strings.Channel_NotificationLoading\n"
            "    case .unavailable: moneyPrivacyValue = ru ? \"Не загружено\" : \"Unavailable\"\n"
            "    case let .value(settings): moneyPrivacyValue = stringForSelectiveSettings(strings: presentationData.strings, settings: settings)\n"
            "    }\n"
            "    let moneyPrivacyEntry = PrivacyAndSecurityEntry.moneyPrivacy(presentationData.theme, ru ? \"Деньги\" : \"Money\", moneyPrivacyValue)\n"
            "    entries.append(.privacyHeader(presentationData.theme, presentationData.strings.PrivacySettings_PrivacyTitle))\n")
    replace(overview, "        entries.append(.birthdayPrivacy(",
            "        entries.append(moneyPrivacyEntry)\n        entries.append(.birthdayPrivacy(", count=2)
    replace(overview, "    let actionsDisposable = DisposableSet()\n",
            "    let actionsDisposable = DisposableSet()\n"
            "    let moneyPrivacyState = ValuePromise<SGMoneyPrivacyOverview>(.loading, ignoreRepeated: true)\n"
            "    let moneyPrivacyRequest = MetaDisposable()\n"
            "    actionsDisposable.add(moneyPrivacyRequest)\n"
            "    moneyPrivacyRequest.set((sgMoneyPrivacy(account: context.account) |> deliverOnMainQueue).start(next: { settings in\n"
            "        moneyPrivacyState.set(.value(settings))\n"
            "    }, error: { _ in\n"
            "        moneyPrivacyState.set(.unavailable)\n"
            "    }))\n")
    replace(overview,
            "    })\n    \n    actionsDisposable.add(context.engine.peers.managedUpdatedRecentPeers().start())",
            "    }, openMoneyPrivacy: {\n"
            "        moneyPrivacyRequest.set(sgOpenMoneyPrivacySettings(context: context, push: { pushControllerImpl?($0, true) }, present: { presentControllerImpl?($0) }, updated: { moneyPrivacyState.set(.value($0)) }))\n"
            "    })\n    \n    actionsDisposable.add(context.engine.peers.managedUpdatedRecentPeers().start())")
    replace(overview, "        loginEmail\n    )\n    |> map { presentationData, state, privacySettings,",
            "        loginEmail,\n        moneyPrivacyState.get()\n    )\n    |> map { presentationData, state, privacySettings,")
    replace(overview, "appConfiguration, accountPeer, loginEmail -> (ItemListControllerState,",
            "appConfiguration, accountPeer, loginEmail, moneyPrivacy -> (ItemListControllerState,")
    replace(overview, "state: state, privacySettings: privacySettings, accessChallengeData:",
            "state: state, privacySettings: privacySettings, moneyPrivacy: moneyPrivacy, accessChallengeData:")

    search = "submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift"
    selection_start = " -> Void = { context, kind, focusOnItemTag, present in\n"
    replace(search,
            selection_start + "        let privacySignal: Signal<AccountPrivacySettings, NoError>\n",
            selection_start
            + "        if case .moneyTransfers = kind {\n"
            "            let _ = sgOpenMoneyPrivacySettings(context: context, focusOnItemTag: focusOnItemTag, push: { present(.push, $0) }, present: { present(.modal, $0) })\n"
            "            return\n"
            "        }\n"
            "        let privacySignal: Signal<AccountPrivacySettings, NoError>\n")
    replace(search, "            case .giftsAutoSave:\n                current = info.giftsAutoSave\n",
            "            case .giftsAutoSave:\n                current = info.giftsAutoSave\n"
            "            case .moneyTransfers:\n                return\n")
    replace(search, '    items.append(\n        SettingsSearchableItem(\n            id: "privacy/gifts",',
            '    items.append(\n'
            '        SettingsSearchableItem(\n'
            '            id: "privacy/money",\n'
            '            title: strings.baseLanguageCode.hasPrefix("ru") ? "Деньги" : "Money",\n'
            '            alternate: [strings.baseLanguageCode.hasPrefix("ru") ? "Кто может отправлять мне деньги" : "Who Can Send Me Money"],\n'
            '            icon: icon,\n'
            '            breadcrumbs: [strings.Settings_PrivacySettings],\n'
            '            present: { context, _, present in\n'
            '                presentSelectivePrivacySettings(context, .moneyTransfers, nil, present)\n'
            '            }\n'
            '        )\n'
            '    )\n'
            '    items.append(\n        SettingsSearchableItem(\n            id: "privacy/gifts",')
