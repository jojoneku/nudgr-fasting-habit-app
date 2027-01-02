# Changelog

All notable changes to Nudgr are recorded here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project follows [Semantic Versioning](https://semver.org/).

Release sections below are generated automatically from
[Conventional Commit](https://www.conventionalcommits.org) messages at release
time (`scripts/release_changelog.sh`), so the quality of an entry mirrors the
quality of its commit subject. Each released version maps to a full APK
distributed via `manifest.json`.

## [Unreleased]

## [1.1.153] - 2027-01-02

### Added
- give offline Gemma 4 Cloud-parity finance snapshot and getView

## [1.1.152] - 2027-01-02

### Fixed
- enable supportsFunctionCalls for Gemma 4 offline tools

## [1.1.151] - 2027-01-02

### Added
- grounded financial summaries, hub brief upgrade, and 5am batch
- add customizable Nudgy persona and Gemma 4 offline tool calling
- add customizable widget studio, quick-jump launcher, and finance widgets suite

### Fixed
- fix sync error propagation, AOT entrypoint, LiteRT session close, settings sync, and touch targets
- enforce 44dp touch targets, add Other donut slice, and harden bill pay sheet
- stub persona storage in voice assistant test and omit default persona from advisor payload
- guard _onInstallTap against unexpected installer exceptions
- show inline installer progress and auto-dismiss update banner

## [1.1.150] - 2027-01-01

### Added
- support multiple installed offline models and boost inference TPS

### Fixed
- resolve legacy model paths safely during multi-model switching

## [1.1.149] - 2027-01-01

### Added
- migrate to flutter_edge_ai_litertlm 1.25 for Mali GPU support
- resumable HTTP Range downloads with pause/resume for on-device models

### Fixed
- close vision/chat sessions, disable hidden fallback, and fix switch/error UI
- guard native model loading and avoid Mali OpenCL crash

## [1.1.148] - 2027-01-01

### Fixed
- prevent 0.55px overflow on Filter & sort pill with active count badge
- declare FOREGROUND_SERVICE_DATA_SYNC on SystemForegroundService for model downloads

## [1.1.147] - 2026-12-31

### Added
- add offline Gemma 4 vision for food photos and receipt scanning
- replace Fast/Think pill with Claude/Gemini-style model switcher and mid-convo guardrails
- add Cloud vs Offline AI Engine toggle in Settings
- support Gemma 4 E4B & E2B on-device models with phone-spec recommendations

### Fixed
- stub supportsVision on MockAiCoachService and check cloud.isAvailable
- notify AiCoachPresenter after on-device init and refresh notice after download

## [1.1.146] - 2026-12-31

### Fixed
- exclude paid-for-others unbilled installments from net worth

## [1.1.145] - 2026-12-30

### Fixed
- only reserve credit-card reimbursables whose cash or receivable lands this month

## [1.1.144] - 2026-12-30

### Added
- add searchPastChats tool and carry over stopped-turn photos
- usage-ranked account/category sort and automatic credit-card reimbursable reserve

### Fixed
- sync evals/tools.json, clear stopped photos on chat switch, and prevent title-match spam
- keep LedgerPresenter.accounts order stable and prevent 360dp sort button overflow

### Performance
- single-pass reimbursable card reserve and statement-close edge case fix

## [1.1.143] - 2026-12-30

### Added
- unified photo classifier, 10-photo multi-select, and web MIME fix

## [1.1.142] - 2026-12-26

### Added
- allow funding set-asides directly into credit card accounts
- overhaul AppToast, add Gemini Decision capture triage, account last-4, Web Capture Inbox, and Nudgy 10-photo multi-capture
- add local WASM Whisper dictation fallback for Brave and Firefox

## [1.1.141] - 2026-12-17

### Added
- expand Gemini Decision to photo triage, food match, evals, and fix Hub dormant nudges

## [1.1.140] - 2026-12-17

### Added
- add dynamic effort, depth, and entity hints via Gemini Decision

### Fixed
- harden decision router fallback and entity sanitization

## [1.1.139] - 2026-12-17

### Added
- add Gemini Decision semantic message routing for Nudgy

## [1.1.138] - 2026-12-15

### Added
- add configurable Android assistant and long-press voice triggers for Nudgy

### Fixed
- fill available height with uniform 4dp margin across all finance widgets

## [1.1.137] - 2026-12-15

### Fixed
- add HyperOS PackageInstaller watchdog with OpenFilex fallback
- increase Ask Nudgy vertical height and unlock 2x2 to 4x4 widget resizing

## [1.1.136] - 2026-12-15

### Fixed
- remove sender-only ActivityOptions from PendingIntent.getActivity for Android 16

## [1.1.135] - 2026-12-14

### Fixed
- declare widgetOverlayMain in main.dart for AOT and enrich previews

## [1.1.134] - 2026-12-14

### Fixed
- launch installer from foreground activity and make settings update tile tappable

## [1.1.133] - 2026-12-14

### Added
- rebuild Android finance widgets with floating overlay

### Fixed
- allow same-origin microphone in Firebase Hosting Permissions-Policy

## [1.1.132] - 2026-12-12

### Added
- add live voice-to-text dictation across prompt bars

### Fixed
- scope Nudgy category pickers and name binding by direction

## [1.1.131] - 2026-12-06

### Added
- sub-limits billed on their card's statement (BPI Madness)

### Fixed
- stop credit statements going missing after a sync or a paid prior cycle
- preserve notification listener across OTA updates and surface disconnects

## [1.1.130] - 2026-12-04

### Added
- wire memory sink, health bridge, rich context, and chat prompt chips
- add Ask Nudgy sparkle action across mobile screens and contextual chat chips
- add advisor memory and health coaching tools with confirm cards
- de-hardcode persona, add viewed-month & health context, and wire cloud thinking

### Fixed
- keep apply-to-future seeding into future months with entries
- harden credit routing, fuzzy matching, month context, and web tool filtering
- preserve recurring seeding and ASAP month across edits
- bucket and move bills, receivables, and set-asides by target month
- prevent tool routing hijacks, add fuzzy binding, and wire thinking/prompts

## [1.1.129] - 2026-11-08

### Added
- received date for "posts on receipt" credit like Shopee PayLater (Plan 072)
- calmer Filter & sort sheet with account and category pickers

## [1.1.128] - 2026-11-08

- Maintenance and internal improvements.

## [1.1.127] - 2026-11-08

### Added
- each bill in one place on the mobile Bills tab (Plan 071 Phase 6)
- outlook statement, one empty state and web parity on mobile (Plan 071 Phase 7)
- one mobile Settle sheet for every pay and settle action (Plan 071 Phase 5)
- ledger search across all months (Plan 071 Phase 10a)

### Fixed
- keep the hero bill in Upcoming so its actions stay reachable (review fix)
- clear the search when the chat bar logs an entry (review fix)
- flag overdrawn from the real balance with a cent tolerance (review fix)
- name the ledger toggle's state on the collapsed More options fold (review fix)

## [1.1.126] - 2026-11-08

### Added
- Open in Ledger from a History month (Plan 071 Phase 8)

### Fixed
- clear Ledger filters on History "Open in Ledger" (review fix)
- theme-aware category and slice colors (Plan 071 Phase 3)

## [1.1.125] - 2026-11-08

### Added
- one budget status for mobile and web (Plan 071 Phase 2)

## [1.1.124] - 2026-11-08

### Fixed
- mobile scan bug fixes (Plan 071 Phase 0)

## [1.1.123] - 2026-11-08

### Fixed
- make notification Snooze/Skip/Done work and ring alarm-style quests

## [1.1.122] - 2026-11-05

### Added
- first payment month computed unless set by hand (Plan 068)
- paying-for-someone toggle and review step on the form (Plan 067)
- receivables for a plan bought for someone (Plan 067)

## [1.1.121] - 2026-11-03

### Fixed
- a no-amount row needs a figure and a cue, not either
- rebind a dead listener on resume; BPI 3-digit mask; debit card label
- reject marketing pushes and land rows on the account named like the source
- reload Capture Inbox on mobile so the toggle survives a process kill

## [1.1.120] - 2026-11-03

### Fixed
- read the whole BPI email and twin its echo with the push

## [1.1.119] - 2026-11-02

### Fixed
- drop digit-less nudges and level the month pill

## [1.1.118] - 2026-11-02

### Added
- capture inbox for Android bank notifications (Plan 070)
- log the briefing's size per section
- answer after the read, quote field meanings, count nothing
- log advisor text for allowlisted users

### Fixed
- seed the selected month from the injected clock
- trace.py --text on Windows and in hop order

### Performance
- cache the briefing across messages
- cache the newest user turn for the next hop

## [1.1.117] - 2026-10-30

### Added
- read before saying 'I can't see it' (Plan 066 phase 3)
- read hints in the finance snapshot (Plan 066 phase 2)

### Performance
- tune the briefing layout to 14/15 on the eval
- move the briefing into the newest user turn

## [1.1.116] - 2026-10-30

### Added
- send the user's AI usage with each advisor reply
- Haiku routing per conversation, off by default (Plan 065 phase 5)

## [1.1.115] - 2026-10-30

### Added
- new chat after an idle gap, trim the request in chunks (Plan 065 phase 5)

### Performance
- 1-hour cache TTL on tools + rules behind a flag

## [1.1.114] - 2026-10-30

- Maintenance and internal improvements.

## [1.1.113] - 2026-10-30

### Added
- set, edit and remove a budget from chat

## [1.1.112] - 2026-10-30

### Added
- add a category from chat (Plan 065 phase 4)
- mark several bills paid in one step (Plan 065 phase 4)
- edit an account from chat (Plan 065 phase 4)
- undo a bill payment or a receipt from chat (Plan 065 phase 4)

## [1.1.111] - 2026-10-29

- Maintenance and internal improvements.

## [1.1.110] - 2026-10-29

### Added
- one find tool replaces the seven find* tools
- createdAt on bills, transactions, receivables, set-asides (Plan 065 phase 3)
- queryFinance group-by tool (Plan 065 phase 3)

## [1.1.109] - 2026-10-29

### Added
- veto planning messages from quick log, add "ask Nudgy" escape

### Fixed
- label the budget totals, one "set aside" rule
- read tools and snapshot give the app's own figures

## [1.1.108] - 2026-10-29

### Added
- minimal advisor trace on the cost_line

### Fixed
- the confirm card shows exactly what is saved

### Performance
- split the advisor system prompt into rules + context blocks

## [1.1.107] - 2026-10-29

### Added
- open Nudgy from the Ledger input bar on mobile
- make adviseFinance ready for Claude Sonnet 5.5
- make Haiku-tier ops ready for Claude Haiku 5.5

## [1.1.106] - 2026-10-25

### Added
- add PIN app lock for mobile and Treasury web

## [1.1.105] - 2026-10-20

- Maintenance and internal improvements.

## [1.1.104] - 2026-10-20

### Added
- give the advisor statement balances and the data it missed

### Fixed
- show the quick-action chips only until the user speaks
- left-align quick action suggestion chips with chat content

## [1.1.103] - 2026-10-12

### Fixed
- fluid page width beside Nudgy; resizable Dashboard rail

## [1.1.102] - 2026-10-11

### Added
- v2 forms pass, Login, keys consolidation, Nudgy panel header
- route Goals to the new web page
- route Setup & Accounts to the v2 page
- Goals web page
- Setup & Accounts v2 page and account form
- route Ledger to the v2 page; Dashboard test follows the unified Settle dialog
- route Bills to the v2 page
- Ledger v2 page and dialogs
- Bills v2 page, unified Settle dialog
- route History to the v2 page; Open in Ledger jumps to that month
- History v2 page and month detail
- route Budget to the v2 page; Dashboard reads kBudgetWatchThreshold
- Budget v2 page, shared watch threshold
- route the Dashboard destination to the v2 page
- Dashboard v2 page
- v2 shell behind WEB_V2 — WebDest, grouped nav, Nudgy header button and rail
- v2 shared kit — dialog, fields, tabs, stat strip, row menu

### Fixed
- bound the stacked Dashboard hero so it lays out beside the Nudgy rail

## [1.1.101] - 2026-10-08

### Fixed
- drop stopped recurring series from planned commitments

## [1.1.100] - 2026-10-08

### Added
- refuse finance writes from outdated app builds

### Fixed
- restore the installment-purchase flag an outdated build dropped

## [1.1.99] - 2026-10-07

### Fixed
- installment progress counts paid months, not billed ones

## [1.1.98] - 2026-10-07

### Added
- say why a statement installment cannot be paid on its own
- redesign credit statement cards; installments follow their statement

## [1.1.97] - 2026-10-07

### Added
- add seamless settlement, account check, and guarded CRUD tools

### Fixed
- ask again for a tool call the server time budget cut off

## [1.1.96] - 2026-10-07

### Added
- see and edit the items on a credit statement

## [1.1.95] - 2026-10-07

### Fixed
- keep cash payments as card transfers when a split is undone
- always show action suggestion cards
- derive installment holds from the live plans instead of storing them
- edit installment purchases in place without losing payments
- correct installment due dates and share installment form logic
- validate installment chat tool and resolve only credit accounts
- account form shows the same total owed as the credit card
- stop orphaned installment plans and show installment debt as owed

## [1.1.94] - 2026-10-06

### Added
- add installment ledger records, interest rate support, and Nudgy chat tools

## [1.1.93] - 2026-10-06

### Added
- allow converting existing transactions to installments

## [1.1.92] - 2026-10-06

### Added
- support installment ledger purchases and consolidated statement bills

## [1.1.91] - 2026-10-04

### Fixed
- notify listeners on card density and visibility changes

## [1.1.90] - 2026-10-04

### Added
- add optional monthly interest rate to installments

## [1.1.89] - 2026-10-04

### Added
- unify month switcher with stepper chevrons and grid picker across finance pages

## [1.1.88] - 2026-10-04

### Added
- add purchase date and credit cycle auto-calculation to installments

## [1.1.87] - 2026-10-04

### Added
- dynamic hub card density, smart adaptive sorting, and treasury ux improvements

## [1.1.86] - 2026-10-04

### Fixed
- deduct unbilled installments from credit limit and filter accounts

## [1.1.85] - 2026-10-04

### Added
- review transactions on demand with findTransactions
- credit cycle calculator, due-offset and minimum-rule fields

### Fixed
- anchor dates to the user's real today
- bill credit statements by cycle, track payment progress from the ledger

## [1.1.84] - 2026-09-15

### Added
- confirm the local fast path instead of committing it

### Fixed
- stop filing a date days away as last year's
- log a card charge on the card, named, owed back this year
- stop sending a second Access-Control-Allow-Origin

## [1.1.83] - 2026-09-13

- Maintenance and internal improvements.

## [1.1.82] - 2026-09-13

### Added
- make alarm-style reminders opt-in and lock-screen-safe

## [1.1.81] - 2026-09-13

### Added
- XP on funding a goal, archive completed goals
- goal lifecycle — funded/redeemed stamps, completed goals

### Fixed
- size the stream budget to the timeout the function really has

## [1.1.80] - 2026-09-12

### Added
- price book screen; fix(nutrition): learn same-day repeats
- price-memory typeahead + reworked add-item form

### Fixed
- state the prompt trust boundary in the prompts themselves
- close the seven findings from the network/data review

## [1.1.79] - 2026-09-11

### Fixed
- scroll a long confirm card, and let Nudgy actually log
- stop long advisor answers from being re-generated three times

## [1.1.78] - 2026-09-05

### Fixed
- say what the advisor is doing, and unstick confirm cards in a run

## [1.1.77] - 2026-09-05

### Fixed
- carry the Supabase token in a header CloudFront won't overwrite

## [1.1.76] - 2026-09-04

### Added
- reach the streaming advisor through CloudFront
- wire AI_ADVISOR_ENDPOINT, and stop 403 reading as a dead session

## [1.1.75] - 2026-09-04

### Added
- the streaming runtime, its tests, and the deployed endpoint
- retry a failed turn, and edit a question already asked
- stream the reply instead of waiting for all of it

### Fixed
- pin shell scripts to LF

### Performance
- cache the advisor's prompt prefix

## [1.1.74] - 2026-09-04

### Added
- the confirm card, and the recurrence-scope control
- the finance tool executor, wired into the graph
- the client-side tool loop
- the finance tool catalogue, declared as data
- tool calling on adviseFinance, MCP-shaped catalogue

### Fixed
- give the advisor its own transport timeout
- give the model its length budget, and stop hiding truncation

## [1.1.73] - 2026-09-04

- Maintenance and internal improvements.

## [1.1.72] - 2026-09-03

### Fixed
- time Nudgy's double-click off the pointer event, not the wall clock
- stop a long table label pushing the figures out of frame

## [1.1.71] - 2026-09-01

### Added
- let the Nudgy dock be dragged wider
- give Nudgy the month-by-month past, and stop cutting it off

## [1.1.70] - 2026-09-01

### Added
- offer the set-aside that funds a savings budget you just set
- say where a derived savings target comes from, off the amount row

## [1.1.69] - 2026-08-31

### Added
- give the mobile month pill its chevrons
- stop a goal's set-aside once it is funded, and say where a target comes from
- say when a month was carried, and offer a one-off
- carry a budget line forward until you change it
- review extracted entries in place, and send on Enter
- make the one-call extractor the primary logging path
- extract every transaction in a message from one AI call

### Fixed
- stop reserving a goal's monthly contribution twice
- put a carried row in the same series as the row it came from
- let a polite request log, and stop the advisor claiming it did

### Performance
- commit a single unambiguous entry without calling the model

## [1.1.68] - 2026-08-31

### Fixed
- stop short tile rows leaving a hole on the right
- draw the account icon the picker actually stored

## [1.1.67] - 2026-08-26

### Added
- widen the snapshot so it can tell a spike from a habit
- let it answer at length, and in tables
- one assistant — merge Quick Add into the advisor, and name it Nudgy
- let the parser decide what to log, not a keyword list
- savings progress counts what you funded in, not net movement

### Fixed
- give the CORS fix a runnable command and a committed config
- make the AI endpoint reachable from a browser, and guard the drift
- ask the recurring question on multi-select delete too
- make deleting a recurring item actually end the series
- log to the account the words actually name, and clean the prefill
- stop Quick Add dropping the rest of a multi-entry message
- stop the web add-row stranding savings goals outside Savings

## [1.1.66] - 2026-08-23

### Added
- close the chat-vs-form field gaps in quick logging

### Fixed
- reconcile projected cash, and make chat logging multi-entry

## [1.1.65] - 2026-08-16

### Fixed
- carry a recurring edit into the months already generated

## [1.1.64] - 2026-08-16

### Added
- finish the Nudgr parity pass across Budget, History and Ledger
- let mobile set recurrence on a set-aside
- carry the mobile Nudgr principles onto the web Bills page

## [1.1.63] - 2026-08-15

- Maintenance and internal improvements.

## [1.1.62] - 2026-08-15

### Fixed
- propagate budget edits to the dashboard and Hub
- close 18 mobile/web flow and UX inconsistencies

## [1.1.61] - 2026-08-15

### Added
- multi-select rows for batch settle, undo, and delete

### Fixed
- make deploy change-detection actually work

## [1.1.60] - 2026-08-14

### Added
- pick the destination account when marking received
- push cross-device changes over Supabase Realtime

### Fixed
- give R8 enough heap to minify the release build
- order edits on a common clock, cancelling device skew
- schedule a push on finance edits, and three related sync gaps
- stop a stale local edit from overwriting a newer cloud record

## [1.1.59] - 2026-08-05

### Added
- let a paid, received, or funded entry be undone

### Fixed
- accept an int amount when clearing a settlement field

## [1.1.58] - 2026-08-04

### Added
- drag-to-rearrange receivables, stable category colors
- jump-to-newest button; fix stolen scroll, copy, and title

### Fixed
- a bill payable FROM a card no longer blocks its statement
- bill the closing balance, stop silent statement deletes, surface the cycle
- stop a filed statement from shutting the auto-statement window

## [1.1.57] - 2026-07-30

### Added
- add an "All accounts" dialog to the dashboard

### Fixed
- drop the service worker and retire the ones already registered
- page finance pulls; enable the cloud tier on web

## [1.1.56] - 2026-07-30

### Added
- Money Mentor dock and receipt scanning on the Treasury web app
- port the mobile Nudgr skin to the Treasury web companion

### Fixed
- size un-quantified dishes as servings, not as pieces
- honour stated weights in multi-item food logs
- stop the receipt drop target stranding its highlight
- defects found by rendering the app, not just testing it
- mobile month-end outlook mirrors the web decomposition

## [1.1.55] - 2026-07-26

### Added
- add Goals & Savings as its own tab
- add custom foods to personal dictionary

### Fixed
- refresh Hub steps from Health Connect on launch and resume
- repeat-learning fills My Foods without Cloud AI

## [1.1.54] - 2026-07-23

### Added
- scan receipts to log expenses from a photo

### Fixed
- stop routing bare numbers into the expense-log pipeline
- stop action sheet grey-screen when opening month picker

## [1.1.53] - 2026-07-23

### Added
- browsable saved conversations (ChatGPT-style history)
- photo upload + word-cycling "thinking" status
- project goals forward via their monthly savings plan
- itemize bills/receivables/set-asides for present + past too
- give Money Mentor itemized future obligations for planning

### Fixed
- add missing adviseFinance override to generated advisor mock

## [1.1.52] - 2026-07-23

### Added
- add recent transactions + credit APR/utilization to snapshot
- add spending pace, net-worth momentum & maturity analytics
- give Money Mentor goals, per-account cash, budgets & installments
- fix Money Mentor formatting and give it full financial picture

## [1.1.51] - 2026-07-22

### Added
- cross-device sync via SyncDomain.advisorState (LWW)
- in-chat expense logging with a polished confirm card
- memory view for user-curated goals/risk/notes
- local persistence for chat history + user-curated profile
- dual-mode hub bar — open the financial advisor from the quick-log bar
- backend op + service/context/presenter core for AI financial advisor

### Fixed
- make the daily nudge tone plain, not RPG/gamey

## [1.1.50] - 2026-07-22

### Fixed
- reopen camera/gallery from the composer photo button

## [1.1.49] - 2026-07-21

### Added
- compact macro row + derive macro targets from calorie goal
- History overview + lighter live tiles
- spending range selector; drop duplicate ledger totals
- calculator amount + hero layout on Log Transaction
- rework Budget tab — hide app bar, restructure card, txn popup
- new-entry type picker as a segmented control
- redress bills mark/confirm sheets to shared chrome
- redesign the Set/Edit Budget sheet to the Nudgr field language
- reskin Add/Edit Transaction sheet to the reference
- consolidate bill forms — graft reference account picker
- combined bill/receivable entry + kit restyle of both forms
- migrate add-account form to the form kit
- migrate add-installment + add-transaction to the form kit
- implement redesign-bills-forms (unified sheet + reminder)
- migrate expense + installment mark-as-paid to the form kit
- add Nudgr form kit + migrate mark-as-paid (bill, received)
- restore card detail on the Bills obligation cards
- show remaining in ring hero, simplify month switcher
- name-monogram fallback for category badges
- redesign Budget tab as per-budget cards
- restructure the Bills tab (redesign-bills-page)
- hide module app bar on Ledger tab (title owns the top)
- redesign Ledger page (reskin + superset)
- choosable account icons + brand monograms
- month-grid popover picker (drop header chevrons)
- month/year switcher + move day filter into Filter & sort
- month/year switcher + move day filter into Filter & sort
- quick-clear (X) button on Ledger Filter & sort bar
- unified Ledger filter & sort (multi-select + ordering)
- photo estimate review before logging
- reference field-boxes in Account Setup, Categories, Budget Groups (7-10/10)
- reference field-boxes in Add/Edit Transaction (6/10)
- reference field-boxes in Add Bill + Add Receivable (4-5/10)
- reference field-boxes in Bills sheets (3/10)
- reference field-boxes in Add Installment (2/10)
- reference sheet field-boxes — shared helper + Add Budget (1/10)
- dedicated Goals & Savings screen (Nudgr redesign)
- List/Calendar view toggle in Ledger (Nudgr redesign)
- budget progress bar in Cart header (Nudgr redesign)
- reference month pill in Bills (Nudgr redesign)
- reference input pill + month pill in Ledger (Nudgr redesign)
- composer draft bubble, persistent input, log undo
- review estimate before logging (composer)
- blue estimate accent in Cart (Nudgr redesign, increment 6)
- per-month savings rate in History (Nudgr redesign, increment 5)
- pace-aware budget hero (Nudgr redesign, increment 4)
- DUE SOON bills hero (Nudgr redesign, increment 3)
- full "Save as template" sheet
- category-specific ledger icons (Nudgr redesign, increment 2)
- add delete-undo for Today's log entries
- Nudgr dashboard redesign — hero, cashflow strip, accounts (increment 1)
- Nudgr redesign — flat log list, composer sheet, photo restyle
- add EATEN TODAY hero (Nudgr redesign, increment 1)

### Fixed
- don't silently drop a log when the eating window closes
- make log-card menu tap target a full 44x44
- monthly detail uses category/account icon badges
- enable mouse/trackpad drag so PageViews swipe on web/desktop
- reskin monthly detail page
- reskin History tab — compact month cards, in-page title
- hide OTHER type badge on bill/receivable rows
- full-width due-soon card
- budget card — progress bar under name, drop txn popup
- form consistency — segment height, category picker, notes, installment
- budget card — full-width progress, drop txn count, tap hint
- shorten the new-entry type segmented control
- label the receivable Date picker so it aligns with Amount
- align manage-categories row + numbers to Jakarta Sans
- make month-year picker sheet scrollable (pre-existing overflow)
- stamp category updatedAt on add/update (sync correctness)
- a11y double-read, monogram emoji-names, add-preview color
- ring hero "remaining" reads "over" for zero-allocation spend
- restore budget-card parity dropped in the redesign
- restore account color dot; live category-icon preview
- guard Ledger controls-row overflow; test resolveCategoryIcon
- always show Accounts + Categories in Ledger filter sheet
- address review findings on the estimate flow

## [1.1.48] - 2026-07-19

- Maintenance and internal improvements.

## [1.1.47] - 2026-07-16

### Fixed
- restore weight-log screen access from the weight tile

## [1.1.46] - 2026-07-16

### Fixed
- stop hero ring glow from being sheared by the pinned app bar

## [1.1.45] - 2026-07-16

### Added
- download and install updates in-app instead of via browser

### Fixed
- replace open_file_plus with open_filex to fix release build
- resolve undefined UpdateManifest type in update prompt

## [1.1.44] - 2026-07-15

### Fixed
- file credit statements under their real due month
- persist hub module order across app restarts
- report cloud coach failures accurately, never as insights

## [1.1.43] - 2026-07-13

### Added
- hub coach line rework, daily brief sheet, app wiring (plan 057 phase 4)
- add InsightsPresenter engine (plan 057 phase 3)
- add insight persistence to StorageService (plan 057 phase 2)
- add snapshot/insight models and pure utils (plan 057 phase 1)

### Fixed
- guard brief generation and refresh against re-entrancy

## [1.1.42] - 2026-07-12

### Fixed
- show paid/received items as deactivated, not just struck out
- make quest "Mark as Done" action actually complete
- per-quest check on Quests card instead of one ambiguous button

## [1.1.41] - 2026-07-12

- Maintenance and internal improvements.

## [1.1.40] - 2026-07-12

### Added
- ring hero, coaching line, rich Finance card + micro-actions

## [1.1.39] - 2026-07-11

### Fixed
- stop promotion PRs merging before required checks register

## [1.1.38] - 2026-07-11

### Added
- per-step skip, review step, plain copy + lighter accents
- first-run Awakening wizard (Nudgr)

## [1.1.37] - 2026-07-11

### Added
- unify Treasury web companion onto Nudgr tokens
- adopt Nudgr dark-first token system + on-brand charts

## [1.1.36] - 2026-07-06

### Added
- set-aside funding accounts, by-account breakdown & transfers

## [1.1.35] - 2026-07-06

### Fixed
- allow changing a reimbursable expense's expected payback date

## [1.1.34] - 2026-07-04

### Added
- balance dashboard content cards with a masonry layout

## [1.1.33] - 2026-07-04

### Added
- show account balances as cards below the Month-End Outlook

### Fixed
- clarify Proj. Month-End Cash subtitle includes budget

## [1.1.32] - 2026-07-04

### Added
- replace duplicate Current Obligations tile with Budget Allocated

### Fixed
- stop farmable XP via a persisted one-time-award guard
- only net linked custodian balances out of dashboard KPIs
- clear category on inline type flip; require category on draft add
- guard day rollover and reset streak on a missed day
- make credit-card statement bills payable on web
- stop mobile account edit from orphaning sub-account pockets
- stop logging JWT + PII; fail rate limiter closed
- diff-based dirty marking to stop cross-device data loss

## [1.1.31] - 2026-07-04

### Added
- recurring set-asides, unpaid-first ordering, side-by-side bills

## [1.1.30] - 2026-07-04

- Maintenance and internal improvements.

## [1.1.29] - 2026-07-04

### Added
- add notification action buttons (Done / Snooze / Skip)

### Fixed
- stop credit-card statements proliferating into future months

## [1.1.28] - 2026-06-30

### Added
- per-category exclude-from-totals toggle

## [1.1.27] - 2026-06-30

### Added
- full-peso account balances and sorted bill lists

### Fixed
- hide raw __auto_statement__ marker from the UI

## [1.1.26] - 2026-06-30

### Fixed
- make home-screen widgets fill their card and never render blank

## [1.1.25] - 2026-06-29

### Fixed
- stack bills & receivables on mobile, keep side-by-side web-only

## [1.1.24] - 2026-06-28

### Added
- show both accounts on a transfer row in the web ledger

## [1.1.23] - 2026-06-28

### Added
- surface credit-card intelligence on the web dashboard
- installments section on the web bills page
- create nested sub-accounts (pockets/goals/time deposits)
- create savings/goal budgets on the web budget page

### Fixed
- snap to current month on chat-commit; don't wipe cart budget on bad input
- budget total reconciles with rows + cap setBudget XP
- account integrity — ledger sync, dropdown crash, icon, errors
- keep reimbursement receivables in sync on edit & undo

## [1.1.22] - 2026-06-27

### Added
- credit card live balance section + quick pay
- show bills and receivables cards side by side
- custom group CRUD + fix budget health spending zeros

### Fixed
- declare missing _selectedCategoryId field in _AddRowState
- re-run credit statement detection on month change

## [1.1.21] - 2026-06-27

### Added
- recurring receivables in the web bills page

### Fixed
- pick an existing category for budgets instead of free-text

## [1.1.20] - 2026-06-27

### Added
- exclude reimbursables/loans from income & expense everywhere
- add reimbursable / "I'll get this back" to the web ledger
- optional payback date controls which month it shows
- treat money you'll get back as not-spending

### Fixed
- scope summary repair to transfer/reimbursable months
- lift the chat bar above the keyboard
- file reimbursement/loan receivable in the month it arose
- make the finance card fully tappable

## [1.1.19] - 2026-06-27

### Added
- unified quick-log bar routes finance + nutrition

## [1.1.18] - 2026-06-27

### Added
- replace bottom FAB with a docked AI Coach chat bar
- track monthly savings contributions into pockets

### Fixed
- allow editing transfers in the web ledger

## [1.1.17] - 2026-06-26

### Added
- add data-security plan and disable Android cloud auto-backup

## [1.1.16] - 2026-06-26

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- make Firebase web deploy actually deploy (Node 20 + unmask)
- guard nutrition push against clobbering cloud feed
- stop empty cloud snapshot from wiping the local food feed
- surface logged food that has no chat row
- add missing if-guard to changelog step; restore fetch-depth for changelog diff
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.15] - 2026-06-25

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.14] - 2026-06-25

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- authenticate firebase-tools via SA credentials_json (WIF unsupported by firebase-tools)
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.13] - 2026-06-25

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- pass WIF access token to firebase-tools via GOOGLE_OAUTH_ACCESS_TOKEN
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.12] - 2026-06-25

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- switch Firebase deploy to Workload Identity Federation
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.11] - 2026-06-25

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.10] - 2026-06-25

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- use google-github-actions/auth@v2 for Firebase credential setup
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.9] - 2026-06-25

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.8] - 2026-06-25

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- write SA JSON via printf+env-var to avoid shell quoting issues
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.7] - 2026-06-25

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- authenticate Firebase deploy via GOOGLE_APPLICATION_CREDENTIALS
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.6] - 2026-06-25

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- replace broken action-hosting-deploy with direct firebase deploy
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.5] - 2026-06-25

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- use correct Firebase service account secret name
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.4] - 2026-06-25

