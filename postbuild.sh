#!/bin/sh
#
# postbuild.sh -- run by Lazarus after each Linux build of myfi
# (Project Options -> Compiler Commands -> Execute after), as
#     /bin/sh $(ProjPath)postbuild.sh $(TargetFile)
# $(ProjPath) is a Lazarus macro: the project folder, ending in "/".
# $(TargetFile) is the executable just built -- ./myfi for "Linux Debug",
# bin/x86_64-linux/myfi for the release modes. Without an argument the
# newer of those two is used.
#
# It copies the executable to ~/.local/bin, so "myfi" on the PATH is
# always the latest build. (It does not touch bin/x86_64-linux: that is
# what bundleme.sh packages, and a debug build must not land there.)
#
# A destination folder that does not exist is reported and skipped,
# never created, so a typo cannot scatter files around the disk.

DIR="$(dirname -- "$0")"
if [ -n "$1" ]; then
    EXE="$1"
elif [ "$DIR/myfi" -nt "$DIR/bin/x86_64-linux/myfi" ]; then
    EXE="$DIR/myfi"
else
    EXE="$DIR/bin/x86_64-linux/myfi"
fi
DESTS="$HOME/.local/bin"

if [ ! -f "$EXE" ]; then
    echo "postbuild.sh: $EXE not found -- nothing copied." >&2
    exit 1
fi

STATUS=0
for DEST in $DESTS; do
    if [ -d "$DEST" ]; then
        cp -f -- "$EXE" "$DEST/" && echo "postbuild.sh: copied $EXE to $DEST" || STATUS=1
    else
        echo "postbuild.sh: $DEST does not exist -- skipped." >&2
        STATUS=1
    fi
done
exit $STATUS
