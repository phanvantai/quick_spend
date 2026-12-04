# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

QuickSpend is a native iOS expense tracking app built with SwiftUI and SwiftData. It supports voice-to-expense input via speech recognition + Gemini AI parsing, recurring transactions, multi-language support (en/vi/ja/es), and a freemium subscription model via RevenueCat.

- **Bundle ID:** `com.randomtech.quickSpend`
- **Deployment target:** iOS 18.0
- **Swift version:** 5.0
- **Xcode:** 26.2+ (required by Firebase iOS SDK 12.x)
- **Dependencies (SPM):** Firebase iOS SDK (Analytics, `FirebaseAILogic`, `FirebaseAppCheck`, Firestore), RevenueCat

## Build & Test

```bash
# Build
xcodebuild -project QuickSpend.xcodeproj -scheme QuickSpend -sdk iphonesimulator build

# Run all tests
xcodebuild -project QuickSpend.xcodeproj -scheme QuickSpend -sdk iphonesimulator test

# Run a single test
xcodebuild -project QuickSpend.xcodeproj -scheme QuickSpend -sdk iphonesimulator \
  -only-testing:QuickSpendTests/TransactionTests test
```

Open in Xcode: `open QuickSpend.xcodeproj`

## Architecture

### Data Layer

- **SwiftData** models: `Transaction`, `Category`, `RecurringTemplate`, `Wallet`, `BalanceAnchor`, `BalanceAdjustment` — versioned schema in `Models/AppSchema.swift`
- **CloudKit** sync to the private database (`iCloud.com.randomtech.quickSpend`); `CloudSyncService` tracks account status and import events
- **UserDefaults** via `PreferencesService` (singleton) stores `AppConfig` as JSON — holds language, currency, theme, onboarding state
- Categories are linked to transactions via `categoryId` string (not a SwiftData relationship)
- Wallet transfers (`Models/Transfer.swift`) are two `Transaction` legs — `.expense` in the source wallet, `.income` in the destination — with `categoryId == Transfer.categoryId` (`system.transfer`) and ids `transfer:<id>:out|in`. Change them only through `TransferPersistence` (both legs in one save). Totals, charts, and reports must use `excludingTransfers()` / skip `isTransfer`
- The versioned schemas (`QuickSpendSchemaV1/V2`) list the live model classes, so adding a stored property to an existing model changes the frozen V1 shape. Prefer designs that need no schema change, or freeze the old models first

### State Management

- `AppConfigViewModel` (`@Observable`) — wraps `PreferencesService`, injected as `@Environment` from app root
- `SubscriptionViewModel` (`@Observable`) — RevenueCat integration, also `@Environment`
- Both are created in `QuickSpendApp` and passed down via `.environment()`
- If `QuickSpendApp.init` uses an `@Observable` before SwiftUI installs its State, create it as a local and assign `self._x = State(initialValue: x)`. With `@State var x = X()`, SwiftUI creates the object lazily, so each use in init builds a throwaway instance (this made Premium users look free on every launch until 4.1)

### Services (`Services/`)

