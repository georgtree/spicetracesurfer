#!/usr/bin/env bash
# A shared Tk is required for tcltest's child tclsh processes on both platforms.
set -euo pipefail
root=$PWD
prefix=$root/_ci/shared
platform=unix
arch=()
if [[ ${MSYSTEM:-} == UCRT64 ]]; then
    platform=win
    arch=(--enable-64bit)
fi
export PATH="$prefix/bin:$PATH" LD_LIBRARY_PATH="$prefix/lib:${LD_LIBRARY_PATH:-}"
work=$root/_ci/support
bash distribution/stage.sh fetch --manifest _ci/runtime.lock --work "$work"
while read -r name url sha; do
    mkdir -p "$work/$name"
    git -C "$work/cache/$name.git" archive "$sha" | tar -xf - -C "$work/$name"
    if [[ $name == tcl || $name == tk ]]; then
        echo "git-$sha" > "$work/$name/manifest.uuid"
    fi
done < _ci/runtime.lock

for name in tcl tk; do
    cd "$work/$name/$platform"
    args=(--prefix="$prefix" --enable-shared "${arch[@]}")
    if [[ $platform == win ]]; then
        args+=(--exec-prefix="$prefix")
    fi
    if [[ $name == tk ]]; then
        args+=(--with-tcl="$prefix/lib")
        read -ra flags <<< "${TK_CONFIGURE_FLAGS:-}"
        args+=("${flags[@]}")
    fi
    bash ./configure "${args[@]}"
    make -j3
    make install
done

# Manual builds supply every extension through the standalone stage.
if [[ $1 == build ]]; then
    exit 0
fi
for name in TkTable tcl-csv ttkmenu; do
    cd "$work/$name"
    # TclCSV uses the configured architecture to choose its DLL subdirectory.
    args=(--prefix="$prefix" --exec-prefix="$prefix" --with-tcl="$prefix/lib" "${arch[@]}")
    if [[ $name != tcl-csv ]]; then
        args+=(--with-tk="$prefix/lib")
    fi
    bash ./configure "${args[@]}"
    if [[ $name != ttkmenu ]]; then
        make -j3 binaries libraries
        make install-binaries
    fi
    make install-libraries
done
cp -R "$work/tklib/modules/tooltip" "$work/tcllib/modules/textutil" "$work/tcllib/modules/log" "$prefix/lib/"
# The manual checks use htmlparse (cmdline and struct::stack) and uri::urn.
cp -R "$work/tcllib/modules"/{htmlparse,cmdline,struct,uri} "$prefix/lib/"

# Check the installed index and native library with the same shell used by tcltest.
shell=$prefix/bin/tclsh9.1
if [[ $platform == win ]]; then
    shell=$prefix/bin/tclsh91.exe
fi
cd "$prefix"
"$shell" <<'TCL'
set auto_path [list [file normalize lib] [info library]]
if {[catch {package require tclcsv} message]} {
    puts stderr $message
    exit 1
}
puts "Loaded TclCSV from $::tclcsv::dll_path"
TCL
