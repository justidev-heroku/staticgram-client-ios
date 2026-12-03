#!/usr/bin/env python3
"""StaticGram iOS: patches applied on top of a clean TelegramMessenger/Telegram-iOS checkout.

Usage: apply_patches.py <telegram-ios-root> <patches-dir>
Env:   SG_SERVER_PORT (default 2398), SG_APP_VERSION

The server address is dynamic: the RSA-signed TXT _cfg.staticgram.top (DoH only,
see 4n) plus baked-in reserve IPs, see assets/StaticGramServer.swift.

Every replacement asserts the expected number of matches, so an upstream change
fails the build loudly instead of silently producing a client that talks to Telegram.
"""
import gzip
import json
import os
import re
import shutil
import sys

ROOT = os.path.abspath(sys.argv[1])
PATCHES = os.path.abspath(sys.argv[2])
PORT = int(os.environ.get("SG_SERVER_PORT", "2398"))
APP_NAME = "StaticGram"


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


# ---------------------------------------------------------------- 1. server
NET = "submodules/TelegramCore/Sources/Network/Network.swift"
# Resolver of the signed TXT _cfg.staticgram.top + reserve IPs (lives in TelegramCore, picked up by the glob; see 4n).
with open(os.path.join(PATCHES, "assets/StaticGramServer.swift"), encoding="utf-8") as f:
    sg_server_swift = f.read()
assert f"let sgServerPort: UInt16 = {PORT}\n" in sg_server_swift, "SG_SERVER_PORT differs from StaticGramServer.swift"
write("submodules/TelegramCore/Sources/Network/StaticGramServer.swift", sg_server_swift)
print("[patch] TelegramCore/Sources/Network/StaticGramServer.swift added")
seed = ", ".join(f"{i}: sgServerFallbackIps" for i in range(1, 6))
sub(NET,
    r"let seedAddressList: \[Int: \[String\]\]\s*\n\s*if testingEnvironment \{.*?\n\s*\}\s*else\s*\{.*?\n\s*\]\s*\n\s*\}",
    f"// StaticGram: every datacenter lives on our server (reserve IPs; signed TXT _cfg.staticgram.top is fetched at runtime)\n            let seedAddressList: [Int: [String]] = [{seed}]")
replace(NET,
        "MTDatacenterAddress(ip: $0, port: 443, preferForMedia: false",
        f"MTDatacenterAddress(ip: $0, port: {PORT}, preferForMedia: false")
# No backup-IP discovery (DNS-over-HTTPS / Firebase lookups of Telegram's own DCs).
sub(NET,
    r"\n(\s*)context\.setDiscoverBackupAddressListSignal\(MTBackupAddressSignals\.fetchBackupIps\([^\n]*\)\)\n",
    "\n                // StaticGram: backup address discovery = re-fetch the signed TXT _cfg.staticgram.top (Telegram's own lookup is not used)\n"
    "                let _ = wrappedAdditionalSource\n"
    "                context.setDiscoverBackupAddressListSignal(sgServerDiscoverySignal(context: context))\n"
    "                sgStartInitialServerResolve(context: context)\n")
# help.getConfig dc_options: a verified (signed TXT) address wins over the advertised one.
replace("submodules/TelegramCore/Sources/State/ManagedConfigurationUpdates.swift",
        "addressList[Int(id)]!.append(MTDatacenterAddress(ip: ipAddress, port: UInt16(port),",
        "addressList[Int(id)]!.append(MTDatacenterAddress(ip: sgConfigServerIp(ipAddress, isCdn: isCdn), port: UInt16(port),")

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
        "        // StaticGram: sideloaded builds (free Apple ID) may have no App Group; fall back to the app container.\n"
        "        let maybeAppGroupUrl = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupName) ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first.flatMap { url -> URL? in\n"
        "            let fallback = url.appendingPathComponent(\"StaticGramGroup\", isDirectory: true)\n"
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

# Executable (CFBundleExecutable / process name) = StaticGram: iOS shows it in the status-bar
# "return to app" pill. Bundle dir/ipa stay Telegram.app/Telegram.ipa (Make.py, ios.yml), bundle id unchanged.
replace(BUILD,
        'ios_application(\n    name = "Telegram",\n    bundle_id = "{telegram_bundle_id}".format(\n',
        f'ios_application(\n    name = "Telegram",\n    executable_name = "{APP_NAME}",\n    bundle_id = "{{telegram_bundle_id}}".format(\n')
assert read(BUILD).count("executable_name =") == 1, "executable_name: unexpected count"

# App icon: Icon Composer bundle StaticGram.icon (Swiftgram-style): red gradient fill + one white glass glyph.
# iOS 26 builds system UI (BGContinuedProcessingTask Live Activity pill etc.) from it: colour = fill,
# symbol = glyph layer, caption = icon name (CFBundleIconName = .icon folder name in rules_apple).
shutil.rmtree(path("Telegram/Telegram-iOS/Telegram.icon"))
icon_dir = path(f"Telegram/Telegram-iOS/{APP_NAME}.icon")
os.makedirs(os.path.join(icon_dir, "Assets"))
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramLogo.svg"), os.path.join(icon_dir, "Assets/StaticGramLogo.svg"))
with open(os.path.join(icon_dir, "icon.json"), "w") as f:
    json.dump({
        "fill": {
            "linear-gradient": [
                "srgb:1.00000,0.36078,0.41569,1.00000",
                "srgb:0.87843,0.03922,0.15686,1.00000",
            ],
            "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 0.7}},
        },
        "groups": [{
            "layers": [{
                "blend-mode-specializations": [{"value": "normal"}, {"appearance": "dark", "value": "normal"}],
                "fill-specializations": [{"value": "automatic"}, {"appearance": "dark", "value": "none"}],
                "glass": True,
                "image-name": "StaticGramLogo.svg",
                "name": "StaticGramLogo",
                "opacity-specializations": [{"value": 1}, {"appearance": "dark", "value": 0.9}],
            }],
            "shadow": {"kind": "neutral", "opacity": 0.5},
            "translucency": {"enabled": True, "value": 0.5},
        }],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }, f, indent=2)
replace(BUILD, 'composer_icon_folders = ["Telegram"]\n', f'composer_icon_folders = ["{APP_NAME}"]\n')
print(f"[patch] {APP_NAME}.icon created (Telegram.icon removed)")

# Home-screen quick action icon (template, alpha only): Telegram plane -> StaticGram glyph.
shutil.copyfile(os.path.join(PATCHES, "assets/ShortcutLogo.pdf"),
                path("Telegram/Telegram-iOS/Icons.xcassets/Shortcuts/AppIcon.imageset/tlogo_24.pdf"))

# Start screen (RMIntro, OpenGL, page 0): blue "sphere" + white Telegram plane flying in ->
# StaticGram tile (red gradient rounded square) + white glyph flying in. Textures are loaded via
# UIImage(named:) from Telegram-iOS/Resources/intro (only CGImage pixels are used, so 3x-res @2x files are fine).
for fn in ("telegram_sphere@2x.png", "telegram_plane1@2x.png"):
    dst = path(f"Telegram/Telegram-iOS/Resources/intro/{fn}")
    assert os.path.isfile(dst), dst
    shutil.copyfile(os.path.join(PATCHES, "assets/intro", fn), dst)
INTRO = "submodules/RMIntro/Sources/core/animations.c"
# glyph rect 92x76pt (aspect of our logo, 0.62 of the 148pt tile like StaticGram.icon); no optical offset (plane-specific)
replace(INTRO,
        "    telegram_plane = create_textured_rectangle(CSizeMake(82, 74), telegram_plane_texture);\n"
        "    telegram_plane.params.anchor=xyzMake(6, -5, 0);\n",
        "    telegram_plane = create_textured_rectangle(CSizeMake(92, 76), telegram_plane_texture);\n"
        "    telegram_plane.params.anchor=xyzMake(0, 0, 0);\n")
replace("Telegram/Telegram-iOS/en.lproj/Localizable.strings",
        '"Tour.Title1" = "Telegram";\n', f'"Tour.Title1" = "{APP_NAME}";\n')
print("[patch] intro: StaticGram tile + glyph, title")

# ---------------------------------------------------------------- 4b. GRAM (currency TON) payments
SG_TOPUP_URL = "https://t\" + \".me/StaticGramAuthBot?start=gram"  # bot lives on real Telegram -> open externally; split so the link rewrite below keeps t.me
SG_RU = 'environment.strings.baseLanguageCode == "ru"'

# Route TON invoices to the stars-style sheet backed by the TON (GRAM) balance.
for rel in ["submodules/TelegramUI/Sources/ChatController.swift",
            "submodules/TelegramUI/Sources/OpenResolvedUrl.swift",
            "submodules/WebUI/Sources/WebAppController.swift"]:
    text = read(rel)
    text, n = re.subn(r'if invoice\.currency == "XTR", let starsContext = ([A-Za-z.]*?)\.starsContext \{',
                      lambda m: f'if invoice.currency == "XTR" || invoice.currency == "TON", let starsContext = (invoice.currency == "TON" ? {m.group(1)}.tonContext : {m.group(1)}.starsContext) {{',
                      text)
    if n != 1:
        sys.exit(f"[patch] {rel}: TON routing expected 1, found {n}")
    write(rel, text)
    print(f"[patch] {rel}: TON invoices -> GRAM sheet")

# TON updates must feed the TON context (upstream assigns the stars context).
replace("submodules/TelegramUI/Sources/AccountContext.swift",
        "self.account.stateManager.tonContext = self.starsContext",
        "self.account.stateManager.tonContext = self.tonContext")

# "Payment sent" / premium gift amounts: "1.5 GRAM" instead of "GRAM1,500000000".
replace("submodules/TelegramStringFormatting/Sources/CurrencyFormat.swift",
        "public func formatCurrencyAmount(_ amount: Int64, currency: String) -> String {\n",
        "public func formatCurrencyAmount(_ amount: Int64, currency: String) -> String {\n"
        "    if currency == \"TON\" || currency == \"ton\" {\n"
        "        let sgAbs = amount.magnitude\n"
        "        var sgFraction = String(sgAbs % 1_000_000_000)\n"
        "        while sgFraction.count < 9 { sgFraction.insert(\"0\", at: sgFraction.startIndex) }\n"
        "        while sgFraction.hasSuffix(\"0\") { sgFraction.removeLast() }\n"
        "        let sgInteger = formatIntegerWithThousandsSeparator(Int64(sgAbs / 1_000_000_000), separator: \" \")\n"
        "        return (amount < 0 ? \"-\" : \"\") + sgInteger + (sgFraction.isEmpty ? \"\" : \".\" + sgFraction) + \" GRAM\"\n"
        "    }\n")

# --- StarsTransferScreen: GRAM mode
STS = "submodules/TelegramUI/Components/Stars/StarsTransferScreen/Sources/StarsTransferScreen.swift"
replace("submodules/TelegramUI/Components/Stars/StarsTransferScreen/BUILD",
        '        "//submodules/ConfettiEffect",\n',
        '        "//submodules/ConfettiEffect",\n        "//submodules/TelegramUI/Components/Stars/BalanceNeededScreen",\n')
replace(STS, "import TelegramStringFormatting\n", "import TelegramStringFormatting\nimport BalanceNeededScreen\n")
replace(STS, "        var cachedStarImage: (UIImage, PresentationTheme)?\n",
        "        var cachedStarImage: (UIImage, PresentationTheme)?\n        var cachedTonImage: (UIImage, PresentationTheme)?\n")
replace(STS, "if self.optionsDisposable == nil, let balance = self.balance, balance < StarsAmount(value: self.invoice.totalAmount, nanos: 0) {",
        "if self.optionsDisposable == nil, self.invoice.currency != \"TON\", let balance = self.balance, balance < StarsAmount(value: self.invoice.totalAmount, nanos: 0) {")
replace(STS,
        "            if balance < StarsAmount(value: self.invoice.totalAmount, nanos: 0) {\n                if self.options.isEmpty {",
        "            if self.invoice.currency == \"TON\" && balance < StarsAmount(value: self.invoice.totalAmount, nanos: 0) {\n"
        "                requestTopUp({})\n"
        "                return\n"
        "            }\n"
        "            if balance < StarsAmount(value: self.invoice.totalAmount, nanos: 0) {\n                if self.options.isEmpty {")
replace(STS, "value: isBot ? component.invoice.totalAmount : nil",
        "value: isBot && component.invoice.currency != \"TON\" ? component.invoice.totalAmount : nil")
replace(STS,
        "            let amount = component.invoice.totalAmount\n            let infoText: String\n            if case .starsChatSubscription = context.component.source {",
        "            let amount = component.invoice.totalAmount\n"
        "            let sgIsTon = component.invoice.currency == \"TON\"\n"
        "            let sgTonText = formatTonAmountText(amount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil) + \" GRAM\"\n"
        "            let infoText: String\n"
        "            if sgIsTon {\n"
        "                infoText = strings.Stars_Transfer_Info(component.invoice.title, state.botPeer?.compactDisplayTitle ?? \"\", sgTonText).string\n"
        "            } else if case .starsChatSubscription = context.component.source {")
replace(STS,
        "let formattedBalance = formatStarsAmountText(state.balance ?? StarsAmount.zero, dateTimeFormat: environment.dateTimeFormat)",
        "let formattedBalance = sgIsTon ? formatTonAmountText((state.balance ?? StarsAmount.zero).value, dateTimeFormat: environment.dateTimeFormat) : formatStarsAmountText(state.balance ?? StarsAmount.zero, dateTimeFormat: environment.dateTimeFormat)")
replace(STS,
        'component: BundleIconComponent(name: "Premium/Stars/StarSmall", tintColor: nil),',
        'component: BundleIconComponent(name: sgIsTon ? "Ads/TonAbout" : "Premium/Stars/StarSmall", tintColor: sgIsTon ? UIColor(rgb: 0x30A1F5) : nil),')
replace(STS,
        "            let amountString = presentationStringsFormattedNumber(Int32(amount), presentationData.dateTimeFormat.groupingSeparator)\n",
        "            if sgIsTon && (state.cachedTonImage == nil || state.cachedTonImage?.1 !== theme) {\n"
        "                state.cachedTonImage = (generateTintedImage(image: UIImage(bundleImageName: \"Ads/TonAbout\"), color: theme.list.itemCheckColors.foregroundColor)!, theme)\n"
        "            }\n"
        "            let amountString = sgIsTon ? formatTonAmountText(amount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil) : presentationStringsFormattedNumber(Int32(clamping: amount), presentationData.dateTimeFormat.groupingSeparator)\n")
replace(STS,
        'if let range = buttonAttributedString.string.range(of: "#"), let starImage = state.cachedStarImage?.0 {',
        'if let range = buttonAttributedString.string.range(of: "#"), let starImage = sgIsTon ? state.cachedTonImage?.0 : state.cachedStarImage?.0 {')
replace(STS,
        "                        state?.buy(requestTopUp: { [weak controller, starsContext] completion in\n",
        "                        state?.buy(requestTopUp: { [weak controller, starsContext] completion in\n"
        "                            if invoice.currency == \"TON\" {\n"
        "                                let sgBalance = state?.balance ?? StarsAmount.zero\n"
        "                                let sgNeeded = StarsAmount(value: max(0, invoice.totalAmount - sgBalance.value), nanos: 0)\n"
        "                                controller?.push(BalanceNeededScreen(context: accountContext, amount: sgNeeded, buttonAction: {\n"
        f"                                    accountContext.sharedContext.applicationBindings.openUrl(\"{SG_TOPUP_URL}\")\n"
        "                                }))\n"
        "                                return\n"
        "                            }\n")
replace(STS,
        "text = presentationData.strings.Stars_Transfer_PurchasedText(invoice.title, botTitle, presentationData.strings.Stars_Transfer_Purchased_Stars(Int32(clamping: invoice.totalAmount))).string",
        "text = presentationData.strings.Stars_Transfer_PurchasedText(invoice.title, botTitle, invoice.currency == \"TON\" ? formatTonAmountText(invoice.totalAmount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil) + \" GRAM\" : presentationData.strings.Stars_Transfer_Purchased_Stars(Int32(clamping: invoice.totalAmount))).string")