### Added
- move owed-to-you filter into the category picker
- add quick-log chat to the Finance card
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- source "owed to you" from receivable state, not inflow legs
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.3] - 2026-06-25

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- resolve device timezone via TimezoneInfo.identifier
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.2] - 2026-06-25

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data
- stop budget alert re-fire race + stale Strava data on resume

## [1.1.1] - 2026-06-25

### Added
- reimbursable follow-ups — owedBy, re-sync, owed filter, NLP
- NLP routing for paid-on-card-for-someone (Phase E)
- reimbursable toggle + paid-for-someone intent (Phase C/D)
- reimbursable expense model + budget exclusion (Phase A/B)
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- accept currency markers after the amount in chat parser
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

## [1.1.0] - 2026-06-23

### Added
- auto-generate CHANGELOG + release notes from Conventional Commits
- resolve on-device steps SPN via canonical platform API

### Fixed
- narrow on-device step SPN match to documented phone prefix
- merge on-device step labels so Health Connect relabels don't drop data

[Unreleased]: https://github.com/jojoneku/nudgr-fasting-habit-app/compare/v1.1.153...HEAD
[1.1.0]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.0
[1.1.1]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.1
[1.1.2]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.2
[1.1.3]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.3
[1.1.4]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.4
[1.1.5]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.5
[1.1.6]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.6
[1.1.7]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.7
[1.1.8]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.8
[1.1.9]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.9
[1.1.10]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.10
[1.1.11]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.11
[1.1.12]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.12
[1.1.13]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.13
[1.1.14]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.14
[1.1.15]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.15
[1.1.16]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.16
[1.1.17]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.17
[1.1.18]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.18
[1.1.19]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.19
[1.1.20]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.20
[1.1.21]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.21
[1.1.22]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.22
[1.1.23]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.23
[1.1.24]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.24
[1.1.25]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.25
[1.1.26]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.26
[1.1.27]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.27
[1.1.28]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.28
[1.1.29]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.29
[1.1.30]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.30
[1.1.31]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.31
[1.1.32]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.32
[1.1.33]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.33
[1.1.34]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.34
[1.1.35]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.35
[1.1.36]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.36
[1.1.37]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.37
[1.1.38]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.38
[1.1.39]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.39
[1.1.40]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.40
[1.1.41]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.41
[1.1.42]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.42
[1.1.43]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.43
[1.1.44]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.44
[1.1.45]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.45
[1.1.46]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.46
[1.1.47]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.47
[1.1.48]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.48
[1.1.49]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.49
[1.1.50]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.50
[1.1.51]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.51
[1.1.52]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.52
[1.1.53]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.53
[1.1.54]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.54
[1.1.55]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.55
[1.1.56]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.56
[1.1.57]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.57
[1.1.58]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.58
[1.1.59]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.59
[1.1.60]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.60
[1.1.61]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.61
[1.1.62]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.62
[1.1.63]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.63
[1.1.64]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.64
[1.1.65]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.65
[1.1.66]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.66
[1.1.67]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.67
[1.1.68]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.68
[1.1.69]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.69
[1.1.70]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.70
[1.1.71]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.71
[1.1.72]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.72
[1.1.73]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.73
[1.1.74]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.74
[1.1.75]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.75
[1.1.76]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.76
[1.1.77]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.77
[1.1.78]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.78
[1.1.79]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.79
[1.1.80]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.80
[1.1.81]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.81
[1.1.82]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.82
[1.1.83]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.83
[1.1.84]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.84
[1.1.85]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.85
[1.1.86]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.86
[1.1.87]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.87
[1.1.88]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.88
[1.1.89]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.89
[1.1.90]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.90
[1.1.91]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.91
[1.1.92]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.92
[1.1.93]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.93
[1.1.94]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.94
[1.1.95]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.95
[1.1.96]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.96
[1.1.97]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.97
[1.1.98]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.98
[1.1.99]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.99
[1.1.100]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.100
[1.1.101]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.101
[1.1.102]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.102
[1.1.103]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.103
[1.1.104]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.104
[1.1.105]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.105
[1.1.106]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.106
[1.1.107]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.107
[1.1.108]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.108
[1.1.109]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.109
[1.1.110]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.110
[1.1.111]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.111
[1.1.112]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.112
[1.1.113]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.113
[1.1.114]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.114
[1.1.115]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.115
[1.1.116]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.116
[1.1.117]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.117
[1.1.118]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.118
[1.1.119]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.119
[1.1.120]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.120
[1.1.121]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.121
[1.1.122]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.122
[1.1.123]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.123
[1.1.124]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.124
[1.1.125]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.125
[1.1.126]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.126
[1.1.127]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.127
[1.1.128]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.128
[1.1.129]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.129
[1.1.130]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.130
[1.1.131]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.131
[1.1.132]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.132
[1.1.133]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.133
[1.1.134]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.134
[1.1.135]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.135
[1.1.136]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.136
[1.1.137]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.137
[1.1.138]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.138
[1.1.139]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.139
[1.1.140]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.140
[1.1.141]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.141
[1.1.142]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.142
[1.1.143]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.143
[1.1.144]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.144
[1.1.145]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.145
[1.1.146]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.146
[1.1.147]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.147
[1.1.148]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.148
[1.1.149]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.149
[1.1.150]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.150
[1.1.151]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.151
[1.1.152]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.152
[1.1.153]: https://github.com/jojoneku/nudgr-fasting-habit-app/releases/tag/v1.1.153
