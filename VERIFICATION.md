# Verification

Entries below are dated records. Earlier toolchain and distribution limitations describe the environment at that time; see the newest pass for current evidence.

## Program builder like a day, swaps and blocks on any exercise, build 53 (December 23, 2026)

Branch `claude/gestures`.

- Changed: three built-in programs, 5/3/1, GZCLP, and Smolov, in place of seven. Programs already made from the others stay as they are.
- Changed: swapping an exercise on a day made from a program keeps its weeks and percentages and gives the new exercise a max of its own: the one it has in the program, one from its history, or one typed on the keypad. The swap is for this day or every day, or for the next workout alone.
- Added: Weeks in an exercise's menu starts it on a built-in or a saved preset, on any day of any program. One on Smolov goes on a session with each of its own workouts, whatever the rest of the program does, and on two days it is one block.
- Changed: the program builder shows the cards a day has, with the same gestures: swipe right to swap or link, swipe left to remove, hold and drag exercises within and across days and sets within one, and equipment, rest, warm-ups, and set types where a day has them.
- Reviewed: two outside reviewers on the first version, then one of them on each of three rounds of fixes. What they found was fixed, with a test that failed before wherever the package tests reach it, except the cases under Not fixed. The fixes after the last round were not reviewed again.
- Not fixed: an exercise moved to another day on one device while the other, offline, edits that day can end on neither or both; where one exercise has two maxes in a program, a day with a percentage and no weeks can read the other one than in build 52.
- 758 core and 91 app package tests pass, with `scripts/check.sh` and the iOS typecheck. The builder, a day, and the Weeks sheet were looked at as rendered on the Mac, light and dark.
- Not checked: no UI test ran. The simulators on this Mac install apps but open none, Apple's included. The new `testABuiltProgramsExercisesSwapLinkAndMoveAsADaysDo` and the changed `testABuiltInProgramRunsItsWeeksAndItsTestSetsTheMax` have been compiled and never run, and the swipes and drags in the builder have not been tried on a device.

## Program builder, gym and week changes in a workout, build 52 (December 23, 2026)

iPhone 18 Pro simulator (iOS 27.0). Branch `claude/gestures`.

- Added: a program builder. New Program starts empty, from a built-in, or from a program of yours, and every week's sets, reps, percentages, weights, exercises, days, maxes, and end-of-week rules can be changed before it is made. Edit Weeks opens the same screen on a saved program. Every Week and Every Exercise set how far a change goes, a swap can be for one week, one day, or everywhere, and Undo steps back.
- Changed: a gym chosen after a set is logged gives the sets still to do its weights. A day marked Changed follows a later gym or week change. Choosing a week puts Train on a day with sets that week.
- Changed: a day's summary shows the reps of each set. Checking an AMRAP set that an end-of-week rule reads asks for its count, in the app and from the Lock Screen.
- Added: Plates in a set's menu; the weight from another day in grey for a lift new to a day; a tapped day in the History calendar shows its workouts; Undo for a deleted weigh-in, week preset, and sets of a saved workout.
- Changed: finishing a workout whose plan was changed while it ran, or that moved to another gym, takes only the weights typed in it.
- Reviewed: five rounds by outside reviewers on the core and three on the screens. What they found was fixed, except the cases under Not fixed.
- Not fixed: a workout started in build 51, finished in this build after its plan's weight was changed, puts the old weight back; an exercise swapped for one week on a device while another adds a week to the same open program can land in the wrong week; sets adjusted down to exactly zero no longer follow the first; a bodyweight load cleared at a gym in build 51 after it was logged there can come back once.
- `./scripts/check.sh`: 704 core tests passed. `swift test`: 87 app tests passed. The eight UI tests for this build passed before the last fixes to finishing a workout, gym changes, and adjusting weights, and the first 21 tests of the full UI suite passed partway through them.
- Not checked before the upload: any screen on the final code, since no app would open in the simulator that day, and with it the rest of the full UI suite; on a device; two devices syncing (core tests only); real HealthKit; iPad.

## Weeks and program presets, gyms, weights by day, build 51 (December 21, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures`.

- Added: Weeks, a table of weeks for any exercise on a saved day, with rules that change the max or the week, a max shared across days, and saved presets. New Program can start from 5/3/1 (four versions), GZCLP, Smolov, or Smolov Jr.
- Added: gyms, each with its own plan weights, Previous, last note, and records, for all exercises or for machines and cables only. The first gym takes the workouts already logged.
- Changed: an exercise's weights and Previous are kept to one day of one program. Settings > Workout > Remember Weights By > All Days brings back weights from any day.
- Added: a swipe up closes a notice at the top, and a swipe down closes the undo pill.
- Fixed: a deleted drop set left its rest timer running, and the next set added took a timer of its own.
- Fixed, Warm-ups: edits not applied yet are kept while another chip is shown; a fixed weight given to several exercises is left off those whose working weight is not above it; a deleted preset comes back with Undo.
- `./scripts/check.sh`: 633 core tests passed. `swift test`: 87 app tests passed. 16 related UI tests passed; two of them failed once while the Mac was heavily loaded, their swipes falling short, and passed when run again.
- Not checked before the upload: the full UI suite; on a device; two devices syncing (core tests only); real HealthKit; iPad. Day and program CSV files leave weeks out, and history CSV files leave gyms out.

## Changes to a day for its next workout, build 50 (December 21, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures`.

- Added: a day opened from Train before it is started takes changes for its next workout only. Save Day in its toolbar keeps them, Discard Changes puts the day back with Undo, and Train shows the day with them, marked Changed. Cancelling the workout brings them back to the day.
- Added: when exercises were added, removed, swapped, or reordered, the Finish sheet has Save changes to the day, off until switched on.
- Changed: a weight changed for one workout goes back after it. Plans whose weights were not changed progress as usual.
- Changed: the changes are kept beside the saved day, not in its place, so other screens and device sync read the day as saved. They stay on the device they were made on.
- Changed: History lists a planned exercise with no set done as left out from the plan. One swapped and not done stays a swap, and a skipped workout lists nothing left out.
- `./scripts/check.sh`: 609 core tests passed. `swift test`: 87 app tests passed. The full UI suite passed, 107 of 107.
- Not checked: on a device; two devices syncing (core tests only); real HealthKit; iPad.

## Edits kept across leaving the app, Add Set by type, unpin, set type counting, build 49 (December 15, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures` at `df4e3df`.