# --- "needed" sheet: top up via our bot instead of Fragment (all callers)
BNS = "submodules/TelegramUI/Components/Stars/BalanceNeededScreen/Sources/BalanceNeededScreen.swift"
replace(BNS, "string: environment.strings.BalanceNeeded_FragmentSubtitle,",
        f'string: {SG_RU} ? "Пополнить баланс GRAM можно через бота @StaticGramAuthBot." : "You can top up your GRAM balance via @StaticGramAuthBot.",')
replace(BNS, "string: environment.strings.BalanceNeeded_FragmentAction,",
        f'string: {SG_RU} ? "Пополнить GRAM" : "Top Up GRAM",')
n_total = 0
for dirpath, _, files in os.walk(path("submodules")):
    for fn in files:
        if not fn.endswith(".swift"):
            continue
        fp = os.path.join(dirpath, fn)
        with open(fp, encoding="utf-8") as f:
            text = f.read()
        if '"https://fragment.com/ads/topup"' not in text:
            continue
        n = text.count('"https://fragment.com/ads/topup"')
        text = text.replace('"https://fragment.com/ads/topup"', f'"{SG_TOPUP_URL}"')
        text = text.replace('data["ton_topup_url"]', 'data["sg_disabled_ton_topup_url"]')
        with open(fp, "w", encoding="utf-8") as f:
            f.write(text)
        n_total += n
if n_total < 5:
    sys.exit(f"[patch] fragment top-up sites: expected >=5, found {n_total}")
print(f"[patch] fragment top-up -> @StaticGramAuthBot ({n_total} sites)")

# --- GRAM balance screen: the TON action opens StaticGram top-up, even if revenue is zero.
STR = "submodules/TelegramUI/Components/Stars/StarsTransactionsScreen/Sources/StarsTransactionsScreen.swift"
replace(STR, "            let tonWithdrawAvailable = (self.revenueState?.balances.availableBalance.amount ?? StarsAmount.zero) > StarsAmount.zero\n", "")
replace(STR, "actionTitle: component.starsContext.ton ? environment.strings.Ton_Withdraw :",
        f'actionTitle: component.starsContext.ton ? ({SG_RU} ? "Пополнить GRAM" : "Top Up GRAM") :')
replace(STR,
        "actionAvailable: (!premiumConfiguration.areStarsDisabled && !premiumConfiguration.isPremiumDisabled) && (!component.starsContext.ton || tonWithdrawAvailable),",
        "actionAvailable: !premiumConfiguration.areStarsDisabled && !premiumConfiguration.isPremiumDisabled,")
replace(STR,
        "                                if component.starsContext.ton {\n                                    component.withdraw()\n",
        "                                if component.starsContext.ton {\n"
        f"                                    component.context.sharedContext.applicationBindings.openUrl(\"{SG_TOPUP_URL}\")\n")

# ---------------------------------------------------------------- 4c. links, permissions, icons, version
for rel, old, new in [
    ("submodules/UrlHandling/Sources/UrlHandling.swift",
     '    "t.me", "telegram.dog"\n]', '    "t.me", "telegram.dog", "staticgram.top", "www.staticgram.top"\n]'),
    ("submodules/TelegramUI/Sources/OpenUrl.swift",
     'private let telegramMeHosts: [String] = ["t.me", "telegram.me", "telegram.dog"]',
     'private let telegramMeHosts: [String] = ["t.me", "telegram.me", "telegram.dog", "staticgram.top", "www.staticgram.top"]'),
    ("submodules/TelegramUI/Sources/Chat/ChatControllerOpenLinkContextMenu.swift",
     'if host == "t.me" || host == "telegram.me" || host == "telegram.dog" {',
     'if host == "t.me" || host == "telegram.me" || host == "telegram.dog" || host == "staticgram.top" || host == "www.staticgram.top" {'),
]:
    replace(rel, old, new)

# Permission prompts: StaticGram instead of Telegram.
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

# Alternate / legacy icon PNGs -> our icon (macOS sips; skipped elsewhere).
if shutil.which("sips"):
    import subprocess
    src_icon = os.path.join(PATCHES, "assets/StaticGramIcon1024.png")  # same look as StaticGram.icon (white glyph on red)
    icon_count = 0
    for dirpath, _, files in os.walk(lproj_dir):
        rel_dir = os.path.relpath(dirpath, lproj_dir)
        top = rel_dir.split(os.sep)[0]
        if not (top.endswith(".alticon") or top in ("AppIcons.xcassets", "DefaultAppIcon.xcassets") or rel_dir == "."):
            continue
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

# Version bump.
with open(path("versions.json")) as f:
    versions = json.load(f)
versions["app"] = os.environ.get("SG_APP_VERSION", versions["app"])
with open(path("versions.json"), "w") as f:
    json.dump(versions, f, indent=4)
print(f"[patch] versions.json app = {versions['app']}")

# ---------------------------------------------------------------- 4d. links: staticgram.top (Android parity)
# Generate/show staticgram.top; only staticgram.top resolves in-app; t.me/telegram.me/telegram.dog go to real Telegram.
SG_DOMAIN = "staticgram.top"
replace("submodules/UrlHandling/Sources/UrlHandling.swift",
        '    "telegram.me",\n    "t.me", "telegram.dog", "staticgram.top", "www.staticgram.top"\n]',
        '    "staticgram.top", "www.staticgram.top"\n]')
replace("submodules/TelegramUI/Sources/OpenUrl.swift",
        'private let telegramMeHosts: [String] = ["t.me", "telegram.me", "telegram.dog", "staticgram.top", "www.staticgram.top"]',
        'private let telegramMeHosts: [String] = ["staticgram.top", "www.staticgram.top"]')
replace("submodules/TelegramUI/Sources/OpenUrl.swift",
        "        if let host = parsedUrl.host, telegramMeHosts.contains(host) {\n            handleInternalUrl(parsedUrl.absoluteString)\n        } else {",
        "        if let sgHost = parsedUrl.host?.lowercased(), sgHost == \"t.me\" || sgHost == \"telegram.me\" || sgHost == \"telegram.dog\" || sgHost.hasSuffix(\".t.me\") {\n"
        "            // StaticGram: real Telegram links belong to the official app\n"
        "            context.sharedContext.applicationBindings.openUrl(originalUrl)\n"
        "        } else if let host = parsedUrl.host?.lowercased(), telegramMeHosts.contains(host) {\n            handleInternalUrl(parsedUrl.absoluteString)\n        } else {")
for rel in ["submodules/TextFormat/Sources/GenerateTextEntities.swift", "submodules/UrlWhitelist/Sources/UrlWhitelist.swift"]:
    replace(rel, '    "t.me",\n    "telegram.me",\n', '    "t.me",\n    "telegram.me",\n    "staticgram.top",\n')
replace("submodules/TelegramCore/Sources/TelegramEngine/Peers/ChatFolders.swift",
        '        if slug.hasPrefix("https://t.me/addlist/") {',
        '        if slug.hasPrefix("https://staticgram.top/addlist/") {\n'
        '            slug = String(slug.dropFirst("https://staticgram.top/addlist/".count))\n'
        '        }\n'
        '        if slug.hasPrefix("https://t.me/addlist/") {')

# fragment.com usernames / gifts -> staticgram.top (in-app)
replace("submodules/SettingsUI/Sources/UsernameSetupController.swift",
        'url: "https://fragment.com/username/\\(username)", forceExternal: true,',
        'url: "https://staticgram.top/\\(username)", forceExternal: false,')
replace("submodules/SettingsUI/Sources/UsernameSetupController.swift",
        'url: "https://fragment.com/", forceExternal: true,',
        'url: "https://docs.staticgram.top/faq", forceExternal: true,')
replace("submodules/TelegramUI/Components/Gifts/GiftViewScreen/Sources/GiftViewScreen.swift",
        'url: "https://fragment.com/gift/\\(gift.slug)", forceExternal: true,',
        'url: "https://staticgram.top/nft/\\(gift.slug)", forceExternal: false,')
replace("submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/PeerInfoGiftsPaneNode.swift",
        'url: "https://fragment.com/gift/\\(uniqueGift.slug)", forceExternal: true,',
        'url: "https://staticgram.top/nft/\\(uniqueGift.slug)", forceExternal: false,')

GEN_SKIP = {"submodules/TelegramUI/Sources/OpenUrl.swift",
            "submodules/TelegramCore/Sources/TelegramEngine/Peers/ChatFolders.swift"}
prefix_re = re.compile(r'([\w$.]+)\.hasPrefix\("((?:https://)?t\.me/[^"]*)"\)')
hosteq_re = re.compile(r'([\w$.?]+(?:\.lowercased\(\))?) == "t\.me"')
gen_count = parse_count = 0
for dirpath, dirnames, files in os.walk(path("submodules")):
    if "/Tests" in dirpath or "TelegramApi" in dirpath:
        continue
    for fn in files:
        if not (fn.endswith(".swift") or fn.endswith(".m")):
            continue
        fp = os.path.join(dirpath, fn)
        rel = os.path.relpath(fp, ROOT)
        if rel in GEN_SKIP:
            continue
        with open(fp, encoding="utf-8") as f:
            text = f.read()
        if "t.me" not in text:
            continue
        out = []
        for line in text.split("\n"):
            if "t.me" in line and not "ChatControllerOpenLinkContextMenu" in rel:
                if ".hasPrefix(" in line and prefix_re.search(line):
                    line = prefix_re.sub(lambda m: f'({m.group(1)}.hasPrefix("{m.group(2)}") || {m.group(1)}.hasPrefix("{m.group(2).replace("t.me/", SG_DOMAIN + "/")}"))', line)
                    parse_count += 1
                elif hosteq_re.search(line):
                    line = hosteq_re.sub(lambda m: f'({m.group(1)} == "t.me" || {m.group(1)} == "{SG_DOMAIN}")', line)
                    parse_count += 1
                else:
                    new_line = line.replace('://t.me/', '://' + SG_DOMAIN + '/').replace('"t.me/', '"' + SG_DOMAIN + '/')
                    if new_line != line:
                        gen_count += 1
                    line = new_line
            out.append(line)
        new_text = "\n".join(out)
        if new_text != text:
            with open(fp, "w", encoding="utf-8") as f:
                f.write(new_text)
print(f"[patch] links: {gen_count} generated -> {SG_DOMAIN}, {parse_count} matchers extended")
if gen_count < 50:
    sys.exit("[patch] links: too few replacements, upstream changed?")

# ---------------------------------------------------------------- 4e. gift picker: resale tile (Android parity)
# A limited gift that is still in stock but has resale lots gets a second tile right after the
# normal one (Android GiftSheet): green "resale" ribbon, "# N+" from resell_min_stars, tap opens
# the resale market, exactly like a sold-out gift with resale. The original tile is unchanged.
GOS = "submodules/TelegramUI/Components/Gifts/GiftOptionsScreen/Sources/GiftOptionsScreen.swift"
replace(GOS,
        "                for gift in starGifts {\n"
        "                    var isVisible = false\n",
        "                for (gift, sgIsResaleTile) in sgExpandResaleTiles(starGifts) {\n"
        "                    var isVisible = false\n")
replace(GOS,
        "                        let itemId = AnyHashable(gift.id)\n"
        "                        validIds.append(itemId)\n",
        "                        // StaticGram: the extra resale tile gets its own id (String, never equal to an Int64 gift id)\n"
        "                        let itemId = sgIsResaleTile ? AnyHashable(\"sgResale_\\(gift.id)\") : AnyHashable(gift.id)\n"
        "                        validIds.append(itemId)\n")
replace(GOS,
        "                        var lockedUntilDate: Int32?\n"
        "                        let subject: GiftItemComponent.Subject\n",
        "                        if sgIsResaleTile {\n"
        "                            // StaticGram: styled like the sold-out resale tile\n"
        "                            ribbon = GiftItemComponent.Ribbon(\n"
        "                                text: environment.strings.Gift_Options_Gift_Resale,\n"
        "                                color: .green\n"
        "                            )\n"
        "                            outline = nil\n"
        "                            isSoldOut = true\n"
        "                            isLoading = false\n"
        "                        }\n"
        "                        var lockedUntilDate: Int32?\n"
        "                        let subject: GiftItemComponent.Subject\n")
replace(GOS,
        "} else if let availability = gift.availability, availability.remains == 0, availability.resale > 0, let minResaleStars = availability.minResaleStars {",
        "} else if let availability = gift.availability, availability.remains == 0 || sgIsResaleTile, availability.resale > 0, let minResaleStars = availability.minResaleStars {")
replace(GOS,
        "                                        self.openGift(gift: gift)\n"
        "                                    },\n",
        "                                        if sgIsResaleTile {\n"
        "                                            self.sgOpenResaleMarket(gift: gift)\n"
        "                                        } else {\n"
        "                                            self.openGift(gift: gift)\n"
        "                                        }\n"
        "                                    },\n")
replace(GOS,
        "        private func openGift(gift: StarGift, skipDateCheck: Bool = false) {\n",
        "        // StaticGram: same resale market screen a sold-out gift with resale opens\n"
        "        private func sgOpenResaleMarket(gift: StarGift) {\n"
        "            guard let component = self.component, let environment = self.environment, case let .generic(sgGift) = gift else {\n"
        "                return\n"
        "            }\n"
        "            guard let controller = environment.controller() as? GiftOptionsScreen else {\n"
        "                return\n"
        "            }\n"
        "            let mainController: ViewController\n"
        "            if let parentController = controller.parentController() {\n"
        "                mainController = parentController\n"
        "            } else {\n"
        "                mainController = controller\n"
        "            }\n"
        "            let storeController = component.context.sharedContext.makeGiftStoreController(\n"
        "                context: component.context,\n"
        "                peerId: component.peerId,\n"
        "                gift: sgGift\n"
        "            )\n"
        "            mainController.push(storeController)\n"
        "        }\n"
        "\n"
        "        private func openGift(gift: StarGift, skipDateCheck: Bool = false) {\n")
replace(GOS,
        "contentHeight += ceil(CGFloat(starGifts.count) / 3.0) * (starsOptionSize.height + optionSpacing)",
        "contentHeight += ceil(CGFloat(sgExpandResaleTiles(starGifts).count) / 3.0) * (starsOptionSize.height + optionSpacing)")
write(GOS, read(GOS).rstrip("\n") + "\n\n"
      "// StaticGram: limited gift still in stock with resale lots -> extra resale tile (Android GiftSheet parity)\n"
      "private func sgHasResaleTile(_ gift: StarGift) -> Bool {\n"
      "    if case let .generic(gift) = gift, gift.soldOut == nil, !gift.flags.contains(.isAuction), let availability = gift.availability, availability.remains > 0, availability.resale > 0, availability.minResaleStars != nil {\n"
      "        return true\n"
      "    }\n"
      "    return false\n"
      "}\n"
      "\n"
      "private func sgExpandResaleTiles(_ gifts: [StarGift]) -> [(StarGift, Bool)] {\n"
      "    var result: [(StarGift, Bool)] = []\n"
      "    result.reserveCapacity(gifts.count)\n"
      "    for gift in gifts {\n"
      "        result.append((gift, false))\n"
      "        if sgHasResaleTile(gift) {\n"
      "            result.append((gift, true))\n"
      "        }\n"
      "    }\n"
      "    return result\n"
      "}\n")
print(f"[patch] {GOS}: resale tile helpers appended")

