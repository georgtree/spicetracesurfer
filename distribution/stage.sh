#!/usr/bin/env bash
# Resolve the whole dependency set before replacing any staged files.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
manifest=$here/dependencies.txt
work=$PWD/_build/standalone
jobs=2
offline=no
action=stage
declare -A overrides=()
die() {
    echo "standalone: $*" >&2
    exit 1
}
usage() {
    cat <<'HELP'
Usage: bash distribution/stage.sh [fetch|stage] [options]
  fetch                  Resolve sources into the Git cache and write sources.lock
  stage                  Fetch, build and install into a private prefix (default)
  --manifest FILE        Use another manifest, including a previous sources.lock
  --ref NAME=REV         Override one revision (repeatable)
  --offline              Require cached full commits and never fetch
  --work DIR             Private build directory (default _build/standalone)
  --jobs N               Parallel make jobs per package (default 2)
HELP
}
while (($#)); do
    case $1 in
        fetch|stage) action=$1 ;;
        --offline) offline=yes ;;
        --help|-h) usage; exit 0 ;;
        --manifest|--work|--jobs|--ref)
            (($# >= 2)) || die "missing value for $1"
            case $1 in
                --manifest) manifest=$2 ;;
                --work) work=$2 ;;
                --jobs) jobs=$2 ;;
                --ref)
                    [[ $2 =~ ^([a-zA-Z0-9_-]+)=(.+)$ ]] || die "expected NAME=REV"
                    overrides[${BASH_REMATCH[1]}]=${BASH_REMATCH[2]}
                    ;;
            esac
            shift ;;
        *) die "unknown argument $1" ;;
    esac
    shift
done
[[ $jobs =~ ^[1-9][0-9]*$ ]] || die "invalid job count"
[[ -f $manifest ]] || die "missing manifest $manifest"
[[ -n $work ]] || die "empty work directory"
mkdir -p "$work"
work=$(cd "$work" && pwd)
[[ $work != / && $work != "$root" ]] || die "use a private work directory"
mkdir "$work/.busy" 2>/dev/null || die "check concurrent build or stale $work/.busy"
trap 'rm -f "$work/.busy/lock"; rmdir "$work/.busy"' EXIT
cache=$work/cache
mkdir -p "$cache"
lock=$work/.busy/lock
declare -A urls=() revisions=()
names=()
while IFS=$' \t\r' read -r name url ref extra || [[ -n $name ]]; do
    case $name in
        ''|\#*) continue ;;
    esac
    [[ $name =~ ^[a-zA-Z0-9_-]+$ && $url == https://* && -n $ref && -z $extra ]] ||
        die "invalid manifest entry '$name'"
    [[ ! -v urls[$name] ]] || die "duplicate dependency $name"
    names+=("$name")
    urls[$name]=$url
    ref=${overrides[$name]:-$ref}
    unset 'overrides[$name]'
    if [[ ! $ref =~ ^[0-9a-f]{40}$ ]]; then
        [[ $offline == no ]] || die "--offline needs a full commit for $name"
        [[ $ref == refs/heads/* || $ref == refs/tags/* ]] &&
            git check-ref-format "$ref" || die "invalid revision for $name"
    fi
    revisions[$name]=$ref
done < "$manifest"
((${#names[@]})) || die "empty manifest"
((${#overrides[@]} == 0)) || die "unknown dependency: ${!overrides[*]}"
if [[ $action == stage ]]; then
    required=(tcl tk argparse rbc-tk9 tclmeasure tclsimrawreader tcl-csv TkTable ttkmenu splitlayout tklib tcllib)
    for name in "${required[@]}"; do
        [[ -v urls[$name] ]] || die "missing dependency $name"
    done
    ((${#names[@]} == ${#required[@]})) || die "manifest contains a dependency without a build recipe"
fi

for name in "${names[@]}"; do
    repo=$cache/$name.git
    ref=${revisions[$name]}
    url=${urls[$name]}
    if [[ ! -d $repo ]]; then
        [[ $offline == no ]] || die "missing cache for $name"
        git init --quiet --bare "$repo"
    fi
    if [[ $ref == refs/* ]] || ! git -C "$repo" cat-file -e "$ref^{commit}" 2>/dev/null; then
        [[ $offline == no ]] || die "missing cached commit for $name"
        git -C "$repo" fetch --quiet --depth=1 --no-tags "$url" "$ref"
        ref=FETCH_HEAD
    fi
    sha=$(git -C "$repo" rev-parse --verify "$ref^{commit}")
    git -C "$repo" update-ref "refs/staged/$sha" "$sha"
    echo "$name $url $sha" >> "$lock"
    echo "$name ${revisions[$name]} -> $sha"
    revisions[$name]=$sha
done
mv "$lock" "$work/sources.lock"
[[ $action == stage ]] || exit 0
source "$here/build.sh"
