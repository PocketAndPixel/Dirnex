# Dirnex — implementation plan

A dual-pane, keyboard-first file manager for macOS in the spirit of Total Commander,
built native (Swift), with macOS-only superpowers TC never had: Quick Look, Spotlight
search, APFS clones, Finder tags, a command palette, and universal undo.

Status: **M0–M45 shipped** (14 languages; M29's licensing is on in betas, off in stable until the
store opens; M30's Report a Bug is in every release built while `DIRNEX_BUG_REPORT_URL` is set) ·
Created: 2026-07-05 ·
Log: [docs/HISTORY.md](docs/HISTORY.md) · What works where:
[docs/LOCATION-SUPPORT.md](docs/LOCATION-SUPPORT.md)

---

## 1. Product goals

**Must be true at 1.0:**

- Fully operable without a mouse. Tab switches panels, typing filters, F-keys drive
  operations, selection is independent of the cursor.
- File operations never block the UI. Everything runs through a background queue with
  progress, pause/resume, and conflict resolution.
- Feels native: Quick Look, Trash, drag-and-drop, dark mode, Finder tags, share sheet.
- Fast on ugly inputs: a 100k-entry directory opens and scrolls without jank.
- Undo works for file operations, not just text fields.

**Non-goals (for 1.0):**

- Windows/Linux ports.
- App Store distribution (sandbox is incompatible with a real file manager).
- An open binary plugin API (revisit post-1.0; automation hooks cover most needs).
- Cloud-provider integrations beyond what the filesystem already exposes
  (iCloud/Dropbox folders work as folders; no proprietary APIs). **One exception, taken
  2026-09-13: iCloud Photos through Apple's PhotoKit (§M28)**, because the Photos library exposes no
  browsable filesystem at all — without the API there is nothing to show.

## 2. Architecture decisions (locked unless proven wrong)

| Decision | Choice | Rationale |
|---|---|---|
| Language | Swift 6, strict concurrency | Native perf, actors fit the operation engine |
| File panes | AppKit `NSTableView` | 100k rows, total keyboard control; SwiftUI still weak here |
| Secondary UI | SwiftUI (settings, palette, dialogs, onboarding) | Velocity where perf doesn't matter |
| Core logic | `DirnexCore` — local SwiftPM package, zero AppKit imports | Testable headless; UI is a thin client |
| VFS | Protocol-based virtual filesystem from day one | Archives/SFTP become "just another backend"; retrofitting is painful |
| Watching | FSEvents (per-directory, coalesced) | Live panel refresh |
| Copy path | `copyfile()` with `COPYFILE_CLONE`, fall back to chunked copy with progress callbacks | Instant same-volume APFS copies |
| Delete | Trash via `NSWorkspace` by default; permanent delete behind a modifier | Safety first |
| Sandbox | None. Developer ID + notarization, distributed outside MAS | Needs Full Disk Access |
| Updates | Sparkle 2 | Standard for non-MAS apps |
| Min macOS | 14 (Sonoma) | Modern APIs, still covers the realistic user base |
| Persistence | JSON/plist for config; SQLite for frecency + undo journal | Boring and debuggable |

### Core abstractions

```
DirnexCore
├── VFS
│   ├── VFSBackend (protocol): list, stat, read, write, capabilities
│   ├── VFSPath: backend id + path within backend (composable: zip inside sftp)
│   ├── LocalBackend (M1) · ArchiveBackend (M4) · SFTPBackend (M5) · FTPBackend (M13)
│   └── DirectoryModel: sorted/filtered snapshot a panel renders; FSEvents-driven
├── Operations
│   ├── Operation (copy/move/delete/rename/pack): source set → destination
│   ├── OperationQueue actor: serial-per-volume scheduling, pause/resume, ETA
│   ├── ConflictPolicy: ask / overwrite / skip / keep-both / newer-only
│   └── UndoJournal: reversible record per operation (SQLite)
└── Services
    ├── Frecency store · Favorites · History
    ├── Search (mdfind + streamed content grep)
    └── GitStatusProvider (M6)
```

**Rule:** the app target contains no file-manipulation logic. If it touches bytes,
it lives in `DirnexCore` and has tests.

## 3. Repository layout

```
Dirnex/
├── PLAN.md                     (this file: decisions + what's next)
├── docs/                       (NOTES.md gotchas · HISTORY.md M0–M19 log · RELEASING.md)
├── Dirnex.xcodeproj            (app target, thin)
├── Dirnex/                     (AppKit/SwiftUI app sources)
│   ├── Panels/                 (NSTableView pane, tabs, path bar)
│   ├── Palette/                (Cmd+K)
│   ├── Dialogs/                (conflicts, progress, multi-rename)
│   └── Settings/
├── DirnexCore/                 (SwiftPM package)
│   ├── Sources/DirnexCore/
│   └── Tests/DirnexCoreTests/
└── Tooling/                    (CI scripts, notarization, fixtures generator)
```

---

## 4. Milestones

Sizes are relative (S ≈ days, M ≈ 1–2 weeks, L ≈ 3+ weeks of focused work).
Each milestone ends in something runnable; no milestone depends on a later one.

### Shipped: M0 → M45 (2026-07-05 → 2026-12-13)

Every milestone is closed. The checklists and the full per-pass progress log — what was probed,
decided, and rejected — live in **[docs/HISTORY.md](docs/HISTORY.md)**; source comments citing
`PLAN.md §M5` and the like refer to those sections.

| | Milestone | Landed | Left deliberately undone |
|---|---|---|---|
| M0 | Scaffolding | 07-05 | — |
| M1 | Read-only dual-pane browser | 07-06 | — |
| M2 | Operation engine | 07-07 | Side-by-side text diff in the conflict dialog — **since shipped** 2026-10-22 with M31 Slice 4, as Compare Contents… for two local files whose bytes are here |
| M3 | Discoverability layer | 07-08 | SQLite stores (JSON is fine); per-workspace palette entries — **since shipped** 2026-11-18 with M40 Slice 1 |
| M4 | VFS payoff | 07-12 | libarchive C-module gate (`bsdtar` instead); search tag chip + content-grep fallback — the chip **since shipped** with M6, the fallback 2026-11-18 with M40 Slice 3, for a folder Spotlight does not index |
| M5 | Network and sync | 07-14 | — |
| M6 | Mac-native power features | 07-19 | — |
| M7 | Release readiness | 07-19 | — |
| M8 | The sidebar as a first-class surface | 07-21 | Dragging a *remote* (SFTP) folder into the sidebar — stays menu-only, **since shipped** 2026-11-10 with M38 Slice 4, for SFTP, FTP, WebDAV and S3; Recents ordered by modification date, not the true last-used stamp — **since shipped** 2026-11-18 with M40 Slice 2 |
| M9 | iCloud Drive, for real | 07-21 | Per-item download percentage (macOS exposes none through the URL resource keys); Put Back inside the iCloud trash — the origin is an opaque provider reference with no path in it |
| M10 | Google Drive and Docs | 07-22 | A real Drive API backend (OAuth + Drive v3, native Docs export/import) — dropped 2026-07-22; sync status in Drive's *mirror* mode, which macOS exposes to no one but Finder |
| M11 | F4 Edit, and Quick View at full size | 07-22 (text preview 07-27) | A built-in text editor (F4 hands the file to the user's own); write-back for archive and SFTP files — **both since shipped**, archives 2026-08-09 and SFTP with M21 Slice 10; a slideshow timer or thumbnail filmstrip in the preview — the timer **since shipped** 2026-11-15 with M39 Slice 16, the filmstrip left to M15's grid |
| M12 | Localization — 14 languages | 07-29 | The stock Finder-tag *names* in the ⌃T menu (`DirnexCore` `systemTagName` data) — **since shipped** 2026-11-19 with M40 Slice 6, as the account's own Finder favorites; the AppleScript `.sdef` *terminology*, since renaming a verb breaks users' scripts (its error messages did translate); a lint rule keeping bare literals out of UI files (the repeated sweeps stand in for it) — **since shipped** with M40 Slice 6; the "Results for Search results" stutter, a wording decision rather than a translation gap — **since shipped** with M40 Slice 6, as "Search Results"; RTL — none in the shipped set |
| M13 | FTP and FTPS | 07-25 | `MLSD` (`curl` cannot send it) — **wrong, and since shipped** 2026-10-19: `curl -X MLSD` works, and it now times every row of a server that answers it, with a per-server time zone for those that do not; FTP-side `DirectorySync` by timestamp (unreliable by construction — LIST stamps are year- and zone-less); write-back for files edited in place over FTP — **since shipped** with M21 Slice 10, which generalized the remote edit path to every backend that accepts uploads; an opportunistic "TLS optional" client mode (a password-downgrade vector — rejected 2026-07-26) |
| M14 | Checksums and attributes | 07-30 (escalation 08-02) | Split/combine files (dropped 2026-07-29 — FAT32's ceiling, floppy/CD spanning and mail limits are all gone on macOS); multi-selection and recursive **privilege escalation** (the flat single-item path proves the mechanism; those sheets refuse a root-only change by name) — **since shipped** 2026-11-18 with M40 Slice 4, one password for any number of items; escalating the *undo* of a non-owned change (still refused with `attributeRestoreNeedsAdministrator`, not escalated) — **since shipped** 2026-11-19 with M40 Slice 5 |
| M15 | The tree view, and color the user chooses | 08-02 | The **thumbnail grid, brief view and the `PaneSurface` extraction** (cut 2026-08-02 — the three are one unit, and `FileTableView` is a 25-method contract a grid satisfies none of); a memo in front of `fnmatch` (measured unnecessary — 0.46 ms per full reload for 5 rules); size bars in tree mode, withdrawn at close and re-scoped per parent directory in a follow-up (`SizeVisualization(tree:)`) |
| M16 | Quick View: source or page | 08-06 | Markdown and RTF as dual-style types — markdown was taken up at M18, RTF **since shipped** 2026-11-12 with M39 Slice 3 — and `.webarchive` / `.mhtml`, which need `loadData` rather than a file load — **since shipped** 2026-11-12 with M39 Slices 1–2, sealed in the core; the JavaScript mark in the *pane*-size preview, which had no header to carry it — **since shipped** 2026-10-14, when ⌃Q took the full-window header |
| M17 | Syntax highlighting in Quick View | 08-06 | A **theme picker** (the colors are a fixed light/dark table, no Settings surface) — **since shipped** 2026-11-14 with M39 Slice 10: VS Code, Xcode and GitHub; the constructs a regex-free single pass cannot reach — string interpolation, JS regex literals, heredocs, Swift raw strings, JSX, and semantic coloring of any kind; **line numbers, folding and a minimap**, which are editor features Dirnex hands to the user's own editor; highlighting inside the *rendered* HTML style, which is the page's own business; a **key-vs-value** distinction in JSON, and Markdown's **setext headings** and **indented code blocks**, all three of which need a lookahead or a previous line the single pass does not keep, and Ruby's `=begin` block comment — all four **since shipped** 2026-11-14 with M39 Slice 9, still with no state stack; and any third-party highlighter — Highlightr (a JS engine on every cursor step) and tree-sitter (a C dependency plus a grammar per language), both rejected 2026-08-06 |
| M18 | Quick View: Markdown as a document | 08-07 | **Raw HTML passthrough** — CommonMark says to pass it and a preview that renders on *cursor movement* must not, which is also what keeps the generated page inert; **full CommonMark conformance** (the target is what the file's author sees on GitHub for an ordinary document, pinned by a corpus of real files, with an unreadable construct rendering as its literal text); **math and LaTeX, footnotes, definition lists, emoji shortcodes and wiki links** — **since shipped** 2026-11-13 → 11-14 with M39 Slices 6–8, math as MathML; every mermaid diagram type outside **flowchart and sequence** (a class diagram, gantt, state chart or ER diagram falls back to a code fence naming itself, as does an unsupported construct *inside* a supported type) — state, class, ER and gantt **since shipped** 2026-11-15 with M39 Slices 13–15; **following a link to another file**, since turning a preview into a browser needs its own history and its own way out — **since shipped** 2026-11-13 with M39 Slices 4–5, by moving the pane, whose Back is the way out; **RTF**, the other type M16 left in the same sentence — `NSAttributedString`'s job, sharing nothing with a renderer — **since shipped** 2026-11-12 with M39 Slice 3; **rendering as you type** and editing of any kind (§M11's call, unchanged); and **exporting the rendered page** to HTML or PDF, which is a file operation and belongs in the operation engine with a destination and a conflict policy — **since shipped** 2026-11-14 with M39 Slices 11–12, through F5's queue |
| M19 | Encryption | 08-09 | **`zipcrypt` and AES-128** (the first is broken, the second buys nothing on hardware AES — both taken at open); **encryption for any container but zip**, since libarchive's 7-Zip writer refuses it and tar has no notion of it; **a passphrase for the paths that are not F5** — preview and *nested*-archive entry failed with `passphraseRequired` rather than prompting, and the encrypted route extracted the whole archive rather than the requested members, so a member filter plus a per-archive passphrase held for the session was its own slice (the passphrase half **landed 2026-08-09**, user-reported — see HISTORY.md ▸ After M19; the **member filter landed 2026-08-25**, closing the milestone: `ArchiveMemberFilter` skips what nobody asked for, and one member of a 600 MB archive costs 0.001 s against 1.53 s); **encrypting in place**, or any gesture that removes the plaintext afterwards, because that delete belongs to the user with the Trash's own rules in view; and **vault paths in anything the user saved on purpose** — a named workspace or a favorite pointing inside a vault is kept, since §6's rule is about what Dirnex remembers *without being asked* (the derived-data clause itself was closed 08-09 by fixing the frecency index and session restore, not by stating the leak — see HISTORY.md §M19 ▸ Follow-up) |
| M20 | Every place reachable without the sidebar | 08-12 | Individual places as ⌘K palette results (the palette is a registry of *commands*, places are live data — a different mechanism, worth its own decision) — **since shipped** 2026-11-18 with M40 Slice 1, as rows of the one list, the way user scripts already were; reordering or editing places from the menu, which stays the sidebar's job; a Finder-style "Computer" or "Network" destination, which is not a place Dirnex has; and a **Help menu** — Slice 2 claimed Help ▸ Search made "Trash" findable and the app declares no Help menu at all, so adding one is its own decision and was not taken |
| M21 | Amazon S3, and the mounts we already reach | 08-19 | **Atomicity of any kind** — a prefix rename or delete is N copies and N deletes, so stopping partway leaves items under both names, and no layer can make it otherwise; **a byte counter during a server-side copy**, which would cost a round trip per object (~25 min of pure latency on a 50 000-file prefix), so those jobs report items; **`copyMetadata` and `DirectorySync` by timestamp**, since S3 has no settable mtime, no permissions and no symlinks; **a File Provider mount** (Mountain Duck / `rclone mount` territory — a different product with a different lifecycle); **AES-style client-side encryption, versioning, lifecycle rules and storage-class changes**, none of which a file manager's ten verbs have a place for; and **the 200-committed multipart refusal seen from Amazon**, which AWS documents and answers `412` with the code in practice, so it stays pinned against our own SigV4-verifying endpoint |
| M22 | Find Files on a connected server | 08-16 | **Content-grep and tags remotely** — no remote backend can answer either without reading every file, so `SearchFields` withholds them rather than skipping the clause (which would return *more* results under the same name); **an exact remote timestamp**, since FTP's `LIST` stamps are year- and zone-less on the server's clock — **since shipped** over FTP for servers that answer `MLSD` (2026-10-19); **searching an S3 *account* pane**, whose rows are buckets — "search every bucket" is a different and much more expensive question than the one ⌥F7 asks — **since shipped** 2026-11-10 with M38 Slice 5, each bucket up to a bound stated before the search; and GNU `find -printf`, retired at the probe rather than handled, since choosing it would have shipped the common case unverified — POSIX `find … -exec ls -ldn {} +` instead, at the cost of the date column |
| M23 | Copy, paste and drag, wherever the file is | 08-26 | Dragging a *folder* out of a server as a promise (a promise is one file; a recursive fetch behind a Finder drop has no progress surface and no way to stop it) and dragging an archive **member** out to another app, for the same reason one layer along — an encrypted archive would have to raise a passphrase sheet behind somebody else's drop, and `extractArchiveSources` reports failures with an alert rather than through a completion handler, so it would need Slice 4's always-answers contract first (taken by the user 2026-08-26, F5 copy-out being the route); `⌥⌘V` move-paste into an archive, which stays gated where it was; a *drop* into a browsed archive, where ⌘V adds by repacking and a drag does not; and the pasteboard as an automation surface — nothing here is scriptable that F5 was not. **Left for a human**, since a drag *session* cannot be synthesized: an actual drag between two panes and a Finder drag onto a connected server. A drag from a server into Finder **ran live 2026-10-24**, where a marked set dropped nothing until it was fixed (HISTORY.md §M32) |
| M24 | Every local-only feature, on a file that is not local | 08-28 | **Content-grep and tag search on a server**, withheld at M22 for the reason that has not changed — no remote backend can answer either without reading every file; **ACLs and extended attributes remotely**, which SFTP and FTP do not carry at all; **Open in Terminal for an SFTP account**, which is an `ssh` session and a different feature — **since shipped** 2026-11-10 with M38 Slice 3; and a **folder that is not already here**, refused by every one of the seven hand-offs — a folder is an unknown number of objects in an unknown number of requests, and copying a tree out is F5's job |
| M25 | What a remote write carries, and what a remote delete costs | 08-29 | **A Trash the protocols do not have** — taken at §7 on 08-29, and the one part of the milestone that closed by not being built; **owner and group in a remote Get Info**, because `chown`/`chgrp` take a numeric id while `sftp`'s own `ls -la` prints names, so a panel built on a listing has nothing to send — **since shipped** 2026-11-10 with M38 Slices 1–2, by name over the exec channel; **comparing by timestamp on FTP and S3**, refused by construction and always will be — `LIST` is year-less and zone-less, and an S3 `LastModified` is when the object was *written*; and ACLs and xattrs again, which is a limit rather than a gap |
| M26 | Move to Trash, wherever the file lives | 08-31 | **The remote backends**, which have no Trash at all and are already degraded to a confirmed permanent delete (§M5, and M25 §7's decision not to invent one); **chasing the refusal further into TCC and `fileproviderd`**, which is not observable from here past the three candidates already eliminated — the fix does not depend on knowing which policy denies; and **Put Back for an item *Finder* deleted out of a provider domain**, or for anything trashed before the store shipped, both of which keep the honest answer the restore flow already gives by name. A **third** origin source landed 2026-09-20 — a network share's own `#recycle`, where the bin mirrors the original path so there is no record to be missing (HISTORY.md ▸ the follow-on log) |
| M27 | Legacy code-page archive names | 09-09 | **Inferring** the code page — no reader can, and a wrong guess is a plausible name for the wrong file, so it is a chooser over a preview and never a detector; **preserving an un-representable name byte-for-byte**, the rejected streaming rewrite, which keeps bytes nobody can read and still cannot extract that row *out* of the archive; and **persisting the declaration** across sessions, since it is a guess the user made about one archive and a wrong one silently outliving the session is worse than being asked again |
| M28 | iCloud Photos, as folders of originals | 09-13 | **Import, delete and album edits**, each a write Photos mediates with its own confirmation; **smart albums** — one a person made is returned by no PhotoKit fetch, and the system ones are views over the library rather than places; **shared albums, the Shared Library and hidden photos**, left out as Photos' own Library view leaves them out; **a per-asset time zone**, which PhotoKit does not expose, so months are cut in the Mac's; **⌘L inside the library**, which has no real directory to start from; and **Photos' lowercase `.mov`** for a Live Photo's movie, since a row's name is part of its path. **Exercised later that evening**: the download of an original that is only in iCloud, on clips recorded for it — the bar sat at zero and Stop was ignored until the request carried a progress handler (HISTORY.md §M28); after that fix a 219 MB copy arrived byte-identical and Stop on a 276 MB one stored nothing |
| M29 | A license, and the reminder it removes | 10-01 | **Revoking a refunded key inside the app** (the server marks it; an in-app list waits until refunds are actually abused) — **since shipped** 2026-11-19 with M40 Slice 7, as a list compiled into the core, starting empty; **trials that stop working, and activation limits**; **any copy protection beyond the signature**, since the source is open and the reminder is a request, not a lock; and **the Keychain** for the key, which is signed rather than secret. **Seen only in tests or a Debug build**: the Renew reminder on a release build, the prominent Renew… in Settings ▸ License, a pasted production key, and the 13:00 rule |
| M30 | Report a Bug, and a Help menu to hold it | 10-07 | **Anything the user didn't type or tick** in a report: no logs, no screenshots, no file names or paths, one crash report at most; **the website** naming Help ▸ Report a Bug…, until a stable release has it (the private repo's C8). **Seen only in tests**: Email Instead's draft, since this Mac's Mail has no account |
| M31 | A compare window of our own | 10-22 | **Editing, copying a block across and saving**, a later milestone's decision — **since shipped** as M33, for whole lines; **a three-way merge** — **since shipped** as M34; **a file over 64 MiB** in the window, refused by name and left to the external tools; **a binary comparison**. **Seen only through a probe**: a Mac with no external diff tool. **Not run live**: an external tool from the conflict dialog, FTP and S3 pairs, and Escape |
| M32 | WebDAV | 10-24 | **Depth infinity**; **locks of our own**, which M38's probe found add nothing worth holding one; **NTLM, Negotiate and OAuth**, NTLM and Negotiate **since shipped** 2026-11-10 with M38 Slice 6; **setting a time on Apache**, which has no way to take one (Nextcloud's `X-OC-Mtime` is used where it is answered); **Apache's offset PUT** as a segmented upload; **quota**, **since shipped** 2026-11-10 with M38 Slice 7 where the server reports one; **CalDAV, CardDAV, versioning and WebDAV ACLs**; **a Trash**, which the protocol does not have, so a NAS's `#recycle` softens the delete sheet instead. **All run live 2026-10-24**, on the NAS and a throwaway Apache, which found and fixed three bugs: ⌥F5 with a server folder in the set, Put Back into a folder deleted since, and dragging a marked set out (HISTORY.md §M32) |
| M33 | Copy a change across, and save | 10-26 | **Typing in a pane** and **find and replace**, M11's call; **copying every change at once**, which is F5; **a save that changes the encoding or the line endings**, since a save keeps both; **editing in the conflict dialog's window**, whose right-hand file waits on that dialog. **Not run live**: FTP and S3 sides, a Synchronize row compared again after a save, a side with nowhere to save, and an editor's unsaved edit met by a save |
| M34 | A three-way merge | 10-27 | **Synchronize as an entry point**, until a sync keeps a record of the last one; **three files picked by hand**, whose base would be a guess; **an archive member** changed behind an edit; **being git's merge tool**, which needs a command-line entry point; **conflict markers** in any form; **a merge that ignores whitespace**; **a binary file**. **Not run live**: FTP in the app, a batch's question, a file past the content check's limit, the take keys and the light appearance. Over SFTP and FTP a write between the check and the upload goes unseen, since that upload carries no condition |
| M35 | An SMB server's shares, as a pane | 11-05 | **Anything that writes to the list**: creating, renaming or deleting a share, or copying onto it; **a comment column** — **since shipped** 2026-11-19 with M40 Slice 8, as the comment after the share's name; **a way up from a share Finder mounted**, which keeps `..` → `/Volumes` — **since shipped** with M40 Slice 8, to that server's share list. **Not run live**: the plain permission sentence, since no share is listed to `dirnex-test` and refused; ⌘Return into the other pane; a saved sidebar row; `..` from a share typed into the sheet while its server is not connected; and marks inside a share after a relaunch |
| M36 | Drag and paste, where M23 stopped | 11-08 | **A folder for Teams, Chrome and the rest of Chromium**, which refuse a promise — **since shipped** the same day as a zip of the folder for every app but Finder, after Gmail answered "Attachment failed" for a folder, and **since 2026-11-09 as the folder itself, with the zip for an app the pointer enters with ⇧ held**, after VLC was handed a zip of a whole season (HISTORY.md, after §M36); **a folder inside an archive**, which probe P1 answers for too, leaving the extraction of a subtree behind the promise; **a folder dragged with files** losing its promise once the pointer has been over another app, the board's rewrite to file URLs being one way. **Not run live**: Edit ▸ Move Items Here being enabled, F5 from a server into an archive, an archive member into a Chromium app, and a server folder crossing another app on its way to Finder |
| M37 | Compare and merge, past M31 and M34 | 11-09 | **Aligning a byte comparison across insertions**, which needs gaps in the rows and a size limit, and has no oracle; **whitespace in a merge's regions**, labelled and offered as a take instead, so no edit goes missing in silence; **a sync's record with a side on a server**, **since shipped** 2026-11-11 with M38 Slices 8–9, keeping only what each sync copied; Go to Offset, copying bytes and Swap Sides in the byte view |
| M38 | Remote: what M8, M22, M24, M25 and M32 left | 11-11 | **WebDAV locks of our own**, since a lock around the save cannot see a write made before it, and one held from the download on would lock everyone else out while an editor is open; **OAuth for WebDAV**, which needs a sign-in flow and a token store; **a faster Find Files walk in Photos**, which saves about 1 ms a month while a name costs 2.0 ms an asset; **a quota over SFTP**, which the protocol does not carry. **Not run live**: real AWS, IIS, a Windows domain and a hosted Nextcloud; root over GNU coreutils; a password pin reconnecting through the Keychain itself; and the NAS for Open in Terminal, whose accounts may not run a command |
| M39 | Quick View | 11-15 | **A thumbnail filmstrip**, a second file list, which is M15's grid under *Still open*; **a second style for `.rtfd` and `.odt`**, neither of which is text; **a history of the preview's own**, since a followed link moves the pane and its Back is the way back; **anything Mermaid reads as config** — front matter's `config`, the today marker's style, `classDef`, `style` and `click` are skipped or named in the caption; **an Obsidian vault search** for a wiki link, which looks only in the document's folder; **a sibling image in an export** of a server's or an archive's document, since the export holds what the preview drew. **Not run live**: full screen, apart from following a link and the slideshow; the light appearance for several slices; a server as the location for most, which reach the same render through the file's bytes; a web link opening the browser; an export to or from a server; the compare and merge windows under a new theme; and a translation |
| M40 | Everything else | 11-19 | **Text inside a PDF or a Word file** where Spotlight does not index, since the walk reads plain text only, and **"Everywhere"**, which stays Spotlight's index; **a revocation list fetched from a server**, since Dirnex never asks one whether a license is real; **a Created date in an escalated step**, which no stock tool sets; **joining items that take the same command into one call**, not needed at 3 ms an item; **Size and Date on a share's row**, which the share list does not carry. **Not handled**: a share the mount spells in another case, and a source whose account was dropped for length. **Not run live**: a place inside a vault in ⌘K's recents and the ⌘-click; Recents over the whole index; a system-immutable item, an ACL carried to root and a cancel on a second body's dialog; a `dirnex://` license link and a production key; a guest mount, a share with a space and a folder mounted inside a share; and every translation but German |
| M41 | Copy and move dialogs | 11-17 | **Drag and drop and ⌘V**, which keep the queue bar alone, since the gesture names the destination and Finder does not ask; **F5 into or out of an archive**, which adds or extracts by its own route; **a count of the jobs ahead**, since a snapshot does not say which disks a job shares; **an undo record for a folder an error dialog's Abort leaves**, which nothing promises. **Not run live**: ⇧F5, ⇧F6 and a Copy rebound to a chord, all pinned by tests; a server at either end; a keeping-folders transfer across tree levels; the queue bar's Pause while the dialog is up; the error dialog on the progress sheet; the light appearance; and a translation |
| M42 | Video and audio in Quick View | 11-20 (passes to 12-08) | **Codecs macOS cannot decode**: VP8, Theora, VC-1 and WMV, RealVideo and MS-MPEG-4 v3, which get the card — WMV3 **since shipped** with M44, and WMV1 and MS-MPEG-4 v3 with M45 — while MPEG-4 Part 2 past the simple profile became M43 and DTS a decoder of the core's own; **any codec library** (ffmpeg, libVLC, libvpx), for the licence, the size and §2; **a MediaExtension format reader**, which needs a restricted entitlement with a provisioning profile and a switch each user turns on; **subtitles** — **since shipped** with M45; **streaming a server's file** without fetching it, since the remote preview's size allowance still applies; **video in the slideshow**; **DTS's extensions**, and DTS in an MP4 or MOV, which plays silent. **Not handled**: HEVC's field coding, 10-bit and 4:4:4 pictures in the deinterlacer, MPEG-2 field pictures in two blocks; ADPCM, A-law and µ-law, E-AC-3 behind the AC-3 tag, and HEVC, DV and uncompressed pictures in an AVI; whether the centered name may leave the center beside a clock with hours. **Not run live**: a translation other than German and Russian, a VP9 or AV1 decoder on another Mac, Vorbis or AAC with sound in a real Matroska or AVI file, the header's sound menu opened by a click and AVKit's own, full screen for autoplay, a change of size and DTS, and DTS's perfect-reconstruction filter |
| M43 | MPEG-4 Part 2 past the simple profile | 12-09 | **Global motion compensation**, which no encoder here writes, and static sprites, a shape other than a rectangle, scalability, NEWPRED and reduced resolution, none of which anything on this Mac writes, so a layer using any keeps the card; **data partitioning and reversible codes**, until a file needs them; **MS-MPEG-4 v3**, a codec of its own — **since shipped** with M45; **the advanced simple profile in an MP4 or MOV**, which AVFoundation answers for; **DivX's packed B-pictures in a Matroska track**; and, at the close (Oleg), **the workarounds FFmpeg applies to old DivX, Xvid and Lavc streams**, **the pixel shape the layer states** and **full range**, since all eight of the share's films are one Xvid shape at square pixels and play. **Not tested**: a layer header in mid-stream resetting the field-time unit, an interlaced B-plane whose field times are out of order, `intra_dc_vlc_thr` other than 0, the header extension code, and VideoToolbox as a second oracle. **Not run live**: bottom field first, which the app tests play |
| M44 | Windows Media in Quick View | 12-10 | **WVC1**, VC-1's advanced profile, with interlacing and most of the patents still live; **WMV1, WMV2 and MS-MPEG-4 v3**, codecs of their own, so the ASF sample keeps the card — all but WMV2 **since shipped** with M45; **WMA Pro, Lossless and Voice**; **multires**, which FFmpeg 9.1 reads and never uses, so nothing could check ours, and **sync markers**; **STRUCT_C's reserved bits set the way older WMV3 streams set them**, refused rather than decoded wrongly; **WMV3 in an AVI**, which AVI's codec table lacks and no file here holds. **Not tested**: a sound frame begun in one ASF object and finished in the next. **Not run live**: the sound of any WMA file, the 1440p sample's smoothness in a window nothing covers, a seek in a B-picture clip, and the four main-profile tools, which the app tests play |
| M45 | MS-MPEG-4 v3, WMV1 and subtitles in Quick View | 12-13 | **MS-MPEG-4 versions 1 and 2, and WMV2**, which keep the card; **subtitle files beside the film**, which none of the 628 here has; **VobSub and any other subtitle format**, listed in the menu as "can't show"; **a line's placement, font and color**, so an ASS line marked for the top shows at the foot; **the line on screen after a seek in a file whose index names no text**; **a track with only a few lines and nothing to say so**, which about five of 440 files open on; **the last place's PGS line for about 50 ms after a seek**. **Not tested**: an ASF with two sounds keeping the pick. **Not run live**: the sound beside an MS-MPEG-4 or WMV1 picture and its smoothness in a window nothing covers, a subtitle picked in AVKit's own menu, one for the hard of hearing kept for the next film, a PGS film over a share, and VoiceOver on a PGS line |

### Next

M45 (MS-MPEG-4 v3, WMV1 and subtitles in Quick View), asked 2026-12-10, closed 2026-12-13. It is
archived in [docs/HISTORY.md](docs/HISTORY.md), as are M36–M44 and the 2026-11-24 pass over what the
update to macOS 27.2 broke. **M46 is open.**

The app's share of selling Dirnex (the private companion repo `dirnex-home`, milestones C1–C15) was
two milestones, **M29** (a license, and the reminder it removes) and **M30** (Report a Bug), both
shipped and archived in [docs/HISTORY.md](docs/HISTORY.md). Neither changed what Dirnex *is*: it
stays open source, fully usable without paying, and it never asks a server whether a license is
real. Before the store opens (the private repo's C12), the licensing switch goes on for stable, and
two small changes are proposed: Help ▸ Release Notes opening the website's changelog, and a "Lost
your key?" link in Settings ▸ License.

### M46 — What a film, a song or a photo holds, in Get Info, and editing it (L)

**Asked 2026-12-15 (Oleg):** Get Info says nothing of what a media file holds: a film's tracks, a
song's tags, a photo's camera and place. Asked for that first, and then for the metadata to be
editable. Opened the same day with its probes: the corpus, where each format keeps its metadata and
how much room it leaves beside it, and what ImageIO does to a photo it rewrites.

**What there is today.**

- Get Info has four tabs (General, Permissions, Sharing, Attributes), and ⌘1–⌘4 pick them by their
  place (`TabShortcuts`).
- **The core already reads most of a film's head**, for Quick View. `MatroskaFile` gives the title,
  the app that wrote it and the length, and per track the codec, picture and display size,
  interlacing, channels, sample rate, language, name, and the default, forced, commentary and
  hearing-impaired flags. `MP4File` and the AVI and ASF readers give less. Quick View shows one line
  of it (`MediaSummary.facts`), and the app reads AVFoundation's answer for MP4 and MOV
  (`MediaSummary.load`).
- **Nothing reads a photo's EXIF, GPS or IPTC, or a song's tags.** The core imports neither ImageIO
  nor AVFoundation.
- **Spotlight cannot stand in.** Indexing is off on the NAS share, so `mdls` on a film there gives
  the file-system fields alone, and no Spotlight importer reads Matroska anyway.

**Probed 2026-12-15** (P0, nothing shipped), over the home folder and the NAS share, reading headers
only:

- **The corpus.** 525 Matroska files (386 on the share), 17 MP4, 5 MOV and 1 M4V, 1 157 FLAC, 66 MP3,
  1 285 JPEGs and one HEIC outside the Photos library. `ffprobe` reads a 4.9 GB film's head over the
  share in 0.14 s. Two of the `.mp4` files are not ISO media at all.
- **Matroska leaves room after its tracks.** 523 of the 524 files read were written by mkvmerge, and
  every one of those has a `Void` straight after `Tracks`: 652 bytes at least, 1 369 at the median.
  The one from another muxer has none, and one file did not parse.
  - 507 also have a `Void` of about 4 KB after the `SeekHead`, and `Info`, which holds the title,
    comes straight after it. Only 16 have a `Void` after `Info` itself. So a longer title moves
    `Info` back into the `Void` before it, and the `SeekHead` is written again.
  - **Almost every file leaves fields at their defaults.** 518 omit `Language` on some track, 520
    `FlagDefault` and 521 `FlagForced`. So most edits *add* an element (4 bytes for a flag), and the
    room after `Tracks` is what takes it.
  - No `CRC-32` element at level one (but see Slice 4: FFmpeg's files carry one inside each level-one
    element), no element of unknown size, and every file has a `SeekHead`.
    `Tags` lies past the clusters in 332 files and ends the file in all of them, so a tag edit is a
    write at the end.
  - `LanguageBCP47`, which wins over `Language` where a track has both, was counted in Slice 4.
- **MP4 and MOV.** 14 of the 23 keep `moov` last, where it can grow by a write at the end. The rest
  put it before `mdat` with no `free` box beside it (4 carry one inside `moov`), so a longer title
  there moves `mdat` and every chunk offset: a rewrite of the whole file. A track's language
  (`mdhd`) and its enabled flag (`tkhd`) are fields of fixed size, editable in place in any file.
  13 carry iTunes-style tags (`ilst`), 2 QuickTime's `keys`.
- **FLAC leaves room too.** All 1 157 have a `PADDING` block, of 1 007 bytes at least and 8 192 at
  the median, and a `VORBIS_COMMENT`. 763 carry a picture.
- **MP3 mostly does not.** 40 of 66 have an ID3v2 tag with padding, 186 bytes at the median (39 are
  v2.3, one v2.4). 26 have no ID3v2, and 57 an ID3v1 at the end. An MP3 is a few megabytes, so
  writing one whole costs little.
- **ImageIO rewrites a photo's metadata without encoding the picture again, and drops what it does
  not know.** `CGImageDestinationCopyImageSource`, given a caption, a new date taken and
  `kCGImageMetadataShouldExcludeGPS`, on copies:
  - **An Android phone's JPEG:** the scan bytes identical, GPS gone, the caption and the date in,
    in 1–7 ms. **And 21 APP6 segments of the maker's own, about 1 MB, gone without a word.**
  - **An iPhone's HEIC:** every item kept (93 tiles, 3 grids, the gain map's `tmap`, Exif), the
    decoded pixels identical, one XMP item added, in 8–12 ms.
  - **The date has to go in by its property** (`CGImageMetadataSetValueMatchingImageProperty`).
    Setting `exif:DateTimeOriginal` by path with merging on changed nothing, in both files.
  - So a HEIC can go through ImageIO, and a JPEG needs a writer of the core's own that replaces the
    Exif and XMP segments and copies every other segment byte for byte.
- **No reference writer is installed**: no `mkvpropedit`, `exiftool` or `AtomicParsley`. `ffprobe`
  reads every format here and is the oracle for reading back.

**Proposed:**

- **A fifth tab, after the four**, so ⌘1–⌘4 never move, present only for a file Dirnex can read, and
  named for it: Video, Audio or Image. Rows on top (length, container, overall bit rate, title,
  the app that wrote it; for a photo the camera, exposure, date taken and place, with Show in Maps),
  then for a film a table of its tracks, like the Sharing tab's.
- **The parse is the core's, the frameworks are the app's.** The containers' readers grow what the
  tab shows: MP4 tags, FLAC and ID3 tags, the AVC and HEVC profile, frame rate and colour. ImageIO
  and AVFoundation stay in the app, and the core turns their property dictionaries into rows,
  tested against dictionaries made by hand.
- **The tab fills after the window opens**, from a read off the main thread, so a file on a share
  never holds the panel. A cloud placeholder (`FileEntry.isDataless`) is not read, since reading one
  downloads it. Local folders and mounted shares only. A server's file (SFTP, FTP, WebDAV, S3), an
  archive's member and Photos have no tab, and LOCATION-SUPPORT.md gets the row.
- **What can be edited is what a person writes, not what the camera measured.**
  - **Matroska:** the title, and each track's name, language, and default, forced, commentary and
    hearing-impaired flags.
  - **MP4 and MOV:** the title, and each track's name, language and enabled flag, in any file but a
    fragmented one. Where the header has no room it moves to the end of the file (Slice 7, Oleg,
    2026-12-17).
  - **FLAC, MP3 and M4A:** title, artist, album, album artist, track and disc, year, genre, composer
    and comment. The cover picture is Slice 10.
  - **JPEG and HEIC:** date taken with its offset, location set or removed, title, caption,
    keywords, rating, creator and copyright. PNG and TIFF since Slice 11. The camera, the
    lens and the exposure stay read-only, and so do RAW files.
  - **Read-only:** AVI, ASF, and any file the reader does not fully understand.
- **A film is written in place or not at all.** An edit that does not fit the room beside it (the
  `Void` after `Tracks` or the `SeekHead`, `Tags` or `moov` at the end) is refused with the reason
  before anything is written, and the field says so before Save. A song or a photo may be written
  whole when its format leaves no room, since it is megabytes, but into the same file
  (`InPlaceFileWrite` under `CoordinatedFileWrite`), so the inode, Finder tags, ACL, extended
  attributes and hard links stay (NOTES.md ▸ Keeping a file's previous bytes).
- **Read back before reporting.** The same reader reads the file again, and Save reports success
  only when it reads as the edit asked, and everything else as it was.
- **Undo.** An edit in place journals the bytes it wrote over and the bytes it wrote, with a witness
  (size and modification time), so ⌘Z and ⇧⌘Z exchange the two and refuse if the file has changed
  since. A whole write keeps the old bytes as a clone in the archive-undo store, as an archive
  rewrite does (`ArchiveUndoStore`, `ArchiveUndoWitness`).
- **The modification date moves**, as with any write, unless the General tab's Modified field is
  edited in the same Save, which then wins. Keeping it would hide the edit from Synchronize, which
  compares size and date, and an edit in place keeps the size.
- **Slices:**
  1. **Film details, read-only** (core, then app): the tab and the track table, for Matroska, MP4,
     MOV, AVI and ASF.
  2. **Sound details, read-only** (core, then app): FLAC, ID3 and MP4 tags.
  3. **Photo details, read-only** (core, then app): EXIF, GPS, IPTC and XMP through ImageIO, turned
     into rows in the core, and Show in Maps.
  4. **Editing Matroska** (core, then app): an EBML writer that writes `Tracks` or `Info` into the
     room beside it, the read-back, undo, and Save beside the attributes'.
  5. **Editing photos** (core, then app): HEIC through ImageIO, JPEG by the core's segment writer.
  6. **Editing sound tags** (core, then app): FLAC into its padding, ID3v2 into its padding or whole,
     and M4A.
  7. **Editing MP4 and MOV** (core, then app): the fixed-size fields in place, the rest beside the
     header, at the end where it comes last, or with the header moved to the end.
  8. **Several files at once** (core, then app): shift the date taken by an offset, set or clear the
     location, and set an album or an artist across a selection.
  9. **PDFs and apps, read-only** (core, then app): pages, page size, title, author, encryption and
     whether there is text; an app's version, bundle id, architectures, minimum macOS and signer.
  10. **A song's cover** (core, then app): set, replace or take away the front cover of a FLAC, MP3 or
      M4A song, one song at a time and across a selection. Added after Slice 9 (below).
  11. **PNG and TIFF** (core, then app): a JPEG's fields, written by the core into every copy the file
      keeps, once probed. Added after Slice 9 (below).
  12. **Metadata in Quick View** (app only): "1 Media · 2 Metadata" on a film, a song, a picture or a
      PDF, the second read-only, with a link that opens Get Info on the tab that edits it. Asked
      2026-12-19 (below).
  13. **GoPro RAW, read-only** (core, then app): the Image tab and Quick View's Metadata tab for a
      `.GPR`, whose name macOS gives no type. Asked 2026-12-19 (below).

**Decided (Oleg), 2026-12-16, before Slice 4:**

- **A film that has no room for an edit is rewritten, if the user agrees.** Save asks first, saying
  the whole file will be written again, and writes nothing on a no. This replaces the proposal above
  that refused such an edit.
- **The modification date moves on a metadata save**, as proposed above.
- **Reading first**, as proposed: Slices 1–3 landed before any editing.

**Slice 1, core pass (2026-12-15).** The core reads what Get Info shows of a film (`MediaDetails`,
`MediaDetails(source:)`): its container, length, title, date and the programs that wrote it, and for
each track its kind, codec with profile and level, language, name, flags and bit rate; a picture's size,
shape, frame rate, scan, depth and range; a sound's channels, sample rate and depth. Matroska, WebM, MP4,
MOV, AVI and ASF. The app is untouched.

- **Profiles** from the codecs' records: H.264, HEVC, AV1 and MPEG-2 (`VideoCodecProfile`), and AAC from
  its AudioSpecificConfig, so HE-AAC v2 is named as such (`AACAudioConfiguration`).
- **HEVC from its sequence parameters, not the record's head** (`HEVCSequenceParameters`, H.265
  §7.3.2.2). Some files on the share carry records whose heads say level 1 or 2, 8-bit or monochrome over
  a Main 10 stream. The SPS gives the transfer too, which 40 PQ films state nowhere else: no Matroska
  `Colour`, no `colr`.
- **Bit rates:** Matroska's from the statistics tags mkvmerge writes (`MatroskaStatistics`). An MP4's from
  `dac3` or `dec3`, else measured from the sample sizes over the track's length as FFmpeg does, and the
  rate `esds` or `btrt` declares only last: the action cameras' MP4s on this Mac declare 48 kbit/s for
  sound that holds 188.
- **E-AC-3 in MP4** from `dec3`, with its dependent substreams' channels, so 7.1 reads as 8. An all-zero
  `dac3` says nothing rather than "2.0 at 32 kbit/s".
- **Held to ffprobe over 546 files and 5 443 tracks**, on this Mac and the share. All 92 MP4 picture and
  sound bit rates match. What differs:
  - **8 episodes of one series keep their HEVC parameter sets in the stream only**, so their HDR is not
    shown. Reading the first frame would find it.
  - **2 phone clips read Dolby Vision profile 8 where ffprobe names HLG.** Both are right: profile 8.4
    rides on HLG.
  - **10 QuickTime tracks with Macintosh language 0** are not named English, as `MP4Track` already did.
  - **A phone clip's frame rate** reads 29.872 against ffprobe's 29.903. **VP8's profile 0** is not shown,
    and **an MP4 subtitle track** has no bit rate.
  - **Read time:** 29 ms at the median and 238 ms at most, share included.
- **Fixtures:** `lavf-hevc-hdr.mp4` and `.mkv`, 21 KB and 20 KB, from
  `scripts/generate_media_details_fixtures.py` (FFmpeg 9.1, x265 4.3, made twice byte for byte the
  same): 64×36 HEVC Main 10 in PQ, E-AC-3 5.1 and AC-3 stereo, a made-up title. What FFmpeg cannot write
  (Dolby Vision, interlace, E-AC-3 7.1, QuickTime's version 2 sound, a phone's turned picture) is minted
  in the tests.
- **Negative controls:** with the SPS and the measured rate turned off, 6 expectations failed in 4 tests.
  The MP4 fixture's PQ comes only from its SPS.
- **Checks:** `swift test` passed (6 523). Both linters are clean.

**Slice 1, app pass (2026-12-15).** Get Info has a fifth tab, Video, for a film on this Mac or a mounted
share (`AttributesController+Media`).

- **Last of the tabs**, so ⌘1 to ⌘4 keep theirs. It is offered by the name (`filmExtensions`), not for
  a folder, a symlink or a cloud placeholder, and fills after the panel opens from a read on
  `BlockingWork`. A file the name promised and the bytes do not deliver keeps the tab, which says it
  couldn't be read.
- **Rows** for the container, length, the whole file's bit rate, title, date made, and the program and
  library that wrote it. **The tracks** in a table of four columns (`MediaTrackTableController`): number,
  kind, language with the track's name under it, and details in two lines, the codec and shape on top
  ("HEVC Main 10@L5.1 · 1920 × 804 · 2.39:1 · 23.976 fps"), depth, range, rate and flags under them. A
  cell's tooltip is the whole of it.
- **Words** (`FilmDetailsText`): Foundation's units, so "кбит" and "kbit" need no entry; only the "/s",
  which reuses the queue bar's key, "fps", "-bit" and the flags do. 25 new entries in 13 languages.
- **Found live, and fixed here:**
  - **Every SubRip track read "0 kb/s".** mkvmerge's tags give them 5 to 32 bit/s, which kilobits round
    away. A rate under a kilobit is said in bits.
  - **An MP4's E-AC-3 sounds had no channels**: the all-zero `dac3` above. They now take the sample
    description's count above two, as Quick View does (`MP4Track.channels`, §M45 Slices 6 and 7), and
    the 62 such tracks in the corpus all match ffprobe's 8.
- **Tests:** `FilmDetailsTextTests` (11): the words in any language, the tab last, four tabs for anything
  else, and the failure note. One more in `MP4TrackShapeTests` for the count.
- **Negative control:** without the description's count, the new core test fails.
- **Live, in `build/live-copy`**, from the mounted share, in English and in Russian: a 46-track Matroska
  film (Dolby Vision profile 8, five sounds, forced and SDH subtitles), whose table scrolls, and a 27 GB
  MP4 with Dolby Vision whose E-AC-3 sounds read 7.1. tccd logged no prompt. The remote preview cache, copied aside
  first, went back. The copy's domain was removed and the temporary probe taken out. **Not seen live:** the
  placeholder rule, since the copy had no cloud rows, and the "Reading…" note, which the read was too
  quick to show.
- **Checks:** `swift test` passed (6 523). Both linters are clean, and `check_localization_keys.py`
  found all 1 436 keys. Two full `xcodebuild test` runs (2 966 tests) failed only on
  `CompareWatchTests`' waits, as NOTES.md ▸ Testing records them doing in a full run, and that suite
  passes alone. An earlier run, with the core suite and a corpus probe running beside it, had waits run
  out in 22 suites. The defaults domain was unchanged across every run.

**Slice 2, core pass (2026-12-16).** The core reads a song: FLAC (`FLACFile`), MPEG audio with its ID3
tags (`MPEGAudioFile`, `ID3v2Tag`, `ID3v1Tag`), and an MP4's or a MOV's tags (`MP4Metadata`), all through
`MediaDetails(source:)`. Its `tags` (`MediaTags`) hold the fields Get Info will show (title, artist,
album, album artist, track and disc with their counts, date, genre, composer, comment, copyright,
publisher), every other tag by name, and the pictures, found but not read until asked for. The app is
untouched, but an MP4 film's Video tab now gets its Title and Application rows from its tags.

- **FLAC:** `STREAMINFO`, the Vorbis comments in UTF-8 (Latin-1 if not), the `PICTURE` blocks, and an
  ID3v2 tag before `fLaC` stepped over. The bit rate is over the frames alone.
- **MP3, MPEG-1, 2 and 2.5, layers I to III.** The first frame counts only where the next two agree, so
  bytes before it are skipped. Timed by the `Xing`, `Info` or `VBRI` header's frame count less LAME's delay
  and padding where LAME or FFmpeg wrote them, as FFmpeg does. With no header, by the size over the first
  frame's rate, or over the average length of 30 frames where their rates differ.
- **ID3v2.2 to 2.4**, with both kinds of unsynchronisation, the extended header and iTunes' plain frame
  sizes in 2.4. Compressed and encrypted frames are skipped. **ID3v1 and 1.1** fill only what ID3v2 left
  empty, in Latin-1 as the spec has it. An APEv2 tag is stepped over, not read.
- **MP4 and MOV:** iTunes' items with their numbers (`trkn`, `disk`, `gnre`, `tmpo`), freeform `----`
  items, QuickTime's keyed items as a phone writes them, and the old `©` text atoms in Mac OS Roman. The
  encoder is `©too`, or `©enc` where it is alone, as one converter on the share writes it.
- **The other tags are named as Mp3tag names them** (`TBPM` is BPM, `TSRC` ISRC, `USLT` UNSYNCEDLYRICS),
  and a `TXXX` by its description. Where two spellings say one thing (DATE and YEAR, TDRC and TYER,
  ALBUMARTIST and ALBUM ARTIST) the first wins, and the other is listed only when it differs.
- **YEAR fills an empty date.** 97 FLAC files on the share carry YEAR alone, which ffprobe does not map.
- **Probed the same day.** Every FLAC starts with `fLaC`, none behind an ID3 tag, and every comment is
  UTF-8 (102 values in Cyrillic). 85 have an all-zero checksum, and 29 spell a field name in lower or
  mixed case. Of the MP3s, 41 have ID3v2 (39 v2.3, 2 v2.4), none unsynchronised or with an extended
  header. 57 have ID3v1, two of them in CP1251 behind a correct ID3v2 in UTF-16. 18 open with an `Info`
  header carrying LAME's fields, 2 with `Xing`, 47 with none, and 4 have bytes before the first frame.
- **Held to ffprobe over 1 224 files** (1 157 FLAC, 67 MP3): channels, rate, depth, length, the MP3's bit
  rate, the picture count, and every field above. What differs:
  - **97 FLAC dates**, from YEAR, above.
  - **40 MP3s with no header** run 128 bytes' worth shorter: FFmpeg counts the ID3v1 tag as sound.
  - **2 MP3 genres read "Other"**, from ID3v1 where ID3v2 has no `TCON`. FFmpeg ignores ID3v1 beside an
    ID3v2 tag; TagLib, like this, does not.
  - **Read time:** 28 ms at the median and 111 ms at most, share included.
- **Over 184 MP4 and MOV files**, titles and encoders match ffprobe's, after the `©enc` rule above
  fixed 2. The 68 that did not read before still don't (raw MPEG-4 streams among the fixtures, and 2
  security-camera files with a header of their own), and none is taken for MP3.
- **Fixtures** in `Sound/`, from `scripts/generate_sound_details_fixtures.py` (FFmpeg 9.1 and LAME 4.0,
  made twice byte for byte the same): a FLAC (23 899 B), two MP3s (5 420 B and 3 426 B) and an M4A
  (3 487 B), with made-up tags. What they cannot hold (ID3v2.2, unsynchronisation, `VBRI`, MPEG-2,
  skipped frames, keyed items, Mac OS Roman) is minted in the tests (`SoundTestWriter`).
- **Negative controls:** without LAME's delay and padding, the whole tag's resynchronisation, `gnre`
  counting from one, Mac OS Roman, or ID3v1 losing quietly, each failed 1 to 3 tests.
- **Not read:** Matroska's `Tags` (so an `.mka` has its sound and its title, not its artist), WMA's,
  Ogg's and WAV's tags.
- **Checks:** `swift test` passed (6 566). Both linters are clean.

**Slice 2, app pass (2026-12-16).** Get Info has an Audio tab for a song on this Mac or a mounted share
(`AttributesController+Sound`).

- **The Video tab's sibling, on its terms:** last, offered by the name (`soundExtensions`: `.flac`,
  `.mp3`, `.mp2`, `.m4a`, `.m4b`, `.mka`, `.wma`), not for a folder, a symlink or a cloud placeholder, and
  filled from a read on `BlockingWork`. A file whose bytes are not what its name says gets a note in the
  tab. The two tabs share the loader (`makeMediaTab`) and the rows for the container, the length, the bit
  rate and the programs that wrote the file.
- **Rows:** the cover in a 128-point square (the front cover, else the first picture; one over 16 MB is
  not read), then title, artist, album, album artist, track, disc, date, genre, composer, comment,
  copyright and publisher, as far as the file has them (`SoundDetailsText`). Under them the container,
  length and bit rate, the sound on one line ("FLAC · 2.0 · 44.1 kHz · 24-bit · 1.7 Mb/s", with "Variable
  rate" for a VBR MP3), and the program and library. **The other tags** go in a table of names and values
  (`MediaTagTableController`) that shows eight rows before it scrolls.
  - A track or a disc reads "3 / 12", as a tag writes it, the same in every language. A value's line
    breaks become spaces in its row, and its tooltip keeps them.
  - An `.mka` shows the title from its `Info`, and a `.wma` its sound alone.
- **Words:** 17 new entries in 13 languages. Eight of the Video tab's captions now name both tabs in
  their comments, and `Audio`, the tab's name, shares its key with the track kind.
- **Found live, and fixed here:**
  - **The pane opened 50 points down, with the top of the cover out of sight.** Switching tabs gives the
    focus to the new tab's first focusable view, which was the other-tags table at the bottom, and the
    pane scrolls to whatever has the focus (`FocusFollowingScrollView`). The table no longer takes the
    focus, and its values can still be selected with the pointer.
  - **"Album artist:" was cut short in Russian and Ukrainian, and "Other tags:" in French.** All 21
    captions were then measured in all 13 languages against the 130-point column. Russian and Ukrainian now
    say «Артист альбома» and «Артист альбому», French says "tags" throughout, and the one Japanese caption
    a point too wide drops its colon. The General tab's Russian «Последнее открытие» is cut the same way
    and was before this slice; it is left as it was.
  - **A link frame with no description was listed as WXXX.** It is now Mp3tag's WWW (core).
- **Tests:** `SoundDetailsTextTests` (9): the rows' order and what is left out, the positions, the
  sound's line, the line breaks, the cover chosen, and the tab for FLAC, MP3, M4A, WMA and Matroska sound,
  for a song's bytes under another name, a folder named as a song, and a damaged file.
- **Negative control:** with the cover not read, the FLAC tab's test fails.
- **Live, in `build/live-copy`**, from the mounted share, in English and in Russian: a FLAC with a JPEG
  cover and three other tags, a FLAC with Cyrillic tags, and an MP3 with ID3v2.3. Their title, artist,
  album, track, length and sample rate matched ffprobe's. tccd logged no prompt over four launches. The remote preview cache, copied aside first, went
  back; the copy's domain was removed and the temporary probe taken out. **Not seen live:** the reading
  note, which the read was too quick to show, and the placeholder rule, since the copy had no cloud rows.
- **Checks:** `swift test` passed (6 566). Both linters are clean, and `check_localization_keys.py` found
  all 1 453 keys. The full `xcodebuild test` passed (2 975 tests). In an earlier full run its one failure was
  `RowIconLoaderTests`' thumbnail test, which ran out of time after 36 s and passes alone. The defaults
  domain matched its backup after both runs.

**Slice 3, core pass (2026-12-16).** The core reads what Get Info shows of a photo (`PhotoDetails`) from
ImageIO's property dictionaries, which the app reads and hands over. The core does not import ImageIO:
the names it reads them by (`ImageIOKey`) are held to ImageIO's constants by the app's tests.

- **What it reads:** the size, turned by the orientation; the colour model, depth, profile and alpha; a
  gain map beside the picture, which makes it HDR; and the count of frames. Then the camera (`Make` and
  `Model` as one name, "NIKON D5500" or "Apple iPhone 17 Pro"), the lens (EXIF's, or a Nikon's in
  `{ExifAux}`), the exposure time, f-number, ISO, bias, focal length with its 35 mm equivalent, and the
  flash. Then the date taken with its offset (`PhotoDate`) and the place with its signs (`PhotoLocation`),
  and the title, caption, keywords, rating, creators, copyright and software.
- **Probed the same day**, over 3 482 pictures on this Mac and the share: 1 285 JPEGs, 1 265 NEF, 904
  PNG, 12 DNG, a few ARW, RW2, CR2 and WebP, and one HEIC.
  - **ImageIO folds XMP into its IPTC part.** A JPEG whose title, caption, keywords, creator, copyright
    and rating are in XMP alone reads all six from `{IPTC}`, and its `photoshop:DateCreated` as EXIF's
    `DateTimeOriginal`, without its offset. So nothing here reads XMP.
  - **One photo in 1 811 with a date carries its offset**: the iPhone's HEIC. 241 have GPS, none at 0, 0.
    Every NEF writes a rating of 0, which means none.
  - **The TIFF's `ImageDescription` and EXIF's `UserComment` are not read as a caption.** The three
    descriptions were a GoPro's file name and "image description", and the comments NULs, "Screenshot"
    or a firmware's version.
  - **Read time:** about 20 ms at the median and 120 ms at most, share included.
- **Held to ffprobe's own EXIF parser over the 1 285 JPEGs.** Make, model, software, exposure, f-number,
  ISO, bias, focal lengths, flash, altitude and orientation all agree. What differs:
  - **41 coordinates in the fifth decimal**, about a metre: ImageIO's rounding. The tab shows a tenth of
    a second, about 3 m.
  - **27 dates that ffprobe does not find**: they are XMP's, which ImageIO folds in.
  - **1 creator** from IPTC's byline where the TIFF names no artist, as intended.
  - **1 JPEG whose `{TIFF}` ImageIO leaves out entirely**, its `Software` ("Picasa") with it, though
    ImageIO's XMP view of the same file names it. Not chased.
- **Tests:** `PhotoDetailsTests` (10) and `PhotoDateTests` (4), over dictionaries made by hand in the
  shapes the probe met, with made-up values and landmarks for places.
- **Negative controls:** without the orientation's turn, the hemispheres' signs, the `{ExifAux}` lens,
  the rule that a rating of 0 is none, or IPTC's date, 6 expectations failed in 4 tests.
- **Checks:** `swift test` passed (6 580). Both linters are clean.

**Slice 3, app pass (2026-12-16).** Get Info has an Image tab for a picture on this Mac or a mounted
share (`AttributesController+Photo`).

- **Offered like its two siblings:** last, by the name, for every type ImageIO reads
  (`photoExtensions`, from `CGImageSourceCopyTypeIdentifiers`: JPEG, HEIC, PNG, GIF, TIFF, WebP and the
  RAW formats among them). Not for a folder, a symlink or a cloud placeholder. It is filled through the
  Video and Audio tabs' loader (`makeMediaTab`) from the primary picture, read without a cache. A file
  whose bytes are not a picture gets a note in the tab.
- **Rows, in four groups** (`PhotoDetailsText`), each left out when the file says nothing for it:
  - **Words:** title, caption, keywords, rating as stars or "Rejected", creator and copyright.
  - **When and where:** the date taken, with its zone ("GMT+2") when the file has an offset and as the
    clock read otherwise. The place in degrees, minutes and seconds with each hemisphere a word, a
    **Show in Maps** button under it, and the altitude.
  - **Camera:** the camera, the lens, the exposure on one line ("1/125 s · f/8 · ISO 200 · -0.7 EV",
    with no bias when there was none), the focal length with its 35 mm equivalent, and the flash.
  - **Picture:** the size as shown, with megapixels from 1 MP up, and the colour on one line ("RGB ·
    8-bit · Display P3 · Alpha channel · HDR"). Then the frames of an animated picture, or the images of
    a file with several, and the program that wrote it.
- **Show in Maps** opens `maps://?ll=…&q=<file name>`, the coordinates to six places. EXIF's rationals
  read 48.858222 back as 48.858221666666665.
- **Words:** 32 new entries in 13 languages. Four existing comments now name the Image tab too.
- **Found while checking, and fixed here:**
  - **Russian «Фокусное расстояние:» needed 147 points of the 130-point column.** All 19 captions were
    measured in all 13 languages. It now reads «Фокусное расст.:» (113); the next widest is Dutch
    "Brandpuntsafstand:" at 123.
  - **The tests' English expectations assumed a full stop for the decimal point.** This Mac's region
    writes "0,5 s", as `FilmDetailsTextTests` had already met, so they take the region's separator.
  - **`kCGImageAuxiliaryDataTypeISOGainMap` is macOS 15 only**, and the app runs on 14. The core
    matches it as a string; the test that holds the name to ImageIO's checks it under `#available`.
- **Tests:** `PhotoDetailsTextTests` (10): every `ImageIOKey` against ImageIO's constant, the names the
  tab is offered for, the exposure, rating, place, date and size words, the Maps link and the groups.
  `PhotoTabTests` (4), over pictures ImageIO writes: a JPEG with a camera, place and words, a PNG with
  alpha, a three-frame GIF, a picture's bytes named `.txt`, a folder named `.jpg`, and a damaged file.
- **Negative controls:** with the tab offered for a folder, 2 expectations failed; with the groups in
  reverse order, 2 tests failed.
- **Live, in `build/live-copy`**, in English and Russian: a made-up JPEG (turned, with a camera, a place
  at the Eiffel Tower and IPTC words), a PNG with alpha, a three-frame GIF, a damaged JPEG, and a Canon
  HEIC from a third-party test suite (10-bit, BT.2100 PQ, offset +00:00, shown as GMT+0). Show in Maps
  opened Maps with a pin named after the file at 48.85822° N, 2.29450° E. tccd logged no prompt over two
  launches. The remote preview cache, copied aside first, went back; the copy's domain was removed and the
  temporary probe taken out. **Not seen live:** the HDR word, since no picture with a gain map was at hand
  outside a protected folder (the core's iPhone test holds it), and the reading note.
- **Checks:** `swift test` passed (6 580). Both linters are clean, and `check_localization_keys.py` found
  all 1 485 keys. The full `xcodebuild test` ran 2 989 tests; its one failure was again `RowIconLoaderTests`'
  thumbnail test, which ran out of time and passes alone. The defaults domain matched its backup.

**Slice 4, core pass (2026-12-16).** The core writes a Matroska film's title and each track's name,
language and four flags (`MatroskaMetadata`, `MatroskaMetadataSave`): in place where the head has room,
and by writing the whole file again where it has none. The app is untouched.

- **The edit** (`MatroskaHeadEdit`, `EBMLNode`). `Info` and `Tracks` are read as nodes and only the fields
  that changed are written. Everything else goes back byte for byte, and a size or a number keeps the width
  the file wrote it in. A flag the file left out is added only when it differs from its default.
- **Languages** (`MatroskaLanguage`), counted over the 542 files' 5 401 tracks: 2 006 have `Language`
  alone, 1 699 both, 834 `LanguageBCP47` alone (617 "en" and 217 "en-US": mkvmerge 51 and later leave
  `Language` out for English), 862 neither. A track keeps the spellings it has, and gains `LanguageBCP47`
  where `Language` can't say the whole tag ("fr-CA"). `Language` holds the bibliographic code ("ger",
  "fre"), which Foundation does not give, so the twenty languages with two codes are listed.
- **In place** (`MatroskaHeadLayout`, `MatroskaEditPlan`). The head between elements that stay put is
  laid out again, first with each element where it was and then packed, and the room left is filled
  with `Void`s. A gap of one byte, which no element can be, is taken up by writing a size one byte wider.
  Every `SeekHead` is written again with the new places. The plan is a list of patches (`FilePatch`),
  256 KiB at most.
- **Written into the same file** (`FilePatchWrite`, under `CoordinatedFileWrite`), so the inode,
  attributes, ACL and hard links stay. A write that fails partway puts back what it wrote and the old
  date. The file is then read again, and the edit is taken back (`notReadBack`) unless it reads as asked
  with everything else as it was.
- **Undo** (`UndoStep.restorePatchedFile`): the patches' inverse, refused if the file has changed since.
  The stamp is exact to the nanosecond (`FileStamp`), since `ArchiveUndoWitness` cannot set a time back.
  Over the corpus a record is 1.6 to 12.9 KB of journal.
- **Writing the whole file again** (`MatroskaRewrite`, `MatroskaRewritePlanner`, `rewrite`): the new head
  with 4 KiB of room after `Info` and `Tracks`, the clusters copied, and the cues and any `SeekHead` past
  the head written with the clusters' new places. It goes to a hidden sibling, reports progress and stops
  when told to. The copy is read back (metadata, statistics, the cue count, a sample of cues landing on
  clusters, the first cluster's bytes), the old file is kept in the archive-undo store, and
  `replaceItemAt` swaps them. Its undo is `restoreArchive`.
- **Refused** (`MatroskaEditRefusal`): a `CRC-32` anywhere but first in its parent, clusters that record
  their own `Position` (none of the 542 do), cues before the clusters, a text over 64 KiB, an element of
  unknown size, and an edit whose tracks are not the file's.
- **P0 was wrong about `CRC-32`.** 12 files, all FFmpeg's, open the `SeekHead`, `Info`, `Tracks`, `Tags`,
  `Cues` and every cluster with one; P0 had read the level-one headers only. The writer works the sum out
  again over the children after it (RFC 8794 §11.3.1), and Python's zlib agreed with every sum written.
  FFmpeg is no judge of them: a copy with a title byte flipped read without a word.
- **Held to the corpus.**
  - All 542 files (386 on the share, read only) plan a test edit in place: a longer title, a name,
    "fr-CA" on the second track and two flags. All read back as edited through a patched view, with 294
    to 5 729 bytes written, 778 at the median. All 542 plan a rewrite for a 6 800-byte title.
  - APFS clones of the 156 on this Mac took the edit through `saveInPlace`. ffprobe read each back with
    the title, names, flags and languages as asked. The first 200 packets with their positions, and a
    seek to the middle, were identical to the original's.
  - Three clones were written whole (a 3.4 GB mkvmerge film, Prism's and Lavf's). Every packet was
    identical (216 602 in the largest), the seek too, and the undo gave the clone back byte for byte.
    The clones were deleted.
- **Time:** a rewrite's plan for a film with 34 136 cues takes 1.1 s in a Debug build. It took 3.6 s
  before the encoder measured each child once: a size asked its children for theirs twice at every level,
  and `Cues` are four deep. Writing the 3.4 GB took 1.6 s.
- **Tests:** `MatroskaEditPlanTests` (15), `MatroskaMetadataSaveTests` (8), `EBMLEncodingTests` (9) and
  `MatroskaLanguageTests` (4), over a file in mkvmerge's shape (`MatroskaEditFixture`), the Lavf fixture
  and the two mkvmerge captures.
- **Negative controls:** each of seven broke 1 to 4 tests: no sum worked out again, no wider size,
  `SeekHead` or cue positions not moved, no putting back after a failed write, an undo that ignores a
  changed file, and a read-back that passes anything. Two needed a test first. The one-byte gap's test
  passed without the wider size, since with room elsewhere the head packs round the gap; it now has no
  other room. And no test made a write land wrong until one with a writer that changes a byte.
- **Left for the app pass:** Save beside the attributes', a question before a whole-file write with its
  progress, `.changeAttributes` as the undo's label, the refusals' sentences in 13 languages,
  LOCATION-SUPPORT.md, and a live check.
- **Checks:** `swift test` passed (6 616). Both linters are clean. The full `xcodebuild test` ran 2 989
  tests, and its five failures were waits that ran out: `CompareWatchTests` (three), `RowIconLoaderTests`'
  thumbnail and `ArchiveNameEncodingCallSiteTests`' nested archive. The three suites pass alone (25
  tests). The defaults domain matched its backup.

**Slice 4, app pass (2026-12-16).** Get Info's Video tab changes a Matroska or WebM film: its title, and
the selected track's name, language and four marks. Save writes them beside the attributes, as one undo.

- **Decided (Oleg), 2026-12-16:** a whole-file rewrite runs in the window's queue, with the bar, pause and
  Stop (`MatroskaRewriteJob`, `.matroskaRewrite`). Get Info asks, then closes, and the undo is journaled
  when the job finishes.
- **The tab** (`FilmMetadataEditor`). The title is the first row. A row picked in the track list shows its
  name, its language with the language in words, and the four marks. A language is written as a tag
  (`MatroskaLanguage.canonicalTag`: "fr-ca" becomes "fr-CA"); a changed text that is not one is named
  so in orange, and Save is off. Fields come only for a film on this Mac or a mounted share, and only
  when the core reads as many tracks as `MediaDetails`.
- **Save** (`AttributesController+FilmSave`). The film first, in place, off the main thread. Then the
  panel's attribute edits go over the attributes as that write left them (`AttributeDiff.applied(to:)`),
  so a date nobody touched is not set back. One `.changeAttributes` record holds both, **the film's step
  last**: a record's steps run in order, and the film's undo looks for the date its own write left. With
  the film's step first, the core test failed with `archiveChangedSinceRewrite`.
- **The rewrite.** The question gives the film's size and says whether Undo can put it back
  (`ArchiveUndoStorage.willBeUndoable`). A no writes nothing and leaves Save live. The attributes are
  saved at once, and the job sets the date they set after its swap (`modified`). The job asks the undo
  store for its live snapshots when it swaps, not when Save queued it, since a stale list could evict a
  newer snapshot.
- **A read-only film is refused before the question** (`writeRefusal`). The in-place write fails when it
  opens the film. The rewrite was refused too, by `replaceItemAt`, but only after writing the whole copy.
  Found reading the code over.
- **The stamp allows 2 µs** (`FileStamp.matchesFile`). Undo puts the date the film's write left back
  through a `Date`, up to 179 ns off, and `utimes`, which keeps whole microseconds, so it can land about
  1.2 µs from the stamp (4 ns on the run measured). The rewrite's own date setter cuts the same way.
- **Live**, in `build/live-copy`, on two made-up films: FFmpeg's test pattern with a tone and a subtitle
  (10 MB), and 300 copies of it joined (2.8 GB).
  - In place: the title, the subtitle's name, "fr-ca" and Forced. Same inode and size; ffprobe read them
    back, and the file holds `fr-CA`. `edit.undo` gave back the bytes and the date.
  - Rewritten: the question named 3.05 GB and Undo. Cancel left the film as it was. Write Again put
    "Rewriting long-pattern.mkv" in the bar, and the film came back with a new inode, 11 052 bytes
    longer, the 6 972-byte title, and the same packets as the copy in the store (the first 400, 200 after
    a seek to 50 minutes, and the count of each track). `edit.undo` gave back its SHA-256 and date.
  - A read-only film with a long title got "Couldn’t change" at once, with no question, and nothing was
    written. The sheet stayed up with Save live.
  - "fr_CA" warned in orange and turned Save off, but its row said French: Foundation names an identifier
    with an underscore. The row now names no language the field refuses.
  - **Not seen:** the bar's bytes moving, since 2.8 GB took under 5 s and the one capture caught "Zero KB
    of Zero KB"; Stop and pause on a rewrite (`MatroskaRewriteJobTests` stops one); a film on a share or a
    cloud mount; a film in a Save that asks for an administrator, whose film half runs unprivileged.
  - tccd logged no request. The remote preview cache and the undo store were put back as found, and the
    copy's domain was removed.
- **Tests:** `FilmMetadataEditingTests` (8), `MatroskaRewriteJobTests` (8), `MatroskaReadOnlySaveTests`
  (1) and one more in `MatroskaLanguageTests`.
- **Negative controls:** each broke its test. The film's step first in the record failed
  `FilmMetadataEditingTests` on the order (and the core's round trip on the undo, above). The read-only
  check taken out of `saveInPlace` failed its test; taken out of `rewrite`, the test passed, since the
  swap refuses too, until it also asked that no byte be written. A 1 µs tolerance failed the test that
  pins it, and passed the round trip, whose 4 ns is far from the worst case. The row's old line named
  "fr_CA" as French.
- **Checks:** `swift test` passed (6 626). Both linters are clean, the three scripts pass, and
  `check_localization_keys.py` found all 1 511 keys. The 26 new strings are in all 13 languages. The full
  `xcodebuild test` ran 2 997 tests twice. The first run, beside a 3 GB `ffmpeg` join, had 18 waits run
  out; the second had 7 (`CompareWatchTests`, `ArchiveNameEncodingGestureTests`, `QuickViewASFTests`).
  Every suite that failed passes alone. The defaults domain matched its backup.

**Probed 2026-12-16, before Slice 5**, over the 1 321 JPEGs on this Mac and the share and the 5 HEICs
outside the Photos library, on copies:

- **ImageIO's JPEG rewrite keeps the picture and damages the metadata.** `CGImageDestinationCopyImageSource`
  with a caption added left everything from the scan on identical in all 1 321. It dropped the maker note in
  all 453 that had one, the whole EXIF in 33, Artist in 58, Copyright in 5 and the Interop IFD in 550; it
  re-encoded the GPS and exposure rationals; and it dropped the comments (16), the phones' APP6 segments
  (233 Motorola, 2 GoPro) and Ducky (35).
- **ImageIO's HEIC rewrite does not land a date or a place.** With merging, every item stayed byte for byte
  and an XMP item was added, but the date and the place went into the XMP alone, and ImageIO read back the
  old date and no place from the EXIF item. Without merging they landed, and the EXIF item was rebuilt:
  Apple's maker note lost a tag (`0x5e`), another shrank, and the shutter speed's rational changed. The Live
  Photo's content identifier was kept.
- **ImageIO reconciles the copies a file holds**, as the MWG guidelines have it, so an edit reads back only
  where every copy is written. On made JPEGs: EXIF's `ImageDescription`, `Artist`, `Copyright` and date win
  over XMP's; XMP wins over IPTC's IIM; an IIM whose digest (`8BIM 0x0425`) does not match wins over both,
  the date included. With no EXIF, XMP's `photoshop:DateCreated` reads as the date taken and its
  `exif:GPSLatitude` as the place.
- **What the files hold.** 939 JPEGs have EXIF (577 big-endian), 382 none; 504 a thumbnail; 419 GPS; no
  `OffsetTimeOriginal`. The largest EXIF segment is 62 522 bytes. 153 have XMP, none extended; 66 an
  APP13, 49 with IIM, 65 with a digest. 3 carry MPF, the Ultra HDR one with its XMP before it. ImageIO
  writes UTF-8 into EXIF's ASCII fields and reads it back.
- **The HEICs** are `ftyp`, `meta`, `mdat`, with 4-byte `iloc` offsets. The iPhone's has no XMP item for
  its primary picture: its two XMP items describe the auxiliary pictures.

**Decided (Oleg), 2026-12-16, before Slice 5:** **the core writes JPEG and HEIC both**, and ImageIO only
reads. This replaces "HEIC through ImageIO" above. One EXIF editor serves both, leaving every byte the file
has where it is; XMP is always written, and IIM only where the file has one, with its digest; a HEIC's
`meta` is built again around the new items. A date taken moves the digitized date only where the two were
equal, and a new place replaces the whole old GPS record.

**Slice 5, core pass (2026-12-16).** The core writes a JPEG's and a HEIC's date taken, place, title, caption,
keywords, rating, creators and copyright (`PhotoMetadata`, `PhotoMetadataSave`) into every copy the file
keeps of each, and ImageIO only reads. The app is untouched.

- **EXIF** (`EXIFBlock`, `EXIFBlockEditor`, `PhotoEXIFEdit`). The TIFF block is edited where it lies. An
  entry the edit leaves alone keeps its four bytes, so its value, a maker note among them, is found where it
  was. A table or value that still fits goes back in its old place, so IFD0 stays after the header; the
  rest goes into room the edit freed, or after the end. Freed bytes are set to zero, so a place taken away is
  gone from the file. The date and the place are always written here, in a block made for a file that has
  none, carrying the orientation ImageIO read. The caption, creators and copyright are written only where the
  file has them.
- **XMP** (`XMPPacket`, through `XMLDocument`). A property is removed in every form and description it has,
  and written as an element of the first description, under the prefix the packet binds to its namespace.
  Every other namespace stays, and a language alternative keeps its other languages. A packet is made where
  the file has none and the words change, but not for a date or a place alone.
- **IPTC** (`IPTCRecords`, `PhotoshopResources`), only where the file has records. A data set the edit names
  is replaced where the first one stood, and the rest stay byte for byte. Text past ASCII in Latin-1 records
  turns the block to UTF-8 (1:90), with the old text written again as it read. The digest (`8BIM 0x0425`) is
  worked out again only where it matched; a stale one stays stale, which keeps ImageIO's choice of copy.
- **A cleared date takes every copy of it away**: EXIF's two dates and their offsets, XMP's four dates, and
  IPTC's 2:55, 2:60, 2:62 and 2:63. The corpus gave the reason. ImageIO reads IPTC's digital creation date
  as the date digitized, which the reader falls back to, so 10 files whose 2:62 differed from 2:55 still
  showed a date after the first clear.
- **JPEG** (`JPEGMetadataFile`, `JPEGMetadataWrite`). The three segments are replaced where they are, or
  added after APP0 with XMP after EXIF; every other segment, and everything from the scan on, is copied. An
  MPF index has its first picture's size grown with the head, and each later picture's offset moved by as
  much as the stretch between the index and the scan. An XMP packet gives up padding to fit 64 KiB, and
  past that, or with EXIF or the APP13 over it, the edit is refused.
- **HEIC** (`HEIFMetadataFile`, `HEIFMetadataWrite`). The new items' bytes go after the end of the last
  `mdat`, and the old ones are set to zero where no other item uses them. `meta` is built again: an `infe`
  (version 2 and hidden, as the files' own are) and a `cdsc` reference for an item the file did not have,
  and an `iloc` whose offsets follow the boxes they point into. The iPhone's primary picture gets an XMP
  item. Refused: a picture sequence (`moov`), metadata in `idat` or in another file, and AVIF and the other
  brands until probed.
- **The save** (`PhotoMetadataSave`), under `CoordinatedFileWrite`: the witness check, the new bytes made
  from the file as it is, the old ones into the archive-undo store, and `InPlaceFileWrite`, so the inode,
  tags, ACL and hard links stay. It is read back twice. The core finds every other segment, box and item's
  bytes as they were, and the reader the app passes in (ImageIO) has to read the edit as asked and every
  other detail as before. Anything else puts the old bytes back (`notReadBack`). The undo is
  `restoreSavedFile`.
- **ImageIO keeps GPS minutes to four decimals**, so 2° 17′ 40.1316″ reads back as 17.6689′, 6.7 × 10⁻⁷°
  off. The read-back allows 10⁻⁶° (11 cm).
- **One Ultra HDR photo here came with an MPF index that already pointed elsewhere**: its second picture's
  offset lands on no SOI. The read-back compares each later picture with the original's instead of looking
  for one.
- **Held to the corpus**, on copies: 1 334 photos, 661 on this Mac (13 of them an iPhone's HEICs) and 673
  JPEGs on the share, read only. Each took four edits: new words in every field, a date taken, a place, and
  everything cleared. Every edit read back as asked, through the core and through ImageIO, with every other
  detail as before. The clear changed 578 and found nothing to take from 756. The first runs had failed on
  all 13 HEICs' places (ImageIO's minutes), on 10 clears (IPTC's 2:62) and on the MPF file, all above.
  - A JPEG grew by 168 bytes at the median for a place, 112 for a date and 2.9 KB for words, mostly the
    new packet's 2 KiB of padding. A packet written again keeps 2 KiB, so a file whose packet carried
    more came back up to 10 KB smaller.
  - A HEIC grows by its new items each time, 3 to 6 KB, since the old ones stay in `mdat` as zeros.
- **Tests:** `EXIFBlockEditorTests` (9), `PhotoMetadataEditTests` (10), `PhotoMetadataEditXMPTests` (8),
  `PhotoFileWriteTests` (7), `PhotoHEIFWriteTests` (4), `PhotoMetadataSaveTests` (7) and `XMPPacketTests`
  (6), over files made by hand (`PhotoTestWriter`). The save's tests read through a stand-in for ImageIO.
- **Negative controls:** each of seven made a test fail: MPF offsets not moved, a HEIC's old bytes not
  cleared, its offsets not moved, no putting back after a read-back fails, a digest not worked out again, a
  cleared date keeping 2:62 and 2:63, and tables not going back to their old places. A HEIC's offsets not
  moved passes the plain HEIC test, whose `meta` keeps its size; the tests that add an item catch it. The
  last control was a fault before it was a control: a plain date edit moved IFD0 to the end of the block and
  grew it by 102 bytes, and ImageIO read every such file of the corpus without a word.
- **Left for the app pass:** the Image tab's fields and Save, the ImageIO reader with an app test that reads
  a saved file through ImageIO, the refusals' sentences in 13 languages, LOCATION-SUPPORT.md, and a live
  check.
- **Checks:** `swift test` passed (6 677). Both linters are clean. The full `xcodebuild test` ran 2 997
  tests, and its one failure was `RowIconLoaderTests`' thumbnail, a wait that ran out with the corpus run
  beside it. The suite passes alone (5 tests). The defaults domain matched its backup.

**Slice 5, app pass (2026-12-17).** Get Info's Image tab changes a JPEG's or a HEIC's title, caption,
keywords, rating, creator, copyright, date taken and place, on this Mac or a mounted share. Save writes
them beside the attributes, as one undo.

- **The tab** (`PhotoMetadataEditor`). Fields come for a local file whose first bytes the core can edit
  (`PhotoMetadataSave.canEdit`); any other picture keeps Slice 3's rows. Title and Copyright are one line
  and Caption three; Keywords and Creator are token fields split at a comma; Rating is five stars and a
  Rejected box. The camera and the picture stay rows under the fields.
- **The date** (`PhotoMetadataEditor+When`): a box, a picker showing the clock as written, and a zone
  pop-up offering no zone, every hour from −12 to +14, the twelve zones on a half or a quarter hour, and
  the file's own offset. A new zone keeps the clock. A date read without a time of day is written with
  one only once the picker is touched, and a photo with no date starts the picker at its modification
  date.
- **The place**: one field, which takes decimal degrees, hemispheres, or degrees, minutes and seconds,
  as the maps copy them, and a Chinese or Japanese comma (`PhotoLocation(coordinates:)`, in the core).
  Under it is the place in degrees with its altitude; text that names no place is named in orange and
  turns Save off. A new place has no altitude. Show in Maps follows the field.
- **Save** (`AttributesController+PhotoSave`). The photo first, off the main thread, through the core's
  save with ImageIO as its reader (`PhotoRead.details(at:)`). Then the attributes go over what the write
  left, in one `.changeAttributes` record with the photo's step last, as a film's (Slice 4). `FilmSave`
  is `MetadataSave` now and carries both. The undo store is the pane's to give (`photoUndoCopy`), so a
  test cannot reach the developer's own.
- **The undo needed a core change.** The attributes' undo puts back the date the photo's write left
  through a `Date` and `utimes`, and `restoreSavedFile`'s exact witness then refused the photo's step.
  An in-place exchange now allows 2 µs, as `FileStamp.matchesFile` does
  (`ArchiveUndoWitness.closelyMatchesFile`); a millisecond is still refused.
- **Live, in part**, in `build/live-copy` on made-up pictures written by ImageIO. A JPEG's Image tab drew
  its fields with the values read: the title, keywords and creator as tokens, four stars, the date in
  GMT+2, the place with its altitude and Show in Maps, and the camera rows under them, with the pane
  scrolling to the colour row. Typing a title, a caption and a copyright turned Save on.
  - **Not seen:** the place field, the zone pop-up, Save and ⌘Z. This session's own window lay over the
    copy's, and every later press was refused (LIVE-VERIFICATION.md). The tests drive each through the
    same controller.
  - tccd logged no request. The preview cache, the undo store (empty) and the defaults domain were put
    back as found, and the copy's domain was removed.
- **Tests:** `PhotoMetadataEditingTests` (5) and `PhotoMetadataEditingWordsTests` (2) save through the
  real controller and read the JPEG or the HEIC back through ImageIO; `PhotoLocationParsingTests` (4);
  and one more in `SavedFileUndoTests`.
- **Negative controls:** without the 2 µs allowance, the Save with a Modified date failed its undo and
  its redo; with the photo's step first in the record, the test's order check failed. The core test for
  the allowance failed before the change.
- **Checks:** `swift test` passed (6 682). Both linters are clean, the four scripts pass, and
  `check_localization_keys.py` found all 1 521 keys. The ten new strings are in all 13 languages. The full
  `xcodebuild test` passed 3 004 tests. The defaults domain matched its backup.

**Probed 2026-12-17, before Slice 6**, read only, over the 1 232 sound files on this Mac and the share:
1 158 FLAC, 73 MP3 and one M4A, the repository's fixture.

- **FLAC.** Every file ends its metadata with `PADDING`, 1 007 bytes at least and 8 192 at the median, and
  the comment block is 243 bytes at the median. 763 put a picture after the comments, so a longer block
  moves it: what lies between the comments and the padding is 50 KB at the median and 7.2 MB at most,
  and 1 113 files keep it under 256 KiB. No name is written twice in a file, and none has `DATE` and
  `YEAR` together. 504 write the track zero-padded ("03"); 9 tracks and 34 discs are "3/12" in one entry;
  622 spell their names in lower case, as FFmpeg does.
- **MP3.** 45 have an ID3v2 tag (42 are 2.3, three 2.4) and 28 none. None is unsynchronised, has an
  extended header or a footer. The padding is 1.1 KB at the median, from none to 4 KB. Of 278 text frames
  239 are Latin-1, 25 UTF-16 and 14 UTF-8. 59 have an ID3v1 tag, 18 of them alone.
- **M4A.** None of the user's own, so the shapes are made here. FFmpeg puts `moov` last, and with
  `+faststart` first with an 8-byte `free` after it; `afconvert` puts it first with 2 873 bytes of `free`.

**Slice 6, core pass (2026-12-17).** The core writes a song's title, artist, album, album artist, track and
disc with their counts, date, genre, composer and comment (`SoundMetadata`, `SoundMetadataSave`) into a
FLAC file's comments, an MP3's ID3v2 and ID3v1 tags and an M4A's iTunes items. The app is untouched. The
choices below were not asked about; each is a convention of the format or of TagLib and Mutagen, and can
be overruled.

- **Which entries an edit replaces** (`SoundTagEditing`), the same in all three forms. A field is written
  into every entry Get Info showed it from: the first-ranked spelling the file has, and any other that only
  repeated its value, which the reader hid. An entry Get Info listed apart under its own name stays, unless
  the edit empties the field: left in place, `YEAR=1999` would fill the date the person cleared. New entries
  stand where the first one they replace stood, and a field the file did not have goes at the end.
- **FLAC** (`FLACMetadataWrite`, `VorbisCommentBlock`). The blocks are laid out again in their order, the
  comment block edited, and the last padding block grown or shrunk so they end where they did. A picture
  after the comments moves with them. Past the padding the file is written whole, with 8 KiB of padding.
  Each kept entry keeps its bytes, and a replaced one its name (`YEAR`, `DESCRIPTION`, `Album Artist`), its
  zero-padding and its "3/12" form. New names are upper case, or lower case where every name is.
- **ID3v2** (`ID3v2TagEdit`). A tag keeps its version, and a frame the edit leaves keeps its bytes. Text
  goes in Latin-1 where it can, else UTF-16 in 2.3 and UTF-8 in 2.4. 2.3 writes a full date as `TYER` and
  `TDAT`, and a replaced year takes the old `TDAT` and `TIME` with it. A comment keeps its language and
  description, and iTunes' own figures are never one. Where the frames outgrow the tag it gets 4 KiB of
  padding and the sound moves. Refused (`unusualTag`), none of which the share has: 2.2, a tag
  unsynchronised as a whole, an extended header, a footer.
- **A file with no ID3v2 tag gets a 2.3 one holding every field**, not only the changed ones. FFmpeg reads
  ID3v1 only where there is no ID3v2 tag, so a tag of the edit alone hid the title, artist, album and genre
  of three files with only ID3v1 (`ffprobe` on the copies below).
- **ID3v1 follows** (`ID3v1Tag.edited`): Latin-1, cut to its field, and a text Latin-1 cannot hold is left
  out rather than turned into question marks. A changed comment is cut to 28 bytes to keep the track,
  since ID3v2 holds it whole. Two MP3s on the share hold their track in ID3v1.1 alone, and the corpus run
  lost it there before this rule.
- **M4A** (`MP4MetadataWrite`, `MP4Edit`). `moov` is edited in memory: the replaced items written again
  (text as UTF-8, `trkn` and `disk` as numbers up to 65 535), the rest byte for byte, and every box around
  them given its size. Then it goes back in the same bytes where a `free` box after `ilst` or after `moov`
  takes the difference; at the end where `moov` is last; or, where `moov` comes first with no room, before
  the sound, moved by the difference and 4 KiB, with every `stco` and `co64` offset past it moved as much.
  Refused: a fragmented file (`unusualLayout`), and a field QuickTime's keyed items or old text atoms also
  hold (`unusualTag`), which is Slice 7's.
- **The save** (`SoundMetadataSave`, `SoundFileEdit`, `SoundFileWrite`), under `CoordinatedFileWrite`, into
  the same file. An edit that keeps every stretch's length is written as patches and journaled with their
  inverse up to 256 KiB (`restorePatchedFile`), as a film's is; past that, or where the sound moves, the old
  file goes to the undo store (`restoreSavedFile`). A whole write over 1 GiB is refused. Read back: the
  new bytes where the plan put them, the moved ones unchanged, the core's reader finding the edit with
  everything else as it was, and every picture byte for byte. Anything else puts the old bytes back.
- **An MP3's tags have to be read before the write.** `MPEGAudioFile` reads its ID3 tag from the file each
  time it is asked, so the read-back compared the new tag with itself and refused every whole MP3 write.
  The in-memory tests read the old bytes and missed it; the test on disk found it.
- **Held to the corpus.** Three edits of each of the 1 232 files were planned and read through a view of the
  file as written, with nothing written: a title and track, a 24 KB comment, and the date and genre
  cleared with a new album artist. Every one read back. A small FLAC edit went in place 1 158 times, 45 of
  them into the store because the picture moved more than 256 KiB; the long comment was written whole 749
  times. An MP3 went in place 40 times and whole 33. Then each edit was saved, on local copies, into 34
  files (the three smallest of each FLAC layout and MP3 shape) and 5 M4As (both fixtures, FFmpeg's,
  `+faststart`'s and `afconvert`'s). `ffprobe` read each edit with every other tag as before, FFmpeg decoded
  the same sound from all 78, and `afinfo` read each as its original. Every undo gave back the old bytes,
  28 from the journal and 50 from the store, and each of the 50 redone gave back the edit.
- **The reader** gave up a little: `MediaTagsBuilder` keeps each value's rank (`added`), and the tables and
  frame walk of `ID3v2Tag`, `VorbisComments` and `MP4Metadata` are internal, so the writers sort entries as
  the reader does. `ID3Genre.number` finds a genre's number.
- **Tests:** `FLACMetadataWriteTests` (11), `MPEGAudioMetadataWriteTests` (5), `ID3TagWriteTests` (6),
  `MP4MetadataWriteTests` (6), `MP4ItemWriteTests` (4), `SoundMetadataSaveTests` (7) and
  `SoundMetadataSaveFailureTests` (3), over the fixtures and files made by hand. A new fixture,
  `lavf-faststart.m4a`, is `lavf-tagged.m4a` moved by `+faststart`; the other four came out byte for byte
  the same from the generator.
- **Negative controls:** each of four made a test fail: an emptied field keeping the entry listed apart,
  chunk offsets not moved, no putting back after a read-back fails, and an old `TDAT` kept. Two more were
  faults first: the MP3 read-back above, and the ID3v1 track, whose test failed before its fix.
- **Left for the app pass:** the Audio tab's fields and Save beside the attributes, the refusals'
  sentences in 13 languages, LOCATION-SUPPORT.md, and a live check.
- **Checks:** `swift test` passed (6 724). Both linters are clean. The app is untouched, so `xcodebuild
  test` waits for the app pass.

**Slice 6, app pass (2026-12-17).** Get Info's Audio tab changes a FLAC, MP3 or M4A song's title, artist,
album, album artist, track and disc with their counts, date, genre, composer and comment, on this Mac or a
mounted share. Save writes them beside the attributes, as one undo.

- **The tab** (`SoundMetadataEditor`). Fields come for a local file whose bytes the core can edit
  (`SoundMetadataSave.canEdit`), read off the main thread with the witness taken first; a Matroska or WMA
  song keeps Slice 2's rows. The cover stays on top, and the copyright, the publisher, the sound and the
  other tags stay rows (`SoundDetailsText.rights`). The comment is three lines, as the photo's caption.
- **A track and a disc are two number fields** with a stroke between them, as the row writes "3 / 12".
  Text that is not a whole number, or a count with no number, is named in orange beside the fields and
  turns Save off: ID3 and MP4 keep a count only after its number.
- **A date is a year or a whole date** ("1999", "1999-12-31"), with the two forms named beside the field.
  Those are the forms every tag holds exactly: ID3v2.3 keeps a four-digit year and the day apart, and the
  core writes any other text there as the year. Anything else turns Save off, except the value the file
  already has, so an iTunes timestamp left alone blocks no other change.
- **Save** (`AttributesController+SoundSave`), as a photo's: the song first, off the main thread, through
  the core's save, then the attributes over what the write left, in one `.changeAttributes` record with the
  song's step last. `photoUndoCopy` is `metadataUndoCopy` now and gives the song its undo store. The
  refusals' sentences are `SoundSaveText`'s; the three a film, a song and a photo share stay
  `FilmSaveText`'s, with their translators' notes naming songs too.
- **Live**, in `build/live-copy`, on copies of the core's three made-up fixtures. The tab drew every field
  with the value read, the Russian title among them, the date's hint beside it, and the cover above. A
  title typed into each turned Save on, and Save wrote:
  - **The FLAC in place**: same inode and size, the date moved. `ffprobe` read the new title and every
    other tag as before, and FFmpeg decoded the same sound. `edit.undo` gave back the bytes and the date,
    `edit.redo` the edit.
  - **The MP3 whole**, its tag having no room: 3 426 bytes to 7 549, the same inode, every other tag as
    before, the same sound, and the old file in the undo store. Undo and redo gave back each.
  - **The M4A whose `moov` comes first**, with 8 bytes of `free`: 4 131 bytes longer, the same inode, the
    packets byte for byte through the moved chunk offsets, and `afinfo` read it. Undo and redo as above.
  - **Not seen:** the number and date fields' notes and the other fields typed into. Background keys
    cannot move the focus past the first field (LIVE-VERIFICATION.md); the tests drive each. A song on a
    mounted share, which takes the same local write, was not tried.
  - tccd logged no request. The undo store held the copy's two snapshots and nothing else, and they were
    removed; the preview cache was put back and the copy's domain removed.
- **Tests:** `SoundMetadataEditingTests` (5, one of them for a FLAC and an M4A) saves through the real
  controller and reads the song back through the core; `SoundMetadataEditingWordsTests` (4).
- **Negative controls:** each of five made a test fail: Save not calling the song's write, Save's state
  not hearing the song, the date check left out, the file's own date not allowed to stand, and fields
  offered without asking the core, which gave the WMA and the Matroska song fields.
- **Checks:** `swift test` passed (6 724). Both linters are clean, the four scripts pass, and
  `check_localization_keys.py` found all 1 533 keys. The twelve new strings are in all 13 languages. The
  full `xcodebuild test` ran 3 013 tests, and 29 issues came from waits that ran out in seven suites
  (`SyncServerMergeTests`, `CompareWatchTests`, `RemotePreviewFetchTests`, `QuickViewMediaReadoutTests`
  and three more); the seven pass alone (64 tests). The defaults domain matched its backup.

**Slice 7, core pass (2026-12-17).** The core writes an MP4's or a MOV's title, and each track's name,
language and enabled flag (`MP4FilmMetadata`, `MP4FilmSave`). Two choices were Oleg's, both on a
recommendation: a header with no room moves to the end of the file rather than refusing the edit or moving
the sound, and track names are in.

- **The fields** (`MP4Edit+Tracks`). Enabled is the first flag of `tkhd`. A language goes into `mdhd`'s
  packed ISO 639-2 code, and into an `elng` box, the full tag AVFoundation reads first, where the code
  cannot hold it ("fr-CA"); an `elng` the file has is rewritten either way. A name goes where the reader
  found it: FFmpeg's `udta/name`, or the handler's name where it is not a muxer's own ("SoundHandler"),
  counted in a MOV and a C string in an MP4. A track that shows no name gets a `udta/name`.
- **The title** (`MP4Edit+Title`) is written into every form the file holds it in, since the reader joins
  them: iTunes' `©nam`, QuickTime's keyed `com.apple.quicktime.title`, and the old text atom `udta/©nam`,
  which keeps Mac OS Roman where its language is a Macintosh one and the title fits, and is UTF-8 'und'
  otherwise. A file with none gets the keyed item where it has keyed metadata, the old atom in a MOV, and
  an iTunes item otherwise.
- **Where the new `moov` goes** (`MP4FilmEdit`). The same size: patches. Otherwise a `free` box inside
  `moov` or right after it takes the difference; a `moov` that comes last grows or shrinks the file at the
  end; one that shrank by 8 bytes or more leaves a `free` box behind it. Otherwise it moves: its type
  becomes `free`, and the new one is appended at the end. No chunk offset moves in any of these, and the
  plan refuses itself if one would. A move writes the new header, a few megabytes, and costs fast start.
- **A shorter C string keeps its length.** An `elng` tag, a handler's name and a cleared one are padded with
  NULs, which every reader stops at. Without it, the corpus run moved headers for edits that only made
  such a string a little shorter.
- **Only the languages the edit changes have to be tags.** Three films carry an `elng` of their own that is
  not one ("zh_CN", and bytes on two films on the share), and every edit of them was refused before this.
- **The save** (`MP4FilmSave`, `FileSpliceEdit`), under `CoordinatedFileWrite`, into the same file. A growing
  stretch is written before the patches, so a file stopped partway through a move holds two headers, never
  none. Patches up to 256 KiB are journaled with their inverse (`restorePatchedFile`). A stretch keeps its
  two sides in the undo store (`ArchiveUndoStore.keep`) and undoes through a new step,
  `restoreFileStretch`, whose copies `archiveSnapshotPaths` counts, so launch's pruning keeps them. Read
  back: the bytes where the plan put them, one `moov` and the planned one, the reader finding the edit, and
  every track's kind, format, sample count and alternate group, the length, the dates, the encoder and
  every other tag as they were. Anything else puts the old bytes back.
- **Held to the corpus.** Eight edits of each of the 102 MP4s and MOVs on this Mac and the share were planned
  and read through a view of the file as written, with nothing written; every one read back. A language
  the code holds, or the enabled flag, went in place 102 times each. A full tag ("fr-CA"), a new name or a
  new title went at the end 42 times each, in place 4 and moved the header 56. Then the edit with every field changed was saved into clones of 13 films (MP4,
  MOV, M4V, 3GP and M4A, header first and last, with `elng`, old text atoms and keyed metadata). Each
  landed within 10 ms. `ffprobe` read the edit, and FFmpeg's `framemd5` of the first 20 seconds was the
  original's for all 13. AVFoundation read the title, keyed ones included, the enabled flags, the
  languages with their full tags, and the names in a MOV, where it reads them; its hashes of the samples
  were the original's on the six films checked. Every undo gave back the original bytes.
- **Tests:** `MP4FilmEditTests` (9), `MP4FilmTitleTests` (8), `MP4FilmSaveTests` (3) and
  `MP4FilmSaveFailureTests` (3), over the fixtures and files made by hand (`MP4FilmFixture`).
- **`TextMergeGitTests`** now allows 60 unions passed over rather than 50. Its corpus is every seventh file of
  `Services`, and the slice's six new files moved the sample to 51, as the sibling test's note records for
  its own count.
- **Checks:** `swift test` passed (6 747). Both linters are clean.

**Slice 7, app pass (2026-12-17).** Get Info's Video tab changes an MP4's or a MOV's title, and each track's
name, language and Enabled mark, on this Mac or a mounted share. Save writes them beside the attributes, as
one undo.

- **The tab** works through `FilmFields`, a Matroska or an MP4 film's metadata, so `FilmMetadataEditor` is the
  one editor for both. An MP4 track has one box, Enabled, where a Matroska one has four; its row in the list
  says Disabled as it is edited. An emptied language is none: the save gives "und" to a track that had one,
  and a track the reader finds no language for (a Macintosh language number in an MP4) keeps what it has.
- **Save** (`AttributesController+FilmSave`), as a song's: the film first, off the main thread, through
  `MP4FilmSave`, then the attributes over what the write left, in one `.changeAttributes` record with the
  film's step last. A header that moves writes megabytes, so nothing is asked first and nothing is queued.
  `metadataUndoCopy` gives a stretch its undo store.
- **Words.** Four new strings in all 13 languages: Enabled, a film that no longer reads as MP4, a fragmented
  or otherwise unusual layout, and a language that is not a tag. The failures a Matroska film's save already
  words go through its sentences (`FilmSaveText.mp4Sentence`). LOCATION-SUPPORT.md has the row.
- **Live**, in `build/live-copy`, on copies of the two made-up fixtures. The tab drew the title, the tracks
  with the third Disabled, and the one box. Save wrote:
  - **A longer title into the MP4 whose header comes first**, with 8 bytes of `free`: the old header became
    a `free` box of 2 012 bytes and the new one went to the end, 2 037 bytes longer, the same inode, the date
    moved. Every packet's hash was the original's, and AVFoundation read the title with every track as it
    was. `edit.undo` gave back the bytes and the date, `edit.redo` the edit.
  - **Enabled unticked on the MP4's Russian track**, after selecting it in the list: one byte, the track
    header's flags, the same size and inode, nothing in the undo store, and FFmpeg read the track as no
    longer default. Undo gave back the byte and the date.
  - **A Cyrillic title into the MOV whose header comes last**: 39 bytes longer at the end, the same inode,
    the packets the same, the title read by FFmpeg and AVFoundation, the stretch's two sides in the store.
    Undo and redo gave back each.
  - **Not seen:** the name and language fields typed into; background keys cannot move the focus past the
    first field (LIVE-VERIFICATION.md), and the tests drive both. A film on a mounted share was not tried.
  - tccd logged no request from the copy. The undo store held the copy's three copies and nothing else, and
    they were removed; the preview cache was put back and the copy's domain removed.
- **Tests:** `MP4FilmEditingTests` (6) saves in place, at the end and with the header moved through the real
  controller, and reads the film back through the core. `FilmMetadataEditingTests` no longer expects an MP4
  to have no fields.
- **Negative controls:** each of seven made a test fail: in the core, a stretch's copies left out of what
  pruning keeps, no putting back after a failed read-back, no NUL padding, and every language checked rather
  than the changed ones; in the app, no fields for an MP4, the row not showing Enabled as edited, and Save
  not writing the film.
- **Checks:** `swift test` passed (6 747). Both linters are clean, the three source scripts pass, and
  `check_localization_keys.py` found all 1 537 keys. The full `xcodebuild test` ran 3 019 tests, and 65
  issues came from waits that ran out in 16 suites (`CompareWatchTests`, `SyncServerMergeTests`,
  `QuickViewAVITests` and others, none of them Get Info's); the 16 pass alone (109 tests). The defaults domain
  matched its backup after the suite and after the live run.

**Slice 7, Macintosh languages (2026-12-17).** A QuickTime movie's tracks that name their language by a
Macintosh number, as old movies and FFmpeg's MOVs do, now read as that language: Get Info's list and its
Language field, Quick View's subtitles, and the edit. Until now they read as none, and the Video tab
showed an empty Language column for FFmpeg's MOV.

- **Probed first.** Every number from 0 to 151, written into copies of FFmpeg's MOV and MP4, was read by
  AVFoundation, FFmpeg and Core Foundation. AVFoundation names a number only in a QuickTime movie (brand
  `qt  `, or no `ftyp`), and in an MP4 unpacks it as letters, "und" for 0. FFmpeg names it in any file,
  by a table of its own that stops at 138. Core Foundation's
  `CFLocaleCreateCanonicalLocaleIdentifierFromScriptManagerCodes` gives the tags behind AVFoundation's names
  (docs/NOTES.md ▸ FFmpeg and VLC).
- **Held to the corpus.** Of the 93 MP4s and MOVs Slice 7's lists still hold, 7 QuickTime movies carry such
  numbers (0 and 32, 28 tracks) and 7 MP4s carry 0 (19 tracks: FFmpeg's chapter lists and three camera
  films). AVFoundation
  named the first English and Russian and called every MP4 one "und", where FFmpeg says English. The rule
  matches AVFoundation on all 14.
- **The reader** (`MP4File`, `MP4Track.macintoshLanguage`) tells a QuickTime movie by its first box, as
  `MediaContainer` does, reading the brand out of the window the walk starts in, so opening reads no more
  than before. A number goes through Core Foundation, which gives "en", "zh-Hant", "nn" for Nynorsk (where
  AVFoundation's code is Old Norse's), and nothing for the numbers no language has.
- **The edit** keeps the number while the language is left alone, so a save of another field leaves it as
  it was. A changed language writes the packed letters, which QuickTime reads from 0x400 up, and an emptied
  one "und". An MP4's number still reads as none and is kept.
- **Quick View** no longer asks AVFoundation to name a subtitle track the core left without a language.
  That only ever gave "und" for the numbers no language has, which is none anyway, and letters for an
  MP4's number.
- **Live**, in `build/live-copy`, on a copy of FFmpeg's MOV: the list named each track English or Russian,
  and the field read "en — English". Unticking Enabled on that track and saving changed one byte, the
  track header's flag, and left its language field at 0; AVFoundation and FFmpeg still read English. Undo
  gave back the bytes and the date. tccd logged only silent checks from the copy, no prompt.
- **Tests:** `MP4FileTests` names numbers in a movie with the brand `qt  ` and in one with no `ftyp`, none in
  `isom`, `mp41` and `mp42`, none for 95, 127, 152, 0x3FF and 0x7FFF, packed letters in a movie, and `elng`
  first. `MediaDetailsTests` and `MP4FilmEditTests` pin FFmpeg's MOV, the edit's kept number, the
  letters written for a change and "und" for an emptied one.
- **Negative controls:** naming the number in every file, in none, and writing every language rather than
  the changed ones each made a core test fail; with the core naming none, Quick View's test of FFmpeg's MOV
  failed, so it rests on the core now.
- **Checks:** `swift test` passed (6 748), and both linters are clean. The app's film and Quick View
  subtitle suites passed (33 tests). In the full `xcodebuild test`, the host crashed once in
  `QuickViewSubtitleTests.menu`, a Matroska test that indexes its menu after only an `#expect` on the
  count, which was still empty under the run's load. 58 tests failed in 13 other suites, all waits that ran
  out (Quick View's ASF, AVI and MPEG players, Synchronize's merge, the byte comparison's route). The 14
  suites pass alone (74 tests). The defaults domain matched its backup after the suites and the live run.

**Decided (Oleg), 2026-12-17, before Slice 8**, each on a recommendation:

- **The batch runs in the window's queue**, as one job with the bar, pause and Stop, as the recursive
  permissions apply and a Matroska rewrite do. Get Info closes on Save, and one undo record covers every
  file the batch changed, a stopped batch's included.
- **A mixed selection** gets the Image and the Audio tab for the part each can edit, each saying how many
  of the marked files it changes. The rest are left alone.
- **The date taken** moves by a shift (earlier or later, in days, hours, minutes and seconds) linked to a
  picker showing the earliest photo's new date, beside a zone pop-up that leaves each photo's zone by
  default. A photo with no date is left alone and counted.

**Probed 2026-12-17, before Slice 8**, read only, over 1 286 JPEG and HEIC photos (613 on this Mac, 673 on
the share): 727 have no date taken (137 and 590), none has a date without a time, one has an offset, and
241 a place. Reading a photo's header over the share took 34 ms. On copies of 18 songs from the share, an
edit's undo step encoded to 0.7 to 2.8 KB, and to 69 to 161 KB for a FLAC whose picture moved.

**Slice 8, core pass (2026-12-17).** The core changes several photos and songs at once (`MetadataBatch`): a
photo's date taken moved by an amount or put in another zone, its place set or removed, and a song's shared
fields set or cleared. The app is untouched.

- **The shift** (`PhotoDate+Shift`) works on the clock as written and keeps the offset: a fixed offset
  crosses no daylight saving, and a date with none is read as UTC, which has none either. A date without a
  time stays one for whole days and takes midnight's time otherwise. `withOffset` keeps the clock and moves
  the moment, as the Image tab's zone does; `shift(to:)` is the shift between two clocks, for the linked
  picker. Before year 1 the calendar counts the era before it from 1 again, so the era is checked; a test
  found it.
- **The edits are patches** (`PhotoBatchEdit`, `SoundBatchEdit`). Each photo's own date moves, and an
  undated one keeps none and still takes the place. A song's named fields are set, or cleared where the
  value is empty; the title and the track number are each song's own and not offered. A count goes only
  where the song has its number, so "of 12" across an album leaves an unnumbered song as it was rather
  than refusing it (`countWithoutNumber`), and a disc number taken away takes its count.
- **What the sheet will show** (`PhotoBatchSummary`, `SoundBatchSummary`): how many photos have no date, the
  earliest and latest dates by the moment, and each song field's one value where every song agrees after
  trimming, or that they differ.
- **The run** (`MetadataBatch.run`) takes one file at a time through the save Get Info uses for one, so each
  has its witness, its read-back and its old bytes put back on a failure. A failure leaves that file and
  the batch goes on. Stop and the queue's pause are asked between files.
- **Undo is all or nothing** (`MetadataBatchJob.canUndo`): a batch is undoable when its files fit in the
  undo store together (5 GB) and number 2 000 at most, since every photo and a song with no room keep the
  whole old file. Otherwise the sheet will ask first, and the batch journals nothing rather than the part
  that fitted.
  - **The store drops any copy no journal names**, and the batch's record is journaled only at its end, so
    each file's save is told the batch's earlier copies are live, after the journal's own. Without that,
    each photo's save dropped the copy of the one before it.
  - **A song's patches journal up to 256 KiB for the whole batch** (`MetadataBatch.journalBudget`); past it
    a song keeps its old file in the store. `SoundMetadataSave.save` takes the limit (`journalLimit`).
    Patches encode at about 2.7 times their bytes: with 1 MiB, the corpus run's record was 2.5 MB, and with
    256 KiB 955 KB. A photo's step is about 450 bytes.
  - A file the store could not keep a copy of is changed and named (`withoutUndo`), and the record puts back
    the rest.
- **Held to the corpus**, on copies: the 613 photos on this Mac and 38 songs from the share (2.2 GB), in one
  batch that moved every date 1 h 1 min 1 s later, set a place, and set an album, an artist and a genre, with
  ImageIO as the reader. All 651 changed. ImageIO read every dated photo's new date and every place, and the
  137 undated photos took the place alone; every song read its new fields and its own title. 25 songs
  journaled their patches and 13 kept their old file. The record was 955 KB and encoded in 10 ms. One undo
  put every file back byte for byte, and redo the edit again. 92 s in a Debug build. The copies and the store
  were deleted.
- **Tests:** `PhotoDateShiftTests` (6), `MetadataBatchEditTests` (7), `MetadataBatchTests` (4) and
  `MetadataBatchSoundTests` (4). The photos are read back by a stand-in for ImageIO that reads the EXIF the
  core wrote (`MetadataBatchFixture`).
- **Negative controls:** each of four made a test fail: the batch's copies not kept live, the journal budget
  ignored, a batch that keeps no undo journaling its steps, and a count set without its number. A fifth, the
  steps dropped at the end of a batch that keeps none, changed nothing: no step is ever added to such a
  batch, so the line went.
- **Left for the app pass:** the `.metadataBatch` kind on the queue with ImageIO's reader, the Image and
  Audio tabs of the multi-selection sheet with the question before a batch Undo cannot put back, the
  window's record and its report, the words in 13 languages, LOCATION-SUPPORT.md, and a live check.
- **Checks:** `swift test` passed (6 769). Both linters are clean.

**Slice 8, app pass (2026-12-18).** Get Info for several marked items changes their photos and songs, as one
job in the window's queue.

- **The queue** has the `.metadataBatch` kind, run by `MetadataBatchRunner` with ImageIO as the queue's photo
  reader. The window journals the batch as one record, and speaks only when a file was left or cannot be put
  back, offering Full Disk Access where the system refused a write (`BrowserWindowController+MetadataBatch`).
- **The Modified date a Save sets holds.** The attributes are written first, so the batch's writes would have
  moved the date again. The job carries it (`MetadataBatchJob.modified`), sets it after each file's write,
  and takes the file's undo witness after that, as the film rewrite does. `FileModificationDate` moved out of
  the Matroska rewrite for both. A negative control (no new witness) failed the test: undo refused the files.
- **The tabs** (`MultiAttributesController+Metadata`) pick their files by name, on a local path, not a link and
  not a cloud placeholder, and read them 16 at a time off the main thread, saying how far they are. Each says
  how many of the marked items it changes. The Image tab's shift and the earliest photo's date are one value
  (`PhotoBatchEditor`), and its zone pop-up leaves each photo's by default. The Audio tab ticks a row's box
  when its field is typed in (`SoundBatchEditor`); a field the songs differ in says "Mixed" until ticked, the
  comment's drawn by `CaptionTextView`, which has a placeholder now.
- **Save** writes the attributes, then queues the batch, and closes; with no attributes it queues the batch
  alone. A batch past what Undo keeps asks first ("Change Without Undo").
- **Words:** 32 strings in 13 languages, plurals and the two-count ones as substitutions, checked formatted
  from the built app in five. "Time zone:" now shares its comment with the FTP field. One sentence lost the
  verb after its count, which read "1 file … are" in English and German.
- **Live, in `build/live-copy`**, over six made-up files marked (three photos, one undated and one placed, two
  songs, a text file): the tabs said they change 3 and 2 of the 6, with "Mixed" where the songs differ. A day
  typed into the shift moved the picker a day and lit Save; Save moved both dated photos by one day, zone and
  place kept, and left the undated photo, the songs and the text file alone. Undo put all six back byte for
  byte, redo moved them again. **Not run live:** the picker moving the shift, and a song write through the
  sheet. Background computer use refused the picker's stepper and, on the second pass, Save, as another
  process's; the tests pin both (`linked`, `save`), and the core's queued test writes songs. The comment's
  "Mixed" is pinned by a pixel test, not seen.
- **Tests:** `MetadataBatchJobTests` (4, core), `MetadataBatchEditingTests` (4) and `MetadataBatchSaveTests`
  (5). A negative control (the Modified date dropped from the job, the "Changes" note never added) failed 3
  expectations in 2 tests.
- **Checks:** `swift test` passed (6 773) and `xcodebuild test` (3 028, one known issue). Both linters are
  clean, the key check finds all 1 569 keys, and the defaults domain matched its backup after the suites.

**Probed 2026-12-18, before Slice 9**, read only, over the 124 PDFs in the home folder and on the share and
the 244 apps in `/Applications`, `/System/Applications`, `~/Applications` and CoreServices:

- **PDFs.** Versions 1.3 to 1.7. 32 end in a cross-reference stream and 41 hold object streams, so a reader
  of the core's own would need Flate; 8 are encrypted, all opening without a password, so their Info strings
  would need RC4 or AES too. CoreGraphics read each in 2 ms at the median and 303 ms at most.
  - **Info:** Producer in 117, the dates in about 100, Creator 91, Title 75 (24 of them empty), Author 43,
    Keywords 30 (29 empty), Subject 12. Written in ASCII, UTF-16BE, and PDFDocEncoding, whose ™ and ©
    CoreGraphics decodes right. The dates come in five shapes: `D:YYYYMMDDHHmmSS` with `+HH'mm'`, `-HH'mm'`,
    `Z00'00'`, `Z` or nothing. CoreGraphics' own date parse drops the offset.
  - **A file that needs a password to open** (made up, none here): CoreGraphics counts its pages and reads
    no page, and **its Info strings come back as ciphertext**, so nothing reads them on a locked file.
  - **Text:** whether a page's resources name a font, its forms' included, agreed with PDFKit's
    `PDFPage.string` on 124 of 124 files and on the count of pages with text in 120. Over every page it
    took 67 ms on a 959-page scan and 189 ms at most. 12 files have no text at all; several 140-page
    scans have text on a page or two.
  - **Pages:** 105 come in one size; A4 (595 × 842, and 596 × 842) leads, then Letter and A4 turned. 3
    crop the first page, 2 turn it.
- **Apps.** Info.plist gives the bundle id in 243, the version in 236, the build in 238 and
  `LSMinimumSystemVersion` in 233; one is an iPhone app in a `WrappedBundle`.
  - **The executable:** 182 are arm64e and arm64e.x1 (subtype 12, macOS 27's own apps), 29 arm64 and
    x86_64, 20 arm64, 4 x86_64. **Four are shell scripts.** 38 slices are Mac Catalyst, whose minimum is an
    iOS version.
  - **Minimum macOS:** `LSMinimumSystemVersion` and the slices' agree in 206. Where they differ, the later
    one is what holds: Xcode says 26.6 against its binary's 14.0, and VLC 10.7.5 against an arm64 slice's
    11.0.
  - **Signature,** read with `SecCodeCopySigningInformation` and no validation, 0 ms at the median and 110
    ms at most, scripts included: 187 Apple's own, 33 Developer ID, 11 Mac App Store, 1 App Store for
    iPhone, 9 ad hoc (Chrome's web apps among them) and 2 unsigned. Its identifier and team matched the
    code directory's bytes in every Mach-O.

**Decided (Oleg), 2026-12-18, before Slice 9**, each on a recommendation:

- **CoreGraphics reads a PDF**, in the app, as ImageIO reads a photo, and the core turns its answer into
  what the tab shows: the dates with their offsets, the page sizes and their paper names, the pages with
  text, and what the encryption allows.
- **The Security framework reads an app's signature, without validating it**, in the app. The core reads
  Info.plist and the Mach-O headers itself, and says what the signature is (Apple's own, an App Store's, a
  Developer ID with its team, ad hoc, none).
- **`.app` bundles only.** Other bundles and command-line tools later.

**Slice 9, core pass (2026-12-18).** The core reads what Get Info will show of a PDF (`PDFDetails`) from
the values CoreGraphics gives, and of an app (`AppDetails`) from its Info.plist and its executable's
Mach-O headers (`MachOFile`), with who signed it (`CodeSignature`) from the values the Security framework
gives. The app is untouched.

- **A PDF:** its version; its pages and the sizes they come in, turned by their rotation, two within a point
  being one, and named for their paper (`PaperSize`: A0 to A6, B4, B5 and five North American sizes,
  within 2 points, which names 93 of the 124 first pages); how many pages have text; the title, author,
  subject and keywords; the program it was made in and the one that wrote the PDF, named once where they
  are one; the dates with their offsets; and what the encryption withholds, or that it needs a password,
  in which case the sizes and the text are unknown.
- **The dates** (`PhotoDate(pdf:)`) read the five shapes the corpus holds and the near misses (no `D:`,
  `+0200`, `+02`, a missing apostrophe, ISO 8601). A date with no hour is a date alone. **Held to
  CoreGraphics' own parse** over every Info date of the 124: 180 agree to the second, 14 have no offset to
  compare by, 6 ISO 8601 dates CoreGraphics reads as 1 January, and one `D:00000101000000Z` the core
  refuses as no date.
- **An app:** its bundle id, version, build and copyright; its processors as `codesign` names them,
  `arm64e.x1` included, and their kinds (Apple silicon, Intel, 32-bit Intel, PowerPC); and the oldest macOS
  it runs on, the later of `LSMinimumSystemVersion` and the oldest of its macOS slices'. A Mac Catalyst
  slice's iOS-numbered minimum is left out. An iPhone app behind its `WrappedBundle` has its iOS minimum
  instead, and a link out of the bundle is not followed. An executable that is a script has its
  interpreter.
- **The signature:** Apple's own, the Mac App Store's, the App Store's for iPhone, TestFlight's, Developer ID
  with the developer's name, a development or distribution certificate's, ad hoc, or none; the hardened
  runtime; and when it was signed, Apple's timestamp before the signing Mac's clock.
- **Held to the 244 apps**: the processors matched the Security framework's own list in all 237 whose
  signature names them. The 2 unsigned apps have no list to compare, the 4 scripts no slices, and one
  CoreServices bundle has no Info.plist, which is an error the tab will report. **Found:** PassViewer.app
  names no `CFBundleExecutable`, so the bundle's own name is taken, as CoreFoundation does.
- **Tests:** `PDFDetailsTests` (10) and `AppDetailsTests` (13), over Mach-O headers `MachOTestWriter` mints
  (thin and universal, 32- and 64-bit tables, both byte orders) and bundles made in a temporary folder.
- **Negative controls:** each of seven made the suite fail, with 1 to 4 issues: pages never turned, the
  minimum from Info.plist alone, no fallback to the bundle's name, a link allowed out of the bundle, `Z` read
  as no zone, the capability bits kept in a subtype, and sizes compared exactly.
- **Left for the app pass:** the PDF and App tabs, with CoreGraphics' read (the fonts check over every page,
  no Info string on a locked file) and the Security framework's; the permission bits held to
  `CGPDFAccessPermissions` and the flags to Security's constants by the app's tests; the words in 13
  languages; LOCATION-SUPPORT.md; and a live check.
- **Checks:** `swift test` passed (6 796). Both linters are clean.

**Slice 9, app pass (2026-12-18).** Get Info has a **PDF** tab and an **App** tab, last as the other
media tabs are, filled off the main thread once the read is done. The PDF tab is offered for a file named
`.pdf`, the App tab for a folder named `.app`; neither for a link or a cloud placeholder.

- **The PDF tab** reads with CoreGraphics (`PDFRead`): the version, the page count, every page's crop box
  and rotation, whether its resources name a font (`PDFPageFonts`, which climbs to the page tree for
  inherited resources and steps into forms, four deep and 64 forms at most), the Info strings only when
  the document opened, and its permissions. It shows the title, author, subject and keywords; the pages,
  the first page's size with its paper ("A4 · 210 × 297 mm", "US Letter landscape · 11 × 8.5 in") and how
  many other sizes there are, every size in the tooltip; whether the text is on every page, on some or on
  none; what the encryption allows; the version; and when and in what it was made, in this Mac's zone. A paper is said in its
  own units wherever the Mac is, and a size of its own in the region's.
- **The App tab** reads the bundle in the core and the signature with `SecCodeCopySigningInformation`,
  unchecked. It shows the version with its build, the bundle id and copyright; what the app was made for;
  the processors ("Universal: Apple silicon and Intel", as Finder says it), with the architectures in the
  tooltip; the oldest macOS, or iOS for an iPhone app; and who signed it, the team, when, and the hardened
  runtime. **Changed from the plan:** the runtime row is left out for Apple's own apps. Calculator's flags
  are 0, since a platform binary is guarded by other means, and "Hardened runtime: No" would read as a
  weakness it does not have.
- **Words:** 68 new strings in 13 languages, three of them plurals with a second argument. "Title:",
  "Keywords:", "Application:", "Copyright:" and "Security:" are shared with the tabs and the Connect
  sheet that had them, and every site carries one comment. Every caption was measured against the 130 pt
  column in every language; five that ran over (Ukrainian, Spanish, Italian, Brazilian Portuguese and
  Polish) were reworded, and the widest is now 129 pt.
- **Tests:** `PDFDetailsTextTests` (7) and `AppDetailsTextTests` (6) over the words, which also hold the
  core's permission bits to `CGPDFAccessPermissions` and its signature flags to `SecCodeSignatureFlags`;
  `PDFTabTests` (7) over documents CoreGraphics writes, encrypted ones included, and three written by hand
  (fonts inherited from the page tree, text in a form, a turned page); and `AppTabTests` (4) over
  Calculator and a bundle made in each test, unsigned and then signed ad hoc with `codesign`.
  **Found while writing them:** this Mac's region writes 8.5 inches as "8,5", so the tests build the number
  with the same formatter rather than spell it.
- **Negative controls:** nine breaks, each caught by the test aimed at it: no climb to the page tree, no step
  into forms, the Info strings read from a locked document, no size tooltip, no Security read, an unsigned
  app given the signed rows, Universal without Intel, and the kind check dropped from either tab's offer.
  A tenth, dropping the link check alone, was not caught, and needs no test of its own: a link's entry is
  neither a file nor a folder, so the kind check already refuses it.
- **Live, in `build/live-copy`,** in English and Russian, each tab opened with `run operation
  "file.attributes"`: five PDFs made for it (text on two pages of three and a landscape Letter picture, a
  scan, a locked one, one barred from printing, copying and reading aloud, a 400 pt square), a script app
  signed ad hoc, Calculator and the release build. Every row read as the tests say, the tab strip and the
  captions fitted in Russian, and the log held no TCC request.
  **Found live:** the dates read "23:54:52 GMT+0" under a General tab saying 01:54:52 the next morning,
  because CoreGraphics writes its dates in UTC. A date with an offset is now said in this Mac's zone, as
  Preview and the General tab say it, and one with none as written (`PDFDetailsText.date`, whose test fails
  with the fix reverted). **And:** in Russian the restricted document's Security row was cut in the middle,
  as every long value on these tabs is, with the whole text in its tooltip, and a document that withholds
  more would be cut in English too. That row now wraps instead (`AttributeRow.wrappingValueField`, chosen
  per row through `sectionsPane`'s `wraps`), and read on two lines in Russian live. `DetailRowTests` (3)
  lays out a row with all eight restrictions, wrapped and not, and checks the PDF tab wraps that row
  alone. Three breaks were caught: the pane ignoring `wraps`, every row wrapping, and the tooltip kept on
  a wrapped row. A fourth, the field with no width of its own, still wrapped inside its row, which is
  pinned to the sheet, so that width was taken out rather than tested.
- **Checks:** SwiftFormat and SwiftLint clean; `swift test` 6 796 passed; the app suite 3 055 passed, with
  the one known issue it always records (`GestureWaitTests`' deliberate timeout).

**Added (Oleg), 2026-12-18, after Slice 9:** the two things the plan put off, the cover picture and PNG
and TIFF, are M46's Slices 10 and 11 rather than milestones of their own. Slice 10 was probed the same
day (below) and Slice 11 the next; each asks its questions before its core pass, as Slices 4 to 9 did.

**Slice 10, a song's cover: what there is.**

- **The reader finds every picture and reads one only to show it** (`MediaPicture`, `data(from:)`): FLAC's
  `PICTURE` blocks, ID3v2's `APIC` frames and an M4A's `covr` items. FLAC states a picture's size in
  pixels, ID3 and MP4 do not, and an MP4's picture has no type. The Audio tab shows the front cover, else
  the first picture, in a 128-point square, and one over 16 MB is not read (`coverLimit`).
- **Every writer keeps the pictures byte for byte**, and the read-back checks them (`SoundMetadataSave`).
  A FLAC picture after the comments moves with them. A cover kept in a Vorbis comment in base64, as Ogg
  keeps one (`METADATA_BLOCK_PICTURE`), is neither shown nor changed.

**Probed 2026-12-18, before Slice 10**, read only, over the 1 157 FLACs and 71 MP3s on this Mac and the
share, and 29 made-up songs with a cover stored each way (12 FLAC, 12 MP3, 5 M4A):

- **Every FLAC cover is one JPEG front cover.** 763 of the 1 157 files have one, and none has two,
  another type, a PNG, or a cover in a Vorbis comment. They are 500 pixels at the median and 3 000 at
  most, 15 not square and 53 progressive; 60 KB at the median and 7.2 MB at most. 37 carry a
  description, and 80 state their size as 0 × 0 (FFmpeg's, and those whose comments libFLAC 1.2.1 or
  1.3.3 wrote). **No MP3 has a cover**, and there is no M4A, so their shapes are made here, as Slice 6's
  were. The 71 Ogg files and 146 WAVs carry none.
- **Replacing a cover mostly fits in place; adding one mostly does not.** A FLAC with a cover can take the
  new one into its old picture's block and its padding: a new cover of 50 KB fits in 729 of the 763, of
  100 KB in 477, 500 KB in 283 and 1 MB in 159. 147 of them, all written by libFLAC 1.3.2, keep 1 MB or
  more of padding, as if a larger cover had been taken out. A FLAC with none has 64 KB of padding at most
  and 8 KB at the median, and a 50 KB cover fits 6 of the 394. An MP3's padding is 1.5 KB at the median,
  so a cover there is always a whole write, of a file of 5 MB at the median.
- **Most folders keep their cover as a file.** Of the 138 song folders on the share, 108 keep a picture
  beside the songs (named `front` in 80, then `cover`, `folder` and `AlbumArt…`), and 62 of those have no
  cover in the songs. These pictures are 205 KB at the median and up to 7.2 MB, and in 42 of the 46
  folders with both, the file is not the embedded cover. Of the 134 FLAC folders, 54 give every song one
  cover, 78 none, one has 11 different covers, and one leaves some songs out.
- **macOS shows an MP3's or an M4A's first picture, whatever its type.** AVFoundation's common metadata
  and the system's thumbnail (`QLThumbnailGenerator`) both gave a back cover, or an "other" picture, put
  before the front cover. FFmpeg lists every picture with its type.
- **macOS draws no FLAC cover.** The system's thumbnail was the plain icon in every case. AVFoundation
  lists a FLAC's front cover alone, wherever its block lies and in a Vorbis comment too, in the asset's
  metadata but not in its common metadata. FFmpeg finds every picture in any block order.
- **What every reader took:** JPEG and PNG, ID3v2.3 and 2.4, a description in UTF-16, `image/jpg` for
  `image/jpeg`, and FLAC's 0 × 0. **What one dropped:** FFmpeg found no MP3 picture with an empty MIME
  type, and no M4A picture of data type 0, which AVFoundation read. Dirnex's own reader takes only types
  13, 14 and 27 as a picture (`MP4Metadata.pictureTypes`), so it drops that one too.
- **Time.** Three FLACs read from the share at 100 to 112 MB/s, so a whole write there reads the median
  song (63 MB) in 0.6 s and the largest (614 MB) in 5.5 s, before writing as much back. Writing on the
  share was not measured. A whole write of the largest into a local copy took 0.15 s, into the page cache.
- **Not tried:** Music, which would import the songs into the library.

**Slice 10: proposed.**

- **The cover square takes a picture**: dropped on it (a `front.jpg` from the other pane among them),
  pasted, or chosen with a button beside it, and a second button takes it away. Save writes it beside the
  other fields and the attributes, as one undo.
- **The front cover goes first.** The new picture replaces the one of type 3 and is written before every
  other picture, since macOS shows an MP3's and an M4A's first; a back cover or an artist's picture stays,
  after it. An M4A's pictures have no type, so its first `covr` picture is the one replaced.
- **The bytes go in as they are**, JPEG or PNG, with no encoding again, named as every reader above took
  them: `image/jpeg` or `image/png`, and MP4's data types 13 and 14. The pixel size FLAC asks for comes from
  the picture's own header (JPEG's SOF, PNG's IHDR), read by the core.
- **ID3** gets an `APIC` frame in the tag's own version, and **FLAC** a `PICTURE` block where the old one
  was, or after the comments where there was none.
- **Several songs at once:** Slice 8's Audio tab gets a cover row, ticked like its fields, for an album's
  songs; a folder's own picture is the usual source. Undo keeps its 5 GB and 2 000-file limits, and adding
  a cover makes nearly every song a whole write, so the question before a batch Undo cannot put back
  comes sooner.
- **Still read-only:** Matroska sound, whose attachments and tags the core does not read, and WMA.

**Slice 10, core pass (2026-12-18).** The core writes a song's cover into a FLAC `PICTURE` block, an ID3
`APIC` frame and an M4A's `covr` item, one song at a time (`SoundMetadataSave.save(_:cover:…)`) and across
several (`SoundBatchEdit.cover`), as `SoundCoverEdit`: set a picture, or take the cover away. The app is
untouched.

- **A cover is a JPEG or a PNG of up to 16 MB** (`SoundCover`), its bytes as they are. Its size comes from
  its own header, a JPEG's frame header past any tables before it and a PNG's `IHDR`, and its bits per pixel
  and a palette's colours as libFLAC reckons them, 24 for any palette. **Held to the share:** the core
  agreed with 681 of the 683 FLAC covers that state a size, the other 2 stating 0 bits per pixel, and with
  ImageIO on all 763. Of the 1 226 JPEGs and PNGs kept beside the songs on this Mac and the share, it
  agreed with ImageIO on all but 54 palette PNGs, all on this Mac, which ImageIO counts by their palette
  (32 bits with a transparent colour, 12 for 4-bit) and libFLAC as 24.
- **The cover is the picture Get Info shows** (`MediaTags.coverIndex`): the first front cover, else the
  first picture. Setting one replaces it, as a front cover written before every other picture; taking it
  away takes that one; every other picture stays in its order, byte for byte (`SoundPictureChange`).
  **Changed from the proposal**, which named the type-3 picture: a song whose only picture is of another
  type, as LAME's fixture's is, shows it as the cover, and that is the one the person replaces. A song
  that already has the new picture first, as a front cover of the same bytes, has nothing to write, which a
  batch meets on every song it gave that cover before.
- **FLAC:** the new block goes before the first picture and the comment block, whichever comes first, with
  the size stated from the header. **Changed from the proposal** ("where the old one was, or after the
  comments"): in a made-up song whose cover was kept in a Vorbis comment, FFmpeg listed that one first, and
  AVFoundation showed it alone, while the new block came after the comments, and the new one once it came
  before. A later edit of the tags then does not move the picture either.
- **ID3:** an `APIC` frame in the tag's own version, in Latin-1, named by its MIME type, a front cover with
  no description, where the first picture frame was. A file with no ID3v2 tag gets a 2.3 one holding every
  field it shows, then the cover.
- **M4A:** a `data` box of type 13 or 14, first in the first `covr` item, which is made last in `ilst` where
  there is none. Taking away the only picture takes the item. A picture anywhere else, QuickTime's keyed
  artwork, is refused (`unusualTag`), since the readers' order would then not be `covr`'s.
- **The read-back expects the plan's pictures** (`SoundPictureSlot`): each kept one as it was, byte for
  byte, and the new one as written. No refusal was added, so the app's switch over them is unchanged.
- **Held to the share, in memory and read only:** a 40 KB cover and a 450 KB one set, and the cover taken
  away, in each of the 1 157 FLACs and 71 MP3s, read back through the plan over the file as it is. Every
  plan read back. The 40 KB cover fitted in place in all 763 FLACs with a cover and 6 of the 394 without,
  the 450 KB one in 289 and none, and taking it away in all 763. Every MP3 is a whole write.
- **Held to the other readers:** a cover saved through `SoundMetadataSave` into copies of the 29 made-up
  songs and 3 of the share's FLACs (one with a cover and 800 KB of padding, one with none, one stated
  0 × 0). Every file decoded to the same audio as before. FFmpeg listed the new cover first, as a front
  cover, in all of them. AVFoundation named it in all, and its common metadata and the system's thumbnail
  gave it for every MP3 and M4A. The back covers and other pictures stayed, after it. Where the old ones
  had an empty description too, two `APIC` frames share one, which ID3 asks not to do; both readers read
  both.
- **Tests:** `SoundCoverTests` (5), `SoundCoverWriteTests` (8, FLAC), `SoundCoverID3WriteTests` (4) and
  `SoundCoverSaveTests` (8: M4A, the saves with their undo, and a batch set, set again and taken away, with
  its undo). The two pictures the fixtures carry are the real ones; other headers are minted.
- **Negative controls:** each of eight made the suite fail, with 1 to 17 issues: the plan expecting the new
  cover last, FLAC's block put after the other pictures, an `APIC` with no MIME type, the save comparing the
  pictures with the old ones, the same cover told by its look without its bytes, an M4A picture of data
  type 0, a Huffman table taken for a frame header, and a picture outside `covr` let through.
- **Split:** `SoundMetadataSave.Song` moved to a file of its own, the enum having passed SwiftLint's 250
  lines.
- **Left for the app pass:** the cover square taking a drop, a paste or a chosen file, and a button taking
  it away; a file's size checked before it is read; the batch's cover row; Save's words for a picture that
  is not a JPEG or a PNG, in 13 languages; the Audio tab showing `MediaTags.coverIndex`;
  LOCATION-SUPPORT.md; and a live check. **Not measured:** a write on the share, which needs a file there to write, and Music.
- **Checks:** `swift test` passed (6 821). Both linters are clean. The app is untouched, so `xcodebuild
  test` waits for the app pass.

**Slice 10, app pass (2026-12-18).** The Audio tab's cover square takes a picture, Save writes it with the
tags as one undo, and the tab for several songs has a cover row.

- **The square** (`SoundCoverWell`) takes a drop or a paste: the first file, else a PNG's, a JPEG's or a
  TIFF's bytes. It is the tab's first key view, so ⌘V lands on it, and Delete or Edit ▸ Delete takes the
  cover away. Beside it, **Choose Picture…** opens at the song's own folder for a JPEG or a PNG, and
  **Remove Cover** (`SoundCoverEditor`).
- **A picture is checked when it is offered, not at Save** (`SoundCover.taking`, in the core): a file's
  size before its bytes are read, off the main thread, then that it is a JPEG or a PNG. A refusal shows in
  orange under the buttons. TIFF is let in only so that a picture copied as TIFF alone is told why it was
  turned down, since a cover's bytes go in as they are.
- **After Remove, the square shows what Get Info will show**: the next picture by `coverIndex`'s rule,
  else "No cover". Remove after a picture taken into a song with none leaves nothing to save.
- **The tab's picture comes from `MediaTags.coverIndex`**, so the picture shown is the one an edit
  replaces. The app had kept its own copy of the rule.
- **Save** hands the edit to `SoundMetadataSave.save(_:cover:…)`: tags, cover and attributes are one write
  and one undo step, and a cover alone lights Save.
- **Several songs:** the cover row is ticked as a field is, by taking a picture or by Remove, and ticking it
  empty opens Choose, at the first song's folder. Its square says "As each song has it" rather than
  showing the songs' covers, which would mean reading every song's picture, and "Each song’s cover
  removed" after Remove.
- **Changed from the proposal:**
  - **No drop from the other pane.** Get Info is app-modal (`presentAsMovableWindow`), so no drag can
    start in a pane while it is up. From a pane, ⌘C the picture before opening Get Info and ⌘V it into the
    square: a local row's ⌘C carries its file URL. A server row's carries only Dirnex's own payload, which
    the square does not read. Or Choose Picture…, which opens beside the song.
  - **The question before a batch Undo cannot put back does not come sooner.**
    `MetadataBatchJob.canUndo` already counts every song's whole size, cover or not.
- **Tests:** `SoundCoverEditingTests` (7) and `SoundCoverBatchTests` (2) in the app, `SoundCoverTakingTests`
  (3) in the core. `SoundDetailsTextTests.flacTab` now finds the cover in the square. The pictures are
  made with ImageIO.
- **Negative controls:** each of six made the cover suites fail, with 1 to 9 issues: Save leaving the cover
  out, Save not lighting for a cover alone, the batch dropping the cover, Remove after a picked picture
  undoing the pick in a song that had a cover, TIFF not let in, and the square after Remove showing the
  first picture left. In the core, without the size check the 16 MB-and-1-byte file no one may read came
  back unreadable rather than too large.
- **Live, in `build/live-copy`**, on copies of three of the made-up songs:
  - The FLAC's tab drew its PNG in the square, both buttons and the hint, the square focused. Remove Cover
    gave "No cover", dimmed itself and lit Save. The saved FLAC had no picture, the same tags and the same
    decoded audio, and Undo gave back its bytes.
  - Choose Picture… opened at the songs' folder. Choosing in the panel was out of reach (LIVE-VERIFICATION.md),
    so a temporary env-gated line took `front.jpg` through the same `take(.file:)` the panel's answer calls.
  - In Russian, the MP3 with no cover took it: the saved `APIC` held `front.jpg`'s bytes as a front cover,
    the audio decoded the same, and Undo gave back the bytes and the date. The labels and the two-line hint
    fitted.
  - The three songs together, in Russian: the cover row came ticked with the picture, Save gave each song
    `front.jpg` as its cover, and one Undo gave all three back byte for byte.
  - No privacy prompt: the TCC requests in the log fell at the AppleEvents.
- **Not tried:** a drop from another app, and ⌘V in the running app, since computer use refuses Paste.
  **Not probed:** what Safari, Chrome or Preview put on the board when they copy a picture.
- **Checks:** `swift test` passed (6 824). Both linters are clean, and every one of the 1 648 keys is in the
  catalog. The 18 suites the first full run failed in pass beside the cover suites when run alone (147
  tests). **The full app suite did not pass with this pass**: five runs, with 14 to 118 issues each, all in
  waits that gave up, mostly in the Quick View player, Sync, Compare-watch and code-page suites, never in a
  cover suite. At `HEAD` it passed two runs of three, the third failing the same way with 43 issues. With the
  two new suites skipped it passed one run of two. On their own the two take 0.86 s. **Open:** why their
  presence tips the run.

**Slice 11, PNG and TIFF: what there is.**

- **The Image tab reads both** through ImageIO (Slice 3) and shows rows only: the save takes a JPEG's
  first bytes or a HEIF with HEVC brands (`PhotoMetadataWrite.format(of:)`), so `canEdit` refuses them,
  and Slice 8's batch leaves them alone.
- **Slice 3's probe counted 904 PNGs** on this Mac and the share. TIFFs were not counted apart from the
  RAW files, which are TIFFs in shape (NEF, DNG, ARW, CR2) and stay read-only.
- **The core has most of the pieces.** `EXIFBlockEditor` edits a TIFF structure where it lies, keeping
  every entry it leaves alone in its place, and a JPEG's EXIF is no more than that. `XMPPacket` edits XMP,
  and `IPTCRecords` with `PhotoshopResources` edit IPTC.

**Slice 11: where each keeps its metadata, by the specifications.** The probe is to say which places
the files here use, and which ImageIO reads.

- **PNG**, in chunks, each with a CRC to work out again: EXIF in `eXIf`, before the picture's data; XMP
  in an `iTXt` chunk named `XML:com.adobe.xmp`; text in `tEXt`, `zTXt` and `iTXt` (Title, Author,
  Description, Copyright, Creation Time); ImageMagick's "Raw profile" chunks in hex; and `tIME`.
  - **macOS screenshots carry Apple's own `iDOT` chunk**, reported to say where the second half of the
    picture's data starts, so it can decode on two threads. A chunk put between it and the data could
    make that place wrong. The probe is to settle where new chunks go, and what Preview and ImageIO do
    with a stale `iDOT`.
- **TIFF**: IFD0's ImageDescription, Artist, Copyright and DateTime; the EXIF and GPS IFDs; XMP in tag
  700; IPTC in tag 33723; Photoshop's resources in tag 34377. The picture's strips or tiles are found by
  offsets, so nothing before them may move, and new tables go after the end of the file. A TIFF of
  several pages keeps its later pages' IFDs as they are. BigTIFF is refused until probed.

**Slice 11: proposed.**

- **A JPEG's fields** (title, caption, keywords, rating, creator, copyright, date taken with its zone,
  and place), written by the core into every copy the file keeps and read back through ImageIO, which
  only reads, as decided for JPEG and HEIC before Slice 5. Written into the same file, with the old bytes
  in the undo store. Slice 8's batch takes both formats.
- **A PNG with no metadata gets XMP**, as a JPEG does, and EXIF only if ImageIO needs it for a date or a
  place. The probe before Slice 5 found ImageIO reads both from XMP alone in a JPEG with no EXIF.
- **Still read-only:** RAW files, GIF, WebP and AVIF.

**Slice 11: to probe first.**

- The corpus: what wrote the PNGs and TIFFs here (screenshots, exports, scanners), which chunks and tags
  they hold, how many carry `iDOT`, `eXIf` or several pages, and whether any is a BigTIFF.
- Which copy ImageIO reads when a file holds several, as measured for JPEG before Slice 5.
- What ImageIO's own rewrite (`CGImageDestinationCopyImageSource`) does to a PNG and a TIFF, in case it
  keeps what it did not keep for a JPEG.

**Probed 2026-12-19, before Slice 11**, read only, over about 94 000 PNGs (17 702 in the home folder, 862 on
the share, the rest in macOS, its apps and `~/Library`) and 10 724 TIFFs, one of them on the share and the
rest Apple's and Photoshop's interface pictures. Edits were tried on copies.

- **PNG, what the files hold.** 635 of the home folder's have `eXIf` and 432 `iTXt`, nearly all of it XMP.
  ImageMagick's hexadecimal EXIF is in about 110, its IPTC, Photoshop and `APP1` ones in a dozen. Texts are
  mostly Software, then Description, Author, Artist, Title and Creation Time, the last in more than one
  format. 15 in the home folder and 9 751 elsewhere are Xcode's own kind, with `CgBI` before `IHDR`. 5 have
  a C2PA credential.
- **`iDOT` stands right before the picture's data in all 5 596 files that have it**, and counts from its own
  start. So a new chunk goes before it and no number in it changes. ImageIO decoded the same pixels with a
  chunk put between the two, with a stale `iDOT` and with none.
- **What ImageIO reads of a PNG:**
  - Nothing after the picture's data: `eXIf`, XMP or text.
  - EXIF over XMP over the texts, each text filling in what XMP lacks. XMP's dates lose their offset, so a
    date with a zone needs EXIF. ImageMagick's EXIF wins over `eXIf`. Of two copies of a kind it reads the
    first. `Creation Time` and `tIME` it does not read, nor ImageMagick's IPTC, Photoshop and `APP1`.
  - **`Author` is the creator only once the file has XMP too**, so an edit of the caption seemed to add a
    creator. `PhotoDetails` now reads `Author` itself where nothing else names one.
  - **Of several creators in XMP it reads the first alone, unless EXIF names them too.**
- **TIFF** reads as a JPEG does, in both byte orders. Photoshop's digest is in tag 34377 and matches the
  IPTC value's MD5 in 484 of 484 files; 24 older ones store IPTC as LONGs, unswapped, and theirs matches
  the records without the zeros that fill up the last LONG.
- **1 609 TIFFs have several pages**, 2 to 7, and a later page can have its own caption, date and XMP, and
  in 10 a creator or a copyright. None shares a value between pages. No BigTIFF.
- **RAW:** each of 1 264 NEFs and 10 DNGs starts with a TIFF's bytes, and each is told apart by a directory
  of sensor data or a DNG version. No TIFF has either.
- **ImageIO's own rewrite** of a PNG with `eXIf` lost the place and the caption and did not land the date. In a
  TIFF it dropped the date's offset and left the old caption. So the core writes both.

**Slice 11: decided (Oleg, 2026-12-19).**

- **A TIFF of several pages: the same for each page, with a warning that data will be overridden.** Taken to
  mean that the edited fields go into every page, and Save asks first when a later page has a value of its
  own there that the edit would write over.
- **A PNG with a content credential is edited, and the credential is kept as it is**, as a JPEG's is.

**Slice 11, core pass (2026-12-19).** The core edits a PNG's and a TIFF's metadata. The app is untouched:
`PhotoMetadataSave.canEdit` still answers for a JPEG and a HEIC alone, and the new `editableFormat(fileAt:)`
names all four.

- **PNG** (`PNGMetadataFile`, `PNGMetadataWrite`): the EXIF block and the XMP packet are edited as a JPEG's
  are, each chunk replaced where it was and in the form it had, ImageMagick's included. A new one goes
  before the picture's data, `iDOT` and an animation's first `fcTL`. Of the texts, only the ones the file has
  are written; what ImageMagick repeats of a field (`exif:DateTimeOriginal`, `dc:title`) goes when the
  field changes. Several creators go into EXIF as well, for the rule above. Every other chunk is copied byte
  for byte.
- **Refused** (`unsupportedLayout`): EXIF or XMP held twice or after the picture's data, XMP in a plain
  text, and ImageMagick's IPTC, Photoshop or `APP1`. That is 27 of the 37 884 PNGs here that hold any text
  or metadata. A `CgBI` one is not a PNG to anyone but Apple and stays read-only.
- **TIFF** (`TIFFMetadataFile`, `TIFFMetadataWrite`): each page is edited as an EXIF block is, with XMP, IPTC
  and Photoshop's resources as entries of its directory. A directory that grows goes after the end of the
  file and the page before it follows; no strip, tile or maker note moves. What two pages share is left
  until both are edited, then cleared if nothing uses it. A file with a RAW's marks, or not named `.tif` or
  `.tiff`, is read-only.
- **The save reads back every page** (`PhotoDetails.laterPages`, which the reader has to fill): each with the
  edited fields, and its own for the rest. `PhotoDetails.pagesOverwritten(by:)` says how many later pages
  would lose a value of their own, for the warning.
- **Three faults in what Slice 5 shipped**, found on the way and fixed for a JPEG and a HEIC too:
  - An EXIF block whose last directory ends the block with no next pointer **crashed** the save.
  - XMP's `exif:OffsetTimeOriginal`, which macOS writes, kept the old offset, so a new date without a zone
    did not read back and was refused.
  - A creator in `pdf:Author`, where Canva puts it in every PNG it exports, came back after being cleared.
    ImageIO reads `pdf:Title`, `pdf:Subject`, `tiff:Artist`, `tiff:ImageDescription` and `tiff:Copyright` the
    same way, and an edit now follows them all where the packet has them.
- **Held to the corpus on copies, through ImageIO:** five edits each (all the fields, the caption, the date
  with no zone, the place, everything cleared), and the first one then cleared. All 10 724 TIFFs took all of
  them, every page of every file with the same pixels. So did 36 589 PNGs, the one Canva export once
  `pdf:Author` was followed. After that fix 3 904 of the TIFFs and 6 028 of the PNGs were run again, not
  all. libtiff read 40 edited files of two pages without a warning.
- **A 768 MB TIFF** saved in 1.1 s and took 3.1 GB of memory at its peak, four times the file. No limit is
  set short of TIFF's own 4 GB.
- **Tests:** `PhotoPNGWriteTests` (12), `PhotoTIFFWriteTests` (7), `PhotoTIFFFormatTests` (3) and
  `PhotoLaterPagesTests` (4), with six more in the EXIF, XMP and details suites.
- **Negative controls:** each of 14 made the suites fail, a new chunk put after `iDOT`, a page not told where
  the next one went and a digest over the padded records among them.
- **Split:** the XMP half of `PhotoMetadataEdit` moved to a file of its own.
- **Left for the app pass:** `canEdit` answering for all four formats, the batch with it; the app's reader
  filling `laterPages`; the warning before Save, and for the batch; the sentences that say "JPEG or HEIC" or
  "64 KB", in 13 languages; `kCGImagePropertyPNGAuthor` in the app's key test; LOCATION-SUPPORT.md; and a
  live check.
- **Checks:** `swift test` passed (6 856) and both linters are clean. The app suite passed (3 064, with
  `GestureWaitTests`' known issue) on a quiet Mac. Run beside builds it failed in waits that gave up, and one
  of them, in `SyncCompareAgainTests`, then took an element of an empty list and ended the test host: after a
  restart the summary reads "306 tests passed", so read the log for `Restarting` as well.

**Slice 11, app pass (2026-12-19).** Get Info edits a PNG's and a TIFF's words, date and place, for one file
and for several, and asks before an edit replaces what a TIFF's later pages say.

- **`canEdit` answers for all four formats**, so the Image tab's fields, Save, undo and the batch take a PNG
  and a TIFF with no code of their own. The batch's names gain `png`, `tif` and `tiff`.
- **`PhotoRead.details(at:)` fills `laterPages`**, for a TIFF only: the later pictures of any other format are
  an animation's frames, or stand beside the one shown. 200 pages read in 28 ms and 1 000 in 0.44 s.
- **The tab says so first.** A TIFF of several pages has a line above its fields: "This file has 3 pages. The
  fields show the first, and a change goes into every page."
- **The question** (`PhotoPagesQuestion`): "Change every page of “scan.tif”?", with how many later pages have
  values of their own in the changed fields. The buttons are Change Every Page and Cancel, which writes
  nothing and leaves the edit in the tab. The batch asks it once for all the photos, before its question
  about an undo that will not fit and before the job is queued.
- **Changed from the core pass: a page that agrees with the first is not counted.** `pagesOverwritten(by:)`
  counted every later page with a value in a changed field. After one save every page holds the same, so each
  later edit would have warned again about nothing anyone could lose.
- **Four sentences widened** to the four formats, and six keys added, in all 14 languages.
- **Tests:** `PhotoPagesEditingTests` (5) in the app, answering the real sheet on a window never shown, and
  `PhotoMetadataEditingTests`' HEIC test now runs for a PNG and a TIFF too, undone byte for byte.
  `kCGImagePropertyPNGAuthor` is in the key test.
- **Negative controls:** each of nine made the suites fail, with 1 to 12 issues: later pages not read, frames
  counted as pages, no question for one file, none for the batch, Cancel saving anyway, no note, PNG left out
  of the batch, agreeing pages counted, and the core's gate closed.
- **Live, in `build/live-copy`**, on a made-up PNG and two TIFFs, one of three pages:
  - The PNG took a title, a caption and a creator, and ImageIO read them back. Undo gave back its bytes, and
    Redo the words.
  - The three-page TIFF showed the line. A new caption raised the question for the one page with its own.
    Cancel left the file as it was. Change Every Page put the caption into all three, and the second page
    kept its own date. Undo gave back the bytes.
  - The three files together, ten days later: the question named one photo, every page of both TIFFs then
    held the moved date, the PNG with no date kept none, and one Undo gave all three back byte for byte.
  - In Russian, both questions and the line fitted.
- **Not tried:** Escape on the question by hand (the Escape check covers the call), the other languages on
  screen, and a file on a share or in a cloud folder.
- **Checks:** `swift test` passed (6 856), and the app suite (3 069, with `GestureWaitTests`' known issue) in
  one run on a quiet Mac. Both linters are clean, and every one of the 1 654 keys is in the catalog.

**Slice 12, Metadata in Quick View (2026-12-19).** Asked the same day (Oleg): tabs in Quick View for a film, a
song, a photo or a PDF, as a Markdown file has "1 Source · 2 Page", the second showing its metadata read-only,
with an Edit link that opens Get Info on its Video, Audio, Image or PDF tab. App only: the reads are Slices 1
to 3 and 9's, so there was no core pass.

- **A sixth dual-style family** (`QuickViewDualStyleKind.details`), for every name Get Info gives a fifth tab
  (`FileDetailsKind`, now the one answer for both). `1` is the file as Quick View drew it before, and `2` its
  metadata. The header calls them "1 Media · 2 Metadata", and a PDF's first "Document", RTF's word for its
  drawn style.
- **One remembered choice for the four kinds**, Media by default (`Dirnex.pref.quickViewDetailsStyle`): the
  question is the same for each, the file or what it says of itself.
- **Get Info's reads and Get Info's words** (`QuickViewDetailsRead`, `QuickViewDetailsText`), off the main
  thread. The captions and values come from `FilmDetailsText`, `SoundDetailsText`, `PhotoDetailsText` and
  `PDFDetailsText`, and Get Info's own rows now use the two helpers the film's gained. A film's track is a row
  of its own, under its kind.
- **One read-only text view rather than Get Info's fields** (`QuickViewDetailsView`). It reflows from a pane's
  width to a screen's, a long value wraps, and a drag selects across rows for ⌘C. A song's cover sits above
  its tags. The details of the file before stay up while the next is read, and give way to "Reading…" only
  after 250 ms.
- **The link** reads "Edit…" where Get Info changes the file, and "Get Info" where it only shows it: a PDF,
  an AVI or ASF, a RAW picture, Matroska sound and WMA. It opens Get Info on the cursor's file, on its fifth
  tab (`AttributesController.opensOnDetailsTab`). A server's file, an archive's member and a link get the tab
  and no link: Quick View reads them from a copy or through the link, where Get Info would describe the row.
  A cloud placeholder gets no Metadata tab, since reading it downloads it.
- **Read again when the file changes.** The tab keeps the file's size and modification time
  (`ArchiveUndoWitness`), so after a Save in Get Info the pane's refresh shows the new values.
- **Found on the way: Media on a film would have drawn its bytes as text.** The text backend took any file
  that offers both styles, which a film now does. It takes those whose first style is a source (`hasSource`).
- **The header**: a film's playback readout moves after "1 Media · 2 Metadata" rather than under it.
- **View ▸ View Source and View Rendered Page keep their titles** and switch these tabs too. The command
  palette finds them by "media", "video", "metadata", "exif", "tags" and "details".
- **Two keys added**, "Media" and "Metadata", in all 14 languages. "Edit…" and "Document" serve a second
  site each, and their comments say so.
- **Tests:** `QuickViewDetailsTests` (7) and `QuickViewDetailsLinkTests` (6): which names offer the tabs, the
  shared choice and the labels, what reaches the screen for a PDF, a FLAC with its cover, an MP4 and a PNG, a
  re-read after the PNG changes and none before, a damaged PDF, the link's words and its click, which rows the
  pane offers it for, Get Info's opening tab, and the header. `QuickViewMarkdownPreviewTests` had pinned a
  JPEG as offering one style, and now pins a zip.
- **Negative controls:** each of four made exactly its test fail: the old text-backend rule, the re-read
  turned off, the readout left at the edge, and Get Info left on General.
- **Live, in `build/live-copy`**, on made-up files: a JPEG with a camera, a place and words, a FLAC, a PDF,
  an MKV and an MP4 from FFmpeg, and the JPEG in a zip.
  - Each showed its metadata with its link, "Get Info" for the PDF. Edit… opened Get Info on the Image
    tab, and on the Video tab from the full-window surface. A changed title saved, and Quick View showed it
    without the cursor moving.
  - The JPEG inside the zip showed its metadata with no link.
  - With the player up, the readout sat after "1 Media · 2 Metadata".
- **Not tried:** a server's file, a Photos original, a cloud placeholder, the full-screen surface, the `1`
  and `2` keys by hand, and any language but English on screen.
- **Checks:** `swift test` passed (6 856), and the app suite (2 971 passed, 109 live suites skipped, with
  `GestureWaitTests`' known issue) once `QuickViewMarkdownPreviewTests` was updated; that suite then passed
  alone. Both linters are clean, and every one of the 1 656 keys is in the catalog.

**Slice 13, GoPro RAW: what there is.** Asked 2026-12-19 (Oleg): a metadata preview for GPR files. Quick View
has drawn a GPR since 2026-09-20, through the bundled `gpr_tools` (HISTORY.md, that day), but nothing shows
what the file says of itself:

- **Get Info's Image tab goes by the names ImageIO lists** (`AttributesController.photoExtensions`), and
  `.gpr` is not one of them: macOS gives it a dynamic type that conforms to nothing (NOTES.md ▸ gpr_tools).
  So `FileDetailsKind.of` answers `nil`, and a GPR gets no Image tab and no "2 Metadata".
- **A metadata card was one of the four answers offered on 2026-09-20**, set aside then for the decoder.
  Slice 3's reader makes it a small slice now.

**Probed 2026-12-19**, read only, through ImageIO and the core's `PhotoDetails`, on the two HERO7 GPRs on this
Mac, their sibling JPEGs, a DNG and an ARW:

- **ImageIO reads a GPR's metadata whole, though it decodes none of its pixels.** Opened by its bytes, the
  file is `com.adobe.raw-image` with one picture, and the core's reader gives the camera, exposure, ISO, focal
  length with its 35 mm equivalent, date taken, firmware as the application, and caption. Every field both
  files have matches the sibling JPEG, except the caption (below).
- **Only the size is missing.** There is no `PixelWidth` or `PixelHeight`, and no colour model, depth or
  profile, since ImageIO never decodes the picture. `{DNG}` carries `DefaultCropSize`, 4000 × 3000, the
  JPEG's size. The DNG and the ARW have `PixelWidth`, so among the RAWs here this is GPR's alone.
- **The caption is the camera's own path to the file**, `C:\DCIM\100GOPRO\GOPRnnnn.GPR`, in both
  `ImageDescription` and IPTC. The sibling JPEG's is `DCIM\100GOPRO\GOPRnnnn.JPG`, which the Image tab
  already shows as its caption.
- **No place in either file.** Neither the GPRs nor their JPEGs carry GPS, so Show in Maps on a GPR will not be
  seen here. `{GPS}` is read by the same code as any photo's.
- **A half-copied GPR is safe to read in the app's own process.** ImageIO is not `dng_sdk`, which aborts on
  one (NOTES.md ▸ gpr_tools). Copies cut at 64 KB or less gave no details, copies cut at 1 MB or at half
  gave all of them, since the directory comes before the picture's data, and none crashed.
- **A read takes about 77 ms** in a fresh process, ImageIO's start included.
- **It stays read-only.** `PhotoMetadataSave.canEdit` answers no for a GPR, as for every RAW, so Quick View's
  link reads "Get Info", as for any RAW picture.

**Slice 13: proposed.**

- **Core:** `PhotoDetails` takes the size from `{DNG}`'s `DefaultCropSize` when the picture has no
  `PixelWidth` and `PixelHeight`, and the orientation turns it as before. The Colour row stays off rather
  than inferred from `WhiteLevel`. Tested on dictionaries made by hand: the crop size alone, both sizes (the
  pixel size wins), and a crop size that is short or zero (no size).
- **App:** `FileDetailsKind` answers `.photo` for a GoPro RAW by its name *and* its first four bytes, the
  rule Quick View's routing already keeps (`GoProRAW.namesGoProRAW`, `hasContainerHeader`), since `.gpr` is
  not GoPro's alone. A Gerber file then gets neither an Image tab nor "2 Metadata". The header check moves out
  of `QuickViewPreviewView.isGoProRAW` to where Get Info and Quick View both call it. The Metadata tab reads
  the GPR itself, not the DNG the converter makes.
- **The caption is shown as the camera wrote it**, as the JPEG's is today: decided by Oleg after the core
  pass (below).
- **LOCATION-SUPPORT.md:** <sup>abb</sup> names GoPro's `.GPR`.
- **Tests:** the size rule in the core; in the app, the routing on made-up files (a TIFF header named
  `.gpr`, a text file named `.gpr`), and a read of a real GPR where the RAW suite's file is on this Mac,
  skipped elsewhere, as `QuickViewGoProRAWTests` does.
- **Live**, in `build/live-copy`, on a GPR copied into a git-ignored `build/` folder: the Image tab, Quick
  View's two tabs and the "Get Info" link.

**Slice 13, core pass (2026-12-19).** The core gives a GoPro RAW its size and says which files are GoPro RAWs.
The app is untouched.

- **The size from the DNG's crop** (`PhotoDetails.cropSize`). Where ImageIO gives no `PixelWidth` or no
  `PixelHeight`, both come from `{DNG}`'s `DefaultCropSize`, two whole numbers above zero, and the
  orientation turns them as before. A pixel size that is all there wins, so a width never comes from one place
  and a height from the other. `ImageIOKey` gains `dng` and `defaultCropSize`, and the app pass adds both to
  the app test that holds the spellings to ImageIO's constants.
- **Which file is a GoPro RAW** (`GoProRAW.isGoProRAW(fileAt:)`): named `.gpr`, a regular file, and opening
  with a TIFF header. It reads four bytes, so turning a cloud placeholder away stays the caller's job. It
  checks the file's type before opening it, since opening a named pipe waits for a writer. The app pass points
  Quick View's `isGoProRAW` and `FileDetailsKind` at it.
- **Tests:** `PhotoDetailsGoProRAWTests` (6), on a dictionary shaped as the HERO7 files gave: size, camera,
  exposure and date with no colour; the crop turned by the orientation; a pixel size winning, and half of one
  giving way; nine bad crop sizes; text and whole fractions; no size anywhere. `GoProRAWTests` (+3): a GPR on
  disk, in either case and through a link; a Gerber file, a TIFF named otherwise, a short, an empty and a
  missing file, and a folder; and a named pipe.
- **The pipe test failed once in the full suite with the check in place.** Asked on a global queue, the
  question waited 10 s for a thread, past the test's 2 s bound. It now runs on a thread of its own, with 5 s
  counted from when that thread starts, and a failure opens the pipe for writing until the read lets go, so
  it ends rather than hangs the run.
- **Negative controls:** each of three made exactly its own tests fail: the fallback taken out (the four
  size tests), the file-type check taken out (the pipe test, after its 5 s, with no hang), and the header
  check answering yes (the narrowness test, on the Gerber, short and empty files).
- **Found on the way: Slice 3's caption rule does not hold.** Slice 3 decided that the TIFF's
  `ImageDescription` is not read as a caption, since the ones on this Mac were a GoPro's file names, and the
  reader does not read it. But ImageIO folds `ImageDescription` into `{IPTC}`'s `Caption/Abstract`, as Slice
  5 found when EXIF's copy won over XMP's, so a GoPro JPEG's caption reads `DCIM\100GOPRO\GOPRnnnn.JPG` today,
  and a GPR's would read its own path. The proposal above to show it as written came before this was seen.
- **Checks:** `swift test` passed twice (6 865), and both linters are clean.

**Decided (Oleg), 2026-12-19, after Slice 13's core pass:** a camera's path to the file is shown as the
caption, as it is written, for a GPR and a JPEG alike. This replaces Slice 3's rule that a GoPro's file name
is not read as one, which ImageIO had never let hold. Nothing changes in the code but the reader's comment.

**Slice 13, app pass (2026-12-19).** Get Info gives a GoPro RAW its Image tab, and Quick View its "1 Media ·
2 Metadata", read-only, with the "Get Info" link.

- **One question for both** (`FileDetailsKind.of(fileAt:)`). `of(fileNamed:)` now names a `.gpr` a picture,
  as it might be, and `of(fileAt:)` reads a `.gpr`'s first four bytes through the core's
  `GoProRAW.isGoProRAW(fileAt:)`. No other file is read. Get Info's tab, the pane's link and Quick View's
  styles all ask `of(fileAt:)`. Quick View asks the name first and the bytes only once a cloud placeholder
  is turned away, so no download starts when the cursor passes over a placeholder's row.
- **Quick View's own GoPro check** (`QuickViewPreviewView.isGoProRAW`) keeps its placeholder rule and asks
  the core for the rest, so a named pipe called `.gpr` no longer hangs the preview.
- **LOCATION-SUPPORT.md:** <sup>abb</sup> names the GoPro RAW and the Gerber file.
- **Tests:** `GoProRAWDetailsTests` (4): which `.gpr` files are pictures, on made-up files (a GoPro head in
  either case, a Gerber file, an empty file, a folder); Get Info's five tabs against four; the pane's link;
  and the real HERO7 file where the RAW suite's is on this Mac, read in both tabs, with its size, camera
  and exposure, read-only. `PhotoDetailsTextTests` holds the two new `ImageIOKey` spellings to ImageIO's
  constants.
- **The first run of the real file's test failed on its own literal.** It looked for "f/2.8", and the
  test host follows the developer's language, which writes "f/2,8". It now takes the words from the tab's
  own formatter.
- **Negative controls:** each of two made exactly its tests fail: `.gpr` taken out of the name rule
  (every test of the four, the real file's included), and the byte check taken out (the Gerber, empty-file
  and folder cases, Get Info's four tabs and the link).
- **Live, in `build/live-copy`**, on the HERO7 file and a Gerber text file copied into a git-ignored
  folder, with the cloud rows held back by a temporary env-gated line, since removed:
  - Get Info on the GPR had five tabs. Image showed the caption as written, the date taken, the camera, the
    exposure, the focal length with its equivalent, 4000 × 3000 · 12.0 MP and the firmware, with no field
    to edit.
  - Quick View showed "1 Media · 2 Metadata": Metadata gave the same rows under a "Get Info" link, and
    Media the photograph through the decoder.
  - The Gerber file showed as text in Quick View, with no styles, and Get Info gave it four tabs.
  - No permission prompt in the log. The copy's launch emptied the archive-undo store and the remote
    preview cache, as LIVE-VERIFICATION.md warns, and both were put back from copies made first. The
    copy's domain was deleted, and the shared domain was unchanged by content.
- **Not tried:** a GPR with a place (neither file has one), a cloud placeholder named `.gpr`, a GPR on a
  share, and any language but English on screen.
- **Checks:** both linters are clean, and the app suite passed (3 086, with `GestureWaitTests`' known
  issue). The core is unchanged since its pass.

**Slice 14, other tags that can be edited.** Asked 2026-12-19 (Oleg), about an MP3 whose Audio tab listed a
site's `WWW` and `ENCODEDBY`: change them, add new ones and take them away, in other formats too where it is
possible. Slice 6's fields left "every other tag" as it was, in a read-only table.

**Probed 2026-12-19**, on that song and on copies of the suite's fixtures:

- **The two rows are a `WXXX` with no description and a `TENC`**, in a 2.3 tag with 4 KiB of padding. So a row
  is not always a `TXXX`, and a changed one has to stay the frame it was.
- **1 229 songs on the NAS share and this Mac** (1 157 FLAC, 72 MP3 and no M4A) list 390 other tags: ISRC, BPM,
  a barcode, lyrics. Every one can be edited, none is flagged as it stands, and none reads as changed
  untouched. An M4A was only tried as fixtures.
- **The sound's hash is the same before and after** an edit of every kind in all three formats, and `ffprobe`
  lists the tags as written.

**Decided:** FLAC, MP3 and M4A, everything whose tags Dirnex already writes. A Matroska or WMA song, a film,
and the Audio tab for several songs keep what they had.

**Slice 14, core pass (2026-12-19).**

- **The table's model** (`SoundOtherTags`): rows with the tag each one came from, what is wrong with one
  (`problem(at:)`) and whether there is anything to save. An emptied value takes its tag away, as an emptied
  field does. A row as the file has it stands whatever its name, so an odd one blocks no other change.
- **A tag goes where its name has a place** (`BPM` in `TBPM` and `tmpo`), otherwise in a `TXXX`, an M4A's
  freeform item or a FLAC comment under the name as typed. A changed one stays the entry it was: a comment
  keeps its language, `tmpo` its two bytes. A value the place cannot hold, 120.5 for `tmpo` or an address
  outside Latin-1 for a link frame, goes in the free one rather than being rounded or refused.
- **Names a song cannot take**: one the tab shows as a field; in an MP3 or M4A one another row has; in a FLAC
  one outside ASCII or with "=". A FLAC may repeat a name, since Vorbis comments do.
- **It joins the one save** (`SoundMetadataSave.save(…, other:)`), so fields, cover and other tags are one
  write, one read-back and one undo. The read-back refuses a list other than the one planned.

**Slice 14, app pass (2026-12-19).** The table under Other tags is edited in place (`SoundOtherTagsEditor`),
with + and − under it, and it shows for an editable song with no other tags too.

- **Keys**: Tab goes from a name to its value, to the next tag and then to +. Space edits the selected tag and
  Delete takes the selected ones away. In a cell, Return ends the edit and Escape puts the cell back; on the
  table they are Save's and Cancel's, as elsewhere in Get Info.
- **A value of several lines**, such as lyrics, is edited in a box under the table. ⌥Return or a pasted line
  break in a cell moves the edit there.
- **What is wrong is said beside + and −**, not under them, where the pane's fold hid it. Save is off
  meanwhile.
- **The pane no longer slides sideways** (`UprightClipView`): editing a cell had moved all of it 4 pt left.
- **Strings**: 7, in the 14 languages.
- **LOCATION-SUPPORT.md:** <sup>abe</sup>.
- **Live, with real clicks and keys in a clone of the CI VM** (macOS 26.6.2, scroll bars always shown):
  - An MP3, a FLAC and an M4A had tags changed, added and removed, with a name refused on the way, and were
    saved. `ffprobe` read the new tags back, and ⌘Z gave each file its old bytes (`cmp`).
  - In German the notes fit, the longest on two lines.
  - Five faults came out there that the tests had passed over: the first click went into a cell with no tag
    selected, Return in a cell also pressed Save, Escape kept what was typed, the note sat below the fold, and
    the box came up half hidden. All are fixed. For the first, the rule has a test but the click itself only
    the live comparison, with and without the fix in one build: a test's table never shows the fault.
- **Not tried:** VoiceOver, a song on a share saved from the app, and any language but English and German.
- **Negative controls**, in the app: the press rule, Escape, Return in a cell, the layout before the box takes
  the focus, and the save without the tags each made their own test fail. In the core: the rule for `gnre`.
- **Checks:** both linters are clean, and the core suite passed (6 890). The app suite passed (3 103, with
  `GestureWaitTests`' known issue) one test at a time, as CI runs it. In parallel it passed once in four runs,
  and the commit before this slice passed none of four (below). The live suites did not run, since no server
  was up.

**Every slice of M46 has landed.** Show in Maps remains open for Quick View's Metadata tab.
Get Info's Image tab already has it.

**Parallel app tests (2026-12-20).** The commit before Slice 14 failed four parallel runs out of four.
Many tests shared the main actor and ran out of time waiting for results. The shared scheme now runs
up to eight test cases at once. CI still runs one at a time. The wait times are unchanged.
`settleUntil` now reports the caller and throws on timeout. The transfer and sync tests also check
the job or rows before using them. The timeout test failed with the old helper and passed with the fix.

Two full runs passed in 140 s each (2 993 passed, 109 skipped). With local SFTP, FTP and WebDAV
servers up, 3 076 passed and 26 skipped in 143 s. Each run had one expected timeout in
`GestureWaitTests`, no host restart and no change to saved preferences. All 6 890 core tests and
both linters passed.

**Third dead-code sweep (2026-12-20).** `periphery` 3.7.4 on a clean index, each result read in
place, under the rule of the October sweep (HISTORY.md, 2026-10-21): code only its own test used
goes with the test's lines, and a test that used it as a one-line tool asks the API underneath.
Nothing the app does changed.

- **App:** `isCountingDown`, `isSettled` on the drag's transfer outcome, `isNestedArchive`,
  `TrashOriginStore.origin(of:finderRecord:)`, `offersBothStyles`, a second `RowIconLoader.image(for:…)`,
  two parameters nothing read and an unused import.
- **Core:** `TextComparison`'s and `TextMerge`'s moving between changes and conflicts (the windows do
  that themselves), `WebDAVResponseError` `isLocked`/`isCredentialFailure`, `WebDAVSession.with(maxTime:)`,
  `MatroskaMetadataSave.plan(_:fileAt:)`, `ComparedText.read(contentsOf:)`, `EBMLNode`'s lengths, the MPEG-4
  decoder's `bidirectionalVectors` buffer, about twenty small conveniences and seven parameters nothing
  read. `EditedByteSource` and `UndoRecord.newFolder(at:)` moved to the core's test support.
- **Catalog:** 15 strings no source asks for any more, in all their languages. A key counts as unused
  when no `.stringsdata` of a clean build holds it and no source spells it or the identifier it is built from.
- **The build put four back.** `BugReportProblem.field`, `ChecksumDigests.algorithms`, the state
  diagram's `Edge.start` and `RemotePreviewAllowance.isEmpty` looked unused, and their tests check
  something real through them.
- **Checks:** a second scan found nothing newly unused. Core 6 889 tests (one fewer, for the removed
  `isCredentialFailure`), app 3 103 with `GestureWaitTests`' known issue, both linters clean, saved
  preferences unchanged. With the local SFTP, FTP, WebDAV and NTLM servers up, 3 076 ran and passed.
  The 26 skipped need a real S3 account or an SFTP password sign-in. Nextcloud and Kerberos did not run,
  since Docker was not running.

### Still open

Everything through M45 is shipped, and the record of it — the milestone checklists, the dated
passes that landed outside a milestone of their own, and the reasoning behind every decision — is in
**[docs/HISTORY.md](docs/HISTORY.md)**, which also tells how everything else on this list came off
it (HISTORY.md ▸ the follow-on log). M36–M40 took up the items in the table's *undone* column that
were left by choice; what is still open, rather than merely imaginable, is the list below. The column
itself stays as each milestone's record.

- **The thumbnail grid, brief view and the `PaneSurface` extraction** — M15's cut, and one unit
  rather than three items, argued in HISTORY.md §M15. Any future grid inherits two constraints from
  it: skip `FileEntry.isDataless` rows, and move sort off the column header first. The list's own
  rows have drawn a picture of an image, a movie or a PDF since 2026-11-11 (View ▸ Show Icon
  Previews, HISTORY.md after §M38), and a grid would take its thumbnails from the same `RowIcon`
  rule and `RowIconLoader`. M39 left its thumbnail filmstrip here too, since a filmstrip is a second
  file list.

## 5. Cross-cutting: testing strategy

What each pass *found* lives in [docs/HISTORY.md](docs/HISTORY.md) ▸ *the follow-on log*; the six
dated notes that used to sit here moved there on 2026-09-10, the way §4's did on 2026-08-23. The
plan keeps the strategy, which is a rule that outlives any one pass.

| Layer | Approach |
|---|---|
| DirnexCore | Unit tests against generated fixtures; every operation tested for: success, cancel mid-flight, permission denied, disk full, source mutated during op |
| VFS backends | One shared conformance test suite run against every backend (Local, Archive, SFTP-against-docker, FTP/FTPS against an injected fake transport fed real captured bytes) |
| Undo journal | Property tests: op + undo == original tree (compare via content hash) |
| Panels/keyboard | XCUITest smoke for the keyboard core; snapshot tests for panel rendering states |
| Performance | XCTest metrics gated in CI: 100k-dir list < 150 ms, filter keystroke < 16 ms, memory ceiling on huge dirs |
| App test host | The host is the app, so its `UserDefaults.standard` is the user's own `app.dirnex.Dirnex`: it installs no app delegate, and a store a test writes takes a scratch domain. CI exports the domain before and after the run and fails on any change by content (`scripts/check_defaults_unchanged.py`) |

## 6. Risks

| Risk | Mitigation |
|---|---|
| SwiftUI temptation for panels degrades perf later | Decision locked in §2; perf budgets in CI make regressions loud |
| Undo journal correctness (the scariest feature) | Property tests from M2 day one; non-reversible ops explicitly marked in UI, never silently dropped |
| FSEvents refresh fighting the cursor/selection | DirectoryModel diffs snapshots and reapplies cursor by identity, not row index; test with high-churn fixture |
| Archive writes corrupting user data | Always rewrite to temp + atomic swap; never in-place |
| M19: a forgotten passphrase is **unrecoverable**, and it is the only feature in Dirnex whose failure is silent, total and permanent — no undo journal, no Trash, no support call | The confirmation wording matters more than any code here, so it is a milestone deliverable rather than a detail: the create sheet says plainly that a lost passphrase means lost data, and both the pack sheet and the vault sheet require the passphrase **twice** before a byte is written (`passphrasesDoNotMatch` is a named error, not an assertion). Dirnex never deletes the originals after encrypting them — it creates and populates, and the user removes, because "encrypt these files" naively implemented is create → copy → delete, and that delete puts **plaintext in the Trash**. Spotlight's index, Quick View's caches and the thumbnail store are the same family of leak and are a stated Slice 2 decision rather than silence. **Held, and the derived-data clause was closed by fixing rather than by stating (2026-08-09).** The wording shipped in both sheets as a `static let` whose doc comment names this row as its reason (`VaultCreateAccessory.passphraseNote`, `PackAccessory.encryptionNote`), `passphrasesDoNotMatch` is a named case in both error enums checked before a byte is written, and nothing is ever deleted after encrypting. The three leaks this row *named* were then measured and **none of them is real**: a disk-image volume is not Spotlight-indexed at all (controls: the boot volume is, and an unencrypted image is not either, so it is the image and not the encryption), and a real `QLThumbnailGenerator` request cached nothing anywhere. What was real was Dirnex's own — the frecency index records every local directory and `PersistedTab` carries the cursor's and marks' file names, both surviving the lock — so `VaultPrivacy` (core) and `VaultMounts` (app) now keep vault paths out of **implicit** memory, while an explicitly saved workspace or favorite keeps working. Verified live with a control token that had to appear. HISTORY.md §M19 ▸ Follow-up |
| M19: linking libarchive is an exception to §2, and exceptions spread | It is confined by construction, not by discipline: `CArchiveShim` declares only the ~30 symbols the encrypted path calls, so reaching for anything else is a visible edit to a header whose doc comment argues the whole exception. The tell that the boundary is going is a `bsdtar` call site being replaced with a libarchive one for a reason *other* than a passphrase — performance, or progress, or tidiness. Those are real benefits (all three measured) and none of them is this exception's justification. **Held through the milestone**: the header carries 38 prototypes and no constants, every `bsdtar` call site that existed still exists, and the one new *queued* path (`PackJob` / `PackRunner`) is encryption-only by its own doc comment — the queue is where encrypting happens, not where packing moved to. The place to watch next is that boundary from the other side: an unencrypted `.none` job is legal and runs through the same writer, kept so the two cannot drift, and it would be the cheapest way for "ordinary packing" to arrive on this path without anyone deciding to move it |
| Full Disk Access friction kills onboarding | Dedicated flow in M7; app degrades gracefully (browse home dir) before grant |
| Scope creep before the feel is right | M1 exit criteria are the gate; nothing from M3+ starts until M1 feels great |
| A system-CLI quirk changes under us (M13's TLS-1.2 pin for FTPS is a workaround for `curl` 8.7.1, not a property of the protocol) | The flag lives in a pure, tested `FTPProcessArguments` with the reason in its doc comment, so it is one place to re-measure — and a listing that comes back empty is the *symptom*, so an FTPS smoke test asserts non-empty rather than merely "no error" |
| M17's highlighter grows into a parser by accretion — one heredoc, one regex literal, one interpolation at a time, each individually reasonable | The scanner's boundary is written into the milestone as a list of *decisions*, and each one carries a comment at the place in the grammar where it would have been handled. The tell that the boundary is being crossed is a grammar gaining a **state stack**: a single pass with one lookahead is the whole design, and anything needing to remember where it has been is a parser, which is a compiler's job and not a preview's. The affordable escape hatch is that highlighting only ever *adds* foreground color to a document that already renders correctly — so a construct the scanner gets wrong is a wrong color, never a wrong character, and the honest fix for a hard one is to stop coloring it. **Held through the milestone, and the escape hatch was used**: `prefix` and `postfix` came out of the Swift keyword set rather than gaining a rule, because both are contextual and `prefix` is one of the language's most common method names (HISTORY.md §M17 ▸ Slice 1). No grammar gained a state stack; the closest anything came is one `Bool` inside `SyntaxMarkupScanner.scanAttributes`, which is a lookbehind of one token and is argued at the site. **M39 Slice 9 came closer, still with no stack**: the Markdown scanner keeps three values between lines (the open paragraph, the latest list item's content column, a code block's indent), and a `markdown` fence's recursion, which the closing rule no longer bounds, is bounded by a count |
| M18's Markdown renderer chases CommonMark, and its mermaid subset chases mermaid — both indefinitely, one individually reasonable case at a time. The renderer has it worse than M17's scanner, because a wrong answer here is a wrong *document* rather than a wrong color | Two different mitigations, because the two halves fail differently. For **markdown**, the target is named as a corpus rather than as a spec — this repo's own files, plus whatever real `.md` the next bug report arrives with — and the escape hatch is that an unreadable construct falls back to its literal text, so the worst outcome is a paragraph that looks like its source. For **mermaid** the boundary is a *list of diagram types*, and crossing it is loud by construction: an unsupported type renders its fence with a note naming it, so the pressure to add one shows up as a user asking rather than as a silently wrong drawing. The tell that the mermaid half is going wrong is the layout gaining knobs — mermaid has a config surface of its own, and reproducing it is how a subset becomes a port. **Held through the milestone, and both escape hatches were used**: the markdown half is pinned by a corpus suite over this repo's own `PLAN.md`, `README.md`, `NOTES.md` and `HISTORY.md` rather than against the spec's test cases, and the mermaid half reports by name — not only an unsupported diagram *type* but an unsupported construct inside a supported one (`subgraph`, `loop`, `alt`, `style`), which is more than the milestone asked for and in the same direction. The one thing that did arrive is the knob the risk names: a `diagramScale` and a shared `labelSize` (HISTORY.md §M18 Slice 4), both of them constants the *app* sets once rather than a config surface read out of the diagram's own source, which is the line worth keeping. **Held again through M39 (closed 2026-11-15)**: four diagram types arrived and no config surface with them, since front matter's `config`, the today marker's style, `classDef`, `style` and `click` are skipped or named in the caption; and every Markdown addition was scored against a corpus of real files, with GitHub's own renderer read where its rules are written nowhere |
| M23's private pasteboard type becomes a *second* definition of what a transfer is — its own idea of what may land where, drifting from the one F5 already enforces | The payload carries **locations, not policy**: every read ends in the same `submitTransfer` → `FileOperation` → `CopyEngine` path F5/F6 use, under the same conflict prompter, and the admission rules it does own (no-op, recursion) are the ones that were *already* duplicated by hand in two places and got the backend wrong in both. The tell that the boundary is going is a paste or a drop growing a branch that F5 does not have — a second conflict policy, a second "can this land here" gate, a second refusal message. The gate is `acceptsUploads`, which `beginTransfer` already reads, and it must stay the one spelling. **Held through the milestone, and the pressure was real in both directions.** The gate widened once, to `receivesFiles`, and it widened *for F5 as well* rather than beside it — an S3 account pane says `.write` while a file has nowhere to go in it. Three admission rules moved **out** of the gestures into the tested `TransferAdmission` rather than being restated (recursion, volumes, and Slice 5's copy-only), each because it already had two hand-written spellings or was about to; and Slice 5 pulled the *extraction* out of F5 (`extractArchiveSources`) instead of teaching ⌘V a second way out of an archive, which is the same fork this file records for `editRoute(for:)`. The one refusal the paste path owns that F5 does not is dropping an archive member from a **move**, and it is the same rule `moveToOtherPane` enforces by returning — stated once, in the core, and read by both (HISTORY.md §M23 ▸ What the risk row asked) |
| The tree becomes a *second* pane implementation by accretion — a refresh path, a mark gesture or a sort that quietly forks from the flat one | The tree is a flat projection over the same `NSTableView` and the same index space, not a parallel surface (HISTORY.md §M15 Slice 4); anything that forks is a signal the projection is wrong, not that the tree needs its own copy. Both fork points were answered in the slice — `SizeVisualization`'s per-directory assumption (the bars were withdrawn in tree mode at M15 close, then re-scoped *per parent directory* rather than forked — `SizeVisualization(tree:)` groups each row against its own level, so the projection stays one definition of "share of this folder") and the `installSortedModel` → `reloadEverything` → `syncCursorToTable` tail. It arrived once already, as the *second index space*: six `panel.model[row]` sites that crashed on the first click below the root's last entry, now routed through `displayedIndex(ofID:)` — NOTES.md ▸ AppKit |
| M24 turns "fetch it first" into a download nobody asked for. Seven gestures gain the right to pull bytes over a network, and each one is a keystroke that used to be free | The rule is stated once and belongs to the **gesture**, never to the engine: `ByteComparator` refuses an evicted cloud placeholder rather than reading through it, and every engine reached here keeps that posture — it sees only files already on this disk, and the gesture is what fetches and what reports. The tell that the boundary is going is an *engine* learning to materialize, or a second threshold table appearing beside `RemoteFetchPolicy`'s. What makes it enforceable rather than a wish is that the size decision is already a named table keyed by `RemoteFetchPurpose`, so a new gesture is a row in it — and a purpose whose `isAutomatic` is true may never raise a dialog, which is the fork M21 Slice 10 settled and the bug a user reported when it was got wrong. **Held (closed 2026-08-28).** No engine learned to materialize: `ByteComparator` still refuses an evicted placeholder, every fetch runs through the one `MaterializationPlan` the gesture builds, and `RemoteFetchPurpose` grew **rows** — `handOff`, `compare`, `syncContents`, `checksum`, `userScript`, `pack` — rather than the second threshold table the row names as the tell. The unbounded case is refused rather than weighed: a folder that is not already here is turned away by name in each hand-off, because it stands for an unknown number of requests |
| M25 writes attributes to a server through verbs that vary per account, and reports success it did not have. `sftp`'s `-p`, `chmod`, `copy` and the `readlink` behind a symlink target are each present on some accounts and absent on others — `ForceCommand internal-sftp` alone removes the exec channel | Degrade **per connection at run time**, the shape M22's search walk already proved: the account is asked once, the answer is remembered for that connection, and what cannot be carried is *not* carried rather than approximated. The failure to design against is the quiet one — writing an empty symlink because no target could be read, or reporting a preserved mode that was silently dropped — so the milestone opens with probes against a real `sshd` rather than with a man page, and a capability that cannot be established leaves the old behaviour standing. The corollary is that this milestone owes docs/NOTES.md a **correction** rather than only an entry: "neither remote protocol has a copy verb" is written down twice, and `sftp copy` exists. **Held (closed 2026-08-29).** Every capability is latched per connection and none is asked in advance; a refusal is *reported* rather than approximated (`RemoteMetadataPlan` names what a transfer will lose, and the status line says it), and the quiet failure the row names was found to be worse than described — `CopyEngine.swift:283` now refuses a symlink whose target could not be read, because `ln -s ""` is a dangling link over SFTP and an **`NSInvalidArgumentException` that terminates the process** on a download. The correction was made: NOTES.md records `copy-data revision 1`, measured at 64 MiB in 0.08 s |
| M29's reminder turns goodwill into irritation. A sheet Escape cannot close, at every launch, is the most hostile thing Dirnex will ever do, in an app whose reviews are written by keyboard users | The mitigations: 30 quiet days; a sentence that asks rather than scolds; one sheet per launch or per day, never stacked over onboarding; and every rule a named constant in `LicenseReminderPolicy`, so changing the cadence is a one-line, tested change rather than a redesign. The tell is feedback about the sheet outnumbering feedback about the app |
| M29: a paying customer meets the reminder after an update they didn't choose | The notice before any uncovered install, and no silent background install of one. Slice 5's probe chose the hook, an app test pins that a background check cannot get past it, and Slice 6 watched it hold on a beta all night |
| M31's compare window grows into an editor one small step at a time: selectable text, then editable text, then something has to save it. And a diff can be wrong in the quiet direction, showing two different files as the same | Editing is a later milestone's decision, stated in M31's first bullet. The tell is a text view becoming editable, or a Save command appearing, before that decision is taken. Against the quiet error there are three defenses: lines compare as bytes, every corpus pair has to match git's minimal counts, and a pair with no visible change says what differs. **Held (closed 2026-10-22).** Both panes are `isEditable = false`, and nothing in the window saves. All three defenses shipped and were seen working: the history run found no disagreement with git, and live, an encoding-only, a byte-order-mark-only and a line-ending-only pair each said what differed |
| M32's WebDAV backend is fitted to one server. The NAS and the throwaway `httpd` are both Apache `mod_dav`, so every fixture, every live run and every probe agree with Apache, and a parser can pass all of them while reading Apache's spelling rather than the protocol | The parser matches elements by namespace URI and reads only what RFC 4918 promises, so `lp1:` and `D:` are one case rather than two. The fixtures are captured bytes, and the corpus gets a second implementation family (Nextcloud's sabre/dav, in a container) before the milestone closes. The tell is a branch keyed on a prefix, on the `Server` header or on a slash at the end of an href. A capability only Apache has, such as the offset PUT, stays unused until a second server answers it the same way. **Held (closed 2026-10-24).** Nextcloud 34's sabre/dav ran every probe and the whole live suite: its `d:` prefix, with `oc:` and `nc:` beside it, parsed unchanged, and no branch keys on a prefix, a header or a slash. What differed was behaviour, each now a claim in the endpoint's config or a rule with its fixture: names stored composed, a lock that guards only the file, a strong tag shared by every write in one second, `creationdate` at the epoch, a 404 for a PUT into a missing folder, and `X-OC-Mtime` honoured, which is the one capability Dirnex now uses there and asks of every server, believing only an answer that says so. The offset PUT stays unused |
| M33 grows the compare window into the text editor M11 refused, one reasonable step at a time: copy a block, then fix one character, then type. And a save can write bytes nobody chose: an encoding, a byte-order mark or line endings the file did not have | M31's row named a Save command appearing *before the decision* as its tell, and M33 is that decision, taken for line operations only. The panes stay `isEditable = false` and an edit is a `LineEdit` on the core model, so the tell is now a keystroke reaching a pane's text storage, or find and replace appearing. Hand edits go to the user's own editor, which the window watches. Against the quiet error: an unedited side must encode back byte-identical over the repository's history, a side that does not opens read-only with the reason named, and a character the encoding cannot hold is refused rather than substituted. **Held (closed 2026-10-26).** The panes are still `isEditable = false`, every edit is a `LineEdit` on `ComparedDocument`, and no find or replace arrived; a hand edit goes to the user's editor, which the window watches. An unedited side came back byte-identical for all 7 449 text versions in this repository's history and all 555 676 text files measured on the development Mac. The two hand-made files that did not come back open read-only, with the reason in the banner. A character the encoding cannot hold is refused with its line, and copied lines take the line ending of the file they land in |
| M34's merge is wrong in the quiet direction: a region read as changed on one side when both sides changed it drops an edit, and nothing on screen shows what went missing. A stale base does the same | git is the oracle in two styles, `--diff3` for the regions and `--zdiff3` for the trimming, and the properties that need no git (a text merged with itself comes back, a side equal to the base yields the other, every one-sided change survives) run over random texts. No ignore option reaches a merge, the uploaded bytes replace the base after every upload, and Save is refused while a conflict is open. The tell is a merge offered without a real base, such as the server's copy standing in for one, or an ignore option reaching `ThreeWayMerge`. **Held (closed 2026-10-27).** git agreed in both styles on every corpus triple apart from 113 named ties, and the three properties ran over random texts. No ignore option reaches `ThreeWayMerge`. Merge… is offered only with a base that was the server's own bytes: taken when the edit's watch starts on a copy nothing has written, replaced by each upload's sent duplicate, forgotten with a record whose upload outcome is unknown, and never the server's copy standing in. Save is refused while a conflict is open, and no marker is written. The quiet failure the row names turned up once, in the check rather than the merge: over SFTP a same-size write in the minute of the last upload went unseen and was overwritten, and the save now compares the server's bytes with the base. **Held again through M37 (closed 2026-11-09)**, which added four more ways into the window: no ignore option reaches `ThreeWayMerge`, whose options carry only `isMinimal`, and a conflict that whitespace explains is labelled instead. A sync's base is a version both sides were found holding byte for byte, an archive member's is the member as extracted, and git's is git's own |

## 7. Open questions

**None open.** M25's was the last, and it closed on 2026-08-29. Every question this plan asked since
M0, and how each one closed, is in [docs/HISTORY.md](docs/HISTORY.md) ▸ **The questions the plan
asked**.
