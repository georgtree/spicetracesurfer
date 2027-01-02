# SpiceTraceSurfer

[![Tests](https://github.com/georgtree/SpiceTraceSurfer/actions/workflows/tests.yml/badge.svg)](https://github.com/georgtree/SpiceTraceSurfer/actions/workflows/tests.yml)

SpiceTraceSurfer is a Tcl/Tk waveform viewer for SPICE simulation results and CSV data. Explore a signal interactively,
measure it with cursors, then record the operations as a Tcl script for the next simulation. The console and the
graphical interface operate on the same sources, plots and measurements.

- [Downloads](https://github.com/georgtree/SpiceTraceSurfer/releases/tag/latest)
- [User manual](https://georgtree.github.io/spicetracesurfer/)
- [Developer manual](https://georgtree.github.io/spicetracesurfer/developer/html/)
- [Source](https://github.com/georgtree/SpiceTraceSurfer)
- [Issues](https://github.com/georgtree/SpiceTraceSurfer/issues)

## Features

* Browse, group, sort and filter real and complex traces from multiple RAW or CSV files.
* Arrange Cartesian tracks, polar plots and Smith charts in docked or floating panes.
* Zoom, pan, autoscale individual axes and inspect the closest point with crosshairs.
* Place vertical and horizontal cursors, compare directed pairs and inspect every crossing of a sweep.
* Calculate derived traces and add scripted measurements and movement callbacks.
* Edit several Tcl scripts, evaluate them in either context and record actions for replay.
* Save linked `.sts` sessions or self-contained snapshots with embedded RAW and CSV files. Both preserve layouts, calculated traces, measurements and navigation history.
* Save global preferences, override individual plot settings and inspect the activity log.
* Export snapshots and vector graphics in PNG, SVG, PDF and PostScript formats.

## Choose a distribution

The rolling release provides Linux and Windows UCRT64 archives and SHA256SUMS.txt. Download the archive for your
operating system. Verify it from the download directory with `sha256sum -c SHA256SUMS.txt --ignore-missing` where
sha256sum is available.

| Feature                       | Standalone executable                        | Tcl package                              |
|-------------------------------|----------------------------------------------|------------------------------------------|
| Best for                      | Running the viewer directly                  | Tcl scripting, embedding and development |
| Archive name                  | Contains `-standalone-`                      | Ordinary installation archive            |
| Tcl/Tk and extensions         | Bundled                                      | Install separately                       |
| Start                         | Run SpiceTraceSurfer or SpiceTraceSurfer.exe | Load the package and call launchGui      |
| Console, editor and recording | Included                                     | Included when the GUI starts             |
| Preferences                   | External user file                           | Same external user file                  |

Extract the standalone archive and run the executable. On Linux, preserve its execute permission and run
`./SpiceTraceSurfer` from a graphical session. The executable contains Tcl/Tk and an attached ZIP of scripts, themes and
native extensions. The OS loader still needs the platform libraries used by those extensions.

Use `--portable` to store settings beside the executable, `--config-dir directory` to specify a location or
`--no-config` to ignore saved settings. Choose at most one. Run `prefs path` in the console to see the current
location. In File → Preferences, choose File → Save as defaults to keep changes for the next session.

## First waveform

1. Open a RAW file from File and select the simulator dialect when prompted.
2. Expand its source, plot and type in the Inspector. Drag a trace into Plot 1.
3. Right-click the waveform and use the Cursors menu to attach a cursor.
4. Show Cursor measurements from View. Move the cursor by dragging its line or label.
5. Try `cursor list {Plot 1}` in the console. Use `session commands` to discover other groups.

With a checkout, run this equivalent example from the repository root in a fresh application console. Replace the X
value with a time inside your own sweep.

```tcl
set source [data open test/tran.raw]
set p {Plot 1}
set wave [waveform add $p [list $source plot0 v(vdd)]]
set c [cursor add $p -waveform $wave -x 1e-9]
panel show {Cursor measurements}
puts [cursor values $p $c]
```

Choose Record → Start → Mutation or Interface. Use Record → Open in Script Editor to follow the replay script
as you work. Start appends after Stop. Use Record → Clear to discard earlier commands.
Stop and save the recording, then source it in a fresh session with
the same input files. Inspect recordings before running them, as they contain executable Tcl commands.

## Using the Tcl package

Use Tcl/Tk 9.1 as in the release builds. Install the ordinary archive under a Tcl installation prefix or add its
extracted lib directory to Tcl's auto_path. Alternatively set TCLLIBPATH to a Tcl list of package directories before
startup.

```tcl
lappend auto_path [file normalize ./lib]
package require spicetracesurfer
::spicetracesurfer::launchGui
```

Run this from an interactive Tcl shell. In a plain tclsh script, enter the event loop after launch. The package can also
be loaded without starting Tk to work with data sources and calculations. The GUI accepts `-configdir directory` or
`-noconfig` at launch.

Right-click a plot and open **Properties** to inspect a nearby curve or cursor without changing the selection.
The same targets are available to scripts through `plot pick`. Use an RBC build with `element hits`
([rbc-tk9 f48614b](https://github.com/georgtree/rbc-tk9/commit/f48614b5239e159822fd34ba9a97500ee90d92eb) or later).

The GUI requires [ttkmenu](https://github.com/georgtree/ttkmenu) 0.3 or later for styled labels and
menu activity notifications. Update ttkmenu before launching this version of SpiceTraceSurfer.

Plan 9 square pane grips need [splitlayout 259971e](https://github.com/georgtree/splitlayout/commit/259971e1517f40e0c36bb9ebb35698b7cb58d3c8)
or later. Earlier builds retain full-header dragging.

The model requires argparse, RBC vectors, TclSimRawReader, TclCSV and TclMeasure. The GUI also uses Tk, RBC
Graphtoolbar, splitlayout, TkTable, ttkmenu, tooltip from Tklib and Tcllib logger. Include Tcllib textutil for command
help. The [dependency manifest](https://github.com/georgtree/SpiceTraceSurfer/blob/main/distribution/dependencies.txt)
lists the repositories and revisions used by the standalone builder.

## Build and install the package

From a checkout, run the following in a Unix shell or Windows MSYS2 UCRT64. Adjust the installation prefix and the
directories containing tclConfig.sh and tkConfig.sh for your Tcl/Tk installation.

```sh
./configure --prefix="$HOME/.local" --exec-prefix="$HOME/.local" \
    --with-tcl=/path/to/tcl/lib --with-tk=/path/to/tk/lib
make
make test
make install
```

GUI tests need a display. On headless Linux use `xvfb-run -a make test`. Use `make dist` to create the installation
tarball in dist/ or `make dist-zip` for the same payload in ZIP format. Both include the prebuilt manuals. Set both
prefixes to the same directory for these targets. Otherwise the Tcl build configuration can place executable files
outside the archive prefix.

## Build the standalone executable

Build on the target operating system. Use Bash 5, GNU Make, Git, tar, zip, binutils, pkg-config, a C compiler and
platform development libraries. Provide the static Cairo and Pixman libraries and their dependencies first. Linux
needs position-independent archives. Windows builds use UCRT64. Use a short checkout path without spaces.

After configuring the package, run the following.

```sh
make standalone STAGE_FLAGS="--jobs 6"
make standalone-image-check
```

The builder creates a private prefix under _build/standalone and places the executable in dist/. The developer manual
covers source pinning and offline builds.

| Make target            | Purpose                                                    |
|------------------------|------------------------------------------------------------|
| standalone-fetch       | Resolve and cache dependency revisions                     |
| standalone-stage       | Build dependencies and the application in a private prefix |
| standalone-check       | Test the staged application and ZIP loading                |
| standalone-image       | Assemble an executable from an existing stage              |
| standalone-audit       | Inspect shared-library imports in the image                |
| standalone-image-check | Run the isolated GUI self-test                             |
| build-clean            | Remove the build tree, including the source cache          |

## GitHub Actions

[Tests](https://github.com/georgtree/SpiceTraceSurfer/actions/workflows/tests.yml) runs on every push using rolling
dependency packages on Ubuntu and Windows UCRT64. Linux GUI tests run under Xvfb. A separate job builds both manuals,
checks API coverage and verifies the installed documentation. Failed library jobs retain diagnostic logs.

To publish, open [Build packages](https://github.com/georgtree/SpiceTraceSurfer/actions/workflows/build.yml) and choose
Run workflow on the revision to release. Both platforms build from the same locked source revisions. After the tests and
audits pass, the release job updates the rolling latest release with four archives and SHA256SUMS.txt. The rolling tag
can move. Keep the archive and checksum for reproducible use.

## Documentation

Prebuilt HTML and section n manual pages ship with the ordinary package. Open docs/index.html for the user manual and
docs/developer/html/index.html for the developer manual in a checkout. Both sets of man pages are in `docs/man/`. Use
`man n spicetracesurfer` or `man n spicetracesurfer-dev` after installation.

To regenerate, install the [Sphinx-capable Ruff fork](https://github.com/georgtree/ruff) and Tcllib (textutil,
htmlparse, uri::urn) for the configured Tcl interpreter. Install the Python dependencies in the same environment as
DOC_PYTHON.

```sh
python -m pip install sphinx sphinx-rtd-theme
make doc
make doc-check
```

Use `make doc-user` or `make doc-dev` for one audience. Use `make doc-html` or `make doc-nroff` for one output
format. The nroff build only needs Tcl dependencies. An SVG-capable ditaa is optional for the architecture diagram.

## Credits and licence

SpiceTraceSurfer is distributed under the [GNU GPL version
3](https://github.com/georgtree/SpiceTraceSurfer/blob/main/LICENSE.txt). The interface uses
[RBC](https://github.com/georgtree/rbc-tk9), [splitlayout](https://github.com/georgtree/splitlayout) and
[TkCon](https://github.com/georgtree/TkCon). The editor incorporates the [hl_tcl](https://github.com/aplsimple/hl_tcl)
lexer and draws on editing and search behaviour from [apave](https://github.com/aplsimple/pave). See the bundled
notices for third-party licences and theme credits.
