"""Integration checks against a fresh Telegram-iOS tree, without running the app."""
import ast
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from datetime import datetime, timedelta
from pathlib import Path

import pytest
import yaml

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from ios.ci import configure, trim_cache, verify_ui_resources

WORKFLOW = (ROOT / ".github/workflows/xerogram.yml").read_text()


@pytest.fixture(scope="session")
def patched(tmp_path_factory):
    source = Path(os.environ.get("TELEGRAM_SOURCE", ROOT / ".local/v3"))
    if not (source / "versions.json").is_file():
        pytest.skip("Set TELEGRAM_SOURCE to a clean Telegram-iOS 13.3 tree")
    target = tmp_path_factory.mktemp("xg") / "ios"
    shutil.copytree(source, target, symlinks=True, ignore=shutil.ignore_patterns(".git"))
    subprocess.run([sys.executable, ROOT / "ios/apply.py", target], check=True, timeout=180)
    return target


UI_MODULE = ROOT / "ios/dependencies/ui.MODULE.bazel"
UI_LIBRARIES = {
    "xg_autolayout": ("componentskit/AutoLayout", "Sources/AutoLayout", 4),
    "xg_componentskit": ("componentskit/ComponentsKit", "Sources/ComponentsKit", 132),
    "xg_floatingpanel": ("scenee/FloatingPanel", "Sources", 26),
    "xg_snapshottesting": ("pointfreeco/swift-snapshot-testing", "Sources/SnapshotTesting", 34),
}


def ui_archives():
    # Read the literal http_archive arguments without executing the Starlark file.
    archives = {}
    for stmt in ast.parse(UI_MODULE.read_text()).body:
        assert isinstance(stmt, ast.Expr) and isinstance(stmt.value, ast.Call)
        assert stmt.value.func.id == "http_archive"
        args = {k.arg: ast.literal_eval(k.value) for k in stmt.value.keywords}
        assert args["name"] not in archives
        archives[args["name"]] = args
    assert archives.keys() == UI_LIBRARIES.keys()
    return archives


@pytest.mark.parametrize("name", UI_LIBRARIES)
def test_ui_dependency_pins(name):
    repo, sources, _ = UI_LIBRARIES[name]
    pin = ui_archives()[name]
    sha = pin["strip_prefix"].split("-")[-1]
    assert re.fullmatch("[0-9a-f]{40}", sha)
    assert pin["strip_prefix"] == repo.split("/")[1] + "-" + sha
    assert pin["urls"] == [f"https://codeload.github.com/{repo}/tar.gz/{sha}"]
    assert pin["type"] == "tar.gz" and re.fullmatch("[0-9a-f]{64}", pin["sha256"])
    assert f'glob(["{sources}/**/*.swift"], allow_empty = False)' in pin["build_file_content"]


def test_ui_dependencies_in_patched_tree(patched):
    module = (patched / "MODULE.bazel").read_text()
    assert module.count(UI_MODULE.read_text()) == 1
    assert module.count('http_archive = use_repo_rule(') == 1
    app = (patched / "submodules/TelegramUI/BUILD").read_text()
    package = patched / "third-party/xerogram-ui"
    ui = (package / "BUILD.bazel").read_text()
    for name in ("ComponentsKit", "FloatingPanel"):
        assert app.count(f'"//third-party/xerogram-ui:{name}"') == 1
        assert f'module_name = "{name}"' in ui
    assert 'deps = [":AutoLayout"]' in ui
    assert 'data = [":XeroGramUIResources"]' in ui
    assert ui.count('//:LICENSE"') == 3 and "PrivacyInfo.xcprivacy" in ui
    component = ui.split('name = "ComponentsKit",', 1)[1].split('module_name =', 1)[0]
    assert '"ComponentsKitResources.swift"' in component
    assert '"@xg_componentskit//:sources"' in component
    resources = ui.split('apple_resource_bundle(', 1)[1]
    assert 'name = "XeroGramUIResources"' in resources
    assert '"@xg_componentskit//:assets"' in resources
    accessor = (package / "ComponentsKitResources.swift").read_text()
    assert accessor == (ROOT / "ios/dependencies/ComponentsKitResources.swift").read_text()
    assert 'extension Bundle {' in accessor and 'static let module: Bundle' in accessor
    assert 'Bundle(for: ComponentsKitBundleToken.self)' in accessor
    assert 'url(forResource: "XeroGramUIResources", withExtension: "bundle")' in accessor
    for target in (app, ui, (patched / "Telegram/BUILD").read_text()):
        assert "snapshottesting" not in target.lower()
        assert "xerogram-ui/tests" not in target
    tests = (package / "tests/BUILD.bazel").read_text()
    assert tests.count("testonly = True") == 2
    assert '"@xg_snapshottesting//:sources"' in tests
    assert 'minimum_os_version = "15.0"' in tests
    assert '"AvatarResourceTests.swift"' in tests
    avatars = (package / "tests/AvatarResourceTests.swift").read_text()
    assert 'AvatarVM().placeholder' in avatars and 'AvatarItemVM().placeholder' in avatars
    assert 'XCTUnwrap(source.uiImage' in avatars and 'XCTSkip' not in avatars
    example = (package / "tests/TransferPanelTests.swift").read_text()
    for text in ("UKButton(model:", "FloatingPanelController()", "style: .light", "style: .dark",
                 "strategy.snapshot(host)", "strategy.diffing.diffV2", "throw XCTSkip", "XCTFail(message)"):
        assert text in example


def test_componentskit_catalog_declaration():
    build = ui_archives()["xg_componentskit"]["build_file_content"]
    assert 'name = "assets"' in build
    assert 'glob(["Sources/ComponentsKit/Resources/Assets.xcassets/**"], allow_empty = False)' in build


def test_ui_archives_with_bazel(tmp_path):
    """Optional offline integration with real release archives and the pinned Bazel version."""
    if not os.environ.get("XG_BAZEL") or not os.environ.get("XG_UI_ARCHIVES"):
        pytest.skip("Set XG_BAZEL and XG_UI_ARCHIVES to verify local source archives")
    bazel = Path(os.environ["XG_BAZEL"]).resolve(strict=True)
    archives = Path(os.environ["XG_UI_ARCHIVES"]).resolve(strict=True)
    # Bazel 9 requires the repository contents cache to be outside the main repo.
    workspace = tmp_path / "workspace"
    workspace.mkdir()
    (workspace / "BUILD.bazel").touch()
    module = workspace / "MODULE.bazel"
    content = 'http_archive = use_repo_rule("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive")\n'
    content += UI_MODULE.read_text()
    for name, pin in ui_archives().items():
        archive = archives / (UI_LIBRARIES[name][0].split("/")[1] + ".tar.gz")
        assert hashlib.sha256(archive.read_bytes()).hexdigest() == pin["sha256"]
        content = content.replace(pin["urls"][0], archive.as_uri())

    # Share only the unpacked Bazel distribution. Keep workspace and fetch caches private.
    startup = [bazel, "--batch", "--ignore_all_rc_files", f"--output_user_root={tmp_path}/cache"]
    if install := os.environ.get("XG_BAZEL_INSTALL_BASE"):
        base = Path(install).resolve(strict=True)
        assert (base / "install_base_key").is_file()
        startup.append(f"--install_base={base}")

    def query(labels):
        return subprocess.run(
            [*startup, "--host_jvm_args=-Xmx640m", "query", f"--repository_cache={tmp_path}/repo-cache",
             "--noshow_progress", f"labels(srcs, {labels})"],
            cwd=workspace, text=True, capture_output=True, timeout=600,
        )

    # Check the failure path first, before a successful fetch could populate the cache.
    corrupt = tmp_path / "corrupt.tar.gz"
    corrupt.write_bytes(b"damaged archive")
    module.write_text(content.replace((archives / "AutoLayout.tar.gz").as_uri(), corrupt.as_uri()))
    bad = query("@xg_autolayout//:sources")
    assert bad.returncode != 0 and "checksum" in bad.stderr.lower(), bad.stderr
    module.write_text(content)
    sources = " + ".join(f"@{name}//:sources" for name in UI_LIBRARIES)
    good = query(sources + " + @xg_componentskit//:assets")
    assert good.returncode == 0, good.stderr
    labels = set(good.stdout.splitlines())
    for name, (_, sources, count) in UI_LIBRARIES.items():
        assert sum(label.startswith(f"@{name}//:{sources}/") and label.endswith(".swift")
                   for label in labels) == count
    catalog = "@xg_componentskit//:Sources/ComponentsKit/Resources/Assets.xcassets"
    assert f"{catalog}/Contents.json" in labels
    assert f"{catalog}/avatar_placeholder.imageset/Contents.json" in labels
    assert f"{catalog}/avatar_placeholder.imageset/avatar_placeholder.svg" in labels


def test_packaging_checks_avatar_before_zip():
    steps = yaml.safe_load(WORKFLOW)["jobs"]["ios"]["steps"]
    package = next(step for step in steps if step.get("name") == "Package unsigned IPA")
    script = package["run"]
    check = 'python3 ../overlay/ios/ci/verify_ui_resources.py "$app"'
    assert script.index("set -e") < script.index('mv Payload/Telegram.app "$app"')
    assert script.index('mv Payload/Telegram.app "$app"') < script.index(check) < script.index("zip -qry")
    assert not package.get("continue-on-error")
    assert steps.index(package) < next(i for i, step in enumerate(steps)
                                       if step.get("uses", "").startswith("actions/upload-artifact@"))


@pytest.mark.parametrize("parent", ["", "Frameworks/TelegramUIFramework.framework"])
def test_packaged_avatar_lookup(tmp_path, monkeypatch, parent):
    app = tmp_path / "Пример <test> & $HOME.app"
    catalog = app / parent / "XeroGramUIResources.bundle/Assets.car"
    catalog.parent.mkdir(parents=True)
    catalog.write_bytes(b"fixture")
    calls = []

    def inspect(args, *, timeout):
        calls.append(args)
        assert 0 < timeout <= 60
        return b'[{"AssetStorageVersion": "1"}, {"AssetType": "Vector", "Name": "avatar_placeholder"}]'

    monkeypatch.setattr(subprocess, "check_output", inspect)
    verify_ui_resources.verify(app)
    assert calls == [["xcrun", "--sdk", "iphoneos", "assetutil", "--info", str(catalog)]]


@pytest.mark.parametrize("missing", ["bundle", "catalog", "empty", "wrong-directory"])
def test_packaged_avatar_missing_files(tmp_path, monkeypatch, missing):
    bundle = tmp_path / "XeroGramUIResources.bundle"
    if missing == "wrong-directory":
        bundle = tmp_path / "PlugIns/other.appex" / bundle.name
    if missing != "bundle":
        bundle.mkdir(parents=True)
    if missing in ("empty", "wrong-directory"):
        (bundle / "Assets.car").write_bytes(b"" if missing == "empty" else b"fixture")
    monkeypatch.setattr(subprocess, "check_output", lambda *a, **k: pytest.fail("unexpected assetutil"))
    with pytest.raises(ValueError, match="Missing"):
        verify_ui_resources.verify(tmp_path)