# ---------------------------------------------------------------- 4f. energy saving: battery threshold slider draggable on iOS < 26
# On iOS < 26 SliderComponent falls back to TGPhotoEditorSliderView with enablePanHandling = true: the
# knob only starts tracking once its own UIPanGestureRecognizer begins, so inside a ListView the list
# scroller pan (ListViewScroller only yields to a UIControl that isTracking) can win the race; this
# continuous slider has no tap fallback, so it may not move at all (reported on iPhone XR). Use
# UIControl touch tracking (isTracking from touch-down, the scroller yields) plus edge taps (left edge = Off).
BATT = "submodules/SettingsUI/Sources/Data and Storage/EnergyUsageBatteryLevelItem.swift"
replace(BATT, "import SliderComponent\n", "import SliderComponent\nimport LegacyComponents\n")
replace(BATT,
        "                        sliderView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels(params.leftInset + (params.width - params.leftInset - params.rightInset - sliderSize.width) / 2.0), y: 36.0 + verticalInset), size: sliderSize)\n",
        "                        sliderView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels(params.leftInset + (params.width - params.leftInset - params.rightInset - sliderSize.width) / 2.0), y: 36.0 + verticalInset), size: sliderSize)\n"
        "                        // StaticGram: legacy slider (iOS < 26) tracks touches directly so the list pan cannot steal the drag\n"
        "                        if let sgLegacySlider = (sliderView as? SliderComponent.View)?.hitTestTarget as? TGPhotoEditorSliderView, sgLegacySlider.enablePanHandling {\n"
        "                            sgLegacySlider.enablePanHandling = false\n"
        "                            sgLegacySlider.enableEdgeTap = true\n"
        "                        }\n")

# ---------------------------------------------------------------- 4g. (fixed upstream in 13.1: the reply panel tint copy has textRenderInsets)

# ---------------------------------------------------------------- 4h. (fixed upstream in 13.1: revealed attributes reset the preview indices)

# ---------------------------------------------------------------- 4i. chat bubble: author name tap is not stolen by the emoji status
# The emoji-status button sat right after the name with insetBy(dx: -2, dy: -3): it started 1pt inside the
# name button (name button = name frame inset -2) and was taller than it, so taps on the end of the
# author name opened the "This is X's status from <pack>" sheet instead of the profile.
# Tap target of the status = the icon's own frame (starts 3pt after the name, no overlap).
BUBBLE = "submodules/TelegramUI/Components/Chat/ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift"
replace(BUBBLE,
        "                credibilityButtonNode.frame = credibilityIconFrame.insetBy(dx: -2.0, dy: -3.0)\n",
        "                // StaticGram: status tap target = icon frame only, never over the author name\n"
        "                credibilityButtonNode.frame = credibilityIconFrame\n")

# ---------------------------------------------------------------- 4k. Upstream restores the staged content view after copying.

# ---------------------------------------------------------------- 4j. iOS system UI: StaticGram name + logo
# CallKit banner / lock-screen call UI / Phone recents showed "TELEGRAM" and the paper plane.
# (13.x: CXProviderConfiguration() without localizedName shows CFBundleDisplayName = StaticGram already)
# iconTemplateImageData = Call/CallKitLogo: template (only alpha is used), 40x40pt, white logo on transparent.
callkit_dir = path("submodules/TelegramUI/Images.xcassets/Call/CallKitLogo.imageset")
with open(os.path.join(callkit_dir, "Contents.json")) as f:
    callkit_files = sorted(i["filename"] for i in json.load(f)["images"] if "filename" in i)
if callkit_files != ["CallKitLogo@2x.png", "CallKitLogo@3x.png"]:
    sys.exit(f"[patch] CallKitLogo.imageset: unexpected files {callkit_files}")
for fn in callkit_files:
    shutil.copyfile(os.path.join(PATCHES, "assets", fn), os.path.join(callkit_dir, fn))
print("[patch] CallKitLogo replaced")
# Photos album for saved media.
replace("submodules/TelegramUI/Sources/StoreDownloadedMedia.swift",
        'let albumName = "Telegram"',
        f'let albumName = "{APP_NAME}"')
# Files app: theme file type description.
replace(BUILD,
        "<string>Telegram iOS Color Theme File</string>",
        f"<string>{APP_NAME} iOS Color Theme File</string>")

# ---------------------------------------------------------------- 4l. short phone numbers (+0, +888, +37369)
# Numbers issued by the admin may be code-only (+888) or 1-2 digits (+0). Upstream enables Next only when
# a country is recognised AND the subscriber part is non-empty, and nextPressed checks the same. StaticGram
# lets any digit through and the server decides validity.
AUTH_CTRL = "submodules/AuthorizationUI/Sources/AuthorizationSequencePhoneEntryController.swift"
AUTH_NODE = "submodules/AuthorizationUI/Sources/AuthorizationSequencePhoneEntryControllerNode.swift"
# nextPressed: currentNumber is the full cleaned number ("+" + digits); it is what loginWithNumber receives.
replace(AUTH_CTRL,
        "        let (_, _, number) = self.controllerNode.codeAndNumber\n"
        "        if !number.isEmpty {\n",
        "        // StaticGram: short numbers (+0, +888, +37369): any digit is enough, the server decides\n"
        "        if self.controllerNode.currentNumber.contains(where: { $0.isNumber }) {\n")
# Next button enabled as soon as the full number has at least one digit (was: country + non-empty tail).
replace(AUTH_NODE,
        "                let isServiceNumber = strongSelf.phoneInputNode.number.hasPrefix(\"+999\")\n"
        "                if strongSelf.hasCountry || isServiceNumber {\n"
        "                    strongSelf.hasNumberUpdated?(!strongSelf.phoneInputNode.codeAndNumber.2.isEmpty || isServiceNumber)\n"
        "                } else {\n"
        "                    strongSelf.hasNumberUpdated?(false)\n"
        "                }\n",
        "                // StaticGram: short numbers allowed; full number without '+' must have >= 1 digit\n"
        "                strongSelf.hasNumberUpdated?(strongSelf.phoneInputNode.number.filter({ $0 != \"+\" }).count >= 1)\n")
replace(AUTH_NODE,
        "                if strongSelf.hasCountry {\n"
        "                    strongSelf.hasNumberUpdated?(!strongSelf.phoneInputNode.codeAndNumber.2.isEmpty)\n"
        "                } else {\n"
        "                    strongSelf.hasNumberUpdated?(false)\n"
        "                }\n",
        "                // StaticGram: same rule as numberTextUpdated (no country / non-empty tail requirement)\n"
        "                strongSelf.hasNumberUpdated?(strongSelf.phoneInputNode.number.filter({ $0 != \"+\" }).count >= 1)\n")

# ---------------------------------------------------------------- 4m. collectible letter numbers ("#VIP", "#ЛЕВ")
# StaticGram can mint a collectible whose "number" is a label. StarGiftUnique.num is a TL int, so the
# server puts the label into the slug and gives the gift a free negative number (what older clients
# show, "#-1"). Shape (server: domain.UniqueStarGiftNumLabel, Android: UniqueGiftNumber): number < 0
# and the slug's last "-" group is "x" + encoded label: ASCII letters/digits as is, "q" + 2 hex digits
# = Cyrillic letter U+0400 + n, "qq"/"qQ" = literal q/Q; >= 1 letter, <= 16 characters.
# formatCollectibleNumber gets a StarGift.UniqueGift overload, every "#<number>" of a unique gift goes
# through it (titles, service messages, alerts) or collectibleNumberText (ribbons, plain "\(number)").
GIFTFMT = "submodules/TelegramStringFormatting/Sources/GiftFormat.swift"
replace(GIFTFMT,
        "import Foundation\nimport TelegramPresentationData\n",
        "import Foundation\nimport TelegramPresentationData\nimport TelegramCore\n")
with open(path(GIFTFMT), "a", encoding="utf-8") as f:
    f.write("""
// StaticGram: what follows "#" for a unique gift: its label, else the formatted number.
public func formatCollectibleNumber(_ gift: StarGift.UniqueGift, dateTimeFormat: PresentationDateTimeFormat) -> String {
    if let label = collectibleNumberLabel(number: gift.number, slug: gift.slug) {
        return label
    }
    return formatCollectibleNumber(gift.number, dateTimeFormat: dateTimeFormat)
}

""")
print(f"[patch] {GIFTFMT}: letter labels")
# The label helpers live in TelegramCore: every gift screen imports it, TelegramStringFormatting not.
GIFTLABEL = "submodules/TelegramCore/Sources/StaticGramGiftLabel.swift"
write(GIFTLABEL, """import Foundation

// StaticGram: letter label of a collectible ("VIP", "ЛЕВ"), nil for a plain number. See apply_patches 4m.
public func collectibleNumberLabel(number: Int32, slug: String) -> String? {
    if number >= 0 {
        return nil
    }
    guard let dash = slug.lastIndex(of: "-") else {
        return nil
    }
    let group = Array(slug[slug.index(after: dash)...].utf8)
    if group.count < 2 || (group[0] != UInt8(ascii: "x") && group[0] != UInt8(ascii: "X")) {
        return nil
    }
    func hexValue(_ c: UInt8) -> UInt32? {
        switch c {
        case UInt8(ascii: "0") ... UInt8(ascii: "9"):
            return UInt32(c - UInt8(ascii: "0"))
        case UInt8(ascii: "a") ... UInt8(ascii: "f"):
            return UInt32(c - UInt8(ascii: "a") + 10)
        case UInt8(ascii: "A") ... UInt8(ascii: "F"):
            return UInt32(c - UInt8(ascii: "A") + 10)
        default:
            return nil
        }
    }
    var scalars = String.UnicodeScalarView()
    var hasLetter = false
    var count = 0
    var i = 1
    while i < group.count {
        let c = group[i]
        let scalar: Unicode.Scalar
        if c == UInt8(ascii: "q") || c == UInt8(ascii: "Q") {
            guard i + 1 < group.count else {
                return nil
            }
            let next = group[i + 1]
            if next == UInt8(ascii: "q") || next == UInt8(ascii: "Q") {
                scalar = Unicode.Scalar(next)
                i += 2
            } else {
                guard i + 2 < group.count, let hi = hexValue(group[i + 1]), let lo = hexValue(group[i + 2]), let value = Unicode.Scalar(0x400 + (hi << 4 | lo)), value.properties.isAlphabetic else {
                    return nil
                }
                scalar = value
                i += 3
            }
        } else if (c >= UInt8(ascii: "0") && c <= UInt8(ascii: "9")) || (c >= UInt8(ascii: "a") && c <= UInt8(ascii: "z")) || (c >= UInt8(ascii: "A") && c <= UInt8(ascii: "Z")) {
            scalar = Unicode.Scalar(c)
            i += 1
        } else {
            return nil
        }
        if scalar.value > 0x39 {
            hasLetter = true
        }
        count += 1
        scalars.append(scalar)
    }
    return hasLetter && count <= 16 ? String(scalars) : nil
}

// StaticGram: the label, else the plain number (ribbons and other "#\\(number)" places).
public func collectibleNumberText(_ gift: StarGift.UniqueGift) -> String {
    return collectibleNumberLabel(number: gift.number, slug: gift.slug) ?? "\\(gift.number)"
}
""")
print(f"[patch] {GIFTLABEL}: added")

# formatCollectibleNumber(<uniqueGift>.number, ...) -> formatCollectibleNumber(<uniqueGift>, ...).
# Every receiver below is a StarGift.UniqueGift (checked against release-13.5).
COLLECTIBLE_NUMBER_SITES = [
    ("submodules/TelegramStringFormatting/Sources/ServiceMessageStrings.swift", 7),
    ("submodules/TelegramUI/Components/Wallet/WalletTransactionScreen/Sources/WalletTransactionScreen.swift", 1),
    ("submodules/TelegramUI/Components/Wallet/WalletCollectibleScreen/Sources/WalletCollectibleScreen.swift", 1),
    ("submodules/TelegramUI/Components/Stars/StarsWithdrawalScreen/Sources/StarsWithdrawalScreen.swift", 2),
    ("submodules/TelegramUI/Components/Stars/StarsTransactionScreen/Sources/StarsTransactionScreen.swift", 1),
    ("submodules/TelegramUI/Components/Stars/StarsTransactionsScreen/Sources/StarsTransactionsListPanelComponent.swift", 2),
    ("submodules/TelegramUI/Components/Gifts/GiftViewScreen/Sources/GiftSaleAlertController.swift", 1),
    ("submodules/TelegramUI/Components/Gifts/GiftViewScreen/Sources/GiftValueScreen.swift", 1),
    ("submodules/TelegramUI/Components/Gifts/GiftViewScreen/Sources/GiftOfferAlertController.swift", 1),
    ("submodules/TelegramUI/Components/Gifts/GiftViewScreen/Sources/GiftTransferAlertController.swift", 2),
    ("submodules/TelegramUI/Components/Gifts/GiftViewScreen/Sources/GiftViewScreen.swift", 10),
    ("submodules/TelegramUI/Components/Gifts/GiftCraftScreen/Sources/GiftCraftScreen.swift", 2),
    ("submodules/TelegramUI/Components/Gifts/GiftViewScreen/Sources/GiftPurchaseAlertController.swift", 1),
    ("submodules/TelegramUI/Components/Gifts/GiftViewScreen/Sources/GiftWithdrawAlertController.swift", 1),
    ("submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/GiftContextPreviewController.swift", 1),
    ("submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/GiftsListView.swift", 1),
    ("submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/PeerInfoGiftsPaneNode.swift", 5),
    ("submodules/TelegramUI/Components/Chat/ChatMessageGiftBubbleContentNode/Sources/ChatMessageGiftBubbleContentNode.swift", 4),
    ("submodules/TelegramUI/Components/Chat/ChatMessageGiftOfferBubbleContentNode/Sources/ChatMessageGiftOfferBubbleContentNode.swift", 3),
    ("submodules/TelegramUI/Sources/SharedAccountContext.swift", 1),
    ("submodules/StatisticsUI/Sources/StarsTransactionItem.swift", 2),
]
for rel, n in COLLECTIBLE_NUMBER_SITES:
    text = read(rel)
    result, found = re.subn(r"formatCollectibleNumber\((uniqueGift|uniqueGiftValue|selectedMainGift|gift|headerGift)\.number, ",
                            r"formatCollectibleNumber(\1, ", text)
    if found != n:
        sys.exit(f"[patch] {rel}: collectible number expected {n} match(es), found {found}")
    write(rel, result)
    print(f"[patch] {rel}: collectible number ok ({n})")
# ServiceMessageStrings: one more unique-gift title formatted without formatCollectibleNumber.
replace("submodules/TelegramStringFormatting/Sources/ServiceMessageStrings.swift",
        'let giftTitle = "\\(gift.title) #\\(presentationStringsFormattedNumber(gift.number, dateTimeFormat.groupingSeparator))"',
        'let giftTitle = "\\(gift.title) #\\(formatCollectibleNumber(gift, dateTimeFormat: dateTimeFormat))"')
# Gift view header "Collectible #<number>" (digit-by-digit slot animation): a label is drawn as plain text.
replace("submodules/TelegramUI/Components/Gifts/GiftViewScreen/Sources/GiftViewScreen.swift",
        "if let numberValue = uniqueGift?.number {\n"
        "                            let numberString = formatCollectibleNumber(numberValue, dateTimeFormat: environment.dateTimeFormat)\n",
        "if let uniqueGiftValue = uniqueGift {\n"
        "                            let numberString = formatCollectibleNumber(uniqueGiftValue, dateTimeFormat: environment.dateTimeFormat)\n")
