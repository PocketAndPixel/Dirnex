# Releasing Dirnex

Dirnex ships as a **signed, notarized DMG** that updates itself through **Sparkle 2**. Cutting a
release is one GitHub Actions run: [`.github/workflows/release.yml`](../.github/workflows/release.yml)
archives the app, signs it with Developer ID, notarizes the DMG, signs the Sparkle appcast, and
publishes the DMG to a GitHub release. A second workflow,
[`beta.yml`](../.github/workflows/beta.yml), is a thin convenience caller that picks the next beta
version and reuses that same pipeline. Users on an older build then see the update automatically,
because the app's `SUFeedURL` points at the persistent appcast feed (see
[Update channels](#update-channels-stable-and-beta) below). The run happens on one of GitHub's Macs,
or on a runner on Oleg's Mac ([The Mac runner](#the-mac-runner)).

## Update channels: stable and beta

Dirnex serves **one** Sparkle feed that carries two channels — stable and beta — and the git tag
decides which channel a release belongs to:

| Tag | Channel | GitHub release | Appcast item |
| --- | --- | --- | --- |
| `v0.1.0` | stable | marked **Latest** | untagged (everyone sees it) |
| `v0.1.1-beta.1` | beta | marked **Pre-release** | tagged `<sparkle:channel>beta</sparkle:channel>` |

The feed is the single `appcast.xml` asset on a fixed **`appcast`** GitHub release (created
`--latest=false` so it never shadows a real release). Every run **merges**: it replaces the item for
the channel being released and keeps the other, so the feed always holds the latest stable *and* the
latest beta. Build numbers are the GitHub run number, so they stay globally monotonic across both
channels — which is what lets a newer stable outrank a running beta.

- A normal install only ever sees **stable** releases.
- Ticking **Settings → General → Receive beta updates** opts in to the beta channel; Sparkle then
  offers newer beta builds too. It's read live on each check, so no relaunch is needed.
- A beta tester **graduates automatically**: when a stable release outranks their beta build, Sparkle
  offers the stable and rolls them back onto the stable line — the reason for one feed over two.

## One-time setup: repository secrets

The workflow needs these secrets on the GitHub repo (**Settings → Secrets and variables → Actions**).
The values are the same ones used by the sibling `system-utilities-macos` app — secrets are per-repo,
so they must be added here too.

| Secret | What it is | How to get it |
| --- | --- | --- |
| `DEVELOPER_ID_CERTIFICATE_P12` | base64 of the Developer ID Application `.p12` | `base64 -i dev-certificates.p12 \| pbcopy` |
| `DEVELOPER_ID_CERTIFICATE_PASSWORD` | the `.p12` export password | set when the `.p12` was exported |
| `APPLE_ID` | Apple ID email used for notarization | your developer account email |
| `TEAM_ID` | Apple Developer team id | `A9N92VGA2M` |
| `APP_SPECIFIC_PASSWORD` | app-specific password for notarytool | appleid.apple.com → Sign-In & Security → App-Specific Passwords |
| `SPARKLE_PRIVATE_KEY` | EdDSA private key that signs the appcast | export from the login keychain (below) |

The **public** half of the Sparkle key is not a secret — it is committed in
[`Dirnex/Info.plist`](../Dirnex/Info.plist) as `SUPublicEDKey`
(`fCW4U7xNZWXNVPxhNxIbqRSbPk12zzDW1MjmmEv5oWA=`). Dirnex reuses the same Sparkle key pair as
`system-utilities-macos`, so `SPARKLE_PRIVATE_KEY` is the same value in both repos.

To export the private key from the login keychain (where `generate_keys` stored it):

```sh
/path/to/Sparkle/bin/generate_keys -x sparkle_private_key
# paste the contents of sparkle_private_key into the SPARKLE_PRIVATE_KEY secret, then delete it
rm sparkle_private_key
```

## The Mac runner

GitHub can run out of arm64 Macs. On 2026-10-28 both releases waited 15 minutes for one and failed
without running a step, and CI runs waited for hours before they were cancelled. So every macOS job
(CI's three, Release, and Beta's build) can run on a self-hosted runner on Oleg's Mac instead. The
repository **variable** `DIRNEX_RUNNER` (Settings → Secrets and variables → Actions →
**Variables**) decides:

| `DIRNEX_RUNNER` | Where the macOS jobs run |
| --- | --- |
| unset, or anything else | GitHub's `macos-26` |
| `mac` | a self-hosted runner with the label `dirnex-mac` |

Beta's first job, which picks the version, always runs on GitHub's Linux machines. Going back to
GitHub's Macs is the variable alone: delete it, then re-run the jobs that are waiting. A job waits up
to 24 hours for a self-hosted runner, then fails.

**The runner lives in a macOS VM**, made with [Tart](https://tart.run) by
[`scripts/ci_vm.sh`](../scripts/ci_vm.sh). Until 2026-11-12 it ran as a second macOS user on the same
Mac, and that is not enough isolation: every user logged in on a Mac shares one WindowServer. That day
the app tests kept WindowServer busy for 25 minutes, so Oleg's own session barely moved. When the job's
watchdog killed the test host, WindowServer spent 40 s tearing down its windows, macOS's watchdog
killed WindowServer, and every session on the Mac was logged out. A VM has a WindowServer, a keychain
and a defaults domain of its own, so nothing a job does reaches the Mac it runs on. The same suite's
first run in the VM, that afternoon, took 177 s for 2,538 tests, and the Mac's own WindowServer
averaged 6% CPU while it ran (sampled every 20 s, never above 35%).

The script keeps two VMs in `~/.tart/vms`. **`dirnex-ci-base`** is the clean machine: Cirrus Labs'
macOS 26 base image, this Mac's Xcode, and the registered runner. It never takes a job. **`dirnex-ci`**
is a fresh clone of it, made at every start (an APFS clone, so it costs no time and no space), and
restarted every night at 04:30 once no job is running. Nothing a job leaves behind outlives that.

### Setting it up, once per Mac

1. **Install Tart.** Homebrew 7 asks to trust its `softnet` dependency first:

   ```sh
   brew trust --formula openai/tools/softnet
   brew install openai/tools/tart
   ```

2. **Make the base VM:** `scripts/ci_vm.sh create`. It downloads the base image (25 GB), grows its
   disk to 100 GB, since the image's 50 GB leaves 12 GB free (the image grows its APFS container to
   fit at boot), and copies this Mac's Xcode into it,
   with its license accepted and its first-launch setup run. The image already logs its `admin` user
   in by itself, has `sudo` without a password, Homebrew and `gh`, and the agent `tart exec` talks to.
3. **Register the runner:** on GitHub, Settings → Actions → Runners → **New self-hosted runner**,
   and copy the token from its `./config.sh` line (it expires within an hour). Then run
   `scripts/ci_vm.sh register` and paste the token at its prompt. It downloads the runner into the
   base, checks its digest, and registers it as `dirnex-vm` with the label `dirnex-mac`.
4. **Start it:** `scripts/ci_vm.sh install`. A LaunchAgent starts the VM now and at every login.
5. **Set the variable** `DIRNEX_RUNNER` to `mac`.
6. **Settings → Actions → General → Approval for running fork pull request workflows from
   contributors → Require approval for all external contributors.** The repo is public, so without
   this a pull request from a fork runs its code on the Mac as soon as it's opened. Read the diff of
   such a pull request before you approve its run.

A second Mac set up the same way shares the work: GitHub gives each job to whichever runner is free.
Give its runner another name (`RUNNER_NAME` in the script), since `register` replaces a runner of the
same name.

### Living with it

- **It starts when you log in**, with nothing more to do after a restart. `scripts/ci_vm.sh status`
  says whether the runner is waiting or in a job, and `~/Library/Logs/Dirnex-CI-VM.log` has the
  VM's starts and stops. `scripts/ci_vm.sh shell` opens a shell in the running VM.
- **A change to the VM goes into the base**, never into the clone, which the next start replaces.
  Run `scripts/ci_vm.sh uninstall` first, so the base and a clone never run one runner at once, then
  `install` again afterwards.
- **The Mac must be awake.** A job queued while the lid is closed starts when it opens. Closing the
  lid during a job fails it; *Re-run jobs* starts it again.
- **Jobs run one at a time.** CI's three jobs follow each other, and a release started during a CI
  run waits for it to end.
- **The VM builds with the Xcode `create` copied from this Mac**: 27.2 when it was set up, against
  Xcode 26 on GitHub's `macos-26`. After an Xcode update, run `create` again (with the VM
  uninstalled), which replaces the VM's copy, then cut a beta before the next stable release.
