#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Fails when a tracked file points at private planning notes instead of describing what
# the chart does, or when a file whose format can hold a comment lacks the licence line.
#
# Usage: scripts/scan.sh
set -eu

cd "$(git rev-parse --show-toplevel)"

# Planning IDs match in upper case only (lower case q4 or p95 are ordinary words).
# Phrases match in any case, and a space in a phrase also matches a line break with the
# comment marker of the next line. Lines that end in the marker below are skipped.
IDS='\b(?:S?Q|M|I)[0-9]{1,2}\b|\bP[0-9]{2}\b' # scan-pattern
PHRASES='\bper the designs?\b|\bthe specs?\b|\btab (?:\x22|\xE2\x80\x9C)|spec-deviations|\bmilestone[\s#-]*[0-9]|\bmeasurements? M[0-9]' # scan-pattern
export IDS PHRASES

# shellcheck disable=SC2016 # Perl, not shell.
hits=$(git ls-files -z | xargs -0 perl -0777 -ne '
    BEGIN {
        $ids = qr/$ENV{IDS}/;
        ($p = $ENV{PHRASES}) =~ s/ /\\s+(?:(?:#|\/\/|\\*|--|<!--)\\s*)?/g;
        $phrases = qr/$p/i;
    }
    s/^.*# scan-pattern\n//mg;
    my $n = 0;
    for my $line (split /\n/) {
        $n++;
        print "$ARGV:$n: $line\n" if $line =~ $ids;
    }
    while (/$phrases/g) {
        my $line = 1 + (substr($_, 0, $-[0]) =~ tr/\n//);
        print "$ARGV:$line: $&\n";
    }
')
status=0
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