- Fixed, leaving and coming back: the undo pill's three seconds count only while Setform is in front, so a change made as the app is left still has its pill on return, and Skip on the Lock Screen leaves the app's pill alone; a note or name field with the keyboard takes in a copy, a pin or an undo made elsewhere and saves only what was typed, so leaving the app no longer saves its old text over them; a workout running when iOS ended the app reopens on the workout screen if that is where it was left (the forgotten-workout question still comes first); no swipe starts in the home-indicator strip, so the flick home cannot skip, duplicate or delete a set; a finished card's close and a finished rest's minute count only time in front.
- Added: holding Add Set lists Working, Drop, MYO, Warm-up, Failure and the custom types, and adds one of the type chosen. A tap on a pinned note's pin in a workout moves it back into today's note, with Undo.
- Added: a custom set type's Counts toward choices: Sets (Count as a Set, Count as Half, Don't Count), Volume and Records. A type with none stored counts as its editor shows it. A type is a warm-up whenever Sets is Don't Count. A deleted type's done sets keep counting as it said (`countedAs` on the set). Builds 47 and 48 read a Half or Volume-only type as a working set. Sets of a custom warm-up type leave workout and History set totals; built-in warm-ups stay in them.
- Fixed: the record star in a running workout read no custom types.
- Reviewed: an independent review of the set type change found no difference for libraries without stored choices and eight issues for edited types, all fixed with tests that failed first.
- `./scripts/check.sh`: 596 core tests passed. `swift test`: 87 app tests passed. The full UI suite passed 105 of 106; the set type editor test could not reach a row the new section pushed down, the section was moved after the rules, and both set type editor tests then passed. Typecheck against the iOS simulator SDK was clean.
- Not checked: on a device (the home-strip check against real flicks, reopening after iOS ends the app, the editor's new section); real HealthKit; two devices syncing; iPad.

## Three-second undo, an app code pass, build 48 (December 15, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures` at `ab3194d`.

- Changed: the undo pill goes three seconds after its change, or sooner when it is used or closed, a set is logged, or another such change replaces it. With VoiceOver on it stays until one of those. UI tests launch with `--undo-seconds 60`.
- Faster: Progress lists the programs in history once per change to history instead of on each redraw, and sliding along the Muscles chart no longer regroups every week of history.
- Code: a pass over the app layer split the longest functions and screen bodies into named steps (the sync pass's failure path, History's workout page, the Finish sheet, the Muscles board, Settings, the workout screen, Body Weight, an exercise's progress), put about ten repeated pieces in one helper each, and split ProgressView.swift (2,187 lines) into six files. It added 134 lines net; no dead code was found. A separate review of all 31 commits found nothing a lifter could notice.
- `./scripts/check.sh`: 586 core tests passed. `swift test`: 73 app tests passed. The full UI suite passed, 105 of 105; the Lock Screen buttons test failed twice on a simulator whose SpringBoard had slowed over the hour and passed once it was restarted. Typecheck against the iOS simulator SDK was clean, with no warnings.
- Not checked: on a device; real HealthKit; two devices syncing; iPad.

## Add Muscle, rear delts with the back, review rounds, build 47 for the App Store (December 15, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures` at `54ac4db`.

- Added: Progress > Body offers Log Earlier Weigh-in once today's weigh-in is logged, for any past day. In Sets and Volume, holding an area adds a muscle to it, rear delts count with Back, and area lines fold. Set Details can enter a set's logged RPE. The logged-set CSV exports a set's target RPE in its own column. The notice after adding imported history offers Undo. Turning on device sync asks first when it would delete workouts that came from other devices.
- Changed: the weight keypad no longer shows the plates line under the weight. An exercise swapped away and then back rejoins the card it left, so one exercise in one slot is one card again, and a library an earlier build split is joined when it is read. Restores keep the newest three replaced libraries. A sync configuration that cannot be read stays on disk, sync pauses, and Settings says so. Every device must run Build 47 before syncing: the guard against Build 46 rewriting a restored workout was taken out because it deleted restored workouts, so a Build 46 device in the sync folder can still undo a restore.
- Fixed, workout: swaps keep the plan's set order, carry the timer and a checked set's time, and work percentages out from the set before them; Save to Plan keeps every set of an exercise swapped away and back; a superset set runs its own rest; deleting a drop gives the set before it its rest back; a rest alert that a newer rest replaced is skipped; Undo no longer brings back a rest a pause ended, and says when it cannot take a change back; undoing a skip or a pin keeps later choices and edits; Cancel Workout drops only the plans that workout made; checking a set in a skipped day makes it a workout.
- Fixed, plans: warm-ups stay among the warm-ups when a set is moved in a day; a rep target change applies only to later sets of the same type still to do; deleting or moving a set reworks the percentages after it; the Percent keypad cannot be confirmed empty; a typed drop reduction stops at 95%; Save to Plan leaves the plan's rounding alone; a new plan starts from the last time the exercise was done.
- Fixed, import: Strong's rest timer and note rows and its zeros in unused columns are left out; Hevy's exercise type names are read; Excel for Mac files with only ñ, ó or a curly apostrophe are read; weight and distance columns named with a unit are found and read in that unit; dated logs with another app's columns go to the column mapper; workouts from two apps that both number from 1 are told apart; a lift logged only at weight 0 with reps is read as bodyweight; a file whose column names could never be saved is refused.
- Fixed, sync, backups and Health: a restore confirmed after sync changed what its count was taken from is refused; a weigh-in no longer counts as an edit of every workout; a workout imported on Build 46 and again later is kept once; Health copies chosen for deletion stay queued until Health deletes them, through a restore; a matched Health workout the read missed is looked up before it is cleared or saved over; a failed save retries off the main thread and when the app returns to the front.
- Fixed in the later review rounds: a sync merge stopped before its replica was written keeps the other device's revisions at the next launch, and an edit made after it still wins; a restore or a folder change ends a sync pass under way; a device whose sync identity another install shares moves to a new one; a workout's pause and finish stay in order when the clock is set back; a Drop or MYO setup chosen for an exercise stays its own on every device; warm-ups added mid-workout go ahead of the work; a superset left with one exercise is unlinked everywhere; the rep target picker shows the set's own target; a removal is not undone into a place swapped since; a later export of an imported day adds its new sets and notes; and the wording, confirmations and Undo offers from a user experience review.
- Fixed, Progress and History: every metric reads one rule per set; each plan is charted from its own workouts; the all-time best marked on a chart is the one its text names; bests are labeled by the type their set was logged as; no volume is counted for a negative load on a lift that is not bodyweight; half reps count in a lift's volume record.
- Fixed, accessibility: program day numbers, the warm-up Set header, History's weekday names, Train's This week header, a workout's Sets, Duration and volume, and the color preview stay whole or stack at large text sizes; weight and distance cells read their unit in VoiceOver; with Reduce Motion the notice, undo pill, rest bar and last note fade instead of sliding.
- Code: fourteen review rounds (Astra and Neon, then Opus in Astra's place once its weekly limit ran out, and Neon fixing what it found in the last) and a mechanical quality check between rounds. Four declarations that nothing called were removed; drop and MYO set kinds, set changes with undo, scrolling to a card, one Reorder toolbar, one goal line and sheet, and the CSV readers' ids and column keys each live in one place now.
- `./scripts/check.sh`: 586 core tests passed. `swift test`: 72 app tests passed. The full UI suite on the round 13 code passed 104 of 105; the failure was a test still expecting the plate calculator's bar to change Settings, which the round 12 fix made its own, and the test was corrected after the upload. Typecheck against the iOS simulator SDK was clean, with no warnings.
- Seen on screen: nothing beyond the UI suite.
- Not checked: on a device; real HealthKit (the Health paths are covered by core tests with a stand-in); a real Strong export from Spencer's phone; two devices syncing with one still on Build 46; iPad.

## Sets and Volume, volume targets, a smooth fold, typed bars and greens, build 46 for Spencer only (December 13, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures` at `02f2ce8`.

- Added: Sets and Volume, from the program's toolbar, a day's ··· menu and the workout's ··· menu: each day's sets per muscle, grouped by area as Progress > Muscles groups them, and its planned volume, with All Days first in a program. Sets count as Progress will count them once done; volume is weight times the low end of each rep target at the weights a workout started now would fill in. Weekly volume targets: with Volume chosen on Progress > Muscles, a hold sets a muscle's or an area's weekly volume, kept in kilograms apart from set targets and drawn as a band behind the volume bars; the Settings switch is now Weekly Targets. App Icon gains Original Green (the first icon's color), Forest, Olive and Sage, one more full row. The Plate Calculator's bar can be typed, and it is the Settings bar; the keypad's bar choice opens on a tap as well as a hold and adds Other… to type a lift's bar.
- Fixed: folding an area on Progress > Muscles now animates (the fold changed only an `@AppStorage` value, so the rows appeared in one frame; a recording showed 1 changed frame before and about 24 over 0.4 s after). An equipment menu no longer lists Dumbbell twice: a seated press is no longer joined to the overhead press, and two versions on one equipment are listed by name.
- `./scripts/check.sh`: 444 core tests passed. `swift test`: 17 app tests passed. The full UI suite passed, 104 of 104. Typecheck against the iOS simulator SDK was clean.
- Seen on screen with the sample library: the Sets and Volume sheet for Push Pull Legs (All Days 50 sets, 61,489 lb; Push 17 sets, 12,090 lb) at standard, xxxLarge and accessibility sizes and in dark mode; the Arms volume target sheet in lb and its band on the chart; the fold's in-between frames; the icon grid's six full rows; the calculator with a 35 lb bar reading 45 + 5 for 135; the bar choice ending in Other…; an equipment menu naming Dumbbell bench press and Bench Press (Dumbbell).
- Not checked: on a device; a kg library on screen (kg math is covered by core tests); Reduce Motion's fade on the fold; a Home Screen switch to the new greens; iPad. The double Dumbbell's cause in Spencer's own library is inferred from the code, since no backup of it is on this Mac.

## Set supersets, swap and drop fixes, part reps and hints, build 45 for Spencer only (December 13, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures` at `b9f27e1`.

- Added: a set can leave or rejoin its superset from the set badge's menu, and the round skips it while it is out; reps take a part rep such as 8.5 (whole-number keypads keep no decimal key); every area row on Progress > Muscles has its bar, with the target band once it has one; the gesture hints cover the holds and swipes added since Build 42; Discard Workout is now Cancel Workout.
- Fixed: swapping an exercise with sets already done keeps that card open above the exercise swapped in and scrolls to both; a drop set changed to Working loses its percentage, keeps its weight, and the set before it gets its rest back; a hint line on Progress or History leaving the screen no longer empties the page and drops the sheet a hold opened (seen as a blank Progress page on the first hold of a muscle, area or lift); spacing on the set table header, set group labels, number rows, Add Mini-set and cardio rows; a warm-up row with its percentage is 58 points tall instead of 88, with a small gap between the badge and the percentage, each in a target 44 points wide and at least 28 tall.
- `./scripts/check.sh`: 437 core tests passed. `swift test`: 17 app tests passed. The full UI suite passed, 99 of 99. Typecheck against the iOS simulator SDK was clean.
- Seen on screen with the sample library: Leave Superset in the badge menu and the out mark on the set; the reps keypad with its decimal key and 8.5 in the row; Cancel Workout in red; the Bench press card open with its done sets above Dumbbell bench press after a swap; done warm-up rows beside a done working set; a drop changed to Working at 195 with no percentage and the rest back on the set before it; the Arms target sheet from a hold with the page intact after Done; bars on every area row; the Muscles hint line.
- Not checked: on a device; Build 44 reading Build 45 data, checked only against a copy of the types; iPad regular width. A drop changed to Working keeps the drop's rep target.

## Goals, area targets and the Back and Shoulders split, build 44 for Spencer only (December 13, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures` at `20b1b20`.

- Added: a goal per lift and a body weight goal, set by holding a lift row, the card's figure or chart, or the body weight figure or chart; a weekly set target per area, set by holding the area row; Back split into Lats, Upper Back, Traps and Lower Back, and Shoulders into Front, Side and Rear Delts, with catalog lifts moved once on launch where their muscles are still the catalog's.
- `./scripts/check.sh`: 425 core tests passed. `swift test`: 17 app tests passed. The full UI suite passed, 95 of 95. Typecheck against the iOS simulator SDK was clean.
- Seen on screen with the sample library: the lift's hold menu with Set Goal, the goal sheet, the dashed goal line and "Goal 335 lb · 70 lb to go" on the Squat card, the body weight goal line and its remaining weight, the Back target sheet, and Back and Shoulders opening into their parts with the area bars and bands.
- Not checked: the migration on a real Build 43 library on a device, a body weight goal across devices (Settings do not sync), and Cardio goals (none yet).

## Review of the December 12 pass, and build 43 for Spencer only (December 13, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures`. Spencer asked for a review of the December 12 pass, which another coding agent made (`6ccbb30` plus uncommitted work, committed as `fc6064d`), then for its genuine fixes to ship and the rest to go.

- Six reviewers read the change by area against Build 42, and a second reader tried to refute each serious finding. The full record is `~/setform/reviews/astra-review-2026-12-13.md`.
- Kept: the save queue (a failed write is kept and retried, and Finish, Discard, Delete, import and Restore publish only after the write), the restore and delete fixes, the undo pill fix, the keypad and gesture rework, swap and Save to Plan fixes, import and export fixes, the app test target and the `--stress` check.
- Undone: the app-wide color change (Build 42's colors are back), the chart ids that made Progress charts cross-fade, Previous limited to the day's own plan (Build 42's fallback to the exercise's last sets is back), and drops worked from a back-off set (a drop is again a percentage of the working set).
- Fixed in the kept work: edits made after a library recovered from `.previous` now survive the first sync pull (a baseline of the recovered records tells them apart); the recovery flag is set only while device sync is on and clears when it is turned off; the automatic backup is still written while a recovery pull fails; Save to Plan after swapping away and back keeps the day's plan; Progress keeps an exercise's earlier workouts after its type changes; a Strong or Hevy re-import keeps a catalog lift on its exercise.
- `./scripts/check.sh`: 419 core tests passed. `swift test`: 419 core and 17 app tests passed. The full UI suite passed, 93 of 93, on the iPhone 17 simulator. Typecheck against the iOS simulator SDK was clean.
- The December 12 entry below was written by that agent. Its test counts match the code, and 1,000 stress seeds from 668500 passed in review. Its other figures (the sequence, locale, save and library counts, and the runs on four devices) rely on harnesses and fixtures that are not in the repository and were not reproduced.

## Prelaunch workout and touch checks (December 12, 2026)

Local changes on `claude/gestures` after `6ccbb30`. The shipping minimum stays iOS 18. No archive was uploaded.

**Launch blocker.** The [Privacy Policy](https://devouswitz.github.io/lifting-log/privacy.html) linked from Settings and the planned [Support](https://devouswitz.github.io/lifting-log/support.html), [Home](https://devouswitz.github.io/lifting-log/) and [Health Data](https://devouswitz.github.io/lifting-log/health-data.html) pages all returned HTTP 404. The drafts still need the developer name, support email, effective date and year. Verify the published pages before submission.

- Across simulator runs and targeted rechecks on iOS 27.0 and 27.1, all 93 UI scenarios passed on each of the iPhone SE (3rd generation), iPhone 17e, iPad mini (A17 Pro) and iPhone Duo cover display. Rechecks covered Undo after renaming a muscle, an exercise header behind the toolbar, and separate Done actions for the keypad and an expired rest.
- On the iPhone 17e, 92 of 93 UI tests passed together. SpringBoard took the rest of the warm-up minute to become idle, so the Lock Screen test missed the Add button. With a longer rest in the test, Add, Skip and Complete Set passed three consecutive times. The workout default is unchanged.
- Checked rapid repeated digits and corrections, plate and bar changes, decimal commas, assisted loads, reps before weight, range bounds, automatic and manual checks, swipes, drags and holds. Rotating an iPad with a trailing decimal kept the partial weight. Large text tests reached the bottom keys while the value stayed visible.
- Verified the workout pull gesture against the toolbar after rotation. The iPad portrait pull target had been 32 points low. The corrected target stays aligned with Finish and leaves both buttons reachable when the window controls shift the chevron. A list pull and short or diagonal title drags kept the workout open.
- Checked undo and relaunch with manually cleared, typed and suggested counts, interrupted rests, timed intervals, missed MYO sets, and edits to logged weights. The finish sheet and history agreed on the only timed set and the corrected load.
- All 408 core tests passed on the iOS simulator, with SwiftPM and via `./scripts/check.sh`. They also passed in 12 time zones, under Address Sanitizer and under Thread Sanitizer. SwiftPM passed 17 app tests for entry, records, timers, backups, restores and save failures. A separate run exercised 1,480 sets, including 373 prompts for missing weights and duplicate confirmations.
- Checked 20,160 sequences of built-in and custom reductions, plus 53,760 sequences of corrections. Repeated adds, editing the plan, saving it and reopening it agreed for both units, with and without barbell plate rounding.
- Forced failed writes at Finish, Discard and Delete. The original workout stayed open or in history and a retry succeeded. Tested 26 saves with 425 concurrent corrections and 52 competing Finish or Discard requests. Each workout was stored once with the latest corrections.
- Tested 29,736 signed and fractional loads across 1,062 installed locale formats. This caught direction marks on both sides of the minus sign. Displayed digits and signs now round-trip through the keypad and native field parser. Compared 360 live, reviewed and saved totals across both units.
- `./scripts/check.sh --stress 100000 668500` passed 100,000 disposable workouts with 100 mixed steps each. All 736,370 logged sets kept their IDs, weights, reps, RPE, duration and distance through backup, local sync and CSV round trips. Replay an individual case with `./scripts/check.sh --stress 1 <seed>`.
- All 21 build 42 library fixtures reopened in both versions with byte-identical backups. A 2,400-workout library with 31,791 sets passed validation and reload. Three local replicas converged across 1,200 independent workouts.
- In Files on the iPhone SE simulator, cancelling a restore left no replacement copy. Confirming it kept the previous library and reopened all 2,400 workouts. A malformed file left the original bytes unchanged. A separate import kept both assisted and added weights on relaunch and disabled re-import of the same workout.
- Exported and imported the 2,375 workouts with logged sets in the large library. All 31,316 logged sets kept the same id, weight, reps, RPE, time and distance after reopening. Re-import found no new workouts.
- Checked 34,560 imported plan weights in both units on cables and barbells. Warm-ups and drops keep their exact logged weight when converting to a percentage would round it away. Changing the exercise type or pinned note kept earlier workouts intact.
- Imported 48,000 sets from nested JSON with repeated workout titles, then with unique titles. Both preserved the signed loads and rep counts, used the latest workout per track and added no duplicates on re-import. Oversized fields, sparse columns and excessive expansion stopped during conversion.
- Checked 24 corrected workouts across three local stores sharing a folder, including restarts and a folder rename. A separate regression test switches folders mid-workout and checks the latest weight in the new backup and unchanged bytes in the old one.
- Built the macOS release, the unsigned arm64 iOS release and the unsigned device test targets. Checked the app, framework and Live Activity identifiers, versions and minimum OS, both privacy manifests, Health descriptions, alternate icons and App Intent metadata. Distribution signing remains unverified.
- Simulator accessibility checks cover hit regions, control descriptions and traits. Verify touch feel, haptics, VoiceOver, display contrast, Health, Watch, Live Activities and real folder sync on hardware. No iOS 18 through 26 runtime was installed.

## Release audit and fixes, build 42 for Spencer only (December 11, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures`. Spencer called this the full release branch and asked for stress tests of bugs, code quality and features, the App Store paperwork, and a build for him alone.

- Audit: reviewers covered persistence, sync, the engine, the workout, Apple Health, analytics, import and export, UI state, accessibility, compliance, design and code quality. Stress agents also ran scale tests (10 years of history), progression runs, simulator passes at the largest text size, and a completeness critic. A skeptic re-checked every finding against the code: 155 confirmed (2 blockers, 19 major, 134 minor) and 35 refuted. Both blockers were the paused-finish bug fixed in 49a6599.
- Fixes: 13 branches `claude/fix-*`, one per area, each from 49a6599 in its own worktree, with core tests that fail without the fix. An adversarial reviewer read each branch's diff, and a repair pass fixed what it found. All were merged here; the conflicts in Settings export, the CSV importer (duplicate checks from one branch, speed from another), device sync, the root tab and the iPad window were merged by hand.
- What changed for a lifter, by area (README and DESIGN describe each one):
  - Restore and export: the real reason a backup is refused; this device's settings and Health switches kept; the Device sync warning with a count; Export Backup while the library is unreadable saves the preserved file; refused files kept as `.unreadable-<time>`; files prepared off the main thread.
  - Sync: a restored or migrated phone takes a new identity and carries the clock on; newer-version fields kept; a lost replica resumes; renamed or deleted folders; local-date file names; a finished workout synced on leaving the app; fewer full passes.
  - Plans: Save to Plan keeps the working weight; percentages from the plan's weight; one plan per lift done twice; progression with percentage and fixed back-offs; deloads to the plates; the exercise timer logged at Finish; MYO clusters kept whole.
  - Entry: kilograms and a kilogram starter in metric regions; keypad sign and delete rules; the region's decimal separator; rest after skipped drops and mini-sets.
  - Workout: unlinking out of a superset; rest and record alerts open the workout; the last tab kept; Discard asks first; Lock Screen fixes; hints for VoiceOver; Edit Setup always reachable.
  - Apple Health: one copy and one calorie count per stretch of time; deletions retried; saved at Finish when no Watch is paired.
  - Progress: Muscles and Cardio weekly figures over the days with history; the lift card's default measure; records in linear time; layouts at accessibility sizes; Increase Contrast.
  - Import: no duplicates when the Program name is typed again; thousands separators; blank and duplicate columns; Windows-1252 and Mac Roman files; a 70,000-row limit (was 50,000); faster parsing.
  - New: delete a library exercise nothing uses; add an exercise to a finished workout in History.
  - App Store: privacy manifests for the app and LiftingCore; a Privacy Policy row linking to the hosted page; the Ko-fi row on the US storefront only; one window on iPad; Health permission text covers cardio.
- Minimum iOS is now 18.0. The critic found that the iOS 17 gesture fallbacks open a row on a back swipe and leave rows open past their actions, and no iOS 17 runtime is installed to check a fix. iOS 18 supports every iPhone iOS 17 does. Those fallbacks are removed.
- Left for after 1.0, with reasons in the fix reports: opening a CSV from Files, merging duplicate exercises, decoding the library off the main thread at launch (0.73 s at 10 years, behind the launch screen), whole-record last-writer-wins in sync, time-sensitive rest alerts (needs an entitlement).
- Checks: `./scripts/check.sh` 329 test cases, 0 failures. The merged branch before the iOS 18 change: UI suite 50 passed, 0 failed. Build 42 itself (iOS 18 minimum): UI suite 50 passed, 0 failed.
- Not checked: a real device (Health, the Live Activity, two-device sync, a restored phone's new sync identity), iOS 18 to 25, iPad after the single-window change, VoiceOver in use, the Privacy Policy link (its page is not published yet).

## Volume shares, build 41 for every tester (December 10, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures`, which becomes the main line: `claude/best-pass` and `codex/torque-workout` move to it, and Build 41 goes to the Beta testers group.

- Spencer asked for percentages in Volume as in Sets. Volume now opens with the same ring of each area's share, with the pounds or kilograms a week in its middle, and every area and muscle row carries its share of the volume. The ring takes a tap in Volume as in Sets.
- Checks: `./scripts/check.sh` 245 test cases, 0 failures. UI suite 48 passed, 2 failed on the first run: the Move and Rename tests searched every element by label for the undo pill while the sheet or alert closed, and the search timed out although the pill was on screen (a dump one second after the tap showed it). Both now find the pill by its identifier; they and the new `testVolumeShowsEachAreasShareInTheRingAndTheRows` passed twice in a row. The full suite was not run again after that test-only change.
- Not checked: Volume's ring with a single area, km, VoiceOver.

## Muscles follow their lift, RPE column, targets, bar on the plates line, rename muscles, picker hold, app icons, cardio track, build 40 on branch claude/gestures (December 9, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures`, private to Spencer on TestFlight.

- Spencer chose these from the customizability report:
  - past workouts follow an exercise's current muscle;
  - the RPE column only when wanted;
  - a weekly target for each muscle;
  - hold an exercise in the picker to edit it;
  - Drop and MYO counting, to explore;
  - a bar for each bar lift, after he asked whether every lift assumed a 45 lb bar (it did). He then asked for it in the plate calculator rather than in Setup and Edit Exercise, to avoid bloat;
  - renaming and merging muscles.
- Past workouts: a logged exercise counts toward the exercise's muscles as they are now. Relabeling Lat pulldown from Back to Lats moves its whole history to one Lats row. A workout whose exercise was deleted keeps what it recorded.
- RPE column: a hold on the column names above an exercise's sets offers Show Only When Used or Always Show (`Settings.rpeOnlyWhenUsed`). With it on, an exercise with no planned or logged RPE has no RPE column. RPE can still be entered in Set Details. The day editor always shows the column. A tenth gesture hint teaches the hold; a day leaves it out.
- Muscle targets: holding a muscle opens its lifts with a Weekly Set Target section above them: Low, High, No Target, and Use Default for a main muscle that has its own. The fields keep what is typed and save the two ends in order, so typing 14 into High never drags Low down through 1. Setting a target turns the bands on. Settings has Default Low and Default High under Weekly Set Targets.
- Drop and MYO: Settings > Drop and MYO Sets: Each a Set (default), Each Half a Set, or Once per Cluster (`Settings.clusterSets`). Muscle set counts are now fractional. A drop whose top set was skipped is its cluster's one set.
- Bar: a barbell or Smith machine lift can have its own bar (`Exercise.bar`, kilograms). Holding the plates line on its weight keypad offers the Settings bar or 0 to 60 lb (0 to 25 kg); the line then ends with the bar, as in "45 + 10 per side, 35 lb bar". It changes only plates per side and percentage rounding, never the weight logged. A change reworks the open workout's untyped percentage sets on that lift. Setup and Edit Exercise have no bar row. An eleventh gesture hint teaches the hold; a day leaves it out, as a day's keypad has no plates line.
- Rename muscles: swipe a muscle right for Rename inside Move. Every exercise naming it, primary or secondary, takes the new name, so its history follows; its area and target go with it. A name already in use merges the two into that muscle, which keeps its own area and target, and a duplicate secondary muscle is dropped. A chart narrowed to the muscle stays on it. The undo pill puts back the exercises, areas, and targets exactly.
- App icon: Spencer kept the barbell and dropped the green. It is now white on deep blue, with a blue bar on black as the dark-mode icon. Settings > App Icon offers all 20 colors from the comparison sheet as alternate icons (`ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS`). `scripts/icons/make.sh` draws every icon from `AppIcons.swift`, and the Settings tiles are drawn from the same list, so the two cannot disagree. `scripts/make-icon.swift` is replaced.
- Cardio track: Spencer asked to try a running track as Distance's hero, as the ring is for Muscles. Settings > Cardio Track offers Lap (default), Split, Lanes, or Off; Off is the screen as it was. Prototyped by an agent on `claude/track` (6d8cc67, 6bb5654, not pushed) and brought in as a patch, with the Settings row placed after Drop and MYO Sets. Not checked: VoiceOver in use, iPad, km, more than three cardio exercises.
- Exercise picker: a hold on a row opens Edit Exercise; a built-in exercise not yet in the library joins it when saved. A tap still picks.
- README: corrected "a percentage under the bar is the bar" to what the code does, which is to keep its own weight.
- Checks: `./scripts/check.sh` 245 test cases, 0 failures. UI suite 49 passed, 0 failed (`-collect-test-diagnostics never`). New UI tests: RPE column hold, plates-line bar, muscle rename and undo, picker hold, muscle target, app icon choice, cardio track tap. The built app lists 19 alternate icons beside AppIcon.

## Build 38 feedback and motion, build 39 on branch claude/gestures (December 9, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures`, private to Spencer on TestFlight.

- Spencer, on build 38:
  - the pinned note could not be reached, since a tap on it filled in last time's note;
  - the Duplicate tile was a rough square and the long swipe's takeover was not smooth;
  - a tap on the ring did not choose an area as a tap on the list does;
  - he wanted to choose which muscles sit under each area, perhaps by swiping;
  - the color choices are a nice touch;
  - the UI should move smoothly, for example the Muscles chart snapping from Chest to Core.
- Pinned note: the line had no tap of its own, so iOS gave a tap there to the nearest button, last time's note just above. That button's 44-point hit area also reached seven points over the line. The pinned line now takes a tap (and still a hold) to edit in place, and last time's note keeps to its own 30 points.
- Swipe strips: every action is a rounded tile, four points from the row and from the next tile, and the tiles grow with the swipe. Past the point of no return, the action that will run grows over the others as they fold away (they stay in place rather than being removed), and its icon keeps to the row's edge. Remove over an exercise name sits on the card's color.
- Muscles:
  - A tap on a slice of the ring chooses that area; a second tap shows every area again.
  - Every area stays a series of the chart, so a new choice moves the bars instead of redrawing them.
  - The choice is held as state, so the bars, the ring, the row washes, and the rolling figures animate together.
  - A swipe right on a muscle offers Move (a long swipe opens it): a sheet of the areas and Other in their colors.
  - A moved muscle counts in its new area in the ring, the bars, the list, and the lifts behind a row. The move is kept in Settings by the muscle's name, and the undo pill puts it back.
- Cardio pace counts only intervals that logged both time and distance, so a time-only cool-down no longer slows the Fastest pace tile or the Cardio list (`testCardioPaceLeavesOutIntervalsWithoutADistance`). Core tests: 240.
- Motion: most snapping came from writes made outside an animation (a `Binding(get:set:)` with `.animation()` drops its transaction). `Binding.animatedSet()` wraps those, and about 70 changes across Progress, Cardio, Body, History, the calendar, Train, programs, editors, Settings, and the workout and day cards now animate. The lift chart lost an `.id` that rebuilt it on every lift or plan change; its selection now resets on change instead. Cardio bars are keyed by period start and exercise, so they grow in place when the range changes. Typing, keypads, steppers, check marks, and scrub selection stay immediate.

- Tests:
  - 240 core tests pass under `./scripts/check.sh`, 2 of them new: a moved muscle counting in its new area, and cardio pace leaving out intervals without a distance.
  - The full UI suite, 42 tests, ran once with 40 passing. The two failures were in the tests and pass after the fixes:
    - The long-swipe Skip test: the pinned line's taller tap area put set 4 under the rest bar, so its tap landed on the bar's Skip. The test now scrolls the sets up first; in the app, the list still scrolls set 4 clear of the bar.
    - The Move test: it searched for the pill's label in one word order. A diagnostic run with screenshots every half second showed the pill on screen throughout. The test now searches for "Moved Biceps to Back", as the other undo tests search for their text.
  - New UI tests: a tap on a ring slice choosing an area and a second tap clearing it; a swipe right on a muscle, Move to Back, the fold showing it under Back, and Undo putting it back; a tap on the pinned line editing it while last time's note stays untouched.

Not verified: a physical iPhone, how smooth the new transitions feel on a device, VoiceOver on the ring tap and the Move sheet, and moved muscles on a second device (Settings stay on the device, as before).

## Skip, notes, and one Muscles screen, build 38 on branch claude/gestures (December 9, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures`, private to Spencer on TestFlight.

- Spencer: a swipe that strikes a set through instead of deleting it, better notes, the Muscles areas with their muscles indented under them, then "skip on a set basis for now" and the Volume redesign in his build without screenshots first.
- Skip is per set: a long swipe right skips a set, its strip names Skip and Duplicate, the forward mark restores it, and sets still unchecked at Finish are saved as skipped. The exercise header swipes right for Swap and Link only, as in build 37.
- Muscles: one layout for Sets and Volume, the ring, weekly bars stacked by area, and the list of areas with their muscles indented; a tap on a row shows it alone in the chart, a drag picks a week for the whole screen, every figure a week follows one rule, Volume rows read in weight with no shares, weekly set targets are a Settings switch that starts off, and a hold on a row lists the lifts behind it.
- Fixed while testing: a hold in the middle of the setup line was matched to the rest time just above it and opened rest settings, so the line now sits ten points clear; the header's three-action strip put its point of no return 17 points past its open position, which went away with the header's Skip.
- Tests: 238 core tests pass under `./scripts/check.sh`; the full UI suite, 39 tests, passes with no retries.

Not verified: a physical iPhone, the Lock Screen with a skipped set, VoiceOver, and the new Muscles screens beyond what the UI tests drive.

## Skip and notes, on branch claude/gestures after build 37 (December 9, 2026)

Branch `claude/gestures`. Core tests and type-checks only; the UI suite was not run for this entry.

- Spencer: Build 37 is a "MASSIVE improvement"; this round adds Skip and better notes.
- Skip: a set carries a skipped mark and Finish gives it to every set still unchecked. Swipe a set right for Skip and Duplicate, a long swipe skips, the forward glyph where the check was restores; an exercise's name swipes right for Skip, Swap, and Link or Unlink, and a long swipe skips every set still to do. Skipped sets leave the counts, are never the next set in the app, on a keypad, in a superset, or on the Lock Screen, start no rest, and count toward nothing. Every skip and restore goes through the undo pill.
- Notes: last time's note under today's (tap copies, hold pins); hold today's note to pin it under the plan's pinned note; hold the pinned line to edit it in place; a setup line per exercise for every day; the day's note read from the day at the top of its workout, no longer copied into the workout's note; History search reads pinned notes and setup lines; a lift's Results can show only workouts with a note.
- Core tests, 235 under `./scripts/check.sh`, 10 of them new: a skipped set leaving the count and never being the next set; an exercise finished with a set skipped, and one skipped whole with its logged set kept; a superset passing over a skipped partner; Finish storing unchecked sets as skipped with volume, the lift's history, estimated 1RM, and the CSV counting only the set done, and the mark surviving a backup and a sync; progression not judging a day with a skipped working set while skipped warm-ups change nothing; a skipped set's plan keeping its weight; the workout note starting empty; last time's note coming from the plan's last workout only; a pin adding a line and never replacing; setup surviving a backup and a sync and decoding from a save without it.
- The app type-checks for the iOS simulator. UI tests written and type-checked, not run: a long swipe right skipping a set, its counts, Undo, Restore, and the glyph; a header's long swipe right skipping an exercise; last time's note copied with a tap; today's note pinned with a hold; a setup line whose hold opens its editor. The test of a swipe right duplicating a set now long-swipes a logged set.

Not verified: the UI suite on a simulator, a physical iPhone, the Lock Screen with a skipped set, VoiceOver, sync of a skipped set between two real devices, and how the holds on a note and on the setup row feel beside the text field's own gestures.

## Gesture-first pass, build 37 on branch claude/gestures (December 8, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/gestures`, for Spencer to try before it joins `claude/best-pass`.

- Spencer: holds, swipes, drags and taps are the best part of the app; simplify by removing duplicate buttons, never a gesture or a capability, and clean up the warm-up rows in the ⋯ menus. A map of every control (~550) and a consolidation review are in ~/setform/delayer/; a gesture designer and a lifter-in-the-gym reviewer gave second opinions; the spec is ~/setform/delayer/GESTURES_SPEC.md.
- Workout: one undo at the bottom of the screen for a deleted set (which had none), a removed exercise, filling from Previous, a duplicated set, linking and unlinking, and a skipped rest, lasting until the next logged set; a logged set is not deleted by a long swipe; drag across the keypad's number to step it; Previous fills only sets still to do and its heading fills them all; swipe a set right to duplicate it; an exercise header swipes left to remove and right for Swap and Link or Unlink; hold and drag a set number to reorder sets; drag across the rest time to change it; pull the top bar down to minimize; one Warm-ups row and one fold row in the menus, no Plate Calculator or workout-level Warm-ups rows; Swap is off once every set is logged; Name and Note has Done; Set Details' Type converts as the set number's list does; swipe hints are taught by motion.
- Elsewhere: swipe the History calendar between months and tap the title for this month; one range control across Progress; tap the latest figure to cycle the measure; tap the body weight to log today's weigh-in; swipe Train's next workout to reveal Skip, with undo; Train's cards hold today's actions; New Program asks for a name; one Import in Settings and Copy Day for days; Delete Workout only in Edit; This Week chosen on Train; quick-add buttons assigned by holding them; Colors labelled; the saved plan is Plan Settings everywhere; dead code removed.
- Tests: 225 core tests pass under `./scripts/check.sh`; the full UI suite, 33 tests (16 new for the gestures and changes), passes. Two new tests first failed on their own setup, not the app: one held the hint line whose identifier also contains ".weight", and one swiped across a single day cell, shorter than the distance that turns the month.

Not verified: a physical iPhone, gloves or sweaty hands, VoiceOver, and how each gesture feels.

## Range sets without an assumed count, weights as last lifted, Save All to Plan, and a review, build 36 (December 6, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/best-pass`.

- Spencer: a 6–10 set with no exact count showed a grey 6 over 6–10 and logged 6 when checked, which Build 25 never did. Filling a count on check arrived in Build 26 and fell back to the bottom of the range, or an AMRAP goal, whenever last time's count did not apply, as after a weight increase. It now fills only last time's count at the same or a lighter weight; otherwise the reps box shows the target in grey and the check logs the set without a count. Core tests updated to match.
- Spencer: pounds should match the last session; Previous showed the weights last lifted, but the next workout started at older ones. Progression judged only working sets done at the planned weight and otherwise left the plan alone. A finished workout now leaves each set's plan at the weight it was lifted, storing a set's own weight only where it differs from the set before it, so a weight typed on the first set still flows down; the working weight moves to the first working set done when that set follows it, and sets entered at the old working weight move with it; at the planned weight, progression still decides. Core tests: 110 lifted where 100 was planned starts next at 110; a ramp of 100, 105, 110 with the first as planned starts next at 100, 105, 110; a fixed set and a bodyweight lift's added weight carry over; a back-off done after a skipped top set leaves the plan alone; sets entered at 100 each, done at 110, 100, 100, start next at 110, 100, 100. Spencer asked that each day keep its own weights and sets for an exercise: no two days share a plan, and a core test does the same exercise on two days with different weights, reps, and set counts, finishes one day heavier, and the other day still starts at its own weight, reps, and two sets.
- Save All to Plan in the workout menu does Save to Plan for every exercise at once, in workout order, all or nothing. A core test changes a weight, swaps an exercise, and adds one, then saves: the day holds the swap and the added exercise at the end, and the weight. Screenshot of the menu and the notice.
- A Fable review of builds 35 and 36 found and fixed: a back-off done after a skipped top set became the working weight; sets entered at their own weight all jumped to the first set's new weight; the `--demo` library compounded its weekly weight rise once plans moved; README and DESIGN still described assuming the bottom of a range; and History's Added Weight field still refused a minus where the region writes it as "−" (Swedish, Norwegian, Finnish) or adds a direction mark (Hebrew). Each core fix began as a failing test.
- Spencer suspected the rest ring did not move evenly. A UI run logged a warm-up with a 1:00 rest and captured the ring at 1, 15, 30, 45, 60, 90, and 120 seconds: nearly full at 0:58, three quarters at 0:45, half at 0:30, a quarter at 0:15, solid at Rest done. Every in-app path that logs a set (check, reps keypad, weight keypad, Lock Screen Complete Set) sets the rest's start the ring measures from. Not reproduced.
- Tests: 219 core tests pass under `./scripts/check.sh`; the full UI suite, 17 tests, passes.

Not verified: a physical iPhone, and the Lock Screen and Dynamic Island ring on a device.

## Bug sweep, build 35 (December 5, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/best-pass`.

A read-only-then-fixing review of the changes since build 28, workout logging end to end, and data safety. Each core fix began as a failing test.

- Cardio, All: with two cardio exercises first done in different weeks, the later one's bars were drawn at the start of the chart, so the headline and average read wrong totals. Build 34 started each exercise's weeks at its own first session while the chart stacks them by position; every exercise's weeks now start at the first cardio of any.
- Sync: every merge returned programs, saved days, warm-up presets, and set types in internal order, undoing the lifter's order, and the changed order made most local edits rewrite the library and a Recovery copy. A merge now keeps this device's order, with records new to it after. Order is not shared between devices.
- Save to Plan: a planned exercise removed from a workout and added back was put in the day twice. It now takes its own place back, and History no longer lists it as left out.
- Body weight ratio chart: at least 1 of room either side drew 1.50 to 1.65 on a 0.5 to 2.65 scale. The room is now at least 0.05 for the ratio, on the card, the lift screen, and Compare. Screenshot of the card.
- History, Edit: an assisted set's negative added weight rejected every keystroke and could only be retyped positive. The field takes one leading minus, on a keyboard with a minus key.
- History: moving a workout's date kept the body weight of its old date until the next workout or weigh-in; a changed date now refreshes it.
- README's paragraph on stored weights described per-lift units from builds 27 and 28; it now matches one unit from Settings.
- Checked and found sound: the finish sheet's duration, the unit migration, set types from rules, bests and rep records, the ratio and the Progress cache key, muscle areas for every catalog and default muscle name, the body weight chart, the keypad's grey base, running-workout records, save and restore, and CSV import.
- Tests: 213 core tests pass under `./scripts/check.sh`; the full UI suite, 17 tests, passes.

Not verified: a physical iPhone, and sync between two real devices.

## Headline after a week off, bars from the first workout, and the reps keypad, build 34 (December 5, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/best-pass`.

- Spencer's Muscles volume card read "0 lb, Week of Nov 22, down 100% on the week before": the headline started on the last full week, and he had not trained that week. Muscles' volume and Cardio now start on the latest week (or month) with any volume or cardio, and the caption names the period ("This week so far", "Week of Nov 15") without a percent change, which read a week off as a collapse. The average still leaves out the period in progress.
- A UI run imported workouts three and two weeks back and this week, none last week: the card read 6.2k lb, This week so far.
- Spencer suspected the same on months. The monthly bars (1Y, All) and weekly bars started at the range's start, so a year's range for a lifter who began in October held months of zeros before the first workout, pulling the monthly average down. Muscle volume and cardio bars now start at the first workout's week or month. A core test checks a range reaching a year back before the first workout gives one month, and that empty weeks after the first workout stay.
- Spencer: the one-tap counts on the reps keypad did not really work and were not needed; they are removed. On a grey value (a range set's count, a target RPE, a day's suggested weight), a step key now starts from it and enters the result solid. A UI run opened a range set's reps showing a grey 6, tapped −1, and the display read a solid 5.
- Tests: 210 core tests pass under `./scripts/check.sh`; the full UI suite, 17 tests, passes.

Not verified: a physical iPhone.

## Body weight ratio, and Weeks removed, build 33 (December 5, 2026)

iPhone 17 simulator (iOS 27.0), showcase library, dark mode. Branch `claude/best-pass`.

- Spencer asked for strength relative to body weight, such as 1.4×, wherever weight is tracked. A strength lift with a weigh-in logged offers Body weight ratio as a measure: each workout's estimated 1RM over the weigh-in in effect when it ended, or the first weigh-in for a workout before any, so one weigh-in gives the whole history a ratio. The card reads 1.68 × body weight with its change and best, the lift list shows the change as +0.17×, light days follow the estimates, Compare offers it to put lifts side by side, and the lift screen's Records list the best ratio with the body weight it was taken at. Without weigh-ins it is not offered.
- A core test checks the ratio divides each workout's estimate by the right weigh-in, including a workout logged before the first.
- Progress keeps computed charts until its source changes, and weigh-ins were not part of the source. A first weigh-in logged after every workout changed no workout, so the ratio would not have appeared until the next workout. Weigh-ins are now part of it.
- Spencer called Weeks the weakest part of Progress. Three read-only reviewers agreed it repeated totals shown elsewhere and that its percent change and flat average misled after a deload. A redesign (a week you open, with its workouts and records) was built and shown; Spencer then pointed out History's calendar already covers it: workout days, a Past Week comparison of workouts, rest days, sets, reps, duration, and volume, and each workout's records in the list. Weeks and its weekly totals are removed; Progress has Exercises, Muscles, Cardio, and Body.
- Tests: 210 core tests pass under `./scripts/check.sh`; the full UI suite, 17 tests, passes. Screenshots of the card, the lift screen, and Compare.

Not verified: a physical iPhone.

## Muscle areas and the body weight chart, build 32 (December 5, 2026)

iPhone 17 simulator (iOS 27.0). Branch `claude/best-pass`.

- Spencer saw Biceps, Triceps, and Arms as separate rows under By area. Areas came from a list of exact muscle names, so a muscle typed as Bicep or Tricep, or anything outside Legs and Arms, became its own area. Each muscle is now read by the words in its name into Chest, Back, Shoulders, Arms, Legs, Core, or Other, and singular names (Bicep, Tricep, Quads, Glute, Calf) take the plural spelling, so By muscle lists one Biceps. A core test covers the mapping; a UI run imported lifts logged as Bicep, Tricep, Arms, Chest, Quads, and Rear delts and showed four areas: Arms, Chest, Legs, Shoulders.
- Body drew its chart only from two weigh-ins in the range, so with one or none the tab had no graph. The chart now shows with one weigh-in as a solid point placed in the range, and an empty range says there are no weigh-ins in its place. Screenshots: none, one, and the showcase's 112 days.
- Spencer suggested a pie chart for sets. Muscles' Sets view draws a ring of each area's share with the total sets a week in its middle; each area keeps one color in every range, matched by a dot on its row. Screenshots in light and dark.
- Weeks and Muscles read "same as the week before" where they said "up 0%".
- Tests: 209 core tests pass under `./scripts/check.sh`; the full UI suite, 17 tests, passes.

Not verified: a physical iPhone, and Spencer's own muscle names.

## Progress: one chart system, records on the lift screen, and Weeks, build 31 (December 5, 2026)

iPhone 17 simulator (iOS 27.0), showcase library, dark mode. Branch `claude/best-pass`.

- Spencer asked for a better progress tracker, drawing on Strong and Hevy, while keeping the Progress card's graph system. Three read-only reviewers (a daily lifter, the data, the screen structure) proposed designs; the build follows where they agreed and leaves out what they showed would clutter or mislead: a configurable dashboard, tiles that repeat the segments, tabs on the lift screen, a records screen, range total tiles, best set volume, and a muscle radar.
- The lift's own screen now draws the Progress card (no lift menu or Details) with its measure and range shared, so Details continues the chart it came from; a day picker shows one day's plan. Under it, Records (best estimated 1RM, top or added weight, workout volume, most unassisted reps for bodyweight) and rep records as rows, each opening its workout, then results starred when they set a record. A core test checks the bests sit where History's records are, and that rep records leave drop and MYO mini-sets out.
- Weeks charts workouts, working sets, volume, or time per week (per month for All), with the average and the change on the week before; Body Weight reads Body so five tabs fit. The card shows the best in gold when the latest is not it, and records and best ever are judged across all programs, as History's are. A star in the lift list was tried and taken out: records include more reps at a weight, so it marked nearly every lift.
- Tests: 208 core tests pass under `./scripts/check.sh`; the full UI suite, 17 tests, passes. Screenshots of the card, the lift screen, records, results, and Weeks.

Not verified: a physical iPhone.

## Plain picker, a finish sheet that times the workout, and no captions, build 30 (December 5, 2026)

iPhone 17 simulator (iOS 27.0), showcase library. Branch `claude/best-pass`.

- Spencer, testing build 29: the swap picker was gross, with a tagline under its scope switch and a clashing background; the finish sheet showed 0s; the reps keypad's "lying leg curl, set 2, target 8–10" line was slop; take every such line out.
- Exercise picker: back to the build 25 layout (search, an All / Strength / Bodyweight / Cardio switch, one list, a swap's muscle first), on one Cards-colored surface; the built-in catalog is reached by search. Screenshot.
- Finish sheet: reproduced 0 s with two sets logged and the workout at 0:21. The time Finish was tapped lived in state only the sheet read, so the sheet saw the one from when the screen was first drawn. It is handed to the sheet now; the main workout UI test checks the duration is not 0 s. Screenshot: 28 s, 1,170 lb.
- Text: the keypads no longer show the exercise, set, target, or last time (VoiceOver still names the set). A read-only audit of every user-facing string listed captions, footers, and alert messages that restate, explain, narrate, or reassure; about 45 were removed or shortened. DESIGN.md states the rule.
- Save to Plan: Spencer swapped an exercise on leg day for today, chose Save to Plan, and the day kept the old exercise. Save to Plan wrote the sets to the swapped-in exercise's own plan without pointing the day at it. It now replaces the planned exercise in the day, and an exercise added today joins the day at its place; a core test covers both.
- Tests: 207 core tests pass under `./scripts/check.sh`. Full UI suite, 16 tests, on the build before the Save to Plan fix: 14 passed. The set type test tapped its own list row, which the cleanup had left named like the menu item, so the test now waits for the button to read Cluster; the drag test missed once under load. On the final build those two and a new UI test (a today-only swap kept in the day by Save to Plan, checked on Train) pass. Screenshots of the swap screen in light and dark.

Not verified: a physical iPhone.

## Custom set types from rules, and one weight unit, build 29 (December 4, 2026)

iPhone 17 simulator (iOS 27.0), a new device, showcase library. Branch `claude/best-pass`.

- Custom set types: Spencer asked for a few tools that can build every built-in type from scratch, on the existing page, without clutter. A type now has a weight rule (working, a percentage of it, a percentage lighter than the set before, none), reps, to failure, RPE, whether it counts, no rest before it, and following sets with their reps and rest. Each set maps to a built-in kind, so the engine is unchanged. A core test builds Warm-up, Working, Failure, Drop, and MYO from the rules and matches what the built-in buttons add, with the default setup and a changed one. A UI test builds a cluster type in the editor, puts it on a quick-add button, and one tap adds exactly five sets. Screenshots of the editor from MYO and Drop, the list, and a workout.
- One weight unit: Spencer found the per-lift lb | kg switch useless and asked for the unit to come only from Settings. The keypad's switch and the weigh-in sheet's are gone, every lift reads in the Settings unit, and a lift given its own unit by build 27 or 28 (on a phone, or synced from one) takes the Settings unit at launch with its plans' steps carried over. A core test covers a build 28 library with a kilogram lift mid-workout.
- A read-only review of the build found no ship-blocker. Six of its bugs are fixed, each with a core test: a type on the working weight keeps a bodyweight set's added weight; a counted type repeats the last work set's weight, as the built-in buttons do; lighter than the set before is a drop only with no rest before it, otherwise a back-off set that keeps its rest; two clusters added back to back stay two when the type is saved; changing the Settings unit carries every plan's rounding and progression steps; a substitute's plan uses the Settings unit.
- Known and left: a device still on build 28 that syncs with this build strips custom types' rules, so update every device; retyping a completed set changes its target, which progression then reads; retyping two sets to a lighter type gives both the same percentage rather than a chain; a workout left running across the update that holds a lift with its own unit loses its still-running question.
- Tests: 206 core tests pass under `./scripts/check.sh`. Full UI suite, 16 tests: all passed on the merged code before the review fixes. After them, 15 passed, and the set type test, first in the run, missed its first set once with the Mac's load average above 50 (other sessions and iCloud); alone it passed three times, and it now waits for the card's buttons.

Not verified: a physical iPhone.

## Compare Lifts, Muscles by area, and review fixes, build 28 (December 4, 2026)

iPhone 17 simulator (iOS 27.0), a new device, showcase library. Branch `claude/best-pass`.

- Progress > Exercises: Spencer asked to keep a chart of several lifts beside the one-lift card. Compare Lifts, first in the lift menu, charts up to six lifts in one measure with a legend that switches each line, and reads the chart lifts Build 25 saved. UI test: switch to Compare, hide and show a line, relaunch with Compare kept, back to one lift. Screenshots of the lift menu, the chart, and the lift switches.
- Muscles reads broad to specific: areas (Legs, Back, Shoulders, Chest, Arms, Core) with their share of the total, then each muscle; Volume lists them the same way. Screenshot.
- A read-only review of everything since build 25. Upgrade: libraries made by Build 25's own code (starter, demo, showcase, a running workout with a rest) loaded with identical counts and weight sums, and a Build 25 replica merged. No crash path found in the changed analytics and charts. Fixed, with a test: a barbell or Smith machine percentage under the bar was raised to the bar, so a 40 lb working set's 50% warm-up read 45 lb; it keeps its own weight now. Fixed: a History search left History opening in Log.
- Known and left: a device still on Build 25 that syncs with this build drops an exercise's kg unit (its weights are intact) and may stop syncing over an unlogged empty set until it is updated, so update every device. On the weight keypad, switching lb to kg after changing the number keeps the digits typed; an untouched value converts.
- 204 core tests pass under `./scripts/check.sh`. The full UI suite (15 tests) on the morning's new simulator, at a load average near 43 from other sessions: 13 passed; the hold-and-drag exercise test (a drag offset) and the Lock Screen buttons test failed. Run again alone, the drag test passed and the Lock Screen buttons test failed again; it also failed on a second new simulator at a load average of 260 to 400. Each time the Lock Screen still showed the rest and its Skip button after Skip was tapped, under iOS's "Allow Live Activities from Setform?" prompt, which appeared on the second new simulator as well. The same test passed twice earlier that morning on the first new simulator (alone, and in a full 14-test run). The app's repeated-tap guard limits only Skip and Complete Set, so the test's Add then Skip is not refused by the app. Cause not established: the Lock Screen redrawing slowly under load, or the unanswered prompt holding the activity's updates.

Not verified: a physical iPhone, including the Lock Screen buttons; the two-second repeated-tap guard on a phone that redraws the Lock Screen more slowly than that.

## Earlier data screens, one-lift Progress, and weights in kg, build 27 (December 3, 2026)

iPhone 17 simulator (iOS 27.1), showcase library. Branch `claude/best-pass`; not uploaded to TestFlight.

- Spencer preferred the build 25 History, workout summary, and Progress screens to build 26's redesign, so History and the summary are back as build 25 had them, with build 26's fixes kept underneath (remembered choices, Edit's Add Set, Remove Exercise and Duration, years on long chart spans, a lift in its own unit). Screenshot: the calendar matches build 25.
- Progress > Exercises: one lift at a time, chosen from the card's title or by tapping it in the plain list below; a big latest value, its change over the range, one line with a light fill, the best in gold, range chips, and Details. Muscles: one row per muscle with its bar and the period before. Every choice is kept. Screenshots in light and dark; tapping Bench press in the list loaded it into the card and scrolled up.
- Weights in kg: the weight keypad has an lb | kg switch that sets the exercise's own unit; 190 lb read 86.18 kg with kilogram steps and "25 + 5 + 2.5 per side makes 85 kg, not 86.18". Weigh-ins can be typed in either unit.
- The Live Activity kept a shorter height when it was first drawn on the dimmed Lock Screen, clipping its clock and buttons on wake; its buttons are now hidden but keep their space (seen dimmed and awake).
- 203 core tests pass under `./scripts/check.sh` and `xcodebuild test`. 13 of 14 UI tests pass. The Lock Screen buttons test fails: after Skip, the Lock Screen did not show Complete Set within 20 seconds, though the set state had changed underneath (a second tap ran Complete Set). The system log showed the activity throttled after a day of these tests on that simulator. Build 27 did change the button row (buttons kept at zero opacity on the dimmed Lock Screen). On a new simulator the next day both Lock Screen tests and the full suite passed; see build 28.

Not verified: a physical iPhone; Lock Screen redraw speed, which on this Mac at a load average near 285 (other sessions) took over six seconds after a button.

## Stress-test pass, build 26 (December 3, 2026)

iPhone 17 simulator (iOS 27.1), showcase library and the UI tests' own libraries. Branch `claude/best-pass`; not uploaded to TestFlight.

- Reviews: five read-only reviews (core training logic; data, sync, CSV and Health; the live workout; the other screens; competitors and research) and two hands-on reviews on the simulator. Every core defect they reported was reproduced by a failing test before it was fixed.
- Core and data, each with a test: a day with an untargeted set can start and be skipped; assisted and added bodyweight loads stay editable after Save to Plan; MYO or Drop replacing remaining work keeps logged sets in the day; deloads and percentage loads round down the same way everywhere; kilogram lifters get 2.5 kg steps and a 20 kg bar; drops chain off the drop before; Working after Failure is a plain set; superset rests keep drop, MYO and warm-up rests; an unchecked missed mini-set restores what it removed; progression is judged once per plan. Sync keeps record kinds from a newer build and can no longer stop for good over two devices' ordinary edits (a deleted day, the same set type or swap made on both); capture, merge and save re-encode only what changed (one change at 300 workouts: 131 ms to 7 ms). A watch workout spanning a lift and a later run is split; Setform's Health copy goes when sync removes its workout; history CSV keeps AMRAP targets; day CSV keeps an exercise with no sets; a Strong or Hevy file re-imported after a time zone change adds nothing; month comparisons use equal days on the last day of a month; a library too large to load is never saved, and the file is compact JSON.
- Workout: a range or AMRAP set shows in grey the count checking it will log (last time's reps at the same or a lighter weight, else the bottom of the range), on by default, Settings > Workout to turn off; target RPE is no longer logged as actual RPE; the keypad shows the target and last time, one-tap rep chips, 5 and 10 lb steps, and plates per side for barbell lifts; barbell and Smith machine percentages round to the lifter's plates; a set with no weight asks for one; the minimized workout shows the rest; rest end shows a banner with sound when the workout is minimized; a running rest survives swaps, warm-ups and links; records use History's record kinds; Undo notices stay eight seconds; Dynamic Type and 44-point targets across the set rows and rest bar.
- Lock Screen: −15, +15 and Skip during a rest, Complete Set between rests (Enter Weight when the set has no weight), Rest done without a tap, and a repeated Skip or Complete Set within two seconds ignored after the simulator was seen logging a set on a second tap while the Lock Screen redrew. App Shortcuts: Start Next Workout, Resume Workout, Log Body Weight.
- Progress: a Records card and one row per lift with the change over the range and estimated 1RM (no small charts in rows); exercise detail on estimated 1RM with a best line; Muscles by individual muscle against editable weekly targets, one window of whole weeks on every Muscles screen; Chart and Week layouts in Settings > Progress; every Progress choice kept until changed.
- History and Train: Start Workout at the top of the next day; the selected calendar day's workouts under the grid; Edit adds sets, removes exercises and changes duration; one notation for sets, durations and records; folder sync off the main thread.
- Library: 177 built-in exercises with primary and secondary muscles, added to a library on first use; the picker filters by muscle and equipment and lists recent exercises.
- 198 core tests pass under `./scripts/check.sh` and `xcodebuild test`; 14 UI tests pass, including new ones for the Lock Screen buttons and a set with no weight.

Not verified: a physical iPhone (the Lock Screen turning to Rest done while locked for a whole rest with no button pressed, button redraw speed, Always On, the Apple Watch Smart Stack layout, Siri phrases, red menu icons on iOS 26), two devices syncing, Apple Health on a device, an iPad, VoiceOver, and the Mac preview build. The showcase library's 3–5 s blank first launch on the simulator was not traced; a real launch decodes a six-year library in about 0.2 s.

## Warm-up rests, AMRAP history, new-day plans and dragging past an open exercise, build 25 (November 21, 2026)

iPhone 18 Pro simulator (iOS 27.1), starter library in a test data directory and the showcase library, scripted UI walker and the UI tests.

- Barbell row with only working sets: Set Details on set 1, Rest after this set 3:00, then Type changed to Warm-up. The warm-up editor showed Rest after "Warm-up default" and the load switched to % of working (screenshot). Before, the set kept the 3:00 chosen for working sets. Changing type in either direction, from the badge menu or the Type picker, now goes through one core function.
- Rest 3:00 on the exercise, then a warm-up from the quick-add button: Rest 3:00 and Warm-up 1:00 both shown; logging the warm-up started 1:00, logging working set 1 started 3:00 (screenshots). A warm-up added in a workout now joins the other warm-ups ahead of the working sets instead of the end of the list, so numbering and Add Set follow the shown order.
- Previous column and History: a set checked off without a rep count shows its own target ("BW × 8+" for an AMRAP set) instead of the 8-12 range kept underneath.
- An exercise added to a day it is not on starts from a copy of the plan it was last done with (set types, targets, loads, rests), so AMRAP sets and their Previous values follow it. Core test.
- UI test: with Bench press open, one set logged and more to go, the next exercise dragged onto the lower half of Bench press lands above it. It failed on build 24's drag code (the card stayed below) and passes now. Drops in the gap between cards land on the nearest card, and the dropped card moves into place in one motion.
- 127 core tests and 12 UI tests pass.

Not verified: a physical iPhone, and how the drop animation looks on a device (inferred from the code).

## Forgotten workouts and a name on the finish sheet, build 24 (November 19, 2026)

iPhone 17e simulator (iOS 27.0), starter library in a test data directory.

- A workout started 400 minutes earlier and last touched at 65 minutes asked on launch: "Upper is still running", no activity for 5h 35m, with Finish at 1h 5m, Keep Going and Discard Workout (screenshot).
- UI test: a workout moved six hours into the past asks on the next launch. Keep Going opens it and the finish sheet shows a duration in seconds, not six hours. Typing in the sheet's Name field saves the workout as Upper - Modified, on the saved workout and in History's Log. A second workout left the same way finishes from the question and leaves nothing running.
- Core test: the time kept is the time up to the last touch, the idle stretch is stored as one pause, and a paused workout or one with an exercise timer running is not treated as forgotten.
- 124 core tests and 11 UI tests pass. The UI tests ran from a copy of the project, built once and then run without rebuilding: xcodebuild pointed at this folder waited without end on a coordinated read of the project file, and under a plain `xcodebuild test` the first launch of a run sometimes opened the simulator's own saved library instead of the test's data directory.

Not verified: a physical iPhone, the question arriving while the app sits open for 45 minutes (the same check, started by a timer), macOS, and a TestFlight upload, which was not made.

## Start Workout at the top of a day, build 23 (November 17, 2026)

iPhone 18 Pro simulator (iOS 27.0), showcase library.

- A day opened from a program shows Start Workout under the title, above the day note, the gesture hint and the exercises (screenshot of Pull, and a UI test that compares the button's position with the first exercise).
- The double history import UI test failed once in a full run: the import sheet closed with the build-program switch still off, because the test's tap on the switch had missed. The test now reads the button's title to confirm the switch took before going on.
- 123 core tests and 10 UI tests pass.

Not verified: a physical iPhone; the Resume and dark appearance forms of the button on this screen, which use the same control.

## Separate plans for every day, and a defect sweep, build 22 (November 17, 2026)

iPhone 18 Pro simulator (iOS 27.0), showcase library and a fresh data directory, scripted UI walker and the UI tests.

- Import Day copies: Push imported into a new program, then its first working weight changed to 205 lb, rest to 2:00 and a set added. The original Push still read 190 lb, 3:00 and six sets.
- A program built from imported history twice shared its plans: the second program's day pointed at the first one's bench plan, the first program's weight became the later workout's, and its workouts moved to the new program. A core test reproduced all three. Now the second program gets its own plans and the first keeps its weights and workouts; a UI test imports two exports through the app and reads 40 lb in the first program's day and 45 lb in the second.
- A library that already holds a plan used by two days is separated when it loads, merges from sync, or imports a day CSV. The day that logged the plan last keeps it; the copy has the same id on every device, and loading twice changes nothing (core test).
- Program editor: Reorder now turns into Done and back, and a swipe on a day asks "Delete Pull?" before removing it (UI test).
- Found by reading and fixed, covered by core tests where the logic is in the core: the rest-end vibration going quiet after Done was tapped on a finished rest; "Record … × 0" for a set checked with no reps; records comparing the same weight reached two ways as different; a superset staying on a lift whose warm-ups were skipped; History naming an intermediate exercise after a swap back; an unchecked mini-set regrowing a finished MYO cluster; day CSV dropping an exercise's own warm-up and missed-target rests; starter exercises getting different ids on each install.
- Also fixed, by reading only: a muscle or cardio filter leaving Progress empty in a range without that muscle or exercise; exercise statistics reading 0 when a range holds only light days; the History log's date column at large text sizes; a calendar day staying selected after its last workout is deleted; VoiceOver naming a working set by its place among the warm-ups; "All sets logged" on the Lock Screen for a workout with no exercises.
- 123 core test cases, zero failures under `./scripts/check.sh` and `xcodebuild test`. Ten UI tests pass.

Not verified: a physical iPhone; the rest vibration itself (the simulator has none); the Progress, History and Lock Screen fixes above on screen; VoiceOver. Left as found: an imported exercise whose rows mix blank and filled weights can import as two exercises, and two devices that each installed before this build still hold separate copies of the starter exercises.

## Gesture hints, build 21 (November 15, 2026)

iPhone 18 Pro simulator (iOS 27.0), showcase library, scripted UI walker and the UI tests.

- A new workout showed "Swipe an exercise's name left to swap or remove it." under the totals, with a hand symbol and a close button. Swiping a header retired it and "Hold a reps box to set a target or a range." took its place.
- Holding a reps box, a weight, a set's number, the Drop button (choosing Drop Setup), and Rest each opened its sheet and retired its hint, in that order; after the sixth the line was gone.
- A day showed the weight hint next, without the reps hint.
- Settings > Gesture Hints off: no hint in the workout. Back on: the hints started over at the swipe.
- 116 core test cases, zero failures under `./scripts/check.sh` and `xcodebuild test`; the settings test now covers hints defaulting on, learned gestures surviving a save, and the toggle starting them over. Eight UI tests pass, including a new one for a hint retiring on use and on close. That new test failed once in the first full run (an exercise header was not found within five seconds) and passed alone and in the next full run; the tests' wait is now ten seconds. Mac preview compiles.

Not verified: a physical iPhone, VoiceOver reading the hint line, an iPad, and a cardio-only workout or day (its shorter hint list is by construction, not seen).

## Workout summary and Live Activity, build 20 (November 11, 2026)

iPhone 18 Pro simulator (iOS 27.0), showcase library, scripted UI walker and the UI tests.

- Summary: finishing a Push workout with Bench press 250 × 5 over a best of 190 × 7 opened the saved workout with "−18", "−1:05:29", and "−11,698 lb" under Sets, Duration, and Volume, "Compared with Saturday, November 7", and "1 record: Bench press 250 lb × 5 up from 190 × 7". The set's row carried a star. History already marked a record lift on its card; what is new is the comparison, the record list, and the star on the set.
- Lock Screen: after a logged set it showed the exercise, the next set, the countdown in the Rest color, and a bar that emptied. Skipping the rest showed the time trained and "1 of 19 sets"; pausing showed the time held and "Paused". Finishing cleared it.
- Dynamic Island: compact showed the countdown during a rest and "1/19" between rests; a hold expanded it to the exercise, next set, countdown, and bar.
- Rest end with the phone locked: the countdown stopped at 0:00 on time and the "Rest complete" notification arrived. The switch to "Rest done" is the system redrawing stale content; it had not happened 20 seconds after the rest ended and had by 60 seconds.
- A tap on the Lock Screen activity opened the app on the workout; with the workout minimized, `setform://workout` presented it again.
- Next set: logging a working set before the warm-ups showed a warm-up as next. It now follows the last logged set, so the next working set is shown.
- 116 core test cases, zero failures under `./scripts/check.sh` and `xcodebuild test`. Seven UI tests pass, including a new one that checks the Lock Screen during a rest, the link, and the Lock Screen clearing on Finish. Mac preview compiles.
- Release: the archive now contains `PlugIns/SetformLive.appex` (`local.lifting.app.live`). It is signed locally before the app, and `scripts/verify-ipa.py` checks its identity, version, and extension point.

Not verified: a physical iPhone (Live Activities and the Dynamic Island were seen in the simulator only), the system's first-run "Allow Live Activities" prompt being answered, the Lock Screen in light appearance, an iPad, and VoiceOver.

## UI tests and swap in saved days, build 19 (November 11, 2026)

The project now has a UI test target, `SetformUITests`, run with `./scripts/ui-check.sh`. Six tests, all passing on the iPhone 18 Pro simulator (iOS 27.0):

- Workout: header swipe, Remove with its notice, Undo, Swap to another exercise, a logged set moving the count and starting rest, Finish opening the saved workout with "Swapped Overhead press for Seated dumbbell press", and History's log row reading "1 change from the plan".
- Saved day: header swipe, Swap changing the day's exercise (new in this build; before, a saved day's swipe offered Remove only), Remove with its notice, Undo.
- Program import: a CSV opened the preview, Add and Make Current Program showed "Added Imported Block, now your current program", and Train showed the program and its first day. This closes the import notice left unverified in build 18.
- Hold and drag moved an exercise below its neighbour in a workout, and moved a warm-up below working sets in a saved day. This closes the drag reorder left unverified in builds 17 and 18.
- A set logged and the app killed at once: on relaunch the workout resumed with the set still logged, so the background save had already reached disk.

The unit test target had not compiled under Xcode since build 13: one assertion was too complex for the type checker. `./scripts/check.sh` never saw it because its harness is simpler. It is fixed and `xcodebuild test` now runs all 114 core tests, zero failures.

- Not verified: history (logged-set) import through the UI, which shares the import preview and notice with the program import tested here; a physical iPhone; VoiceOver.

## Feedback pass, build 18 (November 11, 2026)

iPhone 18 Pro simulator (iOS 27.0), scripted UI walker, showcase library.

- Previous values: an exercise added to a workout (Deadlift on a Push day) showed its sets from another day (130 × 5, 160 × 5, 195 × 5). Before, Previous was looked up only on the exact day track, so a swapped or added exercise, or one on a copied day, showed nothing.
- Record: logging Bench press 200 × 8 over a best of 190 showed the notice "Record: Bench press 200 lb × 8" and a star on the set's check.
- Exercise header swipe: a short swipe showed Swap and Remove with the exercise name still readable; Remove took the exercise out with a "Removed Overhead press" notice; Undo put it back in place with its sets (19 of 19 sets again); a long swipe removed outright. Checked in the workout and in a day.
- History: a workout with Deadlift added and Overhead press removed listed "Added Deadlift" and "Left out Overhead press", labelled the Deadlift card "Added to this workout", and its log row read "2 changes from the plan". Core test covers added, swapped, removed, undo, and reload.
- This week card: the heading menu switched between Training Days and Volume (55,883 lb with a bar per day).
- Complete Set When Reps Are Entered off: confirming 7 reps filled them in and left the set unchecked.
- Save Day Copy showed "Saved Pull to Saved Days".
- 114 core test cases, zero failures. Mac preview compiles.
- Not verified: the import notice and the renamed import buttons (the file picker was not driven; the notice uses the same path as the ones checked); how the set and exercise transitions feel in motion, which screenshots cannot show; a physical iPhone; VoiceOver.

## Launch polish pass, build 17 (November 9, 2026)

Run on the iPhone 18 Pro simulator (iOS 27.0, Xcode 27.1) with a scripted UI walker: an XCUITest that taps, types, drags, and screenshots from a steps file. Data sets: a fresh install, the showcase library, and a generated library of 440 workouts (about three years, a 4.3 MB file).

- Speed with long history, Release build, frame gaps logged by a display link:
  - Every edit used to encode, re-read, and write the whole library on the main thread: 85 to 117 ms per logged set or typed character with 440 workouts. Saves now run on a background queue; the same edits measure 0 to 5 ms, and the file and its `.previous` copy were confirmed on disk afterwards.
  - With Progress on screen or under the workout, every edit recomputed every record and chart: 370 ms to 1.5 s stalls. Progress history is now built once per change to history and each exercise reads only its own sessions; the same run measures about 100 ms a change against a 50 ms baseline that a fresh library also shows.
  - History under the workout stays at the baseline. The calendar counted workouts per day by scanning all sessions for each day; it now counts once.
- Fixes found by walking the flows:
  - The superset sheet in a day opened without its exercise selected, and on an already linked exercise offered Link instead of the group with Unlink. The sheet is now keyed on the exercise. Checked: preselected on first open, linked both, reopened to the group with Unlink Exercises.
  - Swapping to an exercise or equipment version with no working weight filled its sets with 0; they are now empty, as a new exercise's are (core test updated).
  - A day or Train row showed "0 lb" for an exercise with no working weight; it is now blank.
  - "Deload after 2 misss" in Plan Settings now reads "misses".
  - In kg, the rest row under an exercise wrapped "Warm-up" across two lines; the row now stays on one line.
  - A converted load opened on the keypad as 43.091; it opens as 43.09 (core test added).
  - A chart with one session labelled the same date twice; short spans now mark each day once.
  - Delete Workout at the end of a workout's screen sat under the minimized tab bar; it is centered.
  - Showcase runs lasted 8 minutes while logging 43; a session now covers its logged cardio time.
- Polish checked in light and in the app's Dark appearance: grouped volumes (39,360 lb), distance in place of "0 lb" for cardio workouts, set badges and Record marks in workout detail, the saved workout opening after Finish, the week strip and "Last done" on Train, one empty-state style across History, Progress, Muscles, and Cardio on a fresh install, keypad sheets sized to their keys, Swap Exercise and Drop Setup titles matching the menu items that open them, version and build read from the bundle.
- iPad (iPad Air 11-inch simulator): Train and Progress checked; pages keep a readable width instead of stretching.
- The Mac preview had stopped compiling when the distance unit was added: on macOS `extension Settings` extended SwiftUI's Settings scene. It names the core type now and `swift build --product Setform` completes.
- 112 core test cases, zero failures.
- Not verified: a physical iPhone; the system dark setting (the simulator ignored `simctl ui appearance dark`, so dark was checked through Settings > Appearance); Dynamic Type at accessibility sizes; VoiceOver; Apple Health and iCloud folder sync, which need a device; drag to reorder (the scripted drag did not start on a header); the save flush when iOS suspends the app, which was exercised only through the home button in the simulator.

Verified on October 18, 2026.

## Structural redesign (iPhone simulator)

- First iOS build and run: Xcode 27.1, iOS 27 simulator (iPhone 18 Pro Max), Debug, demo data. Every screen below was checked on iPhone in light and dark, not only in the Mac preview.
- Train: program row opens Programs; next-workout card starts and resumes; later days open a day screen. Make Next Workout from a day's menu moved Lower to the main card and wrapped the later days. The orphaned "+" menu and the Program/Templates switch were replaced by Programs rows, the day menu, and Start Empty Workout.
- Programs: native grouped list with load-by-tap, info button to the program, templates, New Program (checkmark template selection), New Template, Import from CSV. Program screen: numbered days with Next badge and swipe actions, Add Day, details, current-program state, duplicate, export, delete.
- Workout: Finish uses the prominent glass style; one column header; Warm-up and Working groups; inline note; Working and Rest tokens; Swap moved into the exercise menu; completed rows fill with the Completed color; solid floating rest capsule with ring. Keypad sheet is compact, names the set, and replaces the value on first key.
- Active workout appears in the iOS 26.1 tab bar accessory while minimized; earlier iOS versions keep a floating bar above the tab bar.
- Settings uses colored tile icons tied to the color roles; Plate Calculator is a pushed screen; Colors editor preview and per-appearance pickers checked in dark.
- Progress: program filter is a labelled toolbar menu; the create-exercise "+" was removed from Progress (exercise creation remains in every exercise picker); chart series use ten distinct colors.
- History month comparison shows value and change together; zero change reads "same".
- An independent review of the diff found nine issues, none crashing; eight were fixed: note keyboard now dismisses (scroll or keyboard Done), Colors saves on leaving the screen, the keypad accepts hardware keys and grows at accessibility sizes, Make Next Workout also loads that program, the rest ring keeps its scale across ±15 and reopening, Reorder's Done stays visible, and color data decoding drops unknown or malformed entries instead of rejecting a backup. Keypad entry (1, 2, 0 replacing 95) and the resulting set value were checked in the simulator.
- Custom set types (simulator): created Back-off (badge B, counts as working); long-pressed a workout quick-add button, swapped Drop for Back-off, and tapped it to add a B set copying the last working set. Core test covers save, uniqueness, counts-as changes updating prescriptions, live adds, volume, day and history CSV round trips, sync, deletion fallback, and older backups.
- Superset editor uses checkmark selection and rest steppers; a superset showed on the day screen and in the workout, and logging moved focus to the partner without the list jumping (the jump was a bug fixed in this pass). Programs > Exercises and its New Exercise row were checked.
- 61 core test cases, zero failures. Mac preview builds with Xcode's toolchain; the ManifestAPI workaround is no longer needed.
- Not verified: a physical iPhone, Dynamic Type at accessibility sizes, VoiceOver end to end, iOS 17-25 fallbacks on a device (they compile, but no older simulator runtime is installed).

## Polish and parity pass

- Parity: warm-up, working, drop, MYO, and failure sets all use the same target editor (No count, Reps, Rep range, AMRAP, RPE, time, distance, rest). Checked natively on a warm-up set. The live set menu is now identical whether opened by tapping the set badge or long-pressing the row. Previously each opened a different subset of actions.
- Prescription editor: Add Working Set copies the last working set's targets instead of a fixed 8-12 default. Add Warm-up Set goes after the existing warm-ups instead of at the top, matching the live workout. Rows show the resolved load, for example 47.5 lb (50%) × 5, using the live W1/1 badges. Checked natively.
- Fixes: the history calendar counted the rest of the current month as rest days (24 on Oct 18; now 11). The workout name field could not be cleared and retyped. Discard confirmation now appears inside the Finish sheet rather than after it closes. The working-weight sheet stays open on a failed apply. History edit allows deleting a logged set.
- Train: shows Resume Workout during an active workout instead of disabled Start buttons. Days without exercises show Add Exercises. The resume bar sits above the tab bar; it was below it on Mac. Checked natively.
- Copy: removed duplicated or filler text, including the repeated track chip on every exercise row in a day, Settings footnotes, and "day variant" jargon. Menus and buttons use consistent title case and icons.
- 59 core test cases, zero failures. Mac release build verified with Command Line Tools.
- Not verified: iOS compilation and iPhone layout, including the per-tab resume bar placement on iOS. Xcode was installed during this pass but its license had not been accepted, so no simulator run was possible.

## Linked training, presets, analytics, imports, and optional sync

- Core coverage now includes linked warm-up sequencing, transitions, round rest, uneven set counts, drop/MYO chains, unlinking/undo behavior, substitution, template copies, CSV/JSON persistence, named warm-up copies, live replacement retaining completed sets, and optional future scope.
- Native Mac: linked Bench press and Barbell row with 75-second round rest. Applied the named Descending preset (80%, 60%, 40%) to the Upper day. Warm-ups resolved against each exercise's working weight. Completing each movement's warm-ups focused the next warm-up panel; working sets alternated panels and started a 1:15 timer after a round.
- Native Mac: typed a 12.5% drop reduction and selected a 12-15 rep range. Preview showed 87.5% of working weight. Adding it live created an 82.5 lb drop from 95 lb, with optional actual reps. Live reapplication of a warm-up preset retained three completed warm-ups and the completed working set, replaced pending warm-ups, and left recurring prescriptions unchanged.
- Native Mac: created and saved the Descending preset through the set editor. The library exposed named presets, and program/day/live application used independent copies. Native data read-back confirmed percentages, completed sets, round rest, and drop targets.
- Muscle analytics rendered labeled bar charts and numerical distribution for logged sets and load volume, using program/date filters. Core checks cover warm-up/cardio exclusion, secondary half-set credits, muscle snapshots, and missing exact counts contributing no volume.
- External import checks cover Strong, Hevy, FitNotes, mapped CSV, flat/nested JSON, units, notes, durations, set types, source fields, deterministic duplicate detection, exercise matching, day-track independence, and program reconstruction. Native Strong import added a workout and reconstructed program while preserving existing data. The history title included the new program name.
- Native units check: selected kg for a Strong file with unspecified units. The expanded preview showed 60 kg as 132.3 lb and 45 kg as 99.2 lb. Saved data retained 60/45 kg, and program reconstruction used a 60 kg working load and 75% drop. The shared percentage editor rendered its typed value and stepper without duplicate field labels. Folder access survived relaunch, and its picker opened and canceled as one sheet.
- Native optional backup/sync: both switches began off. Selected a dedicated local test folder, enabled them, and verified a latest backup, daily backup, and per-device replica on disk. A second replica added a workout and named warm-up preset. The app deferred merging during an active workout, then retained both completed histories (33 workouts total), imported the second preset, kept lb as the local unit, and wrote recovery copies. Active-workout backups included the current checked sets and live-only edits.
- Core sync checks cover independent changes, deterministic concurrent resolution, tombstones, stale replicas, local preferences, warm-up presets, and atomic rejection of broken cross-record references. Same-record conflicts use one whole-record revision; recovery copies preserve the previous local state.
- All native feature checks used an isolated demo data directory. The regular user library and its optional-sync preferences were not changed.

Actual iCloud transport and physical multi-device delivery remain unverified. The native file picker reported insufficient iCloud upload quota on this account. Folder backup/merge behavior was tested through a local folder and two independent replica identities. iOS compilation and device checks remain deferred as below.

## Target and program refinements

- Explicit No count, Reps, and Rep range controls in the shared prescription/live target editor. Native warm-up editing changed 50% to 65% of 95 lb, resolving to 60 lb after rounding.
- Native range logging: one 8-10 target completed with no exact count; a second set recorded 9. The saved volume was 585 lb, counting only 65 × 9. An RPE-only set with no load or reps saved successfully.
- Native program filtering: selecting Test Program showed only its two logged exercises, including a 7 RPE record. Starter history stayed independent. The record sparklines were removed.
- Native history showed Test Program - Upper and Starter - Push titles. Rep ranges and optional exact counts appeared separately in the saved results.
- Core tests cover range-only and RPE-only completion, optional count entry, no invented volume or progression, target/actual separation when adding and substituting sets, program scope, snapshot names after program rename/removal, and CSV/JSON compatibility.

## Current redesign

- The official GreySkull LP by Nazim Ashraf App Store screenshots guided history and graphs. The current redesign used Codex implementation agents and direct native verification.
- Simplified Train: separate Program/Templates views, no duplicate next-day card, compact day previews, direct Start controls. Creating a custom template opens its editor.
- Native live panels: warm-ups and working sets are separate tables; completing five Bench press sets keeps the panel open by default. Opening Barbell row closes Bench press and preserves all five results. Live Drop and MYO controls create the expected rows and allow completion and notes.
- Native history: monthly calendar, previous-month deltas, selected-day filtering, dated exercise results, compact set details, editing, and a saved dated exercise note were checked. A graph link opens the corresponding day track.
- Native progress: separate Upper and Push lines, an independent newly recorded program track, latest/best/change values, date ranges, cardio minutes, and recorded-session values selected by clicking the chart were checked. Lines do not join independent variants.
- Native JSON and CSV import were both exercised from Settings after separating their picker presentation anchors. JSON restored the active workout; CSV previewed one program, three days, and 21 sets, then added and loaded it while preserving the active workout.
- Native substitution: Cable to Dumbbell to Cable restored the original 10 lb prescription and dated note, without borrowing an unrelated same-label 80 kg prescription.
- Dark home, workout, and chart layouts and both light and dark calendars inspected. History set rows expose one accessibility summary per row.
- Core regression coverage includes substitution families, copied-day independence, incremental history imports across backup/reload, older import mapping recovery, live-added exercise day scope with unsorted historical dates, and manual collapse state preservation.

## Earlier feature checks

- 59 core test cases, zero failures. The standalone harness runs the same test bodies as the Xcode XCTest target.
- Native macOS release build using the same SwiftUI views and training engine as the iOS target.
- Native UI: one-tap set completion, fractional weight editing, automatic rest, live drop sets, live MYO activation and mini-sets, changing mini-set count and rest, saving MYO settings to a single routine variant.
- Native UI and persisted file read-back: active workout survives process termination and relaunch with completed sets and MYO settings intact.
- Native UI and persisted file read-back: finish saves the workout and notes, then advances the next program day.
- Native graphs: Upper and Push cable lateral raise series displayed together; selecting Upper filters both the graph and session list to that variant.
- Native JSON export: the resulting file contained all 31 test sessions, the saved workout note, and the recurring MYO prescription.
- Native JSON import: the app previewed the correct counts, restored the exported data, and preserved the pre-import state in a separate local file.
- Native cardio: a timed run inside Lower starts, logs elapsed time, completes its set, and saves a dated exercise note.
- Light and dark layouts inspected in the native app.
- Xcode project and privacy manifest pass plist validation. The app icon is an opaque 1024 × 1024 RGB PNG.
- Preview binary links only Apple system libraries and frameworks. App source has no networking client or third-party dependencies.

- Native program UI: create and load a custom program from Upper/Lower templates; clear and replace its name; add a blank Sprints day; add a cardio exercise; save that day as a template.
- Native CSV export/read-back: the custom program file contained all three days, seven exercise slots, 21 prescribed sets, and four percentage warm-ups.
- Native CSV import: preview showed the correct program/day/set counts; Add and Load created a new program with disjoint day/variant IDs and preserved the 30 existing test sessions.
- Native collapse: completing all five Bench press sets collapsed its card, expanded Barbell row, and retained all completed values. Collapse All and manual reopening worked. The same states survived process termination and resume.
- Native live targets: changed one Barbell row set to 80% working weight, RPE 7, and 15 seconds rest. Persisted read-back confirmed the current workout changed while the saved variant retained its original targets.
- Native final toolbar: workout options and Finish are both visible; saving the workout advances the imported program to Lower. Loading Starter and switching back retained the imported program's second-day position.
- Native error recovery: importing a malformed CSV from the Programs sheet displayed its error inside that sheet and preserved program/history data.

Current redesign tests used `--demo` in memory. Earlier feature tests used isolated `--demo --data-directory <test-folder>` data. Regular launches do not load test sessions. A CLI-seeded file under the iCloud Documents workspace stalled during startup file access; importing that same file through the native picker succeeded. User data was not changed by these tests.

## Not yet verified

- iOS compilation, simulator execution, iPhone layout, keyboard behavior, Dynamic Type extremes, device haptics, background notification delivery, and signing.
- Xcode is absent on this Mac. Only Command Line Tools and the macOS SDK are installed. No iPhone SDK or simulator is available. The user chose to continue with the Mac preview; iPhone testing is deferred.

The iOS app is not installed on an iPhone or distributed through TestFlight or the App Store.

## Scope

The implemented app covers the requested substitutions, independent day variants, flexible warm-ups, per-exercise notes, local storage, mixed cardio, drop sets, and MYO reps. It also includes ordered programs, reusable day templates, independent copies, day/program CSV sharing, additive history CSV import, editable exercises, rest timers, plate calculation, progression rules, graphs, history editing, and backup/restore.

Not included: Apple Watch support, Health integration, variant merging, schedule calendars, or equipment-specific inventory counts. Proprietary/encrypted competitor backups, including GreySkull-specific binary/cloud backup formats, have not been validated. Folder sync runs while the app is open; active workouts and device preferences do not merge across devices.

## Pass of 2026-10-18 (requested fixes)

Checked on the iPhone 18 Pro Max simulator (iOS 27) with demo data; 63 core test cases, 0 failures.

- Finish: saving a workout started from a day screen returns to the Train cover.
- Program screen: the name is the large title and renames in place ("Starter" to "Starter Plus"); Details is now Notes. The day editor uses the same title.
- Programs Edit shows delete and reorder controls on day templates as well as programs; swiping a template shows Duplicate and a red Delete with confirmation.
- Skip Workout on the next day: confirmation names the following day; History shows the day as Skipped with every set unchecked; the calendar marks it with a dashed ring; it is not counted as a workout, in muscle totals, or as the Previous value.
- Move Later on the next day made the following day next; Move Earlier is disabled for the next day. Core test covers moves across the wrap.
- Calendar: the month list under the calendar is gone; tapping a day lists that day only. "Compared with September" opens Past Week, Month, 3 Months, Year; Past Week read "Oct 12–18 compared with Oct 5–11".
- Average volume by muscle per workout appears under the comparison with deltas and bars.
- Hide from Progress (long press on a record, or the exercise menu) removed Triceps pressdown from the chart, legend, picker, and records; Hidden exercises lists it with Show.

## Apple Health (2026-10-20)

Core tests (68 cases, 0 failures) cover matching a watch workout and summing a warm-up plus a strength workout; never saving over another source's workout, including one without calories; waiting before saving; deleting only Lifting's copy when a watch workout appears later; unlinking and relinking; skipped and old sessions; validation; health values left out of folder sync while a merge keeps each device's own; and CSV round trip.

Checked on the iPhone 18 Pro Max simulator (iOS 27) with ad hoc signing and the HealthKit entitlement:
- Turning on Add Calories showed the Health permission sheet for Active Energy, Workouts, and Heart Rate, then the data range step.
- A workout logged in Lifting from 4:51 to 4:51 PM matched a 4:46 to 4:53 PM workout entered in the Health app with 210 calories. History showed "210 kcal" on the log row and "210 kcal · Health" in the workout. Health still showed a single workout with its 210 calories.
- With Save Workouts on (test launch with `--health-save-delay 20`), a session at 5:05 PM with nothing else recorded was saved to Health as Traditional Strength Training from Lifting.
- A 5:04 to 5:07 PM workout with 150 calories was then entered in Health. On returning to Lifting, Health went from three workouts to two: Lifting deleted only its own copy, and both other workouts kept their calories (360 total). The session showed "150 kcal".
- The Mac preview builds with Apple Health excluded.

Watch-shaped workouts (2026-10-20). A test helper app saved workouts the way the Workout app does: a separate source, an Apple Watch device, per-minute active energy, and heart rate samples every 30 seconds. Health computed the workout totals from those samples. Times below are 5 PM local; every workout Lifting saved was read back from Health with its source.
- Lift, then run on the watch, in one Lifting session (5:25 to 5:29): the strength workout (120 kcal) and the run (90 kcal) both counted. The workout showed "210 kcal · 133 bpm average · Apple Watch" with a line for each. Lifting saved nothing.
- One watch workout left running across two Lifting sessions (Lower 5:30 to 5:32, Push 5:32 to 5:35), 60 kcal burned in the first and 140 in the second: Lower showed 60 kcal and Push 140 kcal. The earlier session kept its 210. Lifting saved nothing.
- The watch recorded only a run at the end of a 7-minute session: Lifting saved strength training from 5:36:32 to 5:42:20, ending where the run began. The run was untouched, and the session showed its 40 kcal.
- A session with only a Run was saved to Health as Running.
- Found and fixed during this pass: a watch workout ending within 10 minutes of the next session counted toward both. Each workout now counts once, split by when the energy was burned.

## Apple Watch check on real devices (not yet run)

No iPhone or Apple Watch was available while building this, so it has only been checked in the simulator. To check it on a real iPhone paired with an Apple Watch:

1. In Xcode, select your team under Signing & Capabilities (the HealthKit capability is already declared), choose the iPhone, and Run.
2. In Lifting, open Settings > Apple Health, turn on Add Calories from Apple Health, and allow Workouts, Active Energy, and Heart Rate. Leave Save Workouts off for the first lift.
3. Start a Traditional Strength Training workout on the watch, then start the day in Lifting. Lift as usual. End the watch workout, then tap Finish and Save Workout in Lifting.
4. In the Fitness app, check that the day shows one strength workout from the watch, with its calories and heart rate unchanged.
5. In Lifting, open History. The workout should show the watch's calories and average heart rate within a minute or two. If not, leave and reopen Lifting to make it check again.
6. Next time, turn on Save Workouts and lift without the watch. About 10 minutes after Finish (with Lifting open or reopened), Fitness should show one Lifting strength workout.
7. Lift with the watch again with Save Workouts still on. Fitness should show only the watch workout; Lifting should not add a second one.
8. Optional: on the watch, record strength training and then a separate run during one Lifting session. Lifting's workout detail should list both, and Fitness should show only the two watch workouts.

Report anything that differs, especially how many minutes the watch workout took to appear on the phone. The 10-minute wait before saving assumes the watch syncs within that time.



## Pass of 2026-10-23 (Torque 1.0 build 3)

83 core cases pass, with all earlier feature tests retained. Release simulator and arm64 archive builds pass. Tested isolated iPhone 17e/iOS 27 and iPad mini/iPadOS 27 sessions: template batch add, shared weights/warm-ups, live shadow weights/header sync, short/full swipe deletion, rep target range editing without replacing logged reps, default collapse/focus, pause/restart/save, and a delivered background reminder opening the matching workout. Tablet portrait/landscape picker search and multiselect passed. The largest accessibility text size exposed wrapping issues that were corrected. macOS logging/save and workout toolbar actions were verified.

The bundle/storage identities are unchanged. Exact reps, ranges, AMRAP, no-count, RPE/time/distance, all load rules, progression, warm-up presets, Drop/MYO/custom types, substitution scope, linking, templates, import/export, history, analytics, sync and Health remain available. The global template collection is under Programs > Saved Days.

Physical phone/Watch checks remain unrun. The native hold-and-drag UI could not be exercised with a sustained touch drag through the automation interface; the reorder mutation is tested, with Move Up/Down retained. TestFlight distribution status is recorded separately in the release deliverables.

Distribution IPA verification checks its signature, original bundle identity, exact build number, and HealthKit entitlements. A negative check rejects an export missing HealthKit. Fractional CSV pause boundaries have a regression test so timestamp precision cannot reject a valid paused workout on import.

## Pass of 2026-10-23 (Torque 1.0 build 4)

86 core test cases pass, retaining prior coverage. Added checks cover independent weight chains across templates, workouts, JSON and CSV; explicit anchors and progression; and advanced target edits preserving manually entered results. The old exercise-wide mutation API was removed after its callers were replaced. Optional per-set overrides retain compatibility with older saves and CSV files.

On the iPhone 17e simulator, the template and live chains were checked through native UI: 100/100/100, then 100/110/110, then 105/110/110. The first working set updates untouched percentage warm-ups. Save Weights to This Day and finishing retained 105/110/110, with explicit anchors only on the first two prescribed sets. Exact reps and ranges remained separate; increasing an exact target now clears its former equal ceiling. Program Duplicate/Delete remain in the row context menu and program details; deletion uses a centered confirmation with Cancel. Reorder is available when multiple programs exist, without competing swipe/edit backgrounds.

Number fields now use shared native controls with select-all on initial focus and full-row form hit areas. The single-value editor retains adjustments and supports decimals, clearing and paste. iPad mini portrait, dark appearance and maximum accessibility text were inspected. A wrapped fractional adjustment was fixed with two columns at accessibility sizes and a scaled value field. The native Mac preview accepted and saved 102.5, including inherited weights and rounded warm-ups.

Day and workout menus contain their own scope; exercise linking and configuration live on exercise menus. Exercise weights are derived, read-only summaries, including mixed-weight ranges. Native exercise drag/drop is shared by days and active workouts. Move Up/Down remains as accessibility actions on headers and was exercised in the simulator. Sustained touch dragging and physical iPhone/Watch behavior remain unverified through this automation interface. No claim of physical gesture verification is made.

The iOS simulator build and device Release archive pass. The exported distribution IPA passes signature, bundle identity, build number and HealthKit capability verification. All test data is isolated; user workout data was not changed. See the build 4 release report for distribution status and measured package sizes.


## Build 5 interaction polish

All 93 core cases pass, including the prior 86 regression cases. New cases cover keypad replacement, zero/decimal/clear input, category spelling and backup compatibility, equal elapsed calendar comparisons across daylight saving, short/leap months, future months, unknown rest days, unique workout days, and every quick-action assignment in backups.

Observed on isolated iPhone 17e and iPad mini simulators running iOS/iPadOS 27: restored keypad; first-digit replacement; valid dismissal saves; explicit Cancel discards; independent weight propagation and warm-up recalculation; template range editing from 8–10 to 9–12; direct set-type choices; custom equipment creation through nested navigation without premature parent saving; persistent shared quick-action assignments; No data for empty rest-day history; session state retained after app update and relaunch. Inspected portrait, landscape, light/dark appearance, and the largest Dynamic Type size. Fixed warm-up badge clipping found during review.

Both simulator and device Release builds pass. The exported build 5 IPA passes signature, identity, and HealthKit entitlement checks. No third-party dependencies or category-storage migration were introduced. Calendar summaries and day sets are computed once per render instead of repeatedly for each displayed statistic/day. Shared draft, load, set-type, and quick-action controls replace repeated implementations.

Physical-device gestures, VoiceOver speech, external iPad keyboards, older supported OS versions, live watch/Health sync, and notification delivery were not retested in this pass. Existing code and core coverage for these features remain. No Mac-specific release was prepared. See the interaction-polish release report for final TestFlight status and measured sizes.


## Build 6 Setform UI refinement

All 94 core cases pass, retaining the prior 93. The additional warm-up application test covers the built-in scheme without creating a library record, independent copies, completed live warm-ups, future-plan scope, backup validation, and atomic rejection of invalid input. No schema migration or third-party dependency was added.

Observed through native simulator UI on iPhone 17e and iPad mini running iOS/iPadOS 27: one direct Add Exercises control on an empty day; immediate single addition; ordered two-exercise batch addition; notes persisted after real keyboard entry; new exercise category selection returns to the uncreated parent draft, and Create adds once; template weights 100/110/110 with only two explicit anchors and matching warm-ups; changed MYO preview dismissal adds no sets; rep ranges retain both bounds across set navigation; Exact reps replaces one selected range without changing later ranges; accessible set reordering retains targets; advanced set details remain reachable.

A sustained simulator click exposed the parent row context menu intercepting rep holds. That menu was removed, child hold gestures received priority, and a sustained click then opened Rep Target directly while a tap opened the numeric range editor. Duplicate Set remains in the template badge chooser, deletion remains a swipe and accessibility action, and set reordering has its own mode. Live actual time/distance remain in Set Details as well as accessibility actions.

Live keypad navigation saved actual reps 10 and 12 while keeping targets 8–12 and 9–15 and all completion markers empty. App updates and relaunch retained the test days, notes, weights, exercise order and active session in isolated data directories. iPad portrait, landscape, dark appearance and maximum text size were inspected; numeric value scaling at accessibility sizes was corrected. Physical touch dragging, VoiceOver speech, external keyboards, older OS versions, Health/watch integration and notification delivery were not retested. Existing core coverage and integration code remain.

Existing editor dismissal and explicit creation/batch confirmation share DraftEditor. Saved-plan editing reuses the main exercise card instead of a second set table. Unchanged mutations skip validation, disk writes and activity/sync scheduling. No runtime speed claim is made without a benchmark. Bundle identity, local storage and sync paths remain unchanged; the installed name is Setform. See the release report for signing, package sizes and final TestFlight availability.

## Build 7 mechanics pass (October 25, 2026)

104 core test cases, zero failures; 10 new cases cover AMRAP targets and progression, Drop and MYO setup resolution, set conversion, the missed-mini-set rule and its undo, body weight volume and sync, signed and duration keypad entry, equipment families and slot swaps, collapse re-arming, and assisted-load CSV round trips. The iOS simulator Debug build and an unsigned Release device archive (build 7) pass.

Observed on the iPhone 17 simulator (iOS 27) through XCUITest driving the installed app with showcase data:
- Keypad: confirming reps with the checkmark completed the set and started rest; Next Set logged W1 and W2 in turn; four working sets entered through Next Set completed, and Bench press collapsed only after the keypad closed.
- Auto-collapse: a finished exercise collapsed; on the next exercise, a set changed to Failure and another removed with a full swipe still collapsed when the rest were checked; reopening a finished exercise kept it open.
- Rest: holding the rest bar's step buttons offered 5 seconds to 1 minute and 30 seconds applied; the rest token opened the m:ss keypad with presets and 2, 0, 0 read 2:00.
- Equipment: the menu listed Barbell with new versions; choosing one swapped the exercise for today, kept completed sets on the original, and showed an empty weight rather than 0. The day editor swapped a slot to Dumbbell row.
- MYO from the set badge turned set 3 into a 15+ activation with four 0:20 mini-sets; the Drop button added a drop in one tap; holding it offered Drop Setup and button choices.
- Bodyweight: Dip took +25 on one set, showing BW for the others; Progress > Body Weight logged 180 lb.
- Warm-up badge and percentage now share one compact cell.

An independent review of the diff found eight issues; all were fixed with regression tests (assisted loads in CSV import, undoing a missed mini-set, body weight on synced or imported workouts, drop conversion keeping an entered load, legacy MYO quick-add choices, AMRAP copies starting empty, the ± key replacing the value, and AMRAP misses counting toward deloads). Sync now keeps record kinds it does not recognize instead of rejecting the merge; devices on build 6 or earlier still reject weigh-in records, so update every device.

Release: the unsigned archive was signed locally with `Resources/Lifting.entitlements`, exported for App Store Connect with automatic signing on team VFT92SUD4D, passed `scripts/verify-ipa.py --build 7` (signature, identity, HealthKit), and was uploaded to App Store Connect on October 25, 2026.

Not verified: a physical iPhone, VoiceOver, accessibility text sizes, older iOS runtimes, and iPad.

## Build 8 (October 25, 2026)

110 core test cases, zero failures. New cases cover warm-up and missed-target rest (including supersets and the MYO exemption), ordering exercises as logged (never inside a superset), rep targets following down, failure goals that keep their range, Save Changes to Plan, collapsed mid-workout adds, and warm-up volume.

Observed on the iPhone 17 simulator (iOS 27) through real touch paths:
- Hold-and-drag reorder: three drags in a row moved cards correctly, including after a reorder and for an exercise added mid-workout; a header tap still collapses and expands. The previous system drag and drop failed intermittently in the same session, which matched the reported bug.
- Exercise picker: two exercises ticked (numbered 1, 2) and added in that order with the checkmark; the second arrived collapsed.
- Rep target keypad: set 1 changed from 8–12 to 10–15 and sets 2 and 3 followed.
- Rest: Bench press shows Rest 3:00 and Warm-up 1:00; a warm-up started a 1:00 rest; at zero the bar turned solid with Rest done and Done.
- Order as logged: checking Bench press's first warm-up moved it up behind Cable curl.
- Finish from a day page returned to the main Train screen. Day pages now open by a fixed day, and finishing clears the Train path.

Found and fixed during testing: the simulator's notification service stalled, and because rest alerts were scheduled synchronously on the main thread, logging a set froze the app. Rest alerts now run on a background queue with a generation check. An independent review found ten issues in the build 8 changes; all were fixed except one kept by design (Save Changes to Plan keeps a MYO cluster shortened by a miss).

Not verified: a physical iPhone (gestures, haptics, scrolling while a card is lifted near the screen edge), VoiceOver, accessibility text sizes, and iPad.

## Build 9 (October 25, 2026)

110 core test cases, zero failures.

Observed on the iPhone 17 simulator (iOS 27) through real touch paths, in the Push day editor with Bench press expanded:
- Scrolling: a vertical swipe that starts on a set row scrolls the page. The row's swipe-to-delete drag had high priority and captured vertical drags; it now runs alongside the scroll view and the first direction decides.
- Set reordering: holding the 50% warm-up badge and dragging it below working set 1 moved it there, and dragging it back restored the order. Holding a badge without moving opened Set Details; a tap opened the Set Type list. The first attempt failed because the badge's button gesture outranked a drag attached outside it; the drag now sits on the badge beside its tap.
- Rep target keypad: Range shows Minimum, Maximum, and Exact. Typing 5 in Exact turned 6–8 into 5 for set 1, and later sets with the same target followed.
- The exercise menu no longer lists Add Warm-up or Reorder Sets.

Not verified: a physical iPhone, VoiceOver, accessibility text sizes, and iPad.

## Build 10 (October 25, 2026)

111 core test cases, zero failures.

Observed on the iPhone 17 simulator (iOS 27) through real touch paths:
- Scrolling: in the Push day editor, a swipe that started on a collapsed exercise header did not scroll, while one that started on a set row did. With the header's hold-to-drag turned off, the same swipe scrolled, so the cause was SwiftUI's LongPressGesture inside a scroll view (making it simultaneous, or delaying the drag, did not help). On iOS 18 and later the hold now uses UIKit's long press recognizer, which runs alongside scrolling; scrolling pauses only while a row is lifted. After the change: header swipes scroll, a header hold-and-drag moved Incline dumbbell press below Cable lateral raise and back without the page moving, a header tap still expands, a badge drag moved a warm-up into the working sets and back, and holding a badge without moving opened Set Details with no type menu.
- Live set rows are spaced 8 pt apart, as in the day editor (were 2 pt).
- Workout menu: Cancel Workout opens "Cancel this workout?" with Discard Workout and Keep Workout.
- Warm-ups: after applying Standard to Bench press from Apply Warm-up Preset, Overhead press's menu offered Apply Standard: 50%, 70%, 85%, and one tap took it from 3 sets to 6.
- Plan Settings names the off state None instead of Manual.
- Supersets move as a block. Found during testing: dragging Incline dumbbell press between Cable lateral raise and Triceps pressdown split their superset. Now a drag on either member lifts both, a drop on a member lands before or after the whole group, Move Up and Move Down step past a group, and members that drifted apart are gathered when the group moves; a new core test covers each case for days and the live workout. Observed: the same drag now put Incline press after the pair, and dragging Cable lateral raise to the top carried Triceps pressdown with it.

Not verified: a physical iPhone (scrolling and drag feel), VoiceOver, accessibility text sizes, iPad, and the iOS 17 fallback path.

## Build 11 (October 25, 2026)

111 core test cases, zero failures.

The warm-ups redesign approved from the mockup. One Warm-ups sheet replaces Apply Warm-up Preset, Save Warm-ups as Preset, Remove Warm-ups, and the old preset editor; warm-up sets get a trimmed details screen. The approved mockup also had a checkmark in the sheet's toolbar; it was left out because it duplicated the Apply button.

Observed on the iPhone 17 simulator (iOS 27):
- Bench press's menu in the Push day editor lists Plan Settings, Superset / Circuit, Warm-ups…, and Remove Exercise.
- Warm-ups… opened with Current, Standard, and New chips; Standard's rows showed 50/70/85% as 97.5, 135, and 165 lb against 195 lb working; Bench press was preselected.
- Selecting Overhead press changed the button to Apply to 2 Exercises; changing W3's reps to 3 on the keypad showed Save as New Preset; saving named the preset and selected its chip; applying gave Bench press W3 85% × 3.
- Holding the W3 badge opened the trimmed details (85% of working, 165 lb, 3 exact; rest, type, folded RPE/time/distance; Delete Set). Delete Set removed W3 with no error.
- Holding the orange Warm-up label opened the sheet with the last-applied preset selected.
- Settings > Warm-up Presets > New preset opened the sheet with a name field, one row, and Create Preset disabled until named.
- In a live workout, holding W1 opened the same trimmed details with 97.5 lb under 50%; Delete Set removed it with no error.

Not verified: a physical iPhone, VoiceOver, accessibility text sizes, iPad, and scrolling that starts on the Warm-up label.

## Build 12 (October 25, 2026)

111 core test cases, zero failures.

- The live Warm-ups sheet no longer has "Also save to the day". It did save to the day, but nothing on screen showed it, and Save Changes to Plan in the exercise menu already copies the live sets, warm-ups included, back to the day.
- Keypads center their value. The Clear button (and ± on signed values) shared the value's row and pushed it left; they now sit over equal side margins. Observed on the iPhone 17 simulator: the Percent of Working Set keypad shows 50 centered.

Not verified: a physical iPhone.

## Build 13 (October 25, 2026)

112 core test cases, zero failures. The new case covers light-day detection (a 60% deload is flagged, a normal dip is not), rep records (only counts that add information), weekly volume buckets (empty weeks kept, totals match the muscle summary), and the 7-day body-weight average.

The Progress redesign, kept in the existing layout. Observed on the iPhone 17 simulator (iOS 27) with showcase data, which now includes 16 weeks of weigh-ins:
- Exercises: "4 of 6 lifts" charts Leg curl, Squat, Bench press, and Overhead press, with Calf raise and Leg press available but off. End labels 265, 190, 110, and 100 sit at their lines, the close pair nudged apart. Tapping Leg curl in the legend hid it and left the other three colors unchanged. Bench and Squat 5/3/1 deload sessions show as hollow rings off their lines.
- Records: Deadlift reads "195 lb × 5, Best 305 lb × 3"; current records read "★ Record" instead of repeating the number.
- Bench press detail: the Bench track's two 110 lb deloads are off the line, and Latest/Best/Change read 180/180/+25 (previously 110/180/−45). Volume shows vertical bars with the light days faded. Rep records show only counts that add information.
- Muscles: average sets a week as rows with the previous period's mark (1M: Legs 27.8, before 23.8). The first attempt compared against a period that was mostly before the showcase history began and read "before 6.5"; previous periods now count only weeks with history and are dropped under two weeks. Volume opens on the last full week (116k lb, up 15%), with a 69k weekly average that leaves out the week in progress; an earlier attempt opened on today's empty week and read "0 lb, down 100%".
- Body Weight: 181.6 lb, 7-day average 181.4 lb, down 0.2 lb a week, with weigh-ins and the average line for 1M and All.

Not verified: a physical iPhone, dark mode on device, VoiceOver, accessibility text sizes, and iPad.

## Build 14 (October 26, 2026)

112 core test cases, zero failures. The showcase test now checks that run pace gets quicker over the weeks and that weekly cardio distance adds up to the logged distance.

- Distance unit: Settings > Distance Unit (km / mi), independent of the weight unit, following the region until set (miles on the US simulator). Distances stay stored in meters; the workout column, keypad, set details, history, summaries, and Progress all read and type in the chosen unit. Switching to km in the simulator changed the Run detail from 4.97 mi and 8:50 /mi to 8 km and 5:29 /km at once.
- Pace: a new metric for cardio, in minutes per km or mile, drawn with faster higher. Best is the fastest session, and change reads −0:36 /mi for the showcase runs.
- Progress > Cardio: weekly or monthly time or distance bars with the average and the week in progress left out of it, chips for All cardio, Run, Row, and Bike, and each exercise's latest session (4.97 mi · 43:52, 8:50 /mi) with totals. A cardio exercise's screen opens on distance, drawn as bars per session.
- Exercise screens color their tracks from the first color (Run was pink, taken from its position across the whole app).
- Showcase data gains 16 weeks of Sunday runs and conditioning every other Wednesday; the program's next day is unchanged.

Not verified: a physical iPhone, logging a new cardio set in miles on device, VoiceOver, and iPad.

## Build 15 (October 26, 2026)

- Swipes that start on a value box scroll. Every hold-for-settings spot (weight, reps, percent, rest, the set badge, a warm-up label) used SwiftUI's long press, which held the touch so the list never scrolled. On iOS 18 and later it is now a UIKit long press that gives way once the finger moves; iOS 17 keeps the old gesture. In the simulator a swipe from a reps box and from a weight box each scrolled the full distance, holding a reps box opened Rep Target and not the keypad, and a tap still opened the keypad.

Not verified: a physical iPhone and iOS 17.

## Build 16 (November 6, 2026)

112 core test cases, zero failures. The showcase test now checks that per-session cardio totals match the logged distance and the charted pace.

- Expanded exercise cards: swipes that start anywhere on a set row scroll. Each row's swipe-to-delete was a SwiftUI drag running alongside the scroll view; on iOS 18 and later it is now a UIKit pan that only starts for a sideways move, the same approach as the exercise-card headers. In the simulator, slow finger-paced drags starting on a row's previous column and on a reps box scrolled the workout up and down, a sideways drag starting on a reps box revealed Delete without opening the keypad, and the trash removed the set.
- Charts: the Exercises line chart and the Muscles and Cardio bar charts select by tap or a sideways slide; a vertical drag that starts on a chart scrolls the page with the selection kept.
- Cardio: All cardio stacks each exercise's time or distance in a fixed color (Run, Bike, Row in the showcase) with a matching dot on its row; one exercise keeps its color. A cardio exercise's screen adds Bests (longest 4.97 mi, longest time 43:52, fastest pace 8:50 /mi for the showcase run). Records list Bike as 6.29 mi · 20:00 with Longest.

Not verified: a physical iPhone, iOS 17, the day editor's swipe-to-delete (same component as the workout), and dark mode for the stacked colors.
