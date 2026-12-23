#!/usr/bin/env python3
"""Publish the tested SpiceTraceSurfer packages and standalone images to the rolling 'latest' release."""
from datetime import datetime, timezone
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile
import zipfile


def run(*args):
    subprocess.run(args, check=True)


def api(path, *args):
    return json.loads(subprocess.check_output(['gh', 'api', path, *args], text=True))


def latest_release(repository):
    # Drafts can have an untagged-* REST tag_name until publication. GraphQL
    # resolves the pending tag as well, allowing a failed publication to resume.
    owner, name = repository.split('/')
    result = api('graphql', '-f', '''query=query($owner:String!, $name:String!) {
        repository(owner:$owner, name:$name) {
            release(tagName:"latest") { databaseId }
        }
    }''', '-f', f'owner={owner}', '-f', f'name={name}')
    release = result['data']['repository']['release']
    return api(f'repos/{repository}/releases/{release["databaseId"]}') if release else None


def packages(directory):
    """Publish only a matching pair of tested distributions for each platform."""
    archives = sorted(p for p in directory.iterdir() if p.name != 'SHA256SUMS.txt')
    version = None
    for path in archives:
        match = re.fullmatch(r'spicetracesurfer([0-9]+(?:\.[0-9]+)+)-linux-gcc\.tar\.gz', path.name)
        if match:
            version = match.group(1)
    if not version:
        raise ValueError('Missing Linux Tcl package')
    expected = {f'spicetracesurfer{version}{kind}-{suffix}'
                for kind in ('', '-standalone')
                for suffix in ('linux-gcc.tar.gz', 'windows-ucrt64.zip')}
    if {p.name for p in archives} != expected or any(
            not p.is_file() or not p.stat().st_size for p in archives):
        raise ValueError(f'Expected four nonempty archives for {version}')
    locks = set()
    for archive in archives:
        standalone = '-standalone-' in archive.name
        entry = f'lib/spicetracesurfer{version}/pkgIndex.tcl'
        if archive.suffix == '.zip':
            with zipfile.ZipFile(archive) as package:
                content = package.read('SpiceTraceSurfer.exe' if standalone else entry)
        else:
            with tarfile.open(archive) as package:
                item = package.getmember('SpiceTraceSurfer' if standalone else './' + entry)
                if standalone and not item.mode & 0o111:
                    raise ValueError('Linux application is missing its executable bit')
                content = package.extractfile(item).read()
        if standalone:
            with zipfile.ZipFile(io.BytesIO(content)) as image:
                locks.add(image.read('sources.lock'))
                image.getinfo('main.tcl')
                image.getinfo(entry)
    if len(locks) != 1 or not next(iter(locks)):
        raise ValueError('Standalone images have different or empty source locks')
    return archives, version


def main():
    repository = os.environ['GITHUB_REPOSITORY']
    sha = os.environ['GITHUB_SHA']
    directory = Path(sys.argv[1]).resolve()
    archives, version = packages(directory)
    release = latest_release(repository)
    if release and release.get('immutable'):
        raise RuntimeError('The latest release is immutable; rolling releases must remain mutable')
    checksums = directory / 'SHA256SUMS.txt'
    checksums.write_text(''.join(
        f'{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n'
        for path in archives), encoding='utf-8')
    server = os.environ.get('GITHUB_SERVER_URL', 'https://github.com')
    run_url = f'{server}/{repository}/actions/runs/{os.environ["GITHUB_RUN_ID"]}'
    notes = (
        f'SpiceTraceSurfer {version} for Linux x86-64 and Windows UCRT64.\n\n'
        'Choose a `-standalone-` archive for the application or the regular package for an existing Tcl/Tk 9.1 installation. The regular package requires its dependencies separately.\n\n'
        f'Commit: [{sha}]({server}/{repository}/commit/{sha})\n\n'
        f'Built by: [Build packages]({run_url})\n\n'
        f'Published: {datetime.now(timezone.utc).isoformat(timespec="seconds")}\n\n'
        'This release and the `latest` tag are replaced on subsequent successful manual builds.\n')
    with tempfile.TemporaryDirectory() as temporary:
        notes_file = Path(temporary) / 'notes.md'
        notes_file.write_text(notes, encoding='utf-8')
        if release is None:
            # Retain the draft ID directly from the creation response.
            release = api(f'repos/{repository}/releases', '--method', 'POST',
                          '-f', 'tag_name=latest', '-f', f'target_commitish={sha}',
                          '-F', 'draft=true', '-f', 'name=Latest rolling build',
                          '-f', f'body={notes}')
        assets = [*archives, checksums]
        run('gh', 'release', 'upload', 'latest', '--repo', repository,
            '--clobber', *(str(path) for path in assets))
        # Only remove old assets after every replacement has uploaded.
        release = api(f'repos/{repository}/releases/{release["id"]}')
        keep = {path.name for path in assets}
        for asset in release['assets']:
            if asset['name'] not in keep:
                run('gh', 'api', '--method', 'DELETE',
                    f'repos/{repository}/releases/assets/{asset["id"]}')
        run('git', 'push', 'origin', f'{sha}:refs/tags/latest', '--force')
        run('gh', 'release', 'edit', 'latest', '--repo', repository,
            '--draft=false', '--prerelease=false', '--latest', '--title', 'Latest rolling build',
            '--notes-file', str(notes_file))
    print(f'Published {server}/{repository}/releases/tag/latest')


if __name__ == '__main__':
    main()
