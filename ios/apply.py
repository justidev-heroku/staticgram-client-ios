"""Apply the XeroGram overlay to a fresh official Telegram-iOS 13.3 tree."""
import json
import os
from pathlib import Path
import re
import shutil
import sys

ROOT = os.path.abspath(sys.argv[1])
PATCHES = os.path.dirname(os.path.abspath(__file__))
from endpoint import endpoint
host, PORT = endpoint()
APP_NAME = "XeroGram"
assert json.loads((Path(ROOT)/"versions.json").read_text())["app"] == "13.3"

def path(rel):
    return os.path.join(ROOT, rel)


def read(rel):
    with open(path(rel), encoding="utf-8") as f:
        return f.read()


def write(rel, text):
    with open(path(rel), "w", encoding="utf-8") as f:
        f.write(text)


def replace(rel, old, new, count=1):
    text = read(rel)
    found = text.count(old)
    if found != count:
        sys.exit(f"[patch] {rel}: expected {count} match(es), found {found}:\n{old[:200]}")
    write(rel, text.replace(old, new))
    print(f"[patch] {rel}: ok ({count})")


def sub(rel, pattern, new, count=1, flags=re.S):
    text = read(rel)
    result, n = re.subn(pattern, lambda _m: new, text, flags=flags)
    if n != count:
        sys.exit(f"[patch] {rel}: regex expected {count} match(es), found {n}: {pattern[:120]}")
    write(rel, result)
    print(f"[patch] {rel}: regex ok ({n})")



NET = "submodules/TelegramCore/Sources/Network/Network.swift"
seed = ", ".join(f'{i}: ["{host}"]' for i in range(1, 6))
sub(NET,
    r"let seedAddressList: \[Int: \[String\]\]\s*\n\s*if testingEnvironment \{.*?\n\s*\}\s*else\s*\{.*?\n\s*\]\s*\n\s*\}",
    f"// XeroGram: every datacenter lives on our server (isolated XeroGram network)\n            let seedAddressList: [Int: [String]] = [{seed}]")
replace(NET,
        "MTDatacenterAddress(ip: $0, port: 443, preferForMedia: false",
        f"MTDatacenterAddress(ip: $0, port: {PORT}, preferForMedia: false")

sub(NET, r"context\.setDiscoverBackupAddressListSignal\(MTBackupAddressSignals\.fetchBackupIps\([^\n]*\)\)", "let _ = wrappedAdditionalSource")
replace(NET, "context: context, factory: arguments.networkEngineFactory, settings: networkEngine.settings", "context: context, factory: nil, settings: networkEngine.settings")
config = "submodules/TelegramCore/Sources/State/ManagedConfigurationUpdates.swift"
replace(config, "MTDatacenterAddress(ip: ipAddress, port: UInt16(port),",
        f'MTDatacenterAddress(ip: "{host}", port: {PORT},')
# Cached addresses can predate the domain. Use the same host for direct
# connections and SOCKS destinations, keeping explicit proxy settings intact.
tcp = "submodules/MtProtoKit/Sources/MTTcpConnection.m"
replace(tcp, "NSString *addressIp = _scheme.address.ip;", f'NSString *addressIp = @"{host}";')
replace(tcp, "initWithIp:addressIp port:_scheme.address.port", f"initWithIp:addressIp port:{PORT}")
replace(tcp, "_mtpIp = _scheme.address.ip;", f'_mtpIp = @"{host}";')
replace(tcp, "_mtpPort = _scheme.address.port;", f"_mtpPort = {PORT};")
sub(tcp, r"req\.AddrType = 1;\s*struct in_addr ip4;\s*inet_aton\(_scheme\.address\.ip\.UTF8String, &ip4\);\s*req\.DestAddr\.IPv4 = ip4;\s*req\.DestPort = _scheme\.address\.port;",
    f'''req.AddrType = 3;
    const char domain[] = "{host}";
    req.DestAddr.DomainLen = sizeof(domain) - 1;
    memcpy(req.DestAddr.Domain, domain, sizeof(domain) - 1);
    req.DestPort = {PORT};''')
