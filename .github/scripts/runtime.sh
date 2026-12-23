#!/usr/bin/env bash
# A shared Tk is required for tcltest's child tclsh processes on both platforms.
set -euo pipefail
root=$PWD
prefix=$root/_ci/shared
platform=unix
if [[ ${MSYSTEM:-} == UCRT64 ]]; then
    platform=win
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
    args=(--prefix="$prefix" --enable-shared)
    if [[ $platform == win ]]; then
        args+=(--enable-64bit --exec-prefix="$prefix")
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
    args=(--prefix="$prefix" --exec-prefix="$prefix" --with-tcl="$prefix/lib")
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
cp -R "$work/tklib/modules/tooltip" "$work/tcllib/modules/textutil" "$prefix/lib/"
