#!/usr/bin/env bash
set -euo pipefail
root=$PWD
stage=$root/_build/standalone/build
out=$root/_ci/packages
export PKG_CONFIG_PATH="$root/_ci/cairo-static/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
bash distribution/stage.sh stage --manifest sources.lock --offline --jobs 3
cmp sources.lock "$stage/sources.lock"
cp -R _ci/notices "$stage/prefix/licenses/cairo"
bash distribution/image.sh build
bash distribution/image.sh audit
bash distribution/image.sh test-audit

target=dist
ext=tar.gz
tool=linux-gcc
app=SpiceTraceSurfer
display=(xvfb-run -a -s '-screen 0 1920x1080x24 -dpi 96')
if [[ ${MSYSTEM:-} == UCRT64 ]]; then
    target=dist-zip
    ext=zip
    tool=windows-ucrt64
    app+=.exe
    display=()
fi
"${display[@]}" bash distribution/image.sh check
"${display[@]}" bash distribution/test-image.sh

# Keep the executable bit inside the tarball across Actions artifact transfers.
mkdir -p "$out" _ci/installed
make -C "$stage/spicetracesurfer" "$target" DIST_ROOT="$root/_ci/dist"
archives=(_ci/dist/spicetracesurfer*."$ext")
[[ ${#archives[@]} == 1 ]]
name=$(basename "${archives[0]}" ".$ext")
cp "${archives[0]}" "$out/$name-$tool.$ext"
if [[ $ext == zip ]]; then
    unzip -q "${archives[0]}" -d _ci/installed
    (cd dist && zip -q "$out/$name-standalone-$tool.zip" "$app")
else
    tar -xzf "${archives[0]}" -C _ci/installed
    tar -czf "$out/$name-standalone-$tool.tar.gz" -C dist "$app"
fi
bash .github/scripts/test.sh build
