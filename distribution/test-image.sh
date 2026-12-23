#!/usr/bin/env bash
# Exercise a disposable copy of the stage. Never edit the original libraries.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=$(cd "${1:-_build/standalone}/build" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
build=$tmp/build
out="$tmp/output directory"
mkdir "$build"
cp -R "$src/prefix" "$src/sources.lock" "$src/.standalone-build" "$build/"
for file in "$src"/*/stage-library.txt; do
    dir=$(basename "$(dirname "$file")")
    mkdir "$build/$dir"
    cp "$file" "$build/$dir/"
done
case $(uname -s) in
    Linux) shell=tclsh9.1; app=SpiceTraceSurfer ;;
    *) shell=tclsh91s.exe; app=SpiceTraceSurfer.exe ;;
esac
unset TCLLIBPATH TCL_LIBRARY TK_LIBRARY TCL_PACKAGE_PATH
# Exercise a real platform subdirectory even on systems with a flat install.
metadata=$build/tcl-csv/stage-library.txt
read -r package version library < "$metadata"
dir=$build/prefix/lib/$package$version
if [[ $library != */* ]]; then
    platform=$("$build/prefix/bin/$shell" <<'TCL' | tr -d '\r'
package require platform
puts [platform::identify]
TCL
)
    [[ -n $platform ]]
    mkdir -p "$dir/$platform"
    mv "$dir/$library" "$dir/$platform/"
    library=$platform/$library
    echo "$package $version $library" > "$metadata"
fi
bash "$here/image.sh" build "$tmp" "$out"
bash "$here/image.sh" check "$tmp" "$out"
cp "$out/$app" "$tmp/previous"
bash "$here/image.sh" audit "$tmp" "$out"
# Every native member is checked, including files outside the six known packages.
bad=$build/prefix/lib/tooltip/broken.so
if [[ $app == *.exe ]]; then
    bad=$build/prefix/lib/tooltip/broken.dll
fi
echo invalid > "$bad"
if bash "$here/image.sh" build "$tmp" "$out" > "$tmp/audit.log" 2>&1; then
    echo "Image build accepted an unreadable native library" >&2
    exit 1
fi
grep -Fq "Cannot inspect lib/tooltip/${bad##*/}" "$tmp/audit.log"
cmp "$out/$app" "$tmp/previous"
rm "$bad"
rm "$dir/$library"
if bash "$here/image.sh" build "$tmp" "$out" > "$tmp/failure.log" 2>&1; then
    echo "Image build accepted a missing native library" >&2
    exit 1
fi
grep -Fq 'Missing staged library' "$tmp/failure.log"
cmp "$out/$app" "$tmp/previous"
echo "Image regression tests passed"
