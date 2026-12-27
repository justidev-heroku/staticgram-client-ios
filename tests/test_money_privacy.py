"""Verify the money privacy overlay without launching Telegram."""
import re
import shutil
import subprocess

import pytest

from test_ios import ROOT, patched


CORE = ROOT / "ios/core/XGMoneyPrivacy.swift"
SCREEN = ROOT / "ios/settings/XGMoneyPrivacyController.swift"


@pytest.fixture(scope="module")
def privacy(patched):
    sources = patched / "submodules/SettingsUI/Sources"
    return (sources / "Privacy and Security/PrivacyAndSecurityController.swift").read_text()


def test_money_privacy_overlay(patched):
    modules = patched / "submodules"
    for module, source in (
        ("SettingsUI", SCREEN),
        ("TelegramCore", CORE),
        ("TelegramApi", ROOT / "ios/api/XeroGramMoneyApi.swift"),
    ):
        assert (modules / module / "Sources" / source.name).read_bytes() == source.read_bytes()
    assert '"//submodules/TelegramCore:TelegramCore"' in (modules / "SettingsUI/BUILD").read_text()
    assert '"//submodules/TelegramApi:TelegramApi"' in (modules / "TelegramCore/BUILD").read_text()


def test_money_row_after_gifts_when_loaded_and_loading(privacy):
    # Telegram sorts by stable id, so append order alone cannot guarantee placement.
    stable = privacy.split("var stableId:", 1)[1].split("static func ==", 1)[0]
    ids = re.findall(r"case \.(\w+):\s*return (\d+)", stable)
    assert len({int(value) for _, value in ids}) == len(ids)
    ordered = [name for name, value in sorted(ids, key=lambda pair: int(pair[1]))]
    rows = ["giftsAutoSavePrivacy", "moneyPrivacy", "birthdayPrivacy"]
    start = ordered.index(rows[0])
    assert ordered[start:start + len(rows)] == rows
    entries = re.findall(r"entries\.append\(\.(\w+)", privacy)
    assert [name for name in entries if name in rows] == rows * 2
    assert re.search(r"case [^:]*\.moneyPrivacy[^:]*:\s*return PrivacyAndSecuritySection\.privacy\.rawValue", privacy)


def test_money_disclosure_opens_native_screen(privacy):
    items = privacy.split("func item(presentationData:", 1)[1]
    money = items.split("case let .moneyPrivacy(", 1)[1].split("case ", 1)[0]
    assert "ItemListDisclosureItem(" in money and "label: value" in money
    assert "arguments.openMoneyPrivacy()" in money
    assert "arguments.openGiftsPrivacy()" in items
    assert "self.openMoneyPrivacy = openMoneyPrivacy" in privacy
    assert re.search(r"openMoneyPrivacy:\s*\{[^}]*pushControllerImpl\?\(xgMoneyPrivacyController\(", privacy)


def test_money_row_tracks_confirmed_screen_value(privacy):
    assert privacy.count("XGMoneyPrivacyModel(account: context.account)") == 1
    assert "moneyPrivacy.state.start(" in privacy and "state.moneyPrivacy = value" in privacy
    assert "xgMoneyPrivacyController(context: context, model: moneyPrivacy)" in privacy
    assert "lhsValue == rhsValue" in privacy.split("case let .moneyPrivacy(", 1)[1].split("return false", 1)[0]
    rows = [line for line in privacy.splitlines() if "entries.append(.moneyPrivacy(" in line]
    assert len(rows) == 2
    assert all("state.moneyPrivacy.title(" in row and "state.moneyPrivacy.label(" in row for row in rows)


def test_money_privacy_native_choices():
    screen = SCREEN.read_text()
    for pair in (
        ("Деньги", "Money"),
        ("Кто может отправлять мне деньги?", "Who can send me money?"),
        ("Все", "Everybody"),
        ("Контакты", "Contacts"),
        ("Никто", "Nobody"),
    ):
        for label in pair:
            assert f'"{label}"' in screen
    assert "import PresentationDataUtils" in screen  # ItemListController(context:state:)
    assert "ItemListController(" in screen and "ItemListCheckboxItem(" in screen
    assert "XGMoneyPrivacyMode.allCases" in screen
    assert "state.mode == mode" in screen and "model.select(mode)" in screen


