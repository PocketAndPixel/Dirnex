# What works where

Every user-facing capability against every kind of location Dirnex can open, as of
**2026-09-13** (M0–M28 shipped), with the WebDAV column added on **2026-10-24** (PLAN.md §M32). The
purpose is the parity question:
*where does working on a server still feel unlike working on the disk, and which of those gaps are
ours to close?*

Read [PLAN.md](../PLAN.md) for architecture and for the milestones that close what is still open,
[HISTORY.md](HISTORY.md) for why a decision was taken, and [NOTES.md](NOTES.md) for the measurements
behind the hard limits cited here. This file is a **status table**, not an argument and not a log:
every "no" that is a decision rather than a gap is marked as such and points at the entry that
argues it, and every one that *is* a gap points at the milestone that owns it. A cell that has
closed simply reads differently — it is not explained here.

## Statuses

| | Meaning |
|---|---|
| **yes** | Fully done. Behaves as it does on the local disk. |
| **yes, limited** | Fully done for what the technology allows. The remaining difference **cannot** be closed from our side — the protocol, the service or macOS does not expose it. |
| **yes, partially** | Done, and the gap **could** be narrowed to look more local. What is left of the parity backlog has been unscheduled since M40 closed on 2026-11-19, apart from the short list at PLAN.md §4 ▸ *Still open*. |
| **no** | Not implemented, and nothing structural prevents it — so it is backlog too, and its footnote names the milestone. A "no" with no route to a yes is written **n/a** instead. |
| **n/a** | The concept does not exist there (a Trash inside the Trash, a checksum of a bucket list). |

## Locations

| Column | What it covers |
|---|---|
| **Local** | Internal and external volumes, disk images, **mounted vaults**, and **SMB/NFS** shares — SMB rides the OS mounter, so a share is an ordinary `/Volumes/…` tree (PLAN.md §M5). A server connected with no share named is a list of its shares (`smb://user@host`), depth 0 like an **S3 acct** pane but read-only, so nothing is created, deleted or copied there and it is not searched or synchronized: Return mounts a share and lands here, and `..` at that share's root goes back to the list (PLAN.md §M35). Since §M40 Slice 8 the list shows each share's comment after its name, and `..` at the root of a share Finder mounted goes up to its server's list too, as the account the mount names, with Dirnex's saved password for it or the Connect sheet filled in. A mount of a folder inside a share still goes up to its parent. |
| **Cloud mount** | iCloud Drive, Google Drive, OneDrive, Dropbox and Box under `~/Library/CloudStorage` / `~/Library/Mobile Documents`. These are **real local paths**, so they inherit the Local column except where noted.<sup>1</sup> |
| **Archive** | A zip/tar/7z/… browsed as a folder tree (`archive:`), including nested archives.<sup>2</sup> |
| **SFTP** | A connected SSH account. |
| **FTP** | FTP and FTPS. |
| **WebDAV** | A connected WebDAV account over HTTPS or plain HTTP — Nextcloud, ownCloud, a Synology or QNAP NAS, a hosted service — starting at the path the account's root is.<sup>5</sup> |
| **S3** | A connected **bucket** (`s3:`) — Amazon S3 and every S3-compatible service. |
| **S3 acct** | An **account** pane (`s3account:`) whose rows are buckets, not files. |
| **Photos** | The system Photos library (`photos:`), browsed through PhotoKit as years, months and each asset's **original** files — a Live Photo is two rows — and as `Albums`, the albums and folders a person made. Read-only.<sup>4</sup> |
| **Results** | A virtual results listing: ⌥F7 hits, a saved search, Recents, and the merged **iCloud Drive** sidebar row.<sup>3</sup> |
| **Trash** | The merged Trash — `~/.Trash` plus every volume's and every file provider's, presented as one place (PLAN.md §M8). |

<sup>1</sup> Two differences, both about **placeholder** (evicted / online-only) files: a byte-touching
operation downloads first, visibly, with a Stop (`CloudDownloadPrompt`), and a recursive sweep
refuses to materialize a placeholder rather than silently pulling a whole cloud drive
(`SF_DATALESS`). Google Drive in **mirror** mode exposes no sync state to anyone but Finder, so
badges are blank there — measured, not a gap.
A folder a sync client **left behind** in `~/Library/CloudStorage` (renamed, no longer a File
Provider domain, so without `com.apple.file-provider-domain-id`) is not a Cloud mount: like Finder,
Dirnex gives it no sidebar row, no provider name in the path bar, no place in the merged Trash, and
leaves it out when deciding whether "Dropbox" needs an account label. It is still reachable by browsing
`CloudStorage`, and behaves as a Local folder. The tab chip still draws the cloud glyph there, because
it classifies by territory without touching the disk (<sup>aaf</sup>). Verified live 2026-10-18 on a
real leftover Dropbox folder and an empty `Dropbox-Test`.

<sup>2</sup> A **nested** archive is read-only: its own bytes are already a temp copy, so writes
have nowhere to land. So is a **Windows self-extractor** — an `.exe` with a zip or 7z appended,
often renamed to `.zip`. It browses, previews and copies out like any archive (a 7z behind a stub
smaller than `0x27000`, which `bsdtar` cannot find, is read in-process through a window), but a
rewrite repacks the archive alone and would write it over the program, so every write refuses
(`SelfExtractingArchive`, 2026-09-21). Pressing ⏎ on a file *named* `.exe` still launches it.
A **`.tar.zst`** needs a `zstd` program, since macOS's libarchive has no Zstandard of its own and
macOS ships no `zstd`. Dirnex finds Homebrew's or MacPorts' whether or not it is on the `PATH`
Dirnex was launched with, and on a Mac with none it says the archive needs `zstd` rather than calling
it unreadable (`ZstdTool`, 2026-10-26).

<sup>3</sup> The merged iCloud row is a *place* rather than a set of hits, so it navigates in
place, accepts creates and pastes (they land in the CloudDocs container underneath), and is
watched live. It is still a virtual container: no size bars, no pack, no Open in Terminal.

<sup>4</sup> Verified live on 2026-09-13 against this Mac's library: the sidebar row and the Photos
permission prompt it raised, browsing, the path bar, restore after a relaunch, Quick View, and an
`F5` copy out that arrived byte-identical.
`Albums` lists albums and the folders they sit in, nested as deep as Photos nests them, with each
album holding the same originals a month does; a title a sibling already has is numbered in the
order Photos' sidebar lists them, so `Trips` beside `Trips` reads `Trips (2)`, and a `/` in a title
reads `:`. Two things are not there and cannot be: a **smart album a person made**, which PhotoKit
returns from no fetch at all, and the **system smart albums** (Favorites, Videos, …), which are views
over the library rather than places. Shared albums are left out, as the Library view leaves them out.
Verified live the same day for PLAN.md §M28 Slice 4: a pane refreshing when the library changed
elsewhere, with the refresh floor at 0, and an `F5` export of a Live Photo carrying what Photos' own
export carries. The download of an original that is only in iCloud was run that evening on clips
recorded for it, and needed a fix before its progress and Stop cells were true (<sup>qqq</sup>). The
rest of the Photos column follows from the library answering `isRemoteConnection` with read-only
capabilities and has not been exercised against it.

<sup>5</sup> Verified live in PLAN.md §M32 Slices 3–5 against the NAS over HTTPS and HTTP and against
macOS's own Apache: browsing, the trust alert, restore after a relaunch, F5 both ways, F6, F7, ⇧F4,
F8 with a lock held elsewhere, F4's save-back, a copy inside the account, folder sizes and bars, a
tree refresh, ⌥F7, ⌘C ⌘V, Quick View, the compare window, Synchronize, Create Checksum and Get Info.
`WebDAVLiveIntegrationTests` (Slice 6) runs the verbs under these cells against four Apache endpoints
on every live run: Basic, Digest and a public folder over HTTP, and Basic over HTTPS with a pinned
self-signed certificate. Every cell follows from the backend answering `isRemoteConnection`,
`acceptsUploads` and `[.read, .write, .rename]`. The gestures no suite can drive ran live on
2026-10-24 instead, on the NAS and a throwaway Apache: dragging out to Finder, Open With, Share,
Pack, user scripts, F2 and ⇧F2, Put Back in a `#recycle`, Digest, and a server that refuses COPY
(PLAN.md §M32). **A second server family runs the same suite**: Nextcloud 34's sabre/dav, in a container
the server script starts when its image is on the Mac (PLAN.md §M32, 2026-10-24). Its listing parsed
unchanged. Where it behaves differently, the cell says so: it stores names composed, it deletes a
folder around a file another client has locked, it keeps the date an upload asks for
(<sup>q</sup>), and its tag cannot see a second save inside one second (<sup>mm</sup>).
**Signing in by NTLM and Negotiate** (PLAN.md §M38 Slice 6, 2026-11-10) runs the same suite against two
stand-ins, and no real IIS or Active Directory: an NTLM proxy that verifies the NTLMv2 proof in front
of the Apache above, offering Negotiate beside NTLM as IIS does, and a Kerberos realm with Debian's
Apache and `mod_auth_gssapi` in a container. A named account signs in by Basic, Digest or NTLM; an
account with no name signs in with the Mac's own Kerberos ticket. The Kerberos stand-in is also the
suite's **stock Debian Apache**, whose `mod_dir` redirects any request naming a folder without its
trailing slash. Dirnex names everything bare and, where the server redirects, asks again with the
slash, so a folder there costs one request more per delete, move or stat (PLAN.md §M38, 2026-11-10).

---

## 1. Browsing and navigation

| Functionality | Local | Cloud mount | Archive | SFTP | FTP | WebDAV | S3 | S3 acct | Photos | Results | Trash |
|---|---|---|---|---|---|---|---|---|---|---|---|
| List a folder | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| Enter a folder (`⏎`, double-click) | yes | yes | yes | yes | yes | yes | yes | yes, limited<sup>a</sup> | yes | yes | yes |
| Open in a new tab of the other pane (`⌘⏎`, ⌘-double-click)<sup>aad</sup> | yes | yes | yes | yes | yes | yes | yes | yes, limited<sup>a</sup> | yes | yes | yes |
| `..` row and Go Up (`⌫`) | yes | yes | yes | yes | yes | yes | yes | n/a | yes | n/a | n/a |
| Path bar, breadcrumbs, `⌘L` | yes | yes | yes | yes | yes | yes | yes | yes | yes, partially<sup>fff</sup> | yes, limited<sup>b</sup> | yes, limited<sup>b</sup> |
| Back / forward, history (`⌥↓`) | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes, limited<sup>c</sup> | yes, limited<sup>c</sup> |
| Tabs, split panes, `Tab` focus | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| Move a tab along its strip or to the other pane (`⌥⌘[` `⌥⌘]` `⇧⌘M`, dragging a chip)<sup>aae</sup> | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| A tab chip names its source with the sidebar's glyph<sup>aaf</sup> | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| Sort, column layout, hidden files | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| Type-to-filter, marks, `⌘A`, invert | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| Tree view (`→` to expand) | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| Grid view (View ▸ Grid View)<sup>abk</sup> | yes | yes, limited<sup>abk</sup> | yes, limited<sup>abk</sup> | yes, limited<sup>abk</sup> | yes, limited<sup>abk</sup> | yes, limited<sup>abk</sup> | yes, limited<sup>abk</sup> | yes, limited<sup>abk</sup> | yes, limited<sup>abk</sup> | yes | yes |
| Brief view (View ▸ Brief View)<sup>abl</sup> | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| Live auto-refresh when it changes elsewhere | yes | yes | yes<sup>d</sup> | yes, limited<sup>f</sup> | yes, limited<sup>f</sup> | yes, limited<sup>f</sup> | yes, limited<sup>f</sup> | yes, limited<sup>f</sup> | yes<sup>ggg</sup> | n/a | yes |
| Folder size on `Space` / `⌥⇧⏎` | yes | yes | yes | yes, limited<sup>e</sup> | yes, limited<sup>e</sup> | yes, limited<sup>e</sup> | yes, limited<sup>e</sup> | n/a | yes<sup>hhh</sup> | yes | yes |
| Size visualization bars (`⌃B`) | yes | yes | yes | yes<sup>nn</sup> | yes<sup>nn</sup> | yes<sup>nn</sup> | yes<sup>nn</sup> | yes<sup>nn</sup> | yes<sup>hhh</sup> | n/a<sup>nn</sup> | n/a<sup>nn</sup> |
| Git status column, `.gitignore`-aware sizes | yes | yes | n/a | n/a | n/a | n/a | n/a | n/a | n/a | n/a | n/a |
| A folder's own icon, and a picture of an image, a movie or a PDF as its icon (View ▸ Show Icon Previews)<sup>aao</sup> | yes, partially<sup>aao</sup> | yes, limited<sup>aao</sup> | no<sup>aao</sup> | no<sup>aao</sup> | no<sup>aao</sup> | no<sup>aao</sup> | no<sup>aao</sup> | n/a | yes, limited<sup>aao</sup> | yes | yes |
| Appears in Recents | yes | yes | n/a<sup>oo</sup> | n/a<sup>oo</sup> | n/a<sup>oo</sup> | n/a<sup>oo</sup> | n/a<sup>oo</sup> | n/a<sup>oo</sup> | n/a<sup>oo</sup> | n/a | n/a |
| Reopens at launch / in a saved workspace | yes | yes | yes | yes, limited<sup>ww</sup> | yes, limited<sup>ww</sup> | yes, limited<sup>ww</sup> | yes, limited<sup>ww</sup> | yes, limited<sup>ww</sup> | yes | n/a<sup>aal</sup> | n/a<sup>aal</sup> |
| Back / forward history survives a relaunch<sup>aag</sup> | yes | yes | yes, limited<sup>aag</sup> | yes, limited<sup>aag</sup> | yes, limited<sup>aag</sup> | yes, limited<sup>aag</sup> | yes, limited<sup>aag</sup> | yes, limited<sup>aag</sup> | yes | n/a | n/a |
| Reopen a closed tab (`⇧⌘T`)<sup>aah</sup> | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |

<sup>a</sup> Entering a bucket row is a **connect**, not a listing: `S3AccountBackend` is depth 0
by design (everything below a bucket is the bucket backend). It carries the region-301 correction
and the path-style retry, so it usually just works — but the first entry can raise a connect
sheet where a folder never would.

<sup>b</sup> A virtual listing draws a label, not a walkable crumb trail — there is no directory
to walk to.

<sup>c</sup> Leaving a virtual listing resets the trail, so back cannot return to the hits.

<sup>d</sup> An archive re-reads when its file on disk changes identity (device/inode/size/mtime),
so repacking it under the same name is picked up — and since 2026-09-01 the pane **asks by itself**:
it watches the archive file through an FSEvents stream carrying
`kFSEventStreamCreateFlagFileEvents`, in list and tree mode alike, so a `.zip` rewritten in another
window reaches the rows with no gesture. The flag is the whole of it — a file path without it
reports the path appearing and disappearing and **not** a rewrite in place. There is no watcher on
the members, and there cannot be one: what changed is the container, and the container is what is
watched.

<sup>e</sup> Bounded at **1000 directories** (`DirectorySizeBudget.remote`) because a remote walk
is a billed request and a round trip each — measured 0.601–0.699 s per `ListObjectsV2`, so
1000 directories is ~10 minutes. Cancellable, and abandoned when the pane stops looking. Over
budget the pane says it gave up rather than showing a partial total as if it were the answer.

<sup>f</sup> No remote protocol here reports a change — SFTP has no `inotify`, FTP and WebDAV have no
verb, and S3 has no session to hold a notification open on — so a pane on a server **asks again on a timer**
instead (`RemoteRefreshPolicy`). Limited in three ways, each deliberate. It runs only while the pane
is genuinely on screen: `NSWindow.occlusionState` was probed to go false for a window that is
miniaturized, hidden, ordered out **or covered by another window**, and any of those stands the poll
down entirely. The gap is never shorter than the floor in Settings ▸ Panels (15 s by default, and
**0 means never contact a server unasked**). And a folder that turns out to be slow or expensive to
list is asked less often still — the interval is derived from what the *previous* refresh actually
cost, holding a pane to ~5 % of its wall time, so a 50 000-object prefix (fifty billed
`ListObjectsV2` requests, ~32 s) settles to about one refresh every eleven minutes with no
per-backend number to keep. Nothing is repainted when the listing has not moved, so the ordinary
answer — "the same rows" — costs one request and no work. **Coming back to a pane waives that
stretch**: uncovering its window, returning to Dirnex from another app, clicking into its window from
another Dirnex window or switching to its tab asks again at once if its rows are older than the
floor, and otherwise waits out the rest of the floor. The stretch only governs a pane nobody is
touching. A tree re-lists every open folder in one refresh, and **over FTP they all go over one
login, over SFTP through one session, over WebDAV through one `curl` on one connection**, rather than
one each. Over FTP and WebDAV a password changed on the server then costs one failed login a round
rather than one per open folder, which is what keeps a NAS that locks an account after a few
failures from locking it on a timer (PLAN.md §M32). Measured 2026-10-19 on an FTPES server
41 ms away, a tree with two folders open cost three ~1 s logins a refresh and the poll waited 59 s
between refreshes, so a file written there from elsewhere could take a minute to appear. Over SFTP
the same tree in the running app went from three `Accepted publickey` a refresh to one, against a
throwaway `sshd`. S3 still lists the open folders in turn. FSEvents stays exact and free, which is
why the local and cloud-mount columns are a plain yes.

