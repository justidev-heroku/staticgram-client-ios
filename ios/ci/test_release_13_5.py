import json
import os
import re
import subprocess
import sys
from pathlib import Path

import pytest


REPO = Path(__file__).resolve().parents[2]
PUBLISHED_BUILD = 30028


@pytest.fixture(scope="session")
def source():
    root = os.environ.get("SG_IOS_PATCHED_ROOT")
    if not root:
        pytest.skip("Set SG_IOS_PATCHED_ROOT to a Telegram-iOS checkout after apply_patches.py")
    return Path(root)


def test_workflow_pins_upstream_and_advances_build_number():
    workflow = (REPO / ".github/workflows/ios.yml").read_text()
    assert "TG_TAG: release-13.5" in workflow
    assert "TG_COMMIT: 4334a025cfdfcbf10ed5d98d5f07914797e7c19f" in workflow
    assert 'test "$(git rev-parse HEAD)" = "$TG_COMMIT"' in workflow
    base = int(re.search(r"^  BUILD_NUMBER_BASE: (\d+)$", workflow, re.M)[1])
    assert base > PUBLISHED_BUILD
    assert "--buildNumber=$((BUILD_NUMBER_BASE + ${{ github.run_number }}))" in workflow
    assert "BUNDLE_ID: com.staticgram.ios" in workflow


def test_patched_version_and_reported_layer(source):
    assert json.loads((source / "versions.json").read_text())["app"] == "13.5"
    core = source / "submodules/TelegramCore/Sources"
    serialization = (core / "State/Serialization.swift").read_text()
    assert re.search(r"currentLayer\(\) -> UInt \{\s+return 236\s+\}", serialization)
    settings = (core / "StaticGramSettings.swift").read_text()
    assert "Int(Serialization().currentLayer())" in settings


def test_banner_upload_uses_engine_and_passes_upstream_postbox_check(source):
    screen = source / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/StaticGramBannerController.swift"
    code = screen.read_text()
    assert "engine.messages.uploadStaticGramProfileBanner(data: data, fileName: fileName, mimeType: mime)" in code
    assert "banner.jpg" in code and "banner.mp4" in code
    assert "document.fileId" in code and "document.accessHash" in code

    upload = source / "submodules/TelegramCore/Sources/TelegramEngine/Messages/StaticGramBannerUpload.swift"
    assert "standaloneUploadedFile(" in upload.read_text()
    result = subprocess.run(
        [sys.executable, "build-system/Make/PostboxImportCheck.py"],
        cwd=source, capture_output=True, text=True, timeout=60,
    )
    assert result.returncode == 0, result.stdout + result.stderr


def test_profile_banner_preserves_peer_label_without_redeclaring_parameter(source):
    profile = source / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources"
    code = (profile / "PeerInfoHeaderNode.swift").read_text()
    header_update = code.split("    func update(width: CGFloat, containerHeight: CGFloat, containerInset: CGFloat,", 1)[1]
    header_update = header_update.split("\n    }", 1)[0]
    assert "presentationData: PresentationData, peer originalPeer: EnginePeer?, cachedData:" in header_update
    assert "originalPeer?.effectiveProfileColor" in header_update
    assert re.findall(r"^ {8}(?:let|var) peer\b.*$", header_update, re.M) == [
        "        var peer = sgBannerHeaderPeer(originalPeer, hasBanner: sgBanner != nil)",
    ]


def test_profile_frame_picker_uses_modern_insets_and_a_unique_selector(source):
    profile = source / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources"
    code = (profile / "StaticGramFrameController.swift").read_text()
    assert "configuration.contentInsets = NSDirectionalEdgeInsets(" in code
    assert "contentEdgeInsets" not in code
    assert "#selector(self.selectFrameStyle(_:))" in code
    assert "@objc private func selectFrameStyle(_ button: UIButton)" in code
    assert "@objc private func select(" not in code


def test_profile_wallet_address_prompt_keeps_nested_weak_capture(source):
    profile = source / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources"
    code = (profile / "StaticGramDomainsController.swift").read_text()
    assert re.search(r'domain\.owner \? nil : domain\.wallet\) \{ \[weak self\] text in\s+guard let self else', code)
    assert re.search(r'domains\.setWallet[^\n]+\{ \[weak self\] _ in self\?\.reload\(\)', code)


