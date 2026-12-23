"""Select one dependency snapshot per run. Only push tests use release assets."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request

ROLLING = {'argparse': 'argparse', 'rbc-tk9': 'rbc', 'tclmeasure': 'tclmeasure',
           'tclsimrawreader': 'tclsimrawreader', 'splitlayout': 'splitlayout'}
TOOLS = {'linux-gcc': '.tar.gz', 'windows-ucrt64': '.zip'}


def select(assets, package, tool):
    variant = '-tcl9.1.0-static-cairo' if package == 'rbc' else ''
    suffix = '-' + tool + variant + TOOLS[tool]
    pattern = re.compile(package + r'[0-9]+(?:\.[0-9]+)+' + re.escape(suffix))
    matches = [a for a in assets if pattern.fullmatch(a['name'])]
    if len(matches) != 1:
        raise ValueError(f'Expected one {package}*{suffix}, found {len(matches)}')
    asset, = matches
    digest = asset.get('digest') or ''
    if not re.fullmatch('sha256:[0-9a-f]{64}', digest):
        raise ValueError(f'Missing SHA-256 for {asset["name"]}')
    return dict(name=asset['name'], url=asset['browser_download_url'], sha256=digest[7:])


def resolve(mode):
    matrix = {tool: {} for tool in TOOLS}
    rows = []
    for line in Path('distribution/dependencies.txt').read_text().splitlines():
        if not line.strip() or line.lstrip().startswith('#'):
            continue
        name, url, ref = line.split()
        if mode == 'tests' and name in ROLLING:
            repo = url.removeprefix('https://github.com/')
            release = json.loads(subprocess.check_output(
                ['gh', 'api', f'repos/{repo}/releases/tags/latest']))
            for tool, packages in matrix.items():
                packages[ROLLING[name]] = select(release['assets'], ROLLING[name], tool)
            continue
        if not re.fullmatch('[a-f0-9]{40}', ref):
            # Prefer the peeled commit of annotated Tcl/Tk tags.
            refs = subprocess.check_output(['git', 'ls-remote', '--exit-code', url, ref,
                                            ref + '^{}'], text=True)
            revisions = {r: sha for sha, r in (row.split() for row in refs.splitlines())}
            ref = revisions.get(ref + '^{}', revisions[ref])
        rows.append(f'{name} {url} {ref}\n')
    Path('sources.lock').write_bytes(''.join(rows).encode())
    if mode == 'tests':
        with open(os.environ['GITHUB_OUTPUT'], 'a', encoding='utf-8') as output:
            for tool, packages in matrix.items():
                if set(packages) != set(ROLLING.values()):
                    raise ValueError('Incomplete set of rolling dependencies')
                data = json.dumps(packages, separators=(',', ':'))
                print(f'{tool}={data}', file=output)
                print(f'{tool}-key={hashlib.sha256(data.encode()).hexdigest()}', file=output)


def install(package, asset):
    archive = Path('_ci/downloads', asset['name'])
    archive.parent.mkdir(parents=True, exist_ok=True)
    if not archive.exists() or hashlib.sha256(archive.read_bytes()).hexdigest() != asset['sha256']:
        with urllib.request.urlopen(asset['url'], timeout=120) as response:
            archive.write_bytes(response.read())
    if hashlib.sha256(archive.read_bytes()).hexdigest() != asset['sha256']:
        raise ValueError(f'Unexpected digest for {archive}')
    # RBC's installation archive may also contain a different argparse build.
    with tempfile.TemporaryDirectory() as tmp:
        if archive.suffix == '.zip':
            shutil.unpack_archive(archive, tmp)
        else:
            shutil.unpack_archive(archive, tmp, filter='data')
        source, = (Path(tmp) / 'lib').glob(package + '[0-9]*')
        destination = Path('_ci/rolling/lib') / source.name
        shutil.copytree(source, destination)
        if package == 'rbc':
            (destination / 'argparse.tcl').unlink(missing_ok=True)
        print(f'Installed {archive.name}')


if __name__ == '__main__':
    if sys.argv[1] == 'install':
        for name, info in json.loads(os.environ['PACKAGES']).items():
            install(name, info)
    elif sys.argv[1] in ('tests', 'build'):
        resolve(sys.argv[1])
    else:
        raise SystemExit('Expected tests, build or install')