replace(config, "let (flags, id, ipAddress, port, secret) =", "let (flags, id, _, _, secret) =")
# Restore an unauthorised phone login only while its original sendCode is pending.
# The shared MTProto logout path also notifies signed-in accounts, so use the
# native read-only probe directly and never issue a second sendCode here.
mt = "submodules/MtProtoKit/"
from transport.install import install as install_transport
install_transport(mt, Path(PATCHES), path, replace, shutil.copyfile)
# Synchronization reads are retried by TelegramCore from the committed state.
# A busy socket can keep the transport alive while one of these never answers.
gate = "submodules/TelegramCore/Sources/Network/NetworkRequestGate.swift"
replace(gate, "let fail: () -> Void", "let fail: (MTRpcError) -> Void")
replace(gate, "init(fail: @escaping () -> Void)", "init(fail: @escaping (MTRpcError) -> Void)")
replace(gate, "let entry = Entry(fail: {", """let entry = Entry(fail: { error in""")
replace(gate, "error: NetworkRequestGate.closedError,", "error: error,")
replace(gate, "entry.fail()", "entry.fail(NetworkRequestGate.closedError)")
replace(gate, "        func claim() -> Bool {", """        private var waitingForServer = false

        func respectServerWait() {
            self.lock.lock()
            self.waitingForServer = true
            self.lock.unlock()
        }

        func claim(timedOut: Bool = false) -> Bool {""")
replace(gate, "if self.claimed {", "if self.claimed || (timedOut && self.waitingForServer) {")
replace(gate, "        let forwarded = NetworkEngineRequest(", """        var options = request.options
        let syncRead: Bool
        switch request.shortMetadata.functionName ?? "" {
        case "updates.getState", "updates.getDifference", "messages.getDialogs",
             "messages.getPinnedDialogs", "messages.getDialogFilters":
            syncRead = true
            options.needsTimeoutTimer = true
        default:
            syncRead = false
        }
        let forwarded = NetworkEngineRequest(""")
replace(gate, "options: request.options,", "options: options,")
replace(gate, "                return request.shouldContinueAfterError(context)", """                if syncRead && context.floodWaitSeconds > 0 {
                    entry.respectServerWait()
                }
                return request.shouldContinueAfterError(context)""")
replace(gate, "        if closedMeanwhile {", """        if syncRead && !closedMeanwhile {
            Queue.concurrentDefaultQueue().after(45.0) { [weak self, weak entry] in
                guard let self, let entry, entry.claim(timedOut: true) else { return }
                self.remove(id)
                entry.cancel?.dispose()
                entry.fail(MTRpcError(errorCode: 500, errorDescription: "XG_SYNC_TIMEOUT"))
            }
        }
        if closedMeanwhile {""")
context = mt + "Sources/MTContext.m"
replace(mt + "PublicHeaders/MtProtoKit/MTExternalActions.h",
        "MTRpcError * _Nullable bindError;",
        """MTRpcError * _Nullable bindError;
@property (nonatomic) int64_t xgRejectedKeyId;""")
replace(mt + "Sources/MTDatacenterAuthAction.m",
        "strongSelf.bindError = error;",
        """strongSelf.xgRejectedKeyId = persistentAuthInfo.authKeyId;
            strongSelf.bindError = error;""")
replace(mt + "PublicHeaders/MtProtoKit/MTContext.h",
        "- (void)checkIfLoggedOut:(NSInteger)datacenterId;",
        """- (void)checkIfLoggedOut:(NSInteger)datacenterId;

- (void)xgBeginLogin:(NSObject * _Nonnull)attempt datacenterId:(NSInteger)dc failed:(void (^ _Nonnull)(void))failed
    NS_SWIFT_NAME(xgBeginLogin(_:datacenterId:failed:));
- (void)xgEndLogin:(NSObject * _Nonnull)attempt NS_SWIFT_NAME(xgEndLogin(_:));""")

replace(context, "@interface MTContext () <MTDiscoverDatacenterAddressActionDelegate, MTDatacenterTransferAuthActionDelegate>",
        """// XG login policy begin
typedef enum { XGLoginIdle, XGLoginChecking, XGLoginRetried, XGLoginFailed } XGLoginState;
typedef enum { XGIgnore, XGProbe, XGReplace, XGFail } XGLoginStep;

static XGLoginStep XGLoginTransition(XGLoginState *state, bool eligible, bool isProbeResult, bool removed) {
    if (!eligible) {
        return XGIgnore;
    }
    if (isProbeResult) {
        if (*state != XGLoginChecking) {
            return XGIgnore;
        }
        *state = removed ? XGLoginRetried : XGLoginFailed;
        return removed ? XGReplace : XGFail;
    }
    if (*state == XGLoginIdle) {
        *state = XGLoginChecking;
        return XGProbe;
    }
    if (*state == XGLoginRetried) {
        *state = XGLoginFailed;
        return XGFail;
    }
    return XGIgnore;
}
// XG login policy end

@interface MTContext () <MTDiscoverDatacenterAddressActionDelegate, MTDatacenterTransferAuthActionDelegate>""")
replace(context, "    int64_t _uniqueId;", """    int64_t _uniqueId;
    NSObject *_xgLoginAttempt;
    NSInteger _xgLoginDc;
    XGLoginState _xgLoginState;
    void (^_xgLoginFailed)(void);
    id<MTDisposable> _xgLoginProbe;""")
