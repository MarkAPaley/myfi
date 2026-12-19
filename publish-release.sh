#!/bin/bash
#
# publish-release.sh -- publishes a myfi release on GitHub: creates the
# tag v<version> on the commit you have checked out, and a GitHub Release
# for it with the release files attached as downloads.
#
# Run it after bundleme.sh, once the files are in bin/release/ and the
# commit the release was built from is pushed:
#
#   ./publish-release.sh                 # the newest version in bin/release/
#   ./publish-release.sh 0.8             # a given version
#   ./publish-release.sh --draft         # a draft, to check on GitHub first
#   ./publish-release.sh --dry-run       # check everything, publish nothing
#
# Options:
#   --notes FILE   the release notes (Markdown). Without it,
#                  release-notes/myfi-<version>-notes.md is used if it
#                  exists (commit it before publishing: the check for
#                  uncommitted files counts it), then
#                  bin/release/myfi-<version>-notes.md; otherwise the
#                  Release gets a one-line note you can edit on GitHub
#                  afterwards.
#   --title TEXT   the Release's title (default: "myfi <version>").
#   --draft        make it a draft: nothing is public until you press
#                  "Publish release" on GitHub. A draft creates its tag only
#                  when it is published.
#   --dry-run      do every check and show what would be published, but
#                  create nothing.
#   --allow-dirty  publish even with uncommitted or untracked files (it
#                  still lists them). Only for when you are sure the release
#                  files were built from the commit alone.
#
# What is published: the files listed in
# bin/release/myfi-<version>-SHA256SUMS.txt (written by bundleme.sh: the
# AppImage and its .zsync, the win64 and win32 setup .exe installers and
# portable zips), an AppImage's .zsync even if it isn't listed there, and
# the SHA256SUMS file itself. The .zsync is what AppImageUpdate reads,
# through the update information inside the AppImage, from the latest
# Release: it must be published beside its AppImage.
# The .msix is left out: it is built unsigned for the Microsoft Store,
# which signs it, so nobody could install the copy on GitHub. (Its line
# stays in SHA256SUMS; users check with sha256sum -c --ignore-missing.)
# GitHub adds the source code archives of the tagged commit by itself.
#
# It stops, without publishing anything, if:
#   * a listed file is missing, or doesn't match its checksum;
#   * AppVersion in src/umain.pas, in the commit being tagged, isn't
#     the version being published;
#   * the tag or the Release already exists (a published version's tag is
#     never moved: it must match the files people downloaded);
#   * there is no GitHub remote called origin, or the commit checked out
#     isn't on it yet (push it first);
#   * there are uncommitted changes or untracked files (files .gitignore or
#     .git/info/exclude leave out don't count): the release files may then
#     have been built from sources that aren't in the commit being tagged,
#     so its tag and source download wouldn't match them. Commit them, or
#     delete them, then rerun bundleme.sh. --allow-dirty overrides this.
# It warns if a release file is older than the commit (so it can't have
# been built from it), and if an AppImage has no .zsync. It always lists what it is
# about to publish and waits for you to type the tag (v<version>):
# anything else, a "y" included, cancels.
#
# Needs gh (GitHub's command-line tool), logged in: gh auth login.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RELEASES="$ROOT/bin/release"

VERSION=""
NOTES=""
TITLE=""
DRAFT=0
DRY_RUN=0
ALLOW_DIRTY=0

die() { echo "publish-release: $*" >&2; exit 1; }
warn() { echo "publish-release: warning: $*" >&2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --notes) [ $# -ge 2 ] || die "--notes needs a file"; NOTES="$2"; shift 2 ;;
    --title) [ $# -ge 2 ] || die "--title needs a text"; TITLE="$2"; shift 2 ;;
    --draft) DRAFT=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --allow-dirty) ALLOW_DIRTY=1; shift ;;
    -h|--help) sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "unknown option $1 (see --help)" ;;
    *) [ -z "$VERSION" ] || die "only one version, please"; VERSION="$1"; shift ;;
  esac
done