@pytest.mark.parametrize("output", [
    b"", b"[]", b"not-json", b'{"Name":"avatar_placeholder"}',
    b'[null, {"Name":"avatar_placeholder_old"}, {"RenditionName":"avatar_placeholder"}]',
    b'[{"Name":"<img src=avatar_placeholder>"}]', b'[{"Name":"' + b"x" * 80000 + b'"}]',
    subprocess.CalledProcessError(-9, "assetutil"), subprocess.TimeoutExpired("assetutil", 60),
], ids=["empty", "no-images", "malformed", "wrong-shape", "wrong-name", "markup", "large", "crash", "timeout"])
def test_packaged_avatar_rejects_bad_catalog(tmp_path, monkeypatch, output):
    catalog = tmp_path / "XeroGramUIResources.bundle/Assets.car"
    catalog.parent.mkdir()
    catalog.write_bytes(b"fixture")

    def inspect(*args, **kwargs):
        if isinstance(output, Exception):
            raise output
        return output

    monkeypatch.setattr(subprocess, "check_output", inspect)
    with pytest.raises(type(output) if isinstance(output, Exception) else ValueError):
        verify_ui_resources.verify(tmp_path)


def test_cache_safety(tmp_path):
    root = tmp_path / "cache"
    root.mkdir()
    target = tmp_path / "other"
    target.write_bytes(b"untouched")
    (root / "link").symlink_to(target)
    (root / "outside").symlink_to(tmp_path, target_is_directory=True)
    for t, name in enumerate(["old", "new"]):
        (root / name).write_bytes(b"123")
        os.utime(root / name, (t+1, t+1))
    assert trim_cache.trim(root, 3) == 3
    assert (root / "new").exists() and not (root / "old").exists()
    assert trim_cache.trim(root, 0) == 0
    assert target.read_bytes() == b"untouched"
    with pytest.raises(ValueError):
        trim_cache.trim(root / "outside", 42)
    with pytest.raises(ValueError):
        trim_cache.trim(root, -1)


@pytest.mark.parametrize("text", ["", "ы" * 80000, '<a href="xg://card?id=42">', '"; exit 1; #'], ids=["empty", "large-unicode", "html", "shell"])
def test_bad_version_fails_before_writes(tmp_path, text):
    config = tmp_path / "versions.json"
    config.write_text(json.dumps({"app": text}))
    result = subprocess.run([sys.executable, ROOT / "ios/apply.py", tmp_path], capture_output=True, timeout=5)
    assert result.returncode and list(tmp_path.iterdir()) == [config]


def test_profile_tool_failure(tmp_path, monkeypatch):
    def fail(*args, **kwargs):
        raise subprocess.CalledProcessError(-9, "openssl")
    monkeypatch.setattr(subprocess, "check_output", fail)
    with pytest.raises(subprocess.CalledProcessError):
        configure.decoded(tmp_path / "bad")


@pytest.mark.parametrize("start,end", [
    (-1, -1), (-1, 0), (1, 86400), (0, 21600), (None, 86400), (0, None),
    (0, ""), (0, "ы" * 80000), (0, "<date>2099</date>"),
], ids=["expired", "expires-now", "future", "deadline", "missing-start",
        "missing-end", "empty", "large-unicode", "xml"])
def test_invalid_profile_dates(start, end):
    now = datetime(2028, 2, 29, 22)
    profile = {key: now + timedelta(seconds=v) if isinstance(v, int) else v
               for key, v in (("CreationDate", start), ("ExpirationDate", end)) if v is not None}
    with pytest.raises(ValueError, match="profile"):
        configure.validate_dates(profile, now)


def test_profiles(patched):
    configure.configure(patched)
    out = patched / "build-input"
    config = json.loads((out / 'config.json').read_text())
    assert config["app_specific_url_scheme"] == 'xg'
    assert config['bundle_id'] == 'me.xerogram.ios'
    assert not list(out.rglob("*.pem"))
    profiles = list((out / 'signing/profiles').glob("*.mobileprovision"))
    assert len(profiles) == 9
    now = configure.utc_now()
    for source in profiles:
        profile = configure.decoded(source)
        assert profile["CreationDate"] <= now < now + timedelta(hours=6) < profile["ExpirationDate"]
        assert profile["ExpirationDate"] - profile["CreationDate"] == timedelta(days=profile["TimeToLive"])
        ent = profile["Entitlements"]
        assert ent["application-identifier"].startswith(config['team_id'] + '.me.xerogram.ios')


def test_reject_expired_signed_output(patched, monkeypatch):
    decode = configure.decoded

    def stale_output(path):
        profile = decode(path)
        if "build-input" in path.parts:
            profile["ExpirationDate"] = datetime(2026, 10, 30)
        return profile

    monkeypatch.setattr(configure, "utc_now", lambda: datetime(2026, 12, 24))
    monkeypatch.setattr(configure, "decoded", stale_output)
    with pytest.raises(ValueError, match="build window"):
        configure.configure(patched)


def test_actions():
    wf = yaml.safe_load(WORKFLOW)
    event = wf.get('on', wf.get(True))
    assert event['push']['branches'] == ['xerogram-ios']
    assert wf['permissions'] == {'contents': 'read'}
    steps = wf['jobs']['ios']['steps']
    restore, save = [s for s in steps if 'actions/cache/' in s.get('uses', '')]
    assert restore['with']['path'] == save['with']['path'] == '~/xerogram-bazel-cache'
    assert restore['with']['key'] == save['with']['key']
    assert restore['with']['restore-keys'].strip() == '${{ env.CACHE_BASE }}'
    assert restore['with']['fail-on-cache-miss'] is True
    assert restore['with']['key'] == '${{ env.CACHE_BASE }}${{ github.run_id }}-${{ github.run_attempt }}'
    assert 'CACHE_BASE=xg-v1-$RUNNER_ARCH-$version-$UPSTREAM-' in WORKFLOW
    gate = steps[steps.index(restore) + 1]
    assert restore['id'] == 'restore'
    assert gate['env']['MATCHED_KEY'] == '${{ steps.restore.outputs.cache-matched-key }}'
    assert all(not step.get('continue-on-error') for step in (restore, gate))
    compile_step = next(step for step in steps if step.get('id') == 'compile')
    assert '--cacheDir="$HOME/xerogram-bazel-cache"' in compile_step['run']
    assert steps.index(gate) < steps.index(compile_step) < steps.index(save)
    assert 'if' not in gate and 'if' not in compile_step
    assert all('swiftc' not in step.get('run', '') for step in steps[:steps.index(gate)])
    assert 'gh cache delete' not in WORKFLOW
    for step in steps:
        if 'run' in step:
            subprocess.run(['bash','-n'], input=step['run'], text=True, check=True)


def run_cache_gate(home, matched, base=None):
    wf = yaml.safe_load(WORKFLOW)
    gate = next(step for step in wf['jobs']['ios']['steps'] if 'MATCHED_KEY' in step.get('env', {}))
    if base is None:
        base = f"xg-v1-ARM64-27A9275-{wf['env']['UPSTREAM']}-"
    env = dict(os.environ, HOME=str(home), CACHE_BASE=base, MATCHED_KEY=matched)
    return subprocess.run(['bash', '-c', gate['run']], cwd=home, env=env,
                          text=True, capture_output=True, timeout=5)


BUILD_12_BASE = 'xg-v1-ARM64-27A9275-d10d99b3fb847555e6b4c05e274a28e31204ca73-'
BUILD_12_KEY = BUILD_12_BASE + '51971557856-3'


def test_cache_gate_accepts_previous_build(tmp_path):
    entry = tmp_path / 'xerogram-bazel-cache/cas/ab/entry'
    entry.parent.mkdir(parents=True)
    entry.write_bytes(b'cached output')
    result = run_cache_gate(tmp_path, BUILD_12_KEY)
    assert result.returncode == 0, result.stderr
    assert BUILD_12_KEY in result.stdout
    assert entry.read_bytes() == b'cached output'
    assert run_cache_gate(tmp_path, '51971557856-3', base='').returncode != 0


@pytest.mark.parametrize('key', [
    '', BUILD_12_BASE, BUILD_12_KEY.replace('ARM64', 'X64'),
    BUILD_12_KEY.replace('27A9275', '27B0000'), BUILD_12_KEY.replace('d10d99b3', 'deadbeef'),
    BUILD_12_KEY + '-extra', BUILD_12_KEY + '\n::warning::test', BUILD_12_BASE + '１-２',
    BUILD_12_BASE + '$(touch injected)', BUILD_12_BASE + 'a' * 16000,
], ids=['miss', 'prefix', 'arch', 'xcode', 'upstream', 'suffix', 'newline', 'unicode', 'shell', 'long'])
def test_cache_gate_rejects_bad_key_even_with_files(tmp_path, key):
    root = tmp_path / 'xerogram-bazel-cache'
    root.mkdir()
    (root / 'stale').write_bytes(b'old')
    result = run_cache_gate(tmp_path, key)
    assert result.returncode and 'incompatible Bazel cache key' in result.stderr
    assert not (tmp_path / 'injected').exists()


@pytest.mark.parametrize('kind', ['missing', 'empty', 'zero', 'linked-root', 'linked-dir', 'linked-file'])
def test_cache_gate_requires_restored_regular_file(tmp_path, kind):
    root = tmp_path / 'xerogram-bazel-cache'
    other = tmp_path / 'outside'
    other.mkdir()
    (other / 'data').write_bytes(b'outside')
    if kind == 'linked-root':
        root.symlink_to(other, target_is_directory=True)
    elif kind != 'missing':
        root.mkdir()
        if kind == 'zero':
            (root / 'entry').touch()
        elif kind == 'linked-dir':
            (root / 'dir').symlink_to(other, target_is_directory=True)
        elif kind == 'linked-file':
            (root / 'file').symlink_to(other / 'data')
    result = run_cache_gate(tmp_path, BUILD_12_KEY)
    assert result.returncode and 'Bazel cache' in result.stderr
    assert 'Restored Bazel cache ' not in result.stdout


