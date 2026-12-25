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
    replace(view, "- (void)startTimer\n{", """- (void)xgUpdateMascot:(CGFloat)offset {
    CGFloat progress = MAX(0.0, MIN(1.0, offset * 1.65));
    self.xgMascot.alpha = 1.0 - progress;
    self.xgMascot.hidden = progress >= 1.0;
    if (self.xgPlayMascot) {
        self.xgPlayMascot(_updateAndRenderTimer != nil && progress < 1.0);
    }
}

- (void)startTimer
{""")
    replace(view, "        [[NSRunLoop mainRunLoop] addTimer:_updateAndRenderTimer forMode:NSRunLoopCommonModes];",
            """        [[NSRunLoop mainRunLoop] addTimer:_updateAndRenderTimer forMode:NSRunLoopCommonModes];
        [self xgUpdateMascot:_currentPage];""")
    replace(view, "        [_updateAndRenderTimer invalidate];", """        if (self.xgPlayMascot) { self.xgPlayMascot(NO); }
        [_updateAndRenderTimer invalidate];""")
    replace(view, "            [strongSelf loadGL];", """            if (strongSelf.viewIfLoaded.window == nil) { return; }
            [strongSelf loadGL];""")
    replace(view, "        [self.view addSubview:_glkView];", """        [self.view addSubview:_glkView];
        if (self.xgMascot) {
            self.xgMascot.center = CGPointMake(CGRectGetMidX(_glkView.bounds), CGRectGetMidY(_glkView.bounds));
            self.xgMascot.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
            [_glkView addSubview:self.xgMascot];
        }""")
    replace(view, "    [_glkView removeFromSuperview];", """    [self.xgMascot removeFromSuperview];
    [_glkView removeFromSuperview];""")
    replace(view, "    set_scroll_offset((float)offset);", """    if (scrollView == _pageScrollView && scrollView.bounds.size.width > 0) {
        [self xgUpdateMascot:scrollView.contentOffset.x / scrollView.bounds.size.width];
    }
    set_scroll_offset((float)offset);""")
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
        let size = CGSize(width: 120.0, height: 120.0)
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
