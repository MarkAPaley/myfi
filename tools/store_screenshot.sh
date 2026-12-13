#!/bin/bash
#
# store_screenshot.sh -- takes a screenshot of myfi running in a
# VirtualBox Windows guest, for the Microsoft Store listing.
#
# VirtualBox copies the guest's own screen to a PNG, pixel for pixel: no
# host scaling, no VirtualBox window frame, no mouse pointer. Each shot
# goes to store-screenshots/ as the next number, NN.png or NN-<name>.png,
# so they sort in the order taken.
#
# For sharp shots, set Windows' display scaling to 100% in the guest
# (Settings > System > Display). --size needs the Guest Additions.
# The Store wants desktop screenshots of at least 1366x768 (as last
# known); 1920x1080 is a good size.
#
# Usage: tools/store_screenshot.sh [options] [name]
#   --vm NAME        the VM (default: $OWP_VM, else the one running VM)
#   --size WxH       set the guest's screen to WxH first, e.g. 1920x1080;
#                    it stays at that size for later shots
#   --size-only      just set the size (with --size), take no shot
#   --delay N        wait N seconds first, to open a menu or a dialog
#   --out DIR        where shots go (default: store-screenshots)
#
# Examples:
#   tools/store_screenshot.sh --size 1920x1080 --size-only
#   tools/store_screenshot.sh reveal-codes
#   tools/store_screenshot.sh --delay 5 file-menu

set -euo pipefail
cd -- "$(dirname -- "$0")/.."

die() { printf 'store_screenshot: %s\n' "$@" >&2; exit 1; }
warn() { printf 'WARNING: %s\n' "$@" >&2; }

VM="${OWP_VM:-}"
SIZE=""
SIZE_ONLY=0
DELAY=0
OUT="store-screenshots"
NAME=""
while (( $# )); do
    case "$1" in
        --vm) VM="${2:?--vm needs a name}"; shift ;;
        --size) SIZE="${2:?--size needs WxH}"; shift ;;
        --size-only) SIZE_ONLY=1 ;;
        --delay) DELAY="${2:?--delay needs seconds}"; shift ;;
        --out) OUT="${2:?--out needs a folder}"; shift ;;
        -h|--help) sed -n '2,/^$/s/^# \{0,1\}//p' "$0"; exit 0 ;;
        -*) die "Unknown option: $1 (try --help)" ;;
        *) [[ -z "$NAME" ]] || die "Only one name, please (got \"$NAME\" and \"$1\")."
           NAME="$1" ;;
    esac
    shift
done

command -v VBoxManage >/dev/null 2>&1 || die "VBoxManage not found (is VirtualBox installed?)."
[[ "$DELAY" =~ ^[0-9]+$ ]] || die "--delay wants whole seconds, not \"$DELAY\"."
(( SIZE_ONLY )) && [[ -z "$SIZE" ]] && die "--size-only needs --size WxH."
if [[ -n "$NAME" ]]; then
    [[ "$NAME" =~ ^[A-Za-z0-9._-]+$ ]] || die "Use letters, digits, . _ - in the name."
fi

# The VM: as given, else the only one running.
mapfile -t RUNNING < <(VBoxManage list runningvms | sed -n 's/^"\(.*\)" {.*}$/\1/p')
if [[ -z "$VM" ]]; then
    case ${#RUNNING[@]} in
        0) die "No VM is running. Start the Windows VM first." ;;
        1) VM="${RUNNING[0]}" ;;
        *) die "Several VMs are running; pick one with --vm (or set OWP_VM):" \
               "${RUNNING[@]/#/  }" ;;
    esac
else
    printf '%s\n' "${RUNNING[@]}" | grep -qxF -- "$VM" \
        || die "VM \"$VM\" is not running."
fi

if [[ -n "$SIZE" ]]; then
    [[ "$SIZE" =~ ^([0-9]+)x([0-9]+)$ ]] || die "--size wants WxH, e.g. 1920x1080."
    VBoxManage controlvm "$VM" setvideomodehint "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" 32 \
        || die "VirtualBox could not change the guest's screen size."
    echo "Asked \"$VM\" for ${SIZE}; give Windows a moment to switch."
    (( SIZE_ONLY )) && exit 0
    sleep 3
fi

if (( DELAY )); then
    for (( i = DELAY; i > 0; i-- )); do printf '\rShot in %d... ' "$i"; sleep 1; done
    printf '\r%*s\r' 20 ''
fi

# The next number: one past the highest NN already in $OUT.
mkdir -p -- "$OUT"
LAST=$(find "$OUT" -maxdepth 1 -name '[0-9][0-9]*.png' -printf '%f\n' \
       | sed -n 's/^\([0-9]\+\).*/\1/p' | sort -n | tail -n1)
NUM=$(printf '%02d' $(( 10#${LAST:-0} + 1 )))
FILE="$OUT/$NUM${NAME:+-$NAME}.png"

# VBoxManage wants an absolute path: the VM's own process writes the file.
VBoxManage controlvm "$VM" screenshotpng "$(readlink -f -- "$OUT")/$(basename -- "$FILE")" \
    || die "VirtualBox could not take the screenshot."
[[ -s "$FILE" ]] || die "VirtualBox said it took the shot, but $FILE is missing."

# The PNG's size is in its header: width and height at bytes 16-23.
read -r W H < <(od -An -tu1 -j16 -N8 -- "$FILE" \
                | awk '{print $1*16777216+$2*65536+$3*256+$4, $5*16777216+$6*65536+$7*256+$8}')
echo "Saved $FILE (${W}x${H})"
if (( W < 1366 || H < 768 )); then
    warn "${W}x${H} is smaller than the Store's 1366x768 -- try --size 1920x1080."
fi
if [[ -n "$SIZE" && "${W}x${H}" != "$SIZE" ]]; then
    warn "Asked for $SIZE but got ${W}x${H}; Windows may still be switching -- take it again."
fi
