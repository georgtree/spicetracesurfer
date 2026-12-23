# Standalone build

The application stays a normal Tcl package. The distribution builder installs
a separate copy of the checkout and its dependencies into a private prefix.
It does not modify the developer's Tcl installation or require Git submodules.

The image builder produces one platform-specific executable. Its native part
contains Tcl and Tk. Its attached ZIP contains Tcl scripts, themes, images and
**separate shared libraries** for argparse (C), RBC, TclMeasure, TclSimRawReader,
TclCSV and TkTable. Static Tcl and Tk can load these extensions through stubs.

Stage 1 compiles and installs into a private prefix. Stage 2 assembles the
executable from this prefix. Users do not need a separate Tcl/Tk installation.
RBC links Cairo statically on both platforms and winpthreads statically on
Windows. The six extensions keep their own shared libraries in the ZIP.

## Build from a checkout

Use Bash 5, Git, GNU Make, tar, zip, a C compiler, pkg-config, GNU binutils
and the platform development libraries. Use a short path without spaces.
Build on the target OS. Install Cairo and its static dependencies beforehand.
The builder neither fetches nor compiles them.

- Linux needs zlib, X11 development headers and libraries, Fontconfig and
  the dependencies of the selected Tk options, including Xft for antialiased
  fonts. Supply PIC archives for Cairo, Pixman and other static dependencies
  linked into the RBC shared object. The GUI check needs a display or Xvfb.
- On Windows use the MSYS2 UCRT64 shell, MSYS build utilities and UCRT64
  compiler, zlib, pkgconf and Cairo. Install matching static archives including
  `libwinpthread.a`, `libstdc++.a` and `libiconv.a`. DLL import libraries
  (`.dll.a`) cannot substitute for static archives.

RBC's `--enable-cairo-static` uses the platform pkg-config module and probes
the shared library link. Windows also uses `--enable-winpthreads-static`.
For a private installation, point pkg-config at the matching metadata before
staging. Check the link flags for your platform.

```sh
export PKG_CONFIG_PATH="/opt/cairo-static/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
pkg-config --static --libs cairo-xlib   # Linux
pkg-config --static --libs cairo-win32  # UCRT64
```

The flags alone cannot confirm PIC or archive availability. If the probe fails,
inspect `_build/standalone/build/rbc-tk9/config.log`. RBC also accepts explicit
`CAIRO_CFLAGS` and `CAIRO_LIBS`. Rebuild the stage when switching from a dynamic
Cairo build. Reassembling an existing stage leaves its RBC binary unchanged.

No prior SpiceTraceSurfer configure step is needed.

```sh
bash distribution/stage.sh stage --jobs 6
bash distribution/image.sh build
bash distribution/image.sh check
```

For the last command on headless Linux use `xvfb-run -a bash distribution/image.sh check`.
`TK_CONFIGURE_FLAGS` accepts extra whitespace-separated Tk configure arguments.
For example `TK_CONFIGURE_FLAGS=--disable-bidi` disables optional bidi support.

After configuring the normal package, equivalent targets are available.
Regenerate the Makefile with `./config.status` after updating Makefile.in.

```sh
make standalone STAGE_FLAGS="--jobs 6"
make standalone-image-check
```

The direct driver works relative to the current directory. Make defaults to
the configured build directory. Use `--work DIR` with the driver, pass that
directory to `bash distribution/check.sh DIR`, or use `STAGE_DIR=DIR` with Make.
The normal `make`, `make install`, `make test` and `make dist` remain independent.

## Assemble an executable

If you have already built the stage, run `make standalone-image` or
`bash distribution/image.sh build`. These commands use the staged copy of
SpiceTraceSurfer. Rerun staging to pick up changes to the application or its
dependencies. Changes to the launcher itself take effect on the next assembly.

