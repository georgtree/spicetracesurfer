#!/usr/bin/env bash
# Exercise moving branches and locked builds against a disposable local remote.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
export GIT_CONFIG_GLOBAL=$tmp/gitconfig GIT_CONFIG_NOSYSTEM=1
git init -q -b master source
git config --global url."file://$tmp/source".insteadOf https://example.invalid/sample
commit() {
    git -C source -c user.name=Test -c user.email=test@example.invalid commit --allow-empty -qm "$1"
    git -C source rev-parse HEAD
}
fetch() {
    bash "$here/stage.sh" fetch --work work "$@" > output.log
}
reject() {
    if fetch "$@" 2> error.log; then
        echo "unexpected success: $*" >&2
        exit 1
    fi
    cmp saved.lock work/sources.lock
}
first=$(commit first)
git -C source tag stable
echo 'sample https://example.invalid/sample refs/heads/master' > manifest
fetch --manifest manifest
grep -q "$first$" work/sources.lock
cp work/sources.lock first.lock
second=$(commit second)
fetch --manifest manifest
grep -q "$second$" work/sources.lock
fetch --manifest manifest --ref sample=refs/tags/stable
cmp first.lock work/sources.lock
fetch --manifest manifest --ref "sample=$second"
grep -q "$second$" work/sources.lock
mv source unavailable
fetch --manifest first.lock --offline
cmp first.lock work/sources.lock
cp work/sources.lock saved.lock
reject --manifest manifest --offline
reject --manifest manifest --ref missing=refs/heads/main
reject --manifest manifest --ref sample=refs/heads/missing
reject --manifest manifest --ref sample=0000000000000000000000000000000000000000 --offline
cat manifest manifest > duplicate
reject --manifest duplicate
echo "Source resolution tests passed"