- **It takes 8 of this Mac's cores and 16 GB of memory** while it runs (`CPUS` and `MEMORY_MB` in the
  script, applied by `create`).
- **It has no sound device** (`--no-audio`). With Tart's default audio pass-through, every beep in
  the app tests made the VM open the Mac's microphone, and Bluetooth headphones dropped to mono for
  a few seconds each time.
- **It keeps the VM's clock on this Mac's and starts a runner that has stopped.** On 2026-11-17 the
  clone came up 18 minutes behind, GitHub refused the runner's sign-in as expired, and the runner
  read that as a deleted registration and stopped its service, which never retries: the VM stayed
  up with no runner for 13 hours and every job waited. The loop now sets the clock before starting
  the runner and every minute after, since a Mac that sleeps leaves the VM's clock behind too, and
  starts the runner again up to five times in a row. Both show in the log.
- **It fills the clone's package cache before the runner starts**, from this checkout's HEAD sent
  in over `tart exec -i`, about 15 s per start. The repository is private and the VM has no sign-in
  for it: on 2026-11-25 a `git clone` there waited in Git Credential Manager for a sign-in nobody
  could give, and the runner never started. In a fresh clone the first full download of Sparkle failed
  inside a job four times in two days (`curl 56 LibreSSL SSL_read: … bad decrypt`, partway in, every
  package alike), while about 50 made from outside a job never did, so the cause is still unknown.
  Every job that started from a filled cache went through. A job then fetches only what changed;
  if the cache can't be filled, the log says so and jobs download the packages as before.
  The same error stopped CI's SwiftLint download in two Lint jobs in a row (2026-11-21 and 11-22),
  while that download made through `tart exec` went through five times out of five, so the Lint
  job's downloads retry, with the digest check judging what arrives.