# Ribbons "#<number>" on gift tiles.
for rel, old, new in [
    ("submodules/TelegramUI/Components/Gifts/GiftUnpinScreen/Sources/GiftUnpinScreen.swift",
     '"#\\(displayGift.number)"', '"#\\(collectibleNumberText(displayGift))"'),
    ("submodules/TelegramUI/Components/Gifts/GiftCraftScreen/Sources/SelectCraftGiftScreen.swift",
     '"#\\(gift.gift.number)"', '"#\\(collectibleNumberText(gift.gift))"'),
    ("submodules/TelegramUI/Components/Gifts/GiftStoreScreen/Sources/GiftStoreScreen.swift",
     '"#\\(uniqueGift.number)"', '"#\\(collectibleNumberText(uniqueGift))"'),
    ("submodules/TelegramUI/Components/Gifts/GiftCraftScreen/Sources/GiftCraftScreen.swift",
     '"#\\(gift.gift.number)"', '"#\\(collectibleNumberText(gift.gift))"'),
    ("submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/GiftsListView.swift",
     '"#\\(gift.number)"', '"#\\(collectibleNumberText(gift))"'),
    ("submodules/TelegramUI/Components/Gifts/GiftOptionsScreen/Sources/GiftOptionsScreen.swift",
     '"#\\(gift.number)"', '"#\\(collectibleNumberText(gift))"'),
]:
    replace(rel, old, new)
replace("submodules/TelegramUI/Components/Settings/PeerNameColorScreen/Sources/GiftListItemComponent.swift",
        '"#\\(gift.number)"', '"#\\(collectibleNumberText(gift))"', count=2)

# ---------------------------------------------------------------- 4n. server address: only RSA-signed TXT (Android parity)
# The resolver used to take dc.staticgram.top A records from system DNS, then DoH, unsigned: a poisoned resolver
# (open Wi-Fi, rogue DHCP, ISP) could move every datacenter to a foreign IP (DoS, phishing of the login flow;
# the MTProto RSA key still prevents MITM decryption). Now (assets/StaticGramServer.swift, written in 1.) only
# TXT _cfg.staticgram.top over DoH (Cloudflare, Google) is used, "v1:<ip>:<port>:<base64 sig>", accepted only if
# the RSASSA-PKCS1-v1_5 / SHA-256 signature over "<ip>:<port>" verifies (Security.framework SecKeyVerifySignature)
# with the server identity key (= server_rsa.pub, the MTProto key), port == SG_SERVER_PORT, public non-Cloudflare
# IPv4. Same format/check as Android tgnet verifyShuzaGramAttestation and desktop mtproto_signed_server_txt.cpp;
# records are made with /root/staticgram-assets/sg-cfg-txt.py. Nothing verifies -> current addresses + reserve IPs.
cfg_key_der = "".join(pem_lines[1:-1])
assert f'let sgServerCfgPublicKey = "{cfg_key_der}"\n' in sg_server_swift, \
    "StaticGramServer.swift sgServerCfgPublicKey differs from assets/server_rsa.pub"
assert 'type=TXT' in sg_server_swift and 'getaddrinfo' not in sg_server_swift, "StaticGramServer.swift: unsigned lookup is back"
print("[patch] signed TXT key matches server_rsa.pub")

# ---------------------------------------------------------------- 4o. (fixed upstream in 13.1: the gift sheet scrolls within its maximum height)

# ---------------------------------------------------------------- 4p. launch: animated logo (Android parity)
# LaunchScreen.xib is already empty (systemBackgroundColor = white / black), nothing to remove there.
# assets/StaticGramLaunchSplash.swift puts an overlay with the same background on the main window right after
# makeKeyAndVisible and plays the logo animation (rlottie via DefaultAnimatedStickerNodeImpl, like IntroMail),
# then fades it out (380 ms, alpha 1->0, scale 1->1.35); 2.6 s fallback, no touches, once per process.
# The Lottie files (assets/splash/*.json, 1320x1320 @60fps) go to the app bundle as gzipped .tgs.
assert "LaunchScreen" in read(BUILD)
launch_xib = read("Telegram/Telegram-iOS/Base.lproj/LaunchScreen.xib")
assert "<imageView" not in launch_xib and "<label" not in launch_xib and 'systemColor="systemBackgroundColor"' in launch_xib, \
    "LaunchScreen.xib is not a plain background any more"
for src_name, dst_name in (("splash_dark.json", "SGSplashDark.tgs"), ("splash_light.json", "SGSplashLight.tgs")):
    with open(os.path.join(PATCHES, "assets/splash", src_name), "rb") as f:
        lottie_data = f.read()
    lottie = json.loads(lottie_data)
    assert (lottie["w"], lottie["h"]) == (1320, 1320), src_name
    dst = path(f"Telegram/Telegram-iOS/Resources/{dst_name}")
    assert not os.path.exists(dst), dst
    with open(dst, "wb") as f:
        f.write(gzip.compress(lottie_data, compresslevel=9, mtime=0))
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramLaunchSplash.swift"),
                path("submodules/TelegramUI/Sources/StaticGramLaunchSplash.swift"))
replace(APPD,
        "        self.window?.makeKeyAndVisible()\n",
        "        self.window?.makeKeyAndVisible()\n"
        "        sgShowLaunchSplash(window: self.window, application: UIApplication.shared) // StaticGram: animated logo, see 4p\n")
print("[patch] launch splash: SGSplashDark/SGSplashLight.tgs + StaticGramLaunchSplash.swift")

# ---------------------------------------------------------------- 4q. exteraStatic badges (Android parity)
# The badge (a custom emoji document) of a user/chat from the public badges list (badges.staticgram.top, same
# JSON as Android ApiController/ApiBadgeSource; assets/StaticGramBadges.swift in TelegramCore) is shown after
# the name like Android: after the emoji status in the chat list / chat title / profile / contacts (their own
# "credibility" slot, where it replaces the premium star; verified / scam / fake win), and in the single
# status slot of message author names and member lists when the peer has no emoji status.
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramBadges.swift"),
                path("submodules/TelegramCore/Sources/StaticGramBadges.swift"))
print("[patch] TelegramCore/Sources/StaticGramBadges.swift added")


def sg_badge_insert(rel, anchor_re, block, count):
    """Inserts block (lines without indentation, {I} = anchor indentation) after every anchor_re match."""
    text = read(rel)
    def repl(m):
        indent = m.group("indent")
        return m.group(0) + "".join(indent + line + "\n" for line in block.format(I=indent).split("\n"))
    result, n = re.subn(anchor_re, repl, text, flags=re.S)
    if n != count:
        sys.exit(f"[patch] {rel}: badge anchor expected {count} match(es), found {n}")
    write(rel, result)
    print(f"[patch] {rel}: badge ok ({n})")


SG_VERIFIED_RE = (r"\n(?P<indent>[ ]+)if let verificationIconFileId = {peer}\.verificationIconFileId \{{\n"
                  r"[ ]+{target} = \.(?:animation|emojiStatus)\([^\n]*\n(?P=indent)\}}\n")
# chat list: both branches (peer row and message-style row)
sg_badge_insert("submodules/ChatListUI/Sources/Node/ChatListItem.swift",
                SG_VERIFIED_RE.format(peer="peer", target="currentVerifiedIconContent"),
                "// StaticGram: exteraStatic badge after the emoji status (Android DialogCell), not for self\n"
                "if peer.id != item.context.account.peerId, let sgBadgeId = sgBadgeFileId(peer.id) {{\n"
                "    switch currentCredibilityIconContent {{\n"
                "    case nil, .some(.premium):\n"
                "        currentCredibilityIconContent = .animation(content: .customEmoji(fileId: sgBadgeId), size: CGSize(width: 32.0, height: 32.0), placeholderColor: item.presentationData.theme.list.mediaPlaceholderColor, themeColor: item.presentationData.theme.list.itemAccentColor, loopMode: .count(2))\n"
                "    default:\n"
                "        break\n"
                "    }}\n"
                "}}", 2)
# chat title (peer.id != own id is already checked around it)
sg_badge_insert("submodules/TelegramUI/Components/ChatTitleView/Sources/ChatTitleView.swift",
                SG_VERIFIED_RE.format(peer="peer", target="titleVerifiedIcon"),
                "// StaticGram: exteraStatic badge after the emoji status\n"
                "if !hidePeerStatus, let sgBadgeId = sgBadgeFileId(peer.id), titleCredibilityIcon == .none || titleCredibilityIcon == .premium {{\n"
                "    titleCredibilityIcon = .emojiStatus(PeerEmojiStatus(content: .emoji(fileId: sgBadgeId), expirationDate: nil))\n"
                "}}", 1)
# profile header
sg_badge_insert("submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderNode.swift",
                SG_VERIFIED_RE.format(peer="peer", target="verifiedIcon"),
                "// StaticGram: exteraStatic badge after the emoji status\n"
                "if !(peer.id == self.context.account.peerId && !self.isSettings && !self.isMyProfile), let sgBadgeId = sgBadgeFileId(peer.id), credibilityIcon == .none || credibilityIcon == .premium {{\n"
                "    credibilityIcon = .emojiStatus(PeerEmojiStatus(content: .emoji(fileId: sgBadgeId), expirationDate: nil))\n"
                "}}", 1)
# contacts / search lists (separate emoji status slot)
sg_badge_insert("submodules/ContactsPeerItem/Sources/ContactsPeerItem.swift",
                SG_VERIFIED_RE.format(peer="peer", target="verifiedIcon"),
                "// StaticGram: exteraStatic badge after the emoji status, not for self\n"
                "if peer.id != item.context.account.peerId, let sgBadgeId = sgBadgeFileId(peer.id) {{\n"
                "    switch credibilityStatusIcon {{\n"
                "    case nil, .some(.premium):\n"
                "        credibilityStatusIcon = .animation(content: .customEmoji(fileId: sgBadgeId), size: CGSize(width: 20.0, height: 20.0), placeholderColor: item.presentationData.theme.list.mediaPlaceholderColor, themeColor: item.presentationData.theme.list.itemAccentColor, loopMode: .count(2))\n"
                "    default:\n"
                "        break\n"
                "    }}\n"
                "}}", 1)
# member lists (single slot)
sg_badge_insert("submodules/ItemListPeerItem/Sources/ItemListPeerItem.swift",
                SG_VERIFIED_RE.format(peer="item\\.peer", target="verifiedIcon"),
                "// StaticGram: exteraStatic badge when there is no verified / scam mark (over the emoji status: setting)\n"
                "if let sgBadgeId = sgBadgeFileId(item.peer.id) {{\n"
                "    switch credibilityIcon {{\n"
                "    case nil, .some(.premium):\n"
                "        credibilityIcon = .animation(content: .customEmoji(fileId: sgBadgeId), size: CGSize(width: 20.0, height: 20.0), placeholderColor: item.presentationData.theme.list.mediaPlaceholderColor, themeColor: item.presentationData.theme.list.itemAccentColor, loopMode: .count(2))\n"
                "        credibilityParticleColor = nil\n"
                "    case .some(.animation) where sgBadgePrefersOverStatus():\n"
                "        credibilityIcon = .animation(content: .customEmoji(fileId: sgBadgeId), size: CGSize(width: 20.0, height: 20.0), placeholderColor: item.presentationData.theme.list.mediaPlaceholderColor, themeColor: item.presentationData.theme.list.itemAccentColor, loopMode: .count(2))\n"
                "        credibilityParticleColor = nil\n"
                "    default:\n"
                "        break\n"
                "    }}\n"
                "}}", 1)
# message author name (single slot; the tap shows the emoji pack like for a status)
sg_badge_insert("submodules/TelegramUI/Components/Chat/ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift",
                r"\n(?P<indent>[ ]+)\} else if effectiveAuthor\.isPremium \{\n"
                r"[ ]+currentCredibilityIcon = \(\.premium\(color: color\.withMultipliedAlpha\(0\.4\)\), nil\)\n(?P=indent)\}\n",
                "// StaticGram: exteraStatic badge when the name has no verified / scam mark; over the emoji status when\n"
                "// Settings > StaticGram > Badge Over Emoji Status is on (single slot here)\n"
                "if let sgBadgeId = sgBadgeFileIdForMessages(effectiveAuthor.id), !effectiveAuthor.isScam, !effectiveAuthor.isFake, !effectiveAuthor.isVerified, effectiveAuthor.emojiStatus == nil || sgBadgePrefersOverStatus() {{\n"
                "    currentCredibilityIcon = (.animation(content: .customEmoji(fileId: sgBadgeId), size: CGSize(width: 20.0, height: 20.0), placeholderColor: incoming ? item.presentationData.theme.theme.chat.message.incoming.mediaPlaceholderColor : item.presentationData.theme.theme.chat.message.outgoing.mediaPlaceholderColor, themeColor: color.withMultipliedAlpha(0.4), loopMode: .count(2)), nil)\n"
                "}}", 1)

# ---------------------------------------------------------------- 4r. avatar frames (Android AvatarFrames, animated)
# inferno / pixel / solitaire / cosmos / frost with their settings from the same badges list ("frame",
# "frame_params"), drawn with CoreGraphics (assets/StaticGramAvatarFrames.swift): a static frame per look and
# size plus a cached loop of frames that one shared 30 fps display link plays in at most 6 visible avatars
# (speed param; anim=0, Low Power Mode and Reduce Motion stay static). AvatarNode glue in
# assets/StaticGramAvatarFramesNode.swift. Only AvatarNodes that can show a story ring get a frame (chat list, profile,
# contacts, members, chat avatars) and only while no story ring is shown (the ring wins); the photo shrinks by
# the story ring's room. No frame for override images (Saved Messages, deleted account, replies).
AVN = "submodules/AvatarNode/Sources/AvatarNode.swift"
for sg_frames_file in ("StaticGramAvatarFrames.swift", "StaticGramAvatarFramesNode.swift", "StaticGramAvatarFramePreview.swift"):
    shutil.copyfile(os.path.join(PATCHES, "assets", sg_frames_file),
                    path("submodules/AvatarNode/Sources/" + sg_frames_file))
    print(f"[patch] AvatarNode/Sources/{sg_frames_file} added")
replace(AVN,
        "    public private(set) var storyStats: StoryStats?\n",
        "    public private(set) var storyStats: StoryStats?\n"
        "    \n"
        "    // StaticGram: avatar frame, see StaticGramAvatarFrames.swift\n"
        "    var sgFramePeerId: EnginePeer.Id?\n"
        "    var sgFrameView: SGAvatarFrameView?\n"
        "    \n"
        "    private func sgSetFramePeer(_ peerId: EnginePeer.Id?) {\n"
        "        if self.sgFramePeerId != peerId {\n"
        "            self.sgFramePeerId = peerId\n"
        "            self.updateStoryIndicator(transition: .immediate)\n"
        "        }\n"
        "    }\n")
replace(AVN,
        "        self.contentNode.setPeer(\n            accountPeerId: accountPeerId,\n",
        "        self.sgSetFramePeer(overrideImage == nil ? peer?.id : nil)\n"
        "        self.contentNode.setPeer(\n            accountPeerId: accountPeerId,\n")
replace(AVN,
        "        self.contentNode.setPeerV2(\n            context: genericContext,\n",
        "        self.sgSetFramePeer(overrideImage == nil ? peer?.id : nil)\n"
        "        self.contentNode.setPeerV2(\n            context: genericContext,\n")
replace(AVN,
        "        self.contentNode.setPeer(\n            context: context,\n            account: account,\n",
        "        self.sgSetFramePeer(overrideImage == nil ? peer?.id : nil)\n"
        "        self.contentNode.setPeer(\n            context: context,\n            account: account,\n")
replace(AVN,
        "        self.contentNode.setCustomLetters(letters, explicitColor: explicitColor, icon: icon)\n",
        "        self.sgSetFramePeer(nil)\n"
        "        self.contentNode.setCustomLetters(letters, explicitColor: explicitColor, icon: icon)\n")
replace(AVN,
        "        let size = self.bounds.size\n                \n        if let storyStats = self.storyStats {\n",
        "        let size = self.bounds.size\n"
        "        self.sgUpdateFrame(size: size, lineWidth: storyPresentationParams.lineWidth)\n"
        "                \n        if let storyStats = self.storyStats {\n")
replace(AVN,
        "        } else {\n            transition.setScale(view: self.contentNode.view, scale: 1.0)\n            if let storyIndicator = self.storyIndicator {\n",
        "        } else {\n            transition.setScale(view: self.contentNode.view, scale: self.sgFrameAvatarScale(size: size, lineWidth: storyPresentationParams.lineWidth))\n            if let storyIndicator = self.storyIndicator {\n")

