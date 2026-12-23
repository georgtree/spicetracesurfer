#!/usr/bin/env bash
# Exercise the staged static wish with a temporary ZIP, without installing the application.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(cd "${1:-_build/standalone}" && pwd)
mkdir "$work/.busy"
trap 'rmdir "$work/.busy"' EXIT
cd "$work/build"
[[ -f .standalone-build ]]
unset TCLLIBPATH TCL_LIBRARY TK_LIBRARY TCL_PACKAGE_PATH
case $(uname -s) in
    Linux) wish=prefix/bin/wish9.1 ;;
    MINGW*|MSYS*) wish=prefix/bin/wish91s.exe ;;
    *) exit 1 ;;
esac
trap 'rm -f "$work/.busy/probe.zip"; rmdir "$work/.busy"' EXIT
if ! "$wish" "$here/check.tcl"; then
    cat logs/check.log >&2
    exit 1
fi
cat logs/check.log
