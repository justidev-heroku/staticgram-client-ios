# IOS_DESIGN_NOTES (StaticGram iOS-style, этап 1)

Источник: telegram-ios-src release-12.9.2 (TabBarUI, ChatListUI, TelegramPresentationData). dp ~ pt.

## Таб-бар (TabBarUI/TabBarNode.swift)
- Высоты узлов таба в коде: 34 и 45 pt (вариант без подписи / с подписью; точная привязка не проверена).
- Иконка и подпись центрируются по вертикали; цвет выбранного таба = tintColor (accent), невыбранного серый.

## Строка чата (ChatListUI/Node/ChatListItem.swift)
- Аватар: min(60, floor(baseDisplaySize*60/17)) => 60 при базовом 17.
- Левый край аватара: avatarLeftEdgeInset = 16 (для community 10).
- Текст начинается с avatarLeftEdgeInset + 8 + 60 = 84 pt от края.
- Заголовок: Font.semibold(16) (itemListBaseFontSize*16/17).
- Превью: 15 pt (boldTextFont 15 в том же блоке), 2 строки.
- Бейдж непрочитанных: ChatListBadgeNode, accent; у замьюченных серый.
- Высота строки: 76 pt (по ТЗ; в Android уже включён трёхстрочный режим 76dp).
- Заголовок «Чаты» large title 34 bold: по ТЗ, в Android не реализован (см. отчёт).

## Тёмная тема (TelegramPresentationData/DefaultDarkPresentationTheme.swift)
- Дефолтный accent в iOS-референсе 0x3e88f7; для StaticGram по ТЗ #ff453a (кнопки #d93a30).
- Бейдж: badgeFillColor = accent; замьюченные серые (#3a3a3c по ТЗ).

## Android (StaticGram iOS)
- Таб-бар: MAIN_TABS_HEIGHT 56 -> 64, MAIN_TABS_MARGIN 8 -> 18 (радиус 32 = половина высоты).
- Порядок вкладок: Контакты / Чаты / Настройки. Calls и Profile скрыты в баре (страницы ViewPager остались).
- Фон: rgba(40,40,44,0.45) (0x7328282C), блюр blur3 сохранён.
- Обводка: 0.5dp, rgba(255,255,255,0.18).
- Активная вкладка: светлая капсула (белый 16%) + акцент #ff453a на иконке и подписи.
- Строка чата: аватар 56 -> 60dp, top 11 -> 8, левый отступ 11 -> 16, messagePaddingStart 72 -> 78 (текст с 84), радиус круга аватара 30.
