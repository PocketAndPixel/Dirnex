# Dirnex — implementation plan

A dual-pane, keyboard-first file manager for macOS in the spirit of Total Commander,
built native (Swift), with macOS-only superpowers TC never had: Quick Look, Spotlight
search, APFS clones, Finder tags, a command palette, and universal undo.

Status: **M0–M46 shipped, M47 open** (14 languages; M29's licensing is on in betas, off in stable until the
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
| File panes | AppKit `NSTableView`, and `NSCollectionView` for the thumbnail grid and Brief view (§M47), both behind `PaneSurface` | 100k rows, total keyboard control; SwiftUI still weak here |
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

### Shipped: M0 → M46 (2026-07-05 → 2026-12-19)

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
| M46 | What a film, a song or a photo holds, in Get Info, and editing it | 12-19 | **The camera, the lens and the exposure**, which the camera measured, and **RAW files**, GoPro's among them, read-only; **PDFs and apps**, read-only; **AVI, ASF, Matroska sound and WMA**, read-only, and **Matroska's, WMA's, Ogg's and WAV's tags**, not read; **a fragmented MP4**, refused; **GIF, WebP, AVIF, BigTIFF, a HEIC picture sequence** and a PNG whose metadata ImageMagick keeps as IPTC, Photoshop or `APP1` (27 of the 37 884 here), left as they are; **a cover kept in a Vorbis comment or as QuickTime's keyed artwork**; **a cover dragged from the other pane**, since Get Info is app-modal; **bundles other than `.app`, and command-line tools**; **a server's file, an archive's member and a Photos original**, which get no tab in Get Info. **Not handled**: Show in Maps in Quick View's Metadata tab, and the HDR of a film whose HEVC parameter sets are in the stream alone. **Not run live**: a save on a mounted share, a cloud placeholder's row, several fields typed into (a photo's place and zone, a song's numbers and date, a film's names and languages, the batch's picker), a Matroska rewrite's progress, Stop and pause, a cover from another app or pasted, VoiceOver on the other tags' table, and most languages |

### Next

**M47 (The thumbnail grid) is open**, asked and probed 2026-12-22, with Slice 1 (the surface), Slice
2 (sort in the View menu), Slice 3 (geometry and pictures) and Slice 4 (the grid on screen) landed
the same day, and Slice 5 (the rest of the contract: drag, drop, F2, menus), Slice 6 (the tile's size),
Slice 7 (Photos) and Slice 8 (Brief view), the last, on 2026-12-23. Closing it is next. It is §M47 below.
M46 (What a film, a song or a photo holds, in Get Info, and editing it), asked 2026-12-15, closed
2026-12-19, is archived in [docs/HISTORY.md](docs/HISTORY.md), as are M36–M45 and the 2026-11-24 pass
over what the update to macOS 27.2 broke.

The app's share of selling Dirnex (the private companion repo `dirnex-home`, milestones C1–C15) was
two milestones, **M29** (a license, and the reminder it removes) and **M30** (Report a Bug), both
shipped and archived in [docs/HISTORY.md](docs/HISTORY.md). Neither changed what Dirnex *is*: it
stays open source, fully usable without paying, and it never asks a server whether a license is
real. Before the store opens (the private repo's C12), the licensing switch goes on for stable, and
two small changes are proposed: Help ▸ Release Notes opening the website's changelog, and a "Lost
your key?" link in Settings ▸ License.

### M47 — The thumbnail grid (L)

**Asked 2026-12-22 (Oleg):** the thumbnail grid, M15's cut, as a milestone of its own. A folder of
pictures reads as a column of names: since 2026-11-11 a row draws a picture of its content, at 16 pt.
The grid is a third shape for a pane, beside the list and the tree.

**What there is today.**

- **A tab already has a shape.** `PanelViewMode` (`.list`, `.tree`) is per tab, persisted as a raw
  string, inherited by a new tab, and read back as `.list` where a build does not know it. So `.grid`
  is a new case, and an older build opens such a tab as a list.
- **`Panel` needs nothing.** Cursor, marks, filter and ranges are indexes into `displayedEntries`, and
  every row goes through `entryIndex(forRow:)` and `row(forEntryIndex:)`, with `..` as row 0. A tile's
  index can be the row's.
- **The pictures are half there.** `RowIcon` (core) decides what may be read: an item on this Mac's
  storage, with its bytes here, never a share, a server, an archive's member or a cloud placeholder.
  `RowIconLoader` (app) loads six at a time, newest first. Its key holds the size.
- **What is missing is the surface.** `FileTableViewInput` has grown from M15's 25 methods to 32, each
  taking a `FileTableView`, and 149 lines in 24 of the pane's files name `tableView`. The keys are
  decoded inside `FileTableView.keyDown`.
- **Sort has no home but the column header**, and a grid has none. `FileSort.Key.fileExtension` has
  been in the core all along, and nothing on screen reaches it.

**Probed 2026-12-22** (P0, nothing shipped), with scratch programs on macOS 27.2, over system files and
files of the home folder outside its protected folders:

- **`NSCollectionView` holds 100 000 items.** Laid out in a window that was never on screen, so this is
  layout and not drawing: 7.8 ms for the first layout, 2 ms for a reload, 0.2–0.3 ms a scroll step
  (0.44 at worst), 1 ms to jump to the end, 1–2 ms for a new width, with 34 item views made. 1 000 items
  cost the same. A layout of plain arithmetic was no faster than the flow layout in any way that
  matters, so neither is chosen for speed.
- **Quick Look's thumbnails are fast enough at tile size.** Six at a time, at 128 pt on a 2× screen,
  median for each: PNG 16 ms, JPEG 21, PDF 27, MP4 27, Swift source 49, a Nikon RAW 106, the system's
  HEIC wallpapers 316. Forty RAW files took 0.74 s in all, so a pane of about 30 tiles fills in half a
  second to a second at worst.
- **Quick Look remembers a picture for the size it was asked at.** The same size again took 1–6 ms;
  another size, smaller or larger, cost about what the first had for nearly every type. So the tile has a
  few fixed sizes and not a free slider, or every point of a drag would load the folder again.
- **`RowIconLoader`'s cache would take gigabytes.** It counts images, 4 000 of them, which is 16 MB at a
  row's size. At 128 pt a picture averages 116–374 KB by type, and at 256 pt 0.4–1.5 MB, so the same
  4 000 are 0.5–1.5 GB and 1.5–6 GB. It has to count bytes.
- **What deserves a picture depends on the size.** At row size a page of text is grey lines, which is why
  `RowIcon.isPreviewed` leaves text out. At 128 pt the first 25 lines of a source file or a README can be
  read. FLAC and MP3 files gave a picture as well.
- **A picture can come back smaller than asked.** Both M4A files answered with 16 px. Scaled up to a
  tile that is a blur, so such a file keeps its type icon.
- **Quick Look has nothing for Matroska** (0 of 3; there are 141 here), **and nothing for `.ts`** (0 of 40).
  macOS reads `.ts` as an MPEG transport stream, a movie, so today's list already asks about every
  TypeScript file on screen, at 12 ms each, and gets nothing.
- **What the home folder holds**, outside code and `~/Library`: 2 216 pictures, films and PDFs in 145
  folders, 64 of them with ten or more and the largest with 148. 1 265 are Nikon RAW and 612 JPEG.
- **Not probed:** the drawing on screen, drag and drop in a collection view, VoiceOver, and PhotoKit's
  thumbnails, which needs the Photos grant.

**Proposed:**

- **One contract, two views.** `PaneSurface` is what the pane asks of whatever draws its rows: the
  cursor's row, scroll to a row, reload all or one, the rows on screen, a row's rectangle, its name field
  and its picture, the drop highlight. `FileTableView` answers it first and the grid second. The keys are
  decoded in one place both views call, so there is one definition of what a key does. What is about
  columns (widths, header, size bars, the tree's guides) stays the table's own.
- **The grid is an `NSCollectionView`**, in the same scroll view's place, over the same row numbers, `..`
  first. §2 names `NSTableView` for the panes, and its reasons (100k rows, full control of the keyboard)
  were the ones checked above. Slice 4 adds the grid to that row of the table.
- **Where a key goes is the core's.** `GridGeometry` turns a width and a tile size into columns, a
  rectangle into row numbers and a key into the next cursor, with no AppKit in it.
- **The keys:** ← and → move one tile, ↑ and ↓ one line, Home, End and Page Up/Down as in the list.
  Everything else is unchanged: Space marks, typing filters, Return opens, F-keys act. Under a full-size
  Quick View an arrow still steps one file.
- **A tile** shows the picture, the name on up to two lines, and what a row shows: the mark, the cursor's
  color, the file color, a hidden file's dim, tag dots, the cloud badge and Git's letter. Size and date
  stay in the list.
- **A plain click never marks**, as in the list. A drag that starts between tiles draws a rectangle and
  marks what it covers, as one undo step.
- **The size of a tile is app-wide**, like Row height, in a few steps. ⌘+, ⌘− and ⌘0 change it while the
  grid has the focus and no preview is up; with one up they zoom the preview, as now.
- **View ▸ Show Icon Previews rules both shapes**, and `RowIcon`'s limits on what may be read stay as they
  are. A grid over a server, a share, an archive or files not downloaded shows type icons.
- **Out of scope:** size bars, folder grouping, columns under a tile, a picture for a file on a server or
  a share, a frame from a Matroska film (Quick View's decoders could draw one, a pass of its own), and
  the filmstrip in Quick View, which stays under *Still open*.
- **Slices:**
  1. **The surface** (app). `PaneSurface`, the keys decoded once, and the pane talking to the surface
     instead of the table. Nothing changes on screen. *Exit:* outside the table's own files no pane file
     names `tableView`, and the app suite passes with its tests unchanged but for renames.
  2. **Sort in the View menu** (core, then app). Sort By ▸ Name, Extension, Size, Date, and the
     direction, as commands, so ⌘K and Settings ▸ Shortcuts have them too. *Exit:* each sorts the
     list from the menu and from ⌘K, the header's arrow follows, and the tab comes back in it.
  3. **Geometry and pictures** (core, then the loader). `GridGeometry` with its tests, `RowIcon` told the
     size it is for (text and sound in; `.ts` out, which the slice turned down), and the loader's cache counted in bytes. *Exit:* a
     walk through 4 000 pictures at 256 pt stays under the budget.
  4. **The grid on screen** (app). View ▸ Grid beside Tree View, either one turning the other off, the
     tiles, the cursor, the marks, every key and click, per tab and restored at launch. *Exit:* F3, F5,
     F6 and F8 on marked tiles, in a folder of RAW files and in one of 100 000 files, with no mouse.
  5. **The rest of the contract** (app). Drag out, drop on a folder's tile and on the pane, F2 in the
     tile, the context menu, Force Click, the tag and Open With menus at the tile, Quick Look's zoom, and
     the marking rectangle. *Exit:* each works on a tile as on a row.
  6. **The size of a tile** (core, then app). The steps, the three keys and Settings ▸ Panels.
  7. **Photos** (probe, then app). PhotoKit's own thumbnails, which would also give the list its pictures
     there. The probe first: whether a thumbnail comes with the network refused, so that scrolling never
     downloads an original.
  8. **Brief view** (core, then app). Names in columns, filled downwards and scrolled sideways, Total
     Commander's other shape. It needs the surface and a second geometry, and little more.

**Decided here, and cheap to reverse:** tile size app-wide and not per tab; no key for the grid itself,
as Tree View has none, since Settings ▸ Shortcuts can give either one.

**Decided (Oleg), 2026-12-22:** **Brief view stays in this milestone, as its last slice.** The ask named
the grid alone, while M15 called the two and the surface one unit. The surface is the cost, and Slice 1
pays it either way. So Slice 1 shapes `PaneSurface` for a view that fills downwards and scrolls sideways
too, and not for the grid alone.

**Slice 1, app pass (2026-12-22).** A pane now asks a `PaneSurface` for everything about its rows, and
`FileTableView` is the one view that answers (`FileTableView+Surface`). What a key or a press means is
decoded once, in `PaneSurface+Keys`: a view calls `takesKey` and `takesPress` and keeps what they leave.
`FileTableViewInput` is `PaneSurfaceInput`, 34 methods taking `any PaneSurface`. Nothing changed on
screen, and the core is untouched.

- **The exit criterion is a test.** `PaneSurfaceRuleTests` reads the sources. Six pane files may name
  `tableView`: `+Table`, `+TableDragDrop`, `+Columns`, `+SizeBarColumn`, `+TreeGuides` and `+Density`.
  `PanelViewController.swift` may on two lines, where the table is made and where it is handed out as
  `surface`. No other file in the app names `FileTableView` or a pane's `tableView`. It is a test because
  a pane drawn as a grid keeps its table off screen, so a line left talking to it would compile, run and
  do nothing anybody sees.
- **A row is a position and not a place.** `visibleRows` is a range and `rect(ofRow:)` a rectangle, and
  nothing says that rows run downwards, so a grid and Brief view both fit. How far Page Up goes is the
  view's answer (`pageStep`).
- **Two reports are new in the contract**: the cursor moved, and a double-click. They were the table's
  delegate method and its action. `NSTableView` reports a move the pane made as well as the user's own,
  and `PaneSurface.placeCursor` says that a view which does not has to.
- **The drop highlight is not in the contract**, though the proposal named it. The view a drop arrives
  through draws its own, from `dropPlan`'s row, and nothing else asks for it. What a drop does is now
  `performDrop`, and what a dragged row carries `dragWriter(forRow:)`, both without a table.
- **Kept:** the names `syncCursorToTable`, `reconcileCursorFromTable` and `focusTable`, at about 130
  places, to leave the change readable; and `dropPlan`'s `NSTableView.DropOperation`, which the drop
  tests pass.
- **`PaneKeysTests` was written first and passed on the old code**, 33 keys by the calls each makes. The
  same keys then run on `PlainSurface`, a view that is no table. The existing tests changed by renames.
- **Negative controls:** seven faults in one build. Six failed the test meant for them. The seventh, a
  double-click arming the Force Click, passed, and nothing had covered it before this slice either.
  `PanePressTests` now does, and fails with it.
- **Found, and fixed here:** two links from this plan to its own M47 heading, committed with the plan,
  failed the core suite (NOTES.md ▸ Fixtures and shared state). They are plain `§M47` now.
- **Checks:** SwiftFormat and SwiftLint clean; core 6899 tests in 727 suites; app 3139 tests in 496
  suites, without the live suites, since no remote code changed.
- **Run live**, in `build/live-copy`: the arrows, Home, End and Page Down, Space with a folder's size
  landing in its row, typing to filter and Escape, Tab, a double-click, Backspace, F2, the tree's ← and →
  with its guide, the size bars, Quick View following the cursor, and F5 on two marked files.
- **Not run live:** a drag out and a drop, ⌘-click and ⇧-click, Force Click, the context menu, the tag and
  Open With menus, a click on a tree's triangle, the ⌘-hold name and the ⌥ tap, and a full-size Quick
  View's arrows. Tests cover the clicks, Force Click, `dropPlan` and the ⌘-hold name.
- **Next:** Slice 2, sort in the View menu, which needs nothing from this one.

**Slice 2, core and app (2026-12-22).** View ▸ Sort By holds Name, Extension, Size, Date Modified,
Ascending and Descending, as six commands (`SortCommand`), so ⌘K, Settings ▸ Shortcuts and AppleScript
have them too. A header's click and a command are one path, `sortRows(by:)` in
`PanelViewController+Sort`. The strings are in all 14 languages.

- **Decided on the way, and cheap to reverse:**
  - *Picking the key a list is already in turns it around*, as a second click on its header does.
    Ascending and Descending say which way and never turn, so a script that needs one order runs a key
    and then a direction.
  - *No default shortcuts.* Total Commander's ⌃F3 to ⌃F6 are macOS's own keys for moving the focus.
  - *An item has its column's name*, so over Recents the date item reads Last Opened. Extension has no
    column, so while it rules no header shows an arrow, and the menu's tick is the only sign.
- **Probed, and fixed here: the core's extension order was wrong in three ways**, which nothing on
  screen had reached before. `a.JPG` came after `c.jpg`, folders were ordered by whatever followed a dot
  (`2024.03.01` before `2024.02.10`), and 100 000 files took 1.31 s against 0.59 s by name. `ExtensionOrder`
  groups by extension without its case and sorts each group by name, in 0.60 s. A folder has no extension,
  dot or not, and a package has. In the home folder 483 of 3 463 subfolders have a dot in their name.
- **An order asked for is not yet the order on screen**, since a sort runs off the main thread. Sort by
  Size and then Sort in Descending Order from one script turned around the order before both. So a tab
  keeps what it was asked for (`requestedSort`), and the next pick, a re-list, a folder opened at once and
  a new tab all start from `currentSort` (NOTES.md ▸ Reloading and the row model).
- **A pick made during a rename is kept.** A sort must not land under an open name field, which would drop
  what was typed. The header's click checked for one and then forgot the pick. It now runs when the field
  closes.
- **Negative controls:** ten faults in the core and fifteen in the app, each in one build. All failed
  the test meant for them but one: a header that never sorts downwards passed, because the test only
  clicked it on the way up. It clicks both ways now.
- **Checks:** SwiftFormat and SwiftLint clean; core 6911 tests in 729 suites; app 3153 tests in 498
  suites, without the live suites, since no remote code changed.
- **Run live**, in `build/live-copy`: Extension, Size, Date Modified and Descending from the menu, with
  the arrow; Sort by Date from ⌘K; a header's click and then the same key from the menu; two commands in
  one script, and a new tab in the same one; and a relaunch, which brought back a tab by extension and
  one by size, both descending.
- **Not run live:** Sort by Name, and the other five from ⌘K, which take the same path; the ticks and
  Recents' title, which tests cover on the menu's own items; a pick during a rename, which a test covers;
  a key given in Settings; the menu in another language; and a
  folder of 100 000 files in the app.
- **Next:** Slice 3, geometry and pictures.

**Slice 3, core and app (2026-12-22).** `GridGeometry` (core) turns a width and a tile into columns, a
row into its rectangle, a rectangle or a point into rows, and an arrow into the next cursor. `RowIcon` is
told the side of the square a picture is for, and from 64 pt every file is asked for one. `RowIconCache`
(app) holds the loader's images to 128 MB. The grid is not on screen yet, so the list is all that shows.

- **The exit criterion, measured and pinned.** The shipped loader walked 4 000 different JPEGs at 256 pt
  on a 2× screen, 12 at a time: the process peaked at 146 MB, with the last 191 pictures (127 MB) kept.
  At 128 pt it was 146 MB and 762. `RowIconCacheTests` holds the same walk with made-up pictures.
- **Decided on the way, and cheap to reverse:**
  - *Every file is asked from 64 pt, not only text and sound.* Quick Look draws a README, which has no
    type, a Word document's first page and a font too, and says no in a millisecond or two. Below 64 pt a
    page is grey lines (looked at from 16 to 96 pt).
  - *`.ts` stays in*, against the plan. A real recording gets a picture and has one in the list today. P0
    had only met TypeScript, which costs 5 ms to be told no.
  - *A text file macOS has no picture for is asked again as plain text*, once its first 8 KB read as text:
    TypeScript, `.css`, `.yml`, `.toml`, `.ini`, Go, Rust, Kotlin. Without it half of a source folder
    would be pages and half icons.
  - *HTML, XML and web archives over 2 MB keep their type icon.* Quick Look loads the whole file: 1.9 s
    for 4 MB, 11.7 s for 16 MB, 36 s and 7 GB of memory for 305 MB.
  - *A picture smaller than asked is drawn a pixel to a point.* One that is not an image and would not
    fill half the square, a song's small cover above all, keeps its type icon.
  - *↓ over a last line too short to have a tile below goes to its last tile*, and ← and → run on from
    one line to the next.
- **Found, and fixed here:** the list drew a 16-pixel image at 8 points on a Retina screen.
- **`NSCache` stayed.** Its limit is documented as not strict, and over 4 000 pictures it never went past
  it and dropped the least recently used first (NOTES.md ▸ Previews: Quick Look, PDF and images).
- **A page's picture asks the network for nothing**: HTML, XHTML, SVG, Markdown and a web archive naming
  images on a local server made no request to it.
- **Negative controls:** eighteen faults in the core and five in the app, over two builds each. All failed
  a test meant for them, but the budget test failed only on its precondition, since it priced the pictures
  with the cache's own arithmetic. It counts the bytes itself now, and fails on the budget.
- **Known limits:** a sound without a cover is Quick Look's grey note, and so is a FLAC with one, which
  macOS does not read. A long Word document is slow, 3.7 s for a 93 KB one that unpacks to 3 MB. ↓ and
  then ↑ over a short last line does not come back to the column it left.
- **Checks:** SwiftFormat and SwiftLint clean; core 6933 tests in 730 suites; app 3160 tests in 499
  suites, without the live suites, since no remote code changed.
- **Run live**, in `build/live-copy`: the list over small and large images, films, a `.ts` recording beside
  a TypeScript file, text and sound; and 4 000 photographs scrolled to the end.
- **Not run live:** anything at a tile's size, which nothing on screen asks for until Slice 4; the loader's
  tests and the walk above cover it. View ▸ Show Icon Previews off, and an evicted cloud file, which tests
  cover.
- **Next:** Slice 4, the grid on screen.

**Slice 4, core and app (2026-12-22).** View ▸ Grid View turns a tab into tiles and back. `GridPaneView`, an
`NSCollectionView` over the list's own row numbers, is the second view to answer `PaneSurface`, and
`FileTileView` is a tile. The core gained one function, `GridGeometry.offset(keeping:…)`, and the command. The
title and its search words are in all 14 languages.

- **The exit criterion, run live**, in `build/live-copy`: F3, F5, F6 and F8 on two and three marked tiles, in
  a folder of 40 Nikon RAW files and in one of 100 000 empty files, with the copies, moves and deletes checked
  on disk and both deletes undone. The cursor and the marks were moved by keys. The four F-keys were pressed
  as the function bar's buttons or as commands, since a background app is sent no F-key.
- **The keys, the marks and the commands are the pane's.** The grid adds the arrows. Beside the two commands
  and what swaps the views, one file asks whether the pane is a grid: the size bars, which a grid does not
  draw. `PaneSurfaceRuleTests` holds the grid to the rule it holds the table to.
- **Decided on the way, and cheap to reverse:**
  - *The cursor is the view's own and not the collection view's selection*, which a click on empty space
    clears and a reload drops.
  - *One tile size for now*, a picture of 128 pt in a tile of 144 × 180. Slice 6 adds the steps.
  - *The badges sit at the end of the name's first line*, in a row's order. A file without any has the tile's
    whole width for its name.
  - *A click scrolls nothing*, so the tile stays under the pointer.
  - *A new number of columns keeps the cursor's line where it was on screen*, or the first line there when the
    cursor is out of view. Left to itself the view showed other files, a thousand lines away in a large
    folder.
  - *A picture that fills its corners gets a hairline in the light appearance* (`PictureEdge`). Without it a
    text file was its first lines loose on a white pane, and an empty one was nothing but a name. A logo with
    a shape of its own gets none, and neither does a row.
- **Found on the way, and fixed here:**
  - A scroll right after a reload stopped at the last folder's height.
  - F2 on a tile left a rename open that no field could end, which would have held back every refresh of the
    pane. It does nothing until Slice 5.
  - A tab not listed yet, on the folder already on screen but in the other shape, showed the rows that view
    had last drawn.
  - An icon standing in for a picture was drawn at 32 pt in a square of 128.
- **Negative controls:** twenty-five faults in the app and three in the core. All but two failed a test meant
  for them. One was the unlisted tab above, which has its own test now. The other showed that a line was not
  needed: AppKit ends an open rename, keeping the name typed, when the list leaves the window. The line is
  gone, and the test types a name.
- **Measured** with 100 000 files in the Debug build: the main thread's longest stall over Home, End, Page Up
  and two marks was 168 ms in the grid and 146 ms in the list.
- **Known limits:** a tile does not show an SMB share's comment, which a row does.
- **Found, and left alone:**
  - A tab that was restored and never opened is saved again without its cursor and marks, in any shape.
  - `HoverExpansionTests` fails when its suite is run alone and passes in the full run, on the commit before
    this slice too. The cause was not looked for.
- **Checks:** SwiftFormat and SwiftLint clean; core 6936 tests in 730 suites; app 3199 tests in 504 suites,
  without the live suites, since no remote code changed. The app run before that one failed five of Slice 3's
  tests, four of them on a cache of their own that had lost its entries. Nothing in this slice touches that
  cache. The test process had been sent a memory-pressure warning during that run, and none came during the
  green one. That is the likely cause, not a proven one (NOTES.md ▸ Testing).
- **Run live** as well: the tabs, their marks and the cursor back after a relaunch, Return into a folder and ⌫
  out, typing to filter and Backspace, hidden files, Quick View beside the grid, a click, a double-click, the
  tree and the grid turning each other off from the menu, and the light and the dark appearance.
- **Not run live:** ⌘-click and ⇧-click, ⌘A, Escape, a window resized with the cursor deep in a folder, the
  hover over a cut name, the badges' tooltips, tag dots and the cloud badge on real files, a server, an
  archive and Photos as a grid, VoiceOver, and the menu in another language. Tests cover the clicks, ⌘A,
  Escape, the resize and the hover.
- **Next:** Slice 5, the rest of the contract.

**Slice 5, core and app (2026-12-23).** What the mouse and F2 do on a row they do on a tile. The grid reads its
own presses (`GridPaneView+Presses`), since a collection view has no tracking loop to do it, and turns one into
a click, a drag, a Force Click or a rectangle. What a drag carries, what a drop would do and how a rename ends
stay the pane's. The core gained `Panel.markSweep(over:base:flipping:)`.

- **The exit criterion, run live.** Oleg ran Force Click and drags to and from a mounted SMB share on
  macOS 27.2. The rest ran in a clone of the CI VM (macOS 26.6.2): F2 with a name
  long enough to grow the field and a scroll away and back in the middle of it; tiles dragged to the other pane,
  onto a folder's icon in the list and, four marked ones, to Finder; a drop with ⌥ held; a row dropped on a
  folder's tile and a file from Finder on the pane; the rectangle plain, with ⌘, past the bottom edge, given up
  with Escape and undone; the context menu from a right-click and a ctrl-click; and ⌃T on a tile scrolled out
  of view. Files were checked on disk.
- **Found live, and fixed here: a drop on a picture was lost.** `NSImageView` signs up for drags by itself, and
  AppKit gives a drag to the deepest view that did. **The list had it too**: a file dropped on a folder row's
  icon went nowhere, where one on its name went in, and a folder dragged into the sidebar lost its place over
  an icon. `leaveDropsToTheViewBelow()` is called on all of them now. Every test had passed, because a test
  calls the grid's drag methods itself.
- **Decided on the way, and cheap to reverse:**
  - *The name's field is the grid's own, over the tile, and not the tile's.* A tile scrolled away takes its
    field along and gives the file half a name, where the list keeps the row. It is one row for a short name,
    which Oleg asked for after trying it with two, and grows as far as a long one needs, over the tiles below.
  - *A drag starts after 4 points*, and carries the tile's picture without the cursor's fill. A marked set is
    the grabbed tile's picture with AppKit's count on it, as in the list.
  - *A Force Click is answered when the button comes up*, as in the list.
  - *A rectangle adds to the marks there were*, as a ⇧-click does, and with ⌘ flips what it covers. The cursor
    stays, `..` is left out, and it is one step to undo.
  - *A drop lights the folder's tile, or a border around the pane.* Within 28 pt of the top or bottom edge the
    grid scrolls, up to 1 200 pt a second.
  - *⌃T, Open With and Share open at the cursor's row and bring it into view first*, in the list as well.
- **Negative controls:** thirty faults in the app and two in the core. Twenty-one of the app's failed a test at
  once. Four showed a test that was too weak, which are fixed. Five showed code nothing needed, all in the
  name's field, and it is gone.
- **Checks:** SwiftFormat and SwiftLint clean; core 6940 tests in 731 suites; app 3267 tests in 509 suites,
  without the live suites, since no remote code changed.
- **Not run live:** the VM's part of the list above on macOS 27.2, Quick Look's zoom as it moves (the panel
  opened, and a test holds the frame it is given), Open With and Share at a tile, a drag from a tile of a file
  inside an archive or on a server Dirnex itself is connected to, and the tooltips and VoiceOver on an open
  name.
- **Next:** Slice 6, the tile's size.

**Slice 6, core and app (2026-12-23).** A tile comes in five sizes, with pictures of 64, 96, 128, 192 and
256 pt, app-wide and saved. ⌘+, ⌘− and ⌘0 step through them, and so does Settings ▸ Panels ▸ Thumbnail size.
`GridTileSize` (core) holds the steps, `TileZoom` (app) is what the keys act on, and `GridMetrics` works a
tile out from its size. The new texts are in all 14 languages.

- **Probed first:**
  - *A name needs more room than a small picture gives.* Of the 4 117 pictures, films and PDFs on this Mac, 7%
    fit on one line at 64 pt, 31% at 96, 51% at 104 and 61% at 128. A camera's names need 98 pt. So a name
    gets at least 104 pt, and the tiles of 64 and 96 pt are both 120 pt wide.
  - *Every size takes Quick Look about as long*: six at a time on a 2× screen, 0.3–0.4 s for 40 JPEGs, 0.3–0.6 s
    for 40 Swift files and 0.5–0.7 s for 30 RAW files, at 64 pt as at 256. So each step would have shown
    type icons for that long. The picture already loaded at another size stands in instead.
- **Decided on the way, and cheap to reverse:**
  - *The keys are the preview's while one is up*, one that cannot zoom too, and nobody's while Quick Look's own
    panel is up. Otherwise they are the grid's if it has the keyboard, a name open for typing included.
  - *The commands are the ones Quick View had*, ids and all, since shortcuts and translations hang on those.
    Their menu items left Quick View's indented group for one of their own below it.
  - *The cursor's line keeps its place on screen*, and a tile that was wholly in view still is when it has
    grown. A rename in progress goes on, and a marking rectangle ends.
  - *The largest picture loaded stands in*, for a tile only and never for a row, and only with enough pixels.
  - *Settings says "Thumbnail size"*, since nothing on screen says "tile", in a menu and not in segments:
    five names are too wide for those in most languages.
- **Found, and fixed here:**
  - *`HoverExpansionTests` failed by the order the tests ran in*, which Slice 4 had left alone and which now
    turned a full run red. A table asked what is under a point answers itself while no event is in progress.
    The suite moves the pointer first now (NOTES.md ▸ Windows, sheets and key events in a test).
  - *A test's own preferences resized other suites' grids*, since a pane observed the change from any object
    (NOTES.md ▸ Fixtures and shared state).
- **Negative controls:** eleven faults in the core and twenty-two in the app. Three of the app's passed at
  first, each showing a weak test: tiles filled before the pane had moved, seen only deep in a folder; the open
  name's height over its tile; and the keys while another view has the keyboard. All fail now. One in the core
  made a test loop forever, which it cannot do any more. With another size as the default, only the two tests
  that state the default fail, so no test depends on the size a developer uses.
- **Known limits:** a badge takes its room from the name's first line, so in the two smallest sizes a camera's
  name beside one wraps before its extension ends. ⌘+ over a list does nothing.
- **Checks:** SwiftFormat and SwiftLint clean; core 6951 tests in 733 suites; app 3287 tests in 512
  suites, without the live suites, since no remote code changed.
- **Run live**, in `build/live-copy` over generated pictures and text files: all five sizes in both panes, both
  ends of the steps, reset, the preview zooming while the tiles stay, the menu item, the Settings menu, a
  relaunch, the light and the dark appearance, and Settings in German.
- **Not run live:** the three keys pressed by a hand, since a background app is sent no such chord; the
  stand-in during a step, too short for a screenshot; a size changed during a rename or a rectangle; and a
  folder of RAW files at 256 pt. Tests cover the keys' target, the stand-in, the rename and the rectangle.
- **Next:** Slice 7, Photos, which opens with its probe: whether a thumbnail comes with the network refused.

**Slice 7, core and app (2026-12-23).** A photo in the Photos library is drawn with the library's own picture of
it, in a row and in a tile. `RowIcon.photo` (core) says which files, `PhotosBackend.assetIdentifier(at:)` which
asset a row is, and `PhotoKitLibrary+Pictures` asks PhotoKit with the network refused. `RowIconLoader` keeps and
hands them out as it does Quick Look's.

- **Probed first**, over the 25 photos in the library, 2 of them edited (NOTES.md ▸ iCloud Photos):
  - *A picture comes with the network refused, in about 2 ms at every size of tile*, where Quick Look takes 21 ms
    for a JPEG.
  - *PhotoKit gives no fewer than 64 pixels*, twice what a row asks for, so `RowIcon.pictureSize` fits a picture
    that came larger than asked.
  - *It comes for an original that is only in iCloud too, and leaves it there.* Probed that evening on a video
    Oleg had just taken on an iPhone: a full-size picture at every size of tile, and ten seconds later the
    original was still refused without the network. No still photo could be caught in that state, because Photos
    fetches a new photo's original by itself within a minute (NOTES.md).
- **Decided on the way, and cheap to reverse:**
  - *An edited photo is drawn as it was taken.* The row is the original, which is what F3 shows and F5 copies.
    The edited picture stands in if the library has only that one here.
  - *A row's asset is read from the last listing and not from the library as it is now.* Otherwise every change
    to the library would cost the folder's names again for each picture, and iCloud bringing in new photos is
    one change after another. The pane lists again by itself after a change.
  - *A photo with no picture is asked for again once the library has changed*, since a photo that is syncing can
    be listed before its picture is here. Any other file's miss is kept for the session.
  - *A Live Photo's movie has the photo's picture.* A folder and an album keep the plain folder.
  - *The app has one Photos backend and not one a window*, so that the loader finds the listing a row came from.
- **Negative controls:** six faults in the core over two builds and eight in the app over three. One in the app
  passed at first: a photo with no picture asked for again at every drawing. The test had counted the questions
  before any had been asked. It counts loads as they start now, and fails.
- **Checks:** SwiftFormat and SwiftLint clean; core 6959 tests in 734 suites; app 3295 tests in 513 suites,
  without the live suites, since no server code changed. One test was made stricter after that app run, and its
  suite passed again on its own.
- **Run live**, in `build/live-copy` started from Terminal for its grant, with a probe that reported counts and
  not pictures: two tabs restored on the library, then the largest month and an album, each as a grid beside a
  list. All 8 originals and all 4 had their pictures, at the row's size and, for the month, at all five sizes of
  tile. None was asked of Quick Look. A reported library change loaded none of them again.
- **Seen by Oleg** the same evening in `build/debug-dd`, on photos and a video taken on an iPhone with the folder
  open as a grid: each new tile came with its type icon and got its picture by itself about 5 seconds later.
- **Not run live:** a still photo whose original is only in iCloud, a month with more photos than fit on screen,
  the hairline in the light appearance, an edited photo looked at beside its edit, and a photo among a search's
  results.
- **Next:** Slice 8, Brief view.

**Slice 8, core and app (2026-12-23).** View ▸ Brief View turns a tab into names in columns, filled downwards and
scrolled sideways, and back. `BriefGeometry` (core) is `GridGeometry` turned on its side, both behind
`PaneGeometry`. `GridPaneView` draws both shapes, so the keys, the mouse, drag and drop, F2, marks and badges are
the grid's code: its `brief` holds the measures (`BriefMetrics`), or nothing for tiles.

- **Probed first**, with scratch programs on macOS 27.2 (NOTES.md ▸ Collection views):
  - *The view grows sideways only under a flow layout that scrolls sideways*, so `GridPaneLayout` is one, for that
    alone. 100 000 names in columns: 6.4 ms for the first layout, 2.9 for a reload, 2.2 to jump to the end.
  - *The longest of 100 000 names* costs 1 117 ms to find by drawing and 7 ms by the font's own advances
    (`FileNameRuler`).
  - *Longest names on this Mac*: the median folder of code has 187 pt and of the home folder 218, and a tenth of
    those have over 318 and 411. So a column needs a limit.
- **Decided on the way, and cheap to reverse:**
  - *One width for every column*, the longest name's in bold plus room for one badge, and never over half the
    pane, so two columns always fit. It is the folder's and not the filter's, so typing does not move the columns.
  - *It scrolls by whole columns*, for a key and for a notch of a wheel. A swipe up or down is turned sideways
    point for point, and can end between two.
  - *Rows are as high as Settings' Row height says*, icons with them, and ⌘+, ⌘− and ⌘0 do nothing.
  - *8 pt between columns*, which is where a marking rectangle can begin.
  - *No shortcut*, as Tree View and Grid View have none. Older builds open such a tab as a list.
- **Found, and fixed here:**
  - *The grid lost the cursor's line when the pane got too narrow for its column*, since Slice 4.
  - *With scroll bars that take room, a long list had no vertical one after Brief view.*
  - *A pane half a point wider than a whole number had a scroll bar with nothing to scroll.* Only the run in a VM
    showed it, where the panes are 420.5 pt wide.
  - *A swipe that began with the fingers at rest scrolled nothing*, which is how most begin. AppKit keeps a swipe
    whose start it was handed, so each is given to one side at its first movement (`SidewaysScroll`).
  - *A modified file's name was cut off beside its badge*, with half the pane empty: hence the badge's room.
  - *A notch of the wheel went into the last tenth of a point* when the view was a little off a column.
- **Negative controls:** eight faults in the core and about 28 in the app, all caught in the end. Of those that
  passed at first, two showed a weak or missing test, and the others code that did nothing, which is gone.
- **Known limits:** beside more than one badge the longest name can still be cut off, and its tooltip has it all.
  Arabic, Hindi, Thai and joined emoji get wider columns than they need. Finding the longest name should add
  about 7 ms to a reload of 100 000 files, by the probe and not measured in the app.
- **Checks:** SwiftFormat and SwiftLint clean; core 6973 tests in 735 suites; app 3344 tests in 517 suites,
  without the live suites, since no server code changed.
- **Run live**, by posted events in a clone of the CI VM (macOS 26.6), with scroll bars always shown: arrows, Page
  Down, Home and End; the wheel; swipes both ways, with the fingers at rest first and with momentum; Space, a
  filter, F2 with a long name, given up; the marking rectangle; a file dragged to the other pane, onto a folder,
  and held at the right edge until the pane scrolled; the menu item and its tick, ⌘K, all four shapes in turn, a
  smaller window, tall rows, the tooltip, a relaunch and German. On this Mac (27.2), a restored window only, in
  the dark and the light appearance.
- **Not run live:** a trackpad under a hand; F2 carried through; a drag held at the left edge, or to and from
  Finder; Quick View over it; VoiceOver; a folder of 100 000 files; and any place but local folders.
- **Next:** closing M47, whose last slice this is.

### Still open

Everything through M46 is shipped, and the record of it — the milestone checklists, the dated
passes that landed outside a milestone of their own, and the reasoning behind every decision — is in
**[docs/HISTORY.md](docs/HISTORY.md)**, which also tells how everything else on this list came off
it (HISTORY.md ▸ the follow-on log). M36–M40 took up the items in the table's *undone* column that
were left by choice; what is still open, rather than merely imaginable, is the list below. The column
itself stays as each milestone's record.

- **A thumbnail filmstrip in Quick View** — M39's cut, left here because it is a second file list. The
  first of its two halves is M47's: once a pane's rows are drawn through `PaneSurface`, a strip of
  one line is another geometry over the same listing. What it adds of its own is a second list on
  screen at once with the same cursor, which nothing in M47 needs.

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
| M47: the grid becomes a second pane. A key, a refresh or a drop gets handled in one view and not the other, and the two drift apart, which is what M15 cut the grid to avoid | `PaneSurface` lands first, alone, with nothing new on screen, so the list's own tests are its oracle. The rows keep one index space, and the keys are decoded once. The tell in Slice 1 is a test changed by more than a rename; after it, a branch on the grid in a pane file that is not the grid's |
| M47: scrolling a grid reads what nobody asked to read: a cloud drive downloaded a tile at a time, a RAW file fetched off a share, a photo's original out of iCloud | `RowIcon` stays the one rule for what may be read, and a tile's size widens only which types get a picture, never where from. Slice 7 starts by proving a thumbnail comes with the network refused. The tell is a new caller of `QLThumbnailGenerator`, or a dataless file whose blocks appear after a scroll |

## 7. Open questions

**None open.** M47's, whether Brief view belongs in it, was answered the day it was asked, 2026-12-22
(§M47). Before it, M25's was the last, and it closed on
2026-08-29. Every question this plan asked since M0, and how each one closed, is in
[docs/HISTORY.md](docs/HISTORY.md) ▸ **The questions the plan asked**.
