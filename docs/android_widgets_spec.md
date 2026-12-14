# Android Home-Screen Widgets Spec (Finance V2)

## Overview
Native Android home-screen widgets focused on **Finance** (Treasury), built directly on
`android.appwidget.AppWidgetProvider` and a dedicated `com.nudgr.app/widgets` MethodChannel
(replacing the legacy `home_widget` plugin setup).

Three widgets are provided in the Android launcher picker:
1. **Nudgr — Finance Dashboard** (`FinanceDashboardWidgetProvider`, 4×2 resizable):
   Forecasted ending balance (or Net Worth at month-end), savings rate pill, monthly In/Out
   cashflow bars, next upcoming/overdue bill (or today's spend + liquid balance), pending
   Capture Inbox pill, and header shortcuts for Ask Nudgy AI and Quick Add.
2. **Nudgr — Quick Log** (`FinanceLoggerWidgetProvider`, 4×2 resizable):
   Quick-entry bar with today's spend, 4 one-tap action tiles (**Expense**, **Income**,
   **Transfer**, **Receipt**), plus a Capture Inbox review banner when bank notifications are
   waiting.
3. **Nudgr — Ask Nudgy AI** (`FinanceAiWidgetProvider`, 4×2 resizable):
   Gemini-inspired hero bar (`✦ Ask Nudgy`) with live forecast/today status, receipt-scan and
   quick-log icon buttons, plus 3 starter prompt chips (**Month check-in**, **Upcoming bills**,
   **Top spending**) that open Nudgy and auto-send the question.

## Architecture

### Atomic JSON Snapshot (`FinanceWidgetStore.kt`)
- Dart (`WidgetBridgeService`) listens to `TreasuryDashboardPresenter`, `LedgerPresenter`,
  `BillsReceivablesPresenter`, and `CaptureInboxPresenter` (debounced 400ms, deduped by value
  equality).
- Serializes a single `FinanceWidgetSnapshot` JSON string and calls
  `com.nudgr.app/widgets` → `updateSnapshot(json)`.
- `FinanceWidgetStore` commits the JSON atomically to unscoped
  `SharedPreferences("nudgr_finance_widgets", MODE_PRIVATE)` and directly refreshes all 3
  providers via `AppWidgetManager` (no `Class.forName`, no broadcast indirection).
- On sign-out, `clearForSignOut()` wipes the native snapshot and re-renders the signed-out
  empty state so a second account on a shared device never sees previous figures.
- Day-rollover guard: `snapshotDate` (`yyyy-MM-dd`) hides today's spend automatically once
  midnight passes without the app running.

### Race-Free Deep-Linking (`MainActivity.kt` ↔ `AppShell` ↔ `HubScreen`)
- Every widget button uses an explicit `PendingIntent.getActivity(...)` to `MainActivity` with
  a unique `requestCode`, `FLAG_UPDATE_CURRENT | FLAG_IMMUTABLE`, and
  `ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED` on API 34+.
- `MainActivity` captures `EXTRA_WIDGET_ROUTE` (+ optional `EXTRA_WIDGET_PROMPT`) in both
  `onCreate` (buffered for `takeInitialLaunch`) and `onNewIntent` (pushed immediately via
  `onWidgetLaunch` if Dart is attached, or buffered otherwise).
- `AppShell.initState()` attaches the MethodChannel handler **immediately** (before async I/O
  or network sync) and claims `takeInitialLaunch()` on the first frame.
- `HubScreen._handleDeepLink()` pops to root and opens the exact destination
  (`TreasuryModuleView`, `AddTransactionSheet` with `initialType`, `showPhotoLogSheet`,
  `CaptureInboxView`, or `AiChatSheet` with `initialPrompt`).

### ProGuard / R8 Safety
`android/app/proguard-rules.pro` explicitly keeps `com.nudgr.app.widgets.**` so release APKs
with `isMinifyEnabled = true` never strip or obfuscate widget providers.