replace(context, "    NSDictionary *datacenterAuthActions = _datacenterAuthActions;",
        """    _xgLoginAttempt = nil;
    _xgLoginFailed = nil;
    [_xgLoginProbe dispose];
    _xgLoginProbe = nil;
    NSDictionary *datacenterAuthActions = _datacenterAuthActions;""")
replace(context, "// Same as a failed transfer: the waiters of a key that could not be created",
        """// Each login owns one attempt on the serial context queue. The original
// pending RPC resumes when its bound main key becomes available.
- (void)xgBeginLogin:(NSObject *)attempt datacenterId:(NSInteger)dc failed:(void (^)(void))failed {
    [[MTContext contextQueue] dispatchOnQueue:^{
        if (dc <= 0 || self.authActionFactory != nil) {
            return;
        }
        [_xgLoginProbe dispose];
        _xgLoginProbe = nil;
        _xgLoginAttempt = attempt;
        _xgLoginDc = dc;
        _xgLoginState = XGLoginIdle;
        _xgLoginFailed = [failed copy];
        // A prefetch may have stopped on this error before the user tapped Continue.
        if ([self authInfoForDatacenterWithId:dc selector:MTDatacenterAuthInfoSelectorEphemeralMain] == nil) {
            [self authInfoForDatacenterWithIdRequired:dc isCdn:false selector:MTDatacenterAuthInfoSelectorEphemeralMain allowUnboundEphemeralKeys:false];
        }
    }];
}

- (void)xgEndLogin:(NSObject *)attempt {
    [[MTContext contextQueue] dispatchOnQueue:^{
        if (_xgLoginAttempt == attempt) {
            _xgLoginAttempt = nil;
            _xgLoginFailed = nil;
            [_xgLoginProbe dispose];
            _xgLoginProbe = nil;
        }
    }];
}

- (void)xgHandleRejectedLoginKey:(int64_t)keyId dc:(NSInteger)dc attempt:(NSObject *)attempt verdict:(NSNumber *)verdict {
    if (attempt == nil || attempt != _xgLoginAttempt || dc != _xgLoginDc || self.authActionFactory != nil) {
        return;
    }
    MTDatacenterAuthInfo *key = [self authInfoForDatacenterWithId:dc selector:MTDatacenterAuthInfoSelectorPersistent];
    NSNumber *main = authInfoMapIntegerKey((int32_t)dc, MTDatacenterAuthInfoSelectorEphemeralMain);
    bool eligible = key != nil && key.authKeyId == keyId && _datacenterAuthInfoById[main] == nil
        && _datacenterAuthActions[main] == nil && _tempKeyRefreshActions[main] == nil;
    switch (XGLoginTransition(&_xgLoginState, eligible, verdict != nil, verdict.boolValue)) {
        case XGIgnore:
            return;
        case XGFail:
            _xgLoginFailed();
            return;
        case XGReplace:
            [self updateAuthInfoForDatacenterWithId:dc authInfo:nil selector:MTDatacenterAuthInfoSelectorPersistent];
            [self authInfoForDatacenterWithIdRequired:dc isCdn:false selector:MTDatacenterAuthInfoSelectorEphemeralMain allowUnboundEphemeralKeys:false];
            return;
        case XGProbe: {
            MTDatacenterAuthKey *candidate = [[MTDatacenterAuthKey alloc] initWithAuthKey:key.authKey authKeyId:keyId validUntilTimestamp:key.validUntilTimestamp notBound:false];
            MTSignal *probe = [[MTDiscoverConnectionSignals checkIfAuthKeyRemovedWithContext:self datacenterId:dc authKey:candidate]
                timeout:7.0 onQueue:[MTContext contextQueue] orSignal:[MTSignal single:@false]];
            __weak MTContext *weakSelf = self;
            _xgLoginProbe = [probe startWithNextStrict:^(NSNumber *removed) {
                [[MTContext contextQueue] dispatchOnQueue:^{
                    [weakSelf xgHandleRejectedLoginKey:keyId dc:dc attempt:attempt verdict:removed];
                }];
            } file:__FILE_NAME__ line:__LINE__];
            return;
        }
    }
}

// Same as a failed transfer: the waiters of a key that could not be created""")
replace(context, "        // The server no longer knows the permanent key, so no retry can",
        """        if (parsedKey.selector == MTDatacenterAuthInfoSelectorEphemeralMain && _xgLoginAttempt != nil) {
            [self xgHandleRejectedLoginKey:action.xgRejectedKeyId dc:parsedKey.datacenterId attempt:_xgLoginAttempt verdict:nil];
            return;
        }
        // The server no longer knows the permanent key, so no retry can""")