def test_transfer_comment_is_trimmed_for_confirmation_and_submission(source):
    profile = source / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources"
    code = (profile / "StaticGramMoneyController.swift").read_text()
    assert re.search(r'apply: \{ rawComment in\s+guard let rawComment else', code)
    assert "let comment = rawComment.trimmingCharacters(in: .whitespacesAndNewlines)" in code
    assert "perform(amount, comment)" in code


def test_gram_topup_does_not_depend_on_withdrawable_revenue(source):
    screen = source / "submodules/TelegramUI/Components/Stars/StarsTransactionsScreen/Sources/StarsTransactionsScreen.swift"
    code = screen.read_text()
    assert '"Пополнить GRAM" : "Top Up GRAM"' in code
    assert "tonWithdrawAvailable" not in code
    assert '".me/StaticGramAuthBot?start=gram")' in code
    assert "component.buy()" in code


@pytest.mark.parametrize("filename,trace", [
    ("FetchChatList.swift", 'sgTraceRpc("messages.getDialogs")'),
    ("FetchChatList.swift", 'sgTraceRpc("messages.getPinnedDialogs")'),
    ("Sync/DifferencePolicy.swift", 'sgTraceRpcDescribing("updates.getDifference"'),
    ("AccountStateManager.swift", 'sgTraceRpcDescribing("updates.getState"'),
    ("Sync/ChannelPolling.swift", 'sgTraceRpcDescribing("updates.getChannelDifference"'),
    ("Core/SyncCoreChannelExecutors.swift", 'sgTraceRpcDescribing("updates.getChannelDifference"'),
])
def test_sync_request_keeps_diagnostics(source, filename, trace):
    code = (source / "submodules/TelegramCore/Sources/State" / filename).read_text()
    assert code.count(trace) == 1
    assert re.search(r"network\.request\([^\n]*\n +\|> " + re.escape(trace), code)


@pytest.mark.parametrize("filename, constructors", [
    ("StaticGramSgTagsApi.swift", ["0xd31e06b5", "0x997275b5", "0xbc799737"]),
    ("StaticGramGiftTilesApi.swift", ["0x347dacd5", "0xfc50fd2f", "0xe654f510", "0x08b711b1"]),
    ("StaticGramCardsApi.swift", ["0xa4ea727d", "0x68500e80", "0x70632282", "0x44d6c962"]),
])
def test_private_tl_overlay_is_included_in_telegram_api(source, filename, constructors):
    overlay = (source / "submodules/TelegramApi/Sources" / filename).read_text()
    for constructor in constructors:
        assert constructor in overlay


def test_profile_v2_uses_the_upstream_toggle(source):
    settings = source / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/StaticGramSettingsController.swift"
    code = settings.read_text()
    assert "updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings" in code
    assert "settings.profileV2 = value" in code
    router = source / "submodules/TelegramUI/Sources/SharedAccountContext.swift"
    assert "debugFlag: context.sharedContext.immediateExperimentalUISettings.profileV2" in router.read_text()


def test_v2_uses_separate_badge_and_keeps_native_status_and_verification(source):
    profile = source / "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/ProfileHeaderView.swift"
    code = profile.read_text()
    assert "self.verificationMark, snapshot.verificationIconFileId" in code
    assert "self.statusMark, snapshot.emojiStatusFileId" in code
    assert "action: { sgOpenBadge(context: context, peerId: peerId) }" in code


def test_gift_tiles_reload_and_recover_after_rejected_changes(source):
    gifts = source / "submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/GiftsListView.swift"
    code = gifts.read_text()
    assert "sgGetGiftTileSizes(account: context.account, peerId: peerId)" in code
    assert "sgSaveGiftTileSizes(account: self.context.account, peerId: self.peerId, sizes: updated)" in code
    assert "self.sgTileSizes = previous" in code
    assert "width: itemSize.width, height: itemSize.height" in code


@pytest.mark.parametrize("filename, constructors", [
    ("StaticGramDomainsApi.swift", ["0x38c639e7", "0xc2f511da", "0xe7f1f9ae", "0xb5cb23b7"]),
    ("StaticGramMoneyApi.swift", ["0x376c68d3"]),
])
def test_wallet_and_domain_wire_methods(source, filename, constructors):
    code = (source / "submodules/TelegramApi/Sources" / filename).read_text()
    assert all(constructor in code for constructor in constructors)


