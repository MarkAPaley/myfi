#!/bin/bash
#
# bundleme.sh -- packages a myfi release into releases/:
#   * myfi-<version>-x86_64.AppImage: the Linux build with the GTK2
#     libraries it uses, so it also runs where GTK2 is no longer installed;
#     with its .zsync file, for AppImageUpdate (see UPDATE_INFORMATION);
#   * myfi-<version>-setup-win64.exe and myfi-<version>-setup-win32.exe,
#     the Windows installers, built from windows/myfi-setup.iss by Inno
#     Setup's command-line compiler (ISCC.exe) running under Wine;
#   * myfi-<version>-win64-portable.zip and ...-win32-portable.zip: a myfi
#     folder holding myfi.exe and the licence, to unzip anywhere;
#   * myfi-<store version>-x64.msix, a Microsoft Store package of the
#     64-bit build, made with makemsix (see "MSIX" below);
#   * myfi-<version>-SHA256SUMS.txt, the SHA-256 checksum of each, for
#     users to check a download (sha256sum -c <file> --ignore-missing).
#
# The version is AppVersion in src/umain.pas. Raise it there first.
#
# Sorting: unless --no-build or --no-sort is given, pasmembersort first
# alphabetizes the class members and implementation routines of the
# sources (src/*.pas, src/*.pp, *.lpr) in place, so they are built and
# committed sorted. It changes only files that need it, and only after
# checking the result holds the same code, merely rearranged. It then
# formats them with the Jedi Code Formatter (jcf). If pasmembersort, jcf or
# its settings are missing, the script stops. --format-only does just this
# step (with --dry-run, only reporting) and builds nothing.
#
# Published versions: if the version is already tagged, here or on GitHub,
# the script stops before changing anything, as a rebuild would overwrite
# the published files' local copies. --rebuild-published builds it anyway.
#
# Building: unless --no-build is given, every release mode is built first
# with lazbuild, two passes each for whole-program optimisation -- "Linux
# WPO Pass1/2", "Win64 WPO Pass1/2" and, unless --no-win32, "Win32 WPO
# Pass1/2" -- each with --build-all, so no unit is left over from another
# mode. They write bin/x86_64-linux/myfi, bin/x86_64-win64/myfi.exe and
# bin/i386-win32/myfi.exe. lazbuild's output goes to build/lazbuild-<mode>.log;
# on a failure its last lines are shown. With --no-build the executables
# already in bin/ are packaged, with a warning for any that is older than
# a source file.
# The whole-program feedback files Pass1 writes for Pass2 (myfi_*.wpo, in
# $TEMP or /tmp) are deleted at the end, once everything has succeeded.
#
# Settings (environment variables):
#   FPCUP_DIR    the fpcupdeluxe install whose lazbuild is used (default
#                ~/fpcupdeluxe/fpcupdeluxe), with its own Lazarus folder and
#                configuration (--lazarusdir, --pcp).
#   LAZBUILD     a lazbuild command of your own instead (with any options
#                it needs, separated by spaces).
#   LINUXDEPLOY  linuxdeploy, if it is not on the PATH or in ~/.local/bin
#                (https://github.com/linuxdeploy/linuxdeploy/releases).
#   UPDATE_INFORMATION  the update information embedded in the AppImage,
#                which tells AppImageUpdate where to find the next version
#                (default: the latest GitHub release of MarkAPaley/myfi,
#                gh-releases-zsync|MarkAPaley|myfi|latest|myfi-*-x86_64.AppImage.zsync).
#                With it, linuxdeploy also writes myfi-<version>-x86_64.AppImage.zsync;
#                upload that to the release with the AppImage. Set it empty
#                for neither.
#   WINEPREFIX   the Wine prefix Inno Setup is installed in (default ~/.wine).
#   ISCC         ISCC.exe itself, as a Linux path, if it is not in
#                "drive_c/Program Files (x86)/Inno Setup <n>/" (or
#                "Program Files/") of that prefix.
#   WINE         the wine program (default: wine).
#   PASMEMBERSORT  pasmembersort, if it is not on the PATH or in ~/.local/bin.
#   JCF_SETTINGS  the JCF settings file, if not filey's jcfsettings.jcf.
#   MAKEMSIX     makemsix, if it is not on the PATH.
#   MSIX_NAME, MSIX_PUBLISHER, MSIX_PUBLISHER_NAME, MSIX_DISPLAY_NAME
#                the package identity from Partner Center (Product identity).
#
# MSIX for the Microsoft Store: the identity below is myfi's reservation in
# Partner Center ("myfi (My File Manager)", Store ID 9NBQDDS3QB3N), from its
# Product identity page; the variables above override it. The package's
# display name must be the reserved name, or the Store refuses the upload.
# It is built unsigned -- the Store signs it on ingestion -- so it cannot
# be installed as it is. It
# holds myfi.exe, the licence, AppxManifest.xml and logos made from
# assets/myfi.png. myfi keeps its settings in %LOCALAPPDATA%\myfi, which
# MSIX gives each app a private copy of. The Store wants the version's
# fourth number to be 0, so the package version is AppVersion padded to
# major.minor.release.0 (0.5 -> 0.5.0.0); each upload must be higher than
# the last. makemsix is Microsoft's open-source MSIX SDK tool, built once with
#   git clone https://github.com/microsoft/msix-packaging
#   cd msix-packaging && ./makelinux.sh --pack --skip-samples --skip-tests
# which leaves .vs/bin/makemsix: put it on your PATH, or set MAKEMSIX.
#
# Usage: ./bundleme.sh [--no-build] [--no-sort] [--no-appimage] [--no-win32]
#                      [--no-installer] [--no-portable] [--no-msix]

