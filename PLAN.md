# Dirnex — implementation plan

A dual-pane, keyboard-first file manager for macOS in the spirit of Total Commander,
built native (Swift), with macOS-only superpowers TC never had: Quick Look, Spotlight
search, APFS clones, Finder tags, a command palette, and universal undo.

Status: **M0–M43 shipped** (14 languages; M29's licensing is on in betas, off in stable until the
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

### Shipped: M0 → M43 (2026-07-05 → 2026-12-09)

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
| M42 | Video and audio in Quick View | 11-20 (passes to 12-08) | **Codecs macOS cannot decode**: VP8, Theora, VC-1 and WMV, RealVideo and MS-MPEG-4 v3, which get the card, while MPEG-4 Part 2 past the simple profile became M43 and DTS a decoder of the core's own; **any codec library** (ffmpeg, libVLC, libvpx), for the licence, the size and §2; **a MediaExtension format reader**, which needs a restricted entitlement with a provisioning profile and a switch each user turns on; **subtitles**; **streaming a server's file** without fetching it, since the remote preview's size allowance still applies; **video in the slideshow**; **DTS's extensions**, and DTS in an MP4 or MOV, which plays silent. **Not handled**: HEVC's field coding, 10-bit and 4:4:4 pictures in the deinterlacer, MPEG-2 field pictures in two blocks; ADPCM, A-law and µ-law, E-AC-3 behind the AC-3 tag, and HEVC, DV and uncompressed pictures in an AVI; whether the centered name may leave the center beside a clock with hours. **Not run live**: a translation other than German and Russian, a VP9 or AV1 decoder on another Mac, Vorbis or AAC with sound in a real Matroska or AVI file, the header's sound menu opened by a click and AVKit's own, full screen for autoplay, a change of size and DTS, and DTS's perfect-reconstruction filter |
| M43 | MPEG-4 Part 2 past the simple profile | 12-09 | **Global motion compensation**, which no encoder here writes, and static sprites, a shape other than a rectangle, scalability, NEWPRED and reduced resolution, none of which anything on this Mac writes, so a layer using any keeps the card; **data partitioning and reversible codes**, until a file needs them; **MS-MPEG-4 v3**, a codec of its own; **the advanced simple profile in an MP4 or MOV**, which AVFoundation answers for; **DivX's packed B-pictures in a Matroska track**; and, at the close (Oleg), **the workarounds FFmpeg applies to old DivX, Xvid and Lavc streams**, **the pixel shape the layer states** and **full range**, since all eight of the share's films are one Xvid shape at square pixels and play. **Not tested**: a layer header in mid-stream resetting the field-time unit, an interlaced B-plane whose field times are out of order, `intra_dc_vlc_thr` other than 0, the header extension code, and VideoToolbox as a second oracle. **Not run live**: bottom field first, which the app tests play |

### Next

**M44 is open** (below). M42 (video and audio in Quick View), opened 2026-11-19, and M43 (MPEG-4
Part 2 past the simple profile), asked 2026-12-08 while M42 was open, both closed 2026-12-09. Both are
archived in [docs/HISTORY.md](docs/HISTORY.md), as are M36–M41 and the 2026-11-24 pass over what the
update to macOS 27.2 broke.

The app's share of selling Dirnex (the private companion repo `dirnex-home`, milestones C1–C15) was
two milestones, **M29** (a license, and the reminder it removes) and **M30** (Report a Bug), both
shipped and archived in [docs/HISTORY.md](docs/HISTORY.md). Neither changed what Dirnex *is*: it
stays open source, fully usable without paying, and it never asks a server whether a license is
real. Before the store opens (the private repo's C12), the licensing switch goes on for stable, and
two small changes are proposed: Help ▸ Release Notes opening the website's changelog, and a "Lost
your key?" link in Settings ▸ License.

#### M44 — Windows Media in Quick View (L)

**Asked 2026-12-09 (Oleg):** can the WMV sample in his samples folder play in Quick View. Opened the
same day with its probes: the corpus, the file's own tools, the sources and patents, and the speed
budget.

**Why it does not play.** AVFoundation refuses ASF, so the file reaches the core's player (§M42 ▸
Slice 5), which has no ASF reader, and the card reads "Windows Media". Past the reader, nothing on this
Mac decodes either stream. M42 left VC-1 and WMV on the card for want of a decoder.

**Probed 2026-12-09** (P0, nothing shipped):

- **The file** is ASF holding WMV3 (VC-1's simple and main profiles, here main) at 2560×1440 and
  25 fps (8.2 Mb/s, 53.8 s), and WMA v2 in stereo at 44.1 kHz and 128 kb/s. Its 1 344 pictures are
  11 I and 1 333 P, 41 KB each on average.
  - **Its sequence header** (FFmpeg's `-v debug`) turns on the loop filter, extended motion vectors and
    the variable-size transform. Overlap smoothing, multires, range reduction, DQUANT and B-pictures are
    off.
  - **Its P-pictures**, over the first 60 by FFmpeg's `-debug mb_type`: 73 % of macroblocks take one
    forward vector, 25 % are skipped, under 2 % are intra, and none takes four vectors.
    **Corrected 2026-12-10 (Slice 4):** the decoder's own count over all 1 333 found 1 371 514
    four-vector macroblocks, 7 % of them, and 4 311 950 skipped. Why this count found none was not
    traced.
- **The ASF sample** holds MS-MPEG-4 v3 and WMA v2. A WMA decoder would serve both files, and its
  picture would still need MS-MPEG-4 v3 (§M43 ▸ left undone).
- **Still no decoder on this Mac.** VideoToolbox opens no session for `vc-1`, `WMV3`, `WVC1` or `MP43`
  (-12906, no decoder found), where H.264 opens one, and AudioToolbox lists no WMA decoder. M42's P0
  found the same.
- **The corpus is that one file.** Spotlight finds the two samples and no other `.wmv`, `.asf` or
  `.wma`, and a walk of both network shares mounted here found none.
- **Nothing here can write a VC-1 fixture.** FFmpeg 9.1 encodes WMV1, WMV2, MS-MPEG-4 v2 and v3, and
  WMA v1 and v2, and has no VC-1 encoder. So ASF and WMA fixtures can be generated as M43's were, while
  the main-profile tools the sample leaves out (B-pictures, overlap, intensity compensation, range
  reduction, multires, DQUANT, four vectors) have no stream on this Mac at all.
- **FFmpeg decodes the sample at 214 pictures a second on one thread** (`-threads 1 -benchmark`), 8.6
  times real time.
- **The Debug budget.** The bar is M43's, twice real time: 50 pictures a second, each ten times the
  pixels of M43's films. The stand-in decodes a 2560×1440 P-picture at its worst: every macroblock from
  one vector at a quarter-pel position in both directions (bicubic luma, bilinear chroma), every block
  coded and through VC-1's 8×8 integer transform, every 8×8 edge through the loop filter, and 41 KB of
  bits through a VLC lookup. It is pointer Swift in a target built `-O`, as `MPEG4Video` is:

  | Stage, alone | Pictures a second | ms a picture |
  |---|---|---|
  | all of them | 62 | 16.1 |
  | transform and add, every block | 138 | 7.2 |
  | bicubic luma prediction | 183 | 5.5 |
  | bilinear chroma prediction | 964 | 1.0 |
  | loop filter | 1 270 | 0.8 |
  | the bits | 1 848 | 0.5 |

  - **It clears the bar, with little room** for what it leaves out: the headers, bitplanes, vector
    prediction and the smaller transforms. Debug and Release both gave 61–63.
  - **Where the time goes is pessimistic.** At 41 KB a picture a macroblock carries about 23 bits, so
    most blocks have no coefficients and skip the transform, which is nearly half the stand-in's time.
  - **A VC-1 pixel costs about 1.7 times an MPEG-4 one here.** The same stand-in at 704×528 runs 591
    pictures a second, against 1 030 for M43's.
- **Sources:**
  - **VC-1's standard is free to read.** SMPTE opened its whole library on 2026-06-17, and ST 421:2013,
    VC-1's bitstream and decoding process, is in it (`pub.smpte.org/doc/st421/`). Neither the
    announcement nor the library's pages state terms. They say nothing on AI, commercial use,
    implementing or redistributing, under a footer of "All Rights Reserved". The document's own front
    matter and SMPTE's patent statements are not read yet.
  - **ASF's specification is out.** Microsoft's (December 2004, revision 01.20.03) is reported to come
    with a licence that allows closed-source implementations only. That is secondhand (Wikipedia and
    others), and the licence itself was not read. Dirnex is Apache 2.0.
  - **WMA has no published specification.**
  - **FFmpeg's VC-1 and WMA decoders and its ASF demuxer are LGPL 2.1 or later**, by the headers of
    `vc1.c`, `vc1dec.c`, `vc1_block.c`, `vc1dsp.c`, `wma.c`, `wmadec.c` and `asfdec_f.c` (read
    2026-12-09). That allows M43's route: a description in our own words, Swift written from it, and
    tables as numbers from a script that records each source's SHA-256.
  - **No VC-1 or WMA decoder under a licence like Dirnex's was found.** Intel's Media SDK is MIT, but
    the VC-1 path found in it drives Intel's hardware.
- **Patents: VC-1's are not gone, unlike MPEG-4 Visual's.** Via LA's patent list (Attachment 1, dated
  2026-11-01) has 40 still active, 38 in the US and 2 in Brazil. Every other country's have expired.
  Google Patents' adjusted expirations for the 38 US ones:
  - **19 run past 2027.** The last are Dolby's US 8,374,237 ("High precision encoding and decoding of
    video images", 2031-05-22) and Microsoft's US 7,839,933 (interlaced, 2029-07-24). Microsoft's are
    now assigned to MTL LLC.
  - **By title, about half are about interlaced coding**, which the simple and main profiles do not
    have. Those whose titles read as progressive tools include range reduction (2027-03-11 and
    2027-10-19), fading compensation (2027-08-09), extended-range vector coding (2027-12-10),
    progressive scan patterns (2028-01-01), a jointly coded transform type and subblock pattern
    (2028-05-22), and Dolby's transform size selection (2029-02-22). This is titles only: which claims a
    WMV3 decoder practises was not judged.
  - **Via LA's terms** (its briefing, 2025-09): a decoder in a PC product that is not part of the
    operating system pays nothing for the first 100 000 units a year per company, then $0.20 a unit.
  - **WMA's patents were not established.** ASF's error-correction patent (US 6,041,345) was granted in
    2000 and has run out.

**Proposed:**

- **The shape is M42's and M43's.** An ASF reader in the core feeds the core's player
  (`MediaDemuxing`). WMA v1 and v2 get a decoder of the core's own, as DTS did. WMV3 gets a decoder in a
  package target built `-O` beside `MPEG4Video`, and the app copies its pictures into `420v` buffers as
  it does MPEG-4's.
- **The simple and main profiles only.** WVC1 (the advanced profile, with interlacing and most of the
  live patents), WMV1 and WMV2, MS-MPEG-4 v3, and WMA Pro, Lossless and Voice keep the card.
- **The bar is FFmpeg's pictures, byte for byte.** VC-1 defines its inverse transform in integers, so
  unlike MPEG-4 there should be no IDCT drift to allow for. The first key picture confirms that or not.
- **Sources, under 2026-12-08's rule:** ST 421:2013 for VC-1, once its front matter is read and allows
  it. FFmpeg described in our own words for WMA, for ASF, and for VC-1 wherever the standard leaves a
  choice. FFmpeg's output is the oracle throughout.
- **Slices**, once the questions below are settled:
  1. **The ASF reader** (core): the header objects, stream properties, data packets with several and
     compressed payloads, and the simple index for seeking. The card names the codecs
     ("2560×1440 · WMV3 · WMA"). Fixtures from FFmpeg's ASF muxer, with the sample's header captured.
  2. **WMA v1 and v2** (core, then app). Fixtures from FFmpeg's encoder, held to its samples. A `.wma`
     file plays from here on.
  3. **WMV3 key pictures** (core): the sequence and picture headers, bitplanes, intra blocks with DC and
     AC prediction, the transform and the loop filter.
  4. **P-pictures** (core, then app): vector prediction, bicubic and bilinear prediction, the smaller
     transforms and skipped macroblocks. The sample plays. Bitplanes came in from Slice 3, and four
     vectors from Slice 5, since the sample takes them (2026-12-10, ▸ Slice 4, core pass).
  5. **The main-profile tools the sample lacks**: B-pictures, overlap, intensity compensation, range
     reduction, multires and DQUANT. These need streams this Mac does not have, so they are minted
     (▸ Decided 2026-12-10), and multires keeps the card.

**Decided 2026-12-09 (Oleg): go ahead** with the 38 US patents as they stand.

**Settled 2026-12-09 (Oleg): ST 421:2013 was downloaded and its front matter read first.** It sets
no limit on AI or commercial use, so VC-1 is written from it ([docs/VC1-VIDEO.md](docs/VC1-VIDEO.md)).

**Decided 2026-12-10 (Oleg): Slice 5's streams are minted.** `scripts/generate_vc1_fixtures.py` grows
to write B-pictures, overlap, intensity compensation, range reduction and DQUANT, each held to FFmpeg's
pictures byte for byte, rather than conformance streams being fetched or the tools left on the card.
**Multires keeps the card:** FFmpeg 9.1 reads RESPIC and never uses it, so nothing could check ours.

**Slice 1, core pass (2026-12-09).** The ASF reader is in the core (`ASFHeader`, `ASFFile`,
`ASFPacket`, `ASFStream`, `ASFDemuxer`, which is `MediaDemuxing`), written from
[docs/WINDOWS-MEDIA.md](docs/WINDOWS-MEDIA.md), FFmpeg 9.1's `asfdec_f.c` in our own words. The app
is untouched.

- **The bar is FFmpeg's objects.** `ffprobe -fflags +nofillin+noparse -show_data_hash MD5` gives each
  object's stream, time, size, key flag and MD5. All of them matched, in both samples on this Mac
  (1 489 in the WMV, 2 604 in the ASF) and in the four fixtures. Seeks land on the key picture
  FFmpeg's index names, and a file with no index is walked.
- **Fixtures** come from `scripts/generate_asf_fixtures.py`, each with FFmpeg's objects in a CSV beside
  it:
  - three from FFmpeg's muxer: WMV2 with WMA v2, WMA v2 alone, and MPEG-4 with MP3;
  - one minted byte by byte for what no file here has: compressed payloads, a sound scrambled at span
    2, packets with no error-correction byte, a packet shorter than the packet size, a payload whose
    length runs into the padding, payload extensions of fixed and stated size, a language list, a pixel
    shape, and stream properties inside extended stream properties;
  - the WMV sample, captured sparse: 14 KB of headers and index, with no picture or sound bytes.
  - **Negative control:** with unscrambling turned off, the minted file's scrambled stream fails
    against FFmpeg's MD5.
- **The tests caught one bug.** The video configuration was read from past the `BITMAPINFOHEADER`,
  where AVI keeps it. ASF keeps it inside the header's stated size, as the doc already said, so the
  sample's 5-byte WMV3 sequence header had been missed.
- **Formats follow AVI's rules** through an AVI twin: MPEG-4, H.264, MJPEG, MP3, AC-3, AAC and PCM.
  WMV and WMA have none.
  - **One change reaches AVI:** MPEG-4's configuration in the format's own bytes may now be headers
    alone (`layerConfiguration`), since an ASF stream's VOL has no plane after it. The AVI suites pass.
- **The card reads "2560×1440 · Windows Media Video · WMA",** not "WMV3" as proposed: those are the
  names M42 gave AVI and Matroska, from the table all three share.
- **Known limits:**
  - Until WMA has a known duration (Slice 2), a seek drops the sound object straddling the target.
  - An MP3 object may hold several frames, and the reader assumes one. The app pass splits them.
- **Checks:** `swift test` passed (6 295 tests), and both linters are clean.
  - **The app suite failed, and it fails the same at HEAD.** Two runs with the change failed, and so did
    a clean worktree of HEAD under the same load. Each had over a hundred tests failing, across Compare,
    Merge, tabs and Quick View, nearly all on 60-second waits. `mediaanalysisd` was using three cores,
    and the load average was near 10.
  - **Alone, the suites nearest the change pass:** the MPEG-4, MPEG-2, Matroska and sound-track Quick
    View suites, and Compare, Merge and tab history, 57 tests in all.
  - The defaults domain was unchanged by content after the three runs.
  - The app pass ran the whole suite green.

**Slice 1, app pass (2026-12-09).** Quick View reads ASF. A `.wmv`, `.wma` or `.asf` file gets
the card from its own headers. One holding codecs this Mac decodes, such as MPEG-4 Part 2 with MP3,
plays in the core's player (`CoreRead.asf`, `SampleBufferPreparation+ASF`). WMV and WMA keep the
card until Slices 2 to 4.

- **Two additions to the core,** both from playing:
  - **Sound a frame at a time.** Given a sound's format, the demuxer cuts MP3, MP2, AC-3 and DTS
    objects into frames, as FFmpeg's parser does (docs/WINDOWS-MEDIA.md ▸ Sound a frame at a time).
    - **The fixture:** a fifth one, minted with FFmpeg's MP3 frames packed three to an object, which
      FFmpeg's muxer never writes. Its 40 frames match FFmpeg's parser by size and MD5, and by time
      to the millisecond.
    - **Fed whole, the objects still decode.** AudioToolbox decoded all three frames of an object it
      was told was one packet, so nothing failed. What breaks is time: each packet claimed 26 ms and
      played three times that. The app test holds the packets' stated time to the sound they decode
      to. With splitting turned off it failed, 0.366 s stated against 1.045 s decoded.
    - A PCM object now lasts as many frames as it holds, rather than one.
  - **Each stream's first object**, read from at most the data's first 4 MiB, for what a format
    takes from a first frame (`ASFDemuxer.firstObjects`).
- **Tests:** seven in the app (`QuickViewASFTests`); in the core, splitting, a seek into the middle
  of an object, PCM durations and first objects.
  - **A two-second clip played to its end** in a full run before the test's ⌘P, which then started
    it again. The pause is now checked only while the clip is still playing.
- **Live, in `build/live-copy`:**
  - The MPEG-4 and MP3 fixture played to its end, its header reading "64×48 · MPEG-4 · MP3".
  - The packed MP3 saved as `.wma` played to its end too, reading "MP3".
  - The WMV2 fixture and both samples got the card. The ASF sample's reads "Windows Media ·
    1920×1280 · MPEG-4 v3 · WMA". The WMV sample's reads "Windows Media · 2560×1440 · Windows Media
    Vid…": a line that long is cut at the panel's width, as any card's is.
  - Not heard: nothing on this Mac listens to the copy's sound.
- **Checks:** `swift test` passed (6 299), and `xcodebuild test` passed whole (2 880), with the
  defaults domain unchanged after it. Both linters are clean.
  - That run had what the core pass's failing runs did not: `mediaanalysisd` idle, and Oleg's Debug
    build (`app.dirnex.Dirnex`, the test host's own id) quit. Which of the two mattered was not
    tested.
- **Not tested:** a sound frame begun in one object and finished in the next. No file here has one:
  FFmpeg's muxer writes one frame to an object, and the minted file packs whole frames.

**Slice 2, core pass (2026-12-09).** WMA versions 1 and 2 decode in the core (`WMAConfiguration`,
`WMADecoder`, `WMATransform`, `WMACode`, and `WMADecodingDemuxer`, which is `MediaDemuxing`), written
from [docs/WINDOWS-MEDIA.md](docs/WINDOWS-MEDIA.md) ▸ WMA, FFmpeg 9.1's `wmadec.c` and `wma.c` in our
own words. The codes, bands and critical frequencies are numbers from `scripts/generate_wma_tables.py`,
which records each source's SHA-256; NOTICE credits them.

- **The bar is FFmpeg's samples, to over 130 dB** a channel. That is single precision's rounding: the
  inverse transform is vDSP's DCT-IV, measured against FFmpeg's rather than ported. All ten fixtures land
  between 135 and 139 dB, with FFmpeg's count of samples and no packet refused.
- **Fixtures** come from `scripts/generate_wma_fixtures.py`, each with FFmpeg's decode beside it,
  deflated (1.0 MB in all):
  - **seven from FFmpeg's encoder**, versions 1 and 2, mono and stereo, 16 to 48 kHz, chosen to take
    every rate's noise rule and every code pair;
  - **three minted bit by bit**, since FFmpeg's encoder writes one block length, no reservoir,
    Huffman-coded exponents and no noise bands: the reservoir with frames across packets, blocks of
    every length in random order, mid/side with either channel uncoded, noise bands and their gains,
    every escape, and line spectral pairs. The script mints from the repository's own tables, so
    FFmpeg's decode checks those too.
  - **Negative controls:** four faults put in on purpose (windows at the block's own length, exponents
    not shifted for a shorter block, noise gains dropped, the frame across packets dropped) each left
    the encoder's seven above the bar and took every minted file to 63 dB or less.
- **Minting found a case FFmpeg cannot answer.** Version 1 with Huffman-coded exponents and blocks of
  several lengths makes FFmpeg read past its band table into the fields after it (docs ▸ Frames and
  blocks), and its decode errs in ways that change with the bits. Dirnex reads zeros there. No file
  here has such a stream, and the version 1 file is minted with line spectral pairs instead.
- **Both samples on this Mac are silent:** FFmpeg's decode of each peaks at 0. So they hold the
  superframes' layout, not the sound: every packet decodes, to FFmpeg's 2 371 584 and 2 578 432
  samples a channel. The suite runs when `DIRNEX_ASF_SAMPLES` names their folder, as
  `DIRNEX_MPEG4_FILM` does for M43's.
- **Timing is FFmpeg's:** two frames dropped after the start and every seek, the rest timed from
  where they began, and the frame left over added at the end. Packets are timed by their samples
  (`MediaSampleClock`, as decoded DTS is), which carries the WMV sample's loosely stated objects on
  without a gap.
- **Slice 1's known limit is gone.** The ASF demuxer now times a WMA object by its superframe
  headers, so a seek keeps the object holding its target. `seekByWalking` was changed to match.
- **One difference from FFmpeg, on damage only:** a refused packet drops the held remainder, where
  FFmpeg keeps it after some refusals and finishes the same frame again (docs ▸ Superframes).
- **Speed, Debug:** the hot buffers are raw pointers, since the core builds `-Onone`. The WMV sample's
  54 s of sound decodes in 1.07 s under `swift test`, and the ASF sample's 58 s in 3.1 s.
- **Checks:** `swift test` passed (6 315), and both linters are clean.

**Slice 2, app pass (2026-12-09).** A `.wma` of WMA v1 or v2 plays in Quick View.
`SampleBufferPreparation+ASF` gives each such stream the format of the PCM the core decodes it to, and
wraps the demuxer in `WMADecodingDemuxer`, as decoded DTS is wrapped. WMA Pro, Lossless and Voice keep
the card. So does any file whose picture is Windows Media Video, the samples included, until Slices 3
and 4.

- **Tests** (`QuickViewASFTests`): a `.wma` plays in the core's player, reading "WMA". Its packets
  run end to end from 92.9 ms and add up to FFmpeg's 88 064 samples a channel. WMA Pro, made by changing
  the fixture's format tag, keeps the card. These replace Slice 1's test that WMA alone gets the card.
- **Live, in `build/live-copy`:** four files played in Quick View, each started by the autoplay
  setting as it opened.
  - A 20 s tone from FFmpeg's encoder played to 0:20 and stopped there. After a click on the middle of
    its timeline, it played on from 0:10.
  - FFmpeg's 2 s fixture played to its end, and so did the minted reservoir stream and version 1.
  - Not heard: nothing on this Mac listens to the copy's sound.
  - The copy's launch removed `$TMPDIR/DirnexRemote`, as LIVE-VERIFICATION.md warns. Its 209 files,
    copied aside first, went back.
- **Checks:** `swift test` passed (6 315), and `xcodebuild test` passed whole (2 882, one known
  issue). Both linters are clean, and the defaults domain was unchanged by content after the suite and
  after the live run.
  - That suite ran with Oleg's release build open and a load average of 11, and passed. So the
    release build open does not break it. Slice 1 still leaves open whether his Debug build does,
    or the load.

**Slice 3, core pass (2026-12-10).** WMV3 key pictures decode in the core, in a new target built
`-O`, `VC1Video` (`VC1Decoder`, `VC1Sequence`, `VC1PictureHeader`, `VC1IntraPicture`, `VC1Transform`,
`VC1LoopFilter`, `VC1Codes`, `VC1BitReader`), written from ST 421:2013 through
[docs/VC1-VIDEO.md](docs/VC1-VIDEO.md). The code, scan and quantizer tables are numbers from
`scripts/generate_vc1_tables.py`, which records each source's SHA-256; NOTICE credits them. A P- or
B-picture gives no picture yet, and the app is untouched.

- **The sample's 11 key pictures match FFmpeg's byte for byte,** read through Slice 1's ASF reader.
  They did on the first run: VC-1's integer transform leaves no drift, as the proposal expected.
  - **Negative control:** FFmpeg's first key picture with its loop filter skipped differs from its own
    in 412 055 bytes, and the test holds ours to differ from that one.
- **No bitplanes yet.** A simple- or main-profile I-picture has none, so they move to Slice 4 with the
  P-pictures that use them.
- **What is refused, and why:**
  - **FFmpeg reads STRUCT_C's reserved bits as older WMV3 tools:** an older intra coding, another
    transform and scan, another P-picture subblock syntax. A stream with one set the other way is
    refused rather than decoded wrongly.
  - **Sync markers**, which a key picture does not need, because FFmpeg does not read them and nothing
    could check ours.
  - **Slice 5's tools**, by name: multires, overlap, range reduction, B-pictures and DQUANT.
- **A skipped picture differs from FFmpeg's on purpose.** Dirnex gives the reference again. FFmpeg
  gives nothing and leaves the repeat to the container's timing.
- **The fixtures are minted,** since FFmpeg has no VC-1 encoder. `scripts/generate_vc1_fixtures.py` is
  a small I-picture encoder written from the doc, and FFmpeg decodes what it writes. Five RCV files of
  eight pictures, 180 KB with FFmpeg's pictures deflated, reach what the sample does not: PQUANT 1 and
  from 8 up, the explicit and uniform quantizers, the coding sets it never takes, the DC escape, both
  ends of each escape-size table, the simple profile, the loop filter off, and sizes of no whole
  macroblocks. All 40 pictures match.
  - **Negative controls:** eleven faults put in one at a time (docs ▸ Tests) each failed at least one
    fixture. One more, CBPCY's prediction written the other way round, changed nothing: for single
    bits it is the same function.
- **Two table findings:**
  - The mid-rate codes' lengths sum to 511/512, so one 9-bit code is never used.
  - FFmpeg spells the delta run tables' level-0 entry −1 in unsigned bytes. No code decodes a level of
    0, so it is written as 0, and the script stops on any other negative.
- **Five tables were checked against the standard by hand** (168, 173, 177, 233 and 234) and match.
  The rest are held to FFmpeg's decoder by the fixtures and the sample.
- **Speed:** a 2560×1440 key picture takes 14 ms, against the P0 stand-in's 16 ms for a P-picture.
- **Minting bears on open question 1.** The encoder could grow to write the tools Slice 5 holds,
  wherever FFmpeg decodes them, so they need be neither fetched nor left on the card. Slice 4 may want
  it first: the sample's P-pictures never take four vectors. (They do: ▸ Slice 4, core pass. Slice 4
  minted P-pictures for every tool it decodes.)
- **Checks:** `swift test` passed (6 334), and so did the sample's suite with `DIRNEX_ASF_SAMPLES` set.
  `xcodebuild test` passed whole (2 882, one known issue), with Oleg's release build open. Both linters
  are clean, and the defaults domain was unchanged by content after the suite.

**Slice 4, core pass (2026-12-10).** WMV3 P-pictures decode in the core (`VC1Bitplane`,
`VC1InterHeader`, `VC1BlockReader`, `VC1PredictedPicture` and its `+Vectors` and `+Blocks`,
`VC1MotionCompensation`, and the P-picture loop filter in `VC1LoopFilter`), written from ST 421:2013
through [docs/VC1-VIDEO.md](docs/VC1-VIDEO.md) ▸ P-pictures. The new tables come from
`scripts/generate_vc1_tables.py` as Slice 3's did, and NOTICE credits them.

- **All 1 344 of the sample's pictures match FFmpeg's byte for byte** (`VC1SampleTests`, 15 s in a
  release build; a debug build checks the first 100).
  - **What its P-pictures take,** by the decoder's own count: 851 mixed, 480 half-sample bilinear and
    2 one-vector; 1 371 514 four-vector and 4 311 950 skipped macroblocks; every bitplane coded in the
    header; MVRANGE 0 throughout; PQUANT 2 to 8.
- **Scope moved.** Bitplanes came from Slice 3, which needed none. Four vectors came from Slice 5:
  P0 counted none, and the sample has 1.4 million (▸ Probed 2026-12-09, corrected).
- **Minted P-pictures** for what the sample leaves out. `scripts/generate_vc1_fixtures.py` grew a
  P-picture encoder. Each P-picture is predicted from FFmpeg's own decode of the pictures before it.
  - **What they reach:** five RCV files of eight pictures, 133 KB with FFmpeg's pictures. They take all
    four motion modes and every bitplane coding, both ways inverted. They take every vector range,
    every transform type at every level, escaped differences, HYBRIDPRED, and zero levels. FASTUVMC
    comes on and off, and so do the variable-size transform and extended vectors. One picture is
    one macroblock wide.
  - **Result:** all 40 pictures match.
  - **Negative controls:** eighteen faults put in one at a time (docs ▸ Tests) each failed a fixture.
    One survived at first, B taken in a one-column picture, while the narrow fixture had one vector
    only. It is caught now that four-vector macroblocks, block 2 inter, are back in that fixture.
- **FFmpeg is no reference in two places,** and the minted streams keep clear of both
  (docs ▸ Tests). In each, the decoder follows the standard:
  - **A residual past 9 bits.** Annex A gives the inverse transform 10 bits. FFmpeg on this Mac
    gives what a residual wrapped to 9 would, and where it wraps was not found. `VC1RuleTests` holds
    the decoder to the standard.
  - **Four-vector chroma in a picture 32 samples wide or less.** FFmpeg's Cr edge buffer overwrites
    its Cb one when the chroma line is 16 bytes.
- **What gives no new picture:**
  - **Intensity compensation**, which the sample never asks for, repeats the picture before and is
    counted damaged. (Decoded since ▸ Slice 5, core pass.)
  - **A B-picture**, and a P-picture with no picture before it, give nothing.
- **Speed:** the whole sample decodes in 11 s in a debug build of the tests, since the target is built
  `-O` everywhere. That is 8.2 ms a picture on average and 15.2 at most, 4.9 times real time.

**Slice 4, app pass (2026-12-10).** The WMV sample plays in Quick View.

- **The wiring:**
  - `ASFStream` gives a WMV3 stream a `WMV3` format, holding its sequence header as an atom of that
    name.
  - `VC1VisualDecoder`, the core's counterpart of `MPEG4VisualDecoder`, decodes it, and
    `VC1Picture.writeBiplanar` writes each picture into a `420v` buffer.
  - `CoreDecodedPictures` takes either decoder, and `MediaSampleBridge.canDecode` asks both.
  - VideoToolbox opens no session for VC-1, so the player falls through to the core as it does for
    MPEG-4 Part 2's advanced tools.
- **ASF alone.** An AVI holding WMV3 keeps the card: AVI's codec table has no WMV3, and this Mac
  holds no such file.
- **Tests:**
  - **The fixture:** `lavf-wmv3.wmv`, FFmpeg's muxer over the minted `p-simple` stream five times
    (`scripts/generate_asf_fixtures.py`). `ASFDemuxerTests` holds its objects to FFmpeg's.
  - **Core (`VC1VisualDecoderTests`):** what the decoder takes and refuses, and the sample's format
    from its captured header. Pictures are written row by row, leaving each row's end alone. A
    reset is followed by a P-picture that gives nothing.
  - **App (`QuickViewWMV3Tests`):** it plays in the core's player, reading "50×38 · Windows Media
    Video". Every picture is FFmpeg's, byte for byte, at its time and in a small picture's colours. It
    is right again after a seek, and a seek that lands on a P-picture shows nothing until the next
    key picture.
  - **Negative control:** with `canDecode` not asking `VC1VisualDecoder`, all four app tests failed.
- **Live, in `build/live-copy`:** the sample opened in Quick View's player rather than the card, and
  autoplay started it.
  - **It played to its end, 53.8 s.** The renderer took all 1 344 pictures, none corrupted. The film's
    clock kept to the wall's: 27.95 s of film in 27.95 s.
  - **The renderer counted 9 dropped,** all in the last 9 s. That stretch began as the window's
    visibility changed: it showed for a second around the screenshot, and the copy came to the front
    near the end. None dropped in the first 45 s.
  - **A screenshot near the end** showed the picture clean, letterboxed evenly, in the right colours.
  - **Not judged:** smoothness on screen, since the window sat behind Chrome for most of the run (a
    covered window cannot be judged, LIVE-VERIFICATION.md). Not heard: the sound.
  - **The run's own state:** the copy's launch made no permission request, with cloud rows held off by
    an environment-gated line and both tabs seeded at the sample's folder. `$TMPDIR/DirnexRemote`
    emptied at launch, and its 253 files, copied aside first, went back. The copy's socket was
    removed and its domain deleted.
- **Checks:** `swift test` passed (6 343), and the sample test passed whole in a release build.
  `xcodebuild test` passed whole (2 886, one known issue). Both linters are clean, and the defaults
  domain was unchanged by content after the suites.
  - **The first full app run failed three file-watch tests** (`CompareWatchTests`), each timing out.
    The release-build sample run was compiling and decoding beside it. The suite passed alone, and
    the whole run passed again with nothing beside it. NOTES.md ▸ External CLI tools records the
    same suite failing under load before.

**Slice 5, core pass, four tools (2026-12-10).** Overlap smoothing, DQUANT 1 and 2, range reduction
and intensity compensation decode in the core (`VC1MacroblockQuantizer`, `VC1Overlap`, `VC1Remap`,
`VC1PredictedPicture+Quantizer`), written from ST 421:2013 through
[docs/VC1-VIDEO.md](docs/VC1-VIDEO.md) ▸ Main-profile tools. B-pictures come next, then the app pass.
Multires and sync markers stay refused.

- **Seven minted streams,** 229 KB with FFmpeg's pictures. All 59 pictures match.
  - **What they reach:** overlap in I- and P-pictures, the simple profile among them; every VOPDQUANT
    profile and edge, PQDIFF and ABSPQ, MQDIFF 0 to 6 and ABSMQ, HALFQP beside a derived MQUANT, and
    a size whose last macroblocks hang past the picture; DQUANT 2; range reduction; intensity
    compensation, LUMSCALE 0 and LUMSHIFT above 31 among it, after a range scaling.
  - **No new table from FFmpeg.** DQScale (Table 74) is 2¹⁸ / i rounded, computed, and equal to the
    table at all 63 entries.
- **FFmpeg 9.1 is no reference in two more places,** and the decoder follows the standard
  (docs ▸ Range reduction, ▸ Macroblock quantizers):
  - **Range reduction.** It shows a reduced P-picture unscaled, halves the reference of every reduced
    P-picture and never scales one up, scales up only a reduced P-picture's intra blocks, and filters
    a reduced I-picture after scaling it up. The fixture keeps to what both agree on. `VC1RangeTests`
    holds the rest to the standard's formulas, over hand-built P-pictures of skipped macroblocks.
  - **DQUANT 2.** It quantizes no edge at ALTPQUANT, and takes Table 60 from PQUANT 8. That fixture's
    reference is FFmpeg's decode of a twin under DQUANT 1 with all four edges, which the standard
    decodes alike: three header bits longer, the same pictures.
- **Negative controls:** twenty faults put in one at a time (docs ▸ Tests) each failed a test. One
  survived at first, a four-vector macroblock's MQDIFF read before its nothing-coded return, since no
  DQUANT fixture had such a macroblock. Two pictures with no intra blocks now give five.
- **Checks:** `swift test` passed (6 353), and all 1 344 of the sample's pictures still match in a
  release build (15 s). `xcodebuild test` passed whole (2 886, one known issue). Both linters are clean,
  and the defaults domain was unchanged by content after the suite, once `SULastCheckTime` was put
  back.

**Slice 5, core pass, B-pictures (2026-12-10).** B- and BI-pictures decode in the core
(`VC1BidirectionalPicture`, its `+Vectors`, and the frames moved into `VC1Buffers`), written from
ST 421:2013 through [docs/VC1-VIDEO.md](docs/VC1-VIDEO.md) ▸ B-pictures. The decoder gives each picture
as it decodes it, so a B-picture comes after the anchor it is shown before. `VC1VisualDecoder` still
refuses a sequence with MAXBFRAMES above 0, so the player keeps the card until the app pass puts the
pictures in showing order. Multires and sync markers stay refused.

- **Five minted streams,** 290 KB with FFmpeg's pictures: 36 B- and 4 BI-pictures among 33 anchors.
  All 73 pictures match, put in order by each RCV frame's time.
  - **What they reach:** all 21 BFRACTIONs, both B modes, one to three B-pictures between anchors,
    every bitplane coding for DIRECTMB and SKIPMB, and every macroblock type, skipped and coded. Also
    B-pictures before an I-picture, four-vector macroblocks and intensity compensation in the anchors,
    DQUANT 1 in B-pictures, BI-pictures under overlap, and sizes of 77 × 59 and 16 × 48.
- **FFmpeg 9.1 is no reference in three more places,** and the decoder follows the standard (docs ▸
  B-pictures):
  - it leaves out Figure 68's pull-back of the anchors' vectors;
  - under FASTUVMC it moves an odd backward chroma vector away from 0 in direct and interpolated
    macroblocks;
  - it halves both anchors of a range-reduced B-picture.

  The fixtures keep clear of all three, and `VC1BidirectionalTests` holds them to the standard's rules,
  worked by hand. Where the standard is silent, a direct macroblock with nothing coded reads TTMB, as
  FFmpeg does.
- **The encoder's model is no reference past a picture of no whole macroblocks.** It repeats the
  picture's edge there, where both decoders keep the samples decoded past it. Such macroblocks are
  checked against FFmpeg only by the test.
- **Negative controls:** 25 faults put in one at a time each failed a test.
  - Two survived at first. One was an intra macroblock's MQDIFF read after ACPRED, until
    `b-main-dquant` gained a B-picture with an intra macroblock coding nothing under three-bit MQDIFF.
    The other was Figure 68 left out, until a test drove a P-picture's own buffering.
  - Making chroma from the vector before Figure 73's pull-back changes no picture, so it is no fault.
- **Checks:** `swift test` passed (6 363), and all 1 344 of the sample's pictures still match in a
  release build (16 s). The generator rewrites every fixture byte for byte. `xcodebuild test` passed
  whole (2 886, one known issue). Both linters are clean, and the defaults domain was unchanged by
  content after the suite.

**Slice 5, app pass, B-pictures (2026-12-10).** WMV3 with B-pictures plays in Quick View.
`VC1VisualDecoder` takes MAXBFRAMES above 0. The ASF demuxer times each picture as it is shown
(`VC1PresentationTimes`, written from [docs/WINDOWS-MEDIA.md](docs/WINDOWS-MEDIA.md) ▸ Pictures shown
out of order), and the player's `DecodedPictureOrder` puts the decoded pictures in that order. Multires
and sync markers keep the card.

- **ASF times pictures as they are stored, not as they are shown.** FFmpeg 9.1's muxer wrote the same
  file from either timing, 40 ms apart in stored order. A 2007 doom9.org thread reports the same of a
  sample from Microsoft. FFmpeg's decoder passes the stored times on, so its pictures come out in
  showing order, each a frame late.
- **Dirnex times them again.** In stored order, anchors count up and each B- or BI-picture sorts just
  before the latest anchor, and the lowest time held goes to the first picture in that order. So the
  first picture shown is at 0, and a file that does time pictures as shown keeps its times. Whether
  Microsoft's player shows the first at 0 or a frame late is not known.
  - **PTYPE alone marks a B-picture** (`VC1Sequence.isBidirectional`). A frame of one byte or none is a
    skipped P-picture, which a sequence with B-pictures never codes (ST 421 §8.3.1).
  - **After a seek,** the B-pictures before the second anchor are let go, each taking the lowest time
    held, so the key picture keeps its own.
- **The fixture,** `lavf-wmv3-b.wmv`, is FFmpeg's ASF of `b-main-modes` five times over: 80 pictures,
  161 KB. Every other ASF fixture was rewritten byte for byte.
- **Tests:**
  - `VC1PresentationTimesTests` (8) checks PTYPE against the whole header and checks the times. It
    decodes the file's pictures in stored order and sorts them against FFmpeg's, then seeks into it.
  - `QuickViewWMV3BidirectionalTests` (3) checks that the clip gets the core's player and not the card,
    and that all 80 pictures match FFmpeg's, in showing order, 40 ms apart. A seek to 2 s gives the 30
    pictures from 2 s on.
- **Negative controls:** twelve faults put in one at a time each failed a test.
  - **Ten in the core**, among them: no re-timing, no flush at the end, no reset on a seek, a B-picture
    sorted after its anchor, a let-go B-picture taking no time, and INTERPFRM or RANGEREDFRM not
    skipped in PTYPE.
  - **Two in the app.** Without the re-timing, 75 of the 80 pictures came out wrong. With B-pictures
    refused, the clip got the card.
- **Live, in `build/live-copy`:** Quick View played the clip to its end. An env-gated probe logged 80
  pictures handed to the renderer in showing order, 40 ms apart from 0 to 3.16 s. The renderer counted
  80 frames, 0 dropped and 0 corrupted. The last picture on screen was FFmpeg's last, not the one
  before it. The log held no privacy prompt. No seek was driven live; the app test covers it.
- **A test moved under it.** `ThreeWayMergeGitTests` caps the ties in its corpus, which includes
  PLAN.md, and this note made PLAN.md's own pair a tie: 11, over the cap of 10. The committed PLAN.md
  gave 10. The seeded random texts still gave their 27, so the merge had not changed, and the corpus's
  cap is now 15.
- **Checks:** `swift test` passed (6 371), and all 1 344 of the sample's pictures still match in a
  release build (15 s). `xcodebuild test` passed whole (2 889, one known issue). Both linters are
  clean. The defaults domain was unchanged by content after the suite, and the preview cache kept
  every file it held.

### Still open

Everything through M43 is shipped, and the record of it — the milestone checklists, the dated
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