- `CategoryService` — seeds default categories on first launch, updates names on language change
- `RecurringService` — generates pending transactions from active templates on app startup
- `WalletService` / `BalanceService` — wallets and their balances (anchors + adjustments)
- `FirebaseBootstrap` — the only place that configures Firebase; installs the App Check provider first (App Attest on device, debug provider in Debug/simulator). Firebase AI Logic rejects requests without App Check, so a new simulator or dev device needs its debug token (logged as `App Check debug token`) added in Firebase Console → App Check → Manage debug tokens
- `GeminiParserService` — AI expense parsing via Firebase AI Logic (model name in `AppConstants.geminiModelName`). Compiles with `#if canImport(FirebaseAILogic)` guards; falls back gracefully when SDK is absent
- `VoiceService` (`@Observable`) — `SFSpeechRecognizer` + `AVAudioEngine` for live transcription
- `UsageLimitService` (`@Observable`) — daily Gemini parse limit tracking, auto-resets each day
- `AnalyticsService` — Firebase Analytics wrapper with `#if canImport(FirebaseAnalytics)` guards (collection is off in DEBUG)
- `VoiceAnalytics` — voice funnel events (`voice_started`, `voice_cancelled`, `voice_result`, `voice_review_closed`) through the `AnalyticsLogging` protocol so tests inject `MockAnalyticsLogger`. Never log what the user said, notes, or amounts
- `VoiceSampleRecorder` — anonymous voice samples (what was said, what the AI parsed, what was saved) to Firestore `training_data` (`schema: 2`; write-only rules). Only when Settings → Data → "Help improve voice input" is on (`PreferencesService.shareVoiceSamples`, default on). No user or device id; Firestore TTL on `expire_at` deletes each sample after 90 days. Keep the privacy page in sync if the stored fields change (`site/public/quickspend/privacy.html` in the `boolery-studio` repo, see Landing page)
- `PreferencesService` — singleton for UserDefaults-backed app config
- `BankAlerts/` — offline bank-alert import for the `AddBankAlertIntent` Shortcuts action (iOS 27 Notification automation, Message/Email triggers; optional `bank` parameter for SMS/email that don't name the bank). Only Vietcombank is supported built in (`BankInfo.all`). `BankAlertParser` tries `VietcombankAlertParser` (written against real VCB Digibank notifications → `isVerified`, saved straight away), then the user's `BankAlertTemplate`s ("Learn from a sample": built by `BankAlertTemplateBuilder` from one pasted alert, keeping only fixed words with every number replaced; queued until approved `trustThreshold` times without amount/type edits), then `GenericBankAlertParser` for VCB SMS/email only (beta → always queued). Other banks without a template are ignored. Queued items live in `BankAlertInbox` (UserDefaults "To review" list), templates in `BankAlertTemplateStore`. `BankAlertImportFlow` saves with id `bankalert:<bank or template id>:<yyyyMMddHHmmss>:<±amount>`, treats the same signed amount within 2 minutes as a duplicate across channels, categorises via `BankAlertCategorizer` (Free: always `other_expense`/`other_income`, listed in "Uncategorized" via `UncategorizedBankTransactions`; Premium: `BankAlertCategoryRules` rule → last category used for the note → `MerchantDictionary` → parser keyword guess → `GeminiCategorizer` when `bankAlertsUseAI`; Gemini gets only the note, never amount/account/balance), picks the wallet per bank/template, and honours the Settings switches (`PreferencesService.bankAlerts*`). UI: `Views/Settings/BankAlerts/` (settings, guides, review, try/learn), `BankAlertStore`, Home `BankAlertReviewBanner`. Never store the alert text (`rawInput` stays nil) or put account numbers/balances in notes; test fixtures use made-up accounts and names. Add a built-in bank only with a parser and tests built from its real alerts
- Bank alerts diagnostics: every run of `AddBankAlertIntent` is recorded in `BankAlertActivityLog` (last 20, UserDefaults, digit runs of 6+ masked) and shown in "Recent activity". `BankAlertImportResult.emptyInput` means the shortcut's Alert Text box was empty (a common setup mistake: the Notification variable put in the Bank field). Never log unmasked alert text
- Bank alerts onboarding: `BankAlertsWhatsNewModal` (chained after the Voice Shortcut promo in `SplashView`, VND only, `AppConfig.hasSeenBankAlertsWhatsNew`) and the Home `BankAlertSetupCard` (`BankAlertPromoPolicy`). `BankAlertShortcut.installLinks` holds the iCloud links of the ready-made shortcut; "Quick install" buttons stay hidden while it is empty. On iOS 27 automations live inside a shortcut (no Automation tab) and a shared shortcut carries its trigger; guide steps come from `BankAlertChannel.guideKey(onMajorVersion:)`. Vietnamese guide screenshots are `bankalert_guide_vi_*` in the asset catalog

### App Intents

- App Intent metadata (titles, descriptions, parameter texts, dialogs, in every language) must not name an Apple device such as "iPhone": App Store Connect rejects the upload (ITMS-90626; 4.2 build 117 was rejected for this). `AppIntentMetadataTests` checks it. Say "on the device" instead

### Widgets & Quick Launch

- `QuickSpendWidgets/` is the `QuickSpendWidgetsExtension` target: a Home/Lock Screen voice widget (opens `quickspend://voice`) and a Control Center control (runs `StartVoiceExpenseIntent`)
- `Shared/` is compiled into both the app and the widget extension (`QuickLaunchAction`, `QuickLaunchCenter`, `StartVoiceExpenseIntent`). The app records the request (`onOpenURL` / intent) and `VoiceFABLayer` starts a hands-free recording (Done / Cancel) once the main UI is visible
- The widget has its own `Localizable.xcstrings`; intent strings live in both catalogs

### View Hierarchy

```bash
QuickSpendApp
└── ContentView (routes onboarding vs main)
    ├── OnboardingView
    └── MainTabView (3 tabs + floating voice FAB)
        ├── Tab 0: HomeView (summary, overview, trends, report sections)
        ├── Tab 1: TransactionsView (calendar grid + list)
        ├── Tab 2: SettingsView (categories, recurring, preferences)
        └── VoiceFABButton → VoiceOverlay → EditableExpenseDialog
```

### Localization

- Uses Apple String Catalogs (`Localizable.xcstrings`) with 4 languages: en, vi, ja, es
- `L10n.tr(key, language)` resolves strings for the user-selected language (not system locale)
- Category names are localized in `CategoryService.categoryName(for:language:)`

### Design System (`Theme/`)

- `AppTheme` — colors (dark forest green primary), gradients, 4px-based spacing, border radii
- `ColorPalette` — `Color(hex:)` extension for hex string colors
- Reusable components in `Views/Components/`: `PickerSheet`, `SettingSelectionRow`, `CardBackground`, `CategoryIconBadge`, `EmptyDataView`, `TransactionTypePicker`, `ChangeBadge`

### Freemium Model

- Free tier limits: 3 Gemini parses/day, 3 recurring templates, 7-day reports
- Pro via RevenueCat (`SubscriptionViewModel`), gated with `#if canImport(RevenueCat)`
- Constants in `AppConstants`

### Conditional SDK Pattern

Firebase and RevenueCat integrations use `#if canImport(...)` so the app builds and runs without these SDKs (features degrade gracefully). Keep this pattern when adding new SDK-dependent code.

## Testing (MANDATORY)

This project follows **Test-Driven Development (TDD)**. Tests are not optional.

- **Every code change must include corresponding tests.** No exceptions.
- Write tests **before or alongside** implementation code — never skip them.
- Test files live in `QuickSpendTests/` and follow the naming convention `<ClassName>Tests.swift`.
- Cover all services, view models, models, and any logic-bearing code with unit tests.
- Use `@Test` and `#expect` (Swift Testing framework) for new tests.
- **Always use mock data in tests — never use real data.** This includes:
  - Use mock/stub services instead of real service singletons (e.g., never call `PreferencesService.shared` directly; inject a mock or use a test-specific `UserDefaults` suite).
  - Use in-memory `ModelContainer` / `ModelConfiguration(isStoredInMemoryOnly: true)` for SwiftData tests — never read from or write to the real database.
  - Use hardcoded test fixtures (fake transactions, categories, templates) with clearly artificial values — never reference real user data, real API keys, or production identifiers.
  - Mock external dependencies (Firebase, RevenueCat, network calls) — tests must run offline and without any real backend. Always introduce a protocol abstraction layer (e.g., `SubscriptionProvider`) between your code and third-party SDKs so tests can inject a mock implementation instead of calling the SDK directly.
  - Each test must be fully isolated: set up its own mock data in `init()` or a setup method, and not depend on state from other tests.
- Run tests after every change to verify nothing is broken:

  ```bash
  xcodebuild -project QuickSpend.xcodeproj -scheme QuickSpend -sdk iphonesimulator test
  ```

- If a bug is fixed, add a regression test that reproduces the bug first.

## Screenshots (App Store & landing)

1. Build Debug for the simulator, then launch with sample data (in-memory store, onboarding skipped, Pro):
   `xcrun simctl launch <udid> com.randomtech.quickSpend -ScreenshotDemo -AppleLanguages "(en)"` (`Utilities/ScreenshotDemo.swift`). Use light appearance and `xcrun simctl status_bar <udid> override --time 9:41`.
2. The simulator has no microphone. For the voice slide add `-ScreenshotDemoVoice "<sentence>"`: the text goes to the real parser on launch (needs the simulator's App Check debug token). A vague item keeps it in review instead of auto-saving.
3. Save raw captures (`xcrun simctl io <udid> screenshot`) as `screenshot-generator/public/screenshots/{home,home2,voice,transactions,report,categories}.png`, run `npm run dev` there, and export 6.9".
4. Copy the exports to `screenshots/` and to `site/public/quickspend/assets/screenshots/` in the `boolery-studio` repo (no size suffix there); `home-raw.png` is the raw Home capture.

## Landing page

- The landing, privacy and support pages live in the Boolery Studio repo (`~/Developer/boolery-studio`, github.com/phanvantai/boolery-studio) under `site/public/quickspend/`, live at <https://boolery.taiphanvan.dev/quickspend/>. Edit and deploy them there (`site/deploy/deploy.sh`).
- The old address `quickspend.taiphanvan.dev` redirects there. Keep it working: versions up to 4.1 open `quickspend.taiphanvan.dev/privacy.html`, and the App Store listing uses the old privacy, support and marketing URLs until a new version is created (App Store Connect only lets a live version change its promotional text). `APP_STORE_METADATA.md` holds the new URLs to enter then.

## Versioning & Release Tags

- The latest git tag is the version live on the App Store. Tags are the bare version (`3.3`, no `v`), annotated, on the shipped commit.
- **Before every merge to `main`**, `MARKETING_VERSION` in `project.pbxproj` must be higher than the latest tag. A build with the live version cannot be uploaded.

  ```bash
  git fetch --tags origin && git tag -l | sort -V | tail -1   # latest tag
  grep 'MARKETING_VERSION' QuickSpend.xcodeproj/project.pbxproj | sort -u   # app version (ignore test targets' 1.0)
  ```

- If it is not higher, bump first in a `chore(release): bump version to X` commit: raise `MARKETING_VERSION` in the 4 app + widget extension configs (they must match; test targets stay at `1.0`) and `CURRENT_PROJECT_VERSION` by 1 in all 8 configs.
- **Builds come from Xcode Cloud.** A merge to `main` that changes `QuickSpend/`, `QuickSpendWidgets/`, `Shared/` or `QuickSpend.xcodeproj/` starts a workflow (set up in App Store Connect, no `ci_scripts/` in the repo) that archives the app and uploads it to TestFlight about 10 minutes later. Docs, landing, screenshots and test-only merges don't build; add any new folder the app compiles to that list (Shipdeck `ci_updateWorkflow`). Don't archive or upload by hand: to ship a change, merge its PR, wait for the build in TestFlight (Shipdeck `asc_status`), then select it for the version.
- Xcode Cloud sets the build number itself (4.0 builds are 109–112 while `CURRENT_PROJECT_VERSION` is 5), so the number in App Store Connect never matches the project.
- When a version ships, tag its commit: `git tag -a 3.4 <sha> -m "QuickSpend 3.4 (App Store)" && git push origin 3.4`.

## Changelog & Release Notes

- Changelog is tracked in `CHANGELOG.md` at the project root.
- Every release entry must include App Store release notes in **all 4 languages: en, vi, ja, es**.
- Format for each release:

```
## [version] - YYYY-MM-DD

### What's New
- Feature 1

### Bug Fixes
- Fix 1

### Improvements
- Improvement 1 (optional)

### App Store Notes
#### en
What's New
• ...
Bug Fixes
• ...

#### vi
Tính năng mới
• ...
Sửa lỗi
• ...

#### ja
新機能
• ...
バグ修正
• ...

#### es
Novedades
• ...
Correcciones
• ...
```