**A refresh that finds the pane's own folder gone moves the pane up** to the nearest folder that
still exists, on every column and in both list and tree views (2026-10-25). Whether it is gone is
asked of the folder itself before anything moves, because a failed listing is not proof: FTP
answers 550 for a folder the account may no longer open as well as for one that is gone, and a
server that did not answer says nothing about either. The folder and each one above it cost one
`stat` until one answers, so over WebDAV the usual case was two PROPFINDs and then the listing of
where the pane landed (measured against a throwaway Apache). S3 has no folder to lose, since a
prefix whose objects were all deleted lists as empty.

<sup>nn</sup> A bar is a row's share of **its own directory**, so it needs every sibling's total
rather than the cursor's, where the `Space` total above needs one. That is what used to gate the mode
to the local disk, and it was two different mistakes. An **archive** never cost anything — its whole
table of contents is already in memory (5.8 µs a directory, against the local disk's 33 µs) — and it
was gated with the rest by accident. On a **server** the cost is real and is now bounded twice: the
sizer asks the backend for the whole subtree before walking it, which for SFTP is one exec and for S3
one delimiter-less listing, and whatever cannot be answered that way runs under one allowance shared
by the entire column rather than one per row. Measured in the app against a real `sshd`: **9 sessions
for the whole column, against 149** with the exec channel withdrawn. A row the allowance never
reached carries the same marker and tooltip a `Space` walk that gave up does, rather than a dash that
would read as "still measuring". FTP's shortcut is the weakest of the three and still helps: it
cannot move the work to the server, so it makes the same one `LIST` per directory, but it makes a
whole level of them over one login instead of one connection apiece.<sup>ss</sup> WebDAV's is the same
shape, one `Depth: 1` PROPFIND per folder with a whole level in one `curl`: measured in the app over
pinned HTTPS, a column over 250 folders took 251 PROPFINDs on 4 connections in 0.24 s, against 251
connections and 4.2 s for the walk (PLAN.md §M32 Slice 5).<sup>aai</sup> On a virtual
listing whose rows live in a dozen different folders "share of this directory" has no referent
whatever it would cost, which is why those two still read n/a.

<sup>oo</sup> Recents is Spotlight's `kMDItemLastUsedDate` over the local index, so a location macOS
does not index cannot appear in it whatever Dirnex does. The same is true of the ⌘L fuzzy jump, which
records local directories only because it navigates by picking the first candidate still on disk.

<sup>ww</sup> The tab comes back and re-opens its connection when it is first shown — the active
one at launch, the others when you switch to them, so a window of five server tabs contacts one
server rather than five. Two things it will not do on its own, both deliberate. A connection whose
secret is no longer in the Keychain cannot be re-established unattended, so the tab returns saying
so and one gesture (any navigation, or the sidebar row) signs it back in. And with Settings ▸
Panels set to **0 — never contact a server unasked** — the relaunch itself opens nothing: the tabs
are all there and the first gesture connects them. A *nested* archive is the one location that
cannot come back at all: its bytes are a temp extraction of a member of the enclosing archive, so
the file it was mounted from is gone by the next launch.

<sup>fff</sup> The crumbs name the library and draw a translated title over the undated folder,
whose path stays `/Undated` (PLAN.md §M28). What is missing is typing a location with `⌘L`:
`PathBarView.editBase` has no real directory to start from inside the library, the same as a results
listing.

<sup>ggg</sup> The library says when it changed, so a pane on it is woken by the library rather
than by the timer a server gets (<sup>f</sup>): PhotoKit's change observer hears Photos.app and
iCloud alike, and the pane re-lists half a second after a change, once its burst has settled (PLAN.md
§M28 Slice 4). Two of the server's rules still apply — a pane nobody can see waits and catches up
when it is uncovered, and an expensive refresh spaces out the next one — and the floor does not,
since a change that arrives by itself contacts nothing: a Photos pane refreshes even with Settings ▸
Panels at 0. Each month's rows are cached against PhotoKit's change token, so after a change only
what is re-listed pays for names again.

<sup>hhh</sup> A folder's total is the sum of its originals' sizes, so measuring a year reads every
month's names — about 1.1 ms an asset, since a name is the one thing PhotoKit answers per asset
rather than per fetch (docs/NOTES.md ▸ iCloud Photos). It rides the remote size budget
(<sup>e</sup>), so a very large library gives up rather than stalling.

<sup>aad</sup> The same route as `⏎` up to its last step, which lands in a new tab of the other pane
instead of this one, so each cell follows the row above. A folder opens there. An archive opens at its
root, after the fetch or extraction a server or a nested archive needs. A vault image unlocks first,
and a bucket row connects in the other pane. In a results tab `⏎` already opens a folder over there,
so ⌘ changes nothing. A file opens as `⏎` opens it. Exercised live on local folders and a local zip
(2026-10-15); the other columns follow from the shared route and are not exercised live.

<sup>aae</sup> A tab is the same object in its new place, carrying its own cursor, marks, history,
columns, shape and a search's question. Both panes list through the window's one backend, so a tab on
a server, inside an archive or in a vault moves as it is, without reconnecting or re-extracting. A
pane's last tab stays. `⌥⌘[` and `⌥⌘]` run along the strip and on round both panes: off either end a
tab enters the other pane, at its start going right and at its end going left. The keyboard moves
were exercised live on local folders (2026-10-15, crossing and going round 2026-11-02), through the
Window menu's items and the `run operation` verb, and dragging a chip with a mouse (2026-11-02),
along a strip and onto the other pane's. The other columns follow from the shared backend
and are not exercised live.

<sup>aaf</sup> A share, an external drive or a disk image, a vault, iCloud Drive and a cloud provider are all
local paths, told apart by territory and then by the volume the kernel's mount table puts them on, so
the classification never waits on a share that has stopped answering. Exercised live on local
folders, a disk image, Dropbox, iCloud Drive, Recents and a zip (2026-10-15); the other columns are
pinned by tests and not exercised live.

<sup>aag</sup> Each tab keeps its last 80 places, forward ones included, and writes them down with the
tab. What is left out on the way down is what could not come back: a folder inside an unlocked vault
(implicit memory never keeps one), a nested archive's temp extraction, a search or Trash listing, and
a server with no way to reconnect. A trail that visits a server keeps one endpoint per server, so ⌘[
back onto it after a relaunch reconnects by the rules in <sup>ww</sup>. If that cannot happen unattended
(no secret in the Keychain), the folder on screen stays and the status line says why. Nothing is
checked on disk at launch: a folder deleted since is skipped, and dropped from the trail, when ⌘[ or
⌘] reaches it, while one picked by name from the `⌥↓` list is still reported. Exercised live on local
folders (2026-10-19); the other columns are pinned by tests and not exercised live.

<sup>aah</sup> The closed tab is kept as itself, as a move to the other pane keeps it (<sup>aae</sup>), so
it comes back with its history, cursor, marks and shape, a search's hits included, into the pane and
the place it left. One list per window, newest first, 20 deep, for this run only. A tab standing on a
volume that goes away (a vault locked, a disk ejected) is forgotten then. Exercised live on local
folders (2026-10-19), from the File menu, `⇧⌘T` and the scripting verb; the other columns follow from
the shared backend and are not exercised live.

<sup>aal</sup> A search's hits and the merged Trash do not come back themselves: the hits answer a
question asked once, and the Trash is gathered from directories rather than kept
(`TabRestorePolicy`). A tab that shows them **in place of a folder**, which is what a plain click on
Recents, the Trash, a saved search or a tag does, comes back as that folder, in its own sort and on
the row and open folders it was left at, where `⌘[` would have taken it. A saved workspace takes the
same folder. A tab that opened on them, with `⌘`, has no folder under it and is left out as before.
Exercised live on a local volume over Recents (2026-10-31); workspaces and the server columns are
pinned by tests and not exercised live.

<sup>aao</sup> Since 2026-11-11 a folder is drawn with its own icon, so an application, a bundle, Home's
special folders and a folder with a custom icon look as they do in Finder. With View ▸ Show Icon Previews,
on by default, an image, a movie or a PDF is drawn as a Quick Look picture of its content, as Finder's list
view draws it. Text and audio keep their type icons, which say more at row size. Both need the item's own
bytes, so both are drawn only for an item on this Mac's storage with its bytes here (`RowIcon`). Every
other row keeps its type icon, as every row did before. **Local** is partial because an SMB or NFS share
is left out by choice: a read there is a network round trip, and a server that has gone away would hold
it. **Cloud mount** is limited because an item that is not downloaded would be downloaded by the read.
On a server and inside an archive each picture would be a transfer, so none is drawn, by choice; a
package there keeps its type, so an application on a server is drawn as one rather than as a folder.
**Photos** shows the library's own picture of each photo since 2026-12-23 (PLAN.md §M47 Slice 7), at a row's
size and at a tile's. PhotoKit keeps those on this Mac beside the originals and is asked with the network
refused, so none is downloaded. An edited photo is drawn as it was taken, since the row is the original. It is
limited because a photo whose picture is not on this Mac yet, as while it syncs, keeps its type icon until the
picture arrives. Exercised live on local folders,
Home and `/Applications`, in the dark and the light appearance (2026-11-11), and on a month and an album of
Photos, on photos arriving from an iPhone and on a video whose original is only in iCloud, in the dark one
(2026-12-23); the other columns are pinned by tests (`RowIconTests`) and not exercised live.

<sup>abk</sup> Since 2026-12-22 (PLAN.md §M47 Slice 4). The same listing as tiles, per tab, with the list's
keys, marks and commands. What a tile draws follows the row's rule (<sup>aao</sup>), and is **limited** where
that rule reads no bytes: a server's files and an archive's members show type icons, as do files on a mounted
share, cloud files not downloaded, and a photo whose picture is not on this Mac. At a tile's size every other
file is asked for a picture, text and documents included. Since Slice 5 (2026-12-23) F2, dragging, dropping, Force Click and the menus work on a
tile as on a row, by the pane's own rules, so where a row cannot be renamed or dropped on, a tile cannot
either. Marking with a rectangle is the grid's and Brief view's. Exercised live on local folders, on a folder of
photos on a server and inside a zip (Oleg, 2026-12-23), and with drags to and from a mounted SMB share. Pictures
on a server, on a share and in an archive are planned (PLAN.md §M48).

<sup>abl</sup> Since 2026-12-23 (PLAN.md §M47 Slice 8). The same listing as names in columns, filled downwards
and scrolled sideways, per tab. Its icons are the list's, by the list's rule (<sup>aao</sup>), and its keys,
gestures and commands the grid's. The columns are fitted to the names in the listing, which every backend gives,
so nothing about it depends on the location. Exercised live on local folders, on a server and inside a zip (Oleg,
2026-12-23).

## 2. File operations

| Functionality | Local | Cloud mount | Archive | SFTP | FTP | WebDAV | S3 | S3 acct | Photos | Results | Trash |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Copy `F5` (source) | yes | yes | yes, limited<sup>g</sup> | yes | yes | yes | yes | no<sup>h</sup> | yes | yes | yes |
| Copy `F5` (destination) | yes | yes | yes, limited<sup>g</sup> | yes | yes | yes | yes | no<sup>h</sup> | no<sup>jjj</sup> | n/a | n/a |
| Move `F6` | yes | yes | no<sup>g</sup> | yes | yes | yes | yes, limited<sup>i</sup> | no<sup>h</sup> | no<sup>jjj</sup> | yes<sup>aac</sup> | yes |
| Copy between two different accounts | yes | yes | — | yes | yes | yes | yes | — | yes | — | — |
| Copy **inside one account**, without the bytes crossing this Mac | n/a | n/a | n/a | yes, limited<sup>bbb</sup> | **no**<sup>bbb</sup> | yes, limited<sup>bbb</sup> | yes | — | n/a | — | — |
| Copy / paste `⌘C` `⌘V` | yes | yes | yes<sup>j</sup> | yes | yes | yes | yes | no<sup>h</sup> | yes, partially<sup>jjj</sup> | yes, partially<sup>k</sup> | yes, partially<sup>k</sup> |
| Drag and drop, inside Dirnex | yes | yes | yes, limited<sup>j</sup> | yes | yes | yes | yes | no<sup>h</sup> | yes, partially<sup>jjj</sup> | yes, partially<sup>k</sup> | yes, partially<sup>k</sup> |
| Drag **out** to Finder and other apps | yes | yes | yes, partially<sup>j</sup> | yes, partially<sup>k</sup> | yes, partially<sup>k</sup> | yes, partially<sup>k</sup> | yes, partially<sup>k</sup> | no<sup>h</sup> | yes, partially<sup>k</sup> | yes, partially<sup>k</sup> | yes |
| Drag **in** from Finder and other apps | yes | yes | yes, limited<sup>j</sup> | yes | yes | yes | yes | no<sup>h</sup> | no<sup>jjj</sup> | no<sup>k</sup> | no<sup>k</sup> |
| New Folder `F7`<sup>aax</sup> | yes | yes | yes, limited<sup>yyy</sup> | yes | yes | yes | yes | yes, limited<sup>l</sup> | no<sup>jjj</sup> | no | no |
| New / Edit File `⇧F4`<sup>aax</sup> | yes | yes | yes, limited<sup>yyy</sup> | yes | yes | yes | yes | n/a | no<sup>jjj</sup> | no | no |
| Rename `F2`<sup>aax</sup> | yes | yes | yes, limited<sup>ccc</sup> | yes | yes | yes | yes, limited<sup>i</sup> | no | n/a<sup>kkk</sup> | yes | no<sup>m</sup> |
| Multi-rename `⇧F2` | yes | yes | yes, limited<sup>ccc</sup> | yes | yes | yes | yes, limited<sup>i</sup> | no | n/a<sup>kkk</sup> | yes | no<sup>m</sup> |
| Delete `F8` → Trash | yes | yes, limited<sup>o</sup> | n/a | n/a | n/a | n/a | n/a | n/a | no<sup>jjj</sup> | yes<sup>aac</sup> | n/a |
| Delete `F8` → permanent (confirmed) | yes | yes | yes, limited<sup>n</sup> | yes | yes | yes | yes | yes, limited<sup>l</sup> | n/a | yes<sup>aac</sup> | yes |
| Put Back (restore from Trash, or a share's `#recycle`) | yes, limited<sup>iii</sup> | n/a | n/a | yes, limited<sup>iii</sup> | yes, limited<sup>iii</sup> | yes, limited<sup>iii</sup> | n/a | n/a | n/a | n/a | yes, limited<sup>o</sup> |
| Undo `⌘Z` | yes | yes | yes, limited<sup>qq</sup> | yes, partially<sup>p</sup> | yes, partially<sup>p</sup> | yes, partially<sup>p</sup> | yes, partially<sup>p</sup> | yes, partially | n/a | yes | no |
| Background queue, progress bar, Stop | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| `F5`/`F6` ask first, then a progress dialog<sup>aaw</sup> | yes | yes | no<sup>aaw</sup> | yes | yes | yes | yes | no<sup>h</sup> | yes | yes | yes |
| Per-file conflict dialog | yes | yes | yes | yes | yes | yes | yes | n/a | yes | yes | yes |
| Preserve permissions / dates / xattrs on copy | yes | yes | yes, limited | yes, limited<sup>q</sup> | yes, limited<sup>q</sup> | yes, limited<sup>q</sup> | n/a<sup>q</sup> | n/a | yes, limited<sup>lll</sup> | yes | yes |
| Copy a symlink as a symlink | yes | yes | yes | yes, limited<sup>pp</sup> | n/a<sup>pp</sup> | n/a<sup>pp</sup> | n/a | n/a | n/a | yes | yes |
| APFS clone fast path | yes | yes | n/a | n/a | n/a | n/a | n/a | n/a | yes | yes | yes |

<sup>g</sup> `F5` **out of** an archive extracts the marked members into the other pane (which
must be a real folder); `F5`/`F6` **into** a top-level archive adds files to it by repacking,
whatever the other pane is showing — this Mac, a server or another archive (<sup>j</sup>, since PLAN.md
§M36). Move-*out* does not exist — there is nothing to remove from a read-only container.

<sup>h</sup> An account has no verb for "put this file in the account" — its rows are buckets.
Deliberate (`VFSBackendID.acceptsUploads`), not a gap.

<sup>i</sup> A rename or move of a **prefix** on S3 is N copies plus N deletes, so it is **not
atomic**: stopping partway leaves items under both names. No layer can make it otherwise
(PLAN.md §M21). Single objects are one copy + one delete.

<sup>j</sup> An archive member is **copied out**: ⌘V and a drop inside Dirnex extract it to a temp
directory and copy the real file on, through the same funnel `F5` copy-out uses
(`ArchiveTransferSources`), so a mixed selection of archive, local and remote rows travels as one
gesture. It is always a **copy** — a read-only container has nothing to remove afterwards, so ⌥⌘V
drops such a row and a ⌘-forced drag falls back to copying (`TransferAdmission.allowsMove`), the
same rule that makes `F6` move-out not exist. **Into** a top-level archive every gesture adds by
repacking through one funnel (PLAN.md §M36, 2026-11-08): `⌘V`, `⌥⌘V`, a drop from Dirnex or from
another app, and `F5`/`F6`. A row on a server is downloaded first, a folder as a queue job with a bar
and Stop, as `⌥F5`'s are; a member of another archive is extracted first. A move adds and then removes
the originals, to the Trash on this Mac and after the permanent-delete question on a server, which keeps
no Trash. The archive itself, or a folder holding it, is refused, and a nested archive takes nothing,
its mount being a temp copy of a member. A **file** inside an archive drags **out** to other apps
since PLAN.md §M36 Slice 2 (2026-11-08), the way a server's file does: Finder is handed a promise and
the member is extracted when it takes the drop, and any other app is handed the extracted file once
the pointer is over it. A member of an encrypted archive goes out only once this session holds its
passphrase, from a preview, ⏎ or `F5`; before that it drags inside Dirnex only and the status line
says to open a file in the archive first, because asking would put a sheet behind somebody else's
drop. A **folder** inside an archive does not drag out yet. A server's folder does since PLAN.md §M36
Slice 3, and the probe it needed (Finder and a promised folder) answers for an archive's too, so what
is left is the extraction of a subtree behind the promise.

<sup>k</sup> What a drag can and cannot reach, in three parts. A row on a server is dragged **out**
to Finder as an `NSFilePromiseProvider`: the board advertises the file and the bytes are fetched only
if something accepts the drop, through the same funnel `⏎` and `F4` use — so a row already fetched for
a preview drags out with no transfer at all. A marked set is one promise per row, and the drag
session is started with all of them: widening it afterwards carried local files and dropped no
remote ones at all (measured into Finder 2026-10-24, PLAN.md §M32). **Every other app** gets a real
file instead, because Teams, Slack, Chrome and the rest of Chromium refuse a promise outright
(2026-11-03, `RemoteDragHandoff`): when the pointer enters another app's window the board becomes file
URLs and the bytes start coming down. A file that arrives within three seconds drops as usual. One that
takes longer shows its progress under the dragged row, and the app takes it once the pointer has left
and come back. Letting go early refuses the drop and nothing is lost: a set up to the open/edit size
finishes anyway so the next drag is immediate, and a larger one stops and leaves nothing behind. Two
limits follow from a promise being gone once the board has been rewritten: a large file that crosses
another app on its way to Finder has to arrive before Finder will take it, and an app that could have
taken a promise is offered the file URL too (Mail took a 36.1 MB file from S3 this way, 2026-11-03). A
**folder** goes to **Finder** since PLAN.md §M36 Slice 3 (2026-11-08): it is promised as a folder, and
when Finder takes the drop, `F5`'s own queue job stages the tree in the temp root, with its bar and Stop
in Dirnex, and moves it to the path Finder named once all of it is here. Finder draws nothing while it
waits, so the queue bar is the only progress; Stop or a failure leaves nothing in Finder's folder, and a
failure is reported by Dirnex, since Finder says nothing. Run live over SFTP, FTP, WebDAV and S3
(2026-11-08). **Every other app is handed the folder itself** too (2026-11-09): a folder **on this
disk** by its own URL, with nothing made, and a server's once the pointer is over the app, brought
down whole into the temp root. **Entering an app with ⇧ held hands it `<folder>.zip` instead, Finder
included**, because Gmail in Chrome answers "Attachment failed" for a dropped folder while VLC and
Finder take one, and nothing tells a drag which an app wants. ⇧ counts **as the pointer enters**:
Teams and Chrome drop what they read then, so in Oleg's logged drops a ⇧ pressed once over the app was
read and ignored, while a drop with ⇧ held from before the entry took the zip (2026-11-09). The row's
line says "Hold ⇧ and re-enter for a zip" over an app, "Now move out and back in" once ⇧ has changed
over it, "Compressing…" while the zip is made and "As a zip" once it is. A local folder dragged to VLC
landed as the folder with nothing made, and entered with ⇧ held it landed as `<folder>.zip` in Finder,
Gmail and Teams (checked by Oleg, 2026-11-09). The zip is made in the temp root by ⌥F5's packer, is stopped if the drag ends
first, and is removed at the drag's end unless an app took it, when it stays until the next launch
for the upload that reads it; a server's staged tree is kept the same way only if the drop took the
folder. The zip was checked by Oleg in Gmail and Teams, with a local folder and one off the NAS
(2026-11-08), when every app but Finder got one. A
bucket in an account pane and a share
in a server pane are places rather than folders and stay inside Dirnex. And a **virtual listing** — a results tab, the merged Trash — is a
source and never a destination: its rows carry their real paths and copy or drag out per row, while
nothing can be pasted or dropped *into* a listing that has no directory of its own. The merged
iCloud row is the exception, landing in the CloudDocs container underneath.

<sup>l</sup> `F7` in an account pane creates a **bucket** (with S3's stricter naming rules, and a
listing-backed existence check because `HeadBucket` goes stale for ~1 read in 3 after a delete).
`F8` deletes a bucket, and only an empty one.

<sup>m</sup> Rename is deliberately withdrawn inside a Trash: Put Back is keyed on the item's name
in the trash folder's `.DS_Store`, so renaming would orphan the origin record silently and
permanently. Finder refuses the same gesture.

<sup>n</sup> Deleting an archive member **rewrites the archive**. No Trash — but it is
reversible: ⌘Z swaps the container back (▸ <sup>qq</sup>), and the confirmation says which
it will be before it runs.
Top-level archives only.

<sup>aaw</sup> Since 2026-11-17 (PLAN.md §M41 Slice 2), on by default and turned off by the dialog's
"Don't ask again" or Settings ▸ Operations. It is a second view of the same queued job, so every
column that has the queue has the dialog, for `F5`, `F6`, `⇧F5` and Move Keeping Folders. **Not** for
`F5` into or out of an archive, which add or extract by their own route and keep the queue bar alone,
nor for `⌘V`, a drag or a script. Pinned by tests (`TransferDialogTests`), and run live on 2026-11-17
for local copies and moves onto a disk image (§M41 Slice 3); not yet run live with a server at either
end.

<sup>aax</sup> Since 2026-11-18 the name may be a path: `folder A/sub folder A` makes both folders, and
`Folder A/test.txt` makes the folder and then the file, in every column either key reaches. A folder on
the way that is already there is used; a file there is refused by name, and a failure takes back the
folders it made. One ⌘Z removes everything one F7 made, each folder only while it is empty. An
**S3 account** pane keeps F7's name whole, since a bucket name has no folders. Inside an **archive**
the folders are made in the same rewrite, and a member symlink on the way is refused rather than
followed. A leading `/`, a `.` or `..` on the way, and a `/` ending ⇧F4's name are refused with their
reasons. **⌥F5's name takes a path the same way**: `backups/2026/photos` packs `photos.zip` into
`backups/2026` inside the other pane's folder. The job makes those folders just before it writes, in
both runners, and takes them back if it is stopped or fails, so a pack that does not finish still
leaves nothing behind. **F2 takes a path too**, since 2026-11-18: `Archive/2025/report.pdf` moves the
item below its own folder under the last name, making the folders on the way, and one ⌘Z puts it back
and removes them. Occupied names are refused, as is a folder moved into itself; an S3 prefix goes to the
queue as a rename job into the new folder, and inside an archive the folders and the move are one
rewrite. ⇧F2 still refuses a `/`. **F5 and F6 take a folder** in their dialog's field, since
2026-11-19: a path on the other pane's location, relative to its folder or from a root, which is made
with the folders on its way on OK and journaled for ⌘Z; the marks' own folder and one inside a marked
folder are refused under the field. Run live on this Mac's disk (F5, its undo, and the refusal); a
server destination is pinned by `TransferDialogFieldTests` only. Run live on this Mac's disk (F7, its undo and redo, ⇧F4, ⌥F5 into
`backups/2026` and against a file in the way, and F2 with its undo and redo). A server and an archive are pinned by tests
(`NestedCreateRouteTests`, `PathRenameTests`, `ArchiveCreateTests`, and the core's
`NestedCreationTests`, `NestedMoveTests` and `PackFoldersTests`); a cloud mount goes through the same local backend and was not run live.

<sup>aac</sup> Gated per **row**, like <sup>ee</sup>: each hit deletes the way the folder it lives in
does (`DeleteRouting`), so a local hit goes to the Trash and a hit on a server is the confirmed
permanent delete. A set mixing the two is deleted for good, after the confirmation. A hit inside an
archive is refused. A deleted or **moved** hit leaves every results tab showing it, in either
pane — a move as soon as its job finishes, and only for the items that really moved — and ⌘Z puts
a trashed or moved hit's row back with the file, for a hit on this Mac. Since 2026-11-05 the hits
inside a deleted or moved folder leave and come back with it, whether or not the folder was a hit. A hit on a server is not
followed — an undo that puts the file back leaves the row gone — because the check would cost a
round trip per hit on every refresh. A rename, in place or as a job, renames the row in every
results tab in either pane, and since 2026-11-05 a hit inside a renamed folder moves with it; ⌘Z
and ⇧⌘Z of a rename follow it the same way, inside an archive too, where the undo record carries the
member renames its container swap reverses. Search hits and Recents only since 2026-10-14; the iCloud Drive row always could.
Verified live on local hits; a server's hits by tests only.

<sup>o</sup> Two halves, and they meet on a cloud mount. **Put Back** works for anything Finder
trashed to `~/.Trash`, a volume's `.Trashes`, or a Google Drive mount's `.Trash`, and — since M26
Slice 4 — for anything **Dirnex** trashed to any of them, the iCloud trash included. What it
**cannot** do is put back an item *Finder* deleted out of a provider domain, or anything trashed
before that slice shipped: those origins are opaque provider references with no path in them (on
Box a Finder delete does not land on this Mac at all — it goes to Box's server-side trash), and
the flow says so by name rather than guessing at a folder. **F8 on a cloud mount** was broken
outright until M26 — `FileManager.trashItem` refuses every item inside a File Provider domain
(Dropbox, OneDrive, Box, Google Drive, iCloud alike) whenever the app is responsible for itself,
which is every launch that is not from a terminal (PLAN.md §M26, docs/NOTES.md). Dirnex now
performs that move itself, into the same trash `trashItem` would have used, so **F8 works on all
five**; and since **Slice 5** it writes the `ptbL`/`ptbN` record too, so **Finder's own Put Back
works on such an item exactly as it does on one Finder deleted** — measured live in Finder's menu,
with a neighbouring item in the same trash and no record as the control. **Slice 4's own store
stays** and answers where that write cannot happen (no Full Disk Access, a read-only trash) and
for an item *Finder* deleted out of a domain; Put Back merges the two with Finder's record winning
wherever it exists, and where both speak they were written from the same origin. Such an item is
therefore restorable with **⌘Z** (which rides the landing path Dirnex journaled rather than
Finder's record, and is unaffected in every case above), with Dirnex's Put Back, *and* with
Finder's. An ordinary local delete is untouched and keeps Finder's own. What still refuses is what
the *account* refuses: a Google Drive mount root is `dr-x------`, so deleting `My Drive` itself
answers `EACCES` — which M26 Slice 3 stopped wording as a Full Disk Access problem, since that
grant does not gate `~/Library/CloudStorage` and the permission being refused is the one set in
the cloud account.

<sup>iii</sup> **A network share's own recycle bin, not a macOS Trash.** A Synology (Samba's
`vfs_recycle`) keeps a `#recycle` directory per *shared folder*, and since **2026-09-20** Put Back
works on a row inside one. The origin needs no record: the bin mirrors an item's original path as
real directories relative to **its own parent**, so restoring is a move to the same relative path one
level up — measured against a live DSM share, where a file deleted at `probe/sub/nested.txt` sat at
`#recycle/probe/sub/nested.txt`. That makes it *more* dependable than the macOS gesture beside it,
which answers nothing for an item Finder wrote no record for. The restore rebuilds a folder chain
that has since been deleted, never overwrites a name that has come back, and sweeps the empty mirror
folders it leaves in the bin. **Limited** in three ways. It is `#recycle` only — **not** QNAP's
`@Recycle`, whose mirroring is unmeasured, and guessing restores a file to a folder nobody named.
**SMB and WebDAV were verified live**, WebDAV on the NAS on 2026-10-24 with a folder deleted since
included: Apache answers a MOVE into a missing folder with 500 rather than 409, so the backend asks
whether the folder is there before it reports anything. SFTP and FTP follow structurally, since the
origin carries the path's backend (pinned by a unit test) and every verb the restore uses exists on
both, but neither has been exercised against a real server. Over WebDAV the NAS's bin is an ordinary row of the share,
and a WebDAV delete lands in it (measured, PLAN.md §M32). So the delete confirmation asks the server
first: one `Depth: 0` PROPFIND of `<share>/#recycle`, the share being the path's first segment, and
the *may keep a copy* wording below when that is a folder. The sheet waits at most 1.5 s for the
answer and then warns as strongly as ever, dropping a late one. A root below the share cannot see
the bin and keeps the strong wording, and so does Nextcloud, whose trash is outside the files tree.
Whether the bin catches an SFTP or FTP delete has not been measured. And the bin is deliberately not treated as a Trash — `.rename` and
`.trash` are not withdrawn there and it does not join the merged `trash:` listing — because it
belongs to the *server*: it exists only while the share is mounted, and the NAS alone decides what
lands in it. The neighbouring wart was fixed the same day: `trashItem` is refused on an SMB share
(3328), so F8 degrades to the confirmed *permanent* delete and `vfs_recycle` then catches that
`unlink` — so **both** permanent-delete confirmations (F8's fallback and ⇧F8's) now say the server
may keep a copy in `#recycle` rather than promising destruction. They say *may*: the folder being
there does not prove the setting is still on. An item **already in** the bin is the exception and
keeps the strong wording, since a delete there is permanent — measured, and reported the same day
after it shipped the other way (NOTES.md ▸ The Trash). **The bin has to be readable by the account
the share was mounted as**, and that is the server's call: since **2026-10-11** a bin the NAS refuses
to list says so (*"The server refused that…"*) instead of opening as an empty folder, which it did
while DSM's File Station showed three items in it (NOTES.md ▸ SMB). In a tree, expanding it closes
the row again and gives the same sentence. On a Synology the switch is per
shared folder: *Restrict access to administrators only*, under *Enable Recycle Bin*.

<sup>p</sup> Rename, move, New Folder and — since 2026-09-01 — an **attribute change** are journaled
and reversed through the backend, so they undo remotely (▸ <sup>tt</sup> for what that last one can
and cannot promise, since sending old values back is a write a server may refuse). A **permanent delete is not reversible anywhere** — which is every remote delete,
since no remote backend has a Trash. That is a **decision rather than a gap**: inventing one — a
managed `.dirnex-trash/` prefix and a sidecar naming the origin — was weighed and declined
(PLAN.md §7, 2026-08-29), because it costs one cheap rename over SFTP and FTP against N copies plus
N deletes on S3, and a Trash that exists on some backends and not others is a worse promise than
none. What stands in for it is the confirmation, which says outright that nothing can be undone.

<sup>q</sup> **The mode and the modification time are carried in both directions; extended
attributes and ACLs are not, and cannot be** — neither protocol has anywhere to put them, which is a
limit rather than a gap (PLAN.md §M25 Slice 2). What each side manages differs, and what it *cannot*
manage is reported rather than passed over in silence, which is the half that matters: a copy that
quietly drops a mode is indistinguishable from one that kept it until somebody inspects the
destination.

Over **SFTP** an upload rides `put -p`, which carries the nine `rwx` bits and both timestamps exactly
and silently drops set-uid, set-gid and the sticky bit; a mode holding one of those adds a corrective
`chmod` as a second line in the **same** batch, so it costs no extra connection. There is no batch
verb that sets a time, so an SFTP upload's mtime rides `-p` or not at all. Over **FTP** there is no
preserve flag: the mode goes as `SITE CHMOD` and the time as `MFMT`, which is exact and UTC-anchored
(RFC 3659) — the coarse, year-less stamp FTP is known for belongs to `LIST`, not to the protocol.
Both are extensions a server need not implement, and a refusal is latched per connection so no later
file pays to find out again.

A **download** is bounded by neither, because it lands on this machine: `chmod` and `utimes` always
work, so it carries whatever the source's listing reported even on a connection whose server has
refused to keep anything.

**`⌘C` `⌘V` and a drag inside Dirnex carry the same as `F5`**, because the pasteboard payload holds
the mode and the date the listing reported. Before 2026-10-19 it held neither and rebuilt the mode
as `0`. So a pasted or dragged row was carried as mode `000` with no date: a file dragged off an FTP
server landed `----------` with the time of the copy. Read off the code rather than run: an upload to
FTP, and a folder over FTP or SFTP in either direction, were set to `000` at the destination the same
way. An SFTP file upload was spared, because `put -p` reads the mode off the local file.

S3 remains `n/a`: it has no settable mtime, no permissions and no symlinks at all (PLAN.md §M21), and
a row that reports no mode is *absent* rather than dropped — the distinction the whole carry turns
on, since folding the two together would make every S3 copy claim damage it did not do.

**WebDAV carries the date one way, except to Nextcloud.** A download lands here, so it takes the
server's modification time with `utimes`, as SFTP's and FTP's do. The protocol cannot set one on
the server: `getlastmodified` is read-only (PROPPATCH answers 409 "Property is read-only"), and the
Windows client's `Win32LastModifiedTime` answers **200 and changes nothing**, stored as a dead
property, so a 200 from PROPPATCH is never read as a time carried. An F5 upload therefore asks with
Nextcloud's own header, `X-OC-Mtime`, and counts the date as kept only when the answer says
`X-OC-MTime: accepted`. Nextcloud does, to the whole second, and its COPY and MOVE keep the date
after. Apache, the NAS included, ignores the header and says nothing, so there every upload reports
its date as not kept, as before. A COPY and a recreated folder report it everywhere: Nextcloud's
COPY keeps it but says nothing, so the report under-claims there, and MKCOL ignores the header. A
time at or before one day after 1970 is not asked for, since Nextcloud refuses one with a 500 after
writing the bytes (PLAN.md §M32, 2026-10-24). F4's save-back asks for no date. A mode is not
reported, for S3's reason: WebDAV has no permissions at all, so no row shows one (PLAN.md §M32
Slice 4).

**What a copy could not keep is said on the status line under the pane** (PLAN.md §M25 Slice 5b),
never in a dialog, and it is a per-*job* answer rather than a per-connection one — the connection's
accumulator spans its whole life, so reporting that would name the previous transfer every time. The
routine case is why it is not modal: a duplicate **inside one SFTP account** takes the server-side
`cp` route, which carries no timestamp at all, so every such copy drops the modification time by
construction and says so. A local copy carries everything and says nothing.

<sup>ccc</sup> Renaming a member of a browsed archive rewrites the **container** — the same
extract → edit the staged tree → repack → atomic swap that F8 delete and paste-into already use,
with a `moveItem` where those have a `removeItem`. So it costs a full pass over the archive rather
than the cheap in-place rename every other backend does, and it is undoable the same way they are:
the copy taken on the way past is what ⌘Z swaps back. It is "limited" for two reasons. A **nested**
archive is refused, because its own bytes are an extracted temp copy and the rewrite would land
somewhere thrown away; and an archive whose names are in an undeclared code page asks for the code
page **first**, before the inline field opens, since there is no sensible name to edit from and the
rewrite would refuse anyway. Answering it re-lists the archive readable, puts the cursor back on that
same member — by kind, size and folder, since a re-decode changes every name and can reorder the
listing — and re-opens the field there by itself, so F2 reads as one gesture that asked a question in
the middle (▸ <sup>ddd</sup>).

**⇧F2 renames the whole marked set in one rewrite** (2026-11-05). Until then it was a plain no,
because the multi-rename tool renamed each target with the backend's own `moveItem`, which an archive
answers `.unsupported` to. Inside one writable archive the batch now goes to the container once:
every member takes its new name or none does, a folder and a file inside it can both be in the set
(the file moves first), and ⌘Z puts the container back. "Limited" for F2's reasons above, plus one of
its own: a set that spans two archives, or an archive and a folder (a results tab can hold either),
is refused, since one rewrite covers one archive and the backend loop cannot rename a member at all.
A swap or a chain is refused by the tool's planner as anywhere else. The code-page question comes
before the tool opens, as F2's does, and since answering it clears the marks the set is marked again
afterwards.

<sup>yyy</sup> F7 and ⇧F4 inside a browsed archive make the new member by F2's rewrite (2026-11-05):
extract, make the folder or an empty file in the staged tree, repack, atomic swap. The staged `mkdir`
and `O_EXCL` create refuse a name that is already there, a twin differing only in case included, so
nothing in the archive is ever replaced by an empty one. Neither confirms, and ⌘Z puts the container
back. ⇧F4 with a new name makes the empty member first and then opens it as F4 opens any member, so
the row is under the cursor at once and the first save comes back through the write-back question,
as a second rewrite. "Limited" for rename's reasons: each costs a full pass over the archive, a
nested archive and a self-extractor gray both items out, and an archive in an undeclared code page
offers the chooser, after which the key is pressed again (▸ <sup>ddd</sup>). An archive whose names
are hidden shows only its wrapper, while every rewrite works on the payload, so a folder made at its
root lands inside the payload and is not among the rows: the disagreement paste already has there
(NOTES.md ▸ Archives and encryption).

<sup>bbb</sup> A duplicate within one SFTP account is the **server's** work: OpenSSH's `copy-data`
extension gives `sftp` a real `cp` — measured against a real `sshd`, 64 MiB in **0.09 s** for the
whole session against 0.5 s to stage the same file down and back up over *loopback*, where the relay
is flattered by there being no network. It is "limited" because a server need not advertise the
extension and nothing can ask in advance: the client refuses on its own
(`Server does not support copy-data extension`, reproducible with `sftp-server -P copy-data`), the
refusal is latched for the connection, and every later copy is staged through this disk exactly as it
always was (PLAN.md §M25 Slice 3).

What it costs is the **modification time**, and it is reported rather than quietly dropped: `cp`
stamps the copy with *now*, and `sftp`'s batch language has no verb that could set one — so this is
the one route where the staged fallback is *more* faithful than the fast path. The mode is carried in
full, including the special bits `cp` drops, by the corrective `chmod` riding the same batch. That
`chmod` is sent for an ordinary mode too, because an occupied destination is overwritten **in place**
and keeps its own mode.

FTP has no copy verb of any kind — `curl` offers a download and an upload — so a duplicate inside one
account is staged, whatever the two paths are. S3 duplicates inside a bucket, and between two buckets
the same key and service can name unambiguously, with `x-amz-copy-source`.

WebDAV duplicates inside one account with **COPY**, which the server carries out, across shared
folders too (home → share on the NAS). It is "limited" for SFTP's two reasons. A server need not
implement the method, so it is attempted rather than promised: a 501 or 405 is latched for the
connection, and any refusal stages that copy through this disk. And it costs the **modification
time**: Apache's COPY keeps the mode and stamps the copy with the moment it was made, which the
status line reports (PLAN.md §M32 Slice 4). A rename or move inside the account is one MOVE, a
folder included.

<sup>pp</sup> Over SFTP the target is read from the SSH **exec** channel, so it works on an account
that has one and is refused by name on an account that does not (PLAN.md §M25 Slice 4). `sftp`'s own
`ls -la` prints the kind (`l`) with no ` -> target` and the batch language has no `readlink`, so
there is nothing in the protocol to fall back on — an account confined by `ForceCommand
internal-sftp` therefore keeps saying it cannot copy that link rather than writing a broken one.
It degrades per connection, like §M22's search walk: one exec answers a whole directory of links
(77 ms on loopback, the same for one link or twelve), and a refusal is remembered for that
connection. FTP has no symlink verb at all, and WebDAV has no symlinks: a server that follows one
lists what it points at as an ordinary file or folder.

<sup>qq</sup> Every gesture that rewrites a browsed archive — F8 delete, ⌘V/F5/F6 add, an edited
member saved back — is one undo step. There is no diff to journal (the container is repacked whole),
so what is kept is the container as it was, and ⌘Z **exchanges** the two files: the archive takes the
old bytes and the copy takes the rewrite, which is what makes ⇧⌘Z free and costs no second copy. The
limit is the storage decision behind it — Dirnex keeps up to 5 GB of these, oldest given up first, so
an archive larger than the whole budget is rewritten and *not* undoable, and every confirmation sheet
says which of the two it will be before it runs. Undo refuses rather than proceeds if the copy has
since been given up, or if anything else has changed the archive in the meantime. On one APFS volume
the copy is a `clonefile` and consumes nothing: what it really costs is that the archive's old bytes
are not reclaimed until the record leaves the journal.

<sup>jjj</sup> Read-only by decision for PLAN.md §M28: an import, a delete (which would land in
Photos' Recently Deleted) and an album edit are each a write Photos mediates with its own
confirmation, and none is in the milestone. Everything that only *reads* an original — copying it
out, dragging it out, handing it to an app — works.

<sup>kkk</sup> An original keeps the name it was imported with, and PhotoKit has no verb that
changes it. A row's name is that name, numbered `IMG_0001 (2).JPG` when two originals in one month
share it.

<sup>lll</sup> An export carries what Photos' own **Export Unmodified Original** carries, measured
against the same photos exported both ways (PLAN.md §M28 Slice 4). It is a clone of the library's
file, so it keeps that file's mode, its modification time (when Photos stored the original, not when
it was taken) and its `com.apple.cpl.*` markers, and it is **born at the capture date**, a Live
Photo's movie included. Two differences remain: Photos rewrites the quarantine flag with itself as
the agent and adds a last-opened date, and it names a Live Photo's movie `.mov` where the row says
`.MOV`.

## 3. Preview, open and edit

| Functionality | Local | Cloud mount | Archive | SFTP | FTP | WebDAV | S3 | S3 acct | Photos | Results | Trash |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Quick View pane / full size (`⌃Q`) | yes | yes | yes, limited<sup>r, ddd</sup> | yes, limited<sup>s</sup> | yes, limited<sup>s</sup> | yes, limited<sup>s</sup> | yes, limited<sup>s</sup> | n/a | yes, limited<sup>s</sup> | yes | yes |
| A slideshow through the active pane's pictures (View ▸ Slideshow, `⇧⌘S`)<sup>aav</sup> | yes | yes | yes, limited<sup>aav</sup> | yes, limited<sup>aav</sup> | yes, limited<sup>aav</sup> | yes, limited<sup>aav</sup> | yes, limited<sup>aav</sup> | n/a | yes, limited<sup>aav</sup> | yes | yes |
| Quick Look (`⌘Y`) | yes | yes | yes, limited<sup>r, ddd</sup> | yes, limited<sup>s</sup> | yes, limited<sup>s</sup> | yes, limited<sup>s</sup> | yes, limited<sup>s</sup> | n/a | yes, limited<sup>s</sup> | yes | yes |
| Syntax highlighting, Markdown, diagrams in preview | yes | yes | yes | yes | yes | yes | yes | n/a | n/a | yes | yes |
| The images a Markdown file names beside it, drawn in its page<sup>aat</sup> | yes | yes | **no**<sup>aat</sup> | **no**<sup>aat</sup> | **no**<sup>aat</sup> | **no**<sup>aat</sup> | **no**<sup>aat</sup> | n/a | n/a | yes, limited<sup>aat</sup> | yes |
| A Markdown file exported as an HTML or PDF page of its own (File ▸ Export…)<sup>aau</sup> | yes | yes | yes | yes | yes | yes | yes | n/a | n/a | yes | yes |
| Office, iWork and rich-text documents in preview, zoomable and selectable, and an RTF file's source beside its page<sup>rrr</sup> | yes | yes | yes | yes | yes | yes | yes | n/a | n/a | yes | yes |
| CSV and TSV as a sortable, zoomable, filterable table in preview, with the selected row in full in a resizable strip<sup>sss</sup> | yes | yes | yes | yes | yes | yes | yes | n/a | n/a | yes | yes |
| JSON as a zoomable, filterable tree in preview, a list of records (JSON Lines, an array of objects) as the table above, with the selected value's path and text in a resizable strip<sup>ttt</sup> | yes | yes | yes | yes | yes | yes | yes | n/a | n/a | yes | yes |
| XML and property lists as the same tree, attributes as `@` rows and a plist as its keys and values, a root of like elements as the table above<sup>uuu</sup> | yes | yes | yes | yes | yes | yes | yes | n/a | n/a | yes | yes |
| Saved web pages (`.webarchive`, `.mhtml`, `.mht`) drawn as the page in preview, from the archive alone<sup>aaq</sup> | yes | yes | yes | yes | yes | yes | yes | n/a | n/a | yes | yes |
| A link clicked in a rendered page: a file moves the pane's cursor onto it and its heading is scrolled to, a web link opens in the browser<sup>aar</sup> | yes | yes | yes | yes | yes | yes | yes | n/a | n/a | yes | yes |
| A wiki link (`[[name]]`) in a Markdown page drawn as a link to the file it names, and its own text when there is none<sup>aas</sup> | yes | yes | yes, limited<sup>aas</sup> | yes, limited<sup>aas</sup> | yes, limited<sup>aas</sup> | yes, limited<sup>aas</sup> | yes, limited<sup>aas</sup> | n/a | n/a | yes | yes |
| Open in the default app (`⏎`) | yes | yes | yes, limited<sup>t, ddd</sup> | yes, limited<sup>u</sup> | yes, limited<sup>u</sup> | yes, limited<sup>u</sup> | yes, limited<sup>u</sup> | n/a | yes, limited<sup>mmm</sup> | yes | yes |
| Edit `F4`, with save written back | yes | yes | yes, limited<sup>v, ddd</sup> | yes | yes | yes | yes | n/a | no<sup>jjj</sup> | yes | yes |
| Open With… / Share sheet | yes | yes | yes, limited<sup>yy</sup> | yes, limited<sup>yy</sup> | yes, limited<sup>yy</sup> | yes, limited<sup>yy</sup> | yes, limited<sup>yy</sup> | n/a | yes, limited<sup>yy</sup> | yes | yes |
| Always open a type with an app (Open With ▸ Always Open … With)<sup>aap</sup> | yes | yes | yes | yes | yes | yes | yes | n/a | yes | yes | yes |
| Show in Finder | yes | yes | n/a | n/a | n/a | n/a | n/a | n/a | n/a | yes | yes |
| Send to a **Service** | yes | yes | **no**<sup>zz</sup> | **no**<sup>zz</sup> | **no**<sup>zz</sup> | **no**<sup>zz</sup> | **no**<sup>zz</sup> | n/a | **no**<sup>zz</sup> | yes | yes |
| Compare By Contents (`⌥F3`) | yes | yes | yes, limited<sup>w</sup> | yes, limited<sup>w</sup> | yes, limited<sup>w</sup> | yes, limited<sup>w</sup> | yes, limited<sup>w</sup> | n/a | yes, limited<sup>w</sup> | yes | yes |
| In the compare window: copy a change across (`⌥⌘←` `⌥⌘→`), save (`⌘S`), and edit a side in your own editor<sup>vvv</sup> | yes | yes | yes, limited<sup>v</sup> | yes | yes | yes | yes | n/a | no<sup>jjj</sup> | yes | yes |
| Merge a file changed under an `F4` edit, on the server or in its archive (Merge… in the save's question)<sup>www</sup> | n/a | n/a | yes, limited<sup>zzz</sup> | yes, limited<sup>www</sup> | yes, limited<sup>www</sup> | yes | yes | n/a | no<sup>jjj</sup> | yes | n/a |
| Resolve a git conflict (Resolve Conflict… on a file badged U, or as `git mergetool`'s tool)<sup>xxx</sup> | yes | yes | n/a | n/a | n/a | n/a | n/a | n/a | n/a | n/a | n/a |
| Synchronize Directories | yes | yes | **no**<sup>x</sup> | yes, limited<sup>x</sup> | yes, limited<sup>x</sup> | yes, limited<sup>x</sup> | yes, limited<sup>x</sup> | n/a | yes, limited<sup>x</sup> | n/a<sup>x</sup> | n/a<sup>x</sup> |
| Keep synced versions of text files, and merge a file changed on both sides (Merge… on a Synchronize row)<sup>aam</sup> | yes | yes, limited<sup>aam</sup> | n/a | yes, limited<sup>aam</sup> | yes, limited<sup>aam</sup> | yes, limited<sup>aam</sup> | yes, limited<sup>aam</sup> | n/a | **no**<sup>aam</sup> | n/a | n/a |
| Browse *into* an archive file | yes | yes | yes | read-only<sup>y</sup> | read-only<sup>y</sup> | read-only<sup>y</sup> | read-only<sup>y</sup> | n/a | n/a | yes | yes |

<sup>r</sup> The member is extracted to a temp file first; only the **cursor's** member is ever
extracted, never a marked set (a subprocess per row). With M19's member filter this is
0.001 s for a small member of a 600 MB encrypted archive, against 1.53 s before it.

<sup>s</sup> The bytes are downloaded first, and only ever for the cursor row. A file up to the
Settings ▸ Panels limit (10 MB by default) downloads on its own once the cursor has rested on it
for 400 ms, and leaving the row abandons the transfer, so a sweep through a folder spends nothing.
A larger file draws a placeholder card with the name, the size and a Download button, also on
**⌘D** (View ▸ Download Preview) since 2026-09-12. Agreeing to one — the button, ⌘D, or the
⌘Y / ⌃Q confirmation — lets files up to **twice its size on the same connection** arrive on their
own for the rest of the session; Stop on such a download withdraws that, and changing the limit
clears it. A movie or a sound plays from that copy too (PLAN.md §M42), so one past the limit waits
for the Download like any other file: nothing is streamed from a server.

<sup>t</sup> Opens the extracted copy. Read-only — `⏎` writes nothing back (that is `F4`'s job).

<sup>u</sup> Downloads to a temp copy, opens that, and registers it so a save is offered back up.
The upload is a **queued job** since 2026-09-01 — a bar, a Stop and a place in the queue's ordering,
where it used to be a `Task` the window started and forgot — and several saves arriving together are
one job with one confirmation (▸ <sup>aaa</sup>).

<sup>v</sup> A member of a **writable** (top-level) archive only; saving repacks the archive,
preserving encryption and hidden names. A nested archive's member cannot. Several members saved
together are **one repack**, whatever folders they came from inside it (since 2026-09-01), with one
question for the archive rather than one per file.

<sup>ddd</sup> **An archive whose names are in a legacy code page asks which one, on the first
gesture that wants a member's bytes** — `⌃Q`, `⌘Y`, `⏎`, `F4`, `F5` out, paste, `F8`, `F2` and
entering a nested archive alike (M27; widened 2026-09-10 after a report that only the three *write*
gestures asked, every other route reporting the refusal as an ordinary failure). Nothing can infer
the page, so the sheet is a **chooser over a preview** rather than a detector: it offers only the
pages every sampled name actually decodes under, and shows what those names become under the one
selected. The declaration is per archive and lasts the session. The preview that follows the
**cursor** inside `⌃Q`'s mode deliberately stays silent — a question asked because an arrow key
moved is a question nobody asked. Only the names are ever at stake: a zip stores its members' bytes
verbatim whatever the central directory says, so a declaration cannot change a byte of anything you
extract, and the names on disk are untouched until something *rewrites* the archive (`F8`, `F2`,
paste), which repacks them as UTF-8 and flagged — readable everywhere afterwards.

<sup>w</sup> Both sides are brought down first, as one queued job with a determinate bar and a Stop
(PLAN.md §M24 Slice 4) — `ByteComparator` still only ever sees real local paths. Dirnex's own compare
window (PLAN.md §M31) names each side where it lives, the server's or the archive's own path, and an
external diff tool is handed the copies, which keep their real names. The limits are about what the
pair *is*: a folder has no contents to compare. Dirnex's window compares text files of up to 1/32 of
this Mac's memory and never under 64 MiB (PLAN.md §M37 Slice 3), and since Slice 2 a binary pair, a pair
no encoding reads and a pair past that limit open
in its byte view instead of being refused: hex side by side at the same offset, of any size, read a
page at a time off the main thread. An external tool takes anything, and asks first past 64 MiB. The
Synchronize sheet's Compare Contents… brings its pair down the same way since M31 Slice 4; it used to
hand a server pair's own paths to the diff tool.

<sup>vvv</sup> The window edits **lines**, never keystrokes (PLAN.md §M33): a copy replaces one change's
lines on one side with the other side's, and ⌘Z walks every copy back. A side is saved as it was
read: the same encoding, the same byte-order mark, and each unchanged line with its own ending, while
copied lines take the ending most common in their file. A file whose unedited bytes would not come
back identical opens read-only, and the banner says so. Where the save lands depends on where the
file lives.
- **A file on this disk**, a cloud mount's included, is written in place through a coordinated
  write, so it keeps its inode, a second hard link, its mode, owner, ACL, tags, other extended
  attributes and creation date, and an editor holding it open shows the new lines. If the file's
  size or modification date moved since it was read, the window asks before writing, and ⌘Z in a
  pane puts the old bytes back.
- **A server file or an archive member** is saved into the copy the window read and handed to F4's
  own write-back: the server is checked against the revision that copy was downloaded at, a changed
  file gets the write-back's question, and the upload is a queued job. An archive member gets the
  archive's question and one repack, undone as any repack is (▸ <sup>qq</sup>). The window adds no
  undo of its own to either, since an upload has none.
- **A member of a nested archive or a self-extractor, and an iCloud Photos original** have nowhere to
  be written back, so they open read-only, as they are for F4.

Edit Left and Edit Right hand a side to the user's editor the way F4 does — a server or archive copy
registered, so its save is offered back — and the window compares again whenever the file changes.
The window that the copy-conflict dialog opens stays read-only, since its right-hand file is waiting
on that dialog. Verified live on a local pair (PLAN.md §M33 Slices 2, 3 and 5), and on a zip member,
a throwaway SFTP server and a public WebDAV folder (Slice 6). The server files' saves include the
case the check exists for: a newer copy brought down by a preview while the window held an older one.

<sup>www</sup> When F4's save finds the file changed on the server, the question offers **Merge…**
first (PLAN.md §M34 Slice 4): the server's version comes down and opens in the merge window beside the
edit and the version the edit started from, kept when the edit began and replaced by the bytes each
upload sends. The result is saved into the editor's copy and uploaded, checked against the version
merged, so a write meanwhile asks again. It is offered for a save of one file whose three versions
are text within 64 MiB; inside an archive, see <sup>zzz</sup>. **SFTP and FTP are
limited by the check, not the merge:** with no entity tag, the listing gives a size and a time,
minute-resolution over SFTP and coarser over FTP without `MLSD`. Since 2026-10-27, when both agree,
the save brings the server's file down and compares it with the base. So a same-size write in the
minute of the last upload is caught and offered Merge…, where it used to be overwritten
(docs/NOTES.md ▸ sftp). That download is bounded by the Settings ▸ Panels limit (10 MB by default).
Past it, or for a copy with no base, the save rests on the size and time, and such a write still
goes unseen. The upload carries no condition, so a write between the check and the upload is not
caught. WebDAV and S3 compare entity tags and condition the upload on one. Verified live over SFTP,
the same-size case included, and over WebDAV (Slice 6): there a server write made while the question
was up was refused by the upload's `If-Match` with a 412, and the question offered Merge… again.

<sup>zzz</sup> When a member is saved back and its archive has changed since the member was
extracted, the member is read again and compared with the bytes the edit started from, kept when the
edit's watch began (PLAN.md §M37 Slice 4). A change is named in the archive's question, which offers
**Merge…** first for one member: the merge window opens on the archive's version, the edit and that
base, and the result is saved into the editor's copy, then written back through the archive's own
question and rewrite. A set with changed members is offered **Skip Changed Files**, and the members
it skips ask again on their next save. "Limited": a member is checked only where a base was kept, so
an edit opened before this, or a copy a gesture wrote before its watch began (a compare window's
copy across), keeps the question it had; an encrypted archive nobody unlocked in this window reads
as "couldn't be checked" rather than asking for its passphrase, which Merge… does ask for; a member
taken out of the archive reads the same way, and Save Back puts it back; and a change to the same
member between the check and the rewrite is replaced. An archive that has not moved costs one
`stat`, and nothing is read.

<sup>xxx</sup> A file git has badged U opens in the merge window on the versions git holds of it
(PLAN.md §M34 Slice 5), each read as a checkout would write it, so the file's line endings and
encoding survive the save. Save writes the working-tree file and nothing else: no git command Dirnex
runs writes to the repository, and the U stays until `git add`. A file both sides added merges
against an empty base. A deletion on either side, a name only one side has (as a rename to two names
leaves), a link or a submodule, a binary file and a version over 64 MiB are each refused by name.
Only a local working tree has a git status, so nothing on a server, in an archive or in a listing is
badged U. Verified live on scratch repositories stopped in a merge and in a rebase: a take and a
save, a deletion refused, both sides adding a file, and `.git` untouched throughout. `git mergetool`
reaches the same window through `Dirnex --git-merge`, once Settings ▸ Operations has set it up
(PLAN.md §M37 Slice 6). git makes the three versions and waits for the window. Save writes `$MERGED`
alone and keeps no undo copy. A saved window answers 0, which stages the file, and anything else
answers 1. git itself handles a deletion or a link and never calls the tool for one; a binary file
and a version over 64 MiB are refused as above.

<sup>aam</sup> A box in the Synchronize window, off by default and per pair of folders (PLAN.md §M37
Slices 7 and 8). After the sync, each text file of up to 64 MiB that both sides hold is kept once a
byte comparison finds the two equal, under 5 GiB across every pair with the oldest dropped first, in
a folder Spotlight and Time Machine skip. A later scan marks a file whose bytes moved on differently
on each side. Both Directions leaves such a row unticked, a mirror keeps its copy, and Merge… on the
row opens the merge window over the kept version. Save writes the result into both files, and it
becomes the kept version. **A pair with one side on a server keeps only what its sync copied** (PLAN.md
§M38 Slices 8 and 9), since a local pair's proof against both sides' bytes would download every text
file on every sync. Beside each version goes the server row's size, date and tag, and the server's side
counts as changed when that stamp moves, so nothing is downloaded to say so. Merge… brings the server's
file down when pressed, and Save writes the local file and carries the result up as an edited server
file's save is carried, with its check and its question. A same-size SFTP or FTP write inside the
listing's resolution goes unseen, and a `touch` reads as a change. A pair of two servers has no record,
nor does the Photos library, which takes no upload. Seen live over SFTP, FTP, WebDAV and S3, with the server in
either pane (PLAN.md §M38 Slice 10). An upload declined or failed at Save leaves Save enabled, and the next one
carries the result again. Nothing inside
a vault is kept, and an evicted cloud placeholder is neither kept nor read to say what changed.

<sup>x</sup> A side stopped having to be on this disk at PLAN.md §M25 Slice 5c, and what it gains is
comparison by **size**, which is honest anywhere. Comparing by **timestamp** is withdrawn the moment
either side is remote, and for three different reasons: `sftp`'s `ls -la` drops the seconds and, past
about six months, the whole time of day (measured 41 617 s from the truth); FTP's `LIST` stamp is
year-less, zone-less and on the server's clock (a server that answers `MLSD` is exact since
2026-10-19, but the comparison is decided per protocol rather than per server, so FTP stays out); and
S3's `LastModified` and WebDAV's `getlastmodified` are exact and are the *upload* time, which nothing
can set (Nextcloud aside, but the comparison is decided per protocol). Two sides of one coarse
dialect are no better — two files thirty seconds apart list as the same minute, so a mirror would skip
the one that changed.

Comparing by **contents** works anywhere since §M25 Slice 5d, and it is the one comparison a coarse
listing cannot make dishonest — bytes are bytes. The scan is two phases over **one** walk: the walk
classifies every row by size, the pairs whose bytes decide the answer are named from that (both sides
present, both regular files, the same size), and *those* are fetched as one queued job with a
determinate bar and a Stop before anything is read. So the confirmation names the real total, a pair
a size mismatch already settled costs no transfer, and `ByteComparator` still only ever sees real
local paths. Two things it does **not** buy: a difference it finds is still never ranked newer or
older, because reading bytes says nothing about which came later and the clock is the same unusable
stamp; and an evicted cloud placeholder is refused rather than downloaded, because a tree sweep is
not a file anybody pointed at and its bytes cannot be weighed before they are asked for.

Three more things follow from the widening. The scan asks each side for its whole subtree first
(`VFSBackend.subtreeListing`), so a server walks its own tree in one command instead of a connection
per directory — 76 ms against 1010 ms for seventeen directories on loopback — and an account with no
exec channel falls back to the walk. A **delete** says what it will really do: no remote backend has
a Trash, so those items are named as permanent up front rather than promised the Trash and quietly
erased. And a direction whose destination cannot receive files is withdrawn rather than offered and
failed inside the queue. An **archive** stays refused because a sync deletes and deleting a member
rewrites the container — undoable since 2026-09-01 (▸ <sup>qq</sup>), but as one step over the whole
container rather than per item, which is not what a sync's per-file report means; an S3 **account** pane is a connection and
not a folder; a virtual listing has no directory to synchronize.

<sup>y</sup> `ArchiveBackend.init(archiveOnDiskPath:)` needs a real path, so browsing an archive on a
server is fetch-the-whole-file-then-mount — the mirror of packing *to* one, and the only navigation in
Dirnex that says what it costs before it happens (PLAN.md §M24 Slice 6). It is the same confirmation
every M24 gesture raises, so a small archive opens with no dialog and the bytes are shared with every
later gesture over that row. The mount is **read-only**, exactly as a nested archive's is and for the
same reason — its bytes are a temp copy, so a write would land there rather than in the archive on the
server. Walking up at the archive root goes back to the *server's* directory and the breadcrumb names
the server, never the extraction. Writing into one is repack-then-upload and is not built.

<sup>rr</sup> Every one of these refused in one line — `backend == .local`, in
`PanelViewController+UserScript.swift` and its siblings — and none of them needs the file to be
*local*, only to be **a file**. The fetch that supplies one is the marked-set download M24 Slice 2
made a queue job, with a determinate bar, a Stop and per-item failures; what is left for these rows
is the gesture that hands the copies over. Open With and Share stopped refusing at Slice 3, Compare
By Contents and checksums at Slice 4, user scripts at Slice 5, and Pack at Slice 6 — which was the
last of them.

<sup>yy</sup> The marked set is brought down first, as one queued job with a determinate bar, Stop
and per-item failures (PLAN.md §M24 Slice 3). Two limits, both about what a hand-off *is*. A
**folder** that is not on this disk is not a target — it stands for an unknown number of objects in
an unknown number of requests, and copying a tree out is F5's job. And Open With draws its app list
from the row's **name** rather than from a file, so a row with no extension offers nothing to choose
from; the list is otherwise identical, and it appears *before* the download, so escaping out of it
costs nothing. Share cannot do that — `NSSharingServicePicker` derives its services from the items —
so Share fetches first and then presents.

<sup>aap</sup> Since 2026-11-12 the foot of Open With makes an application the default for every file
of the rows' type, Finder's Get Info ▸ Change All…. macOS keeps a default per type, so it is offered only
for rows of one type, and never for a folder, a volume, an application or a type with no extension
(`DefaultApplicationScope`). The submenu is drawn from names, as Open With's list is, so it costs nothing to
open. macOS asks the user in a dialog of its own each time, and once the change is made the rows are opened
in the application through Open With's own path, so a row that is not on this disk is brought down first
(<sup>yy</sup>). Keeping the old application in that dialog opens nothing.

<sup>zz</sup> Services fills a pasteboard **synchronously**, inside the call AppKit makes as the menu
opens, and there is nowhere in it to put a download — blocking the main thread on one is the failure
M24 exists to prevent. A limit rather than a gap: the Services menu simply does not offer this pane
until its rows are files on this disk.

<sup>mmm</sup> Works on a temp copy of the original, as a server row does (<sup>u</sup>), with one
difference that follows from <sup>jjj</sup>: nothing is watched for a save, so an edit made in
another app — or a script that rewrites its argument — stays in the copy.

<sup>rrr</sup> Word, Excel, PowerPoint, Pages, Numbers and Keynote files are converted by macOS's own
Quick Look generators (`qlmanage -p -o`) and shown in Dirnex's web view or PDF view; RTF, RTFD and
OpenDocument text are read in-process. Every location reaches it the way it reaches the Markdown
row, through the local copy Quick View already works from (<sup>s</sup> for a server). Two hard limits
come from the generator, not from a location: a spreadsheet shows at most **4 096 rows** of each
sheet, with nothing on the page to say so, and a file the generator declines (corrupt,
password-protected) falls back to Quick Look's own view. Rich text above 32 MB does too.
Since 2026-11-12 (PLAN.md §M39) an RTF file also offers its source (`1`), colored, from the same decoded
text the text preview reads, and still opens on the document (`2`); the source has the text preview's
limit, the first **4 MB** with the notice saying so. An RTFD or OpenDocument file has one style, the
document: neither is text.

<sup>sss</sup> Parsed in-process from the same decoded text the source view shows, so every location
reaches it through the local copy Quick View already works from (<sup>s</sup> for a server). The hard
limits are the text preview's: the first **4 MB** of a file, with the notice saying so, and a table of
more than 1 024 columns, or a file whose quote never closes, is shown as text instead.

<sup>ttt</sup> Parsed in-process from the same decoded text the source view shows, as a CSV is, so every
location reaches it through the local copy Quick View already works from (<sup>s</sup> for a server).
The hard limits: the first **4 MB** of a file, with the notice saying so and a value or record the cut
splits left out; and a file of more than a million values, or one that is not JSON — JSON5's single
quotes and unquoted keys included — is shown as text instead. A list one level down
(`{"value": [...]}`) stays a tree. The filter (⌥⌘F) searches the keys and values that were read; a
matched object or array keeps its contents, closed, and the way down to each match opens while the
rows it opens stay within 2 000. What it matched is marked in find yellow, in the tree and in the
table alike.

<sup>uuu</sup> Parsed in-process from the same decoded text the source view shows — a binary property
list from the XML it converts to — so every location reaches it through the local copy Quick View
already works from (<sup>s</sup> for a server). The hard limits: the first **4 MB** of a file, with the
notice saying so and a tag the cut splits left out; a file of more than a million nodes, or one that is
not well-formed XML (an end tag that does not match, text outside the root), is shown as text instead,
and a binary property list whose XML would pass 4 MB goes to Quick Look. Comments, processing
instructions and the document type are not rows; an entity the DTD declares is shown as written. A
list of like elements one level below the root stays a tree. The filter (⌥⌘F) searches names or
values, with the JSON tree's rules.

<sup>aaq</sup> Since 2026-11-12 (PLAN.md §M39). Read, converted when it is MHTML, and **sealed** in-process
before WebKit sees it: every origin the page was saved from moves to a scheme nothing serves, so the
page draws from the archive and nothing it lacks can be fetched, whatever the file says. Every location
reaches it through the local copy Quick View already works from (<sup>s</sup> for a server). The hard
limits: a file over **64 MB** keeps Quick Look's own view, which draws a webarchive and not an MHTML
file; a reference the seal cannot find in a resource's text (one escaped inside a script, a host
written with its default port) is not drawn; a frame inside a frame of an MHTML file, which Chrome
writes flat, draws empty; and the page's scripts follow the JavaScript setting, off by default, which
a saved page needs least, being a snapshot of what was on screen.

<sup>aar</sup> Since 2026-11-13 (PLAN.md §M39). In a Markdown page, an HTML file and a saved page, at every
Quick View size. A link resolves against the file's own location, so on a server or inside an archive it
leads to a file there: the active pane's cursor lands on it, entering its folder when that is elsewhere,
the preview follows, and the pane's Back is the way back; from a results listing (search, Recents, the
Trash) the folder opens in a new tab and the results stay. `http`, `https` and `mailto` open in the app
the user chose; anything else is refused by name, as is a link to another computer, a `file:` link in a
document that is not on this disk, and a file that is not there. A saved page's links go to the real
URL its author wrote, and a converted office document's to the web only. The hard limits: `..` past the
top of a location stops at its top, as a browser's does, rather than leading out of the archive or off
the server; and in an HTML file **on this disk** a link to a file that does not exist, or outside the
file's own folder, does nothing and says nothing, because WebKit never asks about it. A server's or an
archive's HTML file is drawn from its bytes, so its links all reach Dirnex.

<sup>aas</sup> Since 2026-11-14 (PLAN.md §M39). `[[name]]`, `[[name|text]]` and `[[name#Heading]]` name a
file beside the document, `.md` added when the name has none, and are drawn as a link only when that
file is there, so `[[Prototype]]` in a JavaScript README stays text. A click then follows it as any link
above. On this disk the disk is asked, a path in the name included, and a name in another case finds
the file on a volume that ignores case. On a server or in an archive the page is drawn from a local copy,
so the names are those the active pane lists in the document's folder, which costs no request: a name
in a subfolder stays text there. Obsidian's search of a whole vault for a name is not made.

<sup>aat</sup> Written down 2026-11-14 (PLAN.md §M39 ▸ Slice 11), and true since M18. A page carries an image
only when the preview can read it beside the document on this disk, in the document's own folder or
below it, up to 32 MB a page; anything else keeps its reference and is not drawn. On a server or in an
archive the preview reads a copy of the one file, alone in a temp folder, so no image beside it is there
to read, and a results listing is local or remote as each row's file is. A page exported to HTML holds
what the preview drew, so it carries the same images (Oleg's call that day). Ours to close, for the
preview and the export together: the images could be read through the document's own backend.

<sup>aau</sup> Since 2026-11-14 (PLAN.md §M39 ▸ Slice 12). The Markdown file under the cursor, wherever it
is: a file on a server or in an archive is brought down first, and a cloud placeholder downloaded, as
Share brings them down. The page lands where F5 would put a file, in the other pane's folder or one
typed in the sheet on that pane's backend, with F5's conflict question and undo, so on this disk, a
cloud mount, SFTP, FTP, WebDAV or S3 alike. A browsed archive or a results listing in the other pane
is refused before the sheet, since an export is a copy and not an add. HTML is one file with the preview's images inlined (<sup>aat</sup>); a PDF is that
page printed on the user's paper in the light palette, with no remote image, as the preview draws none.
The whole file is exported up to 64 MB, where the preview reads 4. **A typed folder that is not there
yet** is offered since 2026-11-18: the first press of Export says so under the form, and a second press
with the field unchanged makes it and every folder on its way, once the page is written, journaled as a
New Folder of its own (⌘Z takes back the copy, then the folders). The deepest folder on the way that is
there has to take writes, and a file standing on the way is named. Run live on this Mac's disk, both
presses and both undos; a server is pinned by the folder check's tests and was not run live.

<sup>aav</sup> Since 2026-11-15 (PLAN.md §M39 ▸ Slice 16). A timer that steps the pane's cursor to the next
picture at full size, so it reaches every location the cursor and Quick View do: the pictures are
chosen by name, with no request, and each is brought to the preview as a cursor step brings it. That is
the limit: on a server each picture is downloaded as the show reaches it, up to the size Quick View
fetches on its own (<sup>s</sup>), and in an archive extracted (<sup>r</sup>), and a picture's turn
starts once it is on screen, so a slow link slows the show rather than skipping pictures. A picture over
that size shows its card for its turn and the show goes on. A results listing walks its pictures across
the folders they came from.

## 4. Find Files (`⌥F7`)

| Functionality | Local | Cloud mount | Archive | SFTP | FTP | WebDAV | S3 | S3 acct | Photos | Results | Trash |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Search at all | yes | yes | yes | yes | yes | yes | yes | yes, bounded<sup>z</sup> | yes | yes, limited<sup>aa</sup> | yes, limited<sup>aa</sup> |
| by **name** | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| by **kind / size / modified** | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| by **file contents** | yes<sup>aay</sup> | yes<sup>aay</sup> | **n/a**<sup>bb</sup> | **n/a**<sup>bb</sup> | **n/a**<sup>bb</sup> | **n/a**<sup>bb</sup> | **n/a**<sup>bb</sup> | **n/a**<sup>bb</sup> | **n/a**<sup>bb</sup> | yes | yes |
| by **Finder tag** | yes<sup>aay</sup> | yes<sup>aay</sup> | n/a | n/a | n/a | n/a | n/a | n/a | n/a | yes | yes |
| Runs off an index (instant) | yes, where Spotlight indexes<sup>aay</sup> | yes, where Spotlight indexes<sup>aay</sup> | no<sup>cc</sup> | no<sup>cc</sup> | no<sup>cc</sup> | no<sup>cc</sup> | no<sup>cc</sup> | no<sup>z</sup> | no<sup>cc</sup> | yes | yes |
| Server-side walk (one request, not one per folder) | n/a | n/a | n/a | yes, limited<sup>dd</sup> | n/a<sup>ss</sup> | **no**<sup>aai</sup> | yes | yes, per bucket<sup>z</sup> | no<sup>nnn</sup> | — | — |
| Live progress + Stop | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| Save the search to the sidebar, re-run later | yes | yes | yes | yes | yes | yes | yes | **no**<sup>z</sup> | yes | yes | yes |
| Edit the search's conditions and run it again in the same tab<sup>aab</sup> | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |

<sup>z</sup> Every bucket the key can see, each searched up to its first **10,000 objects** in the order
S3 lists keys, which Find Files states before the search starts (PLAN.md §M38 Slice 5). M22 refused
this because "search every bucket" is a far more expensive question than the one ⌥F7 asks; the bound
per bucket is the answer, rather than one allowance for the account, which a large bucket early in the
alphabet could spend for every bucket after it. One request per 1000 objects, the first page doubling
as the probe; a bucket in another region or one label too deep for the endpoint's certificate is
re-aimed as entering it would be (`S3LocationCorrection`). A bucket the bound cut short, or one that
refused, is named afterwards and the rest of the search goes on. The buckets a hit lives in are
connected, so a hit opens, copies and previews. Not saved to the sidebar, since a re-run from there
starts with no dialog to state the bound; editing the search in its tab reopens the dialog and works.
Run live 2026-11-10 against a throwaway endpoint that checks every signature, through a real pane and
`curl`: the bound, a refusal and a 301 behaved as described. The dialog, the progress sheet, Stop and the
alert were seen on screen on 2026-11-11 against SeaweedFS's S3 gateway (PLAN.md §M38 Slice 10). Not yet on
real AWS.

<sup>aa</sup> A virtual listing has no directory, so the scope falls back to **Home** — the hits
are real files, but the pane you were looking at is not the scope. The exception is a tab of
**search hits**, where ⌥F7 edits the search behind them instead (<sup>aab</sup>); Recents, the
Trash and iCloud Drive still fall back to Home.

<sup>aab</sup> ⌥F7 on a tab of search hits, or a click on its "Results for …" label, opens Find
Files filled in with that search and asking about the folder it ran in — never the tab's own
`search:` path, whose fields would hide Content and Tags and drop them from the edit
(`SearchPlace`). Find replaces the hits in that tab. Verified live locally and inside a zip; on a
server and in Photos, which take the same walk route as the zip, by tests only.

<sup>aay</sup> **A folder Spotlight does not index is walked** (PLAN.md §M40 Slice 3): an SMB or NFS
share whose volume has indexing off, `/private/tmp`, a hidden folder, one on Spotlight's Privacy list.
`mdfind` answers nothing there and says nothing, so ⌥F7 asks first (`SpotlightCoverage`: `mdutil -s`
for a volume's root, the folder looked up by name in its parent otherwise) and walks when the answer
is no, reading each file's tags and bytes. Contents are then **plain text only**, UTF-8 or UTF-16, case-
and diacritic-insensitive as Spotlight's are, and nothing inside a PDF or a Word file; Find Files says
so under its fields. A file whose bytes are in the cloud (`isDataless`) is never read. "Everywhere"
stays Spotlight's index. Only "This Folder" walks. Verified live 2026-11-18 under `/private/tmp`, by
name, tag and text, from the dialog, a saved search and an edit, with the dialog's note shown there
and not in an indexed folder, whose search still found a PDF's text through Spotlight. On the NAS's
SMB share that Finder mounted, the same day, Spotlight answered 0 for each query and the app found the
same hits, tags and text included, from the dialog and from saved searches. The share's root showed
the note through `mdutil -s`.

<sup>bb</sup> Impossible without downloading everything under the scope in order to grep it.
`SearchFields` **hides** the field rather than accepting it and skipping the clause, which would
return *more* results under the same name.

<sup>cc</sup> A recursive walk of the backend's own listings, bounded by the same
`DirectorySizeBudget` and cancellable at one-listing granularity.

<sup>dd</sup> When the account allows an SSH **exec** channel, the server walks its own tree with
`find` — 501 directories in 98 ms, against 34.3 s of one connection per directory. An
`sftp`-only account (`ForceCommand internal-sftp`) falls back to the per-directory walk, decided
per connection at run time.

<sup>ss</sup> **n/a rather than "no": there is no route to a yes.** FTP has neither an exec channel
nor a delimiter-less listing, and no recursive verb `curl` can send, so its walk is one `LIST` per
directory and always will be — but since 2026-09-01 it is one **connection per level** rather than
one per directory, which is nearly all of the cost. One `curl` carrying a multi-section config lists
a whole level over a single login; measured against a real server over a 159-directory tree, 527
entries and identical results either way: **160 invocations and 159 logins against 4 and 4**,
11.264 s against 0.404 s with the server 50 ms away. `LIST -R` was retired at the
probe — `curl` sends it, but the servers that honour it are the minority and none reachable from
this Mac does, so the fast path would have shipped unverified.

<sup>aai</sup> **No by decision, not for want of a verb.** WebDAV has one, `Depth: infinity`, and Dirnex
never sends it (PLAN.md §M32): the NAS refuses it with 403, as Apache does by default
(`DavDepthInfinity Off`), and where a server allows it the answer is one unbounded document parsed
whole. So a tree costs one `Depth: 1` PROPFIND per folder, as FTP's costs one `LIST`, and what was
closeable — the connection around each of them — is closed the same way: a whole level goes in one
`curl` over one connection (<sup>nn</sup>). An ⌥F7 that needed 261 listings went in six runs, one a
level, in 0.27 s (PLAN.md §M32 Slice 5).

<sup>nnn</sup> Not yet. One PhotoKit fetch could answer every capture date in the library at once,
but names still cost ~1.1 ms an asset, so a search walks month by month like any backend without a
shortcut (<sup>cc</sup>). Left undone at PLAN.md §M38, whose probe measured the saving at about 1 ms a
month while a name cost 2.0 ms an asset through the public call, and found no fetch can filter by name.

## 5. Metadata and macOS integration

| Functionality | Local | Cloud mount | Archive | SFTP | FTP | WebDAV | S3 | S3 acct | Photos | Results | Trash |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Get Info: permissions, flags, dates | yes | yes | read-only<sup>tt</sup> | mode editable<sup>tt</sup> | mode + date editable<sup>tt</sup> | read-only<sup>tt</sup> | read-only<sup>tt</sup> | read-only<sup>tt</sup> | read-only<sup>tt</sup> | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Get Info: owner and group | yes | yes | read-only<sup>tt</sup> | editable with an exec channel<sup>tt</sup> | read-only<sup>tt</sup> | n/a | n/a | n/a | n/a | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Get Info: ACLs, extended attributes | yes | yes | n/a | n/a | n/a | n/a | n/a | n/a | n/a | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Get Info: what a film holds (Video tab) | yes<sup>aaz</sup> | yes, limited<sup>aaz</sup> | no<sup>aaz</sup> | no<sup>aaz</sup> | no<sup>aaz</sup> | no<sup>aaz</sup> | no<sup>aaz</sup> | n/a | no<sup>aaz</sup> | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Get Info: change a Matroska film's title and tracks (Video tab) | yes<sup>abc</sup> | not checked<sup>abc</sup> | no<sup>abc</sup> | no<sup>abc</sup> | no<sup>abc</sup> | no<sup>abc</sup> | no<sup>abc</sup> | n/a | no<sup>abc</sup> | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Get Info: change an MP4's or a MOV's title and tracks (Video tab) | yes<sup>abf</sup> | not checked<sup>abf</sup> | no<sup>abf</sup> | no<sup>abf</sup> | no<sup>abf</sup> | no<sup>abf</sup> | no<sup>abf</sup> | n/a | no<sup>abf</sup> | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Get Info: a song's tags and sound (Audio tab) | yes<sup>aba</sup> | yes, limited<sup>aba</sup> | no<sup>aba</sup> | no<sup>aba</sup> | no<sup>aba</sup> | no<sup>aba</sup> | no<sup>aba</sup> | n/a | n/a | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Get Info: change a FLAC, MP3 or M4A song's tags, other tags and cover (Audio tab) | yes<sup>abe</sup> | not checked<sup>abe</sup> | no<sup>abe</sup> | no<sup>abe</sup> | no<sup>abe</sup> | no<sup>abe</sup> | no<sup>abe</sup> | n/a | n/a | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Get Info: a photo's camera, date, place and words (Image tab) | yes<sup>abb</sup> | yes, limited<sup>abb</sup> | no<sup>abb</sup> | no<sup>abb</sup> | no<sup>abb</sup> | no<sup>abb</sup> | no<sup>abb</sup> | n/a | no<sup>abb</sup> | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Get Info: change a JPEG's, HEIC's, PNG's or TIFF's words, date and place (Image tab) | yes<sup>abd</sup> | not checked<sup>abd</sup> | no<sup>abd</sup> | no<sup>abd</sup> | no<sup>abd</sup> | no<sup>abd</sup> | no<sup>abd</sup> | n/a | no<sup>abd</sup> | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Get Info for several items: move the photos' date taken, set their place, set the songs' shared tags and cover (Image and Audio tabs) | yes<sup>abg</sup> | not checked<sup>abg</sup> | no<sup>abg</sup> | no<sup>abg</sup> | no<sup>abg</sup> | no<sup>abg</sup> | no<sup>abg</sup> | n/a | no<sup>abg</sup> | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Get Info: a PDF's pages, words, text and security (PDF tab) | yes<sup>abh</sup> | yes, limited<sup>abh</sup> | no<sup>abh</sup> | no<sup>abh</sup> | no<sup>abh</sup> | no<sup>abh</sup> | no<sup>abh</sup> | n/a | n/a | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Get Info: an app's version, processors, system and signer (App tab) | yes<sup>abi</sup> | yes, limited<sup>abi</sup> | no<sup>abi</sup> | no<sup>abi</sup> | no<sup>abi</sup> | no<sup>abi</sup> | no<sup>abi</sup> | n/a | n/a | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Quick View: a film's, a song's, a picture's or a PDF's metadata (Metadata tab) | yes<sup>abj</sup> | yes, limited<sup>abj</sup> | yes, limited<sup>r, abj</sup> | not checked<sup>s, abj</sup> | not checked<sup>s, abj</sup> | not checked<sup>s, abj</sup> | not checked<sup>s, abj</sup> | n/a | not checked<sup>abj</sup> | yes | yes |
| Privilege escalation for a root-only change | yes | yes | n/a | n/a | n/a | n/a | n/a | n/a | n/a | yes | yes |
| Finder tags (`⌃T`, tag dots) | yes | yes | n/a | n/a | n/a | n/a | n/a | n/a | n/a | yes<sup>ee</sup> | yes<sup>ee</sup> |
| Cloud sync badges | yes | yes | n/a | n/a | n/a | n/a | n/a | n/a | no<sup>ooo</sup> | yes | yes |
| Download Now / Remove Download | n/a | yes, limited<sup>eee</sup> | n/a | n/a | n/a | n/a | n/a | n/a | no<sup>ooo</sup> | yes<sup>eee</sup> | yes<sup>eee</sup> |
| Create / verify checksum files | yes | yes | verify only<sup>ff</sup> | yes, limited<sup>ff</sup> | yes, limited<sup>ff</sup> | yes, limited<sup>ff</sup> | yes, limited<sup>ff</sup> | n/a | n/a<sup>ppp</sup> | no<sup>xx</sup> | no<sup>xx</sup> |
| Open in Terminal | yes | yes | n/a | yes<sup>gg</sup> | n/a | n/a | n/a | n/a | n/a | no | no |
| Run a user script | yes | yes | yes<sup>aaa</sup> | yes<sup>aaa</sup> | yes<sup>aaa</sup> | yes<sup>aaa</sup> | yes<sup>aaa</sup> | no<sup>aaa</sup> | yes, limited<sup>mmm</sup> | yes, limited<sup>aaa</sup> | yes, limited<sup>aaa</sup> |
| Pack `⌥F5` (create an archive)<sup>aax</sup> | yes | yes | yes<sup>hh</sup> | yes<sup>hh</sup> | yes<sup>hh</sup> | yes<sup>hh</sup> | yes<sup>hh</sup> | n/a | yes<sup>hh</sup> | yes<sup>hh</sup> | yes |
| Encrypted archives / hidden member names | yes | yes | yes | yes<sup>hh</sup> | yes<sup>hh</sup> | yes<sup>hh</sup> | yes<sup>hh</sup> | n/a | yes<sup>hh</sup> | yes<sup>hh</sup> | yes |
| Create / unlock an encrypted vault | yes | yes | n/a | n/a<sup>uu</sup> | n/a<sup>uu</sup> | n/a<sup>uu</sup> | n/a<sup>uu</sup> | n/a | n/a<sup>uu</sup> | no | n/a |
| Saved connection in the sidebar | n/a | n/a | n/a | yes | yes | yes | yes | yes | yes | n/a | n/a |
| Space left, on the sidebar row | yes | no<sup>aan</sup> | n/a | yes, limited<sup>aan</sup> | n/a<sup>aan</sup> | yes, limited<sup>aan</sup> | n/a | n/a | n/a | n/a | n/a |
| Pin to Favorites / Places menu | yes | yes | no | yes, partially<sup>ii</sup> | yes, partially<sup>ii</sup> | yes, partially<sup>ii</sup> | yes, partially<sup>ii</sup> | yes, partially | yes | no | n/a |

<sup>ee</sup> Gated per **row**, not per pane. A trashed file is an ordinary local file, so it
carries a mode, an ACL and tags like any other; a search hit is whatever it happens to be, and since
M22 it can be on a server — `AttributesRoute` then opens the *remote* panel for that row and the tag
and ACL rows are absent, exactly as they would be in the pane the hit lives in. Asking the pane
instead of the row would offer a control from the wrong account.

<sup>eee</sup> The two actions every provider shares, and the only two anybody but Finder can run:
`FileManager.startDownloadingUbiquitousItem` and `evictUbiquitousItem`, measured on iCloud, Dropbox,
Box, OneDrive and a streaming Google Drive (docs/NOTES.md ▸ *Download Now and Remove Download on any
provider*). **Limited** because what Finder's menu shows beyond them — Copy Dropbox link, View on
Box.com, Version History, Lock File, "Always Keep on This Device" — is declared by each provider for
Finder alone, gated on metadata only `fileproviderd` can read, and run through a private API; **Show
in Finder** is the route to those. Download Now on a folder asks for every placeholder inside it,
because the system call does not recurse, and Remove Download on a folder is one request, because it
does. A file the provider will not let go of — not uploaded yet, set to stay on this Mac, or open in
an app — is named with its reason. A mirror-mode Google Drive holds ordinary local files, so there is
nothing to remove there. In the Trash the right-click leaves the pair out; the File menu still acts on
a trashed cloud item.

<sup>ff</sup> Neither `sftp` nor `curl` can hash server-side, so a remote checksum is a full
download of everything in scope — the marked-set fetch note <sup>rr</sup> describes, with
`ChecksumEngine` behind it and the manifest keeping the **remote** names rather than the temp ones
(PLAN.md §M24 Slice 4). **Verifying** is two-phase: the manifest comes down first, because nothing
can know what else to fetch until it has been read, and the files it names come down after — so the
one confirmation names the real total rather than a floor. **Creating** writes the manifest beside
the objects it describes, which on a server is an upload, so it needs a writable destination: a
read-only bucket greys the command out, and a browsed archive greys it out too, because writing into
one is a repack (PLAN.md §M24 Slice 6). Two further limits, both about scope rather than protocol: a
**folder** that is not already on this Mac is refused, since it stands for an unknown number of
objects in an unknown number of requests — copy it over with F5 and checksum the copy — and a file
the walk *discovers* by descending into a marked folder is still subject to the engine's own refusal,
so an evicted placeholder found that way is reported as "not downloaded" rather than silently pulled
down. A row whose transfer failed is reported the same way, never as a mismatch.

<sup>gg</sup> A local shell cannot `cd` to a server, so on SFTP this is an `ssh` session to the
account's own host, in the pane's folder, in the user's own terminal (PLAN.md §M38 Slice 3). A password
reaches `ssh` through a one-shot named pipe, and is never in `argv` or on disk. An account that cannot
run a command, which is what one limited to file transfer is, is refused by name before any window
opens. Seen live in Terminal, iTerm and WezTerm, with a key and with a password (PLAN.md §M38 Slice 10).

<sup>hh</sup> Neither end has to be on this Mac (PLAN.md §M24 Slice 6). The **sources** are brought
down first — the marked-set fetch note <sup>rr</sup> describes — and each one then names its own
directory, so a set staged off a server, a browsed archive's members and a tree's marks at two depths
all pack alike. The **destination** is asked `capabilities(for:)` on its own directory, so a writable
bucket or SFTP folder takes the archive and a read-only one is refused before anything is written; an
archive bound for a server is built in a temp directory and transferred, and the temp is swept
whatever happens. **A folder that is not already here is staged whole and packed** since 2026-08-30:
it is brought down by `CopyEngine` — F5's own engine pointed at a temp directory, which is what the
old refusal told the user to do by hand — and the staged tree is swept when the job finishes rather
than cached, since a directory's staleness cannot be read off a size and a date. **Every pack is a
queue job** since the same day, plain or encrypted, so the build and the upload both have a bar and a
Stop: `bsdtar` prints no progress of its own, but it answers **SIGINFO** with the bytes it has read,
which is the quantity the walk measures in advance (docs/NOTES.md ▸ bsdtar). One limit is left and it
is not ours: a **browsed archive cannot receive** an archive, because `ArchiveBackend` advertises
`.read` alone and writing into one is a repack.

<sup>ii</sup> A pin on a connected account **carries where to reconnect** — a
`StoredServerEndpoint`, the field `PersistedTab` already used — so it survives a quit and opens the
account again from any of the four surfaces that can pick one: the ⌘F popup, a sidebar row, that
row's Open item, and Go ▸ Places. The credential rules are the restore's, because it is the restore's
code: an account needing a password it no longer has comes back disconnected rather than prompting.
A folder on a server can be pinned from the menu or, since PLAN.md §M38 Slice 4, by dragging its row
into the sidebar, and the two make the same pin, seen live for SFTP, FTP, WebDAV and S3. What stays partial is a pin made before the field
existed, which carries no way back and fails as it always did, naming the account; and a bucket row in
an account pane or a share row in a server pane, which cannot be dragged in, because each is reached by
connecting to it and its path does not list.

A pin inside an **SMB share** is a local path, so it has no connection to read back, and it records the
share instead (`PinnedShare`). Picking one while its volume is not mounted mounts the share with the password
the app holds and goes in, under whatever mount point the share gets. A pin made before that record existed
tries the saved SMB servers in sidebar order and keeps the one that mounted. It stays partial in two ways: a
share Finder mounted is recorded only once Dirnex has connected to it, and an account with no saved password is
passed over rather than prompted for.

A pin inside a **vault** is a local path too, and records nothing. Picking one while the vault is locked unlocks
the saved vault of that volume name, with the passphrase on file or by asking for it, and goes in under whatever
mount point the volume gets (`PinnedVault`, since 2026-11-17). That is the place its padlock mark names, and it
comes ahead of the saved servers, which before then were asked for a share of the vault's name. A pin that
recorded a share stays on the share.

A **tab** inside a share is written down with the share the same way, and comes back even though Dirnex
unmounted the share on quit. Its first navigation mounts the share by the rules a restored server tab
reconnects by: the tab in front at launch mounts unless Settings ▸ Panels never contacts a server unasked, any
gesture mounts, and an account with no saved password stands down on the status line. A tab written down
before this, with no share recorded, is still dropped.

<sup>tt</sup> Read-only since M24 Slice 7: a row that is not on this Mac opens
`RemoteAttributesController`, which states **what the listing actually reported** and nothing else.
*Editing* arrived at M25 Slice 5a and is narrower than reading (below), because the two fail
differently — a panel showing a mode it cannot change is honest, and one offering a change it
cannot make is not.

What each backend reports differs, and the panel says so rather than filling a gap: `sftp`'s
`ls -la` and FTP's Unix `LIST` carry a real mode plus an owner and group **as the server spelled
them** (text, never resolved against this Mac's `getpwuid`); an archive carries whatever `bsdtar`
prints, which is names for a tar and bare numbers for a zip, and nothing at all for a directory the
archive omitted; and S3, WebDAV and FTP's DOS/IIS dialect report **no mode, owner or group
whatsoever**, so those rows are absent and a note explains why. S3 and WebDAV show the entity tag
instead, verbatim, a weak `W/` one included. `FileEntry.permissions` is optional for exactly this
reason — the two backends with no mode used to synthesize `0o755`/`0o644`, which was invisible only
because nothing drew it. No remote listing carries an ACL, an extended attribute, an access time or
a birth time, so those are limits rather than gaps. A marked set that is not all local is refused,
because the bulk panel is an editor.

**Writing** (PLAN.md §M25 Slice 5a) is narrower than reading and is decided per connection: SFTP
offers the **mode** and no date, because `sftp`'s batch language has no verb that sets a time at all;
FTP offers **both**, because `SITE CHMOD` carries a mode and `MFMT` writes an exact UTC-anchored
modification time — the one place FTP is the richer protocol. WebDAV offers neither, since it has no
mode and its one time property is read-only (<sup>q</sup>). An account that answers "no such
command" has the control withdrawn for the rest of that connection. **Owner and group are SFTP's
alone, and only for an account that can run a command** (PLAN.md §M38 Slice 2): they go by name over
the exec channel, because `sftp`'s own `chown` and `chgrp` take a number and no listing supplies one.
Root gets a field for each, since nothing lists a server's users. Any other account gets a popup of
its own groups, on items it owns, and no owner, which is all a server lets it do. An account with no
exec channel keeps the read-only rows and says why. A group change clears set-uid and set-gid as a
side effect, so the mode is sent again after it, and its undo does the same, seen live with a real root
login. A saved change is
**read back**, and the panel redraws from what the item carries rather than from what was sent —
`sftp`'s `chmod` reports success
for a mode the server did not store, measured (docs/NOTES.md ▸ sftp / ssh). It has been **undoable
since 2026-09-01**, and ⌘Z there is a *second write* rather than a rewind: the previous values go
back through the same `applyMetadata` Save used, are read back and weighed the same way, and a
server free to refuse the first change can refuse this one — which the panel's note says outright.
What goes on the stack is what the read-back proves **moved**, so a mode that landed as something
other than what was asked is still reversible, while a modification time the transport refused is
not journaled at all: a listing cannot measure a timestamp (`ls -la` rounds to the minute, `LIST` is
zone-less), so the time rests on the verb's own answer and declining to journal one costs a ⌘Z that
does nothing where journaling a wrong one would write an old date over a field the save never
touched.

<sup>uu</sup> A vault is an encrypted disk image that macOS mounts as a volume, so it is a *local*
thing by construction; `hdiutil` cannot attach one over SFTP, FTP or S3. Copying the image file to a
server and back works today and is an ordinary transfer.

<sup>xx</sup> Not the remote reason: a virtual listing has no directory of its own, and a manifest
needs one — it is written *beside* the files it covers. The rows themselves are ordinary files, so
the same gesture works from the folder they actually live in.

<sup>aaa</sup> The marked set is brought down first, as one queued job with a determinate bar, Stop
and per-item failures, and the script is handed the copies (PLAN.md §M24 Slice 5). What makes it
more than a hand-off is the other direction: each copy is **watched**, so a script that rewrites its
argument — `exiftool -overwrite_original`, `sips`, a formatter — has that save carried back to the
server or repacked into the archive, through the machinery F4 already uses. Since **2026-09-01** the
**both** directions are gathered, so a script that rewrote forty files carries them back together
rather than one at a time: the remote ones as one queued run with a combined bar and a Stop, asking
**once** about whatever the pre-upload checks found, and the archive ones as **one rewrite per
archive** with one question each — where before, forty members meant forty full repacks of the same
container, each extracting and re-compressing everything the last had just written. Four limits, and
none of them is about the transfer. A **folder** that is not on this disk is not a target, for the hand-off's
own reason. A panel that is not a folder on this disk exports **no `DIRNEX_CURRENT_DIR`** — the
process runs in the folder holding the first file it was handed, and a script can test for the
variable exactly as it already tests for `DIRNEX_OTHER_DIR` — so a `combined` script with nothing
marked, which acts on the directory rather than on files, refuses there; that is what makes a results
tab and the Trash *limited* rather than a plain yes, and an **S3 account** pane a no, since its rows
are buckets and a bucket is a folder. Anything the script *creates* is not carried anywhere: only the
files it was handed are watched. And a member of a **nested** archive is handed over but not watched,
for the reason F4 gives it — its own bytes are already a temp copy, so a repack has nowhere to land.

<sup>ooo</sup> PhotoKit does not say whether an original is on this Mac before it is asked for — the
`locallyAvailable` key does not exist — so a badge would cost a probe export per row (refused in 2–8
ms when the original is only in iCloud), and evicting one has no public verb. Downloading one is
simply what opening, previewing or copying it does.

<sup>ppp</sup> Both halves need a file the library cannot hold. A manifest is written beside the
files it covers, which here would be an import (<sup>jjj</sup>), and verifying reads a manifest that
sits among the files, where the library holds only photographs and videos. So Create greys out on
`.write` and Verify never finds a manifest under the cursor. Copy the originals out with `F5` and
checksum the copies.

<sup>aan</sup> A volume's tooltip says how much of it is free. A saved WebDAV server's says, under its
address, the space the server reports left to the account: RFC 4331's `quota-available-bytes`, asked
after a listing there and at most every five minutes (PLAN.md §M38 Slice 7). Of the servers measured
only Nextcloud reports it. Apache's `mod_dav`, the NAS's included, answers it 404, and so does an
account without a quota on Nextcloud in effect (`-3`); the tooltip is then the address alone. There is
no total, since what a server reports as used is the folder's and not the account's. A saved SFTP
server's tooltip says the space left "of" a total, as a volume's does: OpenSSH's `statvfs` extension
(`df` in `sftp`) for the filesystem holding the login directory, on the same schedule (2026-11-11). It
is the filesystem's space, not the account's, so an account under a per-user quota is shown the
volume's: measured on the NAS, a 1 GB DSM quota on `homes` left `df` answering the 15 TB volume. A login
directory that holds nothing but folders, as DSM's SFTP root `/` does (its own filesystem is 8 GB), is
answered by the volume its folders are on, in a second session, and by nothing when they are on several
volumes. A server without the extension (`sftp-server -P statvfs`, or one that is not OpenSSH) shows
the address alone and is not asked again until relaunch. FTP has no standard verb for it. A cloud
folder sits on the startup disk, whose own row shows its space, and a provider's account quota is not
read.

<sup>aaz</sup> A fifth tab, Video, last so ⌘1 to ⌘4 keep their tabs, for a file named as Matroska, WebM,
MP4, MOV, AVI or ASF (PLAN.md §M46 Slice 1). It reads the file's headers on this Mac, from a local disk
or a mounted share, and fills after the panel opens: over the share the read is a few round trips. A
cloud placeholder gets no tab, since reading its headers downloads it. A server's file, an archive's
member and a Photos original get none in M46: the readers take any random-access source, and the remote
backends' ranged reads could feed them, but M46 scheduled no slice for it.

<sup>aba</sup> A fifth tab, Audio, on the Video tab's terms (<sup>aaz</sup>), for a file named as FLAC,
MP3, MP2, M4A, M4B, Matroska sound or WMA (PLAN.md §M46 Slice 2): the tags with their cover, the sound,
and the tags with no row of their own. A Matroska file shows its sound and title, and a WMA file its
sound alone, since the core reads neither's tags yet.

<sup>abb</sup> A fifth tab, Image, on the Video tab's terms (<sup>aaz</sup>), for a file named as any
picture ImageIO reads, RAW files among them (PLAN.md §M46 Slice 3): the title, caption, keywords,
rating, creator and copyright, when and where it was taken with Show in Maps, the camera and the
exposure, and the picture's size and colour. ImageIO reads the file here, so it is limited to a local
disk and a mounted share like the other two tabs. A Photos original gets none: Photos keeps its own
copy of these facts, and PhotoKit hands over an original only by exporting it. A GoPro RAW (`.GPR`)
gets the tab too, though macOS gives the name no type (PLAN.md §M46 Slice 13): ImageIO reads its
metadata whole, and its size comes from its DNG tags since ImageIO never decodes its picture. A file
named `.gpr` is read as one only when its first bytes are a DNG's, so a Gerber file so named gets no tab.

<sup>abc</sup> A Matroska or WebM film's title, and each track's name, language and Default, Forced,
Commentary and hard-of-hearing marks (PLAN.md §M46 Slice 4). A change that fits the room the film keeps
beside its header is written there in place; one that does not asks first and then writes the whole
film again as a job in the window's queue, undoable while the copy fits the archive undo budget. Both
write through a local path, so a mounted share takes them too. A cloud mount's downloaded film should
take them as any local write, but no write to a provider's file has been checked. A server's film gets
no fields: the core's writer patches and rewrites a file on this Mac, and M46 scheduled no remote
slice.

<sup>abd</sup> A JPEG's, HEIC's, PNG's or TIFF's title, caption, keywords, rating, creator, copyright, date
taken with its zone, and place (PLAN.md §M46 Slices 5 and 11). The core writes every copy the file keeps of
each (EXIF, XMP, IPTC and a PNG's texts) in place, and ImageIO reads the file back before the save counts;
⌘Z puts the old bytes back while they fit the archive undo budget. An edit goes into every page of a TIFF,
and Save asks first where a later page has a value of its own it would replace. Any other picture keeps the
read-only rows, a RAW file, a GIF and Xcode's own kind of PNG among them, and Save refuses a PNG that keeps
its metadata twice or after the picture. The write goes through a local path, so a mounted share takes it
too. A cloud mount's downloaded
photo should take it as any local write, but no write to a provider's file has been checked. A server's
photo gets no fields, as a film's (<sup>abc</sup>), and a Photos original no tab (<sup>abb</sup>).

<sup>abe</sup> A FLAC, MP3 or M4A song's title, artist, album, album artist, track and disc with their
counts, date, genre, composer and comment (PLAN.md §M46 Slice 6). The core writes an edit into the room
the tag keeps (FLAC's padding, the ID3v2 tag's, an M4A's `free` box), and the whole file into itself
where there is none, and reads it back before the save counts; ⌘Z puts the old bytes back, from the
journal for a small edit and from the archive undo store for the rest. An MP3's ID3v1 tag follows its
ID3v2 tag. Since Slice 10 the cover too: a JPEG or a PNG dropped from another app, pasted or chosen
replaces the picture the tab shows, written first as a front cover, and Remove Cover takes it away; the
song's other pictures stay. Since Slice 14 the other tags too, changed, added or removed in the table under
them. The copyright and the publisher stay as they are. A Matroska or WMA song keeps its read-only rows. The write goes through a local path, so a mounted share takes it too.
A cloud mount's downloaded song should take it as any local write, but no write to a provider's file has
been checked. A server's song gets no fields, as a film's (<sup>abc</sup>).

<sup>abf</sup> An MP4's or a MOV's title, and each track's name, language and Enabled mark (PLAN.md §M46
Slice 7). A change that fits the header's room, its own size or a `free` box beside it, is written over
the bytes it changes, and ⌘Z takes it back from the journal. Where the header comes last, the file grows
or shrinks at the end; where it comes first with no room, the header moves to the end and its old place
becomes a `free` box, which writes megabytes rather than the film and costs it fast start. Either keeps
the bytes it moved in the archive undo store for ⌘Z. The core reads the file back before the save counts,
every track's samples where they were. Save refuses a fragmented film, with the reason, before writing
anything. The write goes through a local path, so a mounted share takes it too. A cloud mount's
downloaded film should take it as any local write, but no write to a provider's file has been checked. A
server's film gets no fields, as a Matroska film's (<sup>abc</sup>).

<sup>abg</sup> Get Info for several marked items (PLAN.md §M46 Slice 8) offers an Image tab when a JPEG, a
HEIC, a PNG or a TIFF is among them and an Audio tab when a FLAC, an MP3 or an M4A is, each saying how many
of the marked items it changes. Where a TIFF's later pages would lose a date or a place of their own, Save
asks first. Every photo's date taken moves by one amount, earlier or later, and can take another
zone; an undated photo keeps none. The place is kept, set or removed. A song field ticked is set on every
song, or cleared where it is empty, and the cover row sets one picture on every song or removes every
song's cover. Save hands one job to the window's queue, which writes each file
through the save Get Info uses for one, and ⌘Z puts every file back while the batch fits the archive undo
store; a batch past it asks first and keeps no undo. Only files with a local path are read, so a mounted
share's should be too, though none was checked. A cloud placeholder is skipped rather than downloaded, and
a cloud mount's downloaded file should take the change as any local write, but none has been checked. A
server's file is left alone, as one file's is (<sup>abc</sup>).

<sup>abh</sup> A fifth tab, PDF, on the Video tab's terms (<sup>aaz</sup>), for a file named `.pdf` (PLAN.md
§M46 Slice 9): the title, author, subject and keywords, how many pages and their size with the paper's
name, whether the pages hold text or are pictures, what the encryption allows, the PDF version, and when
and in what the document was made. CoreGraphics reads the file here, so a local disk and a mounted share
take it, though only a local disk was checked live, and a cloud placeholder gets no tab. A document that
needs a password says so and gives its page count alone. A server's PDF and an archive's get none:
CoreGraphics reads a file or a whole data provider, and M46 scheduled no ranged reader for it.

<sup>abi</sup> A fifth tab, App, on the PDF tab's terms (<sup>abh</sup>), for a folder named `.app`: the
version and build, the bundle id and copyright, what it was made for (a Mac, an iPad app built for the
Mac, or an iPhone app), the processors it runs on, the oldest macOS or iOS it asks for, and who signed
it with their team, the date and whether the hardened runtime is on, which is not said of Apple's own
apps: they carry no runtime flag and are guarded by other means. The signature is read, not checked: a
check hashes every file in the bundle. A link to an app gets no tab, as a link to a film gets none.

<sup>abj</sup> Quick View's "1 Media · 2 Metadata" (PLAN.md §M46 Slice 12). The second tab shows, read-only,
what Get Info's Video, Audio, Image or PDF tab shows (<sup>aaz</sup>, <sup>aba</sup>, <sup>abb</sup>,
<sup>abh</sup>), read from the file Quick View is showing. On this Mac that is the file itself, and a link
above the rows opens Get Info on that tab. An archive's member, a server's file and a Photos original are read
from the copy Quick View already works from (<sup>r</sup>, <sup>s</sup>), so they get the tab with no link:
Get Info would describe the row, not the copy. Checked live for a picture inside a zip; a server's file and a
Photos original take the same path and were not checked live. A cloud placeholder gets no Metadata tab, since
reading it would download it.

## 6. Transfer behaviour

Where the local disk has no equivalent, the row is about how close a remote transfer feels to a
local one.

| Functionality | Local | Cloud mount | Archive | SFTP | FTP | WebDAV | S3 | S3 acct | Photos |
|---|---|---|---|---|---|---|---|---|---|
| Determinate byte progress, downloading | yes | yes | n/a | yes | yes | yes | yes | n/a | yes<sup>qqq</sup> |
| Determinate byte progress, uploading | yes | yes | n/a | **yes, limited**<sup>jj</sup> | yes | yes | yes | n/a | n/a |
| Resume an interrupted transfer | n/a | n/a | n/a | yes | yes | yes, limited<sup>aaj</sup> | yes | n/a | no |
| Split one file over several connections | n/a | n/a | n/a | yes | yes | yes<sup>aak</sup> | yes | n/a | n/a |
| Multipart upload for very large files | n/a | n/a | n/a | **yes**<sup>vv</sup> | **no**<sup>ww</sup> | **no**<sup>aak</sup> | yes | n/a | n/a |
| Stop actually stops the bytes | yes | yes | yes | yes | yes | yes | yes | n/a | yes<sup>qqq</sup> |
| Server-side copy (bytes never touch this Mac) | yes<sup>kk</sup> | yes<sup>kk</sup> | n/a | yes, limited<sup>ll</sup> | **no**<sup>ll</sup> | yes, limited<sup>ll</sup> | yes | n/a | n/a |
| Duplicate a file inside one account | yes | yes | n/a | yes, limited<sup>ll</sup> | yes, limited<sup>ll</sup> | yes, limited<sup>ll</sup> | yes | n/a | n/a |
| Conditional write (nobody overwrote it meanwhile) | n/a | n/a | n/a | yes, limited<sup>mm</sup> | yes, limited<sup>mm</sup> | yes, limited<sup>mm</sup> | yes | n/a | n/a |
| Certificate / host-key trust prompt, saved | n/a | n/a | n/a | yes | yes | yes | yes | yes | n/a |
| Credentials in the Keychain, never in `argv` | n/a | n/a | n/a | yes | yes | yes | yes | yes | n/a |

<sup>jj</sup> `sftp` prints no progress meter to a spawned process, and no flag changes that
(measured in six configurations over a 1 GiB transfer). A **download** watches its own destination
file grow, so it is exact; an **upload** has no observable at all and reports its byte count once,
at the end — unless it is **split**, in which case it reports once per part as each one lands, which
is the finest granularity this protocol allows (<sup>vv</sup>).

<sup>kk</sup> An APFS clone, which is instant and costs no bytes.

<sup>ll</sup> **SFTP has one and FTP has none.** A duplicate inside one SFTP account is the
server's own work through OpenSSH's `copy-data` extension, measured against a real `sshd` at M25
Slice 3 — what it costs is the modification time, and the rest of the detail is under
<sup>bbb</sup>. A server that does not advertise the extension makes the client refuse, the refusal
is latched for that connection, and the copy is staged instead. WebDAV's COPY is the same shape —
the server's work, latched when the server lacks the method, and costing the date on Apache
(<sup>bbb</sup>, <sup>q</sup>).
FTP has no copy verb at all, so its `copyFile` *is* an upload or a download. Everything the fast path cannot serve — a refusing server,
and **every** pair of ends on two different backends, which no server-side verb can address — is
staged through this Mac (`RelayCopy`), costing the file's size in temp space and moving the bytes
twice.

<sup>mm</sup> S3 sends `If-Match`; SFTP and FTP re-`stat` before uploading and tell you if the
file changed since it was fetched, which is a narrower window and not a guarantee. Where the size and
time agree, they also compare the server's bytes with the version the edit started from, within the
Settings ▸ Panels limit (<sup>www</sup>), so a same-size write inside the listing's minute is caught
too. The upload itself is still unconditional. WebDAV does both:
the re-`stat` asks first, and the save then sends `If-Match` with the tag that check read, so a
change landing between the two is refused by the server rather than written over. It is limited by
what the server hands out. Apache's tag is **weak** for the second after any write, and no spelling
of a weak tag can pass `If-Match` (both answered 412 for a file nobody had touched), so a save holding
one sends no condition and rests on the re-`stat`, as SFTP's and FTP's always do (PLAN.md §M32
Slice 4). Nextcloud's tag is strong and is the **same for every write inside one second**, so a
colleague's save landing in the same second as the version Dirnex read keeps the tag, passes
`If-Match`, and is written over (measured, 3 of 3). The window is that one second, and no tag the
server hands out can close it. ⇧F4's create is one PUT with `If-None-Match: *`, so it never truncates a file already
there.

<sup>vv</sup> Above 32 MiB an SFTP upload is cut into parts of 16–32 MiB, **four sent at once**,
each under a hidden name beside the destination; the server joins them with one `cat` over the exec
channel and the file is renamed into place only once the size it reports matches what was sent.
Measured 2026-09-01 through the shipped backend against a real `sshd` behind a 2 MB/s-per-connection
throttle: **16.92 s in one stream against 4.73 s in four parts** for 32 MiB, byte-identical. Three
costs, all stated rather than waved at — the parts are staged one batch at a time on this disk
(128 MiB at most), the join needs the destination's own size again in scratch **on the server** until
it finishes, and the file is created by `cat` rather than by `put -p`, so the mode is applied
afterwards and the **times are reported lost**, the same trade the server-side `cp` makes
(<sup>bbb</sup>). An account confined to the `sftp` subsystem has no exec channel and cannot join
anything: it is asked once, before a byte is sent, and every upload on that connection takes the
single stream — measured, the file still lands byte-identical, in order, with nothing left behind.
What a **failed part** costs is the transfer, not the part: the run is abandoned, the server swept,
and the file sent again in one stream. S3's multipart has no retry unit either — it aborts the upload
and throws — so this is parity rather than a shortfall, and it is the one thing PLAN.md's wording for
this cell described that neither backend does.

<sup>ww</sup> **FTP cannot, and this is a measurement rather than an assumption.** `curl -C <offset>`
on an upload sends **`APPE`**, not `REST`+`STOR`, so it can only ever append at the end. A raw
`REST <offset>` + `STOR` *does* write at an offset — but only into a file that already exists at that
length (`550 No such file or directory` otherwise), and FTP has no way to make one without sending the
bytes: `ALLO` is advisory (`202 No storage allocation necessary`) and there is no `SITE TRUNCATE`.
Two concurrent `APPE`s to one file interleave arbitrarily, with nothing naming which half is which.
So the only route sends the file twice, which is worse than sending it once — see *Where remote still
feels unlike local*.

<sup>aaj</sup> A **download** resumes: a partial copy is continued with a Range request, which the NAS
answered 206 with a byte-identical result, and a copy that is already complete starts over rather
than asking for a range past its end, which answers 416 (PLAN.md §M32 Slice 2; the live suite checks
both). An **upload** starts over. RFC 9110 has no partial PUT, and a server must refuse a
`Content-Range` on one. Apache writes at the offset anyway, measured, and that stays unused until a
second server family answers it the same way (PLAN.md §6).

<sup>aak</sup> **A download splits; an upload cannot.** A file over 8 MiB with nothing of it on
disk yet comes down as up to four Range requests at once, in one `curl`, as SFTP's, FTP's and S3's
do (`SegmentedDownloadPlan`, since 2026-10-24). With each connection held to 4 MiB/s, 40 MiB took
10.12 s in one stream and 2.46 s in four, over HTTP, Digest and pinned HTTPS alike; where nothing
limits a connection the split cost 4–8 ms. Every range carries `If-Match` with the tag a `Depth: 0`
stat just read, so a file rewritten meanwhile is refused range by range rather than spliced from two
versions, which is the one exposure S3's split documents and cannot close. A file with no strong tag
(Apache's is weak for the second after a write), a server that answers a range with the whole file,
and one that serves some ranges and refuses the rest all get the single stream, the last two for the
rest of the connection. The stat also proves the login first: four ranges with a wrong password were
four failed logins at once, measured. **Where one stream already fills the link, the split is
slower**: from the NAS over gigabit, 256 MiB took 2.43–2.62 s in one stream (102–111 MB/s) and
2.62–3.29 s in four ranges, about 0.3–0.4 s more, of which joining the pieces is up to 0.15 s. An
**upload** cannot be split for
<sup>aaj</sup>'s reason: a PUT is whole, and the two ways round it are one server family's own each
— Apache's offset PUT, and Nextcloud's chunked-upload API, which is not WebDAV.

<sup>qqq</sup> True only since a fix on the evening of 2026-09-13 for an original that is only in
iCloud. PhotoKit downloads such an original into the library in full before it hands over a byte, and
`cancelDataRequest` stops that download only when the request carries a progress handler. Without one,
Dirnex's bar read zero for the whole download and Stop took effect only after it had finished. The
transport now always sets one and reports the download's fraction of the size until the bytes arrive.
Seen live through Dirnex after the fix: a moving bar, a byte-identical copy, and Stop ending the
download at once with nothing stored. A probe measured the difference the handler makes: with one the
download ends within 1 ms of the cancel, without one it runs to the end (docs/NOTES.md ▸ iCloud Photos).

---

## Where remote still feels unlike local

The two milestones this list was written for have closed: **M24** (every local-only feature, on a
file that is not local) on 2026-08-28 and **M25** (what a remote write carries, and what a remote
delete costs) on 2026-08-29, both archived in [HISTORY.md](HISTORY.md). M36–M40 then took up
what was planned of the **"no"** and **"yes, partially"** cells that are *ours* to close, and the last of
them closed on 2026-11-19. What is left of those cells is unscheduled, apart from the short list at
[PLAN.md](../PLAN.md) §4 ▸ *Still open*. This file is the status;
the plan is the work. Nothing that has already shipped is argued here — a closed gap is simply a
changed cell, and why it changed is in [HISTORY.md](HISTORY.md).

What is **not** scheduled, because it cannot be closed from here — these are the "yes, limited"
rows, and the app is already as close as the technology permits:

- A server-side *walk* over FTP: there is no recursive verb `curl` can send, so the tree costs one
  `LIST` per directory whoever asks. What was closeable — the connection around each of them — was
  closed on 2026-09-01.
- A **split upload over FTP**: the protocol has no way to write at an offset into a file that is not
  already there at full length, and no way to create one without sending the bytes. The full
  measurement is under <sup>ww</sup>; SFTP's own split, which *is* possible because `cat` over the
  exec channel can join what `sftp` cannot write in place, landed on 2026-09-01.
- Content search and Finder-tag search on a server: both need every file's bytes or its xattrs.
- Exact FTP timestamps on a server without `MLSD`: its `LIST` stamps have no seconds and, for a
  recent file, no year. The hour is fixable and was fixed on 2026-10-19 — a saved server can be
  given its own time zone — and a server that answers `MLSD` has given exact UTC times since the
  same day.
- Atomicity of an S3 prefix rename or delete: it is N copies and N deletes, whoever writes it.
- Upload progress over SFTP: `sftp` prints no meter to a spawned process, in any configuration.
- Per-item download percentages from macOS's cloud providers, and sync status in Google Drive's
  mirror mode: neither is exposed to anyone but Finder.
- A cloud provider's **own** Finder menu actions — Copy Dropbox link, View on Box.com, Version
  History and the rest: each is declared for Finder, gated on provider-private metadata and run
  through a private API. Download Now, Remove Download and Show in Finder are what is public
  (<sup>eee</sup>).
- Put Back for an item **Finder** deleted out of a provider domain — the iCloud trash keeps no
  `.DS_Store` at all, and on Box such a delete does not land on this Mac. The origin is an opaque
  provider reference with no path in it. Dirnex's *own* deletes there are covered (M26 Slices 4–5,
  which also give Finder's Put Back back for them).
- Live change notifications from any remote protocol: SFTP has no `inotify`, FTP and WebDAV have no
  verb, and S3 has no session to hold one open on. A poll is not a notification, and nothing can make
  it one.
- Setting a modification time over WebDAV on Apache, the NAS included: `getlastmodified` is
  read-only, the one way of trying that answers 200 changes nothing, and Apache ignores Nextcloud's
  header. Nextcloud takes that header on an upload, and an F5 there carries the date (<sup>q</sup>).
- A split or resumed **upload** over WebDAV: a PUT is whole by RFC 9110 (<sup>aaj</sup>).