| Make target                   | Action                                                    |
|-------------------------------|-----------------------------------------------------------|
| `standalone`                  | Refresh sources, build the stage and assemble the image.  |
| `standalone-stage`            | Refresh sources and build the private installation.       |
| `standalone-check`            | Test the stage with an independent temporary ZIP.         |
| `standalone-image`            | Assemble from the current stage without fetching.         |
| `standalone-audit`            | Inspect the existing executable and embedded libraries.   |
| `test-standalone-audit`       | Test both import formats and dependency policies.         |
| `standalone-image-check`      | Run the existing image in an empty working directory.     |
| `test-standalone-image`       | Exercise nested library paths and failed rebuilds.        |

The output is `dist/SpiceTraceSurfer.exe` on Windows or
`dist/SpiceTraceSurfer` on Linux. Run it directly. Change the output directory
with `DIST_ROOT` in Make or supply both directories to the script.

```sh
bash distribution/image.sh build _build/standalone dist
bash distribution/image.sh check _build/standalone dist
```

Assembly needs no display. The GUI checks need a display and GNU timeout.
They copy just the executable into a temporary directory, start it with
`--self-test` and check the success log. The self-test uses the same startup
path as normal operation, confirms the core script libraries and application
are embedded, checks six native load paths and verifies the initial plot.
The test switch creates `self-test.log` in the working directory and exits.
Use a fresh directory when running this switch manually.

### Dependency audit

Assembly checks the finished temporary image before replacing the previous
executable. The audit reads the executable and every embedded `.dll`, `.so`
and versioned `.so.N`, including nested directories. It extracts one library
at a time to a temporary file. It runs GNU `objdump -p` on Windows and
`readelf -W -d` on Linux. Override the tool path with `OBJDUMP` or `READELF`.
The audit runs without a display and never starts the application.

```sh
make standalone-audit
AUDIT_STRICT=1 make standalone-audit
make test-standalone-audit
make test-standalone-image
```

The last target needs a display and tests failed publication using a damaged
library. To inspect an existing image without a stage, use a local Tcl 9.1
shell with `AUDIT_TCLSH=tclsh9.1 bash distribution/image.sh audit`.

Each line identifies the importing binary and its direct dependencies.
Missing required extensions, failed inspections, empty import lists and
dynamic Cairo, Pixman, winpthreads or Tcl/Tk imports fail the audit.
Windows also rejects MinGW GCC and C++ runtime DLLs and MSYS or Cygwin
runtime imports. Known system dependencies are allowed. Other imports
such as `zlib1.dll` produce a review warning. Set `AUDIT_STRICT=1` during
assembly or reinspection to reject these too. Review the platform lists
in `audit.tcl` before accepting additional dependencies.

The audit does not follow transitive system dependencies, detect runtime
library loading or verify availability on a target machine. Test the image
on a clean installation. Record the versions and include the applicable
notices for preinstalled static libraries separately. The source lock and
license collector cover only the staged source trees.

### Image layout

Tcl's `zipfs lmkimg` replaces the ZIP attached to the static wish template.
The builder first mounts wish and takes `tcl_library/` and `tk_library/`
from that archive. It includes the staged Tcl modules under `tcl9/` and the
indexed packages under `lib/`, retaining platform subdirectories. It omits
static archives, import libraries and build objects. The image also includes
`licenses/` and the stage's own `sources.lock`. Assembly verifies the entries
and their sizes before publishing the new executable.

At startup wish mounts the archive at `//zipfs:/app` and runs `main.tcl`.
The launcher withdraws the root, limits the initial search paths to bundled
packages and calls `::spicetracesurfer::launchGui`. Wish owns the event loop.
No launcher code runs when another program loads the normal Tcl package.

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
The OS loader still needs access to any remaining dynamic dependencies.
Assembly does not bundle external runtime libraries automatically.

Run `bash distribution/test-library.sh` to check flat and platform-specific
library layouts. The stage records each shared library relative to the directory
containing its package index. For example, TclCSV on UCRT64 installs its DLL
under `win32-x86_64/`. Preserve this directory in the ZIP.
