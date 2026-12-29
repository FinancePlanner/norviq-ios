# Handoff: receipt scan and what follows on the iPhone

> Written 2026-12-29. A snapshot: check `git log` and the open pull requests first, and update this file when you hand over again. This repository is public, so nothing private belongs here. Plans and rulings are in the team's private docs repository, under `superpowers/plans/`.

## Goal

A user adds an expense by photographing the receipt. After that come three smaller pieces for the same app version, listed under "Next steps".

## Where it stands

- Version 2.1.0 (build 87) is with Apple. **It does not contain the scan.** The scan ships with the next version.
- The scan is on `main` since #203, from `feat/ios-scan-batch`. That branch holds every commit of `feat/ios-scan-engine`, `feat/ios-scan-screen`, `feat/ios-scan-intent` and `fix/scan-final-review`; all five can be deleted.
- The backend and the website parts are live.
- #202 (an alert switch turns on only when iOS allows it) is merged, 29 December.

### What the scan does

| Part | Files | In short |
|---|---|---|
| Scanner | `Features/Receipts/ReceiptScannerView.swift`, `ReceiptCaptureModel.swift`, `DocumentCameraView.swift`, `ReceiptQRReader.swift` | Looks for a fiscal QR code on the device first (free). Only without one is the photo uploaded for reading (Pro, and only with AI consent) |
| Form | `ExpenseFormFields.swift`, `ExpenseFormViews.swift`, `ReceiptFormFill.swift` | One set of fields for Quick Add and Record Spend. Items go into Notes |
| Currency | `ReceiptBudget.swift`, `ReceiptCurrencyCheck.swift` | See "Traps" |
| Several receipts | `ReceiptBatchImportSheet.swift`, `ReceiptBatchImportViewModel.swift` | Pro. Always uploads, because it needs the items |
| Siri and Shortcuts | `Intents/ScanExpenseIntent.swift`, `ScanLaunchCoordinator.swift`, `Features/Home/ScanLaunchPresentation.swift` | The request waits for unlock, sign-in and onboarding, and is dropped after 5 minutes |

### Tested, and not

- Unit tests: 2150 ran on the joined branch, 2146 passed, 1 was skipped, 3 failed. The same three fail on `main` without the scan, see "Traps". The result for the final version is in the pull request.
- The currency rules were also walked through with millions of random sequences, for one receipt and for several: no amount ended up in a wrong currency.
- Simulator: scanner, Quick Add, Record Spend and the sheet for several receipts, in English and pt-PT, light and dark, up to the largest text and on a small iPhone.
- Simulator: a scan asked for from outside the app, with a test hook in place of Siri: app closed, in the background, locked, signed out, in onboarding, and with another sheet open.
- **Not tried:** such a request while an alert or a stock page's sheet is open.

**Only a real iPhone can show:**

- [ ] The document camera: it fills the sheet, Save works, Cancel and the X go back.
- [ ] A real Portuguese QR code: flat, creased, on a long receipt, and from a photo in the library.
- [ ] Camera permission: first prompt, refused (the screen says so), then allowed in Settings.
- [ ] A photo from iCloud on a slow connection, twice in a row.
- [ ] AI consent and the paywall over the scanner; the read goes on afterwards.
- [ ] Home button and app lock during the camera and during an upload.
- [ ] "Scan an expense" through Siri and Shortcuts, with the app closed, locked and signed out. For pt-PT, see whether Siri accepts the phrase or only Shortcuts shows it.
- [ ] VoiceOver through one scan with a foreign amount, and the largest text size on a small iPhone.
- [ ] Several receipts: camera with five and with six pages.

## Set up a laptop

```sh
gh repo clone FinancePlanner/norviq-ios
cd norviq-ios
cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig   # only if your build asks for it; the file is ignored by git
make shared-test      # the shared package, a quick check that the tools work
make ios-build
make ios-test         # needs a simulator called "iPhone 17"; override IOS_TEST_DESTINATION otherwise
```

- Tests use stub servers. No real key is ever needed or allowed.
- CI uses Xcode 26.3; the scan was also built with Xcode 27.2. The lowest iOS version is 18.0.
- Before a push: `make check-pnl-colors`, `make tokens-check` and SwiftLint.
- Read `DESIGN.md` before you change a screen, and `README.md` for the layout.

## Next steps

In this order. Each is its own branch from `main`.