def test_native_actions_and_persistence(patched):
    src = patched / 'submodules'
    assert (src / 'TelegramApi/swift_scheme.tl').read_text().count("messageActionSgStarsTransfer#ff0e4d1d") == 1
    storage = (src / 'TelegramCore/Sources/SyncCore/SyncCore_TelegramMediaAction.swift').read_text()
    for field in ('Amount', 'Outgoing', 'Id', 'Comment'):
        assert storage.count('forKey: "sgStarsReceipt' + field + '"') == 1
        assert 'ForKey("sgStarsReceipt' + field + '"' in storage
    chat = src / 'TelegramUI/Components/Chat'
    bubble = (chat/'ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift').read_text()
    assert bubble.count('.xgTransferCard') == 2
    node = (chat/'ChatMessageTransferBubbleContentNode/Sources/ChatMessageTransferBubbleContentNode.swift').read_text()
    assert "starsReceipt.map { !$0.outgoing }" in node and "starsCard ? xgStarAmount(amount)" in node
    assert "xgGoldImage" in node and 'Wallet/CardChatGradient' in node
    assert 'xeroGramStarsReceiptController(' in (src/'TelegramUI/Sources/ChatController.swift').read_text()


def test_profile_balance_buttons(patched):
    peer = patched / 'submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen'
    header = (peer / 'Sources/PeerInfoHeaderNode.swift').read_text()
    buttons = header.split('let balance = self.walletBalance ?? UIStackView()', 1)[1].split('let balanceSize =', 1)[0]
    assert 'contentEdgeInsets' not in buttons
    assert 'UIButton.Configuration.plain()' in buttons
    assert 'config.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 9, bottom: 2, trailing: 9)' in buttons
    assert 'UIButton(configuration: config, primaryAction: nil)' in buttons
    assert 'xgBalanceGlyph(stars)' in buttons and '.alwaysOriginal' in header
    assert 'b.configuration?.baseForegroundColor = balanceTextColor' in buttons
    assert 'b.titleLabel?.adjustsFontSizeToFitWidth = true' in buttons
    assert 'b.tag = Int(card.kind.rawValue)' in buttons
    assert '#selector(self.xgSelectBalance(_:))' in buttons
    assert 'self.openWallet?(button.tag)' in header
    assert '"-warnings-as-errors"' in (peer / 'BUILD').read_text()


def test_profile_v2_link_awaits_before_navigation(patched):
    modules = patched / 'submodules'
    account = (modules / 'AccountContext/Sources/AccountContext.swift').read_text()
    signature = account.split('func makePeerInfoController(', 1)[1].splitlines()[0]
    assert 'async -> ViewController?' in signature
    host = (modules / 'TelegramUI/Sources/XGWalletHost.swift').read_text()
    route = host.split('func xgRouteLink(', 1)[1].split('final class XGGiftIcon', 1)[0]
    immediate, profile = route.split('Task { @MainActor [weak navigation, weak source] in', 1)
    assert 'case .invalid: return true' in immediate
    assert 'guard peer.id == peerId' in immediate
    assert 'if case let .card(_, rawKind) = link' in immediate
    assert 'guard let kind = SGWalletCardKind(rawValue: rawKind)' in immediate
    assert 'XGWalletHost(context: context, collections: false, profile: peer, kind: kind)' in immediate
    assert immediate.split()[-2:] == ['return', '}']
    assert 'let presentGlobally = navigation == nil' in immediate
    assert route.count('makePeerInfoController(') == 1
    awaited = profile.index('guard let info = await context.sharedContext.makePeerInfoController(')
    checked = profile.index('navigation.topViewController === source else { return }')
    assert '!navigation.isBeingDismissed' in profile and '!hadSource || source != nil' in profile
    assert awaited < checked < profile.index('navigation.pushViewController(info)')
    assert profile.index('if presentGlobally') < profile.index('presentGlobalController(info, nil)')


@pytest.mark.parametrize("source,push_wallet", [
    ("PeerInfoScreen/Sources/PeerInfoScreenSettingsActions.swift",
     "push(self.context.sharedContext.makeWalletScreen(context: self.context))"),
    ("ProfileScreen/Sources/Settings/SettingsActions.swift",
     "self.trimPush(context.sharedContext.makeWalletScreen(context: context))"),
], ids=["classic", "v2"])
def test_wallet_action_ends_switch_without_refresh_callback(patched, source, push_wallet):
    text = (patched / "submodules/TelegramUI/Components/PeerInfo" / source).read_text()
    # The first wallet push in 13.3 is nested. Its trailing else must not
    # survive after replacing the two cases with a single direct route.
    case = "        case .ton, .wallet:\n"
    assert text.count(case) == 1
    assert text.split(case, 1)[1].startswith("            " + push_wallet + "\n        }\n    }\n")
    assert text.count(push_wallet) == 1
    assert "        case .wallet:\n" not in text
    assert "        case .ton:\n" not in text


def test_routing_and_boundaries(patched):
    ui = patched/'submodules/TelegramUI'
    assert '<string>xg</string>' in (patched/'Telegram/BUILD').read_text()
    assert 'xgRouteLink(' in (ui/'Sources/OpenUrl.swift').read_text()
    assert 'controller.xgConfigure(stars: false)' in (ui/'Sources/ChatControllerOpenAttachmentMenu.swift').read_text()
    settings = (ui/'Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift').read_text()
    assert 'interaction.openSettings(.ton)' not in settings
    assert 'interaction.openSettings(.wallet)' in settings
    assert 'Настройки XeroGram' not in settings
    host = (ui/'Sources/XGWalletHost.swift').read_text()
    assert 'if !isPreview, let balance = personal[currency]' in host
    assert 'own && purchased' in host
    assert 'form.xgConfigure(stars: address == nil && kind == .stars)' in host
    send = (ui/'Components/Wallet/WalletSendScreen/Sources/WalletSendScreen.swift').read_text()
    assert send.count('requestKey: key') == 3
    assert 'self.xgDraft == draft' in send and 'xgKeys[draft] ?? UUID()' in send
    assert 'self.amount <= balance' in send and '!self.isSubmittingTransfer' in send
    assert 'sgMoneySend' not in (ui/'Sources/OpenUrl.swift').read_text()


def test_native_receipt_repeat_and_animation_cleanup(patched):
    components = patched/'submodules/TelegramUI/Components'
    transaction = (components/'Wallet/WalletTransactionScreen/Sources/WalletTransactionScreen.swift').read_text()
    assert 'if self.transaction?.id.hasPrefix("d:") == true {\n                sendScreen.xgConfigure(stars: false)' in transaction
    diamond = (components/'Premium/PremiumDiamondComponent/Sources/PremiumDiamondComponent.swift').read_text()
    assert 'guard stars && visible else {' in diamond
    assert 'self.xgStar?.view.removeFromSuperview()' in diamond and 'self.xgStar = nil' in diamond
    assert diamond.index('self.xgStar?.visibility = false') < diamond.index('self.xgStar?.view.removeFromSuperview()')
    form = (components/'Wallet/WalletSendScreen/Sources/WalletSendScreen.swift').read_text()
    start = form.index('private func xgSubmit')
    submit = form[start:form.index('private func send()', start)]
    assert submit.index('!self.isSubmittingTransfer') < submit.index('self.isSubmittingTransfer = true') < submit.index('.start(next:')
    assert 'result.replayed ? nil : operation' in submit
    assert 'xgKeys[draft] ?? UUID().uuidString' in submit
    assert 'self.xgKeys[draft] = key' in submit and 'removeValue' not in submit
    assert 'self.xgTransferRequest.dispose()' in form and 'self.xgBalanceRequest.dispose()' in form


def test_crash_privacy(patched):
    src = patched / 'submodules'
    collector = (src / 'CrashReporting/Sources/CrashReportCollector.swift').read_text()
    prompt = (src / 'DebugSettingsUI/Sources/CrashReportsController.swift').read_text()
    assert 'xgDiagnostic(diagnostic.jsonRepresentation())' in collector
    assert 'guard active && !locked' in prompt
    assert 'actions.share(pending[0])' in prompt and 'Send to Telegram Team' not in prompt


def test_overlay_modules(patched):
    for group, module in [('api','TelegramApi'), ('core','TelegramCore'), ('ui','TelegramUI')]:
        for source in (ROOT / 'ios' / group).glob('*.swift'):
            assert (patched/'submodules'/module/'Sources'/source.name).read_bytes() == source.read_bytes()


def test_profile_header_requires_presentation_data_without_unused_binding(patched):
    source = patched/'submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources'
    layout = (source/'PageCore/ProfilePageCore+Layout.swift').read_text()
    header = layout.split('func layOutHeader(', 1)[1].split('\n    }', 1)[0]
    assert '''guard let context = self.context, self.presentationData != nil else {
            return nil
        }''' in header
    assert 'let presentationData =' not in header
    assert 'presentationData.dateTimeFormat' not in header


def test_pinned_profile_and_icons(patched):
    assert 'd10d99b3fb847555e6b4c05e274a28e31204ca73' in WORKFLOW
    source = patched/'submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources'
    screen = (source/'ProfileScreen.swift').read_text()
    assert 'sgGetWalletCards(' in screen and 'xg://card?id=' in screen
    assert 'self.xgRequest.dispose()' in screen
    settings = (source/'Settings/SettingsScreen.swift').read_text()
    assert 'sgGetWalletCards(' in settings and 'self.xgRequest.dispose()' in settings
    prefs = (patched/'submodules/TelegramUIPreferences/Sources/ExperimentalUISettings.swift').read_text()
    for key in ('profileV2', 'settingsV2'):
        assert key + ': true,' in prefs
        assert 'forKey: "' + key + '") ?? true' in prefs
    assert 'cards: xgCards, colors: colors' in (source/'PageCore/ProfilePageCore+Layout.swift').read_text()
    assert 'xgBalanceGlyph(stars)' in (source/'PageCore/ProfilePageCore+Music.swift').read_text()
    assets = ROOT/'ios/assets'
    variants = {p.stem for p in (patched/'Telegram/Telegram-iOS').glob('*.alticon')}
    assert variants == {'BlueIcon'} | {p.stem for p in (assets/'variants').glob('*.png')}
    images = [assets/'XeroGramIcon1024.png', *(assets/'variants').glob('*.png')]
    assert len({p.read_bytes() for p in images}) == 33
    for p in images:
        assert p.read_bytes()[16:24] == (1024).to_bytes(4, 'big')*2
    for name in ['XGCrystal','XGDomain']:
        folder = patched/'submodules/TelegramUI/Images.xcassets/Wallet'/(name+'.imageset')
        assert (folder/json.loads((folder/'Contents.json').read_text())['images'][0]['filename']).read_bytes() == (assets/(name+'.png')).read_bytes()


