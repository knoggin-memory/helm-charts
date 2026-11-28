#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Fails when a tracked file points at private planning notes instead of describing what
# the chart does, or when a file whose format can hold a comment lacks the licence line.
#
# Usage: scripts/scan.sh
set -eu

cd "$(git rev-parse --show-toplevel)"

# Phrases match in any case; short planning IDs only in upper case. Lines that end in
# the marker below (the patterns themselves) are skipped.
PHRASES='\btab \x22|\bper the designs?\b|\bthe specs?\b|\bmilestones?\b' # scan-pattern
IDS='\b(?:SQ|Q|M|I)[0-9]{1,2}\b' # scan-pattern
export PHRASES IDS

status=0

# shellcheck disable=SC2016 # Perl, not shell.
hits=$(git ls-files -z | xargs -0 perl -ne '
    BEGIN { $p = qr/$ENV{PHRASES}/i; $i = qr/$ENV{IDS}/ }
    next if /# scan-pattern$/;
    print "$ARGV:$.: $_" if /$p/ || /$i/;
} continue { close ARGV if eof')
if [ -n "$hits" ]; then
    printf '%s\n' "$hits"
    echo "scan: the lines above refer to private notes; describe the behaviour instead" >&2
    status=1
fi

# Every file that can hold a comment carries the licence line near its top.
missing=$(git ls-files | while IFS= read -r f; do
    case "$f" in
        (LICENSE) continue ;;
        (*.yaml | *.yml | *.tpl | *.sh | *.json | *.md | *.txt | .helmignore | */.helmignore | .gitignore) ;;
        (*) continue ;;
    esac
    head -n 3 "$f" | grep -q 'SPDX-License-Identifier: Apache-2.0' || echo "$f"
done)
if [ -n "$missing" ]; then
    printf '%s\n' "$missing"
    echo "scan: the files above lack the line SPDX-License-Identifier: Apache-2.0" >&2
    status=1
fi

[ "$status" -eq 0 ] && echo "scan: clean"
exit "$status"
