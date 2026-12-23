#!/usr/bin/env bash
# Check native staging metadata without a compiler or a Windows host.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir -p pkg/win32-x86_64
dll=tcl9tclcsv243.dll
stage() {
    make -s -f "$here/stage-library.mk" stage-library SHARED_BUILD=1 \
        PACKAGE_NAME=tclcsv PACKAGE_VERSION=2.4.3 pkglibdir=pkg PKG_LIB_FILE="$dll"
}
reject() {
    if stage 2>error.log; then
        echo "Unexpected staging success" >&2
        exit 1
    fi
}
reject
echo binary > "pkg/$dll"
stage
grep -Fxq "tclcsv 2.4.3 $dll" stage-library.txt
mv "pkg/$dll" pkg/win32-x86_64/
stage
grep -Fxq "tclcsv 2.4.3 win32-x86_64/$dll" stage-library.txt
echo duplicate > "pkg/$dll"
reject
rm "pkg/$dll"
: > "pkg/win32-x86_64/$dll"
reject
echo "Native library staging tests passed"
