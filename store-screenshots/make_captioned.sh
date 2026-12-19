#!/bin/bash
# make_captioned.sh -- puts a caption over each Microsoft Store screenshot
# and writes the results, 1920x1080, to <folder>/captioned/: a heading, a
# smaller line explaining it, and the screenshot below, scaled to fit, with
# a frame and a shadow (the style of pasmembersort's store screenshots).
# Usage: make_captioned.sh [folder]   (default: the newest dated folder)
# Edit the SHOTS list below to change the wording, then run it again.
# Needs ImageMagick and the Noto Sans font.
set -euo pipefail
cd -- "$(dirname -- "$0")"

IN="${1:-}"
if [[ -z "$IN" ]]; then
    IN="$(ls -d 20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ 2>/dev/null | sort | tail -n 1)"
    IN="${IN%/}"
fi
[[ -n "$IN" && -d "$IN" ]] || { echo "error: no screenshot folder (give one, e.g. 2026-12-18)" >&2; exit 1; }
command -v convert >/dev/null || { echo "error: ImageMagick's convert is not installed" >&2; exit 1; }
BOLD="$(fc-match -f '%{file}' 'Noto Sans:bold')"
REG="$(fc-match -f '%{file}' 'Noto Sans')"
[[ "$BOLD" == *NotoSans* && "$REG" == *NotoSans* ]] ||
    { echo "error: the Noto Sans font is not installed (fc-match gave $BOLD)" >&2; exit 1; }

OUT="$IN/captioned"
mkdir -p -- "$OUT"
TMP="$(mktemp -d)"; trap 'rm -rf -- "$TMP"' EXIT
BG='#f3f5f8'

# source | heading | explanation   (the output keeps the source's name)
SHOTS=(
"01-main-dual-pane-view.png|Two folders side by side|Places and drives on the left; copy and move between panes, all from the keyboard"
"02-copy-dialog-with-verify-checkbox.png|Copies you can trust|Tick Verify and every copy is read back and checked against its original"
"03-copy-5007-items-with-progressbar.png|Big jobs run in the background|Keep working while thousands of files copy and verify; pause or cancel at any time"
"04-copied-and-verified-13-photos.png|Copied and verified|Each copy's SHA-256 is checked against the original's, and the result is shown"
"05-ctrl-z-undoes-the-copy.png|Changed your mind? Ctrl+Z|Undo a copy, move, rename, new item or move to the Recycle Bin"
"06-found-flower-files-in-3-folders.png|Find files across folders|Search by name or by text inside files, then double-click a result to show it"
"07-batch-rename-remove-screenshot-from.png|Rename many files at once|Counters, find and replace, and case, with every new name shown before anything changes"
"08-compare-a-checksum.png|Check a download's checksum|Paste the published checksum and see at once whether it matches"
"09-right-click-menu-and-openwp.png|Everything for a file, one right-click away|Most commands show their keys, and Enter opens the file in its own program"
"10-keyboard-shortcuts.png|Every key, one F1 away|Type to filter the full list of keyboard shortcuts"
)

MADE=0
for S in "${SHOTS[@]}"; do
    IFS='|' read -r SRC HEAD SUB <<< "$S"
    [[ -f "$IN/$SRC" ]] || { echo "skipped: no $IN/$SRC" >&2; continue; }
    # (No date or time chunks in the result: an unchanged shot gives the same
    # bytes, so git sees only the shots that really changed.)
    # Fit within 1800x830 below the caption, with a thin frame and a shadow.
    convert "$IN/$SRC" -resize '1800x830>' -bordercolor '#c9ced6' -border 1 -alpha set \
        \( +clone -background black -shadow 45x14+0+10 \) +swap -background none \
        -layers merge +repage "PNG32:$TMP/shot.png"
    convert -size 1920x1080 "xc:$BG" \
        -font "$BOLD" -fill '#1b2a3a' -pointsize 54 -gravity north -annotate +0+38 "$HEAD" \
        -font "$REG" -fill '#4a5868' -pointsize 28 -annotate +0+118 "$SUB" \
        "$TMP/shot.png" -gravity north -geometry +0+190 -composite \
        -depth 8 -define png:exclude-chunks=date,time "PNG24:$OUT/$SRC"
    echo "made $OUT/$SRC"
    MADE=$((MADE + 1))
done
echo "$MADE of ${#SHOTS[@]} made in $OUT"
[[ $MADE -eq ${#SHOTS[@]} ]] || { echo "warning: some screenshots were missing" >&2; exit 2; }