def test_star_transfer_service_receipt_is_in_telegram_schema(source):
    api = (source / "submodules/TelegramApi/swift_scheme.tl").read_text()
    action = (source / "submodules/TelegramCore/Sources/ApiUtils/TelegramMediaAction.swift").read_text()
    assert "messageActionSgStarsTransfer#ff0e4d1d flags:# outgoing:flags.1?true stars:long transaction_id:string comment:flags.0?string = MessageAction;" in api
    assert "case let .messageActionSgStarsTransfer(data):" in action
    assert "lines.append(comment)" in action
    assert "data.transactionId" in action


def test_message_action_switches_cover_the_tl_schema(source):
    schema = (source / "submodules/TelegramApi/swift_scheme.tl").read_text()
    actions = set(re.findall(r"^(messageAction\w+)#\w+[^\n]* = MessageAction;$", schema, re.M))
    assert "messageActionSgStarsTransfer" in actions

    utils = source / "submodules/TelegramCore/Sources/ApiUtils"
    store = (utils / "StoreMessage_Telegram.swift").read_text()
    peer_ids = store.split("func apiMessagePeerIds(", 1)[1].split("func apiEphemeralMessagePeerIds(", 1)[0]
    peer_switch = peer_ids.split("switch action {", 1)[1]
    for code in (peer_switch, (utils / "TelegramMediaAction.swift").read_text()):
        handlers = set(re.findall(r"\.(messageAction\w+)\b", code))
        assert handlers == actions


def test_money_menu_opens_custodial_collectibles_and_domains(source):
    root = source / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources"
    money = (root / "StaticGramMoneyController.swift").read_text()
    assert "presentUIKitImpl?(sgCollectiblesController(context: context))" in money
    assert "presentUIKitImpl?(sgDomainsController(context: context))" in money
    assert "engine.wallet.getNfts(offset: offset)" in (root / "StaticGramCollectiblesController.swift").read_text()


def test_settings_entry_opens_live_appearance_preview(source):
    root = source / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources"
    appearance = (root / "StaticGramAppearanceController.swift").read_text()
    assert "return SGAppearanceController(context: context)" in appearance
    assert "settings.profileV2 = value" in appearance
    assert "self.preview.selection = sgAvatarFrame(peerId)" in appearance
    assert "self.banner.setBanner(sgProfileBanner(peerId))" in appearance


def test_settings_v2_exposes_staticgram_and_money(source):
    settings = source / "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/Settings"
    routes = (settings / "SettingsActions.swift").read_text()
    rows = (settings / "SettingsRowViews.swift").read_text()
    assert "self.trimPush(staticGramSettingsController(context: context))" in routes
    assert "self.trimPush(staticGramMoneyController(context: context))" in routes
    assert "destination: .staticGram)" in rows and "destination: .staticGramMoney)" in rows


def test_gift_tile_keys_use_the_owner_independent_of_the_message_sender(source):
    root = source / "submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources"
    code = (root / "GiftsListView.swift").read_text()
    assert "EngineMessage.Id(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: messageId.id)" in code
    assert "product.reference.flatMap { self.sgTileSize($0) }" in code
    assert "self?.sgSaveTile(reference: key, size: size)" in code


def test_automatic_updates_follow_foreground_and_retry_after_failed_lookup(source):
    ui = (source / "submodules/TelegramUI/Sources/ApplicationContext.swift").read_text()
    core = (source / "submodules/TelegramCore/Sources/StaticGramTagColors.swift").read_text()
    assert "sgPeriodicAppUpdates(account: context.account, foreground: context.sharedContext.applicationBindings.applicationInForeground)" in ui
    assert "guard active else { return .complete() }" in core
    assert "suspendAwareDelay(600" in core
    assert "return (poll |> then(interval)) |> restart" in core


def test_profile_v2_renders_staticgram_frames_with_native_story_ring_priority(source):
    profile = source / "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/ProfileHeaderView.swift"
    code = profile.read_text()
    assert "peer.flatMap { sgAvatarFrame($0.id) }" in code
    assert "self.storyRingScale = overlay.setSelection(selection, avatarSide: avatarSide)" in code
    assert "self.sgFrameOverlay = nil\n        let side = ProfileStoryRingMetrics.indicatorSide" in code