set -euo pipefail
cd -- "$(dirname -- "$0")"
ROOT="$(pwd)"
# The Jedi Code Formatter settings the sources are formatted with after
# sorting: one file for all the projects, kept in filey's repository.
# JCF_SETTINGS names another.
JCF_SETTINGS="${JCF_SETTINGS:-$ROOT/../../filey/main/src/jcfsettings.jcf}"

die() { printf 'bundleme: %s\n' "$@" >&2; exit 1; }
note() { printf 'NOTE: %s\n' "$@"; }
warn() { printf 'WARNING: %s\n' "$@" >&2; }

BUILD=1
SORT=1
DO_APPIMAGE=1
DO_WIN32=1
DO_INSTALLER=1
DO_PORTABLE=1
DO_MSIX=1
FORMAT_ONLY=0
REBUILD=0
CHECK_VERSION=0
DRY=0
for ARG in "$@"; do
    case "$ARG" in
        --no-build) BUILD=0 ;;
        --no-sort) SORT=0 ;;
        --no-appimage) DO_APPIMAGE=0 ;;
        --no-win32) DO_WIN32=0 ;;
        --no-installer) DO_INSTALLER=0 ;;
        --no-portable) DO_PORTABLE=0 ;;
        --no-msix) DO_MSIX=0 ;;
        --format-only) FORMAT_ONLY=1 ;;
        --rebuild-published) REBUILD=1 ;;
        --check-version) CHECK_VERSION=1 ;;
        --dry-run) DRY=1 ;;
        -h|--help)
            echo "Usage: ./bundleme.sh [options]"
            echo "  --no-build      package the executables already in bin/, don't build them"
            echo "  --no-sort       don't sort and format the sources with pasmembersort first"
            echo "  --no-appimage   don't make the Linux AppImage"
            echo "  --no-win32      don't build or package the 32-bit Windows version"
            echo "  --no-installer  don't build the Windows installers (Inno Setup)"
            echo "  --no-portable   don't make the Windows portable zips"
            echo "  --no-msix       don't make the Microsoft Store MSIX package"
            echo "  --format-only   only sort and format the sources, in place; build nothing"
            echo "  --dry-run       with --format-only: show what would change, change nothing"
            echo "  --rebuild-published build even if this version is already tagged"
            echo "  --check-version print the version and whether it is tagged, and stop"
            echo "See the notes at the top of this script for the settings."
            exit 0 ;;
        *) die "Unknown option: $ARG (try --help)" ;;
    esac
done
if (( DRY && ! FORMAT_ONLY )); then die "--dry-run only goes with --format-only."; fi

APP_SUMMARY="A dual-pane file manager: Detail view, nothing hidden"
APP_DEVELOPER="Mark A Paley Software"

OUTDIR="releases"
LINEXE="bin/x86_64-linux/myfi"
WINEXE64="bin/x86_64-win64/myfi.exe"
WINEXE32="bin/i386-win32/myfi.exe"
ISS="windows/myfi-setup.iss"
ICON_PNG="assets/myfi.png"

# ---- Helpers -----------------------------------------------------------------

# The machine type in a Windows executable's PE header, as 4 hex digits:
# 8664 for x86-64 (win64), 014c for i386 (win32). The PE header's offset
# is the 32-bit number at 0x3C; the machine type follows its "PE\0\0".
pe_machine() {
    local pe
    pe=$(od -An -tu4 -j 60 -N 4 "$1" 2>/dev/null | tr -d ' ')
    [[ -n "$pe" ]] || return 1
    [[ "$(od -An -c -j "$pe" -N 2 "$1" | tr -d ' ')" == 'PE' ]] || return 1
    od -An -tx2 -j $((pe + 4)) -N 2 "$1" | tr -d ' '
}