# ---------------------------------------------------------------- 4s. profile banners (Android ProfileBanners)
# A badge holder's picture or silent looping MP4 (public profile list "banner_id"/"banner_type", see
# StaticGramBadges.swift) is drawn over the profile header background, center-cropped, under a readability
# scrim tinted with the profile / gift color (assets/StaticGramProfileBannerView.swift, file
# <badges api>/api/v1/banners/<id>, cached by id). A banner holder without a profile color gets the neutral
# profile color 7 inside the header only, so the name, status and buttons are drawn white like on a colored
# header. The gifts cover stays above the banner. Setting a banner stays on Android (badge bot "banner").
PIH = "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderNode.swift"
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramProfileBannerView.swift"),
                path("submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/StaticGramProfileBannerView.swift"))
print("[patch] PeerInfoScreen/Sources/StaticGramProfileBannerView.swift added")
replace(PIH,
        "    let backgroundCover = ComponentView<Empty>()\n",
        "    let backgroundCover = ComponentView<Empty>()\n"
        "    var sgBannerView: SGProfileBannerView? // StaticGram: profile banner, see 4s\n")


def insert_after_re(rel, pattern, block, count=1):
    text = read(rel)
    result, n = re.subn(pattern, lambda m: m.group(0) + block, text, flags=re.S)
    if n != count:
        sys.exit(f"[patch] {rel}: anchor expected {count} match(es), found {n}: {pattern[:120]}")
    write(rel, result)
    print(f"[patch] {rel}: ok ({n})")


replace(PIH,
        "paneContainerY: CGFloat, presentationData: PresentationData, peer: EnginePeer?, cachedData:",
        "paneContainerY: CGFloat, presentationData: PresentationData, peer originalPeer: EnginePeer?, cachedData:")
insert_after_re(PIH,
                r"    func update\(width: CGFloat, containerHeight: CGFloat, containerInset: CGFloat,[^\n]*-> CGFloat \{\n",
                "        // StaticGram: profile banner (4s); the real colors tint its scrim\n"
                "        let sgBanner: SGProfileBanner? = originalPeer.flatMap { sgProfileBanner($0.id) }\n"
                "        let sgRealProfileColor = originalPeer?.effectiveProfileColor\n"
                "        let sgRealEmojiStatus = originalPeer?.emojiStatus\n")
replace(PIH,
        "        var peer = peer\n",
        "        var peer = sgBannerHeaderPeer(originalPeer, hasBanner: sgBanner != nil)\n")
replace(PIH,
        "        if let profileGiftsContext, let peer {\n",
        "        if let sgBanner, !state.isEditing, let backgroundCoverView = self.backgroundCover.view {\n"
        "            let sgBannerView: SGProfileBannerView\n"
        "            if let current = self.sgBannerView {\n"
        "                sgBannerView = current\n"
        "            } else {\n"
        "                sgBannerView = SGProfileBannerView(frame: CGRect())\n"
        "                self.sgBannerView = sgBannerView\n"
        "            }\n"
        "            if sgBannerView.superview !== self.backgroundBannerView {\n"
        "                self.backgroundBannerView.insertSubview(sgBannerView, aboveSubview: backgroundCoverView)\n"
        "            }\n"
        "            var sgBannerTint: UIColor?\n"
        "            if let sgRealEmojiStatus, case let .starGift(_, _, _, _, _, innerColor, outerColor, _, _) = sgRealEmojiStatus.content {\n"
        "                sgBannerTint = UIColor(rgb: UInt32(bitPattern: innerColor)).mixedWith(UIColor(rgb: UInt32(bitPattern: outerColor)), alpha: 0.5)\n"
        "            } else if let sgRealProfileColor {\n"
        "                sgBannerTint = self.context.peerNameColors.getProfile(sgRealProfileColor, dark: presentationData.theme.overallDarkAppearance).main\n"
        "            }\n"
        "            sgBannerView.setTint(sgBannerTint)\n"
        "            sgBannerView.setBanner(sgBanner)\n"
        "            let sgBannerFrame = CGRect(origin: CGPoint(x: 0.0, y: bannerFrame.height - backgroundCoverSize.height), size: CGSize(width: bannerFrame.width, height: backgroundCoverSize.height))\n"
        "            if additive {\n"
        "                transition.updateFrameAdditive(view: sgBannerView, frame: sgBannerFrame)\n"
        "            } else {\n"
        "                transition.updateFrame(view: sgBannerView, frame: sgBannerFrame)\n"
        "            }\n"
        "            sgBannerView.update(size: sgBannerFrame.size, trackHeight: !self.isAvatarExpanded)\n"
        "        } else if let sgBannerView = self.sgBannerView {\n"
        "            self.sgBannerView = nil\n"
        "            sgBannerView.removeFromSuperview()\n"
        "        }\n"
        "        \n"
        "        if let profileGiftsContext, let peer {\n")

# ---------------------------------------------------------------- 4t. member tag colors (Android MemberTagColors)
# sgtags.getTagColors (gramsrv private TL overlay) gives the colors picked for participant tags of a megagroup;
# message author tags use them instead of the default owner / admin / member color. Request and parsing in
# TelegramApi (assets/StaticGramSgTagsApi.swift), cache + 30 s throttle in TelegramCore
# (assets/StaticGramTagColors.swift); an open chat re-lays out its visible messages when colors arrive.
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramSgTagsApi.swift"),
                path("submodules/TelegramApi/Sources/StaticGramSgTagsApi.swift"))
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramTagColors.swift"),
                path("submodules/TelegramCore/Sources/StaticGramTagColors.swift"))
print("[patch] TelegramApi/StaticGramSgTagsApi.swift, TelegramCore/StaticGramTagColors.swift added")
replace("submodules/TelegramUI/Components/Chat/ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift",
        "                        if !string.isEmpty {\n"
        "                            rankBadgeString = NSAttributedString(string: \"\\(string)\", font: inlineBotPrefixFont, textColor: rankBadgeColor ?? defaultRankColor)\n",
        "                        // StaticGram: member tag color picked on the server (sgtags), see 4t\n"
        "                        if !string.isEmpty, let sgChannel = item.message.peers[item.message.id.peerId] as? TelegramChannel, let sgAuthorId = item.message.author?.id, let sgTagColor = sgMemberTagColor(account: item.context.account, channel: sgChannel, userId: sgAuthorId) {\n"
        "                            rankBadgeColor = UIColor(rgb: sgTagColor)\n"
        "                        }\n"
        "                        if !string.isEmpty {\n"
        "                            rankBadgeString = NSAttributedString(string: \"\\(string)\", font: inlineBotPrefixFont, textColor: rankBadgeColor ?? defaultRankColor)\n")
CHATC = "submodules/TelegramUI/Sources/ChatController.swift"
replace(CHATC,
        "    public weak var parentController: ViewController?\n",
        "    public weak var parentController: ViewController?\n"
        "    var sgRelayoutObservers: [NSObjectProtocol] = [] // StaticGram: tag colors / badges / settings, see 4t\n")
replace(CHATC,
        "        self.didAppear = true\n",
        "        self.didAppear = true\n"
        "        if self.sgRelayoutObservers.isEmpty {\n"
        "            // visible messages re-lay out when tag colors / badges arrive or StaticGram settings change\n"
        "            for sgName in [sgMemberTagColorsDidUpdateNotification, sgBadgesDidUpdateNotification, sgSettingsDidChangeNotification] {\n"
        "                self.sgRelayoutObservers.append(NotificationCenter.default.addObserver(forName: sgName, object: nil, queue: OperationQueue.main, using: { [weak self] _ in\n"
        "                    guard let self else {\n"
        "                        return\n"
        "                    }\n"
        "                    var sgMessageIds: [MessageId] = []\n"
        "                    self.chatDisplayNode.historyNode.forEachVisibleMessageItemNode { itemNode in\n"
        "                        if let item = itemNode.item {\n"
        "                            sgMessageIds.append(item.message.id)\n"
        "                        }\n"
        "                    }\n"
        "                    for id in sgMessageIds {\n"
        "                        self.chatDisplayNode.historyNode.requestMessageUpdate(id)\n"
        "                    }\n"
        "                }))\n"
        "            }\n"
        "        }\n")
replace(CHATC,
        "    deinit {\n"
        "        self.isOnScreenPromise.set(false)\n"
        "        let _ = ChatControllerCount.modify { value in\n",
        "    deinit {\n"
        "        for sgObserver in self.sgRelayoutObservers {\n"
        "            NotificationCenter.default.removeObserver(sgObserver)\n"
        "        }\n"
        "        self.isOnScreenPromise.set(false)\n"
        "        let _ = ChatControllerCount.modify { value in\n")

# ---------------------------------------------------------------- 4u. sg://update (Android LaunchActivity)
# sg://update / sg:update (links in messages, bot buttons, other apps via the "sg" URL scheme) asks the server
# for an update right away (help.getAppUpdate) and shows the update screen, or "you have the latest version".
# The update screen's button opens the download page instead of the App Store (no App Store build).
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramMisc.swift"),
                path("submodules/TelegramUI/Sources/StaticGramMisc.swift"))
print("[patch] TelegramUI/Sources/StaticGramMisc.swift added")
replace("submodules/TelegramUI/Sources/OpenUrl.swift",
        "func openExternalUrlImpl(context: AccountContext, urlContext: OpenURLContext, url: String, forceExternal: Bool, presentationData: PresentationData, navigationController: NavigationController?, dismissInput: @escaping () -> Void) {\n",
        "func openExternalUrlImpl(context: AccountContext, urlContext: OpenURLContext, url: String, forceExternal: Bool, presentationData: PresentationData, navigationController: NavigationController?, dismissInput: @escaping () -> Void) {\n"
        "    if sgIsUpdateCheckUrl(url) {\n"
        "        // StaticGram: sg://update, see 4u\n"
        "        sgOpenAppUpdateCheck(context: context)\n"
        "        return\n"
        "    }\n")
replace(BUILD,
        "                <string>tg</string>\n                <string>tonsite</string>\n",
        "                <string>tg</string>\n                <string>tonsite</string>\n                <string>sg</string>\n")
replace(APPD,
        "            let appStoreId = buildConfig.appStoreId\n"
        "            if let url = URL(string: \"itms-apps://itunes.apple.com/app/id\\(appStoreId)\") {\n",
        "            let _ = buildConfig.appStoreId\n"
        "            if let url = URL(string: \"https://dl.staticgram.top/\") { // StaticGram: no App Store build, see 4u\n")

# ---------------------------------------------------------------- 4v. APNs: sandbox flag from the profile
# gramsrv nativepush (account.registerDevice token_type 1 = APNs, hex token, 256-byte push secret, app_sandbox)
# sends to the sandbox gateway for app_sandbox = true. Upstream sends true only for DEBUG builds; a sideloaded
# StaticGram is signed with a development profile and gets sandbox tokens, so app_sandbox follows the
# installed profile's aps-environment (sgApsSandbox, StaticGramMisc.swift). Token type, hex encoding and the
# encryption key (.aps(encrypt: true)) are already what the server expects.
text = read("submodules/TelegramUI/Sources/SharedAccountContext.swift")
text, n = re.subn(r"(\n(?P<i>[ ]+)#else\n(?P=i)sandbox = )false(\n(?P=i)#endif\n)", lambda m: m.group(1) + "sgApsSandbox // StaticGram, see 4v" + m.group(3), text)
if n != 2:
    sys.exit(f"[patch] SharedAccountContext.swift: sandbox expected 2 match(es), found {n}")
write("submodules/TelegramUI/Sources/SharedAccountContext.swift", text)
print(f"[patch] SharedAccountContext.swift: APNs sandbox from the profile ({n})")

# ---------------------------------------------------------------- 4w. Diagnostics and Settings > StaticGram
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramSettings.swift"),
                path("submodules/TelegramCore/Sources/StaticGramSettings.swift"))
print("[patch] TelegramCore/StaticGramSettings.swift added")
replace("submodules/TelegramCore/Sources/Utils/Log.swift",
        "    setTelegramApiLogger({ what in\n",
        "    setTelegramApiLogger({ what in\n"
        "        sgDiagNoteApi(what as String) // StaticGram: unknown constructors\n")


def trace_request(rel, prefix, trace):
    text = read(rel)
    pattern = rf"^(?P<indent> *){re.escape(prefix)}[^\n]*$"
    result, count = re.subn(pattern, lambda match: f"{match[0]}\n{match['indent']}|> {trace}", text, flags=re.M)
    if count != 1:
        sys.exit(f"[patch] {rel}: expected one request starting with {prefix}, found {count}")
    write(rel, result)
    print(f"[patch] {rel}: {prefix} traced")


chat_list = "submodules/TelegramCore/Sources/State/FetchChatList.swift"
trace_request(chat_list, "let dialogsRequest = network.request(Api.functions.messages.getDialogs(",
              'sgTraceRpc("messages.getDialogs")')
trace_request(chat_list, "let pinnedRequest = network.request(Api.functions.messages.getPinnedDialogs(",
              'sgTraceRpc("messages.getPinnedDialogs")')

# Badges arrive ~1 s after launch (and every 5 min), after the chat list is laid out; nothing listened to
# sgBadgesDidUpdateNotification, so badges showed only when a row happened to update. The chat list re-lays out
# its rows on it and on a settings change (a fresh ChatListPresentationData instance, like a theme change).
CHATLIST = "submodules/ChatListUI/Sources/Node/ChatListNode.swift"
replace(CHATLIST,
        "    private let viewProcessingQueue = Queue()\n",
        "    private let viewProcessingQueue = Queue()\n"
        "    private var sgRelayoutObservers: [NSObjectProtocol] = [] // StaticGram: badges / settings, see 4w\n")
replace(CHATLIST,
        "        self.chatListDisposable.set(appliedTransition.startStrict())\n",
        "        self.chatListDisposable.set(appliedTransition.startStrict())\n"
        "        \n"
        "        // StaticGram: rows re-lay out when the badges list arrives or StaticGram settings change, see 4w\n"
        "        for sgName in [sgBadgesDidUpdateNotification, sgSettingsDidChangeNotification] {\n"
        "            self.sgRelayoutObservers.append(NotificationCenter.default.addObserver(forName: sgName, object: nil, queue: OperationQueue.main, using: { [weak self] _ in\n"
        "                guard let self else {\n"
        "                    return\n"
        "                }\n"
        "                self.updateState { state in\n"
        "                    var state = state\n"
        "                    let current = state.presentationData\n"
        "                    state.presentationData = ChatListPresentationData(theme: current.theme, fontSize: current.fontSize, strings: current.strings, dateTimeFormat: current.dateTimeFormat, nameSortOrder: current.nameSortOrder, nameDisplayOrder: current.nameDisplayOrder, disableAnimations: current.disableAnimations)\n"
        "                    return state\n"
        "                }\n"
        "            }))\n"
        "        }\n")
replace(CHATLIST,
        "        self.chatListDisposable.dispose()\n",
        "        self.chatListDisposable.dispose()\n"
        "        for sgObserver in self.sgRelayoutObservers {\n"
        "            NotificationCenter.default.removeObserver(sgObserver)\n"
        "        }\n")

# Settings > StaticGram (after Appearance): badges, frames, banners, tag colors, server, diagnostics.
PEERINFO = "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/"
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramSettingsController.swift"),
                path(PEERINFO + "StaticGramSettingsController.swift"))
