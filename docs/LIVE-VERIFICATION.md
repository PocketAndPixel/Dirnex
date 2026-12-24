# Live verification

Traps met while checking a change in the running app. CLAUDE.md loads this file in every session,
so a trap goes here only if it can bite any live run; one tied to an area goes under that area in
[NOTES.md](NOTES.md), which is read by area. Moved out of NOTES.md on 2026-10-01.

- **`defaults import` does not remove keys absent from the imported plist.** Measured 2026-10-21:
  importing an empty plist into `app.dirnex.Dirnex` left all 68 keys in place. A backup import alone
  therefore cannot remove keys an experiment added. With every Dirnex quit and a verified backup
  saved, clear the domain with `defaults delete app.dirnex.Dirnex`, then restore it with
  `defaults import app.dirnex.Dirnex <backup.plist>`. Export again to check the restoration.
  `scripts/check_defaults_unchanged.py <before.plist> <after.plist>` compares every key by content,
  including JSON inside data values; a byte comparison can mistake JSON object key order for drift.

- **A plain launch of the Debug build writes to the shared defaults domain, even when it is killed.**
  Measured 2026-10-22 over five launches by path, each stopped with `kill`. The domain gained a window
  frame. Frecency rose by one per launch for each folder the restored tabs opened, with new access
  times. Sparkle's `SULastCheckTime` moved, and a restored tab lost its cursor. Export the domain
  before, compare after with `scripts/check_defaults_unchanged.py`, then `defaults import` the
  backup and `defaults delete` the keys it added. Importing alone leaves an added key in place. That
  works with the release copy still running, as long as only the run's own keys moved.
  - **So does the app test suite.** Seen 2026-10-24: after two full `xcodebuild test` runs and a few
    single-suite ones, `SULastCheckTime`, `Dirnex.frecency` and `Dirnex.tabs.left` had all moved.
    Restore after the suite, not only after the live run, or the next backup carries its drift.
  - **Marking rows in a live run shortens the saved undo journal.** Seen 2026-10-25: mark changes
    are undo entries that share the journal's 50 slots and are never saved, so a run with eight of
    them saved the file operations eight entries shorter, and the defaults check named
    `Dirnex.undoJournal`. Nothing was undone, and the import puts the entries back.

- **A tab seeded with `defaults write -string` is silently not restored, because `TabPersistence`
  reads `data(forKey:)`.** The pane falls back to Home, the app looks perfectly healthy, and nothing
  logs — so the gesture under test runs against a *local* row and reports whatever a local row does.
  Seed with `-data <hex>` (`python3 -c "print(open(f,'rb').read().hex())"`). Cost two runs on M24
  Slice 7, and the tell was a **false witness**: the throwaway server's log showed sessions, which
  were the probe's own earlier `sftp` calls rather than the app's — this file's own rule that a
  session count is not evidence, met from the other side. Read the pane's *backend* instead, which
  one `NSLog` in the gesture answers outright.
  - Order matters as much as the encoding: **Dirnex rewrites its session on quit**, so a seed written
    while the app is still running, or before a quit that has not finished, is overwritten by the
    state being torn down. Quit, wait for the process to be gone, *then* seed, then launch.
  - **The container needs its `activeIndex` too.** `Dirnex.tabs.<pane>` is `{"tabs": […],
    "activeIndex": n}`, and `activeIndex` is a required `Int`. Seen 2026-10-22: a `-data` seed holding
    only `tabs` failed to decode, the pane opened at Home in silence, and the app had overwritten the
    key by the time it was read back. Copy the saved container and change the tab inside it.

