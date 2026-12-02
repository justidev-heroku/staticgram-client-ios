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