print("[patch] PeerInfoScreen/Sources/StaticGramSettingsController.swift added")
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramFrameController.swift"), path(PEERINFO + "StaticGramFrameController.swift"))
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramBannerController.swift"), path(PEERINFO + "StaticGramBannerController.swift"))
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramBannerUpload.swift"),
                path("submodules/TelegramCore/Sources/TelegramEngine/Messages/StaticGramBannerUpload.swift"))
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramAppearanceController.swift"), path(PEERINFO + "StaticGramAppearanceController.swift"))
replace(PEERINFO + "PeerInfoScreen.swift",
        "    case stars\n    case ton\n    case wallet\n}\n",
        "    case stars\n    case ton\n    case wallet\n    case staticGram // StaticGram, see 4w\n    case staticGramMoney // StaticGram, see 4za\n}\n")
replace(PEERINFO + "PeerInfoScreenSettingsActions.swift",
        "        case .ton:\n"
        "            if let tonContext = self.controller?.tonContext {\n"
        "                push(self.context.sharedContext.makeStarsTransactionsScreen(context: self.context, starsContext: tonContext))\n"
        "            }\n",
        "        case .ton:\n"
        "            if let tonContext = self.controller?.tonContext {\n"
        "                push(self.context.sharedContext.makeStarsTransactionsScreen(context: self.context, starsContext: tonContext))\n"
        "            }\n"
        "        case .staticGram:\n"
        "            push(staticGramSettingsController(context: self.context))\n"
        "        case .staticGramMoney:\n"
        "            push(staticGramMoneyController(context: self.context))\n")
replace(PEERINFO + "PeerInfoSettingsItems.swift",
        "    items[.advanced]!.append(PeerInfoScreenDisclosureItem(id: 3, text: presentationData.strings.Settings_Appearance, icon: PresentationResourcesSettings.appearance, action: {\n"
        "        interaction.openSettings(.appearance)\n"
        "    }))\n",
        "    items[.advanced]!.append(PeerInfoScreenDisclosureItem(id: 3, text: presentationData.strings.Settings_Appearance, icon: PresentationResourcesSettings.appearance, action: {\n"
        "        interaction.openSettings(.appearance)\n"
        "    }))\n"
        "    // StaticGram, see 4w\n"
        "    items[.advanced]!.append(PeerInfoScreenDisclosureItem(id: 70, text: \"StaticGram\", icon: PresentationResourcesSettings.business, action: {\n"
        "        interaction.openSettings(.staticGram)\n"
        "    }))\n"
        "    items[.advanced]!.append(PeerInfoScreenDisclosureItem(id: 71, text: presentationData.strings.baseLanguageCode.hasPrefix(\"ru\") ? \"Деньги\" : \"Money\", icon: PresentationResourcesSettings.gramEarnings, action: {\n"
        "        interaction.openSettings(.staticGramMoney)\n"
        "    }))\n")

# ---------------------------------------------------------------- 4x. MTProto failures into the diagnostics
# MTRequestMessageService resends a request by itself on 500 (TL_PARSING_ERROR = a reply the client cannot
# parse, without an unknown constructor id when a known one carries a different layout), FLOOD_WAIT,
# CONNECTION_NOT_INITED and more: the caller never sees the error and the request never finishes. A device
# report showed messages.getPinnedDialogs ok and nothing at all for messages.getDialogs. The observer reports
# every error reply with its request to Settings > StaticGram > Diagnostics and passes an unparsable reply on
# so it is kept on disk and can be shared for decoding.
MTRMS = "submodules/MtProtoKit/Sources/MTRequestMessageService.m"
replace("submodules/MtProtoKit/PublicHeaders/MtProtoKit/MTRequestMessageService.h",
        "@interface MTRequestMessageService : NSObject <MTMessageService>\n",
        "// StaticGram: error replies with their request; failedResponse is set for a reply that could not be parsed.\n"
        "void MTSetRpcFailureObserver(void (^observer)(NSString *description, NSData *failedResponse));\n"
        "\n"
        "@interface MTRequestMessageService : NSObject <MTMessageService>\n")
replace(MTRMS,
        "@implementation MTRequestMessageService\n",
        "static void (^MTRpcFailureObserver)(NSString *, NSData *) = nil;\n"
        "\n"
        "void MTSetRpcFailureObserver(void (^observer)(NSString *description, NSData *failedResponse)) {\n"
        "    MTRpcFailureObserver = [observer copy];\n"
        "}\n"
        "\n"
        "@implementation MTRequestMessageService\n")
replace(MTRMS,
        "                    MTRpcError *rpcError = nil;\n",
        "                    MTRpcError *rpcError = nil;\n"
        "                    NSData *sgFailedResponse = nil;\n")
replace(MTRMS,
        "                            rpcResult = request.responseParser(resultData);\n",
        "                            rpcResult = request.responseParser(resultData);\n"
        "                            if (rpcResult == nil) {\n"
        "                                sgFailedResponse = resultData;\n"
        "                            }\n")
replace(MTRMS,
        "                            MTLog(@\"[MTRequestMessageService#%p response for %\" PRId64 \" is error: %d: %@]\", self, request.requestContext.messageId, (int)rpcError.errorCode, rpcError.errorDescription);\n"
        "                        }\n",
        "                            MTLog(@\"[MTRequestMessageService#%p response for %\" PRId64 \" is error: %d: %@]\", self, request.requestContext.messageId, (int)rpcError.errorCode, rpcError.errorDescription);\n"
        "                        }\n"
        "                        if (MTRpcFailureObserver != nil) {\n"
        "                            MTRpcFailureObserver([NSString stringWithFormat:@\"%@ -> %d %@\", request.metadata, (int)rpcError.errorCode, rpcError.errorDescription], sgFailedResponse);\n"
        "                        }\n")
replace("submodules/TelegramCore/Sources/Utils/Log.swift",
        "public func registerLoggingFunctions() {\n",
        "public func registerLoggingFunctions() {\n"
        "    sgInstallRpcFailureObserver() // StaticGram, see 4x\n")

# ---------------------------------------------------------------- 4y. "Updating..." that never ends
# Chats load, sending works, the title stays "Updating...". It is either MTProto (updating the connection
# context / performing service tasks) or the account state sync: getDifference repeated (a slice that never
# ends), failing, or getChannelDifference never final. Each reply is described in the diagnostics (kind,
# counts, pts) and MTProto status transitions are noted, so the report says which one.
state = "submodules/TelegramCore/Sources/State/"
trace_request(state + "Sync/DifferencePolicy.swift", "let request = network.request(Api.functions.updates.getDifference(",
              'sgTraceRpcDescribing("updates.getDifference", sgDescribeDifference)')
trace_request(state + "AccountStateManager.swift", "let appliedState = network.request(Api.functions.updates.getState(",
              r'sgTraceRpcDescribing("updates.getState", { state in "pts \(sgStatePts(state))" })')
trace_request(state + "Sync/ChannelPolling.swift", "return (network.request(Api.functions.updates.getChannelDifference(",
              'sgTraceRpcDescribing("updates.getChannelDifference", sgDescribeChannelDifference)')
trace_request(state + "Core/SyncCoreChannelExecutors.swift", "return network.request(Api.functions.updates.getChannelDifference(",
              'sgTraceRpcDescribing("updates.getChannelDifference", sgDescribeChannelDifference)')

replace("submodules/TelegramCore/Sources/Network/MtProtoKitEngine.swift",
        "                connectionStatusDelegate.action = { [weak delegate] info in\n",
        "                connectionStatusDelegate.action = { [weak delegate] info in\n"
        "                sgDiagNoteConnection(connected: info.flags.contains(.Connected), updatingContext: info.flags.contains(.UpdatingConnectionContext), serviceTasks: info.flags.contains(.PerformingServiceTasks)) // StaticGram, see 4y\n")

# ---------------------------------------------------------------- 4z. 13.x keychain groups on sideloaded builds
# PasscodeCore (13.x) keeps the app passcode record and the wallet's secret envelopes in the keychain group
# "group.<bundle id>"; AccountManager opens the accounts database through it at launch. Sideloading can rename
# or drop the App Group (see 3.), then every such item fails with errSecMissingEntitlement. Not entitled ->
# the app's own default keychain group (assets/StaticGramKeychainGroup.swift).
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramKeychainGroup.swift"),
                path("submodules/PasscodeCore/Sources/StaticGramKeychainGroup.swift"))
replace("submodules/PasscodeCore/Sources/Passcode.swift",
        "        query[kSecAttrAccessGroup as String] = try account.hasPrefix(\"biometric.\") ? self.environment.privateAccessGroup() : self.environment.sharedAccessGroup()\n",
        "        let sgGroup = try account.hasPrefix(\"biometric.\") ? self.environment.privateAccessGroup() : self.environment.sharedAccessGroup()\n"
        "        // StaticGram: no App Group entitlement (sideloaded) -> the app's default keychain group, see 4z\n"
        "        if sgKeychainAccessGroupUsable(sgGroup) {\n"
        "            query[kSecAttrAccessGroup as String] = sgGroup\n"
        "        }\n")
print("[patch] PasscodeCore/StaticGramKeychainGroup.swift added")

# ---------------------------------------------------------------- 4za. Money (Android SGMoneyActivity)
# Custodial GRAM + Stars on the StaticGram server: balances, send to a user / GRAM to an address, money privacy.
# Private TL (gramwallet.*, sgcard.*) in TelegramApi, Signals in TelegramCore, Settings > Money in PeerInfoScreen.
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramMoneyApi.swift"),
                path("submodules/TelegramApi/Sources/StaticGramMoneyApi.swift"))
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramMoney.swift"),
                path("submodules/TelegramCore/Sources/StaticGramMoney.swift"))
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramMoneyController.swift"),
                path(PEERINFO + "StaticGramMoneyController.swift"))
replace("submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/BUILD",
        "        \"//submodules/AccountContext\",\n",
        "        \"//submodules/AccountContext\",\n        \"//submodules/PromptUI\", # StaticGram, see 4za\n")
print("[patch] Money: TelegramApi/StaticGramMoneyApi.swift, TelegramCore/StaticGramMoney.swift, PeerInfoScreen/StaticGramMoneyController.swift added")

# ---------------------------------------------------------------- Member tag editing and foreground updates
MEMBERS = "submodules/TelegramUI/Components/PeerInfo/PeerInfoPanes/Sources/Panes/"
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramTagColorPicker.swift"), path(MEMBERS + "StaticGramTagColorPicker.swift"))
replace(MEMBERS + "PeerInfoMembersPane.swift",
        "                var options: [ItemListPeerItemRevealOption] = []\n",
        "                if case let .channel(channel) = enclosingPeer, let color = sgMemberTagColor(account: context.account, channel: channel, userId: member.id) {\n"
        "                    labelColor = UIColor(rgb: color)\n"
        "                }\n"
        "                var options: [ItemListPeerItemRevealOption] = []\n"
        "                if actions.contains(.editRank), case let .channel(channel) = enclosingPeer, case .group = channel.info {\n"
        "                    let ru = presentationData.strings.baseLanguageCode.hasPrefix(\"ru\")\n"
        "                    options.append(ItemListPeerItemRevealOption(type: .neutral, title: ru ? \"Цвет тега\" : \"Tag Color\", action: {\n"
        "                        sgPresentMemberTagColorPicker(context: context, channel: channel, member: member)\n"
        "                    }))\n"
        "                }\n")
replace(PEERINFO + "PeerInfoScreenOpenMember.swift",
        "        if actions.contains(.editRank) {\n",
        "        if actions.contains(.editRank), case let .channel(channel) = enclosingPeer, case .group = channel.info {\n"
        "            let ru = self.presentationData.strings.baseLanguageCode.hasPrefix(\"ru\")\n"
        "            items.append(.action(ContextMenuActionItem(text: ru ? \"Цвет тега\" : \"Tag Color\", icon: { theme in generateTintedImage(image: UIImage(bundleImageName: \"Chat/Context Menu/Tag\"), color: theme.contextMenu.primaryColor) }, action: { [weak self] c, _ in\n"
        "                c?.dismiss {\n"
        "                    guard let self else { return }\n"
        "                    sgPresentMemberTagColorPicker(context: self.context, channel: channel, member: member)\n"
        "                }\n"
        "            })))\n"
        "        }\n"
        "        if actions.contains(.editRank) {\n")
members_pane = MEMBERS + "PeerInfoMembersPane.swift"
replace(members_pane, "case member(theme: PresentationTheme, index: Int, member: PeerInfoMember)",
        "case member(theme: PresentationTheme, index: Int, member: PeerInfoMember, tagColor: UInt32?)")
for old, new in (
    (".member(_, _, member)", ".member(_, _, member, _)"),
    (".member(lhsTheme, lhsIndex, lhsMember)", ".member(lhsTheme, lhsIndex, lhsMember, lhsColor)"),
    (".member(rhsTheme, rhsIndex, rhsMember)", ".member(rhsTheme, rhsIndex, rhsMember, rhsColor)"),
    ("lhsMember == rhsMember", "lhsMember == rhsMember, lhsColor == rhsColor"),
    (".member(_, lhsIndex, _)", ".member(_, lhsIndex, _, _)"),
    (".member(_, rhsIndex, _)", ".member(_, rhsIndex, _, _)"),
):
    replace(members_pane, old, new, count=2 if old == ".member(_, _, member)" else 1)
replace(members_pane,
        "            case let .member(_, _, member, _):\n                var labelColor",
        "            case let .member(_, _, member, tagColor):\n                var labelColor")
replace(members_pane,
        "                if case let .channel(channel) = enclosingPeer, let color = sgMemberTagColor(account: context.account, channel: channel, userId: member.id) {\n",
        "                if let color = tagColor {\n")
replace(members_pane,
        "        self.disposable = (combineLatest(queue: .mainQueue(),\n",
        "        let tagUpdates = Signal<Void, NoError> { subscriber in\n"
        "            let center = NotificationCenter.default\n"
        "            let observers = [sgMemberTagColorsDidUpdateNotification, sgSettingsDidChangeNotification].map { name in\n"
        "                center.addObserver(forName: name, object: nil, queue: .main) { _ in subscriber.putNext(()) }\n"
        "            }\n"
        "            subscriber.putNext(())\n"
        "            return ActionDisposable { observers.forEach { center.removeObserver($0) } }\n"
        "        }\n"
        "        self.disposable = (combineLatest(queue: .mainQueue(),\n")
replace(members_pane,
        "            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))\n",
        "            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)),\n"
        "            tagUpdates\n")
replace(members_pane,
        "startStrict(next: { [weak self] state, presentationData, enclosingPeer in",
        "startStrict(next: { [weak self] state, presentationData, enclosingPeer, _ in")
replace(members_pane,
        "            entries.append(.member(theme: presentationData.theme, index: entries.count, member: member))\n",
        "            let tagColor: UInt32?\n"
        "            if case let .channel(channel) = enclosingPeer, member.rank != nil {\n"
        "                tagColor = sgMemberTagColor(account: self.context.account, channel: channel, userId: member.id)\n"
        "            } else {\n"
        "                tagColor = nil\n"
        "            }\n"
        "            entries.append(.member(theme: presentationData.theme, index: entries.count, member: member, tagColor: tagColor))\n")
application_context = "submodules/TelegramUI/Sources/ApplicationContext.swift"
replace(application_context,
        "        self.appUpdateInfoDisposable.set((context.account.stateManager.appUpdateInfo\n",
        "        self.appUpdateInfoDisposable.set((sgPeriodicAppUpdates(account: context.account, foreground: context.sharedContext.applicationBindings.applicationInForeground)\n")
replace(application_context,
        "        self.permissionsDisposable.dispose()\n",
        "        self.appUpdateInfoDisposable.dispose()\n"
        "        self.permissionsDisposable.dispose()\n")

# ---------------------------------------------------------------- Profile badge rendering and editor
PANE_ROOT = "submodules/TelegramUI/Components/PeerInfo/PeerInfoPanes/"
PROFILE_ROOT = "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/"
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramBadgeController.swift"),
                path(MEMBERS + "StaticGramBadgeController.swift"))