def test_money_privacy_waits_for_confirmation_and_recovers():
    screen = SCREEN.read_text()
    model = screen.split("class XGMoneyPrivacyModel", 1)[1].split("enum XGMoneyPrivacyEntry", 1)[0]
    assert "xgGetMoneyPrivacy(account:" in model and "xgSetMoneyPrivacy(account:" in model
    assert "current != mode" in model and "guard !self.current.busy" in model
    assert "state.mode != nil && !state.busy" in screen
    assert "deliverOnMainQueue" in model and "self.request.dispose()" in model
    pending, callbacks = model.split(".start(next:", 1)
    success, failure = callbacks.split("error:", 1)
    assert "self.current.busy = true" in pending
    assert "self.current = XGMoneyPrivacyState(mode: mode)" in success
    for phase in (pending, failure):
        assert not re.search(r"self\.current(?:\.mode)?\s*=(?!=)", phase)
    assert "self.current.busy = false" in failure and "self.current.failed = true" in failure
    assert "self.promise.set(self.current)" in failure
    assert "if state.failed" in screen and ".retry(" in screen and "model.refresh()" in screen
    assert '"Не удалось обновить настройку."' in screen and '"Could not update this setting."' in screen


def test_money_privacy_refreshes_before_writing():
    core = CORE.read_text()
    request, save = core.split("public func xgSetMoneyPrivacy(", 1)
    assert "sgApiGetMoneyPrivacy()" in request and "sgApiSetMoneyPrivacy(rules:" in request
    assert "automaticFloodWait: false" in request and "failOnServerErrors: true" in request
    assert "timeout(" in request and "alternate: .fail(" in request
    assert "XGMoneyPrivacyRules(response," in request and ".fail(.parse)" in request
    assert save.index("xgMoneyPrivacyRequest(account: account)") < save.index("mapToSignal") < save.index(
        "xgMoneyPrivacyRequest(account: account, rules: current.inputRules(for: mode))")
    assert "if current.mode == mode" in save
    assert "map { $0.mode }" in save and ".single(mode)" not in save


def test_money_privacy_keeps_all_exception_types(patched):
    schema = (patched / "submodules/TelegramApi/swift_scheme.tl").read_text()
    core = CORE.read_text()
    # Check every exception defined by the pinned schema, including chat and bot rules.
    cases = set(re.findall(r"^privacyValue(\w+)#", schema, re.M))
    exceptions = cases - {"AllowAll", "DisallowAll", "AllowContacts", "DisallowContacts"}
    assert {"AllowUsers", "DisallowUsers"} <= exceptions
    for kind in exceptions:
        body = core.split(f".privacyValue{kind}", 1)[1].split("case ", 1)[0]
        assert f".inputPrivacyValue{kind}" in body
    assert "return self.exceptions + [base]" in core
    assert "guard let user = users[id] else { return nil }" in core
    assert "ownId: .inputUserSelf" in core and "value.accessHash" in core
    for mode, value in (("everybody", "AllowAll"), ("contacts", "AllowContacts"), ("nobody", "DisallowAll")):
        assert re.search(rf"case \.{mode}:\s*base = \.inputPrivacyValue{value}\b", core)


# The generated TelegramApi types are only available during the iOS build. Supply
# their data shapes here, leaving the actual rule conversion to the Swift overlay.
API_TYPES = """
enum Api {
    struct UserData { let id: Int64; let accessHash: Int64? }
    enum User { case user(UserData), userEmpty(Int64) }
    struct InputUserData: Equatable { let userId: Int64; let accessHash: Int64 }
    enum InputUser: Equatable { case inputUser(InputUserData), inputUserSelf }
    struct Users<T: Equatable>: Equatable { let users: [T] }
    struct Chats: Equatable { let chats: [Int64] }
    enum PrivacyRule {
        case privacyValueAllowAll, privacyValueAllowContacts, privacyValueDisallowAll
        case privacyValueDisallowContacts, privacyValueAllowCloseFriends, privacyValueAllowPremium
        case privacyValueAllowBots, privacyValueDisallowBots
        case privacyValueAllowUsers(Users<Int64>), privacyValueDisallowUsers(Users<Int64>)
        case privacyValueAllowChatParticipants(Chats), privacyValueDisallowChatParticipants(Chats)
    }
    enum InputPrivacyRule: Equatable {
        case inputPrivacyValueAllowAll, inputPrivacyValueAllowContacts, inputPrivacyValueDisallowAll
        case inputPrivacyValueDisallowContacts, inputPrivacyValueAllowCloseFriends, inputPrivacyValueAllowPremium
        case inputPrivacyValueAllowBots, inputPrivacyValueDisallowBots
        case inputPrivacyValueAllowUsers(Users<InputUser>), inputPrivacyValueDisallowUsers(Users<InputUser>)
        case inputPrivacyValueAllowChatParticipants(Chats), inputPrivacyValueDisallowChatParticipants(Chats)
    }
    enum account {
        struct Data { let rules: [PrivacyRule]; let users: [User] }
        enum PrivacyRules { case privacyRules(Data) }
    }
}
"""


