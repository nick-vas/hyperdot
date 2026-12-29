#!/bin/sh
# The git merge driver for .tscn and .tres that `init -SceneMerge` copies into the clone's .git folder.
# Arguments: base, ours (the result goes here), theirs, conflict marker size, path. Exit 0: merged. Exit 1: a conflict.
# git merges first, so a merge it can do stays what it is today. gdmerge gets the ones git cannot do, or leaves broken.
names() { git merge-file "$@" -L ours -L base -L theirs "$ours" "$base" "$theirs"; }

# Is the scene whole? gdmerge's own check, and then the order: Godot loses a node that stands before its parent, and gdmerge
# 0.3.6 writes such files and does not notice.
whole() {
    gdmerge check "$ours" >&2 || return 1
    awk '/^\[node / {
            parent = match($0, / parent="[^"]*"/) ? substr($0, RSTART + 9, RLENGTH - 10) : ""
            match($0, /name="[^"]*"/); name = substr($0, RSTART + 6, RLENGTH - 7)
            path = parent == "" ? "." : parent == "." ? name : parent "/" name
            above[++count] = parent; if (!(path in place)) place[path] = count
        }
        END {
            for (i = 1; i <= count; i++) if (above[i] in place && place[above[i]] > i) {
                print "error: a node stands before its parent \"" above[i] "\", so Godot would lose its place"; exit 1
            }
        }' "$ours" >&2
}

base=$1 ours=$2 theirs=$3
if ! command -v gdmerge >/dev/null 2>&1; then
    names; [ $? -eq 0 ] || exit 1
    exit 0
fi
cp "$ours" "$ours.kept" || exit 1
if names -q 2>/dev/null && whole 2>/dev/null; then rm -f "$ours.kept"; exit 0; fi
mv "$ours.kept" "$ours" || exit 1
gdmerge merge "$base" "$ours" "$theirs" "$4" "$5" && whole || exit 1
