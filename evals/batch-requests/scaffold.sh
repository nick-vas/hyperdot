#!/usr/bin/env bash
set -euo pipefail
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../scaffold-gdscript.sh"
# The bug in the batch: a miss no longer resets the combo.
sed -i 's|^\tcombo = 0$|\tpass|' score.gd
grep -q '^	pass$' score.gd || { echo "scaffold: the line to break in score.gd was not found" >&2; exit 1; }
git -c user.name=eval -c user.email=eval@example.com commit -qam "Tweak scoring"