# Linux path $1 (which must exist) as Wine sees it on its Z: drive.
winpath() {
    local p
    p="$(readlink -f -- "$1")" || return 1
    printf 'Z:%s\n' "${p//\//\\}"
}

# ISCC.exe in $WINEPREFIX: $ISCC if set, else the newest "Inno Setup <n>".
find_iscc() {
    local d f found=""
    if [[ -n "${ISCC:-}" ]]; then
        [[ -f "$ISCC" ]] || return 1
        printf '%s\n' "$ISCC"; return 0
    fi
    for d in "$WINEPREFIX/drive_c/Program Files (x86)" \
             "$WINEPREFIX/drive_c/Program Files"; do
        for f in "$d"/Inno\ Setup\ */ISCC.exe; do
            [[ -f "$f" ]] && found="$f"
        done
        if [[ -n "$found" ]]; then printf '%s\n' "$found"; return 0; fi
    done
    return 1
}

xml_escape() {
    local s="$1"
    s="${s//&/&amp;}"; s="${s//</&lt;}"; s="${s//>/&gt;}"
    s="${s//\"/&quot;}"; s="${s//\'/&apos;}"
    printf '%s\n' "$s"
}

is_version() { [[ "$1" =~ ^[0-9]+(\.[0-9]+){0,3}$ ]]; }

