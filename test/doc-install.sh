#!/usr/bin/env bash
# From a configured build directory, check a staged install and its inverse.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
CHECK_HTML="$stage/manual"
CHECK_MAN="$stage/man/mann"
args=(DESTDIR="$stage" DOC_INSTALL_DIR="$CHECK_HTML" mandir=/man)
make install-doc "${args[@]}"
make doc-check-layout DOC_HTML_ROOT="$CHECK_HTML" DOC_MAN_ROOT="$CHECK_MAN"
for file in "$root"/docs/man/*.n; do
    cmp "$file" "$CHECK_MAN/${file##*/}"
done
touch "$CHECK_HTML/keep" "$CHECK_MAN/keep.n"
make uninstall-doc "${args[@]}"
test -f "$CHECK_HTML/keep"
test -f "$CHECK_MAN/keep.n"
rm "$CHECK_MAN/keep.n"
test -z "$(find "$stage" -type f ! -name keep -print -quit)"