- [x] **Merge the scan** (#203). A push to `main` uploads a build to TestFlight.
- [ ] **Try it on a real iPhone** with the list above.
- [ ] **Currency choice in "Adjust monthly budget".** Built on `feat/ios-budget-currency`, and the faults the review found are fixed. The simulator run on `f661946` showed no wrong save; its only failing unit tests are the three listed under Traps. Still to be seen in the simulator: a EUR receipt after the change to EUR asks nothing, and at the largest text on a small iPhone "Try again" after a failed load, and the second save after a change made elsewhere to a typed amount. It is not merged and has no pull request yet. Until it is merged, a wrong "Yes" to "Is your budget in EUR?" cannot be undone on the iPhone; the website already can. Rules: amounts are never converted and the form says so; send the currency only when the user changed it; look the budget up again before every save and save nothing if its currency or amount changed meanwhile, because the server's `POST` replaces an existing month's settings. Plan: `2026-12-29-budget-currency-choice.md`. Ships in the same version as the scan.
- [ ] **Clean-up when a session ends.** Files, steps and tests are in the private docs repository: `2026-12-29-ios-session-end-cleanup.md`.
- [ ] **The new look for Markets.** The mockups are approved. First add the new style to `DESIGN.md`, then write the plan.
- [ ] **Update the Android notes** (`android/DS2-INPUTS.md`, "2.1 features") with what shipped. Android waits for it.

### Smaller leftovers of the scan

- [ ] Closing the sheet for several receipts does not stop its uploads.
- [ ] Only page 1 of a long receipt is read by AI, and nothing says so.
- [ ] The same receipt scanned twice, or once alone and once in a batch, is saved twice. Needs a server field.
- [ ] A server error for some receipts of a batch ends it with "Added 0 expenses" in green. No test for it either.
- [ ] A cancelled read goes on through the remaining pages.
- [ ] VoiceOver is not told when reading ends, or when an error banner appears (app-wide).
- [ ] `ExpenseFormFields.swift` is too large: give the currency part its own type.
- [ ] No budget at all and receipts in two currencies in one batch: both amounts are saved as they are. Very rare.
- [ ] An amount like 23.40 shows as "23.4" in the amount field.
- [ ] In the sheet for several receipts, amount and title react only on the line of text, which is 22 pt high.
- [ ] pt-PT at the largest text on a small iPhone: the sheet's title is cut, and an error can cover the exchange rate field while the keyboard is open.
- [ ] The notifications sheet can cover onboarding, and its text is cut. Check whether `main` does this too.
- [ ] "Plan next month" creates the month's budget without looking it up first, so it replaces one made elsewhere.
- [ ] A plan item in a month without a budget creates one the same way.
- [ ] "Adjust monthly budget": after a save whose answer was lost, going back to the old values jumps to the stored ones.
- [ ] A budget deleted and made again elsewhere (new id) shows no plan items until the next reload.
- [ ] "Adjust monthly budget" and pillar targets at the largest text on a small iPhone: the error covers most of the form. The fields can only be scrolled through the strip above it.
- [ ] Some planner messages exist in English only.
- [ ] Sheets with a list have the system's grey background instead of the warm one in `DESIGN.md` (28 of 29 others too).
- [ ] Feed rows, category details and comparison add up months in different currencies, or show dollars.

### Waits for the owner

- [x] #202: review and merge.
- [ ] Alerts for market mood stay off until 2.1 is live and one real alert has arrived on a phone (#198).
- [ ] Moving a saved expense into a month whose budget is in another currency keeps the number and changes the currency. Ask for the exchange rate, or leave it?
- [ ] Release of the next version to the App Store. Never without the owner's explicit yes.

## Traps

- **Currency.** An expense has no currency of its own: it is in the currency of its month's budget. A month without a budget gets one on the first save, in the currency of the user's **latest** budget (USD, or the scanned receipt's currency, when there is none). So a month without a budget counts as being in the latest budget's currency, everywhere. A figure in one currency is never saved as another.
- **"Yes" changes a budget, not the receipt,** and only one that is in USD. A failed "Yes" can still arrive late, so the app looks the budget up again before it saves.
- **Nothing from a receipt in the log:** no body, title, amount or note, not even at debug level.
- **Tests that fail on `main` too:** two bank tests in `AuthHTTPClientTests` and `testFetchCompanyProfile_UsesBearerTokenAndReturnsProfile` in `MarketDataServiceTests`. So do six UI tests: `testExpensesAndReportsFlow` and five in `ExpensesSmokeTests`.
- **CI runs only the test classes named in `.github/workflows/ci.yml`.** Add every new class there. The run of the whole bundle is only informational.
- **Every new class needs `nonisolated deinit {}`,** test stubs included, or the test host can crash.
- **UI tests: `typeText` returns before all deletes have arrived.** Wait until the field holds the text before you tap Save.
- **One `xcodebuild` at a time** on a laptop with little memory: UI tests fail on time limits under load.
- Tax numbers in tests: only `500000001` and `999999990`.
