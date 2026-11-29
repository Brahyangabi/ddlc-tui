#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
bash -n "$root/scripts/outline-preview.sh"
if ! command -v convert >/dev/null 2>&1; then
    echo 'SKIP: ImageMagick not installed'
    exit 0
fi
"$root/scripts/outline-preview.sh" --no-wait --cols 80 > "$tmp/output"
python3 - "$tmp/output" <<'PY'
import sys
s = open(sys.argv[1], 'rb').read()
assert s.count('▀'.encode()) == 79 * 22
for color in (b'255;182;215', b'255;255;255', b'131;64;117', b'0;0;0'):
    assert color in s, color
print('Outline preview: expected half-block cells and palette')
PY
if "$root/scripts/outline-preview.sh" --no-wait --cols 30 > /dev/null 2>&1; then
    echo 'FAIL: narrow terminal should be rejected' >&2
    exit 1
fi