- **A measurement about a *TCC-shaped* behaviour needs its fixture chosen as carefully as its
  launch, and this Mac happens to carry the control already.** M26's whole subject is that
  `FileManager.trashItem` refuses an item inside a File Provider domain only when the app is its own
  TCC responsible process — so the run has to be LaunchServices-launched (`open`), since a
  shell-launched build borrows the terminal's grant and passes whatever the code does. That much is
  recorded in NOTES.md ▸ The Trash. The half worth keeping *here* is the fixture: with the fix, F8 deleted
  **6 of 6** across Box, OneDrive, Dropbox, streaming Drive, mirror Drive and iCloud; with
  `LocalBackend`'s default performer reverted, **1 of 6** — and the one that survived is the point.
  **Google Drive in *mirror* mode is a positive control that costs nothing**, because
  `<mount>/My Drive` is a symlink out to `~/My Drive`, so a file "in Drive" is an ordinary local file
  outside every domain and takes `trashItem` in *both* builds. Had it failed alongside the other
  five, the run would have been measuring a broken app, a bad path or a wedged AppleScript rather
  than the routing; passing in both directions is what makes the other five a measurement of the
  provider branch and nothing wider. Two Drive accounts of different modes is not a setup anyone
  arranged — check what the machine already has before building a control.
  - **The gesture is drivable headlessly because move-to-Trash does not confirm.**
    `AppPreferences.confirmTrash` defaults **off** (it is an opt-in "Ask before moving items to
    Trash"), so `deleteSelection` reaches `runDelete` with no sheet — which is the difference between
    this and the family above that ends in a sheet nobody can click. `reveal "<path>"` then
    `run operation "file.trash"` over the `.sdef` verbs runs the whole shipped path per item. Read
    the preference before assuming a delete is unreachable; ⇧F8 and every *permanent* delete do
    confirm, and are not drivable this way.
- **A copy built under a bundle id of its own leaves a running Debug build and the shared defaults
  alone, and there is one such copy: `app.dirnex.Dirnex.live`, built in `build/live-copy`.** Done
  2026-11-10 with Oleg's Debug build up: `xcodebuild build -derivedDataPath build/live-copy
  PRODUCT_BUNDLE_IDENTIFIER=app.dirnex.Dirnex.live CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual
  DEVELOPMENT_TEAM= ENABLE_HARDENED_RUNTIME=NO`. Nobody has to quit, nothing lands in
  `app.dirnex.Dirnex`, and computer use and AppleEvents reach it by its own id. Seed
  `Dirnex.pref.hasSeenFirstRunTour` and `Dirnex.pref.hasSeenFullDiskAccessOnboarding` true, or the
  first-run flow covers the window. Afterwards `defaults delete app.dirnex.Dirnex.live`, so the next run
  starts empty, and **keep `build/live-copy`**. Stop it by a PID read back with `ps`: `pkill -x Dirnex`
  takes the other copy too.
  - **Never a new id or a new folder per check.** Oleg's rule, 2026-11-11. Eight checks had each picked a
    name (`.m38check`, `.m38s3`, `.m38s6`, `.pindrag`, `.quota`, `.s3search`, `.sftpspace`,
    `.nasshares`), and macOS keeps a record of every one, among them Local Network rows that macOS 26
    cannot remove (below). A Debug launcher's UUID follows its build folder and stays the same across
    rebuilds, so one id in one kept folder is one app to macOS. Two checks that need a copy at once run
    one after the other. A check on the LAN does not use the copy at all: it runs in `build/debug-dd`.
  - **A film opened in the copy's Quick View plays at once, out loud.** Seen 2026-12-13: Settings ▸ Panels
    plays movies on their own by default, and a fresh domain has the default. Seed
    `Dirnex.pref.quickViewAutoplayMedia` false, and play only a clip with no sound track (`ffmpeg -map 0:v
    -map 0:s -c copy`). In the header, ▶ means playing and ‖ paused.
  - **It does not leave Application Support alone.** Found 2026-11-10: `~/Library/Application
    Support/Dirnex` is the same folder for every bundle id, and every launch prunes its `ArchiveUndo`
    store against *its own* journal (`ArchiveUndoStorage.purgeUnreferenced`). A copy's journal is
    empty, so its launch deletes every snapshot the real build's undo stack names. That day the store
    was already empty (its folder unchanged since the day before), so nothing was lost. Before
    launching a copy, list the store, and copy its files aside if there are any. Better, gate the purges in
    `AppDelegate` on the same variable as `cloudPlaces()`: on 2026-12-22 the store held four snapshots and
    the preview cache 45 files, and both compared equal after the run. A copy stopped with
    `kill` also leaves its `gm-<id>.sock` there; `lsof` says which socket nobody holds.
    - **Nor the remote preview cache.** Found 2026-11-21: every launch removes
      `$TMPDIR/DirnexRemote` (`RemoteFileCache.purgeTemporaries`), and a copy launched by Oleg's
      user shares that `TMPDIR` with the release build he has open. So the copy's launch takes
      whatever his app had downloaded there, a server file open in F4 for write-back included. That
      day his app had nothing open in it (`lsof`), and what the folder held before is unknown.
      Before launching a copy, list `/var/folders/…/T/DirnexRemote` (the app's `TMPDIR`, from
      `ps eww`, not the shell's) and check `lsof -p <his pid>` for it.
      - **The app test suite leaves files there too, so a full folder is not his.** Seen 2026-11-24:
        104 files, all `report.pdf` and `a.txt` in folders dated during that day's test runs, and
        the copy's launch emptied it. `ditto` the folder aside before the launch and back after it
        costs nothing whoever wrote them.
      - **`TMPDIR` in the copy's environment does not move it.** Seen 2026-12-22: launched with `open --env
        TMPDIR=<scratch>`, the copy still removed the real `DirnexRemote`, since `NSTemporaryDirectory()`
        ignores the variable (a six-line `swiftc` program answers the same). `CFFIXED_USER_HOME` did move
        Application Support, and not the defaults, which stay in the copy's own domain. So gate the purges
        in `AppDelegate`, or `ditto` the folder aside.
  - **Its first launch asks macOS about every cloud provider, on Oleg's screen.** Seen 2026-11-10: the
    copy showed no window, its main thread sat in `open` under `CloudStorageMounts.entryDirectory`, and
    he got "“Dirnex.app” wants to access files managed by “Box”", one per provider, which screenshots
    leave out. A new bundle id has none of the grants the real one holds. For a run that needs no cloud
    row, add a temporary env-gated `return []` at the top of `SidebarViewController.cloudPlaces()` and
    launch with `open --env`, then take it out. For a run that does need them, tell him first.
  - **A rebuild asks again, not only a first launch.** Seen 2026-11-14: `build/live-copy`, launched many
    times before, rebuilt for M39 Slice 12 and opened by path, raised the prompt again within three
    seconds (`TCCAccessRequestIndirect` for each File Provider domain in the log, a `UserNotificationCenter`
    alert in front). An ad-hoc signature's designated requirement is its code hash, which every build
    changes, so a grant answers for one build. Put the env-gated `return []` in before *every* build of
    the copy that does not need a cloud row, and quitting the copy does not take a prompt already up.
  - **The `return []` alone was not enough: seed the copy away from Home too.** The same day, with it
    in, a launch still asked. The copy opens at Home, whose cloud symlinks and seeded Desktop and
    Documents favorites reach the providers. Seeding both tabs at the fixture and `Dirnex.favorites` to
    the fixture alone (`-data`, with the copy quit) made a launch with no request in the log
    (`function=TCCAccessRequestIndirect` counts them).
    - **A copy whose pane opens on `~/Movies` asks for Media & Apple Music.** Seen 2026-11-20 for M42
      Slice 3: with the left tab seeded at `~/Movies`, the copy logged `AUTHREQ_PROMPTING` for
      `kTCCServiceMediaLibrary` seconds after launch, before Quick View opened or any input arrived,
      and it was allowed 4.8 s later. `~/Movies` holds the TV app's `TV` folder; which read set it off
      was not traced. Seed a folder outside `~/Movies` and `~/Music`, and grep the log for
      `AUTHREQ_PROMPTING` after a launch: this one was a plain `TCCAccessRequest`, so a count of
      `TCCAccessRequestIndirect` misses it.
      - **A hard link brings a film out of `~/Movies` without a copy, unless the film is immutable.**
        Done 2026-11-20 for M42 Slice 4: `ln` of the 10.5 GB film into a git-ignored `build/` folder
        made a fixture the copy played across two launches with no request in the log. Removing the
        folder put the original's link count back to 1. Another series' episodes refused it with "Operation
        not permitted": `ls -lO` shows `uchg` on them. Leave the flag alone and pick another file.
    - **A tab seeded inside iCloud Drive asks too, and the log words it differently.** Seen
      2026-11-21 for the M42 cloud-placeholder check: listing a folder under
      `~/Library/Mobile Documents` at launch logged
      `Prompting for access to indirect object iCloud Drive by Dirnex.app`, with
      `UserNotificationCenter` in front, and Oleg answered it 4 s later. A count of
      `AUTHREQ_PROMPTING` gave 0. iCloud Drive is a File Provider domain like the others, so tell him
      before such a run, and grep for `Prompting for access` as well.
    - **An AppleEvent sent to the copy logs one too, so read the target before counting.** Seen
      2026-11-18: after a launch with no request, each `osascript … run operation` logged a
      `TCCAccessRequestIndirect` in the copy, 15 lines across the two sends. Each named
      `com.anthropic.claude-code`, the sender, as `target_identity`, and was granted in 13 ms with
      nothing on screen. So a nonzero count after a run driven by AppleEvents is not a provider prompt
      until its `target_identity` says so.
  - **With Oleg in a full-screen Space, the copy's menu reads as disabled and its verbs take the
    front.** Seen 2026-11-15: the copy's window was off-Space and not main, so `app_menu` refused
    View ▸ Quick View Panel as disabled, and `app_bring_to_current_space` cannot move a window into a
    full-screen Space. `run operation "view.quickView"` worked and put the copy in front, and so did
    a background click on the header's Page button and most `app_key down` presses on its file list.
    Scrolling the preview did not. Read `lsappinfo front` after every step and put his app back with
    `open -b`.
    - **Seen again 2026-11-18, with two more limits.** Edit ▸ Undo and File ▸ Edit File… were refused
      as disabled, and `run operation "edit.undo"`, `"edit.redo"` and `"file.editNew"` ran them. Once
      the window was off-Space, `app_type` into its sheet was refused and so was
      `app_bring_to_current_space`, which ends a background run. A quit is refused (`-128`) while a
      sheet is up, so stop the copy by its PID.
  - **`open -g` still put the copy in front.** Seen the same day, launched with `--env`: `lsappinfo
    front` named `app.dirnex.Dirnex.live`. So did a background double-click on a row, and F5's
    conflict dialog. Check the front after each, and put Oleg's app back with `open -b`.
    - **So did a background `AXPress` that raised or answered a sheet.** Seen 2026-11-17 driving the
      copy dialog: after the function bar's F5 and the sheet's OK, Pause or Stop, `lsappinfo front`
      named the copy more often than not, though not every time. Batch a sheet's presses into one
      `app_batch` and put Oleg's app back after each batch rather than after each press.
    - **While computer use held the copy's window, the copy took the front back by itself.** Seen
      2026-12-18 on multi-item Get Info, Oleg in Chrome: after `open -b` put Chrome in front, `lsappinfo
      front` named the copy again within a second or two, five reads running, with no call in between,
      and it kept doing so after Get Info closed. After `app_release` Chrome stayed in front through five
      reads. Release the hold before putting his app back, not only at the end of the run.
    - **So did a background click on the Matroska timeline**, which the tool sends as an `AXValue`
      write on the slider (2026-11-21).
      - **The value it writes follows the coordinate in a straight line, and a fraction of a point
        counts.** Seen 2026-12-11 on a 53 min episode, where a whole point was 6 s: two clicks gave the
        slope, and x 1056.04 wrote 1857.63 for a target of 1857.6. A click on the knob itself went as
        raw input and moved nothing, so move it away first.
- **A check that needs another language or a fresh account runs in a clone of the CI VM, driven from
  inside it.** Done 2026-11-19 for M40 Slice 6: `tart clone dirnex-ci-base <name>`, `tart set` to 4
  CPUs and 8 GB, `tart run --no-graphics --no-audio`. The base never loads the runner, so the clone
  takes no jobs, and nothing reaches this Mac or Oleg's screen. The image has SIP off, and its
  `tart-guest-agent` holds Accessibility, PostEvent and ScreenCapture, so a tool it runs through
  `tart exec` can see and drive the VM's screen. `screencapture -x` shrunk to 1024×768 gives
  screenshots in points. A CGEvent poster compiled there with `swiftc` clicks and presses keys,
  which also answered macOS's own prompts. The first capture raises a "bypass the system private
  window picker" prompt, and an AppleScript to Finder raises an Automation one (Finder's own menus
  need neither). Spotlight is off in the image. `tart delete` the clone afterwards.
  - **An app gets in by `tar` over `tart exec -i`, and `/tmp` does not survive the VM's restart.** The
    image has assessment disabled, so `build/live-copy`'s ad-hoc build and the Developer ID release
    both opened from `/tmp` with nothing to answer. A tool compiled there before a `tart stop` was
    gone after the next boot, and `tart exec` answered 125.
  - **A posted click after a posted ⌘ key can arrive as a ⌘-click.** Seen 2026-12-19: after ⌘I, clicks on a
    table's rows added to the selection and took rows out of it, which read as a fault in the table. Post from
    a `CGEventSource(stateID: .privateState)` and set `flags` on every mouse event.
  - **Real drags work there, with a key held too, which computer use cannot do on this Mac.** Done 2026-12-23
    for M47 Slice 5: a press, some twenty `leftMouseDragged` 20 ms apart, a rest of half a second, then the
    release drove drags between panes, to and from Finder, and a rectangle. For ⌥, post its key down and set
    `flags` on the mouse events as well. Leave the button down between two runs of the poster to take a
    screenshot in the middle, and start the next run from `NSEvent.mouseLocation`, not from (0, 0). A trackpad's
    pressure cannot be posted. The image is macOS 26.6.2, so say so beside the result.
  - **A menu Dirnex opened from the keyboard ignored a posted click on its item.** ⌃T's menu stayed
    up after the click; a posted Down and Return chose the item. Finder's context menu, opened by a
    posted right-click, did take a posted click.
- **A measurement at scale needs a Release build, and an ad-hoc signed one needs the hardened runtime
  off.** A Debug `DirnexCore` is `-Onone`, far too slow to say anything about a 256 MiB comparison.
  Seen 2026-11-08: `xcodebuild -configuration Release CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual
  DEVELOPMENT_TEAM=` builds, `open` answers 0, and the app is simply not there: under the hardened
  runtime library validation refuses the ad-hoc Sparkle, and the only trace is
  `dyld: Library not loaded: @rpath/Sparkle.framework` from the binary run in a shell, and a crash
  report per try. Add `ENABLE_HARDENED_RUNTIME=NO`, into `build/release-dd`, and launch by path.
- **A second copy of the app with the same bundle id is the stale-binary trap wearing different
  clothes, and it fails as a *confident false negative*.** Measured 2026-09-10: with the DerivedData
  build correctly quit and rebuilt, launching by **name** (`open -a Dirnex`, or a computer-use
  `open_application`) started **`/Applications/Dirnex.app`** — an older *release* build LaunchServices
  resolves the name to — which then reproduced the exact bug under test, on the exact fixture, with
  the exact pre-fix alert. Every automated signal was green and the screen said the fix did not work.
  The two tells were both on screen before anything was checked: the alert's **wording** named the
  wrong error (`archiveExtractFailed`, "Couldn't extract from the archive", where the fix routes on
  `entryNameNotUTF8`), and the pane drew the legacy row as **pure octal escapes** where the current
  build draws escapes mixed with U+FFFD — i.e. it predated ``ChildProcessLocale`` and ``SubprocessText``
  entirely. `pgrep -lf "Dirnex.app/Contents/MacOS/Dirnex"` answers it in one line. **Launch by path**,
  and read the path back rather than trusting that a quit-and-relaunch settled which binary is up.
  - **An AppleEvent addressed by bundle id will *launch* that copy if the Debug build has died,
    and the event itself does not say so.** Measured 2026-09-14: the Debug build crashed while
    showing a preview, the next `tell application id "app.dirnex.Dirnex" to reveal …` timed out
    (`-1712`) and left `/Applications/Dirnex.app` running in its place, and a screenshot taken
    afterwards was of the release build. A timed-out event, or a window that looks like the
    pre-change app, is the moment to run the `pgrep` above and to check
    `~/Library/Logs/DiagnosticReports` for a crash report before believing anything on screen.
  - **`open -n` starts a second copy beside one already running, without a word.** On 2026-10-09 a
    Debug build nobody in the session had launched was up (no arguments, parent `launchd`, started
    after the last test run had finished), and `open -n` on the fresh build made two. Then
    `app_menu` and every AppleEvent by bundle id can reach either one. Run the `pgrep` *before*
    launching as well as after.
  - **A copy launched with `--args` is invisible to `pgrep -f '…/Dirnex$'`.** Seen 2026-10-22: a
    Debug build launched with `-AppleLanguages (de)` kept running through two `xcodebuild test` runs
    that rebuilt the binary under it, and a later `open` only refocused it. The next screenshot was
    of the old code. The `$` anchors on the executable, and that command line ends in its
    arguments. `pgrep -lx Dirnex` matches the process name whatever follows it.
  - **computer-use's `request_access` for "Dirnex" can grant the old id.** Seen 2026-11-02: the name
    resolved to `com.dirnex.Dirnex`, which is still registered and was not running, while the build
    up was `app.dirnex.Dirnex`. Ask for the bundle id, and `list_apps` says which one is running.
  - **A `Dirnex --git-merge` command is a second process named `Dirnex`.** Seen 2026-11-09: `pgrep -x
    Dirnex | head -1` picked the command, and its environment, full of `GIT_*`, read as the app's. The
    app is the one with no `--git-merge` in its command line, and its parent is `launchd`.
  - **In a wait loop, `pgrep -f` also matches the shell running the loop.** Seen 2026-10-21: the
    agent's shell runs each command as `bash -c '<command>'`, so the pattern is in that shell's own
    command line. The loop waiting for the app to quit never saw it gone, and a `pkill -f` on the
    same pattern aims at that shell as well. `pgrep -lx Dirnex` matches the process name only.
- **To show a gesture causes no beachball, time an AppleEvent the app itself has to answer.** Cocoa
  handles AppleEvents on the main thread, so a round trip every 50 ms during the gesture measures
  how long the main thread was busy. Measured 2026-10-22 for M31's 100 000-line comparison. The
  first sampler sent `get name`, and a one-second `kill -STOP` during sampling did not register,
  because AppleScript answers an application's `name` itself without sending anything. `run
  operation "probe.none"` reaches Dirnex, which refuses it at once, and the same freeze then read as
  1 027 ms. Run the `SIGSTOP` control before trusting a quiet result; the sampler is a few lines of
  `NSAppleScript` timed with `DispatchTime`.
- **`open` from a shell hands the app the shell's environment, so a live check of anything shaped
  by `PATH` or the locale passes whatever the code does.** open(1) says launched apps inherit the
  caller's environment. Seen 2026-10-21: a Debug build whose parent was `launchd` still carried a
  VS Code terminal's `PATH`, with `/usr/local/share/dotnet` in it, so its user scripts found
  `dotnet` where a Dock launch's do not. For a Dock launch's environment, run
  `env -i HOME="$HOME" USER="$USER" LOGNAME="$USER" SHELL="$SHELL" TMPDIR="$TMPDIR" PATH=/usr/bin:/bin:/usr/sbin:/sbin open <app>`,
  then read the environment back with `ps eww -o command= -p <pid>`. TCC still sees a
  LaunchServices launch either way, so the M26 note above is unchanged.
- **computer-use's `=` and `-` are the *keypad* keys, so it cannot type ⇧⌘= as a keyboard does.**
  Logged 2026-09-15 with a temporary local key monitor while verifying the zoom keys: `cmd+=` arrived
  as keyCode **81** (keypad `=`) and `cmd+-` as **78** (keypad `-`), both with the numeric-pad flag.
  `cmd+shift+=` arrived as keypad `=` with Shift set and characters still `=`, where a real ⇧⌘=
  (keyCode 24) carries `+`, so a test of the shifted spelling through the tool measures nothing.
  Two ways around it did not work either. `CGEvent.postToPid` from a shell was dropped without a
  trace (0 events reached the monitor), and System Events keystrokes need assistive access the shell
  lacks (`-1719`). Log the event before believing a key test, and settle what a real key
  would send with `NSMenu.performKeyEquivalent` on a hand-built event.
  - **Its Escape never reaches the app at all while it holds the screen.** Logged 2026-09-30 with a
    local `.keyDown` monitor on the M29 update notice: Return (36) and Space (49) arrived, while
    `Escape` and `esc` produced no event whatsoever, three times. The full-screen takeover keeps
    Escape for itself. So a live check that **Escape does nothing** passes whether or not the code
    works, and one that **Escape closes** fails whether or not it works. Slice 4's "Escape leaves the
    reminder up" was the first kind. Pin Escape with a test instead (`AlertKeyCatcher.button(for:)`,
    or `NSApp.sendEvent` on a hand-built event in a harness, which answered it on the same alert).
- **`sips -s dpiWidth 72` on a JPEG exits 0 and leaves the old resolution.** Measured 2026-09-15 while
  making image-zoom fixtures: a 3000 px copy of a 240 dpi photo read back `dpiWidth: 240` after the
  call, in place and with `--out` alike, while the same call on a PNG took. An image preview sizes by
  `NSImage.size`, which is in points from that resolution, so the "large" fixture was 900 pt and
  opened at its own size rather than fitted, which looks like a broken fit. Read `sips -g dpiWidth`
  back after setting it, or make the fixture a PNG.
- **Background computer-use cannot press Return in a text field; it sets the field's selected text
  to a newline, which commits nothing.** Measured 2026-09-13 in Go ▸ Go to Location… while verifying
  M28 Slice 2: `app_key return`, aimed at the focused element and then at the field's own coordinate,
  both reported `set AXSelectedText="\n"`, and the pane stayed where it was with the path still in
  the field. The `.sdef` route worked first time: `reveal` a file *inside* the folder (an empty
  folder needs a marker), which points the active pane there. Reach for the AppleScript verbs before
  a synthetic key whenever a field has to be committed.
- **An accessibility element index goes stale as soon as the tree changes, and the click then lands
  somewhere else.** Measured 2026-09-13 while pressing Stop on a running copy: `app_ax_find` named the
  queue bar's "Cancel all" as element 37, and a click on element 37 seconds later landed on a sidebar
  row instead, because the window's tree had changed in between. The copy ran to the end and spent the
  iCloud-only clip it was there to test. The same button clicked by window coordinate went through as
  an `AXPress` on "Cancel all". Click anything that is updating by coordinate, and read the tool's own
  report of what it pressed before trusting the result.
  - **A window's title-bar buttons are not at fixed indexes.** Seen 2026-11-09: the zoom control is
    listed `AXZoomButton` on one capture and `AXFullScreenButton` on the next, after Close, at a number
    that moves when Show Base adds a pane's elements. A click on the index read from an earlier capture
    took a merge window full screen on Oleg's display. `app_menu` with Window ▸ Close Window closes the
    key window with no index at all.
- **Fully quit a running Dirnex before relaunching.** `open` re-focuses the stale process, so
  new menu items and behavior silently don't appear. A Debug build's code lives in
  `Dirnex.debug.dylib`, not the thin executable — grep the dylib to confirm new code actually
  compiled in. `xcodebuild` writes to `~/Library/Developer/Xcode/DerivedData/`, not the repo's
  `build/`.
  - **An `open` sent the moment the old process is gone can answer -600 and launch nothing.** Seen
    2026-11-21 relaunching `build/live-copy` in Russian: the quit's `kill -0` loop ended, `open`
    printed `_LSOpenURLsWithCompletionHandler() failed with error -600`, and a wait for the new
    process spun until the shell's timeout. The same `open` a few seconds later worked. Read `open`'s
    exit status, and give a wait for the new process a bound.
  - **A grep for a Swift name can miss code that is there.** The mangler replaces a word the
    symbol has already spelled with a back-reference, so `CloudPlaceTitle.iCloudContainer` has no
    `Cloud` after the type's own and `strings`/`nm` counted **0** for `iCloudContainer` in a build
    that contained it (2026-09-16). `nm <dylib> | xcrun swift-demangle | command grep <name>` finds
    it. Grep for a string literal the change added, or demangle, before concluding a build is stale.
  - **A grep of the dylib on disk says nothing about the process that is running.** A rebuild
    replaces the file, and the process keeps the one it mapped at launch. Seen 2026-11-11: a fix
    "still failed" in a Debug build launched at 10:44 and rebuilt at 18:16. `lsof -p <pid>` named
    inode 104513963 for `Dirnex.debug.dylib` and `ls -i` gave 105175733 for the file. When the two
    differ, the process is running the old code.
- **A check in the light appearance needs no change to the system.** Seen 2026-11-09: `open <app> --args
  -NSRequiresAquaSystemAppearance YES` drew the whole app light with the Mac still dark, and
  `-AppleLanguages '(de)'` beside it set the language for that launch.
  - **`-AppleShowScrollBars Always` gives one launch scroll bars that take room,** and `WhenScrolling` floating ones,
    whatever the Mac is set to (2026-12-24).
  - **There is no such argument for dark.** Seen 2026-12-13 with the Mac light: `-AppleInterfaceStyle Dark`
    left the app light. A temporary env-gated `NSApp.appearance = NSAppearance(named: .darkAqua)` did it.

- **A `reveal` sent straight after `run operation "file.newTab"` can be lost.** Measured 2026-10-15
  building three tabs for the tab-move check: reveal, new tab, reveal, new tab, reveal came out as
  [one, one, three], because the second reveal raced the new tab's own first listing. The pane looked
  healthy and every verb returned true. Put a short `delay` (0.7 s was enough) after each step, and
  read the saved tabs back (`Dirnex.tabs.left`, JSON inside a data value) before trusting the fixture.

- **When no gesture can reach a state, drive the *reader* from outside through whatever seam it
  already reads.** M23 Slice 5 had to prove that pasting a row from inside a `.zip` really extracts
  and copies it in the running app, and the gesture is unreachable headlessly twice over: session
  restore is `.local`-only (`PanelViewController+Restore` — a tab cannot come back inside an
  archive), and nothing in the `.sdef` or `CommandBinding` *enters* one. What is reachable is the
  pasteboard: a 10-line `swift` script writes the byte-identical `app.dirnex.locations` payload
  naming an archive member onto the real general board, and
  `osascript … run operation "edit.paste"` then runs the whole shipped path — the split, the
  passphrase check, `bsdtar`, the `stat` back into local entries, the queue. It landed `one.txt`
  with the right bytes, left the sibling in the archive, and left a temp extraction holding exactly
  one file.
  - **Both halves of "unreachable" have since moved** (seen 2026-11-08). A tab left inside a local
    zip came back inside it after a relaunch, and a background `app_click` with `count: 2` on the
    zip's row enters it. And computer use refuses Edit ▸ Paste and Move Items Here outright ("would
    touch the system clipboard"), so run those as `run operation "edit.paste"` and
    `"edit.pasteMove"`, which skip menu validation: the item's enabled state stays unchecked.
  - **The payload has to be minted by hand, not copied from the app**, which is the half that makes
    it evidence: what is being tested is the *reader*, so handing it something the writer produced
    would prove the two agree rather than that either is right (▸ the same rule NOTES.md states for
    the `--pinnedpubkey` digest walk).
  - Generalizes past pasteboards to any feature whose input crosses a documented boundary — a
    pasteboard flavour, a URL scheme, a defaults key, a file the app watches. **Ask what the code
    under test reads, not how a person would get there**, and the unreachable half of a milestone is
    usually reachable after all.

- **Mint by hand only what is under test; mint the scaffolding through the type's own encoder.** The
  entry above says a probe payload has to be hand-written because the *reader* is what is being
  measured — and the corollary is the half that saves time. A live run usually needs several stores
  seeded, and only one of them is the subject: M24 Slice 5 seeded a persisted tab (whose endpoint was
  minted through `JSONEncoder` on the core's own `StoredServerEndpoint`, first try) and the user-script
  store (hand-written, and wrong — `UserScripts` encodes as `{"scripts": […]}` rather than as a bare
  array, so the app read an empty store and the AppleScript verb answered *"is not a known Dirnex
  operation"*, which reads as the feature being unwired rather than as the fixture being wrong). Ask
  which store the claim is about; every other one is scaffolding and should be produced by the code
  that reads it.
  - **A throwaway that needs `DirnexCore` is a six-line `Package.swift`, not a `swiftc` invocation.**
    SwiftPM leaves no library artifact to link against — `-L .build/…/debug -lDirnexCore` fails with
    `library 'DirnexCore' not found`, and adding `-I Modules` first fails earlier on the
    `CArchiveShim` module map. A scratch package with `.package(path: "…/DirnexCore")` and
    `swift run` builds in seconds and gets the language mode right for free, which is the *other*
    trap NOTES.md records about `swiftc` defaults (▸ Swift 6 and concurrency, the delegate-witness
    probe compiled in Swift 5 mode).

- **When a gesture ends in a *sheet*, no sibling helps and the honest instrument is a checked-in live
  suite.** M24 Slice 3 got Share for free because it fetches before it presents, and Slices 4 and 5
  each found a verb with nothing to click. ⌥F5 has neither: the pack sheet is the *first* thing it
  does, everything under test happens after the Pack button, and `run operation "file.pack"` returns
  with a sheet on screen and nothing else. Putting the download *before* the sheet would have made it
  drivable and is the wrong product — a user who backs out of the name or the collision question must
  have paid nothing. So the live half went into the app test target beside the suites that were
  already there (`SFTPLiveIntegrationTests`'s config-file gate, so CI skips it), driving the real
  transport, the real `bsdtar` and the real mount. That is *better* than a throwaway script and worth
  reaching for sooner: it is repeatable, it is reviewed, and it does not evaporate when the shell
  history does.
- **When a gesture ends in a menu you cannot click, look for its sibling that does not.** M24
  Slice 3 shipped two verbs over one selection and only one of them is drivable headlessly: Open
  With pops an `NSMenu` (a nested event loop — the AppleScript verb never returns), while **Share**
  fetches *before* it presents, so `run operation "file.share"` runs the whole chain — plan,
  confirmation decision, queued job, cache adoption, delivery — with nothing to click. Verified
  2026-08-27 against a throwaway `sshd`: two marked SFTP rows gave **two** `Accepted publickey`
  sessions and two copies under `DirnexRemote`, real names, right bytes. The same trick generalizes
  — ask which of the gestures sharing a code path has the *fewest* UI steps after the part under
  test, and drive that one.
  - **A session count is not evidence while a background poll is running.** The pane's remote
    refresh drifted the count by **four over ten idle seconds**, which swamps any single gesture, and
    setting the floor to 0 did not visibly quiet it. Measure the **delta across the gesture**, or
    better the thing only a fetch can produce: a file appearing under the temp root. That is what
    made "the Open With menu costs nothing" a measurement (0 copies before, 0 after) rather than a
    hopeful subtraction.
  - **"Nothing changed" cannot tell a cache hit from a gesture that did nothing**, which is the trap
    in the obvious second-run control. Delete **one** of the two copies and repeat: exactly one
    session, exactly that file back, the other untouched. One deletion turns an ambiguous null result
    into a positive one.
  - **A restored tab's cursor lands on the first row, which sorting puts on the folder** — so the
    first run measured the *refusal* of a remote directory instead of the transfer, and read as the
    feature not working. Seed `markedPaths` in the persisted tab to reach a marked set at all; and
    note that this made the refusal's own live check free, which is the half worth keeping.
    - **`cursorPath` is relative to the tab's own folder** (`report.pdf`), as `markedPaths` are. Seen
      2026-11-18: an absolute path matched nothing, the cursor landed on the folder sorted first, and
      F2 renamed that folder instead of the file under test. Leave only the item under test in the
      pane, or seed the relative path.
  - The seed is `Dirnex.tabs.<pane>` holding a `PersistedTab` whose `endpoint` is a
    `ServerEndpoint.sftp` with `.key(identityFile:)` — no password, no Keychain, no prompt — and the
    app reconnects at launch since session restore learned to (NOTES.md ▸ Design lessons). Back the domain up
    with `defaults export` first, and `ssh-keyscan` the throwaway host key into `known_hosts` or the
    connect raises a trust dialog that wedges a headless run; put both back afterwards.
    - **A throwaway port can carry a stale pin, and the failure can look like the feature under test.**
    Seen 2026-11-10: an `sftp`-only `sshd` on 2223, a port an earlier run had left pinned to another key.
    Every connection closed before authentication, the pane listed nothing, `accountIdentity` answered
    `nil`, and Open in Terminal raised the very refusal being checked. The tells were the pane's empty list
    and a server log with `Connection closed … [preauth]` and no `Accepted`. Run `ssh-keygen -F
    '[127.0.0.1]:<port>'` before choosing a port, and copy `known_hosts` aside first.
  - **Where a remote shell really is can be read from the server's side.** The log's `Starting session:
    command on ttysNNN` names its terminal, `ps -t ttysNNN` finds the shell, and `lsof -a -p <pid> -d cwd`
    says where it is. That needs no grant on Terminal, which computer use only offers at the "click" tier.
  - **`ssh-keyscan … >> ~/.ssh/known_hosts` also appends comment lines, and `down` leaves them.**
      Seen 2026-10-27: it printed `# 127.0.0.1:2222 SSH-2.0-OpenSSH_10.3` on stdout five times
      beside the key, `ssh-keygen -R` removed the key and kept the five, and two more from an earlier
      run were already there. Copy the file aside first and put the copy back, or append only
      `ssh-keyscan … | command grep -v '^#'`. A cleanup that deletes every such comment also deletes
      the ones that were there before.

- **A speedup measured in the running app needs the slow path run *beside* it, and for a remote
  backend the server's own config is the cheapest way to arrange one.** Adopting
  `subtreeListing` in the sizer took a whole bar column over SFTP from 136 sessions to 9 — but "9"
  alone is a number with nothing to compare against, and a screenshot of correct bars says nothing
  about what they cost. Restarting the throwaway `sshd` with **`ForceCommand internal-sftp`**
  withdraws the exec channel, so the shortcut answers `nil` and the *same build* falls back to the
  walk: measured 2026-09-01, the identical bars and identical totals at **149 sessions** (eight
  refused execs plus 136 listings). One line of server config turns a measurement into an A/B, and
  it exercises the degradation path at the same time — which is the branch a live run over a healthy
  server can never reach.
  - Count `Accepted publickey` in the server's own log across the gesture, not requests in flight:
    it is the server's bookkeeping rather than the client's opinion, and the delta is immune to the
    pane's background poll drifting the absolute number (▸ the session-count warning above).
- **For pixel and geometry work, probe the live view hierarchy — never eyeball a screenshot.**
  Measuring a captured screenshot by eye produced a *wrong* diagnosis twice in one session (a
  "13 pt gap" that was really 11, then an offset attributed to the wrong cause). The screenshot
  path is downsampled below 1x, so it does not resolve points. What works: a temporary `NSLog`
  in the view's `draw(_:)` dumping frames and `convert(_:to:)`-ed rects, with the binary run
  straight from a shell
  (`.../Dirnex.app/Contents/MacOS/Dirnex > log 2>&1 &`) to capture stderr.
- **An `NSLog` probe in a build launched with `open` arrives in `log show` as `<private>`.** Seen
  2026-10-23 tracing M32's WebDAV requests: the lines were there, one per background refresh, and
  every one read `(Foundation) <private>`. The relaunch to fix it cost Oleg a second Keychain prompt.
  Have the probe append to a file named in its environment variable, or run the binary from a shell
  with stderr redirected, as the entry below does.
- **A flash shorter than a screenshot needs the app to sample its own window.** The white flash in
  dark Quick View (2026-10-18) lasted 25–120 ms, too short for a screenshot to catch reliably. What
  worked was a temporary probe in the app. It loads `CGWindowListCreateImage` through `dlsym`, since
  the SDK marks it obsoleted but it still runs. A `.common`-mode timer captures the app's *own*
  window every 8 ms and logs the pixel under the view whenever it changes. A process can capture its
  own windows without Screen Recording permission. Gate the probe on an environment variable,
  launch by path, and drive the app with the `.sdef` verbs. For the control, run the old code
  beside the new: `git stash push -- <file>` swaps out the one file.
- **A video's smoothness is measured from the window's own pixels, in a window nothing covers.**
  Learned 2026-12-07 on Matroska playback in Quick View (PLAN.md §M42 ▸ Playback over a share).
  - **A covered window cannot be judged.** Three runs of `build/live-copy` sat behind Oleg's own
    windows, a full-size player among them. Their display numbers could not be judged, and Oleg then
    saw the lag himself.
  - **`displayedPixelBuffer()` is not a count of pictures shown.** Sampled every 2 ms, its buffer
    changed 30 to 39 times a second on a 24 fps episode.
  - **The instrument that worked:** the process captures its own window
    (`CGWindowListCreateImage` through `dlsym`, which needs no Screen Recording grant) about every
    millisecond on a thread of its own, hashes every 13th byte, and logs each change. A gap over 60 ms
    is a picture missed, and a hash seen again means one shown out of order.
  - **Its control is AVPlayer** on the same stretch remuxed to MP4 (`ffmpeg -ss … -t … -c copy -tag:v
    hvc1`), in the same window. That gave 2 gaps in 20 s, against 34 for the code under test.
  - **A window to measure in, without taking the screen:** a scratch app with the `.accessory`
    activation policy and a 320×180 borderless window. It sits at `.floating` level with
    `ignoresMouseEvents`, joins every Space (`.canJoinAllSpaces`, `.fullScreenAuxiliary`), and comes
    up with `orderFrontRegardless()`. It stayed visible (`occlusionState`), and Oleg's typing stayed
    where it was. Tell him first: it is on his screen for the run.
  - **`AVAssetReader`'s passthrough samples drew nothing through an `AVSampleBufferDisplayLayer`,** and
    neither did our own packets given the MP4's format description. The renderer said it was
    rendering, with no error. The cause was not found, so don't build a control on that path.
  - **Log the window's `occlusionState` beside its pixels, every half second.** Seen 2026-12-09 on
    M43 Slice 4: the copy's window sat at `.statusBar` level, joined every Space and ignored the
    mouse, and still lost `.visible` for the last 17 s of the run, about when Oleg moved to Chrome. The
    cause was not traced. Every gap over 60 ms and 11 dropped pictures fell in those seconds, and
    none in the 102 s it was visible. Without the log they would have read as the player stuttering.
  - **Check the footage shows a new picture every frame before counting gaps.** A cartoon drawn on
    twos would leave an 80 ms gap at every drawing. `ffmpeg -ss … -i … -t 20 -an -f framemd5` over the
    stretch, then a count of neighbours with the same hash, settles it: the share's DVD rips gave 500
    different pictures in 500.
- **SF Symbols carry ~1.25–1.5 pt of transparent margin inside their box**, so a symbol is
  never flush with its view's edge. Measure the ink, not the box.
  - **The corollary is that a gap constant copied from a symbol buys less space next to text.** The
    Git badge took the cloud badge's 3 pt leading gap and read visibly tighter beside a tag dot,
    because a glyph drawn as *text* has no such margin — the same number, ~1.5 pt less air. 5 puts
    the ink the same distance apart. Nothing catches this but looking at the two side by side.
- **A screenshot only verifies what you actually look at.** A bug once sat visible in a pass's
  own verification shots and went unnoticed.
- **An app-modal window runs the run loop in `.modalPanel`, so a `Timer.scheduledTimer` scheduled
  under it never fires.** `scheduledTimer` adds to `.default` only. Measured 2026-08-29 while driving
  the Synchronize sheet, which is `presentAsMovableWindow` and therefore app-modal: a 2 s probe timer
  simply never ran, twice, and read as the code under test doing nothing. `Timer(timeInterval:…)` plus
  `RunLoop.main.add(_, forMode: .common)` fires. The neighbouring fact from the same run: `tell
  application "Dirnex" to quit` is **refused** while such a window is up, so a script that quits,
  re-seeds and relaunches silently drives the *old* instance — `pkill` and wait for the process to be
  gone.

- **Synthetic Escape is not delivered into the app** during computer-use — it is swallowed
  before the responder chain *and* before a raw `NSEvent` local keyDown monitor. Any
  Escape-driven behavior needs a physical key press to verify. Letters arrive as `keyCode = 0`
  with the character set, so route typed input by character, not keyCode.
  - **A background `app_key escape` did arrive.** Seen 2026-11-19 on ⌘K's palette in
    `build/live-copy`, with the copy in front after a `run operation`: the tool reported it "delivered
    via raw input" to the palette's field, and the palette closed. So the swallowing above belongs to
    the full-screen takeover.
    - **With the copy behind another app it does nothing, and the next key acts on the wrong state.**
      Seen 2026-12-22: Escape meant to clear a filter was lost, other keys in the same batch were not, and
      the Return after it opened a fixture file in TextEdit. Escape becomes an action AppKit sends through
      the key window (NOTES.md ▸ Windows, sheets and key events in a test), which a background app does not
      have. Bring the copy forward with `open -b` first, and look at the pane before a Return.
  - **`NSApp.postEvent` is the documented way in for a *monitor*, and it does not reach
    key-equivalent dispatch at all** — so it cannot verify a button's Escape or ⌘-key binding, and
    it fails in the quiet direction: the sheet simply stays open, which reads as a broken binding.
    Measured on a live `NSAlert` sheet, where a posted **Return** did not fire the default button
    either; that positive control is the whole finding, because without it the Escape run looked
    like a real bug in the code under test. The instrument that works is
    **`NSWindow.performKeyEquivalent(with:)` called directly** — it is the exact entry point
    `NSWindow.sendEvent` uses for a keyDown, so it measures the mechanism in question and leaves
    only "does a physical key reach the app" to the human. All four cases then behaved: Return →
    first button, bound Escape → last button, unbound → nothing.
  - **A field editor does *not* eat a button's Escape key equivalent.** Probed against a sheet whose
    accessory text field held first responder (the pack sheet's shape — `initialFirstResponder` is
    its name field): `performKeyEquivalent` returned `true` and the alert closed on the Cancel
    button. Key equivalents run ahead of `keyDown:`, so the field editor's own "revert the edit"
    never gets the key. Worth stating because the opposite is the natural worry, and it is the
    reason `enableEscapeToCancel` needs no carve-out for a sheet that opens with a field focused.
- **Background computer-use works on a window in its own full-screen space, but cannot summon that
  space's title bar.** Seen 2026-10-15 checking ⌃⌥Q: `app_screenshot` captured the full-screen
  window from another space and `app_drag` selected text in it. Nothing in the background tools puts
  the pointer on the screen's top edge, which is what drops the menu bar and title bar. Only
  display-scope `mouse_move` can, and that needs full-screen control. Without it, measure the title
  bar instead (its height is the close button's superview, NOTES.md ▸ Windows) and say the drop was
  not seen.
  - **Entering full screen takes the front, even from a background `app_menu`.** Seen 2026-11-13: View ▸
    Quick View Full Screen on the copy left `lsappinfo front` naming `app.dirnex.Dirnex.live` until it
    quit, so Oleg's typing would have gone to it for the whole run. Tell him first, keep the run short,
    and check the front app afterwards.
- **Background computer-use cannot ⌘-click, so reach a sidebar row's ⌘ gesture by keyboard.** Its
  `app_click` takes no modifiers. Measured 2026-10-14 checking servers opening in a new tab: View ▸
  Focus Sidebar, then `down` keys, then `app_key cmd+return` arrived as ⌘Return. Two cautions. Section
  headers are keyboard stops, so count them or zoom on the sidebar after each key. And a vault row
  passed on the way opens if ⌘Return lands on it, which reads its passphrase from the Keychain. A
  plain Return proves nothing about ⌘, so run a case whose result only ⌘ can produce first.
- **A saved server row opens from the background with Focus Sidebar and Return, and one with no password
  on file files whatever password its sheet connects with.** Seen 2026-11-10: `app_click` on a Servers
  row only selected it. View ▸ Focus Sidebar put the selection on the section's first row, `down` moved
  it, and `return` opened it. A named row whose password was not in the Keychain opened the Connect sheet
  as Edit…, whose Connect saves the record and the password before connecting
  (`PanelViewController+EditServer`), so a refused connect left a throwaway Keychain item and the next
  pick of the row skipped the sheet. Give such a row a user name of its own, check for the item with
  `security find-generic-password -s <service> -a <account>` (attributes only, no prompt), and delete it
  with `security delete-generic-password` afterwards, which asked nothing.
  - **A Favorites pin opens the same way.** Seen 2026-11-11: `app_click` on a pinned server folder only
    selected it. Focus Sidebar put the selection in the section of the pane's own location, Volumes, so it
    took `up` past the section header, which is a stop, and then `return`.
- **Background computer-use cannot move a window.** Seen 2026-10-22 checking that the compare window
  remembers where it was dragged: an `app_drag` on the title bar reported success, and
  `CGWindowListCopyWindowInfo` read back the same frame. Dirnex's dictionary has no window `bounds`,
  and System Events needs assistive access the shell lacks. A display-scope `left_click_drag` moved
  it, which needs full-screen control and Oleg's approval. To check only that a saved frame comes
  back, quit the app and seed `NSWindow Frame <name>` with `defaults write` instead.
- **A window of another app lying over the copy's stops every background press, presses by element
  included, and this session's own window can be the one.** Seen 2026-12-17 on Get Info in
  `build/live-copy`, with Oleg in a full-screen Space. The first steps worked: the Image tab, and typing
  into the focused title, the caption and an empty field. Then every click, key and press by element
  index was refused as belonging to "a different process", and `app_focus` was refused whenever the copy
  was in front. `CGWindowListCopyWindowInfo` at the window's points named the Claude window above it. A
  field that holds text but not the focus took no typing either. Read the window order before a run that
  needs more than the focused field, and plan the rest for Oleg's hands.
- **A drag out to another app can be driven with full-screen control, one way.** Measured 2026-10-24
  dragging rows from Dirnex into a Finder window: `left_click_drag` from a row to the target ran a
  real drag session, and Finder took the drop and the promise was fulfilled. Pressing the button,
  `mouse_move`, and releasing never started one (the table scrolled sideways instead), and a press
  on Dirnex while another app was active only activated it. The drag raises the source window, so the
  target has to sit **beside** it rather than under it: narrow the Dirnex window by its corner first.
  The frame lands in the defaults domain, and the run's import puts it back. Each drag that worked
  had clicked its row first.
  - **Stepping a drag does work when the moves stay inside the source first.** Seen 2026-11-03:
    `left_mouse_down`, three or four `mouse_move`s a few points apart, the jump to the target, a wait,
    one more move, `left_mouse_up`. That is the way to hover: `left_click_drag` lets go about half a
    second in, which is a different test. A move is what makes the target notice, so end on one.
  - **A screenshot leaves out every app that is not granted, and they are still there.** Seen
    2026-11-03: Finder windows placed by `osascript` sat under Claude's own floating panel (layer 3), so
    three drops went into Claude, which took them, and the screenshot showed the drag over an empty
    Finder window. It read as Finder delivering nothing. List the windows at every layer
    (`CGWindowListCopyWindowInfo` for the owner, or walk `NSWindow.windowNumber(at:below…)`) before
    believing a drop target.
  - **Finder's preview column is not a drop target.** Seen 2026-11-03: Finder opens it in a narrow
    window as soon as one file is selected, so the point that took the first drop refused the second
    with operation 0. Release on the file list, and check it is still under the point.
  - **Teams brings itself to the front a few seconds into a hover.** Seen 2026-11-03: so a point chosen
    to be "outside Teams" may no longer be, and the pointer never left. Leave for the wallpaper.
  - **`mouse_move` fails if the front app is not answering.** Seen 2026-11-03 during a held pasteboard
    read: "Could not verify which document this window is editing", and the batch stops. Wait the hold
    out before the next move. The check is on the front app, so a hung background app does not stop it.
  - **The Teams drops upload.** A dropped file goes to the account's `Microsoft Teams Chat Files` as soon
    as it attaches, and removing the draft leaves it there. Keep fixtures small and say so afterwards.
  - **A throttled `sftp-server` only throttles the subsystem.** Seen 2026-11-03: 70 MB arrived in 0.68 s
    through a `Subsystem sftp` wrapper at 30 KB/s, because a large download goes over the exec channel.
    `ForceCommand` running the same wrapper catches both.
- **computer use cannot hold a modifier through a pointer move or a release.** Measured 2026-11-09
  with a throwaway drag source logging `NSEvent.modifierFlags`: `hold_key shift` is a real press,
  seen by a local `.flagsChanged` monitor and by the flags, but it holds the batch for its whole
  duration, so nothing moves while it is down. `"shift"` given to `left_mouse_up` or to
  `left_click_drag` only marks those events: the source read ⇧ up throughout both drags and at the
  drop. So a drop made with a modifier held needs Oleg's hands; a press with the pointer still is the
  part computer use can do.
  - **A file the app polls can stand in for the held key.** A temporary probe made Shift count as
    held while a file named in `DIRNEX_FAKE_SHIFT_FILE` existed, and logged every move, read and drop
    to `DIRNEX_DRAG_LOG`, launched with `open --env`. That drove a drop "with ⇧ held" into Teams, and
    the same log, on while Oleg dropped with the real key, is what showed his ⇧ going down only after
    the pointer had entered.
- **A browser is no drop target for computer use, so a Chromium check needs another app.** Seen
  2026-11-08: Chrome is granted only at the "read" tier, and the grant says to send it no input by any
  means, which a drop is. Teams is Chromium but uploads what is dropped (above). TextEdit is a regular
  app, so a drag over it takes `RemoteDragHandoff`'s path, and its document shows an attachment when a
  file arrives. Cancel TextEdit's "Convert to RTFD?" question to leave the document unchanged. It does
  not show whether the file came through the hand-off's lazy URL or through the promise, which Cocoa
  can take; only Chromium refuses a promise.
- **Screenshot coordinates are not screen points on a scaled display.** Seen 2026-11-08: the full-screen
  frame was 1372×887 while `CGWindowListCopyWindowInfo` reported a 1728×1117 screen. Clicks go in the
  screenshot's frame, and a window list's bounds are in points, so convert before matching a click
  point against a window.
- **A background `app_drag` starts a drag session it cannot finish.** Logged 2026-11-02 on a tab chip:
  `mouseDown`, `beginDraggingSession`, then the session's end with operation 0 and no
  `draggingEntered` anywhere, because the whole path is delivered in well under a second. So it shows
  that a press reached the view and a session began, and nothing about the drop. On the build where
  the press never reached the chip's drag code, the saved session afterwards had the dragged tab
  showing. Read what the call left behind, and have a person do the drop with an environment-gated
  log to read back.
- **`app_click` with `count: 2` is two raw clicks on a blank view and one press on a button.** Measured
  2026-11-03 on the title bar's row. On free space it came back "delivered via raw input", and AppKit's
  double-click ran, so the window zoomed. On a tab's × it came back "AXPress", and the button fired
  once. So it cannot produce a double-click that starts on a control and ends somewhere else. Read which
  of the two the tool reports before counting the run as a test of the second click.
- **F5's conflict dialog is out of reach of background computer use.** Seen 2026-11-14: the 492 × 514
  window was in `CGWindowListCopyWindowInfo`, but `app_list_windows` did not list it and an
  `app_screenshot` by its id answered that it was not among the app's windows. Full-screen control
  answered it. Name an export or copy so it lands on nothing, unless the dialog is the subject.
- **An open panel's files are out of reach of background computer use too.** Seen 2026-12-18 on Get Info's
  Choose Picture… in `build/live-copy`: the sheet came up at the right folder and its Cancel took a
  press, but its column view refused a typed letter and an arrow key ("cannot be sent that key while
  Dirnex is in the background"), and `app_ax_find` found no file row, its walk cut short. A temporary
  env-gated line handing the method the panel's answer calls a path got the file through, and everything
  after it ran the shipped path.
- **A background `app_click` on a row of the inactive pane selects it and leaves the other pane
  active.** Seen 2026-11-08: the click reported `set AXSelected=true` on the right pane's row, and the
  function bar's F5 then copied the *left* pane's cursor row the other way, a server's `#recycle` down
  into the scratch folder. Switch panes with `app_key tab`, zoom on the tab strip to see which one is
  blue, and only then press F5 or F6.
- **Restoring a minimized window brings it back in front, at its old frame.** Seen 2026-11-08: Mail's
  viewer, un-minimized after a drag test, came back over Dirnex, and the next click meant for a pane
  row landed on a selected mailbox and opened its name for editing. List the windows at the click point
  after any `osascript` that moves, raises or restores a window.
- **Two clicks on a row with only key presses between them make a double-click.** Seen 2026-10-24:
  click, Space, Space, click on a zip, all inside the double-click interval, opened the archive. Wait
  a second between clicks, or move the cursor with the arrow keys.
- **`lsappinfo front` says which app is in front, and needs no permission.** `lsappinfo info -only name
  "$(lsappinfo front)"` found that a window had opened behind another app (2026-11-09), which no
  background screenshot can show, since it captures a window wherever it is. Put the app you were in
  back afterwards with `open -b <its bundle id>`.
  - **An app put in front takes whatever Oleg is typing.** Seen 2026-11-11: a copy brought forward
    with `open -b` to make its cursor row emphasized had a rename field open, and "old" appeared in
    it. Keep a copy in front only for the screenshot that needs it, put his app back at once, and
    tell him first when the check will hold the front for longer.
- **Full-screen control hides every app outside the grant, and they stay hidden after the release.**
  Seen 2026-11-21: the first full-screen screenshot hid Oleg's `/Applications` Dirnex, Notes and VS
  Code, and after `release_full_control` `lsappinfo list` still marked the first two `(hidden)`.
  `open -b` brought VS Code back by making it the front app, while `open -g -b` left Dirnex hidden.
  Tell him which apps to click back in the Dock, rather than flipping the front while he may be
  typing.
- **During full-screen control, part of the screen shows no tooltip from any view, and it reads as a
  broken view.** Seen 2026-11-21, and it cost five takeovers. With the copy's window at x 214 pt,
  nothing showed a tooltip beyond about x 1160 pt on screen at the height of the window's top (y 185
  to 220). That covered the Quick View header's ⊗ and facts, probe buttons added to the header late,
  and the title bar's update badge. The sidebar, the left pane and the tab strip's + showed theirs.
  With the window moved to x 0, the same ⊗ and facts did too. `CGWindowListCopyWindowInfo` found no
  window over the spot, and the app's own frame-view hit test reached the views, so the cause was not
  found. Before calling a tooltip broken, hover a control known to work at the same place on screen,
  or move the window first (`NSWindow Frame MainWindow`, written with the copy quit).
- **Find Files on this Mac runs off the Spotlight index, so a fixture in a temp folder finds nothing.**
  Seen 2026-11-05: a saved search scoped to the session scratchpad under `/private/tmp` opened an
  empty results tab, because `SpotlightSearchRunner` asks `mdfind` and `/private/tmp` is not
  indexed. The same files under the repository's git-ignored `build/` were found within a second.
  Check with `mdfind -onlyin <folder> 'kMDItemFSName == "*name*"c'` before launching.
  - **A saved search is opened from the background with a double-click on its sidebar row.** A single
    `app_click` only selects the row, a Return goes to the file list (it opened the folder under the
    cursor), and Go ▸ Places lists nothing until the menu is really opened. The double-click ran the
    search twice and left two results tabs, which was handy for checking a change reaches every tab.
    Open a new tab first, since the search replaces the active tab's listing. The seed is
    `Dirnex.savedSearches`, `{"searches": […]}`, written with `-data` while the app is quit.
- **`plutil -extract` cannot read a Dirnex key**, because its key path splits at the dot in
  `Dirnex.serverConnections` and answers "No value at that key path". Read an export with Python's
  `plistlib` instead.
- **Background computer-use will not touch a password field at all.** Met 2026-10-17 on New Vault:
  typing by `element_index` and clicking the `NSSecureTextField` were both refused ("this is a
  password field"), while the plain name field beside it took text. Only full-screen control is
  offered instead, which takes over Oleg's screen. What worked was a temporary probe: two lines in
  the sheet's factory filling both fields from an environment variable, the app launched by path
  with `open --env NAME=value`, and the probe removed and the app rebuilt afterwards. It only fills
  the sheet, so everything after its button still runs the shipped path.
- **A path that reads a saved secret can be driven without the Keychain, through the store it already
  has for tests.** Done 2026-10-17 for the vault double-click: a temporary probe made
  `SecretKeychain.backing` pick `InMemorySecretStore` when an environment variable was set, and made
  `passphrase(for:)` return that variable's value. The binary was launched by path with the variable
  set. Nothing reached the login Keychain, so there was no prompt for Oleg and no item left behind,
  and everything after the read ran the shipped path. Back the defaults domain up with
  `defaults export` first. Delete `Dirnex.tabs.left`/`.right` before launch so no server tab
  reconnects and asks the real Keychain. Afterwards, quit, `defaults import` the backup and `cmp` the
  two exports. A second variable that turned the fix off gave the negative control from the same
  build. **`app_click` with `count: 2` on a sidebar row is a real double-click**: the row's action
  ran twice, 113–122 ms apart, which reproduced the reported bug first time.
  - **Hand the probe its secrets in a file it reads once and deletes, not in the variable itself.** Done
    2026-11-11 for four throwaway accounts: a JSON map keyed by `keychainAccount`, matched by prefix so an S3
    bucket's account finds its account's key. The app passes its environment to every process it starts.
    WezTerm is spawned with `Process` and inherits it whole, and a terminal `open` starts gets it too, so a
    secret in the variable would have sat in the very terminal whose "no secret in `argv` or on disk" was
    under test. The variable holds a path, and the file is gone after the first read.
  - **A probe that logs a value's description logs every secret inside it.** Seen 2026-11-19 on M40
    Slice 8: a probe wrote `exit=\(exit)` for `..`'s decision, whose `.connect(password:)` case carries
    the password read from the Keychain, and Oleg's NAS password landed in a scratch log and in the
    session's tool output. Log a case name you spell out (`exit=connect`), never `\(value)` of a type
    that holds a secret, and read the probe's line over before the first run that reads the Keychain.
- **computer-use refuses a key aimed at a point inside a text view, saying it "belongs to a different
  process".** Seen 2026-10-08 on both of Report a Bug…'s text boxes: `app_key tab` at the box's center
  was refused twice, before and after a fix to the boxes' accessibility tree, while the app's own
  accessibility hit test at those points answers its `AXTextArea` (pinned in `MultiLineFieldTests`).
  Typing by `element_index` and `app_click` by `element_index` both worked. Neither moved the window's
  first responder, though, so a focus ring that should follow the click can't be checked this way.
  - **A plain text field can answer the same, so the second field of a form is out of reach.** Seen
    2026-11-10 on Get Info's root layout: `app_key tab` on the Group field was refused, `app_click` left
    the focus in Owner, and `app_type` with `target: focused` typed into Owner. Plan a run around the
    field that holds the focus when the window opens.
- **Background computer-use refuses to open a pop-up button, and `performActionForItem(at:)` chooses
  an item the way a click does.** Seen 2026-11-10: `app_click` answered that a menu control cannot be
  clicked in the background. A temporary env-gated line calling `popup.menu?.performActionForItem(at:)`
  a second after the panel was built moved the selection and fired the popup's action, so Save lit and
  everything after it ran the shipped path. Only the menu's own drawing and tracking stay unseen.
- **A background `app_click` on a text field or text view is an accessibility write, not a click,
  and leaves the keyboard focus where it was.** Measured 2026-10-24 in Report a Bug…: the tool
  reported `set AXSelectedTextRange={loc:0,len:0}` on Steps, then on the email field, and a letter
  typed at the focus after each went into the description both times. This was M30's "a click in the
  email field left the focus in Steps". To learn where a click puts the focus, use full-screen
  control, whose clicks are real, and type one letter after it.
- **In a full-screen run, a click on the wallpaper slides every window off the screen.** That is
  macOS's *Click wallpaper to reveal desktop*. Seen 2026-10-24 putting Finder in front of Dirnex for a
  click from another app. A second click on the wallpaper brings the windows back and leaves Finder
  active, which is a cheap way to make the app under test inactive with its window still in view.
  Zoom on the menu bar to check which app is active before the click.
- **A background `app_screenshot` taken right after an action can show the window as it was before
  it.** Seen on 2026-10-14 checking the search edit: after Find, the capture still drew the pane's
  old folder while the same call's accessibility summary already named the new results tab, and a
  second capture a moment later drew it. The next Find came back with image *and* summary both
  stale — there the async search had simply not landed yet. Either way the first capture said the
  action did nothing; take another before believing it.
  - **A sheet raised in a background app can stay blank in every capture.** Seen 2026-12-24 on F8's failure alert in
    `build/live-copy`: three captures over several seconds showed the panel with no text and no button, while the
    accessibility tree had both and the app was idle. With the copy in front, the same alert drew in full.
  - **A window under another of the same app at the same frame can capture as the one on top.** Seen
    2026-12-18 on Get Info in `build/live-copy`, which opens every panel at one spot. Two PDF panels
    captured as the Dirnex.app panel above them, while each capture's accessibility tree still named
    its own PDF tab. Earlier, a panel for one PDF captured as the next PDF's panel, and an `app_zoom` of
    it a minute later drew its own. Check the picture's file name against the tree, and close each panel
    once read (its Cancel, pressed by element index) so the next one is on top.
- **computer-use's `app_menu` can refuse a menu item as disabled from a stale validation.** Seen
  2026-10-19 checking Reopen Closed Tab: right after File ▸ Close Tab had filled the closed-tab list,
  pressing the new item by path came back "disabled — it was NOT pressed". A `list` of the same menu
  re-validates it (its dynamic titles changed in the same answer), and the same press then went
  through. List the menu before pressing an item whose state the previous step changed, and before
  believing a refusal.
  - **A disabled state is also a cheap witness for a key test.** ⇧⌘T sent with `app_key` gives a
    screenshot that looks the same whether it reopened the tab or did nothing, and a background capture
    can be stale anyway. Reopen Closed Tab being *disabled* afterwards says the closed tab was used, and
    a ⌘T that landed instead would have left it enabled. Ask what state only the gesture under test
    could leave behind.
  - **A list gives titles and no ticks.** Seen 2026-12-22 on View ▸ Sort By: which item was ticked came
    back nowhere, so read what the choice changed, and leave the tick itself to a test on the menu's item.
  - **A list does not re-validate the menu of an app in the background.** Seen 2026-11-19 on Edit ▸
    Undo in the copy, with Oleg's Chrome in front: after an undo that emptied the stack, `list` still
    gave "Undo Change Attributes" and a plain Redo, while the saved journal (`Dirnex.undoJournal`) held
    the step on the redo stack. With the copy in front the same list read right. An inactive app has no
    key window to answer `undo:`, so read what the gesture leaves (the journal, the files) rather than
    a menu title.
- **computer-use reports `AXError: failure` for a button that opens a sheet, and the sheet is up.**
  Seen twice on 2026-10-01 pressing Report a Bug…'s *Show What Will Be Sent…*: the AXPress came back
  as a failure each time, and a screenshot showed the preview sheet open. The press waits for an
  answer that a sheet presentation does not give in time. Take a screenshot before pressing again,
  or the second press lands on the sheet.
  - **A segment of a momentary `NSSegmentedControl` answers the same way with no sheet at all.** Seen
    2026-10-22 pressing the compare window's Swap Sides by element index: `AXError: failure`, and the
    window had swapped exactly once. A second press would have swapped it back.
  - **So does a button whose action awaits an upload.** Seen 2026-10-27 on the merge window's Save
    for a server file: `AXError: failure` all three times, and each time the result was in the copy
    and on the server. Read the file before pressing again.
  - **An alert's button can be refused as "Nothing was done" after it was pressed.** Seen 2026-10-23
    on the WebDAV trust alert: `app_click` by element index on Trust & Connect answered that the
    element "no longer names what is at its position", and the pane was already connected. The
    server's log held the pinned requests only that button sends. The alert had closed before the
    tool's check ran. Read the server or the screen before pressing again.
  - **A pop-up button can answer `cannotComplete` with its menu open, and the menu holds the front.**
    Seen 2026-12-11 on Quick View's subtitle button in `build/live-copy`: `app_click` by element index
    came back `AXError: cannotComplete`, and the next screenshot showed the menu up, with `lsappinfo
    front` naming the copy. Its items were in the capture, and one pressed by element index chose it
    and closed the menu. Choose at once, then put Oleg's app back.
    - **Items that hang outside the window are out of reach.** Seen 2026-12-24 on the Scripts window's + menu:
      only the item inside the window's own frame was listed, and `app_key down` was refused as "a different
      process". With the window at the bottom of the screen the menu opened over it, and every item could be
      pressed. A dialog's saved frame can be given for one launch, with nothing written: `open <app> --args
      '-NSWindow Frame Dialog.<Controller>' '544 0 640 492 0 0 1728 1084 '`. A data value goes in as `<hex>`.
- **A key a window takes with a local key monitor cannot be sent from the background.** Seen
  2026-10-25 on the compare window's ⌥⌘→: `app_key` reported the key delivered, and the probe in
  `handleKey` logged nothing. The monitor is installed in `windowDidBecomeKey` and removed when the
  window resigns key, and a window of an inactive app is not key. With Dirnex in front (full-screen
  control) the same key arrived at once. The compare window and `TabShortcuts` both work this way.
  The window's toolbar buttons still work from the background. Its Edit ▸ Undo does not: with the
  window not key, the probe read the item as plain "Undo", disabled.
- **A Tab-order check runs under full-screen control, read back from a log of the first responder.**
  Done 2026-11-24 for the macOS 27.2 keyboard checks in `build/live-copy`. A background `app_key
  tab` on the license reminder's sheet was refused outright. Full-screen keys reached the key window as
  pressed keys do, Space opened pop-ups and pressed buttons, and ⌘W, ⌘D and Return answered the
  merge prompts. The witness was a temporary env-gated probe. It logged each `keyDown` from a local
  monitor, and a 0.1 s `.common`-mode timer logged `NSApp.keyWindow?.firstResponder` whenever it
  changed, with its class, title and accessibility label, to a file. Keys a menu's tracking takes,
  Return in an open pop-up among them, never reach the monitor. Two stops with the same description,
  such as Compare's two panes over files both named `notes.txt`, log as one, so tell them apart on
  screen (the accent on the focused pane's name). Escape cannot be sent this way (below), so close a
  pop-up with Return on its ticked item, which changes nothing.
- **computer-use will not send ⌘Q without a separate grant, and Dirnex ▸ Quit Dirnex does the same
  thing.** Seen 2026-10-25 checking the compare window's quit prompt: ⌘Q came back "a system-level
  shortcut" needing the `systemKeyCombos` grant. The menu item runs the same `terminate:`, so
  `applicationShouldTerminate` asked exactly as the key would have.
- **Under a full-size Quick View, background keys cannot reach the file list.** Seen 2026-11-15 on the
  slideshow: `app_key right` aimed at the preview was refused (an `AXImage` that "cannot be sent that
  key while Dirnex is in the background"), and the table that would take it is covered. ← / →, Tab and
  Space are out of reach there; the size and slideshow verbs (`run operation`) and the header's buttons
  are not, so drive those and pin the keys with a test.
- **F-keys cannot be sent to a background app, and the function bar can be clicked instead.** `app_key
  f5` was refused outright (2026-10-23), while the bar's "F5 Copy" button took an `AXPress` and ran
  the shipped copy with no sheet. Put the cursor on the row with a click first.
  - **Quick Look's panel, opened by F3, lies over the function bar.** Seen 2026-12-22: close it with `run
    operation "view.quickLook"` before the next press on the bar. `run operation "file.move"` moved the
    marked files with no sheet.
- **Text typed into a document app from the background is not an edit to its document.** Seen
  2026-10-26 in TextEdit: `app_type` set the text through `AXSelectedText`, and the window showed it,
  but the title had no "— Edited" and Edit ▸ Undo was empty. A coordinated write then reverted the
  window, which read as TextEdit discarding an unsaved edit. The same line typed with full-screen
  control's real keys gave "— Edited" and "Undo Typing". Read the title before believing a
  dirty-document result.
- **A transparent overlay from another app can gate every mouse click.** LanguageTool for
  Desktop did this for four passes; keyboard input still reached Dirnex, which masked it.
  Quitting the overlay app restored mouse verification.
- **A Debug build from the default DerivedData folder cannot reach the LAN on this Mac, and the alert
  blames the address.** Measured 2026-11-04 with the NAS up: one saved row, clicked in each build, gave
  "The server couldn't be reached" from `Dirnex-hdhfpw…/Build/Products/Debug` and the server's "asks for
  a user name and password" from `build/debug-dd`. A Debug executable is a thin launcher whose UUID
  differs by build path and stayed the same across rebuilds, and
  `/Library/Preferences/com.apple.networkextension.uuidcache.plist` still files this one (`2B31C782…`)
  under `com.dirnex.Dirnex`, the id from before the 10-30 rename. On each attempt the log read
  `found bundle id app.dirnex.Dirnex by PID`, then `found bundle id com.dirnex.Dirnex by UUID`.
  Internet hosts still connected, and the shell reached the NAS, so nothing else looks wrong. The
  README's commands now build into `build/debug-dd`. Not checked: `xcodebuild test`, whose host app
  still builds in the default folder.
  - **To test LAN access, click a saved WebDAV row whose `username` is `""`.** It reads no Keychain
    item and sends no password, so it raises no prompt and risks no lockout, and the two alerts above
    tell the results apart. Seed it with `-data` with the app quit, and `defaults import` the backup
    afterwards. `WebDAVLocation.username` is required: a row without the key loses every saved server,
    and the sidebar's Servers section vanishes with no error.
  - **Don't test this with a probe launched under the real bundle id.** Seen 2026-11-03: a test app
    using `app.dirnex.Dirnex` replaced that id's UUID list, and the list was empty once the app had
    been deleted. The stable and Debug builds both connected with it empty, so an empty list is not
    evidence of a block.
  - **A copy built under its own bundle id cannot reach the NAS either, so a LAN check runs in
    `build/debug-dd`.** Seen 2026-11-11, twice, with Local Network switched on for every Dirnex entry in
    System Settings: copies under `app.dirnex.Dirnex.sftpspace` and `.nasshares`, each in a folder of
    its own, got `ssh: connect to host nas.local port 22: No route to host`, while the shell reached the
    NAS. `build/debug-dd`'s launcher UUID (`DBA76CEE…`) is the one the cache files under
    `app.dirnex.Dirnex`, and it reached the NAS first time. The fixed copy in `build/live-copy` is no
    exception, having a folder of its own. So for a LAN run, ask Oleg, quit his Debug
    build, export the domain, rebuild `build/debug-dd` with any env-gated probe, use his saved rows
    (they hold the NAS accounts), then rebuild without the probe, `defaults import` the export and
    relaunch it. That run moved `Dirnex.frecency`, `Dirnex.tabs.left` and `SULastCheckTime`.
  - **A share Finder already mounted is not the LAN to the app, and the copy reads it.** Seen
    2026-11-18: `build/live-copy` listed `/Volumes/media` (`//nasuser@nas/media`, smbfs), walked a
    folder on it and read its files' tags and bytes, with no TCC request in its log beyond the
    AppleEvent checks (above) and no prompt. Presumably the kernel's SMB client, which holds the
    connection, is why Local Network privacy never comes into it. A check that only reads a mounted share can use the copy, and
    needs no NAS account; one where Dirnex itself connects (its own SMB, SFTP, FTP or WebDAV) still
    runs in `build/debug-dd`.
    - **`build/debug-dd` listing that share raised macOS's network-volume prompt.** Seen 2026-11-19 on
      M40 Slice 8, with a tab seeded at `/Volumes/media`: tccd logged `AUTHREQ_PROMPTING` for
      `kTCCServiceSystemPolicyNetworkVolumes` at launch, since the ad-hoc build "failed to match existing
      code requirement" (the release's team-signed one), and Oleg allowed it 2 s later. The answer was
      filed as a new grant for `app.dirnex.Dirnex`, so the release may ask once more the next time it
      reads a network volume. Tell Oleg before a `build/debug-dd` run that opens on a share. The copy
      above made no such request.
  - **Every copy that tries the LAN leaves a row in Local Network that macOS 26 cannot remove.** The
    pane has toggles and no remove button, and switching a row off keeps it. By 2026-11-11 the list
    held seven "Dirnex.app" rows from copies long deleted. Apple's forums put remove buttons in macOS
    27.2. One more reason to make a LAN run in `build/debug-dd`, which has its row already.
  - **A probe in a sidebar cell's factory logs only the rows on screen.** The cell is built when its row
    is drawn, and a redraw reloads only the visible ones, so a saved row below the fold logged nothing
    until the sidebar was scrolled to it.
