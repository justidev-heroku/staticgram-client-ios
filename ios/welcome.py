"""Login and intro overlay for the pinned iOS source tree."""
from pathlib import Path
import shutil


def login(replace):
    source = "submodules/AuthorizationUI/Sources/"
    node = source + "AuthorizationSequencePhoneEntryControllerNode.swift"
    replace(node, "    var currentNumber: String {", """    var xgLoginNumberReady: Bool {
        let digits = self.currentNumber.drop(while: { $0 == "+" }).utf8
        return (1...15).contains(digits.count) && digits.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    var currentNumber: String {""")
    replace(node, "            self?.proceedNode.isEnabled = hasNumber", """            guard let self else { return }
            self.proceedNode.isEnabled = self.account == nil ? hasNumber : self.xgLoginNumberReady""")
    replace(node, "        self.phoneAndCountryNode.phoneInputNode.codeAndNumber = self.codeAndNumber",
            """        if self.account != nil {
            // The country tuple converts the prefix to Int32 and loses leading zeroes.
            let exact = self.currentNumber
            self.phoneAndCountryNode.phoneInputNode.number = exact
        } else {
            self.phoneAndCountryNode.phoneInputNode.codeAndNumber = self.codeAndNumber
        }""")
    replace(source + "AuthorizationSequencePhoneEntryController.swift",
            "        if !number.isEmpty {\n            let logInNumber",
            "        if (self.account == nil ? !number.isEmpty : self.controllerNode.xgLoginNumberReady) {\n            let logInNumber")
    replace(source + "AuthorizationSequenceController.swift",
            "text = strongSelf.presentationData.strings.Login_InvalidPhoneError",
            '''text = strongSelf.presentationData.strings.primaryComponent.languageCode.hasPrefix("ru")
                                        ? "Проверьте активный номер. Отправьте /login боту @XeroGramAuthBot с привязанного аккаунта и повторите вход в течение 3 минут."
                                        : "Check your active number. Send /login to @XeroGramAuthBot from the linked account and try again within 3 minutes."''', count=2)


def icons(root, replace):
    names = {
        "Pearl": "Жемчуг",
        "Frost": "Мороз",
        "Origami": "Оригами",
        "Glitch": "Глитч",
        "Soundwave": "Волна",
        "Snapshot": "Снимок",
        "Seigaiha": "Сэйгайха",
        "Blueprint": "Чертёж",
        "Deco": "Деко",
        "Mosaic": "Мозаика",
        "Rally": "Ралли",
        "Saturn": "Сатурн",
        "Canvas": "Холст",
        "Byte": "Байт",
        "LiquidGlass": "Стекло",
        "Puffy": "Зефир",
        "Denim": "Джинс",
        "Papercut": "Бумага",
        "Pop": "Поп",
        "Riso": "Ризо",
        "Chrome": "Хром",
    }
    english = {"LiquidGlass": "Liquid Glass"}
    base = Path(root) / "Telegram/Telegram-iOS"
    template = sorted((base / "New2.alticon").glob("New2*.png"))
    assert len(template) == 12
    for name in names:
        folder = base / (name + ".alticon")
        folder.mkdir()
        for item in template:
            # Keep the upstream device dimensions for the sips pass in apply.py.
            shutil.copyfile(item, folder / item.name.replace("New2", name))
    anchor = "alternate_icon_folders = [\n"
    replace("Telegram/BUILD", anchor, anchor + "".join(f'    "{name}",\n' for name in names))
    anchor = '                    PresentationAppIcon(name: "New2", imageName: "New2"),'
    replace("submodules/TelegramUI/Sources/AppDelegate.swift", anchor,
            "".join(f'                    PresentationAppIcon(name: "{name}", imageName: "{name}"),\n'
                    for name in names) + anchor)
    anchor = '                                case "BlueIcon":'
    cases = "".join(f'                                case "{name}":\n'
                    f'                                    name = item.strings.primaryComponent.languageCode.hasPrefix("ru") ? "{ru}" : "{english.get(name, name)}"\n'
                    for name, ru in names.items())
    replace("submodules/SettingsUI/Sources/Themes/ThemeSettingsAppIconItem.swift", anchor, cases + anchor)


