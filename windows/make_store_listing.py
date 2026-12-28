"""Build the Partner Center Store listing import folder for myfi.

Adapted from pasmembersort's make_store_listing.py, but where that one
writes every row itself, this one keeps a real Partner Center export as
its template: store-listing/listing.csv keeps its rows, IDs, types
and the fields set below are filled in (UTF-8 with BOM, CRLF, as the
export is). Fields not set here keep what the file already holds.

    python3 windows/make_store_listing.py

reads the captioned screenshots from store-screenshots/<newest date>/captioned/
(store-screenshots/make_captioned.sh makes them, and its SHOTS list gives
the captions) and writes store-listing/screenshots/01.png ... and
the CSV. In Partner Center: the app's submission -> Store listings ->
Import and export Store listings -> Import, and choose the store-listing
folder.
"""
import csv, re, shutil, sys
from pathlib import Path

here = Path(__file__).resolve().parent
repo = here.parent
out = repo / "store-listing"
CSV = "listing.csv"
ROOT = out.name  # paths in the CSV must start with the imported folder's name

description = """myfi is a fast, keyboard-friendly, dual-pane file manager for people who move a lot of files and want to know that every copy arrived intact.

Two panes sit side by side, each with its own tabs and history. Copy or move from one to the other with a single key. Every copy is verified: myfi hashes each file while reading it, flushes the copy to disk, reads it back with the cache bypassed and compares the two. Only then does the copy get its real name, so a damaged copy can never pass for the original. Every copy and move goes into a log with its size and SHA-256.

When a move leaves folders empty behind it, myfi notices and offers to remove them in one click, so you are not left hunting down empty folders afterwards. Your main folders and anything you protect are never offered.

NOTHING HIDDEN, NOTHING BURIED
• Hidden files and file extensions always show.
• Commands live on the keyboard and in plain menus, not three levels deep in a right-click menu.
• Press F1 for every keyboard shortcut, and type to filter the list.
• One clean Details view, laid out from your font so it stays sharp at any zoom.

BUILT FOR REAL WORK
• A job queue copies to different drives in parallel, with a progress bar for each job, pause, cancel and clear conflict choices: overwrite, skip, keep both, or apply to all.
• Batch rename with templates, counters, dates, find and replace (regular expressions too), and a live preview that flags clashes before anything changes.
• Undo up to 50 steps: renames, moves, new folders and more. Undo never overwrites something that has since taken the old place.
• Find files in the background by name, wildcard, regular expression or text inside files, with results appearing as they are found.
• Filter the current folder as you type.
• Swap the two panes or show the same folder in both with one key, and reopen a tab you closed by mistake, history and all.
• SHA-256 checksums on the right-click menu: copy a hash, save a checksum file in the standard sha256sum format, or verify files against one and see every file ticked or crossed. Hashing uses Windows' own cryptography for speed. The Hashes tab in Properties adds MD5, SHA-1, SHA-512 and CRC32, and compares against a hash on the clipboard.
• Archives through 7-Zip: zip or 7z in one click, or with compression level, AES password and split size. Smart extract never scatters loose files.
• Find and remove empty folders in one step, while your Documents, Downloads and other main folders, .git folders, game libraries and any folders you protect are left alone.

AT HOME IN WINDOWS
• Copy, Cut and Paste share Explorer's clipboard, so you can paste between myfi and Explorer in either direction.
• Drag files in from Explorer, the desktop and other apps, and drag them back out.
• Delete sends files to the Recycle Bin.
• A sidebar with your folders, drives, bookmarks and the Recycle Bin, sized to fit them, resizable, and easy to walk with the arrow keys.
• Open in Terminal (Windows Terminal): on a program, script or installer, the command to run it is already typed at the prompt, ready for Enter.
• A Scripts submenu on the right-click menu: drop a .bat, .cmd, .ps1 or .exe into myfi's scripts folder and run it on the selected files, in the current folder. Subfolders become submenus, and the folder reloads when the script ends.
• Your own custom right-click commands, and a font and zoom of your choosing.

Compressing and extracting archives needs 7-Zip, which is free from 7-zip.org."""

release_notes = """myfi 0.14 makes selecting easier, adds more to the Find window, and fixes two ways files could be lost.
• A file you click stays highlighted, and the mouse wheel scrolls without moving the selection, so you can click, scroll down and Shift+click to select everything between. Shift+arrows and Shift+Page Up / Page Down select a range too.
• Find: results can be cut, copied, or moved to a folder (F6), and every column can be resized.
• Extract here (smart) then offers to move an extracted RAR and all its volumes to the Recycle Bin.
• Touch on the right-click menu says how many items it will touch.
• Fixed: when files of the same name were copied or moved together, "Overwrite all" could let one replace another. Both are now kept.
• Fixed: two archives extracted together that held the same top-level name could go to the same place, where the second one's files were skipped."""

short_description = 'The dual-pane file manager that verifies every copy.'

# Partner Center asks for this on the Properties page, not in the listing CSV.
# It is PRIVACY.md's page in the public repository (update PRIVACY.md and
# PRIVACY.html together when what myfi stores or sends changes).
privacy_url = "https://github.com/MarkAPaley/myfi/blob/main/PRIVACY.md"

