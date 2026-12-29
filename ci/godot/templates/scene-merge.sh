#!/bin/sh
# The git merge driver for .tscn and .tres that `init -SceneMerge` copies into the clone's .git folder.
# Arguments: base, ours (the result goes here), theirs, conflict marker size, path. Exit 0: merged. Exit 1: a conflict.
# git merges first, so a merge it can do stays what it is today. gdmerge gets the ones git cannot do, or leaves broken.
base=$1 ours=$2 theirs=$3

# git's own merge of the three files into $ours, as "git merge" does it. "git merge-file" is another merge: it finds conflicts where
# "git merge" finds none. git older than 2.38 has only that one.
commit() { # file, parent
    tree=$(printf '100644 blob %s\tscene\n' "$(git hash-object -w --no-filters "$1")" | git mktree) || return 1
    git -c user.name=merge -c user.email=merge@localhost -c commit.gpgsign=false commit-tree -m merge ${2:+-p "$2"} "$tree"
}
text() {
    if from=$(commit "$base") && one=$(commit "$ours" "$from") && two=$(commit "$theirs" "$from") &&
        merged=$(git merge-tree --write-tree "$one" "$two"); then
        git cat-file blob "$(printf '%s\n' "$merged" | head -n 1):scene" > "$ours"
    else git merge-file -q "$ours" "$base" "$theirs"; fi
}
markers() { git merge-file --marker-size="${size:-7}" -L ours -L base -L theirs "$ours" "$base" "$theirs"; }

# What is wrong with a scene, one fault a line without line numbers; nothing when it is whole. gdmerge's own check, and then the
# order: Godot loses a node that stands before its parent, and gdmerge 0.3.6 writes such files and does not notice.
faults() {
    cp "$1" "$work/scene.tscn" || { echo "error: the scene could not be read"; return; }
    if ! gdmerge check "$work/scene.tscn" > "$work/said" 2>&1; then
        sed -e "s|$work/||g" -e 's/:[0-9][0-9]*//g' -e 's/line [0-9][0-9]*/line/g' "$work/said"
        [ -s "$work/said" ] || echo "error: gdmerge check failed"
    fi
    awk '/^\[node / {
            parent = match($0, / parent="[^"]*"/) ? substr($0, RSTART + 9, RLENGTH - 10) : ""
            sub(/^\.\//, "", parent)
            match($0, /name="[^"]*"/); name = substr($0, RSTART + 6, RLENGTH - 7)
            path = parent == "" ? "." : parent == "." ? name : parent "/" name
            above[++count] = parent; paths[count] = path; if (!(path in place)) place[path] = count
        }
        END {
            for (i = 1; i <= count; i++) if (above[i] in place && place[above[i]] > i)
                print "error: the node " paths[i] " stands before its parent, so Godot would lose its place"
        }' "$work/scene.tscn"
}
# Is the merged scene whole, but for faults one side already had? Those are not the merge's: validate names them.
whole() {
    faults "$ours" > "$work/new"
    [ -s "$work/new" ] || return 0
    { faults "$work/kept"; faults "$theirs"; } > "$work/old"
    ! grep -vxF -f "$work/old" "$work/new" >&2
}

size=$4
work=$(mktemp -d) && trap 'rm -rf "$work"' EXIT && cat "$ours" > "$work/kept" || { markers && exit 0; exit 1; }
if ! command -v gdmerge >/dev/null 2>&1; then
    text 2>/dev/null && exit 0
    cat "$work/kept" > "$ours"; markers
    exit 1
fi
if text 2>/dev/null && whole 2>/dev/null; then exit 0; fi
cat "$work/kept" > "$ours" || exit 1
if gdmerge merge "$base" "$ours" "$theirs" "$4" "$5"; then whole && exit 0; exit 1; fi
# gdmerge asks, or died. Without markers the file would look merged while it holds one side only.
if ! grep -q '^<<<<<<<' "$ours"; then cat "$work/kept" > "$ours"; markers; fi
exit 1