def test_swift_money_rule_conversion(tmp_path):
    swift = shutil.which("swift")
    if not swift:
        pytest.skip("Swift interpreter required for standalone rule conversion")
    code = CORE.read_text()
    model = code[code.index("public enum XGMoneyPrivacyMode"):code.index("private func xgMoneyPrivacyRequest")]
    driver = tmp_path / "main.swift"
    driver.write_text(API_TYPES + model + """
private func decode(_ rules: [Api.PrivacyRule], _ users: [Api.User] = []) -> XGMoneyPrivacyRules? {
    return XGMoneyPrivacyRules(.privacyRules(.init(rules: rules, users: users)), ownId: 7)
}
precondition(decode([]) == nil)
precondition(decode([.privacyValueAllowAll])?.mode == .everybody)
precondition(decode([.privacyValueAllowContacts])?.mode == .contacts)
precondition(decode([.privacyValueDisallowAll])?.mode == .nobody)
precondition(decode([.privacyValueAllowContacts, .privacyValueDisallowAll])?.mode == .contacts)
precondition(decode([.privacyValueDisallowContacts, .privacyValueAllowAll]) == nil)
precondition(decode([.privacyValueDisallowAll, .privacyValueAllowAll])?.mode == .nobody)
precondition(decode([.privacyValueAllowAll, .privacyValueDisallowAll])?.mode == .everybody)
let other = Int64.max - 1
let rules: [Api.PrivacyRule] = [
    .privacyValueAllowUsers(.init(users: [7, other])),
    .privacyValueDisallowUsers(.init(users: [81])),
    .privacyValueAllowChatParticipants(.init(chats: [other])),
    .privacyValueDisallowChatParticipants(.init(chats: [42, 43])),
    .privacyValueAllowCloseFriends, .privacyValueAllowPremium, .privacyValueDisallowBots,
    .privacyValueAllowContacts
]
precondition(decode(rules) == nil)
precondition(decode(rules, [.user(.init(id: other, accessHash: nil)), .user(.init(id: 81, accessHash: 1))]) == nil)
private let original = decode(rules, [
    .user(.init(id: 81, accessHash: 1)), .user(.init(id: other, accessHash: -42))
])!
precondition(original.mode == .contacts)
let exceptions: [Api.InputPrivacyRule] = [
    .inputPrivacyValueAllowUsers(.init(users: [.inputUserSelf, .inputUser(.init(userId: other, accessHash: -42))])),
    .inputPrivacyValueDisallowUsers(.init(users: [.inputUser(.init(userId: 81, accessHash: 1))])),
    .inputPrivacyValueAllowChatParticipants(.init(chats: [other])),
    .inputPrivacyValueDisallowChatParticipants(.init(chats: [42, 43])),
    .inputPrivacyValueAllowCloseFriends, .inputPrivacyValueAllowPremium, .inputPrivacyValueDisallowBots
]
precondition(original.inputRules(for: .everybody) == exceptions + [.inputPrivacyValueAllowAll])
precondition(original.inputRules(for: .contacts) == exceptions + [.inputPrivacyValueAllowContacts])
precondition(original.inputRules(for: .nobody) == exceptions + [.inputPrivacyValueDisallowAll])
""")
    result = subprocess.run([swift, "-module-cache-path", str(tmp_path / "cache"), str(driver)],
                            text=True, capture_output=True, timeout=90)
    assert result.returncode == 0, result.stderr