def test_receipt_flight_and_reuse(patched):
    modules = patched / 'submodules'
    flight = (modules / 'TelegramUI/Sources/ChatWalletTransferAnimation.swift').read_text()
    assert 'message.id.peerId == self.peerId' in flight and '!message.flags.contains(.Incoming)' in flight
    assert 'receipt.outgoing' in flight and 'receipt.transactionId == self.id' in flight
    assert 'self.id.hasPrefix("d:") && id == self.id' in flight
    assert 'UIAccessibility.isReduceMotionEnabled' in flight and 'Self.xgReceipt(id) ? 1.5 : 0.5' in flight
    assert 'transaction != nil || hasPending || Self.xgReceipt(id)' in flight
    assert 'self.endedFlights.contains(id)' in flight and 'setAwaitingTransferFlight(false)' in flight
    chat = modules / 'TelegramUI/Components/Chat'
    bubble = (chat/'ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift').read_text()
    assert 'firstMessage.media.isEmpty' in bubble and 'strongSelf.backgroundWallpaperNode.isHidden = false' in bubble
    assert 'firstMessage.author?.id == firstMessage.id.peerId' in bubble
    assert '777000' in bubble and 'firstMessage.forwardInfo == nil' in bubble
    assert 'data.length == 29' in bubble and 'if !isSystemLogin { replyMarkup = nil }' in bubble
    gift = (chat/'ChatMessageGiftBubbleContentNode/Sources/ChatMessageGiftBubbleContentNode.swift').read_text()
    for icon in ('Wallet/XGCrystal', 'Premium/Stars/StarLarge'):
        assert 'xgGiftAsset = "' + icon + '"' in gift
    assert 'xgGiftImage.isHidden = true' in gift
    receipt = (chat/'ChatMessageTransferBubbleContentNode/Sources/ChatMessageTransferBubbleContentNode.swift').read_text()
    assert 'starsReceipt.amount, "", starsReceipt.transactionId' in receipt
    assert 'animateTransferFlightLanding()' in receipt


def test_wallet_paging_and_form(patched):
    modules = patched / 'submodules'
    ui = modules/'TelegramUI/Sources'
    screen = (ui/'XGWalletHost.swift').read_text()
    assert 'pager.disablesInteractiveTransitionGestureRecognizer = true' in screen
    for handler in ['scrollViewDidEndDecelerating', 'scrollViewDidEndDragging', 'scrollViewDidEndScrollingAnimation']:
        assert handler in screen
    assert 'self.kind == currency' in screen and 'Chat/Input/Text/SendIcon' in screen
    domains = (ui/'XeroGramDomainsController.swift').read_text()
    assert 'sorting.trailingAnchor.constraint(equalTo: v.trailingAnchor)' in domains
    assert 'Wallet/XGDomain' in domains and 'CallKitLogo' not in domains
    wallet = modules/'TelegramUI/Components/Wallet/WalletSendScreen/Sources'
    form = (wallet/'WalletSendScreen.swift').read_text()
    assert 'result.replayed ? nil : operation' in form and 'self.xgDrafts[old]' in form
    assert 'self.amount % sgNanotonPerGram == 0' in form and 'sgMaxStarsTransfer' in form
    assert 'units < sgMinGramTransfer' in form and 'utf16.count <= sgMaxMoneyComment' in form
    assert 'self.xgStars != nil ? transferId' in form and 'spinForTransfer()' in form
    assert 'self.xgStars ? "Stars" : "GRAM"' in (wallet/'WalletSendAmountField.swift').read_text()
    assert 'self.xgStars && !string.utf8.allSatisfy' in (wallet/'WalletSendAmountField.swift').read_text()
    diamond = modules/'TelegramUI/Components/Premium/PremiumDiamondComponent'
    assert 'PremiumStarComponent' not in (diamond/'BUILD').read_text()
    assert 'PremiumStarComponent(' not in (diamond/'Sources/PremiumDiamondComponent.swift').read_text()
    assert 'xgShowFreshWarning(' in form
    interpreter = (modules/'TelegramCore/Sources/State/Sync/UpdateInterpreter+Messages.swift').read_text()
    assert 'type != "SESSION_TOO_FRESH" || xgShowFreshWarning(' in interpreter
    assert 'isDropAuth: type.hasPrefix("AUTH_KEY_DROP_")' in interpreter
    assert 'diamond.fill' not in (ui/'XGCardFace.swift').read_text()
    assert 'Деньги' in (modules/'AttachmentUI/Sources/AttachmentPanel.swift').read_text()


def test_crash_archive_uses_pinned_metadata(patched):
    modules = patched / 'submodules'
    model = 'CrashReporting/Sources/CrashReport.swift'
    helper = 'DebugSettingsUI/Sources/XGCrashExport.swift'
    report = (modules / model).read_text()
    assert 'public let metadata: CrashReportMetadata' in report
    assert 'public struct CrashReportMetadata: Codable' in report
    export = (modules / helper).read_text()
    assert export == (ROOT / 'ios/assets/XGCrashExport.swift').read_text()
    assert 'try JSONEncoder().encode(report.metadata).write(to: info)' in export
    assert 'try report.diagnosticJSON.write(to: json)' in export
    assert 'appendingPathComponent("crash.json")' in export
    assert 'appendingPathComponent("build.json")' in export
    assert 'return [json.path, info.path]' in export
    controller = (modules / 'DebugSettingsUI/Sources/CrashReportsController.swift').read_text()
    assert 'let files = try xgCrashExportFiles(report, in: directory)' in controller
    assert 'withFilesAtPaths: files' in controller
    assert 'exportMetadata(' not in controller + export
    steps = yaml.safe_load(WORKFLOW)['jobs']['ios']['steps']
    check = next(s for s in steps if helper in s.get('run', ''))
    assert model in check['run'] and 'swiftc -typecheck' in check['run']
    assert steps.index(check) < next(i for i,s in enumerate(steps) if s.get('id') == 'compile')


def test_dynamic_dc(patched):
    network = (patched / "submodules/TelegramCore/Sources/Network/Network.swift").read_text()
    config = (patched / "submodules/TelegramCore/Sources/State/ManagedConfigurationUpdates.swift").read_text()
    tcp = (patched / "submodules/MtProtoKit/Sources/MTTcpConnection.m").read_text()
    assert all(f'{i}: ["dc.xerogram.me"]' in network for i in range(1, 6))
    assert 'MTDatacenterAddress(ip: "dc.xerogram.me", port: 12463,' in config
    assert 'NSString *addressIp = @"dc.xerogram.me";' in tcp
    assert 'initWithIp:addressIp port:12463' in tcp
    assert 'const char domain[] = "dc.xerogram.me";' in tcp and 'req.AddrType = 3;' in tcp
    assert 'connectToHost:connectionData.ip' in tcp
    assert 'inet_aton(_scheme.address.ip' not in tcp
    assert '2.27.42.157' not in network + config + tcp


@pytest.mark.parametrize("host,port", [("", 12463), ("dc.xerogram.me", 443),
    ("dc.xerogram.me", 12463.0), ("dc.xerogram.me", True), ("дс.xerogram.me", 12463),
    ('"><script>.xerogram.me', 12463), ("a" * 100000, 12463), (None, 12463)])
def test_invalid_dc_config(tmp_path, host, port):
    from ios.endpoint import endpoint
    path = tmp_path / "dc.json"
    path.write_text(json.dumps(dict(host=host, port=port)))
    with pytest.raises(ValueError):
        endpoint(path)


def test_login_is_not_country_dependent(patched):
    ui = patched/'submodules/AuthorizationUI/Sources'
    entry = (ui/'AuthorizationSequencePhoneEntryController.swift').read_text()
    node = (ui/'AuthorizationSequencePhoneEntryControllerNode.swift').read_text()
    assert 'self.account == nil ? !number.isEmpty : self.controllerNode.xgLoginNumberReady' in entry
    assert 'self.account == nil ? hasNumber : self.xgLoginNumberReady' in node
    assert '(1...15).contains(digits.count)' in node
    assert 'self.phoneAndCountryNode.phoneInputNode.number = exact' in node
    assert entry.count('loginWithNumber?(strongSelf.controllerNode.currentNumber') == 2
    assert (ui/'AuthorizationSequenceController.swift').read_text().count('/login') >= 2


def test_xg_login_policy(patched, tmp_path):
    """Run the exact MTContext state machine without an iOS SDK or live login."""
    context = (patched / 'submodules/MtProtoKit/Sources/MTContext.m').read_text()
    begin, end = '// XG login policy begin', '// XG login policy end'
    assert context.count(begin) == context.count(end) == 1
    policy = context.split(begin, 1)[1].split(end, 1)[0]
    driver = tmp_path / 'login.c'
    driver.write_text("""
#include <assert.h>
#include <stdbool.h>
""" + policy + """
static void check(XGLoginState *state, bool eligible, bool result, bool removed,
                  XGLoginStep expectedStep, XGLoginState expectedState) {
    XGLoginStep step = XGLoginTransition(state, eligible, result, removed);
    assert(step == expectedStep);
    assert(*state == expectedState);
}

int main(void) {
    const XGLoginState states[] = {XGLoginIdle, XGLoginChecking, XGLoginRetried, XGLoginFailed};
    for (unsigned i = 0; i < sizeof(states) / sizeof(states[0]); ++i) {
        for (int result = 0; result <= 1; ++result) {
            for (int removed = 0; removed <= 1; ++removed) {
                XGLoginState state = states[i];
                check(&state, false, result, removed, XGIgnore, states[i]);
                if (!result && state == XGLoginIdle)
                    check(&state, true, result, removed, XGProbe, XGLoginChecking);
                else if (!result && state == XGLoginRetried)
                    check(&state, true, result, removed, XGFail, XGLoginFailed);
                else if (result && state == XGLoginChecking)
                    check(&state, true, result, removed, removed ? XGReplace : XGFail,
                          removed ? XGLoginRetried : XGLoginFailed);
                else
                    check(&state, true, result, removed, XGIgnore, states[i]);
            }
        }
    }

    // Interleaved attempts. A stale response must not authorize a replacement
    // even while another attempt is waiting for its own probe.
    XGLoginState a = XGLoginIdle, b = XGLoginIdle;
    check(&a, true, false, false, XGProbe, XGLoginChecking);
    check(&a, true, false, false, XGIgnore, XGLoginChecking);
    check(&b, true, false, false, XGProbe, XGLoginChecking);
    check(&b, false, true, true, XGIgnore, XGLoginChecking);
    check(&a, true, true, true, XGReplace, XGLoginRetried);
    check(&a, true, true, true, XGIgnore, XGLoginRetried);
    // Timeout or inconclusive result, then a late positive response.
    check(&b, true, true, false, XGFail, XGLoginFailed);
    check(&b, true, true, true, XGIgnore, XGLoginFailed);
    // A second bind rejection is terminal. Do not retry or report it twice.
    check(&a, true, false, false, XGFail, XGLoginFailed);
    check(&a, true, false, false, XGIgnore, XGLoginFailed);
    check(&a, true, true, true, XGIgnore, XGLoginFailed);
    XGLoginState next = XGLoginIdle;
    check(&next, true, false, false, XGProbe, XGLoginChecking);
    assert(a == XGLoginFailed && b == XGLoginFailed);
    return 0;
}
""")
    binary = tmp_path / 'login'
    subprocess.run(['cc', '-std=c11', '-Wall', '-Werror', str(driver), '-o', str(binary)],
                   check=True, timeout=30)
    subprocess.run([str(binary)], check=True, timeout=10)