def intro(root, assets, replace):
    shutil.copyfile(Path(assets) / "intro/XeroIntro.tgs",
                    Path(root) / "Telegram/Telegram-iOS/Resources/XeroIntro.tgs")
    rm = "submodules/RMIntro/"
    header = rm + "PublicHeaders/RMIntro/RMIntroViewController.h"
    view = rm + "Sources/platform/ios/RMIntroViewController.m"
    scene = rm + "Sources/core/animations.c"
    splash = "submodules/AuthorizationUI/Sources/AuthorizationSequenceSplashController.swift"
    for shape, mode in (("sphere", "NORMAL"), ("plane", "NORMAL_ONE")):
        replace(scene, f"draw_textured_shape(&telegram_{shape}, main_matrix, {mode});",
                "(void)0; // The XeroGram sticker replaces this GL pass.", count=3 if shape == "sphere" else 2)
    replace(header, "@property (nonatomic) CGRect defaultFrame;", """@property (nonatomic) CGRect defaultFrame;
@property (nonatomic, strong) UIView *xgMascot;
@property (nonatomic, copy) void (^xgPlayMascot)(BOOL enabled);""")
    # The upstream clock is also drawn below the old sphere on the way back.
    # Clearing page zero before the GL passes keeps that clock off the sticker.
    replace(scene, "    glClear(GL_COLOR_BUFFER_BIT);", """    glClear(GL_COLOR_BUFFER_BIT);
    if (current_page == 0) {
        prev_page = current_page;
        return;
    }""")
    replace(view, "@implementation RMIntroViewController", """static CGPoint xgMascotCenter(CGRect bounds, CGFloat side, DeviceScreen screen) {
    // At rest the midpoint of the eyes in XeroIntro is x = 80 + 0.83 * 256.
    // Keep that anchor fixed while the head and hat move within the 512 pt canvas.
    CGFloat faceOffset = side * (292.48 / 512.0 - 0.5);
    CGFloat drop = 24.0;
    if (screen == Inch35 || screen == Inch4) {
        drop = -4.0;
    } else if (screen == iPad || screen == iPadPro) {
        drop = 12.0;
    }
    return CGPointMake(CGRectGetMidX(bounds) - faceOffset, CGRectGetMidY(bounds) + drop);
}

typedef struct {
    int page;
    double opacity;
} XGIntroFrame;

static XGIntroFrame xgIntroFrame(int page, double position) {
    // When dragging, the native page may lead or lag the visible slide.
    if (page > 1) {
        return (XGIntroFrame){page, 0.0};
    }
    if (position >= 0.5) {
        return (XGIntroFrame){1, 0.0};
    }
    double t = position > 0.0 ? position * 2.0 : 0.0;
    return (XGIntroFrame){0, 1.0 - t * t * (3.0 - 2.0 * t)};
}

@implementation RMIntroViewController""")
    replace(view, "- (void)startTimer\n{", """- (int)xgSyncIntroFrame {
    UIScrollView *scrollView = _pageScrollView;
    CGFloat position = scrollView.bounds.size.width > 0.0
        ? scrollView.contentOffset.x / scrollView.bounds.size.width : _currentPage;
    XGIntroFrame frame = xgIntroFrame((int)_currentPage, position);
    BOOL hidden = frame.page != 0;
    if (self.xgMascot.hidden != hidden) {
        self.xgMascot.hidden = hidden;
        if (self.xgPlayMascot) {
            self.xgPlayMascot(!hidden && _updateAndRenderTimer != nil);
        }
    }
    self.xgMascot.alpha = frame.opacity;
    return frame.page;
}

- (void)startTimer
{""")
    replace(view, "        [[NSRunLoop mainRunLoop] addTimer:_updateAndRenderTimer forMode:NSRunLoopCommonModes];",
            """        [[NSRunLoop mainRunLoop] addTimer:_updateAndRenderTimer forMode:NSRunLoopCommonModes];
        [self xgSyncIntroFrame];
        if (self.xgPlayMascot) { self.xgPlayMascot(!self.xgMascot.hidden); }""")
    replace(view, "        [_updateAndRenderTimer invalidate];", """        if (self.xgPlayMascot) { self.xgPlayMascot(NO); }
        [_updateAndRenderTimer invalidate];""")
    replace(view, "            [strongSelf loadGL];", """            if (strongSelf.viewIfLoaded.window == nil) { return; }
            [strongSelf loadGL];""")
    replace(view, "        [self.view addSubview:_glkView];", """        [self.view addSubview:_glkView];
        if (self.xgMascot) {
            _glkView.clipsToBounds = NO;
            self.xgMascot.center = xgMascotCenter(_glkView.bounds, CGRectGetWidth(self.xgMascot.bounds), [self deviceScreen]);
            self.xgMascot.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
            [_glkView addSubview:self.xgMascot];
        }""")
    replace(view, "    [_glkView removeFromSuperview];", """    [self.xgMascot removeFromSuperview];
    [_glkView removeFromSuperview];""")
    replace(view, "    set_page((int)_currentPage);", "    set_page([self xgSyncIntroFrame]);")
    replace(view, "    UIImage *image = _glkView.snapshot;", """    if (self.xgMascot && !self.xgMascot.hidden) {
        UIView *snapshot = [_glkView snapshotViewAfterScreenUpdates:NO];
        if (snapshot) {
            snapshot.frame = _glkView.frame;
            return snapshot;
        }
    }
    UIImage *image = _glkView.snapshot;""")
    replace(splash, "import RMIntro", "import RMIntro\nimport AnimatedStickerNode\nimport TelegramAnimatedStickerNode")
    replace(splash, "    private let controller: RMIntroViewController",
            """    private let controller: RMIntroViewController
    private let xgMascot = DefaultAnimatedStickerNodeImpl()""")
    replace(splash, "        self.controller.createStartButton = { [weak self] width in",
            """        let mascot = self.xgMascot
        let size = CGSize(width: 190.0, height: 190.0)
        let pixels = Int(size.width * UIScreen.main.scale)
        mascot.automaticallyLoadFirstFrame = true
        mascot.setup(source: AnimatedStickerNodeLocalFileSource(name: "XeroIntro"),
                     width: pixels, height: pixels,
                     playbackMode: UIAccessibility.isReduceMotionEnabled ? .still(.start) : .loop,
                     mode: .direct(cachePathPrefix: nil))
        mascot.frame = CGRect(origin: .zero, size: size)
        mascot.updateLayout(size: size)
        mascot.view.isUserInteractionEnabled = false
        if !self.theme.overallDarkAppearance {
            mascot.view.clipsToBounds = false
            mascot.view.layer.shadowColor = UIColor(red: 0.13, green: 0.37, blue: 0.66, alpha: 1.0).cgColor
            mascot.view.layer.shadowOffset = CGSize(width: 0, height: 1.5)
            mascot.view.layer.shadowRadius = 4.0
            mascot.view.layer.shadowOpacity = 0.45
        }
        self.controller.xgMascot = mascot.view
        self.controller.xgPlayMascot = { [weak mascot] visible in
            mascot?.visibility = visible
        }
        self.controller.createStartButton = { [weak self] width in""")