auth = "submodules/TelegramCore/Sources/Authorization.swift"
replace(auth, "        let codeAndAccount = account.network.request(sendCode, automaticFloodWait: false)",
        """        // Limit recovery to the current sendCode RPC, including its stock DC migration.
        func withLoginRecovery(_ account: UnauthorizedAccount, _ pendingCode: Signal<Api.auth.SentCode, MTRpcError>) -> Signal<Api.auth.SentCode, MTRpcError> {
            return Signal { subscriber in
                let context = account.network.context
                let attempt = NSObject()
                context.xgBeginLogin(attempt, datacenterId: account.network.datacenterId, failed: {
                    subscriber.putError(MTRpcError(errorCode: -1, errorDescription: "XG_LOGIN_BIND_FAILED"))
                })
                let request = pendingCode.start(next: { value in
                    subscriber.putNext(value)
                }, error: { error in
                    subscriber.putError(error)
                }, completed: {
                    subscriber.putCompletion()
                })
                return ActionDisposable {
                    context.xgEndLogin(attempt)
                    request.dispose()
                }
            }
        }

        let codeAndAccount = withLoginRecovery(account, account.network.request(sendCode, automaticFloodWait: false))""")
replace(auth, "return updatedAccount.network.request(sendCode, automaticFloodWait: false)",
        "return withLoginRecovery(updatedAccount, updatedAccount.network.request(sendCode, automaticFloodWait: false))")
controller = "submodules/AuthorizationUI/Sources/AuthorizationSequenceController.swift"
replace(controller, """            controller.loginWithNumber = { [weak self, weak controller] number, syncContacts in
                guard let self else {""", """            controller.loginWithNumber = { [weak self, weak controller] number, syncContacts in
                guard let self, controller?.inProgress == false else {""")
replace(controller, """                                    case let .generic(info):
                                        text = strongSelf.presentationData.strings.Login_UnknownError""",
        """                                    case let .generic(info):
                                        if let (status, reason) = info, status == -1, reason == "XG_LOGIN_BIND_FAILED" {
                                            text = strongSelf.presentationData.strings.primaryComponent.languageCode.hasPrefix("ru")
                                                ? "Не удалось восстановить соединение с XeroGram. Проверьте сеть и повторите вход."
                                                : "Could not reconnect to XeroGram. Check your connection and try signing in again."
                                            actions.append(TextAlertAction(type: .defaultAction, title: strongSelf.presentationData.strings.Common_OK, action: {}))
                                            break
                                        }
                                        text = strongSelf.presentationData.strings.Login_UnknownError""")

# ---------------------------------------------------------------- 2. RSA
with open(os.path.join(PATCHES, "assets/server_rsa.pub"), encoding="ascii") as f:
    pem_lines = [l for l in f.read().strip().splitlines() if l.strip()]
assert pem_lines[0] == "-----BEGIN RSA PUBLIC KEY-----" and pem_lines[-1] == "-----END RSA PUBLIC KEY-----"
objc_literal = "@" + "\n             ".join('"' + l + ('\\n' if i < len(pem_lines) - 1 else '') + '"'
                                            for i, l in enumerate(pem_lines))
sub("submodules/MtProtoKit/Sources/MTDatacenterAuthMessageService.m",
    r'@"-----BEGIN RSA PUBLIC KEY-----\\n".*?"-----END RSA PUBLIC KEY-----"',
    objc_literal, count=2)

# ---------------------------------------------------------------- 3. sideload-friendly startup
APPD = "submodules/TelegramUI/Sources/AppDelegate.swift"
replace(APPD,
        "        let maybeAppGroupUrl = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupName)\n",
        "        // XeroGram: sideloaded builds (free Apple ID) may have no App Group; fall back to the app container.\n"
        "        let maybeAppGroupUrl = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupName) ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first.flatMap { url -> URL? in\n"
        "            let fallback = url.appendingPathComponent(\"XeroGramGroup\", isDirectory: true)\n"
        "            try? FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true, attributes: nil)\n"
        "            return fallback\n"
        "        }\n")