def test_xg_login_no_duplicate_send_code(patched):
    modules = patched / 'submodules'
    core = (modules / 'TelegramCore/Sources/Authorization.swift').read_text()
    send = core.split('public func sendAuthorizationCode(', 1)[1].split(
        'enum ResendAuthorizationCodeReason:', 1)[0]
    assert send.count('Api.functions.auth.sendCode(') == 1
    # The only extra call allowed is the stock migration to the DC named by the server.
    initial, migration = send.split('case Regex("(PHONE_|USER_|NETWORK_)MIGRATE_', 1)
    assert initial.count('withLoginRecovery(account, account.network.request(sendCode,') == 1
    assert migration.index('account.changedMasterDatacenterId(') < migration.index(
        'withLoginRecovery(updatedAccount, updatedAccount.network.request(sendCode,')
    assert send.count('.request(sendCode,') == 2
    assert core.count('withLoginRecovery(') == 3  # definition, initial request and migration
    assert send.count('timeout(20.0, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.timeout))') == 1
    assert send.count('return codeAndAccount') == 1
    assert not re.search(r'\bsendAuthorizationCode\(', send)
    assert not re.search(r'\|>\s*(?:retry|restart)\w*\b', send)
    assert core.count('context.xgBeginLogin(') == core.count('context.xgEndLogin(') == 1
    assert send.count('pendingCode.start(') == 1
    assert send.count('pendingCode') == 2  # declaration and one subscription
    wrapper = initial.split('func withLoginRecovery(', 1)[1].split('let codeAndAccount =', 1)[0]
    assert 'let attempt = NSObject()' in wrapper
    assert 'context.xgBeginLogin(attempt, datacenterId: account.network.datacenterId' in wrapper
    assert wrapper.index('context.xgBeginLogin(') < wrapper.index('pendingCode.start(')
    assert 'subscriber.putError(MTRpcError(errorCode: -1, errorDescription: "XG_LOGIN_BIND_FAILED"))' in wrapper
    assert 'return .fail(.generic(info: (Int(error.errorCode), error.errorDescription)))' in migration
    cleanup = wrapper.split('return ActionDisposable {', 1)[1]
    assert 'context.xgEndLogin(attempt)' in cleanup and 'request.dispose()' in cleanup

    ui = (modules / 'AuthorizationUI/Sources/AuthorizationSequenceController.swift').read_text()
    login = ui.split('controller.loginWithNumber =', 1)[1].split('controller.loginWithPasskey =', 1)[0]
    assert login.count('sendAuthorizationCode(') == 1
    assert login.count('.startStrict(') == 1
    assert login.index('controller?.inProgress == false') < login.index('controller?.inProgress = true')
    assert ui.count('XG_LOGIN_BIND_FAILED') == 1
    error = login.split('status == -1, reason == "XG_LOGIN_BIND_FAILED" {', 1)[1].split('break', 1)[0]
    assert 'languageCode.hasPrefix("ru")' in error
    assert 'Не удалось восстановить соединение' in error and 'Could not reconnect' in error
    assert 'Common_OK' in error and '/login' not in error
    assert 'controller.inProgress = false' in login and 'controller.dismissConfirmation()' in login
    timeout = login.split('case .timeout:', 1)[1]
    assert 'Login_NetworkError' in timeout and 'makeProxySettingsController(' in timeout


def test_xg_login_probe_scope(patched):
    mt = patched / 'submodules/MtProtoKit/Sources'
    context = (mt / 'MTContext.m').read_text()
    auth = (mt / 'MTDatacenterAuthAction.m').read_text()
    assert 'strongSelf.xgRejectedKeyId = persistentAuthInfo.authKeyId;' in auth
    rejection = context.split('if ([MTDatacenterAuthAction bindErrorMeansPermanentKeyIsUnknown:action.bindError]) {', 1)[1]
    rejection = rejection.split('// The server no longer knows the permanent key', 1)[0]
    assert 'parsedKey.selector == MTDatacenterAuthInfoSelectorEphemeralMain' in rejection
    assert 'xgHandleRejectedLoginKey:action.xgRejectedKeyId dc:parsedKey.datacenterId' in rejection
    begin = context.split('- (void)xgBeginLogin:', 1)[1].split('\n}', 1)[0]
    assert 'dc <= 0 || self.authActionFactory != nil' in begin
    assert '_xgLoginState = XGLoginIdle;' in begin
    end = context.split('- (void)xgEndLogin:', 1)[1].split('\n}', 1)[0]
    assert end.index('if (_xgLoginAttempt == attempt)') < end.index('[_xgLoginProbe dispose]')
    cleanup = context.split('- (void)cleanup', 1)[1].split('\n}', 1)[0]
    for block in (end, cleanup):
        assert '_xgLoginAttempt = nil;' in block and '_xgLoginFailed = nil;' in block
        assert block.index('[_xgLoginProbe dispose]') < block.index('_xgLoginProbe = nil;')
    handler = context.split('- (void)xgHandleRejectedLoginKey:', 1)[1].split('\n}', 1)[0]
    guards, steps = handler.split('switch (XGLoginTransition(', 1)
    for check in ('attempt != _xgLoginAttempt', 'dc != _xgLoginDc', 'self.authActionFactory != nil',
                  'key.authKeyId == keyId', '_datacenterAuthInfoById[main] == nil',
                  '_datacenterAuthActions[main] == nil', '_tempKeyRefreshActions[main] == nil'):
        assert check in guards
    assert 'checkIfLoggedOut:' not in handler and 'contextLoggedOut:' not in handler
    assert handler.count('authInfo:nil') == 1
    replacement = steps.split('case XGReplace:', 1)[1].split('return;', 1)[0]
    assert 'authInfo:nil selector:MTDatacenterAuthInfoSelectorPersistent' in replacement
    assert 'selector:MTDatacenterAuthInfoSelectorEphemeralMain allowUnboundEphemeralKeys:false' in replacement
    assert '_xgLoginFailed()' in steps.split('case XGFail:', 1)[1].split('return;', 1)[0]
    probe = steps.split('case XGProbe:', 1)[1]
    assert 'checkIfAuthKeyRemovedWithContext:self datacenterId:dc authKey:candidate' in probe
    assert 'timeout:7.0 onQueue:[MTContext contextQueue] orSignal:[MTSignal single:@false]' in probe
    assert 'xgHandleRejectedLoginKey:keyId dc:dc attempt:attempt verdict:removed' in probe


def test_winter_intro(patched):
    import gzip
    sub = patched/'submodules'
    source = (sub/'AuthorizationUI/Sources/AuthorizationSequenceSplashController.swift').read_text()
    intro = (sub/'RMIntro/Sources/platform/ios/RMIntroViewController.m').read_text()
    scene = (sub/'RMIntro/Sources/core/animations.c').read_text()
    asset = patched/'Telegram/Telegram-iOS/Resources/XeroIntro.tgs'
    assert asset.read_bytes() == (ROOT/'ios/assets/intro/XeroIntro.tgs').read_bytes()
    anim = json.loads(gzip.decompress(asset.read_bytes()))
    assert (anim['w'],anim['h'],anim['fr'],anim['op']-anim['ip']) == (512,512,60,180)
    for check in ('CGSize(width: 190.0, height: 190.0)', '.still(.start) : .loop',
                  'AnimatedStickerNodeLocalFileSource(name: "XeroIntro")',
                  'if !self.theme.overallDarkAppearance', 'mascot?.visibility = visible'):
        assert check in source
    assert 'draw_textured_shape(&telegram_' not in scene
    assert 'self.xgPlayMascot(NO)' in intro
    assert 'scrollView.contentOffset.x / scrollView.bounds.size.width' in intro
    assert '[_glkView addSubview:self.xgMascot]' in intro
    assert '[self.xgMascot removeFromSuperview]' in intro


def test_intro_mascot_alignment(patched, tmp_path):
    import gzip
    view = (patched/'submodules/RMIntro/Sources/platform/ios/RMIntroViewController.m').read_text()
    assert 'xgMascotCenter(_glkView.bounds, CGRectGetWidth(self.xgMascot.bounds), [self deviceScreen])' in view
    assert '_glkView.clipsToBounds = NO;' in view
    asset = patched/'Telegram/Telegram-iOS/Resources/XeroIntro.tgs'
    layers = {l['nm']: l for l in json.loads(gzip.decompress(asset.read_bytes()))['layers']}
    frame = layers['Frame']['ks']
    eyes = layers['XeroGram']['shapes'][1:3]
    centers = [eye['ks']['k'][0]['s'][0]['v'][0][0] for eye in eyes]
    anchor = frame['p']['k'][0] + sum(centers) / 2 * frame['s']['k'][0] / 100
    enum = view[view.index('typedef enum {'):view.index('} DeviceScreen;') + len('} DeviceScreen;')]
    geometry = view[view.index('static CGPoint xgMascotCenter'):view.index('typedef struct {\n    int page;')]
    driver = tmp_path / 'layout.c'
    driver.write_text("""
#include <assert.h>
#include <math.h>
typedef double CGFloat;
typedef struct { double x, y; } CGPoint;
typedef struct { double width, height; } CGRect;
#define CGRectGetMidX(r) ((r).width / 2.0)
#define CGRectGetMidY(r) ((r).height / 2.0)
#define CGPointMake(x,y) ((CGPoint){x,y})
""" + enum + geometry + f"\nstatic const double anchor = {anchor};\n" + """
static void check(DeviceScreen screen, double width, double glY, double pageY, double drop) {
    double gl = (screen == iPad || screen == iPadPro) ? 240 : 200;
    CGPoint p = xgMascotCenter((CGRect){gl, gl}, 190, screen);
    double left = (width - gl) / 2 + p.x - 95;
    double top = glY + p.y - 95;
    assert(fabs(left + anchor / 512 * 190 - width / 2) < 0.001);
    assert(p.y == gl / 2 + drop);
    assert(left >= 0 && left + 190 <= width);
    // The title lives in a scroll view positioned 20 pt below the origin.
    assert(top >= 0 && top + 190 < 20 + pageY);
}
int main(void) {
    check(Inch35, 320, 42, 215, -4);
    check(Inch35, 320, 2, 175, -4);
    check(Inch4, 320, 62, 245, -4);
    check(Inch47, 375, 87, 295, 24);
    check(Inch55, 402, 107, 330, 24);
    check(Inch65, 414, 147, 370, 24);
    check(iPad, 768, 211, 485, 12);
    check(iPad, 1024, 121, 335, 12);
    check(iPadPro, 1024, 331, 605, 12);
    check(iPadPro, 1366, 221, 435, 12);
    return 0;
}
""")
    binary = tmp_path / 'layout'
    subprocess.run(['cc', '-std=c11', '-Wall', '-Werror', str(driver), '-o', str(binary)],
                   check=True, timeout=30)
    subprocess.run([str(binary)], check=True, timeout=10)