def device_language(root, assets, replace, sub):
    """Use the bundled subset until the normal full language pack is available."""
    sources = "submodules/AuthorizationUI/Sources/"
    splash = sources + "AuthorizationSequenceSplashController.swift"
    shutil.copyfile(Path(assets) / "XGDeviceLanguage.swift",
                    Path(root) / sources / "XGDeviceLanguage.swift")
    shutil.copyfile(Path(assets) / "XGWelcome.json",
                    Path(root) / "Telegram/Telegram-iOS/Resources/XGWelcome.json")

    # PresentationData uses the singleton only when there are no saved settings.
    # An explicitly selected English pack is a distinct instance.
    replace(sources + "AuthorizationSequenceController.swift",
            "AuthorizationSequenceSplashController(accountManager: self.sharedContext.accountManager, account: self.account, theme: self.presentationData.theme)",
            "AuthorizationSequenceSplashController(accountManager: self.sharedContext.accountManager, account: self.account, theme: self.presentationData.theme, strings: self.presentationData.strings)")
    replace(splash, "account: UnauthorizedAccount, theme: PresentationTheme) {",
            "account: UnauthorizedAccount, theme: PresentationTheme, strings: PresentationStrings) {")
    replace(splash, "    private let suggestedLocalization = Promise<SuggestedLocalizationInfo?>()",
            """    private static let welcomePacks: [String: [String: String]] = {
        guard let url = Bundle.main.url(forResource: "XGWelcome", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let packs = try? JSONDecoder().decode([String: [String: String]].self, from: data) else {
            return [:]
        }
        return packs
    }()

    private static func welcomeStrings(_ strings: PresentationStrings) -> PresentationStrings {
        guard strings === defaultPresentationStrings else { return strings }
        let code = XGDeviceLanguage.select(preferred: Locale.preferredLanguages, available: Array(welcomePacks.keys))
        guard let dict = welcomePacks[code] else { return strings }
        return PresentationStrings(primaryComponent: PresentationStrings.Component(
            languageCode: code, localizedName: Locale.current.localizedString(forIdentifier: code) ?? code,
            pluralizationRulesCode: nil, dict: dict
        ), secondaryComponent: defaultPresentationStrings.primaryComponent, groupingSeparator: "")
    }""")
    # Keep English as an explicit alternate on a fresh non-English installation.
    # Never label one language with another language's server suggestion.
    sub(splash, r"        self\.suggestedLocalization\.set\(.*?(?=        self\.controller = RMIntroViewController\()",
        """        let welcome = Self.welcomeStrings(strings)
        let language = welcome.primaryComponent.languageCode
        let tour = Self.welcomePacks[language] ?? welcome.primaryComponent.dict
        let localizationSignal = SSignal(generator: { subscriber in
            if strings === defaultPresentationStrings && language != "en" {
                let english = TGAvailableLocalization(title: "English", localizedTitle: "English", code: "en")
                subscriber.putNext(TGSuggestedLocalization(info: english, continueWithLanguageString: "Continue in English", chooseLanguageString: "Choose Language", chooseLanguageOtherString: "Choose Language", englishLanguageNameString: "English"))
            }
            subscriber.putCompletion()
            return SBlockDisposable(block: {})
        })

""")
    replace(splash, "suggestedLocalizationSignal: localizationSignal)",
            "suggestedLocalizationSignal: localizationSignal, welcomeStrings: tour)")
    replace(splash, "        // The tour is shown in English (it reads the en bundle); the page indicator's VoiceOver label follows it.\n", "")
    replace(splash, "defaultPresentationStrings.VoiceOver_Common_Page", "welcome.VoiceOver_Common_Page")
    replace(splash, "defaultPresentationStrings.Items_NOfM", "welcome.Items_NOfM")
    replace(splash, 'title: "Start Messaging", theme:', 'title: tour["Tour.StartButton"] ?? "Start Messaging", theme:')
    replace(splash, 'self?.activateLocalization("en")', 'self?.activateLocalization(welcome)', count=2)
    replace(splash, 'if let code = code {\n                self?.activateLocalization(code)',
            'if code == "en" {\n                self?.activateLocalization(defaultPresentationStrings)')

    # Re-read settings on tap. Do not overwrite an existing pack, including a
    # manual English selection. A failed help.test can follow a successful save.
    sub(splash, r"    private func activateLocalization\(_ code: String\) \{.*?(?=                let _ = \(accountManager.transaction \{ transaction -> PresentationStrings\? in)",
        """    private func activateLocalization(_ welcome: PresentationStrings) {
        guard self.startButton.isEnabled else { return }
        self.controller.isEnabled = false
        self.startButton.isEnabled = false
        let accountManager = self.accountManager
        let code = welcome.primaryComponent.languageCode
        let activation = accountManager.transaction { transaction -> Bool in
            return transaction.getSharedData(SharedDataKeys.localizationSettings)?.get(LocalizationSettings.self) == nil
        }
        |> deliverOnMainQueue
        |> mapToSignal { [weak self] needsLanguage -> Signal<Void, NoError> in
            guard let self, needsLanguage else { return .complete() }
            return TelegramEngineUnauthorized(account: self.account).localization
                .downloadAndApplyLocalization(accountManager: accountManager, languageCode: code)
                |> timeout(5.0, queue: .mainQueue(), alternate: .fail(.generic))
                |> `catch` { _ -> Signal<Void, NoError> in .complete() }
        }
        |> deliverOnMainQueue
        self.activateLocalizationDisposable.set(activation.start(completed: { [weak self] in
""")
    replace(splash, "                        stringsValue = defaultPresentationStrings",
            "                        stringsValue = welcome")
    replace(splash, "                    self?.startButton.alpha = 1.0", "                    self?.startButton.isEnabled = true")
    replace(splash, "            }))\n        })\n    }\n    \n    private func pressNext",
            "        }))\n    }\n    \n    private func pressNext")
    # The tour reads its titles in the initializer, before the views are built.
    rm = "submodules/RMIntro/"
    view = rm + "Sources/platform/ios/RMIntroViewController.m"
    for filename in (rm + "PublicHeaders/RMIntro/RMIntroViewController.h", view):
        signature = "suggestedLocalizationSignal:(SSignal *)suggestedLocalizationSignal"
        replace(filename, signature, signature + " welcomeStrings:(NSDictionary<NSString *, NSString *> *)welcomeStrings")
    replace(view, "        _englishStrings = englishStrings;", """        for (NSString *key in stringKeys) {
            if (welcomeStrings[key].length > 0) {
                englishStrings[key] = welcomeStrings[key];
            }
        }
        _englishStrings = englishStrings;""")
