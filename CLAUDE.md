# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Keep your replies extremely concise and focus on conveying the key information. No unnecessary fluff, no long code snippets. 

## Project Overview

TempBox is a disposable email generator app for iOS, macOS, and iPadOS that uses the [mail.tm](https://mail.tm) service as its backend. Users can create temporary email addresses, receive messages, and manage them across platforms.

- **Platforms:** iOS 18+, iPadOS 18+, macOS 15+
- **No external dependencies** — uses only native Apple frameworks (SwiftUI, SwiftData, StoreKit, WebKit, BackgroundTasks)

## Build & Development

This is an Xcode project; `xcodebuild -scheme TempBox` works for build and test.

- **Build:** Open `TempBox.xcodeproj` in Xcode and build with ⌘B
- **Run Tests:** ⌘U, or `-only-testing:TempBoxTests`. The test host uses an in-memory store. Use `-parallel-testing-enabled NO` to run on the simulator you name. `TempBoxUITests` are stubs.
- **StoreKit Testing:** Use `TempBox.storekit` configuration for local IAP testing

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
- `AppStore`: theme, onboarding, iPhone navigation path. `IAPManager`, `RemoteDataManager`: purchases, remote config.
- Only ids and Sendable DTOs cross actors, never `@Model` objects.
- All REST calls go through `MailTMClient` (rate limit 7/s, 401 token refresh).
- Live updates run in the foreground only: SSE for up to 12 addresses, 60 s polling for the rest. No background refresh or notifications.

### SwiftData (`TempBoxSchemaV5`, two stores, one container)

- `default.store` (CloudKit): `Address`, `Folder` — keep CloudKit-safe (defaults, optional relationships, no `#Unique`).
- `mailbox.store` (local cache): `Message` (list row; `addressId` string, no relationship), `MessageBody`, `MailboxState` (unread counts).
- Batch `delete(model:where:)` fails on `Message` (body relationship); delete object by object.
- `TempBoxMigrationPlan` extends `AddressMigrationPlan`. V4.1 → V5 stages messages in a file, imported by `LegacyMessageImporter`.
- `Attachment` is only for old schema versions; views use `AttachmentInfo`.

### Navigation

- **iPhone:** `NavigationStack` in `ContentView`; `DeviceType` enum distinguishes iPhone vs iPad routing
- **iPad:** `NavigationSplitView` (.doubleColumn)
- **Mac:** `NavigationSplitView` (3-column)
- Platform-specific UI uses `#if os(iOS)` / `#if os(macOS)` throughout
- Message lists use `PagedMessagesList` (database filter/sort, 100 per page)
- A special `Address` with `id == KUnifiedInboxId` represents the unified inbox view (all addresses aggregated)

### View Organization

Each major screen has its own folder under `Views/` containing the view, its `ViewModel`, and sub-views (e.g. `MessagesView/MessagesView.swift`, `MessagesView/MessagesViewModel.swift`).

Shared UI components live in `Shared/Views/`. Reusable utilities (file I/O, base64, export formats) live in `Services/`. `Extensions/` augments standard types: `StringExtensions` generates random usernames/passwords, `ColorExtension` provides `Color(hex:)`/`toHex()`, `DateExtensions` handles ISO8601 parsing.

### Import/Export & Legacy Migration

`ContentView` runs a one-time migration from the legacy Flutter-era data format on first launch. `ImportExport.swift` defines the versioned export schemas (`ExportVersionOne`, `ExportVersionTwo`). `ImportExportService` handles encode/decode.

### Premium Features (IAP)

Custom accent colors and app icons are gated behind in-app purchases managed by `IAPManager`. `TipJarView` presents the purchase UI. Color/icon selection lives in `SettingsView/AccentColor/` and `SettingsView/AppIconView`.
