# myfi — my file manager

A personal, dual-pane, Detail-view file browser for Ubuntu (and Windows), written in
Lazarus / Free Pascal (`{$mode objfpc}`, UTF-8 throughout, no Delphi-only
extensions). Current version: 0.15.

Guiding rules: nothing hidden (dotfiles and extensions always show, with no
option to hide them), nothing buried in the right-click menu, and every copy
verified.

## Building

```bash
sudo apt install lazarus            # FPC + LCL + lazbuild
cd myfi
lazbuild myfi.lpi                   # default widgetset (GTK2)
lazbuild --ws=qt5 myfi.lpi          # Qt5:  sudo apt install lcl-qt5 libqt5pas-dev
lazbuild --ws=qt6 myfi.lpi          # Qt6:  needs the Qt6 LCL backend + libqt6pas-dev
./myfi [folder-or-file]
```

Build modes (pick one with `lazbuild --bm="<mode>" myfi.lpi`):

| Mode | What it makes |
| --- | --- |
| `Linux Debug` (the default) | `./myfi`, with debug info |
| `Linux Release` | `bin/x86_64-linux/myfi` |
| `Win64 Debug` / `Win64 Release` | `bin/x86_64-win64/myfi.exe` (cross-compiled; needs the win64 FPC units) |
| `Win32 Release` | `bin/i386-win32/myfi.exe` (needs the i386-win32 units) |
| `Linux WPO Pass1`, then `Linux WPO Pass2` | Linux, whole-program optimised |
| `Win64 WPO Pass1`, then `Win64 WPO Pass2` | Win64, whole-program optimised |
| `Win32 WPO Pass1`, then `Win32 WPO Pass2` | Win32, whole-program optimised |

The WPO passes go in pairs: Pass1 writes the feedback file
(`/tmp/myfi_<os>_<cpu>.wpo`, or `%TEMP%` on a Windows host) and Pass2
rebuilds everything with it.

### Release packages

`./bundleme.sh` builds every WPO pair and packages the results in
`releases/`: a Linux AppImage, Windows installers (Inno Setup under
Wine) and portable zips for Win64 and Win32, an MSIX package for the
Microsoft Store, and a SHA256SUMS file. `--help` lists the options for
leaving parts out; the notes at the top of the script list the tools it
needs (linuxdeploy, Wine with Inno Setup, makemsix, ImageMagick) and the
settings. `--format-only` only sorts and formats the sources. A version that
is already tagged is not built again, as that would overwrite the published
files' local copies: raise the version, or add `--rebuild-published`. The
MSIX package identity is a placeholder until myfi is
reserved in Partner Center.

You can also open `myfi.lpi` in the Lazarus IDE and press F9. The code uses
only plain LCL, so any widgetset works. Pick whichever looks best on your
desktop. It was built and tested with GTK2 and Qt5.

### Runtime helpers (all standard on Ubuntu)

| Tool | Package | Used for |
| --- | --- | --- |
| `7z` | `7zip` | compress, extract, test zip/7z/rar/iso |
| `tar` | `tar` | tar.gz / tar.xz / tar.zst extraction |
| `gio` | `libglib2.0-bin` | Move to Trash |
| `xdg-open` | `xdg-utils` | opening files with their default app |
| `net` | `samba` | the Sharing tab (also join the `sambashare` group) |
| `lsblk`, `udisksctl` | `util-linux`, `udisks2` | listing and mounting disks that are not mounted |

### On Windows

The same program builds for Win64 (`Win64 Release`). What differs:

- **7-Zip** must be installed for compress / extract / test (it is found on
  the `PATH`, beside `myfi.exe`, or in `Program Files\7-Zip`). tar archives
  use the `tar.exe` that comes with Windows 10 and later.
- **Del** moves to the Recycle Bin; files open with their default program.
- Copy, Cut and Paste use Explorer's file clipboard, so files can be pasted
  between myfi and Explorer either way.
- Verified copies flush to disk, then read the copy back with the cache
  bypassed (unbuffered I/O) before it is put in place.
- Properties has an **Attributes** tab (read-only, hidden, archive) instead
  of Permissions and Sharing.