replace(APPD,
        "            if #available(iOS 10, *) {\n                INPreferences.requestSiriAuthorization { status in",
        "            if buildConfig.isSiriEnabled, #available(iOS 10, *) {\n                INPreferences.requestSiriAuthorization { status in")

# ---------------------------------------------------------------- 4. rebrand
BUILD = "Telegram/BUILD"
replace(BUILD,
        "    <key>CFBundleDisplayName</key>\n    <string>Telegram</string>\n    <key>CFBundleIdentifier</key>\n    <string>{telegram_bundle_id}</string>\n    <key>CFBundleName</key>\n    <string>Telegram</string>\n",
        f"    <key>CFBundleDisplayName</key>\n    <string>{APP_NAME}</string>\n    <key>CFBundleIdentifier</key>\n    <string>{{telegram_bundle_id}}</string>\n    <key>CFBundleName</key>\n    <string>{APP_NAME}</string>\n")
replace(BUILD,
        "    <key>CFBundleDisplayName</key>\n    <string>Telegram</string>\n    \"\"\"",
        f"    <key>CFBundleDisplayName</key>\n    <string>{APP_NAME}</string>\n    \"\"\"")

lproj_dir = path("Telegram/Telegram-iOS")
for name in sorted(os.listdir(lproj_dir)):
    strings = os.path.join(lproj_dir, name, "InfoPlist.strings")
    if name.endswith(".lproj") and os.path.isfile(strings):
        with open(strings, encoding="utf-8") as f:
            text = f.read()
        new = re.sub(r'^"CFBundle(Display)?Name"\s*=.*\n', "", text, flags=re.M)
        if new != text:
            with open(strings, "w", encoding="utf-8") as f:
                f.write(new)
            print(f"[patch] {name}/InfoPlist.strings: localized app name removed")

# Executable (CFBundleExecutable / process name) = XeroGram: iOS shows it in the status-bar
# "return to app" pill. Bundle dir/ipa stay Telegram.app/Telegram.ipa (Make.py, ios.yml), bundle id unchanged.
replace(BUILD,
        'ios_application(\n    name = "Telegram",\n    bundle_id = "{telegram_bundle_id}".format(\n',
        f'ios_application(\n    name = "Telegram",\n    executable_name = "{APP_NAME}",\n    bundle_id = "{{telegram_bundle_id}}".format(\n')
assert read(BUILD).count("executable_name =") == 1, "executable_name: unexpected count"

# App icon: Icon Composer bundle XeroGram.icon (Swiftgram-style): red gradient fill + one white glass glyph.
# iOS 26 builds system UI (BGContinuedProcessingTask Live Activity pill etc.) from it: colour = fill,
# symbol = glyph layer, caption = icon name (CFBundleIconName = .icon folder name in rules_apple).
shutil.rmtree(path("Telegram/Telegram-iOS/Telegram.icon"))
icon_dir = path(f"Telegram/Telegram-iOS/{APP_NAME}.icon")
os.makedirs(os.path.join(icon_dir, "Assets"), exist_ok=True)
shutil.copyfile(os.path.join(PATCHES, "assets/XeroGramLogo.svg"), os.path.join(icon_dir, "Assets/XeroGramLogo.svg"))
with open(os.path.join(icon_dir, "icon.json"), "w") as f:
    json.dump({
        "fill": {
            "linear-gradient": [
                "srgb:1.00000,0.39608,0.25098,1.00000",
                "srgb:0.86275,0.20784,0.13333,1.00000",
            ],
            "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 0.7}},
        },
        "groups": [{
            "layers": [{
                "blend-mode-specializations": [{"value": "normal"}, {"appearance": "dark", "value": "normal"}],
                "fill-specializations": [{"value": "automatic"}, {"appearance": "dark", "value": "none"}],
                "glass": True,
                "image-name": "XeroGramLogo.svg",
                "name": "XeroGramLogo",
                "opacity-specializations": [{"value": 1}, {"appearance": "dark", "value": 0.9}],
            }],
            "shadow": {"kind": "neutral", "opacity": 0.5},
            "translucency": {"enabled": True, "value": 0.5},
        }],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }, f, indent=2)
replace(BUILD, 'composer_icon_folders = ["Telegram"]\n', f'composer_icon_folders = ["{APP_NAME}"]\n')
print(f"[patch] {APP_NAME}.icon created (Telegram.icon removed)")

