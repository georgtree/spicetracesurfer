# Standalone build, stage 1

The application stays a normal Tcl package. The distribution builder installs
a separate copy of the checkout and its dependencies into a private prefix.
It does not modify the developer's Tcl installation or require Git submodules.

The intended release is one platform-specific executable. Its native part
contains Tcl and Tk. Its attached ZIP contains Tcl scripts, themes, images and
**separate shared libraries** for argparse (C), RBC, TclMeasure, TclSimRawReader,
TclCSV and TkTable. Static Tcl and Tk can load these extensions through stubs.

This stage builds the inputs and tests loading them. It does not yet create the
release executable. The test ZIP is disposable and includes development files.
Do not distribute the entire prefix.

## Build from a checkout

Use Bash 5, Git, GNU Make, tar, zip, a C compiler, pkg-config and the platform
development libraries. Use a short path without spaces. Build on the target OS.

- Linux needs zlib, X11 development headers and libraries, Fontconfig and Cairo.
  Install the dependencies for the Tk options you select, including Xft for
  antialiased fonts. The GUI check needs a display or Xvfb.
- On Windows use the MSYS2 UCRT64 shell, MSYS build utilities and the UCRT64
  compiler, zlib, pkgconf and Cairo packages. Keep UCRT64 bin on PATH for
  dependent DLLs. Do not mix MSYS and UCRT64 builds of the native packages.

No prior SpiceTraceSurfer configure step is needed.

```sh
bash distribution/stage.sh stage --jobs 6
bash distribution/check.sh
```

On headless Linux run `xvfb-run -a bash distribution/check.sh`.
`TK_CONFIGURE_FLAGS` accepts extra whitespace-separated Tk configure arguments.
For example `TK_CONFIGURE_FLAGS=--disable-bidi` disables optional bidi support.

After configuring the normal package, equivalent targets are available.
Regenerate the Makefile with `./config.status` after updating Makefile.in.

```sh
make standalone-stage STAGE_FLAGS="--jobs 6"
make standalone-check
make test-standalone-fetch
```

The direct driver works relative to the current directory. Make defaults to
the configured build directory. Use `--work DIR` with the driver, pass that
directory to `bash distribution/check.sh DIR`, or use `STAGE_DIR=DIR` with Make.
The normal `make`, `make install`, `make test` and `make dist` remain independent.

## Select revisions

Each row in `dependencies.txt` contains a name, HTTPS Git URL and revision.
Use a fully qualified branch, tag or full 40-character commit ID. The application
itself comes from the current checkout, including local changes.

| Source                        | Default selection                           |
|-------------------------------|---------------------------------------------|
| Tcl and Tk                    | Matching `core-9-1-0` release tags          |
| georgtree/TkTable             | Current `refs/heads/master`                 |
| Other georgtree dependencies  | Current `refs/heads/main`                   |
| TclCSV, Tcllib and Tklib      | Pinned commits                              |

Each online build refreshes moving refs before compiling. A missing branch
fails the build. The builder never silently substitutes a different branch or
a previously cached head. Changes to a moving branch can execute upstream
build code. Use reviewed commit IDs for releases.

Use `--ref` repeatedly to override individual rows without editing the manifest.

```sh
bash distribution/stage.sh fetch --ref TkTable=refs/heads/master \
    --ref argparse=f93cd960127e94ea0bf3f1173d490a7b296aa67b
cp _build/standalone/sources.lock release.lock
bash distribution/stage.sh stage --manifest release.lock --offline
```

`fetch` only resolves dependencies and populates the cache. A successful
resolution atomically replaces `sources.lock`. Save a copy outside the work
directory before refreshing. A lock is itself a manifest. Omit `--offline`
to fetch missing pinned commits on another machine. Offline mode rejects
moving refs and missing commits. Keep the application revision, build options
and toolchain version alongside the lock. It pins only the dependency sources.

## Build outputs and checks

The default work directory is `_build/standalone`.

| Path                      | Contents                                             |
|---------------------------|------------------------------------------------------|
| `cache/`                  | Private bare Git repositories with retained commits  |
| `sources.lock`            | Latest successful source resolution                  |
| `build/sources.lock`      | Dependency revisions used for this build             |
| `build/logs/`             | Configure, build and installation logs per package   |
| `build/prefix/bin/`       | Static Tcl and Tk shells                             |
| `build/prefix/lib/`       | Tcl packages, shared extensions and build libraries  |
| `build/prefix/licenses/`  | License files collected from the source trees        |

Each stage replaces its managed `build/` tree after resolving all sources.
The cache survives. Remove the private work directory to discard all caches.
A `.busy` directory protects concurrent builds. Remove a stale one only after
confirming the previous builder has stopped.

`verify.tcl` runs under the staged tclsh without a display. It checks all six
native library files and indexes and loads the application model, including
C argparse and its help dependency `textutil::adjust`. `check.tcl` runs under
the staged wish, mounts a temporary ZIP and starts a session. It checks the
initial plot and verifies the six native load paths point into the ZIP.
`test-fetch.sh` exercises branch updates, tags, override precedence, failure
handling and offline rebuilds against a disposable local Git repository.

Tcl can extract an extension to temporary storage when loading it from ZIPFS.
The OS loader still needs access to its dependent libraries. This stage uses
the build host's system libraries, including Cairo. Bundling those dependencies,
optional Windows TWAPI integration, release packaging and testing on a clean
machine remain separate work.

Run `bash distribution/test-library.sh` to check flat and platform-specific
library layouts. The stage records each shared library relative to the directory
containing its package index. For example, TclCSV on UCRT64 installs its DLL
under `win32-x86_64/`. Preserve this directory in the ZIP.