# AppVersion $1 (one to four numbers) as an MSIX version:
# major.minor.release.0, each number 0-65535.
msix_version() {
    local a b c n
    is_version "$1" || return 1
    IFS=. read -r a b c _ <<< "$1"
    b="${b:-0}"; c="${c:-0}"
    for n in "$a" "$b" "$c"; do
        (( 10#$n <= 65535 )) || return 1
    done
    printf '%s.%s.%s.0\n' "$((10#$a))" "$((10#$b))" "$((10#$c))"
}

# Warns when executable $1 is older than any Pascal source -- a sign that
# it was not rebuilt after the last change.
check_fresh() {
    local newer
    newer="$(find src myfi.lpr myfi.lpi -type f \( -name '*.pas' -o -name '*.inc' \
             -o -name '*.lpr' -o -name '*.lpi' \) -newer "$1" -print -quit 2>/dev/null || true)"
    if [[ -n "$newer" ]]; then
        warn "$1 is older than $newer -- rebuild it, or drop --no-build."
    fi
}

LB=()
find_lazbuild() {
    (( ${#LB[@]} )) && return 0
    local fpcup="${FPCUP_DIR:-$HOME/fpcupdeluxe/fpcupdeluxe}"
    if [[ -n "${LAZBUILD:-}" ]]; then
        read -r -a LB <<< "$LAZBUILD"
    elif [[ -x "$fpcup/lazarus/lazbuild" ]]; then
        # Long options only: a short one breaks lazbuild's argument parsing.
        LB=("$fpcup/lazarus/lazbuild" "--lazarusdir=$fpcup/lazarus" "--pcp=$fpcup/config_lazarus")
    elif command -v lazbuild >/dev/null 2>&1; then
        LB=(lazbuild)
    else
        die "lazbuild not found (set LAZBUILD or FPCUP_DIR, or use --no-build)."
    fi
}

lazbuild_mode() {
    local log="build/lazbuild-${1// /_}.log"
    echo "== lazbuild $1"
    mkdir -p build
    "${LB[@]}" "--bm=$1" --build-all myfi.lpi > "$log" 2>&1 \
        || { tail -30 "$log" >&2; die "lazbuild \"$1\" failed (see $log)."; }
}

SKIP_HINT=", or use --no-sort"

# ---- Formatting and published versions ------------------------------------------
# The functions from here to "end of the shared part" are the same in the
# bundleme.sh of filey, manot, myfi, OpenWP and pasmembersort.

# Finds pasmembersort (as SORTER) and checks that it can format: without
# jcf or its settings it would only sort, so that stops the script.
need_formatter() {
    SORTER="${PASMEMBERSORT:-$(command -v pasmembersort || true)}"
    if [[ -z "$SORTER" && -x "$HOME/.local/bin/pasmembersort" ]]; then
        SORTER="$HOME/.local/bin/pasmembersort"
    fi
    [[ -n "$SORTER" && -x "$SORTER" ]] \
        || die "pasmembersort not found (put it in ~/.local/bin, or set PASMEMBERSORT)$SKIP_HINT."
    SORTER="$(readlink -f -- "$SORTER")"
    command -v jcf >/dev/null 2>&1 \
        || die "The Jedi Code Formatter (jcf) is not on the PATH, so the sources can't be formatted$SKIP_HINT."
    [[ -f "$JCF_SETTINGS" ]] \
        || die "No JCF settings file $JCF_SETTINGS (set JCF_SETTINGS)$SKIP_HINT."
    JCF_SETTINGS="$(readlink -f -- "$JCF_SETTINGS")"
}

# Reads tags or versions, one a line, and drops a leading v and trailing
# .0 parts, so that v1.0.13 and 1.0.13.0 compare as the same version.
plain_version() { sed -E 's/^v//; s/(\.0+)+$//'; }

# Prints whether version $2 is tagged in git repository $1 or on one of its
# remotes: "tagged", "untagged", or "unknown" if a remote didn't answer.
tag_status() {
    local want remote out answer=untagged
    want="$(plain_version <<< "$2")"
    out="$(git -C "$1" tag 2>/dev/null)" || answer=unknown
    if plain_version <<< "$out" | grep -xF -- "$want" >/dev/null; then echo tagged; return 0; fi
    for remote in $(git -C "$1" remote 2>/dev/null || true); do
        if out="$(GIT_TERMINAL_PROMPT=0 timeout 15 git -C "$1" ls-remote --tags --refs "$remote" 2>/dev/null)"; then
            if sed 's#.*refs/tags/##' <<< "$out" | plain_version | grep -xF -- "$want" >/dev/null; then
                echo tagged; return 0
            fi
        else
            answer=unknown
        fi
    done
    echo "$answer"
}

# Stops if version $2 is tagged in repository $1: its files are published,
# and new ones under the same names would not match them.
refuse_published() {
    if (( REBUILD )); then return 0; fi
    case "$(tag_status "$1" "$2")" in
        tagged) die "Version $2 is already tagged, so its files are published. Nothing was built." \
            "Raise the version first, or add --rebuild-published to overwrite the local files." ;;
        unknown) echo "WARNING: could not check every remote for a tag of version $2." >&2 ;;
    esac
}

# ---- end of the shared part ----

# Sorts and formats the sources in place; with --dry-run, only reports.
# In a build the full report goes to build/pasmembersort.log.
format_sources() {
    local mode=--in-place
    if (( DRY )); then mode=--dry-run; fi
    need_formatter
    echo "== pasmembersort"
    SOURCES=()
    for F in src/*.pas src/*.pp ./*.lpr; do
        if [[ -f "$F" ]]; then SOURCES+=("$F"); fi
    done
    if (( FORMAT_ONLY )); then
        "$SORTER" "$mode" "--jcf-settings=$JCF_SETTINGS" "${SOURCES[@]}" || die "pasmembersort failed."
        return 0
    fi
    mkdir -p build
    "$SORTER" "$mode" "--jcf-settings=$JCF_SETTINGS" "${SOURCES[@]}" > build/pasmembersort.log 2>&1 \
        || { tail -30 build/pasmembersort.log >&2; die "pasmembersort failed (see build/pasmembersort.log)."; }
    # What could not be formatted, and the totals.
    grep -E '^Note: |Not formatted|^Done:' build/pasmembersort.log || true
}

if (( FORMAT_ONLY )); then format_sources; exit 0; fi

# ---- Version -----------------------------------------------------------------

VERSION=$(sed -n "s/^ *AppVersion *= *'\([^']*\)'.*/\1/p" src/umain.pas)
is_version "$VERSION" || die "AppVersion in src/umain.pas is not a version (\"$VERSION\")."
if (( CHECK_VERSION )); then echo "$VERSION $(tag_status "$ROOT" "$VERSION")"; exit 0; fi
echo "===== myfi $VERSION ====="
refuse_published "$ROOT" "$VERSION"

WIN_ARCHES=(win64)
if (( DO_WIN32 )); then WIN_ARCHES+=(win32); fi
WANT_WINDOWS=$(( DO_INSTALLER || DO_PORTABLE || DO_MSIX ))

# ---- Build -------------------------------------------------------------------

if (( BUILD && SORT )); then format_sources; fi

# The feedback files this run's Pass1 builds write for Pass2, where myfi.lpi
# puts them (its WpoDir and WpoName); deleted at the end.
WPO_DIR="${TEMP:-/tmp}"
WPO_FILES=()
if (( BUILD )); then
    find_lazbuild
    if (( DO_APPIMAGE )); then
        lazbuild_mode "Linux WPO Pass1"
        lazbuild_mode "Linux WPO Pass2"
        WPO_FILES+=("$WPO_DIR/myfi_linux_x86_64.wpo")
    fi
    if (( WANT_WINDOWS )); then
        lazbuild_mode "Win64 WPO Pass1"
        lazbuild_mode "Win64 WPO Pass2"
        WPO_FILES+=("$WPO_DIR/myfi_win64_x86_64.wpo")
        if (( DO_WIN32 && (DO_INSTALLER || DO_PORTABLE) )); then
            lazbuild_mode "Win32 WPO Pass1"
            lazbuild_mode "Win32 WPO Pass2"
            WPO_FILES+=("$WPO_DIR/myfi_win32_i386.wpo")
        fi
    fi
    echo
fi

mkdir -p -- "$OUTDIR" build
OUTPUTS=()
STAGE_ROOT="$(mktemp -d -- "$ROOT/build/bundle.XXXXXX")"
trap 'rm -rf -- "$STAGE_ROOT"' EXIT

# ---- Linux: AppImage ---------------------------------------------------------

if (( DO_APPIMAGE )); then
    [[ -x "$LINEXE" ]] || die "no $LINEXE (build \"Linux WPO Pass1/2\" first, or drop --no-build)."
    (( BUILD )) || check_fresh "$LINEXE"
    [[ -f "$ICON_PNG" ]] || die "no $ICON_PNG (the AppImage's icon)."

    LD="${LINUXDEPLOY:-}"
    if [[ -z "$LD" ]]; then
        for C in linuxdeploy linuxdeploy-x86_64.AppImage \
                 "$HOME/.local/bin/linuxdeploy" "$HOME/.local/bin/linuxdeploy-x86_64.AppImage"; do
            if command -v "$C" >/dev/null 2>&1; then LD="$(command -v "$C")"; break; fi
        done
    fi
    [[ -n "$LD" && -x "$LD" ]] || die \
        "linuxdeploy not found (set LINUXDEPLOY or put it in ~/.local/bin), or use --no-appimage."
    # linuxdeploy is itself an AppImage; without FUSE it can unpack and run.
    if [[ ! -e /dev/fuse ]]; then export APPIMAGE_EXTRACT_AND_RUN=1; fi

    APPIMAGE="myfi-$VERSION-x86_64.AppImage"
    echo "===== Packaging $LINEXE as $APPIMAGE ====="
    APPDIR="$STAGE_ROOT/AppDir"
    mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/share/doc/myfi"
    cp -- "$LINEXE" "$APPDIR/usr/bin/myfi"
    cp -- LICENSE README.md "$APPDIR/usr/share/doc/myfi/"
    # linuxdeploy copies each bundled library's licence (its Debian
    # package's copyright file) into the AppDir, but its lookup fails for
    # libpcre.so.3 and libselinux.so.1, found under /lib, so theirs are put
    # in here: libpcre3's BSD licence asks for its notice to go with binary
    # copies; libselinux1 is public domain.
    for PKG in libpcre3 libselinux1; do
        if [[ -f "/usr/share/doc/$PKG/copyright" ]]; then
            mkdir -p "$APPDIR/usr/share/doc/$PKG"
            cp -- "/usr/share/doc/$PKG/copyright" "$APPDIR/usr/share/doc/$PKG/"
        fi
    done
    DESKTOP="$STAGE_ROOT/myfi.desktop"
    cat > "$DESKTOP" <<EOF
[Desktop Entry]
Type=Application
Name=myfi
GenericName=File Manager
Comment=$APP_SUMMARY
Exec=myfi %F
Icon=myfi
Terminal=false
Categories=System;FileTools;FileManager;Utility;
Keywords=file manager;folder;dual pane;
StartupNotify=true
EOF
    cp -- "$ICON_PNG" "$STAGE_ROOT/myfi.png"
    cp -- assets/myfi.svg "$STAGE_ROOT/myfi.svg"
    LDLOG="build/linuxdeploy.log"
    # linuxdeploy copies in the libraries myfi uses, apart from the ones
    # every desktop system has (glibc, X11, fontconfig ...).
    "$LD" --appdir "$APPDIR" --executable "$APPDIR/usr/bin/myfi" \
        --desktop-file "$DESKTOP" \
        --icon-file "$STAGE_ROOT/myfi.png" --icon-file "$STAGE_ROOT/myfi.svg" \
        > "$LDLOG" 2>&1 \
        || { tail -30 "$LDLOG" >&2; die "linuxdeploy failed (see $LDLOG)."; }
    # The LCL also opens GDK by its unversioned development name. Without
    # this link that finds the system's GDK where the GTK2 development
    # package is installed, and two GDKs in one process break ("cannot
    # register existing type 'GdkScreen'").
    [[ -f "$APPDIR/usr/lib/libgdk-x11-2.0.so.0" ]] \
        || die "linuxdeploy did not bundle libgdk-x11-2.0.so.0 (see $LDLOG)."
    ln -sf libgdk-x11-2.0.so.0 "$APPDIR/usr/lib/libgdk-x11-2.0.so"
    rm -f -- "$OUTDIR/$APPIMAGE" "$OUTDIR/$APPIMAGE.zsync" "$APPIMAGE.zsync"
    # With update information, the plugin embeds it in the AppImage and
    # writes $APPIMAGE.zsync beside it (or, in some versions, in the
    # current folder).
    UPDATE_INFO="${UPDATE_INFORMATION-gh-releases-zsync|MarkAPaley|myfi|latest|myfi-*-x86_64.AppImage.zsync}"
    ARCH=x86_64 LINUXDEPLOY_OUTPUT_VERSION="$VERSION" LDAI_OUTPUT="$ROOT/$OUTDIR/$APPIMAGE" \
        LDAI_UPDATE_INFORMATION="$UPDATE_INFO" UPDATE_INFORMATION="$UPDATE_INFO" \
        "$LD" --appdir "$APPDIR" --output appimage >> "$LDLOG" 2>&1 \
        || { tail -30 "$LDLOG" >&2; die "linuxdeploy failed (see $LDLOG)."; }
    [[ -f "$OUTDIR/$APPIMAGE" ]] || die "linuxdeploy finished, but $APPIMAGE is missing (see $LDLOG)."
    chmod +x -- "$OUTDIR/$APPIMAGE"
    OUTPUTS+=("$APPIMAGE")
    if [[ -n "$UPDATE_INFO" ]]; then
        [[ -f "$APPIMAGE.zsync" ]] && mv -f -- "$APPIMAGE.zsync" "$OUTDIR/"
        [[ -f "$OUTDIR/$APPIMAGE.zsync" ]] \
            || die "linuxdeploy finished, but $APPIMAGE.zsync is missing (see $LDLOG)."
        OUTPUTS+=("$APPIMAGE.zsync")
    fi
    echo
fi

# ---- Windows: check the builds -----------------------------------------------

# Exe of $1 (win64/win32), checked: present and for the right CPU.
win_exe_ok() {
    local arch="$1" exe want machine
    case "$arch" in
        win64) exe="$WINEXE64"; want=8664 ;;
        win32) exe="$WINEXE32"; want=014c ;;
    esac
    if [[ ! -f "$exe" ]]; then
        note "no $exe -- $arch packages skipped (build \"${arch^} WPO Pass1/2\" first)."
        return 1
    fi
    machine="$(pe_machine "$exe" || true)"
    [[ "$machine" == "$want" ]] || die \
        "$exe is not a $arch executable (PE machine type ${machine:-unreadable}, expected $want)."
    (( BUILD )) || check_fresh "$exe"
    return 0
}

declare -A HAVE_WIN=()
if (( WANT_WINDOWS )); then
    for ARCH in "${WIN_ARCHES[@]}"; do
        if win_exe_ok "$ARCH"; then HAVE_WIN[$ARCH]=1; fi
    done
fi
win_dir() { [[ "$1" == win64 ]] && echo bin/x86_64-win64 || echo bin/i386-win32; }

# The files every Windows package holds, copied into folder $2 from the
# build of $1.
stage_windows_files() {
    local src; src="$(win_dir "$1")"
    mkdir -p -- "$2/docs"
    cp -- "$src/myfi.exe" "$2/"
    cp -- LICENSE "$2/docs/LICENSE.txt"
    cp -- README.md "$2/docs/"
}

# ---- Windows: portable zips --------------------------------------------------

if (( DO_PORTABLE )); then
    command -v zip >/dev/null 2>&1 || die "zip is not installed (sudo apt install zip), or use --no-portable."
    for ARCH in "${WIN_ARCHES[@]}"; do
        [[ -n "${HAVE_WIN[$ARCH]:-}" ]] || continue
        ZIPNAME="myfi-$VERSION-$ARCH-portable.zip"
        echo "===== Packaging $(win_dir "$ARCH")/myfi.exe as $ZIPNAME ====="
        D="$STAGE_ROOT/zip-$ARCH"
        stage_windows_files "$ARCH" "$D/myfi"
        rm -f -- "$OUTDIR/$ZIPNAME"
        # -X: no Unix-only attributes. The zip holds one folder, myfi.
        (cd -- "$D" && zip -r -X -q "$ROOT/$OUTDIR/$ZIPNAME" myfi)
        zip -T -q "$OUTDIR/$ZIPNAME" >/dev/null || die "$ZIPNAME failed its own integrity test."
        OUTPUTS+=("$ZIPNAME")
    done
    echo
fi

# ---- Windows: installers (Inno Setup under Wine) -----------------------------

if (( DO_INSTALLER )) && (( ${#HAVE_WIN[@]} )); then
    WINE="${WINE:-wine}"
    command -v "$WINE" >/dev/null 2>&1 || die \
        "$WINE is not installed (needed to run Inno Setup); set WINE, or use --no-installer."
    export WINEPREFIX="${WINEPREFIX:-$HOME/.wine}"
    [[ -d "$WINEPREFIX/drive_c" ]] || die "$WINEPREFIX is not a Wine prefix (no drive_c)."
    [[ "$(readlink -- "$WINEPREFIX/dosdevices/z:" 2>/dev/null || true)" == "/" ]] || die \
        "Drive Z: in $WINEPREFIX does not map to / -- ISCC.exe could not reach the files." \
        "Add it back with winecfg (Drives tab, Autodetect)."
    ISCC_EXE="$(find_iscc)" || die \
        "Inno Setup's ISCC.exe was not found in $WINEPREFIX; set WINEPREFIX or ISCC," \
        "or use --no-installer."
    for ARCH in "${WIN_ARCHES[@]}"; do
        [[ -n "${HAVE_WIN[$ARCH]:-}" ]] || continue
        SETUP_BASE="myfi-$VERSION-setup-$ARCH"
        rm -f -- "$OUTDIR/$SETUP_BASE.exe"
        echo "===== Building $SETUP_BASE.exe with $(basename -- "$(dirname -- "$ISCC_EXE")") (Wine) ====="
        # /Q: errors only. WINEDEBUG=-all hides Wine's chatter; the DLL
        # overrides stop a first run from offering Wine Mono and Gecko.
        # Output goes to a log file, not straight to the terminal: a
        # wineserver that wine starts stays running and keeps whatever it
        # was given open, so "./bundleme.sh | tail" would never finish.
        ISCC_LOG="build/iscc-$ARCH.log"
        if ! WINEDEBUG=-all WINEDLLOVERRIDES='mscoree,mshtml=' \
                "$WINE" "$ISCC_EXE" /Q \
                "/O$(winpath "$OUTDIR")" "/F$SETUP_BASE" \
                "/DMyfiVersion=$VERSION" "/DMyfiArch=$ARCH" \
                "/DMyfiBin=$(winpath "$(win_dir "$ARCH")")" \
                "/DMyfiRoot=$(winpath "$ROOT")" \
                "$(winpath "$ISS")" < /dev/null > "$ISCC_LOG" 2>&1; then
            cat -- "$ISCC_LOG" >&2
            die "Inno Setup could not build the $ARCH installer -- see its messages above."
        fi
        cat -- "$ISCC_LOG"
        [[ -f "$OUTDIR/$SETUP_BASE.exe" ]] || die "Inno Setup finished, but $SETUP_BASE.exe is missing."
        OUTPUTS+=("$SETUP_BASE.exe")
    done
    echo
fi

# ---- Windows: MSIX package for the Microsoft Store ---------------------------

MAKEMSIX="${MAKEMSIX:-$(command -v makemsix || true)}"
if (( ! DO_MSIX )); then
    : # asked not to
elif [[ -z "${HAVE_WIN[win64]:-}" ]]; then
    note "no 64-bit build -- MSIX package skipped."
elif [[ -z "$MAKEMSIX" || ! -x "$MAKEMSIX" ]]; then
    note "makemsix not found (on PATH, or MAKEMSIX) -- MSIX package skipped." \
         "See \"MSIX for the Microsoft Store\" at the top of this script."
else
    if command -v magick >/dev/null 2>&1; then
        IM_CONVERT=(magick)
    elif command -v convert >/dev/null 2>&1; then
        IM_CONVERT=(convert)
    else
        die "ImageMagick is not installed (needed for the MSIX logos); or use --no-msix."
    fi
    command -v unzip >/dev/null 2>&1 || die "unzip is not installed (sudo apt install unzip)."

    # Package identity, from Partner Center (Product identity).
    MSIX_NAME="${MSIX_NAME:-28112MarkAPaleySoftware.myfiMyFileManager}"
    MSIX_PUBLISHER="${MSIX_PUBLISHER:-CN=C2D6BF2F-AF54-4772-A100-2AFC9AF9495D}"
    MSIX_PUBLISHER_NAME="${MSIX_PUBLISHER_NAME:-$APP_DEVELOPER}"
    MSIX_DISPLAY_NAME="${MSIX_DISPLAY_NAME:-myfi (My File Manager)}"

    MSIX_VERSION="$(msix_version "$VERSION")" || die \
        "Cannot make an MSIX version from $VERSION (each number must be 0-65535)."
    MSIX_FILE="myfi-$MSIX_VERSION-x64.msix"
    echo "===== Packaging $WINEXE64 as $MSIX_FILE ====="

    M="$STAGE_ROOT/msix"
    stage_windows_files win64 "$M"
    mkdir -p -- "$M/Assets"
    for LOGO in StoreLogo:50 Square44x44Logo:44 Square150x150Logo:150; do
        SIZE="${LOGO#*:}"
        "${IM_CONVERT[@]}" "$ICON_PNG" -background none \
            -resize "${SIZE}x${SIZE}" -gravity center -extent "${SIZE}x${SIZE}" \
            "PNG32:$M/Assets/${LOGO%%:*}.png" \
            || die "ImageMagick could not make Assets/${LOGO%%:*}.png."
    done

    # A full-trust desktop app. myfi uses no network itself, so it asks for
    # no internetClient capability. Windows 10 1809 (17763) is the oldest
    # that installs MSIX.
    cat > "$M/AppxManifest.xml" <<MANIFEST
<?xml version="1.0" encoding="utf-8"?>
<Package
  xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
  xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10"
  xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities"
  IgnorableNamespaces="uap rescap">
  <Identity Name="$(xml_escape "$MSIX_NAME")"
            Publisher="$(xml_escape "$MSIX_PUBLISHER")"
            Version="$MSIX_VERSION"
            ProcessorArchitecture="x64" />
  <Properties>
    <DisplayName>$(xml_escape "$MSIX_DISPLAY_NAME")</DisplayName>
    <PublisherDisplayName>$(xml_escape "$MSIX_PUBLISHER_NAME")</PublisherDisplayName>
    <Logo>Assets\StoreLogo.png</Logo>
  </Properties>
  <Dependencies>
    <TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.17763.0"
                        MaxVersionTested="10.0.26100.0" />
  </Dependencies>
  <Resources>
    <Resource Language="en-us" />
  </Resources>
  <Applications>
    <Application Id="myfi" Executable="myfi.exe"
                 EntryPoint="Windows.FullTrustApplication">
      <uap:VisualElements DisplayName="$(xml_escape "$MSIX_DISPLAY_NAME")"
                          Description="$(xml_escape "$APP_SUMMARY")"
                          BackgroundColor="transparent"
                          Square150x150Logo="Assets\Square150x150Logo.png"
                          Square44x44Logo="Assets\Square44x44Logo.png" />
    </Application>
  </Applications>
  <Capabilities>
    <rescap:Capability Name="runFullTrust" />
  </Capabilities>
</Package>
MANIFEST

    rm -f -- "$OUTDIR/$MSIX_FILE"
    # makemsix checks the manifest against Microsoft's schemas as it packs.
    "$MAKEMSIX" pack -d "$M" -p "$OUTDIR/$MSIX_FILE" \
        || die "makemsix could not build $MSIX_FILE -- see its messages above."
    MSIX_LIST="$(unzip -Z1 -- "$OUTDIR/$MSIX_FILE" 2>/dev/null)" \
        || die "$MSIX_FILE cannot be read back as a package."
    for F in AppxManifest.xml AppxBlockMap.xml '[Content_Types].xml' myfi.exe \
             Assets/Square150x150Logo.png; do
        grep -qxF -- "$F" <<< "$MSIX_LIST" || die "$MSIX_FILE is missing $F."
    done
    OUTPUTS+=("$MSIX_FILE")
    echo "Upload $MSIX_FILE in Partner Center (Packages); the Store signs it."
    echo
fi

# ---- Checksums ---------------------------------------------------------------

(( ${#OUTPUTS[@]} )) || die "Nothing was packaged."
SUMS="myfi-$VERSION-SHA256SUMS.txt"
# A run that makes only some packages (--no-appimage and the like) keeps
# the checksums of the others: an entry is kept when its file is still
# in $OUTDIR and was not made again by this run.
KEPT=()
if [[ -f "$OUTDIR/$SUMS" ]]; then
    declare -A MADE=()
    for F in "${OUTPUTS[@]}"; do MADE[$F]=1; done
    while read -r HASH F; do
        F="${F#\*}"
        [[ -n "$F" && -z "${MADE[$F]:-}" && -f "$OUTDIR/$F" ]] || continue
        KEPT+=("$HASH  $F")
    done < "$OUTDIR/$SUMS"
fi
(
    cd -- "$OUTDIR"
    { (( ${#KEPT[@]} )) && printf '%s\n' "${KEPT[@]}"
      sha256sum -- "${OUTPUTS[@]}"; } > "$SUMS.tmp"
    mv -f -- "$SUMS.tmp" "$SUMS"
)
echo "===== Created in $OUTDIR ====="
for F in "${OUTPUTS[@]}" "$SUMS"; do
    printf '  %-45s %s\n' "$F" "$(du -h -- "$OUTDIR/$F" | cut -f1)"
done
if (( ${#KEPT[@]} )); then
    echo "  ($SUMS also keeps the checksums of ${#KEPT[@]} earlier file(s) here.)"
fi
echo
echo "Users can check their download with:  sha256sum -c $SUMS --ignore-missing"

# ---- Clean up ------------------------------------------------------------------

# Only the feedback files this run made (none with --no-build). A Pass2 run
# by hand needs Pass1 run again.
if (( ${#WPO_FILES[@]} )); then
    rm -f -- "${WPO_FILES[@]}" || warn "could not delete every .wpo file in $WPO_DIR."
fi