# A notes file given relative to where the script was started from.
if [ -n "$NOTES" ] && [[ "$NOTES" != /* ]]; then NOTES="$PWD/$NOTES"; fi

command -v gh >/dev/null || die "gh is not installed (https://cli.github.com/)"
[ -d "$RELEASES" ] || die "no release folder: $RELEASES - run bundleme.sh first"
cd "$ROOT"

# --- Which version -----------------------------------------------------------
if [ -z "$VERSION" ]; then
  VERSION="$(ls "$RELEASES" | sed -n 's/^myfi-\(.*\)-SHA256SUMS\.txt$/\1/p' |
    sort -V | tail -1)"
  [ -n "$VERSION" ] || die "no myfi-<version>-SHA256SUMS.txt in $RELEASES - run bundleme.sh first"
fi
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]] || die "not a version number: $VERSION"
TAG="v$VERSION"
[ -n "$TITLE" ] || TITLE="myfi $VERSION"
SUMS="myfi-$VERSION-SHA256SUMS.txt"
[ -f "$RELEASES/$SUMS" ] || die "no $SUMS in $RELEASES - run bundleme.sh first"

# --- Which files -------------------------------------------------------------
ASSETS=()
SKIPPED=()
while read -r _ name; do
  [ -n "${name:-}" ] || continue
  name="${name#\*}" # sha256sum's binary-mode marker
  case "$name" in
    */*) die "$SUMS names a file outside bin/release/: $name" ;;
  esac
  [ -f "$RELEASES/$name" ] || die "listed in $SUMS but missing: $name"
  case "$name" in
    *.msix|*.MSIX) SKIPPED+=("$name"); continue ;;
  esac
  ASSETS+=("$name")
done < "$RELEASES/$SUMS"
# Each AppImage's .zsync, if SHA256SUMS didn't already list it.
NO_ZSYNC=()
for f in "${ASSETS[@]}"; do
  [[ "$f" == *.AppImage ]] || continue
  if [[ " ${ASSETS[*]} " == *" $f.zsync "* ]]; then continue; fi
  if [ -f "$RELEASES/$f.zsync" ]; then ASSETS+=("$f.zsync"); else NO_ZSYNC+=("$f"); fi
done
[ ${#ASSETS[@]} -gt 0 ] || die "$SUMS lists no files to publish"
ASSETS+=("$SUMS")

echo "Checking checksums..."
(cd "$RELEASES" && sha256sum --quiet -c "$SUMS") ||
  die "a file doesn't match $SUMS - rebuild with bundleme.sh"

# --- Release notes -----------------------------------------------------------
for f in "$ROOT/release-notes/myfi-$VERSION-notes.md" "$RELEASES/myfi-$VERSION-notes.md"; do
  if [ -z "$NOTES" ] && [ -f "$f" ]; then NOTES="$f"; fi
done
if [ -n "$NOTES" ]; then
  [ -f "$NOTES" ] || die "no such notes file: $NOTES"
  NOTES_ARGS=(--notes-file "$NOTES")
else
  NOTES_ARGS=(--notes "myfi $VERSION.")
fi

# --- Which repository and commit ---------------------------------------------
ORIGIN_URL="$(git remote get-url origin 2>/dev/null)" ||
  die "this repository has no remote called origin - add the GitHub repository first (git remote add origin ...)"
REPO="$(echo "$ORIGIN_URL" |
  sed -E 's#^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)##; s#\.git$##; s#/$##')"
[[ "$REPO" =~ ^[^/]+/[^/]+$ ]] || die "origin isn't a GitHub repository: $ORIGIN_URL"
COMMIT="$(git rev-parse HEAD)"

# The version the commit itself carries: the tag must name what's in it.
COMMIT_VERSION="$(git show "$COMMIT:src/umain.pas" 2>/dev/null |
  sed -n "s/^ *AppVersion *= *'\([^']*\)'.*/\1/p" | head -1)"
[ -n "$COMMIT_VERSION" ] || die "couldn't read AppVersion from src/umain.pas in commit ${COMMIT:0:7}"
[ "$COMMIT_VERSION" = "$VERSION" ] ||
  die "commit ${COMMIT:0:7} is version $COMMIT_VERSION (AppVersion), not $VERSION"

echo "Checking GitHub..."
git fetch --quiet origin || die "couldn't reach origin ($ORIGIN_URL)"
if [ -z "$(git branch -r --contains "$COMMIT" | grep '^ *origin/' || true)" ]; then
  die "commit ${COMMIT:0:7} isn't on GitHub yet - push it first"
