#!/usr/bin/env bash
# Assemble or exercise an image using the private stage, without a configure step.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
action=${1:-build}
work=${2:-_build/standalone}
out=${3:-dist}
case $(uname -s) in
    Linux) shell=tclsh9.1; wish=wish9.1; app=SpiceTraceSurfer ;;
    MINGW*|MSYS*) shell=tclsh91s.exe; wish=wish91s.exe; app=SpiceTraceSurfer.exe ;;
    *) echo "Unsupported platform" >&2; exit 1 ;;
esac
unset TCLLIBPATH TCL_LIBRARY TK_LIBRARY TCL_PACKAGE_PATH
case $action in
    build)
        [[ -f $work/build/.standalone-build ]] || {
            echo "Missing stage in $work. Run distribution/stage.sh first." >&2
            exit 1
        }
        work=$(cd "$work" && pwd)
        mkdir -p "$out"
        out=$(cd "$out" && pwd)
        mkdir "$work/.busy"
        trap 'rmdir "$work/.busy"' EXIT
        cd "$work/build"
        "prefix/bin/$shell" "$here/image.tcl" "prefix/bin/$wish" "$out/$app"
        ;;
    audit|test-audit)
        tclsh=${AUDIT_TCLSH:-$work/build/prefix/bin/$shell}
        if [[ $action == audit ]]; then
            "$tclsh" "$here/audit.tcl" "$out/$app"
        else
            "$tclsh" "$here/test-audit.tcl"
        fi
        ;;
    check)
        # Only the executable travels to the test directory.
        tmp=$(mktemp -d)
        trap 'rm -rf "$tmp"' EXIT
        cp "$out/$app" "$tmp/$app"
        mkdir "$tmp/empty working directory"
        cd "$tmp/empty working directory"
        if ! timeout 60 "../$app" --self-test; then
            if [[ -f self-test.log ]]; then
                cat self-test.log >&2
            fi
            exit 1
        fi
        grep -Fx 'SpiceTraceSurfer image OK' self-test.log
        ;;
    *) echo "Usage: bash distribution/image.sh [build|audit|check|test-audit] [work-directory] [output-directory]" >&2; exit 1 ;;
esac