- Settings live in `%LOCALAPPDATA%\myfi\`, bookmarks there too (there is no
  GTK bookmarks file to share). Custom actions and the terminal command run
  through `cmd.exe`; the default terminal is Windows Terminal (`wt`), or
  `cmd` if it is missing.
- The sidebar lists the user's shell folders and the drives.
- Symbolic links are copied as links; making one needs Developer Mode or an
  administrator, and otherwise the copy reports an error for that link.

## Keyboard

| Key | Action |
| --- | --- |
| Tab | switch pane |
| Enter / Backspace | open / parent folder |
| `..` row (double-click or Enter) | parent folder; drop onto it to move or copy there |
| Alt+Left / Alt+Right / Alt+Up | back / forward / up |
| Ctrl+L | edit the path bar |
| letters | jump to the matching name (type-ahead, never a search) |
| Insert, Ctrl+click, Shift+click, Shift+arrows | select; Ctrl+A / Esc select all / none |
| Space | calculate folder size |
| F2 | rename (base name selected; F2 again = whole name) |
| F3 | single / dual pane |
| F4 | Open in Terminal |
| F5, Ctrl+R | refresh |
| Shift+F5 / F6 | copy / move to the other pane (verified) |
| F7, Ctrl+Shift+N | new folder |
| F9 | show / hide sidebar |
| Ctrl+B | go to the sidebar: arrows move and open, Enter opens or mounts, Tab / Right / Esc back to the files |
| Del / Shift+Del | Trash / delete permanently |
| Alt+Enter | Properties |
| Menu key, Shift+F10 | context menu |
| Ctrl+C / Ctrl+X / Ctrl+V | copy / cut / paste (Nautilus clipboard format) |
| right-click the path bar → Paste into Folder | paste the copied or cut files into the folder shown there |
| Ctrl+Shift+C | copy full path (right-click → Copy path for name / folder / relative) |
| Ctrl+D | bookmark folder |
| Ctrl+; | in a text field (rename, new folder, path bar): type the date and time, e.g. `2026-12-10_1742-` |
| Ctrl+T / Ctrl+W / Ctrl+Tab | new tab / close tab / next tab |
| Ctrl+Shift+T | reopen the last closed tab (with its history) |
| Ctrl+U / Ctrl+Shift+U | swap the panes' folders / show this folder in the other pane |
| Ctrl+wheel, Ctrl+Num+ / Num−, Ctrl+0 | zoom (all text and layout) |

**Drag and drop.** Drag files to the other pane, onto a folder row, or onto a
sidebar place. Within one drive a drop moves, across drives it copies; hold
Ctrl to copy or Shift to move. Files can also be dropped in from other
programs, and dragged out to them (Nautilus, Explorer, the desktop, a
terminal, an upload box): there the receiving program chooses copy or move.

Right-click a column header to switch Type sorting between extension and Kind.

☰ → *Font…* picks the font and size for all of myfi's text (zoom still
applies on top); *Default* goes back to the system font. ☰ → *Create desktop
shortcut…* puts myfi in the applications menu and on the desktop (a `.lnk` on
Windows; under Wine, a Linux shortcut that starts the `.exe` through Wine).
myfi offers this once at start-up when there is no shortcut.

## Your files (`~/.config/myfi/`)

| File | Purpose |
| --- | --- |
| `settings.ini` | window, zoom, split ratio, tabs, sort, recent folders, terminal command, behaviour switches |
| `kinds.ini` | Kind groups (Text, Document, Ebook, Image, Video, Archive, Source): edit freely |
| `actions.ini` | your own context-menu commands, with `%d %p %n %f` placeholders and optional shortcuts |
| `scripts/` | your scripts for the right-click Scripts submenu |
| `copy.log` | every copy and move: size, SHA-256, VERIFIED / MISMATCH |
| `empty-folders.log` | every empty folder removed and junk file trashed |

All files are written atomically (temporary file, fsync, rename). Bookmarks
live in `~/.config/gtk-3.0/bookmarks`, shared with Nautilus and GTK dialogs.
Use ☰ → *Reload Kinds and actions* after editing.

Useful `settings.ini` switches in `[Behaviour]`: `TerminalCommand`,
`VerifyCopies`, `ConfirmExtensionChange`, `JunkCountsAsEmpty`,
`AutoRemoveEmptySource`, `DimDotfiles`, `JunkFiles`, `ProtectedFolders`,
`OfferDesktopShortcut`, `TimestampFormat` (for Ctrl+;, a FreePascal
`FormatDateTime` pattern: `mm` is month, `nn` minutes; default `yyyy-mm-dd_hhnn-`). `[Window]` holds `FontName` and `FontSize` (empty and
0 mean the system's).

## Features

- Dual pane with per-pane tabs and history; single-pane toggle; sidebar with
  Places, shared Bookmarks, Drives and GNOME network mounts. The sidebar is
  as wide as its widest item until you drag its edge (double-click the edge
  to fit again); the wheel scrolls it, and after a click the arrow keys walk
  it. Drives are named by their file-system label and listed alphabetically.
- Detail view only: owner-drawn grid with 1-pixel gridlines, hover, separate
  cursor and selection, hollow glyph for empty folders.
- Sorting: natural, Unicode-aware names; Type by extension (compound
  extensions like `.tar.gz` count as one); optional Kind grouping. By Size,
  empty folders come first among the folders, in either direction.
- Layout computed from font metrics in one routine (no anchors). Columns drop
  Date, then Size, at narrow widths, and the sidebar collapses at
  quarter-screen. Zoom is recomputed from the base every time, so it is
  exactly reversible.
- Job queue: one job per destination device at a time, parallel across
  devices, with pause, cancel and conflict prompts (overwrite / skip / keep
  both / apply to all).
- Verified copy: hashed while reading, flushed and evicted from the page cache,
  read back from disk and compared. Written under a temporary name and renamed
  into place only after it verifies. File and folder dates and permissions are
  preserved. A move on the same drive is a rename; across drives it is copy,
  verify, then delete.
- Tidy moves: when a move leaves its source folders empty, myfi lists them
  and offers to remove them in one click (junk such as Thumbs.db or
  desktop.ini still counts as empty, and is sent to Trash). Protected
  folders are never offered, and every removal is written to
  `empty-folders.log`. Set `AutoRemoveEmptySource=true` to remove them
  without asking. Few file managers do this; most leave you to find and
  delete the empty shells by hand.
- Archives: compress to zip/7z in one click or with options (level, password
  with AES / hidden names, split size); smart extract (single top item lands
  directly, loose files get a folder), which then offers to move an extracted
  RAR and all its volumes (.r00, .r01 … or .part1.rar …) to the Trash;
  extract to folder or to the other pane;
  test; password prompts; zip-slip refusal.
- Properties as plug-in tabs: General, Hashes (MD5, SHA-1, SHA-256, SHA-512,
  CRC32, threaded; paste or compare with clipboard, any checksum format, the
  algorithm found by itself), Permissions (with Allow launching), Open With
  (with Set as default), Sharing (Samba usershares).
- Filter this folder as you type (Ctrl+F; part of a name, or wildcards like
  `*.jpg;*.png`; Esc clears it). Select or deselect by pattern (Num + / Num −)
  and invert the selection (Num *).
- Trash view: Original location and Deleted columns (sortable), Restore
  (recreates the folder if needed; offers "name (restored)" if the place is
  taken again), Empty Trash (also on the sidebar's Trash), Delete permanently.
  The sidebar shows Trash in bold while it holds anything. Drive trashes
  (`.Trash-<uid>`) work the same when opened.
- Checksum (SHA-256) on the right-click menu: Copy SHA-256 (the bare hash
  for one file), Save `name.ext.sha256` or `SHA256SUMS`, and Verify the files
  a checksum file lists. Runs as a job; files are in sha256sum's format
  (escaped names included), and BSD-style lines are read too.
- Find files (Ctrl+Shift+F or Alt+F7): a window of its own that searches a
  folder and everything below it in the background, listing results as they
  come: part of a name or wildcards, optional text inside files, match case,
  stay on this drive (which also keeps a search of / out of /proc). Links to
  folders are not followed. Double-click a result to show it in the pane.
  Results show name, type, folder, size and modified date. Click a column
  title to sort by it, again to reverse; drag a title's right
  border to resize the column. Right-click to cut, copy, move to a
  folder or trash. After a move the list is brought up to date: files that
  left the searched folder go, and the search is repeated for those moved
  within it.
- Batch rename (F2 with several selected, or Shift+F2): name and extension
  templates ([N] name, [E] extension, [C] counter with start/step/digits,
  [D] date, [P] folder), find and replace (plain or regular expression),
  case. A live preview flags clashes in red; renaming is two-phase, so swaps
  work, and the whole batch is one undo step.
- Duplicate (Ctrl+Shift+D): "name (copy).ext" beside the original, by the
  usual verified copy. Make link here ("Link to name") or in the other pane.
- Undo (Ctrl+Z, up to 50 steps): rename, move and drag-moves go back; copies,
  duplicates, links and new folders or documents go to the Trash; Move to Trash is restored.
  Each step checks that nothing has taken the item's old place first, so undo
  never overwrites. Permanent deletes cannot be undone.
- Drives in the sidebar: Unmount, and Eject for removable disks (with `gio`,
  no root needed); panes showing the drive step out first. Disks that are
  attached but not mounted are listed dimmed (system partitions such as EFI,
  recovery and swap left out); a click mounts one with `udisksctl` and opens it.
- Trash on other drives: where `gio` will not use a drive's Trash (NTFS,
  exFAT or FAT drives, whose folders all belong to whoever mounted them),
  myfi moves the item to `.Trash-<uid>` at the drive's top folder itself, in
  the freedesktop layout, so Restore and Undo work as usual.
- Empty folders: shown as "empty"; the status bar counts every removable
  empty folder here and below (in the background, skipping `.git`, settings
  folders and other drives; "N+" when a very large tree is cut short) with a
  one-click Remove, pruned deepest first with `rmdir`, junk files (Thumbs.db,
  desktop.ini …) sent to Trash. Also offered after a move empties its
  source (see Tidy moves above).
  Protected: XDG folders (from `user-dirs.dirs`), mount points, `.git`,
  application data (every hidden folder directly in home, such as `.steam`
  or `.wine`, and all inside it; Steam libraries, which hold `steamapps`;
  Wine and Proton prefixes, which hold `drive_c`) and your own list.
  Folders you may not remove (the folder holding them is read-only, or
  sticky and not yours) are not offered or counted; any kept during a
  removal are listed afterwards with the reason.
- Scripts on the right-click menu, as in Nautilus: every program in myfi's
  `scripts` folder, and on Linux every script already in
  `~/.local/share/nautilus/scripts`, is listed in a Scripts submenu
  (subfolders become submenus). A script runs in the current folder with
  the selected items as its arguments and Nautilus's `NAUTILUS_SCRIPT_*`
  variables set; the folder reloads when it ends. A script is a file with an
  execute bit on Linux, or a `.bat`, `.cmd`, `.ps1` or `.exe` on Windows.
  *Scripts → Open scripts folder* makes the folder (with a README.txt) and
  opens it.
- New document from `~/Templates`, Open in Terminal (auto-detects Ptyxis,
  GNOME Terminal, Console, Konsole, Xfce, kitty), custom actions, settings
  persistence. On a Pascal source file (`.pas`, `.pp`, `.lpr`, `.dpr`,
  `.inc`), Open in Terminal types a command that opens it read-only:
  `geany -r` when Geany is on the PATH, else `less` (Linux).

## Planned

- **Next:** archive manifest and restore to the original location across
  drives, tar backup mode, folder comparison, temp cleaner, multi-threaded
  fan-out on SSDs, browsing inside archives.
- **Later, if needed:** VirtualTreeView swap if huge folders feel slow,
  alternating rows.

## Source layout

| Unit | Role |
| --- | --- |
| `uPlatform` | everything that differs between Linux and Windows: file status, folder listing, links, dates and permissions, raw I/O for verified copies, volumes, drives, Trash / Recycle Bin, the Windows file clipboard |
| `uUtils` | `CombinePath` (`TFilePath.Combine`), natural compare, extensions, URI coding, process launching, XDG folders, atomic writes |
| `uHash` | the shared hash engine (SHA-256/512 implemented here, verified against coreutils) |
| `uSettings` | settings, Kinds, custom actions |
| `uFileItems` | folder scanning, MIME lookup, Kind resolution, sorting, empty-tree test |
| `uEmptyDirs` | protection rules, collecting and removing empty trees, Trash |
| `uJobs` | job queue, verified copy/move, delete, external-process jobs |
| `uArchive` | 7z / tar listing, smart-extract decisions, job builders |
| `uBookmarks` | GTK bookmarks file |
| `uDialogs` | rename, text, conflict, compress and preview dialogs |
| `uChecksum` | SHA-256 checksum jobs: copy, save and verify checksum files |
| `uFind` | the Find files window and its search thread |
| `uBatchRename` | the batch rename dialog and its rules (templates, find/replace, case, clash checks) |
| `uUndo` | the undo stack, and RenameSet, the two-phase rename used by batch rename and undo |
| `uFontDialog` | the Font dialog (adapted from OpenWP) |
| `uDesktopShortcut` | desktop shortcut for Linux, Windows and Wine (adapted from OpenWP) |
| `uDragOut` | dragging files out of myfi into other programs (GTK2 drag, Windows shell drag) |
| `uProperties` | Properties dialog and its registered tabs |
| `uOpenWith` | Linux Open With (GIO's apps, mimeapps.list, the applications picker) and Allow launching |
| `uScripts` | the Scripts submenu: finding scripts (myfi's and Nautilus's) and running them |
| `uMenuItems` | menu items with a little room around the text on Windows, where the LCL draws rows that hug their caption |
| `uOwned` | records that free an object, or leave a lock, when the routine ends |
| `uWait` | the hourglass cursor while folders load and other blocking work runs |
| `uEditMenuFix` | GTK2 only: makes right-click Cut, Copy, Paste and Delete in text fields work |
| `uPathEdit` | the path bar's text field, with Paste into Folder in its right-click menu |
| `uFilePane` | one pane: tabs, path bar, owner-drawn grid, column layout |
| `uSidebar` | the sidebar: places, bookmarks and drives, its menu and keys, mounting, unmounting and ejecting |
| `uMain` | main window, `DoLayout`, menus, keyboard, actions |

## License

MIT. See [LICENSE](LICENSE).

myfi is provided "as is", without warranty of any kind, express or implied,
including but not limited to the warranties of merchantability, fitness for
a particular purpose and noninfringement. It moves, renames and deletes
files: keep backups of anything you cannot afford to lose.
