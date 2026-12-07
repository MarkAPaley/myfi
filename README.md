# myfi — my file manager

A personal, dual-pane, Detail-view file browser for Ubuntu, written in
Lazarus / Free Pascal (`{$mode objfpc}`, UTF-8 throughout, no Delphi-only
extensions). This is the **milestone 1 draft** from the myfi Design Plan.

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

You can also open `myfi.lpi` in the Lazarus IDE and press F9. The code uses
only plain LCL, so any widgetset works. Pick whichever looks best on your
desktop. The draft was built and tested with GTK2 and Qt5.

### Runtime helpers (all standard on Ubuntu)

| Tool | Package | Used for |
| --- | --- | --- |
| `7z` | `7zip` | compress, extract, test zip/7z/rar/iso |
| `tar` | `tar` | tar.gz / tar.xz / tar.zst extraction |
| `gio` | `libglib2.0-bin` | Move to Trash |
| `xdg-open` | `xdg-utils` | opening files with their default app |
| `net` | `samba` | the Sharing tab (also join the `sambashare` group) |

## Keyboard

| Key | Action |
| --- | --- |
| Tab | switch pane |
| Enter / Backspace | open / parent folder |
| Alt+Left / Alt+Right / Alt+Up | back / forward / up |
| Ctrl+L | edit the path bar |
| letters | jump to the matching name (type-ahead, never a search) |
| Insert, Ctrl+click, Shift+click | select; Ctrl+A / Esc select all / none |
| Space | calculate folder size |
| F2 | rename (base name selected; F2 again = whole name) |
| F3 | single / dual pane |
| F4 | Open in Terminal |
| F5 / F6 | copy / move to the other pane (verified) |
| F7, Ctrl+Shift+N | new folder |
| F9 | show / hide sidebar |
| Del / Shift+Del | Trash / delete permanently |
| Alt+Enter | Properties |
| Menu key, Shift+F10 | context menu |
| Ctrl+C / Ctrl+X / Ctrl+V | copy / cut / paste (Nautilus clipboard format) |
| Ctrl+Shift+C | copy path |
| Ctrl+D | bookmark folder |
| Ctrl+R | refresh |
| Ctrl+T / Ctrl+W / Ctrl+Tab | new tab / close tab / next tab |
| Ctrl+wheel, Ctrl+Num+ / Num−, Ctrl+0 | zoom (all text and layout) |

Right-click a column header to switch Type sorting between extension and Kind.

## Your files (`~/.config/myfi/`)

| File | Purpose |
| --- | --- |
| `settings.ini` | window, zoom, split ratio, tabs, sort, recent folders, terminal command, behaviour switches |
| `kinds.ini` | Kind groups (Text, Document, Ebook, Image, Video, Archive, Source): edit freely |
| `actions.ini` | your own context-menu commands, with `%d %p %n %f` placeholders and optional shortcuts |
| `copy.log` | every copy and move: size, SHA-256, VERIFIED / MISMATCH |
| `empty-folders.log` | every empty folder removed and junk file trashed |

All files are written atomically (temporary file, fsync, rename). Bookmarks
live in `~/.config/gtk-3.0/bookmarks`, shared with Nautilus and GTK dialogs.
Use ☰ → *Reload Kinds and actions* after editing.

Useful `settings.ini` switches in `[Behaviour]`: `TerminalCommand`,
`VerifyCopies`, `ConfirmExtensionChange`, `JunkCountsAsEmpty`,
`AutoRemoveEmptySource`, `DimDotfiles`, `JunkFiles`, `ProtectedFolders`.

## What milestone 1 includes

- Dual pane with per-pane tabs and history; single-pane toggle; sidebar with
  Places, shared Bookmarks, Drives and GNOME network mounts.
- Detail view only: owner-drawn grid with 1-pixel gridlines, hover, separate
  cursor and selection, hollow glyph for empty folders.
- Sorting: natural, Unicode-aware names; Type by extension (compound
  extensions like `.tar.gz` count as one); optional Kind grouping.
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
- Archives: compress to zip/7z in one click or with options (level, password
  with AES / hidden names, split size); smart extract (single top item lands
  directly, loose files get a folder); extract to folder or to the other pane;
  test; password prompts; zip-slip refusal.
- Properties as plug-in tabs: General, Hashes (MD5, SHA-1, SHA-256, SHA-512,
  CRC32, threaded, compare with clipboard), Permissions, Sharing (Samba
  usershares).
- Empty folders: shown as "empty", counted in the status bar with a
  one-click Remove, pruned deepest first with `rmdir`, junk files (Thumbs.db,
  desktop.ini …) sent to Trash, offered after a move empties its source.
  Protected: XDG folders (from `user-dirs.dirs`), mount points, `.git`,
  application config folders and your own list.
- New document from `~/Templates`, Open in Terminal (auto-detects Ptyxis,
  GNOME Terminal, Console, Konsole, Xfce, kitty), custom actions, settings
  persistence.

## Not yet (per the Design Plan)

- **Milestone 2:** quick view pane (Ctrl+Q), trash restore, undo, batch
  rename, find files, Open with chooser.
- **Milestone 3:** archive manifest and restore to the original location across
  drives, tar backup mode, folder comparison, temp cleaner, multi-threaded
  fan-out on SSDs, browsing inside archives.
- **Milestone 4:** VirtualTreeView swap if huge folders feel slow, hover
  previews, alternating rows.

## Source layout

| Unit | Role |
| --- | --- |
| `uUtils` | `CombinePath` (`TFilePath.Combine`), natural compare, extensions, URI coding, process launching, XDG folders, atomic writes |
| `uHash` | the shared hash engine (SHA-256/512 implemented here, verified against coreutils) |
| `uSettings` | settings, Kinds, custom actions |
| `uFileItems` | folder scanning, MIME lookup, Kind resolution, sorting, empty-tree test |
| `uEmptyDirs` | protection rules, collecting and removing empty trees, Trash |
| `uJobs` | job queue, verified copy/move, delete, external-process jobs |
| `uArchive` | 7z / tar listing, smart-extract decisions, job builders |
| `uBookmarks` | GTK bookmarks file |
| `uDialogs` | rename, text, conflict, compress and preview dialogs |
| `uProperties` | Properties dialog and its registered tabs |
| `uFilePane` | one pane: tabs, path bar, owner-drawn grid, column layout |
| `uMain` | main window, `DoLayout`, menus, keyboard, actions |