- **A change to the script reaches the loop only through `uninstall` and `install`.** The running
  loop keeps the functions it read at login, and its nightly restart boots the clone with them.
- **Between nightly restarts the clone keeps its state from job to job.** The release puts the
  keychain list back at the end, the app tests build in the job's own folder (`$RUNNER_TEMP`, emptied
  after each job), and *Crash reports* reads only the reports written during the run. Keep it that
  way when adding a step: anything written outside `$RUNNER_TEMP` and the checkout is still there
  for the next job that day.
- **The runner updates itself** in the clone when GitHub releases a new one, and the next clone
  starts from the base's version again. Running `register` again brings the base up to date.

## Cutting a release

Two ways, both run the same job:

- **Beta (easiest)** — Actions → *Beta* → *Run workflow*. It picks the next `-beta.N` for you and
  hands off to the Release pipeline. See [Cutting a beta](#cutting-a-beta) below.
- **Tag push** — `git tag v0.1.0 && git push origin v0.1.0` for a stable release, or
  `git tag v0.1.1-beta.1 && git push origin v0.1.1-beta.1` for a beta. The version *and the channel*
  come from the tag (a `-beta.N` suffix means beta).
- **Manual** — Actions → *Release* → *Run workflow*. Leave the version blank to bump the patch of
  the `VERSION` file (and commit the bump), or type an explicit version — including a `-beta.N` one
  to cut a beta (a beta version is **not** written back to the `VERSION` file). Tick *draft* to
  stage the release without publishing it or touching the live feed.

### Cutting a beta

Actions → **Beta** → *Run workflow*. Both inputs are optional:

| Input | Leave empty | Or set it to |
| --- | --- | --- |
| `base_version` | previews the next patch — `VERSION` + 1 (so `0.0.3` → betas of `0.0.4`) | a plain `X.Y.Z` to preview a minor/major instead, e.g. `0.1.0` |
| `draft` | publishes normally | tick to stage without touching the live feed |

It reads the `v<base>-beta.*` tags that already exist and takes the next number — first run gives
`v0.0.4-beta.1`, then `-beta.2`, and so on — then calls
[`release.yml`](../.github/workflows/release.yml) through `workflow_call`. **All the real work
(signing, notarization, appcast merge, GitHub release) happens in that one workflow**;
[`beta.yml`](../.github/workflows/beta.yml) only answers "which version is next?", so there is no
second copy of the pipeline to drift. A beta never rewrites the `VERSION` file — that tracks the
stable line only.

**A staged draft is published by the next normal run.** A draft has no tag until it's published, so
the next run takes the same `-beta.N`, replaces the draft's DMG with its own, and publishes it from
the new commit. One trap remains: the draft and that release get the **same build number**, because
the number comes from the published feed, which a draft doesn't touch. So a copy installed by hand
from the draft is never offered that release. Reinstall such a copy from the published release.

> **Build numbers are shared across channels on purpose.** Sparkle ranks candidates by
> `CFBundleVersion`, so it must increase globally, not per channel. `github.run_number` is
> per-workflow-*file*, so a beta run counts separately from a stable one and would restart at 1 —
> which would stamp a beta *below* the installed stable and it would never be offered. The Release
> workflow therefore floors every build number at "highest build in the published feed + 1", so all
> releases share one number line no matter which workflow started them.

The run produces:

- On the **tag** release: `Dirnex.dmg` — the signed, notarized, stapled disk image. Stable tags are
  marked *Latest*; beta tags are marked *Pre-release*.
- On the fixed **`appcast`** release: `appcast.xml` — the merged Sparkle feed, served at the stable
  `releases/download/appcast/appcast.xml` URL every app checks. This release is infrastructure —
  don't delete it.

## The licensing switch and the release date

Two values are baked into every release build's `Info.plist` (PLAN.md §M29):

- **`DirnexReleaseDate`**, the UTC day the release was cut (`YYYY-MM-DD`). A license covers every
  build released on or before its end day. The *Resolve release values* step takes one timestamp
  for the whole run, and both this date and the appcast item's `<pubDate>` come from it. So the
  app can judge an update from the feed before installing it, and gets the same answer the installed
  build will give.
- **`DirnexLicensingEnabled`**, `YES` or `NO`. With `NO` (the default), nothing about licensing
  appears: no License tab, no license commands, no reminder, and a `dirnex://` license link is
  ignored. With `YES`, it all appears, and the reminder starts its 30 quiet days on the first launch.

The switch is the repository **variable** `DIRNEX_LICENSING` (Settings → Secrets and variables →
Actions → **Variables**, not Secrets):

| `DIRNEX_LICENSING` | Beta builds | Stable builds |
| --- | --- | --- |
| unset, or `off` | off | off |
| `beta` | **on** | off |
| `all` | **on** | **on** |

Any other value fails the run. The plan is `beta` for the first beta that should remind (M29 Slice
6), and `all` on the day the store opens. Each run's log says which it used ("Licensing switch: …"),
and `scripts/build_app.sh` reads both values back out of the exported app and fails the run if they
aren't what it passed.

Builds made any other way (Xcode, `xcodebuild`, anyone's own build from source) leave both values
empty: licensing off, and undated. A Debug build still *shows* the License tab and the two commands,
so they can be worked on, but it doesn't remind unless it's launched with a preview argument (next
section).

### Trying the reminder

- **In a Debug build**, launch with `-DirnexDebugLicenseDaysAhead 31`. Reminding switches on with
  the clock 31 days ahead, so the reminder appears at launch and the titlebar label shows. Add
  `-DirnexDebugLicenseBuildDate 2028-01-01` to pretend the build came out on that day: a license
  that ended before it then shows the **Renew** version. A Debug build keeps the reminder's record
  in memory only, and it accepts keys signed with the test key (`tools/license sign --test` in the
  private repo).
- **In a beta with the switch on**, fake the 30 days by moving the start of the quiet period back,
  with Dirnex quit:

  ```sh
  defaults write app.dirnex.Dirnex Dirnex.pref.licenseGraceStart -date "2026-01-01 00:00:00 +0000"
  ```

  The next launch reminds. `Dirnex.pref.licenseReminderLastShown` holds the last time it appeared.
  Delete both keys to start the 30 days again.

### Trying the update notice

The notice appears before an update that the license held doesn't cover. To try it without
releasing anything, serve a local feed offering Dirnex 1.4.0, released on a day after the key's
last day:

```sh
python3 Tooling/fake-update-feed.py 8766 2027-04-01 /tmp/feed.log
```

Quit Dirnex, then launch it pointed at that feed. The feed is a launch argument, so the real
preferences never gain it, and the next normal launch uses the real feed again:

```sh
open -n /Applications/Dirnex.app --args -SUFeedURL http://127.0.0.1:8766/appcast.xml
```

- **By hand.** With a key that covers the running build, the launch probe lights the titlebar
  indicator. Clicking it, or Check for Updates…, brings the notice. **Update Anyway** brings
  Sparkle's own update window; close it there. The feed answers the DMG with a 404, so nothing it
  offers can install, and every request for it is logged with `"download": true`.
- **In the background.** Add
  `-SUEnableAutomaticChecks '<true/>' -SUAutomaticallyUpdate '<true/>' -SUScheduledCheckInterval '<integer>3600</integer>'`
  and leave Dirnex running for more than an hour. Dirnex's own launch probe counts as Sparkle's last
  check, and an hour is Sparkle's shortest interval, so the first background check comes an hour
  after launch. With the key, the log shows the feed fetched again and no download. Run the same
  launch once **without** a key as the control: that one asks for the DMG. Without the control, a
  log with no download would also fit a background check that never ran.
- A key can be a launch argument too (`-Dirnex.pref.licenseKey dnx1.…`), which keeps it out of the
  real preferences. A release build accepts only keys signed with the production key; a Debug build
  also accepts test keys.

### Revoking a license

Dirnex checks keys offline, so a license the store took back reaches the app in a release: the list
is compiled in (`LicenseRevocations.compiled` in
`DirnexCore/Sources/DirnexCore/Services/LicenseRevocations.swift`, PLAN.md §M40). It applies from the
release that carries it on. A build released earlier goes on accepting the key.

Add one line per license, as the store's admin page shows it:

- **`.license("<id>")`** for a revoked license: a full refund, a chargeback, or a revocation by hand.
  No key of it counts, Settings ▸ License says it's no longer valid, and the reminder treats the Mac
  as unlicensed.
- **`.renewal("<id>", until: "YYYY-MM-DD")`** for a renewal that was refunded, with the end day the
  license has now. The server only puts the old dates back, and the renewed key, with the same id
  and a later end day, would otherwise cover the renewed year. A key of that license is read as
  ending on that day.

A trailing comment may give the day the line was added, and nothing else: not the reason, which a
public list shouldn't pair with an id, and never a name or an address. The store's Privacy Policy
says the list holds only the id. `LicenseRevocationTests` fails on an id the signer couldn't
have written and on a day that doesn't read. A revoked key stays stored, so taking its line out
restores it in the next release.

To try a line in a Debug build, add one for a test key's id (`tools/license sign --test`), build, and
launch with that key as a launch argument (`-Dirnex.pref.licenseKey dnx1.…`). Take the line out before
committing.

## Report a Bug's address

A third value baked into `Info.plist` (PLAN.md §M30): **`DirnexBugReportURL`**, where *Help ▸ Report
a Bug…* sends. The item and its command exist only in a build that carries one.

It comes from the repository **variable** `DIRNEX_BUG_REPORT_URL` (Settings → Secrets and
variables → Actions → **Variables**), for beta and stable builds alike:

- **unset or empty:** no Report a Bug in the build;
- **`https://dirnex.app/api/bug-reports`:** the item shows, and reports go to the store's server.

Anything that isn't an `https://` address fails the run, since the app would ignore it and hide the
item without a word. Each run's log says which it used ("Report a Bug: …"), and
`scripts/build_app.sh` reads the value back out of the exported app, as it does the other two.

Builds made any other way carry none. A Debug build shows the item when launched with
`-DirnexDebugBugReportURL <address>`, which also accepts plain `http` to this Mac (for
`Tooling/fake-bug-report-endpoint.py`, or the store's server on a laptop).

## What the app does with it

- **Check for Updates…** lives in the app menu (and the ⌘K palette as `app.checkForUpdates`); it
  asks Sparkle to check the feed now.
- Sparkle also checks periodically in the background once the user has opted in on first launch.
- **Receive beta updates** (Settings → General) decides whether beta items are eligible; see
  [Update channels](#update-channels-stable-and-beta).
- Only a DMG whose appcast entry is signed with our EdDSA private key will ever be offered, and the
  hardened-runtime + notarization means Gatekeeper installs it without warnings.

> **Feed migration (one-time):** the feed URL moved from `releases/latest/download/appcast.xml` to
> the persistent `releases/download/appcast/appcast.xml`. Builds from before this change (≤ v0.0.3)
> still check the old URL, so install the first release cut after the move manually once; every
> release after that updates in place.

## Building locally (without publishing)

`scripts/build_app.sh` archives and exports the app; `scripts/make_dmg.sh` packages it. Exporting a
Developer ID build needs the signing identity in your keychain. For a plain compile check, a normal
`xcodebuild -scheme Dirnex build` (or opening the project in Xcode) is enough — Sparkle is a regular
Swift Package dependency and builds in every configuration.
