#!/usr/bin/env bash
set -euo pipefail
if [[ -z ${DISPLAY:-} && ${MSYSTEM:-} != UCRT64 ]]; then
    exec xvfb-run -a -s '-screen 0 1920x1080x24 -dpi 96' bash "$0" "$@"
fi
root=$PWD
prefix=$root/_ci/shared
shell=$prefix/bin/tclsh9.1
native() { printf '%s' "$1"; }
if [[ ${MSYSTEM:-} == UCRT64 ]]; then
    shell=$prefix/bin/tclsh91.exe
    native() { cygpath -m "$1"; }
fi
export PATH="$prefix/bin:$PATH" LD_LIBRARY_PATH="$prefix/lib:${LD_LIBRARY_PATH:-}"
if [[ $1 == tests ]]; then
    deps=$root/_ci/rolling/lib
    mkdir -p _ci/application
    cd _ci/application
    bash "$root/configure" --prefix="$prefix" --exec-prefix="$prefix" \
        --with-tcl="$prefix/lib" --with-tk="$prefix/lib"
    make install-libraries pkglibdir="$root/_ci/installed/lib/spicetracesurfer"
    cd "$root"
else
    deps=$root/_build/standalone/build/prefix/lib
fi
# Test the installed package (the unpacked distribution on manual builds).
export TCLLIBPATH="{$(native "$root/_ci/installed/lib")} {$(native "$deps")}"
mkdir -p _ci/run
cd _ci/run
"$shell" "$(native "$root/.github/scripts/preflight.tcl")"
"$shell" "$(native "$root/test/all.tcl")" -verbose start 2>&1 | tee ../test.log
# tcltest can return success after failures, skipped GUIs or child process errors.
grep -Eq '^all\.tcl:[[:space:]]+Total[[:space:]]+[0-9]+[[:space:]]+Passed[[:space:]]+[1-9][0-9]*[[:space:]]+Skipped[[:space:]]+[0-9]+[[:space:]]+Failed[[:space:]]+0[[:space:]]*$' ../test.log
grep -q '^---- coverage-1.1 start' ../test.log
if grep -Eq 'Test file error:|Test files exiting with errors|[[:space:]](displayAvailable|fullIntegration)[[:space:]]*$' ../test.log; then
    exit 1
fi