def test_new_app_icons(patched):
    app = patched/'Telegram/Telegram-iOS'
    build = (patched/'Telegram/BUILD').read_text().split('alternate_icon_folders = [')[1].split(']')[0]
    delegate = (patched/'submodules/TelegramUI/Sources/AppDelegate.swift').read_text()
    picker = (patched/'submodules/SettingsUI/Sources/Themes/ThemeSettingsAppIconItem.swift').read_text()
    idx = delegate.index('PresentationAppIcon(name: "BlueIcon"')
    names = (
        "Pearl Frost Origami Glitch Soundwave Snapshot Seigaiha Blueprint Deco Mosaic Rally "
        "Saturn Canvas Byte LiquidGlass Puffy Denim Papercut Pop Riso Chrome"
    ).split()
    assert '"Стекло" : "Liquid Glass"' in picker
    for name in names:
        assert (ROOT/'ios/assets/sources'/(name+'.svg')).is_file()
        assert build.count(f'"{name}"') == 1
        assert delegate.count(f'PresentationAppIcon(name: "{name}",') == 1
        assert picker.count(f'case "{name}":') == 1
        idx = delegate.index(f'PresentationAppIcon(name: "{name}", imageName: "{name}")', idx)
        assert f'"{name}"' in build and f'case "{name}":' in picker
        files = list((app/(name+'.alticon')).glob(name+'*.png'))
        assert len(files)==12
        for f in files:
            assert f.read_bytes()[16:24]==(app/'New2.alticon'/f.name.replace(name,'New2')).read_bytes()[16:24]


def test_mascot_and_clock_are_mutually_exclusive(patched, tmp_path):
    """Run the exact frame selection function without UIKit, including interrupted swipes."""
    rm = patched / 'submodules/RMIntro/Sources'
    view = (rm/'platform/ios/RMIntroViewController.m').read_text()
    scene = (rm/'core/animations.c').read_text()
    assert 'set_page([self xgSyncIntroFrame]);' in view
    assert 'BOOL hidden = frame.page != 0;' in view
    assert 'self.xgMascot.hidden = hidden;' in view
    assert 'self.xgMascot.alpha = frame.opacity;' in view
    draw = scene.split('glClear(GL_COLOR_BUFFER_BIT);', 1)[1]
    guard, clock = draw.split('draw_textured_shape(&fast_body, main_matrix, NORMAL);', 1)
    assert 'if (current_page == 0) {\n        prev_page = current_page;\n        return;' in guard
    assert 'else if (current_page == 1)' in clock
    assert 'draw_textured_shape(&fast_body, main_matrix, NORMAL);' in clock
    code = view[view.index('typedef struct {\n    int page;'):view.index('@implementation RMIntroViewController')]
    driver = tmp_path / 'intro.c'
    driver.write_text('#include <assert.h>\n' + code + """
int main(void) {
    for (int page = 0; page <= 1; ++page) {
        for (int direction = -1; direction <= 1; direction += 2) {
            for (int step = -200; step <= 1200; ++step) {
                double position = (direction > 0 ? step : 1000-step) / 1000.0;
                XGIntroFrame f = xgIntroFrame(page, position);
                assert(f.opacity >= 0.0 && f.opacity <= 1.0);
                if (position <= 0.0) assert(f.opacity == 1.0);
                if (position < 0.5) assert(f.page == 0 && f.opacity > 0.0);
                else assert(f.page == 1 && f.opacity == 0.0);
            }
        }
    }
    for (int page = 2; page < 6; ++page) {
        XGIntroFrame f = xgIntroFrame(page, page-0.8);
        assert(f.page == page && f.opacity == 0.0);
    }
    return 0;
}
""")
    binary = tmp_path / 'intro'
    subprocess.run(['cc', '-std=c11', '-Wall', '-Werror', str(driver), '-o', str(binary)],
                   check=True, timeout=30)
    subprocess.run([str(binary)], check=True, timeout=10)


def test_gram_emoji_source_and_tint(patched):
    import gzip
    import hashlib
    assets = ROOT / 'ios/assets'
    raw = (assets/'sources/Gram.tgs').read_bytes()
    assert hashlib.sha256(raw).hexdigest() == '722c73d1c64fd6b5e2dbdef1e91cf0a3f133942423663906e945eee1a9df867d'
    vector = json.loads(gzip.decompress(raw))
    assert vector['op'] - vector['ip'] == 1
    raster = (assets/'XGCrystal.png').read_bytes()
    assert raster[16:26] == (288).to_bytes(4, 'big') * 2 + bytes([8, 6])
    assert hashlib.sha256(raster).hexdigest() == 'c00998d3bf13cc9d6c63a04ff0d41ab6321d429c8a1cf30a064153f73ab45305'
    peer = patched/'submodules/TelegramUI/Components/PeerInfo'
    for name in ['PeerInfoScreen/Sources/PeerInfoHeaderNode.swift', 'ProfileScreen/Sources/PageCore/ProfilePageCore+Music.swift']:
        header = (peer/name).read_text()
        assert 'stars ? .alwaysOriginal : .alwaysTemplate' in header
        assert 'Wallet/XGCrystal' in header
    assert 'button.tintColor = colors.pillText' in (peer/'ProfileScreen/Sources/PageCore/ProfilePageCore+Music.swift').read_text()
    assert 'b.tintColor = balanceTextColor' in (peer/'PeerInfoScreen/Sources/PeerInfoHeaderNode.swift').read_text()


def test_currency_signature_and_both_call_sites(patched):
    # Build 13 passed Swift parsing, but the receipt still supplied an obsolete theme argument.
    components = patched / 'submodules/TelegramUI/Components'
    diamond = (components / 'Premium/PremiumDiamondComponent/Sources/PremiumDiamondComponent.swift').read_text()
    receipt = (components / 'Chat/ChatMessageTransferBubbleContentNode/Sources/ChatMessageTransferBubbleContentNode.swift').read_text()
    amount = (components / 'Wallet/WalletSendScreen/Sources/WalletSendAnimatedAmountField.swift').read_text()
    assert 'public func xgCurrency(stars: Bool, visible: Bool, size: CGSize, width: CGFloat = 42.0)' in diamond
    assert 'let starSize = CGSize(width: width, height: width)' in diamond
    assert receipt.count('.xgCurrency(') == amount.count('.xgCurrency(') == 1
    assert (
        'diamond.xgCurrency(stars:self.xgStarsCard,'
        'visible:self.visibility!=.none&&!self.isAwaitingTransferFlight,size:size,width:38.0)'
    ) in ''.join(receipt.split())
    assert (
        '?.xgCurrency(stars:self.xgStars,visible:isVisible&&self.isApplicationInForeground,'
        'size:self.gramAnimationSize)'
    ) in ''.join(amount.split())


def test_amount_star_is_the_supplied_emoji(patched):
    import gzip
    import hashlib

    asset = patched / 'Telegram/Telegram-iOS/Resources/XeroStar.tgs'
    raw = asset.read_bytes()
    assert raw == (ROOT / 'ios/assets/XeroStar.tgs').read_bytes()
    # Telegram custom emoji 5848021027782661221 in TgPremiumIcons.
    assert hashlib.sha256(raw).hexdigest() == 'af377f1f262a60ebdc5d7dc42db0187f1350082b98c285c39064a21fa2f8bc8a'
    animation = json.loads(gzip.decompress(raw))
    assert (animation['w'], animation['h'], animation['fr'], animation['op']-animation['ip']) == (512, 512, 60, 140)
    diamond = patched / 'submodules/TelegramUI/Components/Premium/PremiumDiamondComponent'
    code = (diamond / 'Sources/PremiumDiamondComponent.swift').read_text()
    for module in ('AnimatedStickerNode', 'TelegramAnimatedStickerNode'):
        assert f'"//submodules/{module}:{module}"' in (diamond / 'BUILD').read_text()
        assert 'import ' + module in code
    for part in ('self.diamondLayer.isHidden = stars', 'if let current = self.xgStar',
                 'AnimatedStickerNodeLocalFileSource(name: "XeroStar")',
                 '(size.width - starSize.width) * 0.5',
                 '(size.height - starSize.height) * 0.5', 'star.visibility = true',
                 'isReduceMotionEnabled ? .still(.start) : .loop'):
        assert part in code
    assert code.count('star.setup(') == 1
    assert 'xgStarTurn' in code and 'self.diamondLayer.spin(velocity, decay: decay)' in code


def test_private_chat_gift_shortcut_without_subscription_prices(patched):
    src = patched / 'submodules/TelegramUI/Sources'
    code = (src / 'Chat/ChatControllerLoadDisplayNode.swift').read_text()
    block = code.split('}, openPremiumGift: { [weak self] in', 1)[1].split('}, openSuggestPost:', 1)[0]
    before, after = block.split('if state.premiumGiftOptions.isEmpty {', 1)
    for check in ('peerId.namespace == Namespaces.Peer.CloudUser', 'user.id == peerId',
                  '!user.isDeleted', 'user.botInfo == nil', '!user.flags.contains(.isSupport)',
                  'state.disallowedGifts != TelegramDisallowedGifts.All', 'isPremiumDisabled',
                  'case .scheduledMessages', 'guard self.context.starsContext != nil else'):
        assert check in before
    empty, priced = after.split('} else {', 1)
    assert 'makeGiftOptionsController(' in empty and 'peerId: peerId, premiumOptions: []' in empty
    assert 'hasBirthday: state.hasBirthdayToday' in empty and 'self.push(controller)' in empty
    assert 'self?.hintPlayNextOutgoingGift()' in empty
    assert 'presentAttachmentMenu' not in empty
    assert priced.count('self.presentAttachmentMenu(subject: .gift)') == 1
    assert 'incrementDismissedPremiumGiftSuggestion' in priced
    assert 'mode: .gifts' in priced


