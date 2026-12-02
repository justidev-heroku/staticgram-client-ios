import json
import os
import re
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