def test_stars_receipt_survives_history_reload_and_opens_from_chat(source):
    core = source / "submodules/TelegramCore/Sources/SyncCore/SyncCore_TelegramMediaAction.swift"
    chat = source / "submodules/TelegramUI/Sources/ChatController.swift"
    receipt = source / "submodules/TelegramUI/Sources/StaticGramStarsReceiptController.swift"
    assert 'decodeOptionalInt64ForKey("sgStarsReceiptAmount")' in core.read_text()
    assert 'encodeInt64(receipt.amount, forKey: "sgStarsReceiptAmount")' in core.read_text()
    assert "additionalAttributes?.sgStarsReceipt != nil" in chat.read_text()
    assert "self.push(staticGramStarsReceiptController" in chat.read_text()
    assert "UIPasteboard.general.string = value" in receipt.read_text()


def test_cards_use_the_selected_gifts_pattern(source):
    cards = source / "submodules/TelegramUI/Components/PeerInfo/PeerInfoPanes/Sources/Panes/StaticGramCardsController.swift"
    code = cards.read_text()
    assert "if case let .pattern(_, file, _) = attribute" in code
    assert "self.drawPattern(pattern)" in code
    assert "self.layoutPattern()" in code


def test_custodial_gram_uses_the_native_receipt_without_wallet_activation(source):
    ui = source / "submodules/TelegramUI"
    chat = (ui / "Sources/ChatController.swift").read_text()
    receipt = (ui / "Components/Wallet/WalletTransactionScreen/Sources/WalletTransactionScreen.swift").read_text()
    assert 'guard transactionId.hasPrefix("d:") || WalletConfiguration.with' in chat
    assert "makeWalletTransactionScreen(" in chat
    assert 'transaction.id.hasPrefix("d:") ? [] : [.action(item)]' in receipt


def test_money_privacy_uses_native_editor_and_effective_exceptions(source):
    settings = source / "submodules/SettingsUI/Sources/Privacy and Security"
    overview = (settings / "PrivacyAndSecurityController.swift").read_text()
    editor = (settings / "SelectivePrivacySettingsController.swift").read_text()
    shortcut = source / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/StaticGramMoneyController.swift"
    assert "arguments.openMoneyPrivacy()" in overview
    assert "stringForSelectiveSettings(strings: presentationData.strings, settings: settings)" in overview
    assert 'settingTitle = ru ? "Кто может отправлять мне деньги"' in editor
    assert "settings: settings) |> deliverOnMainQueue).start(next: { saved in" in editor
    assert "updated(saved, nil, nil, nil)" in editor
    assert "updateState { $0.withUpdatedSaving(false) }" in editor
    assert "sgOpenMoneyPrivacySettings(context: context, push:" in shortcut.read_text()


def test_money_privacy_serializes_and_loads_full_server_rules(source):
    core = source / "submodules/TelegramCore/Sources"
    money = (core / "StaticGramMoneyPrivacy.swift").read_text()
    shared = (core / "TelegramEngine/Privacy/UpdatedAccountPrivacySettings.swift").read_text()
    api = (source / "submodules/TelegramApi/Sources/StaticGramMoneyApi.swift").read_text()
    assert "sgApiSetMoneyPrivacy(rules: rules)" in money
    assert "SelectivePrivacySettings(apiRules: rules, peers: peers)" in money
    assert "inputPrivacyValueAllowUsers" in shared and "inputPrivacyValueDisallowUsers" in shared
    assert "inputPrivacyValueAllowChatParticipants" in shared and "inputPrivacyValueDisallowChatParticipants" in shared
    assert "rule.serialize(buffer, true)" in api


def test_launch_splash_uses_shared_application_in_scene_attachment(source):
    delegate = (source / "submodules/TelegramUI/Sources/AppDelegate.swift").read_text()
    attach = delegate.split("func attach(scene: UIWindowScene, connectionOptions: UIScene.ConnectionOptions) {", 1)[1]
    attach = attach.split("\n    }", 1)[0]
    assert re.search(
        r"self\.window\?\.makeKeyAndVisible\(\)\s+"
        r"sgShowLaunchSplash\(window: self\.window, application: UIApplication\.shared\)",
        attach,
    )