# Home-screen quick action icon (template, alpha only): Telegram plane -> XeroGram glyph.
shutil.copyfile(os.path.join(PATCHES, "assets/ShortcutLogo.pdf"),
                path("Telegram/Telegram-iOS/Icons.xcassets/Shortcuts/AppIcon.imageset/tlogo_24.pdf"))

import welcome
welcome.login(replace)
welcome.icons(ROOT, replace)
welcome.intro(ROOT, os.path.join(PATCHES, "assets"), replace)
welcome.device_language(ROOT, os.path.join(PATCHES, "assets"), replace, sub)
replace("Telegram/Telegram-iOS/en.lproj/Localizable.strings",
        '"Tour.Title1" = "Telegram";\n', f'"Tour.Title1" = "{APP_NAME}";\n')
print("[patch] intro: XeroGram winter mascot, title")

def usage_fix(m):
    return m.group(1) + m.group(2).replace("Telegram", APP_NAME) + m.group(3)
text = read(BUILD)
text, n = re.subn(r"(<key>NS\w+UsageDescription</key>\s*<string>)([^<]*)(</string>)", usage_fix, text)
write(BUILD, text)
print(f"[patch] Telegram/BUILD: {n} usage descriptions")
for name in sorted(os.listdir(lproj_dir)):
    strings = os.path.join(lproj_dir, name, "InfoPlist.strings")
    if name.endswith(".lproj") and os.path.isfile(strings):
        with open(strings, encoding="utf-8") as f:
            text = f.read()
        new = re.sub(r'^("NS\w+UsageDescription"\s*=\s*")(.*)(";)$',
                     lambda m: m.group(1) + m.group(2).replace("Telegram", APP_NAME).replace("Телеграм", APP_NAME) + m.group(3),
                     text, flags=re.M)
        if new != text:
            with open(strings, "w", encoding="utf-8") as f:
                f.write(new)

for name in ("XGDomain", "XGCrystal"):
    folder = "submodules/TelegramUI/Images.xcassets/Wallet/" + name + ".imageset"
    os.makedirs(path(folder), exist_ok=True)
    shutil.copyfile(os.path.join(PATCHES, "assets", name+".png"), path(folder+"/"+name+".png"))
    write(folder+"/Contents.json", json.dumps({"images":[{"filename":name+".png","idiom":"universal","scale":"3x"}],
        "info":{"version":1,"author":"xcode"}}))

def icon_source(variant):
    if variant in ("BlueIcon","AppIconLLC","Telegram-iOS"):
        return default_icon
    return os.path.join(PATCHES, "assets/variants", variant+".png")

# All sizes in each alternate are derived from that variant's master.

if shutil.which("sips"):
    import subprocess
    default_icon = os.path.join(PATCHES, "assets/XeroGramIcon1024.png")  # same look as XeroGram.icon (white glyph on red)
    icon_count = 0
    for dirpath, _, files in os.walk(lproj_dir):
        rel_dir = os.path.relpath(dirpath, lproj_dir)
        top = rel_dir.split(os.sep)[0]
        if not (top.endswith(".alticon") or top in ("AppIcons.xcassets", "DefaultAppIcon.xcassets") or rel_dir == "."):
            continue
        variant = top.removesuffix(".alticon") if top.endswith(".alticon") else os.path.basename(dirpath).removesuffix(".appiconset")
        src_icon = icon_source(variant) if rel_dir != "." else default_icon
        for fn in files:
            if not fn.endswith(".png") or (rel_dir == "." and not fn.startswith("IconDefault")):
                continue
            fp = os.path.join(dirpath, fn)
            out = subprocess.run(["sips", "-g", "pixelWidth", "-g", "pixelHeight", fp], capture_output=True, text=True).stdout
            dims = re.findall(r"pixel(Width|Height): (\d+)", out)
            if len(dims) != 2:
                continue
            w = int(dict(dims)["Width"]); h = int(dict(dims)["Height"])
            subprocess.run(["sips", "-s", "format", "png", "-z", str(h), str(w), src_icon, "--out", fp], check=True, capture_output=True)
            icon_count += 1
    print(f"[patch] alternate/legacy icons replaced: {icon_count}")
else:
    print("[patch] sips not found: alternate icons left as is")