replace(PANE_ROOT + "BUILD",
        '        "//submodules/ComponentFlow",\n',
        '        "//submodules/ComponentFlow",\n'
        '        "//submodules/TelegramUI/Components/EmojiStatusComponent",\n'
        '        "//submodules/TelegramUI/Components/EmojiStatusSelectionComponent",\n'
        '        "//submodules/TelegramUI/Components/EntityKeyboard",\n')
v1_header = PEERINFO + "PeerInfoHeaderNode.swift"
replace(v1_header, "import TelegramCore\n", "import TelegramCore\nimport PeerInfoPanes\n")
replace(v1_header,
        "        var credibilityIcon: CredibilityIcon = .none\n",
        "        var sgBadgePeerId: EnginePeer.Id?\n"
        "        var credibilityIcon: CredibilityIcon = .none\n")
replace(v1_header,
        "                credibilityIcon = .emojiStatus(PeerEmojiStatus(content: .emoji(fileId: sgBadgeId), expirationDate: nil))\n",
        "                sgBadgePeerId = peer.id\n"
        "                credibilityIcon = .emojiStatus(PeerEmojiStatus(content: .emoji(fileId: sgBadgeId), expirationDate: nil))\n")
replace(v1_header,
        "                        if case .premium = strongSelf.currentCredibilityIcon {\n",
        "                        if let peerId = sgBadgePeerId {\n"
        "                            sgOpenBadge(context: strongSelf.context, peerId: peerId)\n"
        "                        } else if case .premium = strongSelf.currentCredibilityIcon {\n", count=2)

v2_header = PROFILE_ROOT + "ProfileHeaderView.swift"
replace(v2_header, "import PeerInfoPaneNode\n", "import PeerInfoPaneNode\nimport PeerInfoPanes\n")
replace(v2_header,
        "    private let verificationMark = ComponentView<Empty>()\n",
        "    private let verificationMark = ComponentView<Empty>()\n"
        "    private let sgBadge = ComponentView<Empty>()\n")
replace(v2_header,
        "[self.verificationMark.view, self.statusMark.view, self.badge.view]",
        "[self.verificationMark.view, self.statusMark.view, self.badge.view, self.sgBadge.view]", count=2)
replace(v2_header,
        "static func markRooms(_ snapshot: ProfileSnapshot) ->",
        "static func markRooms(_ snapshot: ProfileSnapshot, showsSGBadge: Bool = false) ->")
replace(v2_header,
        "        return (left, right)\n",
        "        if showsSGBadge {\n"
        "            right += (right > 0.0 ? 4.0 : ProfileHeaderView.badgeGap) + ProfileHeaderView.emojiStatusBadgeSize\n"
        "        }\n"
        "        return (left, right)\n")
replace(v2_header,
        "static func nameLines(snapshot: ProfileSnapshot, maxWidth: CGFloat) ->",
        "static func nameLines(snapshot: ProfileSnapshot, maxWidth: CGFloat, showsSGBadge: Bool) ->")
replace(v2_header,
        "        let rooms = ProfileHeaderView.markRooms(snapshot)\n        let badgeRoom",
        "        let rooms = ProfileHeaderView.markRooms(snapshot, showsSGBadge: showsSGBadge)\n        let badgeRoom")
replace(v2_header,
        "        let rooms = ProfileHeaderView.markRooms(snapshot)\n",
        "        let sgFileId = peer.flatMap { sgBadgeFileId($0.id) }\n"
        "        let rooms = ProfileHeaderView.markRooms(snapshot, showsSGBadge: sgFileId != nil)\n")
replace(v2_header,
        "                transition.setFrame(view: badgeView, frame: badgeFrame)\n",
        "                transition.setFrame(view: badgeView, frame: badgeFrame)\n"
        "                credibilityMinX = badgeFrame.maxX + 4.0\n")
with open(os.path.join(PATCHES, "assets/profile_v2_badge.fragment")) as source:
    badge_header_fragment = source.read()
replace(v2_header,
        "        // Status, shifted right of the band centre",
        badge_header_fragment + "        // Status, shifted right of the band centre")
replace(PROFILE_ROOT + "PageCore/ProfilePageCore+Layout.swift",
        "ProfileHeaderView.nameLines(snapshot: snapshot, maxWidth: profileHeaderLayout(input).nameMaxWidth)",
        "ProfileHeaderView.nameLines(snapshot: snapshot, maxWidth: profileHeaderLayout(input).nameMaxWidth, showsSGBadge: page.headerPeer.flatMap { sgBadgeFileId($0.id) } != nil)")
replace(PROFILE_ROOT + "ProfileScreen.swift",
        "        actionEnvironment.controller = self\n",
        "        actionEnvironment.controller = self\n"
        "        NotificationCenter.default.addObserver(self, selector: #selector(self.sgAppearanceChanged), name: sgBadgesDidUpdateNotification, object: nil)\n"
        "        NotificationCenter.default.addObserver(self, selector: #selector(self.sgAppearanceChanged), name: sgSettingsDidChangeNotification, object: nil)\n")
replace(PROFILE_ROOT + "ProfileScreen.swift",
        "    func relayoutPage() {\n",
        "    @objc private func sgAppearanceChanged() {\n"
        "        self.relayoutPage()\n"
        "    }\n\n"
        "    func relayoutPage() {\n")

# ---------------------------------------------------------------- Profile gift tile sizes
VISUAL_PANE = "submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/"
for name, destination in (
    ("StaticGramGiftTilesApi.swift", "submodules/TelegramApi/Sources/"),
    ("StaticGramGiftTiles.swift", "submodules/TelegramCore/Sources/"),
    ("StaticGramGiftTileEditor.swift", VISUAL_PANE),
):
    shutil.copyfile(os.path.join(PATCHES, "assets", name), path(destination + name))

gifts_list = VISUAL_PANE + "GiftsListView.swift"
replace(gifts_list, "import DustEffect\n", "import DustEffect\nimport PresentationDataUtils\n")
replace(gifts_list,
        "    private var dataDisposable: Disposable?\n",
        "    private var dataDisposable: Disposable?\n"
        "    private let sgTileDisposable = MetaDisposable()\n"
        "    private var sgTileSizes: [StarGiftReference: SGGiftTileSize] = [:]\n"
        "    private var sgSavingTile = false\n"
        "    private(set) var sgTileSizesReady = false\n")
replace(gifts_list,
        "        self.dataDisposable = combineLatest(\n",
        "        if !canSelect {\n"
        "            self.sgTileDisposable.set((sgGetGiftTileSizes(account: context.account, peerId: peerId)\n"
        "            |> deliverOnMainQueue).start(next: { [weak self] sizes in\n"
        "                guard let self else { return }\n"
        "                self.sgTileSizes = sizes\n"
        "                self.sgTileSizesReady = true\n"
        "                let _ = self.updateScrolling(transition: .immediate)\n"
        "                self.onContentUpdated()\n"
        "            }))\n"
        "        }\n"
        "        self.dataDisposable = combineLatest(\n")
replace(gifts_list, "        self.dataDisposable?.dispose()\n", "        self.dataDisposable?.dispose()\n        self.sgTileDisposable.dispose()\n")
with open(os.path.join(PATCHES, "assets/profile_gift_tile_methods.fragment")) as source:
    gift_tile_methods = source.read()
replace(gifts_list, "    func item(at point: CGPoint)", gift_tile_methods + "    func item(at point: CGPoint)")
replace(gifts_list,
        "        let itemsInRow = max(1, min(starsProducts.count, defaultItemsInRow))\n",
        "        let usesSizedTiles = !self.isReordering && starsProducts.contains { product in\n"
        "            guard let reference = product.reference else { return false }\n"
        "            return (self.sgTileSize(reference) ?? .regular) != .regular\n"
        "        }\n"
        "        let itemsInRow = usesSizedTiles ? defaultItemsInRow : max(1, min(starsProducts.count, defaultItemsInRow))\n")
replace(gifts_list,
        "        var itemFrame = CGRect(origin: CGPoint(x: itemsSideInset, y: topInset), size: starsOptionSize)\n",
        "        var occupied: [Int: Int] = [:]\n"
        "        var row = 0\n"
        "        var column = 0\n"
        "        var bottom = topInset - optionSpacing\n")
replace(gifts_list,
        "        for product in starsProducts {\n            var isVisible = false\n",
        "        for product in starsProducts {\n"
        "            let tile: SGGiftTileSize = usesSizedTiles ? product.reference.flatMap { self.sgTileSize($0) } ?? .regular : .regular\n"
        "            let width = min(itemsInRow, Int(tile.width))\n"
        "            let height = Int(tile.height)\n"
        "            let tileMask = (1 << width) - 1\n"
        "            while true {\n"
        "                if column + width > itemsInRow {\n"
        "                    occupied.removeValue(forKey: row)\n"
        "                    row += 1\n"
        "                    column = 0\n"
        "                }\n"
        "                let mask = tileMask << column\n"
        "                if (row ..< row + height).allSatisfy({ (occupied[$0, default: 0] & mask) == 0 }) {\n"
        "                    for coveredRow in row ..< row + height {\n"
        "                        occupied[coveredRow, default: 0] |= mask\n"
        "                    }\n"
        "                    break\n"
        "                }\n"
        "                column += 1\n"
        "            }\n"
        "            let itemSize = CGSize(width: CGFloat(width) * (starsOptionSize.width + optionSpacing) - optionSpacing, height: CGFloat(height) * (starsOptionSize.height + optionSpacing) - optionSpacing)\n"
        "            let itemFrame = CGRect(x: itemsSideInset + CGFloat(column) * (starsOptionSize.width + optionSpacing), y: topInset + CGFloat(row) * (starsOptionSize.height + optionSpacing), width: itemSize.width, height: itemSize.height)\n"
        "            bottom = max(bottom, itemFrame.maxY)\n"
        "            column += width\n"
        "            var isVisible = false\n")
replace(gifts_list, "                    containerSize: starsOptionSize\n", "                    containerSize: itemSize\n")
replace(gifts_list,
        "            itemFrame.origin.x += itemFrame.width + optionSpacing\n"
        "            if itemFrame.maxX > params.size.width {\n"
        "                itemFrame.origin.x = itemsSideInset\n"
        "                itemFrame.origin.y += starsOptionSize.height + optionSpacing\n"
        "            }\n", "")
replace(gifts_list,
        "        var contentHeight = ceil(CGFloat(starsProducts.count) / CGFloat(defaultItemsInRow)) * (starsOptionSize.height + optionSpacing) - optionSpacing + topInset + 16.0\n",
        "        var contentHeight = bottom + 16.0\n")
replace(VISUAL_PANE + "PeerInfoGiftsPaneNode.swift",
        "        var items: [ContextMenuItem] = []\n"
        "        if canManage {\n"
        "            items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Context_AddToCollection,",
        "        var items: [ContextMenuItem] = []\n"
        "        if canManage, case .all = self.currentCollection, let reference = gift.reference, self.giftsListView.sgTileSizesReady {\n"
        "            let ru = strings.baseLanguageCode.hasPrefix(\"ru\")\n"
        "            items.append(.action(ContextMenuActionItem(text: ru ? \"Размер подарка\" : \"Gift Size\", icon: { theme in\n"
        "                UIImage(systemName: \"arrow.up.left.and.arrow.down.right\")?.withTintColor(theme.contextMenu.primaryColor, renderingMode: .alwaysOriginal)\n"
        "            }, action: { [weak self, weak view] _, dismiss in\n"
        "                let preview = view?.snapshotView(afterScreenUpdates: false) ?? UIView()\n"
        "                dismiss(.default)\n"
        "                Queue.mainQueue().after(0.35) { [weak self] in\n"
        "                    self?.giftsListView.sgEditTile(reference: reference, preview: preview)\n"
        "                }\n"
        "            })))\n"
        "        }\n"
        "        if canManage {\n"
        "            items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Context_AddToCollection,")

# ---------------------------------------------------------------- Profile v2 banner
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramProfileBannerView.swift"),
                path(PROFILE_ROOT + "StaticGramProfileBannerView.swift"))
replace(v2_header, "    private let sgBadge = ComponentView<Empty>()\n",
        "    private let sgBadge = ComponentView<Empty>()\n"
        "    private var sgBannerView: SGProfileBannerView?\n")
replace(v2_header, "    func updateAvatarUpload(image:",
        "    func sgUpdateBanner(_ banner: SGProfileBanner?, height: CGFloat, width: CGFloat, tint: UIColor) {\n"
        "        guard let banner else {\n"
        "            self.backgroundColor = nil\n"
        "            self.sgBannerView?.setBanner(nil)\n"
        "            self.sgBannerView?.removeFromSuperview()\n"
        "            self.sgBannerView = nil\n"
        "            return\n"
        "        }\n"
        "        self.backgroundColor = UIColor(white: 0.12, alpha: 1.0)\n"
        "        let view = self.sgBannerView ?? SGProfileBannerView(frame: .zero)\n"
        "        if view.superview == nil {\n"
        "            self.insertSubview(view, at: 0)\n"
        "            self.sgBannerView = view\n"
        "        }\n"
        "        let size = CGSize(width: width, height: height)\n"
        "        view.frame = CGRect(origin: .zero, size: size)\n"
        "        view.setTint(tint)\n"
        "        view.setBanner(banner)\n"
        "        view.update(size: size, trackHeight: true)\n"
        "    }\n\n"
        "    func updateAvatarUpload(image:")
v2_layout = PROFILE_ROOT + "PageCore/ProfilePageCore+Layout.swift"
replace(v2_layout,
        "        var pills = ProfileHeaderView.Pills()\n",
        "        let sgBanner = self.isPhotoExpanded || self.isOverPhoto ? nil : page.headerPeer.flatMap { sgProfileBanner($0.id) }\n"
        "        if sgBanner != nil {\n"
        "            colors.name = .white\n"
        "            colors.status = UIColor(white: 1.0, alpha: 0.88)\n"
        "            colors.premiumBadge = .white\n"
        "            colors.pillText = .white\n"
        "        }\n"
        "        var pills = ProfileHeaderView.Pills()\n")
replace(v2_layout, "        self.applyAvatarUpload()\n",
        "        self.headerView.sgUpdateBanner(sgBanner, height: layout.contentBottom, width: availableSize.width, tint: theme.list.blocksBackgroundColor)\n"
        "        self.applyAvatarUpload()\n")

# ---------------------------------------------------------------- Wallet card RPCs
for name, destination in (
    ("StaticGramCardsApi.swift", "submodules/TelegramApi/Sources/"),
    ("StaticGramCards.swift", "submodules/TelegramCore/Sources/"),
):
    shutil.copyfile(os.path.join(PATCHES, "assets", name), path(destination + name))

shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramCardsController.swift"),
                path(MEMBERS + "StaticGramCardsController.swift"))
v2_profile = PROFILE_ROOT + "ProfileScreen.swift"
replace(v2_profile, "    private var dataDisposable: Disposable?\n",
        "    private var dataDisposable: Disposable?\n"
        "    private var sgCardDisposable: Disposable?\n"
        "    private(set) var sgCards: SGWalletCards?\n")
replace(v2_profile, "        actionEnvironment.controller = self\n",
        "        actionEnvironment.controller = self\n"
        "        if peerId.namespace == Namespaces.Peer.CloudUser {\n"
        "            self.sgCardDisposable = (sgGetWalletCards(account: context.account, peerId: peerId)\n"
        "            |> deliverOnMainQueue).start(next: { [weak self] cards in\n"
        "                self?.sgCards = cards\n"
        "                self?.relayoutPage()\n"
        "            })\n"
        "        }\n")
replace(v2_profile, "    deinit {\n", "    deinit {\n        self.sgCardDisposable?.dispose()\n")
replace(v2_header, "    static func balanceContent(title:",
        "    static func sgCardsContent(_ cards: SGWalletCards, color: UIColor) -> ProfileHeaderPillView.Content {\n"
        "        let amounts = cards.cards.sorted(by: { $0.kind.rawValue < $1.kind.rawValue }).map { card in\n"
        "            return card.kind == .gram ? \"\\(sgFormatGram(card.balance)) GRAM\" : \"\\(card.balance) ★\"\n"
        "        }\n"
        "        let title = NSAttributedString(string: amounts.joined(separator: \"  ·  \"), attributes: [.font: Font.semibold(12), .foregroundColor: color])\n"
        "        return ProfileHeaderPillView.Content(items: [.text(title)], spacing: 4)\n"
        "    }\n\n"
        "    static func balanceContent(title:")