fi
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null ||
   [ -n "$(git ls-remote --tags origin "refs/tags/$TAG")" ]; then
  die "tag $TAG already exists - a published version is never re-tagged"
fi
if gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
  die "a Release $TAG already exists on $REPO"
fi

# Untracked files count too: a new unit the build used but that was never
# added leaves a tag whose source doesn't build.
DIRTY="$(git status --porcelain --untracked-files=all)"
if [ -n "$DIRTY" ] && [ $ALLOW_DIRTY -eq 0 ]; then
  echo "publish-release: there are uncommitted or untracked files, so the release" >&2
  echo "files may not have been built from commit ${COMMIT:0:7}:" >&2
  echo "$DIRTY" | sed 's/^/    /' | head -20 >&2
  [ "$(echo "$DIRTY" | wc -l)" -le 20 ] || echo "    ..." >&2
  die "commit or delete them (or list them in .git/info/exclude), rerun bundleme.sh, and try again; --allow-dirty overrides"
fi

# Release files older than the commit can't have been built from it.
COMMIT_TIME="$(git log -1 --format=%ct "$COMMIT")"
STALE=()
for f in "${ASSETS[@]}"; do
  [ "$(date -r "$RELEASES/$f" +%s)" -ge "$COMMIT_TIME" ] || STALE+=("$f")
done

# --- Confirm -----------------------------------------------------------------
echo
echo "Repository: $REPO"
echo "Tag:        $TAG, on commit ${COMMIT:0:7} ($(git log -1 --format=%s "$COMMIT"))"
echo "Title:      $TITLE"
echo "Notes:      ${NOTES:-(one line - edit on GitHub afterwards)}"
[ $DRAFT -eq 1 ] && echo "Draft:      yes - publish it on GitHub when it looks right"
echo "Files:"
for f in "${ASSETS[@]}"; do
  printf '  %-45s %8s\n' "$f" "$(du -h "$RELEASES/$f" | cut -f1)"
done
for f in ${SKIPPED[@]+"${SKIPPED[@]}"}; do
  printf '  %-45s %8s  (not published: for the Microsoft Store)\n' "$f" "-"
done
if [ -n "$DIRTY" ]; then
  echo
  warn "--allow-dirty: there are uncommitted or untracked files; files built from them won't match commit ${COMMIT:0:7}:"
  echo "$DIRTY" | sed 's/^/    /' | head -20
fi
if [ ${#NO_ZSYNC[@]} -gt 0 ]; then
  echo
  warn "no .zsync, so AppImageUpdate won't find this version (UPDATE_INFORMATION was empty?):"
  printf '    %s\n' "${NO_ZSYNC[@]}"
fi
if [ ${#STALE[@]} -gt 0 ]; then
  echo
  warn "older than commit ${COMMIT:0:7}, so not built from it - rerun bundleme.sh:"
  printf '    %s\n' "${STALE[@]}"
fi
echo

if [ $DRY_RUN -eq 1 ]; then
  echo "Dry run: nothing published."
  exit 0
fi

# Typing the tag, not just "y": a reflex can't publish, and it makes you
# read the version (the newest in bin/release/ unless you named one).
read -r -p "Type $TAG to publish these ${#ASSETS[@]} files on $REPO (anything else cancels): " answer
[ "$answer" = "$TAG" ] || { echo "Nothing published."; exit 1; }

# --- Publish -----------------------------------------------------------------
DRAFT_ARGS=()
[ $DRAFT -eq 1 ] && DRAFT_ARGS=(--draft)
PATHS=()
for f in "${ASSETS[@]}"; do PATHS+=("$RELEASES/$f"); done

# --target takes the full commit id. gh creates the tag on GitHub; it is
# fetched afterwards so the local repository has it too.
gh release create "$TAG" "${PATHS[@]}" -R "$REPO" --target "$COMMIT" \
  --title "$TITLE" "${NOTES_ARGS[@]}" ${DRAFT_ARGS[@]+"${DRAFT_ARGS[@]}"}
[ $DRAFT -eq 1 ] || git fetch --quiet origin "refs/tags/$TAG:refs/tags/$TAG" || true

echo
echo "Done: https://github.com/$REPO/releases/tag/$TAG"
[ $DRAFT -eq 1 ] && echo "(A draft: open https://github.com/$REPO/releases to review and publish it.)"
exit 0