def test_system_web_app_entry_points(patched):
    modules = patched / 'submodules'
    web = (modules / 'WebUI/Sources/WebAppController.swift').read_text()
    chat = (modules / 'TelegramUI/Sources/Chat/ChatControllerOpenWebApp.swift').read_text()
    assert chat.count('xgMainLaunch:') == 1
    assert 'xgMainLaunch: url.isEmpty && !isInline)' in chat
    assert 'if url.isEmpty {\n                    webViewSignal = context.engine.messages.requestMainWebView(' in chat
    assert 'self.xgMainLaunch = params.xgMainLaunch' in web
    assert 'self.load(url: parsedUrl, systemEntry: controller.xgMainLaunch)' in web
    assert 'let xgMainLaunch: Bool' in web and 'xgMainLaunch: Bool = false' in web
    menu = web.split('self.context.engine.messages.requestWebView(', 1)[1]
    assert 'fromMenu: controller.source == .menu' in menu
    assert 'strongSelf.load(url: parsedUrl, systemEntry: strongSelf.controller?.source == .menu)' in menu
    assert '!self.xgIsRegisteredMenu(url)' in web
    assert 'root["xg_system_web_apps"]' in web
    assert 'controller.botId.namespace == Namespaces.Peer.CloudUser' in web
    assert 'apps[String(controller.botId.id._internalGetInt64Value())]' in web
    assert '/botfather/' not in web and '93372553' not in web
    assert 'self.load(url: parsedUrl)' in web.split('func loadExternal(', 1)[1].split('func setupWebView()', 1)[0]


def test_system_web_app_navigation_and_config_retry(patched):
    sources = patched / 'submodules/WebUI/Sources'
    web = (sources / 'WebAppController.swift').read_text()
    code = (sources / 'XGSystemWebAppLaunch.swift').read_text()
    assert code == (ROOT / 'ios/native/XGSystemWebAppLaunch.swift').read_text()
    assert web.index('!self.xgLaunch.prepare(') < web.index('self.webView?.load(URLRequest(url: url))')
    assert 'address != nil || isTelegramMeLink(url.absoluteString)' in web
    assert 'self.context.engine.accountData.refreshedAppConfiguration()' in web
    assert 'self.xgConfigRequest.dispose()' in web
    assert 'self.load(url: url, systemEntry: true, configuration: config)' in web
    assert 'timeout(8.0, queue: .mainQueue(), alternate: .single(nil))' in web
    assert 'self?.xgRetryLaunch(url)' in web and 'self.xgLaunchError(url)' in web
    policy = web.split('decidePolicyFor navigationAction:', 1)[1].split('createWebViewWith', 1)[0]
    assert policy.index('self.xgLaunch.consume(') < policy.index('if isTelegramMeLink(url)')
    assert 'navigationAction.targetFrame?.isMainFrame == true' in policy
    assert 'navigationAction.navigationType == .other' in policy
    assert 'method: navigationAction.request.httpMethod' in policy
    assert 'decisionHandler(.cancel)' in policy and 'self.controller?.openUrl(' in policy
    for part in ('defer { pending = nil }', 'mainFrame, initial, method == "GET"',
                 'address.utf8.elementsEqual(registered.utf8)', 'url.absoluteString.utf8.elementsEqual(pending.utf8)',
                 'registered.hasPrefix("https://")', 'parts.percentEncodedQuery == nil', 'parts.user == nil'):
        assert part in code
    assert 'ios/native/XGSystemWebAppLaunch.swift ios/ci/SystemWebAppTest.swift' in WORKFLOW
    assert WORKFLOW.count('"$RUNNER_TEMP/verify-webapp"') == 2


def test_device_language_resources(patched):
    resource = patched / "Telegram/Telegram-iOS/Resources/XGWelcome.json"
    assert resource.read_bytes() == (ROOT / "ios/assets/XGWelcome.json").read_bytes()
    assert '"Telegram-iOS/Resources/**/*"' in (patched / "Telegram/BUILD").read_text()
    packs = json.loads(resource.read_text())
    assert len(packs) == 33 and {"ru", "ar", "en", "pt-br", "zh-hant", "zh-hans"} <= packs.keys()
    for lang, pack in packs.items():
        assert re.fullmatch(r"[a-z]{2}(?:-[a-z]{2,4})?", lang)
        assert pack.keys() == packs["en"].keys()
        assert all(isinstance(s, str) and s.strip() and len(s) < 1024 for s in pack.values())
        assert pack["Tour.Title1"] == "XeroGram"
        for page in range(1, 7):
            assert pack[f"Tour.Title{page}"] and pack[f"Tour.Text{page}"]
        assert pack["Login.PhoneAndCountryHelp"] and pack["Login.Continue"]
    for lang, start, phone in [
        ("ru", "Начать общение", "Телефон"),
        ("ar", "بدء المراسلة", "هاتفك"),
        ("en", "Start Messaging", "Your Phone"),
    ]:
        assert (packs[lang]["Tour.StartButton"], packs[lang]["Login.PhoneTitle"]) == (start, phone)


def test_device_language_before_auth(patched):
    sources = patched / "submodules/AuthorizationUI/Sources"
    swift = (sources / "AuthorizationSequenceSplashController.swift").read_text()
    assert (sources / "XGDeviceLanguage.swift").read_bytes() == (ROOT / "ios/assets/XGDeviceLanguage.swift").read_bytes()
    assert "strings: self.presentationData.strings" in (sources / "AuthorizationSequenceController.swift").read_text()
    assert "guard strings === defaultPresentationStrings else { return strings }" in swift
    assert "preferred: Locale.preferredLanguages, available: Array(welcomePacks.keys)" in swift
    assert "availableLocalizations.first" not in swift and "currentlySuggestedLocalization" not in swift
    assert swift.count("self?.activateLocalization(welcome)") == 2
    assert 'title: tour["Tour.StartButton"]' in swift and "welcomeStrings: tour" in swift
    assert 'localizedTitle: "English", code: "en"' in swift
    assert 'if code == "en"' in swift and "self?.activateLocalization(defaultPresentationStrings)" in swift
    rm = patched / "submodules/RMIntro"
    for path in ["PublicHeaders/RMIntro/RMIntroViewController.h", "Sources/platform/ios/RMIntroViewController.m"]:
        assert "welcomeStrings:(NSDictionary<NSString *, NSString *> *)welcomeStrings" in (rm / path).read_text()
    intro = (rm / "Sources/platform/ios/RMIntroViewController.m").read_text()
    assert intro.index("englishStrings[key] = welcomeStrings[key];") < intro.index("_headlines = @[")


def test_device_language_retry_and_timeout(patched):
    source = patched / "submodules/AuthorizationUI/Sources/AuthorizationSequenceSplashController.swift"
    activation = source.read_text().split("private func activateLocalization", 1)[1]
    assert "guard self.startButton.isEnabled else { return }" in activation
    assert activation.index("get(LocalizationSettings.self) == nil") < activation.index("downloadAndApplyLocalization")
    assert "guard let self, needsLanguage else { return .complete() }" in activation
    assert "timeout(5.0, queue: .mainQueue(), alternate: .fail(.generic))" in activation
    assert "catch` { _ -> Signal<Void, NoError> in .complete() }" in activation
    assert activation.index("activation.start(completed:") < activation.rindex("get(LocalizationSettings.self)")
    assert "stringsValue = welcome" in activation
    assert activation.index("self?.startButton.isEnabled = true") < activation.index("self?.pressNext(strings: strings)")


def test_xg_websocket_patch(patched):
    mt = patched / "submodules/MtProtoKit"
    sources = mt / "Sources"
    tcp = (sources / "MTTcpConnection.m").read_text()
    transport = (sources / "MTTcpTransport.m").read_text()
    socket = (sources / "XGWebSocket.m").read_text()
    assert '"Network",' in (mt / "BUILD").read_text()
    assert "transportContext.xgMedia || scheme.media" in transport
    assert "transportContext.connection.xgRoute = transportContext.xgRoute" in transport
    assert tcp.index("if (_socket == nil) {") < tcp.index("if (!_xgManualProxy && _mtpIp == nil && _socksIp == nil && !_interface.length)")
    assert tcp.index("if (!XGUseDirect(") < tcp.index("[[XGWebSocket alloc]")
    assert "[socket resetDelegate];" in tcp and "GCDAsyncSocket *socket = _socket;" not in tcp
    assert "if (_readyToSendData) return;" in tcp and "xgStartStream" in tcp
    assert 'wss://web.xerogram.me/apiws' in socket and 'protocols:@[@"binary"]' in socket
    assert "completionHandler(nil)" in socket and "didReceiveChallenge" not in socket
    assert "if (_media && XGFirstWrite(&_stream))" in socket and "5 * NSEC_PER_SEC" in socket
    assert "XGReceived(" in socket and "XGPartial(" in socket and "XGRequest(" in socket
    assert "UIApplicationWillEnterForegroundNotification" in socket and "nw_path_monitor_cancel" in socket
    assert "sendPingWithPongReceiveHandler" in socket and "sendCode" not in socket
    assert "if (!_media) [self watchForSilence];" in socket
    assert "XGSilenceDue(&socket->_stream, token)) [socket probe]" in socket
    assert "XGFinishProbe(&socket->_stream, token)) [socket fail:false]" in socket


def test_sync_retry_scope_and_committed_cursor(patched):
    core = patched / "submodules/TelegramCore/Sources"
    gate = (core / "Network/NetworkRequestGate.swift").read_text()
    methods = gate.split("switch request.shortMetadata.functionName", 1)[1].split("default:", 1)[0]
    assert set(re.findall(r'"(\w+\.\w+)"', methods)) == {
        "updates.getState", "updates.getDifference", "messages.getDialogs",
        "messages.getPinnedDialogs", "messages.getDialogFilters"}
    assert "options.needsTimeoutTimer = true" in methods
    assert "if syncRead && !closedMeanwhile" in gate
    assert "entry.claim(timedOut: true)" in gate
    assert "if self.claimed || (timedOut && self.waitingForServer)" in gate
    assert "context.floodWaitSeconds > 0" in gate
    assert gate.index("entry.cancel?.dispose()") < gate.index("XG_SYNC_TIMEOUT")
    assert "entry.fail(NetworkRequestGate.closedError)" in gate
    # Neither an empty account nor a retry must synthesize a replacement pts.
    sync = (core / "State/Sync/DifferencePolicy.swift").read_text()
    assert "pts: state.pts" in sync and "qts: state.qts" in sync
    assert "state.initialState.state != authorizedState" in sync
    assert ".stateChangedMeanwhile" in sync
    manager = (core / "State/AccountStateManager.swift").read_text()
    assert "Api.functions.updates.getState())\n                        |> retryRequest" in manager
    assert "retryingDifferenceRequest(requestDifference(network: network, from: authorizedState" in manager


