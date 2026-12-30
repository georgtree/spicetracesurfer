# Sourced by stage.sh after all revisions have been resolved.
case $(uname -s) in
    Linux) platform=unix ;;
    MINGW*|MSYS*)
        [[ ${MSYSTEM:-} == UCRT64 ]] || die "use the MSYS2 UCRT64 shell"
        platform=win ;;
    *) die "supported builders are Linux and MSYS2 UCRT64" ;;
esac
[[ $work != *[[:space:]]* ]] || die "use a work path without spaces for TEA"
unset TCLLIBPATH TCL_LIBRARY TK_LIBRARY TCL_PACKAGE_PATH DESTDIR MAKEFLAGS MFLAGS
build=$work/build
prefix=$build/prefix
if [[ -e $build || -L $build ]]; then
    [[ ! -L $build && -f $build/.standalone-build ]] || die "unmanaged directory $build"
    rm -rf -- "$build"
fi
mkdir "$build"
touch "$build/.standalone-build"
mkdir -p "$prefix/licenses" "$build/logs"
cp "$work/sources.lock" "$build/"
export PATH="$prefix/bin:$PATH"
makecmd=(make -j"$jobs")
tclconfig=$prefix/lib
tkconfig=$prefix/lib
if [[ $platform == win ]]; then
    # TEA recognises the static tclsh91s and wish91s names in build trees.
    tclconfig=$build/tcl/win
    tkconfig=$build/tk/win
fi
for name in "${names[@]}"; do
    mkdir "$build/$name"
    git -C "$cache/$name.git" archive "${revisions[$name]}" | tar -xf - -C "$build/$name"
    case $name in
        tcl|tk) echo "git-${revisions[$name]}" > "$build/$name/manifest.uuid" ;;
    esac
    for license in LICENSE LICENSE.txt license.terms license.txt; do
        if [[ -f $build/$name/$license ]]; then
            cp "$build/$name/$license" "$prefix/licenses/$name.txt"
            break
        fi
    done
    [[ -s $prefix/licenses/$name.txt ]] || die "missing license for $name"
done
cp "$root/LICENSE.txt" "$prefix/licenses/spicetracesurfer.txt"

# The core build and all TEA recipes share one explicit installation prefix.
build_core() {
    local name=$1
    local args=(--prefix="$prefix" --disable-shared)
    local targets=(install-binaries install-libraries)
    cd "$build/$name/$platform"
    if [[ $platform == win ]]; then
        args+=(--enable-64bit --exec-prefix="$prefix")
    fi
    if [[ $name == tcl || $platform == unix ]]; then
        targets+=(install-headers)
    fi
    if [[ $name == tk ]]; then
        args+=(--with-tcl="$tclconfig")
        local tkflags
        read -ra tkflags <<< "${TK_CONFIGURE_FLAGS:-}"
        args+=("${tkflags[@]}")
    fi
    bash ./configure "${args[@]}"
    "${makecmd[@]}" binaries libraries
    make "${targets[@]}"
    grep -q "^${name^^}_SHARED_BUILD=0" "$prefix/lib/${name}Config.sh" ||
        die "expected static $name"
}

build_package() {
    local name=$1
    local args=(--prefix="$prefix" --with-tcl="$tclconfig")
    local config=./configure
    if [[ $platform == win ]]; then
        args+=(--enable-64bit --exec-prefix="$prefix")
    fi
    cd "$build/$name"
    case $name in
        spicetracesurfer) config=$root/configure ;;
        argparse) args+=(--disable-tcl-only) ;;
        rbc-tk9)
            args+=(--enable-cairo-static)
            if [[ $platform == win ]]; then
                args+=(--enable-winpthreads-static)
            fi
            ;;
        tclmeasure|tclsimrawreader) args+=(--with-rbc="$prefix") ;;
    esac
    case $name in
        TkTable|rbc-tk9|ttkmenu|splitlayout|spicetracesurfer) args+=(--with-tk="$tkconfig") ;;
    esac
    case $name in
        ttkmenu|splitlayout|spicetracesurfer)
            bash "$config" "${args[@]}"
            make install-libraries
            return ;;
    esac
    bash "$config" "${args[@]}" --enable-shared
    "${makecmd[@]}" binaries libraries
    make install-binaries
    if [[ $name != argparse ]]; then
        make install-libraries
    fi
    make -s -f Makefile -f "$here/stage-library.mk" stage-library
}

run_build() {
    local log=$build/logs/$2.log
    echo "Building $2"
    # A subshell keeps directory and compiler flag changes local to each recipe.
    trap 'tail -n 20 "$log" >&2; echo "See $log" >&2' ERR
    ("$1" "$2") >"$log" 2>&1
    trap - ERR
}

run_build build_core tcl
run_build build_core tk
for name in argparse rbc-tk9 tclmeasure tclsimrawreader tcl-csv TkTable ttkmenu splitlayout; do
    run_build build_package "$name"
done
mkdir "$prefix/lib/tooltip" "$build/spicetracesurfer"
cp "$build"/tklib/modules/tooltip/*.tcl "$prefix/lib/tooltip/"
mkdir "$prefix/lib/textutil"
mkdir "$prefix/lib/log"
cp "$build"/tcllib/modules/log/*.tcl "$prefix/lib/log/"
cp "$build"/tcllib/modules/textutil/*.tcl "$prefix/lib/textutil/"
run_build build_package spicetracesurfer
# Remove the toolbar's private Tcl fallback so a broken native install fails visibly.
rm -f "$prefix"/lib/rbc[0-9]*/argparse.tcl
shell=$prefix/bin/tclsh9.1
if [[ $platform == win ]]; then
    shell=$prefix/bin/tclsh91s.exe
fi
(cd "$build" && "$shell" "$here/verify.tcl")
echo "Staged $prefix"