replace(v2_layout, "        if profileShowsWalletBalance(balanceNano:",
        "        let sgCards = snapshot.isMediaOnly ? nil : (self.controller as? ProfileScreen)?.sgCards.flatMap { $0.cards.isEmpty ? nil : $0 }\n"
        "        if let sgCards {\n"
        "            input.balancePillSize = ProfileHeaderPillView.measure(ProfileHeaderView.sgCardsContent(sgCards, color: .white), style: ProfileHeaderPillView.balanceStyle)\n"
        "        } else if profileShowsWalletBalance(balanceNano:")
replace(v2_layout,
        "        let balance = balanceAmount.map { amount in\n",
        "        let balance: (content: ProfileHeaderPillView.Content, accessibilityLabel: String)?\n"
        "        if let sgCards {\n"
        "            let title = strings.baseLanguageCode.hasPrefix(\"ru\") ? \"Карточки балансов\" : \"Balance Cards\"\n"
        "            balance = (ProfileHeaderView.sgCardsContent(sgCards, color: colors.pillText), title)\n"
        "        } else {\n"
        "            balance = balanceAmount.map { amount in\n")
replace(v2_layout,
        "        self.restColors = (colors.name, colors.status,",
        "        }\n\n        self.restColors = (colors.name, colors.status,")
v2_music = PROFILE_ROOT + "PageCore/ProfilePageCore+Music.swift"
replace(v2_music, "import ProfileMusicAnalysis\n", "import ProfileMusicAnalysis\nimport PeerInfoPanes\n")
replace(v2_music,
        "                self.controller?.pageCoreRoute(.openWallet, source: .row(\"balance\", view))\n",
        "                if let controller = self.controller as? ProfileScreen, let context = self.context, let cards = controller.sgCards, !cards.cards.isEmpty {\n"
        "                    sgOpenWalletCards(context: context, peerId: controller.peerId)\n"
        "                } else {\n"
        "                    self.controller?.pageCoreRoute(.openWallet, source: .row(\"balance\", view))\n"
        "                }\n")

# ---------------------------------------------------------------- .ton domains and Stars transfer service receipts
for name, destination in (
    ("StaticGramDomainsApi.swift", "submodules/TelegramApi/Sources/"),
    ("StaticGramDomains.swift", "submodules/TelegramCore/Sources/"),
    ("StaticGramDomainsController.swift", PEERINFO),
    ("StaticGramCollectiblesController.swift", PEERINFO),
):
    shutil.copyfile(os.path.join(PATCHES, "assets", name), path(destination + name))

replace("submodules/TelegramApi/swift_scheme.tl",
        "messageActionGramTransfer#34f87469",
        "messageActionSgStarsTransfer#ff0e4d1d flags:# outgoing:flags.1?true stars:long transaction_id:string comment:flags.0?string = MessageAction;\n"
        "messageActionGramTransfer#34f87469")
replace("submodules/TelegramCore/Sources/ApiUtils/StoreMessage_Telegram.swift",
        "                case .messageActionStarGiftOnchainOffer:\n",
        "                case .messageActionSgStarsTransfer:\n"
        "                    // The receipt has no peer IDs beyond the service message itself.\n"
        "                    break\n"
        "                case .messageActionStarGiftOnchainOffer:\n")
replace("submodules/TelegramCore/Sources/ApiUtils/TelegramMediaAction.swift",
        "    case let .messageActionGramTransfer(messageActionGramTransferData):\n",
        "    case let .messageActionSgStarsTransfer(data):\n"
        "        let direction = (data.flags & (1 << 1)) == 0 ? \"+\" : \"−\"\n"
        "        var lines = [\"\\(direction)\\(data.stars) ★\"]\n"
        "        if let comment = data.comment, !comment.isEmpty {\n"
        "            lines.append(comment)\n"
        "        }\n"
        "        if !data.transactionId.isEmpty {\n"
        "            lines.append(\"#\\(data.transactionId)\")\n"
        "        }\n"
        "        let receipt = SGStarsTransferReceipt(amount: data.stars, outgoing: (data.flags & (1 << 1)) != 0, transactionId: data.transactionId, comment: data.comment)\n"
        "        return TelegramMediaAction(action: .customText(text: lines.joined(separator: \"\\n\"), entities: [], additionalAttributes: .init(attributes: [], sgStarsReceipt: receipt)))\n"
        "    case let .messageActionGramTransfer(messageActionGramTransferData):\n")

# ---------------------------------------------------------------- StaticGram entries in Settings v2
settings_v2_actions = PROFILE_ROOT + "Settings/SettingsActions.swift"
replace(settings_v2_actions, "import SettingsModel\n",
        "import SettingsModel\n"
        "import func PeerInfoScreen.staticGramSettingsController\n"
        "import func PeerInfoScreen.staticGramMoneyController\n")
replace(settings_v2_actions, "    case appearance\n",
        "    case appearance\n    case staticGram\n    case staticGramMoney\n")
replace(settings_v2_actions,
        "        case .appearance:\n            self.trimPush(themeSettingsController(context: context))\n",
        "        case .appearance:\n            self.trimPush(themeSettingsController(context: context))\n"
        "        case .staticGram:\n            self.trimPush(staticGramSettingsController(context: context))\n"
        "        case .staticGramMoney:\n            self.trimPush(staticGramMoneyController(context: context))\n")
replace(PROFILE_ROOT + "Settings/SettingsRowViews.swift",
        "                    cardRows.append(disclosure(\"appearance\", icon: PresentationResourcesSettings.appearance, title: strings.Settings_Appearance, destination: .appearance))\n",
        "                    cardRows.append(disclosure(\"appearance\", icon: PresentationResourcesSettings.appearance, title: strings.Settings_Appearance, destination: .appearance))\n"
        "                    cardRows.append(disclosure(\"staticGram\", icon: PresentationResourcesSettings.business, title: \"StaticGram\", destination: .staticGram))\n"
        "                    cardRows.append(disclosure(\"staticGramMoney\", icon: PresentationResourcesSettings.gramEarnings, title: strings.baseLanguageCode.hasPrefix(\"ru\") ? \"Деньги\" : \"Money\", destination: .staticGramMoney))\n")
replace(PROFILE_ROOT.removesuffix("Sources/") + "BUILD",
        '        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoPanes",\n',
        '        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoPanes",\n'
        '        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen",\n')

# ---------------------------------------------------------------- Profile v2 avatar frame
replace(v2_header, "    private var storyRingScale: CGFloat = 1.0\n",
        "    private var storyRingScale: CGFloat = 1.0\n"
        "    private var sgFrameSelection: SGAvatarFrame?\n"
        "    private var sgFrameOverlay: SGAvatarFrameOverlay?\n")
replace(v2_header, "        self.rest.avatarFrame = layout.avatarFrame\n",
        "        self.rest.avatarFrame = layout.avatarFrame\n"
        "        self.sgFrameSelection = ProfileHeaderView.avatarOverride(snapshot) == nil && snapshot.group?.topic == nil ? peer.flatMap { sgAvatarFrame($0.id) } : nil\n")
replace(v2_header, "        guard let ring, avatarSide > 0.0 else {\n            self.storyRingScale = 1.0\n",
        "        guard let ring, avatarSide > 0.0 else {\n"
        "            self.storyRingScale = 1.0\n"
        "            if avatarSide > 0.0, let selection = self.sgFrameSelection {\n"
        "                let overlay = self.sgFrameOverlay ?? SGAvatarFrameOverlay(frame: .zero)\n"
        "                if overlay.superview == nil {\n"
        "                    self.avatarContainer.addSubview(overlay)\n"
        "                    self.sgFrameOverlay = overlay\n"
        "                }\n"
        "                overlay.transform = .identity\n"
        "                self.storyRingScale = overlay.setSelection(selection, avatarSide: avatarSide)\n"
        "            } else {\n"
        "                self.sgFrameOverlay?.removeFromSuperview()\n"
        "                self.sgFrameOverlay = nil\n"
        "            }\n")
replace(v2_header, "        let side = ProfileStoryRingMetrics.indicatorSide(avatarSide: avatarSide)\n",
        "        self.sgFrameOverlay?.removeFromSuperview()\n"
        "        self.sgFrameOverlay = nil\n"
        "        let side = ProfileStoryRingMetrics.indicatorSide(avatarSide: avatarSide)\n")
replace(v2_header, "        if let ringView = self.storyRingView?.view {\n            writer.center(ringView, CGPoint(x: radius, y: radius))\n",
        "        if let overlay = self.sgFrameOverlay {\n"
        "            writer.center(overlay, CGPoint(x: radius, y: radius))\n"
        "            writer.transform(overlay, avatarTransform)\n"
        "        }\n"
        "        if let ringView = self.storyRingView?.view {\n            writer.center(ringView, CGPoint(x: radius, y: radius))\n")

# ---------------------------------------------------------------- Native Stars receipt from a service message
actions = "submodules/TelegramCore/Sources/SyncCore/SyncCore_TelegramMediaAction.swift"
replace(actions, "public enum TelegramMediaActionType: PostboxCoding, Equatable {\n",
        "public struct SGStarsTransferReceipt: Equatable {\n"
        "    public let amount: Int64\n"
        "    public let outgoing: Bool\n"
        "    public let transactionId: String\n"
        "    public let comment: String?\n"
        "}\n\n"
        "public enum TelegramMediaActionType: PostboxCoding, Equatable {\n")
replace(actions,
        "        public init(attributes: [(NSRange, NSAttributedString.Key, Any)]) {\n"
        "            self.attributes = attributes\n"
        "        }\n"
        "        \n"
        "        public static func ==(lhs: CustomTextAttributes, rhs: CustomTextAttributes) -> Bool {\n"
        "            return true\n",
        "        public var sgStarsReceipt: SGStarsTransferReceipt?\n"
        "        public init(attributes: [(NSRange, NSAttributedString.Key, Any)], sgStarsReceipt: SGStarsTransferReceipt? = nil) {\n"
        "            self.attributes = attributes\n"
        "            self.sgStarsReceipt = sgStarsReceipt\n"
        "        }\n"
        "        \n"
        "        public static func ==(lhs: CustomTextAttributes, rhs: CustomTextAttributes) -> Bool {\n"
        "            return lhs.sgStarsReceipt == rhs.sgStarsReceipt\n")
replace(actions,
        '            self = .customText(text: decoder.decodeStringForKey("text", orElse: ""), entities: decoder.decodeObjectArrayWithDecoderForKey("ent"), additionalAttributes: nil)\n',
        '            let attributes: CustomTextAttributes?\n'
        '            if let amount = decoder.decodeOptionalInt64ForKey("sgStarsReceiptAmount") {\n'
        '                let receipt = SGStarsTransferReceipt(amount: amount, outgoing: decoder.decodeBoolForKey("sgStarsReceiptOutgoing", orElse: false), transactionId: decoder.decodeStringForKey("sgStarsReceiptId", orElse: ""), comment: decoder.decodeOptionalStringForKey("sgStarsReceiptComment"))\n'
        '                attributes = CustomTextAttributes(attributes: [], sgStarsReceipt: receipt)\n'
        '            } else {\n'
        '                attributes = nil\n'
        '            }\n'
        '            self = .customText(text: decoder.decodeStringForKey("text", orElse: ""), entities: decoder.decodeObjectArrayWithDecoderForKey("ent"), additionalAttributes: attributes)\n')
replace(actions,
        '        case let .customText(text, entities, _):\n'
        '            encoder.encodeInt32(16, forKey: "_rawValue")\n'
        '            encoder.encodeString(text, forKey: "text")\n'
        '            encoder.encodeObjectArray(entities, forKey: "ent")\n',
        '        case let .customText(text, entities, attributes):\n'
        '            encoder.encodeInt32(16, forKey: "_rawValue")\n'
        '            encoder.encodeString(text, forKey: "text")\n'
        '            encoder.encodeObjectArray(entities, forKey: "ent")\n'
        '            if let receipt = attributes?.sgStarsReceipt {\n'
        '                encoder.encodeInt64(receipt.amount, forKey: "sgStarsReceiptAmount")\n'
        '                encoder.encodeBool(receipt.outgoing, forKey: "sgStarsReceiptOutgoing")\n'
        '                encoder.encodeString(receipt.transactionId, forKey: "sgStarsReceiptId")\n'
        '                if let comment = receipt.comment {\n'
        '                    encoder.encodeString(comment, forKey: "sgStarsReceiptComment")\n'
        '                }\n'
        '            }\n')
shutil.copyfile(os.path.join(PATCHES, "assets/StaticGramStarsReceiptController.swift"),
                path("submodules/TelegramUI/Sources/StaticGramStarsReceiptController.swift"))
shutil.copyfile(os.path.join(PATCHES, "ci", "StaticGramStarsReceiptTests.swift"),
                path("submodules/TelegramCore/Tests/StaticGramStarsReceiptTests.swift"))
replace("submodules/TelegramUI/Sources/ChatController.swift",
        "                        case let .paymentSent(currency, _, _, _, _):\n",
        "                        case let .customText(_, _, additionalAttributes) where additionalAttributes?.sgStarsReceipt != nil:\n"
        "                            if let receipt = additionalAttributes?.sgStarsReceipt {\n"
        "                                let peerTitle = message.peers[message.id.peerId].map { EnginePeer($0).debugDisplayTitle }\n"
        "                                self.push(staticGramStarsReceiptController(context: self.context, receipt: receipt, peer: peerTitle, timestamp: message.timestamp))\n"
        "                                return true\n"
        "                            }\n"
        "                        case let .paymentSent(currency, _, _, _, _):\n")

# ---------------------------------------------------------------- Use Telegram's native GRAM receipt for StaticGram transfers
replace("submodules/TelegramUI/Sources/ChatController.swift",
        "                        case let .gramTransfer(amount, peerAddress, transactionId, messageComment, commentEncrypted, _):\n"
        "                            guard WalletConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 }).isAvailable else {\n",
        "                        case let .gramTransfer(amount, peerAddress, transactionId, messageComment, commentEncrypted, _):\n"
        "                            guard transactionId.hasPrefix(\"d:\") || WalletConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 }).isAvailable else {\n")
replace("submodules/TelegramUI/Components/Wallet/WalletTransactionScreen/Sources/WalletTransactionScreen.swift",
        "            var items: [ContextMenuItem] = [.action(item)]\n"
        "            if transaction.currency == .ton && transaction.collectible == nil {\n",
        "            var items: [ContextMenuItem] = transaction.id.hasPrefix(\"d:\") ? [] : [.action(item)]\n"
        "            if transaction.currency == .ton && transaction.collectible == nil {\n")

# ---------------------------------------------------------------- Money privacy and exceptions
from money_privacy_patches import apply_money_privacy_patches

apply_money_privacy_patches(
    read, write, replace,
    lambda filename, destination: shutil.copyfile(os.path.join(PATCHES, "assets", filename), path(destination)),
)

shutil.copyfile(os.path.join(PATCHES, "ci", "StaticGramMoneyPrivacyTests.swift"),
                path("submodules/TelegramCore/Tests/StaticGramMoneyPrivacyTests.swift"))

# ---------------------------------------------------------------- 5. build flags
with open(path(".bazelrc"), "a") as f:
    f.write("\n# StaticGram CI\n"
            "build --//Telegram:disableExtensions\n"
            "common:macos --features=-swift.index_while_building\n"
            "common:macos --features=-swift.use_global_index_store\n")
print("[patch] .bazelrc: extensions disabled, indexing off")

print("[patch] all done")
