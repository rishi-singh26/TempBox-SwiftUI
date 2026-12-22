# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Keep your replies extremely concise and focus on conveying the key information. No unnecessary fluff, no long code snippets. 

## Project Overview

TempBox is a disposable email generator app for iOS, macOS, and iPadOS that uses the [mail.tm](https://mail.tm) service as its backend. Users can create temporary email addresses, receive messages, and manage them across platforms.

- **Platforms:** iOS 18+, iPadOS 18+, macOS 15+
- visionOS appears in build settings but does not compile; out of scope.
- **No external dependencies** — uses only native Apple frameworks (SwiftUI, SwiftData, StoreKit, WebKit, BackgroundTasks)

## Build & Development

This is an Xcode project; `xcodebuild -scheme TempBox` works for build and test.

- **Build:** Open `TempBox.xcodeproj` in Xcode and build with ⌘B
- **Run Tests:** ⌘U, or `-only-testing:TempBoxTests`. The test host uses an in-memory store. Use `-parallel-testing-enabled NO` to run on the simulator you name. `TempBoxUITests` are stubs.
- **StoreKit Testing:** Use `TempBox.storekit` configuration for local IAP testing
- **CI/CD:** Xcode Cloud, shared scheme `TempBox`. Config must live in the repo (project settings, code); there are no `ci_scripts`.
- `xcuserdata/.../UserInterfaceState.xcuserstate` is tracked and always dirty: never commit it, stash it when switching branches.

## Architecture

SwiftUI + SwiftData. Views read, actors write.

```
mail.tm REST + Mercure (SSE)
    → MailTMClient / MercureClient
    → SyncEngine, RealtimeCoordinator (actors)
    → MailboxWriter (actor, own queue) — the only writer of server data
    → SwiftData → @Query in views
User actions → AddressStore → MailActions (optimistic, rolls back) / AddressService
```

- `AppEnvironment` builds the data layer; `AddressStore` is the facade views use.
- Windows are independent: `WindowRoot` owns a `WindowState` (selection, navigation path, error alert), the view models and the web view controller. `AddressStore` is shared and clears removed items in every window. Never put selection in an app-wide object.
- `AppStore`: theme, onboarding. `IAPManager`, `RemoteDataManager`: purchases, remote config.
- Only ids and Sendable DTOs cross actors, never `@Model` objects.
- All REST calls go through `MailTMClient` (rate limit 7/s, 401 token refresh).
- Live updates run in the foreground only: SSE for up to 12 addresses, 60 s polling for the rest. No background refresh or notifications.

### SwiftData (`TempBoxSchemaV6`, two stores, one container)

- `default.store` (CloudKit): `Address`, `Folder` — keep CloudKit-safe (defaults, optional relationships, no `#Unique`).
- `mailbox.store` (local cache): `Message` (list row; `addressId` string, no relationship), `MessageBody`, `MailboxState` (unread counts).
- Batch `delete(model:where:)` fails on `Message` (body relationship); delete object by object.
- V6 redefines `Folder`/`Address`; the mailbox models are still the `TempBoxSchemaV5` types. Never edit a shipped version: add a new one.
- `TempBoxMigrationPlan` extends `AddressMigrationPlan`. V4.1 → V5 stages messages in a file, imported by `LegacyMessageImporter`.
- `Attachment` is only for old schema versions; views use `AttachmentInfo`.

### Navigation

- **iPhone:** `NavigationStack` in `ContentView`; `DeviceType` enum distinguishes iPhone vs iPad routing
- **iPad:** `NavigationSplitView` (.doubleColumn)
- **Mac:** `NavigationSplitView` (3-column)
- Platform-specific UI uses `#if os(iOS)` / `#if os(macOS)` throughout
- Message lists use `PagedMessagesList` (database filter/sort, 100 per page)
- `MessageListQuery` defines the list (filter; sort `receivedAt` desc, then `remoteId`) for `PagedMessagesList` and the iOS detail bottom bar chevrons (previous = newer, next = older). Live queries only drive the disabled state; a tap looks up the neighbor fresh (`neighborMessage`) and selects it with `WindowState.selectNeighbor`, which marks it read only after it stayed open (`neighborReadDelay`), so emails skipped by quick taps stay unread.
- A special `Address` with `id == KUnifiedInboxId` represents the unified inbox view (all addresses aggregated)

### View Organization

Each major screen has its own folder under `Views/` containing the view, its `ViewModel`, and sub-views (e.g. `MessagesView/MessagesView.swift`, `MessagesView/MessagesViewModel.swift`).

Shared UI components live in `Shared/Views/`. Reusable utilities (file I/O, base64, export formats) live in `Services/`. `Extensions/` augments standard types: `StringExtensions` generates random usernames/passwords, `ColorExtension` provides `Color(hex:)`/`toHex()`, `DateExtensions` handles ISO8601 parsing.

### Import/Export

`ImportExport.swift` defines the versioned export schemas (`ExportVersionOne`, `ExportVersionTwo`). `ImportExportService` handles encode/decode.

### Premium Features (IAP)

Custom accent colors and app icons are gated behind in-app purchases managed by `IAPManager`. `TipJarView` presents the purchase UI. Color/icon selection lives in `SettingsView/AccentColor/` and `SettingsView/AppIconView`.

### Email web view

`EmailHTML.contentSecurityPolicy(allowRemoteImages:)` prepends a CSP `<meta>`; JS is off (`allowsContentJavaScript = false`); header values are escaped. "Show Images in Emails" (`AppStore.loadRemoteImages`, off by default, Settings → General) adds `img-src https: data:`. Per address, `Address.blocksRemoteImages` (synced) turns images off while the global setting is on. The "Images blocked" bar can be turned off with `AppStore.showImagesBlockedBanner` (Settings → General, on by default); the menu item stays. "Show Images" in the message menu (`MessageDetailViewModel.imagesShownForMessageId`, never saved) overrides both for the open email. `EmailNavigationPolicy` only lets the app's own HTML load and in-page anchors scroll; link taps (http, https, mailto, tel) open outside after confirmation. The data store is non-persistent and link previews are off.

- `EmailHTML.document(...)` is the only page builder: CSP first, then a shadow-DOM `<tempbox-header>` (immune to email CSS; `EmailHTML.Layout`: sticky gray card on macOS, flat and scrolling with the email on iOS, like Mail; the iOS web view is full-bleed under the bars), then the email. Appearance is classified plain/styled/adaptive; theme follows `prefers-color-scheme`, so no reload on theme change.
- `WebView.documentId` keeps scroll position on reload. A crashed web content process reloads once, then shows the error state.
- Find: iOS uses the system find interaction (button in the bottom toolbar); macOS uses `EmailFindBar` and `WKWebView.find`. Mac ⌘F/⌘G/⇧⌘G and zoom ⌘+/⌘−/⌘0 go through `EmailCommands` and the focused `WebViewController`.
- PDF export uses A4 pages (`PDFPagination.paper`, 595×842) on both platforms and waits for the page to load.
- Inline pictures: mail.tm rewrites `cid:` to `attachment:<id>` (confirmed with a Gmail email). `EmailHTML.rewriteInlineImages` turns that into `tempbox-attachment://inline/<id>`, served by `InlineImageSchemeHandler` from the open email's own `image/*` attachments (no SVG, 15 MB cap). They come from mail.tm, not the sender, so the remote image setting does not apply. Apple Mail can send plain text plus an `image/jpeg` attachment with no HTML part: there is no `<img>`, so nothing to render.
- SwiftUI's `EmptyView()` ignores modifiers (`fileExporter`, `sheet`): use `Color.clear` to host them.

### Accent color & app icons (iOS only)

- Custom accent colors and alternate app icons are **iOS-only by decision**. macOS has no alternate-icon API, and an accent-color picker on Mac was dropped.
- macOS builds exclude the alternate icons via `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES[sdk=macosx*] = ""` (Mac `Assets.car` 23.7 MB → 2.0 MB). Keep `AppIcon` for all platforms.
- `AppStore` loads custom colors only on iOS (`#if os(iOS)`); `customColorsURL` is injectable, and tests of reloading are iOS-only. `Color.toHex()` rounds (not truncates) and uses sRGB on macOS.
- On macOS, list selection highlight and sidebar icon tint come from the asset-catalog `AccentColor` / system accent. SwiftUI `.tint`/`.accentColor` do not change them. Painting selected rows ourselves (`listRowBackground` + explicit foreground) was tried and rejected as unreliable; don't retry without a new approach.