def test_xg_profile_and_settings_card_presentation(patched):
    ui = patched / "submodules/TelegramUI"
    peer = ui / "Components/PeerInfo"
    shared = (ui / "Sources/SharedAccountContext.swift").read_text()
    assert "SharedAccountContextImpl: SharedAccountContext, XGProfileCardPresenter {" in shared
    for target in ("PeerInfoScreen/Sources/PeerInfoScreen.swift", "ProfileScreen/Sources/ProfileScreen.swift"):
        source = (peer / target).read_text()
        assert "presenter.xgShowProfileCard(" in source and "button: button" in source
    settings = (peer / "ProfileScreen/Sources/Settings/SettingsScreen.swift").read_text()
    assert "presenter.xgShowProfileCard(" in settings and "button: button" in settings
    taps = (peer / "ProfileScreen/Sources/PageCore/ProfilePageCore+Music.swift").read_text()
    for screen in ("ProfileScreen", "SettingsScreen"):
        assert f"(self.controller as? {screen})?.openXGCard(sender)" in taps
    assert "openXGCard(sender.tag)" not in taps
    assert shared.index("let flight = XGProfileFlight(button: button)") < shared.index("self.xgProfileRequest.set(")
    assert "controller.prepareProfileTransition(flight: flight, cards: cards)" in shared
    assert "self.xgProfileRequest.set(" in shared and "navigation.topViewController === source" in shared
    assert "!(source is XGWalletHost)" in shared and "peer.id == peerId" in shared
    host = (ui / "Sources/XGWalletHost.swift").read_text()
    assert "prepareProfileTransition" not in host.split("final class XGWalletHost")[0]
    assert "if profileFlight?.active == true" in host and "pendingRebuild = true" in host
    assert "guard profileFlight != nil, scrollView === pager, cards.count == 2" in host
    assert "pager.contentOffset.x / pager.bounds.width" in host
    assert "blend(cards[0].kind.tint, cards[1].kind.tint)" in host


def test_profile_backdrop_and_layout(patched):
    host = (patched / "submodules/TelegramUI/Sources/XGWalletHost.swift").read_text()
    assert "makeCustomZoomBlurEffect(isLight:" in host and "?? UIBlurEffect(" in host
    assert "UIAccessibility.isReduceTransparencyEnabled" in host
    assert "fractionComplete = background * (2.0 / 3.0)" in host
    assert "profileBlur?.alpha" not in host and "profileDim?.alpha = background" in host
    layout = host.split("override func viewDidLayoutSubviews()")[-1].split("func scrollViewDidScroll")[0]
    assert "profileBlur?.frame = view.bounds" in layout and "profileDim?.frame = view.bounds" in layout
    assert "where face.superview === pager" in layout
    assert layout.index("face.frame =") < layout.index("beginProfileIfReady()")
    assert "guard profileVisible" in host and "!faces[pages.currentPage].bounds.isEmpty" in host
    assert "profileBlurAnimator?.stopAnimation(true)" in host


def test_card_return_uses_visible_currency(patched):
    ui = patched / "submodules/TelegramUI/Sources"
    host = (ui / "XGWalletHost.swift").read_text()
    motion = (ui / "XGProfileFlight.swift").read_text()
    assert "for currency in [SGWalletCardKind.gram,.stars]" in host
    model = (ROOT / "ios/core/XeroGramCards.swift").read_text()
    assert "case gram = 0" in model and "case stars = 1" in model
    taps = (ui.parent / "Components/PeerInfo/ProfileScreen/Sources/PageCore/ProfilePageCore+Music.swift").read_text()
    assert "button.tag = Int(card.kind.rawValue)" in taps
    assert "if out && !flight.active && pager.bounds.width > 0" in host
    assert host.index("select(index)") < host.index("let face = faces.indices.contains") < host.index("flight.animate(in: view, kind: kind")
    assert "kind = cards[index].kind" in host
    assert "let tag = Int(kind.rawValue)" in motion and "first { $0.tag == tag }" in motion
    assert "if !closing, tag == initialTag" in motion and "source.tag == tag" in motion
    assert "root.convert(initialFrame, from: window)" in motion
    assert "self.liftLabel(by: -source.height * labelLift)" in motion
    assert "shutter?.clipsToBounds = clipped" in motion and "part.transform = original" in motion
    assert "restore(keepLabelHidden: !out && self.usesFlight)" in motion
    assert motion.index("if out && !interrupted { restoreLabel() }") < motion.index("sourceFrame = origin(")
    assert "let from = progress" in motion and "from + (target - from)" in motion
    assert "if !interrupted, let face" in motion and "let dismissing = out && !interrupted" in motion


def test_xg_native_profile_motion(patched):
    ui = patched / "submodules/TelegramUI"
    motion = (ui / "Sources/XGProfileFlight.swift").read_text()
    template = (ROOT / "ios/native/XGProfileFlight.swift.in").read_text()
    assert not (ROOT / "ios/ui/XGProfileFlight.swift").exists()
    before, after = template.split("            // XG_NATIVE_POSE")
    assert motion.startswith(before) and motion.endswith(after)
    original = (ui / "Components/Wallet/PeerWalletScreen/Sources/PeerWalletScreen.swift").read_text()
    assert "XG_NATIVE_POSE" not in motion and "WalletCardComponent." not in motion
    for section, end in [("func smooth(_ value: CGFloat)", "if self.usesFlight,"),
                         ("let halfWidth = self.cardFrame.width", "let reach = WalletCardComponent.View"),
                         ("let sideways = self.cardFrame.width", "let labelLift =")]:
        assert original[original.index(section):original.index(end, original.index(section))].strip() in motion
    assert "0.79" in motion and "0.3 * Double(from)" in motion
    assert "guard !closing, out || !started" in motion and "out && !interrupted" in motion
    assert "source.window === window" in motion and "view.isHidden" in motion
    assert "root.bounds.size != self.animationSize" in motion and "UIAccessibility.isReduceMotionEnabled" in motion
    assert "face.layer.transform = CATransform3DIdentity" in motion
    assert "face.layer.transform = transform" in motion and "pager.addSubview(face)" in motion


GIFT_OPTIONS = "submodules/TelegramUI/Components/Gifts/GiftOptionsScreen/Sources/GiftOptionsScreen.swift"


def test_gift_market_route_wires_tap_badge_price_and_filters(patched):
    code = (patched / GIFT_OPTIONS).read_text()
    route = ("XGGiftRoute(gift, isChannel: component.peerId.namespace == Namespaces.Peer.CloudChannel, "
             "inMarket: self.starsFilter == .resale)")
    assert code.count(route) == 3
    assert "let limited = gift.perUserLimit?.remains == 0" in code
    assert "let soldOut = gift.soldOut != nil || gift.availability?.remains == 0" in code
    assert "let listed = (gift.availability?.resale ?? 0) > 0" in code
    assert "listed && (soldOut || limited || isChannel || inMarket)" in code
    tap = code.split("private func openGift(", 1)[1].split("private var isInAttachmentMenu", 1)[0]
    assert tap.index("!skipDateCheck") < tap.index(route) < tap.index("Gift_Options_Gift_BuyLimitReached")
    assert tap.index("if route == .market || auctionResale {") < tap.index("makeGiftStoreController(")
    assert "route == .limitReached" in tap and "makeGiftAuctionViewScreen(" in tap
    tile = code.split("var isSoldOut = false", 1)[1].split("self.openGift(gift: gift)", 1)[0]
    assert tile.index(route) < tile.index("Gift_Options_Gift_Resale") < tile.index("color: .green")
    assert "if !isSoldOut && gift.flags.contains(.requiresPremium)" in tile
    assert "switch " + route in tile and "price = XGGiftRoute.marketPrice" in tile
    assert "fallback: environment.strings.Gift_Options_Gift_Resale" in tile
    assert '"Лимит исчерпан" : environment.strings.Premium_LimitReached' in tile
    assert "availability.minResaleStars, stars > 0" in code
    assert "Int32(minResaleStars)" not in code
    assert 'availability.resale == 1 || stars == maximum ? "" : "+"' in code
    stock = code.rsplit("case .inStock:", 1)[1].split("case let .stars(", 1)[0]
    assert "XGGiftRoute(gift," in stock and "== .standard" in stock
    assert "availability.resale > 0, self.state?.disallowedGifts?.contains(.unique) != true" in code
    assert "availability.resale > 0 && self.state?.disallowedGifts?.contains(.unique) != true" in code
    assert "gift.availability?.remains == 0 ||" in code
    assert "XGGiftRoute(gift, isChannel: peerId.namespace == Namespaces.Peer.CloudChannel) == .market" in code


def test_gift_market_policy_in_swift(patched, tmp_path):
    """Run the actual patched decisions without UIKit or a live account."""
    swift = shutil.which("swift")
    if not swift:
        pytest.skip("Swift toolchain required for gift route scenarios")
    source = (patched / GIFT_OPTIONS).read_text()
    policy = source[source.index("private enum XGGiftRoute"):source.index("final class GiftOptionsScreenComponent:")]
    harness = tmp_path / "gift.swift"
    harness.write_text("""
enum StarGift {
    enum Flag: Hashable { case isAuction }
    struct Availability { var remains: Int32; var resale: Int64; var minResaleStars: Int64? }
    struct Limit { var remains: Int32 }
    struct Gift {
        var availability: Availability?
        var perUserLimit: Limit?
        var flags: Set<Flag> = []
        var soldOut: Int? = nil
    }
}
func presentationStringsFormattedNumber(_ n: Int64, _ separator: String) -> String { String(n) }
""" + policy + """
func check() {
    var gift = StarGift.Gift(availability: .init(remains: 31, resale: 34, minResaleStars: 300),
                             perUserLimit: .init(remains: 1))
    func price() -> String {
        XGGiftRoute.marketPrice(gift, maximum: 1000000, separator: "", fallback: "Маркет")
    }
    precondition(XGGiftRoute(gift, isChannel: false) == .standard)
    precondition(XGGiftRoute(gift, isChannel: true) == .market)
    precondition(XGGiftRoute(gift, isChannel: false, inMarket: true) == .market)
    gift.perUserLimit?.remains = 0
    precondition(XGGiftRoute(gift, isChannel: false) == .market && price() == "# 300+")
    gift.flags = [.isAuction]
    precondition(XGGiftRoute(gift, isChannel: false) == .standard)
    gift.flags = []
    gift.availability?.resale = 1
    precondition(price() == "# 300")
    gift.availability?.minResaleStars = nil
    precondition(price() == "Маркет")
    gift.availability?.minResaleStars = 0
    precondition(price() == "Маркет")
    gift.availability?.resale = 0
    precondition(XGGiftRoute(gift, isChannel: false) == .limitReached)
    gift.perUserLimit = nil
    gift.availability?.remains = 0
    precondition(XGGiftRoute(gift, isChannel: false) == .soldOut)
    gift.availability?.resale = 2
    gift.availability?.minResaleStars = 1000000
    precondition(XGGiftRoute(gift, isChannel: false) == .market && price() == "# 1000000")
    gift.availability = nil
    precondition(XGGiftRoute(gift, isChannel: false) == .standard)
}
check()
""")
    subprocess.run([swift, harness], check=True, timeout=60)