# ---------------------------------------------------------------- 4z. 13.x keychain groups on sideloaded builds
# PasscodeCore (13.x) keeps the app passcode record and the wallet's secret envelopes in the keychain group
# "group.<bundle id>"; AccountManager opens the accounts database through it at launch. Sideloading can rename
# or drop the App Group (see 3.), then every such item fails with errSecMissingEntitlement. Not entitled ->
# the app's own default keychain group (assets/XeroGramKeychainGroup.swift).
shutil.copyfile(os.path.join(PATCHES, "assets/XeroGramKeychainGroup.swift"),
                path("submodules/PasscodeCore/Sources/XeroGramKeychainGroup.swift"))
replace("submodules/PasscodeCore/Sources/Passcode.swift",
        "        query[kSecAttrAccessGroup as String] = try account.hasPrefix(\"biometric.\") ? self.environment.privateAccessGroup() : self.environment.sharedAccessGroup()\n",
        "        let sgGroup = try account.hasPrefix(\"biometric.\") ? self.environment.privateAccessGroup() : self.environment.sharedAccessGroup()\n"
        "        // XeroGram: no App Group entitlement (sideloaded) -> the app's default keychain group, see 4z\n"
        "        if sgKeychainAccessGroupUsable(sgGroup) {\n"
        "            query[kSecAttrAccessGroup as String] = sgGroup\n"
        "        }\n")
print("[patch] PasscodeCore/XeroGramKeychainGroup.swift added")

# ---------------------------------------------------------------- 5. build flags
with open(path(".bazelrc"), "a") as f:
    f.write("\n# XeroGram CI\n"
            "build --//Telegram:disableExtensions\n"
            "common:macos --features=-swift.index_while_building\n"
            "common:macos --features=-swift.use_global_index_store\n")
print("[patch] .bazelrc: extensions disabled, indexing off")


replace(BUILD, "<string>telegram</string>", "<string>xerogram</string>")
replace(BUILD, "<string>tg</string>", "<string>xg</string>")
# Use the existing Bzlmod http_archive rule. Bazel verifies each pinned source archive.
ui_package = Path(ROOT, "third-party/xerogram-ui")
ui_package.mkdir()
dependencies = Path(PATCHES, "dependencies")
for filename in ("BUILD.bazel", "ComponentsKitResources.swift"):
    shutil.copyfile(dependencies / filename, ui_package / filename)
shutil.copytree(Path(PATCHES, "ci/Snapshots"), ui_package / "tests")
with open(path("MODULE.bazel"), "a") as module:
    module.write("\n" + (dependencies / "ui.MODULE.bazel").read_text())
replace("submodules/TelegramUI/BUILD",
        '        "//submodules/CrashReporting:CrashReporting",',
        '''        "//third-party/xerogram-ui:ComponentsKit",
        "//third-party/xerogram-ui:FloatingPanel",
        "//submodules/CrashReporting:CrashReporting",''')

for folder,destination in [('core','TelegramCore'),('api','TelegramApi'),('ui','TelegramUI'),('settings','SettingsUI')]:
    for file in Path(PATCHES,folder).glob("*.swift"):
        shutil.copyfile(file, path("submodules/"+destination+"/Sources/"+file.name))
for feature in ["receipts", "diagnostics", "routing", "profile", "native_send", "money_privacy"]:
    script = Path(PATCHES, feature + ".py")
    if script.exists():
        exec(compile(script.read_text(), str(script), "exec"))

# GiftOptionsScreen decides where a tap goes separately from its two display
# switches. Keep the decision viewer-local; never mutate the shared catalog.
options = "submodules/TelegramUI/Components/Gifts/GiftOptionsScreen/Sources/GiftOptionsScreen.swift"
options_header = "final class GiftOptionsScreenComponent: Component {"
replace(options, options_header, '''private enum XGGiftRoute {
    case standard, market, limitReached, soldOut

    init(_ gift: StarGift.Gift, isChannel: Bool, inMarket: Bool = false) {
        let soldOut = gift.soldOut != nil || gift.availability?.remains == 0
        let limited = gift.perUserLimit?.remains == 0
        let listed = (gift.availability?.resale ?? 0) > 0
        if gift.flags.contains(.isAuction) {
            // The auction has its own bidding, timing and resale flow.
            self = .standard
        } else if listed && (soldOut || limited || isChannel || inMarket) {
            self = .market
        } else if soldOut {
            self = .soldOut
        } else if limited {
            self = .limitReached
        } else {
            self = .standard
        }
    }

    static func marketPrice(_ gift: StarGift.Gift, maximum: Int64?, separator: String, fallback: String) -> String {
        guard let availability = gift.availability, let stars = availability.minResaleStars, stars > 0 else {
            return fallback
        }
        let suffix = availability.resale == 1 || stars == maximum ? "" : "+"
        return "# " + presentationStringsFormattedNumber(stars, separator) + suffix
    }
}

''' + options_header)
route = "XGGiftRoute(gift, isChannel: component.peerId.namespace == Namespaces.Peer.CloudChannel, inMarket: self.starsFilter == .resale)"
replace(options, "if gift.availability == nil || gift.availability!.remains > 0 {",
        """if (gift.availability?.remains ?? 1) > 0,
                                       XGGiftRoute(gift, isChannel: self.component?.peerId.namespace == Namespaces.Peer.CloudChannel) == .standard {""")