features = [
    'Verified copy: every file is hashed, read back from disk and compared before it gets its real name',
    'Dual pane with tabs and history in each pane; single-key copy and move between them',
    'Tidy moves: offers to remove the folders a move leaves empty, in one click',
    'Job queue: parallel copies across drives, with pause, cancel and clear conflict choices',
    'Batch rename with templates, counters, dates, regular expressions and a live clash preview',
    'Undo up to 50 steps that never overwrites anything',
    'Background Find files by name, wildcard, regular expression or text inside files',
    'SHA-256 checksum files: copy, save and verify, with a tick or cross for every file',
    'Hashes tab: MD5, SHA-1, SHA-256, SHA-512 and CRC32, compared with the clipboard',
    'Zip and 7z archives in one click, with AES passwords and smart extract (needs 7-Zip)',
    'Finds and removes empty folders, protecting your main folders and app data',
    "Shares Explorer's clipboard and drag and drop, and deletes to the Recycle Bin",
    'Hidden files and extensions always shown; keyboard first, with adjustable font and zoom',
    'Open in Terminal with the command for a program, script or installer already typed',
    'Scripts submenu: run your own .bat, .cmd, .ps1 or .exe on the selected files from the right-click menu',
    'Nearly every command has a key; F1 lists them all, filtered as you type',
]

search_terms = ['file manager', 'dual pane', 'file explorer', 'verified copy', 'batch rename', 'checksum', 'sha256']

# ---- screenshots: the newest dated set, captions from make_captioned.sh ---
shots_root = repo / "store-screenshots"
dated = sorted(p for p in shots_root.glob("20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]") if p.is_dir())
if not dated:
    sys.exit(f"error: no dated screenshot folder in {shots_root}")
shots_src = dated[-1] / "captioned"
# "file|heading|explanation" lines of make_captioned.sh's SHOTS list.
spec = (shots_root / "make_captioned.sh").read_text(encoding="utf-8")
screenshots = []
for name, head, sub in re.findall(r'^"([^"|]+\.png)\|([^"|]+)\|([^"|]+)"$', spec, re.M):
    sep = " " if head.endswith(("?", "!", ".")) else ". "
    screenshots.append((name, head + sep + sub + "."))

# ---- checks against the limits Partner Center enforces --------------------
problems = []
if len(description) > 10000: problems.append(f"description is {len(description)} chars (max 10000)")
if len(release_notes) > 1500: problems.append(f"release notes are {len(release_notes)} chars (max 1500)")
if len(short_description) > 1000: problems.append("short description is over 1000 chars")
if len(features) > 20: problems.append(f"{len(features)} features (max 20)")
problems += [f"feature {i + 1} is {len(f)} chars (max 200)" for i, f in enumerate(features) if len(f) > 200]
if not 1 <= len(screenshots) <= 10: problems.append(f"{len(screenshots)} screenshots (1 to 10)")
problems += [f"caption {i + 1} is {len(c)} chars (max 200)" for i, (_, c) in enumerate(screenshots) if len(c) > 200]
if len(search_terms) > 7: problems.append(f"{len(search_terms)} search terms (max 7)")
problems += [f"search term {t!r} is over 30 chars" for t in search_terms if len(t) > 30]
if sum(len(t.split()) for t in search_terms) > 21: problems.append("search terms have over 21 words in all")
missing = [s for s, _ in screenshots if not (shots_src / s).is_file()]
if missing:
    problems.append(f"missing in {shots_src}: {', '.join(missing)} (run store-screenshots/make_captioned.sh)")
if problems:
    sys.exit("error: nothing written:\n  " + "\n  ".join(problems))

# ---- fill in the template -------------------------------------------------
template = out / CSV
with open(template, encoding="utf-8-sig", newline="") as f:
    rows = list(csv.reader(f))
header, body = rows[0], rows[1:]
if header[:5] != ["Field", "ID", "Type (Type)", "default", "en-us"]:
    sys.exit(f"error: {template} does not look like a Partner Center export: {header}")
index = {r[0]: r for r in body}

values = {"Description": description, "ReleaseNotes": release_notes,
          "ShortDescription": short_description}
for i in range(20):
    values[f"Feature{i + 1}"] = features[i] if i < len(features) else ""
for i in range(7):
    values[f"SearchTerm{i + 1}"] = search_terms[i] if i < len(search_terms) else ""
shots_dir = out / "screenshots"
shots_dir.mkdir(exist_ok=True)
for old in shots_dir.glob("*.png"):
    old.unlink()
for i in range(10):
    path = cap = ""
    if i < len(screenshots):
        name = f"{i + 1:02d}.png"
        shutil.copy2(shots_src / screenshots[i][0], shots_dir / name)
        path, cap = f"{ROOT}/screenshots/{name}", screenshots[i][1]
    values[f"DesktopScreenshot{i + 1}"] = path
    values[f"DesktopScreenshotCaption{i + 1}"] = cap

unknown = [k for k in values if k not in index]
if unknown:
    sys.exit(f"error: the template has no rows for {', '.join(unknown)}")
for k, v in values.items():
    r = index[k]
    r += [""] * (5 - len(r))
    r[4] = v

with open(template, "w", encoding="utf-8-sig", newline="") as f:
    w = csv.writer(f, lineterminator="\r\n")
    w.writerow(header)
    w.writerows(body)

print(f"{len(body)} rows, description {len(description)} chars, release notes "
      f"{len(release_notes)} chars, {len(features)} features, {len(screenshots)} "
      f"screenshots from {shots_src.relative_to(repo)} -> {out.relative_to(repo)}")
print(f"Privacy policy URL (Partner Center > Properties): {privacy_url}")
