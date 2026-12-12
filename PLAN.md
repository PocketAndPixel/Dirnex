# Dirnex — implementation plan

A dual-pane, keyboard-first file manager for macOS in the spirit of Total Commander,
built native (Swift), with macOS-only superpowers TC never had: Quick Look, Spotlight
search, APFS clones, Finder tags, a command palette, and universal undo.

Status: **M0–M44 shipped** (14 languages; M29's licensing is on in betas, off in stable until the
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

### Shipped: M0 → M44 (2026-07-05 → 2026-12-10)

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
| M44 | Windows Media in Quick View | 12-10 | **WVC1**, VC-1's advanced profile, with interlacing and most of the patents still live; **WMV1, WMV2 and MS-MPEG-4 v3**, codecs of their own, so the ASF sample keeps the card; **WMA Pro, Lossless and Voice**; **multires**, which FFmpeg 9.1 reads and never uses, so nothing could check ours, and **sync markers**; **STRUCT_C's reserved bits set the way older WMV3 streams set them**, refused rather than decoded wrongly; **WMV3 in an AVI**, which AVI's codec table lacks and no file here holds. **Not tested**: a sound frame begun in one ASF object and finished in the next. **Not run live**: the sound of any WMA file, the 1440p sample's smoothness in a window nothing covers, a seek in a B-picture clip, and the four main-profile tools, which the app tests play |

### Next

**M45 is open** (below). M44 (Windows Media in Quick View), asked 2026-12-09, closed 2026-12-10. It
is archived in [docs/HISTORY.md](docs/HISTORY.md), as are M36–M43 and the 2026-11-24 pass over what the
update to macOS 27.2 broke.

The app's share of selling Dirnex (the private companion repo `dirnex-home`, milestones C1–C15) was
two milestones, **M29** (a license, and the reminder it removes) and **M30** (Report a Bug), both
shipped and archived in [docs/HISTORY.md](docs/HISTORY.md). Neither changed what Dirnex *is*: it
stays open source, fully usable without paying, and it never asks a server whether a license is
real. Before the store opens (the private repo's C12), the licensing switch goes on for stable, and
two small changes are proposed: Help ▸ Release Notes opening the website's changelog, and a "Lost
your key?" link in Settings ▸ License.

#### M45 — MS-MPEG-4 v3, WMV1 and subtitles in Quick View (L)

**Asked 2026-12-10 (Oleg):** which of what M44 left undone is the most useful for the least effort.
MS-MPEG-4 v3, then WMV1, was the answer, and he asked for subtitles in the same milestone, which M42
left undone. Opened the same day with its probes: the corpus, FFmpeg's encoders and tables, the
sources and patents, and what each player does with subtitles today.

**Why none of it plays.**

- **MS-MPEG-4 v3 and WMV1.** The ASF and AVI readers both read the file, but VideoToolbox opens no
  session for `MP43` (§M44 ▸ Probed) and the core has no decoder, so the card reads "MPEG-4 v3".
  WMV1 is the same.
- **Subtitles.** The Matroska reader knows a subtitle track's kind (`MatroskaTrack`) and nothing reads
  its blocks, so the core's player draws none. AVKit's player is given an MP4's text tracks, but the
  header offers no choice of them and nothing decides which shows.

**Probed 2026-12-10** (P0, nothing shipped):

- **The corpus.**
  - **MS-MPEG-4 v3 is the ASF sample alone:** 1920×1280 at 25 fps, 53.8 s and 7.3 Mb/s, with WMA v2
    at 48 kHz in stereo beside it, which M44 decodes. It holds 112 I- and 1 232 P-pictures, a key
    picture every 12. Every key picture is one slice, and the pictures take three of the six
    run-level table choices.
  - **No file here holds WMV1 or DivX 3.** The nine AVIs on this Mac and both shares are eight Xvid
    and one H.264. So WMV1 has FFmpeg's encoder and nothing else.
  - **Subtitles are inside the files.** Of 628 video files on this Mac and both shares (526 Matroska,
    50 MP4, 39 MOV), 442 Matroska files and 4 MP4s carry subtitles:
    - 1 931 SubRip tracks, 499 PGS (pictures), 12 ASS, and 26 `mov_text` in the MP4s;
    - 440 of the 446 have a text track, and 6 have pictures only;
    - most carry 2 to 5 text tracks, Russian (1 329) and English (892) far ahead of the rest;
    - 184 mark a text track default, and 66 carry a forced one;
    - no subtitle file sits beside any of them (`.srt`, `.ass`, `.ssa`, `.sub`, `.idx`, `.sup`, `.vtt`).
  - **One film's English SubRip track:** 1 750 cues of one or two lines, 30 with italics and no other
    markup.
- **FFmpeg.**
  - It decodes the sample's picture at 1 110 pictures a second on one thread.
  - **Its encoders write both:** `msmpeg4` (v3, tagged `MP43`) and `wmv1`, into AVI and ASF. Their
    pictures take the sample's header choices: key pictures of one slice, DC table 1, vector table 1,
    run-level tables 0 to 2. So the fixtures come from FFmpeg, as M43's did, and none needs minting.
    (Some did: neither FFmpeg's encoder nor the sample ever sets AC prediction, ▸ Slice 1, core pass.)
  - **No byte-for-byte bar.** Neither codec defines its inverse transform in integers, and FFmpeg's own
    IDCTs part on the sample's first 10 s: simple against int by 64 dB on average and 53 at worst,
    simple against faani by 68 and 59. So the bar is M43's kind, relations in decibels with FFmpeg's
    IDCTs.
- **Tables.**
  - **MS-MPEG-4's six run-level tables are already here.** Four are its own, and they are VC-1's low-
    and high-motion coding sets code for code (checked against `VC1CoefficientCodes`). The other two
    are MPEG-4's intra and H.263's inter tables, which `MPEG4Video` holds. (They are VC-1's mid-rate
    sets too, ▸ Slice 1, core pass.)
  - The intra macroblock code, the DC codes and WMV1's four scans already come into `VC1Video` from
    `msmpeg4_vc1_data.c`.
  - **New:** the inter macroblock code (128 entries), two motion vector tables of 1 100 codes, and
    WMV1's DC scales.
- **Speed is no risk.** M43's decoder runs the share's 704×528 film at 4 000 I- and P-pictures a second,
  which scales to about 600 at the sample's size, against a bar of 50. VC-1's larger sample already
  plays at 8.2 ms a picture.
- **Sources.** Neither codec has a published specification. FFmpeg's MS-MPEG-4 files are LGPL 2.1 or
  later, by the headers of `msmpeg4data.c`, `msmpeg4_vc1_data.c`, `wmv2data.c` and `mpegvideo.c` (read
  2026-12-10); `msmpeg4dec.c` was not read yet. That allows M44's route for WMA: a description in our
  own words, Swift written from it, and tables as numbers from a script that records each source's
  SHA-256.
- **Patents.** None was found naming either codec. Wikipedia dates WMV 7 to 1999, built on Microsoft's
  MPEG-4 v3, so a US patent on what shipped then was filed by about then and ran out around 2019–2020.
  Continuations filed later were not looked for.
- **Subtitles in the two players.**
  - **AVFoundation** (an MP4 made here with two `mov_text` tracks): it lists each track twice, as itself
    and as "Forced", allows no selection, and selects "English Forced" by default, which shows forced
    lines only. Whether AVKit's inline controls offer the tracks in its own menu was not seen.
  - **The core's player:** Matroska's SubRip (`S_TEXT/UTF8`) and ASS (`S_TEXT/ASS`) blocks carry text
    with a duration (`BlockDuration`), and nothing reads them. PGS carries pictures.
  - **Keys:** ⌥⌘ is bound to `[`, `]`, F, H, P, S and V. ⌥⌘T is free.

**Proposed:**

- **The shape is M43's.** MS-MPEG-4 v3 and WMV1 get a decoder of the core's own beside MPEG-4 Part 2's
  in `MPEG4Video`, built `-O`, sharing its inverse transform, prediction and planes. (It went into
  `VC1Video` instead, ▸ Slice 1, core pass.) `CoreDecodedPictures`
  takes it, `MediaSampleBridge.canDecode` asks it, and the ASF and AVI readers map the codec tags
  FFmpeg maps to each.
- **MS-MPEG-4 v3 and WMV1 only.** Versions 1 and 2 (`MPG4`, `MP42`) and WMV2 keep the card.
- **Subtitles are text, drawn by Dirnex:**
  - SubRip and ASS in Matroska, over the core's player's picture. Italics, bold and underline are kept,
    and ASS's override tags and styles are dropped.
  - An MP4's or MOV's text tracks through AVFoundation, which draws them once one is selected. (The
    core reads them and Dirnex draws them instead, ▸ Added 2026-12-12.)
  - A menu in the header beside the sound menu, with Off, and a key that steps the tracks with Off
    after the last.
- **Slices:**
  1. **MS-MPEG-4 v3 key pictures** (core): a description of FFmpeg's decoder in our own words, the
     picture header, intra macroblocks with DC and AC prediction, and the new tables. Fixtures from
     FFmpeg's encoder, and the sample's 112 key pictures against FFmpeg's.
  2. **MS-MPEG-4 v3 P-pictures** (core, then app): skipped and inter macroblocks, the vector tables
     and half-pel prediction. The ASF sample plays, and so does an AVI.
  3. **WMV1** (core, then app): what it changes from v3, which the description lists. Fixtures from
     FFmpeg's encoder alone.
  4. **Subtitles in Matroska** (core, then app): the reader gives each text cue its time and duration,
     and the core's player draws them, with the menu and the key.
  5. **The line on screen after a seek, and lines that read** (core, then app): a seek also reads the
     line each text track has on screen at the target, which began before the key picture the reading
     starts from; and the lines are drawn solid white on their outline. Added 2026-12-11 (▸ below).
  6. **One sound of several in an MP4** (core, then app): sounds in no alternate group that name two
     languages are alternatives, not one mix. Added 2026-12-12 (▸ below).
  7. **Subtitles in MP4 and MOV** (core, then app): the core reads the text tracks and Dirnex draws
     them as it draws Matroska's. Changed 2026-12-12 (▸ below); it was to drive AVFoundation's.
  8. **PGS in Matroska** (core, then app): the reader undoes the tracks' zlib, and the core decodes
     each display set into a picture the player draws over the movie. Added 2026-12-11 (▸ below).
  9. **Subtitles on by default, and picked tracks kept for the next file** (core, then app). Added
     2026-12-12 (▸ below), and done before Slice 8.

**Decided 2026-12-10 (Oleg):**

- **Go ahead** with MS-MPEG-4 v3 and WMV1 on the probe as it stands.
- **At open, the file's forced subtitle shows.** When the sound playing is not in the app's language,
  the subtitle track in the app's language shows instead. Anything else waits for the menu or the key.
  (Changed 2026-12-12, ▸ Slice 9.)
- **⌥⌘T** steps the subtitle tracks, with Off after the last.
- **PGS and subtitle files beside the movie come later.** M45 leaves both out. (PGS joined M45 on
  2026-12-11, ▸ Slice 8. Files beside the movie still come later.)

**Added 2026-12-11 (Oleg):** two slices, after Slice 4's live run.

- **Slice 5, the line on screen after a seek.** Found live in Slice 4 (▸ Slice 4, app pass).
  - **Why it is missed:** a seek starts reading at the key picture before its target, so a line that
    began before that picture is never read. It shows nothing until the next line, and for good
    while paused. In the episode, 20 % of the lines on screen at a seek target began before that
    picture.
  - **The way in:** 137 of the 138 files here with text tracks list every subtitle block in their
    index, with its place in the cluster (`CueRelativePosition`). FFmpeg's muxer does too, so the
    fixtures can come from it. So a seek reads, for each text track, the last block the index lists
    at or before the target, straight from its place, and keeps it when its duration reaches past
    the target. That is about four small reads a seek, which counts over a share.
  - **Left as it is:** a file whose index lists no text block, such as the one here, a 2010 mkvmerge
    file that indexes only its video. Reading back through the video to find the line costs the
    video's bytes.
  - **Probed 2026-12-11**, over the 138 files here with text tracks, reading every text block the index
    names straight from its place:
    - **`CueDuration` is written for every text position**: all 317 057 of them, in 137 files from
      five mkvmerge versions, and FFmpeg's muxer writes it too. So the index alone says whether a line
      is still showing, and a seek reads only the lines that are: none for the 40 % of targets with
      nothing on screen.
    - **Every position read back the block it names**, at the time the index gives, once one quirk is
      allowed for. 8 files (libmatroska 1.4.0) point at the `Block` inside its `BlockGroup` rather than
      at the group, so the group's `BlockDuration` is out of reach there and the index's duration
      stands in.
    - **Two lines of one track rarely show at once:** 7 lines of 302 061 overlap the one before. Taking
      the last line at or before the target alone would miss the earlier of two at 29 of 729 451
      seconds that show a line, so a seek looks back over the track's last few positions.
- **The lines read as grey, not white** (Oleg, 2026-12-11, beside VLC's). The outline is drawn after
  the fill with the shadow on both, so the shadow's blur lies over every letter. Drawn as Slice 4 draws
  it, a line has no pure white pixel at all (0 of 16 013 in a probe over mid grey). The outline and its
  shadow go first, and the white fill over them, which gives as much pure white as plain text does.
- **Slice 8, PGS in Matroska.** "PGS comes later" (2026-12-10) is changed for PGS alone.
  - **Why it matters:** 101 files here carry a PGS track named "Forced", and 48 of them have no forced
    text track, so their forced lines show only as pictures. The episode is one: its Russian forced
    track is PGS, so a Russian sound opens with nothing shown.
  - **What the corpus says:** all 499 PGS tracks are zlib-compressed, by mkvmerge's empty
    `ContentCompression` (`MatroskaFrameEncoding`, seen 2026-11-20), and none sets `FlagForced`. So
    forced comes from the name, as it does for text.
  - **What it needs:**
    - The reader undoes zlib for these tracks, which it refuses today (`MatroskaFrameEncoding`).
    - A decoder in the core for a display set: its composition, windows, palette and run-length
      objects, an object split over several segments, and the size and place of each on the movie's
      own frame. A set with no object clears the screen.
    - The player draws a picture as well as text, scaled from the movie's frame onto the picture.
    - The choice at open, the menu and ⌥⌘T take PGS tracks as they take text ones.
  - **Sources:** Blu-ray's specification is not public. FFmpeg's decoder (`pgssubdec.c`) is the
    reference, and its license header is still to read. If it is LGPL, as the MS-MPEG-4 files were,
    M44's route holds: a description in our own words, and Swift written from it.
  - **Fixtures:** FFmpeg has no PGS encoder, so they are minted by a script, as Slice 1's were, and
    the corpus's tracks are compared with FFmpeg's decode of them.
  - **To probe:**
    - Whether a block carries its duration, or a line ends only at the next display set. Today's
      cap of 5 s on a line with no end would cut a long one.
    - Whether a full track marks its forced lines with the composition's own flag.
    - Which colour matrix the palettes use.

**Added 2026-12-12 (Oleg):** Slice 6's probe found that AVFoundation would show nothing for the only
MP4s here that have subtitles, and that those films play all their sounds at once. So Slice 6 became
two, the sounds first, since the subtitle at open depends on the sound playing.

- **Probed**, over the 91 MP4, MOV and M4V files on this Mac and both shares, with files FFmpeg wrote
  and the same files with their alternate groups cleared. What AVFoundation does is in NOTES.md ▸
  Previews: Quick Look, PDF and images.
  - **Four files have subtitles**, films of 24 to 31 GB from one muxer. Each has four to nine text
    tracks and seven or nine sounds, every track enabled and none in an alternate group.
  - **AVFoundation lists none of their subtitles and draws none**, whatever is enabled by hand. It draws
    only for a file that puts its text in a group, as FFmpeg's do, and for a MOV's older format not
    then either.
  - **It plays all their sounds at once**: an audio tap on each of one film's seven heard every one.
  - **It names no track.** The films keep "Dub", "Original", "Forced", "full" and "SDH" in the tracks'
    handlers.
- **Decided:**
  - **Dirnex reads and draws the subtitles**, in every MP4 and MOV, so they look as Matroska's do, with
    the same menu and key and the tracks' own names. AVFoundation is kept from drawing over them.
  - **An MP4's ungrouped sounds are alternatives when they name two languages or more**: the film opens
    on the app's language, and the menu and ⌥⌘P offer the rest. A recording with a microphone on a
    track of its own names one language or none, and still plays together.

**Added 2026-12-12 (Oleg), Slice 9:** subtitles on by default, as the sound is, a full track before the
others, and the sound and subtitles picked in one file kept for the next, "because it's not convenient
to select a sound track and subtitle each time when changing a file". It changes two decisions: the
choice at open (2026-12-10), and that a pick holds for the file on screen only (2026-11-21, §M42).

- **Surveyed**, over 611 videos on this Mac and both shares, 440 of them with text tracks (1 969 tracks):
  - 433 have a full track in Russian and 411 in English. 24 have English for the hard of hearing alone.
    Every text track names its language.
  - 253 tracks say "Full" in their name, 21 of them in Russian, and no flag does.
  - 150 times a file has more than one full track in a language. In two files the default one is the
    songs or signs alone, beside one named full. The name changes the choice in five files.
  - 341 of the 592 files with sound have two sounds or more in one language, mostly different studios'
    dubs. The next file of the folder has one of the same name for 85 % of them.
- **The subtitles at open** (`SubtitleChoice.atOpen`):
  - Off, once picked, holds in every file until a track is picked again.
  - Otherwise a full track shows, else one for the hard of hearing, in the language picked and then in
    the app's, whatever the sound's. Once one for the hard of hearing is picked, that kind goes first.
  - Among tracks alike, the one of the name picked goes first, then one named full, then the file's
    default, then the first.
  - A forced track shows once one is picked, or where the file has none of the film's lines in either
    language. It is then the one that goes with the sound, as before.
  - A commentary's lines wait for the menu or the key.
- **The sound at open** (`MediaSoundChoice.preferred`): the language picked, then the app's, then the
  file's default. In the language picked, the dub of the name picked goes first. A commentary picked is
  for that film alone, and so is a sound with no language.
- **What is kept** (`MediaTrackPicks`) is a language, a name and, for subtitles, a kind, not a track,
  since each file numbers its own. It holds over a relaunch. There is no setting for it, since Off is
  kept too.
- **Left as it is:** in about five of the 440 files the choice lands on a track with a few lines, with
  nothing in its name or flags to tell it. The index's count of lines would, at a median of 48 ms and up
  to 430 ms a file over the share, so it is not read for that.

**Slice 1, core pass (2026-12-10).** MS-MPEG-4 v3 key pictures decode in the core (`MSMPEG4Decoder`,
`MSMPEG4PictureHeader`, `MSMPEG4PictureDecoder`), written from
[docs/MSMPEG4-VIDEO.md](docs/MSMPEG4-VIDEO.md), which describes FFmpeg 9.1's decoder in our own
words. Its new tables are numbers from `scripts/generate_msmpeg4_tables.py`, which records
`msmpeg4data.c`'s SHA-256; NOTICE credits it. A P-picture gives no picture yet, and the app is
untouched.

- **It went into `VC1Video`, not `MPEG4Video`.** `VC1Video` already holds nearly every code
  MS-MPEG-4 reads, with their escape tables, and the reader for them. From `MPEG4Video` it takes the
  inverse transform and the three scans, now `package`, so `VC1Video` depends on `MPEG4Video`.
  - **MS-MPEG-4's other two run-level tables are VC-1's mid-rate sets,** so all six are VC-1's. The
    fixtures hold that to FFmpeg: table 2 is the one FFmpeg's encoder takes most.
- **The sample's 112 key pictures are within one level of FFmpeg's,** read through M44's ASF reader,
  54.6 dB in the worst plane at worst. A temporary probe counted what they use: one slice, DC table
  1, tables 2 and 1, all three escapes and one DC escape, and never AC prediction.
- **So the fixtures are partly minted.** FFmpeg's encoder never sets AC prediction either, and
  writes one slice and DC table 1. `scripts/generate_msmpeg4_fixtures.py` writes four AVIs from it
  and two of its own encoder's, a small one written from the doc: 23 pictures, 240 KB with FFmpeg's
  pictures deflated. The minted ones reach AC prediction from both sides, one to five slices, DC
  table 0, all nine pairs of tables, quantisers 1 to 31, and the four ways a key picture ends. Every
  picture is within one level of FFmpeg's, 54.6 dB at worst, against M43's bar of 50 dB and 3.
  - **Negative controls:** a flipped bit fails the bar in both kinds of fixture. Twelve faults put
    in one at a time: eleven failed at least one fixture, and the twelfth, the block pattern's
    prediction written the other way round, is the same function for single bits, as it was in M44.
- **Speed:** 6.5 ms for a key picture of the sample, 1920 × 1280.
- **Checks:** `swift test` passed (6 379), and so did the sample's suite with `DIRNEX_ASF_SAMPLES`
  set. `xcodebuild test` passed whole (2 891, one known issue; the live suites skipped, which this
  slice does not touch), with Oleg's release and `build/debug-dd` builds open. Both linters are
  clean, and the defaults domain was unchanged by content after the suite.

**Slice 2, core pass (2026-12-11).** P-pictures decode in the core: skipped, inter and intra
macroblocks, the two vector codes, the vector's prediction and wrap, and half-sample prediction
rounded as the flip-flop says (`MSMPEG4PictureDecoder+Inter`, `MSMPEG4Codes`). The predictor is
M43's, opened to the package as `HalfSamplePrediction`. The app is untouched.

- **FFmpeg's sources settled what the doc had left open.** Prediction reads the macroblock area of
  the picture before (`mpegvideo.c` sets the edge to the macroblocks' width), not the shown picture.
  A vector's neighbour outside the picture counts as (0, 0), because FFmpeg reads padding it never
  writes. A non-intra macroblock leaves its blocks absent for the DC and AC prediction of an intra one
  beside it.
- **The sample's 1 344 pictures all decode, none damaged,** 54.6 dB at worst. The largest difference
  grows from 1 in a key picture to 4 by a group's last P-picture. FFmpeg's integer IDCT, against
  FFmpeg's default one, shows the same 4 (52.1 dB at worst). So the sample's every-picture test holds
  50 dB for every picture, and the largest difference to one more than that transform's. A probe
  counted what its P-pictures use: the skip flag, vector table 1, DC table 1, tables 0 to 2, one band,
  rounding in turns, 287 801 intra macroblocks and 15 488 escaped vectors, but no vector that wraps.
- **Fixtures:** two more from FFmpeg's encoder, with P-pictures in groups of 12 and of 5. The
  script's own encoder now writes P-pictures too, in two minted streams. They reach what neither
  FFmpeg nor the sample writes: vector table 0, the skip flag off, DC table 0, wrapping vectors, bands
  below the first, and the flip-flop off. They also reach escaped vectors, vectors past the edge, all
  four half-sample cases, and intra macroblocks with AC prediction beside inter and skipped ones.
  All four P streams are at 55.3 dB or better, with a largest difference of 2. The ten fixtures come to
  492 KB.
  - **Negative controls:** a flipped bit in a P-picture fails the bar. Twenty-one faults, put in one at
    a time, each failed at least one fixture. They covered the vector's median, its prediction in a
    band's first row and at the picture's sides, the wrap, the escape, the chroma vector, the
    prediction's edges, both roundings and their turns, the inter run escape, where an inter block
    starts, which neighbours count as absent, the vector an intra or skipped macroblock keeps, the
    pattern's bit order, the P-picture's one table, and the bands a P-picture keeps.
- **Speed:** 2.5 ms a picture over the whole sample at 1920 × 1280, 3.4 s for its 53.8 s.
- **Checks:** `swift test` passed (6 382), and so did the sample's suite with `DIRNEX_ASF_SAMPLES`
  set. Both linters are clean.

**Slice 2, app pass (2026-12-11).** MS-MPEG-4 v3 plays in Quick View, from an ASF and from an AVI.

- **The wiring:**
  - AVI's codec table takes the eleven names FFmpeg reads as version 3 (`AVIVideoCodec.msmpeg4v3`),
    probed with `ffprobe` on a fixture retagged with each, and gives their streams an `MP43` format.
    The card names all eleven "MPEG-4 v3", where it named three.
  - An ASF stream reaches the same format through the AVI rules, so ASF needed nothing.
  - `MSMPEG4VisualDecoder` is the core's counterpart of `VC1VisualDecoder` and gives the same
    pictures. `CoreDecodedPictures` takes it, and `MediaSampleBridge.canDecode` asks it, since
    VideoToolbox opens no session for MS-MPEG-4.
  - `AVIVideoReader` hands the packets on in order, as there are no B-pictures. For an AVI with no
    index, a chunk is a key picture when its first two bits are 0.
- **Tests:**
  - **The fixture:** `ffmpeg-p-112x80-q4` is now also an `.asf`, FFmpeg's muxer over the same stream,
    and the script checks that FFmpeg decodes the same pictures from both files.
  - **Core (`MSMPEG4VisualDecoderTests`):** the eleven names, versions 1 and 2 and DivX left out,
    what the decoder takes and refuses, and every picture of the AVI and of the ASF through the core's
    demuxers within M43's bar, key flags in order. The key-picture guess agrees with the index's flags,
    and a seek starts at the key picture before and goes on right.
  - **App (`QuickViewMSMPEG4Tests`):** both files play in the core's player, reading
    "112×80 · MPEG-4 v3". Every picture is within the bar, 40 ms apart, in a small picture's colours.
  - **Negative control:** with `canDecode` not asking the decoder, all four app tests failed.
- **Live, in `build/live-copy`:** the sample, and an AVI remuxed from it (`-c:v copy -r 25 -vtag
  DIV3`, the sound made MP3), each played to its end, 53.76 s, autoplay starting it.
  - **The renderer took all 1 344 pictures of each, none corrupted.** The film's clock kept to the
    wall's: 52 s of film in 52 s for the ASF, 53 s in 53 s for the AVI.
  - **It counted 2 dropped in the ASF and 3 in the AVI.** Each fell within a second of the probe's own
    capture of the window, a PNG encoded on the main thread, or of a change in the window's
    visibility. None fell elsewhere.
  - **The captures at 30 s** showed the same clean picture from both files, letterboxed evenly,
    headed "1920×1280 · MPEG-4 v3".
  - **Not judged:** smoothness on screen, since the window was covered for most of the AVI's run. Not
    heard: the sound.
  - **The run's own state:** tccd logged no request from the copy, with cloud rows held off by an
    environment-gated line and both tabs seeded at the fixture folder. `$TMPDIR/DirnexRemote` emptied
    at launch, and its 43 files, copied aside first, went back. The copy's socket was removed, its
    domain deleted, and the fixture folder's hard link to the sample removed.
- **The card test moved to version 2.** `QuickViewAVITests`' example of an AVI that nothing here
  decodes was a `DIV3` stream, which now opens the player. Its file is now `MP42`, which still gets
  the card.
- **Checks:** `swift test` passed (6 388), and `xcodebuild test` passed whole (2 893, one known
  issue). Both linters are clean, and the defaults domain was unchanged by content after the suites.

**Slice 3, core pass (2026-12-11).** WMV1 decodes in the core, key pictures and P-pictures, by the same
decoder told the version when it is made (`MSMPEG4Version`, `MSMPEG4PictureDecoder+WMV1`).
[docs/MSMPEG4-VIDEO.md ▸ WMV1](docs/MSMPEG4-VIDEO.md#wmv1) describes what changes, read in FFmpeg 9.1.
Its two new tables, WMV1's luma DC steps and the inter-intra direction code, come from
`msmpeg4data.c` through the same script, and NOTICE credits them.

- **What WMV1 changes:**
  - Its key picture carries the bit rate and the flip-flop up front, and nothing after its last
    macroblock.
  - Above 50 KiB/s each macroblock can name its own table.
  - In small, slow streams, inter-intra prediction takes an intra macroblock's DC from the picture's
    own samples.
  - The `00` escape gives its two lengths once a picture.
  - It has four scans of its own, which are VC-1's and were already here, and luma DC steps of its own.
  - No band cuts prediction, and a tie goes left.
- **VideoToolbox opens no session for `WMV1` either** (−12906, probed 2026-12-11). `MP43` and `WMV3`
  gave the same in that probe, and `avc1` opened one.
- **Fixtures:** seven streams from FFmpeg's WMV1 encoder, one also written as an ASF, and three minted
  by the script's encoder, now taught WMV1. They come to 21 files and 599 KB. Regenerating v3's minted
  fixtures gave the same bytes.
  - FFmpeg's encoder never has a macroblock name its own table, always writes direction 0, and always
    gives the escape lengths as 8 and 6. The minted streams reach the rest: rates on both sides of 50
    and 128, 265 macroblocks with their own table, all four directions, and level lengths 1 to 9.
    The one length they miss is 7 under a quantiser below 8.
  - Every picture is within M43's bar: 52.4 dB in the worst plane at worst, with a largest difference
    of 3.
- **Inter-intra parts from FFmpeg where a transform does.** Each mean was computed again from
  FFmpeg's decoded samples. In the one FFmpeg stream whose P-pictures hold intra macroblocks, 9 of 177
  fall on the other side of a step's edge from Dirnex's. Given FFmpeg's means instead, its worst
  picture went from 54.6 dB and 3 apart to 56.1 dB and 2 apart.
  - Over groups of 60 pictures, Dirnex parts from FFmpeg by 51.1 to 53.9 dB at worst, up to 4 or 5
    apart. FFmpeg's integer IDCT parts from its default one by 50.7 to 55.6 dB, also 4 or 5 apart. So
    this is the transform's drift that v3's sample shows, not a fault in the prediction.
- **Negative controls:**
  - A flipped bit in a WMV1 key picture or P-picture fails the bar.
  - Each of four streams, read as the other version, misses it.
  - Thirty-two faults were put in one at a time, and each failed at least one fixture. Three were
    missed at first. The per-macroblock bit read in a P-picture at a rate of exactly 50 was caught once
    a minted stream's first key picture gave that rate. The left edge's value without its half step,
    and the mean without its rounding, were caught once FFmpeg's stream at a picture a second joined
    the fixtures.
- **Checks:** `swift test` passed (6 391). The sample's suite, with `DIRNEX_ASF_SAMPLES` set, gave
  Slice 2's numbers: 1 344 pictures, 54.6 dB at worst, largest 4. Both linters are clean.

**Slice 3, app pass (2026-12-11).** WMV1 plays in Quick View, from an ASF and from an AVI.

- **The wiring:**
  - AVI's codec table takes `WMV1`, the one name FFmpeg reads as it (`riff.c`), as
    `AVIVideoCodec.wmv1`, and gives its streams a `WMV1` format. It went to the card before.
  - An ASF stream reaches the same format through the AVI rules, so ASF needed nothing.
  - `MSMPEG4VisualDecoder` takes `WMV1` as well as `MP43`, and makes its decoder for the version
    the format names. `CoreDecodedPictures` and `MediaSampleBridge` needed nothing new.
  - An AVI with no index guesses WMV1's key pictures by their first two bits, as for v3.
- **Tests:**
  - **The fixture:** `wmv1-ffmpeg-p-112x80-q4` is also an `.asf`, and the script checks that FFmpeg
    decodes the same pictures from both files.
  - **Core (`MSMPEG4VisualDecoderTests`):** `WMV1` in either case makes a WMV1 decoder, and WMV2 and
    WMV3 do not. Every picture of the AVI and of the ASF comes through the core's demuxers within the
    bar, with its key flags in order. The key-picture guess agrees with the index, and a seek starts
    at the key picture before.
  - **App (`QuickViewMSMPEG4Tests`):** both WMV1 files play in the core's player, reading
    "112×80 · Windows Media Video". Every picture is within the bar, 40 ms apart, in a small
    picture's colours.
  - **Negative control:** with `MSMPEG4VisualDecoder` not taking `WMV1`, all four WMV1 app tests
    failed, and the four v3 ones passed.
- **Live, in `build/live-copy`:** two files FFmpeg's WMV1 encoder made from the v3 sample, each
  played to its end, 53.76 s, autoplay starting it.
  - **The files:** a 1920 × 1280 ASF with the sample's WMA, whose rate field is 2047 KiB/s, and a
    312 × 208 AVI with MP3 sound at 97 KiB/s. The second has inter-intra prediction on, and 922 intra
    macroblocks in its P-pictures.
  - **In the core first:** all 1 344 pictures of the small file decode, none damaged, at 57.3 dB at
    worst and up to 4 apart. FFmpeg's integer IDCT gives 59.2 dB and 4 against its default one. The
    large file decodes at 1.9 ms a picture.
  - **The renderer took all 1 344 pictures of each, none corrupted,** and the film's clock kept to the
    wall's: 53 s of film in 53 s for each.
  - **It counted 4 dropped in the ASF and 2 in the AVI.** Each fell within a second of the probe's own
    capture of the window or of a change in the window's visibility. None fell elsewhere.
  - **The captures at 30 s** showed the same clean picture from both files, letterboxed evenly, headed
    "1920×1280 · Windows Media Video" and "312×208 · Windows Media Video".
  - **Not judged:** smoothness on screen, since the window was covered for most of both runs. Not
    heard: the sound.
  - **The front:** opening Quick View left Chrome in front, and the `reveal` that moved the cursor to
    the AVI brought the copy forward for about 6 s, until `open -b` put Chrome back.
  - **The run's own state:** tccd logged no request from the copy, with cloud rows held off by an
    environment-gated line and both tabs seeded at the files' folder. `$TMPDIR/DirnexRemote` emptied
    at launch, and its 175 files, copied aside first, went back. The copy's socket was removed and its
    domain deleted. The two files stay in the git-ignored `build/m45-wmv1`.
- **Checks:** `swift test` passed (6 391), and `xcodebuild test` passed whole (2 893, one known
  issue), with Oleg's release and `build/debug-dd` builds open. Both linters are clean, and the
  defaults domain was unchanged by content after the suites and the live run.

**Slice 4, core pass (2026-12-11).** Matroska's text subtitles become cues in the core
(`SubtitleText`, `SubtitleCues`), read with the clusters the picture and sound come from.

- **Probed** over the 526 Matroska files:
  - **The text is plain.** No text track is compressed, and every subtitle block is a `BlockGroup`
    with its own `BlockDuration`, one cue a block. In 25 160 SubRip blocks of the 138 files on this
    Mac, `<i>` opens 2 086, `{\an8}` (the top of the picture) 343, `<b>` 72 and `<font color>` 51.
    The three ASS tracks read, of the twelve on the share, use `\N` and nothing else.
  - **Forced is a name more than a flag.** 68 text tracks set `FlagForced`, and 416 are named
    "Forced". 244 are named "SDH". A file often carries a forced track for each language it is
    dubbed in.
- **The reader:**
  - `MediaDemuxing.takeRead(track:)` takes what a demuxer has queued for a track while reading the
    others, and reads nothing more. Matroska's gives each text track's blocks their own duration,
    never the track's default. The DTS and WMA wrappers pass it on, and AVI and ASF give nothing.
  - `MatroskaTrack` reads `FlagHearingImpaired`, and `showableSubtitleFormat` names the tracks that
    can show: SubRip, ASS and SSA, enabled and not compressed.
- **The text:** a cue is lines of runs, each italic, bold or underlined.
  - SubRip keeps `<i>`, `<b>` and `<u>`, and drops `<font>`, `<s>` and `{\…}` overrides.
  - ASS takes the text after the event's eight fields. `\N` breaks the line, `\n` is a space and `\h`
    a no-break space. Of the override tags it keeps `\i`, `\b` (1 or a weight over 400) and `\u`,
    `\r` clears them, and a drawing (`\p1`) is left out. Placement, such as `{\an8}`, is dropped, as
    decided.
- **The cues:** `SubtitleCueList` keeps a track's cues in order, once each, since a seek reads some
  again. It answers which show at a time, a cue with no end showing until the next and 5 s at most.
- **The choice at open** (`SubtitleChoice.atOpen`), as decided, made precise:
  - A sound in another language than the app's shows the app's language's full track, one not named
    "SDH" first, then the default.
  - Otherwise the forced track in the sound's language shows, by its flag or its name, and in the
    app's language when the sound's is not known. A forced track in another language is left off,
    since a file dubbed twice carries one for each.
  - `SubtitleChoice.next` is ⌥⌘T's step, with none after the last. The command is
    `view.quickViewNextSubtitle`, next to Next Audio Track.
- **The fixture:** `lavf-subtitles.mkv`, 5 052 bytes from `scripts/generate_subtitle_fixtures.py`
  with FFmpeg 9.1. It holds 12 s of a black picture and four text tracks of made-up lines: SubRip,
  ASS, a SubRip one named "Forced" and one marked for the hard of hearing.
- **Negative controls:** 25 faults put in one at a time, and every one failed a test. They covered
  each tag and escape, the event's fields, empty lines, the dedup, a cue's end and the look back, each
  step of the choice, the flags read, compressed and disabled tracks, the duration's source,
  `takeRead` leaving its queue, and both wrappers.
- **Checks:** `swift test` passed (6 418). Both linters are clean.

**Slice 4, app pass (2026-12-11).** A Matroska file's SubRip and ASS subtitles show in Quick View
over the core's player's picture, with a menu in the header and ⌥⌘T.

- **The wiring:**
  - `SampleBufferPreparation` hands every demuxer it makes the file's text tracks beside the picture
    and the sound, the one a change of sound makes included. It picks the track at open from the
    sound playing and the app's language.
  - The feed takes every text track's cues after each fill of either renderer
    (`SampleBufferSubtitles`), so a track picked mid-film shows the line already on screen. A file
    with no picture seeks by its sound, as it did before the text tracks joined its demuxer.
  - While a track is picked, the player asks which cues show 20 times a second
    (`SampleBufferPlayer+Subtitles`). The timer runs in `.common` mode, because the synchronizer's
    observer stops while paused. The player tells the overlay only when the cues change.
  - `QuickViewSubtitleView` draws the lines inside the picture rather than the view: centered near
    its foot, white with a dark edge and a shadow, at about a twenty-second of its height and 12 pt at
    least. Italics, bold and underline are kept. It takes no clicks, and VoiceOver reads its text.
  - The header's button after the sound's names the track showing, or Off. Its menu lists Off and
    every track, and a track of pictures is greyed, "— can't show". It is the first of the header's
    controls to give way.
  - ⌥⌘T is View ▸ Next Subtitle Track (`view.quickViewNextSubtitle`). It steps over picture tracks,
    and is enabled while a track can show. The five new strings are in all 14 languages.
- **Tests (`QuickViewSubtitleTests`, 9):**
  - The track at open, in three app languages and for a file with no forced track. The menu, and a
    pick from it. ⌥⌘T past the PGS track to Off and round again.
  - A line drawn at a place sought while paused, and the next while playing. Off, and a track picked
    mid-film. A change of sound, a film with no sound, an MP4 with no button, and where the overlay
    puts its lines. `MatroskaFixtures` now writes subtitle tracks, as `BlockGroup`s with a duration.
  - **The whole suite missed a line that showed for 0.8 s.** Its tests run in parallel, and the main
    thread was busy for longer than that, so a wait for the line never ended. The test now records
    what the overlay was told and plays to the end, with a line of 2 s.
  - **Negative controls:** nine faults put in one at a time, and each failed a test. One, cues taken
    only beside the sound, passed at first, and failed once the test of a film with no sound joined.
- **Live, in `build/live-copy`:** an episode on this Mac, with three Russian sounds, one English one
  and eight subtitle tracks (four SubRip, four PGS), hard-linked into a git-ignored folder. Beside it
  was a 90 s cut with the English sound and one Russian SubRip track.
  - **In English**, the episode opened on its English sound and its English "Forced" track, which is
    forced by its name alone. At 31:03 the line was drawn at the foot of the picture, centered.
  - **⌥⌘T** went to the full English track, which drew a lone "_": the file puts one in that track
    where the forced track translates. The next press gave Off, and the next the first Russian track,
    whose line showed.
  - **In Russian**, the cut opened on its Russian track under the English sound. The line showed at
    0:12 while paused, and the next at 0:16 while playing.
  - **The header:** with Quick View about 560 pt wide, the subtitle button shortened to "Eng…", while
    the sound's stayed whole.
  - **Not seen:** the menu itself, which background computer use cannot open; the tests cover it.
  - **The run's own state:** tccd logged no request from the copy. `$TMPDIR/DirnexRemote` emptied at
    launch, and its 262 files, copied aside first, went back. The copy's socket was removed, its
    domain deleted, and the folder with the link and the cut removed.
- **Found live: a seek can miss the line on screen** (Slice 5's subject). After a seek, the reader
  starts at the key picture before the target, so a line that began before that picture is not
  read. It stays missing until the next line, and for good while paused. In the episode a line shows
  at 57 to 62 % of seek targets, and 20 % of those lines began before the key picture, which come
  3.5 s apart at the median. 137 of the 138 files here with text tracks index every subtitle block,
  with its place in the cluster (`CueRelativePosition`), so a seek could read that line directly.
- **Checks:** `swift test` passed (6 418), and `xcodebuild test` passed whole (2 902, one known
  issue). Both linters are clean, and the defaults domain was unchanged by content after the suites
  and the live run.

**Slice 5, core pass (2026-12-11).** A seek with an index reads the lines on screen at its target
that began before the key picture where reading starts (`MatroskaIndexedLines.swift`).

- **The index:** `MatroskaCuePoint.Position` reads `CueDuration`. `MatroskaFile.positions(showingAt:)`
  looks at a track's last 8 positions at or before the target and keeps those whose duration reaches
  past it, earliest first. A track whose index gives no durations has its last position read and
  judged by its block.
- **The read** (`MatroskaIndexedBlockReader`): the cluster's head, for its time, then the element at
  `CueRelativePosition`, through one 4 KiB window. It takes a `BlockGroup`, a `SimpleBlock`, or the
  `Block` inside a group as libmatroska 1.4.0 points. The index's duration stands in when the block has
  none, and a stripped head is put back. A place that holds no block of the track, or lies outside its
  cluster, reads nothing.
- **The seek:** `MatroskaDemuxer.seek` queues these lines for each subtitle track played, only from
  clusters before the one where reading starts, so no line comes twice. It reads them in the file's
  order through one reader, which reads each cluster's head once. A line that cannot be read is left
  out, and the picture and sound go on as before. The packet filter that was there drops a line that
  has ended by the target.
- **Measured on the episode:** 437 seeks, 7.3 s apart, with all four text tracks played. 797 lines
  were on screen at the targets, and 797 came, none missing and none extra. 162 of them came from the
  index, in 61 seeks. A reader for each line made 324 reads (1.3 MB). The shared reader made 126
  (516 KB), about two for each seek that needed a line, and nothing for the rest.
- **Tests (`MatroskaIndexedLinesTests`, 7):** FFmpeg's file, seeking into a line from a cluster
  before. Two lines of a track at once, beside lines of three more tracks, costing two reads. No read
  when no line shows or no subtitle track plays. The three places a position can point. An index with
  no durations. A stale index. The look back's limits.
- **Negative controls:** 14 faults put in one at a time, then 10 after the reads were shared (three
  on the sharing, seven repeated on the moved code). Every one failed a test.
- **Checks:** `swift test` passed (6 425). Both linters are clean.

**Slice 5, app pass (2026-12-11).** The line on screen shows after a seek, and the letters read white.

- **The seek needed no app change:** the feed takes every text track's cues after each fill
  (`SampleBufferSubtitles`), and the core now hands it the line.
- **The drawing** (`QuickViewSubtitleView`): two passes. The black outline (stroke width −8) goes
  first with the shadow, then the white letters over it with no shadow. Over mid grey that gave 4 571
  pure white pixels, as many as plain text, against 0 of 16 013 before. Widths 6, 8 and 12 were drawn
  side by side; 12 closed up the gaps between the letters.
- **Fixtures:** `MatroskaFixtures.write(indexed:)` writes a `SeekHead` first and `Cues` after the
  clusters, with each position's place and duration. `writeMovie` can make every picture a key one.
- **Tests (`QuickViewSubtitleSeekTests`, 2):**
  - A paused seek into a line that began 2 s before the target draws it, with no other line.
  - The outline and the letters hold the same text, the shadow is on the outline only, and white and
    black pixels are both there. It reads only the line's strip, as bytes: a pixel at a time over the
    whole view held the main thread for 5 s alone and 57 s in a full run.
  - **The first seek test proved nothing:** with a sound, the feed had read all 30 s of the film at
    open, so the line was there before the seek. The film has no sound and two key pictures a second,
    which stops the read at open at about 9 s. The test now requires no line read at open.
  - **Negative controls:** 4 faults (no lines queued at a seek, the outline drawn over the letters, no
    outline, a shadow on the letters), each failing a test. The three drawing faults were run again
    on the strip, and each still failed it.
  - **Slice 4's line drawn while playing failed 3 of 5 full runs.** The player's timer told the
    overlay nothing over 4.5 s of play, so a 2 s line could pass unseen. The test now plays a 20 s film
    whose second line lasts to the end, waits for it, and requires that it was told while playing
    (NOTES.md ▸ Testing). A poll frozen while playing and a poll that never runs each failed it.
- **Live, in `build/live-copy`:** the episode from Slice 4, hard-linked into a git-ignored folder, on
  its full English track.
  - **A paused seek to 30:57.6 drew the line that began at 30:55.9**, the one Slice 4's run missed at
    this place. At 31:03 the track's "_" was drawn, read as before.
  - **The letters were solid white with a clean black edge**, as VLC draws them.
  - **The subtitle menu**, out of reach in Slice 4's run, opened this time: Off, the four PGS tracks
    greyed with "— can't show", and the four SubRip ones, the forced English one ticked.
  - **Not seen:** the old build at the same seek; Slice 4's run is the before.
  - **The run's own state:** tccd logged no request from the copy. `$TMPDIR/DirnexRemote` emptied at
    launch, and its 86 files, copied aside first, went back. The copy's socket was removed, its domain
    deleted, the link removed, and the temporary cloud gate taken out.
- **Checks:** `swift test` passed (6 425), and `xcodebuild test` passed whole twice running (2 904,
  one known issue) after Slice 4's test was reworked. Both linters are clean, and the defaults domain
  was unchanged by content after the suites and the live run.

**Slices 6 and 7, core pass (2026-12-12).** The core reads an MP4's and a MOV's tracks (`MP4File`,
`MP4Track`) and its subtitle lines (`MP4SampleTable`, `MP4TimedText`, `MP4SubtitleReader`), and says
when sounds in no group are a film's languages (`MediaSoundChoice.areLanguages`). The app is untouched.

- **The tracks:** each one's kind, format, language, alternate group and flags, whether it is forced (by
  `tx3g`'s display flag, or the role FFmpeg writes), and its name. The name is the track's own, or its
  handler's unless that is a muxer's: one with "handler" in it, or starting "Core Media". That rule
  came from 112 sounds in 130 files, 40 of which carry such a name. A chapter list is a text track
  too, and is left out.
- **The lines:** the time table, chunks, sizes and the edit list's start give every line's time and
  place before one is read. The text is UTF-8, UTF-16 behind its mark, or Mac OS Roman, with italics,
  bold and underline from the style box. A Macintosh language number is left for the app to have named.
- **Held to FFmpeg on a real film:** 2 112 lines over its four text tracks, each the same in start, end
  and text, with the same 79 lines in italics.
- **Cost over the share:** opening each of the four films took 0.17 to 0.20 s and read 0.5 to 1.05 MB of
  24 to 31 GB. A line is a read of its own, 5 to 10 ms, so lines are read as their time comes. A line
  read once is not read again, and the gaps between them cost nothing.
- **Fixtures:** three 20 s films from `scripts/generate_mp4_fixtures.py` with FFmpeg 9.1, 331 KB in all
  and every line made up. `ungrouped.mp4` is laid out as the four films are, which FFmpeg cannot write,
  so the script clears the groups and edit lists afterwards. The other two are FFmpeg's own MP4 and MOV.
- **Negative controls:** 42 faults put in one at a time. 39 were caught, one of them by a crash. Two
  showed a guard that did nothing, which is gone, and one a boundary with no test, which has one now.
- **Checks:** `swift test` passed (6 442). Both linters are clean.

**Slices 6 and 7, app pass (2026-12-12).** A film whose sounds are in no group plays one of them, and
an MP4's and a MOV's subtitles show in Quick View, with the header's menus, ⌥⌘P and ⌥⌘T as for
Matroska.

- **The sounds** (`QuickViewAudibleOptions`): a file with a group is chosen from as before. One without
  is asked `areLanguages`, and its other tracks are disabled before the film goes up, so none of them
  is ever heard. The menu now has the names the file gives.
- **The subtitles** (`QuickViewMP4Subtitles`): the core's lines, read up to 30 s ahead on a queue of
  their own (`MP4SubtitleFeed`), drawn by Slice 4's view over AVKit's picture and under its controls.
  The track at open follows Slice 4's rule, by the sound playing.
- **A file with a group** keeps AVFoundation on the same track with its drawing suppressed, so AVKit's
  own menu agrees, and a pick made there is followed. What is no track of the file, such as macOS 27's
  machine translations, is left to AVFoundation to draw. The track is selected once the item is ready,
  since the first such file of a process loses a selection made earlier (NOTES.md).
- **Found live, and fixed here:**
  - **The menu said "2.0" for 7.1 sounds.** Three of the four films mark E-AC-3 as AC-3 with nothing in
    that codec's box, and AVFoundation then counts two channels. The core reads the count from the
    track's description where it is above two (`MP4Track.channels`). The codec still reads "AC-3", as
    the file has it.
  - **Both buttons were missing beside the file list.** They gave way to the name before it gave way at
    all, and a film's 58-letter name left them no width, in Matroska too. Each now keeps its symbol and
    the name shortens (`QuickViewHeaderPriority.mediaMenu`). In a 440 pt pane that leaves almost
    nothing of the name, which the file list beside it has.
- **Tests:** `QuickViewMP4SubtitleTests` (13), and three more for the sounds and the header.
- **Negative controls:** 35 faults in the wiring, then 7 in the two fixes above. All but one fail a
  test, two of them only after a test was added. The last showed that the selection made before the
  item was ready did nothing, and it is gone.
- **Live, in `build/live-copy`**, muted, in Russian, from the mounted share:
  - **One of the four films, 31 GB:** one sound on, the first Russian dub. Its forced line was drawn
    at 1:45.7, where the file has it. After ⌥⌘T and ⌥⌘P while paused, the next track's line and the
    next sound were on. The menus listed five subtitle tracks and nine sounds by name, each sound's
    channels as FFmpeg counts them.
  - **FFmpeg's grouped MP4, the first file of a fresh process,** showed its line once, with nothing of
    AVFoundation's under it. The MOV showed its lines too.
  - **AVKit's bar reaches the bottom few points of a line** while it shows over a 16:9 film that fills a
    1150 pt view. Left as it is.
  - **Not heard:** the run was muted, so which sound plays was read from the player's enabled tracks.
  - **The run's own state:** tccd logged no prompt. The remote preview cache, copied aside first, went
    back. The copy's socket, domain and fixtures were removed, and the temporary probes taken out.
- **Checks:** `swift test` passed (6 443), and `xcodebuild test` passed whole three times (2 920, one
  known issue). A run before those failed one new test, whose 60 s wait ran out while over 1 000 tests
  shared the main thread. Its suite and the sounds' now wait up to 120 s, as others here do. Both
  linters are clean. One defaults key differed afterwards, the left tabs, written an hour before the
  last of those runs and by none of them, so it was left as the running release app had it.

**Slice 9, core and app (2026-12-12).** Quick View opens a film with subtitles on, and on the sound and
the subtitles last picked.

- **Core:** the rules above (`SubtitleChoice.atOpen`, `MediaSoundChoice.preferred`) and what is kept, as
  plain strings (`MediaTrackPicks`).
- **App:** one store for every pane and size (`QuickViewTrackPicksStore`, under
  `Dirnex.quickView.trackPicks`). The header's menus, ⌥⌘P, ⌥⌘T and AVKit's own menus each count as a
  pick, and a file opening does not. A preview nobody handed the store keeps its picks to itself, so no
  test reads or writes the developer's.
- **Found live, and fixed here: the language alone was not enough.** The first run's episode has three
  Russian dubs by different studios, and the rule chose the first of them in every episode, whichever was
  picked. The count above says over half the files are like it, so the name is kept too.
- **Found by the new tests: sixteen films made at once stopped the test run for good.** The fixtures read
  through AVFoundation on Swift's own threads, which this Mac has sixteen of. They read on a queue of
  their own now (NOTES.md ▸ Testing).
- **Negative controls:** 45 faults in the core's rules and 23 in the wiring, one at a time.
  - Three core faults and one wiring fault had no test that failed, and have one now.
  - One showed a guard that did nothing, which is gone.
  - One went unnoticed in its first run, which kept no log, and failed its test when run again.
  - One is still unseen: an ASF file's sound ignoring the pick. No fixture has an ASF with two sounds.
- **Live, in `build/live-copy`**, paused throughout, in English:
  - An episode opened on the English sound and the full English subtitles, past the forced English track
    listed before them.
  - With the second Russian dub picked and the subtitles off, the next episode opened on both. With the
    full Russian subtitles picked, an MP4 opened on them and on its Russian sound.
  - After a relaunch, the full window opened on the same, and drew a Russian line at 21:15.
  - **Not seen:** a pick in AVKit's own menu and a hard-of-hearing one, which the tests cover, and
    anything heard.
  - tccd logged no prompt. The remote preview cache, copied aside first, went back, and the copy's socket,
    domain and fixtures were removed.
- **Checks:** `swift test` passed (6 457), and `xcodebuild test` passed whole on the finished code and on
  the run before it (2 928, one known issue). One earlier run failed four tests on 60 s waits, while over
  1 000 tests shared the main thread; they pass alone. Both linters are clean. Two defaults keys differed
  afterwards, the right tabs and the folders visited. Both hold folders opened in the running release app
  and none from a test, so they were left.

### Still open

Everything through M44 is shipped, and the record of it — the milestone checklists, the dated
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