# Tab visibility must agree with the .resale filter, even if the primary
# edition isn't sold out yet.
replace(options, "if availability.remains == 0 && availability.resale > 0 {",
        "if availability.resale > 0 && self.state?.disallowedGifts?.contains(.unique) != true {")
replace(options, "if let availability = gift.availability, availability.resale > 0 {\n                                        return true",
        "if let availability = gift.availability, availability.resale > 0, self.state?.disallowedGifts?.contains(.unique) != true {\n                                        return true")
replace(options, "if disallowedGifts.contains(.unique) && gift.availability?.remains == 0 {",
        """if disallowedGifts.contains(.unique) && (gift.availability?.remains == 0 ||
                               XGGiftRoute(gift, isChannel: peerId.namespace == Namespaces.Peer.CloudChannel) == .market) {""")
# Keep the existing limit warning and the original auction tap behavior.
replace(options, "if let perUserLimit = gift.perUserLimit, perUserLimit.remains == 0 && (gift.availability?.resale ?? 0) == 0 {",
        "let route = " + route + """
                    if let perUserLimit = gift.perUserLimit, route == .limitReached || (gift.flags.contains(.isAuction) && perUserLimit.remains == 0 && (gift.availability?.resale ?? 0) == 0) {""")
replace(options, """if let availability = gift.availability, availability.remains == 0 || gift.perUserLimit?.remains == 0 || component.peerId.namespace == Namespaces.Peer.CloudChannel {
                            if availability.resale > 0 {""",
        """let auctionResale = gift.flags.contains(.isAuction) && (gift.availability?.resale ?? 0) > 0 &&
                            (gift.availability?.remains == 0 || gift.perUserLimit?.remains == 0 || component.peerId.namespace == Namespaces.Peer.CloudChannel)
                        if route == .market || route == .soldOut || auctionResale {
                            if route == .market || auctionResale {""")
replace(options, """if let _ = gift.soldOut {
                                if let availability = gift.availability, availability.resale > 0 {""",
        "let route = " + route + """
                            if route == .limitReached {
                                // The localized limit message goes in the wider price button.
                                isSoldOut = true
                            } else if route == .market || route == .soldOut || gift.soldOut != nil {
                                if route == .market || (gift.flags.contains(.isAuction) && (gift.availability?.resale ?? 0) > 0) {""")
replace(options, r'''                            } else if let availability = gift.availability, availability.remains == 0, availability.resale > 0, let minResaleStars = availability.minResaleStars {
                                let priceString = presentationStringsFormattedNumber(Int32(minResaleStars), environment.dateTimeFormat.groupingSeparator)
                                if let resaleConfiguration = self.resaleConfiguration, minResaleStars == resaleConfiguration.starGiftResaleMaxStarsAmount || availability.resale == 1 {
                                    subject = .starGift(gift: gift, price: "# \(priceString)")
                                } else {
                                    subject = .starGift(gift: gift, price: "# \(priceString)+")
                                }
                            } else {
                                subject = .starGift(gift: gift, price: "# \(presentationStringsFormattedNumber(Int32(gift.price), environment.dateTimeFormat.groupingSeparator))")
                            }''',
        '''                            } else {
                                let price: String
                                switch ''' + route + ''' {
                                case .market:
                                    price = XGGiftRoute.marketPrice(gift, maximum: self.resaleConfiguration?.starGiftResaleMaxStarsAmount,
                                        separator: environment.dateTimeFormat.groupingSeparator, fallback: environment.strings.Gift_Options_Gift_Resale)
                                case .limitReached:
                                    price = environment.strings.primaryComponent.languageCode.hasPrefix("ru") ? "Лимит исчерпан" : environment.strings.Premium_LimitReached
                                case .soldOut, .standard:
                                    price = "# " + presentationStringsFormattedNumber(gift.price, environment.dateTimeFormat.groupingSeparator)
                                }
                                subject = .starGift(gift: gift, price: price)
                            }''')
