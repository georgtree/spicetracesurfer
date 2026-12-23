"""Offline checks for CI asset selection, caching and release validation."""
import hashlib
import io
import os
from pathlib import Path
import runpy
import tarfile
import tempfile
import unittest
import zipfile

import dependencies

packages = runpy.run_path(str(Path(__file__).with_name('publish-release.py')))['packages']


class Distributions(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(os.chdir, Path.cwd())
        os.chdir(tmp.name)

    def test_select(self):
        def asset(variant):
            return dict(name=f'rbc0.8.5-linux-gcc-tcl9.1.0-{variant}.tar.gz',
                        digest='sha256:' + 'a' * 64, browser_download_url='example')
        assets = [asset('native'), asset('static-cairo')]
        selected = dependencies.select(assets, 'rbc', 'linux-gcc')
        self.assertEqual(selected['name'], assets[1]['name'])
        with self.assertRaises(ValueError):
            dependencies.select(assets[:1], 'rbc', 'linux-gcc')

    def test_replace_cache(self):
        source = Path('rbc0.8.5.zip').resolve()
        with zipfile.ZipFile(source, 'w') as z:
            z.writestr('lib/rbc0.8.5/pkgIndex.tcl', 'current')
            z.writestr('lib/argparse0.70/pkgIndex.tcl', 'other')
        asset = dict(name=source.name, url=source.as_uri(),
                     sha256=hashlib.sha256(source.read_bytes()).hexdigest())
        cache = Path('_ci/downloads') / source.name
        cache.parent.mkdir(parents=True)
        cache.write_bytes(b'previous')
        dependencies.install('rbc', asset)
        lib = Path('_ci/rolling/lib')
        self.assertEqual((lib / 'rbc0.8.5/pkgIndex.tcl').read_text(), 'current')
        self.assertFalse((lib / 'argparse0.70').exists())
        with self.assertRaises(ValueError):
            dependencies.install('rbc', dict(asset, sha256='0' * 64))

    def test_matrix(self):
        index = 'lib/spicetracesurfer0.1/pkgIndex.tcl'

        def image(lock):
            content = io.BytesIO()
            with zipfile.ZipFile(content, 'w') as z:
                z.writestr('sources.lock', lock)
                z.writestr('main.tcl', 'main')
                z.writestr(index, 'package')
            return content.getvalue()

        for kind, name, data in [('', './' + index, b'package'),
                                 ('-standalone', 'SpiceTraceSurfer', image('revision'))]:
            with tarfile.open(f'spicetracesurfer0.1{kind}-linux-gcc.tar.gz', 'w:gz') as t:
                item = tarfile.TarInfo(name)
                item.mode = 0o755
                item.size = len(data)
                t.addfile(item, io.BytesIO(data))
        with zipfile.ZipFile('spicetracesurfer0.1-windows-ucrt64.zip', 'w') as z:
            z.writestr(index, 'package')
        with self.assertRaises(ValueError):
            packages(Path.cwd())
        for lock in ('different', 'revision'):
            with zipfile.ZipFile('spicetracesurfer0.1-standalone-windows-ucrt64.zip', 'w') as z:
                z.writestr('SpiceTraceSurfer.exe', image(lock))
            if lock == 'different':
                with self.assertRaisesRegex(ValueError, 'source locks'):
                    packages(Path.cwd())
            else:
                self.assertEqual(packages(Path.cwd())[1], '0.1')


if __name__ == '__main__':
    unittest.main()
