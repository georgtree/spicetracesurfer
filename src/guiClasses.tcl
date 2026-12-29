namespace eval ::spicetracesurfer::gui {
    variable _ruff_preamble {
        ## GUI architecture

        These notes describe the current implementation for maintainers. The interfaces are still evolving.
        Loading the class definitions does not start Tk. The package entry point `launchGui` loads the GUI
        dependencies and constructs a [Session] around the existing root window.

        During startup `launchGui` withdraws the root before loading GUI dependencies. The session
        activates the selected theme and colours the toplevel before creating its children. Once
        the panels, menus and embedded console exist, the usual preference actions configure them.
        The session then processes pending geometry work and shows the window in its requested state.
        On Windows the first map is transparent. A one-shot bindtag waits for the toplevel's own
        mapping, then schedules a 10 ms timer at idle to let the first paint finish before revealing it.
        The main window uses this workaround only at startup. Preferences, modal forms and embedded
        TkCon and Graphtoolbar dialogs use it each time they open. An unmap cancels any pending
        reveal and prepares a reused dialog for its next map. Destruction releases the private tag
        and cancels either callback stage.

        Create application dialogs while withdrawn and call `WindowReveal prepare $w` before showing
        them. For external widgets without a before-show callback, `WindowReveal watch $parent`
        observes successful toplevel creation on Windows. Only direct dialog children of registered
        console and graph toolbar frames qualify. The last parent removes the execution trace.
        Splitlayout floating panes, menus, tooltips and native file or message dialogs are outside
        this mechanism.

        ### Ownership and identity

        [Session] coordinates the Inspector, Plots panel, Console and Script editor in the outer splitlayout.
        [PlotsPanel] owns a second splitlayout for plot tabs and panes. Keep cross-panel decisions in the
        session. For example, [DataPanel] reports a context request and the session asks the plots panel
        for destinations when it builds the menu.

        The plot, panel and preferences classes accept a dot-prefixed pathname through their class-level
        `unknown` methods. For example, `DataPanel .data -showheadings true` creates the panel and
        returns `.data`. Other unknown subcommands are passed to the next implementation.

        A panel replaces the Tk frame command with its TclOO object command. Use the widget pathname to
        call the object. Moving a pane preserves its content widgets. A graph record's `path` identifies
        the RBC graphtoolbar. The `window` field identifies the [PlotWindow] that wraps it. Each window owns
        one graph, its context menus, track operations, selection and local preferences. It can run without
        a layout. The panel owns shared fonts and follows successful insertions. Resolve pane and tab
        membership from the layout when needed, since either can change independently of the widget.

        File sources are indexed by normalized path. Opening a file again reveals its existing row without
        reloading it. A new source starts with the filename and gains parent directories from right to left
        until the name is available. Opening another file never renames an existing source. Hover over the
        source row to see its full path. Display names are literal strings, including spaces and punctuation.

        #### Rendering state and application metadata

        RBC is the source of truth for current rendering values and graph relationships.
        [PlotWindow] records the application rules and user choices that RBC cannot infer.
        Query RBC when building menus, inspecting an object or applying an edit. Keep any snapshot
        needed for deletion, rollback or transfer local to that operation.

        | Information                         | Owner          | Examples                                          |
        |-------------------------------------|----------------|---------------------------------------------------|
        | Current rendering values            | RBC            | Axis limits, scale, title, pen colour and width   |
        | Current graph relationships         | RBC            | Track margins, waveform axes, vectors and pens    |
        | Application identity and lifetime   | PlotWindow     | Public name, allocation kind, creation serial     |
        | Styling and allocation intent       | PlotWindow     | Quantity key, title following, explicit overrides |

        Read the application plot type through the plot window's immutable `-type` property.
        The public types are `graph`, `polar` and `smith`. PlotWindow maps `graph` to RBC's
        `trackgraph` and maps both other types to RBC's polar widget with the appropriate
        representation. Commands, menu actions and recordings use the public names.

        Splitlayout owns the pane name. [PlotsPanel] forwards each rename to the plot
        window's `-title`, even when the graph title is hidden. A standalone window also has this
        logical name. RBC owns the title currently drawn on the graph.

        For example, `AxisSettings` is keyed by RBC axis ID. Its `kind`, `key`, optional `name`,
        `follow`, `edited` and `serial` fields describe allocation, identity and editing policy.
        The stored `title` is a comparison value, the last title assigned by the application.
        Read the displayed title from RBC. Comparing it with that snapshot protects a title changed
        directly through RBC from being overwritten during a rename or automatic cleanup.

        `WaveformOverrides` maps a local waveform name to the fields explicitly set by the user.
        A missing entry means that the label, pen, coordinate mode and angle units follow their defaults.
        On a polar plot or Smith chart, `angleunits` pins the angle unit and `datacoordinates` pins the mode for
        a real pair. Smith charts also track `z0` for all waveforms and `cdataformat` for complex
        samples. Each override can match the current plot setting and remain independent.
        RBC owns the effective values. The normal pen name `autoN` already encodes the palette slot. Read the pen from
        the waveform and the values from that pen, including during selection. A user may deliberately choose the
        current automatic colour, so comparing colours cannot recover that intent. Theme changes skip pinned
        fields. Deletion drops the entry before the name can be reused. Read the explicitly overridden values at
        transfer time. Keep selection, track membership, visibility, axis mappings and vector bindings in RBC.

        ### Application commands

        The embedded console starts in `::app`. Return there with Application context after inspecting
        another namespace. Run `session commands` to list command groups and `session commands -group plot`
        to list a group's operations. Try `plot -help` or `plot add -help` for interactive help. Scripts can
        call `::app::plot` from other namespaces. Use `::trace` for Tcl's built-in variable tracing command.
        Pass `-- -help` if a single positional name is literally `-help`.

        A **trace** belongs to a data source. A **waveform** is one plotted instance with its own
        label, style, selection and axis mappings. Use `waveform add` to plot a trace and `waveform`
        to inspect or edit the result. Plotting the same trace twice gives two independent waveforms.
        Removing one leaves the other and the source trace intact.

        ```tcl
        set p {Plot 1}
        set path [list [data open test/tran.raw] plot0 v(vdd)]
        set first [waveform add $p $path]
        set second [waveform add $p $path]
        waveform configure $p $first -label Original
        session properties waveform $p $second
        waveform remove $p -waveforms [list $first]
        ```

        When migrating older scripts and recordings, update the plotted-object command group to
        `waveform`, the batch switch to `-waveforms` and the Properties target to `waveform`.
        Move both insertion commands to the same group. Use `waveform add` for direct insertion
        and `waveform adddialog` for the X vector chooser. The arguments stay the same.
        Drag and plot event dictionaries use `waveform` and `waveforms`. Keep data paths, local
        names such as `line1`, labels and direct RBC calls unchanged.

        Commands use visible source, tab and pane names. After a rename, use the returned name in subsequent
        calls. A trace path is a Tcl list of source, optional RAW plot and local trace name. Use `list` to
        construct it even when a name contains whitespace, brackets or a middle dot. The `xdata` and `ydata`
        fields of `waveform info` use the same representation. Track, axis and waveform names are local to a plot.
        A query returns Tcl values suitable for another command. No script needs to parse a waveform label.

        Run this example from the repository root in a fresh application console, or save it and use
        `source example.tcl` in that console.

        ```tcl
        set raw [data open test/tran.raw]
        set csv [data open test/IGBT.txt]
        set first [lindex [plot list -tab [tab current]] 0]
        waveform add $first [list $csv V(n001)]
        set scope [plot add -relative $first -type graph -side bottom]
        set second [track add $scope]
        set waveform [waveform add $scope [list $raw plot0 v(vdd)] -track $second]
        waveform select $scope [list $waveform]
        waveform info $scope $waveform
        ```

        - `data`, `rawplot` and `trace` inspect the live data tree. Use `trace list $raw -rawplot plot0`
          for RAW data and `trace list $csv` for columns. File opening uses the same duplicate-file handling
          as the menu. Removing waveforms or tracks leaves source data available.
        - `panel layout` and `tab layout [tab current]` describe docked panes as nested dictionaries.
          A leaf contains its title. A split contains its orientation, proportions and ordered children.
          Use `plot list -state floating` or `plot list -state hidden` for detached plots. Their `plot info`
          reports the remembered home tab. Relative placements use the target itself at level zero and
          walk up one split per additional level.
        - `tab add` creates a Cartesian plot like the plus button. `plot add` returns the new plot title.
          Capture generated names and use `tab rename` and `plot rename` to give them application-specific titles.
        - `prefs set -plotGrid on` updates following plots. `plot configure $scope -plotgrid off` makes a local
          edit. Use `plot reset $scope` to copy the current defaults once or `plot inherit $scope true`
          to follow future changes. `prefs get` returns all settings, including startup-only options.
        - `axis list`, `track list` and `waveform list` take a plot title. Supply a local name as the next
          argument to the corresponding `info` operation. `view get` returns a dictionary accepted by
          `view set`. Navigation shares history with the toolbar. Use `plot export` for file output.

        ### Inspecting and operating the interface

        Use the public commands to exercise a workflow without generating pointer events.
        Tests of actual bindings should still send the event. A menu or dropdown command is
        transient. When its callback makes a change, the normal action records that change once.
        For example, invoking **Hide** records `waveform hide` and omits menu navigation.
        Within `::app`, use `::menu` to create a native Tk menu.

        | Surface            | Inspect                               | Operate                                              |
        |--------------------|---------------------------------------|------------------------------------------------------|
        | Keyboard           | `session focus`                       | `data activate`, `panel focus`, `plot focus`         |
        | Trace order        | `data sort`, `data matches`           | `data sort`                                          |
        | Trace filter       | `data filter`, `data matches`         | `data filter`, `menu post filter`                    |
        | Tree drag          | `data draginfo`                       | `data dragcancel`                                    |
        | Waveform drag      | `waveform draginfo`                   | `waveform dragstart`, `dragto`, `drop`, `dragcancel` |
        | Cartesian tracks   | `track identify`, `track separator`   | `track sashpos`, `track view`                        |
        | Popup menu         | `menu posted`, `menu entries`         | `menu post`, `menu invoke`, `menu close`             |
        | Choice editor      | `dropdown info`                       | `dropdown post`, `step`, `accept`, `close`           |
        | Selection list     | `dialog active`, `dialog view`        | `dialog activate`, `dialog see`                      |
        | Console            | `console cursor`, `console yview`     | `console see`, `console complete`                    |

        **Menus.** Post a visible target, then pass a Tcl list of exact labels to inspect a
        submenu or invoke an action. A row dictionary contains `index`, `type`, `label`, `state`
        and `selected`. Use a zero-based selector such as `#3` for duplicate labels. Read
        indices afresh after a change. Lazy submenus rebuild on access. Disabled actions and
        cascades cannot be invoked. Posting returns immediately on Windows too. Invoking a
        command can still open a blocking native file chooser or export form.

        ```tcl
        menu post main -section View
        set rows [menu entries]
        menu close
        menu post console
        menu close
        set source [lindex [data list] 0]
        data see [list $source]
        menu post data -path [list $source]
        menu invoke Properties...
        set plot [lindex [plot list -tab [tab current]] 0]
        menu post addpane -plot $plot
        menu close
        menu post plot -plot $plot -x 100 -y 100
        set choices [menu entries {Axes {Y axes}}]
        menu close
        ```

        Use graph-local integer pixels for `menu post plot`, `track identify` and
        `track separator`. The latter returns the preceding track at a resize handle.
        A handle can overlap data, so both queries can return a track at one point.
        The actual gap has no data owner. Axis inversion swaps the stacking direction.

        **Plotting selected traces.** Ctrl-click toggles individual traces. Drag any selected
        trace to a Cartesian track, polar plot or Smith chart, or right-click a selected
        trace and choose Add to graph. Both routes use tree order and skip source and RAW
        plot rows. Right-clicking an unselected trace targets that trace alone. A plain
        click on a selected trace collapses the selection on release unless a drag starts.
        `data draginfo` reports the pressed `path`, all pending or dragged `paths` and the
        destination. Cancelling restores the previous cursor without adding waveforms.

        Pass `-multiple true` to distinguish an ordered list of paths from a single path
        containing spaces. The selection is optional for scripts. Recording stores one
        `waveform add` with explicit paths so replay is independent of the current selection.

        ```tcl
        set paths {{sample.csv a} {sample.csv b}}
        data select $paths
        waveform add {Plot 1} $paths -multiple true -track track1
        ```

        Each trace follows its own X vector by default, even across different sample counts.
        For equal lengths, use `waveform adddialog` with the same arguments to choose one
        shared X vector, or pass `-xvector` to `waveform add`. This leaves the source axes
        unchanged. The result lists waveform names in input order. Each complex trace
        contributes magnitude then phase on Cartesian tracks and one waveform on polar
        and Smith charts. If insertion fails, the session removes the waveforms and
        automatic projections created by that request.

        **Choice editors.** Open a visible field with `dropdown post preference -option -theme`,
        `dropdown post property`, `dropdown post dialog` (RAW dialect) or
        `dropdown post representation`. One popup owns the grab. Its candidate includes
        the original zero-based index and display label. Stepping changes only the highlight.
        Acceptance uses the same selection binding as a click. A property can commit immediately,
        while preferences and dialogs still require their own Apply or OK action.

        ```tcl
        prefs show
        prefs page appearance
        prefs filter -theme dark
        dropdown post preference -option -theme
        set candidate [dict get [dropdown info] candidate]
        dropdown accept
        prefs hide
        ```

        On a selection form, `dialog activate` moves the active row independently of
        `dialog select`. Both `dialog activate` and `dialog see` expect a visible key.
        Use `dialog view y scroll 1 pages` to scroll vertically. The console accepts Tk
        text indices. For scripts driving the idle input, `console cursor limit` moves to
        the start of the draft. Use `console complete` with `auto`, `command`, `variable`
        or `file` to apply TkCon completion at the insertion point.

        ### Window geometry and state

        | Window           | Geometry command                 | State command              |
        |------------------|----------------------------------|----------------------------|
        | Main session     | `session geometry ?geometry?`    | `session state ?state?`    |
        | Floating panel   | `panel geometry pane ?geometry?` | `panel state pane ?state?` |
        | Floating plot    | `plot geometry pane ?geometry?`  | `plot state pane ?state?`  |

        Omit the last argument to read the live value. A setter returns the request. Allow the
        window manager to process it before reading the result. Minimum sizes, decorations and
        desktop policy can affect the final placement. Tk accepts a size, a position or both.
        An empty geometry string restores the widget's requested size.

        Use `normal` for a restored window, `zoomed` for maximized and `iconic` for minimized.
        Restore a maximized window before changing its size. On X11, maximization uses the
        `-zoomed` attribute and requires window manager support. Startup preferences remain
        independent of the live windows.

        ```tcl
        session state normal
        session geometry 1100x720+30+40
        panel undock Console
        panel geometry Console 640x360+80+80
        set p [plot add]
        plot undock $p
        plot geometry $p 720x420
        plot state $p zoomed
        ```

        A pane must be floating for either command. Check the `state` field in `panel info` or
        `plot info` for placement (docked, floating or hidden). Minimizing a floating pane keeps
        it floating. Use `hide` and `show` for splitlayout visibility. Each call resolves the
        current floating frame by title so it cannot accidentally resize the containing window.

        The recorder saves successful explicit requests, including partial geometry strings.
        Queries and native window manager moves, resizes and state changes produce no commands.
        An undock gesture still records its initial geometry.

        ### File and export dialogs

        The native file chooser returns a path before any RAW dialect form opens. Cancelling the chooser
        returns an empty string and leaves the recording unchanged. For unattended replay, pass a path directly.

        | Interactive command             | Direct command      | Result of the interactive command    |
        |---------------------------------|---------------------|--------------------------------------|
        | `data browse -type raw`         | `data open`         | Source name or empty while pending   |
        | `data browse -type csv`         | `data open`         | Source name                          |
        | `record saveas`                 | `record save`       | Destination path                     |
        | `plot exportdialog plot format` | `plot export`       | Empty string                         |

        `data browse` defaults to RAW. The chosen reader also applies to files selected through
        the All files filter. A successful `data open` records the absolute path, reader type and
        resolved RAW dialect. The save chooser confirms replacement before submitting `record save`.
        Saving and exporting leave the recorder running if it was active.

        PNG uses the application's snapshot writer. SVG, PDF and PostScript invoke the existing
        graphtoolbar export menu entries so their format settings stay shared with the graph.
        Both `ps` and `eps` open the PostScript dialog.

        ```tcl
        record start
        set source [data browse -type csv]
        if {$source ne {}} {
            record saveas
        }
        record stop
        plot exportdialog {Plot 1} svg
        ```

        #### RAW reader dialect

        Set **RAW dialect** on the Data page of Preferences. A filename alone cannot reliably
        identify the binary layout. The following rules apply to a new RAW source when the
        command omits `-dialect`.

        | rawDialect      | File menu or data browse           | data open          |
        |-----------------|------------------------------------|--------------------|
        | ask (default)   | Prompt after choosing the file     | Use generic        |
        | generic         | Use generic                        | Use generic        |
        | ltspice         | Use LTspice                        | Use LTspice        |

        An explicit `-dialect generic` or `-dialect ltspice` takes precedence on either command.
        Both commands reject a dialect for CSV. Reopening a registered path selects the existing
        source with its original reader. `data reload` keeps that dialect even after a preference
        change. Inspect it with `data info` or the read-only Dialect row in source properties.

        ```tcl
        set source [data open sweep.raw -dialect ltspice]
        puts [dict get [data info $source] dialect]
        prefs set -rawDialect generic
        data reload $source
        ```

        The native chooser closes before Session opens the modal choice form. While that form
        is pending, `data browse` returns an empty string. The form holds the grab and leaves
        the interpreter available for interface commands. To drive a pending RAW form, use

        ```tcl
        dialog select ltspice
        dialog remember true
        dialog accept
        ```

        **Remember this choice** starts unchecked. Acceptance submits `data open` through
        `Execute`. Only after a successful open does a checked box submit `prefs set -rawDialect`
        for this session. Both changes are replayable. Cancel discards the draft. A reader
        error leaves the form open for another attempt and preserves the previous preference.
        Set `prefs set -rawDialect ask` to resume prompting.

        ### Command registration and responsibilities

        Each public group in `guiCommands.tcl` declares its operations once. A row in `Register`
        contains the public name, a Tcl command prefix and the declared kind. For example, the
        preferences group registers the following operations before defining its procedures.

        ```tcl
        namespace eval ::spicetracesurfer::gui::commands::prefs {
            namespace path [namespace parent]
            Register {
                get           Get           query
                set           Set           mutation
                reset         Reset         mutation
                show          Show          interface
                visible       Visible       query
                pages         Pages         query
                page          Page          interface
                draft         Draft         interface
                defaults      Defaults      interface
                apply         Apply         interface
                accept        Accept        interface
                hide          Hide          interface
            }
        }
        ```

        **Registration.** `Register` validates every row before creating the exact-match namespace
        ensemble. It supplies the hidden session parameter and the shared `-help` operation.
        A handler can be a local procedure such as `Get` or a prefix with bound arguments.
        For example, panel and plot commands bind different layout names to the same pane handlers.
        Capitalized handler names leave Tcl's `list`, `info` and `set` available inside each namespace.

        **Storage.** The ensemble map holds the executable prefixes. The `Metadata` dictionary in
        `::spicetracesurfer::gui::commands` holds the policy shared by all sessions. Its nested keys
        are group, operation and field. For example, `dict get $Metadata prefs show kind` returns
        `interface`. The `Groups` procedure reads the outer keys in registration order. The session
        uses them to install its aliases, the manual generator uses them to find handlers, and the
        integration suite uses them to check coverage. Closing a session removes its own aliases.

        | Declared kind   | Responsibility              | Examples                            | Recorded   |
        |-----------------|-----------------------------|-------------------------------------|------------|
        | `query`         | Read existing state         | `plot info`, `record status`        | Never      |
        | `mutation`      | Change replayable state     | `waveform add`, `prefs set`         | On success |
        | `interface`     | Operate the user interface  | `prefs show`, `session properties`  | Never      |
        | `configuration` | Read or edit by argument    | `axis configure`, `view crosshairs` | Edits only |
        | `control`       | Control execution or output | `record start`, `plot export`       | Never      |

        **Discovery.** `session commands` returns group names. With `-group` it returns operation
        names in that group. With only `-kind` it returns a list of two-word Tcl lists, preserving
        the group for repeated operation names. Combining both switches filters within a group.
        An empty match returns an empty list. Discovery omits the automatic help entry and the
        `evaluate` alias, whose registered operation is `session evaluate`.

        ```tcl
        session commands -group prefs -kind interface
        # show
        session commands -group axis -kind mutation
        # add rename reset remove
        foreach command [session commands -kind configuration] {
            lassign $command group operation
            puts "$group $operation"
        }
        ```

        **Execution.** Discovery reports the declared kind. `CommandKind` resolves the current
        invocation before `Session Execute` schedules an inspector refresh or starts recording.
        Help is always a query. For settings, `ConfigurationQuery` distinguishes an address and
        optional switch from an edit. For panel and plot proportions, supplying `-weights` requests
        an edit. Window geometry and state operations take an optional final value after the
        window address. Only a supplied value requests an edit. The handler still owns argparse
        validation, name resolution and widget calls.

        Only mutations enter the recording guard. For example, `prefs show` opens the dialog
        without holding the guard. Apply submits `prefs set`, and the recorder keeps just the
        changed preferences. Cancel alone leaves no entry. Likewise, `view cancel` ends a pending
        gesture. Pane focus remains a mutation because focusing a plot can select its tab.
        Evaluator scripts, exports and recorder controls run outside the replay script.

        **Adding an operation.** Add a row to the group's `Register` block and a documented handler.
        For a new group, create its namespace with the parent on its namespace path as shown above.
        Call `Parse` or `ParseConfiguration` before resolving widgets. Keep behaviour in the owning
        class, route application gestures through the session and test both command discovery and
        recording in `sessionIntegration.test`.

        ### Reading and editing settings

        Use `console configure`, `data column`, `data filter`, `data sort`, `plot configure`, `track configure`,
        `axis configure`, `waveform configure` and `view crosshairs` in three forms.
        Supply the target alone for a dictionary, add one exact switch for its value, or provide
        option/value pairs to edit. An explicit empty value counts as a value. For example, on a
        Cartesian plot with at least one waveform, the following commands read the current settings.

        ```tcl
        set p [lindex [plot list] 0]
        set e [lindex [waveform list $p] 0]
        set settings [plot configure $p]
        set grid [dict get $settings -plotgrid]
        set label [waveform configure $p $e -label]
        set colour [waveform configure $p $e -color]
        set minimum [axis configure $p x -min]
        set halo [view crosshairs $p -halo]
        ```

        The three `configure` dictionaries use dash-prefixed keys. They omit unavailable fields,
        such as `-followname` on unmanaged axes. Asking for an unavailable or unknown switch raises an error.
        A selected waveform reports its normal pen. Use `info` for extra fields such as the pen name,
        pane placement and displayed axis limits. The `view crosshairs` dictionary keeps the bare
        keys used by `plot info`, so `dict get [view crosshairs $p] halo` gives the same value as
        `view crosshairs $p -halo`.

        On a Cartesian graph, `-track` identifies the target. For example, if two tracks have a Y axis
        named Power, these commands read the settings and title of the second one, then clear its title.

        ```tcl
        axis configure {Plot 2} Power -track track2
        axis configure {Plot 2} Power -track track2 -title
        axis configure {Plot 2} Power -track track2 -title {}
        ```

        **Convention for future commands.** Give each new settings command the same three forms.
        Declare the operation as `configuration`, describe its target in `ConfigurationQuery`, and
        use `ParseConfiguration` in the handler. Derive readable switches from the argparse spec and live
        values exposed by `info`. Keep address selectors separate from properties. Return the query
        result before invoking a setter. The session uses the same classification before scheduling
        inspector refreshes or sampling the recorder. Test that reads preserve inheritance, selection,
        navigation history and the recording, and that a successful edit records once.

        ### Fixed pages and property inspection

        The outer pane is named `Inspector` in the header, View menu, console and recordings.
        Its ttk notebook owns two permanent pages,
        [DataPanel] and [PropertyEditor]. The left strip uses 90-degree tab labels. Hiding or
        undocking the pane moves both pages together.

        The Inspector follows splitlayout's independent page arrangement. Empty notebook pages
        provide the tab labels, selection and page geometry. A persistent frame covers that rectangle
        while the selected tool is placed inside it. Switching tabs unmaps only the previous tool.
        This reduces exposure of the native page background, though first display can still require
        a repaint. To add a fixed tool, create it under the viewport in CreateInspector and register
        its widget key and label alongside Data and Properties.

        The GUI requires Tktable 2.12 or later in the 2.x series. Loading the data model and generating
        documentation do not require the extension. Open **Properties...** on a data tree row, in
        **Graph preferences**, or under **Selected waveforms** with one waveform selected.
        Right-click a Cartesian axis and choose **Axes · Axis properties**. The **Axes** submenu
        offers properties, autoscaling, rename and removal for that axis alone. Removal follows the usual restrictions.
        Right-click elsewhere to use **Axes · X axes · Axis properties** or **Axes · Y axes · Axis properties**.
        An explicit request reveals the pane and selects the Properties page. Tree selection, waveform
        selection and returning to Data leave the inspected target unchanged. Deleting the object clears
        the sheet. Opening a file returns to Data.

        Query the current page with `session inspector`, even while the pane is hidden. Supply
        `data` or `properties` to reveal that page. Use `session properties` to change the pinned
        target. Neither changing pages nor selecting rows retargets the property editor.

        **Group traces by type** in Preferences → Data adds an expandable level under each RAW
        plot, CSV source and calculation source. Grey italic headings show the physical type
        (for example, voltage or current). By default types appear in first occurrence order. Traces retain
        their model order within each group. New groups start open. CSV traces have type
        `unknown` unless the model supplies another type. The numeric type (real or complex)
        does not affect grouping. Turning grouping off applies the current sort to the flat list.

        Trace paths always omit the group. To address a group itself, append `@type` and its
        exact label to the owner path. Group paths work for selection, focus, navigation and
        folding while grouping is enabled. Selecting a group selects only the heading. Drag
        individual traces to add waveforms. Grouping reads metadata without loading vectors.

        ```tcl
        prefs set -dataGroupByType true
        data open test/tran.raw
        data collapse -path {tran.raw plot0 @type voltage}
        data see {tran.raw plot0 v(vdd)}
        prefs save
        ```

        **Filter traces by name** using the row below the Expand/Collapse button. Enter a pattern,
        choose Glob or Regexp and tick the checkbox. Glob matches the whole local trace name.
        Regexp searches inside it. Both ignore case. Use `*` in a glob for any number of characters.
        For example, `v(*)` matches `v(out)` and `v(1)`. Source, plot and type names are excluded.

        Edits apply after a short pause or immediately on Return. An invalid active regexp leaves
        the previous results in place. Press Escape to restore the last accepted settings.
        Unchecking the box retains the pattern. An empty pattern shows all traces.
        Filtering starts disabled in each session and leaves trace paths, plotted waveforms,
        selection and fold states intact. Groups and plots without matches disappear. Sources
        remain accessible. A drag includes only selected traces that pass the filter.

        ```tcl
        data filter -enabled true -mode glob -pattern {v(*)}
        data matches
        data filter -mode regexp -pattern {^i\(}
        data filter -enabled false
        ```

        Use `data filter` to inspect all settings or `data filter -pattern` to read one.
        `data matches` returns trace paths in tree order, including those under folded branches.
        To reveal or edit a filtered-out row, first change or disable the filter. To operate the
        drop-down from a script, use `menu post filter` followed by `menu invoke Regexp` or
        `menu invoke Glob`.

        A model item path is a Tcl list of names from the source down to the row. A RAW plot
        and a CSV or calculated trace each have two components. A RAW trace has three.
        Pass a **list of paths** to `data select`, even for one row. All paths are resolved
        before selection changes. The default mode replaces the selection. Use `-mode add`
        to extend it or `-mode toggle` to toggle each distinct row once. Both `data select`
        and `data selected` return paths in tree order, including rows under collapsed branches.

        ```tcl
        data open test/tran.raw
        set branch [list tran.raw plot0]
        set signal [list {*}$branch v(vdd)]
        session inspector data
        data select [list $signal]
        data select [list $branch] -mode add
        data selected
        data focus $signal
        data see $signal
        data expanded $branch
        data clear
        data focus
        ```

        Item focus is the tree's keyboard navigation position. Setting it leaves keyboard focus
        in TkCon and does not select or reveal a row. Clearing selection preserves this position.
        `data see` reveals Data, opens the ancestors and scrolls to the requested row. It preserves
        item focus and selection. `data expanded` reads the row's own open flag (0 or 1).

        Navigation, including automatic pane reveal and ancestor opening, stays out of recordings.
        Use explicit `panel show`, `data expand` and `data collapse` commands for replayable changes.

        ### Sorting traces

        Click a heading to sort ascending. Click it again to reverse the direction. The arrow marks
        the active column. Shift-click any heading to restore model order. Dragging headings still
        moves columns. The current sort belongs to the session and applies to new and reloaded data.

        Each source or RAW plot is sorted independently. Source and plot order stay fixed.
        With grouping enabled, **Type** sorts the group headings. The other headings sort traces
        within each group. **Length** compares sample counts numerically. Name, Type, Num. type
        and Axis use Tcl dictionary order, so `v(2)` precedes `v(10)` in ascending order. Name uses
        the local trace name without the stale marker. Equal values keep their model order.

        ```tcl
        data sort -column name -direction ascending
        data sort -direction descending
        data sort -column length
        data sort
        data sort -direction
        data matches
        data sort -column none
        ```

        The logical columns are `name`, `type`, `numtype`, `length` and `axis`. Changing columns
        defaults to ascending unless you supply a direction. Filtered and folded rows participate
        in sorting. `data matches` reports matching traces in the resulting order. Recordings store
        the chosen column and direction so that playback is independent of earlier clicks.

        ### Data tree columns

        `data columns` returns the visible columns in display order. Pass a list to replace that
        order. Keep `name` first for the hierarchy. Omit optional columns to hide them. Hidden
        columns retain their values, widths and alignment. The initial order is
        `name type numtype length axis`. The commands also work with headings hidden.

        ```tcl
        set previous [data columns]
        data columns {name axis type}
        data column name -width 190
        data column length -anchor e -minwidth 60
        data column axis -width 240
        set pixels [data column axis -width]
        data column axis -autowidth true
        data columns $previous
        ```

        Address a column by its logical name even after moving it. The command `data column axis`
        returns a dictionary of the following settings. Other columns omit `-autowidth`.

        | Switch       | Meaning                                                               |
        |--------------|-----------------------------------------------------------------------|
        | `-width`     | Width in pixels, from the minimum through 32767.                       |
        | `-minwidth`  | Positive minimum in pixels. Raising it can widen the column.           |
        | `-anchor`    | Cell alignment, one of n, ne, e, se, s, sw, w, nw or center.          |
        | `-autowidth` | Axis only. Enable to refit and grow, disable to keep the current size. |

        Setting a width explicitly pins Axis even when the width is unchanged. Omit `-width`
        when enabling automatic sizing. A refit measures all existing trace rows, including
        collapsed branches, starting at the larger of 100 pixels and the minimum. Subsequent
        full axis paths can widen the column automatically.

        The tree owns the live display order and column settings. The panel compares the initial
        and final values of a heading or separator gesture and sends the final change through
        `Execute`. A heading drag records one ordered list. Resizing or double-clicking a separator
        records the resulting pixel width when it changes. Queries, intermediate motions and
        automatic growth stay out of the recording.

        ### Main toolbar

        The toolbar below the menu contains zoom and autoscale buttons and a waveform selection toggle.
        Hover over a button for its name. Click a plot or its header to give it keyboard focus.
        The navigation buttons are disabled while focus is outside the plots.

        | Button | Scope | Console equivalent |
        |---|---|---|
        | Reset zoom | Restore the oldest saved view and clear the focused plot's history | `view reset $plot` |
        | Previous zoom | Go back one step in the focused plot's navigation history | `view previous $plot` |
        | Autoscale X | Fit the shared Cartesian X axes | `view autoscale $plot -dimension x` |
        | Autoscale Y | Fit Cartesian Y axes across all tracks | `view autoscale $plot -dimension y` |
        | Autoscale all axes | Fit both dimensions in one step | `view autoscale $plot` |
        | Select waveforms with one click | Toggle plain-click selection across the session | `session clickselect true` or `session clickselect false` |

        Polar and Smith charts support only **Autoscale all axes**. Autoscaling restores automatic
        limits while preserving linear or logarithmic scales. Use **Previous zoom** to undo a fit.
        With no saved view, Reset zoom and Previous zoom leave the plot unchanged. Recordings use
        the plot title at the time of the click. From the console, pass the desired title directly.

        ```tcl
        set plot {Plot 1}
        view previous $plot
        view reset $plot
        session clickselect true
        session clickselect
        ```

        Single-click selection starts off. When enabled, click a curve to toggle its selection or
        click empty plot space to clear that plot's selection. The mode applies to existing and new
        Cartesian, polar and Smith plots, including floating plots. Each plot retains its own selection.
        Ctrl-click works in either mode. Shift-drag still pans. Turn the mode off to resume rectangle zoom.

        ### Keyboard focus

        Keyboard focus determines where keystrokes go. Tree item focus determines the navigation
        row, and selection identifies the rows an action applies to. Scripts can change these
        independently.

        | Command                | Effect                                                       |
        |------------------------|--------------------------------------------------------------|
        | `panel focused`        | Read the title of the main panel containing keyboard focus   |
        | `plot focused`         | Read the title of the plot containing keyboard focus         |
        | `data hasfocus`        | Test whether the tree itself receives keystrokes             |
        | `data activate ?path?` | Reveal Data and request keyboard focus, optionally on a row  |
        | `data focus ?path?`    | Read or set the navigation row without taking keyboard focus |
        | `panel focus title`    | Focus a visible panel, using the text input for Console      |
        | `plot focus title`     | Focus a visible plot, selecting its tab when docked          |

        Both `focused` queries return an empty string when the corresponding layout has no
        focused pane. They use Splitlayout's live focus check, including headers and descendants.
        A docked graph can report both its plot title and `Plots panel`. A separately floating
        plot reports only its plot title. The inline tree editor belongs to Inspector, but
        `data hasfocus` is false while that editor receives keystrokes.

        ```tcl
        data activate calculation
        set row [data focus]
        set selected [data selected]
        panel focus Console
        set panel [panel focused]
        ```

        Without a path, `data activate` keeps the current navigation row. With a path it validates
        the address before revealing Inspector, opens ancestors and scrolls to the row. Both forms
        preserve selection and the pinned property target. Activation is an interface operation.
        The queries and activation stay out of recordings. Explicit pane focus commands remain
        recordable because they can affect navigation and subsequent trace placement.

        A grab, for example in a modal form, blocks explicit focus transfers before any navigation.
        Show a hidden pane before requesting pane focus. Tk and the window manager may complete
        a focus change after the command returns, especially across floating windows. Queries
        always report actual focus, even while a request is pending.

        ### Interactive edits

        These interface commands open the same editors as the corresponding gestures and return
        immediately. Use the last column in scripts that already know the intended value.

        | Open editor                                  | Target                              | Recorded on acceptance |
        |----------------------------------------------|-------------------------------------|------------------------|
        | `data editname source`                       | Rename-enabled source               | `data rename`          |
        | `trace editname path`                        | Calculated trace                    | `trace rename`         |
        | `waveform adddialog plot path ?options?`     | X vector for a new waveform         | `waveform add`         |
        | `trace editaxis path`                        | Trace axis chooser                  | `trace axis`           |
        | `tab editname tab`                           | Visible tab                         | `tab rename`           |
        | `plot editname plot`                         | Visible docked or floating header   | `plot rename`          |
        | `axis editname plot axis ?-track track?`     | Managed axis                        | `axis rename`          |

        Tree name editors reveal Data and scroll to the row. For a plot on another tab, select
        its tab first. Specify a track when several Y axes share a name. Opening or cancelling an
        editor produces no recording. Tree and axis callbacks submit accepted values through
        `Execute`. Splitlayout reports committed tab and pane titles through its change events.

        #### Inline names

        The four inline editors share these session commands. They also work after starting an
        edit with the mouse. The modal axis dialog and the Properties sheet have separate lifetimes.

        | Command                     | Behaviour                                                             |
        |-----------------------------|-----------------------------------------------------------------------|
        | `session nameedit`          | Return `kind`, `target` and `draft`, or an empty dictionary when idle |
        | `session namedraft ?name?`  | Read or replace the current entry without submitting it               |
        | `session commitname ?name?` | Submit replacement text or the current entry when omitted             |
        | `session cancelname`        | Discard pending text. Safe when idle                                  |

        The kind is `source`, `trace`, `tab` or `plot`. The target is the committed source name,
        calculated trace path, tab title or plot title. The draft contains the exact entry text.
        Both draft commands read the live widget when called without a value. They require an
        active editor. Pass `{}` to clear a text entry or `-- -help` to enter the literal help word.
        Text may be incomplete while editing. Validation runs on submission and a rejected name
        remains open for correction. Normal keyboard and focus-loss behaviour still applies.

        ```tcl
        tab editname [tab current]
        set before [session nameedit]
        session namedraft Transient
        set pending [session namedraft]
        session commitname
        plot editname {Plot 1}
        session namedraft {Temporary title}
        session cancelname
        ```

        DataPanel owns the tree entry and submits through the live object's rename callback.
        Splitlayout owns the title entry and its validation. Read both through their editor APIs
        so keyboard focus, widget paths and copied draft state are unnecessary. Only a changed,
        accepted name is recorded. Use the corresponding `rename` command for direct automation.

        ### Inspecting objects

        From a fresh console at the repository root, each inspection below replaces the previous target.

        ```tcl
        data open test/tran.raw
        session properties source tran.raw
        session properties rawplot tran.raw plot0
        session properties trace {tran.raw plot0 v(vdd)}
        session properties plot {Plot 1}
        session properties track {Plot 1} track1
        set line [waveform add {Plot 1} {tran.raw plot0 v(vdd)}]
        session properties waveform {Plot 1} $line
        session properties axis {Plot 1} [dict get [waveform info {Plot 1} $line] mapy]
        ```

        Scroll horizontally to read long values. Edit Axis to choose a compatible trace or select
        `default` to restore the automatic axis. Axis mode indicates whether the path is explicit.
        The picker opens on the effective axis. On Windows and X11 the dropdown fits the widest
        available trace path up to the screen width, independently of the column width.
        Selecting the current path explicitly pins it.
        Pressing Return without choosing a value leaves the current mode unchanged.

        A pencil marks editable rows. Double-click or press F2 or Return to edit. Return commits text,
        choosing a value commits a list selection, and Escape cancels the edit. A rejected name stays
        open for correction and the diagnostic goes to the console. Boolean fields and choices use
        `true` and `false`. Numeric fields such as the RAW plot index retain their original values.

        Every choice editor uses [FilterCombobox]. Opening a choice from the table selects
        the current text. Type directly in that field to filter the popup, even for two choices.
        Use a substring or wildcard pattern as in selection dialogs. Up and Down move through
        matches. Return after typing or navigating accepts the highlighted match. Opening
        and pressing Return alone preserves inheritance. With no matches, Return leaves the
        search open. Click outside or press Escape to restore the draft, then Escape to cancel
        editing. Search text never becomes a property value.

        The Axis row, its dropdown and the X and Y trace rows show the same Tcl list paths
        as commands and recordings, for example `tran.raw plot0 v(vdd)`. Braces preserve names
        containing spaces. Only graph labels use middle dots as separators.

        | Target     | Editable fields                                        | Command used for edits                          |
        |------------|--------------------------------------------------------|-------------------------------------------------|
        | Source     | Name when renaming is enabled                          | `data rename`                                   |
        | RAW plot   | None                                                   | Read-only metadata                              |
        | Trace      | Calculation name, axis and complex X representation    | `trace rename`, `trace axis`                    |
        | Plot       | Title, inheritance, legend, grid and label settings    | `plot rename`, `plot inherit`, `plot configure` |
        | Plot       | Crosshair mode, closest format and search options      | `view crosshairs`                               |
        | Track      | Grid visibility and axes, local legend and sizing      | `track configure`                               |
        | Waveform   | Legend label, visibility, line and symbol style        | `waveform configure`                            |
        | Waveform   | Selection, shared X axis and track Y axis              | `waveform select`, `waveform axis`              |
        | Axis       | Name, title, scale, limits, visibility and ticks       | `axis rename`, `axis configure`                 |

        The session stores object identity and resolves names at the time of each edit. Plot windows
        request inspection through `<<PlotWindowProperties>>`. The session builds rows from the
        corresponding info command and supplies edit and optional reset callbacks. The table never
        writes into a model object. Both callbacks send public operations through Execute, so recording
        captures a successful edit once. Opening a page is navigation and does not enter the recording.
        Compatible axis paths are collected only when opening the chooser or inspecting its row.

        #### Driving the property editor

        Use these commands to inspect or operate the same sheet as the user. Inspection resolves
        pending changes without switching pages. A rename updates the address immediately. With no
        live target, both the address and the field list are empty.

        | Command                            | Result or action                                                |
        |------------------------------------|-----------------------------------------------------------------|
        | `session propertytarget`           | Current arguments for `session properties`, including any track |
        | `session propertylist`             | Field keys in display order, including read-only rows           |
        | `session propertyinfo field`       | Row label, committed value, editability, choices and edit state |
        | `session editproperty field`       | Reveal the sheet and open a writable field                      |
        | `session propertyfilter ?pattern?` | Read or set the filter of the active choice editor              |
        | `session propertychoices`          | Matching public keys in their original order                    |
        | `session propertydraft ?value?`    | Read or replace the active text or choice key                   |
        | `session commitproperty ?value?`   | Submit the current draft or supply text or a choice key         |
        | `session cancelproperty`           | Discard the draft if present                                    |
        | `session resetproperties`          | Use the sheet's Reset action where available                    |

        `session propertyinfo` returns a dictionary with `label`, `value`, `editable`, `choices` and
        `editing`. While editing, `draft` holds the pending input. Use keys from `choices` to make
        explicit selections. An unknown choice raises an error without changing the draft.
        `session propertyinfo` always includes the full choice list. Filtering changes only
        the visible subset. Clearing the pattern with `session propertyfilter {}` restores it.
        Reading an inherited trace axis and committing it unchanged preserves inheritance.
        Setting the draft to the effective trace path counts as an explicit choice, even if the
        label stays the same. Committing that choice pins the axis. Use `default` to restore
        inheritance. The editor remembers the explicit choice only for the current edit.

        Draft operations belong to the interface and never enter the recording. The existing
        commit commands still accept a replacement directly. Both routes submit through the
        same callback, so replay needs only the successful underlying mutation.

        ```tcl
        session properties plot {Plot 1}
        set target [session propertytarget]
        set fields [session propertylist]
        set choices [dict get [session propertyinfo plotgrid] choices]
        session editproperty plotgrid
        session propertydraft on
        set pending [session propertydraft]
        session commitproperty
        session editproperty title
        session propertydraft {Temporary title}
        session cancelproperty
        session properties {*}$target
        ```

        Invalid edits raise a Tcl error and leave the editor open for correction. The recorder
        captures only the underlying mutation, such as `plot configure` or `waveform reset`.
        Use those commands directly for scripts that should run independently of the Inspector.

        The GUI and the session commands use the same ordered rows, choices and edit actions.
        A property can show a policy such as `auto` even when the corresponding `info` command
        reports an effective value. For example, the track Grid visibility row shows `gridpolicy`.
        Plot settings share choices with Preferences. Editing a plot changes that plot only.

        To extend the Inspector, add the target address to `session properties` and PropertyPath.
        Declare captions, editors and actions in the Session class constant `PropertySpec`.
        Additional `info` fields appear in command order and are read-only by default.
        A `preference` reference reuses the field type, caption and choices from `PreferenceSpec`.
        Use `@` for the plot type prefix and `label` for a shorter Inspector caption. A `policy`
        identifies the stored setting and adds `auto` to inherited enumeration choices.
        PrepareProperties handles live availability and lazy axis choices. ApplyProperty sends
        writable fields to the target's `configure` command unless an explicit action is specified.
        Keep validation and recording in the underlying commands.

        #### Resetting properties

        **Reset to defaults** below the table discards any uncommitted edit and resets the inspected
        target. The button appears for plots, editable axes and waveforms on all three plot types.
        The inspector stays on the same target even if the selection changes.

        | Target   | Command          | Restored settings                               | Preserved state                            |
        |----------|------------------|-------------------------------------------------|--------------------------------------------|
        | Plot     | `plot reset`     | Session plot preferences and crosshair defaults | Name, inheritance flag, axes and waveforms |
        | Waveform | `waveform reset` | Label, pen, visibility and coordinate policy    | Selection, vectors, axes and track         |
        | Axis     | `axis reset`     | Title, tick appearance, direction, linear range | Name, placement, kind and quantity key     |

        **Graph preferences · Reset to global preferences** still applies the current defaults once.
        Use **Follow global preferences** to resume inheritance. Plot reset leaves explicit waveform
        styles, custom labels and coordinate overrides intact.

        **Selected waveforms · Reset to defaults** acts on the whole selection, including waveforms
        on different tracks. The inspector resets just its pinned waveform. Both routes restore
        the current theme's automatic style on the existing pen and use the plot's label format.
        An empty selection or explicit empty list does nothing.

        From a fresh session at the repository root, try the following commands.

        ```tcl
        data open test/tran.raw
        set p {Plot 1}
        set a [waveform add $p {tran.raw plot0 v(vdd)}]
        set b [waveform add $p {tran.raw plot0 v(vdd)}]
        waveform configure $p $a -label Supply -color red
        waveform configure $p $b -linewidth 5
        waveform select $p [list $a $b]
        waveform reset $p
        waveform reset $p -waveforms [list $a]
        axis reset $p Voltage
        plot reset $p
        ```

        Axis reset is available in Properties and the console. Use `-track` for a local Y name.
        The axis returns to automatic limits and linear scale. Managed titles follow the current
        name again. Unused secondary default slots start hidden. Reset clears edit protection so
        automatic axes can be recycled on subsequent waveform removal. Manual axes remain manual.
        Reset never deletes or reallocates an axis.

        The session resolves the pinned target when the button is pressed. The waveform menu and
        command share ResetWaveforms. It checks all trace owners and pen assignments before writing,
        keeps rollback values only during the edit and clears override metadata after success.
        A missing trace, shared pen or externally named pen rejects the batch. The recorder stores
        explicit waveform names once, so replay does not depend on the selection.

        #### Crosshairs

        Open **Graph preferences · Properties...** to edit the crosshairs of one plot. The mode
        and closest format also appear in the graphtoolbar context menu. Changing either surface
        updates the other. Closest search settings can be prepared while another mode is active.

        | Inspector field          | Switch         | Meaning                                                         |
        |--------------------------|----------------|-----------------------------------------------------------------|
        | Crosshairs mode          | `-mode`        | `current`, `closest`, `none` (lines only) or `disabled`         |
        | Closest format           | `-format`      | Coordinate format supported by the current representation       |
        | Interpolate              | `-interpolate` | Include points between samples in the search                    |
        | Search halo (px)         | `-halo`        | Nonnegative search radius in pixels                             |
        | Single closest waveform  | `-single`      | Show one result overall or one for each visible waveform        |
        | Hide crosshair lines     | `-hide`        | Suppress the ordinary lines while closest markers are active    |

        The graphtoolbar owns these settings. The inspector queries `crosshairs formats` for the
        available choices. Cartesian graphs use `axis`. Polar plots also offer `complex`,
        `polar` and `polardegrees`. Smith charts offer `gamma`, `impedance`, `admittance`,
        `normalizedimpedance` and `normalizedadmittance` in addition to `axis`. The default search interpolates within
        10 pixels, shows one result and hides the ordinary lines. It is independent of Ctrl-click selection.

        ```tcl
        set p [lindex [plot list] 0]
        view crosshairs $p -mode closest -format axis -halo 20 -interpolate false
        view crosshairs $p -single false -hide false
        set settings [view crosshairs $p]
        dict get [plot info $p] crosshairs halo
        ```

        A single switch returns its value. Omitting all switches or submitting an update returns
        the complete six-field dictionary. An invalid batch leaves every field unchanged.
        Crosshair edits preserve plot inheritance. Only an explicit plot reset restores these
        local defaults. Navigation history is independent of crosshair settings.

        #### Waveform visibility

        Cartesian graphs, polar plots and Smith charts share the same visibility commands.
        **Selected waveforms · Hide** hides all active curves. Their legend entries remain
        available. Open **Selected waveforms · Show hidden** to restore one curve or choose
        **Show all**. The submenu works with an empty selection. Each entry includes the
        waveform name so identical labels on different tracks remain distinguishable.

        | Command            | Default targets      | Result                                    |
        |--------------------|----------------------|-------------------------------------------|
        | `waveform hide`    | Selected waveforms   | Names of newly hidden waveforms           |
        | `waveform show`    | All hidden waveforms | Names restored to normal                  |
        | `waveform hidden`  | Entire plot          | Hidden names in graph enumeration order   |

        Supply `-waveforms` to target a list of local names, including names from multiple tracks.
        An explicit empty list changes nothing. The entire list is checked before the first edit.
        A visible waveform keeps its selection when included in a show request. Selecting a hidden
        waveform explicitly makes it visible and active. The graph retains the vectors, pen, axes
        and track while the curve is hidden.

        ```tcl
        set p [lindex [plot list] 0]
        set source [data open test/tran.raw]
        set e [waveform add $p [list $source plot0 v(vdd)]]
        waveform select $p [list $e]
        waveform hide $p
        set hidden [waveform hidden $p]
        waveform show $p -waveforms $hidden
        ```

        The Inspector's **Hide waveform** field uses `waveform configure` with `-hideplot`.
        That option is also available on polar plots and Smith charts. Use `waveform hidden` to find hidden
        waveforms even when the plot legend itself is switched off.


        #### Moving waveforms between tracks

        In a Cartesian plot with multiple tracks, use **Selected waveforms · Move to track**.
        The submenu lists tracks in display order. Select any number of waveforms across tracks.
        A destination is disabled if every selected waveform is already there.

        Hold Ctrl or enable single-click selection, then press the left button on a curve.
        Release within five pixels to toggle
        selection. Once the pointer moves five pixels along either dimension, the drag takes over.
        A selected curve carries the selection. An unselected curve moves alone and leaves the
        selection intact. The outline identifies the destination and the hint counts only the
        waveforms that will move. Release over a track to commit. Escape, a gap or a release
        outside the tracks cancels the move. With selection mode off, plain drag zooms.

        ```tcl
        set p {Plot 1}
        set target [track add $p]
        waveform move $p -track $target -waveforms {line1 line2}
        waveform move $p -track track1
        ```

        Omit `-waveforms` to use the selection. The return value lists the waveforms that moved.
        Each keeps its name, pen, label, visibility, selection, X vector and shared X mapping.
        The destination supplies an automatic Y scale for each moved waveform. Waveforms already
        there keep their manual mappings. The recorder stores only changed names and the target.

        Use the interface commands to preview a move without synthesising pointer events.
        `waveform draginfo` returns an empty dictionary when idle. During a gesture it reports
        `state` (pending or dragging), `waveform`, `waveforms` and the candidate `track`.
        `waveform dragstart` enters the dragging state directly. Use `waveform dragcancel` to
        discard the preview or `waveform drop` to submit the same move as the menu.

        ```tcl
        waveform dragstart $p line1
        waveform dragto $p $target
        waveform draginfo $p
        waveform drop $p
        ```

        #### Waveform properties

        On any plot, select one waveform with Ctrl+click and open **Selected waveforms · Properties...**.
        Cartesian graphs also offer shared X and local Y axis lists.
        Changing either one affects only the inspected waveform, even if the selection
        later changes. Hide waveform keeps its legend entry. Clear selection to see the normal pen
        without the active highlight.

        Editing Label fixes the text across source renames and format changes. Turn on Follow trace
        label to regenerate it immediately. Turn it off to freeze the current text. Enter `auto` in
        a pen field or choose it in Symbol to resume automatic styling for that field. Line colour,
        symbol outline and symbol fill are independent. The inspector omits the internal pen name
        and override list. Use `waveform info` to query `pen` and `overrides`.
        The inspector edits one existing automatic pen. A shared pen or an externally named pen
        cannot be restyled through this command.

        For example, in a fresh session at the repository root:

        ```tcl
        data open test/tran.raw
        set p {Plot 1}
        set e [waveform add $p {tran.raw plot0 v(vdd)}]
        waveform configure $p $e -label Supply -color #2979ff -linewidth 3 -dashes {6 3}
        waveform configure $p $e -symbol circle -pixels 7 -outline #2979ff -fill {}
        waveform configure $p $e -followlabel true -color auto
        waveform info $p $e
        ```

        The inspector calls `waveform configure` through the session. The command resolves the plot
        and calls ConfigureWaveform. Only the successful command enters the recording. Automatic
        restyling and label refreshes add no commands and leave plot inheritance unchanged.

        ### Script editor

        Choose **View → Script editor** or run `panel show {Script editor}`. The editor starts hidden.
        Its initial position is to the right of the Console. Move it, undock it or hide it like any other
        panel. Closing the pane preserves the current document, cursor and undo stack for this session.
        Use `panel focus {Script editor}` to focus the text after showing the panel.

        **File** provides New (Ctrl+N), Open (Ctrl+O), Save (Ctrl+S) and Save As (Ctrl+Shift+S).
        The status bar shows the file name, an asterisk for unsaved edits, and the current line and
        column. New, Open and session close check for unsaved edits even when the pane is hidden.
        Choose Yes to save, No to discard or Cancel to keep editing. Open reads UTF-8. Save preserves
        the byte order mark, the first line-ending convention and the presence of a final newline.
        New files use LF. An explicit `editor saveas path` replaces that file without a file chooser.

        **Evaluate** runs the current buffer or the selected text synchronously. Only run trusted code.
        Both contexts run in the application interpreter and retain variables, procedures and completed
        changes after errors. Neither changes the current console context. Menu results appear in
        the console. Commands return the result or propagate the Tcl error. When Tcl reports a script
        line, the editor marks it relative to the start of the evaluated text.

        | Shortcut | Context and input | Application command |
        |---|---|---|
        | F5 | Application, entire buffer | `editor evaluate app` |
        | Shift+F5 | Evaluator, entire buffer | `editor evaluate evaluator` |
        | Ctrl+Enter | Application, selection | `editor evaluate app -selection` |
        | Ctrl+Shift+Enter | Evaluator, selection | `editor evaluate evaluator -selection` |

        The application target runs in `::app`. The evaluator target shares the namespace used by
        `session evaluate`, including `trace`, `derive` and `publish`. Editing is excluded from recordings.
        Public application mutations performed by scripts use the normal recorder once.

        ```tcl
        panel show {Script editor}
        editor set {set p [plot add -type graph]
        view autoscale $p}
        editor evaluate app
        editor find {plot add}
        editor replaceall autoscale reset
        editor undo
        ```

        **Edit** and the text context menu share Undo/Redo (Ctrl+Z/Y), Cut/Copy/Paste (Ctrl+X/C/V),
        Delete, Select All (Ctrl+A), Find (Ctrl+F), Find next/previous (F3/Shift+F3), Replace (Ctrl+H)
        and Go to line (Ctrl+G). Escape dismisses the search bar. Tab inserts spaces to the next
        tab stop or indents selected lines. Shift+Tab unindents. Indentation and Replace All each
        occupy one undo step. Text positions use Tk indices such as `1.0` or `insert` and range ends
        are exclusive. Searches default to case-insensitive literal matching with wrap. Use
        `editor find {^set\s+} -regexp true -case true -wrap false` for a case-sensitive regular
        expression. Replacement text is literal. `editor find` returns a matching index or an empty
        string. `editor replaceall` returns the replacement count.

        Post a menu with `menu post editor -section Evaluate`, inspect `menu entries` and invoke
        `menu invoke {{Evaluate script in application}}`. The pane must be visible for menu posting.

        **Preferences → Script editor** controls `editorFontFamily`, `editorFontSize` (0 follows
        the fixed-width font), `editorTabWidth`, `editorIndent`, `editorHighlight`, `editorNumbers`,
        `editorCurrent` and `editorWrap`. For example, `prefs set -editorTabWidth 2 -editorWrap true`.
        The bundled hl_tcl lexer uses the command registry and TkCon palette. Theme and font changes
        preserve edits. Global preferences contain no script text or document history.

        ### Embedded console settings

        Use `console configure` in the application context to inspect or change the eight settings
        shared by the console's **Prefs** menu and its right-click menu. The session has one
        embedded console, so there is no target argument. Use `::app::console` from another namespace.

        ```tcl
        set saved [console configure]
        console configure -commandhighlighting
        console configure -scrollbar left -showstatusbar false
        console configure -showmenubar false
        console configure {*}$saved
        ```

        | Option                 | TkCon menu entry      | Values     |
        |------------------------|-----------------------|------------|
        | `-bracehighlighting`    | Brace Highlighting    | Boolean    |
        | `-commandhighlighting`  | Command Highlighting  | Boolean    |
        | `-historysubstitution`  | History Substitution  | Boolean    |
        | `-hoterrors`            | Hot Errors            | Boolean    |
        | `-showmultiplematches`  | Show Multiple Matches | Boolean    |
        | `-showmenubar`          | Show Menubar          | Boolean    |
        | `-showstatusbar`        | Show Statusbar        | Boolean    |
        | `-scrollbar`            | Scrollbar             | left/right |

        Boolean queries return 0 or 1. Hiding the console menubar leaves the right-click menu
        available. Layout changes take effect immediately and preserve the Console pane's state.
        Use `panel show Console` to reveal the pane, `session context` to switch namespaces and
        `prefs set` for application fonts and theme.

        **Implementation.** TkCon owns the live values. The Session class maps public names to
        TkCon control variables in `ConsoleOptions`. After embedding, `InstallConsoleActions`
        connects both menus by their control variables. Tk sets the variable before invoking the
        callback, so `ConsolePreference` submits the selected value through `GuiAction` and
        `Execute`. Replaying the command sets that same value even if the initial state differs.

        `ConfigurationQuery` treats this as a settings command with zero address words. Reads
        bypass the recorder. Argparse validates an entire edit before `ConsoleSettings` updates
        variables and layout. One successful command produces one recording entry, including
        when it changes several settings. The application preference dictionary stays unchanged.

        Embedded close and exit shortcuts use `panel hide Console`. Restore the same input and
        history with `panel show Console`. Use `session close` to end the application session.

        ### Tree fitting and recursive navigation

        Alt+double-click (Option on Aqua) submits `data autofit` for every visible column.
        Replay measures the current contents again. A one-time fit pins Axis until automatic
        sizing is enabled again. Use the asterisk key to expand the focused subtree recursively.

        ```tcl
        data autofit {name type}
        data expand -path [list input.raw] -recursive true
        data collapse -path [list input.raw] -recursive true
        ```

        ### Console input and history

        Drive the editable suffix from a script or event callback while TkCon is waiting for input.
        When typing these operations in TkCon itself, schedule draft changes with `after idle` so
        they run after the prompt returns. An empty draft is distinct from an omitted argument.

        ```tcl
        console draft {plot list}
        console submit
        set entries [console history]
        console recall [lindex [dict keys $entries] end]
        console cancel
        ```

        History IDs refer to retained Tcl history. Recall only fills the draft unless `-execute true`
        is requested. Submit uses the active namespace, normal TkCon history, error handling and
        multiline processing. Results appear in the transcript. Only replayable application actions
        inside submitted scripts enter the recorder. Search is literal and returns empty on a miss.

        ### Console tools

        `console namespace` reads the active context or selects an existing absolute namespace.
        Use `::app::session context app` to return from a custom namespace. Load runs a trusted
        script there. Save writes a transcript, distinct from the replay commands in `record save`.
        Existing destinations require `-force true`. Omit the load path or use `console saveas`
        for native file selection.

        ```tcl
        console save output.txt -type stdout
        console select limit end-1c
        console copy
        console find warning -case false
        console zoom 12
        ```

        Selection uses Tk text indices and an exclusive end. Cut protects output. Paste uses
        TkCon's usual handling, including **execution of multiline clipboard input**. Find without
        arguments opens the search window. Use `console inspect` for context-sensitive viewers,
        `console error` for error details and `console packages` for the package manager.
        Console zoom affects the embedded fonts alone. The zoom shortcuts and direct edits are
        replayable. File contents, selections, clipboard contents and namespace changes are excluded.

        ### Navigating the property sheet

        `session propertyactive` returns a field key. Use `session propertysee` to reveal a
        row without starting an edit. Explicit activation cancels the current draft like a click.
        Read-only fields support both operations. The fixed headings use the Data tree's theme
        and height. Drag the right edge of either heading or use `session propertycolumn`
        to set its width in pixels. Value fills spare space until explicitly sized. Manual
        widths survive edits and theme changes. Displaying a new sheet remeasures both columns.
        Double-click the shared separator to fit Property or the right edge of Value to fit Value.
        This restores automatic sizing for that column only, just like `-width auto`. The width
        query returns the measured pixels before Value stretches into spare space.
        Alt+double-click (Option on Aqua) either heading or the table body to fit both
        columns at once, just like `session propertyautofit`.
        Navigation and table sizing are transient and excluded from recordings.

        ```tcl
        session properties plot {Plot 1}
        session propertyactivate title
        session propertysee plotgrid
        session propertycolumn property -width 150
        session propertycolumn property -width auto
        session propertyautofit
        session propertyview y scroll 1 pages
        session propertyview x moveto 0
        ```

        ### Tree viewport and clipboard

        `data xview` and `data yview` return the two visible fractions. The same syntax applies
        to `session propertyview x` and `session propertyview y`. Use `moveto` with a fraction or
        `scroll` with a signed count and `units` or `pages`. Tk selects or inverts rows in expanded
        branches, including rows outside the viewport. Copy uses Tk's visible columns and headings.
        These interface actions do not enter replay scripts.

        ```tcl
        data xview moveto 0
        data yview scroll -1 pages
        data selectall
        data copy
        data invert
        ```

        ### Inspecting graph points

        Supply integer pixels relative to the graph drawing widget. The origin is its upper
        left corner. The toolbar resolves the track and visible interaction axes at that point.
        `view coordinates` returns pixel, track and axes. Each axis record includes its ID,
        display label, dimension and transformed value. Points outside the plot or in track gaps
        return empty. `view closest` returns the RBC hit dictionary including name, x and y.
        Search defaults come from the plot's crosshair settings. A miss returns empty.

        ```tcl
        set p {Plot 1}
        set point [view coordinates $p 180 120]
        set hit [waveform identify $p 180 120 -halo 10 -interpolate true]
        if {$hit ne {}} {
            waveform select $p [list $hit] -mode toggle
        } else {
            waveform clear $p
        }
        view crosshairs $p -mode current
        view cursor $p 180 120
        view cursorinfo $p
        view clearcursor $p
        ```

        Select by resolved waveform name to keep recordings independent of plot size. A manual
        cursor uses the existing mode and marker styles without moving the system pointer. Motion
        or a mode change returns control to the mouse. Info reports the nearest hit for closest
        mode. Cursor placement and clearing are transient, unlike crosshair configuration.

        ### Vector export forms

        `plot exportdialog` waits for the modal form. Schedule automation before opening it.
        `plot exportinfo` returns empty when closed. Otherwise the result contains format and
        draft. EPS shares the ps form. PNG goes straight to a native file picker.

        ```tcl
        set p {Plot 1}
        after 0 [list apply {{p} {
            try {
                plot exportdraft $p {width 800 height 500 decorations true}
                plot exportaccept $p waveform.svg
            } finally {
                plot exportcancel $p
            }
        } ::app} $p]
        plot exportdialog $p svg
        ```

        Use `plot exportdraft $p` for the available fields, with keys matching the switches of
        `plot export` without leading dashes. Reset reads current graph settings. Accept with a
        file writes in the open form's format and can overwrite an existing destination. Omit
        the file to choose it interactively. Failed writes preserve the draft and restore graph
        settings. These interactions and output files are excluded from the recorder.

        ### Console calculations

        Each session starts with an empty `calculation` source. From the application prompt use
        `evaluate {script}` (short for `session evaluate {script}`) to run Tcl in a persistent
        evaluator namespace. Braces keep the application from interpreting the script first.
        For example, from the repository root in a fresh session:

        ```tcl
        data open test/tran.raw
        evaluate {
            set gain 2
            derive scaled {$gain * [trace tran.raw plot0 v(vdd)]} -type voltage
        }
        waveform add {Plot 1} {calculation scaled}
        ```

        For interactive work, enter the following commands one at a time. The prompt changes for
        subsequent input. Query it with `session context`. Variables and procedures persist across
        switches and are shared with `evaluate`.

        ```tcl
        session context evaluator
        derive original {[trace results scaled] / $gain}
        session context app
        trace list calculation
        ```

        Choose **Application context** or **Evaluator context** from the **Console** menu or
        right-click in the console. The radio buttons follow the current prompt, including changes
        made with `session context`. Switching keeps unfinished input in the console.

        In the evaluator, `trace source ?rawplot? name` returns a vector. Use the current file
        display name, including after renaming. Both `results` and `calculation` refer to the result
        source. Use `::app::trace` for application operations and `::trace` for Tcl tracing.

        Run `derive -help` or `publish -help` at the evaluator prompt. At the application prompt,
        use `evaluate {derive -help}` or `evaluate {publish -help}` without switching contexts.

        `derive` computes a snapshot. `publish` transfers an existing unowned vector to a new trace.
        Both add a tree row immediately and return its local trace name, whether entered directly
        or through `evaluate`. For example, use `set name [derive offset {1 + 2}]` followed by
        `trace results $name` to retrieve the vector. Standalone Evaluator methods return Trace objects.

        Supply an explicit axis when inference is ambiguous, for example
        `publish samples $v -axis {tran.raw plot0 time}`. Completed results survive a later script error.

        Use `-representation` with `derive` or `publish` to describe a result you computed yourself.
        This does not convert the data or enable automatic naming. Inspect the representation through
        `trace info` or the Properties page.

        #### Smith charts

        Select **Smith chart** in the Add pane menu or run `plot add -type smith`. The plot type
        is fixed for the lifetime of the pane. Internally PlotWindow creates an RBC polar widget
        with `-representation smith`. The application exposes `smith` in plot records and replay.

        **Graph preferences · Smith grid** selects the impedance grid, the admittance grid or
        both. The initial grid is impedance. Changing the grid preserves every plotted reflection
        coefficient Γ. Use **Complex input** separately to tell RBC what each complex sample means.

        | `-cdataformat` | Sample quantity           | Plotted Γ                   |
        |----------------|---------------------------|-----------------------------|
        | `gamma`        | Reflection coefficient    | Input unchanged (default)   |
        | `impedance`    | Impedance Z in ohms       | (Z − Z₀) / (Z + Z₀)         |
        | `admittance`   | Admittance Y in siemens   | (1 − Y Z₀) / (1 + Y Z₀)     |

        A complex trace creates one waveform and retains its X axis as the sweep parameter.
        Two real vectors always supply Γ. Choose `cartesian` for real and imaginary parts or
        `polar` for angle and magnitude. Set `smithDataCoordinates` (initially `cartesian`) and
        `smithAngleUnits` (initially `radians`) under Preferences · Plots · Smith. Smith angle units
        also control `view closest` for complex Γ, impedance and admittance input.
        The complex input switch is unavailable for real pairs.

        Set `smithGrid`, `smithDataFormat` and `smithZ0` in Preferences · Plots · Smith. Use the plot
        Inspector for a local change, including the reference impedance `-z0` (positive finite
        ohms, initially 50). The waveform Inspector accepts `auto` to follow the chart or a local
        value for each applicable setting. For Γ input, changing Z₀ affects physical readouts
        only. For Z and Y input it also changes the plotted Γ. `view closest` uses the matched
        waveform's Z₀ and reports Γ and the impedance and admittance where defined.

        ```tcl
        prefs set -smithDataCoordinates polar -smithAngleUnits degrees
        set chart [plot add -type smith]
        plot configure $chart -smithgrid admittance -cdataformat impedance -z0 50
        set line [waveform add $chart {ac.raw plot0 zin}]
        waveform configure $chart $line -z0 75
        waveform configure $chart $line -z0 auto
        ```

        Changing either Smith preference updates following Smith charts only. Polar plots use
        `polarDataCoordinates` and `polarAngleUnits` independently. Both plot types expose
        `-datacoordinates` and `-angleunits` on plots and applicable waveforms. An explicit
        waveform override survives a preference change. Use `auto` to follow the plot again.
        Plot reset and `plot inherit $chart true` resolve the latest defaults for that plot type.

        #### Polar coordinates for real pairs

        Set **Polar data coordinates** under Preferences · Plots · Polar to choose the default for new and
        following polar plots. Use **Graph preferences · Data coordinates** or the plot inspector
        to make a local change. As with other local plot settings, this disables preference inheritance
        for the whole plot. Each waveform can still follow its plot or use an explicit override.

        | Waveform setting | X vector              | Y vector               |
        |------------------|-----------------------|------------------------|
        | `auto`           | Follow the plot mode  | Follow the plot mode   |
        | `cartesian`      | Real component        | Imaginary component    |
        | `polar`          | Angle in chosen units | Radius                 |

        The initial plot mode is `cartesian`. The waveform inspector displays the policy. A single
        switch query returns that same policy. Use `waveform info` to inspect the current RBC mode.
        An explicit value remains pinned even if the plot currently uses the same mode.

        ```tcl
        prefs set -polarDataCoordinates cartesian
        set p [plot add -type polar]
        set raw [data open test/tran.raw]
        set e [waveform add $p [list $raw plot0 v(vdd)]]
        waveform configure $p $e -datacoordinates cartesian
        plot configure $p -datacoordinates polar
        waveform configure $p $e -datacoordinates auto
        dict get [waveform info $p $e] datacoordinates
        plot inherit $p true
        ```

        #### Polar angle units

        **Polar angle units** in Preferences · Plots · Polar defaults to `radians`. Choose `degrees` for
        angles such as 90 or 180. Set a plot default through **Graph preferences · Angle units**
        or the plot inspector. A waveform can inherit with `auto` or pin either unit independently
        of its coordinate mode. Resetting a waveform clears both overrides.

        With `-datacoordinates polar`, RBC interprets X in the selected units and Y as radius.
        Changing units reinterprets existing samples in place. Cartesian pairs and complex waveforms
        keep their geometry. Complex waveforms retain their sweep parameter and have no coordinate
        mode selector. All three input forms use the waveform's units for `view closest`. Read
        `angleUnits` alongside `angle` on the returned hit. Explicit crosshair display formats
        still select their own units.

        ```tcl
        prefs set -polarAngleUnits degrees
        plot configure $p -angleunits radians
        waveform configure $p $e -angleunits degrees
        waveform configure $p $e -angleunits auto
        waveform configure $p $e -angleunits
        dict get [waveform info $p $e] angleunits
        ```

        `phaseUnits` controls generation of phase samples. `polarAngleUnits` controls how polar
        plots interpret angles. For example, when using an existing degree-valued phase trace as X,
        select `degrees` even if new calculations now use radians. Neither option rewrites vectors.

        #### Plotting complex traces

        Dropping a complex trace, choosing **Add to graph** or running `waveform add` on a Cartesian
        graph plots linear magnitude and principal phase on the requested track.
        The returned list contains the two waveform names in that order. Real input still returns one
        name. Polar and Smith plots take the original complex trace as one waveform.
        Recording keeps the original single command.

        ```tcl
        set source [data open test/ac_multiplot.raw]
        set path [list $source plot0 v(1)]
        lassign [waveform add {Plot 1} $path] magnitude phase
        set item [waveform info {Plot 1} $magnitude]
        trace info [dict get $item xdata]
        trace info [dict get $item ydata]
        evaluate {derive kHz {[trace results {real(ac_multiplot.raw plot0 frequency)}] / 1000}}
        evaluate {derive doubled {2 * [trace results {mag(ac_multiplot.raw plot0 v(1))}]}}
        ```

        When the RAW frequency vector is complex, the first plot creates a shared calculation
        named `real(ac_multiplot.raw plot0 frequency)`. It holds the real coordinates and has no
        axis of its own. Magnitude and phase use that trace as their axis. Another waveform
        from the same RAW plot reuses it. A different plot has its own frequency trace.

        Real Y data with a complex RAW frequency axis uses the same calculation for X and adds
        just one waveform. The input retains its original axis. Inspect `waveform info` to see the
        actual plotted coordinates. Evaluator reads of the original frequency retain both components.
        Real axes require no conversion. For another complex axis, choose its real part, imaginary
        part, linear magnitude or phase in **Change axis...** or the Properties editor.

        A complex polar waveform uses the real and imaginary parts of each sample as its Cartesian
        coordinates. Its sweep is the associated real axis or the chosen projection of a complex
        axis. RBC receives the original vector through `-cdata` and the sweep through `-param`.
        The `param` value from `view closest` identifies the sweep position. In `waveform info`,
        `xdata` identifies the sweep trace and `ydata` identifies the complex trace. A polar
        plot alone does not generate a magnitude and phase pair.

        ```tcl
        set polar [plot add -type polar]
        set line [waveform add $polar $path]
        trace axis $path [list $source plot0 v(2)] -representation mag
        waveform info $polar $line
        trace axis $path default
        ```

        #### Independent X vectors

        Choose **Add to graph with X vector...** in the Data tab, then choose the destination
        plot and track. Filter the compatible vectors by path. For a complex vector select
        `real`, `imag`, `mag` or `ph`. The command defaults to `real` for complex input.
        Specifying a representation for real input is an error. Both vectors must be current
        and have the same sample count. Samples are paired by index without interpolation.

        ```tcl
        set p {Plot 1}
        set y {ac.raw plot0 v(1)}
        set x {ac.raw plot0 v(2)}
        waveform add $p $y -xvector $x -representation mag
        ```

        For complex Y data, both Cartesian projections use the chosen X vector. A complex polar
        or Smith waveform uses it as its sweep parameter. The original trace and the default axes
        of its calculated projections keep their associations. Read `xdata` in `waveform info`
        to find the effective coordinate. `followaxis` is false for a pinned copy, even when X
        equalled the configured axis at insertion. A compatible reload reconnects the binding.
        Losing the chosen input or reloading unequal sample counts removes the affected waveform.

        ```tcl
        waveform adddialog $p $y -track track1
        dialog filter *v(2)*
        dialog select $x
        dialog representation mag
        dialog accept
        ```

        The chooser resolves live paths on acceptance. Only the resulting `waveform add` enters
        the recording. Use `dialog cancel` to abandon the insertion.

        #### Units of automatic phase projections

        **New phase projections** in Preferences · Plots · General controls the units of automatic phase
        results. The default `degrees` produces `ph(...)`. Choosing `radians` produces `phRad(...)`.
        Both use representation `ph`. The names are generated calculation names, not evaluator
        functions. The projection cache includes the units, so returning to an earlier preference
        reuses the corresponding current result, even after a rename.

        ```tcl
        prefs set -phaseUnits radians
        lassign [waveform add {Plot 1} $path] magnitude phase
        set result [dict get [waveform info {Plot 1} $phase] ydata]
        dict get [trace info $result] phaseunits
        prefs set -phaseUnits degrees
        ```

        Changing the preference leaves existing vectors, plots and dependent calculations intact.
        A complex X axis chosen with `-representation ph` captures the units at selection time,
        even before plotting. Read `axisphaseunits` in `trace info` and reselect the axis to adopt
        another unit. The preference never converts real angle input to RBC, changes a complex
        polar binding or modifies expressions passed to `derive` or `publish`.

        Automatic results retain the physical type of their input. For example, the phase of a
        voltage has type `voltage`, number type `real` and representation `ph`. Magnitude uses
        `mag` and the frequency coordinate uses `real`. Imported traces use `default`.

        All generated calculations support ordinary renaming, deletion and subsequent expressions.
        The data tree shows the stored name used in evaluator scripts.
        Stored names wrap the full Tcl list path in `real(...)`, `imag(...)`, `mag(...)`, `ph(...)` or `phRad(...)`.
        The full legend shows `calculation · mag(ac_multiplot.raw · plot0 · v(1))`. Plot and short labels
        show `mag(plot0 · v(1))` and `mag(v(1))`. Occupied names get a suffix starting at `#2`.
        Use the waveform's `xdata` and `ydata` paths for scripts when names collide.

        Repeated additions reuse current results by input identity, operation and phase units. Renaming an input
        updates automatic names. A manual rename keeps its chosen name and ordinary label formatting.
        Removing one result allows the next addition to recreate just that component. Reload invalidates
        results like other calculations. A subsequent addition creates fresh results alongside stale ones.

        #### Stale calculations

        Each calculation remembers the files read through `trace` during its derivation, including
        the expression inputs of earlier results. An arbitrary vector
        passed to `publish` or a vector command saved before `derive` carries no history of its own.

        A successful reload (even with unchanged names or sample counts) or removal marks dependent
        calculations **Stale** in the tree and removes their plotted waveforms. Renaming a source or
        failing to read a replacement file leaves results current. A surviving axis keeps its path for
        inspection. A missing axis leaves the cell blank.

        Check `dict get [trace info {calculation scaled}] stale` in the application console. Stale
        samples are still readable through `evaluate {[trace results scaled] range 0 end}`. Plotting
        and deriving from stale inputs are blocked. Rename or remove a stale result to reuse its name.

        #### Renaming a calculation

        Choose **Rename trace...** on a calculation row or run
        `trace rename {calculation scaled} {scaled output}`. Use `::app::trace rename` in the evaluator
        context. File traces keep their imported names. Both stale and current results accept a nonblank
        name unique within the calculation source. The same vector, axis associations and plotted waveforms
        survive. Use the new name in subsequent expressions, for example `[trace results {scaled output}]`.
        Existing scripts are unchanged.

        #### Removing a calculation

        Right-click a calculated trace and choose **Remove trace**, or run
        `trace remove {calculation scaled}` at the application prompt. In the evaluator context use
        `::app::trace remove {calculation scaled}`. This action is disabled for file traces.

        Removal releases the vector and removes every plotted copy, including copies on other tabs,
        hidden plots and floating windows. Other calculations keep their saved samples. If the deleted
        trace supplied an axis override, a compatible default replaces it. Waveforms with no usable
        replacement are removed. Reusing a name creates a new trace and leaves old references detached.

        The recorder saves one removal by path. The result must already exist at that point in replay
        because evaluator scripts are not recorded.

        #### Axis compatibility

        The display axis can change without changing calculated samples. For example, given two CSV
        files with the same number of rows:

        ```tcl
        evaluate {derive scaled {[trace input.csv voltage] * 2} -axis {reference.csv time}}
        set info [trace info {calculation scaled}]
        list [dict get $info stale] [dict get $info axisstatus]
        ```

        Reloading `input.csv` invalidates the calculation. Reloading only `reference.csv` keeps the
        calculation current. A compatible axis of matching length keeps the waveform plotted.
        An unavailable, stale, incompatible or mismatched axis removes the waveform and blocks plotting
        until the axis is usable. A removed axis stays unassigned even if its name reappears.
        The tree keeps the full path of a surviving axis. Use `trace info` to inspect compatibility.

        Changing the model's `-axis` leaves sample dependencies intact. A current result can be
        plotted again with a compatible axis without recomputation. Reassigning the axis of a stale
        result cannot make it current.

        Evaluation runs synchronously in the application interpreter. Run only trusted commands.
        The action recorder skips context changes and evaluator scripts. Recreate any required
        calculations before replaying plot commands that reference them.

        ### Action recording and replay

        Start with a fresh window to record a complete workflow. Choose Start in the Record menu or run
        `record start` in TkCon. Use Stop before saving. Replay the script in an equivalent starting session.

        ```tcl
        record start
        set source [data open test/tran.raw]
        set scope [plot add -type graph]
        waveform add $scope [list $source plot0 v(vdd)]
        record stop
        record save session.tcl
        ```

        In a fresh session, run `source -encoding utf-8 session.tcl`. Paths to input files are absolute.
        The script uses `::app` commands and can also be sourced outside the console after GUI startup.
        Only run replay scripts from trusted sources. They are executable Tcl programs.

        ``` -caption {Recording and replay} diagram
          +---------------+       +----------------+       +-----------------+
          | GUI callbacks |       | TkCon commands |       | Replay script   |
          +-------+-------+       +--------+-------+       +--------+--------+
                  |                        |                        |
                  +------------------------+------------------------+
                                           |
                                           v
                                  +--------+--------+
                                  | Session Execute |
                                  +--------+--------+
                                           |
                                           v
                                  +--------+--------+
                                  | Tcl ensembles   |
                                  +--------+--------+
                                           |
                                           v
          +----------------+      +--------+--------+
          | Native actions |----->| Model and GUI   |
          +-------+--------+      +--------+--------+
                  |                        |
                  | committed events       | successful commands
                  v                        v
          +-------+--------+      +--------+--------+      +-----------------+
          | Event handlers |----->| Session recorder|----->| Saved Tcl file  |
          +----------------+      +-----------------+      +-----------------+
        ```

        The `Session` class owns the recording buffer and execution guard. GUI callbacks resolve objects
        to literal names, then pass the same arguments as the console to `Execute`. Only a successful outer
        mutation appends a command. Queries, help, recorder controls, session closure, opening the preferences
        dialog and file exports stay out of the buffer. A submitted preference change is a mutation.

        ### Application actions and widget notifications

        A menu callback can submit an edit before it happens. The session supplies the constructor
        prefix `-actioncommand` to both panels. [PlotsPanel] passes it to each [PlotWindow]. The window
        calls `Action` only at the gesture boundary. Its prefix receives the window, the requested
        operation and its local arguments. `Session PlotAction` resolves the current pane title, axis
        name and track when the user commits the edit. A standalone window runs the local method.
        Once a host accepts a request, it owns the result even if it returns an empty string or an error.

        For example, **Show grid** passes `configure -plotgrid on` to the host when enabling the grid.
        The inspector already knows the public option from its row. Both routes enter `Execute` with
        the arguments of the same command.

        ```tcl
        plot configure {Plot 1} -plotgrid on
        ```

        The ensemble validates the option and calls the window setter directly. Calling `Action`
        inside that setter would re-enter the command. The resulting plot notification refreshes
        the inspector. Only `Execute` appends the command. For scripted changes use the public
        ensembles. Direct widget setters can emit notifications without producing a replay command.

        | Gesture                         | Submission route                       | Recorded operation                       |
        |---------------------------------|----------------------------------------|------------------------------------------|
        | Graph preferences and reset     | PlotAction or inspector                | plot configure, inherit or reset         |
        | Track separator drag            | SampleWindow compares native sizes     | track configure                          |
        | Track scrollbar                 | PlotAction submits track view          | None, viewport only                      |
        | Track and manual axis menus     | PlotAction with live names             | track add/remove, axis add/remove/rename |
        | Click selection and clearing    | PlotAction with hit test result        | waveform select or clear                 |
        | Ctrl+drag or Move to track      | PlotAction with resolved targets       | waveform move                            |
        | Selected waveforms menu         | PlotAction with explicit waveforms     | waveform axis, reset, hide, show, remove |
        | Source or result name           | RenameItem from either editor          | data rename or trace rename              |
        | Trace axis                      | SetTraceAxis from dialog or inspector  | trace axis                               |
        | File and calculated result menu | Session callbacks with live paths      | data reload/remove or trace remove       |
        | Tree toolbar                    | DataPanel prefix with live fold state  | data expand or collapse                  |
        | Add to graph with X vector      | AddWithX on chooser acceptance         | waveform add with -xvector               |
        | Trace destination or drop       | PlotTrace with resolved destination    | waveform add                             |
        | Properties request              | RequestProperties                      | None, inspection only                    |

        Selection toggles record the final selection. Explicit clearing records `waveform clear`.
        Hide and show commands record the names that actually changed, even for an implicit
        selection or Show all. A visibility command with no changed targets adds no entry.
        Removing selected waveforms captures their names before deletion. Changes to selection or
        ranges caused by the same operation become the new baseline. A rejected edit leaves no entry.

        ### Observing native gestures

        A tree disclosure click, a splitlayout gesture or a built-in graphtoolbar action can finish
        inside the widget. For example, the tree open and close bindings report individual branches.
        Independent widget operations have already happened when the session observes them. Translate their
        notifications into commands without executing them again. Each layout keeps a local index from frames
        to titles and from split IDs to a descendant title and ancestor level. This preserves the old identity
        across removal, movement and rename. An Add pane event precedes the graph factory. The session waits
        for `<<PlotsPanelGraphAdded>>` with the leaf and window before recording the graph type. Dock events
        omit the target. Use the resulting sibling order and proportions to recover the placement.

        For native legend clicks, `SampleWindow` reads the selected and hidden names together.
        Graphtoolbar owns the state. The recorder retains only the preceding snapshot for comparison.
        `RecordLegend` emits visibility changes before any remaining selection change. A click that
        takes an active waveform to hidden therefore records one `waveform hide`. Restoring it
        records `waveform show` even when the active selection stays empty. A transition directly
        from hidden to active needs only `waveform select`. Multiple queued clicks between samples
        reproduce the final state.

        Graphtoolbar queues navigation, legend and crosshair notifications. On
        `<<GraphtoolbarCrosshairsChanged>>`, refresh the inspector and compare the current settings
        with the recording baseline. Record the changed fields together in one `view crosshairs`
        command. Updating the baseline after a command or plot reset suppresses queued echoes.
        The same comparison runs before recording another command and when reading, stopping or
        saving the buffer. Several changes between observations can collapse into one command.
        Replays reproduce axis ranges independently of the navigation history.

        The recording contains actions since Start or Clear. It does not serialize the initial layout, input
        samples, arbitrary Tcl code, native window gestures or custom widget contents. Keep the starting
        titles, preferences and input files consistent. A script stops at the first Tcl error and leaves
        earlier actions in place. A new recording replaces the old buffer.

        ### Dropping a waveform onto a track

        Suppose the source is named `tran.raw`, its RAW plot is `plot0`, and the destination is an existing
        track named `track2` in `Plot 1`. Dropping the waveform, choosing the same destination in the tree
        menu and typing the following command all create the same waveform.

        ```tcl
        waveform add {Plot 1} {tran.raw plot0 v(vdd)} -track track2
        ```

        1. **Collect the destination.** `Session TraceDrag` handles the threshold and cursor. On release,
           `FindDropTarget` uses the final pointer position to identify the graph and track. An invalid
           drop ends here. The context menu already knows the destination and skips hit testing.
        2. **Translate the GUI choice.** Both callbacks call `Session PlotTrace`. It finds the pane title
           with `locate` and `header`. The `TraceArguments` helper builds one path or an ordered list of paths.
           Changing the legend label format therefore has no effect on the recorded path. It then calls
           `my GuiAction waveform add {Plot 1} {tran.raw plot0 v(vdd)} -track track2`.
        3. **Enter the shared execution point.** `GuiAction` calls `Session Execute`. TkCon and
           replay enter through the `::app::waveform` alias and `commands::Invoke`, which supplies the owning
           session and forwards the same words to `Execute`. While recording, the session first collects
           earlier tab and graph changes, then sets `Executing` and invokes the waveform ensemble.
        4. **Resolve and validate.** The `waveform add` handler resolves the destination window,
           track and all trace paths. `Session PlotTraces` checks the axes and asks the evaluator
           for any needed projections. A shared X vector is resolved once for the entire request.
        5. **Update the plot.** For each result, `PlotTraces` builds the label and calls
           `PlotWindow addWaveform`, which obtains the vectors, selects both scales and creates
           the pen and RBC element. The panel handles `<<PlotWindowTraceAdded>>` according to
           the followTrace preference. The session supplies the focus exception for console input.
        6. **Finish the command.** On success, `Execute` appends one command while recording and returns
           the waveform name or ordered list. On error, it propagates the error without appending the command. In either
           case the recording guard is released and the baseline refreshed. `GuiAction` reports the error
           once at the GUI boundary. The drag handler restores the cursor in its own cleanup.
           Saving the successful operation produces this script line.

        ```tcl
        ::app::waveform add {Plot 1} {tran.raw plot0 v(vdd)} -track track2
        ```

        ### Error reporting convention

        Report a failure once, where the interactive action ends. The model, ensembles and `Execute`
        propagate Tcl errors. After cleanup use `return -options $options $message` to preserve
        `-errorcode` and `-errorinfo`. A script can catch a failure without opening the console.
        An uncaught replay error stops the script. Earlier successful operations remain in effect.

        | Origin                   | Handler                  | User feedback                                          | Recorded     |
        |--------------------------|--------------------------|--------------------------------------------------------|--------------|
        | Model or widget API      | Calling script           | Return a Tcl error to the caller                       | No           |
        | Caught command error     | Script or replay caller  | Caller chooses how to recover                          | No           |
        | Uncaught prompt error    | TkCon EvalCmd            | One console diagnostic                                 | No           |
        | Menu, button or drop     | Session GuiAction        | One console diagnostic                                 | Success only |
        | Source or trace rename   | DataPanel SubmitName     | Keep rejected draft on Enter and report why            | Success only |
        | Tab or plot title        | PlotsPanel ValidateTitle | Reject the edit and report why                         | Success only |
        | Preferences              | PreferencesWindow Apply  | Keep the draft and report why                          | Changes only |
        | Modal form               | ModalDialog accept       | Keep the draft and show the reason inline and in TkCon | Success only |
        | Binding or timer error   | Session BackgroundError  | Console diagnostic with stack details                  | No           |
        | Automatic console reveal | Session RevealConsole    | Restore the hidden pane without selecting it           | No           |
        | Cancel or Escape         | Initiating widget        | Discard the draft silently                             | No           |

        Use `my GuiAction` for a session callback that can finish after reporting a failure.
        Editors that must distinguish rejection from an empty result call `my Execute` through their
        apply callback and handle the error locally. Use `puts stderr` for a short validation message.
        Keep confirmation prompts for decisions that need an answer. Do not open a second dialog to
        report an error.

        TkCon's embedded `-errorcommand` runs after an error or nonempty stderr output. It restores
        the hidden console in its last docked or floating state. Ordinary stdout leaves it hidden.
        The reveal preserves the active editor and grab. With TkCon hot errors enabled, click a command
        or background error to inspect its stack. Simple validation messages have no stack link.

        The session installs an `interp bgerror` handler for uncaught callbacks in the application
        interpreter. Closing the session restores the previous handler if the session still owns it.
        Explicitly handled errors must not be raised again from a GUI callback.

        ### Choosing a route for a new feature

        Start with the public command and its arguments. Keep widget behavior in the owning class and
        put parsing, name resolution and validation in the ensemble handler. Declare the operation and
        its kind in `Register`. Document its arguments in Ruff and argparse. Then choose who initiates the edit.

        * **Application callback before the edit.** Collect the accepted dialog values or menu choice,
          translate internal references into public names and call `my GuiAction` with separate Tcl words.
          Leave cancellation in the callback. Let `Execute` record the successful change once.
          For a new plot gesture, add the translation to `PlotAction` and keep a standalone implementation
          in the widget. For a tree edit, reuse the session callback from the inspector. Test both paths
          with recording disabled as well as enabled.
        * **Widget notification after the edit.** A sash drag has already changed the split. In
          `LayoutChanged`, use the previous layout index to identify the split and record its final
          weights as a proportions command. Calling `Execute` here would apply the edit a second time.
          Ignore events during command execution and compare queued changes with the saved baseline.
        * **Read-only operation.** Declare a pure read as `query`. For a command that also accepts
          edits, use `configuration` and test both forms. Keep the classification in the registration
          and argument handling code so `Execute` can apply one policy across all groups.

        In `sessionIntegration.test`, check the typed command and the GUI action, assert one recorded
        change and replay it in a fresh session with the same inputs. Check the resulting widget state
        and verify that cancellation and invalid arguments leave the recording unchanged.

        ### Building the manual

        Install Ruff and Tcllib (fileutil) for the Tcl interpreter used by make. Install the Python
        packages in one environment. Set `DOC_PYTHON` to its interpreter path if `python` uses a
        different environment. Put an SVG-capable ditaa on PATH for diagrams.

        ```sh
        python -m pip install sphinx sphinx-rtd-theme
        make doc
        ```

        Ruff writes reStructuredText into `docs/sphinx` and nroff pages into `docs`. Sphinx builds
        the Read the Docs site in `docs` using `_static/manual.css`. Open `docs/index.html` to read it.

        ### Modal dialogs

        [ModalDialog] owns the input widgets, focus, grab and validation feedback. The caller supplies a
        specification and a command prefix. Put application validation and changes in that callback.
        Selection IDs are independent of visible labels, so different plots can share a title.

        ```tcl
        set spec [dict create type selection title {Select axes} choices {x Time y Voltage} initial {y}]
        ModalDialog .axes -spec $spec -applycommand [namespace code {my UseAxes}]
        .axes show
        ```

        Selection forms use [FilteredList]. Set `filter false` in the specification to omit
        the search box. Matching ignores case. Plain text matches anywhere in a label. With
        `*` (zero or more characters) or `?` (one character), the pattern matches the whole
        label. Brackets and backslashes are literal, so `bus[3]` finds that exact bus index.
        An empty pattern restores all choices. Filtering preserves selections outside the
        visible set. The bulk buttons affect visible rows only. Use `dialog draft {}` to clear
        the entire selection. The Inspector uses the same matching rules.

        #### Inspecting and operating a form

        The `dialog` ensemble follows the current grab within the session. It handles application
        forms opened by a menu or command, including forms on floating plots. When forms are
        nested, closing the inner one restores the previous grab. Preferences use `prefs`.
        Native file choosers, TkCon windows and Graphtoolbar export dialogs have their own APIs.

        | Command                                 | Effect                                                     |
        |-----------------------------------------|------------------------------------------------------------|
        | `dialog info`                           | Read the form, or an empty dictionary when idle            |
        | `dialog filter ?pattern?`               | Read or set the label filter                               |
        | `dialog visible`                        | Read matching keys and labels in display order             |
        | `dialog representation ?value?`         | Read or set the secondary choice when available            |
        | `dialog representationfilter ?pattern?` | Read or set the secondary filter                           |
        | `dialog representationchoices`          | List matching representations in display order             |
        | `dialog choices`                        | Read choice keys and labels in display order               |
        | `dialog remember ?boolean?`             | Read or set the optional Remember this choice checkbox     |
        | `dialog draft ?value?`                  | Read or replace text or the complete list of selected keys |
        | `dialog select key`                     | Replace the selection with one key                         |
        | `dialog toggle key`                     | Toggle one key, respecting the selection mode              |
        | `dialog selectall`                      | Select all visible keys in multiple mode                   |
        | `dialog clear`                          | Clear visible keys in multiple mode or the single choice   |
        | `dialog accept`                         | Run the OK callback and close on success                   |
        | `dialog cancel`                         | Discard the form without applying it. Safe when idle       |

        `dialog info` returns `type`, `title`, `label`, `draft`, `message`, `oktext` and `canceltext`.
        A choice form reports a single value, `choices`, `filter`, `visible` and, when enabled,
        `remember`. Use `dialog select` or `dialog draft` for its value. Toggle and bulk operations
        apply only to list forms. A selection form also reports `multiple`, `choices`, `filter` and `visible`. Forms
        with a secondary selector report `representations` and the current `representation`.  Use the dictionary keys
        to select rows, since labels may repeat. A selection draft is always a list of keys in display order, even for
        one choice. Invalid keys and excess choices leave the previous selection intact.

        The two representation search commands require an enabled selector. They work even
        with the dropdown closed. Searches ignore case and match substrings, or the whole value
        when the pattern contains `*` or `?`. Filtering leaves the selected vector, its staged
        representation and the main list filter unchanged. Searches never enter the recording.
        For example, after selecting a complex axis with the default representations,

        ```tcl
        dialog representationfilter *ag
        dialog representationchoices
        # Returns imag mag
        dialog representationfilter {}
        dialog representation imag
        ```

        With a compatible CSV source already loaded, choose a trace as follows.

        ```tcl
        trace editaxis {sample.csv signal}
        set choices [dialog choices]
        dialog select {sample.csv time}
        dialog accept
        ```

        Use `dialog select default` to restore the default axis. The picker keeps its opening
        paths as keys and resolves the original objects at submission. A rename therefore uses the
        new path in the recording. Removing a candidate and reusing its name cannot redirect the edit.

        For an existing axis, submit literal text instead.

        ```tcl
        axis editname {Plot 1} Power
        dialog draft {Drain power}
        if {[catch {dialog accept} reason]} {
            puts [dict get [dialog info] message]
            dialog cancel
        }
        ```

        A failed callback leaves the draft and grab intact. The OK button reports the error to
        TkCon. The command raises it to the caller. Both display the same inline message.
        Only successful underlying operations such as `trace axis` and `axis rename` enter the
        recording. For new selection forms, supply public keys and keep object references in
        the callback. The dialog owns the live draft and the session needs no copy.

        ### Preference flow

        The session specification groups fields into pages. A page can contain a `sections` list of
        name, title and field triples. PreferencesWindow renders these as top tabs within the page.
        Session flattens their fields in declaration order for validation and propagation. All sections
        share one draft and preference names remain unique across the entire dialog.

        A field supplies a default and type, and can
        name several session actions and widget targets. The same definitions drive the dialog, argument
        validation and initial widget options. To add a field, choose its editor through its type and
        route it to the component that owns the setting. Use a values provider for dynamic choices.

        Preferences uses [FilterCombobox] for enums and strings with a values provider. For
        example, open Appearance and type part of a family name in either font field. Matching
        ignores case. Use `*` and `?` for wildcard searches. Up and Down move between matches.
        Return chooses a match and Escape dismisses the list. Tab dismisses it and moves focus.
        Only a chosen value reaches `prefs draft`. Apply or OK commits that draft. Cancel discards
        staged changes, and Restore defaults refreshes the controls without applying them.

        Both font fields share one call to `Session fontFamilies` per opening. A family missing
        from the refreshed list remains visible until another value is selected. Raising a visible
        Preferences window preserves pending choices.

        Two methods on the session class prepare the schema during initialisation. The call
        `Session preferenceFields $pages` indexes fields by key and checks for duplicates.
        `Session preferenceArguments $fields` builds the argparse definition for partial updates.
        Keep defaults out of this parser so changing one field preserves the remaining values.

        [PreferencesWindow] edits a draft. Apply and OK pass option/value pairs to the session, which
        validates the request, stores changed values, runs each affected action once and then configures
        each affected widget. Programmatic writes use the same path. A failure during propagation does
        not roll back earlier changes. Reopening the dialog reloads the committed values.

        ### Global preferences

        Choose **File → Preferences...** and use the **File** button in the dialog.
        Use `menu post prefs` to open the same themed menu from the console.
        **Save as defaults** applies the draft and saves it for future launches.
        **Reload saved** replaces both current settings and the draft. **Export...** applies
        the draft and saves a separate file. **Import...** reads one without changing the
        location used at startup. Cancelling a file picker preserves the draft. A failed write
        leaves the applied settings in the session and reports the error in the console.

        Apply, OK and `prefs set` affect the running session. To remove saved overrides, choose
        **Restore defaults** followed by **Save as defaults**, or run `prefs reset` then `prefs save`.
        The application never writes settings on exit. With multiple instances the last explicit save wins.

        | Command                  | Effect                                                        |
        |--------------------------|---------------------------------------------------------------|
        | `prefs directory`        | Read the configuration directory without creating it.          |
        | `prefs path`             | Read the full path of the global preferences file.              |
        | `prefs save ?file?`      | Save committed values. An explicit path exports a copy.         |
        | `prefs load ?file?`      | Load global defaults or import the specified file.              |

        ```tcl
        prefs set -theme light -fontSize 12
        prefs save
        prefs save [file join [pwd] presentation.dict]
        prefs load
        ```

        When editing an open draft, run `prefs apply` before `prefs save` to match the dialog.
        Saving never enters a recording. Loading records only the resulting `prefs set` changes.
        Existing local plot overrides remain in effect. Startup geometry applies to the next window.

        The package and standalone executable share the following per-user locations.

        | Platform       | Default preferences file                                              |
        |----------------|-----------------------------------------------------------------------|
        | Windows        | `%APPDATA%/SpiceTraceSurfer/preferences.dict`                          |
        | Linux and Unix | `$XDG_CONFIG_HOME/spicetracesurfer/preferences.dict`                   |
        | macOS          | `~/Library/Application Support/SpiceTraceSurfer/preferences.dict`       |

        An unset, empty or relative XDG directory selects `~/.config`. The Windows fallback is
        `AppData/Roaming` under the home directory. Pass `-configdir directory` or `-noconfig`
        to `::spicetracesurfer::launchGui` or the Session constructor to override this behaviour.
        With `-noconfig`, directory and path queries return empty strings. Explicit files still work.

        Each file is a UTF-8 Tcl dictionary with `version 1` and a `preferences` dictionary of
        differences from factory defaults. Settings are read as data. Other fields retain their
        factory values, including runtime renderer defaults. Startup skips invalid or unknown fields
        with a console diagnostic and tolerates a missing file. An explicit load requires a readable,
        supported file and validates all recognised fields before applying changes. Unknown keys
        are ignored. Saving replaces the file via a temporary file in the destination directory.

        ### Preferences window commands

        The controls and `prefs draft` share the window's draft variables. The session holds
        committed preferences. Read those with `prefs get`, including while editing a draft.

        | Command                        | Effect                                                         |
        |--------------------------------|----------------------------------------------------------------|
        | `prefs visible`                | Report whether the window is open without creating it.         |
        | `prefs pages`                  | List nonempty pages in specification order.                    |
        | `prefs show`                   | Open with committed values or raise and retain pending edits.  |
        | `prefs page ?name?`            | Select a page or read the selected name.                       |
        | `prefs sections page`          | List top tabs without opening the window.                      |
        | `prefs section ?name?`         | Query or select a top tab on the active page.                  |
        | `prefs draft`                  | Read every field, including unfinished input.                  |
        | `prefs draft -fontSize`        | Read one field.                                                |
        | `prefs draft -fontSize 12`     | Validate and stage one or more option/value pairs.             |
        | `prefs filter field ?pattern?` | Read or set a dropdown filter. Use {} to clear it.             |
        | `prefs choices field`          | List matching values in display order.                         |
        | `prefs defaults`               | Restore draft defaults. Use `prefs reset` to commit directly.  |
        | `prefs apply`                  | Commit the draft and keep editing.                             |
        | `prefs accept`                 | Commit the draft and close on success.                         |
        | `prefs hide`                   | Discard pending edits and close. Safe when already closed.     |

        On Plots, General holds shared settings such as visibility, grid, renderer and labels.
        Graph holds Cartesian track controls. Polar and Smith hold their own input and legend settings.
        Section selection follows the live notebook. A page without sections returns an empty name.
        Navigation is transient. Accept or Apply records only the changed preferences.

        ```tcl
        prefs sections plots
        prefs show
        prefs page plots
        prefs section graph
        prefs draft -graphLegendPosition bottom -graphLegendRows 1
        prefs section smith
        prefs draft -smithLegendPosition ne
        prefs accept
        ```

        Use the exact switch from `prefs draft` for each enum or provider-backed field. Filters
        are local to each field, including those on other pages. A search leaves the draft, page,
        focus and grab unchanged. An empty result is an empty list. Staging a value clears that
        field's filter. Only committed changes enter the recording.

        Page selection, filtering, draft operations and submission require an open dialog. The modal grab
        directs input to Preferences, so run the sequence from a script or a single TkCon block.

        ```tcl
        prefs show
        prefs page appearance
        prefs filter -fixedFontFamily *mono*
        set matches [prefs choices -fixedFontFamily]
        if {[llength $matches]} {
            prefs draft -fixedFontFamily [lindex $matches 0]
        }
        prefs draft -fontSize 12 -fixedFontSize 11
        prefs apply
        prefs draft -fontSize 14
        prefs hide
        prefs get -key fontSize
        ```

        This leaves the interface font size at 12. The draft parser shares the switches and
        validation rules of `prefs set`. A rejected batch changes no fields. Apply and OK validate
        the full draft, including text typed into controls. A command error propagates to the
        caller. A button reports the error in TkCon. Both leave the rejected draft open.

        Only changed values from a successful submission produce a recorded `prefs set`.
        Keep draft writes classified as interface actions even though they support query syntax.
        This lets the nested submission reach the recorder exactly once.

        ### Graph preference inheritance

        [PlotsPanel] and [PlotWindow] both use the [PlotPreferences] mixin.
        Each panel keeps the defaults. Each plot window owns its inheritance flag and current values. New graphs
        receive all defaults. Later changes reach following graphs even on inactive tabs or in hidden or
        floating panes. Renaming a pane preserves its inheritance flag. Enabling title display later
        uses the latest name. A rename records only `plot rename`.

        A local preference edit stops propagation for the entire graph. Reset copies the current defaults once
        and leaves the flag unchanged. Enabling inheritance copies them and resumes propagation. Direct
        RBC calls bypass this policy. Use the plot window properties for edits that should stop
        inheritance. Theme changes, automatic pen colours and named fonts remain independent of this flag.

        #### Screen renderer

        Choose **Screen renderer** under Preferences · Plots · General. For a single plot,
        edit **Renderer** in the Inspector or use `plot configure $p -renderer native` for native drawing.
        The choice applies to the whole graph, including every track. Cartesian, polar and
        Smith plots all support the same presets. The graph, its waveforms and its current
        view stay in place when the renderer changes.

        | Preset          | Screen rendering behaviour                                      |
        |-----------------|-----------------------------------------------------------------|
        | `default`       | Restore the renderer and antialiasing saved at plot creation.   |
        | `native`        | Use native drawing. The antialias option has no visible effect. |
        | `cairo-default` | Use Cairo with the backend's default antialiasing.              |
        | `cairo-none`    | Use Cairo with antialiasing disabled.                           |
        | `cairo-gray`    | Request grayscale coverage antialiasing.                        |
        | `cairo-fast`    | Request the Cairo fast quality hint.                            |
        | `cairo-good`    | Request the Cairo good quality hint.                            |
        | `cairo-best`    | Request the Cairo best quality hint.                            |

        Startup and Restore defaults select `cairo-fast` on Cairo builds. Native-only builds
        use `default`, which retains native drawing. Explicitly choosing `default` always
        restores the original RBC and Tk settings. The dashed zoom rectangle, crosshairs,
        closest-point pointer and readout share one guide colour, near-black in Arc and white in Equilux.
        Cartesian plots omit vertical padding. With RBC's `-trackgap` option, adjacent track
        boundaries are six pixels apart. A five-pixel divider fills the space between them
        in fit and scroll layouts. The theme sets its colour through `-trackseparatorcolor`.
        The three quality hints can produce identical results on some
        backends. This setting concerns the screen and raster snapshots. Vector exporters
        keep their own drawing paths.

        ```tcl
        prefs set -plotRenderer native
        set p [lindex [plot list] 0]
        plot configure $p -renderer default
        set requested [plot configure $p -renderer]
        set state [plot info $p]
        set actual [list [dict get $state screenrenderer] [dict get $state antialias]]
        plot inherit $p true
        ```

        A local `default` restores the widget's initial pair and stops inheritance.
        `plot reset` copies the current global preferences once. `plot inherit` with true
        copies them and resumes propagation. The recorder stores requested presets, so
        `default` adapts to the destination build. An explicit Cairo request on a native-only
        build fails validation without changing preferences or inheritance.

        [PlotPreferences] reads the build default from the RBC option descriptor when a
        graph is constructed. Its renderer list supplies both editors and command
        validation. PlotWindow keeps the initial pair for reset and the requested preset
        for inheritance. Read effective settings directly from RBC through `plot info`.

        #### Graph visibility and diagnostics

        The grid setting `default` restores the visibility recorded at graph creation. Each track
        inherits grid and local legend visibility independently until explicitly overridden.
        For Cartesian graphs, `trackLegendMode` selects a shared legend (`global`), local legends
        (`perTrack`) or `both`. Hiding legends preserves this choice. A new track uses the graph's
        current settings, including local edits made while inheritance is disabled.

        #### Global legend placement

        | Plots section | Position preference    | Row preference    | Initial margin |
        |---------------|------------------------|-------------------|----------------|
        | Graph         | `graphLegendPosition`  | `graphLegendRows` | Right          |
        | Polar         | `polarLegendPosition`  | `polarLegendRows` | Top            |
        | Smith         | `smithLegendPosition`  | `smithLegendRows` | Top            |

        Each plot accepts `left`, `right`, `top` and `bottom` outside the plotting area.
        Polar and Smith charts also accept `nw`, `n`, `ne`, `w`, `center`, `e`, `sw`, `s` and `se`
        to draw inside the plot above the waveforms. For example, `top` reserves a margin
        while `n` overlays the top center of the chart.

        Top and bottom use automatic wrapping by default (`0`). Request `1` for a single
        horizontal row or a larger count for multiple rows. RBC limits the rows to the
        number of entries. The side margins and inside anchors use automatic layout and
        preserve the requested count for the next move to the top or bottom. Placement
        affects only the global legend. Local track legends keep their positions.

        Use **Graph preferences** to change the legend position. The Inspector and
        `plot configure` accept counts from 0 through 10000. A local edit suspends
        inheritance until `plot inherit` resumes it. The Inspector records `plot configure`.

        ```tcl
        prefs set -polarLegendPosition top -polarLegendRows 1
        set chart [plot add -type polar]
        plot configure $chart -legendposition se
        plot configure $chart -legendposition
        plot inherit $chart true
        ```

        PlotsPanel resolves the separate Smith and polar defaults through `GraphPreferenceOption`
        for creation, propagation, reset and resuming inheritance. PlotWindow and waveform overrides
        use the same `-datacoordinates` and `-angleunits` switches for both plot types.

        Keep the configured preferences in `GraphPreferences` alongside the inheritance flag.
        An independent plot saves the initial preferences for reset. A managed plot asks its provider
        for the current defaults. Both keep the original grid visibility to resolve `default`.
        The construction guard suppresses the initial track event independently of the reset policy.

        The plot inspector shows the configured choices in the first column below. Use `plot info`
        to compare those choices with the current rendering. Each query reads the rendering fields
        directly from RBC. These diagnostic fields are omitted from the inspector.

        | Configured choice               | Current rendering                     | Meaning                                  |
        |---------------------------------|---------------------------------------|------------------------------------------|
        | title, showplottitles           | displaytitle, titlevisible            | Current text and whether it is nonempty  |
        | renderer                        | screenrenderer, antialias             | Live RBC renderer and antialias option   |
        | plotgrid                        | gridvisible                           | Graph grid before track overrides        |
        | showplotlegend                  | legendvisible                         | Global legend only                       |
        | Legend settings and overrides   | visibletracklegends                   | Tracks showing a local legend, in order  |
        | plotgrid and track overrides    | visibletrackgrids                     | Tracks showing a grid, in order          |

        Only Cartesian graphs include the two track lists. The Cartesian graph menu uses the master legend
        switch because the global legend can be hidden while every local legend is visible.
        A displayed label cannot recover `tracelabelformat`. Use the configured format for future traces.

        For example, inspect the grid without losing the distinction between `default` and `on`.

        ```tcl
        set scope [lindex [plot list] 0]
        set state [plot info $scope]
        list [dict get $state plotgrid] [dict get $state gridvisible]
        ```

        ### Trace labels

        The `traceLabelFormat` preference controls legend text. For a RAW trace, `short` shows the trace
        name, `plot` adds the plot name and `full` (the default) also includes the source name. A trace
        directly owned by a source omits the plot component. The middle dot in
        `run.raw · plot0 · v(out)` separates display components only. Commands still accept Tcl lists.

        A format change updates automatic labels in following graphs. A local choice also applies to
        future additions to that graph. Right-click a source row and choose **Rename source...** to change
        its display name. Names must contain non-whitespace text and be unique within the session. Comparison
        is literal and case-sensitive. The session replaces the file alias in its evaluator. The file path,
        trace objects and aliases in independent evaluators stay unchanged.
        Calculation sources have renaming disabled by default. Other sources allow it. Use
        `$session sourceRenameEnabled $source false` to disable the action for one source or pass
        `true` to enable it. The disabled action stays visible. This setting is local to the session
        and does not restrict direct changes to the data model.

        Source and calculation names share an inline editor in the first tree column. Press Enter to
        submit or Escape to cancel. Rejection prints the reason in the console and keeps the draft open.
        Leaving the editor commits a valid change and discards an invalid one. Only accepted changes
        are recorded as `data rename` or `trace rename`.

        A source rename refreshes automatic full labels. A trace rename refreshes each automatic label
        format for the affected Y vector. This includes hidden, floating and locally configured graphs.
        A direct change to `-name` emits no notification. Call `$plotsPanel refreshTraceLabels $source` to
        refresh one source or omit the argument for all labels. Each refresh uses a temporary Y vector index.
        It preserves fixed labels and unknown vectors. Direct RBC edits do not pin a label. Independent
        X vectors, waveform names and pen assignments do not participate in the lookup.

        ### Changing a trace axis

        Right-click a trace and choose **Change axis...**. The single-selection dialog lists current
        compatible traces of the same length across RAW plots, CSV files and calculations. Each choice shows
        the full path once. Opening the dialog reads metadata only. Choose **Default** to clear the override.
        Selecting an explicit complex trace enables **Representation**. New selections start at
        `real`. Reopening an existing override restores its projection. Real and default choices
        need no projection. The dialog submits both parts in one `trace axis` operation.

        The Inspector uses a plain **Axis** row and a separate **X representation** row.
        Choosing a new complex axis commits `real` immediately. The second row is editable
        only for explicit complex axes. Each accepted edit records one complete command.
        In the modal dialog, the representation field has its own inline filter. Filtering it
        leaves the vector list and the current `dialog representation` draft unchanged. Return
        selects a representation and returns control to the dialog. OK submits the axis change.
        Filter changes and navigation stay out of the recording.

        ```tcl
        trace editaxis {ac.raw plot0 v(1)}
        dialog filter {*v(?)}
        set matches [dialog visible]
        dialog select {ac.raw plot0 v(2)}
        dialog representation mag
        dialog accept

        session properties trace {ac.raw plot0 v(1)}
        session editproperty axis
        session propertyfilter frequency
        set matchingKeys [session propertychoices]
        session cancelproperty
        session editproperty axisrepresentation
        session commitproperty ph
        ```

        Use the same operation in the application console. Both arguments are literal Tcl lists.
        The second argument can also be the word `default`. Use `-representation real|imag|mag|ph`
        only with an explicit complex axis. Omitting it selects `real` for complex RAW frequency.
        Other complex axes require a choice. The returned path identifies the original axis.
        Read `axisrepresentation` in `trace info` for the effective operation, empty on real axes.

        ```tcl
        trace axis {input.csv voltage} {reference.csv time}
        trace axis {run.raw plot0 v(out)} {run.raw plot0 sweep}
        trace axis {ac.raw plot0 v(1)} {ac.raw plot0 v(2)} -representation imag
        trace axis {calculation scaled} {input.csv time}
        trace axis {input.csv voltage} default
        ```

        The command returns the effective axis path. In `trace info`, `axis` is the effective path
        and `axisoverride` is empty when following the default. Explicitly choosing the current first
        column pins that trace even if the file is reordered. The **Default** choice follows the
        current first column or RAW vector. That first trace has no default axis of its own.
        For calculations, **Default** restores the original association if it still exists.

        The session records one `trace axis` operation with source, optional plot and trace names.
        It reconnects waveforms whose Y vector belongs to the edited trace and whose X vector matched
        its previous axis. This includes inactive tabs, hidden panes, floating windows and every track.
        Generated projections inherit the new coordinate, including when only the representation
        changes. A local axis override on a projection takes precedence. Resetting that projection
        to `default` restores the latest inherited axis. Polar plots follow through their parameter.
        A different X vector stays independent. Reconnecting preserves waveform names, labels, pens,
        selection and track assignments. Explicit overrides show their full paths in the tree.

        Reload keeps a matching override even when columns move. If its target disappears, the trace
        falls back to its default. A reappearing name does not reclaim the override. A surviving but
        incompatible axis remains assigned for inspection. If the effective axis is missing or
        incompatible, affected waveforms are removed. Choose a compatible axis and add them again.
        Changing a display axis does not change calculation dependencies or recompute samples.

        ### Reloading a source

        Choose **Reload source** on a file row or run `data reload $name` in TkCon. The session reuses
        the registered file path, reader settings and display name. A busy source or a failed read
        leaves the tree and plots unchanged. The data model documents the limits of rollback during
        commit. Recording saves one command. Replay reads the file as it exists at that time.

        The data panel updates surviving rows in place, adds new traces and plots and removes obsolete
        rows. Reload preserves selection and expansion on surviving rows. New traces are available in
        the tree without being added to graphs automatically.

        Before reload, the plots panel identifies waveforms by their X and Y vectors across every tab,
        including floating and hidden panes. If X matched the Y trace's previous axis, the waveform
        follows that trace's new axis. A different X stays paired with the same trace. Surviving
        waveforms keep their names, labels, pens, selection and track assignments. Waveforms
        with missing inputs, changed numeric types or incompatible axes are removed. Unused RAW traces remain lazy.

        ### Removing a source

        Choose **Remove source** on a file row or run `data remove $name` in TkCon. Removal closes the
        session's file source and frees its vectors. The file stays on disk. Reopening it creates a fresh
        source. Calculation sources and externally supplied rows are protected. Rename permissions apply
        only to renaming.

        The session checks for active evaluation and reload before touching the plots. Each plot removes
        waveforms whose Y vector belongs to the source. When only X disappears, a waveform following
        an override switches to a compatible default if available. Otherwise the waveform is removed.
        The plot retains tracks, default axes and unrelated waveforms. Recording captures one `data remove`
        command using the current name. Replay performs the same cleanup.

        ### Cartesian plots and tracks

        A new Cartesian plot starts with `track1`. Adding a second track keeps the same widget,
        waveforms, pens, axis mappings and selection. The last track is protected. A sole track
        can have any generated name. Read the current order from RBC instead of assuming that
        `track1` survived. Do not store a separate single-track flag.

        With one track the data tree offers the plot directly, the full widget accepts drops
        including the margins, and Autoscale lists axes directly. With several tracks the tree
        lists destinations in display order and the release point selects the row or inverted
        column. A drop in a gap or margin is rejected. The Tracks menu remains available to add
        another track. Y axis actions use the sole track or the track at the pointer.

        GUI additions record the resolved track. In the console, omitting `-track` selects the
        first track in the current order. For example, open a transient source and compare two tracks.

        ```tcl
        data open test/tran.raw
        set p [plot add]
        set line [waveform add $p {tran.raw plot0 v(vdd)}]
        set second [track add $p]
        waveform add $p {tran.raw plot0 v(vdd)} -track $second
        track remove $p $second
        waveform info $p $line
        ```

        PlotWindow creates every Cartesian line with RBC's `-decimate auto`, including magnitude
        and phase projections. RBC selects the display geometry according to sample density.
        Closest-point searches still use the original samples and exports retain full geometry.
        This rendering choice has no preference, editor field or command switch and needs no
        recording. Polar and Smith waveforms use their native coordinate rendering.

        When migrating scripts, replace `plot add -type trackgraph` with `plot add`. Use
        `waveform info` or `track info` to find a local Y axis instead of assuming the native
        graph-wide IDs `y` and `y2`. For pixel conversions use the RBC track transform with
        the owning track and the waveform's axis IDs.

        ### Individual track legends

        A Cartesian track draws its local legend inside its own plotting rectangle. Use
        `trackLegendMode` set to `perTrack` or `both` to see local legends. Changing positions
        while they are hidden preserves the new placement until they are shown again.

        | Scope           | Control                                      | Command                                        |
        |-----------------|----------------------------------------------|------------------------------------------------|
        | Session default | Preferences · Plots · Graph                  | `prefs set -trackLegendPosition ne`            |
        | Plot default    | Graph preferences · Track legend position    | `plot configure $p -tracklegendposition nw`    |
        | Clicked track   | Tracks · Legend position                     | `track configure $p $id -legendposition s`     |
        | Follow graph    | Tracks · Legend position · Follow graph      | `track configure $p $id -legendposition auto`  |

        The anchor names are `nw`, `n`, `ne`, `w`, `center`, `e`, `sw`, `s` and `se`.
        The initial default is `ne` (top right). The plot Inspector also edits the plot
        default. As with other plot edits, this suspends inheritance for that plot.
        A track edit leaves plot inheritance unchanged. Setting an explicit anchor pins
        the track even when the anchor matches its current default. Plot reset and
        changes to the global legend preserve these pins.

        ```tcl
        set p {Plot 1}
        prefs set -trackLegendMode both -trackLegendPosition ne
        set id [track add $p]
        track configure $p $id -legendposition sw
        plot configure $p -tracklegendposition nw
        track configure $p $id -legendposition auto
        set policy [track configure $p $id -legendposition]
        set anchor [dict get [track info $p $id] legendposition]
        ```

        In this example `policy` is `auto` and `anchor` is `nw`. `track info` also returns
        `legendpositionpolicy` for callers reading both values together. PlotWindow stores
        pin flags in `TrackOverrides`. RBC owns the effective anchor, visibility and axis IDs.
        The first grid edit creates an RBC grid with a snapshot of the plot defaults.
        The `localgrid` flag identifies these grids for theme changes and visibility updates,
        even after all pins are cleared. New tracks start in automatic mode and deletion releases the pin before
        a name can be reused. Session records the plot title, track name and chosen policy.
        Replaying a placement therefore needs no menu or pointer coordinates.

        ### Track properties

        Right-click inside a Cartesian track and choose **Tracks · Properties...**. The
        same action works in a single-track plot. The sheet follows plot renames and
        stays on the chosen track when other tracks are inserted. Removing the track
        clears the sheet and its draft, even if a new track reuses the name.

        | Inspector field     | Option            | Effect                                                        |
        |---------------------|-------------------|---------------------------------------------------------------|
        | Grid visibility     | `-grid`           | Follow the plot (`auto`), force `on` or force `off`.          |
        | Grid X axis         | `-gridx`          | Choose a shared bottom or top X axis by name, or `auto`.      |
        | Grid Y axis         | `-gridy`          | Choose a left or right Y axis on this track, or `auto`.       |
        | Legend visibility   | `-legend`         | Follow the plot (`auto`), force `on` or force `off`.          |
        | Legend position     | `-legendposition` | Choose an anchor or `auto` to follow the plot.                |
        | Fit weight          | `-weight`         | Share of available space after minimum heights in fit mode.   |
        | Scroll height (px)  | `-height`         | Requested track height in scroll mode.                        |
        | Minimum height (px) | `-minheight`      | Lower bound in either mode, subject to available space.       |

        `auto` follows the plot grid or the combination of `showplotlegend` and
        `tracklegendmode`. A local `on` shows the track legend even when the plot hides
        legends. It leaves the shared legend unchanged. Plot reset preserves individual
        pins. Clear each pin with `auto` to resume inheritance.

        The X axis supplies vertical grid lines and the Y axis supplies horizontal lines.
        `auto` uses the primary shared X axis and the track's first left Y axis. Choosing
        a grid axis leaves waveform mappings and grid visibility unchanged. A hidden grid
        still retains its axes. Select a different axis before removing one in use.
        Renaming an axis updates its public name in queries and the Inspector.

        `track configure` reports policies. `track info` reports effective values alongside
        `gridpolicy`, `legendpolicy`, `gridxpolicy`, `gridypolicy` and `legendpositionpolicy`.
        Inspector commits record the same commands as console edits. Queries are silent.

        ```tcl
        set p {Plot 1}
        axis add $p -side right -track track1 -name Current
        track configure $p track1 -grid on -gridy Current -legend off
        set axis [dict get [track info $p track1] gridy]
        track configure $p track1 -grid auto -gridy auto -legend auto
        ```

        The left and right Y axis lists are read-only. Use the axis Inspector to edit
        an axis. Both sizing fields remain editable. Entering scroll mode captures the
        current fitted heights, so set a specific scroll height after enabling scrolling.
        Moving a separator updates the displayed settings.

        ```tcl
        set p {Plot 1}
        set id [track add $p]
        session properties track $p $id
        session editproperty weight
        session commitproperty 2
        track configure $p $id -legendposition sw
        ```

        The first edit records `track configure {Plot 1} track2 -weight 2` when the new
        track is named `track2`. Both edits preserve the plot's preference inheritance.
        Opening the sheet and changing an uncommitted draft are interface actions.

        ### Track sizes and scrolling

        Cartesian plots start with draggable separators and fit all tracks into the plot.
        Change `trackResize` and `trackScroll` under Preferences · Plots · Graph for new and following plots.
        Use **Graph preferences** in the context menu or the plot properties in the Inspector
        for a local edit. Either edit suspends preference inheritance for the whole plot.
        Use `plot reset` to copy the defaults once or `plot inherit` to resume propagation.
        Polar and Smith charts have no track controls.

        In fit mode RBC distributes space above the minimum heights by weight. Dragging
        redistributes the two adjoining weights. If the minima use all available space,
        the separator cannot move. In scroll mode dragging changes the preceding track's
        pixel height. The scrollbar moves the whole stack independently of data zoom and pan.
        The graph keeps its existing wheel bindings.

        On each transition to scrolling, PlotWindow measures all fitted tracks before
        setting any heights. RBC still enforces each minimum. For a new plot the first
        layout supplies the fitted bounds unless a script has already set a height.
        Tracks added while scrolling use RBC's default height of 160 pixels.
        Returning to fit restores the fitted weights. Reapplying the same mode leaves sizes alone.

        ```tcl
        prefs set -trackResize true -trackScroll false
        set p [plot add]
        set second [track add $p]
        track configure $p $second -weight 2
        plot configure $p -trackscroll true
        track configure $p $second -height 480 -minheight 60
        track view $p moveto 1.0
        track bbox $p $second
        ```

        `track info` reports requested sizes. `track bbox` gives the visible rectangle in
        widget pixels. `track sashpos` reads or moves the separator after a named track.
        Disabling dragging leaves scripted sizing available. Individual size edits preserve
        graph preference inheritance. The recorder samples native separator changes and
        writes the resulting `track configure` commands so replay needs no pointer coordinates.
        The viewport fractions returned by `track view` are transient interface state.

        ### Automatic X and Y axes

        On Cartesian plots, choosing the X **samples** and choosing their **scale** are separate
        operations. `trace axis` supplies the coordinate trace and projection. PlotWindow classifies
        the resulting real trace for X and the plotted trace for Y. It applies the same rules to
        file data, evaluator results and generated projections. Polar and Smith plots bypass allocation.

        A graph shares its X axes across all tracks. Each track owns its Y axes. On each dimension
        a matching key wins over a free slot. X starts at the bottom (`x`) and reveals the top
        (`x2`) for the next distinct key. Y starts on the left and reveals the right next. Further
        keys add axes on the less populated margin, preferring bottom or left on ties.

        The quantity Q is the trimmed, lower-case trace type, or `unknown` for an empty type.
        Keys are Tcl lists. For example, a real voltage sweep and an unprojected voltage sweep
        share the X key `voltage`. On Y their keys are `voltage real` and `voltage`. This rule
        applies to every quantity. Phase groups different quantities by angular unit.

        | Representation | X key         | Y key         |
        |----------------|---------------|---------------|
        | `default`      | Q             | Q             |
        | `real`         | Q             | Q real        |
        | `mag`          | Q             | Q             |
        | `imag`         | Q imag        | Q imag        |
        | `db`           | Q db          | Q db          |
        | `ph` degrees   | phase         | phase         |
        | `ph` radians   | phase radians | phase radians |

        Inspect both keys after plotting a complex trace.

        ```tcl
        set p [plot add -type graph]
        set lines [waveform add $p {ac_multiplot.raw plot0 v(1)} -track track1]
        foreach line $lines {
            set info [waveform info $p $line]
            foreach field {mapx mapy} {
                set name [dict get $info $field]
                puts [list $line $field $name [dict get [axis info $p $name -track track1] key]]
            }
        }
        ```

        Recording stores the insertion. Replay allocates scales in insertion order. After coordinate
        changes or reload, resolve automatic mappings from the live vectors. A manual choice pins
        just that dimension on that waveform. Store only these exceptions in `ManualMappings`.
        Read the actual IDs from RBC's `-mapx` and `-mapy` and the sides from the margin lists.

        Removing or moving the last waveform frees an unedited default slot and hides a vacant
        secondary slot. Unused extra axes are deleted. Markers retain their axes and a graph or
        track grid can retain an extra axis. Renaming, changing appearance, setting bounds or
        selecting log scale preserves the assignment. Manual axes survive until explicitly removed.
        Removing a track releases its waveforms before deleting its own Y axes. Other tracks keep
        their shared X mappings.

        #### Waveform binding and move policy

        `ManualMappings` stores a separate `xvector` flag for an independent coordinate.
        `x` and `y` pin scale mappings only. Read live vector commands from RBC and resolve
        ownership through `Trace findByVector`. During source refresh, `vectorWaveforms`
        excludes pinned copies from propagation even if the vector commands compare equal.

        `PlotWindow` captures the drag set at press time and uses its selection bindtag before
        graphtoolbar zoom. Both the submenu and a successful drop submit `waveform move` through
        `Session Execute`. `ApplyMappings` supplies `-track` and `-mapy` together for each
        changed waveform. It keeps old tracks and axis IDs for rollback until all writes succeed,
        then releases unused axes and commits the new mapping policy. The same RBC objects
        stay alive throughout the move.

        ### Axis names, titles and IDs

        A managed axis has a stable RBC ID, a public name and a title drawn beside the scale.
        The public name appears in the axis, waveform and autoscale menus. Use **Rename axis** in either axis menu
        or `axis rename` to change it. The title follows the name unless supplied explicitly, including
        an empty title. Automatic phase axes initially display the unit in their title. Unnamed slots
        and unmanaged axes use their RBC IDs. The toolbar requires RBC's `-axislabelcommand`.

        Names are literal, case-sensitive and unique within one track. A shared X name must be unique across all
        tracks. Empty names, `auto`, native IDs and generated ID families such as `xExtra1` and `yManual1` are
        reserved. If a quantity name is taken, allocation tries a numbered suffix such as `Voltage 1`.  Renaming keeps
        the quantity key, existing waveforms and view history. A renamed axis remains reserved when emptied. Its
        immutable ID is available in the `id` field of `axis info`.

        ```tcl
        set p [plot add -type graph]
        set t [track add $p]
        axis add $p -name Power -track track1
        axis add $p -name Power -track $t -title {Power (W)}
        axis rename $p Power {Drain power} -track $t
        view autoscale $p -track $t -axes [list {Drain power}]
        ```

        Right-click a Cartesian axis and choose **Axes · Autoscale** to restore automatic limits
        for that axis alone. Other axes keep their current limits. A shared X axis affects all tracks.
        The recorder uses `view autoscale` with a one-element `-axes` list and includes `-track` for a
        local Y axis. Use `view previous $p` to undo the fit in one step.

        Use `-track` to disambiguate repeated names. The `waveform axis` command infers the track from
        the waveforms. Graph-wide `axis list` and view dictionaries use IDs for repeated names so that
        entries cannot overwrite each other. View results always use graph-wide references, even for
        a scoped request. Pass a snapshot to `view set` before renaming its axes or use IDs for
        long-lived references. IDs are accepted alongside names throughout the command interface.

        ### Editing axis properties

        Right-click the plot, open **Axes**, choose **X axes** or **Y axes**, then **Axis properties**.
        Each list includes hidden axes so you can
        show them again. A Cartesian graph lists shared X axes and the Y axes of the targeted track.
        Between tracks the shared X axes remain available. Editing a shared axis affects
        every track. Use `axis list -dimension x` or `axis list -dimension y` with a plot title to
        inspect the corresponding lists in margin order. For Y, pass `-track` to match the clicked
        track or omit it to include all tracks in display order. Use `session properties axis`
        to open the same sheet from the console.

        ```tcl
        set p [plot add -type graph]
        set t [track add $p]
        axis add $p -track $t -name Power
        axis list $p -dimension x
        axis list $p -dimension y -track $t
        session properties axis $p Power -track $t
        axis configure $p Power -track $t -title {Power (W)} -min 1 -max 100 -logscale true
        axis configure $p x -title {Time (s)} -loose true
        axis configure $p Power -track $t -min {} -max {} -followname true
        ```

        The name is editable for managed axes. An explicit title, even an empty one, stops following
        the name. Enable **Title follows name** to restore it. Disabling that setting freezes the
        current title. Identity, placement, quantity key and displayed limits are read-only.
        Minimum and Maximum set fixed bounds independently. Clear a field to restore automatic
        scaling. Fixed logarithmic bounds must be positive. A major step of zero selects automatic
        spacing. The remaining controls adjust direction, visibility, rounding and tick appearance.

        The inspector pins the plot window and the specific axis instance. Renaming either preserves
        the target. Deleting an axis or its track clears the sheet even if a new axis reuses the ID.
        Appearance edits preserve an automatic axis when its last waveform is removed.
        Bounds and log scale share graphtoolbar navigation history. **Previous view** leaves appearance
        edits intact. A failed combined edit restores the old settings. Recording captures each
        successful edit as one public command and omits opening the sheet.

        ### Adding and removing axes

        Use **Axes · X axes** to add a bottom or top scale. Use **Axes · Y axes** to add a left or right scale.
        Right-click inside the destination track for a local Y scale. X scales always span the graph.
        Each new axis gets a local name such as `Axis 1`. Assign waveforms with
        **Selected waveforms · Change X axis** or **Change Y axis**. Click the axis line to toggle logarithmic scaling.

        The following example temporarily pins the Y scale of `line1` and restores automatic mapping.

        ```tcl
        set p {Plot 1}
        set a [axis add $p -side right -name Power -title {Power (W)}]
        waveform axis $p -y $a -waveforms line1
        axis info $p $a
        waveform axis $p -y auto -waveforms line1
        axis remove $p $a
        ```

        For a Cartesian graph, supply a track only for Y axes.

        ```tcl
        set p [plot add -type graph]
        set t [track add $p]
        set a [axis add $p -track $t -side left]
        track info $p $t
        axis remove $p $a -track $t
        ```

        The `kind` field of `axis info` describes the lifetime of the axis.

        * `default` denotes a protected slot in the original pair on a graph or track.
        * `extra` denotes an automatically allocated axis. A retained extra axis can be removed when unused.
        * `manual` denotes an axis reserved for explicit assignment. Automatic allocation and cleanup
          skip it even when it has no title or waveforms. Removing the owning track also removes its axes.
        * `unmanaged` includes axes created directly through RBC. The menu cannot delete them.

        **Remove axis** disables protected axes and axes used by waveforms, markers or grids.
        Reassign or remove those references before deleting an axis. Recording captures explicit
        additions and removals. Automatic axis creation and cleanup remain part of the waveform operation.

        ### Changing waveform axes

        Select waveforms with Ctrl-click and use **Selected waveforms · Change X axis** or
        **Change Y axis**. X accepts a selection spanning tracks. Y requires one track. Properties
        applies the same operation to the inspected waveform. A named choice pins the scale even
        when it already matches the automatic choice. Select automatic mapping to follow the
        effective trace again. Moving to a hidden axis reveals it.

        ```tcl
        set p {Plot 1}
        axis add $p -side top -name Sweep
        set output [axis add $p -side right -name Output]
        waveform axis $p -x Sweep -y $output -waveforms {line1 line2}
        waveform axis $p -y auto -waveforms line1
        waveform info $p line1
        waveform axis $p -x auto -y auto -waveforms {line1 line2}
        ```

        Supply either switch or both. Omitted dimensions keep their policy. Omitting `-waveforms`
        targets the selection. The recorder captures explicit waveform IDs so replay needs no selection.
        Inspect `mapx` and `mapy` for the scales and `automapx` and `automapy` for their policies.
        A move preserves the samples, track, selection, pen and destination key. A manually occupied
        unassigned slot stays unavailable to the allocator until vacant.

        ### From a trace to a plotted waveform

        Tree item IDs are model object commands. Display names need not identify a trace uniquely.
        Both menu selection and dragging resolve a graph and, for a Cartesian graph, a track name. The
        plot window obtains the X and Y trace vectors at insertion time and maps the waveform to
        automatically selected X and Y axes. With `followTrace` enabled, the panel selects the docked destination
        tab after insertion. It also focuses the plot unless the docked or floating console currently
        holds keyboard focus. This depends on the focused pane, regardless of how the waveform was added.
        Selection lives in each graph's legend state. Removing a plotted waveform leaves
        the source trace and its vectors available for reuse.
    }
}

source [file join [file dirname [info script]] guiIcons.tcl]
source [file join [file dirname [info script]] settingsStore.tcl]
source [file join [file dirname [info script]] guiCommands.tcl]
source [file join [file dirname [info script]] scriptEditor.tcl]

proc ::spicetracesurfer::gui::PresentMenu {menu X Y args} {
    # Present an application menu without blocking the calling script on Windows.
    #  menu - Tk menu model.
    #  X - Root X coordinate.
    #  Y - Root Y coordinate.
    #  args - Presenter options including the owner's dismissal callback.
    return [::ttkmenu::popup $menu $X $Y {*}$args -wait false]
}

proc ::spicetracesurfer::gui::TraceLabel {trace format} {
    # Format the current trace hierarchy without parsing names or existing labels.
    # trace - Trace object command.
    # format - One of `short`, `plot` or `full`.
    #
    # Returns: Display label with unavailable hierarchy levels omitted.
    set parts {}
    if {$format eq {full}} {
        set source [$trace configure -source]
        if {$source ne {}} {
            lappend parts [$source configure -name]
        }
    }
    if {$format ne {short}} {
        set plot [$trace configure -rawplot]
        if {$plot ne {}} {
            lappend parts [$plot configure -name]
        }
    }
    lappend parts [TraceDisplayName $trace $format]
    return [TracePathLabel $parts]
}

proc ::spicetracesurfer::gui::TraceDisplayName {trace format} {
    # Format the local graph label without parsing calculation names.
    #  trace - Trace displayed in the legend.
    #  format - short, plot or full for the input hierarchy.
    set meta [$trace configure -projection]
    if {$meta eq {} || ![dict get $meta autoname]} {
        return [$trace configure -name]
    }
    set path [dict get $meta path]
    switch $format {
        short {
            set path [lrange $path end end]
        }
        plot {
            set path [lrange $path 1 end]
        }
    }
    set suffix [dict get $meta suffix]
    set operation [dict get $meta operation]
    if {[$trace configure -phaseunits] eq {radians}} {
        set operation phRad
    }
    return "${operation}([TracePathLabel $path])$suffix"
}

proc ::spicetracesurfer::gui::TracePathLabel {path} {
    # Render a public trace path without interpreting punctuation in its components.
    #  path - Source, optional RAW plot and local trace name as a Tcl list.
    return [join $path " · "]
}

oo::abstract create ::spicetracesurfer::gui::LineStyle {
    classmethod _ruffClassHook {} {
        # Supply the class overview and property descriptions to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Generates deterministic RBC pen options from zero-based indices. Each background has its own
                palette cache.
            }
        }
    }
    initialize {
        variable symbols {circle square triangle diamond plus cross arrow splus scross}
        # Ten patterns and nine symbols give 90 distinct pairs.
        variable patterns {
            {} {8 4} {2 4} {8 4 2 4} {16 5}
            {8 4 2 4 2 4} {4 4} {16 4 4 4} {2 3 2 7} {12 4 6 4 2 4}
        }
        # Only the seeds are fixed. Each background has its own lazy 256-colour cycle.
        variable colors
        set colors(light) {#0068c8 #d84000 #008850 #9828b8}
        set colors(dark) {#50c8f8 #f8b048 #68e880 #f088e8}
    }
    classmethod Linear {value} {
        # Decode one eight-bit sRGB channel.
        #  value - Eight-bit sRGB channel.
        #
        # Returns: Linear intensity in the range zero to one.
        set c [expr {$value / 255.0}]
        return [expr {$c <= 0.04045 ? $c / 12.92 : (($c + 0.055) / 1.055) ** 2.4}]
    }
    classmethod Lab {r g b} {
        # Convert linear RGB components to OKLab coordinates.
        #  r - Linear red intensity.
        #  g - Linear green intensity.
        #  b - Linear blue intensity.
        #
        # Returns: A list containing lightness and the two chromatic components.
        set l [expr {(0.41222147*$r + 0.53633254*$g + 0.05144599*$b) ** (1.0/3)}]
        set m [expr {(0.21190350*$r + 0.68069955*$g + 0.10739696*$b) ** (1.0/3)}]
        set s [expr {(0.08830246*$r + 0.28171884*$g + 0.62997870*$b) ** (1.0/3)}]
        return [list [expr {0.21045426*$l + 0.79361779*$m - 0.00407205*$s}]\
                        [expr {1.97799850*$l - 2.42859221*$m + 0.45059371*$s}]\
                        [expr {0.02590404*$l + 0.78277177*$m - 0.80867577*$s}]]
    }

    classmethod Candidates {background} {
        # Filter the RGB sampling grid for background contrast and chroma.
        #  background - Palette background, either `light` or `dark`.
        #
        # Returns: Flat groups of three OKLab coordinates and a Tk colour.
        set grid [list]
        for {set i 0} {$i < 256} {incr i 24} {
            lappend grid $i [my Linear $i]
        }
        set points [list]
        set dark [expr {$background eq {dark}}]
        foreach {r x} $grid {
            foreach {g y} $grid {
                foreach {b z} $grid {
                    # Filter by relative luminance, then exclude very dark and near-grey colours.
                    set luminance [expr {0.2126*$x + 0.7152*$y + 0.0722*$z}]
                    if {$dark ? $luminance < 0.32 : $luminance > 0.30} {
                        continue
                    }
                    lassign [my Lab $x $y $z] L A B
                    if {($L < 0.31) || ($A*$A + $B*$B <= 0.055**2)} {
                        continue
                    }
                    lappend points $L $A $B [format "#%02x%02x%02x" $r $g $b]
                }
            }
        }
        return $points
    }
    classmethod Color {index background} {
        # Extend the palette lazily by maximising distance from earlier colours.
        #  index - Zero-based style index.
        #  background - Palette background, either `light` or `dark`.
        #
        # Returns: A Tk colour from the repeating 256-entry palette.
        my variable colors points nearest
        set index [expr {$index % 256}]
        if {$index < [llength $colors($background)]} {
            return [lindex $colors($background) $index]
        }
        # The first extension processes all four seeds. Later calls resume with
        # the last colour selected, which has yet to update the distances.
        if {![info exists points($background)]} {
            set points($background) [my Candidates $background]
            set nearest($background) [lrepeat [expr {[llength $points($background)] / 4}] Inf]
            set next 0
        } else {
            set next [expr {[llength $colors($background)] - 1}]
        }
        for {} {$next < $index} {incr next} {
            scan [lindex $colors($background) $next] "#%2x%2x%2x" r g b
            lassign [my Lab [my Linear $r] [my Linear $g] [my Linear $b]] u v w
            # Maximise the minimum squared distance. Grid order breaks ties.
            set best -1
            set nearest($background) [lmap {L A B hex} $points($background) d $nearest($background) {
                set x [expr {$L - $u}]
                set y [expr {$A - $v}]
                set z [expr {$B - $w}]
                set d [expr {min($d, $x*$x + $y*$y + $z*$z)}]
                if {$d > $best} {
                    set best $d
                    set chosen $hex
                }
                set d
            }]
            if {$next + 1 == [llength $colors($background)]} {
                lappend colors($background) $chosen
            }
        }
        if {$index == 255} {
            unset points($background) nearest($background)
        }
        return [lindex $colors($background) $index]
    }
    classmethod Grey {index background} {
        # Alternate intensity extremes and fill the intervening gaps by bisection.
        #  index - Zero-based style index.
        #  background - Palette background, either `light` or `dark`.
        #
        # Returns: A grey Tk colour from a 129-entry cycle.
        set i [expr {$index % 129}]
        if {$i < 2} {
            set v [expr {24 + 128 * $i}]
        } else {
            set step 64
            incr i -2
            for {set count 1} {$i >= $count} {set count [expr {2 * $count}]} {
                incr i -$count
                set step [expr {$step / 2}]
            }
            set v [expr {24 + (2 * $i + 1) * $step}]
        }
        if {$background eq {dark}} {
            set v [expr {271 - $v}]
        }
        return [format "#%02x%02x%02x" $v $v $v]
    }
    classmethod generate {args} {
        # Build an RBC line style for a nonnegative integer index.
        #  args - Index followed by optional `-mode`, `-background`, `-color`, `-linewidth`, `-symbol`, `-filled`
        #      and `-size` pairs.
        #
        # Choose `-mode` from `color`, `greyscale`, `grayscale` or `dash`. The dash cycle accepts a fixed
        # `-color`. Use `-background light` or `-background dark` to select the palette. The defaults are colour
        # mode, a light background and a line width of two. Symbols are disabled by default.
        #
        # Returns: A dictionary of pen options suitable for argument expansion.
        my variable patterns symbols
        argparse -exact -pfirst {
            {index -validate {[string is entier -strict $arg] && $arg >= 0}\
                     -errormsg {index must be a non-negative integer}}
            {-mode= -enum {color greyscale grayscale dash} -default color}
            {-background= -enum {light dark} -default light}
            {-color=}
            {-linewidth= -type integer -validate {$arg >= 0 && $arg <= 2147483647} -default 2}
            {-symbol= -type boolean -default false}
            {-filled= -type boolean -default true}
            {-size= -type integer -validate {$arg > 0 && $arg <= 2147483647} -default 7}
        } $args
        set dashes [list]
        switch -exact -- $mode {
            color {
                set color [my Color $index $background]
            }
            greyscale -
            grayscale {
                set color [my Grey $index $background]
            }
            dash {
                if {![info exists color]} {
                    set color [expr {$background eq {dark} ? {white} : {black}}]
                }
                if {$color eq {}} {
                    return -code error {expected a Tk color for -color}
                }
                set dashes [lindex $patterns [expr {$index % [llength $patterns]}]]
            }
        }
        if {$symbol} {
            set symbol [lindex $symbols [expr {$index % [llength $symbols]}]]
        } else {
            set symbol none
        }
        set fill {}
        if {$filled} {
            set fill $color
        }
        return [dict create -color $color -linewidth $linewidth -dashes $dashes\
                        -symbol $symbol -pixels $size -outline $color -fill $fill]
    }
}

oo::abstract create ::spicetracesurfer::gui::NameGenerator {
    classmethod _ruffClassHook {} {
        # Supply the class overview and property descriptions to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Allocates display names and RBC identifiers within a caller-supplied collection.
            }
        }
    }
    classmethod nextName {names prefix} {
        # Find the smallest unused positive suffix for a literal prefix.
        #  names - Existing names to exclude.
        #  prefix - Literal name prefix.
        #
        # Returns: The prefix followed by the first available integer, starting at one.
        set occupied {}
        foreach name $names {
            dict set occupied $name 1
        }
        set index 1
        while {[dict exists $occupied $prefix$index]} {
            incr index
        }
        return $prefix$index
    }
}

oo::abstract create ::spicetracesurfer::gui::ColorsBlender {
    classmethod _ruffClassHook {} {
        # Supply the class overview and property descriptions to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Provides colour arithmetic for Tk theme settings.
            }
        }
    }
    classmethod blendColors {color1 color2 weight} {
        # Interpolate two Tk colours component by component.
        #  color1 - Tk colour at weight zero.
        #  color2 - Tk colour at weight one.
        #  weight - Fraction contributed by the second colour, from zero to one.
        #
        # Returns: An RGB colour in hexadecimal notation.
        set rgb [lmap a [winfo rgb . $color1] b [winfo rgb . $color2] {
            expr {round(($a*(1.0-$weight)+$b*$weight)/257.0)}
        }]
        return [format "#%02x%02x%02x" {*}$rgb]
    }
}

oo::class create ::spicetracesurfer::gui::WindowReveal {
    # Each instance belongs to one toplevel and has its own bindtag and pending callback.
    variable Window Tag Pending Repeat

    self method prepare {w {repeat true}} {
        # Hide the first Windows paint before the window manager maps a toplevel.
        #  w - New toplevel pathname.
        #  repeat - Also prepare later mappings of a reusable dialog.
        if {[tk windowingsystem] eq {win32}} {
            my new $w $repeat
        }
    }
    self method watch {parent} {
        # Observe library dialogs created directly inside a particular widget on Windows.
        #  parent - Embedded console or graph toolbar frame.
        if {[tk windowingsystem] ne {win32}} {
            return
        }
        my WatchParent $parent
    }
    self method WatchParent {parent} {
        # Share one creation observer until the final registered frame is destroyed.
        #  parent - Widget that owns the library's dialogs.
        my variable Parents
        if {![info exists Parents]} {
            set Parents {}
            trace add execution ::toplevel leave [namespace code {my Created}]
        }
        if {![dict exists $Parents $parent]} {
            dict set Parents $parent 1
            bind $parent <Destroy> +[namespace code {my ForgetParent %W}]
        }
    }
    self method ForgetParent {parent} {
        # Release the observer when no dialog owners remain.
        #  parent - Destroyed frame.
        my variable Parents
        dict unset Parents $parent
        if {![dict size $Parents]} {
            trace remove execution ::toplevel leave [namespace code {my Created}]
            unset Parents
        }
    }
    self method Created {command code w operation} {
        # Prepare library dialogs before their first idle geometry pass.
        #  command - Toplevel creation command.
        #  code - Completion code.
        #  w - New pathname on success or diagnostic on failure.
        #  operation - Execution trace phase.
        my variable Parents
        if {($code != 0) || ![winfo exists $w] || ![dict exists $Parents [winfo parent $w]] ||\
                    [winfo class $w] ni {Toplevel Dialog}} {
            return
        }
        $w configure -background [ttk::style lookup TFrame -background]
        my new $w true
    }
    constructor {w repeat} {
        # Attach only to the toplevel so child map events cannot start the timer.
        #  w - Window to reveal.
        #  repeat - Keep the private tag for future mappings.
        set Window $w
        set Repeat $repeat
        set Tag [namespace current]::reveal
        bind $Tag <Map> [namespace code {my Mapped}]
        bind $Tag <Unmap> [namespace code {my Hidden}]
        bind $Tag <Destroy> [list [self] destroy]
        bindtags $w [linsert [bindtags $w] 0 $Tag]
        wm attributes $w -alpha 0.0
    }
    method Mapped {} {
        # Begin a single reveal sequence for this mapping.
        if {![info exists Pending]} {
            set Pending [after idle [namespace code {my Schedule}]]
        }
    }
    method Schedule {} {
        # A zero-delay timer can run before Windows paints the newly mapped children.
        set Pending [after 10 [namespace code {my Reveal}]]
    }
    method Reveal {} {
        # Finish painting and release the one-shot startup helper.
        unset Pending
        if {[winfo exists $Window]} {
            wm attributes $Window -alpha 1.0
        }
        if {!$Repeat} {
            my destroy
        }
    }
    method Hidden {} {
        # Prevent an old callback from revealing a subsequent opening of the dialog.
        my Cancel
        if {[winfo exists $Window]} {
            wm attributes $Window -alpha 0.0
        }
    }
    method Cancel {} {
        # Cancel either the idle callback or the subsequent timer.
        if {[info exists Pending]} {
            after cancel $Pending
            unset Pending
        }
    }
    destructor {
        # Preserve the other bindtags and their order even when the toplevel outlives us.
        my Cancel
        if {[info exists Tag]} {
            foreach event [bind $Tag] {
                bind $Tag $event {}
            }
            if {[winfo exists $Window]} {
                bindtags $Window [lsearch -all -inline -not -exact [bindtags $Window] $Tag]
            }
        }
    }
}

oo::class create ::spicetracesurfer::gui::FilteredList {
    classmethod _ruffClassHook {} {
        # Describe the shared selection model.
        return {
            preamble {
                Supply an ordered `-choices` dictionary of IDs to labels. The tree keeps one stable row per ID,
                including when labels repeat. `filter` changes row visibility and `visible` returns matching IDs. Set
                `-multiple true` for toggle selection or `-filter false` for a compact list without a search entry.
            }
        }
    }
    variable Frame Tree Pattern Rows Visible
    self method unknown {w args} {
        # Construct a list at a Tk pathname.
        #  w - Frame pathname or class method.
        #  args - List options.
        if {[string match .* $w]} {
            [self] new $w {*}$args
            return $w
        }
        next $w {*}$args
    }
    constructor {w args} {
        # Build a searchable tree with stable private row IDs.
        #  w - Frame pathname.
        #  args - Ordered -choices dictionary, -filter, -multiple and -height.
        argparse {
            {-choices= -required}
            {-filter= -type boolean -default true}
            {-multiple= -type boolean -default false}
            {-height= -type integer -default 7}
        }
        set Frame [ttk::frame $w]
        set Pattern {}
        set Rows {}
        set Visible {}
        set Tree [ttk::treeview $w.choices -columns label -show {} -height $height\
                          -selectmode [expr {$multiple ? {multiple} : {browse}}]\
                          -yscrollcommand [list $w.vertical set] -xscrollcommand [list $w.horizontal set]]
        ttk::scrollbar $w.vertical -orient vertical -command [list $Tree yview]
        ttk::scrollbar $w.horizontal -orient horizontal -command [list $Tree xview]
        grid columnconfigure $w 1 -weight 1
        grid rowconfigure $w 1 -weight 1
        if {$filter} {
            ttk::entry $w.filter -placeholder {Filter (* and ?)} -textvariable [my varname Pattern]
            grid $w.filter -row 0 -column 1 -columnspan 2 -sticky ew -pady {0 3}
            bind $w.filter <Down> [namespace code {my EnterList; break}]
            bind $w.filter <Return> [namespace code {my EnterList; break}]
            bind $w.filter <KP_Enter> [namespace code {my EnterList; break}]
        }
        grid $Tree -row 1 -column 1 -sticky nsew
        grid $w.vertical -row 1 -column 2 -sticky ns
        grid $w.horizontal -row 2 -column 1 -sticky ew
        my replace $choices
        trace add variable [my varname Pattern] write [namespace code {my Match}]
        rename ::$w ::$w.fr
        rename [self] ::$w
        bind $w <Destroy> [list [self] destroy]
    }
    destructor {
        # Remove the filter trace before releasing the tree.
        if {[info exists Frame] && [winfo exists $Frame]} {
            trace remove variable [my varname Pattern] write [namespace code {my Match}]
            bind $Frame <Destroy> {}
            destroy $Frame
        }
    }
    method replace {choices} {
        # Replace rows in display order, resetting the old selection and search.
        #  choices - Dictionary mapping stable IDs to labels.
        dict size $choices
        $Tree delete [$Tree children {}]
        set Rows [dict create]
        set Visible {}
        set Pattern {}
        set width 1
        set font [ttk::style lookup Treeview -font {} TkDefaultFont]
        dict for {id label} $choices {
            set row [$Tree insert {} end -values [list $label]]
            dict set Rows $row $id
            set width [expr {max($width, [font measure $font $label] + 16)}]
        }
        set Visible $Rows
        $Tree column label -width 240 -minwidth $width
    }
    method rows {} {
        # Return the complete mapping of tree rows to caller IDs.
        return $Rows
    }
    method visible {} {
        # Return matching IDs in display order, including duplicate labels.
        return [dict values $Visible]
    }
    method filter {args} {
        # Read or replace the search pattern. An empty string restores the full list.
        #  args - Optional case-insensitive substring or wildcard expression.
        if {[llength $args] > 1} {
            return -code error {Expected at most one pattern}
        }
        if {[llength $args]} {
            set Pattern [lindex $args 0]
        }
        return $Pattern
    }
    method Match {args} {
        # Hide unmatched rows without changing the selection or its order.
        #  args - Tk variable trace arguments.
        set glob [string map [list \\ \\\\ \[ \\\[ \] \\\]] $Pattern]
        if {([string first * $glob] < 0) && ([string first ? $glob] < 0)} {
            set glob *$glob*
        }
        set next [dict create]
        dict for {row id} $Rows {
            set match [string match -nocase $glob [$Tree set $row label]]
            if {$match != [dict exists $Visible $row]} {
                $Tree item $row -hidden [expr {!$match}]
            }
            if {$match} {
                dict set next $row $id
            }
        }
        set Visible $next
        if {![dict exists $Visible [$Tree focus]]} {
            $Tree focus [lindex [dict keys $Visible] 0]
        }
        if {[dict size $Visible]} {
            $Tree see [$Tree focus]
        }
    }
    method EnterList {} {
        # Move from the search entry to the focused match.
        if {[dict size $Visible]} {
            focus $Tree
            if {[$Tree cget -selectmode] eq {browse}} {
                $Tree selection set [$Tree focus]
            }
        }
    }
}

oo::class create ::spicetracesurfer::gui::FilterCombobox {
    classmethod _ruffClassHook {} {
        # Describe the embedded editor contract.
        return {
            preamble {
                This inline choice editor combines a ttk field with a [FilteredList] popup.  Supply `-values` at
                construction or refresh the choices with `configure -values`.  Refreshing clears the filter and
                preserves the draft even when its label is absent.  `current` returns the original list index, or -1
                for a value outside the list.

                The optional `-textvariable` names a global or namespace-qualified variable, including an array
                element. External writes update the draft. Selecting a row or calling `set` or `current index` updates
                the variable. `get` reads the field during a search, while `draft` reads the last accepted
                label. Typing, filtering and dismissing the popup never publish the pattern.

                Only the focused field selects its draft for replacement. Moving focus away clears the text selection
                without changing the draft or filter.

                Return accepts a highlighted match after typing or navigating. Escape and Tab dismiss the popup and
                restore any previous grab. A user selection emits `<<ComboboxSelected>>`. The host decides when to
                commit it.

                ```tcl
                set ::family default
                ::spicetracesurfer::gui::FilterCombobox .family -textvariable ::family
                .family configure -values [::spicetracesurfer::gui::Session fontFamilies]
                pack .family -fill x
                ```
            }
        }
    }
    variable Input Popup List Tree Posted PreviousGrab GrabStatus
    variable Text Updating Draft Index Searching Navigated Variable
    self method postedIn {window} {
        # Identify the choice popup holding a dialog's grab, if any.
        #  window - Dialog pathname.
        set popup [grab current $window]
        if {$popup ne {}} {
            set input [winfo parent $popup]
            if {($input ne {}) && [info object isa typeof ::$input [self]] && [$input posted]} {
                return $input
            }
        }
        return
    }
    self method unknown {w args} {
        # Construct a choice editor at a widget path.
        #  w - Widget pathname or class method.
        #  args - Constructor arguments.
        if {[string match .* $w]} {
            [self] new $w {*}$args
            return $w
        }
        next $w {*}$args
    }
    constructor {w args} {
        # Keep a stable draft while filtering from the inline field.
        #  w - Widget pathname.
        #  args - Ordered labels, optional draft variable and entry width.
        argparse {
            {-values= -default {}}
            {-textvariable= -default {}}
            {-width= -type integer -default 20}
        }
        set Variable {}
        set Posted false
        set Updating false
        set Searching false
        set Navigated false
        set Text {}
        set Draft {}
        set Index -1
        set Input [ttk::combobox $w -textvariable [my varname Text] -exportselection false -values $values -height 10\
                           -width $width]
        # Use the entry editing bindings without posting Tk's native dropdown.
        set tags [bindtags $w]
        lset tags [lsearch -exact $tags TCombobox] TEntry
        bindtags $w $tags
        set Popup [toplevel $w.popdown -borderwidth 1 -background [ttk::style lookup TFrame -background]]
        wm withdraw $Popup
        wm overrideredirect $Popup true
        wm transient $Popup [winfo toplevel $w]
        ::spicetracesurfer::gui::WindowReveal prepare $Popup
        set List [::spicetracesurfer::gui::FilteredList $Popup.list -choices [my Choices $values] -filter false]
        set Tree $List.choices
        pack $List -fill both -expand true
        foreach event {<ButtonPress-1> <F4>} {
            bind $w $event [namespace code {
                my post
                break
            }]
        }
        bind $w <FocusIn> [namespace code {my SelectDraft}]
        bind $w <FocusOut> [list $w selection clear]
        bind $w <Down> [namespace code {
            my Step 1
            break
        }]
        bind $w <Up> [namespace code {
            my Step -1
            break
        }]
        bind $w <Tab> [namespace code {my unpost}]
        bind $w <Escape> [namespace code {
            if {$Posted} {
                my unpost
                break
            }
        }]
        trace add variable [my varname Text] write [namespace code {my Search}]
        bind $w <Unmap> [namespace code {my unpost}]
        bind $Tree <ButtonRelease-1> [namespace code {
            my Pick %x %y
            break
        }]
        foreach event {<Return> <KP_Enter>} {
            bind $Tree $event [namespace code {
                my Pick
                break
            }]
            bind $w $event [namespace code {
                if {[my hasCandidate]} {
                    my accept
                    break
                }
                my unpost
            }]
        }
        bind $Popup <Escape> [namespace code {
            my unpost
            break
        }]
        bind $Popup <Tab> [namespace code {
            my unpost
            break
        }]
        bind $Popup <ButtonPress-1> [namespace code {my Outside %X %Y}]
        rename ::$w ::$w.combo
        rename [self] ::$w
        bind $w <Destroy> [list [self] destroy]
        my Link $textvariable
    }
    destructor {
        # Release the variable trace and grab when the owner removes its editor.
        if {[info exists Variable]} {
            my Unlink
        }
        if {[info exists Input] && [winfo exists $Input]} {
            my unpost
            bind $Input <Destroy> {}
            destroy $Input
        }
    }
    method Choices {values} {
        # Index the original list so duplicate labels remain distinct.
        #  values - Display labels.
        set choices [dict create]
        foreach label $values {
            dict set choices [dict size $choices] $label
        }
        return $choices
    }
    method Unlink {} {
        # Remove the exact trace installed in the global variable scope.
        if {$Variable ne {}} {
            uplevel #0 [list ::trace remove variable $Variable write [namespace code {my ReadVariable}]]
            set Variable {}
        }
    }
    method Link {name} {
        # Link only accepted values to the caller's variable.
        #  name - Global or namespace-qualified variable, or empty to disconnect.
        my Unlink
        set Variable $name
        if {$Variable eq {}} {
            return
        }
        upvar #0 $Variable value
        if {[info exists value]} {
            my Stage set $value
        } else {
            set value $Draft
        }
        ::trace add variable value write [namespace code {my ReadVariable}]
    }
    method ReadVariable {args} {
        # Reflect external writes without publishing a second write.
        #  args - Tcl variable trace arguments.
        if {!$Updating} {
            upvar #0 $Variable value
            my unpost
            my Stage set $value
        }
    }
    method cget {option} {
        # Return the public variable name or the native ttk option.
        #  option - Widget switch.
        if {$option eq {-textvariable}} {
            return $Variable
        }
        return [$Input.combo cget $option]
    }
    method configure {args} {
        # Update dynamic choices and bindings while retaining unavailable labels.
        #  args - Widget switches or a single option query.
        if {[llength $args] <= 1} {
            set result [$Input.combo configure {*}$args]
            if {[llength $args]} {
                if {[lindex $result 0] eq {-textvariable}} {
                    lset result end $Variable
                }
            } else {
                set i [lsearch -index 0 -exact $result -textvariable]
                if {$i >= 0} {
                    lset result $i end $Variable
                }
            }
            return $result
        }
        set options [dict create {*}$args]
        if {[dict exists $options -values] || [dict exists $options -textvariable]} {
            my unpost
        }
        set native [dict remove $options -textvariable]
        if {[dict size $native]} {
            $Input.combo configure {*}$native
        }
        if {[dict exists $options -values]} {
            $List replace [my Choices [$Input.combo cget -values]]
            my Stage set $Draft
        }
        if {[dict exists $options -textvariable]} {
            my Link [dict get $options -textvariable]
        }
    }
    method unknown {method args} {
        # Forward ordinary ttk operations to the inline field.
        #  method - Widget operation such as current, get or configure.
        #  args - Arguments to the operation.
        return [$Input.combo $method {*}$args]
    }
    method current {{index {}}} {
        # Get or stage an original choice index, independent of any typed label.
        #  index - Optional zero-based index into the original values.
        if {$index eq {}} {
            return $Index
        }
        my Stage current $index true
    }
    method set {value} {
        # Stage the initial display label, which may be outside the list.
        #  value - Property display text.
        my Stage set $value true
    }
    method SelectDraft {} {
        # Select the displayed draft for typing only in the active field.
        if {!$Searching && ([focus -displayof $Input] eq $Input)} {
            $Input selection range 0 end
        }
    }
    method Stage {operation value {publish false}} {
        # Update the actual draft without treating widget writes as search input.
        #  operation - Native set or current command.
        #  value - Display text or original index.
        #  publish - Write the new selection to the external draft variable.
        set Updating true
        try {
            $Input.combo $operation $value
            set Draft [$Input.combo get]
            set Index [$Input.combo current]
            if {$Index eq {}} {
                set Index -1
            }
            if {$publish && ($Variable ne {})} {
                upvar #0 $Variable linked
                set linked $Draft
            }
            set Searching false
            set Navigated false
            if {[$List filter] ne {}} {
                $List filter {}
            }
            my SelectDraft
            $Input icursor end
        } finally {
            set Updating false
        }
    }
    method draft {} {
        # Return the staged label even while the field displays a pattern.
        return $Draft
    }
    method Search {args} {
        # Filter live edits including paste and deletion.
        #  args - Text variable trace arguments.
        if {$Updating} {
            return
        }
        set Searching true
        $List filter $Text
        if {!$Posted} {
            my post
        }
        my Highlight
    }
    method Highlight {} {
        # Highlight a visible match without selecting a new property value.
        set row [$Tree focus]
        if {($row eq {}) || [$Tree item $row -hidden]} {
            $Tree selection set {}
            return
        }
        $Tree selection set $row
        $Tree see $row
    }
    method Step {direction} {
        # Navigate visible matches with keyboard focus in the input.
        #  direction - One for Down or negative one for Up.
        if {!$Posted} {
            my post
            return
        }
        set visible [$List visible]
        if {![llength $visible]} {
            return
        }
        set Navigated true
        set index [dict getdef [$List rows] [$Tree focus] -1]
        set pos [expr {max(0, min([llength $visible] - 1, [lsearch -exact $visible $index] + $direction))}]
        $Tree focus [lindex [dict keys [$List rows]] [lindex $visible $pos]]
        my Highlight
    }
    method posted {} {
        # Return whether the live choice list is open.
        return $Posted
    }
    method candidate {} {
        # Return the highlighted original index and label without committing a choice.
        set row [$Tree focus]
        if {!$Posted || ($row eq {}) || [$Tree item $row -hidden]} {
            return {}
        }
        set index [dict get [$List rows] $row]
        return [dict create index $index label [lindex [$Input cget -values] $index]]
    }
    method hasCandidate {} {
        # Opening the list alone must not pin an inherited property on Return.
        return [expr {$Posted && ($Searching || $Navigated)}]
    }
    method accept {} {
        # Accept the highlighted match, if any.
        my Pick
    }
    method filter {args} {
        # Read or change the filter independently of the current index.
        #  args - Optional pattern.
        set pattern [$List filter {*}$args]
        if {[llength $args]} {
            set Updating true
            try {
                set Searching [expr {$pattern ne {}}]
                if {$Searching} {
                    set Text $pattern
                } else {
                    set Text $Draft
                    my SelectDraft
                }
                $Input icursor end
                my Highlight
            } finally {
                set Updating false
            }
        }
        return $pattern
    }
    method visible {} {
        # Return matching original indices.
        return [$List visible]
    }
    method matches {} {
        # Return the matching values in their original order, including duplicates.
        set values [my cget -values]
        return [lmap index [my visible] {lindex $values $index}]
    }
    method post {} {
        # Fit the widest label inside the work area, opening above when needed.
        if {$Posted || [$Input instate disabled] || ![winfo ismapped $Input]} {
            return
        }
        set x [winfo rootx $Input]
        set y [winfo rooty $Input]
        set left [winfo vrootx $Input]
        set top [winfo vrooty $Input]
        set width [winfo vrootwidth $Input]
        set height [winfo vrootheight $Input]
        if {[llength [info commands ::ttkmenu::private::WorkArea]]} {
            lassign [::ttkmenu::private::WorkArea $Input $x $y {}] left top width height
        }
        set count [llength [$Input cget -values]]
        $Tree configure -height [expr {max(1, min($count, [$Input cget -height]))}]
        update idletasks
        if {![winfo exists $Input] || ![winfo ismapped $Input]} {
            return
        }
        set w [expr {min($width, max([winfo width $Input], [$Tree column label -minwidth] +\
                                             [winfo reqwidth $List.vertical] + 10))}]
        set below [expr {$y + [winfo height $Input]}]
        set space [expr {$top + $height - $below}]
        set h [expr {min([winfo reqheight $Popup], max($space, $y - $top))}]
        set x [expr {max($left, min($x, $left + $width - $w))}]
        set y [expr {$space >= $h ? $below : $y - $h}]
        wm geometry $Popup [format "%dx%d+%d+%d" $w $h $x $y]
        set index [$Input current]
        if {$index ni [$List visible]} {
            set index [lindex [$List visible] 0]
        }
        if {$index ne {}} {
            set row [lindex [dict keys [$List rows]] $index]
            $Tree selection set $row
            $Tree focus $row
            $Tree see $row
        }
        set PreviousGrab [grab current $Input]
        if {$PreviousGrab ne {}} {
            set GrabStatus [grab status $PreviousGrab]
        }
        wm deiconify $Popup
        raise $Popup
        set Posted true
        set Navigated false
        grab set $Popup
        focus $Input
        if {!$Searching} {
            my SelectDraft
            $Input icursor end
        }
    }
    method unpost {} {
        # Dismiss the popup without changing the draft.
        if {!$Posted} {
            return
        }
        set Posted false
        if {$Searching && [winfo exists $Tree]} {
            if {$Index < 0} {
                my Stage set $Draft
            } else {
                my Stage current $Index
            }
        }
        if {[winfo exists $Popup] && ([grab current $Input] eq $Popup)} {
            grab release $Popup
            if {($PreviousGrab ne {}) && [winfo exists $PreviousGrab]} {
                if {$GrabStatus eq {global}} {
                    grab set -global $PreviousGrab
                } else {
                    grab set $PreviousGrab
                }
            }
        }
        if {[winfo exists $Popup]} {
            wm withdraw $Popup
        }
        if {[winfo ismapped $Input]} {
            focus $Input
        }
    }
    method Outside {x y} {
        # Close on a press outside the popup.
        #  x - Screen X.
        #  y - Screen Y.
        if {($x < [winfo rootx $Popup]) || ($x >= [winfo rootx $Popup] + [winfo width $Popup]) ||\
                    ($y < [winfo rooty $Popup]) || ($y >= [winfo rooty $Popup] + [winfo height $Popup])} {
            my unpost
        }
    }
    method Pick {{x {}} {y {}}} {
        # Accept a visible item using its original index.
        #  x - Optional pointer X.
        #  y - Optional pointer Y.
        set row [$Tree focus]
        if {$x ne {}} {
            set row [$Tree identify row $x $y]
        }
        if {($row eq {}) || [$Tree item $row -hidden]} {
            return
        }
        $Input current [dict get [$List rows] $row]
        my unpost
        event generate $Input <<ComboboxSelected>>
    }
}

oo::configurable create ::spicetracesurfer::gui::ModalDialog {
    classmethod _ruffClassHook {} {
        # Supply the dialog specification and callback contract to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Construct a one-shot dialog with a widget pathname, `-spec` dictionary and `-applycommand` command
                prefix. Call `show` to open it. The first callback argument is the entry text, a single choice value or
                a list of selected IDs in display order. Return normally to accept. Raise a Tcl error to display its
                message and keep the draft open. Cancel, Escape and the window close button discard the draft without
                calling the prefix. Closing destroys the dialog.

                All forms require `type` and `title`. Optional keys are `label`, `initial`, `oktext` and
                `canceltext`. For `entry`, the initial value is literal text.

                For `choice`, supply a nonempty list of `values` for [FilterCombobox]. The optional `caption` labels
                the field. The initial value defaults to the first item. Set `remember true` to show an unchecked
                checkbox and pass its boolean value as a second callback argument. The caller decides how to store the
                choice.

                For `selection`, supply `choices` as an ordered dictionary of IDs to labels and `initial` as a list of
                IDs.  Labels may repeat. By default a click toggles a row. Set `multiple` to false for single selection
                without bulk actions. An empty selection is valid unless the callback rejects it.  Use `describe` to
                inspect the form and `value` to read its draft. The `draft` method replaces the input without
                submitting it. Use `choose` for selection gestures. `filter` defaults to true for selection
                forms. Optional `representation` on a single-selection form takes a dictionary with `values`, `enabled`
                (eligible IDs) and optional `initial`. This adds a second callback argument, the current option or an
                empty string for an ineligible ID. A new eligible ID selects the first value.
            }
        }
    }
    self method unknown {w args} {
        # Construct a dialog at a dot-prefixed widget pathname.
        #  w - Widget pathname or other class subcommand.
        #  args - Constructor options or arguments to the delegated subcommand.
        #
        # Returns: The widget pathname or delegated result.
        if {[string match .* $w]} {
            [self] new $w {*}$args
            return $w
        }
        next $w {*}$args
    }
    variable Window Input ApplyCommand RowIds PreviousFocus PreviousGrab GrabStatus
    variable Representation Enabled LastChoice Choice Remember
    constructor {args} {
        # Build a withdrawn dialog and prepare the initial draft.
        #  args - Window pathname followed by required -spec and -applycommand options.
        set arguments [argparse -inline -pfirst {
            path
            {-spec= -required}
            {-applycommand= -required}
        }]
        set spec [dict get $arguments spec]
        set ApplyCommand [dict get $arguments applycommand]
        if {![llength $ApplyCommand]} {
            return -code error {Expected a nonempty -applycommand prefix}
        }
        set type [dict get $spec type]
        set keys {type title label initial oktext canceltext}
        if {$type eq {selection}} {
            lappend keys choices multiple filter representation
        } elseif {$type eq {choice}} {
            lappend keys values caption remember
        } elseif {$type ne {entry}} {
            return -code error {Expected dialog type entry, choice or selection}
        }
        foreach key [dict keys $spec] {
            if {$key ni $keys} {
                return -code error "Unknown $type dialog option '$key'"
            }
        }
        set Window [toplevel [dict get $arguments path]]
        wm withdraw $Window
        $Window configure -background [ttk::style lookup TFrame -background]
        ::spicetracesurfer::gui::WindowReveal prepare $Window
        wm transient $Window [winfo toplevel [winfo parent $Window]]
        wm title $Window [dict get $spec title]
        set f [ttk::frame $Window.form -padding 12]
        pack $f -fill both -expand true
        if {[dict exists $spec label]} {
            ttk::label $f.label -text [dict get $spec label]
            grid $f.label -row 0 -columnspan 3 -pady {0 4}
            if {$type eq {entry}} {
                grid configure $f.label -sticky w
            }
        }
        set initial [dict getdef $spec initial {}]
        if {$type eq {entry}} {
            wm resizable $Window false false
            set Input [ttk::entry $f.name -width 40]
            $Input insert 0 $initial
            $Input selection range 0 end
            grid $Input -row 1 -columnspan 3 -sticky ew
        } elseif {$type eq {choice}} {
            wm resizable $Window false false
            set values [dict get $spec values]
            set initial [dict getdef $spec initial [lindex $values 0]]
            if {$initial ni $values} {
                return -code error {Invalid initial choice}
            }
            set Choice [::spicetracesurfer::gui::FilterCombobox $f.choice -values $values]
            set Input $Choice
            $Input set $initial
            ttk::label $f.caption -text [dict getdef $spec caption Choice]
            grid $f.caption -row 1 -column 0 -sticky w -padx {0 12}
            grid $Input -row 1 -column 1 -columnspan 2 -sticky ew
            if {[dict getdef $spec remember false]} {
                set Remember 0
                ttk::checkbutton $f.remember -text {Remember this choice} -variable [my varname Remember]
                grid $f.remember -row 2 -columnspan 3 -sticky w -pady {6 0}
            }
        } else {
            my CreateSelection $f [dict get $spec choices] $initial [dict getdef $spec multiple true]\
                    [dict getdef $spec filter true]
            if {[dict exists $spec representation]} {
                my CreateRepresentation $f.list [dict get $spec representation]
            }
        }
        ttk::label $f.message -style DialogError.TLabel -wraplength 320
        grid $f.message -row 3 -columnspan 3 -sticky ew -pady 4
        ttk::button $f.ok -text [dict getdef $spec oktext OK] -command [namespace code {my accept}]
        ttk::button $f.cancel -text [dict getdef $spec canceltext Cancel] -command [namespace code {my destroy}]
        grid x $f.ok $f.cancel -row 4 -padx 3
        grid columnconfigure $f 0 -weight 1
        rename ::$Window ::$Window.top
        rename [self] ::$Window
        foreach event {<Return> <KP_Enter>} {
            bind $Input $event +[namespace code {my accept; break}]
        }
        bind $Window <Escape> [namespace code {my destroy}]
        wm protocol $Window WM_DELETE_WINDOW [namespace code {my destroy}]
        bind $Window <Destroy> [namespace code {my WindowDestroyed %W}]
    }
    destructor {
        # Restore the previous focus and grab and release the window, including on construction failure.
        if {[info exists Window] && [winfo exists $Window]} {
            bind $Window <Destroy> {}
            destroy $Window
        }
        if {[info exists PreviousGrab] && [winfo exists $PreviousGrab] && [winfo ismapped $PreviousGrab]} {
            if {$GrabStatus eq {global}} {
                grab set -global $PreviousGrab
            } else {
                grab set $PreviousGrab
            }
        }
        if {[info exists PreviousFocus] && [winfo exists $PreviousFocus]} {
            focus $PreviousFocus
        }
    }
    method show {} {
        # Centre the window over its owner and take a local grab without waiting for a result.
        if {![info exists PreviousFocus]} {
            set PreviousFocus [focus]
            set PreviousGrab [grab current $Window]
            if {$PreviousGrab ne {}} {
                set GrabStatus [grab status $PreviousGrab]
            }
            ::tk::PlaceWindow $Window widget [wm transient $Window]
            grab set $Window
            focus $Input
        }
        raise $Window
    }
    method value {} {
        # Read the current draft without applying it.
        #
        # Returns: Entry text, one choice value or a list of selected IDs in tree order.
        if {[info exists Choice]} {
            return [$Choice draft]
        }
        if {![info exists RowIds]} {
            return [$Input get]
        }
        return [lmap row [$Input selection] {
            dict get $RowIds $row
        }]
    }
    method describe {} {
        # Return public form metadata and the current draft without changing focus.
        # Returns: A dictionary of captions, draft, feedback and selection settings.
        set label {}
        if {[winfo exists $Window.form.label]} {
            set label [$Window.form.label cget -text]
        }
        set result [dict create title [wm title $Window] label $label draft [my value]\
                            message [$Window.form.message cget -text] oktext [$Window.form.ok cget -text]\
                            canceltext [$Window.form.cancel cget -text]]
        if {[info exists Choice]} {
            dict set result type choice
            dict set result choices [my choices]
            dict set result filter [my filter]
            dict set result visible [my visible]
            if {[info exists Remember]} {
                dict set result remember $Remember
            }
        } elseif {[info exists RowIds]} {
            dict set result type selection
            dict set result multiple [expr {[$Input cget -selectmode] eq {multiple}}]
            dict set result choices [my choices]
            dict set result filter [my filter]
            dict set result visible [my visible]
            if {[info exists Representation]} {
                dict set result representations [$Representation cget -values]
                dict set result representation [my representation]
            }
        } else {
            dict set result type entry
        }
        return $result
    }
    method choices {} {
        # Read the selection keys and their visible labels in display order.
        # Returns: A dictionary. Entry dialogs have no choices.
        if {[info exists Choice]} {
            return [my ChoiceLabels [$Choice cget -values]]
        }
        if {![info exists RowIds]} {
            return -code error {The active dialog is not a selection form}
        }
        set choices {}
        dict for {row id} $RowIds {
            dict set choices $id [$Input set $row label]
        }
        return $choices
    }
    method Dropdown {target} {
        # Resolve a standalone choice or the representation editor on a selection form.
        #  target - dialog or representation.
        if {($target eq {dialog}) && [info exists Choice]} {
            return $Choice
        }
        if {$target eq {representation} && [info exists Representation]} {
            return $Representation
        }
        return -code error "No $target dropdown is available"
    }
    method NavigateList {operation args} {
        # Move within visible choices without changing the selected keys.
        #  operation - active, activate, see or view.
        #  args - Public key or validated viewport arguments.
        if {![info exists RowIds]} {
            return -code error {Expected a selection dialog}
        }
        switch -- $operation {
            view {
                lassign $args axis
                $Input ${axis}view {*}[lrange $args 1 end]
                return [$Input ${axis}view]
            }
            active {
                return [dict getdef $RowIds [$Input focus] {}]
            }
            activate - see {
                set key [lindex $args 0]
                if {![dict exists [my visible] $key]} {
                    return -code error "No visible choice '$key'"
                }
                set row [lindex [dict keys $RowIds] [lsearch -exact [dict values $RowIds] $key]]
                $Input see $row
                if {$operation eq {activate}} {
                    $Input focus $row
                }
                return
            }
        }
    }
    method ChoiceLabels {values} {
        # Map each combobox value to its own display label.
        #  values - All or filtered values.
        set labels {}
        foreach value $values {
            dict set labels $value $value
        }
        return $labels
    }
    method remember {args} {
        # Inspect or toggle the optional checkbox independently of the selected value.
        #  args - Optional boolean.
        if {![info exists Remember]} {
            return -code error {This dialog has no remember checkbox}
        }
        if {[llength $args]} {
            set Remember [expr {!![lindex $args 0]}]
        }
        return $Remember
    }
    method filter {args} {
        # Read or change a selection filter without changing the draft.
        #  args - Optional pattern.
        if {[info exists Choice]} {
            return [$Choice filter {*}$args]
        }
        if {![info exists RowIds]} {
            return -code error {The active dialog is not a selection form}
        }
        return [$Window.form.list filter {*}$args]
    }
    method visible {} {
        # Return matching IDs and labels in display order.
        if {[info exists Choice]} {
            return [my ChoiceLabels [$Choice matches]]
        }
        set choices [my choices]
        set result [dict create]
        foreach id [$Window.form.list visible] {
            dict set result $id [dict get $choices $id]
        }
        return $result
    }
    method CreateRepresentation {pane spec} {
        # Attach a secondary choice to eligible IDs on single-selection forms.
        #  pane - Filtered list pathname.
        #  spec - Values, enabled IDs and optional initial value.
        if {[$Input cget -selectmode] eq {multiple}} {
            return -code error {Representation requires single selection}
        }
        set values [dict get $spec values]
        set Enabled [dict get $spec enabled]
        set choices [my choices]
        foreach id $Enabled {
            if {![dict exists $choices $id]} {
                return -code error "Unknown representation choice '$id'"
            }
        }
        set initial [dict getdef $spec initial [lindex $values 0]]
        if {![llength $values] || ($initial ni $values)} {
            return -code error {Invalid initial representation}
        }
        # Keep the caption out of the list grid so it cannot reserve a blank left column.
        set bar [ttk::frame $pane.options]
        grid $bar -row 3 -column 1 -columnspan 2 -sticky e -pady {6 0}
        set Representation [::spicetracesurfer::gui::FilterCombobox $pane.representation -values $values -width 12]
        ttk::label $pane.caption -text Representation
        pack $pane.caption -in $bar -side left -padx {0 8}
        pack $Representation -in $bar -side left
        bind $Input <<TreeviewSelect>> [namespace code {my SyncRepresentation}]
        my SyncRepresentation
        if {![$Representation instate disabled]} {
            $Representation set $initial
        }
    }
    method SyncRepresentation {} {
        # Preserve a staged choice across queued selection events for the same ID.
        if {![info exists Representation]} {
            return
        }
        set choice [my value]
        if {[info exists LastChoice] && $choice eq $LastChoice} {
            return
        }
        $Representation unpost
        set LastChoice $choice
        if {[llength $choice] && ([lindex $choice 0] in $Enabled)} {
            $Representation state !disabled
            $Representation current 0
        } else {
            $Representation set {}
            $Representation state disabled
        }
    }
    method representation {args} {
        # Read or set the secondary draft. An ineligible choice reads as empty.
        #  args - Optional value from the supplied list.
        if {![info exists Representation]} {
            return -code error {This dialog has no representation selector}
        }
        my SyncRepresentation
        if {[llength $args]} {
            set value [lindex $args 0]
            if {([llength $args] != 1) || [$Representation instate disabled] ||\
                        ($value ni [$Representation cget -values])} {
                return -code error {Invalid or unavailable representation}
            }
            $Representation set $value
        }
        return [$Representation draft]
    }
    method RepresentationInput {} {
        # Resolve the enabled selector after synchronising any pending row change.
        my representation
        if {[$Representation instate disabled]} {
            return -code error {The representation selector is disabled}
        }
        return $Representation
    }
    method representationfilter {args} {
        # Read or change the search independently of the primary list and both drafts.
        #  args - Optional search pattern. An empty pattern clears the search.
        return [[my RepresentationInput] filter {*}$args]
    }
    method representationchoices {} {
        # Return matching representation values in display order.
        return [[my RepresentationInput] matches]
    }
    method draft {value} {
        # Replace the live draft without invoking the application callback.
        #  value - Literal text, one choice value or a list of selection keys.
        # Returns: The new text or selected keys in display order.
        if {[info exists Choice]} {
            if {$value ni [$Choice cget -values]} {
                return -code error "Unknown dialog choice '$value'"
            }
            $Choice set $value
        } elseif {![info exists RowIds]} {
            $Input delete 0 end
            $Input insert 0 $value
            $Input icursor end
        } else {
            set rows [dict create]
            dict for {row key} $RowIds {
                dict set rows $key $row
            }
            set selected [dict create]
            foreach key $value {
                if {![dict exists $rows $key]} {
                    return -code error "Unknown dialog choice '$key'"
                }
                dict set selected [dict get $rows $key] 1
            }
            if {([$Input cget -selectmode] ne {multiple}) && ([dict size $selected] > 1)} {
                return -code error {Single selection accepts at most one choice}
            }
            $Input selection set [dict keys $selected]
            foreach first [dict keys $selected] {
                if {![$Input item $first -hidden]} {
                    $Input focus $first
                    $Input see $first
                    break
                }
            }
            my SyncRepresentation
        }
        $Window.form.message configure -text {}
        return [my value]
    }
    method choose {operation {key {}}} {
        # Apply a selection gesture using the same keys as the callback.
        #  operation - select, toggle, selectall or clear.
        #  key - Literal choice key for select and toggle.
        # Returns: Selected keys in display order.
        if {[info exists Choice] && ($operation eq {select})} {
            return [my draft $key]
        }
        if {![info exists RowIds]} {
            return -code error {The active dialog is not a selection form}
        }
        switch -- $operation {
            select {
                return [my draft [list $key]]
            }
            toggle {
                set selected [my value]
                set index [lsearch -exact $selected $key]
                if {$index >= 0} {
                    return [my draft [lreplace $selected $index $index]]
                }
                if {[$Input cget -selectmode] eq {multiple}} {
                    return [my draft [linsert $selected end $key]]
                }
                return [my draft [list $key]]
            }
            selectall {
                if {[$Input cget -selectmode] ne {multiple}} {
                    return -code error {Select all requires a multiple-selection dialog}
                }
                return [my draft [concat [my value] [$Window.form.list visible]]]
            }
            clear {
                if {[$Input cget -selectmode] ne {multiple}} {
                    return [my draft {}]
                }
                set visible [my visible]
                return [my draft [lmap id [my value] {
                    if {[dict exists $visible $id]} {
                        continue
                    }
                    set id
                }]]
            }
            default {
                return -code error "Unknown selection operation '$operation'"
            }
        }
    }
    method accept {} {
        # Apply the draft, preserving it and displaying an inline message on error.
        #
        # Returns: True if accepted or false if the callback rejected the draft.
        return [my Submit true]
    }
    method Submit {report} {
        # Run the form callback once and close only after successful validation.
        #  report - Print a GUI error or propagate it to a command caller.
        try {
            set command [list {*}$ApplyCommand [my value]]
            if {[info exists Representation]} {
                lappend command [my representation]
            }
            if {[info exists Remember]} {
                lappend command $Remember
            }
            uplevel #0 $command
        } on error {message options} {
            $Window.form.message configure -text $message
            if {$report} {
                puts stderr $message
            }
            focus $Input
            if {![info exists RowIds]} {
                $Input selection range 0 end
            }
            if {!$report} {
                return -options $options $message
            }
            return false
        }
        my destroy
        return true
    }
    method CreateSelection {f choices initial multiple filter} {
        # Build a scrollable list with private row IDs and optional bulk actions.
        #  f - Dialog form.
        #  choices - Dictionary mapping caller IDs to display labels.
        #  initial - List of initially selected IDs.
        #  multiple - Allow independent toggling of several choices.
        #  filter - Show the search entry above the choices.
        if {!$multiple && ([llength $initial] > 1)} {
            return -code error {Single selection accepts at most one initial ID}
        }
        set selected [dict create]
        foreach id $initial {
            if {![dict exists $choices $id]} {
                return -code error "Unknown initial choice '$id'"
            }
            dict set selected $id 1
        }
        set pane [::spicetracesurfer::gui::FilteredList $f.list -choices $choices -multiple $multiple -filter $filter]
        grid $pane -row 1 -columnspan 3 -sticky nsew
        grid rowconfigure $f 1 -weight 1
        set Input $pane.choices
        if {$multiple} {
            set buttons [ttk::frame $pane.buttons]
            grid $buttons -row 1 -column 0 -sticky n -padx {0 12}
            ttk::button $buttons.all -text {Select all} -command [namespace code {my choose selectall}]
            ttk::button $buttons.none -text {Deselect all} -command [namespace code {my choose clear}]
            pack $buttons.all $buttons.none -fill x -pady 4
        }
        set RowIds [$pane rows]
        set rows [list]
        dict for {row id} $RowIds {
            if {[dict exists $selected $id]} {
                lappend rows $row
            }
        }
        if {[llength $rows]} {
            $Input selection set $rows
        }
        if {[dict size $RowIds]} {
            set row [lindex $rows 0]
            if {$row eq {}} {
                set row [lindex [dict keys $RowIds] 0]
            }
            $Input focus $row
            $Input see $row
        }
    }
    method WindowDestroyed {w} {
        # Release the dialog object if the window was destroyed externally.
        #  w - Widget receiving the destruction event.
        if {$w eq $Window} {
            my destroy
        }
    }
}

oo::configurable create ::spicetracesurfer::gui::PreferencesWindow {
    classmethod _ruffClassHook {} {
        # Supply the class overview and property descriptions to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                A reusable modal editor generated from the session preference specification. The apply callback
                receives option/value pairs and must return the committed dictionary.  Pages may contain a top notebook
                of sections. Navigation never reloads the draft.  Choice controls bind [FilterCombobox] to the draft
                array. On reopening, refresh each distinct values provider once before loading the draft.
            }
        }
    }
    self method unknown {w args} {
        # Construct the megawidget for a dot-prefixed pathname and delegate other class calls.
        #  w - Requested widget pathname or unrecognised class subcommand.
        #  args - Constructor arguments or arguments forwarded to the next implementation.
        #
        # Returns: The widget pathname on successful construction or the delegated result.
        if {[string match .* $w]} {
            set instance [[self] new $w {*}$args]
            if {$instance eq {}} {
                return
            }
            return $w
        }
        next $w {*}$args
    }
    variable Subwidgets Draft Fields Providers ApplyCommand PreviousFocus
    constructor {args} {
        # Build a withdrawn preferences window and bind its controls to the draft.
        #  args - Window pathname followed by required `-spec` and `-applycommand` options.
        #    Optional `-storagecommand` receives save, load, import or export. Set `-globalenabled`
        #    to false to offer only import and export.
        set arguments [argparse -inline -pfirst {
            path
            {-applycommand= -required}
            {-storagecommand= -default {}}
            {-globalenabled= -type boolean -default true}
            {-spec= -required}
        }]
        namespace path [linsert [namespace path] 0 ::spicetracesurfer::gui]
        set windowName [dict get $arguments path]
        set ApplyCommand [dict get $arguments applycommand]
        set PreviousFocus {}
        set pages [dict get $arguments spec]
        set Fields [dict create]
        set Providers [dict create]
        set Subwidgets(window) [toplevel $windowName]
        wm withdraw $windowName
        WindowReveal prepare $windowName
        wm title $windowName Preferences
        wm transient $windowName [winfo toplevel [winfo parent $windowName]]
        wm minsize $windowName 500 350
        set Subwidgets(container) [ttk::frame $windowName.container]
        pack $Subwidgets(container) -expand 1 -fill both
        my CreateNotebook $pages
        my LoadDraft {}
        my CreateButtons [dict get $arguments storagecommand] [dict get $arguments globalenabled]
        rename ::$windowName ::$windowName.top
        rename [self] ::$windowName
        wm protocol $windowName WM_DELETE_WINDOW [namespace code {my hide}]
        bind $windowName <Escape> [namespace code {my hide}]
        bind $windowName <Destroy> +[namespace code {my WindowDestroyed %W}]
    }
    method show {preferences} {
        # Raise the window and take a local grab when opening it.
        #  preferences - Dictionary of preference keys and values.
        #
        # Opening a withdrawn window refreshes dynamic choices and reloads the draft. Raising an already visible
        # window preserves pending edits.
        set w $Subwidgets(window)
        if {[wm state $w] eq {withdrawn}} {
            set PreviousFocus [focus]
            my RefreshChoices
            my LoadDraft $preferences
            $w.top configure -background [ttk::style lookup TFrame -background]
            wm deiconify $w
            tkwait visibility $w
            grab set $w
        }
        raise $w
        focus $w
    }
    method hide {} {
        # Release the dialog grab, withdraw the window and restore focus if possible.
        set w $Subwidgets(window)
        if {[info exists Subwidgets(file)] && [::ttkmenu::posted] eq "$Subwidgets(file).menu"} {
            ::ttkmenu::unpost
        }
        set input [::spicetracesurfer::gui::FilterCombobox postedIn $w]
        if {($input ne {}) && [winfo toplevel $input] eq $w} {
            $input unpost
        }
        if {[grab current $w] eq $w} {
            grab release $w
        }
        wm withdraw $w
        if {($PreviousFocus ne {}) && [winfo exists $PreviousFocus]} {
            focus $PreviousFocus
        }
    }
    method Page {name} {
        # Select a validated page or read the live notebook selection.
        #  name - Page name or empty for a query.
        set book $Subwidgets(notebook)
        if {$name ne {}} {
            $book select $book.$name
        }
        return [winfo name [$book select]]
    }
    method Section {name} {
        # Query or select a top tab on the current page.
        #  name - Section identifier or empty for a query.
        set page [$Subwidgets(notebook) select]
        set book $page.sections
        if {![winfo exists $book] || ([winfo class $book] ne {TNotebook})} {
            if {$name ne {}} {
                return -code error {The selected preference page has no sections}
            }
            return {}
        }
        if {$name ne {}} {
            if {"$book.$name" ni [$book tabs]} {
                return -code error "Unknown preference section '$name'"
            }
            $book select $book.$name
        }
        return [winfo name [$book select]]
    }
    method FilterChoices {opts} {
        # Access the live search for an enum or provider-backed preference on any page.
        #  opts - Field switch in option, optional pattern to set or visible to list matches.
        #
        # Returns: The filter text or matching values in the original order.
        set option [dict get $opts option]
        set key [string range $option 1 end]
        if {![string match -* $option] || ![dict exists $Fields $key]} {
            return -code error "Unknown preference '$option'"
        }
        if {![info exists Subwidgets(choice,$key)]} {
            return -code error "Preference '$option' has no dropdown"
        }
        set input $Subwidgets(choice,$key)
        if {[dict exists $opts widget]} {
            return $input
        }
        if {[dict exists $opts visible]} {
            return [$input matches]
        }
        if {[dict exists $opts pattern]} {
            return [$input filter [dict get $opts pattern]]
        }
        return [$input filter]
    }
    method Draft {{changes {}}} {
        # Update only validated fields and read the same variables as the controls.
        #  changes - Optional dictionary of parsed preference values.
        #
        # Returns: The draft in specification order, including unfinished text.
        dict for {key value} $changes {
            if {[dict get $Fields $key type] eq {boolean}} {
                set value [expr {$value ? {true} : {false}}]
            }
            set Draft($key) $value
        }
        return [dict map {key field} $Fields {
            set Draft($key)
        }]
    }
    method CommitDraft {close} {
        # Submit the full draft and refresh it with the values accepted by the session.
        #  close - Withdraw the dialog after a successful submission.
        #
        # Returns: Committed preferences. Errors propagate before the window or draft changes.
        set arguments [list]
        dict for {key value} [my Draft] {
            lappend arguments -$key $value
        }
        set preferences [uplevel #0 [list {*}$ApplyCommand {*}$arguments]]
        my LoadDraft $preferences
        if {$close} {
            my hide
        }
        return $preferences
    }
    method Apply {close} {
        # Report button errors in the console while keeping rejected input editable.
        #  close - True for OK, false for Apply.
        try {
            my CommitDraft $close
        } on error {message options} {
            puts stderr "Invalid preferences: $message"
            return false
        }
        return true
    }
    method WindowDestroyed {w} {
        # Destroy the object when the toplevel itself receives a destruction event.
        #  w - Widget pathname received by the callback.
        if {$w eq $Subwidgets(window)} {
            my destroy
        }
    }
    method CreateNotebook {pages} {
        # Create a notebook tab for each nonempty page in specification order.
        #  pages - Ordered page triples from the session specification.
        #
        # Section identifiers belong to each page. Field names belong to the entire draft.
        set w $Subwidgets(container)
        set Subwidgets(notebook) [ttk::notebook $w.notebook -style Preferences.TNotebook]
        foreach {name title options} $pages {
            if {![dict size $options]} {
                continue
            }
            set frame [ttk::frame $w.notebook.$name -padding 15]
            $Subwidgets(notebook) add $frame -text $title -sticky nsew
            if {[dict exists $options sections]} {
                set book [ttk::notebook $frame.sections]
                pack $book -fill both -expand yes
                foreach {section label fields} [dict get $options sections] {
                    set tab [ttk::frame $book.$section -padding 10]
                    $book add $tab -text $label -sticky nsew
                    my CreateFields $tab $fields
                }
            } else {
                my CreateFields $frame $options
            }
        }
        grid $Subwidgets(notebook) -row 0 -column 0 -sticky nsew
        grid rowconfigure $w 0 -weight 1
        grid columnconfigure $w 0 -weight 1
    }
    method CreateFields {frame options} {
        # Populate a page or section with controls sharing one draft.
        #  frame - Parent of the generated controls.
        #  options - Ordered field specifications.
        grid columnconfigure $frame 1 -weight 1
        set row 0
        dict for {key field} $options {
            if {[dict exists $Fields $key]} {
                return -code error "Duplicate preference '$key'"
            }
            dict set Fields $key $field
            my CreateControl $frame $row $key $field
            incr row
        }
    }
    method CreateControl {frame row key field} {
        # Place a field editor and bind it to the corresponding draft entry.
        #  frame - Parent frame for the preference page.
        #  row - Zero-based grid row.
        #  key - Preference name without the leading dash.
        #  field - Field specification dictionary.
        #
        # Booleans use checkbuttons, integers use spinboxes and enums use filterable comboboxes. Strings with a
        # provider use a combobox. Other strings and doubles use entries so partial input can survive until
        # validation.
        set w $frame.$key
        set label [dict get $field label]
        set var [my varname Draft]($key)
        switch -exact -- [dict get $field type] {
            boolean {
                ttk::checkbutton $w -text $label -variable $var -onvalue true -offvalue false
                grid $w -row $row -column 0 -columnspan 2 -sticky w -pady 5
                return
            }
            integer {
                ttk::spinbox $w -from [dict get $field min] -to [dict getdef $field max 10000]\
                        -increment [dict getdef $field step 1] -textvariable $var
            }
            enum {
                set Subwidgets(choice,$key) [FilterCombobox $w -values [dict get $field values] -textvariable $var]
            }
            double {
                # Permit partial input such as a sign or incomplete exponent until Apply.
                ttk::entry $w -textvariable $var
            }
            string {
                if {[dict exists $field valuescommand]} {
                    set Subwidgets(choice,$key) [FilterCombobox $w -textvariable $var]
                    dict lappend Providers [dict get $field valuescommand] $w
                } else {
                    ttk::entry $w -textvariable $var
                }
            }
            default {
                return -code error "Unknown preference type for '$key'"
            }
        }
        ttk::label $frame.${key}Label -text $label
        grid $frame.${key}Label -row $row -column 0 -sticky w -pady 5 -padx {0 15}
        grid $w -row $row -column 1 -sticky ew -pady 5
    }
    method RefreshChoices {} {
        # Call each distinct provider once and share its choices among the associated controls.
        dict for {command widgets} $Providers {
            set values [uplevel #0 [list {*}$command]]
            foreach widget $widgets {
                $widget configure -values $values
            }
        }
    }
    method LoadDraft {preferences} {
        # Populate draft values, using field defaults for missing keys.
        #  preferences - Dictionary of preference keys and values.
        dict for {key field} $Fields {
            if {[dict exists $preferences $key]} {
                set Draft($key) [dict get $preferences $key]
            } else {
                set Draft($key) [Session preferenceDefault $field]
            }
        }
    }
    method PostFileMenu {} {
        # Use the shared themed presenter and let it restore the Preferences grab on dismissal.
        set button $Subwidgets(file)
        if {![winfo viewable $button] || [grab current $button] ne $Subwidgets(window)} {
            return -code error {The Preferences window must be active}
        }
        ::spicetracesurfer::gui::PresentMenu $button.menu [winfo rootx $button]\
                [expr {[winfo rooty $button] + [winfo height $button]}]
    }
    method CreateButtons {storage enabled} {
        # Build the dialog actions for accepting, cancelling and applying changes.
        #  storage - Optional callback prefix for preference file operations.
        #  enabled - Whether the session has a global file.
        set w $Subwidgets(container)
        set frame [ttk::frame $w.buttons]
        ttk::button $frame.defaults -text {Restore defaults} -command [namespace code {my LoadDraft {}}]
        pack $frame.defaults -side left -padx 4
        if {$storage ne {}} {
            set Subwidgets(file) [ttk::button $frame.file -text {File ▾} -width 7 -command [namespace code {my PostFileMenu}]]
            bind $frame.file <Down> [namespace code {my PostFileMenu}]
            set menu [menu $frame.file.menu -tearoff 0]
            $menu add command -label {Save as defaults} -command [list {*}$storage save]
            $menu add command -label {Reload saved} -command [list {*}$storage load]
            if {!$enabled} {
                $menu entryconfigure 0 -state disabled
                $menu entryconfigure 1 -state disabled
            }
            $menu add separator
            $menu add command -label {Import...} -command [list {*}$storage import]
            $menu add command -label {Export...} -command [list {*}$storage export]
            pack $frame.file -side left -padx 4
        }
        set Subwidgets(ok) [ttk::button $frame.ok -text OK -command [namespace code {my Apply true}]]
        set Subwidgets(cancel) [ttk::button $frame.cancel -text Cancel -command [namespace code {my hide}]]
        set Subwidgets(apply) [ttk::button $frame.apply -text Apply -command [namespace code {my Apply false}]]
        pack $Subwidgets(apply) $Subwidgets(cancel) $Subwidgets(ok) -side right -padx 4
        grid $frame -row 1 -column 0 -sticky ew -padx 4 -pady {0 8}
    }
    destructor {
        # Remove the destruction binding and dispose of the toplevel if it still exists.
        if {[info exists Subwidgets(window)] && [winfo exists $Subwidgets(window)]} {
            bind $Subwidgets(window) <Destroy> {}
            destroy $Subwidgets(window)
        }
    }
}

oo::configurable create ::spicetracesurfer::gui::Session {
    classmethod _ruffClassHook {} {
        # Supply the class overview and property descriptions to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Owns the main window and committed preferences. It coordinates the panels through events and
                callbacks and supplies their initial options.
            }
        }
    }
    variable ToolbarIcons ToolbarAfter ClickSelect
    variable WidgetsPaths PropertyTarget PropertyAfter CalculationDataSource Evaluator EvalNamespace Evaluating\
            FileDataSources SourceRenameEnabled PreviousErrorHandler FocusAfter DragTag DragState DragThreshold\
            ToggleablePanes PaneVisibility Preferences DefaultFamilies Recording Recorded Executing Managers Previous\
            PendingAdd GraphState SelectedPage
    self method preferenceFields {pages} {
        # Check page and field definitions and index the fields by preference name.
        #  pages - Ordered page triples from the session specification.
        #
        # Returns: An ordered dictionary mapping unique keys to field specifications.
        if {[llength $pages] % 3} {
            return -code error {Expected page name, title and options for each preference page}
        }
        set fields [dict create]
        set names [list]
        foreach {name title options} $pages {
            if {$name in $names} {
                return -code error "Duplicate preference page '$name'"
            }
            lappend names $name
            if {[llength $options] % 2} {
                return -code error "Expected preference names and definitions on page '$name'"
            }
            if {[dict exists $options sections]} {
                set options [my preferenceFields [dict get $options sections]]
            }
            foreach {key field} $options {
                if {[dict exists $fields $key]} {
                    return -code error "Duplicate preference '$key'"
                }
                if {[llength [dict getdef $field targets {}]] % 2} {
                    return -code error "Expected widget and option pairs for preference '$key'"
                }
                dict set fields $key $field
            }
        }
        return $fields
    }

    self method preferenceDefault {field} {
        # Resolve a runtime default after the first plot has established RBC capabilities.
        #  field - Preference definition with an optional defaultcommand prefix.
        if {[dict exists $field defaultcommand]} {
            return [uplevel #0 [dict get $field defaultcommand]]
        }
        return [dict get $field default]
    }

    self method preferenceArguments {fields} {
        # Compile the field definitions into an argparse specification for partial updates.
        #  fields - Indexed field definitions.
        #
        # A trusted `validate` expression sees `$arg` and runs alongside the type and range checks. For enums with
        # a custom expression, membership is checked in the expression as well.
        #
        # Returns: Argument definitions without defaults for omitted switches.
        set definition [list]
        dict for {key field} $fields {
            set option [list -${key}=]
            set checks [list]
            set type [dict get $field type]
            switch -exact -- $type {
                boolean {
                    lappend option -type boolean
                }
                enum {
                    set values [dict get $field values]
                    if {[dict exists $field validate]} {
                        # argparse does not allow -enum and -validate on the same option.
                        lappend checks [format {$arg in [%s]} [list list {*}$values]]
                    } else {
                        lappend option -enum $values
                    }
                }
                integer -
                double {
                    lappend option -type $type
                    foreach bound {min max} op {>= <=} {
                        if {[dict exists $field $bound]} {
                            set limit [dict get $field $bound]
                            if {![string is $type -strict $limit] || [string equal -nocase $limit NaN]} {
                                return -code error "Invalid $bound for preference '$key'"
                            }
                            lappend checks [format {$arg %s %s} $op [list $limit]]
                        }
                    }
                    if {[dict exists $field min] && [dict exists $field max] &&\
                                [dict get $field min] > [dict get $field max]} {
                        return -code error "Minimum exceeds maximum for preference '$key'"
                    }
                }
                string {
                    lappend checks {$arg ne {}}
                }
                default {
                    return -code error "Unknown preference type for '$key'"
                }
            }
            if {[dict exists $field validate]} {
                lappend checks [format {(%s)} [dict get $field validate]]
            }
            if {[llength $checks]} {
                lappend option -validate [join $checks { && }]
                if {[dict exists $field errormsg]} {
                    lappend option -errormsg [dict get $field errormsg]
                }
            }
            lappend definition $option
        }
        return $definition
    }
    classmethod preferenceUpdates {fields preferences} {
        # Group changed values by target widget and deduplicate actions in specification order.
        #  fields - Indexed field definitions.
        #  preferences - Dictionary of preference keys and values.
        #
        # Returns: A two-element list containing action names and a dictionary of widget option lists.
        set actions [dict create]
        set options [dict create]
        dict for {key field} $fields {
            if {![dict exists $preferences $key]} {
                continue
            }
            foreach action [dict getdef $field actions {}] {
                dict set actions $action 1
            }
            foreach {widget option} [dict getdef $field targets {}] {
                dict lappend options $widget $option [dict get $preferences $key]
            }
        }
        return [list [dict keys $actions] $options]
    }
    classmethod preferenceSpec {} {
        # Read the shared definition used to build and validate the preferences dialog.
        #
        # Returns: Ordered triples of page name, tab title and field dictionary.
        my variable PreferenceSpec
        return $PreferenceSpec
    }
    classmethod fontFamilies {} {
        # Query installed font families when opening the preferences window.
        #
        # Returns: Sorted unique family names preceded by `default`.
        return [linsert [lsort -dictionary -unique [font families]] 0 default]
    }
    initialize {
        variable ConsoleOptions
        const ConsoleOptions {
            bracehighlighting    lightbrace
            commandhighlighting  lightcmd
            historysubstitution  subhistory
            hoterrors            hoterrors
            showmultiplematches  showmultiple
            showmenubar          showmenu
            showstatusbar        showstatusbar
            scrollbar            scrollypos
        }
        variable PreferenceSpec
        # Each page supplies a widget name, a title and ordered preference definitions.
        # A sections entry supplies another ordered list of name, title and field triples.
        # Boolean fields create checkbuttons, integers create spinboxes and enums use filterable
        # comboboxes. Doubles use entries with optional inclusive min and max limits checked
        # on submission. A string uses an entry unless a valuescommand supplies choices.
        # A valuescommand is a trusted Tcl command prefix returning a list of strings.
        # A defaultcommand supplies the runtime default after widget creation and on reset.
        # Its static default must be usable during initial construction on every build.
        # targets lists widget and option pairs. actions lists Session methods without arguments.
        # A field can use both. Shared actions run once in declaration order, before runtime configuration.
        # Settings without either are read at startup. Keep this definition usable without Tk.
        const PreferenceSpec {
            general General {
                opaqueResize {label {Resize panes continuously} type boolean default true\
                                      targets {topLayout -opaqueresize plotsPanel -opaqueresize}}
                winMaximized {label {Start maximized} type boolean default true}
                winWidth {label {Window width} type integer default 1200 min 640 step 10}
                winHeight {label {Window height} type integer default 800 min 480 step 10}
            }
            appearance Appearance {
                theme {label Theme type enum default dark values {light dark} actions {setTheme}}
                fontFamily {label {Interface font} type string default default actions {setFonts}
                                 valuescommand {::spicetracesurfer::gui::Session fontFamilies}}
                fontSize {label {Interface font size} type integer default 10 min 6 max 40 actions {setFonts}}
                fixedFontFamily {label {Fixed-width font} type string default default actions {setFonts}\
                                         valuescommand {::spicetracesurfer::gui::Session fontFamilies}}
                fixedFontSize {label {Fixed-width font size} type integer default 10 min 6 max 40 actions {setFonts}}
            }
            editor {Script editor} {
                editorFontFamily {label {Editor font} type string default default actions {StyleEditor}
                                  valuescommand {::spicetracesurfer::gui::Session fontFamilies}}
                editorFontSize {label {Font size (0 follows fixed font)} type integer default 0 min 0 max 72 actions {StyleEditor}}
                editorTabWidth {label {Spaces per tab} type integer default 4 min 1 max 16 actions {StyleEditor}}
                editorIndent {label {Automatic indentation} type boolean default true actions {StyleEditor}}
                editorHighlight {label {Syntax highlighting} type boolean default true actions {StyleEditor}}
                editorNumbers {label {Line numbers} type boolean default true actions {StyleEditor}}
                editorCurrent {label {Highlight current line} type boolean default true actions {StyleEditor}}
                editorWrap {label {Word wrap} type boolean default false actions {StyleEditor}}
            }
            data Data {
                rawDialect {label {RAW dialect} type enum default ask values {ask generic ltspice}}
                dataGroupByType {label {Group traces by type} type boolean default true\
                                         targets {dataPanel -groupbytype}}
                dataShowHeadings {label {Show column headings} type boolean default true\
                                          targets {dataPanel -showheadings}}
            }
            plots Plots {sections {
                general General {
                    showPlotTitles {label {Show pane titles on graphs} type boolean default false\
                                            targets {plotsPanel -showplottitles}}
                    showPlotLegend {label {Show graph legends} type boolean default true\
                                            targets {plotsPanel -showplotlegend}}
                    phaseUnits {label {New phase projections} type enum default degrees values {degrees radians}}
                    traceLabelFormat {label {Trace label format} type enum default full values {short plot full}\
                                              targets {plotsPanel -tracelabelformat}}
                    plotRenderer {label {Screen renderer} type string default default\
                                          defaultcommand {::spicetracesurfer::gui::PlotPreferences defaultRenderer}\
                                          valuescommand {::spicetracesurfer::gui::PlotPreferences renderers}\
                                          validate {$arg in [::spicetracesurfer::gui::PlotPreferences renderers]}\
                                          errormsg {Unknown or unavailable plot renderer}\
                                          targets {plotsPanel -renderer}}
                    plotGrid {label {Graph grid} type enum default default values {default on off}\
                                      targets {plotsPanel -plotgrid}}
                    followTrace {label {Focus the destination pane when adding a waveform} type boolean default true\
                                         targets {plotsPanel -followtrace}}
                    plotTooltips {label {Show pane tooltips} type boolean default true targets {plotsPanel -tooltips}}
                    plotShowStructure {label {Outline split regions} type boolean default true\
                                               targets {plotsPanel -showstructure}}
                }
                graph Graph {
                    trackResize {label {Resize tracks by dragging} type boolean default true\
                                         targets {plotsPanel -trackresize}}
                    trackScroll {label {Scroll tracks} type boolean default false targets {plotsPanel -trackscroll}}
                    trackLegendMode {label {Track legends} type enum default global values {global perTrack both}\
                                             targets {plotsPanel -tracklegendmode}}
                    trackLegendPosition {label {Track legend position} type enum default ne\
                                                 values {nw n ne w center e sw s se}\
                                                 targets {plotsPanel -tracklegendposition}}
                    graphLegendPosition {label {Legend position} type enum default right\
                                                 values {left right top bottom} targets {plotsPanel -legendposition}}
                    graphLegendRows {label {Top/bottom rows (0 = auto)} type integer default 0 min 0 max 10000\
                                             targets {plotsPanel -legendrows}}
                }
                polar Polar {
                    polarAngleUnits {label {Polar angle units} type enum default radians values {radians degrees}\
                                             targets {plotsPanel -angleunits}}
                    polarDataCoordinates {label {Polar data coordinates} type enum default cartesian\
                                                  values {cartesian polar} targets {plotsPanel -datacoordinates}}
                    polarLegendPosition {label {Legend position} type enum default top\
                                                 values {left right top bottom nw n ne w center e sw s se}\
                                                 targets {plotsPanel -polarlegendposition}}
                    polarLegendRows {label {Top/bottom rows (0 = auto)} type integer default 0 min 0 max 10000\
                                             targets {plotsPanel -polarlegendrows}}
                }
                smith Smith {
                    smithAngleUnits {label {Smith angle units} type enum default radians values {radians degrees}\
                                             targets {plotsPanel -smithangleunits}}
                    smithDataCoordinates {label {Smith data coordinates} type enum default cartesian\
                                                  values {cartesian polar} targets {plotsPanel -smithdatacoordinates}}
                    smithGrid {label {Smith grid} type enum default impedance values {impedance admittance both}\
                                       targets {plotsPanel -smithgrid}}
                    smithDataFormat {label {Smith complex input} type enum default gamma\
                                             values {gamma impedance admittance} targets {plotsPanel -cdataformat}}
                    smithZ0 {label {Smith reference impedance (Ω)} type double default 50.0\
                                     validate {$arg > 0 && $arg < Inf} targets {plotsPanel -z0}}
                    smithLegendPosition {label {Legend position} type enum default top\
                                                 values {left right top bottom nw n ne w center e sw s se}\
                                                 targets {plotsPanel -smithlegendposition}}
                    smithLegendRows {label {Top/bottom rows (0 = auto)} type integer default 0 min 0 max 10000\
                                             targets {plotsPanel -smithlegendrows}}
                }
            }}
        }
        variable PreferenceFields
        variable DefaultPreferences
        variable PreferencesArgDefinition
        const PreferenceFields [my preferenceFields $PreferenceSpec]
        const DefaultPreferences [dict map {key field} $PreferenceFields {
            dict get $field default
        }]
        const PreferencesArgDefinition [my preferenceArguments $PreferenceFields]

        # Each target maps public info keys to Inspector metadata. Missing fields are read-only.
        # A preference supplies the editor and default caption. @ expands to the plot type.
        # A policy replaces the effective value. An editable row defaults to configure.
        variable PropertySpec
        const PropertySpec {
            source {
                name            {editor text action rename}
                filepath        {label File}
                filetype        {label Format}
                csvdelimiter    {label Delimiter}
                csvheader       {label Header type boolean}
                csvencoding     {label Encoding}
                csvbatchsize    {label {Batch size}}
                csvnametemplate {label {Name template}}
                renameEnabled   {label Renamable type boolean}
            }
            rawplot {
                plotname {label Analysis}
            }
            trace {
                name               {editor text action rename}
                numtype            {label {Number type}}
                stale              {type boolean}
                axisstatus         {label {Axis status}}
                axisoverride       {label {Axis mode}}
                axis               {action traceAxis}
                axisrepresentation {label {X representation} editor {choice real imag mag ph} action representation}
                phaseunits         {label {Phase units}}
                axisphaseunits     {label {X phase units}}
            }
            plot {
                locked              {type boolean}
                title               {editor text action plotRename}
                inheritpreferences  {label Inherit editor boolean action inherit}
                showplottitles      {label {Show title} preference showPlotTitles}
                showplotlegend      {label {Show legends} preference showPlotLegend}
                renderer            {label Renderer preference plotRenderer}
                plotgrid            {label {Grid mode} preference plotGrid}
                tracelabelformat    {label Labels preference traceLabelFormat}
                legendposition      {preference @LegendPosition}
                legendrows          {preference @LegendRows}
                trackresize         {preference trackResize}
                trackscroll         {preference trackScroll}
                tracklegendposition {preference trackLegendPosition}
                tracklegendmode     {preference trackLegendMode}
                datacoordinates     {label {Data coordinates} preference @DataCoordinates}
                angleunits          {label {Angle units} preference @AngleUnits}
                smithgrid           {preference smithGrid}
                cdataformat         {label {Complex input} preference smithDataFormat}
                z0                  {label {Reference impedance (Ω)} preference smithZ0}
                mode                {label {Crosshairs mode} editor {choice current closest none disabled} action crosshairs}
                format              {label {Closest format} action crosshairs}
                halo                {label {Search halo (px)} editor text action crosshairs}
                interpolate         {editor boolean action crosshairs}
                single              {label {Single closest waveform} editor boolean action crosshairs}
                hide                {label {Hide crosshair lines} editor boolean action crosshairs}
            }
            track {
                grid           {label {Grid visibility} editor {choice auto on off} policy gridpolicy}
                legend         {label {Legend visibility} editor {choice auto on off} policy legendpolicy}
                gridx          {label {Grid X axis} policy gridxpolicy}
                gridy          {label {Grid Y axis} policy gridypolicy}
                legendposition {label {Legend position} preference trackLegendPosition policy legendpositionpolicy}
                weight         {label {Fit weight} editor text}
                height         {label {Scroll height (px)} editor text}
                minheight      {label {Minimum height (px)} editor text}
                yaxes          {label {Left Y axes}}
                y2axes         {label {Right Y axes}}
            }
            axis {
                id             {label {Axis ID}}
                key            {label {Quantity key}}
                name           {editor text action axisRename}
                followname     {label {Title follows name} editor boolean}
                title          {editor text}
                limits         {label {Displayed limits}}
                min            {label Minimum editor text}
                max            {label Maximum editor text}
                logscale       {label Logarithmic editor boolean}
                descending     {label Reversed editor boolean}
                hide           {label Hidden editor boolean}
                loose          {label {Round limits} editor {choice false true always}}
                showticks      {label {Show ticks} editor boolean}
                stepsize       {label {Major step} editor text}
                subdivisions   {editor text}
                rotate         {label {Label angle} editor text}
                ticklength     {label {Tick length} editor text}
                linewidth      {label {Line width} editor text}
                titlealternate {label {Alternate title} editor boolean}
            }
            waveform {
                selected        {editor boolean action selection}
                hideplot        {label {Hide waveform} editor boolean}
                label           {editor text}
                followlabel     {label {Follow trace label} editor boolean}
                mapx            {label {X axis} action waveformAxis}
                mapy            {label {Y axis} action waveformAxis}
                xdata           {label {X trace}}
                ydata           {label {Y trace}}
                datacoordinates {label {Data coordinates} preference @DataCoordinates policy coordinatepolicy}
                angleunits      {label {Angle units} preference @AngleUnits policy angleunitpolicy}
                cdataformat     {label {Complex input} preference smithDataFormat policy cdataformatpolicy}
                z0              {label {Reference impedance (Ω)} preference smithZ0 policy z0policy}
                color           {label {Line colour} editor text}
                linewidth       {label {Line width} editor text}
                dashes          {editor text}
                pixels          {label {Symbol size} editor text}
                outline         {label {Symbol outline} editor text}
                fill            {label {Symbol fill} editor text}
                symbol          {editor {choice auto none circle square triangle diamond plus cross arrow splus scross}}
            }
        }
    }
    variable PreferenceFile
    constructor {path args} {
        # Initialise appearance, construct the panel layout and install the trace drag bindings.
        #  path - Existing Tk toplevel pathname.
        #  args - Optional `-configdir directory` or `-noconfig`.
        set options [argparse -inline -exact {
            {-configdir= -help {Use a custom settings directory}}
            {-noconfig -help {Disable the default settings file}}
        }]
        classvariable DefaultPreferences PreferenceFields
        namespace import ::splitlayout::splitlayout
        namespace import ::rbc::graphtoolbar::graphtoolbar
        namespace path [linsert [namespace path] 0 ::spicetracesurfer::gui]
        set WidgetsPaths(topWinPath) $path
        if {[wm state $path] ne {withdrawn}} {
            wm withdraw $path
        }
        WindowReveal prepare $path false
        set FileDataSources {}
        set Preferences $DefaultPreferences
        set warnings {}
        set PreferenceFile [SettingsStore path $options]
        set pending [my StartupPreferences warnings]
        my InitializeThemes
        my ActivateTheme
        my InitializeFonts
        wm title $WidgetsPaths(topWinPath) {SpiceTraceSurfer}
        my SetWindowGeometry
        set DragThreshold 5
        lassign [my preferenceUpdates $PreferenceFields $Preferences] actions options
        my CreateTopLayout $options
        # Resolve build-dependent defaults before mapping, using the first real graph.
        dict for {key field} $PreferenceFields {
            if {[dict exists $field defaultcommand]} {
                set value [Session preferenceDefault $field]
                if {[dict exists $pending $key]} {
                    if {[catch {my StartupPreference $key [dict get $pending $key]} checked]} {
                        lappend warnings "$key: $checked"
                    } else {
                        set value $checked
                    }
                }
                my preferences -$key $value
            }
        }
        my InitializeEvaluator
        my InstallActions
        ::spicetracesurfer::gui::commands::Install [self]
        my InitializeTraceDrag
        foreach action $actions {
            my $action
        }
        wm protocol $WidgetsPaths(topWinPath) WM_DELETE_WINDOW [namespace code {my Close}]
        my ShowWindow
        foreach warning $warnings {
            puts stderr "Preferences ($PreferenceFile): $warning"
        }
        set PreviousErrorHandler [interp bgerror {}]
        interp bgerror {} [namespace code {my BackgroundError}]
    }
    destructor {
        if {[info exists ToolbarAfter]} {
            after cancel $ToolbarAfter
        }
        foreach key [array names ToolbarIcons] {
            image delete $ToolbarIcons($key)
        }
        if {[info exists PropertyAfter]} {
            after cancel $PropertyAfter
        }
        if {[info exists PreviousErrorHandler] && ([interp bgerror {}] eq [namespace code {my BackgroundError}])} {
            interp bgerror {} $PreviousErrorHandler
        }
        if {[info exists FocusAfter]} {
            after cancel $FocusAfter
        }
        set Recording 0
        ::spicetracesurfer::gui::commands::Uninstall [self]
        # Destroying the root also removes Tk's bind command.
        if {[info exists DragTag]} {
            foreach event [bind $DragTag] {
                bind $DragTag $event {}
            }
        }
        if {[winfo exists $WidgetsPaths(topWinPath)]} {
            destroy $WidgetsPaths(topWinPath)
        }
        foreach object {Evaluator CalculationDataSource} {
            if {[info exists $object] && [info object isa object [set $object]]} {
                [set $object] destroy
            }
        }
    }
    method destroy {} {
        # Keep the evaluator and its result source alive until the running script returns.
        if {[info exists Evaluating] && $Evaluating} {
            return -code error {Cannot close the session during evaluation}
        }
        next
    }
    method Close {} {
        # Check the document before closing through File, WM or session close.
        if {$Evaluating} {error {Cannot close the session during evaluation}}
        if {[$WidgetsPaths(editor) confirm]} {my destroy}
    }
    method SetWindowGeometry {} {
        # Set the normal and minimum sizes while the window is still withdrawn.
        set w $WidgetsPaths(topWinPath)
        set width [dict get $Preferences winWidth]
        set height [dict get $Preferences winHeight]
        wm geometry $w ${width}x${height}
        wm minsize $w 640 480
    }
    method WindowState {window state} {
        # Query the window manager or request a state without caching asynchronous results.
        #  window - Session toplevel or a floating pane's managed frame.
        #  state - Empty for a query, otherwise normal, zoomed or iconic.
        #
        # X11 reports maximization separately from the normal or iconic window state.
        # Keep a withdrawn startup window unmapped until ShowWindow deiconifies it.
        if {[tk windowingsystem] eq {x11}} {
            set current [wm state $window]
            if {$state eq {}} {
                if {($current eq {normal}) && [wm attributes $window -zoomed]} {
                    return zoomed
                }
                return $current
            }
            if {$state eq {iconic}} {
                wm iconify $window
            } else {
                wm attributes $window -zoomed [expr {$state eq {zoomed}}]
                if {$current eq {iconic}} {
                    wm deiconify $window
                }
            }
        } elseif {$state eq {}} {
            return [wm state $window]
        } else {
            wm state $window $state
        }
        return $state
    }
    method ShowWindow {} {
        # Process pending startup geometry and theme changes before showing the session window.
        set w $WidgetsPaths(topWinPath)
        update idletasks
        if {[dict get $Preferences winMaximized] && ([tk windowingsystem] in {win32 x11})} {
            my WindowState $w zoomed
        }
        wm deiconify $w
    }
    method InitializeThemes {} {
        # Prepare the Arc and Equilux styles used by the session and its panels.
        foreach theme {arc equilux} {
            ttk::style theme settings $theme {
                set bg [ttk::style lookup TFrame -background]
                set fg [ttk::style lookup TLabel -foreground]
                set field [ttk::style lookup Treeview -background]
                set accent [ttk::style lookup Treeview -background selected]
                set border [ColorsBlender blendColors $bg $fg 0.25]
                set grip [ColorsBlender blendColors $bg $fg 0.35]
                set sash [ColorsBlender blendColors $bg $fg 0.10]
                set selectedFg [ttk::style lookup Treeview -foreground selected white]
                set hover [ColorsBlender blendColors $bg $fg 0.12]
                ttk::style configure TMenubar -font TkMenuFont -background $bg -foreground $fg -bordercolor $border\
                        -activebackground $hover -activeforeground $fg -selectedbackground $accent -selectedforeground\
                        $selectedFg -disabledforeground [ColorsBlender blendColors $bg $fg 0.55]
                ttk::style configure TPopupMenu -font TkMenuFont -background $field -foreground $fg -bordercolor\
                        $border -separatorcolor [ColorsBlender blendColors $field $fg 0.20] -activebackground $accent\
                        -activeforeground $selectedFg -disabledforeground [ColorsBlender blendColors $field $fg 0.55]
                ttk::style configure Splitlayout.TFrame -background $bg
                ttk::style configure SplitlayoutHeader.TLabel -background $bg -foreground $fg
                ttk::style configure SplitlayoutLeaf.TFrame -background $field -bordercolor $border -focuscolor $accent
                ttk::style configure SplitlayoutHeader.TSeparator -background $border
                ttk::style configure SplitlayoutTabAdd.Toolbutton -foreground $fg
                set preview $accent
                if {$theme eq {equilux}} {
                    set preview $::ttk::theme::equilux::colors(-focuscolor)
                }
                ttk::style configure SplitlayoutPreview.TFrame -background $preview
                ttk::style configure SplitlayoutStructure.TFrame -background $bg -bordercolor $border\
                        -activecolor $preview
                ttk::style configure TPanedwindow -background $sash
                ttk::style configure Sash -background $grip -sashthickness 5 -gripsize 24
                ttk::style configure TPopupMenu -indicatormode svg
                set errorColor [expr {$theme eq {equilux} ? {#ffb454} : {#a64400}}]
                ttk::style configure DialogError.TLabel -foreground $errorColor
                # preferences widget
                set sidebar $field
                set hover [ColorsBlender blendColors $sidebar $fg 0.12]
                set selectedFg [ttk::style lookup Treeview -foreground selected white]
                ttk::style layout Preferences.TNotebook {
                    Notebook.fill -sticky nswe
                }
                ttk::style layout Preferences.TNotebook.Tab {
                    Notebook.fill -sticky nswe -children {
                        Notebook.padding -sticky nswe -children {
                            Notebook.focus -sticky nswe -children {
                                Notebook.label -sticky nswe
                            }
                        }
                    }
                }
                # Expose the same left edge as the Data tree beside the Properties tab.
                ttk::style layout InspectorProperties.TFrame {Treeview.field -sticky nswe}
                ttk::style layout Data.TNotebook [ttk::style layout Preferences.TNotebook]
                ttk::style layout Data.TNotebook.Tab [ttk::style layout Preferences.TNotebook.Tab]
                ttk::style configure Data.TNotebook -background $sidebar -tabposition wn -tabplacement new\
                        -tabmargins 0 -padding 0 -borderwidth 0
                ttk::style configure Data.TNotebook.Tab -background $sidebar -foreground $fg -textangle 90\
                        -padding {4 10} -expand 0 -font TkDefaultFont
                ttk::style map Data.TNotebook.Tab -background [list selected $accent active $hover]\
                        -foreground [list selected $selectedFg active $fg] -expand [list selected 0 active 0 {} 0]
                ttk::style configure Preferences.TNotebook -background $sidebar -tabposition wn -tabplacement new\
                        -tabmargins 0 -padding 0 -borderwidth 0
                ttk::style configure Preferences.TNotebook.Tab -background $sidebar -foreground $fg -anchor w\
                        -padding {16 10} -expand 0 -font TkDefaultFont
                ttk::style map Preferences.TNotebook.Tab -background [list selected $accent active $hover]\
                        -foreground [list selected $selectedFg active $fg] -expand [list selected 0 active 0 {} 0]
                ttk::style configure Preferences.TNotebook\
                        -mintabwidth [expr {9 * [font metrics TkDefaultFont -linespace]}]
            }
        }
        ttk::style theme settings equilux {
            ttk::style map Treeview -background {{selected focus} #356893 selected #48596a}\
                    -foreground {{selected focus} #ffffff selected #e0e0e0}
            ttk::style configure SplitlayoutLeaf.TFrame -bordercolor $::ttk::theme::equilux::colors(-window)\
                    -focuscolor $::ttk::theme::equilux::colors(-focuscolor)
        }
        # Native menus still used by other packages.
        option add *Menu.activeForeground white
        option add *Menu.borderWidth 1
        option add *Menu.activeBorderWidth 0
        option add *Menu.relief flat
        option add *Menu.activeRelief flat
        option add *Menu.disabledForeground #929292
        # native combobox drop-down menus
        bind ComboboxListbox <Map> {+
            %W configure -background [ttk::style lookup TPopupMenu -background]\
                                            -foreground [ttk::style lookup TPopupMenu -foreground]\
                                            -selectbackground [ttk::style lookup TPopupMenu -activebackground]\
                                            -selectforeground [ttk::style lookup TPopupMenu -activeforeground]\
                                            -selectborderwidth 0
        }
    }
    method InitializeFonts {} {
        # Choose default families and initialise the Tk font resources.
        if {[tk windowingsystem] eq {win32}} {
            set DefaultFamilies(fontFamily) {Segoe UI}
            set DefaultFamilies(fixedFontFamily) Consolas
        } else {
            set DefaultFamilies(fontFamily) [font actual TkDefaultFont -family]
            set DefaultFamilies(fixedFontFamily) [font actual TkFixedFont -family]
        }
        option add *font TkDefaultFont
        option add *Text.font TkFixedFont
        option add *Menu.font TkMenuFont
        ::tooltip::tooltip configure -font TkTooltipFont
    }
    method setFonts {} {
        # Apply the current interface and fixed-width font preferences to the named fonts and plots.
        set fontFamily [dict get $Preferences fontFamily]
        set fixedFontFamily [dict get $Preferences fixedFontFamily]
        if {$fontFamily eq {default}} {
            set fontFamily $DefaultFamilies(fontFamily)
        }
        if {$fixedFontFamily eq {default}} {
            set fixedFontFamily $DefaultFamilies(fixedFontFamily)
        }
        font configure TkDefaultFont -family $fontFamily -size [dict get $Preferences fontSize]
        font configure TkTextFont -family $fontFamily -size [dict get $Preferences fontSize]
        font configure TkTooltipFont -family $fontFamily -size [dict get $Preferences fontSize]
        font configure TkHeadingFont -family $fontFamily -size [dict get $Preferences fontSize] -weight bold
        font configure TkFixedFont -family $fixedFontFamily -size [dict get $Preferences fixedFontSize]
        font configure TkMenuFont -family $fontFamily -size [dict get $Preferences fontSize]
        # Canvas headings cache measured text widths.
        $WidgetsPaths(menubarPath) refresh
        my StyleEditor
        $WidgetsPaths(properties) refreshStyle
        $WidgetsPaths(dataPanel) refreshGroupStyle
        $WidgetsPaths(plotsPanel) setFonts -fontFamily $fontFamily -fontSize [dict get $Preferences fontSize]\
                -fixedFontFamily $fixedFontFamily -fixedFontSize [dict get $Preferences fixedFontSize]
    }
    method ActivateTheme {} {
        # Select the session theme and match the classic Tk toplevel to the frame background.
        # This step can run before any child widgets exist.
        #
        # Returns: The active ttk theme name.
        if {[dict get $Preferences theme] eq {light}} {
            set theme arc
        } else {
            set theme equilux
        }
        if {[ttk::style theme use] ne $theme} {
            ttk::style theme use $theme
        }
        $WidgetsPaths(topWinPath) configure -background [ttk::style lookup TFrame -background]
        return $theme
    }
    method setTheme {} {
        # Apply the selected theme to the existing menus, tooltips and embedded console.
        set theme [my ActivateTheme]
        set book $WidgetsPaths(dataBook)
        foreach frame [linsert [$book tabs] 0 $book.body] {
            $frame configure -background [ttk::style lookup TFrame -background]
        }
        # tooltip options
        ::tooltip::tooltip configure -background [ttk::style lookup Treeview -background]\
                -foreground [ttk::style lookup TLabel -foreground]
        # drop-down menu options
        option add *Menu.background [ttk::style lookup TFrame -background]
        option add *Menu.foreground [ttk::style lookup TLabel -foreground]
        option add *Menu.activeBackground [ttk::style lookup SplitlayoutLeaf.TFrame -focuscolor]
        option add *Menu.disabledForeground [ttk::style lookup TLabel -foreground disabled]
        option add *Menu.selectColor [ttk::style lookup TLabel -foreground]
        my SetMenusTheme .
        # console theme options
        upvar #0 ::ttk::theme::${theme}::colors palette
        upvar #0 ::tkcon::COLOR colors
        set colors(bg) $palette(-window)
        set colors(disabled) $palette(-disabledfg)
        switch $theme {
            arc {
                array set colors {stdin #353b45 prompt #8f4433 stdout #245ba5 stderr #b52c36 proc #207343 var #f8dce8\
                                          blink #ffe7a3}
                set selection #3569a4
            }
            equilux {
                array set colors {stdin #dddddd prompt #e5b77b stdout #91caff stderr #ff9393 proc #9ed99c var #604461\
                                          blink #68562e}
                set selection #315b80
            }
        }
        set colors(cursor) $colors(stdin)
        $WidgetsPaths(editor) palette [array get colors] $selection
        ::tkcon::tkcon console configure -background $colors(bg) -foreground $colors(stdin) -insertbackground\
                $colors(cursor) -selectbackground $selection -selectforeground white -inactiveselectbackground\
                $selection -borderwidth 0 -selectborderwidth 0
        foreach tag {stdin stdout stderr prompt proc} {
            ::tkcon::tkcon console tag configure $tag -foreground $colors($tag)
        }
        foreach tag {var blink} {
            ::tkcon::tkcon console tag configure $tag -background $colors($tag)
        }
        ::tkcon::tkcon console tag configure find -background $colors(blink)
    }
    method SetMenusTheme {w} {
        # Apply the active theme colours to all menus in a widget subtree.
        #  w - Widget pathname received by the callback.
        if {[winfo class $w] eq {Menu}} {
            foreach resource {background foreground activeBackground activeForeground disabledForeground selectColor} {
                set value [option get $w $resource [string toupper $resource 0 0]]
                if {$value ne {}} {
                    $w configure -[string tolower $resource] $value
                }
            }
        }
        foreach child [winfo children $w] {
            my SetMenusTheme $child
        }
    }
    ### Session toolbar
    method CreateToolbar {} {
        # Keep focus in the plot while invoking a navigation button.
        set bar [ttk::frame [string trimright $WidgetsPaths(topWinPath) .].toolbar -padding {4 2}]
        set WidgetsPaths(toolbar) $bar
        set ClickSelect 0
        foreach {key label} {
            reset       {Reset zoom}
            previous    {Previous zoom}
            autoscaleX  {Autoscale X}
            autoscaleY  {Autoscale Y across all tracks}
            autoscale   {Autoscale all axes}
            clickselect {Select waveforms with one click}
        } {
            if {$key eq {autoscaleX}} {
                pack [ttk::separator $bar.scaleDivider -orient vertical] -side left -fill y -padx 5 -pady 3
            }
            set ToolbarIcons($key) [image create photo]
            if {$key eq {clickselect}} {
                pack [ttk::separator $bar.divider -orient vertical] -side left -fill y -padx 5 -pady 3
                ttk::checkbutton $bar.$key -style Toolbutton -image $ToolbarIcons($key) -variable [my varname ClickSelect]\
                        -command [namespace code {my GuiAction session clickselect $ClickSelect}]
            } else {
                set ToolbarIcons($key,disabled) [image create photo]
                ttk::button $bar.$key -style Toolbutton -state disabled\
                        -image [list $ToolbarIcons($key) disabled $ToolbarIcons($key,disabled)]\
                        -command [namespace code [list my ToolbarView $key]]
            }
            $bar.$key configure -takefocus 0 -padding 4
            ::tooltip::tooltip $bar.$key $label
            pack $bar.$key -side left -padx 1
        }
        bind $bar <<ThemeChanged>> [namespace code {my RefreshToolbarIcons}]
        my RefreshToolbarIcons
        my WatchToolbarFocus $WidgetsPaths(topWinPath)
        my WatchToolbarFocus [winfo parent $WidgetsPaths(plotsPanel)]
        pack $bar -side top -fill x -before $WidgetsPaths(topLayout)
    }
    method RefreshToolbarIcons {} {
        # Recolour the original vector artwork for the current theme.
        set fg [ttk::style lookup Toolbutton -foreground {} [ttk::style lookup TLabel -foreground]]
        set dim [ttk::style lookup TLabel -foreground disabled $fg]
        foreach key [array names ToolbarIcons] {
            lassign [split $key ,] name state
            set color [expr {$state eq {disabled} ? $dim : $fg}]
            $ToolbarIcons($key) configure -format svg -data [Icons svg $name $color]
        }
    }
    method WatchToolbarFocus {frame} {
        # A pane frame becomes a toplevel when floated.
        #  frame - Session window, plots panel or individual plot frame.
        foreach event {<FocusIn> <FocusOut>} {
            bind $frame $event +[namespace code {my QueueToolbarFocus}]
        }
    }
    method QueueToolbarFocus {} {
        # Wait until Tk finishes transferring focus between pane descendants.
        if {![info exists ToolbarAfter]} {
            set ToolbarAfter [after idle [namespace code {my RefreshToolbarFocus}]]
        }
    }
    method RefreshToolbarFocus {} {
        # Enable navigation only while a visible plot has keyboard focus.
        unset -nocomplain ToolbarAfter
        if {![info exists Managers] || ![winfo exists $WidgetsPaths(toolbar)]} {
            return
        }
        lassign [my ToolbarTarget] plot type
        foreach key {reset previous autoscale} {
            $WidgetsPaths(toolbar).$key state [expr {$plot eq {} ? {disabled} : {!disabled}}]
        }
        foreach key {autoscaleX autoscaleY} {
            $WidgetsPaths(toolbar).$key state [expr {$type eq {graph} ? {!disabled} : {disabled}}]
        }
    }
    method ToolbarTarget {} {
        # Read live focus for both the button states and their commands.
        # Returns: Plot title and type, or an empty list outside a plot.
        set plot [::spicetracesurfer::gui::commands::pane::Focused plot [self]]
        if {$plot ne {}} {
            set record [::spicetracesurfer::gui::commands::Graph [self] [dict create plot $plot]]
            return [list $plot [dict get $record type]]
        }
    }
    method ToolbarView {operation} {
        # Resolve the current title at invocation so renames and tab changes are respected.
        #  operation - Navigation button key.
        lassign [my ToolbarTarget] plot type
        if {$plot eq {}} {
            return
        }
        if {$operation in {autoscaleX autoscaleY}} {
            if {$type eq {graph}} {
                my GuiAction view autoscale $plot -dimension [dict get {autoscaleX x autoscaleY y} $operation]
            }
        } else {
            my GuiAction view $operation $plot
        }
    }
    method ClickSelect {{enabled {}}} {
        # Query or apply the same input mode to all plots, including detached and hidden panes.
        #  enabled - Optional boolean.
        if {$enabled ne {}} {
            set ClickSelect [expr {!!$enabled}]
            foreach w [$WidgetsPaths(plotsPanel) plotWindows] {
                ::spicetracesurfer::gui::commands::Call $w SetClickSelect $ClickSelect
            }
        }
        return $ClickSelect
    }
    method CreateMenu {} {
        # Construct the application menu bar and its session commands.
        set parent [string trimright $WidgetsPaths(topWinPath) .]
        set model [menu $parent.mainMenu -tearoff 0]
        set fileMenu [menu $model.file -tearoff 0]
        set viewMenu [menu $model.view -tearoff 0 -postcommand [namespace code {my UpdateViewMenu}]]
        $model add cascade -label File -underline 0 -menu $fileMenu
        $model add cascade -label View -underline 0 -menu $viewMenu
        my CreateRecordingMenu $model
        set WidgetsPaths(menubarPath) [::ttkmenu::menubar $parent.menubar -menu $model]
        $fileMenu add command -label "Open raw..." -underline 0\
                -command [namespace code {my GuiAction data browse -type raw}]
        $fileMenu add command -label "Open CSV..." -underline 0\
                -command [namespace code {my GuiAction data browse -type csv}]
        $fileMenu add command -label Preferences... -command [namespace code {my GuiAction prefs show}]
        $fileMenu add command -label {Close session} -underline 0 -command [namespace code {my Close}]
        dict for {name data} $ToggleablePanes {
            set displayedName [dict get $data name]
            set frame [dict get $data frame]
            $viewMenu add checkbutton -label $displayedName -variable [namespace current]::PaneVisibility($name)\
                    -command [namespace code [list my TogglePane $frame]]
        }
    }
    method CreateInspector {parent options} {
        # Keep both tools independent of the native notebook pages during tab switches.
        #  parent - Stable content frame of the Inspector pane.
        #  options - Initial DataPanel property pairs.
        set book [ttk::notebook $parent.book -style Data.TNotebook]
        set WidgetsPaths(dataBook) $book
        set bg [ttk::style lookup TFrame -background]
        set view [::frame $book.body -background $bg -borderwidth 0 -highlightthickness 0]
        set WidgetsPaths(dataPanel) [DataPanel $view.dataPanel -actioncommand [namespace code {my GuiAction data}]\
                                             {*}$options]
        set WidgetsPaths(properties) [PropertyEditor $view.properties]
        foreach {key label} {dataPanel Data properties Properties} {
            set page [::frame $book.$key -background $bg -borderwidth 0 -highlightthickness 0]
            foreach event {<Map> <Configure>} {
                bind $page $event [namespace code [list my FitInspector $page]]
            }
            raise $view $page
            $book add $page -text $label
        }
        bind $book <<NotebookTabChanged>> [namespace code {my ShowInspectorPage}]
        my ShowInspectorPage
        pack $book -expand 1 -fill both
    }
    method FitInspector {page} {
        # Track the selected page rectangle through resizing, theme changes and redocking.
        #  page - Notebook placeholder that mapped or changed geometry.
        set book $WidgetsPaths(dataBook)
        if {([$book select] ne $page) || ![winfo ismapped $page]} {
            return
        }
        place $book.body -bordermode ignore -x [winfo x $page] -y [winfo y $page] -width [winfo width $page]\
                -height [winfo height $page]
    }
    method ShowInspectorPage {} {
        # Switch tools without ever unmapping the viewport or rebuilding either tool.
        set book $WidgetsPaths(dataBook)
        set page [$book select]
        set tool $WidgetsPaths([winfo name $page])
        set current [lindex [place slaves $book.body] 0]
        if {$current eq $tool} {
            return
        }
        if {$current ne {}} {
            place forget $current
        }
        place $tool -relwidth 1 -relheight 1
    }
    method CreateTopLayout {options} {
        # Create the outer splitlayout, populate its panes and connect the panel callbacks.
        #  options - Dictionary of constructor option lists keyed by widget role.
        set WidgetsPaths(topLayout)\
                [splitlayout [string trimright $WidgetsPaths(topWinPath) .].topLayout\
                         -resizeinterval 32 -draghandles true -showstructure true -tabmanagement independent\
                         -tooltips true -lockbuttonmode outer -protectlastpane true\
                         -leafopts {-border true -borderwidth 1 -focusoutline true -focuswidth 1}\
                         -menupostcommand ::spicetracesurfer::gui::PresentMenu\
                         -headeropts {-titlealign left -closeaction hide -buttons {lock dock close} -borderwidth 1\
                                              -relief flat} {*}[dict getdef $options topLayout {}]]
        set manager $WidgetsPaths(topLayout)
        pack $manager -fill both -expand 1
        set rootNode [$manager root]
        lassign [$manager split $rootNode -orient horizontal -ratio 0.2] leftNode rightNode
        $manager constraints $leftNode -nodestroy yes
        $manager constraints $rightNode -nodestroy yes
        lassign [$manager split $rightNode -orient vertical -ratio 0.8] topRightNode bottomRightNode
        # Fixed pages share one pane, including when the Inspector floats.
        set leftNodeFrame [$manager frame $leftNode]
        my CreateInspector $leftNodeFrame [dict getdef $options dataPanel {}]
        $manager header $leftNode -title Inspector
        dict append ToggleablePanes dataPanel [dict create name Inspector frame $leftNodeFrame]
        bind $WidgetsPaths(dataPanel) <<DataPanelContext>> [namespace code {my DataContextMenu %d}]
        # create PlotsPanel
        set topRightNodeFrame [$manager frame $topRightNode]
        $manager header $topRightNode -title {Plots panel}
        set WidgetsPaths(plotsPanel) [PlotsPanel $topRightNodeFrame.plotsPanel\
                -actioncommand [namespace code {my PlotAction}]\
                -keepfocuscommand [namespace code {my ConsoleHasFocus}] {*}[dict getdef $options plotsPanel {}]]
        pack $WidgetsPaths(plotsPanel) -expand 1 -fill both
        dict append ToggleablePanes plotsPanel [dict create name {Plots panel} frame $topRightNodeFrame]
        # Establish the editor's return slot before hiding it.
        lassign [$manager split $bottomRightNode -orient horizontal -ratio 0.5] bottomRightNode editorNode
        # create console
        set bottomRightNodeFrame [$manager frame $bottomRightNode]
        $manager header $bottomRightNode -title Console
        namespace eval ::app {}
        ::tkcon::Embed $bottomRightNodeFrame.console -ttkmenu 1 -namespace ::app\
                -closecommand [namespace code {my CloseConsole}]\
                -contextmenucommand [namespace code {my AddConsoleContexts}]\
                -errorcommand [namespace code {my RevealConsole}]
        set ::tkcon::PRIV(event) [::tkcon::EvalSlave history nextid]
        set ::tkcon::PRIV(cmdbuf) {}
        my InstallConsoleActions
        set WidgetsPaths(console) $bottomRightNodeFrame.console
        WindowReveal watch $WidgetsPaths(console)
        pack $WidgetsPaths(console) -fill both -expand 1
        dict append ToggleablePanes console [dict create name Console frame $bottomRightNodeFrame]
        set editorFrame [$manager frame $editorNode]
        $manager header $editorNode -title {Script editor}
        $manager minsize $editorNode 300 200
        set WidgetsPaths(editor) [ScriptEditor $editorFrame.editor [namespace code {my EditorAction}]]
        pack $WidgetsPaths(editor) -fill both -expand 1
        dict set ToggleablePanes editor [dict create name {Script editor} frame $editorFrame]
        $manager hide $editorNode
        # create menubar
        my CreateMenu
        pack $WidgetsPaths(menubarPath) -side top -fill x -before $WidgetsPaths(topLayout)
        my CreateToolbar
    }
    method RevealConsole {} {
        # Restore a hidden console in its previous docking state after TkCon displays an error.
        my RevealPanel console
    }
    method RevealPanel {key} {
        # Reveal a pane for transient feedback or navigation without recording a layout edit.
        #  key - Toggleable pane key, console or dataPanel.
        set manager $WidgetsPaths(topLayout)
        set frame [dict get $ToggleablePanes $key frame]
        if {[$manager state $frame] ne {hidden}} {
            return
        }
        set previous [focus -displayof $frame]
        set wasExecuting $Executing
        set Executing 1
        try {
            $manager show $frame
            if {$Recording} {
                my RememberLayout panel
            }
        } finally {
            set Executing $wasExecuting
        }
        # Splitlayout closes its tab editor on a later notebook resize. Finish the docked
        # geometry pass while the editor still has its validation guard set.
        if {[winfo toplevel $frame] ne $frame} {
            if {[winfo exists $previous] && ([winfo class $previous] eq {TEntry})} {
                update idletasks
            }
            return
        }
        # A promoted floating frame may be activated by the window manager during mapping.
        if {$previous ne {}} {
            if {[info exists FocusAfter]} {
                after cancel $FocusAfter
            }
            my RestorePanelFocus $frame $previous
            set FocusAfter [after idle [namespace code [list my RestorePanelFocus $frame $previous]]]
        }
    }
    method RestorePanelFocus {frame previous} {
        # Reverse activation of a floating pane without overriding a later user focus change.
        #  frame - Revealed content frame.
        #  previous - Widget that held keyboard focus when the error was reported.
        unset -nocomplain FocusAfter
        if {![winfo exists $previous] || ![winfo viewable $previous]} {
            return
        }
        set current [focus -displayof $previous]
        if {($current ne {}) && ([winfo toplevel $current] eq $frame)} {
            focus -force $previous
        }
    }
    method ReportError {message options} {
        # Display one diagnostic with the original stack available through TkCon's error link.
        #  message - User-facing description.
        #  options - Tcl return options from catch, try or the background exception handler.
        ::tkcon::EmbeddedError $message [dict getdef $options -errorinfo {}]
    }
    method BackgroundError {message options} {
        # Handle uncaught binding and asynchronous errors for the lifetime of this session.
        #  message - Interpreter diagnostic.
        #  options - Original Tcl error options.
        if {[catch {my ReportError $message $options}]} {
            catch {puts stderr $message}
        }
    }
    method GuiAction {group operation args} {
        # Run a GUI action that needs no local recovery. Editors handle rejection themselves.
        #  group - Application command group.
        #  operation - Public operation name.
        #  args - Public command arguments.
        #
        # Returns: The command result on success or an empty string on failure.
        try {
            return [my Execute $group $operation {*}$args]
        } on error {message options} {
            my ReportError $message $options
            return
        }
    }
    method CheckFocusRequest {} {
        # Avoid switching pages or moving focus away from an active grab.
        if {[grab current $WidgetsPaths(topWinPath)] ne {}} {
            return -code error {Cannot transfer keyboard focus while a grab is active}
        }
    }
    method FocusWidget {widget} {
        # Give an explicit focus request precedence over deferred floating pane restoration.
        #  widget - Live pane frame or the data tree.
        if {[info exists FocusAfter]} {
            after cancel $FocusAfter
            unset FocusAfter
        }
        if {$widget eq [dict get $ToggleablePanes console frame]} {
            set widget $::tkcon::PRIV(console)
        }
        if {$widget eq [dict get $ToggleablePanes editor frame]} {
            set widget [$WidgetsPaths(editor) subwidget text]
        }
        raise [winfo toplevel $widget]
        focus $widget
    }
    method RevealData {row activate} {
        # Share tree navigation between data see and data activate without changing selection.
        #  row - Validated tree item, or empty to preserve the navigation row.
        #  activate - Also move item and keyboard focus.
        if {$row ne {} && [[$WidgetsPaths(dataPanel) subwidget treeview] item $row -hidden]} {
            return -code error {The requested row is hidden by the trace filter}
        }
        if {$activate} {
            my CheckFocusRequest
        }
        my InspectorPage data
        my ShowInspectorPage
        set panel $WidgetsPaths(dataPanel)
        set tree [$panel subwidget treeview]
        if {$row ne {}} {
            $tree see $row
            ::spicetracesurfer::gui::commands::Call $panel SyncFoldButton
        }
        if {$activate} {
            if {$row ne {}} {
                $tree focus $row
            }
            my FocusWidget $tree
        }
    }
    method ConsoleHasFocus {} {
        # Check the current pane identity because docking can replace its leaf ID.
        #
        # Returns: True while the docked or floating console pane contains the keyboard focus.
        set manager $WidgetsPaths(topLayout)
        set id [$manager locate $WidgetsPaths(console) -state {docked floating}]
        return [expr {($id ne {}) && [$manager hasfocus $id]}]
    }
    method ActiveDialog {} {
        # Resolve only the innermost application form belonging to this session.
        # Returns: The current ModalDialog or empty for unrelated grabs and other windows.
        set owner $WidgetsPaths(topWinPath)
        set dialog [grab current $owner]
        set input [::spicetracesurfer::gui::FilterCombobox postedIn $owner]
        if {$input ne {}} {
            set dialog [winfo toplevel $input]
        }
        if {($dialog eq {}) || ![info object isa typeof ::$dialog ::spicetracesurfer::gui::ModalDialog]} {
            return
        }
        for {set w $dialog} {$w ne {}} {set w [winfo parent $w]} {
            if {$w eq $owner} {
                return $dialog
            }
        }
        return
    }
    method PreferencePath {{file {}}} {
        # Resolve an explicit filename or the session's default preference file.
        #  file - Optional import or export filename.
        if {$file ne {}} {
            return [file normalize $file]
        }
        return $PreferenceFile
    }
    method SavePreferences {file} {
        # Write committed changes only. Draft edits and local plot overrides stay out of the file.
        #  file - Resolved preferences filename.
        classvariable PreferenceFields
        set values {}
        dict for {key field} $PreferenceFields {
            set value [dict get $Preferences $key]
            if {$value ne [Session preferenceDefault $field]} {
                dict set values $key $value
            }
        }
        return [SettingsStore write $file $values]
    }
    method LoadPreferences {file} {
        # Resolve missing values against factory defaults and validate the entire update before applying it.
        #  file - Resolved preferences filename.
        classvariable PreferenceFields
        set values [SettingsStore read $file]
        set options {}
        dict for {key field} $PreferenceFields {
            lappend options -$key [dict getdef $values $key [Session preferenceDefault $field]]
        }
        set result [my Execute prefs set {*}$options]
        set window [my OpenPreferencesWindow]
        if {$window ne {}} {
            ::spicetracesurfer::gui::commands::Call $window LoadDraft $result
        }
        return $result
    }
    method StartupPreference {key value} {
        # Validate an individual saved value against the same definition used by prefs set.
        #  key - Known preference name.
        #  value - Value read from disk.
        classvariable PreferencesArgDefinition PreferenceFields
        set parsed [argparse -inline -exact $PreferencesArgDefinition [list -$key $value]]
        set value [dict get $parsed $key]
        if {[dict get $PreferenceFields $key type] eq {boolean}} {
            return [expr {$value ? {true} : {false}}]
        }
        return $value
    }
    method StartupPreferences {warningsVar} {
        # Read startup overrides. Defer capability-dependent values until the first graph exists.
        #  warningsVar - Caller variable collecting diagnostics for the embedded console.
        classvariable PreferenceFields
        upvar 1 $warningsVar warnings
        set pending {}
        if {$PreferenceFile eq {} || ![file exists $PreferenceFile]} {
            return {}
        }
        if {[catch {SettingsStore read $PreferenceFile} values]} {
            lappend warnings $values
            return {}
        }
        dict for {key value} $values {
            if {![dict exists $PreferenceFields $key]} {
                lappend warnings "Unknown preference '$key'"
            } elseif {[dict exists $PreferenceFields $key defaultcommand]} {
                dict set pending $key $value
            } elseif {[catch {my StartupPreference $key $value} checked]} {
                lappend warnings "$key: $checked"
            } else {
                dict set Preferences $key $checked
            }
        }
        return $pending
    }
    method PreferenceFileAction {action} {
        # Route the Preferences window file menu through the public command handlers.
        #  action - Save, reload, import or export.
        set arguments {}
        if {$action in {import export}} {
            set window [my OpenPreferencesWindow]
            set options [list -parent $window -filetypes {{{Preferences} {.dict}} {{All files} *}}]
            if {$action eq {import}} {
                set file [tk_getOpenFile {*}$options]
                set action load
            } else {
                set file [tk_getSaveFile {*}$options -defaultextension .dict -initialfile preferences.dict]
                set action save
            }
            if {$file eq {}} {
                return
            }
            lappend arguments $file
        }
        try {
            if {$action eq {save}} {
                my Execute prefs apply
            }
            my Execute prefs $action {*}$arguments
        } on error {message options} {
            my ReportError $message $options
        }
    }
    method OpenPreferencesWindow {} {
        # Return the currently open editor or empty without constructing or raising it.
        if {[info exists WidgetsPaths(preferences)] && [winfo exists $WidgetsPaths(preferences)] &&\
                    ([wm state $WidgetsPaths(preferences)] ne {withdrawn})} {
            return $WidgetsPaths(preferences)
        }
        return
    }
    method showPreferences {} {
        # Create the preferences window on first use and show it with the current session values.
        if {![info exists WidgetsPaths(preferences)] || ![winfo exists $WidgetsPaths(preferences)]} {
            set parent [string trimright $WidgetsPaths(topWinPath) .]
            set WidgetsPaths(preferences) [PreferencesWindow $parent.preferences -spec [Session preferenceSpec]\
                    -applycommand [namespace code {my Execute prefs set}]\
                    -storagecommand [namespace code {my PreferenceFileAction}] -globalenabled [expr {$PreferenceFile ne {}}]]
        }
        $WidgetsPaths(preferences) show [my preferences]
    }
    method resetPreferences {} {
        # Submit the complete set of defaults through the normal preference update path.
        #
        # Returns: The resulting preferences dictionary.
        classvariable PreferenceFields
        set arguments [list]
        dict for {key field} $PreferenceFields {
            lappend arguments -$key [Session preferenceDefault $field]
        }
        return [my preferences {*}$arguments]
    }
    method PropagatePreferences {changed} {
        # Run the affected session actions, then configure each target with its grouped options.
        #  changed - Dictionary containing only the changed preference values.
        classvariable PreferenceFields
        lassign [my preferenceUpdates $PreferenceFields $changed] actions options
        foreach action $actions {
            my $action
        }
        dict for {widget arguments} $options {
            $WidgetsPaths($widget) configure {*}$arguments
        }
    }
    method preferences {args} {
        # Query or update the session preferences.
        #  args - No arguments, one option name or a sequence of option/value pairs.
        #
        # Pass a single switch such as `-theme` to read its value. Supply option/value pairs to update several
        # fields together. Only changed values propagate to existing widgets.
        #
        # Returns: The requested value for one switch, or the full dictionary for a query without arguments or an
        # update.
        classvariable PreferencesArgDefinition PreferenceFields
        switch [llength $args] {
            0 {
                return $Preferences
            }
            1 {
                set option [lindex $args 0]
                set key [string range $option 1 end]
                if {![string match -* $option] || ![dict exists $Preferences $key]} {
                    return -code error "Unknown preference '$option'"
                }
                return [dict get $Preferences $key]
            }
        }
        set arguments [argparse -inline -exact $PreferencesArgDefinition]
        set changed [list]
        dict for {key value} $arguments {
            if {[dict get $PreferenceFields $key type] eq {boolean}} {
                set value [expr {$value ? {true} : {false}}]
            }
            if {$value ne [dict get $Preferences $key]} {
                dict set changed $key $value
            }
        }
        if {[dict size $changed]} {
            set Preferences [dict merge $Preferences $changed]
            my PropagatePreferences $changed
        }
        return $Preferences
    }
    method UpdateViewMenu {} {
        # Refresh menu checkbuttons from the layout, counting floating panes as visible.
        dict for {name data} $ToggleablePanes {
            set displayedName [dict get $data name]
            set frame [dict get $data frame]
            set PaneVisibility($name) [expr {[$WidgetsPaths(topLayout) state $frame] ne {hidden}}]
        }
    }
    method TogglePane {frame} {
        # Resolve the menu entry by its stable frame, including an undocked console.
        dict for {key pane} $ToggleablePanes {
            if {[dict get $pane frame] eq $frame} {
                set hidden [expr {[$WidgetsPaths(topLayout) state $frame] eq {hidden}}]
                my GuiAction panel [expr {$hidden ? {show} : {hide}}] [dict get $pane name]
                return
            }
        }
    }
    ### Fixed data pane and property inspection
    method PropertyPath {kind object member} {
        # Resolve the current public address without retaining mutable display names.
        #  kind - Source, RAW plot, trace, plot, track, waveform or axis identifier.
        #  object - Model object or PlotWindow.
        #  member - Track name, waveform name, RBC axis ID or empty.
        switch -- $kind {
            source {
                return [list [$object configure -name]]
            }
            rawplot {
                return [list [[$object configure -source] configure -name] [$object configure -name]]
            }
            trace {
                return [list [::spicetracesurfer::gui::commands::TracePath $object]]
            }
            plot - track - waveform - axis {
                dict for {title record} [::spicetracesurfer::gui::commands::Graphs $WidgetsPaths(plotsPanel)] {
                    if {[dict get $record window] eq $object} {
                        if {$kind eq {plot}} {
                            return [list $title]
                        }
                        if {$kind eq {track}} {
                            if {$member ni [$object graph track order]} {
                                return
                            }
                            return [list $title $member]
                        }
                        if {$kind eq {axis}} {
                            if {$member ni [$object graph axis names]} {
                                return
                            }
                            set path [list $title [$object axisName $member]]
                            set track [dict get [$object axisOwnership $member] track]
                            if {$track ne {}} {
                                lappend path -track $track
                            }
                            return $path
                        }
                        if {$member in [$object graph element names]} {
                            return [list $title $member]
                        }
                    }
                }
            }
        }
        return
    }
    method RequestProperties {kind object {member {}}} {
        # Convert an explicit GUI request into a public session command.
        #  kind - Target kind.
        #  object - Clicked model object or plot window.
        #  member - Optional track name, waveform name or RBC axis ID.
        set path [my PropertyPath $kind $object $member]
        if {[llength $path]} {
            my GuiAction session properties $kind {*}$path
        }
    }
    method ShowProperties {kind object member} {
        # Pin the requested object and reveal the shared page, even in a hidden data pane.
        #  kind - Target kind.
        #  object - Object resolved by the public command.
        #  member - Track name, waveform name, RBC axis ID or empty.
        set PropertyTarget [list $kind $object $member [info object creationid $object]]
        if {$kind eq {axis}} {
            lappend PropertyTarget [::spicetracesurfer::gui::commands::Call $object AxisSerial $member]
        }
        my RefreshProperties true
        my InspectorPage properties
        return
    }
    method InspectorPage {page} {
        # Query or show a fixed page while retaining the current property target.
        #  page - Data or properties in lower case, or empty to query without revealing.
        set book $WidgetsPaths(dataBook)
        if {$page ne {}} {
            my RevealPanel dataPanel
            set key [expr {$page eq {data} ? {dataPanel} : {properties}}]
            $book select $book.$key
        }
        return [expr {[$book select] eq "$book.dataPanel" ? {data} : {properties}}]
    }
    method QueueProperties {} {
        # Coalesce command and widget notifications until the current action finishes.
        if {[info exists PropertyTarget] && ![info exists PropertyAfter]} {
            set PropertyAfter [after idle [namespace code {my RefreshProperties}]]
        }
    }
    method ClearProperties {} {
        # Forget the target and any queued notification referring to it.
        unset PropertyTarget
        if {[info exists PropertyAfter]} {
            after cancel $PropertyAfter
            unset PropertyAfter
        }
        $WidgetsPaths(properties) display {Choose Properties... from a menu} {} {}
    }
    method PropertyAddress {} {
        # Synchronize pending changes before exposing the pinned address or reading rows.
        # Returns: A list suitable for session properties, including any track qualifier.
        if {![info exists PropertyTarget]} {
            return
        }
        set path [my CurrentPropertyPath]
        if {![llength $path]} {
            my ClearProperties
            return
        }
        if {[info exists PropertyAfter]} {
            my RefreshProperties
        }
        return [linsert $path 0 [lindex $PropertyTarget 0]]
    }
    method EditProperty {field} {
        # Validate the field before revealing the sheet or replacing a draft.
        #  field - Property key on the current sheet.
        my NavigateProperty $field edit
    }
    method NavigateProperty {field action} {
        # Validate before revealing the sheet and dispatching a row action.
        #  field - Property key, including read-only keys for navigation.
        #  action - One of edit, activate or see.
        my PropertyAddress
        set editor $WidgetsPaths(properties)
        if {$action eq {edit}} {
            ::spicetracesurfer::gui::commands::Call $editor CheckWritable $field
        } else {
            ::spicetracesurfer::gui::commands::Call $editor Field $field
        }
        my InspectorPage properties
        # A script can edit before the queued NotebookTabChanged event places the sheet.
        my ShowInspectorPage
        if {![winfo ismapped $editor]} {
            update idletasks
        }
        if {$action eq {edit}} {
            $editor edit $field
        } else {
            ::spicetracesurfer::gui::commands::Call $editor NavigateRow $field $action
        }
    }
    method CommitProperty {opts} {
        # Use the same editor submission as Return, propagating errors to the caller.
        #  opts - Parsed command arguments with an optional replacement value.
        my PropertyAddress
        ::spicetracesurfer::gui::commands::Call $WidgetsPaths(properties) SubmitDraft $opts\
                [namespace code {my ApplyProperty false}]
    }
    method CurrentPropertyPath {} {
        # Return an empty list for deleted objects, including reused widget paths.
        lassign $PropertyTarget kind object member serial generation
        if {![info object isa object $object] || ([info object creationid $object] ne $serial)} {
            return
        }
        if {$kind eq {axis} && $generation ne [::spicetracesurfer::gui::commands::Call $object AxisSerial $member]} {
            return
        }
        return [my PropertyPath $kind $object $member]
    }
    method ReadPropertyValues {kind path} {
        # Read metadata through the public command without loading samples.
        #  kind - Inspector target kind.
        #  path - Current public address.
        set group [expr {$kind eq {source} ? {data} : $kind}]
        if {$path eq {-help}} {
            set path [list -- -help]
        }
        return [my Execute $group info {*}$path]
    }
    method PrepareTraceProperties {object values fields} {
        # Keep the effective axis visible while editing the stored override.
        #  object - Trace object.
        #  values - Trace info dictionary.
        #  fields - Local copy of the trace definitions.
        if {[$object getOwner] ne $CalculationDataSource} {
            dict unset fields name editor
        }
        set override [dict get $values axisoverride]
        set operation [dict get $values axisrepresentation]
        dict unset values axisrepresentation
        dict set values axisrepresentation $operation
        dict set values axisoverride [expr {$override eq {} ? {Default} : {Explicit}}]
        if {$override eq {} || $operation eq {}} {
            dict unset fields axisrepresentation editor
        }
        if {$override eq {}} {
            set override default
        }
        dict set fields axis editor [list mapped [namespace code [list my AxisChoices $object]]\
                [dict get $values axis] $override]
        return [list $values $fields]
    }
    method PrepareWaveformProperties {object member values fields} {
        # Defer axis enumeration until the user or a command requests choices.
        #  object - Plot window.
        #  member - Waveform name.
        #  values - Waveform info dictionary.
        #  fields - Local copy of the waveform definitions.
        set values [dict remove $values pen overrides]
        if {![dict exists $values followlabel]} {
            dict unset fields label editor
        } elseif {[$object configure -type] eq {graph}} {
            foreach dimension {x y} {
                set current [dict get $values map$dimension]
                if {[dict get $values automap$dimension]} {
                    set current auto
                }
                dict unset values automap$dimension
                set choices [namespace code [list my WaveformAxisChoices $object $member $dimension]]
                dict set fields map$dimension editor [list dynamic $choices $current]
            }
        }
        return [list $values $fields]
    }
    method PrepareProperties {kind object member values} {
        # Project live info onto the fields supported by this particular target.
        #  kind - Target kind.
        #  object - Pinned model object or plot window.
        #  member - Optional track, waveform or axis.
        #  values - Current info dictionary in public display order.
        #
        # Returns: Values and sheet-local field definitions.
        classvariable PropertySpec
        set fields [dict get $PropertySpec $kind]
        dict for {key field} $fields {
            if {[dict exists $field policy] && [dict exists $values $key]} {
                set policy [dict get $field policy]
                dict set values $key [dict get $values $policy]
                dict unset values $policy
            }
        }
        switch -- $kind {
            source {
                if {![dict get $values renameEnabled]} {
                    dict unset fields name editor
                }
            }
            trace {
                return [my PrepareTraceProperties $object $values $fields]
            }
            track {
                dict unset values name
                foreach dimension {x y} {
                    set choices [namespace code [list my GridAxisChoices $object $member $dimension]]
                    dict set fields grid$dimension editor [list dynamic $choices [dict get $values grid$dimension]]
                }
            }
            plot {
                set values [dict remove $values displaytitle titlevisible gridvisible legendvisible\
                        visibletrackgrids visibletracklegends screenrenderer antialias]
                set values [dict merge [dict remove $values crosshairs] [dict get $values crosshairs]]
                set toolbar [$object subwidget graphtoolbar]
                dict set fields format editor [list choice {*}[$toolbar crosshairs formats]]
                if {[dict get $values type] ne {graph}} {
                    dict unset values tracklegendmode
                }
            }
            axis {
                if {![dict exists $values followname]} {
                    dict unset fields name editor
                }
                set loose [dict get $values loose]
                if {[string is boolean -strict $loose]} {
                    dict set values loose [expr {$loose ? {true} : {false}}]
                }
            }
            waveform {
                return [my PrepareWaveformProperties $object $member $values $fields]
            }
        }
        return [list $values $fields]
    }
    method PropertyPreference {field type} {
        # Share preference presentation only. Validation and defaults belong to the target command.
        #  field - Inspector definition referencing a preference.
        #  type - Plot type for type-specific preference names.
        classvariable PreferenceFields
        set name [string map [list @ $type] [dict get $field preference]]
        set preference [dict get $PreferenceFields $name]
        if {![dict exists $field label]} {
            dict set field label [dict get $preference label]
        }
        switch -- [dict get $preference type] {
            boolean {set editor boolean}
            enum {
                set choices [dict get $preference values]
                if {[dict exists $field policy]} {
                    set choices [linsert $choices 0 auto]
                }
                set editor [list choice {*}$choices]
            }
            string {
                set editor text
                if {[dict exists $preference valuescommand]} {
                    set command [dict get $preference valuescommand]
                    set editor [list choice {*}[{*}$command]]
                }
            }
            integer - double {set editor text}
        }
        dict set field editor $editor
        return $field
    }
    method PropertyRows {values fields type} {
        # Build the same ordered rows for PropertyEditor and session propertyinfo.
        #  values - Visible metadata in display order.
        #  fields - Target-specific field definitions.
        #  type - Plot type or empty for unrelated targets.
        set rows {}
        dict for {key value} $values {
            set field [dict getdef $fields $key {}]
            if {[dict exists $field preference]} {
                set field [my PropertyPreference $field $type]
            }
            set editor [dict getdef $field editor {}]
            if {[dict getdef $field type $editor] eq {boolean}} {
                set value [expr {$value ? {true} : {false}}]
            }
            if {$editor eq {boolean}} {
                set editor {choice false true}
            }
            set label [dict getdef $field label [string totitle $key]]
            dict set rows $key [list $label $value $editor]
        }
        return $rows
    }
    method PropertyTitle {kind path values} {
        # Format a caption without changing the address used by commands.
        #  kind - Target kind.
        #  path - Current public address.
        #  values - Visible metadata.
        switch -- $kind {
            trace {set path [lindex $path 0]}
            track {set path [join $path { · }]}
            axis {
                set parts [list [lindex $path 0]]
                if {[dict get $values track] ne {}} {
                    lappend parts [dict get $values track]
                }
                lappend parts [dict get $values name]
                set path [join $parts { · }]
            }
        }
        return "[string totitle $kind] · $path"
    }
    method RefreshProperties {{force false}} {
        # Read metadata without loading trace samples. Keep an unchanged edit in progress.
        #  force - Start a new sheet even if another target had identical values.
        if {[info exists PropertyAfter]} {
            after cancel $PropertyAfter
            unset PropertyAfter
        }
        set path [my CurrentPropertyPath]
        if {![llength $path]} {
            my ClearProperties
            return
        }
        lassign $PropertyTarget kind object member
        set values [my ReadPropertyValues $kind $path]
        lassign [my PrepareProperties $kind $object $member $values] values fields
        set type {}
        if {$kind in {plot waveform}} {
            set type [$object configure -type]
        }
        set rows [my PropertyRows $values $fields $type]
        set title [my PropertyTitle $kind $path $values]
        set reset {}
        if {$kind in {plot axis} || ($kind eq {waveform} && [dict exists $values followlabel])} {
            set reset [namespace code {my GuiAction session resetproperties}]
        }
        $WidgetsPaths(properties) display $title $rows [namespace code {my ApplyProperty true}] $force $reset
    }
    method ResetProperties {} {
        # Resolve the pinned target again, including its current plot name and track scope.
        if {![info exists PropertyTarget] ||\
                    ![::spicetracesurfer::gui::commands::Call $WidgetsPaths(properties) CanReset]} {
            return -code error {The current property sheet does not support reset}
        }
        $WidgetsPaths(properties) cancel
        set path [my CurrentPropertyPath]
        set kind [lindex $PropertyTarget 0]
        if {$kind eq {waveform}} {
            lassign $path title waveform
            set path [list $title -waveforms [list $waveform]]
        } elseif {$path eq {-help}} {
            set path [list -- -help]
        }
        my Execute $kind reset {*}$path
    }
    method ApplyProperty {report key value} {
        # Route an edit through the normal command, validation and recording machinery.
        #  report - Report widget errors in TkCon or propagate command errors to the caller.
        #  key - Writable row key.
        #  value - Proposed text or choice.
        #
        # Returns: True when accepted. Report a rejection once and leave the editor open.
        try {
            set path [my CurrentPropertyPath]
            if {![llength $path]} {
                return false
            }
            lassign $PropertyTarget kind object waveform
            classvariable PropertySpec
            ::spicetracesurfer::gui::commands::Call $WidgetsPaths(properties) CheckWritable $key
            set field [dict get $PropertySpec $kind $key]
            switch -- [dict getdef $field action configure] {
                configure {
                    my Execute $kind configure {*}$path -$key $value
                }
                rename {
                    my RenameItem $object $value
                }
                traceAxis {
                    set operation {}
                    if {$value ne {default}} {
                        set candidate [::spicetracesurfer::gui::commands::ResolveTrace [self] $value]
                        if {[$candidate configure -numtype] eq {complex}} {
                            set operation real
                        }
                    }
                    my SetTraceAxis $object $value $operation
                }
                representation {
                    set axis [$object configure -axisoverride]
                    my SetTraceAxis $object [$axis path] $value
                }
                crosshairs {
                    my Execute view crosshairs {*}$path -$key $value
                }
                plotRename {
                    my Execute plot rename {*}$path $value
                }
                inherit {
                    my Execute plot inherit {*}$path $value
                }
                axisRename {
                    my Execute axis rename {*}[lrange $path 0 1] $value {*}[lrange $path 2 end]
                }
                waveformAxis {
                    my Execute waveform axis [lindex $path 0] -[string index $key end] $value\
                            -waveforms [list $waveform]
                }
                selection {
                    if {($waveform in [$object selectedWaveforms]) != !!$value} {
                        my Execute waveform select [lindex $path 0] [list $waveform] -mode toggle
                    }
                }
                default {
                    error {This property is read-only}
                }
            }
        } on error {message options} {
            if {!$report} {
                return -options $options $message
            }
            my ReportError $message $options
            return false
        }
        return true
    }

    method DataContextMenu {data} {
        # Post the menu for the source, RAW plot or trace under the pointer.
        #  data - Event dictionary with `item`, `tags`, `X` and `Y` fields.
        dict with data {}
        if {{source} in $tags} {
            ::spicetracesurfer::gui::PresentMenu [my BuildSourceMenu $item] $X $Y
        } elseif {{trace} in $tags} {
            ::spicetracesurfer::gui::PresentMenu [my BuildTraceMenu $item] $X $Y
        } elseif {{rawplot} in $tags} {
            set menu $WidgetsPaths(dataPanel).rawMenu
            destroy $menu
            menu $menu -tearoff 0
            $menu add command -label Properties... -command [namespace code [list my RequestProperties rawplot $item]]
            ::spicetracesurfer::gui::PresentMenu $menu $X $Y
        }
    }
    method sourceRenameEnabled {args} {
        # Query or change whether this session allows a source to be renamed from the tree.
        #  args - DataSource object followed by an optional boolean.
        #
        # Calculation sources default to disabled. Other sources default to enabled. Overrides
        # follow object identity, including when the source display name changes.
        #
        # Returns: The effective boolean setting.
        argparse -pfirst {
            {source -help {DataSource object}}
            {value -optional -type boolean -help {Allow renaming from the source menu}}
        }
        if {![info object isa typeof $source ::spicetracesurfer::DataSource]} {
            return -code error {Expected a DataSource object}
        }
        set id [info object creationid $source]
        if {[info exists value]} {
            set SourceRenameEnabled($id) [expr {!!$value}]
            my QueueProperties
        }
        if {[info exists SourceRenameEnabled($id)]} {
            return $SourceRenameEnabled($id)
        }
        return [expr {[$source configure -type] ne {calculation}}]
    }
    method BuildSourceMenu {source} {
        # Build actions for the clicked source independently of the current selection.
        #  source - DataSource object used as the tree item ID.
        #
        # Returns: The source popup menu pathname.
        set menu $WidgetsPaths(dataPanel).sourceMenu
        destroy $menu
        menu $menu -tearoff 0
        $menu add command -label {Rename source...}\
                -command [namespace code [list my RequestTreeEdit data editname $source]]\
                -state [expr {[my sourceRenameEnabled $source] ? {normal} : {disabled}}]
        set state [expr {$source in [dict values $FileDataSources] ? {normal} : {disabled}}]
        foreach operation {reload remove} {
            $menu add command -label "[string totitle $operation] source" -state $state\
                    -command [namespace code [list my RequestFileAction $operation $source]]
        }
        $menu add separator
        $menu add command -label Properties... -command [namespace code [list my RequestProperties source $source]]
        return $menu
    }
    method RequestFileAction {operation source} {
        # Resolve the clicked object's current name only if it still belongs to this session.
        #  operation - File command, reload or remove.
        #  source - File source captured when the menu was built.
        if {$source ni [dict values $FileDataSources]} {
            return
        }
        set name [$source configure -name]
        set args [list $name]
        if {$name eq {-help}} {
            set args [list -- $name]
        }
        my GuiAction data $operation {*}$args
    }
    method RequestTreeEdit {group operation item} {
        # Resolve the clicked row at invocation time, ignoring a removed object.
        #  group - Data or trace command group.
        #  operation - Interactive editname or editaxis command.
        #  item - Source or trace captured by the menu.
        if {![$WidgetsPaths(dataPanel) treeview exists $item]} {
            return
        }
        if {$group eq {trace}} {
            my GuiAction trace $operation [$item path]
        } elseif {[$item configure -name] eq {-help}} {
            my GuiAction data $operation -- -help
        } else {
            my GuiAction data $operation [$item configure -name]
        }
    }
    method NameEdit {} {
        # Resolve the live inline editor to a public target without consulting keyboard focus.
        # Returns: Kind, committed target and draft, or empty when idle.
        set edit [::spicetracesurfer::gui::commands::Call $WidgetsPaths(dataPanel) NameDraft]
        if {[llength $edit]} {
            lassign $edit item draft
            if {[info object isa typeof $item ::spicetracesurfer::Trace]} {
                return [dict create kind trace target [$item path] draft $draft]
            }
            return [dict create kind source target [$item configure -name] draft $draft]
        }
        set edit [[dict get $Managers plot] titleedit]
        if {$edit eq {}} {
            return
        }
        set kind [expr {[dict get $edit kind] eq {tab} ? {tab} : {plot}}]
        return [dict create kind $kind target [dict get $edit title] draft [dict get $edit draft]]
    }
    method NameDraft {opts {submit false}} {
        # Operate on the same live entry for draft changes and direct submissions.
        #  opts - Parsed arguments with an optional replacement name.
        #  submit - Submit through the owning widget after any replacement.
        # Returns: The live text before submission.
        set edit [my NameEdit]
        if {$edit eq {}} {
            return -code error {No inline name edit is active}
        }
        set draft [dict get $edit draft]
        set tree [expr {[dict get $edit kind] in {source trace}}]
        if {[dict exists $opts name]} {
            set name [dict get $opts name]
            if {$tree} {
                set draft [::spicetracesurfer::gui::commands::Call $WidgetsPaths(dataPanel) SetNameDraft $name]
            } else {
                set words [list $name]
                if {$name eq {-help}} {
                    set words [list -- -help]
                }
                set draft [[dict get $Managers plot] titledraft {*}$words]
            }
        }
        if {$submit} {
            if {$tree} {
                ::spicetracesurfer::gui::commands::Call $WidgetsPaths(dataPanel) SubmitName true false
            } else {
                ::spicetracesurfer::gui::commands::Call $WidgetsPaths(plotsPanel) CommitTitle
            }
        }
        return $draft
    }
    method EditName {item} {
        # Check permission before revealing the tree and starting an inline edit.
        #  item - Registered source or calculated trace.
        if {[info object isa typeof $item ::spicetracesurfer::Trace]} {
            if {[$item getOwner] ne $CalculationDataSource} {
                return -code error {Only traces from this session's calculation source can be renamed}
            }
        } elseif {![my sourceRenameEnabled $item]} {
            return -code error {Renaming is disabled for this source.}
        }
        if {$item ne {} && [[$WidgetsPaths(dataPanel) subwidget treeview] item $item -hidden]} {
            return -code error {The requested row is hidden by the trace filter}
        }
        [dict get $Managers plot] canceltitle
        my InspectorPage data
        my ShowInspectorPage
        # A newly revealed tree needs geometry before editName can position the entry.
        if {![winfo ismapped [$WidgetsPaths(dataPanel) subwidget treeview]]} {
            update idletasks
        }
        $WidgetsPaths(dataPanel) editName $item [namespace code [list my RenameItem $item]]
    }
    method CommitSourceName {source name} {
        # Validate the submitted name against live permissions and registered names.
        #  source - Source selected by the context menu.
        #  name - Proposed literal source name.
        if {$name eq [$source configure -name]} {
            return
        }
        if {![my sourceRenameEnabled $source]} {
            return -code error {Renaming is disabled for this source.}
        }
        if {[string trim $name] eq {}} {
            return -code error {Enter a nonblank source name.}
        }
        if {$name in [my UnavailableSourceNames]} {
            return -code error {This name is already in use or reserved.}
        }
        set old [$source configure -name]
        if {[dict getdef [$Evaluator getSources] $old {}] eq $source} {
            $Evaluator attach $source -name $name
            $Evaluator detach $old
        }
        $source configure -name $name
        $WidgetsPaths(dataPanel) treeview item $source -text $name
        my RefreshProjectionNames
        $WidgetsPaths(dataPanel) refreshDataSource $CalculationDataSource
        $WidgetsPaths(dataPanel) refreshAxisOverrides
        $WidgetsPaths(plotsPanel) refreshTraceLabels $source
    }
    method TraceSelection {item} {
        # Capture selected traces in tree order only when the pointer is on a selected trace.
        #  item - Clicked trace object.
        set tree [$WidgetsPaths(dataPanel) subwidget treeview]
        set selected [$tree selection]
        if {$item ni $selected} {
            return [list $item]
        }
        return [lmap row $selected {
            if {![$tree tag has trace $row] || [$tree item $row -hidden]} {
                continue
            }
            set row
        }]
    }
    method TraceArguments {traces} {
        # Encode current names without inferring nesting from possibly list-shaped names.
        #  traces - Captured trace objects.
        set paths {}
        foreach trace $traces {
            if {![info object isa object $trace]} {
                error {A selected trace is no longer available}
            }
            lappend paths [$trace path]
        }
        if {[llength $paths] == 1} {
            return $paths
        }
        return [list $paths -multiple true]
    }
    method BuildTraceMenu {trace} {
        # Rebuild the destination menu from live docked, floating and hidden plots.
        #  trace - Trace object command.
        #
        # Returns: The pathname of the trace popup menu.
        set menu $WidgetsPaths(dataPanel).traceMenu
        destroy $menu
        menu $menu -tearoff 0
        set graphs [$WidgetsPaths(plotsPanel) getGraphs]
        set traces [my TraceSelection $trace]
        set ready [expr {[dict size $graphs] > 0}]
        set valid true
        set lengths [dict create]
        foreach row $traces {
            if {[$row configure -stale]} {
                set ready false
                break
            }
            if {[$row configure -axisstatus] ne {valid}} {
                set valid false
            }
            if {[llength $traces] > 1} {
                dict set lengths [$row configure -length] 1
            }
        }
        foreach child {addTo addWithX} label {{Add to graph} {Add to graph with X vector...}} action {add adddialog} {
            menu $menu.$child -tearoff 0
            dict for {title records} [dict getdef $graphs docked {}] {
                my AddGraphSubmenu $menu.$child $title $records $traces $action
            }
            foreach state {floating hidden} {
                if {[dict exists $graphs $state]} {
                    my AddGraphSubmenu $menu.$child [string totitle $state] [dict get $graphs $state] $traces $action
                }
            }
            set enabled [expr {$ready && ($action eq {adddialog} ? [dict size $lengths] <= 1 : $valid)}]
            $menu add cascade -label $label -menu $menu.$child -state [expr {$enabled ? {normal} : {disabled}}]
        }
        if {[llength $traces] > 1} {
            return $menu
        }
        $menu add command -label {Change axis...}\
                -command [namespace code [list my RequestTreeEdit trace editaxis $trace]]
        set state [expr {[$trace getOwner] eq $CalculationDataSource ? {normal} : {disabled}}]
        $menu add command -label {Rename trace...}\
                -command [namespace code [list my RequestTreeEdit trace editname $trace]] -state $state
        $menu add command -label {Remove trace} -command [namespace code [list my RequestTraceRemoval $trace]]\
                -state $state
        $menu add separator
        $menu add command -label Properties... -command [namespace code [list my RequestProperties trace $trace]]
        return $menu
    }
    method RequestTraceRemoval {trace} {
        # Resolve the clicked object at invocation time so an old menu cannot delete a replacement.
        #  trace - Trace captured when building the context menu.
        if {![info object isa object $trace] || ([$trace getOwner] ne $CalculationDataSource)} {
            return
        }
        my GuiAction trace remove [::spicetracesurfer::gui::commands::TracePath $trace]
    }
    method GridAxisChoices {window track dimension} {
        # Refresh grid choices when the Inspector opens the picker.
        #  window - Inspected plot window.
        #  track - Track owning the grid.
        #  dimension - Shared x or local y.
        set axes [::spicetracesurfer::gui::commands::Call $window GridAxes $track $dimension]
        return [linsert [dict values $axes] 0 auto]
    }
    method WaveformAxisChoices {window waveform dimension} {
        # Resolve public axis names when the inspector opens the picker.
        #  window - Inspected plot window.
        #  waveform - Waveform whose track determines the Y margins.
        #  dimension - Shared x or local y.
        set axes [::spicetracesurfer::gui::commands::Call $window WaveformAxes [list $waveform] $dimension]
        return [linsert [lmap axis [dict keys $axes] {$window axisName $axis}] 0 auto]
    }
    method AxisCandidates {trace} {
        # Enumerate each compatible path once without reading vector samples.
        #  trace - Trace being edited.
        set targets [dict create]
        foreach candidate [$WidgetsPaths(dataPanel) treeview tag has trace] {
            set operation {}
            if {[$candidate configure -numtype] eq {complex}} {
                set operation real
            }
            if {[$trace axisStatus $candidate $operation] eq {valid}} {
                dict set targets [$candidate path] $candidate
            }
        }
        return $targets
    }
    method AxisChoices {trace} {
        # Map plain path keys to labels in tree order.
        #  trace - Inspected trace.
        set choices [dict create default default]
        foreach key [dict keys [my AxisCandidates $trace]] {
            dict set choices $key $key
        }
        return $choices
    }
    method EditAxis {trace {window {}} {track {}} {traces {}}} {
        # Offer plain paths and a separate projection selector for complex candidates.
        #  trace - Trace selected in the data tree.
        #  window - Optional destination for an independent X vector.
        #  track - Destination track for a Cartesian plot.
        #  traces - All Y traces for a single shared X choice.
        set caption [$trace path]
        if {[llength $traces] > 1} {
            set caption "[llength $traces] traces"
        }
        set panel $WidgetsPaths(dataPanel)
        set default [$trace defaultAxis]
        set label {Default (no axis)}
        if {$default ne {}} {
            set label "Default ([$default path])"
        }
        set choices [dict create default $label]
        set targets [my AxisCandidates $trace]
        set current [$trace configure -axisoverride]
        set initial default
        set title {Change axis}
        set callback [list my SelectAxis $trace $targets]
        if {$window ne {}} {
            set title {Add to graph with X vector}
            set choices [dict create]
            set current [$trace configure -axis]
            set initial {}
            set callback [list my AddWithX $window $track $traces $targets]
        }
        set enabled {}
        set operation real
        dict for {key candidate} $targets {
            dict set choices $key $key
            if {[$candidate configure -numtype] eq {complex}} {
                lappend enabled $key
                if {$candidate eq $current} {
                    set operation [$trace configure -axisrepresentation]
                }
            }
            if {$candidate eq $current} {
                set initial [list $key]
            }
        }
        set spec [dict create type selection title $title label $caption multiple false choices $choices\
                          initial $initial filter true]
        if {[llength $enabled]} {
            dict set spec representation [dict create values {real imag mag ph} enabled $enabled initial $operation]
        }
        set w [ModalDialog $panel.changeAxis -spec $spec -applycommand [namespace code $callback]]
        $w show
    }
    method AddWithX {window track traces targets selected {operation {}}} {
        # Resolve live names at acceptance and submit one recordable insertion.
        #  window - Destination plot window.
        #  track - Optional track name.
        #  traces - Original Y traces in selection order.
        #  targets - Candidate paths mapped to trace objects.
        #  selected - List containing one candidate path.
        #  operation - Optional complex X projection.
        if {[llength $selected] != 1} {
            error {Select an X vector.}
        }
        set x [dict get $targets [lindex $selected 0]]
        set path [my PropertyPath plot $window {}]
        if {![llength $path] || ![info object isa object $x]} {
            error {The plot or one of the traces is no longer available}
        }
        set options [list]
        if {$track ne {}} {
            lappend options -track $track
        }
        lappend options -xvector [$x path]
        if {[$x configure -numtype] eq {complex}} {
            lappend options -representation $operation
        }
        my Execute waveform add [lindex $path 0] {*}[my TraceArguments $traces] {*}$options
    }
    method SelectAxis {trace targets selected {operation {}}} {
        # Resolve the original objects at acceptance even after a source rename.
        #  trace - Trace being edited.
        #  targets - Public keys mapped to the objects offered at opening.
        #  selected - Single key or default.
        #  operation - Projection for an explicit complex trace.
        if {[llength $selected] != 1} {
            return -code error {Select an axis or the default.}
        }
        set axis [lindex $selected 0]
        if {![info object isa object $trace]} {
            return -code error {The edited trace is no longer available}
        }
        if {$axis ne {default}} {
            set candidate [dict get $targets $axis]
            if {![info object isa object $candidate]} {
                return -code error {The selected axis is no longer available}
            }
            set axis [$candidate path]
        }
        my SetTraceAxis $trace $axis $operation
    }
    method SetTraceAxis {trace axis operation} {
        # Submit one axis command from the inspector or dialog.
        #  trace - Trace object resolved at commit time.
        #  axis - Literal path or default.
        #  operation - Optional projection for complex data.
        set options {}
        if {$operation ne {}} {
            set options [list -representation $operation]
        }
        my Execute trace axis [$trace path] $axis {*}$options
    }
    method ChangeAxis {trace axis {operation {}}} {
        # Update direct plots and the inherited coordinate of generated samples.
        #  trace - Trace supplying plotted Y values.
        #  axis - Replacement X trace, or empty to restore the default.
        #  operation - Optional complex coordinate representation.
        set old [$trace configure -axisoverride]
        set previous {}
        if {$old ne {}} {
            set previous [$trace configure -axisrepresentation]
        }
        set panel $WidgetsPaths(plotsPanel)
        set bindings [$panel axisWaveforms $trace]
        set followers [list]
        dict for {name result} [$CalculationDataSource getTraces] {
            if {[$result projectionInput] ne $trace || [$result configure -stale]} {
                continue
            }
            lappend followers $result
            if {[$result configure -axisoverride] eq {}} {
                dict for {window matches} [$panel axisWaveforms $result] {
                    dict set bindings $window [dict merge [dict getdef $bindings $window {}] $matches]
                }
            }
        }
        set previousUnits [$trace configure -axisphaseunits]
        $trace setAxisOverride $axis $operation [dict get $Preferences phaseUnits]
        if {[dict size $bindings] || [llength $followers]} {
            try {
                set coordinate [$Evaluator coordinate $trace]
                if {($coordinate ne {}) && [dict size $bindings]} {
                    $coordinate getVector
                }
            } on error {message options} {
                $trace setAxisOverride $old $previous $previousUnits
                return -options $options $message
            }
            foreach result $followers {
                $result setProjectionAxis $coordinate
            }
            $WidgetsPaths(dataPanel) refreshDataSource $CalculationDataSource
        }
        $WidgetsPaths(dataPanel) refreshAxis $trace
        dict for {window waveforms} $bindings {
            my RefreshCoordinates $window $waveforms
        }
    }
    method AddGraphSubmenu {menu label records traces action} {
        # Append one destination group with a nested choice only for multiple tracks.
        #  menu - Parent menu pathname.
        #  label - Literal display label.
        #  records - Graph records belonging to this group.
        #  traces - Captured Y traces.
        #  action - Direct insertion or the per-waveform X chooser.
        set submenu [menu $menu.group[llength [winfo children $menu]] -tearoff 0]
        $menu add cascade -label $label -menu $submenu
        foreach record $records {
            set widget [dict get $record path]
            set command [namespace code [list my PlotTrace $action $traces [$widget subwidget graph]]]
            set tracks [dict getdef $record tracks {}]
            if {[llength $tracks] > 1} {
                set choices [menu $submenu.tracks[llength [winfo children $submenu]] -tearoff 0]
                foreach track $tracks {
                    $choices add command -label $track -command [list {*}$command $track]
                }
                $submenu add cascade -label [dict get $record title] -menu $choices
            } else {
                $submenu add command -label [dict get $record title] -command [list {*}$command {*}$tracks]
            }
        }
    }

    method GetDataSourcesNames {args} {
        # Collect registered names for the requested source category.
        #  args - Source category, one of `file`, `calculation` or `all`.
        #
        # Returns: A list of file source names, the calculation name or both.
        set arguments [argparse -inline {
            {type -enum {file calculation all}}
        }]
        set result [list]
        if {[dict get $arguments type] in {file all}} {
            if {[info exists FileDataSources]} {
                dict for {path source} $FileDataSources {
                    lappend result [$source configure -name]
                }
            }
        }
        if {[dict get $arguments type] in {calculation all}} {
            if {[info exists CalculationDataSource]} {
                lappend result [$CalculationDataSource configure -name]
            }
        }
        return $result
    }
    method UnavailableSourceNames {} {
        # Reserve the calculation source and default evaluator alias for both opening and renaming.
        #
        # Returns: Current and reserved source names.
        return [list {*}[my GetDataSourcesNames all] calculation results]
    }
    method FileSourceName {path} {
        # Choose a stable display name without renaming existing sources.
        #  path - Normalized file path.
        #
        # Keep both result aliases reserved when disambiguating file names.
        # Returns: The shortest unused path suffix, with a numeric fallback for an occupied absolute path.
        set names [my UnavailableSourceNames]
        set parts [file split $path]
        for {set i [expr {[llength $parts] - 1}]} {$i >= 0} {incr i -1} {
            set name [file join {*}[lrange $parts $i end]]
            if {$name ni $names} {
                return $name
            }
        }
        return [NameGenerator nextName $names "[file tail $path] #"]
    }
    method FilePathKey {path} {
        # Return the session lookup key for a normalized file path.
        #  path - Absolute normalized path.
        if {$::tcl_platform(platform) eq {windows}} {
            return [string tolower $path]
        }
        return $path
    }
    method OpenFileSource {path fileType {dialect {}}} {
        # Open a file once per session and select its row, restoring a hidden data panel if necessary.
        #  path - File selected by the user.
        #  fileType - Reader to use for a new source, either raw or csv.
        #  dialect - Explicit RAW dialect. An omitted value follows the preference without prompting.
        #
        # Returns: The new or previously registered DataSource object.
        set path [file normalize $path]
        set key [my FilePathKey $path]
        set panel $WidgetsPaths(dataPanel)
        set tree [$panel subwidget treeview]
        if {[dict exists $FileDataSources $key]} {
            set source [dict get $FileDataSources $key]
        } else {
            set options [list]
            if {$fileType eq {raw}} {
                if {$dialect eq {}} {
                    set dialect [dict get $Preferences rawDialect]
                }
                if {$dialect eq {ask}} {
                    set dialect generic
                }
                lappend options -dialect $dialect
            }
            set source [::spicetracesurfer::DataSource new [my FileSourceName $path] file -filepath $path\
                                -filetype $fileType {*}$options]
            try {
                $panel addDataSource $source
                ::tooltip::tooltip $tree -item [list $source] $path
                $Evaluator attach $source
            } on error {message options} {
                if {[$tree exists $source]} {
                    $tree delete $source
                }
                $source destroy
                return -options $options $message
            }
            dict set FileDataSources $key $source
        }
        set frame [dict get $ToggleablePanes dataPanel frame]
        if {[$WidgetsPaths(topLayout) state $frame] eq {hidden}} {
            $WidgetsPaths(topLayout) show $frame
        }
        $WidgetsPaths(dataBook) select $WidgetsPaths(dataBook).dataPanel
        $tree selection set $source
        $tree focus $source
        $tree see $source
        return $source
    }
    method FileSourceKey {source} {
        # Check ownership and availability before an operation can change the tree or plots.
        #  source - DataSource resolved from the current tree.
        #
        # Returns: The session's normalized file key.
        dict for {key registered} $FileDataSources {
            if {$registered eq $source} {
                $source checkIdle
                return $key
            }
        }
        return -code error {Only files opened by this session can be reloaded or removed.}
    }
    method InheritedCoordinates {source {target {}}} {
        # Capture projection defaults that depend on an axis about to change or disappear.
        #  source - Source owning the axis before the change.
        #  target - Optional individual calculation being removed.
        set inherited [dict create]
        dict for {name result} [$CalculationDataSource getTraces] {
            set input [$result projectionInput]
            if {($input eq {}) || [$result configure -stale]} {
                continue
            }
            set axis [$input configure -axis]
            if {($axis ne {}) && ([$axis configure -source] eq $source) && (($target eq {}) || ($axis eq $target))} {
                dict set inherited $result $input
            }
        }
        return $inherited
    }
    method ReloadFileSource {source} {
        # Capture vector dependencies before the model can replace or destroy them.
        #  source - Session-owned file source.
        my FileSourceKey $source
        set panel $WidgetsPaths(plotsPanel)
        set bindings [$panel sourceWaveforms $source]
        set inherited [my InheritedCoordinates $source]
        $source reload
        $WidgetsPaths(dataPanel) refreshDataSource $source
        my RefreshCalculations $bindings $inherited
    }
    method RemoveFileSource {source} {
        # Close a session-owned file and reconnect surviving traces to their fallback axes.
        #  source - DataSource resolved from the current tree.
        set key [my FileSourceKey $source]
        $Evaluator detach [$source configure -name]
        foreach trace [dict getdef $DragState traces {}] {
            if {[$trace configure -source] eq $source} {
                my TraceDrag cancel
                break
            }
        }
        set bindings [$WidgetsPaths(plotsPanel) sourceWaveforms $source]
        set inherited [my InheritedCoordinates $source]
        $WidgetsPaths(dataPanel) removeDataSource $source
        unset -nocomplain SourceRenameEnabled([info object creationid $source])
        dict unset FileDataSources $key
        $source destroy
        my RefreshCalculations $bindings $inherited
    }
    method RefreshProjectionNames {} {
        # Update generated names and any plotted copies following an input rename.
        dict for {name result} [$CalculationDataSource getTraces] {
            if {[$result refreshProjectionName]} {
                $WidgetsPaths(plotsPanel) refreshTraceLabels $result
            }
        }
    }
    method PlotTraces {traces window track {explicit {}} {operation {}}} {
        # Resolve coordinates and insert the entire request as one recorded action.
        #  traces - Ordered Y trace objects.
        #  window - Destination PlotWindow.
        #  track - Cartesian track, empty for polar and Smith plots.
        #  explicit - Optional independent X trace shared by all waveforms.
        #  operation - Projection for a complex explicit coordinate.
        #
        # Returns: Local waveform names in input order, magnitude before phase.
        if {$explicit eq {}} {
            foreach trace $traces {
                if {[$trace configure -axisstatus] ne {valid}} {
                    return -code error "Cannot plot '[$trace configure -name]' with an incompatible axis"
                }
            }
        }
        set before [$CalculationDataSource getTraces]
        set waveforms [list]
        set refresh false
        try {
            set x $explicit
            if {$operation ne {}} {
                set x [$Evaluator projection $explicit $operation [dict get $Preferences phaseUnits]]
                set refresh true
            }
            foreach trace $traces {
                set samples [list $trace]
                if {([$trace configure -numtype] eq {complex}) && ([$window configure -type] eq {graph})} {
                    set samples [list [$Evaluator projection $trace mag]\
                                         [$Evaluator projection $trace ph [dict get $Preferences phaseUnits]]]
                    set refresh true
                }
                foreach result $samples {
                    if {$explicit eq {}} {
                        if {[$result configure -axisstatus] ne {valid}} {
                            return -code error "Cannot plot '[$result configure -name]' with an incompatible axis"
                        }
                        if {[[$result configure -axis] configure -numtype] eq {complex}} {
                            set refresh true
                        }
                        set x [$Evaluator coordinate $result]
                    }
                    set label [TraceLabel $result [$window configure -tracelabelformat]]
                    lappend waveforms [$window addWaveform $label $x $result $track [expr {$explicit eq {}}]]
                }
            }
            if {$refresh} {
                $WidgetsPaths(dataPanel) refreshDataSource $CalculationDataSource
            }
            my QueueProperties
            return $waveforms
        } on error {message options} {
            if {[llength $waveforms]} {
                ::spicetracesurfer::gui::commands::Call $window DeleteWaveforms $waveforms
            }
            foreach name [lreverse [dict keys [$CalculationDataSource getTraces]]] {
                if {![dict exists $before $name] &&\
                            ([[$CalculationDataSource getTrace $name] configure -projection] ne {})} {
                    $Evaluator removeResult $name
                }
            }
            return -options $options $message
        }
    }
    method RenameCalculation {trace name} {
        # Rename a result and update rows and labels referencing that particular object.
        #  trace - Trace resolved from its live path.
        #  name - Proposed result name.
        #
        # Returns: The accepted local name.
        if {[$trace getOwner] ne $CalculationDataSource} {
            return -code error {Only traces from this session's calculation source can be renamed}
        }
        set old [$trace configure -name]
        if {$old ne $name} {
            $Evaluator renameResult $old $name
            my RefreshProjectionNames
            $WidgetsPaths(dataPanel) refreshDataSource $CalculationDataSource
            $WidgetsPaths(dataPanel) refreshAxisOverrides
            $WidgetsPaths(plotsPanel) refreshTraceLabels $trace
        }
        return $name
    }
    method RemoveCalculation {trace} {
        # Remove a result from this session and reconcile plots using it on either coordinate.
        #  trace - Trace resolved from the current data tree.
        if {[$trace getOwner] ne $CalculationDataSource} {
            return -code error {Only traces from this session's calculation source can be removed}
        }
        set bindings [$WidgetsPaths(plotsPanel) sourceWaveforms $CalculationDataSource $trace]
        set inherited [my InheritedCoordinates $CalculationDataSource $trace]
        $Evaluator removeResult [$trace configure -name]
        my RefreshCalculations $bindings $inherited
    }
    method RefreshCoordinates {window waveforms} {
        # Resolve the real coordinate or polar parameter after an axis change.
        #  window - PlotWindow containing the waveforms.
        #  waveforms - Coordinate bindings captured before an axis or source change.
        dict for {waveform binding} $waveforms {
            lassign $binding x y follow
            if {!$follow || ![info object isa object $y] || [$y configure -stale] ||\
                        ([$y configure -axisstatus] ne {valid})} {
                continue
            }
            set axis [$y configure -axis]
            if {([$axis configure -numtype] eq {complex}) && [info object isa object $x]} {
                set coordinate [$Evaluator coordinate $y]
                dict set waveforms $waveform [list $coordinate $y false]
            }
        }
        $window refreshSourceWaveforms $waveforms
    }
    method RefreshCalculations {bindings inherited} {
        # Reconnect surviving plots and remove unusable bindings without discarding stale samples.
        #  bindings - Per-window vector associations captured before reload or removal.
        #  inherited - Generated traces and the inputs supplying their default coordinates.
        dict for {result input} $inherited {
            if {[info object isa object $result] && [info object isa object $input] && ![$result configure -stale]} {
                set coordinate [$Evaluator coordinate $input]
                $result setProjectionAxis $coordinate
            }
        }
        foreach dragged [dict getdef $DragState traces {}] {
            if {![info object isa object $dragged] || [$dragged configure -stale] ||\
                        ([$dragged configure -axisstatus] ne {valid})} {
                my TraceDrag cancel
                break
            }
        }
        dict for {window waveforms} $bindings {
            my RefreshCoordinates $window $waveforms
        }
        $WidgetsPaths(dataPanel) refreshDataSource $CalculationDataSource
        $WidgetsPaths(dataPanel) refreshAxisOverrides
        set stale [dict create]
        dict for {name trace} [$CalculationDataSource getTraces] {
            if {[$trace configure -stale] && ([$trace getLoadedVector] ne {})} {
                dict set stale [$trace getLoadedVector] $trace
            }
        }
        if {[dict size $stale]} {
            foreach window [$WidgetsPaths(plotsPanel) plotWindows] {
                $window removeVectorWaveforms $stale
            }
        }
    }
    method InitializeEvaluator {} {
        # Share one persistent namespace between direct console input and scripted evaluation.
        set Evaluating 0
        set CalculationDataSource [::spicetracesurfer::DataSource new calculation calculation]
        set Evaluator [::spicetracesurfer::Evaluator new -resultsource $CalculationDataSource]
        $Evaluator attach $CalculationDataSource
        $WidgetsPaths(dataPanel) addDataSource $CalculationDataSource
        set EvalNamespace [$Evaluator evaluate {namespace current}]
        interp alias {} ${EvalNamespace}::session {} ::app::session
        # Adapt only the session's script commands. The model continues to return Trace objects.
        foreach command {derive publish} {
            interp alias {} ${EvalNamespace}::$command {} [namespace current]::my PublishResult $command
        }
    }
    method PublishResult {operation args} {
        # Add a completed calculation to the tree before returning control to the script.
        #  operation - Evaluator operation, derive or publish.
        #  args - Arguments forwarded unchanged to the evaluator.
        #
        # Returns: The local trace name, or an empty result when the evaluator printed help.
        set trace [$Evaluator $operation {*}$args]
        if {$trace eq {}} {
            return
        }
        $WidgetsPaths(dataPanel) addTrace $trace
        my QueueProperties
        return [$trace configure -name]
    }
    method CloseConsole {widget} {
        # Hide the pane when TkCon requests closure. Keep its interpreter and input alive.
        #  widget - Embedded console root passed by TkCon.
        my GuiAction panel hide Console
    }
    method InstallConsoleActions {} {
        # Connect both embedded Prefs menus by control variable, independent of labels and entry order.
        foreach event {ResizeUp ResizeDn ResizeReset} size {in out reset} {
            bind $::tkcon::PRIV(root) <<TkCon_$event>> [namespace code [list my GuiAction console zoom $size]]
        }
        classvariable ConsoleOptions
        dict for {option key} $ConsoleOptions {
            dict set controls ::tkcon::OPT($key) $option
        }
        foreach root [list $::tkcon::PRIV(menubar) $::tkcon::PRIV(popup)] {
            foreach menu [list $root.prefs $root.prefs.scroll] {
                for {set i 0} {$i <= [$menu index end]} {incr i} {
                    if {[$menu type $i] ni {checkbutton radiobutton}} {
                        continue
                    }
                    set control [$menu entrycget $i -variable]
                    if {[dict exists $controls $control]} {
                        set option [dict get $controls $control]
                        $menu entryconfigure $i -command [namespace code [list my ConsolePreference $option]]
                    }
                }
            }
        }
    }
    method ConsolePreference {option} {
        # Submit the absolute value already selected by a checkbutton or radiobutton.
        #  option - Public console setting without its leading dash.
        classvariable ConsoleOptions
        set key [dict get $ConsoleOptions $option]
        my GuiAction console configure -$option $::tkcon::OPT($key)
    }
    method ConsoleSettings {{options {}}} {
        # Read live TkCon preferences or apply parsed changes without invoking menu entries.
        #  options - Validated settings keyed by public option names without leading dashes.
        #
        # Returns: Current settings on a query.
        classvariable ConsoleOptions
        upvar #0 ::tkcon::OPT opt ::tkcon::PRIV priv
        if {![dict size $options]} {
            return [dict map {option key} $ConsoleOptions {
                if {$option eq {scrollbar}} {
                    set opt($key)
                } else {
                    expr {!!$opt($key)}
                }
            }]
        }
        dict for {option value} $options {
            set key [dict get $ConsoleOptions $option]
            if {$option eq {scrollbar}} {
                set opt($key) $value
            } else {
                # Tk's menu indicators compare the stored value against their numeric on-value.
                set opt($key) [expr {!!$value}]
            }
            switch -- $option {
                showmenubar {
                    ::tkcon::ShowMenubar
                }
                showstatusbar {
                    if {$opt($key)} {
                        grid $priv(statusbar)
                    } else {
                        grid remove $priv(statusbar)
                    }
                }
                scrollbar {
                    grid configure $priv(scrolly) -column [expr {$value eq {left} ? 0 : 2}]
                }
            }
        }
    }
    method AddConsoleContexts {menu variableName} {
        # Add the same context choices to the console menubar and right-click menus.
        #  menu - TkCon menu being populated.
        #  variableName - TkCon prompt label shared by all context indicators.
        foreach target {app evaluator} label {{Application context} {Evaluator context}} {
            $menu add radiobutton -label $label -variable $variableName -value $target\
                    -command [namespace code [list my GuiAction session context $target]]
        }
    }
    method ConsoleContext {target} {
        # Select the TkCon namespace or inspect the active target.
        #  target - app, evaluator or an empty string for a query.
        if {$target eq {evaluator}} {
            ::tkcon::Context namespace $EvalNamespace evaluator
        } elseif {$target eq {app}} {
            ::tkcon::Context namespace ::app
        }
        lassign [::tkcon::Context] kind current
        if {$current eq $EvalNamespace} {
            return evaluator
        }
        if {$current eq {::app}} {
            return app
        }
        return $current
    }
    method StyleEditor {} {
        # Apply editor options after the named fixed-width font has been updated.
        $WidgetsPaths(editor) style $Preferences
    }
    method EditorAction {operation args} {
        # Menus and keyboard shortcuts use the same validation as console input.
        set result [my GuiAction editor $operation {*}$args]
        if {$operation eq {evaluate} && $result ne {}} {
            my RevealConsole
            puts $result
        }
    }
    method RunEditor {target selection} {
        # Keep the original Tcl error stack for the console and the editor's line marker.
        return [$WidgetsPaths(editor) run [namespace code {my EditorScript}] $target $selection]
    }
    method EditorScript {target script} {
        # Evaluate without changing the interactive console namespace.
        if {$target eq {evaluator}} {return [my EvaluateScript $script]}
        if {$Evaluating} {error {Cannot nest session evaluations}}
        set Evaluating 1
        try {
            namespace eval ::app $script
        } finally {set Evaluating 0}
    }
    method EvaluateScript {script} {
        # Evaluate synchronously, keeping the current TkCon prompt and namespace.
        #  script - Tcl commands to run in the evaluator.
        if {$Evaluating} {
            return -code error {Cannot nest session evaluations}
        }
        set Evaluating 1
        try {
            $Evaluator evaluate $script
        } finally {
            set Evaluating 0
        }
    }
    method OpenFileDialog {filetype {dialect {}}} {
        # Prompt for a file and populate the data panel unless the chooser is cancelled.
        #  filetype - Reader selected by the menu, raw or csv.
        #  dialect - Optional explicit RAW reader dialect, bypassing the preference.
        #
        # Returns: Source name, or empty on cancellation or while a choice is pending.
        if {$filetype eq {raw}} {
            set types {{{RAW-file} {raw}} {{All files} *}}
        } else {
            set types {{{CSV file} {csv txt}} {{All files} *}}
        }
        set path [tk_getOpenFile -parent $WidgetsPaths(topWinPath) -filetypes $types]
        if {$path eq {}} {
            return
        }
        set path [file normalize $path]
        if {($filetype eq {csv}) || [dict exists $FileDataSources [my FilePathKey $path]]} {
            return [my Execute data open $path -type $filetype]
        }
        if {$dialect eq {}} {
            set dialect [dict get $Preferences rawDialect]
        }
        if {$dialect ne {ask}} {
            return [my Execute data open $path -type raw -dialect $dialect]
        }
        set w $WidgetsPaths(dataPanel).rawDialect
        set spec [dict create type choice title {Open RAW file} label [file tail $path] caption Dialect\
                          values {generic ltspice} initial generic remember true oktext Open]
        ModalDialog $w -spec $spec -applycommand [namespace code [list my OpenRawChoice $path]]
        $w show
        return
    }
    method OpenRawChoice {path dialect remember} {
        # Submit the selected reader first. A failed open leaves the preference unchanged.
        #  path - Normalized path selected in the native chooser.
        #  dialect - Selected RAW dialect.
        #  remember - Save the selection for later opens in this session.
        my Execute data open $path -type raw -dialect $dialect
        if {$remember} {
            my Execute prefs set -rawDialect $dialect
        }
    }
    method SaveSnapshot {window} {
        # Choose a PNG destination for the same plot even if it is renamed while the chooser is open.
        #  window - PlotWindow owning the graph.
        set path [tk_getSaveFile -parent [winfo toplevel $window] -initialfile snapshot.png\
                          -defaultextension .png -filetypes {{{PNG image} {.png}}}]
        if {$path eq {}} {
            return
        }
        if {![string equal -nocase [file extension $path] .png]} {
            return -code error {Expected a .png file}
        }
        set target [my PropertyPath plot $window {}]
        if {![llength $target]} {
            return -code error {The plot is no longer available}
        }
        my Execute plot export {*}$target $path
        return
    }
    method InitializeTraceDrag {} {
        # Install a session-specific bindtag for mouse gestures and Escape on the data tree.
        set treeview [$WidgetsPaths(dataPanel) subwidget treeview]
        set DragTag [info object namespace [self]]::drag
        set tags [bindtags $treeview]
        set index [lsearch -exact $tags Treeview]
        bindtags $treeview [linsert $tags $index $DragTag]
        set DragState {}
        bind $DragTag <ButtonPress-1> [namespace code {my TraceDrag press %x %y %X %Y %s}]
        bind $DragTag <B1-Motion> [namespace code {my TraceDrag motion %x %y %X %Y}]
        bind $DragTag <ButtonRelease-1> [namespace code {my TraceDrag release %x %y %X %Y}]
        bind $DragTag <Escape> [namespace code {my TraceDrag cancel}]
    }
    method TraceDrag {action {x {}} {y {}} {X {}} {Y {}} {modifiers 0}} {
        # Handle one transition of the trace drag gesture.
        #  action - Gesture phase, one of `press`, `motion`, `release` or `cancel`.
        #  x - Horizontal coordinate relative to the event widget.
        #  y - Vertical coordinate relative to the event widget.
        #  X - Horizontal screen coordinate.
        #  Y - Vertical screen coordinate.
        #  modifiers - Tk state mask at button press.
        #
        # A press on a trace becomes a drag once either coordinate reaches the movement threshold. Release
        # resolves the target again. Cancellation restores the saved cursor and clears the gesture.
        switch -exact -- $action {
            press {
                my TraceDrag cancel
                set tree [$WidgetsPaths(dataPanel) subwidget treeview]
                # Leave Shift range selection and heading gestures to ttk.
                if {($modifiers & 1) || ([$tree identify region $x $y] ni {tree cell})} {
                    return
                }
                set item [$tree identify item $x $y]
                if {($item eq {}) || ![$tree tag has trace $item]} {
                    return
                }
                set click {}
                set control [expr {($modifiers & 4) != 0}]
                set selected [$tree selection]
                if {$control || (($item in $selected) && ([llength $selected] > 1))} {
                    # Defer removing an already selected row until release. A drag keeps the group.
                    focus $tree
                    $tree focus $item
                    if {$control && ($item ni $selected)} {
                        $tree selection add [list $item]
                        set click keep
                    } elseif {$control} {
                        set click remove
                    } else {
                        set click set
                    }
                }
                set traces [my TraceSelection $item]
                foreach trace $traces {
                    if {[$trace configure -stale] || ([$trace configure -axisstatus] ne {valid})} {
                        if {$click eq {remove}} {
                            $tree selection remove [list $item]
                        }
                        if {$control} {
                            return -code break
                        }
                        return
                    }
                }
                set DragState [dict create state pending item $item traces $traces click $click startX $X startY $Y]
                if {$click ne {}} {
                    return -code break
                }
            }
            motion {
                if {$DragState eq {}} {
                    return
                }
                if {[dict get $DragState state] eq {pending}} {
                    set dx [expr {abs($X - [dict get $DragState startX])}]
                    set dy [expr {abs($Y - [dict get $DragState startY])}]
                    if {max($dx,$dy) < $DragThreshold} {
                        return -code break
                    }
                    dict set DragState state dragging
                    dict set DragState cursor [$WidgetsPaths(dataPanel) treeview cget -cursor]
                    $WidgetsPaths(dataPanel) treeview configure -cursor hand2
                }
                set target [my FindDropTarget $X $Y]
                dict set DragState target $target
                if {$target eq {}} {
                    $WidgetsPaths(dataPanel) treeview configure -cursor X_cursor
                } else {
                    $WidgetsPaths(dataPanel) treeview configure -cursor plus
                }
                return -code break
            }
            release {
                if {$DragState eq {}} {
                    return
                }
                if {[dict get $DragState state] eq {pending}} {
                    set click [dict get $DragState click]
                    set item [dict get $DragState item]
                    set DragState {}
                    if {$click in {set remove}} {
                        $WidgetsPaths(dataPanel) treeview selection $click [list $item]
                    }
                    if {$click ne {}} {
                        return -code break
                    }
                    return
                }
                try {
                    set target [my FindDropTarget $X $Y]
                    if {$target ne {}} {
                        my PlotTrace add [dict get $DragState traces] {*}$target
                    }
                } finally {
                    my TraceDrag cancel
                }
            }
            cancel {
                if {[dict exists $DragState cursor]} {
                    $WidgetsPaths(dataPanel) treeview configure -cursor [dict get $DragState cursor]
                }
                set DragState {}
            }
            default {
                return -code error "unknown drag action '$action'"
            }
        }
    }
    method DragInfo {} {
        # Describe the current tree drag using replayable names instead of object paths.
        if {$DragState eq {}} {
            return
        }
        set result [dict create state [dict get $DragState state] plot {} track {}]
        set tree [$WidgetsPaths(dataPanel) subwidget treeview]
        dict set result paths [lmap trace [dict get $DragState traces] {$trace path}]
        set item [dict get $DragState item]
        if {[$tree exists $item]} {
            dict set result path [::spicetracesurfer::gui::commands::data::ItemPath $tree $item]
        }
        lassign [dict getdef $DragState target {}] graph track
        if {($graph ne {}) && [winfo exists $graph]} {
            set manager [dict get $Managers plot]
            set id [$manager locate $graph -state {docked floating}]
            if {$id ne {}} {
                dict set result plot [$manager header $id -title]
                dict set result track $track
            }
        }
        return $result
    }
    method FindDropTarget {X Y} {
        # Check the widget under the pointer for the trace drop bindtag.
        #  X - Horizontal screen coordinate.
        #  Y - Vertical screen coordinate.
        #
        # Returns: The graph and optional track arguments, or an empty list outside a valid destination.
        set target [winfo containing -displayof [$WidgetsPaths(dataPanel) subwidget treeview] $X $Y]
        if {$target eq {}} {
            return
        }
        if {{traceDropTarget} in [bindtags $target]} {
            return [$WidgetsPaths(plotsPanel) dropTarget $target $X $Y]
        }
        return
    }

    ### Recording menu

    method CreateRecordingMenu {model} {
        # Add the Record cascade to the application menu and register its posting callback.
        #  model - Tk menu model used by the application menubar.
        set menu [menu $model.record -tearoff 0\
                          -postcommand [namespace code [list my RecordingMenuState $model.record]]]
        $model add cascade -label Record -menu $menu
        $menu add command -label Start -command [namespace code {my GuiAction record start}]
        $menu add command -label Stop -command [namespace code {my GuiAction record stop}]
        $menu add command -label Clear -command [namespace code {my GuiAction record clear}]
        $menu add command -label Save... -command [namespace code {my GuiAction record saveas}]
    }

    method RecordingMenuState {menu} {
        # Refresh the Record menu just before posting it.
        #  menu - Record submenu whose entries reflect the current session.
        #
        # Collect pending graph changes before deciding whether Clear and Save are available.
        my SampleGraphs 1
        $menu entryconfigure Start -state [expr {$Recording ? {disabled} : {normal}}]
        $menu entryconfigure Stop -state [expr {$Recording ? {normal} : {disabled}}]
        foreach label {Clear Save...} {
            $menu entryconfigure $label -state [expr {[llength $Recorded] ? {normal} : {disabled}}]
        }
    }

    method SaveRecording {} {
        # Ask for a script path and submit the save command after the user confirms replacement.
        #
        # Cancellation leaves the buffer untouched. Report file errors in the console.
        set path [tk_getSaveFile -parent $WidgetsPaths(topWinPath) -defaultextension .tcl -initialfile session.tcl]
        if {$path ne {}} {
            return [my Execute record save $path -force true]
        }
        return
    }

    ### Command execution and recording

    method InstallActions {} {
        # Initialize the session recorder and connect the panels after their widgets exist.
        #
        # Install overrides for actions the session can execute directly. Observe completed layout edits
        # and changes in both the initial plot windows and windows created later.
        set Recording 0
        set Executing 0
        set Recorded {}
        set panel $WidgetsPaths(plotsPanel)
        set book [::spicetracesurfer::gui::commands::PlotLayout [self]]
        set Managers [dict create plot $book panel $WidgetsPaths(topLayout)]
        dict for {kind manager} $Managers {
            bind $manager <<SplitlayoutChanged>> +[namespace code [list my LayoutChanged $kind %d]]
            $manager configure -headeractioncommand [namespace code [list my HeaderAction $kind]]
        }
        $book configure -tabaddcommand [namespace code {my NewTab}]
        bind $book <<SplitlayoutTabSelected>> +[namespace code {my TabSelected}]
        bind $panel <<PlotsPanelGraphAdded>> +[namespace code {my GraphAdded %d}]
        foreach w [$panel plotWindows] {
            my WatchGraph $w
        }
        set data $WidgetsPaths(dataPanel)
        set tree [$data subwidget treeview]
        set modifier [expr {[tk windowingsystem] eq {aqua} ? {Option} : {Alt}}]
        # Reserve the first heading press for the fit-all gesture, before Tk queues a sort.
        bind $tree <$modifier-Button-1> {if {[%W identify region %x %y] eq {heading}} {break}}
        bind $tree <$modifier-Double-Button-1> [namespace code {my GuiAction data autofit; break}]
        bind $tree <asterisk> [namespace code {my ExpandSubtree; break}]
        bind $tree <<TreeviewOpen>> +[namespace code {my BranchChanged expand}]
        bind $tree <<TreeviewClose>> +[namespace code {my BranchChanged collapse}]
    }

    method Execute {group operation args} {
        # Run the same public operation for a GUI callback, a console command or a replay script.
        #  group - Registered ensemble name without its namespace, such as trace.
        #  operation - Public subcommand, such as add, or the help switch.
        #  args - Remaining public arguments as separate Tcl words, excluding the session.
        #
        # Flush earlier tab and graph changes before executing a recordable command. Guard nested calls
        # and synchronous events. Append the successful outer action and refresh the baseline even on
        # error so queued notifications cannot duplicate work. Pass dialogs through without the guard
        # so their Apply callbacks can submit independent changes.
        #
        # Returns: The ensemble result. Command errors propagate to the caller.
        set ensemble ::spicetracesurfer::gui::commands::$group
        set kind [::spicetracesurfer::gui::commands::CommandKind $group $operation $args]
        if {$kind eq {mutation}} {
            my QueueProperties
        }
        if {($kind ne {mutation}) || !$Recording || $Executing} {
            tailcall $ensemble [self] $operation {*}$args
        }
        my TabSelected
        my SampleGraphs 1
        set Executing 1
        set previousPreferences $Preferences
        try {
            set result [$ensemble [self] $operation {*}$args]
            if {$group eq {data} && $operation eq {open}} {
                set source [dict get [::spicetracesurfer::gui::commands::Sources [self]] $result]
                set args [list [$source configure -filepath] -type [$source configure -filetype]]
                if {[$source configure -filetype] eq {raw}} {
                    lappend args -dialect [$source configure -dialect]
                }
            }
            if {($group eq {prefs}) && ($operation eq {set})} {
                # Apply submits the whole dialog. Leave unrelated settings out of the script.
                set args {}
                dict for {key value} $Preferences {
                    if {$value ne [dict get $previousPreferences $key]} {
                        lappend args -$key $value
                    }
                }
                if {![llength $args]} {
                    return $result
                }
            }
            if {($group eq {waveform}) && ($operation eq {select})} {
                # Store the result of toggles so replay does not depend on mouse state.
                set title [lindex $args 0]
                set args [list $title $result]
            }
            if {($group eq {waveform}) && ($operation in {axis move reset hide show})} {
                # Record actual targets even when the caller omitted the waveform list.
                if {![llength $result]} {
                    return $result
                }
                if {$args eq {-- -help}} {
                    set args [list -help]
                }
                if {$operation in {axis move}} {
                    set mapping [list [lindex $args 0]]
                    foreach {key value} [lrange $args 1 end] {
                        if {$key in {-x -y -track}} {
                            lappend mapping $key $value
                        }
                    }
                    set args $mapping
                } else {
                    set args [list [lindex $args 0]]
                }
                lappend args -waveforms $result
            }
            lappend Recorded [list $group $operation {*}$args]
            return $result
        } finally {
            set Executing 0
            my Baseline
        }
    }

    method Baseline {} {
        # Remember the current layouts, selected page and graph state without recording changes.
        #
        # Discard incomplete pane additions and refresh the reference state for queued events.
        set PendingAdd {}
        dict for {kind manager} $Managers {
            my RememberLayout $kind
        }
        set SelectedPage [[dict get $Managers plot] selecttab]
        my SampleGraphs 0
    }

    method RecordingControl {operation args} {
        # Control the session buffer or write its commands as a UTF-8 Tcl script.
        #  operation - One of start, stop, clear, status, commands or save.
        #  args - For save, the output path followed by a boolean allowing replacement. Otherwise empty.
        #
        # Start resets the buffer. Clear preserves the recording mode. Stop, commands and save collect
        # pending tab and graph changes before reading the buffer.
        #
        # Returns: The recording flag for status, command lists for commands or stop, the path for save,
        # or an empty string for start or clear.
        if {$Recording && $operation in {stop commands save}} {
            my TabSelected
            my SampleGraphs 1
        }
        switch -- $operation {
            start {
                my Baseline
                set Recorded {}
                set Recording 1
            }
            stop {
                set Recording 0
                return $Recorded
            }
            clear {
                if {$Recording} {
                    my Baseline
                }
                set Recorded {}
            }
            status {
                return $Recording
            }
            commands {
                return $Recorded
            }
            save {
                lassign $args path force
                set flags {WRONLY CREAT}
                lappend flags [expr {$force ? {TRUNC} : {EXCL}}]
                set channel [open $path $flags]
                try {
                    fconfigure $channel -encoding utf-8 -translation lf
                    foreach command $Recorded {
                        puts $channel [list ::app::[lindex $command 0] {*}[lrange $command 1 end]]
                    }
                } finally {
                    close $channel
                }
                return $path
            }
        }
        return
    }

    ### GUI actions

    method RenameItem {item name} {
        # Resolve the edited row at submission time and dispatch the same command as TkCon.
        #  item - Source or calculation trace object.
        #  name - Literal text from the inline editor.
        if {[info object isa typeof $item ::spicetracesurfer::Trace]} {
            my Execute trace rename [::spicetracesurfer::gui::commands::TracePath $item] $name
        } else {
            my Execute data rename [$item configure -name] $name
        }
    }

    method PlotTrace {action traces graph {track {}}} {
        # Translate a drop or menu choice using the live graph address.
        #  action - Waveform operation, add or adddialog.
        #  traces - Captured trace objects in tree order.
        #  graph - Destination RBC widget in a docked, floating or hidden plot.
        #  track - Destination track name for Cartesian plots, empty for polar and Smith plots.
        #
        # Use the current pane title and trace ownership path so replay is independent of widget
        # paths, object commands and the waveform label format.
        #
        # Returns: The created waveforms, or empty when opening the chooser.
        set manager [dict get $Managers plot]
        set id [$manager locate $graph -state {docked floating hidden}]
        set options {}
        if {$track ne {}} {
            set options [list -track $track]
        }
        return [my GuiAction waveform $action [$manager header $id -title] {*}[my TraceArguments $traces] {*}$options]
    }

    method NewTab {book} {
        # Handle the plot notebook's add button through the tab ensemble.
        #  book - Plot splitlayout manager invoking the callback.
        #
        # Returns: The selected page path required by the add button callback.
        my GuiAction tab add
        return [$book selecttab]
    }

    method HeaderAction {kind manager data} {
        # Route lock and unlock through the public command before splitlayout acts.
        #  kind - Command group, panel for the main layout or plot for the plot notebook.
        #  manager - Splitlayout manager that owns the header.
        #  data - Header callback dictionary containing the action and pane id.
        #
        # Returns: False when the session handled the request, true to run the default action.
        set action [dict get $data action]
        if {$action ni {lock unlock}} {
            return true
        }
        my GuiAction $kind lock [$manager header [dict get $data id] -title] [expr {$action eq {lock}}]
        return false
    }

    ### Tree and layout notifications

    method ExpandSubtree {} {
        # Expand the focused branch and record its descendants in a single operation.
        set tree [$WidgetsPaths(dataPanel) subwidget treeview]
        set row [$tree focus]
        if {($row ne {}) && [llength [$tree children $row]]} {
            set path [::spicetracesurfer::gui::commands::data::ItemPath $tree $row]
            my GuiAction data expand -path $path -recursive true
        }
    }
    method BranchChanged {operation} {
        # Record an individual branch toggle using the focused row and its ancestors.
        #  operation - Expand or collapse subcommand supplied by the treeview binding.
        #
        # Ignore leaves and notifications produced while running a command.
        if {!$Recording || $Executing} {
            return
        }
        set tree [$WidgetsPaths(dataPanel) subwidget treeview]
        set row [$tree focus]
        if {($row eq {}) || ![llength [$tree children $row]]} {
            return
        }
        set path [::spicetracesurfer::gui::commands::data::ItemPath $tree $row]
        lappend Recorded [list data $operation -path $path]
    }

    method RecordTitle {group operation title} {
        # Append a command that takes one literal title, escaping the help switch if necessary.
        #  group - Public ensemble name.
        #  operation - Subcommand accepting a single title.
        #  title - Tab or pane title as it should appear during replay.
        if {$title eq {-help}} {
            lappend Recorded [list $group $operation -- $title]
        } else {
            lappend Recorded [list $group $operation $title]
        }
    }

    method TabSelected {} {
        # Record the selected tab by title when its page differs from the remembered page.
        #
        # Check the live page so delayed notifications for a command already recorded are harmless.
        if {!$Recording || $Executing} {
            return
        }
        set book [dict get $Managers plot]
        set page [$book selecttab]
        if {($page ne {}) && ($page ne $SelectedPage)} {
            my RecordTitle tab select [$book tabtitle $page]
        }
        set SelectedPage $page
    }

    method RememberLayout {kind} {
        # Index pane frames and split nodes before a layout operation can invalidate their IDs.
        #  kind - Layout key, panel for the main layout or plot for the plot notebook.
        #
        # A frame identifies its previous title. A split is addressed by a descendant title and the
        # number of levels to climb from that leaf.
        set manager [dict get $Managers $kind]
        set memory [dict create]
        foreach id [$manager panes] {
            set title [$manager header $id -title]
            set frame [$manager frame $id]
            dict set memory frames $frame $title
            dict set memory targets $id [list $title 0]
            if {[$manager state $frame] ne {docked}} {
                continue
            }
            set level 0
            while {([set id [$manager parent $id]] ne {}) && ![dict exists $memory targets $id]} {
                dict set memory targets $id [list $title [incr level]]
            }
        }
        dict set Previous $kind $memory
    }

    method LayoutChanged {kind change} {
        # Translate a completed splitlayout edit using the previous layout index.
        #  kind - Layout key and command group, panel or plot.
        #  change - SplitlayoutChanged dictionary containing the operation and its event-specific fields.
        #
        # Defer an added pane until GraphAdded supplies its graph type. Refresh the layout index after
        # processing the event so the next edit sees the new identities.
        my QueueProperties
        if {!$Recording || $Executing} {
            return
        }
        set manager [dict get $Managers $kind]
        set before [dict get $Previous $kind]
        set operation [dict get $change operation]
        switch -- $operation {
            tabtitle {
                lappend Recorded [list tab rename [dict get $change oldtitle] [dict get $change title]]
            }
            deletetab {
                my RecordTitle tab remove [dict get $change title]
                set SelectedPage [$manager selecttab]
            }
            movetab {
                set index [dict get $change index]
                set tabs [$manager tabs]
                set other [lindex $tabs [expr {$index ? $index - 1 : 1}]]
                lappend Recorded [list tab move [$manager tabtitle [dict get $change page]]\
                                          [$manager tabtitle $other] -side [expr {$index ? {after} : {before}}]]
            }
            panetitle {
                set old [dict get $change oldtitle]
                if {($old ne {}) && ([dict getdef $before frames [dict get $change frame] {}] eq $old)} {
                    lappend Recorded [list plot rename $old [dict get $change title]]
                }
            }
            add -
            move {
                lassign [dict get $before targets [dict get $change target]] title level
                set placement [list -side [dict get $change side] -level $level]
                if {$operation eq {add}} {
                    # The add notification precedes the plot factory, which supplies the graph type.
                    set leaf [dict get [lindex [dict get $change added] 0] leaf]
                    dict set PendingAdd $leaf [list plot add -relative $title {*}$placement]
                } else {
                    set name [dict get $before frames [dict get $change frame]]
                    lappend Recorded [list $kind move $name $title {*}$placement]
                }
            }
            remove {
                foreach frame [dict get $change removed] {
                    if {[dict exists $before frames $frame]} {
                        my RecordTitle $kind remove [dict get $before frames $frame]
                    }
                }
            }
            swap {
                lassign [dict get $change frames] a b
                lappend Recorded [list $kind swap [dict get $before frames $a] [dict get $before frames $b]]
            }
            hide -
            show -
            dock -
            undock {
                set name [dict get $before frames [dict get $change frame]]
                if {$operation eq {undock}} {
                    set geometry [dict get [$manager floating [dict get $change token]] geometry]
                    lappend Recorded [list $kind undock $name -geometry $geometry]
                } elseif {$operation eq {dock}} {
                    my RecordDock $kind $manager $name [dict get $change leaf]
                } else {
                    my RecordTitle $kind $operation $name
                }
            }
            proportions {
                lassign [dict get $before targets [dict get $change node]] title level
                lappend Recorded [list $kind proportions $title -level [expr {$level - 1}]\
                                          -weights [dict get $change proportions]]
            }
        }
        my RememberLayout $kind
    }

    method RecordDock {kind manager name leaf} {
        # Recover a dock destination from the resulting sibling order and split orientation.
        #  kind - Command group for the layout, panel or plot.
        #  manager - Splitlayout manager after docking.
        #  name - Public title of the pane before docking.
        #  leaf - Newly docked leaf identifier in the manager.
        #
        # Record the final proportions after docking beside a sibling. A root leaf needs only its title.
        set parent [$manager parent $leaf]
        if {$parent eq {}} {
            my RecordTitle $kind dock $name
            return
        }
        set split [$manager tree $parent]
        set siblings [$manager children $parent]
        set index [lsearch -exact $siblings $leaf]
        set target [lindex $siblings [expr {$index ? $index - 1 : 1}]]
        set level 0
        while {[$manager type $target] eq {split}} {
            set target [lindex [$manager children $target] 0]
            incr level
        }
        if {[dict get $split orient] eq {horizontal}} {
            set edge [expr {$index ? {right} : {left}}]
        } else {
            set edge [expr {$index ? {bottom} : {top}}]
        }
        lappend Recorded [list $kind dock $name -relative [$manager header $target -title] -level $level -side $edge]
        lappend Recorded [list $kind proportions $name -weights [dict get $split proportions]]
    }

    ### Plot actions, notifications and state sampling

    method PlotAction {window method args} {
        # Translate a plot gesture before the widget changes state.
        #  window - Live PlotWindow path, including plots in floating panes.
        #  method - Operation requested by a menu or mouse binding.
        #  args - Arguments captured by the binding.
        #
        # Returns: The public command result, except that axis creation returns the local RBC ID.
        # The rename dialog handles validation errors itself and stays open for correction.
        try {
            set path [my PropertyPath plot $window {}]
            if {![llength $path]} {
                return -code error {The plot is no longer available}
            }
            set title [lindex $path 0]
            if {$title eq {-help}} {
                set path [list -- $title]
            }
            switch -- $method {
                configure {
                    lassign $args option value
                    if {$option eq {-inheritpreferences}} {
                        return [my Execute plot inherit $title $value]
                    }
                    return [my Execute plot configure $title $option $value]
                }
                snapshot {
                    return [my Execute plot exportdialog $title png]
                }
                resetPreferences {
                    return [my Execute plot reset {*}$path]
                }
                ConfigureTrack {
                    lassign $args track options
                    return [my Execute track configure $title $track {*}$options]
                }
                TrackView {
                    return [my Execute track view $title {*}$args]
                }
                addTrack {
                    lassign $args anchor side
                    return [my Execute track add $title -relative $anchor -side $side]
                }
                removeTrack {
                    lassign $args track
                    return [my Execute track remove $title $track]
                }
                addAxis {
                    lassign $args side track
                    set name [::spicetracesurfer::gui::commands::Call $window SuggestedAxisName $track {}]
                    set options [list -side $side -name $name]
                    if {$track ne {}} {
                        lappend options -track $track
                    }
                    set name [my Execute axis add $title {*}$options]
                    return [$window resolveAxis $name $track]
                }
                AutoscaleAxis -
                EditAxisName -
                removeAxis -
                renameAxis {
                    lassign $args id name
                    set axis [my PropertyPath axis $window $id]
                    if {![llength $axis]} {
                        return -code error {The axis is no longer available}
                    }
                    if {$method eq {AutoscaleAxis}} {
                        return [my Execute view autoscale $title -axes [list [lindex $axis 1]] {*}[lrange $axis 2 end]]
                    }
                    if {$method eq {EditAxisName}} {
                        return [my Execute axis editname {*}$axis]
                    }
                    if {$method eq {removeAxis}} {
                        return [my Execute axis remove {*}$axis]
                    }
                    return [my Execute axis rename {*}[lrange $axis 0 1] $name {*}[lrange $axis 2 end]]
                }
                MoveWaveformsToTrack {
                    lassign $args waveforms track
                    return [my Execute waveform move $title -track $track -waveforms $waveforms]
                }
                ChangeWaveformsAxis {
                    lassign $args waveforms mapping
                    set options {}
                    dict for {dimension axis} $mapping {
                        lappend options -$dimension [$window axisName $axis]
                    }
                    return [my Execute waveform axis $title {*}$options -waveforms $waveforms]
                }
                ResetWaveforms {
                    lassign $args waveforms
                    return [my Execute waveform reset $title -waveforms $waveforms]
                }
                SetVisibility {
                    lassign $args waveforms hidden
                    set operation [expr {$hidden ? {hide} : {show}}]
                    return [my Execute waveform $operation $title -waveforms $waveforms]
                }
                RemoveWaveforms {
                    lassign $args waveforms
                    return [my Execute waveform remove $title -waveforms $waveforms]
                }
                ToggleWaveformSelection {
                    lassign $args waveform
                    return [my Execute waveform select $title [list $waveform] -mode toggle]
                }
                clearSelection {
                    return [my Execute waveform clear {*}$path]
                }
                default {
                    error "Unknown plot action '$method'"
                }
            }
        } on error {message options} {
            if {$method eq {renameAxis}} {
                return -options $options $message
            }
            my ReportError $message $options
            return
        }
    }

    method PlotProperties {data} {
        # Inspect the graph, track, axis or waveform identified by its menu.
        #  data - PlotWindowProperties dictionary.
        set window [dict get $data window]
        if {[dict exists $data track]} {
            my RequestProperties track $window [dict get $data track]
        } elseif {[dict exists $data axis]} {
            my RequestProperties axis $window [dict get $data axis]
        } elseif {[dict exists $data waveform]} {
            my RequestProperties waveform $window [dict get $data waveform]
        } else {
            my RequestProperties plot $window
        }
    }
    method RefreshTrackSize {window} {
        # Refresh the active track after a native or scripted separator movement.
        #  window - PlotWindow that owns the separator.
        if {[info exists PropertyTarget] && ([lrange $PropertyTarget 0 1] eq [list track $window])} {
            my QueueProperties
        }
    }
    method CheckReplacement {kind data} {
        # Clear a deleted target even when its name is reused before idle.
        #  kind - Track or waveform.
        #  data - Track removal or waveform insertion event dictionary.
        if {[info exists PropertyTarget] &&\
                    ([lrange $PropertyTarget 0 2] eq [list $kind [dict get $data window] [dict get $data $kind]])} {
            my ClearProperties
        }
    }
    method WatchGraph {w} {
        # Connect property requests, committed edits and graphtoolbar notifications to the session.
        #  w - PlotWindow widget to observe for the rest of its lifetime.
        my WatchToolbarFocus [winfo parent $w]
        ::spicetracesurfer::gui::commands::Call $w SetClickSelect $ClickSelect
        bind $w <<PlotWindowProperties>> +[namespace code {my PlotProperties %d}]
        bind $w <<PlotWindowTraceAdded>> +[namespace code {my CheckReplacement waveform %d}]
        if {[$w configure -type] eq {graph}} {
            bind $w <<PlotWindowTrackRemoved>> +[namespace code {my CheckReplacement track %d}]
            bind $w <<PlotWindowHeightsInitialized>> +[namespace code [list my RefreshTrackSize $w]]
            bind [$w subwidget graph] <ButtonRelease-1> +[namespace code [list my RefreshTrackSize $w]]
        }
        bind $w <<PlotWindowHeightsInitialized>> +[namespace code [list my SampleWindow $w 1]]
        foreach event {SelectionChanged TrackAdded TrackRemoved WaveformsRemoved WaveformsReset WaveformsAxisChanged\
                               AxisAdded AxisRemoved AxisRenamed PreferencesChanged} {
            bind $w <<PlotWindow$event>> +[namespace code {my QueueProperties}]
        }
        set toolbar [$w subwidget graphtoolbar]
        foreach event {GraphtoolbarViewChanged GraphtoolbarLegendChanged GraphtoolbarCrosshairsChanged} {
            bind $toolbar <<$event>> +[namespace code {my QueueProperties}]
        }
        foreach event {GraphtoolbarViewChanged GraphtoolbarLegendChanged GraphtoolbarCrosshairsChanged} {
            bind $toolbar <<$event>> +[namespace code [list my SampleWindow $w 1]]
        }
    }

    method GraphAdded {data} {
        # Observe a newly populated pane and complete any pending interactive plot addition.
        #  data - PlotsPanelGraphAdded pair containing the splitlayout leaf ID and PlotWindow path.
        #
        # Install bindings even when recording is off. During recording, combine the saved placement
        # with the new graph type and remember its initial state.
        lassign $data leaf w
        my WatchGraph $w
        if {!$Recording || $Executing} {
            return
        }
        if {[dict exists $PendingAdd $leaf]} {
            lappend Recorded [list {*}[dict get $PendingAdd $leaf] -type [$w configure -type]]
            dict unset PendingAdd $leaf
        }
        my RememberLayout plot
        my SampleWindow $w 0
    }

    method SampleGraphs {emit} {
        # Synchronize all plot windows at a command or recording boundary.
        #  emit - True to record differences during recording, false to rebuild the graph baseline.
        if {$emit && (!$Recording || $Executing)} {
            return
        }
        if {!$emit} {
            set GraphState {}
        }
        foreach w [$WidgetsPaths(plotsPanel) plotWindows] {
            my SampleWindow $w $emit
        }
    }

    method RecordLegend {title previous current} {
        # Record the net changes from native legend clicks, including coalesced events.
        #  title - Current plot title.
        #  previous - Selected and hidden names at the last recording boundary.
        #  current - Live legend snapshot.
        #
        # Hiding deselects the affected waveforms. Selecting a hidden waveform makes it visible.
        # Account for both effects before emitting any additional selection or show commands.
        set selected [dict get $current selection]
        set hidden [dict get $current hidden]
        set old [dict get $previous hidden]
        set hide [lmap name $hidden {
            if {$name in $old} {
                continue
            }
            set name
        }]
        set show [lmap name $old {
            if {($name in $hidden) || ($name in $selected)} {
                continue
            }
            set name
        }]
        if {[llength $hide]} {
            lappend Recorded [list waveform hide $title -waveforms $hide]
        }
        if {[llength $show]} {
            lappend Recorded [list waveform show $title -waveforms $show]
        }
        set remaining [lmap name [dict get $previous selection] {
            if {$name in $hide} {
                continue
            }
            set name
        }]
        if {$remaining ne $selected} {
            lappend Recorded [list waveform select $title $selected]
        }
    }

    method SampleWindow {w emit} {
        # Compare a plot's selection, visibility, track sizes, axis ranges and crosshair settings.
        #  w - PlotWindow whose graph and graphtoolbar supply the current values.
        #  emit - True to append changes since the last sample, false to remember the values silently.
        #
        # The first sample establishes a baseline. Repeated notifications with identical values
        # produce no additional commands.
        if {$emit && (!$Recording || $Executing)} {
            return
        }
        set toolbar [$w subwidget graphtoolbar]
        set state [dict create legend [$w legendState] view [$toolbar view get] crosshairs [$toolbar crosshairs get]]
        if {[$w configure -type] eq {graph}} {
            dict set state sizes [$w trackSizes]
        }
        set previous [dict getdef $GraphState $w {}]
        dict set GraphState $w $state
        if {!$emit || ($previous eq {}) || ($state eq $previous)} {
            return
        }
        set manager [dict get $Managers plot]
        set id [$manager locate $w -state {docked floating hidden}]
        set title [$manager header $id -title]
        dict for {key value} $state {
            if {$value eq [dict get $previous $key]} {
                continue
            }
            switch -- $key {
                sizes {
                    # Native sash gestures change weights in fit mode or a height in scroll mode.
                    # Record the resulting values so replay is independent of pointer coordinates.
                    dict for {track fields} $value {
                        if {![dict exists $previous sizes $track]} {
                            continue
                        }
                        set changes {}
                        dict for {field setting} $fields {
                            if {[dict exists $previous sizes $track $field] &&\
                                        ($setting ne [dict get $previous sizes $track $field])} {
                                lappend changes -$field $setting
                            }
                        }
                        if {[llength $changes]} {
                            lappend Recorded [list track configure $title $track {*}$changes]
                        }
                    }
                }
                legend {
                    my RecordLegend $title [dict get $previous legend] $value
                }
                view {
                    lappend Recorded [list view set $title [$w namedView $value]]
                }
                crosshairs {
                    set command [list view crosshairs $title]
                    dict for {field setting} $value {
                        if {$setting ne [dict get $previous crosshairs $field]} {
                            lappend command -$field $setting
                        }
                    }
                    lappend Recorded $command
                }
            }
        }
    }
}

oo::class create ::spicetracesurfer::gui::PropertyEditor {
    variable Frame Table Cells Rows Apply Reset Key Index Viewport NaturalWidth Initial ChoiceKeys ExplicitChoice
    variable ColumnDrag ManualWidths
    self method unknown {w args} {
        # Construct an editor at a widget path.
        #  w - Frame pathname or class method.
        #  args - Remaining class arguments.
        if {[string match .* $w]} {
            [self] new $w {*}$args
            return $w
        }
        next $w {*}$args
    }
    constructor {w} {
        # Build a two-column property sheet independent of the inspected objects.
        #  w - Frame pathname.
        package require Tktable 2.12
        set Frame [ttk::frame $w -style InspectorProperties.TFrame -padding {1 0 0 0}]
        set Key {}
        set Rows {}
        set Apply {}
        set Reset {}
        set Index {}
        set ColumnDrag {}
        set ManualWidths {}
        # TkTable scrolls by column. Pan the table in pixels to expose the end of wide cells.
        # Leave the tree field's right and bottom edges visible next to the scrollbars.
        ttk::frame $w.edge -style InspectorProperties.TFrame
        set Viewport [canvas $w.viewport -width 1 -height 1 -highlightthickness 0 -borderwidth 0\
                              -xscrollcommand [list $w.x set]]
        set Table [::table $w.table -variable [my varname Cells] -cols 2 -rows 2 -titlerows 1\
                           -width 2 -height 8 -colstretchmode last -selectmode browse -selecttype row\
                           -state disabled -relief flat -borderwidth 0 -highlightthickness 0 -anchor w\
                           -padx 0 -pady 0 -ipadx 4 -resizeborders none -multiline 0 -drawmode slow\
                           -yscrollcommand [list $w.y set]]
        ttk::label $w.title -anchor w -padding 4 -text {Choose Properties... from a menu}
        $Viewport create window 0 0 -anchor nw -window $Table -tags sheet
        # Let TkTable position the themed headings just like any other embedded cell.
        foreach id {0 1} column {property value} label {Property Value} {
            set Cells(0,$id) $label
            set heading [ttk::label $Table.$column -style Treeview.Heading -text $label -anchor center]
            $Table window configure 0,$id -window $heading -sticky nsew -padx 0 -pady 0
            bind $heading <Motion> [namespace code {my HeadingCursor %W %x}]
            bind $heading <ButtonPress-1> [namespace code {my BeginResize %W %x %X}]
            bind $heading <Double-Button-1> [namespace code {my FitColumn %W %x}]
            bind $heading <B1-Motion> [namespace code {my ResizeColumn %X}]
            bind $heading <ButtonRelease-1> [namespace code {
                set ColumnDrag {}
                my HeadingCursor %W %x
            }]
        }
        set modifier [expr {[tk windowingsystem] eq {aqua} ? {Option} : {Alt}}]
        foreach target [list $Table $Table.property $Table.value] {
            bind $target <$modifier-Double-Button-1> [namespace code {
                my FitColumns
                break
            }]
        }
        bind $Viewport <Configure> [namespace code {my FitTable}]
        ttk::frame $w.corner
        ttk::scrollbar $w.y -orient vertical -command [list $Table yview]
        ttk::scrollbar $w.x -orient horizontal -command [list $Viewport xview]
        ttk::button $w.reset -text {Reset to defaults} -command [namespace code {my ResetSheet}]
        grid $w.title -row 0 -column 0 -columnspan 2 -sticky ew
        grid $w.edge -row 1 -column 0 -sticky nsew
        grid $Viewport -row 1 -column 0 -sticky nsew -padx {0 1} -pady 1
        grid $w.corner -row 1 -column 1 -sticky new
        grid $w.y -row 1 -column 1 -sticky ns
        grid $w.x -row 2 -column 0 -sticky ew
        grid columnconfigure $w 0 -weight 1
        grid rowconfigure $w 1 -weight 1
        my refreshStyle
        bind $Table <<ThemeChanged>> [namespace code {my refreshStyle}]
        bind $Table <Button-1> [namespace code {my cancel}]
        bind $Table <Double-Button-1> [namespace code {
            set cell [%W index @%x,%y]
            lassign [%W bbox $cell] x y width height
            if {%y < $y + $height && %x < $x + $width} {
                my EditRow [%W index $cell row]
            }
        }]
        foreach key {Return F2} {
            bind $Table <$key> [namespace code {
                if {![catch {%W index active row} row]} {
                    my EditRow $row
                }
                break
            }]
        }
        bind $Table <Unmap> [namespace code {my cancel}]
        rename ::$w ::$w.fr
        rename [self] ::$w
        bind $w <Destroy> [list [self] destroy]
    }
    destructor {
        if {[info exists Frame] && [winfo exists $Frame]} {
            bind $Frame <Destroy> {}
            destroy $Frame
        }
    }
    method refreshStyle {} {
        # Match the classic table and its selection tags to the current ttk palette and fonts.
        set bg [ttk::style lookup Treeview -background {} white]
        set fg [ttk::style lookup TLabel -foreground {} black]
        set accent [ttk::style lookup Treeview -background {selected focus} #356893]
        set selected [ttk::style lookup Treeview -foreground {selected focus} white]
        set height [expr {[font metrics TkDefaultFont -linespace] + 12}]
        $Table configure -font TkDefaultFont -background $bg -foreground $fg -rowheight -$height
        # Extend the fixed heading over the scrollbar and track changes in the row height.
        # Treeview adds two pixels to the heading layout unless the theme sets an explicit height.
        set heading [ttk::style lookup Treeview -headingheight]
        if {($heading eq {}) || ([winfo pixels $Table $heading] <= 0)} {
            set heading [expr {[winfo reqheight $Table.property] + 2}]
        } else {
            set heading [winfo pixels $Table $heading]
        }
        $Table height 0 -$heading
        set offset [expr {$heading + 1}]
        $Frame.corner configure -height $offset
        grid configure $Frame.y -pady [list $offset 0]
        foreach tag {sel active} {
            $Table tag configure $tag -background $accent -foreground $selected -relief flat
        }
        $Viewport configure -background $bg
        my MeasureTable
    }
    method MeasureTable {} {
        # Size each column for its widest literal value, including padding and the heading.
        set label [font measure TkHeadingFont Property]
        set value [font measure TkHeadingFont Value]
        foreach row [dict values $Index] {
            set label [expr {max($label, [font measure TkDefaultFont $Cells($row,0)])}]
            set value [expr {max($value, [font measure TkDefaultFont $Cells($row,1)])}]
        }
        incr label 12
        incr value 16
        set label [dict getdef $ManualWidths property $label]
        set value [dict getdef $ManualWidths value $value]
        $Table width 0 -$label 1 -$value
        set NaturalWidth [expr {$label + $value}]
        my FitTable
    }
    method FitTable {} {
        # Fill the viewport when the two columns fit and scroll the excess otherwise.
        set width $NaturalWidth
        if {![dict exists $ManualWidths value]} {
            set width [expr {max($width, [winfo width $Viewport])}]
        }
        set height [winfo height $Viewport]
        $Viewport itemconfigure sheet -width $width -height $height
        $Viewport configure -scrollregion [list 0 0 $width $height]
    }
    method HeadingCursor {heading x} {
        # Resolve either side of the shared separator and the outer edge of Value.
        #  heading - Embedded heading label.
        #  x - Local pointer coordinate.
        set column {}
        if {$x >= [winfo width $heading] - 5} {
            set column [winfo name $heading]
        } elseif {($heading eq "$Table.value") && ($x < 5)} {
            set column property
        }
        $heading configure -cursor [expr {$column eq {} ? {} : {sb_h_double_arrow}}]
        return $column
    }
    method BeginResize {heading x rootX} {
        # Capture the displayed width, including any spare space occupied by Value.
        #  heading - Embedded heading label.
        #  x - Local pointer coordinate.
        #  rootX - Screen coordinate at the start of the drag.
        set ColumnDrag {}
        set column [my HeadingCursor $heading $x]
        if {$column ne {}} {
            set ColumnDrag [list $column $rootX [winfo width $Table.$column]]
        }
    }
    method FitColumns {} {
        # Restore both automatic widths in one measurement and cancel a pending separator drag.
        # Returns: Requested pixel widths before Value stretches into spare space.
        set ColumnDrag {}
        set ManualWidths {}
        my MeasureTable
        return [dict create property [my SheetColumn {column property}] value [my SheetColumn {column value}]]
    }
    method FitColumn {heading x} {
        # Restore automatic sizing only when the double-click hits a separator.
        #  heading - Embedded heading label.
        #  x - Local pointer coordinate.
        set ColumnDrag {}
        set column [my HeadingCursor $heading $x]
        if {$column ne {}} {
            my SheetColumn [dict create column $column width auto]
        }
    }
    method ResizeColumn {rootX} {
        # Use screen coordinates so scrolling the canvas cannot change the drag distance.
        #  rootX - Current pointer position on screen.
        if {$ColumnDrag ne {}} {
            lassign $ColumnDrag column start width
            set pixels [expr {max(24, min(32767, $width + $rootX - $start))}]
            my SheetColumn [dict create column $column width $pixels]
        }
    }
    method ResetSheet {} {
        # Discard any draft before restoring the inspected object.
        if {$Reset ne {}} {
            my cancel
            return [uplevel #0 [list {*}$Reset]]
        }
    }
    method display {title rows command {force true} {reset {}}} {
        # Replace the sheet. Each key identifies one row independently of its caption.
        #  title - Description of the current target.
        #  rows - Ordered dictionary of keys to lists containing caption, value and optional editor.
        #    Omit the editor for read-only rows. Use text or a list starting with choice followed by values.
        #    For dynamic choices supply dynamic, a command prefix returning a list and optionally
        #    the stored setting when it differs from the displayed value. For mapped choices supply
        #    mapped, a prefix returning a value-to-label dictionary, the effective value and the
        #    stored value. The callback receives the underlying value even for duplicate labels.
        #  command - Command prefix receiving the key and proposed value. Return false to reject.
        #  force - Set false for a refresh to preserve an unchanged sheet and any pending edit.
        #  reset - Optional command prefix for restoring this target's defaults.
        if {!$force && ($rows eq $Rows) && ($title eq [$Frame.title cget -text]) &&\
                    ($command eq $Apply) && ($reset eq $Reset)} {
            return
        }
        my cancel
        set Reset $reset
        if {$Reset eq {}} {
            grid forget $Frame.reset
        } else {
            grid $Frame.reset -row 3 -column 0 -columnspan 2 -sticky ew -padx 4 -pady 4
        }
        set ColumnDrag {}
        set ManualWidths {}
        set Rows $rows
        set Apply $command
        $Frame.title configure -text $title
        $Table selection clear all
        $Table activate {}
        foreach n [dict values $Index] {
            unset -nocomplain Cells($n,0) Cells($n,1)
        }
        set Index [dict create]
        set n 0
        $Table configure -rows [expr {max(2, 1 + [dict size $Rows])}]
        dict for {key spec} $Rows {
            incr n
            dict set Index $key $n
            lassign $spec label value editor
            if {$editor ne {}} {
                append label { ✎}
            }
            set Cells($n,0) $label
            set Cells($n,1) $value
        }
        my MeasureTable
        $Viewport xview moveto 0
        $Table yview moveto 0
    }
    method ActiveField {} {
        # Resolve the current table row to a key without exposing numeric indices.
        if {![catch {$Table index active row} row] && ($row > 0)} {
            return [lindex [dict keys $Index] $row-1]
        }
        return
    }
    method NavigateRow {field action} {
        # Make a row visible. Explicit activation discards an existing draft like a click.
        #  field - Validated property key.
        #  action - Activate or see.
        set cell [dict get $Index $field],1
        if {$action eq {activate}} {
            my cancel
            $Table selection clear all
            $Table activate $cell
            $Table selection set $cell
        }
        $Table see $cell
        return
    }
    method SheetColumn {opts} {
        # Read or set a TkTable pixel width and keep the canvas scroll region in sync.
        #  opts - Column name and optional pixel width or auto to resume content sizing.
        set column [dict get $opts column]
        set id [expr {$column eq {value}}]
        if {[dict exists $opts width]} {
            set width [dict get $opts width]
            if {$width eq {auto}} {
                dict unset ManualWidths $column
                my MeasureTable
            } else {
                if {![string is integer -strict $width] || ($width < 1) || ($width > 32767)} {
                    return -code error {Expected width from 1 to 32767 pixels or auto}
                }
                dict set ManualWidths $column $width
                $Table width $id -$width
                set NaturalWidth [expr {abs([$Table width 0]) + abs([$Table width 1])}]
                my FitTable
            }
        }
        return [expr {abs([$Table width $id])}]
    }
    method SheetView {axis request} {
        # Return viewport fractions after an optional movement.
        #  axis - x for the canvas or y for TkTable.
        #  request - Validated Tk scrolling arguments.
        set widget [expr {$axis eq {x} ? $Viewport : $Table}]
        if {[llength $request]} {
            $widget ${axis}view {*}$request
        }
        return [$widget ${axis}view]
    }
    method Fields {} {
        # Return public row keys in display order.
        return [dict keys $Rows]
    }
    method CanReset {} {
        # Report whether the current sheet offers a reset button.
        return [expr {$Reset ne {}}]
    }
    method Field {key} {
        # Resolve a row without changing the active editor.
        #  key - Property key.
        if {![dict exists $Rows $key]} {
            return -code error "Unknown property '$key'"
        }
        return [dict get $Rows $key]
    }
    method CheckWritable {key} {
        # Reject read-only fields without discarding an existing draft.
        #  key - Property key.
        if {[lindex [my Field $key] 2] eq {}} {
            return -code error "Property '$key' is read-only"
        }
    }
    method Choices {editor} {
        # Resolve the choices for a single field only when requested.
        #  editor - Field editor specification.
        switch -- [lindex $editor 0] {
            mapped -
            dynamic {
                return [{*}[lindex $editor 1]]
            }
            default {
                return [lrange $editor 1 end]
            }
        }
    }
    method InputValue {} {
        # Keep transient filter text out of inspection, validation and recording.
        if {[lindex [dict get $Rows $Key] 2] eq {text}} {
            return [$Table.input get]
        }
        return [$Table.input draft]
    }
    method FieldInfo {key} {
        # Describe one row without exposing callbacks, widget names or model objects.
        #  key - Property key.
        lassign [my Field $key] label value editor
        set editing [expr {$key eq $Key}]
        set choices {}
        if {$editing} {
            set draft [my InputValue]
            if {[llength $ChoiceKeys]} {
                set choices $ChoiceKeys
                set index [$Table.input current]
                if {$index >= 0} {
                    set draft [lindex $choices $index]
                }
            } elseif {$editor ne {text}} {
                set choices [$Table.input cget -values]
            }
        } else {
            set choices [my Choices $editor]
            if {[lindex $editor 0] eq {mapped}} {
                set choices [dict keys $choices]
            }
        }
        set result [dict create label $label value $value editable [expr {$editor ne {}}] choices $choices\
                            editing $editing]
        if {$editing} {
            dict set result draft $draft
        }
        return $result
    }
    method value {key} {
        # Read a committed value.
        #  key - Property key.
        return $Cells([dict get $Index $key],1)
    }
    method EditRow {row} {
        # Translate a mouse or keyboard request into a property key.
        #  row - Numeric table row below the title.
        if {($row > 0) && ($row <= [dict size $Rows])} {
            set input [my edit [lindex [dict keys $Rows] $row-1]]
            if {($input ne {}) && ([winfo class $input] eq {TCombobox})} {
                bind $input <Map> {%W post}
            }
        }
    }
    method edit {key} {
        # Embed the appropriate ttk editor in a writable value cell.
        #  key - Property key.
        #
        # Returns: Input pathname or empty for read-only properties.
        my cancel
        lassign [dict get $Rows $key] label value editor
        if {$editor eq {}} {
            return
        }
        set cell [dict get $Index $key],1
        $Table activate $cell
        $Table see $cell
        if {$NaturalWidth > [winfo width $Viewport]} {
            set start [lindex [$Table bbox $cell] 0]
            $Viewport xview moveto [expr {double($start) / $NaturalWidth}]
        }
        set Initial $value
        set ExplicitChoice false
        set ChoiceKeys {}
        set input $Table.input
        if {$editor eq {text}} {
            ttk::entry $input
            $input insert 0 $value
            $input selection range 0 end
            $input icursor end
            bind $input <FocusOut> [namespace code {my cancel}]
        } else {
            set type [lindex $editor 0]
            set choices [my Choices $editor]
            if {$type eq {mapped}} {
                set effective [lindex $editor 2]
                set Initial [lindex $editor 3]
                set ChoiceKeys [dict keys $choices]
                set choices [dict values $choices]
            } elseif {$type eq {dynamic} && [llength $editor] > 2} {
                set Initial [lindex $editor 2]
            }
            ::spicetracesurfer::gui::FilterCombobox $input -values $choices
            if {($type eq {mapped}) && ([set index [lsearch -exact $ChoiceKeys $effective]] >= 0)} {
                $input current $index
            } else {
                $input set $value
            }
            bind $input <<ComboboxSelected>> [namespace code {my commit true}]
        }
        foreach keysym {Return KP_Enter} {
            bind $input <$keysym> +[namespace code {
                my commit
                break
            }]
        }
        bind $input <Escape> +[namespace code {
            my cancel
            focus $Table
            break
        }]
        set Key $key
        # Keep the arrow and insertion point visible even when a different row is very wide.
        set sticky nsew
        if {$NaturalWidth > [winfo width $Viewport]} {
            set sticky nsw
            set chars [expr {max(1, ([winfo width $Viewport] - 32) / [font measure TkTextFont 0])}]
            $input configure -width $chars
        }
        $Table window configure $cell -window $input -sticky $sticky -padx 0 -pady 0
        focus $input
        return $input
    }
    method FilterChoices {opts} {
        # Query or set the filter for the active dropdown.
        #  opts - Optional pattern or a visible flag requesting the matching public keys.
        if {($Key eq {}) || ([lindex [dict get $Rows $Key] 2] eq {text})} {
            return -code error {No choice property is being edited}
        }
        if {[dict exists $opts widget]} {
            return $Table.input
        }
        if {[dict exists $opts visible]} {
            set keys [dict get [my FieldInfo $Key] choices]
            return [lmap index [$Table.input visible] {lindex $keys $index}]
        }
        if {[dict exists $opts pattern]} {
            return [$Table.input filter [dict get $opts pattern]]
        }
        return [$Table.input filter]
    }
    method Draft {opts} {
        # Read or replace the active editor without submitting a change.
        #  opts - Parsed arguments with an optional value.
        # Returns: Entry text or the current public choice key.
        if {$Key eq {}} {
            error {No property edit is active}
        }
        if {[dict exists $opts value]} {
            set value [dict get $opts value]
            if {[lindex [dict get $Rows $Key] 2] eq {text}} {
                $Table.input delete 0 end
                $Table.input insert 0 $value
                $Table.input icursor end
            } else {
                set choices [dict get [my FieldInfo $Key] choices]
                set index [lsearch -exact $choices $value]
                if {$index < 0} {
                    error "Invalid choice '$value' for property '$Key'"
                }
                $Table.input current $index
                # Selecting the displayed inherited axis explicitly still changes its policy.
                set ExplicitChoice true
            }
        }
        return [dict get [my FieldInfo $Key] draft]
    }
    method SubmitDraft {opts callback} {
        # Apply optional console input through the same path as a deferred commit.
        #  opts - Parsed arguments with an optional value.
        #  callback - Session submission prefix that propagates validation errors.
        my Draft $opts
        my Submit false $callback
    }
    method commit {{selected false}} {
        # Submit changed values only. Keep the field open when validation fails.
        #  selected - True for a deliberate list selection. Compare it with the stored setting.
        #    Return preserves any explicit draft choice, otherwise it compares with the opening value.
        my Submit $selected $Apply
    }
    method Submit {selected callback} {
        # Compare against the stored or displayed value and close only after acceptance.
        #  selected - True for an explicit dropdown choice.
        #  callback - Widget or console submission prefix.
        if {$Key eq {}} {
            return
        }
        set label [my InputValue]
        set value $label
        set previous [my value $Key]
        if {$selected || $ExplicitChoice || ([llength $ChoiceKeys] && ($label ne $previous))} {
            set previous $Initial
            if {[llength $ChoiceKeys]} {
                set index [$Table.input current]
                if {$index < 0} {
                    return
                }
                set value [lindex $ChoiceKeys $index]
            }
        }
        if {$value ne $previous} {
            if {![{*}$callback $Key $value]} {
                return
            }
            set Cells([dict get $Index $Key],1) $label
            dict set Rows $Key [lreplace [dict get $Rows $Key] 1 1 $label]
            my MeasureTable
        }
        my cancel
        focus $Table
    }
    method cancel {} {
        # Removing the embedded window also destroys the temporary ttk editor.
        if {$Key ne {}} {
            set cell [dict get $Index $Key],1
            set ChoiceKeys {}
            set Key {}
            if {[winfo exists $Table]} {
                $Table window delete $cell
            }
        }
    }
}

proc ::spicetracesurfer::gui::SortDataHeading {ns column} {
    # Tk queues heading commands with after 0. The originating panel may already be gone.
    #  ns - Original DataPanel object namespace, independent of a reused widget pathname.
    #  column - Logical column name.
    if {[namespace exists $ns]} {
        namespace inscope $ns my SortHeading $column
    }
}

oo::configurable create ::spicetracesurfer::gui::DataPanel {
    classmethod _ruffClassHook {} {
        # Supply the class overview and property descriptions to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Displays sources, RAW plots and traces in a tree. Model rows retain their object command IDs.
                Synthetic `typeGroup` rows have no model object. The panel reports
                context requests through `<<DataPanelContext>>` and leaves destination selection to the session.  The
                Axis column shows local names for file defaults. For calculated traces and overridden file traces it
                shows the full path of the axis, independent of the legend format.  For example, `input.raw plot0 time`
                and `input.csv time` identify different axes.  A projected axis appears as `calculation {real(ac.raw
                plot0 FREQUENCY)}`.  The column grows to fit calculated paths until manually resized. Missing axes
                leave it blank.

                Use `data columns` to show, hide or reorder metadata and `data column` to configure individual
                columns. The hierarchy is always first. Setting `data column axis -autowidth true` restores automatic
                sizing after a manual resize. Click a heading to toggle the direction of `data sort`.
                Shift-click a heading to restore model order. Sorting preserves item IDs and fold states.

                The filter row uses the same settings as `data filter`. Its `filterEnabled`, `filterEntry`
                and `filterMode` subwidgets control matching. Hidden rows keep their original IDs.

                The toolbar button shows the next action. A plus expands all sources, plots and groups. A minus collapses
                them when any source is open. Plots hidden under closed sources do not affect the action. The tooltip
                follows the icon. Both [expandAll] and [collapseAll] preserve selection.
            }
            propertydescriptions {
                -groupbytype {
                    Group traces under grey italic physical type headings, enabled by default.
                    Changing this option moves existing rows without replacing their trace objects.
                }
                -showheadings {
                    Show the column headings while retaining the tree column.
                }
            }
        }
    }
    property groupbytype -get {
        return $GroupByType
    } -set {
        if {![string is boolean -strict $value]} {
            return -code error {Expected boolean for -groupbytype}
        }
        if {$GroupByType != $value} {
            set GroupByType [expr {!!$value}]
            foreach source [$Subwidgets(treeview) children {}] {
                my refreshDataSource $source
            }
            my PositionEditor
        }
    }
    property showheadings -get {
        return [expr {{headings} in [$Subwidgets(treeview) cget -show]}]
    } -set {
        if {![string is boolean -strict $value]} {
            return -code error {Expected boolean for -showheadings}
        }
        $Subwidgets(treeview) configure -show [expr {$value ? {tree headings} : {tree}}]
        if {[info exists Subwidgets(vscroll)]} {
            my AlignScrollbar
        }
    }
    self method unknown {w args} {
        # Construct the megawidget for a dot-prefixed pathname and delegate other class calls.
        #  w - Requested widget pathname or unrecognised class subcommand.
        #  args - Constructor arguments or arguments forwarded to the next implementation.
        #
        # Returns: The widget pathname on successful construction or the delegated result.
        if {[string match .* $w]} {
            set instance [[self] new $w {*}$args]
            if {$instance eq {}} {
                return
            }
            return $w
        }
        next $w {*}$args
    }
    variable Subwidgets CollapseIcon FoldAction AutoAxisWidth ColumnGesture EditItem EditCommand EditOwner RejectedName\
            CheckingName ActionCommand GroupByType GroupFont
    variable Filter FilterPattern FilterEnabled FilterMode FilterAfter
    variable Sort SortIcon
    initialize {
        variable ColumnsNames
        const ColumnsNames [dict create type Type numtype {Num. type} length Length axis Axis]
    }
    constructor {frameName args} {
        # Build the source tree, its scrollbars and the data panel controls.
        #  frameName - New panel widget pathname.
        #  args - Panel properties and an optional -actioncommand prefix receiving data tree operations.
        classvariable ColumnsNames
        if {[llength $args] % 2} {
            return -code error {Expected option/value pairs}
        }
        set ActionCommand [dict getdef $args -actioncommand {}]
        set args [dict remove $args -actioncommand]
        namespace path [linsert [namespace path] 0 ::spicetracesurfer::gui]
        set Subwidgets(frame) [ttk::frame $frameName]
        ttk::style configure Treeview -indent 12
        set Subwidgets(toolbarFrame) [ttk::frame $frameName.toolbarFr]
        set GroupByType 1
        set GroupFont [font create]
        set CollapseIcon [image create photo]
        set FoldAction {}
        set Subwidgets(collapseButton) [ttk::button $Subwidgets(toolbarFrame).collapse -style Toolbutton\
                                                -image $CollapseIcon -padding {1 2}\
                                                -command [namespace code {my ToggleBranches}]]
        bind $Subwidgets(collapseButton) <<ThemeChanged>> [namespace code {my RefreshCollapseIcon}]
        set Sort {column none direction ascending}
        set SortIcon [image create photo]
        my CreateFilter
        set Subwidgets(treeviewFrame) [ttk::frame $frameName.treeviewFr]
        set Subwidgets(treeview) [ttk::treeview $Subwidgets(treeviewFrame).treeview -columns [dict keys $ColumnsNames]\
                                          -yscrollcommand [namespace code {my TreeScroll}]\
                                          -xscrollcommand [namespace code {my TreeHorizontalScroll}]]
        if {[llength $args]} {
            my configure {*}$args
        }
        my refreshGroupStyle
        $Subwidgets(treeview) column #0 -width 125 -stretch false
        set sortCommand [list ::spicetracesurfer::gui::SortDataHeading [self namespace]]
        dict for {columnId columnLabel} $ColumnsNames {
            $Subwidgets(treeview) heading $columnId -text $columnLabel -command [list {*}$sortCommand $columnId]
            $Subwidgets(treeview) column $columnId -width 100 -stretch false
        }
        $Subwidgets(treeview) heading #0 -text Name -command [list {*}$sortCommand name]
        bind $Subwidgets(treeview) <Shift-ButtonPress-1> [namespace code {
            if {[$Subwidgets(treeview) identify region %x %y] eq {heading}} {
                my SortHeading none
                break
            }
        }]
        set AutoAxisWidth [$Subwidgets(treeview) column axis -width]
        bind $Subwidgets(treeview) <ButtonPress-1> [namespace code {my BeginColumnGesture %x %y}]
        bind $Subwidgets(treeview) <ButtonRelease-1> [namespace code {my EndColumnGesture}]
        set Subwidgets(vscroll) [ttk::scrollbar $Subwidgets(treeviewFrame).vscroll -orient vertical\
                                          -command [list $Subwidgets(treeview) yview]]
        set Subwidgets(hscroll) [ttk::scrollbar $Subwidgets(treeviewFrame).hscroll -orient horizontal\
                                          -command [list $Subwidgets(treeview) xview]]
        pack $Subwidgets(vscroll) -side right -fill y
        pack $Subwidgets(hscroll) -side bottom -fill x
        pack $Subwidgets(treeview) -side left -fill both -expand true
        bind $Subwidgets(treeview) <Configure> [namespace code {my PositionEditor}]
        foreach event {<Map> <<ThemeChanged>>} {
            bind $Subwidgets(treeview) $event [namespace code {my AlignScrollbar}]
        }
        bind $Subwidgets(treeview) <Unmap> [namespace code {
            # Revealing a hidden console briefly detaches the tree during validation.
            if {![info exists CheckingName] || !$CheckingName} {
                my CloseEditor
            }
        }]
        # Deleting the selected source can leave the scrollbar fractions unchanged.
        bind $Subwidgets(treeview) <<ThemeChanged>> +[namespace code {my refreshGroupStyle}]
        bind $Subwidgets(treeview) <<ThemeChanged>> +[namespace code {my RefreshSortIcon}]
        bind $Subwidgets(treeview) <<TreeviewSelect>> [namespace code {my SyncFoldButton}]
        bind $Subwidgets(collapseButton) <Enter> [namespace code {my SyncFoldButton}]
        my SyncFoldButton
        pack $Subwidgets(toolbarFrame) -side top -fill x
        pack $Subwidgets(collapseButton) -side left
        pack $Subwidgets(filterFrame) -side top -fill x -pady {2 4}
        pack $Subwidgets(treeviewFrame) -side top -after $Subwidgets(filterFrame) -fill both -expand yes
        # context menu event on treeview
        bind $Subwidgets(treeview) <ButtonPress-3> [namespace code {my ContextMenu %x %y %X %Y}]
        # Finish construction of the megawidget command.
        rename ::$frameName ::$frameName.fr
        rename [self] ::$frameName
        bind $frameName <Destroy> +[list [self] destroy]
    }
    ### Trace name filtering
    method CreateFilter {} {
        # Keep the editor draft separate from the last valid filter applied to the tree.
        set Filter {enabled false mode glob pattern {}}
        set FilterEnabled false
        set FilterMode glob
        set FilterPattern {}
        set row [ttk::frame $Subwidgets(frame).filter]
        set Subwidgets(filterFrame) $row
        set Subwidgets(filterEnabled) [ttk::checkbutton $row.enabled -onvalue true -offvalue false\
                -variable [my varname FilterEnabled]\
                -command [namespace code {my SubmitFilter}]]
        set Subwidgets(filterEntry) [ttk::entry $row.pattern -width 5 -placeholder {Filter traces}\
                -textvariable [my varname FilterPattern]]
        set Subwidgets(filterMode) [ttk::button $row.mode -style TMenubutton -width 6 -text Glob\
                -command [namespace code {my PostFilterMenu}]]
        set menu [menu $row.mode.menu -tearoff 0]
        foreach mode {glob regexp} {
            $menu add radiobutton -label [string totitle $mode] -value $mode -variable [my varname FilterMode]\
                    -command [namespace code {my SubmitFilter}]
        }
        if {![catch {package require tooltip}]} {
            ::tooltip::tooltip $row.enabled {Enable trace name filtering}
        }
        bind $row.mode <Down> [namespace code {my PostFilterMenu}]
        bind $row.pattern <Return> [namespace code {my SubmitFilter}]
        bind $row.pattern <Escape> [namespace code {my SyncFilter}]
        trace add variable [my varname FilterPattern] write [namespace code {my QueueFilter}]
        pack $row.enabled -side left
        pack $row.mode -side right
        pack $row.pattern -side left -expand true -fill x -padx 2
        set Subwidgets(filterError) [ttk::label $Subwidgets(toolbarFrame).error -text {Invalid regexp}]
    }
    method PostFilterMenu {} {
        # Post the same themed menu for the button and menu post filter.
        set button $Subwidgets(filterMode)
        if {![winfo viewable $button]} {
            return -code error {The data filter is not visible}
        }
        ::spicetracesurfer::gui::PresentMenu $button.menu [winfo rootx $button]\
                [expr {[winfo rooty $button] + [winfo height $button]}]
    }
    method QueueFilter {args} {
        # Coalesce typing and clipboard edits. Programmatic field updates already match Filter.
        #  args - Variable trace arguments.
        if {[info exists FilterAfter]} {
            after cancel $FilterAfter
            unset FilterAfter
        }
        if {$FilterPattern ne [dict get $Filter pattern] || [$Subwidgets(filterEntry) instate invalid]} {
            set FilterAfter [after 150 [namespace code {my SubmitFilter}]]
        }
    }
    method SyncFilter {} {
        # Reflect a command or discard an incomplete edit without submitting another change.
        if {[info exists FilterAfter]} {
            after cancel $FilterAfter
            unset FilterAfter
        }
        set FilterEnabled [dict get $Filter enabled]
        set FilterMode [dict get $Filter mode]
        if {$FilterPattern ne [dict get $Filter pattern]} {
            set FilterPattern [dict get $Filter pattern]
        }
        $Subwidgets(filterMode) configure -text [string totitle $FilterMode]
        $Subwidgets(filterEntry) state !invalid
        pack forget $Subwidgets(filterError)
    }
    method SubmitFilter {} {
        # Keep incomplete regular expressions editable without changing the applied filter or recorder.
        if {[info exists FilterAfter]} {
            after cancel $FilterAfter
            unset FilterAfter
        }
        set enabled [expr {$FilterEnabled ? {true} : {false}}]
        if {$enabled && $FilterMode eq {regexp} && [catch {regexp -nocase -- $FilterPattern {}}]} {
            $Subwidgets(filterMode) configure -text Regexp
            $Subwidgets(filterEntry) state invalid
            pack $Subwidgets(filterError) -side right -padx 4
            return
        }
        set options [dict create enabled $enabled mode $FilterMode pattern $FilterPattern]
        if {$options eq $Filter} {
            my SyncFilter
        } elseif {$ActionCommand eq {}} {
            my FilterSettings $options
        } else {
            uplevel #0 [list {*}$ActionCommand filter -enabled $enabled -mode $FilterMode -pattern $FilterPattern]
        }
    }
    method FilterSettings {{options {}}} {
        # Read or update the shared filter, validating before changing either the controls or the rows.
        #  options - Parsed enabled, mode and pattern fields.
        if {![dict size $options]} {
            return $Filter
        }
        set next [dict merge $Filter $options]
        dict set next enabled [expr {[dict get $next enabled] ? {true} : {false}}]
        if {[dict get $next enabled] && [dict get $next mode] eq {regexp}} {
            regexp -nocase -- [dict get $next pattern] {}
        }
        set changed [expr {$next ne $Filter && ([dict get $next enabled] || [dict get $Filter enabled])}]
        set Filter $next
        my SyncFilter
        if {$changed} {
            foreach source [$Subwidgets(treeview) children {}] {
                my FilterRows $source
            }
            my PositionEditor
        }
        return
    }
    method FilterRows {parent} {
        # Apply the filter below one source, RAW plot or group without touching model ownership.
        #  parent - Existing branch item.
        #
        # Returns: True if the branch has a match or filtering is inactive.
        set tree $Subwidgets(treeview)
        set pattern [dict get $Filter pattern]
        set active [expr {[dict get $Filter enabled] && $pattern ne {}}]
        set glob [expr {[dict get $Filter mode] eq {glob}}]
        set any [expr {!$active}]
        set hide {}
        set show {}
        foreach row [$tree children $parent] {
            if {![$tree tag has trace $row]} {
                set match [my FilterRows $row]
            } elseif {!$active} {
                set match true
            } elseif {$glob} {
                set match [string match -nocase $pattern [$row configure -name]]
            } else {
                set match [regexp -nocase -- $pattern [$row configure -name]]
            }
            if {$match} {
                set any true
                lappend show $row
            } else {
                lappend hide $row
            }
        }
        if {[llength $hide]} {
            $tree hide $hide
        }
        if {[llength $show]} {
            $tree unhide $show
        }
        return $any
    }
    method editName {item command} {
        # Edit a source or trace name in the first column of the tree.
        #  item - Live object used as the row ID.
        #  command - Command prefix accepting the new name. Raise an error to reject it.
        my CloseEditor
        set tree $Subwidgets(treeview)
        if {![$tree exists $item] || [$tree tag has typeGroup $item]} {
            return
        }
        $tree see $item
        $tree xview moveto 0
        set entry [ttk::entry $tree.rename]
        set EditItem $item
        set EditCommand $command
        set CheckingName 0
        set EditOwner [winfo toplevel $tree]
        $entry insert 0 [$item configure -name]
        $entry selection range 0 end
        $entry icursor end
        my PositionEditor
        if {![winfo exists $entry]} {
            return
        }
        foreach key {Return KP_Enter} {
            bind $entry <$key> [namespace code {
                my SubmitName true
                break
            }]
        }
        bind $entry <Escape> [namespace code {
            my CloseEditor
            break
        }]
        bind $entry <FocusOut> [namespace code {
            if {[focus -displayof %W] ne {%W}} {
                my SubmitName false
            }
        }]
        # A click on a frame can leave keyboard focus in the entry.
        bind $EditOwner <ButtonPress-1> +[namespace code {my OutsideClick %W}]
        focus $entry
    }
    method OutsideClick {widget} {
        # Finish the edit when a click lands outside the entry.
        #  widget - Recipient of the mouse press.
        if {$widget ne "$Subwidgets(treeview).rename"} {
            my SubmitName false
        }
    }
    method PositionEditor {} {
        # Follow the row during scrolling and dismiss the editor if the row disappears.
        if {![info exists EditItem]} {
            return
        }
        set tree $Subwidgets(treeview)
        if {![$tree exists $EditItem]} {
            my CloseEditor
            return
        }
        set box [$tree bbox $EditItem #0]
        if {$box eq {}} {
            my CloseEditor
            return
        }
        lassign $box x y width height
        place $tree.rename -x $x -y $y -width $width -height $height
    }
    method NameDraft {} {
        # Return the live tree item and its entry text, or empty after dismissal or removal.
        set tree $Subwidgets(treeview)
        if {![info exists EditItem] || ![winfo exists $tree.rename] ||\
                    ![$tree exists $EditItem] || ![info object isa object $EditItem]} {
            return {}
        }
        return [list $EditItem [$tree.rename get]]
    }
    method SetNameDraft {name} {
        # Replace the active tree entry without submitting it or moving focus.
        #  name - Literal replacement text, including empty.
        # Returns: Current entry text.
        set entry $Subwidgets(treeview).rename
        $entry delete 0 end
        $entry insert 0 $name
        $entry icursor end
        return [$entry get]
    }
    method SubmitName {keep {report true}} {
        # Apply a changed draft through the host callback and report validation errors to TkCon.
        #  keep - True for Enter, false when leaving the editor.
        #  report - Print GUI errors or propagate command errors to the caller.
        if {![info exists EditItem] || $CheckingName} {
            return
        }
        set tree $Subwidgets(treeview)
        set entry $tree.rename
        set name [$entry get]
        if {![$tree exists $EditItem] || ![info object isa object $EditItem] ||\
                    ($name eq [$EditItem configure -name]) ||\
                    (!$keep && [info exists RejectedName] && ($name eq $RejectedName))} {
            my CloseEditor
            return
        }
        set CheckingName 1
        try {
            {*}$EditCommand $name
        } on error {message options} {
            if {!$report} {
                set RejectedName $name
                return -options $options $message
            }
            puts stderr "Name not accepted: $message"
            if {$keep && [winfo exists $entry]} {
                set RejectedName $name
                focus $entry
                return
            }
        } finally {
            set CheckingName 0
        }
        my CloseEditor
    }
    method CloseEditor {} {
        # Drop the draft and remove only this panel's temporary outside-click binding.
        if {![info exists EditItem]} {
            return
        }
        unset EditItem EditCommand
        unset -nocomplain RejectedName
        if {[winfo exists $EditOwner]} {
            set script [namespace code {my OutsideClick %W}]
            set lines [split [bind $EditOwner <ButtonPress-1>] \n]
            bind $EditOwner <ButtonPress-1> [join [lsearch -all -inline -not -exact $lines $script] \n]
        }
        set tree $Subwidgets(treeview)
        if {[winfo exists $tree.rename]} {
            if {[focus -displayof $tree] eq "$tree.rename"} {
                focus $tree
            }
            destroy $tree.rename
        }
    }
    method collapseAll {} {
        # Close all branches, including plots below already closed sources.
        my SetBranches false
    }
    method expandAll {} {
        # Open all sources, RAW plots and type groups without changing selection or loading vectors.
        my SetBranches true
    }
    method SetBranches {open} {
        # Apply the requested state to branch rows only.
        #  open - Boolean expansion state.
        set tree $Subwidgets(treeview)
        foreach tag {source rawplot typeGroup} {
            foreach item [$tree tag has $tag] {
                $tree item $item -open $open
            }
        }
        my SyncFoldButton
    }
    method ToggleBranches {} {
        # Read live expansion state even when a script has just modified the tree before redraw.
        set action [my NextFoldAction]
        if {$ActionCommand eq {}} {
            return [my $action]
        }
        set operation [expr {$action eq {expandAll} ? {expand} : {collapse}}]
        return [uplevel #0 [list {*}$ActionCommand $operation]]
    }
    method NextFoldAction {} {
        # Return the current toolbar action for a standalone panel or its host session.
        my SyncFoldButton
        return $FoldAction
    }
    method TreeHorizontalScroll {first last} {
        # Follow horizontal movement of the name column.
        #  first - First visible fraction.
        #  last - Last visible fraction.
        $Subwidgets(hscroll) set $first $last
        my PositionEditor
    }
    method AlignScrollbar {} {
        # Start the scrollbar below the fixed heading and the tree field's top border.
        set tree $Subwidgets(treeview)
        set offset 0
        if {{headings} in [$tree cget -show]} {
            set offset [expr {[$tree cget -headingheight] + 1}]
        }
        pack configure $Subwidgets(vscroll) -pady [list $offset 0]
    }
    method TreeScroll {first last} {
        # Synchronise the toolbar when the visible row range changes, including programmatic opens.
        #  first - First visible fraction reported by the tree.
        #  last - Last visible fraction reported by the tree.
        $Subwidgets(vscroll) set $first $last
        my PositionEditor
        my SyncFoldButton
    }
    method SyncFoldButton {} {
        # Offer collapse when any source is open. Only inspect top-level rows, never individual traces.
        set tree $Subwidgets(treeview)
        set button $Subwidgets(collapseButton)
        set sources [$tree children {}]
        set action expandAll
        foreach source $sources {
            if {[$tree item $source -open]} {
                set action collapseAll
                break
            }
        }
        $button state [expr {[llength $sources] ? {!disabled} : {disabled}}]
        if {$action eq $FoldAction} {
            return
        }
        set FoldAction $action
        set label [expr {$action eq {expandAll} ? {Expand all} : {Collapse all}}]
        $button configure -text $label
        if {![catch {package require tooltip}]} {
            ::tooltip::tooltip $button $label
        }
        my RefreshCollapseIcon
    }
    method RefreshCollapseIcon {} {
        # Render the next action in the current theme's foreground colour.
        set color [ttk::style lookup Toolbutton -foreground {} [ttk::style lookup TLabel -foreground]]
        $CollapseIcon configure -format svg -data [Icons svg $FoldAction $color]
    }
    method ContextMenu {x y X Y} {
        # Identify the row under the pointer and report its item ID, tags and screen coordinates.
        #  x - Horizontal coordinate relative to the event widget.
        #  y - Vertical coordinate relative to the event widget.
        #  X - Horizontal screen coordinate.
        #  Y - Vertical screen coordinate.
        set tree $Subwidgets(treeview)
        set item [$tree identify item $x $y]
        if {$item eq {}} {
            return
        }
        set tags [my GetItemTags $item]
        event generate $Subwidgets(frame) <<DataPanelContext>> -data [dict create item $item tags $tags X $X Y $Y]
    }
    method GetItemTags {item} {
        # Collect the recognised model tags for a tree item.
        #  item - Treeview item ID.
        #
        # Returns: Model tags or `typeGroup` for a synthetic heading.
        set tags [list]
        foreach tag {object source rawplot trace typeGroup} {
            if {[$Subwidgets(treeview) tag has $tag $item]} {
                lappend tags $tag
            }
        }
        return $tags
    }
    method addDataSource {source} {
        # Insert the source and its traces, using intermediate raw plot rows when present.
        #  source - Data source object command.
        set sourceName [$source configure -name]
        $Subwidgets(treeview) insert {} end -id $source -text $sourceName -tags {object source}
        $Subwidgets(treeview) set $source type [$source configure -type]
        my refreshDataSource $source
    }
    method refreshDataSource {source} {
        # Reconcile one source branch without recreating surviving rows or changing their open state.
        #  source - Registered file or calculation source.
        set tree $Subwidgets(treeview)
        set plots [$source getRawPlots]
        if {[dict size $plots]} {
            dict for {name plot} $plots {
                if {![$tree exists $plot]} {
                    $tree insert $source end -id $plot -text $name -tags {object rawplot}
                }
                my OrderTraces $plot true
            }
            my ReconcileRows $source [dict values $plots]
        } else {
            my OrderTraces $source true
        }
        my PositionEditor
        if {[dict get $Filter enabled] && [dict get $Filter pattern] ne {}} {
            my FilterRows $source
        }
        my SyncFoldButton
    }
    method ReconcileRows {parent rows} {
        # Remove obsolete children and apply the requested sibling order after surviving rows have moved.
        #  parent - Source, RAW plot or type group.
        #  rows - Ordered list of direct child IDs.
        set tree $Subwidgets(treeview)
        set previous [$tree children $parent]
        if {$previous eq $rows} {
            return
        }
        set keep {}
        foreach row $rows {
            dict set keep $row 1
        }
        set removed {}
        foreach row $previous {
            if {![dict exists $keep $row]} {
                lappend removed $row
            }
        }
        if {[llength $removed]} {
            $tree delete $removed
            my PositionEditor
        }
        $tree children $parent $rows
    }
    method refreshGroupStyle {} {
        # Keep group headings legible after theme or application font changes.
        set tree $Subwidgets(treeview)
        set base [ttk::style lookup Treeview -font {} TkDefaultFont]
        font configure $GroupFont {*}[font actual $base] -slant italic
        lassign [winfo rgb $tree [ttk::style lookup Treeview -background {} white]] r g b
        set colour [expr {$r + $g + $b < 3 * 32768 ? {#adadad} : {#666666}}]
        $tree tag configure typeGroup -font $GroupFont -foreground $colour
    }
    method GroupId {owner type} {
        # Use list quoting so arbitrary type labels cannot collide with other owners or object IDs.
        #  owner - Source or RAW plot object.
        #  type - Displayed physical type.
        return [list typeGroup $owner $type]
    }
    method TraceParent {owner trace} {
        # Create a presentation row on first use, scoped to the owner and literal physical type.
        #  owner - RAW plot, CSV source or calculation source.
        #  trace - Trace object whose metadata supplies the group name.
        if {!$GroupByType} {
            return $owner
        }
        set tree $Subwidgets(treeview)
        set type [$trace configure -type]
        if {$type eq {}} {
            set type unknown
        }
        set group [my GroupId $owner $type]
        if {![$tree exists $group]} {
            $tree insert $owner end -id $group -text $type -tags typeGroup -open true
        }
        return $group
    }
    ### Trace sorting
    method SortHeading {column} {
        # Toggle a logical column, or restore model order for a Shift-click.
        #  column - Logical column name or none.
        set direction ascending
        if {$column ne {none} && $column eq [dict get $Sort column] && [dict get $Sort direction] eq {ascending}} {
            set direction descending
        }
        if {$ActionCommand ne {}} {
            uplevel #0 [list {*}$ActionCommand sort -column $column -direction $direction]
        } else {
            my SortSettings [dict create column $column direction $direction]
        }
    }
    method SortSettings {{options {}}} {
        # Read or apply the session's ordering without changing trace ownership or visibility.
        #  options - Validated column and/or direction.
        if {![dict size $options]} {
            return $Sort
        }
        set next [dict merge $Sort $options]
        if {[dict get $next column] eq {none}} {
            dict set next direction ascending
        } elseif {![dict exists $options direction] && [dict get $next column] ne [dict get $Sort column]} {
            dict set next direction ascending
        }
        if {$next eq $Sort} {
            return
        }
        set tree $Subwidgets(treeview)
        set previous [dict get $Sort column]
        if {$previous ne {none}} {
            $tree heading [expr {$previous eq {name} ? {#0} : $previous}] -image {}
        }
        set Sort $next
        my RefreshSortIcon
        foreach source [$tree children {}] {
            set plots [$source getRawPlots]
            if {[dict size $plots]} {
                dict for {name plot} $plots {
                    my OrderTraces $plot
                }
            } else {
                my OrderTraces $source
            }
        }
        my PositionEditor
    }
    method RefreshSortIcon {} {
        # Leave heading text unchanged for clipboard export and column measurement.
        set column [dict get $Sort column]
        if {$column eq {none}} {
            return
        }
        set color [ttk::style lookup Treeview.Heading -foreground {} [ttk::style lookup TLabel -foreground]]
        lassign [winfo rgb $Subwidgets(treeview) $color] r g b
        set fill [format "#%02x%02x%02x" [expr {$r >> 8}] [expr {$g >> 8}] [expr {$b >> 8}]]
        set path [expr {[dict get $Sort direction] eq {ascending} ? {M1 8 L6 2 L11 8 Z} : {M1 2 L6 8 L11 2 Z}}]
        $SortIcon configure -format svg -data [format {<svg width="12" height="10"><path fill="%s" d="%s"/></svg>} $fill $path]
        $Subwidgets(treeview) heading [expr {$column eq {name} ? {#0} : $column}] -image $SortIcon
    }
    method OrderTraces {owner {refresh false}} {
        # Rebuild sibling lists in model order so equal keys never depend on a previous sort.
        #  owner - Data source or RAW plot owning the trace rows.
        #  refresh - Also reconcile changed metadata and group membership.
        set tree $Subwidgets(treeview)
        set children [dict create $owner {}]
        dict for {name trace} [$owner getTraces] {
            if {$refresh} {
                set parent [my TraceParent $owner $trace]
                if {![$tree exists $trace]} {
                    $tree insert $parent end -id $trace -tags {object trace}
                } elseif {[$tree parent $trace] ne $parent} {
                    $tree move $trace $parent end
                }
                my SetTraceValues $trace
            } else {
                set parent [$tree parent $trace]
            }
            if {![dict exists $children $parent]} {
                dict lappend children $owner $parent
            }
            dict lappend children $parent $trace
        }
        set column [dict get $Sort column]
        set order [expr {[dict get $Sort direction] eq {ascending} ? {-increasing} : {-decreasing}}]
        dict for {parent rows} $children {
            # In grouped mode Type orders headings. Other columns order leaves within each group.
            set groups [expr {$GroupByType && $parent eq $owner}]
            if {$column ne {none} && (!$GroupByType || $groups == ($column eq {type})) && [llength $rows] > 1} {
                set keys [lmap row $rows {
                    if {$groups} {
                        $tree item $row -text
                    } elseif {$column eq {name}} {
                        $row configure -name
                    } else {
                        $tree set $row $column
                    }
                }]
                set mode [expr {$column eq {length} ? {-integer} : {-dictionary}}]
                set rows [lmap index [lsort $order $mode -indices $keys] {lindex $rows $index}]
            }
            my ReconcileRows $parent $rows
        }
    }
    method removeDataSource {source} {
        # Remove the source row, its descendants and its tooltip. The session owns the data.
        #  source - DataSource object used as the root row ID.
        set tree $Subwidgets(treeview)
        ::tooltip::tooltip clear $tree,$source
        $tree delete [list $source]
        my PositionEditor
        my SyncFoldButton
    }
    method addTrace {trace} {
        # Insert a trace beneath its owner and display its metadata and optional axis name.
        #  trace - Trace object command.
        set owner [$trace getOwner]
        $Subwidgets(treeview) insert [my TraceParent $owner $trace] end -id $trace -tags {object trace}
        my SetTraceValues $trace
        if {[dict get $Sort column] ne {none}} {
            my OrderTraces $owner
            my PositionEditor
        }
        if {[dict get $Filter enabled] && [dict get $Filter pattern] ne {}} {
            set tree $Subwidgets(treeview)
            set parent [$tree parent $owner]
            my FilterRows [expr {$parent eq {} ? $owner : $parent}]
        }
    }
    method SetTraceValues {trace} {
        # Refresh a trace row after insertion or reload.
        #  trace - Trace object used as the row ID.
        set tree $Subwidgets(treeview)
        $tree set $trace type [$trace configure -type] numtype [$trace configure -numtype]\
                length [$trace configure -length]
        set label [$trace configure -name]
        if {[$trace configure -stale]} {
            set label "\[stale\] $label"
        }
        $tree item $trace -text $label
        my SetAxisValue $trace
    }
    method refreshAxisOverrides {} {
        # Refresh cross-source paths and defaults after a rename, reload or removal.
        set owners {}
        foreach trace [$Subwidgets(treeview) tag has axisOverride] {
            my SetAxisValue $trace
            dict set owners [$trace getOwner] 1
        }
        if {[dict get $Sort column] eq {axis}} {
            foreach owner [dict keys $owners] {
                my OrderTraces $owner
            }
            my PositionEditor
        }
    }
    method refreshAxis {trace} {
        # Refresh one axis and maintain the current order after an override.
        #  trace - Edited trace.
        my SetAxisValue $trace
        if {[dict get $Sort column] eq {axis}} {
            my OrderTraces [$trace getOwner]
            my PositionEditor
        }
    }
    method SetAxisValue {trace} {
        # Update the Axis column and index rows with an active override.
        #  trace - Trace object used as the tree row ID.
        set tree $Subwidgets(treeview)
        set override [$trace configure -axisoverride]
        if {$override ne {}} {
            $tree tag add axisOverride [list $trace]
        } elseif {[$tree tag has axisOverride $trace]} {
            $tree tag remove axisOverride [list $trace]
        }
        set axis [$trace configure -axis]
        if {$axis eq {}} {
            set label {}
        } elseif {($override ne {}) || ([[$trace configure -source] configure -type] eq {calculation})} {
            set label [$axis path]
            set operation [$trace configure -axisrepresentation]
            if {($operation ne {}) && !(($operation eq {real}) && [$axis complexFrequency])} {
                set label "${operation}($label)"
            }
            my FitAxisColumn $label
        } else {
            set label [$axis configure -name]
        }
        $tree set $trace axis $label
    }
    method DisplayColumns {{options {}}} {
        # Read or replace the visible columns. The hierarchy always comes first.
        #  options - Optional dictionary with the requested order of logical names.
        #
        # Returns: The current order including the name column.
        classvariable ColumnsNames
        set tree $Subwidgets(treeview)
        if {[dict exists $options order]} {
            set order [dict get $options order]
            if {([lindex $order 0] ne {name}) || ([llength $order] != [llength [lsort -unique $order]])} {
                return -code error {Expected unique columns starting with name}
            }
            set visible [lrange $order 1 end]
            foreach column $visible {
                if {![dict exists $ColumnsNames $column]} {
                    return -code error "Unknown data column '$column'"
                }
            }
            $tree configure -displaycolumns $visible
            my PositionEditor
        }
        set visible [$tree cget -displaycolumns]
        if {[lindex $visible 0] eq {#all}} {
            set visible [dict keys $ColumnsNames]
        }
        return [linsert $visible 0 name]
    }
    method ColumnSettings {column {options {}}} {
        # Read live Tk values or apply validated settings in one column update.
        #  column - Logical column name independent of display position.
        #  options - Parsed settings dictionary without leading dashes.
        #
        # Returns: Current settings on a read.
        classvariable ColumnsNames
        set tree $Subwidgets(treeview)
        if {$column eq {name}} {
            set id #0
        } elseif {[dict exists $ColumnsNames $column]} {
            set id $column
        } else {
            return -code error "Unknown data column '$column'"
        }
        set width [$tree column $id -width]
        set minimum [$tree column $id -minwidth]
        set settings [dict create width $width minwidth $minimum anchor [$tree column $id -anchor]]
        if {$column eq {axis}} {
            dict set settings autowidth [expr {$width == $AutoAxisWidth}]
        } elseif {[dict exists $options autowidth]} {
            return -code error {-autowidth is available only for axis}
        }
        if {![dict size $options]} {
            return $settings
        }
        set minimum [dict getdef $options minwidth $minimum]
        set width [dict getdef $options width [expr {max($minimum, $width)}]]
        if {($minimum < 1) || ($width < $minimum) || ($width > 32767)} {
            return -code error {Expected 1 <= minwidth <= width <= 32767 pixels}
        }
        set auto [dict getdef $options autowidth false]
        if {$auto && [dict exists $options width]} {
            return -code error {Cannot set a fixed width with -autowidth true}
        }
        if {$auto} {
            set width [expr {max(100, $minimum)}]
            set font [ttk::style lookup Treeview -font {} TkDefaultFont]
            foreach row [$tree tag has trace] {
                set width [expr {max($width, [font measure $font [$tree set $row axis]] + 16)}]
            }
        }
        set anchor [dict getdef $options anchor [dict get $settings anchor]]
        $tree column $id -width $width -minwidth $minimum -anchor $anchor
        if {$column eq {axis}} {
            if {[dict getdef $options autowidth [dict get $settings autowidth]] && ![dict exists $options width]} {
                set AutoAxisWidth $width
            } else {
                set AutoAxisWidth {}
            }
        }
        my PositionEditor
    }
    method BeginColumnGesture {x y} {
        # Remember the pre-drag value before the Treeview class binding runs.
        #  x - Horizontal coordinate inside the tree.
        #  y - Vertical coordinate inside the tree.
        unset -nocomplain ColumnGesture
        set tree $Subwidgets(treeview)
        switch -- [$tree identify region $x $y] {
            heading {
                set ColumnGesture [list columns [my DisplayColumns]]
            }
            separator {
                set id [$tree column [$tree identify column $x $y] -id]
                set ColumnGesture [list column [$tree column $id -width] $id]
            }
        }
    }
    method EndColumnGesture {} {
        # Send only final changes through the same command path as a console edit.
        if {![info exists ColumnGesture]} {
            return
        }
        lassign $ColumnGesture operation before id
        unset ColumnGesture
        if {$operation eq {columns}} {
            set after [my DisplayColumns]
            set args [list $after]
        } else {
            set after [$Subwidgets(treeview) column $id -width]
            if {$id eq {#0}} {
                set id name
            }
            set args [list $id -width $after]
        }
        if {$after eq $before} {
            return
        }
        if {$ActionCommand ne {}} {
            uplevel #0 [list {*}$ActionCommand $operation {*}$args]
        } elseif {$operation eq {column}} {
            my ColumnSettings $id [dict create width $after]
        }
    }
    method FitAxisColumn {label} {
        # Grow the Axis column for a full path until the user chooses a width.
        #  label - Full display path of the associated axis.
        set tree $Subwidgets(treeview)
        if {[$tree column axis -width] != $AutoAxisWidth} {
            return
        }
        set font [ttk::style lookup Treeview -font {} TkDefaultFont]
        set width [expr {[font measure $font $label] + 16}]
        if {$width > $AutoAxisWidth} {
            $tree column axis -width $width
            set AutoAxisWidth $width
        }
    }
    method subwidget {name} {
        # Look up a named child of the panel.
        #  name - Subwidget key such as `treeview`.
        #
        # Returns: The Tk pathname. An unknown name raises an error.
        if {[info exists Subwidgets($name)]} {
            return $Subwidgets($name)   
        } else {
            return -code error "Widget with name '$name' does not exist in a list of availible subwidgets"
        }
    }
    method treeview {args} {
        # Forward a subcommand to the underlying treeview.
        #  args - Treeview subcommand and its arguments.
        #
        # Returns: The result of the treeview command.
        tailcall $Subwidgets(treeview) {*}$args
    }
    method getTrace {item} {
        # Resolve an item tagged as a trace.
        #  item - Treeview item ID.
        #
        # Returns: The trace object command or an empty string for another row type.
        if {[$Subwidgets(treeview) tag has trace $item]} {
            return $item
        } else {
            return
        }
    }
    destructor {
        # Release the editor, toolbar image and any frame created during construction.
        if {[info exists FilterAfter]} {
            after cancel $FilterAfter
        }
        my CloseEditor
        if {[info exists GroupFont]} {
            font delete $GroupFont
        }
        if {[info exists SortIcon]} {
            image delete $SortIcon
        }
        if {[info exists CollapseIcon]} {
            image delete $CollapseIcon
        }
        if {[info exists Subwidgets(frame)] && [winfo exists $Subwidgets(frame)]} {
            bind $Subwidgets(frame) <Destroy> {}
            destroy $Subwidgets(frame)
        }
    }
}


oo::configurable create ::spicetracesurfer::gui::PlotPreferences {
    classmethod _ruffClassHook {} {
        # Describe the options shared by panel defaults and individual windows.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                TclOO mixin for the shared plot properties, their defaults and validation.  Each host calls `my
                InitializeGraphPreferences` in its constructor and implements `SetGraphPreference` to handle
                writes. [PlotsPanel] propagates changed defaults to following windows. [PlotWindow] applies local
                changes to a single graph and stops following the panel. Each object has its own values.
            }
            propertydescriptions {
                -renderer {
                    Screen renderer for all plot types. The default restores the renderer and antialiasing
                    selected at graph creation. Use native or a supported Cairo preset for an explicit choice.
                }
                -showplottitles {
                    Display the pane title inside each following graph.
                }
                -showplotlegend {
                    Control the visibility of shared and local legends.
                }
                -smithgrid {
                    Smith grid family, impedance, admittance or both.
                }
                -cdataformat {
                    Smith complex input quantity, gamma, impedance or admittance.
                }
                -z0 {
                    Smith reference impedance in ohms. Must be positive and finite.
                }
                -angleunits {
                    Default units for polar angle input and closest results. Choose radians or degrees.
                }
                -datacoordinates {
                    Default interpretation of real pairs on Polar plots, cartesian or polar.
                }
                -tracelabelformat {
                    Choose `short`, `plot` or `full` for new traces and existing following graphs.
                }
                -trackresize {
                    Enable native separator dragging on Cartesian graphs. Defaults to true.
                }
                -trackscroll {
                    Scroll fixed-height tracks instead of fitting them by weight. Defaults to false.
                }
                -legendposition {
                    Global legend margin or inside anchor for polar and Smith charts.
                }
                -legendrows {
                    Rows in the top or bottom margin. Zero requests automatic layout.
                }
                -tracklegendposition {
                    Default anchor inside each Cartesian track. Initially ne (top right).
                }
                -tracklegendmode {
                    Choose `global`, `perTrack` or `both` for track legends.
                }
                -plotgrid {
                    Use `default`, `on` or `off` for graph grid visibility.
                }
            }
        }
    }
    variable GraphPreferences
    self method legendAnchors {} {
        # Map Tk anchors to the labels shared by chart and track legend menus.
        return {nw {Top left} n Top ne {Top right} w Left center Center e Right sw {Bottom left} s Bottom\
                        se {Bottom right}}
    }
    self method legendPositions {type} {
        # Return the four outside margins plus the supported inside anchors.
        #  type - Application plot type.
        if {$type eq {graph}} {
            return {left right top bottom}
        }
        return [list left right top bottom {*}[dict keys [my legendAnchors]]]
    }
    self method defaultRenderer {} {
        # Prefer fast Cairo drawing when available. Keep native-only builds on RBC defaults.
        if {{cairo-fast} in [my renderers]} {
            return cairo-fast
        }
        return default
    }
    self method renderers {{graph {}}} {
        # List supported screen presets for the current interpreter.
        #  graph - Optional RBC graph supplying the build default at construction.
        #
        # RBC defaults to Cairo exactly when compiled with it. Use the option descriptor's
        # default, independent of the active renderer and any Tk option database entries.
        # Before any widget exists the headless schema accepts the complete vocabulary.
        my variable CairoAvailable
        if {$graph ne {}} {
            set CairoAvailable [expr {[lindex [$graph configure -renderer] 3] eq {cairo}}]
        }
        set choices {default native}
        if {![info exists CairoAvailable] || $CairoAvailable} {
            lappend choices cairo-default cairo-none cairo-gray cairo-fast cairo-good cairo-best
        }
        return $choices
    }
    method InitializeGraphPreferences {} {
        # Initialise the shared preferences before a panel or window applies its options.
        set GraphPreferences [dict create -showplottitles 0 -showplotlegend 1 -trackresize 1 -trackscroll 0\
                                      -tracklegendmode global -tracklegendposition ne\
                                      -legendposition right -legendrows 0 -renderer default\
                                      -plotgrid default -tracelabelformat full -datacoordinates cartesian\
                                      -angleunits radians -smithgrid impedance -cdataformat gamma -z0 50.0]
    }
    property showplottitles -get {
        return [dict get $GraphPreferences -showplottitles]
    } -set {
        my SetGraphPreference -showplottitles $value
    }
    property showplotlegend -get {
        return [dict get $GraphPreferences -showplotlegend]
    } -set {
        my SetGraphPreference -showplotlegend $value
    }
    property smithgrid -get {
        return [dict get $GraphPreferences -smithgrid]
    } -set {
        my SetGraphPreference -smithgrid $value
    }
    property cdataformat -get {
        return [dict get $GraphPreferences -cdataformat]
    } -set {
        my SetGraphPreference -cdataformat $value
    }
    property z0 -get {
        return [dict get $GraphPreferences -z0]
    } -set {
        my SetGraphPreference -z0 $value
    }
    property angleunits -get {
        return [dict get $GraphPreferences -angleunits]
    } -set {
        my SetGraphPreference -angleunits $value
    }
    property datacoordinates -get {
        return [dict get $GraphPreferences -datacoordinates]
    } -set {
        my SetGraphPreference -datacoordinates $value
    }
    property tracelabelformat -get {
        return [dict get $GraphPreferences -tracelabelformat]
    } -set {
        my SetGraphPreference -tracelabelformat $value
    }
    property trackresize -get {
        return [dict get $GraphPreferences -trackresize]
    } -set {
        my SetGraphPreference -trackresize $value
    }
    property trackscroll -get {
        return [dict get $GraphPreferences -trackscroll]
    } -set {
        my SetGraphPreference -trackscroll $value
    }
    property legendposition -get {
        return [dict get $GraphPreferences -legendposition]
    } -set {
        my SetGraphPreference -legendposition $value
    }
    property legendrows -get {
        return [dict get $GraphPreferences -legendrows]
    } -set {
        my SetGraphPreference -legendrows $value
    }
    property tracklegendposition -get {
        return [dict get $GraphPreferences -tracklegendposition]
    } -set {
        my SetGraphPreference -tracklegendposition $value
    }
    property tracklegendmode -get {
        return [dict get $GraphPreferences -tracklegendmode]
    } -set {
        my SetGraphPreference -tracklegendmode $value
    }
    property renderer -get {
        return [dict get $GraphPreferences -renderer]
    } -set {
        my SetGraphPreference -renderer $value
    }
    property plotgrid -get {
        return [dict get $GraphPreferences -plotgrid]
    } -set {
        my SetGraphPreference -plotgrid $value
    }
    method ValidatePreference {key value} {
        # Check a graph option before changing any widget state.
        #  key - Property name with leading dash.
        #  value - Proposed value.
        #
        # Returns: The validated value with booleans normalised to zero or one.
        switch -- $key {
            -renderer {
                if {$value ni [::spicetracesurfer::gui::PlotPreferences renderers]} {
                    return -code error "Unknown or unavailable plot renderer '$value'"
                }
            }
            -plotgrid {
                if {$value ni {default on off}} {
                    return -code error {Expected default, on or off for -plotgrid}
                }
            }
            -smithgrid {
                if {$value ni {impedance admittance both}} {
                    return -code error {Expected impedance, admittance or both for -smithgrid}
                }
            }
            -cdataformat {
                if {$value ni {gamma impedance admittance}} {
                    return -code error {Expected gamma, impedance or admittance for -cdataformat}
                }
            }
            -z0 {
                if {![string is double -strict $value] || !($value > 0 && $value < Inf)} {
                    return -code error {Expected a positive finite reference impedance in ohms}
                }
                set value [expr {double($value)}]
            }
            -smithangleunits -
            -angleunits {
                if {$value ni {radians degrees}} {
                    return -code error "Expected radians or degrees for $key"
                }
            }
            -smithdatacoordinates -
            -datacoordinates {
                if {$value ni {cartesian polar}} {
                    return -code error "Expected cartesian or polar for $key"
                }
            }
            -tracelabelformat {
                if {$value ni {short plot full}} {
                    return -code error {Expected short, plot or full for -tracelabelformat}
                }
            }
            -legendposition -
            -polarlegendposition -
            -smithlegendposition {
                set type polar
                if {$key eq {-legendposition}} {
                    set type [my LegendType]
                }
                if {$value ni [::spicetracesurfer::gui::PlotPreferences legendPositions $type]} {
                    return -code error "Invalid legend position '$value' for $type"
                }
            }
            -legendrows -
            -polarlegendrows -
            -smithlegendrows {
                if {![string is integer -strict $value] || ($value < 0) || ($value > 10000)} {
                    return -code error "Expected a row count from 0 to 10000 for $key"
                }
                return [expr {int($value)}]
            }
            -tracklegendposition {
                if {![dict exists [::spicetracesurfer::gui::PlotPreferences legendAnchors] $value]} {
                    return -code error "Invalid track legend position '$value'"
                }
            }
            -tracklegendmode {
                if {$value ni {global perTrack both}} {
                    return -code error {Expected global, perTrack or both for -tracklegendmode}
                }
            }
            -showplottitles -
            -showplotlegend -
            -trackresize -
            -trackscroll -
            -inheritpreferences {
                if {![string is boolean -strict $value]} {
                    return -code error "Expected boolean for $key"
                }
                return [expr {!!$value}]
            }
            default {
                return -code error "Unknown graph preference '$key'"
            }
        }
        return $value
    }
}

oo::configurable create ::spicetracesurfer::gui::PlotsPanel {
    mixin ::spicetracesurfer::gui::PlotPreferences
    classmethod _ruffClassHook {} {
        # Supply the class overview and property descriptions to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Manages a splitlayout of RBC plots. The panel enumerates [PlotWindow] children through the layout
                so that changes reach inactive, hidden and floating plots without maintaining a second registry.
            }
            propertydescriptions {
                -polarlegendposition {
                    Polar legend margin or inside anchor. Defaults to top.
                }
                -polarlegendrows {
                    Requested top or bottom rows for polar plots.
                }
                -smithlegendposition {
                    Smith legend margin or inside anchor. Defaults to top.
                }
                -smithlegendrows {
                    Requested top or bottom rows for Smith charts.
                }
                -smithangleunits {
                    Default angle units for Smith input and closest results, radians or degrees.
                }
                -smithdatacoordinates {
                    Default real Gamma pair coordinates for Smith charts, cartesian or polar.
                }
                -followtrace {
                    Select the docked destination tab and focus the plot unless the host requests that
                    keyboard focus stay in the current pane.
                }
                -opaqueresize {
                    Forward live resizing to the nested splitlayout.
                }
                -tooltips {
                    Enable the nested layout tooltips.
                }
                -showstructure {
                    Forward structure display to the nested layout.
                }
            }
        }
    }
    variable FollowTrace KeepFocusCommand ActionCommand GraphPreferences
    property polarlegendposition -get {
        return [dict get $GraphPreferences -polarlegendposition]
    } -set {
        my SetGraphPreference -polarlegendposition $value
    }
    property polarlegendrows -get {
        return [dict get $GraphPreferences -polarlegendrows]
    } -set {
        my SetGraphPreference -polarlegendrows $value
    }
    property smithlegendposition -get {
        return [dict get $GraphPreferences -smithlegendposition]
    } -set {
        my SetGraphPreference -smithlegendposition $value
    }
    property smithlegendrows -get {
        return [dict get $GraphPreferences -smithlegendrows]
    } -set {
        my SetGraphPreference -smithlegendrows $value
    }
    property smithangleunits -get {
        return [dict get $GraphPreferences -smithangleunits]
    } -set {
        my SetGraphPreference -smithangleunits $value
    }
    property smithdatacoordinates -get {
        return [dict get $GraphPreferences -smithdatacoordinates]
    } -set {
        my SetGraphPreference -smithdatacoordinates $value
    }
    property followtrace -get {
        return $FollowTrace
    } -set {
        if {![string is boolean -strict $value]} {
            return -code error {Expected boolean for -followtrace}
        }
        set FollowTrace [expr {!!$value}]
    }
    property opaqueresize -get {
        return [$Subwidgets(layoutManager) configure -opaqueresize]
    } -set {
        $Subwidgets(layoutManager) configure -opaqueresize $value
    }
    property tooltips -get {
        return [$Subwidgets(layoutManager) configure -tooltips]
    } -set {
        $Subwidgets(layoutManager) configure -tooltips $value
    }
    property showstructure -get {
        return [$Subwidgets(layoutManager) configure -showstructure]
    } -set {
        $Subwidgets(layoutManager) configure -showstructure $value
    }
    self method unknown {w args} {
        # Construct the megawidget for a dot-prefixed pathname and delegate other class calls.
        #  w - Requested widget pathname or unrecognised class subcommand.
        #  args - Constructor arguments or arguments forwarded to the next implementation.
        #
        # Returns: The widget pathname on successful construction or the delegated result.
        if {[string match .* $w]} {
            set instance [[self] new $w {*}$args]
            if {$instance eq {}} {
                return
            }
            return $w
        }
        next $w {*}$args
    }
    variable Subwidgets TitleError PlotWindowCount
    constructor {frameName args} {
        # Construct the nested layout and create the first Cartesian plot using the supplied preferences.
        #  frameName - New panel widget pathname.
        #  args - Panel properties and optional -keepfocuscommand and -actioncommand prefixes.
        #    The latter is passed to every plot window, including the initial graph.
        #
        # The prefix receives no arguments. Return true to preserve keyboard focus when following a
        # trace. The destination tab is still selected. By default the destination pane receives focus.
        if {[llength $args] % 2} {
            return -code error {Expected option/value pairs}
        }
        set KeepFocusCommand [dict getdef $args -keepfocuscommand {}]
        set ActionCommand [dict getdef $args -actioncommand {}]
        set args [dict remove $args -keepfocuscommand -actioncommand]
        my InitializeGraphPreferences
        foreach family {polar smith} {
            dict set GraphPreferences -${family}legendposition top
            dict set GraphPreferences -${family}legendrows 0
        }
        dict set GraphPreferences -smithangleunits radians
        dict set GraphPreferences -smithdatacoordinates cartesian
        namespace path [linsert [namespace path] 0 ::spicetracesurfer::gui]
        set Subwidgets(frame) [ttk::frame $frameName]
        set FollowTrace 1
        set PlotWindowCount 0
        set Subwidgets(layoutManager)\
                [::splitlayout::splitlayout $frameName.topLayout -draghandles true\
                         -lockbuttonmode outer -protectlastpane true\
                         -panerename true -resizeinterval 8 -tabmanagement independent\
                         -menupostcommand ::spicetracesurfer::gui::PresentMenu\
                         -leafopts {-border true -borderwidth 1 -focusoutline true -focuswidth 1 -focusonclick true}\
                         -headeropts {-titlealign left -borderwidth 1 -relief flat}]
        if {[llength $args]} {
            my configure {*}$args
        }
        bind $Subwidgets(layoutManager) <<SplitlayoutChanged>> +[namespace code {my GraphPaneChanged %d}]
        $Subwidgets(layoutManager) configure -tabaddcommand [namespace code {my AddTabButton}]
        $Subwidgets(layoutManager) configure -tabrenamevalcommand [namespace code {my ValidateTitle tab}]
        $Subwidgets(layoutManager) configure -panerenamevalcommand [namespace code {my ValidateTitle plot}]
        $Subwidgets(layoutManager) addtab [NameGenerator nextName [my GetTabsTitles] {Tab }]
        my InitializeFonts
        my SetLayoutTheme
        bind [namespace current]::plotEvents <<PlotWindowTraceAdded>> [namespace code {my FollowTrace %W}]
        bind $frameName <<ThemeChanged>> +[namespace code {my SetLayoutTheme}]
        my AddGraph graph {} [$Subwidgets(layoutManager) root]\
                [$Subwidgets(layoutManager) frame [$Subwidgets(layoutManager) root]]
        $Subwidgets(layoutManager) configure -addpanechoicescommand [namespace code {my PaneChoices}]
        pack $Subwidgets(layoutManager) -side top -fill both -expand yes
        # Finish construction of the megawidget command.
        rename ::$frameName ::$frameName.fr
        rename [self] ::$frameName
        bind $frameName <Destroy> +[list [self] destroy]
    }
    method GetTabsTitles {} {
        # Read the current tab labels.
        #
        # Returns: Titles in notebook order.
        set titles [lmap page [$Subwidgets(layoutManager) tabs] {
            $Subwidgets(layoutManager) tabtitle $page
        }]
    }
    method GetPanesTitles {args} {
        # Collect pane titles with optional state and tab filters.
        #  args - Optional `-tab` page and `-state` list. All pane states are included by default.
        #
        # Returns: Titles in the order returned by splitlayout.
        set arguments [argparse -inline {
            -tab=
            {-state= -default {docked floating hidden}}
        }]
        if {[dict exists $arguments tab]} {
            set panes [$Subwidgets(layoutManager) panes -state [dict get $arguments state]\
                               -tab [dict get $arguments tab]]
        } else {
            set panes [$Subwidgets(layoutManager) panes -state [dict get $arguments state]]
        }
        set titles [lmap pane $panes {
            $Subwidgets(layoutManager) header $pane -title
        }]
    }
    method CheckTitle {kind title} {
        # Validate a candidate without producing output, including for scripted renames.
        #  kind - Either tab or plot.
        #  title - Proposed display title.
        if {$kind eq {tab}} {
            set titles [my GetTabsTitles]
        } else {
            set titles [my GetPanesTitles]
        }
        if {([string trim $title] eq {}) || ($title in $titles)} {
            return -code error "Enter a unique nonblank $kind title"
        }
    }
    method CommitTitle {} {
        # Submit the live splitlayout title, returning validation errors once to the caller.
        set TitleError {}
        try {
            if {![$Subwidgets(layoutManager) committitle]} {
                return -code error $TitleError
            }
        } finally {
            unset TitleError
        }
    }
    method ValidateTitle {kind layout id oldTitle newTitle} {
        # Translate a rejected inline edit into the boolean expected by splitlayout.
        #  kind - Either tab or plot.
        #  layout - Splitlayout manager invoking the callback.
        #  id - Identifier of the edited item.
        #  oldTitle - Committed title.
        #  newTitle - Proposed display title.
        #
        # Returns: True when the title can be committed.
        if {[catch {my CheckTitle $kind $newTitle} message]} {
            if {[info exists TitleError]} {
                set TitleError $message
            } else {
                puts stderr $message
            }
            return false
        }
        return true
    }
    method AddTabButton {args} {
        # Create and select a uniquely named tab containing a Cartesian graph.
        #  args - Additional splitlayout callback arguments, ignored.
        #
        # Returns: The new page pathname.
        set titles [my GetTabsTitles]
        set page [$Subwidgets(layoutManager) addtab [NameGenerator nextName $titles {Tab }]]
        set leaf [$Subwidgets(layoutManager) root $page]
        if {$leaf eq {}} {
            set leaf [$Subwidgets(layoutManager) addleaf $page]
        }
        set frame [$Subwidgets(layoutManager) frame $leaf]
        my AddGraph graph $Subwidgets(layoutManager) $leaf $frame
        $Subwidgets(layoutManager) selecttab $page
        return $page
    }

    method PaneChoices {layout source target side} {
        # Supply graph creation callbacks for a proposed pane placement.
        #  layout - Splitlayout manager supplied by the callback.
        #  source - Originating leaf identifier.
        #  target - Layout node beside which the pane would be added.
        #  side - Placement relative to the target node.
        #
        # Returns: Menu records for Cartesian, polar and Smith plots.
        return [lmap type {graph polar smith} {
            my PaneChoice $type
        }]
    }
    method PaneChoice {type} {
        # Supply the same pane factory to the Add menu and the console.
        #  type - Graph type to create.
        set labels {graph Graph polar {Polar graph} smith {Smith chart}}
        return [dict create label [dict get $labels $type] command [namespace code [list my AddGraph $type]]]
    }
    method InitializeFonts {} {
        # Prepare the named fonts used by graph labels, axes, titles and markers.
        foreach name {PlotFont PlotTitleFont PlotAxisFont PlotMarkerFont} {
            if {$name ni [font names]} {
                font create $name
            }
        }
        option add *Graph.font PlotTitleFont
        option add *Trackgraph.font PlotTitleFont
        option add *Barchart.font PlotTitleFont
        option add *Stripchart.font PlotTitleFont
        option add *Polar.font PlotTitleFont
        option add *Axis.tickFont PlotAxisFont
        option add *Axis.titleFont PlotFont
        option add *Legend.font PlotFont
        option add *gtbCrosshairsTextFont PlotMarkerFont
        option add *gtbZoomTextFont PlotMarkerFont
        option add *gtbZoomTitleFont PlotTitleFont
    }
    method setFonts {args} {
        # Update the shared plot fonts from the interface and fixed-width settings.
        #  args - Required `-fontFamily`, `-fontSize`, `-fixedFontFamily` and `-fixedFontSize` pairs.
        set arguments [argparse -inline {
            {-fontFamily= -required}
            {-fontSize= -required}
            {-fixedFontFamily= -required}
            {-fixedFontSize= -required}
        }]
        font configure PlotFont -family [dict get $arguments fontFamily]\
                -size [expr {[dict get $arguments fontSize]-1}]
        font configure PlotAxisFont -family [dict get $arguments fontFamily]\
                -size [expr {[dict get $arguments fontSize]-1}]
        font configure PlotTitleFont -family [dict get $arguments fontFamily]\
                -size [expr {[dict get $arguments fontSize]+1}] -weight bold
        font configure PlotMarkerFont -family [dict get $arguments fixedFontFamily]\
                -size [dict get $arguments fixedFontSize]
    }
    ### Graph preferences
    method SetLayoutTheme {} {
        # Match the layout background to the plot surface during live resizing.
        set theme [ttk::style theme use]
        if {$theme in {arc equilux}} {
            upvar #0 ::ttk::theme::${theme}::colors palette
            $Subwidgets(layoutManager) configure -leafopts [list -background $palette(-window)]
        }
    }
    method plotWindows {} {
        # Enumerate live plot windows across all pages and detached panes.
        #
        # Returns: A list in splitlayout content order.
        set windows {}
        foreach w [$Subwidgets(layoutManager) contents] {
            if {[info object isa typeof $w ::spicetracesurfer::gui::PlotWindow]} {
                lappend windows $w
            }
        }
        return $windows
    }
    method PlotFor {target} {
        # Resolve a plot window, graphtoolbar or graph within this panel.
        #  target - Widget pathname.
        #
        # Returns: The owning plot window or an error for an unmanaged widget.
        set manager $Subwidgets(layoutManager)
        if {[winfo exists $target] && [$manager locate $target -state {docked floating hidden}] ne {}} {
            for {set w $target} {($w ne {}) && ($w ne $manager)} {set w [winfo parent $w]} {
                if {[info object isa typeof $w ::spicetracesurfer::gui::PlotWindow]} {
                    return $w
                }
            }
        }
        return -code error "Unknown graph '$target'"
    }
    method inheritPreferences {args} {
        # Query or change inheritance through the owning plot window.
        #  args - Managed graphtoolbar or plot window followed by an optional boolean.
        #
        # Returns: The resulting inheritance flag.
        argparse -pfirst {
            {graphtoolbar -help {Managed graphtoolbar or plot window pathname}}
            {value -optional -type boolean -help {Follow global graph preferences}}
        }
        set w [my PlotFor $graphtoolbar]
        if {[info exists value]} {
            $w configure -inheritpreferences $value
        }
        return [$w configure -inheritpreferences]
    }
    method LegendType {} {
        # The unprefixed panel defaults apply to Cartesian graphs.
        return graph
    }
    method SetGraphPreference {key value} {
        # Propagate a changed default and share one vector lookup across the batch.
        #  key - Preference switch.
        #  value - Proposed panel default.
        set value [my ValidatePreference $key $value]
        if {[dict get $GraphPreferences $key] eq $value} {
            return
        }
        dict set GraphPreferences $key $value
        foreach w [my plotWindows] {
            set option [my GraphPreferenceOption [$w configure -type] $key]
            if {($option eq {}) || ![$w configure -inheritpreferences]} {
                continue
            }
            if {($key eq {-tracelabelformat}) && [llength [$w graph element names]]} {
                if {![info exists owners]} {
                    set owners [::spicetracesurfer::Trace vectorOwners]
                }
                $w applyPreferences [dict create $option $value] $owners
            } else {
                $w applyPreferences [dict create $option $value]
            }
        }
    }
    method GraphPreferenceOption {type key} {
        # Resolve a panel preference for creation, live updates and reset.
        #  type - Application plot type.
        #  key - Panel switch including its leading dash.
        #
        # Returns: PlotWindow switch or an empty string for an unrelated plot type.
        switch -- $key {
            -polarlegendposition -
            -polarlegendrows -
            -smithlegendposition -
            -smithlegendrows {
                if {![string match -${type}legend* $key]} {
                    return
                }
                return [string map [list -$type -] $key]
            }
            -legendposition -
            -legendrows -
            -tracklegendposition -
            -trackresize -
            -trackscroll {
                if {$type ne {graph}} {
                    return
                }
            }
            -smithangleunits -
            -smithdatacoordinates -
            -smithgrid -
            -cdataformat -
            -z0 {
                if {$type ne {smith}} {
                    return
                }
                return [dict getdef {-smithangleunits -angleunits -smithdatacoordinates -datacoordinates} $key $key]
            }
            -angleunits -
            -datacoordinates {
                if {$type ne {polar}} {
                    return
                }
            }
        }
        return $key
    }
    method GetGraphPreferences {type} {
        # Collect the latest defaults under the switches understood by PlotWindow.
        #  type - Application plot type.
        #
        # Returns: Plot options for creation, reset or resuming inheritance.
        set defaults {}
        dict for {key value} $GraphPreferences {
            set option [my GraphPreferenceOption $type $key]
            if {$option ne {}} {
                dict set defaults $option $value
            }
        }
        return $defaults
    }
    method GraphPaneChanged {change} {
        # Forward pane renames to all plots even when titles are currently hidden.
        #  change - Splitlayout change event dictionary.
        if {[dict get $change operation] ne {panetitle}} {
            return
        }
        foreach w [winfo children [dict get $change frame]] {
            if {[info object isa typeof $w ::spicetracesurfer::gui::PlotWindow]} {
                $w configure -title [dict get $change title]
            }
        }
    }
    method AddGraph {type layout leaf frame} {
        # Create a plot window and connect the panel callbacks.
        #  type - Application plot type, including smith.
        #  layout - Manager supplied by the pane creation callback.
        #  leaf - Destination leaf identifier.
        #  frame - Pane content frame.
        set title [NameGenerator nextName [my GetPanesTitles] {Plot }]
        $Subwidgets(layoutManager) header $leaf -title $title
        set w $frame.plotWin[incr PlotWindowCount]
        PlotWindow $w -type $type -title $title {*}[my GetGraphPreferences $type]\
                -preferencescommand [namespace code [list my GetGraphPreferences $type]]\
                -actioncommand $ActionCommand -destinationscommand [namespace code {my getGraphs}]
        # A caller can replace its own event binding without disabling panel navigation.
        set tag [namespace current]::plotEvents
        bindtags $w [linsert [bindtags $w] 0 $tag]
        pack $w -fill both -expand yes
        event generate [winfo parent $Subwidgets(layoutManager)] <<PlotsPanelGraphAdded>> -data [list $leaf $w]
        return $w
    }
    method FollowTrace {w} {
        # Reveal the docked destination after insertion and respect the host's keyboard focus policy.
        #  w - Plot window that emitted the event.
        if {!$FollowTrace} {
            return
        }
        set manager $Subwidgets(layoutManager)
        set id [$manager locate $w]
        if {$id eq {}} {
            return
        }
        set keepFocus [expr {($KeepFocusCommand ne {}) && [uplevel #0 [list {*}$KeepFocusCommand]]}]
        set tab [$manager tab $id]
        if {($tab ne {}) && ($tab ne [$manager selecttab])} {
            $manager selecttab $tab
        }
        if {!$keepFocus && ![$manager hasfocus $id]} {
            focus [$manager frame $id]
        }
    }
    method dropTarget {graph X Y} {
        # Resolve a destination for the session drag handler.
        #  graph - Managed RBC graph pathname.
        #  X - Screen X coordinate.
        #  Y - Screen Y coordinate.
        #
        # Returns: Graph and optional track or an empty list for a rejected drop.
        # Another panel or a standalone plot can share the traceDropTarget bindtag.
        if {[catch {my PlotFor $graph} w]} {
            return
        }
        set target [$w dropTarget $X $Y]
        if {$target eq {}} {
            return
        }
        if {[lindex $target 0] eq {}} {
            return [list $graph]
        }
        return [list $graph {*}$target]
    }
    method getGraphs {} {
        # Group graph records by pane state, omitting empty groups.
        #
        # Docked records are grouped by unique tab title in notebook order. Floating and hidden groups contain
        # lists in registration order. The `path` key remains the graphtoolbar. Managed records add `window`. Docked
        # records include the tab pathname in `tab`. Cartesian graphs include `tracks` in display order.
        #
        # Returns: A dictionary keyed by the available states `docked`, `floating` and `hidden`.
        set manager $Subwidgets(layoutManager)
        set graphs [dict create]
        foreach tab [$manager tabs] {
            set records [my GraphRecords [$manager panes -state docked -tab $tab] $tab]
            if {[llength $records]} {
                dict set graphs docked [$manager tabtitle $tab] $records
            }
        }
        foreach state {floating hidden} {
            set records [my GraphRecords [$manager panes -state $state]]
            if {[llength $records]} {
                dict set graphs $state $records
            }
        }
        return $graphs
    }
    method GraphRecords {ids {tab {}}} {
        # Collect graphtoolbar records for a sequence of panes.
        #  ids - Ordered pane identifiers.
        #  tab - Page pathname for docked records, otherwise empty.
        #
        # Returns: A list of graph dictionaries in pane order.
        set manager $Subwidgets(layoutManager)
        set records [list]
        foreach id $ids {
            set title [$manager header $id -title]
            foreach widget [$manager contents $id] {
                set record [dict create path $widget id $id title $title type [$widget configure -type]]
                if {[info object isa typeof $widget ::spicetracesurfer::gui::PlotWindow]} {
                    dict set record window $widget
                    dict set record path [$widget subwidget graphtoolbar]
                    if {[dict get $record type] eq {graph}} {
                        dict set record tracks [$widget graph track order]
                    }
                }
                if {$tab ne {}} {
                    dict set record tab $tab
                }
                lappend records $record
            }
        }
        return $records
    }
    method TraceOwners {source} {
        # Index loaded vector names without materializing lazy RAW traces.
        #  source - DataSource to match, or empty for all sources.
        #
        # Returns: A dictionary mapping vector names to trace objects.
        set owners [::spicetracesurfer::Trace vectorOwners]
        if {$source eq {}} {
            return $owners
        }
        return [dict filter $owners script {vector trace} {
            expr {[$trace configure -source] eq $source}
        }]
    }
    method axisWaveforms {trace} {
        # Find every plotted copy using this Y trace and its associated X vector.
        #  trace - Trace about to change its axis.
        #
        # Returns: Per-window bindings for the normal source refresh path.
        set bindings {}
        set axis [$trace configure -axis]
        if {($axis eq {}) || ([$trace getLoadedVector] eq {}) || ([$axis getLoadedVector] eq {})} {
            return $bindings
        }
        if {[$axis configure -numtype] eq {complex}} {
            set owners [my TraceOwners {}]
        } else {
            set owners [dict create [$axis getLoadedVector] $axis [$trace getLoadedVector] $trace]
        }
        foreach window [my plotWindows] {
            set matches [dict filter [$window vectorWaveforms $owners] script {name binding} {
                expr {([lindex $binding 1] eq $trace) && [lindex $binding 2]}
            }]
            if {[dict size $matches]} {
                dict set bindings $window $matches
            }
        }
        return $bindings
    }
    method sourceWaveforms {source {trace {}}} {
        # Snapshot graph bindings before a source or trace changes.
        #  source - Source to inspect.
        #  trace - Optional trace restricting the snapshot to waveforms using it on X or Y.
        #
        # Returns: A dictionary keyed by affected plot windows, valid for this operation only.
        # Both owners are needed when only the X coordinate belongs to the reloaded source.
        set owners [my TraceOwners {}]
        set bindings {}
        if {[dict size $owners]} {
            foreach w [my plotWindows] {
                set waveforms [$w vectorWaveforms $owners $source]
                if {$trace ne {}} {
                    set waveforms [dict filter $waveforms script {name binding} {
                        expr {($trace eq [lindex $binding 0]) || ($trace eq [lindex $binding 1]) ||\
                                      (([lindex $binding 0] ne {}) &&\
                                               ($trace eq [[lindex $binding 0] projectionInput]))}
                    }]
                }
                if {[dict size $waveforms]} {
                    dict set bindings $w $waveforms
                }
            }
        }
        return $bindings
    }
    method removeSourceWaveforms {source} {
        # Remove waveforms from all tabs and detached panes before their vectors are destroyed.
        #  source - File source being removed.
        set owners [my TraceOwners $source]
        if {[dict size $owners]} {
            foreach w [my plotWindows] {
                $w removeVectorWaveforms $owners
            }
        }
    }
    method refreshTraceLabels {{target {}}} {
        # Refresh trace labels after a source or trace rename, preserving each graph's format.
        #  target - A source for full labels, a single trace for any format, or empty for all labels.
        #
        # Includes hidden, floating and locally configured graphs. Labels on waveforms without
        # an identifiable Y trace and explicitly fixed labels are preserved. No graph or waveform is recreated.
        # Returns: The number of labels changed.
        set changed 0
        set single [info object isa typeof $target ::spicetracesurfer::Trace]
        if {$single} {
            set vector [$target getLoadedVector]
            if {$vector eq {}} {
                return 0
            }
            set owners [dict create $vector $target]
        }
        foreach w [my plotWindows] {
            if {![llength [$w graph element names]]} {
                continue
            }
            if {!$single && ($target ne {}) && ([$w configure -tracelabelformat] ne {full})} {
                continue
            }
            if {![info exists owners]} {
                set owners [my TraceOwners $target]
            }
            incr changed [$w refreshTraceLabels $owners]
        }
        return $changed
    }
    method addTrace {trace target {track {}}} {
        # Plot a trace against its associated axis and optionally follow its docked destination.
        #  trace - Trace object command.
        #  target - RBC graph inside a managed plot window.
        #  track - Destination track name for a Cartesian graph, otherwise empty.
        #
        # With trace following enabled, a successful insertion selects the destination tab when necessary and
        # focuses its pane unless the host preserves focus. Floating and hidden destinations leave the tab unchanged.
        #
        # Returns: The result of waveform creation.
        return [[my PlotFor $target] addTrace $trace $track]
    }
    method addWaveform {label xTrace yTrace target {track {}}} {
        # Delegate explicit vector pairing to the destination window.
        #  label - Waveform label.
        #  xTrace - Horizontal trace.
        #  yTrace - Vertical trace.
        #  target - Destination graph.
        #  track - Optional destination track.
        #
        # Returns: The created waveform name.
        return [[my PlotFor $target] addWaveform $label $xTrace $yTrace $track]
    }
    destructor {
        # Release the navigation binding and dispose of the panel frame.
        bind [namespace current]::plotEvents <<PlotWindowTraceAdded>> {}
        # Construction can fail before the frame and object commands are renamed.
        if {[info exists Subwidgets(frame)] && [winfo exists $Subwidgets(frame)]} {
            bind $Subwidgets(frame) <Destroy> {}
            destroy $Subwidgets(frame)
        }
    }

}

oo::configurable create ::spicetracesurfer::gui::PlotWindow {
    mixin ::spicetracesurfer::gui::PlotPreferences
    classmethod _ruffClassHook {} {
        # Describe the window interface and its event contracts.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                One graph, its graphtoolbar and local preferences. This widget has no layout dependency.
                Load Tk, rbc::graphtoolbar and ttkmenu before construction.

                ```tcl
                ::spicetracesurfer::gui::PlotWindow .plot -type graph -title Output -showplottitles true
                pack .plot -fill both -expand yes
                set second [.plot addTrack]
                set graph [.plot subwidget graph]
                ```

                The constructor accepts the [PlotPreferences] settings and two optional command prefixes.
                The preferences provider returns a dictionary of option/value pairs for reset and resynchronisation.
                Without a provider, reset restores the initial preferences and keeps the current name.
                Use [rendering] for current RBC values. The destinations provider supplies
                the graph groups for cross-plot operations. Both callbacks run at global scope without extra arguments.

                #### Automatic X and Y axes

                Both [addTrace] and [addWaveform] use the same allocation rules. All tracks share X axes.
                Each track has its own Y pair. Use [axisKey] to query
                an assignment independently of its display title. RBC stores `-mapx` and `-mapy`.
                Click the line of any visible managed axis to toggle between linear and logarithmic
                scales. This also works on extra axes and on either side of a newly added track.

                Use [addAxis] for a persistent manual axis and [removeAxis] to release an unused
                additional axis. [axisOwnership] combines the registered kind with live RBC placement.
                Widget calls
                use RBC IDs. Use [axisName] for the local name and [resolveAxis] for the inverse
                lookup. [renameAxis] changes the name in place.

                #### Virtual events

                Bind to the plot window itself. Each event carries a dictionary in `%d` with `window` and `graph`
                pathnames. Use a list-safe binding such as `bind .plot <<PlotWindowTraceAdded>> {report %d}`.

                * `<<PlotWindowProperties>>` requests graph inspection by default. A `track` or
                  `waveform` field identifies the requested member by name. An `axis` field selects
                  an RBC axis ID. The session resolves that ID to a name and track when editing.
                * `<<PlotWindowTraceAdded>>` fires synchronously after successful insertion by addTrace or
                  addWaveform. Additional keys are `waveform`, `trace` (Y), `axis` (X) and `track` (empty for
                  polar and Smith plots). The panel uses this event for focus and tab selection.
                * `<<PlotWindowSelectionChanged>>` reports `waveforms`, the complete active selection. Queued
                  legend notifications are reconciled against the live selection, so several changes in one
                  event loop iteration can produce a single notification. Clearing or removing selected
                  waveforms can produce an empty list.
                * `<<PlotWindowHeightsInitialized>>` signals that deferred scroll sizes are ready.
                  The recorder can now compare the first separator drag with the measured heights.
                * `<<PlotWindowTrackAdded>>` reports track, anchor and side after adding a track.
                * `<<PlotWindowTrackRemoved>>` reports the removed track after its waveforms are gone.
                * `<<PlotWindowAxisRenamed>>` reports the stable `axis` ID, `track`, `old` and new `name`.
                * `<<PlotWindowAxisAdded>>` reports `axis`, `name`, `side`, `track`, `follow` and `title` for a manual
                  addition.  The track field is empty for shared X axes.
                * `<<PlotWindowAxisRemoved>>` reports `axis` after explicit removal. Automatic cleanup does
                  not emit a separate axis event.
                * `<<PlotWindowWaveformsAxisChanged>>` reports `waveforms` and a `mapping` dictionary with the requested
                  `x` and/or `y` IDs or `auto`. An unchanged mapping emits no event.
                * `<<PlotWindowWaveformsMoved>>` reports changed `waveforms` and their destination `track` after a move.
                * `<<PlotWindowWaveformsReset>>` reports `waveforms` after a successful nonempty batch reset.
                * `<<PlotWindowWaveformsRemoved>>` reports waveforms deleted by `waveform remove`, including menu
                  requests.
                * `<<PlotWindowPreferencesChanged>>` reports `reason` (local, inherited, reset or inheritance),
                  `changes` (changed switches and new values) and `inheritpreferences` (the current flag).
                  A reset can include `-crosshairs` with the restored settings. Construction and unchanged
                  values produce no notification.

                Low-level RBC commands bypass window operations. Persistent legend state changes made through
                the graphtoolbar are observed via `<<GraphtoolbarLegendChanged>>`.
            }
            propertydescriptions {
                -type {Read-only plot type, `graph` (default), `polar` or `smith`.}
                -title {Logical name used when title display is enabled. Changing it preserves inheritance.}
                -inheritpreferences {Follow panel defaults. Enabling immediately restores current defaults.}
                -preferencescommand {Read-only command prefix supplying the latest defaults.}
                -destinationscommand {Read-only command prefix supplying graph destinations.}
            }
        }
    }
    self method unknown {w args} {
        # Construct the megawidget for a dot-prefixed pathname and delegate other class calls.
        #  w - Requested widget pathname or unrecognised class subcommand.
        #  args - Constructor arguments or arguments forwarded to the next implementation.
        #
        # Returns: The widget pathname on successful construction or the delegated result.
        if {[string match .* $w]} {
            set instance [[self] new $w {*}$args]
            if {$instance eq {}} {
                return
            }
            return $w
        }
        next $w {*}$args
    }
    initialize {
        variable WaveformActions
        const WaveformActions {
            {Properties... EditWaveform 1 {graph polar smith}}
            {{Reset to defaults} ResetSelectedWaveforms 1+ {graph polar smith}}
            {{Change X axis} ChangeWaveformsXAxis 1+ graph}
            {{Change Y axis} ChangeWaveformsYAxis 1+ graph}
            {separator}
            {{Move to plot...} MoveWaveformsToPlot 1+ {graph polar smith}}
            {{Move to track} MoveWaveformsToTrack 1+ graph}
            {Export... ExportWaveforms 1+ {graph polar smith}}
            {separator}
            {Hide HideWaveforms 1+ {graph polar smith}}
            {{Show hidden} ShowHidden 0+ {graph polar smith}}
            {Remove RemoveSelectedWaveforms 1+ {graph polar smith}}
            {{Clear selection} ClearSelectedWaveforms 1+ {graph polar smith}}
        }
    }
    variable Path Graph Graphtoolbar GraphPreferences GraphMenu DefaultGrid DefaultRenderer InitialPreferences\
            Selection MoveState WaveformOverrides ManualMappings TrackScrollbar PendingHeights TrackOverrides Title\
            Initialized preferencescommand destinationscommand ActionCommand AxisSettings AxisSerial
    property type -kind readable -get {
        if {[$Graphtoolbar configure -type] eq {trackgraph}} {
            return graph
        }
        if {[$Graphtoolbar configure -representation] eq {smith}} {
            return smith
        }
        return polar
    }
    property preferencescommand -kind readable
    property destinationscommand -kind readable
    property title -get {
        return $Title
    } -set {
        my ApplyOptions [dict create -title $value] identity
    }
    property inheritpreferences -get {
        return [dict get $GraphPreferences -inheritpreferences]
    } -set {
        set value [my ValidatePreference -inheritpreferences $value]
        set options {}
        if {$value} {
            set options [my Defaults]
        }
        dict set options -inheritpreferences $value
        my ApplyOptions $options inheritance
    }
    constructor {path args} {
        # Build one independent plot and install its menus, selection and theme bindings.
        #  path - New widget pathname.
        #  args - Graph properties and optional construction callbacks. The -actioncommand prefix
        #    receives the window path, requested method and its arguments before a GUI edit.
        #
        # Synopsis: path ?-type type? ?-title title? ?-inheritpreferences boolean? ?option value ...?
        my InitializeGraphPreferences
        if {[llength $args] % 2} {
            return -code error {Expected option/value pairs}
        }
        namespace path [linsert [namespace path] 0 ::spicetracesurfer::gui]
        set options [dict create {*}$args]
        set type [dict getdef $options -type graph]
        if {$type in {polar smith}} {
            dict set GraphPreferences -legendposition top
        }
        set preferencescommand [dict getdef $options -preferencescommand {}]
        set destinationscommand [dict getdef $options -destinationscommand {}]
        set ActionCommand [dict getdef $options -actioncommand {}]
        set options [dict remove $options -type -preferencescommand -destinationscommand -actioncommand]
        set Selection {}
        set Path [ttk::frame $path]
        switch -- $type {
            graph {
                set factory [list -type trackgraph]
            }
            polar {
                set factory [list -type polar]
            }
            smith {
                set factory [list -type polar -representation smith]
            }
            default {
                return -code error "Unknown plot type '$type': expected graph, polar or smith"
            }
        }
        set Graphtoolbar [::rbc::graphtoolbar::graphtoolbar $Path.graphtoolbar {*}$factory -controlmode context\
                                  -interactive -menupostcommand ::spicetracesurfer::gui::PresentMenu]
        if {$ActionCommand ne {}} {
            # Use the application snapshot writer for literal paths and photo cleanup.
            [$Graphtoolbar subwidget exportMenu] entryconfigure {PNG snapshot...}\
                    -command [namespace code {my Action snapshot}]
        }
        WindowReveal watch [$Graphtoolbar subwidget toolbarFrame]
        set Graph [$Graphtoolbar subwidget graph]
        set WaveformOverrides {}
        set MoveState {}
        set ManualMappings {}
        set AxisSettings {}
        set AxisSerial 0
        $Graphtoolbar configure -axislabelcommand [namespace code {my AxisDisplayName}]
        PlotPreferences renderers $Graph
        set DefaultRenderer [list -renderer [$Graph cget -renderer] -antialias [$Graph cget -antialias]]
        set DefaultGrid [expr {![$Graph grid cget -hide]}]
        set Title {}
        set Initialized 0
        dict set GraphPreferences -inheritpreferences 1
        if {$type eq {graph}} {
            $Graph configure -plotpady 0
            if {![catch {$Graph cget -trackgap}]} {
                $Graph configure -trackgap 6 -trackseparatorwidth 5
            }
            set TrackOverrides {}
            set PendingHeights {}
            set TrackScrollbar [ttk::scrollbar $Path.tracks -command [namespace code {my ScrollTracks}]]
            foreach event {<Map> <Configure>} {
                bind $Graph $event +[namespace code {my ScheduleHeights}]
            }
            $Graphtoolbar setAxisActiveScale y -disabled
            my RegisterAxis x default
            my RegisterAxis x2 default
            set axes [$Graphtoolbar addContextMenu Axes]
            foreach dimension {x y} {
                set child $axes.$dimension
                menu $child -tearoff 0
                foreach action {properties rename remove} {
                    menu $child.$action -tearoff 0
                }
                if {$dimension eq {x}} {
                    $child configure -postcommand [namespace code [list my PopulateAxes $child {} $dimension]]
                }
            }
            my PopulateAxesMenu $axes {} {}
            my addTrack
            set tracks [$Graphtoolbar addContextMenu Tracks]
            menu $tracks.add -tearoff 0
            menu $tracks.position -tearoff 0
            $Graphtoolbar configure -menupostcommand [namespace code [list my PostTrackMenu $tracks $axes]]
        }
        my CreateWaveformMenu
        my SetTheme
        pack $Graphtoolbar -fill both -expand yes
        my ApplyOptions [dict merge $GraphPreferences $options] initial
        if {$preferencescommand eq {}} {
            set InitialPreferences [dict remove $GraphPreferences -inheritpreferences]
        }
        my CreatePreferencesMenu
        rename ::$Path ::$Path.fr
        rename [self] ::$Path
        bind $Path <Destroy> +[list [self] destroy]
        bind $Path <<ThemeChanged>> +[namespace code {my SetTheme}]
        bind $Graphtoolbar <<GraphtoolbarLegendChanged>> +[namespace code {my SelectionChanged}]
        # Handle selection before the graphtoolbar starts a rectangle zoom.
        set tag [namespace current]::traceSelect
        bind $tag <Control-ButtonPress-1> [namespace code {
            my PressWaveform %x %y
            break
        }]
        bind $tag <B1-Motion> [namespace code {my MovePointer %x %y false}]
        bind $tag <ButtonRelease-1> [namespace code {my MovePointer %x %y true}]
        bind $tag <Escape> [namespace code {
            if {$MoveState ne {}} {
                my CancelMove
                break
            }
        }]
        bind $tag <Unmap> [namespace code {my CancelMove}]
        bindtags $Graph [linsert [bindtags $Graph] 0 traceDropTarget $tag]
        set Initialized 1
    }
    destructor {
        # Release the private selection binding and dispose of the frame after either destruction path.
        after cancel [namespace code {my InitializeHeights}]
        my CancelMove
        set tag [namespace current]::traceSelect
        foreach event [bind $tag] {
            bind $tag $event {}
        }
        if {[info exists Path] && [winfo exists $Path]} {
            bind $Path <Destroy> {}
            destroy $Path
        }
    }
    method subwidget {name} {
        # Resolve a child by role.
        #  name - `graph`, `graphtoolbar`, `trackScrollbar` (Cartesian only) or a graphtoolbar child.
        #
        # Returns: The Tk pathname.
        if {$name eq {trackScrollbar} && [info exists TrackScrollbar]} {
            return $TrackScrollbar
        }
        if {$name eq {graphtoolbar}} {
            return $Graphtoolbar
        }
        return [$Graphtoolbar subwidget $name]
    }
    method graph {args} {
        # Forward an RBC graph operation without altering the inheritance flag.
        #  args - Graph subcommand and arguments.
        #
        # Returns: Result of the graph command.
        tailcall $Graph {*}$args
    }
    method destinations {} {
        # Ask the host for current cross-plot destinations.
        #
        # Returns: Graph groups or an empty dictionary for a standalone window.
        if {$destinationscommand eq {}} {
            return {}
        }
        return [uplevel #0 [list {*}$destinationscommand]]
    }
    method Notify {event data} {
        # Send a virtual event on this widget after a successful operation.
        #  event - Virtual event name including angle brackets.
        #  data - Event-specific dictionary.
        event generate $Path $event -data [dict merge [dict create window $Path graph $Graph] $data]
    }

    ### Graph preferences
    method Defaults {} {
        # Resolve live host settings or the defaults of an independent plot.
        #
        # Returns: Preference dictionary without the inheritance flag.
        if {$preferencescommand eq {}} {
            return $InitialPreferences
        }
        return [dict remove [uplevel #0 [list {*}$preferencescommand]] -inheritpreferences]
    }
    method resetPreferences {} {
        # Restore the latest plot defaults and built-in crosshair settings, preserving inheritance.
        my ApplyOptions [my Defaults] reset
    }
    method applyPreferences {options args} {
        # Apply a host title independently of preference inheritance.
        #  options - Dictionary of changed graph settings.
        #  args - Optional shared vector ownership snapshot for label updates.
        #
        # Use configure for local edits. A host update preserves inheritance and accepts only
        # the shared properties and the current title.
        if {[my configure -inheritpreferences]} {
            my ApplyOptions [dict remove $options -inheritpreferences] inherited {*}$args
        } elseif {[dict exists $options -title]} {
            my configure -title [dict get $options -title]
        }
    }
    method SetGraphPreference {key value} {
        # Treat a direct edit as local, disabling inheritance after validation.
        #  key - Graph preference switch.
        #  value - New local value.
        my ApplyOptions [dict create $key $value -inheritpreferences 0] local
    }
    method ApplyOptions {options reason args} {
        # Validate the batch, apply each affected visual once and report effective changes.
        #  options - Graph property dictionary.
        #  reason - Origin of this update.
        #  args - Optional shared vector ownership snapshot.
        set changes {}
        set name [dict getdef $options -title $Title]
        dict for {key value} [dict remove $options -title] {
            set value [my ValidatePreference $key $value]
            if {[dict get $GraphPreferences $key] ne $value} {
                dict set changes $key $value
            }
        }
        set settings [dict merge $GraphPreferences $changes]
        if {[dict exists $options -renderer]} {
            set preset [dict get $settings -renderer]
            if {$preset eq {default}} {
                if {$reason ne {initial}} {
                    $Graph configure {*}$DefaultRenderer
                }
            } elseif {$preset eq {native}} {
                $Graph configure -renderer native -antialias [dict get $DefaultRenderer -antialias]
            } else {
                $Graph configure -renderer cairo -antialias [lindex [split $preset -] 1]
            }
        }
        if {[dict exists $options -title] || [dict exists $options -showplottitles]} {
            set title {}
            if {[dict get $settings -showplottitles]} {
                set title $name
            }
            $Graph configure -title $title
        }
        if {[my configure -type] eq {graph}} {
            if {[dict exists $options -tracklegendposition]} {
                foreach track [$Graph track order] {
                    if {![dict exists $TrackOverrides $track legendposition]} {
                        $Graph track legend $track configure -anchor [dict get $settings -tracklegendposition]
                    }
                }
            }
            if {[dict exists $options -trackresize]} {
                $Graph configure -trackresize [dict get $settings -trackresize]
            }
            if {[dict exists $changes -trackscroll]} {
                my SetTrackScroll [dict get $settings -trackscroll]
            }
        }
        if {[dict exists $options -plotgrid]} {
            set grid [dict get $settings -plotgrid]
            if {$grid eq {default}} {
                set grid $DefaultGrid
            }
            $Graph grid configure -hide [expr {!$grid}]
            if {[my configure -type] eq {graph}} {
                dict for {track flags} $TrackOverrides {
                    if {[dict exists $flags localgrid] && ![dict exists $flags grid]} {
                        $Graph track grid $track configure -hide [expr {!$grid}]
                    }
                }
            }
        }
        if {[dict exists $options -legendposition] || [dict exists $options -legendrows]} {
            my PlaceLegend [dict get $settings -legendposition] [dict get $settings -legendrows]
        }
        if {[dict exists $options -showplotlegend] || [dict exists $options -tracklegendmode]} {
            my SetLegends [dict get $settings -showplotlegend] [dict get $settings -tracklegendmode]
        }
        if {[dict exists $options -tracelabelformat] && [llength [$Graph element names]]} {
            my UpdateTraceLabels [dict get $settings -tracelabelformat] {*}$args
        }
        if {([my configure -type] eq {smith}) && [dict exists $options -smithgrid]} {
            $Graphtoolbar configure -smithgrid [dict get $settings -smithgrid]
        }
        if {([my configure -type] in {polar smith}) &&\
                    ([dict exists $options -datacoordinates] || [dict exists $options -angleunits] ||\
                             [dict exists $options -cdataformat] || [dict exists $options -z0])} {
            foreach waveform [$Graph element names] {
                set edits [dict create]
                foreach field {datacoordinates angleunits cdataformat z0} {
                    if {[dict exists $options -$field] && ([my CoordinatePolicy $waveform $field] eq {auto}) &&\
                                ([$Graph element cget $waveform -$field] ne [dict get $settings -$field])} {
                        dict set edits -$field [dict get $settings -$field]
                    }
                }
                if {[dict size $edits]} {
                    $Graph element configure $waveform {*}$edits
                }
            }
        }
        set Title $name
        set GraphPreferences $settings
        if {$reason eq {reset}} {
            set before [$Graphtoolbar crosshairs get]
            set after [$Graphtoolbar crosshairs reset]
            if {$before ne $after} {
                dict set changes -crosshairs $after
            }
        }
        if {($reason ne {initial}) && [dict size $changes]} {
            my Notify <<PlotWindowPreferencesChanged>> [dict create reason $reason changes $changes\
                                                                inheritpreferences\
                                                                [dict get $settings -inheritpreferences]]
        }
    }
    method LegendType {} {
        # Local legend placement follows the current window type.
        return [my configure -type]
    }
    method PlaceLegend {position rows} {
        # Position only the global legend. Keep the requested rows for later margin changes.
        #  position - Outside margin or inside Tk anchor.
        #  rows - Requested rows for top and bottom, zero for automatic wrapping.
        if {$position in {left right top bottom}} {
            if {$position ni {top bottom}} {
                set rows 0
            }
            $Graph legend configure -position ${position}margin -anchor n -rows $rows -columns 0 -raised no
        } else {
            $Graph legend configure -position plotarea -anchor $position -rows 0 -columns 0 -raised yes
        }
    }
    method SetLegends {visible mode} {
        # Apply master visibility and placement without losing the selected mode.
        #  visible - Master visibility flag.
        #  mode - Shared, per-track or combined placement.
        set tracks [expr {[my configure -type] eq {graph}}]
        $Graph legend configure -hide [expr {!$visible || ($tracks && ($mode eq {perTrack}))}]
        if {$tracks} {
            foreach track [$Graph track order] {
                if {![dict exists $TrackOverrides $track legend]} {
                    $Graph track legend $track configure -hide [expr {!$visible || ($mode eq {global})}]
                }
            }
        }
    }
    method CreatePreferencesMenu {} {
        # Create this window's checkbuttons and radio groups.
        set menu [$Graphtoolbar addContextMenu {Graph preferences}\
                          -postcommand [namespace code [list my PostGraphPreferences]]]
        $menu add command -label Properties... -command [namespace code {my Notify <<PlotWindowProperties>> {}}]
        $menu add separator
        $menu add checkbutton -label {Follow global preferences} -variable [my varname GraphMenu](inherit)\
                -command [namespace code [list my EditGraphPreference inherit]]
        $menu add command -label {Reset to global preferences}\
                -command [namespace code [list my Action resetPreferences]]
        $menu add separator
        foreach {key label} {title {Show pane title} legend {Show legend} grid {Show grid}} {
            $menu add checkbutton -label $label -variable [my varname GraphMenu]($key)\
                    -command [namespace code [list my EditGraphPreference $key]]
        }
        menu $menu.position -tearoff 0
        $menu add cascade -label {Legend position} -menu $menu.position
        foreach position [PlotPreferences legendPositions [my configure -type]] {
            set label [string totitle $position]
            if {$position ni {left right top bottom}} {
                if {$position eq {nw}} {
                    $menu.position add separator
                }
                set anchor [dict get [PlotPreferences legendAnchors] $position]
                set label "Inside · $anchor"
            }
            $menu.position add radiobutton -label $label -value $position -variable [my varname GraphMenu](position)\
                    -command [namespace code {my EditGraphPreference position}]
        }
        menu $menu.labels -tearoff 0
        $menu add cascade -label {Trace label format} -menu $menu.labels
        foreach format {short plot full} {
            $menu.labels add radiobutton -label [string totitle $format] -value $format\
                    -variable [my varname GraphMenu](labels)\
                    -command [namespace code [list my EditGraphPreference labels]]
        }
        if {[my configure -type] in {polar smith}} {
            if {[my configure -type] eq {smith}} {
                foreach {key label choices} {smithgrid {Smith grid} {impedance admittance both}\
                                                     cdataformat {Complex input} {gamma impedance admittance}} {
                    menu $menu.$key -tearoff 0
                    $menu add cascade -label $label -menu $menu.$key
                    foreach choice $choices {
                        $menu.$key add radiobutton -label [string totitle $choice] -value $choice\
                                -variable [my varname GraphMenu]($key)\
                                -command [namespace code [list my EditGraphPreference $key]]
                    }
                }
            }
            menu $menu.coordinates -tearoff 0
            $menu add cascade -label {Data coordinates} -menu $menu.coordinates
            foreach {mode label} {cartesian {Cartesian (X, Y)} polar {Polar (angle, radius)}} {
                $menu.coordinates add radiobutton -label $label -value $mode\
                        -variable [my varname GraphMenu](coordinates)\
                        -command [namespace code [list my EditGraphPreference coordinates]]
            }
            menu $menu.units -tearoff 0
            $menu add cascade -label {Angle units} -menu $menu.units
            foreach units {radians degrees} {
                $menu.units add radiobutton -label [string totitle $units] -value $units\
                        -variable [my varname GraphMenu](units)\
                        -command [namespace code [list my EditGraphPreference units]]
            }
        }
        if {[my configure -type] eq {graph}} {
            foreach {key label} {trackresize {Resize tracks by dragging} trackscroll {Scroll tracks}} {
                $menu add checkbutton -label $label -variable [my varname GraphMenu]($key)\
                        -command [namespace code [list my EditGraphPreference $key]]
            }
            menu $menu.trackposition -tearoff 0
            $menu add cascade -label {Track legend position} -menu $menu.trackposition
            dict for {anchor label} [PlotPreferences legendAnchors] {
                $menu.trackposition add radiobutton -label $label -value $anchor\
                        -variable [my varname GraphMenu](trackposition)\
                        -command [namespace code {my EditGraphPreference trackposition}]
            }
            menu $menu.mode -tearoff 0
            $menu add cascade -label {Track legends} -menu $menu.mode
            foreach {mode label} {global Global perTrack {Per track} both Both} {
                $menu.mode add radiobutton -label $label -value $mode -variable [my varname GraphMenu](mode)\
                        -command [namespace code [list my EditGraphPreference mode]]
            }
        }
    }
    method rendering {} {
        # Read current RBC display values independently of the configured preferences.
        #
        # Returns: Screen renderer, antialiasing, title text, title, grid and global legend visibility, plus the ordered
        # lists of tracks with visible grids and legends for a Cartesian graph.
        set result [my GraphRendering]
        dict set result screenrenderer [$Graph cget -renderer]
        dict set result antialias [$Graph cget -antialias]
        if {[my configure -type] eq {graph}} {
            dict set result visibletrackgrids {}
            dict set result visibletracklegends {}
            foreach track [$Graph track order] {
                if {![$Graph track grid $track cget -hide]} {
                    dict lappend result visibletrackgrids $track
                }
                if {![$Graph track legend $track cget -hide]} {
                    dict lappend result visibletracklegends $track
                }
            }
        }
        return $result
    }
    method GraphRendering {} {
        # Read graph-wide display values without scanning individual tracks when posting a menu.
        set title [$Graph cget -title]
        return [dict create displaytitle $title titlevisible [expr {$title ne {}}]\
                        gridvisible [expr {![$Graph grid cget -hide]}]\
                        legendvisible [expr {![$Graph legend cget -hide]}]]
    }
    method PostGraphPreferences {} {
        # Refresh this window's menu variables before posting.
        set GraphMenu(inherit) [my configure -inheritpreferences]
        set display [my GraphRendering]
        set GraphMenu(title) [dict get $display titlevisible]
        set GraphMenu(grid) [dict get $display gridvisible]
        set GraphMenu(smithgrid) [my configure -smithgrid]
        set GraphMenu(cdataformat) [my configure -cdataformat]
        set GraphMenu(units) [my configure -angleunits]
        set GraphMenu(coordinates) [my configure -datacoordinates]
        set GraphMenu(labels) [my configure -tracelabelformat]
        set GraphMenu(position) [my configure -legendposition]
        set GraphMenu(mode) [my configure -tracklegendmode]
        if {[my configure -type] eq {graph}} {
            set GraphMenu(trackposition) [my configure -tracklegendposition]
            set GraphMenu(trackresize) [my configure -trackresize]
            set GraphMenu(trackscroll) [my configure -trackscroll]
            set GraphMenu(legend) [my configure -showplotlegend]
        } else {
            set GraphMenu(legend) [dict get $display legendvisible]
        }
    }
    method Action {method args} {
        # Submit a gesture to the host, or perform it locally in a standalone plot.
        #  method - Widget operation selected by an application binding.
        #  args - Local arguments, including any graph-local identifiers.
        #
        # Returns: The operation result. A host owns the entire request, including rejection.
        if {$ActionCommand ne {}} {
            return [uplevel #0 [list {*}$ActionCommand $Path $method {*}$args]]
        }
        return [my $method {*}$args]
    }
    method EditGraphPreference {key} {
        # Route a menu edit through the same setters as a programmatic change.
        #  key - Selected menu variable.
        set option [dict get {inherit -inheritpreferences title -showplottitles legend -showplotlegend\
                                      trackposition -tracklegendposition trackresize -trackresize trackscroll\
                                      -trackscroll position -legendposition\
                                      grid -plotgrid mode -tracklegendmode labels -tracelabelformat\
                                      coordinates -datacoordinates units -angleunits\
                                      smithgrid -smithgrid cdataformat -cdataformat} $key]
        set value $GraphMenu($key)
        if {$key eq {grid}} {
            set value [expr {$value ? {on} : {off}}]
        }
        my Action configure $option $value
    }
    ### Graph appearance
    method GenerateLineStyle {index} {
        # Select a palette for the active ttk theme.
        #  index - Zero-based style index.
        #
        # Returns: The RBC pen options for this style index.
        switch [ttk::style theme use] {
            arc {
                set background light
            }
            equilux {
                set background dark
            }
            default {
                set background light
            }
        }
        return [LineStyle generate $index -background $background]
    }
    method AutoPenStyle {pen} {
        # Translate an automatic pen name into a zero-based style index.
        #  pen - Graph-local pen name.
        #
        # Returns: Pen options for a positive `autoN` suffix or an empty dictionary for other names.
        if {![regexp {^auto([1-9][0-9]*)$} $pen -> index]} {
            return {}
        }
        return [my GenerateLineStyle [expr {$index - 1}]]
    }
    method SetLineStyles {} {
        # Refresh automatic pens for the current theme and leave other named pens untouched.
        set pinned {}
        dict for {waveform fields} $WaveformOverrides {
            if {[$Graph element exists $waveform]} {
                set pen [$Graph element cget $waveform -pen]
                foreach key $fields {
                    dict lappend pinned $pen -$key
                }
            }
        }
        foreach pen [$Graph pen names auto*] {
            set style [dict remove [my AutoPenStyle $pen] {*}[dict getdef $pinned $pen {}]]
            if {[dict size $style]} {
                $Graph pen configure $pen {*}$style
            }
        }
    }
    method SetTheme {} {
        # Refresh graph colours and then restyle automatic pens.
        my SetGraphTheme
        my SetLineStyles
    }
    method SetGraphTheme {} {
        # Apply theme colours to the graph, axes, grid, legends and interactive markers.
        set theme [ttk::style theme use]
        switch $theme {
            arc {
                set fg #414b59
                set grid #dce2eb
                set guide #101010
                set accent #285fa6
                set separator #c5cbd4
                set fill #edf5ff
                set active #181c24
                set legendActiveBg #e2edfc
                set legendActiveFg #18385e
            }
            equilux {
                set fg #dddddd
                set grid #505050
                set guide #ffffff
                set accent #91caff
                set separator #686868
                set fill #25394c
                set active #ffffff
                set legendActiveBg #354f6b
                set legendActiveFg #ecf5ff
            }
            default {
                return
            }
        }
        upvar #0 ::ttk::theme::${theme}::colors palette
        set bg $palette(-bg)
        set plot $palette(-window)
        $Graph pen configure activeLine -symbol {} -color $active -linewidth 3
        # graph appearance
        $Graph configure -background $bg -foreground $fg -plotbackground $plot -highlightbackground $bg\
                -highlightcolor $accent -plotrelief flat
        # Support RBC builds predating the optional active-element stacking control.
        if {![catch {$Graph cget -markersaboveactive}]} {
            $Graph configure -markersaboveactive true
        }
        # track separators
        if {[my configure -type] eq {graph}} {
            $Graph configure -trackseparatorcolor $separator
        }
        # axes
        set axes [$Graph axis names]
        if {[llength $axes]} {
            $Graph axis configure {*}$axes -color $fg -titlecolor $fg -limitscolor $fg
        }
        # grid
        $Graph grid configure -color $grid
        # legend
        $Graph legend configure -background $plot -foreground $fg  -activebackground $legendActiveBg \
                -activeforeground $legendActiveFg -activerelief flat
        if {[my configure -type] eq {graph}} {
            foreach track [$Graph track order] {
                if {[dict exists $TrackOverrides $track localgrid]} {
                    $Graph track grid $track configure -color $grid
                }
                my StyleTrackLegend $track
            }
        }
        # interactive markers
        set title [list -foreground $accent -shadow {}]
        set line [list -outline $guide]
        set box [list -fill $fill -outline $guide]
        set text [list -foreground $guide]
        $Graphtoolbar configure -zoomtitleopts $title -zoomboxopts $line\
                -zoommarkopts $text -zoommarkboxopts $box\
                -pointeropts $line -crosshairsmarkopts $text -crosshairsmarkboxopts $box -crosshairsbarlineopts $line\
                -crosshairsopts [list -color $guide]
        # update an existing zoom title
        if {[$Graph marker exists gtbZoomTitle]} {
            $Graph marker configure gtbZoomTitle {*}$title
        }
    }
    method StyleTrackLegend {track} {
        # Copy shared legend colours and active relief to a track without changing visibility.
        #  track - Track name within the graph.
        set options {}
        foreach option {-background -foreground -activebackground -activeforeground -activerelief} {
            lappend options $option [$Graph legend cget $option]
        }
        $Graph track legend $track configure {*}$options
    }

    ### Tracks and drop targets
    method trackSizes {} {
        # Read the sizes used for native separator recording from the owning graph.
        #
        # Returns: Track names mapped to their fit weights and scroll heights.
        set sizes {}
        foreach track [$Graph track order] {
            dict set sizes $track weight [$Graph track cget $track -weight]
            # The initial measurement is layout work, independent of user gestures.
            if {![dict exists $PendingHeights $track]} {
                dict set sizes $track height [$Graph track cget $track -height]
            }
        }
        return $sizes
    }
    method SetTrackScroll {enabled} {
        # Switch the layout without touching data limits or the fitted weights.
        #  enabled - True to capture the current track extents and enable scrolling.
        set PendingHeights [dict create]
        if {!$enabled} {
            $Graph configure -tracklayout fit -trackscrollcommand {}
            pack forget $TrackScrollbar
            return
        }
        set inverted [$Graph cget -invertxy]
        $TrackScrollbar configure -orient [expr {$inverted ? {horizontal} : {vertical}}]
        foreach track [$Graph track order] {
            dict set PendingHeights $track 1
        }
        my InitializeHeights
        $Graph configure -tracklayout scroll -trackscrollcommand [list $TrackScrollbar set]
        pack $TrackScrollbar -before $Graphtoolbar -side [expr {$inverted ? {bottom} : {right}}]\
                -fill [expr {$inverted ? {x} : {y}}]
    }
    method ScheduleHeights {} {
        # Wait for RBC to process the graph's initial layout, coalescing geometry changes.
        if {[dict size $PendingHeights]} {
            set callback [namespace code {my InitializeHeights}]
            after cancel $callback
            after idle $callback
        }
    }
    method InitializeHeights {} {
        # Snapshot every fitted extent before changing any height. A new plot may only
        # have usable track rectangles on first layout. Preserve explicit edits made before then.
        if {![dict size $PendingHeights] || [winfo width $Graph] <= 1 || [winfo height $Graph] <= 1} {
            return
        }
        set layout [$Graph cget -tracklayout]
        if {$layout eq {scroll}} {
            $Graph configure -tracklayout fit
        }
        try {
            set heights {}
            foreach track [dict keys $PendingHeights] {
                lassign [$Graph track bbox $track] left top right bottom
                set extent [expr {[$Graph cget -invertxy] ? $right - $left : $bottom - $top}]
                if {$extent <= 0} {
                    return
                }
                dict set heights $track $extent
            }
            dict for {track height} $heights {
                $Graph track configure $track -height $height
            }
            set PendingHeights [dict create]
        } finally {
            if {$layout eq {scroll}} {
                $Graph configure -tracklayout scroll
            }
        }
        if {$layout eq {scroll}} {
            my Notify <<PlotWindowHeightsInitialized>> {}
        }
    }
    method TrackAppearance {track} {
        # Read effective settings from RBC and distinguish explicit choices from inheritance.
        #  track - Existing Cartesian track.
        set result {}
        foreach key {grid legend} {
            dict set result $key [expr {[$Graph track $key $track cget -hide] ? {off} : {on}}]
        }
        foreach dimension {x y} {
            dict set result grid$dimension [my axisName [$Graph track grid $track cget -map$dimension]]
        }
        dict set result legendposition [$Graph track legend $track cget -anchor]
        dict for {key value} $result {
            if {![dict exists $TrackOverrides $track $key]} {
                set value auto
            }
            dict set result ${key}policy $value
        }
        return $result
    }
    method GridAxes {track dimension} {
        # Return selectable axis names indexed by RBC ID in margin order.
        #  track - Track owning the Y axes.
        #  dimension - Shared x or local y.
        if {$dimension eq {x}} {
            set track {}
        }
        set axes [dict create]
        foreach axis [dict keys [my PropertyAxes $dimension $track]] {
            dict set axes $axis [my axisName $axis]
        }
        return $axes
    }
    method ConfigureTrack {track options} {
        # Validate grid mappings before changing sizing or local appearance.
        #  track - Existing track name.
        #  options - Option and value pairs. Each auto value clears just its own pin.
        if {$track ni [$Graph track order]} {
            return -code error "Unknown track '$track'"
        }
        set flags [dict getdef $TrackOverrides $track {}]
        set grid [dict create]
        set legend [dict create]
        set released {}
        foreach key {grid legend gridx gridy legendposition} {
            if {![dict exists $options -$key]} {
                continue
            }
            set value [dict get $options -$key]
            dict unset options -$key
            if {$value eq {auto}} {
                dict unset flags $key
            } else {
                dict set flags $key 1
            }
            switch $key {
                grid {
                    dict set grid -hide [expr {$value eq {auto} ? [$Graph grid cget -hide] : !$value}]
                }
                legend {
                    dict set legend -hide [expr {$value eq {auto} ?\
                                                         (![my configure -showplotlegend] ||\
                                                                  ([my configure -tracklegendmode] eq {global})) :\
                                                         !$value}]
                }
                legendposition {
                    if {$value eq {auto}} {
                        set value [my configure -tracklegendposition]
                    } else {
                        my ValidatePreference -tracklegendposition $value
                    }
                    dict set legend -anchor $value
                }
                gridx - gridy {
                    set dimension [string index $key end]
                    set axes [my GridAxes $track $dimension]
                    if {$value eq {auto}} {
                        set axis [lindex [dict keys $axes] 0]
                    } else {
                        set axis [my resolveAxis $value $track]
                        if {![dict exists $axes $axis]} {
                            return -code error "Invalid $key axis '$value' for '$track'"
                        }
                    }
                    set old [$Graph track grid $track cget -map$dimension]
                    if {($old ne $axis) && ([dict getdef $AxisSettings $old kind {}] eq {extra})} {
                        dict set released $old 1
                    }
                    dict set grid -map$dimension $axis
                }
            }
        }
        if {[dict size $options]} {
            $Graph track configure $track {*}$options
        }
        if {[dict size $grid]} {
            # RBC snapshots the inherited grid on the first write, even for an axis-only edit.
            $Graph track grid $track configure {*}$grid
            dict set flags localgrid 1
        }
        if {[dict size $legend]} {
            $Graph track legend $track configure {*}$legend
        }
        dict set TrackOverrides $track $flags
        my ReleaseAxes $released
        if {[dict exists $options -height]} {
            dict unset PendingHeights $track
        }
    }
    method ScrollTracks {operation amount args} {
        # Clamp the thumb position before submitting the gesture. Tk reports fractions
        # outside the trough when the pointer moves past either end during a drag.
        #  operation - Scrollbar request, moveto or scroll.
        #  amount - Absolute fraction or signed relative count.
        #  args - Units or pages for a relative request.
        if {$operation eq {moveto}} {
            set amount [expr {max(0.0, min(1.0, $amount))}]
        }
        return [my Action TrackView $operation $amount {*}$args]
    }
    method TrackView {args} {
        # Move the entire track viewport independently of axis navigation.
        #  args - Optional moveto fraction or scroll count units/pages.
        if {[llength $args]} {
            $Graph track view {*}$args
        }
        return [$Graph track view]
    }
    method TrackAt {X Y} {
        # Identify the track under a screen position, accounting for inverted axes.
        #  X - Horizontal screen coordinate.
        #  Y - Vertical screen coordinate.
        #
        # Returns: The sole track anywhere on the widget, or the track under the pointer.
        set x [expr {$X - [winfo rootx $Graph]}]
        set y [expr {$Y - [winfo rooty $Graph]}]
        set order [$Graph track order]
        if {([llength $order] == 1) && ($x >= 0) && ($x < [winfo width $Graph]) && ($y >= 0) &&\
                    ($y < [winfo height $Graph])} {
            return [lindex $order 0]
        }
        if {![$Graph inside $x $y]} {
            return
        }
        return [$Graph track identify [expr {[$Graph cget -invertxy] ? $x : $y}]]
    }
    method dropTarget {X Y} {
        # Resolve a graph destination for waveform insertion.
        #  X - Horizontal screen coordinate.
        #  Y - Vertical screen coordinate.
        #
        # A valid result can be expanded as the optional track argument to addTrace.
        # Returns: A one-item list (empty track for polar and Smith plots), or an empty list for a rejected drop.
        if {[my configure -type] ne {graph}} {
            # Polar and Smith plots accept the entire widget, including the axes.
            set x [expr {$X - [winfo rootx $Graph]}]
            set y [expr {$Y - [winfo rooty $Graph]}]
            if {($x >= 0) && ($x < [winfo width $Graph]) && ($y >= 0) && ($y < [winfo height $Graph])} {
                return [list {}]
            }
            return
        }
        set track [my TrackAt $X $Y]
        if {$track eq {}} {
            return
        }
        return [list $track]
    }
    method PostTrackMenu {tracks axes menu X Y args} {
        # Resolve the clicked track for inspection, insertion, removal and legend placement.
        #  tracks - Tracks submenu pathname.
        #  axes - Axes submenu pathname.
        #  menu - Parent menu pathname.
        #  X - Horizontal screen coordinate.
        #  Y - Vertical screen coordinate.
        #  args - Remaining arguments passed to the popup command.
        set track [my TrackAt $X $Y]
        # RBC resolves the current axis on motion. A scripted popup can be away from the pointer.
        set x [expr {$X - [winfo rootx $Graph]}]
        set y [expr {$Y - [winfo rooty $Graph]}]
        set axis {}
        if {![$Graph inside $x $y]} {
            event generate $Graph <Motion> -x $x -y $y
            set axis [$Graph axis get current]
        }
        my PopulateAxesMenu $axes $track $axis
        $tracks delete 0 end
        $tracks.add delete 0 end
        $tracks.position delete 0 end
        if {$track eq {}} {
            $tracks add command -label {No track at pointer} -state disabled
        } else {
            if {[llength [$Graph track order]] > 1} {
                $tracks add command -label $track -state disabled
            }
            set GraphMenu(localposition) [dict get [my TrackAppearance $track] legendpositionpolicy]
            dict for {anchor label} [dict merge {auto {Follow graph}} [PlotPreferences legendAnchors]] {
                $tracks.position add radiobutton -label $label -value $anchor\
                        -variable [my varname GraphMenu](localposition)\
                        -command [namespace code [list my Action ConfigureTrack $track [list -legendposition $anchor]]]
            }
            foreach side {before after} {
                $tracks.add add command -label "[string totitle $side] $track"\
                        -command [namespace code [list my Action addTrack $track $side]]
            }
        }
        if {[$tracks index end] ne {none}} {
            $tracks add separator
        }
        $tracks add command -label Properties... -state [expr {$track eq {} ? {disabled} : {normal}}]\
                -command [namespace code [list my Notify <<PlotWindowProperties>> [dict create track $track]]]
        $tracks add cascade -label {Add track} -menu $tracks.add\
                -state [expr {$track eq {} ? {disabled} : {normal}}]
        $tracks add command -label {Remove track} -command [namespace code [list my Action removeTrack $track]]\
                -state [expr {[my CanRemoveTrack $track] ? {normal} : {disabled}}]
        $tracks add cascade -label {Legend position} -menu $tracks.position\
                -state [expr {$track eq {} ? {disabled} : {normal}}]
        ::spicetracesurfer::gui::PresentMenu $menu $X $Y {*}$args
    }
    ### Axis property inspection
    method PropertyAxes {dimension track} {
        # List editable axes in menu order, including hidden slots.
        #  dimension - Shared x or local y.
        #  track - Y track on a Cartesian graph, otherwise empty.
        # Returns: A dictionary mapping RBC IDs to margins.
        set axes [dict create]
        foreach side [my AxisSides $dimension] {
            foreach axis [my MarginAxes $track $side] {
                if {($dimension eq {x}) || [dict exists $AxisSettings $axis]} {
                    dict set axes $axis $side
                }
            }
        }
        return $axes
    }
    method CheckEditableAxis {axis} {
        # Require a shared X axis or a plot-owned Y axis, including hidden slots.
        #  axis - Resolved RBC ID.
        if {([my configure -type] ne {graph}) ||\
                    (![dict exists $AxisSettings $axis] && ($axis ni [$Graph xaxis use]) &&\
                             ($axis ni [$Graph x2axis use]))} {
            return -code error "Axis '$axis' does not support property editing"
        }
    }
    method AxisSerial {axis} {
        # Distinguish successive managed axes with the same RBC name.
        #  axis - Resolved RBC ID.
        return [dict getdef $AxisSettings $axis serial 0]
    }
    method AxisFollowsName {axis} {
        # Report whether a title follows subsequent public renames.
        #  axis - Managed axis ID.
        return [dict get $AxisSettings $axis follow]
    }
    method ResetAxis {axis} {
        # Restore the editable RBC defaults and release appearance protection on automatic axes.
        #  axis - Resolved RBC ID. Placement determines the visibility of unused secondary slots.
        my CheckEditableAxis $axis
        set options [dict create min {} max {} logscale false stepsize 0]
        foreach key {descending loose showticks subdivisions rotate ticklength linewidth titlealternate} {
            dict set options $key [lindex [$Graph axis configure $axis -$key] 3]
        }
        set managed [dict exists $AxisSettings $axis]
        if {$managed} {
            set settings [dict get $AxisSettings $axis]
            set title [dict getdef $settings name {}]
            if {[dict get $settings key] eq {phase}} {
                append title " (°)"
            }
            set hidden [expr {([dict get $settings kind] eq {default}) && ([dict get $settings key] eq {}) &&\
                                      ([dict get [my axisOwnership $axis] side] in {right top}) &&\
                                      [my AxisVacant $axis]}]
        } else {
            set title {}
            set hidden [expr {$axis in [$Graph x2axis use]}]
        }
        my ConfigureAxis $axis [dict merge $options [dict create title $title hide $hidden]]
        if {$managed} {
            dict set AxisSettings $axis follow true
            dict set AxisSettings $axis edited false
        }
        return
    }
    method ConfigureAxis {axis options} {
        # Apply appearance options and a single undoable range change as one command.
        #  axis - Resolved RBC axis ID.
        #  options - Parsed editable fields without leading dashes.
        my CheckEditableAxis $axis
        if {![dict size $options]} {
            return -code error {Supply at least one axis option}
        }
        set managed [dict exists $AxisSettings $axis]
        if {[dict exists $options followname]} {
            if {!$managed || [dict exists $options title]} {
                return -code error {Use -followname only on a managed axis and separately from -title}
            }
            set follow [dict get $options followname]
            dict unset options followname
            if {$follow} {
                dict set options title [my axisName $axis]
            }
        } elseif {$managed && [dict exists $options title]} {
            set follow false
        }
        foreach key {stepsize subdivisions linewidth} {
            if {[dict exists $options $key] && ([dict get $options $key] < 0)} {
                return -code error "Expected a nonnegative value for -$key"
            }
        }
        foreach key {stepsize rotate} {
            if {[dict exists $options $key] && !isfinite([dict get $options $key])} {
                return -code error "Expected a finite number for -$key"
            }
        }
        set style [dict create]
        set before [dict create]
        set view [dict create]
        dict for {key value} $options {
            if {$key in {min max logscale}} {
                dict set view -$key $value
            } else {
                dict set before -$key [$Graph axis cget $axis -$key]
                dict set style -$key $value
            }
        }
        if {[dict size $style]} {
            $Graph axis configure $axis {*}$style
        }
        try {
            if {[dict size $view]} {
                $Graphtoolbar view set [dict create $axis $view]
            }
        } on error {message options} {
            if {[dict size $before]} {
                $Graph axis configure $axis {*}$before
            }
            return -options $options $message
        }
        if {$managed && [info exists follow]} {
            dict set AxisSettings $axis follow $follow
            dict set AxisSettings $axis title [$Graph axis cget $axis -title]
        }
        if {$managed && ([dict size $style] || [info exists follow])} {
            dict set AxisSettings $axis edited true
        }
        return
    }

    ### Public axis names
    method axisName {axis} {
        # Return the local public name, falling back to the RBC ID for an unnamed slot.
        #  axis - RBC axis ID.
        return [dict getdef $AxisSettings $axis name $axis]
    }
    method AxisDisplayName {graph axis} {
        # Resolve an autoscale menu label at post time.
        #  graph - Graph supplied by graphtoolbar.
        #  axis - RBC axis ID.
        return [my axisName $axis]
    }
    method AxisScope {track} {
        # List candidate IDs in this plot or the requested track and its shared X margins.
        #  track - Track name or empty for the entire graph.
        if {$track eq {}} {
            set axes [$Graph axis names]
            if {[my configure -type] eq {graph}} {
                # Native graph-wide Y axes do not belong to any waveform track.
                return [lsearch -all -inline -not -regexp $axes {^y2?$}]
            }
            return $axes
        }
        if {([my configure -type] ne {graph}) || ($track ni [$Graph track order])} {
            return -code error "Unknown track '$track'"
        }
        return [concat [$Graph xaxis use] [$Graph x2axis use] [my MarginAxes $track left] [my MarginAxes $track right]]
    }
    method axisReferences {{track {}} {dimension {}}} {
        # Build a lossless mapping from RBC IDs to public references.
        #  track - Optional track scope. Across tracks, repeated names fall back to IDs.
        #  dimension - Optional x or y filter for the Axis properties lists.
        set ids [my AxisScope $track]
        if {$dimension ne {}} {
            if {[my configure -type] ne {graph}} {
                error {Axis properties require a Cartesian graph}
            }
            if {$dimension eq {x}} {
                set ids [dict keys [my PropertyAxes x {}]]
            } elseif {$track eq {}} {
                set ids [list]
                foreach id [$Graph track order] {
                    lappend ids {*}[dict keys [my PropertyAxes y $id]]
                }
            } else {
                set ids [dict keys [my PropertyAxes y $track]]
            }
        }
        set counts [dict create]
        foreach id $ids {
            dict incr counts [my axisName $id]
        }
        set refs {}
        foreach id $ids {
            set name [my axisName $id]
            if {[dict get $counts $name] > 1} {
                set name $id
            }
            dict set refs $id $name
        }
        return $refs
    }
    method resolveAxis {name {track {}}} {
        # Resolve a local name or literal RBC ID, rejecting ambiguous names.
        #  name - Public reference.
        #  track - Optional track scope.
        set ids [my AxisScope $track]
        if {$name in $ids} {
            return $name
        }
        set found {}
        foreach id $ids {
            if {[my axisName $id] eq $name} {
                if {$found ne {}} {
                    return -code error "Ambiguous axis '$name': specify -track or use an axis ID"
                }
                set found $id
            }
        }
        if {$found eq {}} {
            return -code error "Unknown axis '$name'"
        }
        return $found
    }
    method AxisReserved {name} {
        # Reserve native IDs and generated ID families including future allocations.
        #  name - Proposed public name.
        return [expr {($name eq {auto}) || ($name in [$Graph axis names]) ||\
                              [regexp {^[xy](Auto|Right|Extra|Manual)[0-9]+$} $name]}]
    }
    method AxisNames {track} {
        # Include repeated track-local names when reserving a graph-wide X name.
        #  track - Empty for a graph-wide lookup or the owning Y track.
        return [lmap id [my AxisScope $track] {my axisName $id}]
    }
    method CheckAxisName {name track} {
        # Validate a new name before allocating or changing an axis.
        #  name - Proposed public name.
        #  track - Destination track or empty for a shared X axis.
        if {([string trim $name] eq {}) || [my AxisReserved $name]} {
            return -code error "Empty or reserved axis name '$name'"
        }
        if {$name in [my AxisNames $track]} {
            return -code error "Axis '$name' already exists"
        }
    }
    method SuggestedAxisName {track base} {
        # Generate a unique local name without claiming an existing manual name.
        #  track - Destination track or empty for a shared X axis.
        #  base - Quantity label or empty for a numbered manual axis.
        set names [my AxisNames $track]
        if {$base eq {}} {
            return [NameGenerator nextName $names {Axis }]
        }
        if {($base in $names) || [my AxisReserved $base]} {
            return [NameGenerator nextName $names "$base "]
        }
        return $base
    }
    method renameAxis {axis name} {
        # Change a managed axis name, preserving explicit titles and automatic routing.
        #  axis - RBC ID.
        #  name - New local name.
        # Returns: The public name.
        if {![dict exists $AxisSettings $axis]} {
            return -code error "Cannot rename unmanaged axis '$axis'"
        }
        set old [my axisName $axis]
        if {$old eq $name} {
            return $name
        }
        set placement [my axisOwnership $axis]
        if {[dict get $placement side] eq {}} {
            return -code error "Cannot rename detached axis '$axis'"
        }
        set track [dict get $placement track]
        my CheckAxisName $name $track
        set settings [dict get $AxisSettings $axis]
        if {[dict get $settings follow] && ([$Graph axis cget $axis -title] eq [dict get $settings title])} {
            $Graph axis configure $axis -title $name
            dict set AxisSettings $axis title $name
        }
        dict set AxisSettings $axis name $name
        dict set AxisSettings $axis edited true
        my Notify <<PlotWindowAxisRenamed>> [dict create axis $axis track $track old $old name $name]
        return $name
    }
    method namedView {state} {
        # Translate an RBC view snapshot to unambiguous graph-wide references.
        #  state - Dictionary keyed by RBC IDs.
        set refs [my axisReferences]
        set result [dict create]
        dict for {id settings} $state {
            dict set result [dict get $refs $id] $settings
        }
        return $result
    }

    ### Manual X and Y axes
    method AxisLabel {axis side} {
        # Build a common label for assignment and removal menus.
        #  axis - RBC axis name.
        #  side - Bottom, top, left or right margin.
        set name [my axisName $axis]
        set label "[string totitle $side] · $name"
        set title [$Graph axis cget $axis -title]
        if {($title ne {}) && ($title ne $name)} {
            append label " ($title)"
        }
        return $label
    }
    method PopulateAxesMenu {menu track axis} {
        # Rebuild the Axes cascade for this popup, retaining the normal X and Y submenus.
        #  menu - Axes submenu.
        #  track - Track at the popup position, if any.
        #  axis - RBC axis under the pointer, or empty.
        $menu delete 0 end
        set placement [my axisOwnership $axis]
        set side [dict get $placement side]
        if {$side eq {}} {
            $menu add cascade -label {X axes} -menu $menu.x
            $menu add cascade -label {Y axes} -menu $menu.y
            my PopulateAxes $menu.y $track y
            return
        }
        # A Y margin can lie outside the track's plot rectangle.
        set owner [dict get $placement track]
        $menu add command -label [my AxisLabel $axis $side] -state disabled
        $menu add separator
        $menu add command -label {Axis properties}\
                -command [namespace code [list my Notify <<PlotWindowProperties>> [dict create axis $axis]]]
        $menu add command -label Autoscale -command [namespace code [list my Action AutoscaleAxis $axis]]
        $menu add command -label {Rename axis} -command [namespace code [list my Action EditAxisName $axis]]
        $menu add command -label {Remove axis} -state [expr {[my CanRemoveAxis $axis $owner] ? {normal} : {disabled}}]\
                -command [namespace code [list my Action removeAxis $axis]]
    }
    method PopulateAxes {menu track dimension} {
        # Offer additions on either side and list the local axes with removal restrictions.
        #  menu - Graph toolbar submenu.
        #  track - Clicked track, empty for X or outside multiple tracks.
        #  dimension - Shared X or local Y margins.
        $menu delete 0 end
        $menu.properties delete 0 end
        $menu.remove delete 0 end
        $menu.rename delete 0 end
        if {$dimension eq {y}} {
            if {$track eq {}} {
                $menu add command -label {No track at pointer} -state disabled
                return
            }
            if {[llength [$Graph track order]] > 1} {
                $menu add command -label $track -state disabled
                $menu add separator
            }
        }
        dict for {axis side} [my PropertyAxes $dimension $track] {
            $menu.properties add command -label [my AxisLabel $axis $side]\
                    -command [namespace code [list my Notify <<PlotWindowProperties>> [dict create axis $axis]]]
        }
        $menu add cascade -label {Axis properties} -menu $menu.properties
        $menu add separator
        set state disabled
        foreach side [my AxisSides $dimension] {
            $menu add command -label "Add $side axis" -command [namespace code [list my Action addAxis $side $track]]
            foreach axis [my MarginAxes $track $side] {
                if {[dict exists $AxisSettings $axis]} {
                    $menu.rename add command -label [my AxisLabel $axis $side]\
                            -command [namespace code [list my Action EditAxisName $axis]]
                }
                set enabled [my CanRemoveAxis $axis $track]
                if {$enabled} {
                    set state normal
                }
                $menu.remove add command -label [my AxisLabel $axis $side]\
                        -state [expr {$enabled ? {normal} : {disabled}}]\
                        -command [namespace code [list my Action removeAxis $axis]]
            }
        }
        $menu add cascade -label {Rename axis} -menu $menu.rename
        $menu add cascade -label {Remove axis} -menu $menu.remove -state $state
    }
    method AutoscaleAxis {axis} {
        # Fit one axis in a standalone plot without a session action handler.
        #  axis - Graph-local RBC ID.
        return [$Graphtoolbar view autoscale -axes [list $axis]]
    }
    method EditAxisName {axis} {
        # Present the current name for validation and commit through the same method as the console.
        #  axis - ID selected in either axes menu.
        if {![dict exists $AxisSettings $axis]} {
            return -code error "Cannot rename unmanaged axis '$axis'"
        }
        set spec [dict create type entry title {Rename axis} label {Axis name} initial [my axisName $axis]]
        set dialog [ModalDialog $Path.renameAxis -spec $spec\
                            -applycommand [namespace code [list my Action renameAxis $axis]]]
        $dialog show
    }
    method AppendAxis {track side kind title} {
        # Attach an extra or manual axis and discard the new resource if attachment fails.
        #  track - Local track or empty for shared X axes.
        #  side - Bottom, top, left or right margin.
        #  kind - Extra or manual ownership.
        #  title - Initial display title.
        set axes [my MarginAxes $track $side]
        set prefix [expr {$side in {bottom top} ? {x} : {y}}]
        append prefix [expr {$kind eq {manual} ? {Manual} : {Extra}}]
        set axis [my NewAxis $side $prefix $kind]
        try {
            $Graph axis configure $axis -title $title
            my MarginAxes $track $side [linsert $axes end $axis]
        } on error {message options} {
            $Graph axis delete $axis
            dict unset AxisSettings $axis
            return -options $options $message
        }
        return $axis
    }
    method addAxis {side {track {}} args} {
        # Append an axis reserved for explicit waveform assignments.
        #  side - X uses bottom or top. Y uses left or right.
        #  track - Y track name. Defaults to the first track for a Cartesian graph.
        #  args - Optional display title and public name, in that order.
        # Returns: The graph-local RBC axis ID.
        if {[llength $args] > 2} {
            return -code error {Expected optional title and name}
        }
        set options [dict create]
        if {[llength $args]} {
            dict set options title [lindex $args 0]
        }
        if {[llength $args] == 2} {
            dict set options name [lindex $args 1]
        }
        return [my CreateManualAxis $side $track $options]
    }
    method CreateManualAxis {side track options} {
        # Validate ownership and distinguish an omitted title from an explicitly blank one.
        #  side - Bottom, top, left or right margin.
        #  track - Track name or empty for the default destination.
        #  options - Optional name and title fields.
        if {$side ni {bottom top left right}} {
            return -code error {Expected bottom, top, left or right}
        }
        if {$side in {bottom top}} {
            if {($track ne {}) || ([my configure -type] ne {graph})} {
                return -code error {X axes require a Cartesian plot without a track qualifier}
            }
        } elseif {[my configure -type] eq {graph}} {
            if {$track eq {}} {
                set track [lindex [$Graph track order] 0]
            }
            if {$track ni [$Graph track order]} {
                return -code error "Unknown track '$track'"
            }
        } else {
            return -code error {Axes require a Cartesian graph}
        }
        if {[dict exists $options name]} {
            set name [dict get $options name]
            my CheckAxisName $name $track
        } else {
            set name [my SuggestedAxisName $track {}]
        }
        set title [dict getdef $options title $name]
        set axis [my AppendAxis $track $side manual $title]
        set follow [expr {![dict exists $options title]}]
        dict set AxisSettings $axis name $name
        dict set AxisSettings $axis title $title
        dict set AxisSettings $axis follow $follow
        my Notify <<PlotWindowAxisAdded>> [dict create axis $axis side $side track $track title $title\
                                                   name $name follow $follow]
        return $axis
    }
    method GridUsesAxis {axis track} {
        # Check the grid mapping even when the grid is hidden.
        #  axis - RBC axis name.
        #  track - Owning track or empty for shared X axes.
        if {$track eq {}} {
            if {([$Graph grid cget -mapx] eq $axis) || ([$Graph grid cget -mapy] eq $axis)} {
                return true
            }
            foreach id [$Graph track order] {
                if {[$Graph track grid $id cget -mapx] eq $axis} {
                    return true
                }
            }
            return false
        }
        return [expr {[$Graph track grid $track cget -mapy] eq $axis}]
    }
    method CanRemoveAxis {axis track} {
        # Protect default slots, unmanaged axes and axes used by waveforms, markers or grids.
        #  axis - Candidate axis name.
        #  track - Current track or empty for shared X axes.
        if {([dict getdef $AxisSettings $axis kind {}] ni {manual extra}) || ![my AxisVacant $axis]} {
            return false
        }
        foreach marker [$Graph marker names] {
            if {([$Graph marker cget $marker -mapx] eq $axis) || ([$Graph marker cget $marker -mapy] eq $axis)} {
                return false
            }
        }
        return [expr {![my GridUsesAxis $axis $track]}]
    }
    method DetachAxis {axis track side} {
        # Detach an unused axis before asking RBC to delete it. Restore margin order on failure.
        #  axis - Registered axis name.
        #  track - Current track or empty for shared X axes.
        #  side - Current margin.
        set axes [my MarginAxes $track $side]
        my MarginAxes $track $side [lsearch -all -inline -not -exact $axes $axis]
        try {
            $Graph axis delete $axis
        } on error {message options} {
            my MarginAxes $track $side $axes
            return -options $options $message
        }
        dict unset AxisSettings $axis
    }
    method removeAxis {axis} {
        # Delete an unused additional axis after rechecking its references.
        #  axis - Graph-local name of a manual axis or an unused extra axis.
        set placement [my axisOwnership $axis]
        set track [dict get $placement track]
        set side [dict get $placement side]
        if {($side eq {}) || ![my CanRemoveAxis $axis $track]} {
            return -code error "Cannot remove axis '$axis': unknown, protected or in use"
        }
        set data [dict create axis $axis name [my axisName $axis] track $track]
        my DetachAxis $axis $track $side
        my Notify <<PlotWindowAxisRemoved>> $data
        return
    }

    ### Automatic X and Y axes
    method AxisKey {trace dimension} {
        # Classify an effective coordinate independently of its name, origin and legend format.
        #  trace - Trace supplying the samples after projection.
        #  dimension - X shares real with the base quantity. Y distinguishes real.
        # Returns: A list containing the normalized quantity and optional component.
        set quantity [string tolower [string trim [$trace configure -type]]]
        if {$quantity eq {}} {
            set quantity unknown
        }
        set representation [$trace configure -representation]
        if {($dimension eq {x}) && ($representation eq {real})} {
            return [list $quantity]
        }
        switch -- $representation {
            ph {
                if {[$trace configure -phaseunits] eq {radians}} {
                    return {phase radians}
                }
                return phase
            }
            real -
            imag -
            db {
                return [list $quantity $representation]
            }
            default {
                return [list $quantity]
            }
        }
    }
    method AxisBaseName {key} {
        # Suggest a public name once, when an automatic axis receives its first waveform.
        #  key - Quantity and optional component from AxisKey.
        lassign $key quantity component
        set title [string totitle $quantity]
        if {$component ne {}} {
            set suffix [dict get {real Real imag Imaginary db dB radians rad} $component]
            return "$title ($suffix)"
        }
        if {$quantity eq {unknown}} {
            return
        }
        return $title
    }
    method RegisterAxis {axis kind} {
        # Register only axes allocated by this window. RBC owns the waveform assignments.
        #  axis - Stable RBC name.
        #  kind - Ownership policy, default, extra or manual.
        # The graphtoolbar's -interactive preset enables only x and y at construction.
        $Graphtoolbar setAxisActiveScale [list $axis]
        dict set AxisSettings $axis [dict create kind $kind key {} title {} follow true\
                                             edited false serial [incr AxisSerial]]
    }
    method NewAxis {side prefix kind} {
        # Create a themed axis before attaching it to a margin or track.
        #  side - Initial margin, used only to hide the default right axis.
        #  prefix - Prefix for generated names within this graph.
        #  kind - Ownership policy, default, extra or manual.
        set axis [NameGenerator nextName [$Graph axis names] $prefix]
        $Graph axis create $axis -title {} -hide [expr {($kind eq {default}) && ($side eq {right})}]\
                -color [$Graph axis cget x -color] -titlecolor [$Graph axis cget x -titlecolor]\
                -limitscolor [$Graph axis cget x -limitscolor]
        try {
            my RegisterAxis $axis $kind
        } on error {message options} {
            $Graph axis delete $axis
            return -options $options $message
        }
        return $axis
    }
    method AxisSides {dimension} {
        # Return the preferred and secondary margins for dimension x or y.
        #  dimension - Coordinate being mapped.
        return [dict get {x {bottom top} y {left right}} $dimension]
    }
    method MarginAxes {track side args} {
        # Read or replace one ordered margin without disturbing its opposite.
        #  track - Local track or empty for shared X axes.
        #  side - Bottom, top, left or right margin.
        #  args - Optional replacement list of axis IDs.
        if {$track eq {}} {
            set command [dict get {bottom xaxis top x2axis} $side]
            return [$Graph $command use {*}$args]
        }
        set option [expr {$side eq {left} ? {-yaxes} : {-y2axes}}]
        if {[llength $args]} {
            return [$Graph track configure $track $option {*}$args]
        }
        return [$Graph track cget $track $option]
    }
    method AllocateAxis {trace track dimension} {
        # Reuse the matching default, claim a vacant slot or extend the less populated margin.
        #  trace - Trace supplying the quantity and representation.
        #  track - Target track or empty for shared X axes.
        #  dimension - Coordinate x or y.
        # Returns: A graph-local axis ID.
        if {$dimension eq {x}} {
            set track {}
        }
        lassign [my AxisSides $dimension] primary secondary
        set key [my AxisKey $trace $dimension]
        set available {}
        foreach side [list $primary $secondary] {
            set axes($side) [my MarginAxes $track $side]
            foreach axis $axes($side) {
                if {[dict getdef $AxisSettings $axis kind {}] ni {default extra}} {
                    continue
                }
                set assigned [dict get $AxisSettings $axis key]
                if {$assigned eq $key} {
                    return $axis
                }
                if {($assigned eq {}) && ($available eq {}) && [my AxisUnmodified $axis] && [my AxisVacant $axis]} {
                    set available $axis
                }
            }
        }
        set axis $available
        set name [my AxisBaseName $key]
        if {$name ne {}} {
            set name [my SuggestedAxisName $track $name]
        }
        set title $name
        if {$key eq {phase}} {
            append title " (°)"
        }
        if {$axis eq {}} {
            set side [expr {[llength $axes($primary)] <= [llength $axes($secondary)] ? $primary : $secondary}]
            set axis [my AppendAxis $track $side extra $title]
        } else {
            $Graph axis configure $axis -title $title -hide false
        }
        if {$name ne {}} {
            dict set AxisSettings $axis name $name
        }
        dict set AxisSettings $axis key $key
        dict set AxisSettings $axis title $title
        return $axis
    }
    method AxisVacant {axis} {
        # An unassigned default slot may already contain manually mapped waveforms.
        #  axis - Candidate automatic axis.
        foreach waveform [$Graph element names] {
            if {([$Graph element cget $waveform -mapx] eq $axis) || ([$Graph element cget $waveform -mapy] eq $axis)} {
                return false
            }
        }
        return true
    }
    method AxisUnmodified {axis} {
        # Protect appearance edits, a customized title, fixed bounds or log scale from automatic reuse.
        #  axis - Registered axis ID.
        return [expr {![dict get $AxisSettings $axis edited] &&\
                              ([$Graph axis cget $axis -title] eq [dict get $AxisSettings $axis title]) &&\
                              ([$Graph axis cget $axis -min] eq {}) && ([$Graph axis cget $axis -max] eq {}) &&\
                              ![$Graph axis cget $axis -logscale]}]
    }
    method ReleaseAxes {candidates} {
        # Recycle empty default slots and detach unused extra axes before deleting them.
        #  candidates - Dictionary keyed by axes affected by waveform deletion or failed insertion.
        if {![dict size $candidates]} {
            return
        }
        foreach waveform [$Graph element names] {
            dict unset candidates [$Graph element cget $waveform -mapx]
            dict unset candidates [$Graph element cget $waveform -mapy]
        }
        foreach marker [$Graph marker names] {
            dict unset candidates [$Graph marker cget $marker -mapx]
            dict unset candidates [$Graph marker cget $marker -mapy]
        }
        foreach axis [dict keys $candidates] {
            if {([dict getdef $AxisSettings $axis kind {}] ni {default extra}) || ![my AxisUnmodified $axis]} {
                continue
            }
            set placement [my axisOwnership $axis]
            set side [dict get $placement side]
            if {$side eq {}} {
                continue
            }
            set track [dict get $placement track]
            if {[dict get $placement kind] eq {default}} {
                $Graph axis configure $axis -title {} -hide [expr {$side in {right top}}]
                dict unset AxisSettings $axis name
                dict set AxisSettings $axis key {}
                dict set AxisSettings $axis title {}
            } elseif {![my GridUsesAxis $axis $track]} {
                my DetachAxis $axis $track $side
            }
        }
    }
    method DeleteOwnedAxes {axes} {
        # Delete only application-owned axes after RBC has detached them.
        #  axes - IDs captured before track deletion or during partial construction.
        foreach axis $axes {
            if {[dict exists $AxisSettings $axis]} {
                $Graph axis delete $axis
                dict unset AxisSettings $axis
            }
        }
    }
    method axisOwnership {axis} {
        # Combine the application lifetime policy with current RBC margin membership.
        #  axis - Graph-local RBC ID.
        # Returns: A dictionary with kind, side and track. Unmanaged and detached axes have
        # empty placement fields. Shared X axes have an empty track.
        set kind [dict getdef $AxisSettings $axis kind unmanaged]
        if {$kind ne {unmanaged}} {
            foreach side {bottom top} {
                if {$axis in [my MarginAxes {} $side]} {
                    return [dict create track {} side $side kind $kind]
                }
            }
            foreach track [$Graph track order] {
                foreach side {left right} {
                    if {$axis in [my MarginAxes $track $side]} {
                        return [dict create track $track side $side kind $kind]
                    }
                }
            }
        }
        return [dict create kind $kind side {} track {}]
    }
    method axisKey {axis} {
        # Query the automatic mapping for a single RBC axis without examining its title.
        #  axis - Axis name.
        # Returns: The assigned key or an empty list for unassigned or unmanaged axes.
        return [dict getdef $AxisSettings $axis key {}]
    }

    method addTrack {{anchor {}} {side after}} {
        # Create a track with two generated Y axes and optionally insert it beside another track.
        #  anchor - Existing track name or an empty string to append.
        #  side - Position relative to the anchor, either `before` or `after`.
        #
        # On failure the newly created track and axes are removed. Later additions use the graph's current legend
        # settings.
        #
        # Returns: The new track name or an empty string for a stale anchor.
        if {[my configure -type] ne {graph}} {
            return -code error {Tracks require a graph}
        }
        if {$side ni {before after}} {
            return -code error {Expected before or after}
        }
        set order [$Graph track order]
        if {($anchor ne {}) && ($anchor ni $order)} {
            return
        }
        my CancelMove
        set track [NameGenerator nextName $order track]
        set created [list]
        try {
            set left [my NewAxis left yAuto default]
            lappend created $left
            set right [my NewAxis right yRight default]
            lappend created $right
            $Graph track create $track -yaxes [list $left] -y2axes [list $right]
            my StyleTrackLegend $track
            $Graph track legend $track configure -anchor [my configure -tracklegendposition] -hide\
                    [expr {![my configure -showplotlegend] || ([my configure -tracklegendmode] eq {global})}]
            if {$anchor ne {}} {
                set index [lsearch -exact $order $anchor]
                if {$side eq {after}} {
                    incr index
                }
                $Graph track order [linsert $order $index $track]
            }
        } on error {message options} {
            if {[$Graph track exists $track]} {
                $Graph track delete $track
            }
            my DeleteOwnedAxes $created
            return -options $options $message
        }
        if {$Initialized} {
            my Notify <<PlotWindowTrackAdded>> [dict create track $track anchor $anchor side $side]
        }
        return $track
    }
    method CanRemoveTrack {track} {
        # Check whether the requested track can be removed safely.
        #  track - Track name within the graph.
        #
        # Returns: True for an existing track with no attached markers when another track would remain.
        if {[my configure -type] ne {graph}} {
            return 0
        }
        set order [$Graph track order]
        if {([llength $order] < 2) || ($track ni $order)} {
            return 0
        }
        foreach marker [$Graph marker names] {
            if {[$Graph marker cget $marker -track] eq $track} {
                return 0
            }
        }
        return 1
    }
    method removeTrack {track} {
        # Remove an eligible track, its plotted waveforms and all its generated Y axes.
        #  track - Track name within the graph.
        #
        # Source vectors survive removal. A missing, protected or last track is left in place.
        if {![my CanRemoveTrack $track]} {
            return
        }
        my CancelMove
        set waveforms [list]
        foreach waveform [$Graph element names] {
            if {[$Graph element cget $waveform -track] eq $track} {
                lappend waveforms $waveform
            }
        }
        my DeleteWaveforms $waveforms
        set axes [concat [my MarginAxes $track left] [my MarginAxes $track right]]
        set gridX [$Graph track grid $track cget -mapx]
        $Graph track delete $track
        dict unset PendingHeights $track
        dict unset TrackOverrides $track
        my DeleteOwnedAxes $axes
        if {[dict getdef $AxisSettings $gridX kind {}] eq {extra}} {
            my ReleaseAxes [dict create $gridX 1]
        }
        my Notify <<PlotWindowTrackRemoved>> [dict create track $track]
    }

    ### Waveform operations
    method CreateWaveformMenu {} {
        # Build the waveform context menu and record the requirements for each action.
        classvariable WaveformActions
        set menu [$Graphtoolbar addContextMenu {Selected waveforms}]
        $menu add command -label {No waveforms selected} -state disabled
        set titleIndex [$menu index end]
        $menu add separator
        set requirements [dict create]
        foreach action $WaveformActions {
            lassign $action label method number graphtype
            if {$label eq {separator}} {
                $menu add separator
                continue
            }
            if {$method in {ChangeWaveformsXAxis ChangeWaveformsYAxis ShowHidden MoveWaveformsToTrack}} {
                set child $menu.[dict get {MoveWaveformsToTrack move ShowHidden hidden\
                                                   ChangeWaveformsXAxis xaxis ChangeWaveformsYAxis yaxis} $method]
                menu $child -tearoff 0
                $menu add cascade -label $label -state disabled -menu $child
            } else {
                $menu add command -label $label -state disabled -command [namespace code [list my $method]]
            }
            dict set requirements [$menu index end] [list $number $graphtype $method]
        }
        $menu configure -postcommand [namespace code [list my PostWaveformMenu $menu $titleIndex $requirements]]
        return $menu
    }
    method PostWaveformMenu {menu titleIndex requirements} {
        # Refresh the selection label and enable actions by graph type and selection count.
        #  menu - Parent menu pathname.
        #  titleIndex - Index of the selection summary entry.
        #  requirements - Dictionary mapping menu indices to count rules, supported graph types and action methods.
        set legend [my legendState]
        set selected [dict get $legend selection]
        set count [llength $selected]
        switch $count {
            0 {
                set title {No waveforms selected}
            }
            1 {
                set title [$Graphtoolbar graph element cget [lindex $selected 0] -label]
            }
            default {
                set title "$count waveforms selected"
            }
        }
        $menu entryconfigure $titleIndex -label $title
        dict for {index requirement} $requirements {
            lassign $requirement number graphtype method
            if {$method in {MoveWaveformsToPlot ExportWaveforms}} {
                # Reserved entries have no action yet.
                set enabled false
            } elseif {[my configure -type] in $graphtype} {
                if {[string index $number end] eq {+}} {
                    set enabled [expr {$count >= [string range $number 0 end-1]}]
                } else {
                    set enabled [expr {$count == $number}]
                }
            } else {
                set enabled 0 
            }
            if {$enabled && $method in {ChangeWaveformsXAxis ChangeWaveformsYAxis}} {
                set dimension [expr {$method eq {ChangeWaveformsXAxis} ? {x} : {y}}]
                set enabled [my PopulateAxisMenu $menu.${dimension}axis $selected $dimension]
            } elseif {$enabled && $method eq {MoveWaveformsToTrack}} {
                set enabled [my PopulateMoveMenu $menu.move $selected]
            } elseif {$enabled && $method eq {ShowHidden}} {
                set enabled [my PopulateHiddenMenu $menu.hidden [dict get $legend hidden]]
            }
            $menu entryconfigure $index -state [expr {$enabled ? {normal} : {disabled}}]
        }
    }
    method CoordinatePolicy {waveform field} {
        # Read one polar or Smith override without duplicating RBC settings.
        #  waveform - Graph-local waveform name.
        #  field - Real pair coordinates, angle units, complex Smith quantity or reference impedance.
        # Returns: Empty for unsupported inputs, auto or the explicit setting.
        set type [my configure -type]
        if {($type ni {polar smith}) || (($type ne {smith}) && ($field in {cdataformat z0})) ||\
                    (($field eq {cdataformat}) && ([$Graph element cget $waveform -cdata] eq {})) ||\
                    (($field eq {datacoordinates}) && ([$Graph element cget $waveform -cdata] ne {}))} {
            return {}
        }
        if {$field in [dict getdef $WaveformOverrides $waveform {}]} {
            return [$Graph element cget $waveform -$field]
        }
        return auto
    }
    method WaveformProperties {waveform} {
        # Read current rendering values from RBC and combine them with local editing policies.
        #  waveform - Existing waveform name.
        #
        # Returns: Inspector fields for this waveform and its normal automatic pen.
        set fields [dict getdef $WaveformOverrides $waveform {}]
        set result [dict create followlabel [expr {{label} ni $fields}]]
        foreach {field key} {datacoordinates coordinatepolicy angleunits angleunitpolicy cdataformat cdataformatpolicy\
                                     z0 z0policy} {
            set policy [my CoordinatePolicy $waveform $field]
            if {$policy ne {}} {
                dict set result $key $policy
                dict set result $field [$Graph element cget $waveform -$field]
            }
        }
        set pen [$Graph element cget $waveform -pen]
        if {[regexp {^auto[1-9][0-9]*$} $pen]} {
            foreach key {color linewidth dashes symbol pixels outline fill} {
                dict set result $key [$Graph pen cget $pen -$key]
            }
            dict set result overrides [lsearch -all -inline -not -exact $fields label]
        }
        return $result
    }
    method ValidatePenField {key value} {
        # Validate a manual pen field before changing any RBC settings.
        #  key - Pen option without the leading dash.
        #  value - Proposed manual setting.
        switch -- $key {
            color -
            outline -
            fill {
                if {($key ne {fill}) || ($value ne {})} {
                    winfo rgb $Graph $value
                }
            }
            linewidth -
            pixels {
                set minimum [expr {$key eq {pixels} ? 1 : 0}]
                if {![string is integer -strict $value] || ($value < $minimum) || ($value > 32767)} {
                    return -code error "Expected an integer from $minimum to 32767 for -$key"
                }
            }
            dashes {
                if {[llength $value] > 10} {
                    return -code error {Supply at most ten dash lengths}
                }
                foreach length $value {
                    if {![string is integer -strict $length] || ($length < 1) || ($length > 255)} {
                        return -code error {Dash lengths must be integers from 1 to 255}
                    }
                }
            }
        }
    }
    method ConfigureWaveform {waveform options} {
        # Edit the waveform and normal pen, retaining only names of explicit overrides.
        #  waveform - Local waveform name.
        #  options - Parsed fields without leading dashes.
        if {[dict keys $options] eq {hideplot}} {
            my SetVisibility [list $waveform] [dict get $options hideplot]
            return
        }
        my ApplyWaveformEdits [list $waveform] $options
    }
    method ResetSelectedWaveforms {} {
        # Reset the live selection from the waveform context menu.
        my Action ResetWaveforms [lsort -unique [my selectedWaveforms]]
    }
    method ResetWaveforms {waveforms} {
        # Restore styling, visibility, coordinates and labels without changing selection.
        #  waveforms - Unique local waveform names, possibly on different tracks.
        #
        # Returns: The reset names. An empty batch emits no notification.
        if {![llength $waveforms]} {
            return
        }
        my ApplyWaveformEdits $waveforms {followlabel true hideplot false color auto linewidth auto dashes auto\
                                                  symbol auto pixels auto outline auto fill auto} true
        my Notify <<PlotWindowWaveformsReset>> [dict create waveforms $waveforms]
        return $waveforms
    }
    method ApplyWaveformEdits {waveforms options {reset false}} {
        # Prepare a complete batch before writing to RBC and roll back a failed application.
        #  waveforms - Unique local waveform names.
        #  options - Shared edit fields without leading dashes.
        #  reset - Also clear coordinate overrides on eligible waveforms in a mixed batch.
        if {![dict size $options]} {
            return -code error {Supply at least one waveform option}
        }
        if {[dict exists $options label] && [dict exists $options followlabel]} {
            return -code error {Supply -label and -followlabel separately}
        }
        set uses [dict create]
        if {[dict size [dict remove $options label followlabel hideplot datacoordinates angleunits cdataformat z0]]} {
            foreach name [$Graph element names] {
                dict incr uses [$Graph element cget $name -pen]
            }
        }
        set plans [dict create]
        foreach waveform $waveforms {
            set edits $options
            if {$reset} {
                foreach field {datacoordinates angleunits cdataformat z0} {
                    if {[my CoordinatePolicy $waveform $field] ne {}} {
                        dict set edits $field auto
                    }
                }
            }
            dict set plans $waveform [my PrepareWaveformEdit $waveform $edits $uses]
        }
        set undo [dict create]
        try {
            dict for {waveform plan} $plans {
                lassign $plan pen style changes
                foreach target [list pen element] name [list $pen $waveform] edits [list $style $changes] {
                    if {![dict size $edits]} {
                        continue
                    }
                    set previous [dict create]
                    foreach key [dict keys $edits] {
                        dict set previous $key [$Graph $target cget $name $key]
                    }
                    lappend undo [list $Graph $target configure $name {*}$previous]
                    $Graph $target configure $name {*}$edits
                }
            }
            if {[dict exists $options hideplot]} {
                my SetVisibility $waveforms [dict get $options hideplot]
            }
        } on error {message details} {
            foreach command [lreverse $undo] {
                if {[catch {{*}$command} failure]} {
                    append message "\nRollback failed for [lindex $command 3]: $failure"
                }
            }
            return -options $details $message
        }
        dict for {waveform plan} $plans {
            set fields [lindex $plan 3]
            if {[llength $fields]} {
                dict set WaveformOverrides $waveform [lsort $fields]
            } else {
                dict unset WaveformOverrides $waveform
            }
        }
        return
    }
    method PrepareWaveformEdit {waveform options uses} {
        # Resolve one edit without changing the graph or override policy.
        #  waveform - Local waveform name.
        #  options - Parsed fields.
        #  uses - Current number of waveforms per normal pen for style edits.
        #
        # Returns: Pen name, pen changes, waveform changes and new override names.
        if {![$Graph element exists $waveform]} {
            return -code error "Unknown waveform '$waveform'"
        }
        set pen {}
        set style {}
        set fields [dict getdef $WaveformOverrides $waveform {}]
        set changes {}
        if {[dict exists $options label] || [dict exists $options followlabel]} {
            set fields [lsearch -all -inline -not -exact $fields label]
            if {[dict getdef $options followlabel false]} {
                set trace [::spicetracesurfer::Trace findByVector [lindex [my waveformVectors $waveform] 1]]
                if {$trace eq {}} {
                    return -code error {The Y vector has no trace for automatic labelling}
                }
                dict set changes -label [TraceLabel $trace [my configure -tracelabelformat]]
            } else {
                lappend fields label
                if {[dict exists $options label]} {
                    dict set changes -label [dict get $options label]
                }
            }
        }
        foreach field {datacoordinates angleunits cdataformat z0} {
            if {![dict exists $options $field]} {
                continue
            }
            if {[my CoordinatePolicy $waveform $field] eq {}} {
                return -code error "Option -$field is unavailable for this waveform"
            }
            set fields [lsearch -all -inline -not -exact $fields $field]
            set value [dict get $options $field]
            if {$value eq {auto}} {
                set value [my configure -$field]
            } else {
                my ValidatePreference -$field $value
                lappend fields $field
            }
            dict set changes -$field $value
        }
        set edits [dict remove $options label followlabel hideplot datacoordinates angleunits cdataformat z0]
        if {[dict size $edits]} {
            set pen [$Graph element cget $waveform -pen]
            set defaults [my AutoPenStyle $pen]
            if {![dict size $defaults]} {
                return -code error {Editing requires an automatic waveform pen}
            }
            if {[dict get $uses $pen] > 1} {
                return -code error {Cannot edit a pen shared by multiple waveforms}
            }
            dict for {key value} $edits {
                set fields [lsearch -all -inline -not -exact $fields $key]
                if {$value eq {auto}} {
                    set value [dict get $defaults -$key]
                } else {
                    my ValidatePenField $key $value
                    lappend fields $key
                }
                dict set style -$key $value
            }
        }
        return [list $pen $style $changes $fields]
    }
    method EditWaveform {} {
        # Request inspection of exactly one selected waveform.
        set selected [my selectedWaveforms]
        if {[llength $selected] == 1} {
            my Notify <<PlotWindowProperties>> [dict create waveform [lindex $selected 0]]
        }
    }
    method PopulateMoveMenu {menu waveforms} {
        # Offer tracks in display order, excluding no-op moves from activation.
        #  menu - Track submenu.
        #  waveforms - Current selection, possibly spanning multiple tracks.
        $menu delete 0 end
        set tracks [$Graph track order]
        foreach track $tracks {
            set moving [my MovingWaveforms $waveforms $track]
            $menu add command -label $track -state [expr {[llength $moving] ? {normal} : {disabled}}]\
                    -command [namespace code [list my Action MoveWaveformsToTrack $waveforms $track]]
        }
        return [expr {[llength $tracks] > 1}]
    }
    method MovingWaveforms {waveforms track} {
        # Return only the waveforms that need a new local Y mapping.
        #  waveforms - Requested waveform names.
        #  track - Destination track.
        if {([my configure -type] ne {graph}) || ($track ni [$Graph track order])} {
            return -code error "Unknown Cartesian track '$track'"
        }
        return [lmap waveform $waveforms {
            if {[$Graph element cget $waveform -track] eq $track} {
                continue
            }
            set waveform
        }]
    }
    method WaveformAxes {waveforms dimension} {
        # Find the margins common to all requested waveforms.
        #  waveforms - Nonempty list of waveform IDs in this graph.
        #  dimension - Shared x or local y.
        # Returns: Axis IDs mapped to sides, empty for unsupported plots or mixed-track Y selections.
        if {[my configure -type] ne {graph}} {
            return
        }
        set track {}
        if {$dimension eq {y}} {
            set track [$Graph element cget [lindex $waveforms 0] -track]
            foreach waveform $waveforms {
                if {[$Graph element cget $waveform -track] ne $track} {
                    return
                }
            }
        }
        set axes [dict create]
        foreach side [my AxisSides $dimension] {
            foreach axis [my MarginAxes $track $side] {
                dict set axes $axis $side
            }
        }
        return $axes
    }
    method AutoMapping {waveform dimension} {
        # Test the mapping policy without caching RBC axis IDs.
        #  waveform - Existing waveform name.
        #  dimension - x or y.
        return [expr {![dict exists $ManualMappings $waveform $dimension]}]
    }
    method PopulateAxisMenu {menu waveforms dimension} {
        # Offer an automatic policy and the axes common to the selected waveforms.
        #  menu - Destination submenu.
        #  waveforms - Selected waveform names.
        #  dimension - x or y.
        $menu delete 0 end
        set axes [my WaveformAxes $waveforms $dimension]
        if {![dict size $axes]} {
            return false
        }
        set current [lsort -unique [lmap waveform $waveforms {
            if {[my AutoMapping $waveform $dimension]} {
                set policy auto
            } else {
                set policy [$Graph element cget $waveform -map$dimension]
            }
            set policy
        }]]
        dict for {axis side} [dict merge $axes {auto {}}] {
            if {$axis eq {auto}} {
                $menu add separator
                set label Automatic
            } else {
                set label [my AxisLabel $axis $side]
            }
            set state [expr {$current eq [list $axis] ? {disabled} : {normal}}]
            $menu add command -label $label -state $state\
                    -command [namespace code [list my Action ChangeWaveformsAxis $waveforms\
                                                      [dict create $dimension $axis]]]
        }
        return true
    }
    method ChangeWaveformsAxis {waveforms mapping} {
        # Validate all margins before remapping any waveform. X may span several tracks.
        #  waveforms - Waveform names in the current graph.
        #  mapping - Dictionary from x and/or y to a resolved ID or auto.
        if {![llength $waveforms]} {
            return
        }
        set names [$Graph element names]
        foreach waveform $waveforms {
            if {$waveform ni $names} {
                return -code error "Unknown waveform '$waveform'"
            }
        }
        dict for {dimension axis} $mapping {
            set axes [my WaveformAxes $waveforms $dimension]
            if {![dict size $axes] || (($axis ne {auto}) && ![dict exists $axes $axis])} {
                return -code error "[string toupper $dimension] axis '$axis' must belong to the same graph or track\
                        as every selected waveform"
            }
        }
        if {![my ApplyMappings $waveforms $mapping]} {
            return
        }
        my Notify <<PlotWindowWaveformsAxisChanged>> [dict create waveforms $waveforms mapping $mapping]
        return $waveforms
    }
    method ApplyMappings {waveforms mapping {inputs {}} {options {}} {destination {}}} {
        # Apply both coordinates as one edit. Restore earlier waveforms on a rejected RBC change.
        #  waveforms - Validated waveform names.
        #  mapping - Dimensions to change, each with an axis ID or auto.
        #  inputs - Effective traces supplied when refreshing one waveform after a source change.
        #  options - Coordinate vector updates for that same waveform.
        #  destination - For a move, change track and local Y mapping in one RBC call.
        set policies $ManualMappings
        set previous [dict create]
        set hidden [dict create]
        set allocated [dict create]
        set release [dict create]
        try {
            foreach waveform $waveforms {
                set changes $options
                set undo [list]
                if {$destination ne {}} {
                    lappend changes -track $destination
                    lappend undo -track [$Graph element cget $waveform -track]
                }
                dict for {dimension target} $mapping {
                    set old [$Graph element cget $waveform -map$dimension]
                    if {$target eq {auto}} {
                        if {[dict exists $inputs $dimension]} {
                            set trace [dict get $inputs $dimension]
                        } elseif {($destination eq {}) && [my AutoMapping $waveform $dimension]} {
                            continue
                        } else {
                            set vector [$Graph element cget $waveform -${dimension}data]
                            set trace [::spicetracesurfer::Trace findByVector $vector]
                            if {$trace eq {}} {
                                return -code error "Cannot resolve the $dimension trace of '$waveform'"
                            }
                        }
                        set track {}
                        if {$dimension eq {y}} {
                            set track $destination
                            if {$track eq {}} {
                                set track [$Graph element cget $waveform -track]
                            }
                        }
                        set target [my AllocateAxis $trace $track $dimension]
                        dict set allocated $target 1
                        if {[dict exists $policies $waveform $dimension]} {
                            dict unset policies $waveform $dimension
                            if {![dict size [dict get $policies $waveform]]} {
                                dict unset policies $waveform
                            }
                        }
                    } else {
                        dict set policies $waveform $dimension 1
                    }
                    if {$target eq $old} {
                        continue
                    }
                    if {[$Graph axis cget $target -hide]} {
                        dict set hidden $target 1
                        $Graph axis configure $target -hide false
                    }
                    lappend changes -map$dimension $target
                    lappend undo -map$dimension $old
                    dict set release $old 1
                }
                if {[llength $changes]} {
                    $Graph element configure $waveform {*}$changes
                    dict set previous $waveform $undo
                }
            }
        } on error {message opts} {
            dict for {waveform undo} $previous {
                $Graph element configure $waveform {*}$undo
            }
            foreach axis [dict keys $hidden] {
                $Graph axis configure $axis -hide true
            }
            my ReleaseAxes $allocated
            return -options $opts $message
        }
        set changed [expr {[dict size $previous] || ($ManualMappings ne $policies)}]
        set ManualMappings $policies
        my ReleaseAxes $release
        return $changed
    }
    method MoveWaveformsToPlot {} {
        # Reserve the action for moving waveforms between plots. This callback currently does nothing.
        return
    }
    method MoveWaveformsToTrack {waveforms track} {
        # Preserve shared X mappings, pens and selection while reallocating local Y axes.
        #  waveforms - Waveforms in this plot.
        #  track - Destination track name.
        set moving [my MovingWaveforms $waveforms $track]
        if {[llength $moving]} {
            my ApplyMappings $moving {y auto} {} {} $track
            my Notify <<PlotWindowWaveformsMoved>> [dict create waveforms $moving track $track]
        }
        return $moving
    }
    method ExportWaveforms {} {
        # Reserve the selected waveform export action. This callback currently does nothing.
        return
    }
    method HideWaveforms {} {
        # Capture the targets before hiding clears their active state.
        my Action SetVisibility [my selectedWaveforms] true
    }
    method PopulateHiddenMenu {menu hidden} {
        # List hidden waveforms even when there is no selection. IDs distinguish duplicate labels.
        #  menu - Show hidden submenu.
        #  hidden - Hidden names at posting time.
        # Returns: True when at least one waveform can be restored.
        $menu delete 0 end
        if {![llength $hidden]} {
            return false
        }
        $menu add command -label {Show all} -command [namespace code [list my Action SetVisibility $hidden false]]
        $menu add separator
        foreach waveform $hidden {
            set label [$Graph element cget $waveform -label]
            $menu add command -label "$waveform · $label"\
                    -command [namespace code [list my Action SetVisibility [list $waveform] false]]
        }
        return true
    }
    method SetVisibility {waveforms hidden} {
        # Coordinate curve visibility, legend relief and activation through graphtoolbar.
        #  waveforms - Graph-local names, possibly spanning several tracks.
        #  hidden - True to hide, false to restore hidden curves to normal.
        # Returns: Only names whose visibility changed.
        set previous [dict create]
        foreach waveform $waveforms {
            set state [$Graphtoolbar legend state $waveform]
            if {($state eq {hidden}) != !!$hidden} {
                dict set previous $waveform $state
            }
        }
        set target [expr {$hidden ? {hidden} : {normal}}]
        set undo [list]
        try {
            dict for {waveform state} $previous {
                lappend undo [list $Graphtoolbar legend state $waveform $state]
                $Graphtoolbar legend state $waveform $target
            }
        } on error {message options} {
            foreach command [lreverse $undo] {
                if {[catch {{*}$command} failure]} {
                    append message "\nRollback failed for [lindex $command 3]: $failure"
                }
            }
            return -options $options $message
        }
        return [dict keys $previous]
    }
    method ClearSelectedWaveforms {} {
        # Submit the context menu request to clear the waveform selection.
        my Action clearSelection
    }
    method RemoveSelectedWaveforms {} {
        # Capture the selection before deletion changes it.
        my Action RemoveWaveforms [lsort -unique [my selectedWaveforms]]
    }
    method RemoveWaveforms {waveforms} {
        # Delete waveforms and notify observers after a successful command.
        #  waveforms - Graph-local waveform names.
        my DeleteWaveforms $waveforms
        if {[llength $waveforms]} {
            my Notify <<PlotWindowWaveformsRemoved>> [dict create waveforms $waveforms]
        }
    }
    method waveformVectors {waveform} {
        # Return the logical coordinate and waveform vector names for either RBC binding.
        #  waveform - Graph-local waveform name.
        if {[my configure -type] in {polar smith}} {
            set samples [$Graph element cget $waveform -cdata]
            if {$samples ne {}} {
                return [list [$Graph element cget $waveform -param] $samples]
            }
        }
        return [list [$Graph element cget $waveform -xdata] [$Graph element cget $waveform -ydata]]
    }
    method vectorWaveforms {owners {source {}}} {
        # Capture dependencies before RBC loses any vector commands.
        #  owners - Loaded vectors mapped to their trace objects.
        #  source - Optional source that must own at least one coordinate.
        #
        # Returns: Both known traces and whether X follows Y's associated axis.
        set waveforms [dict create]
        foreach waveform [$Graph element names] {
            lassign [my waveformVectors $waveform] coordinate samples
            set x [dict getdef $owners $coordinate {}]
            set y [dict getdef $owners $samples {}]
            # A projected coordinate belongs to calculation even when its input is a file.
            if {($source ne {}) && (($x eq {}) || ([$x configure -source] ne $source)) &&\
                        (($y eq {}) || ([$y configure -source] ne $source))} {
                if {$x eq {}} {
                    continue
                }
                set input [$x projectionInput]
                if {($input eq {}) || ([$input configure -source] ne $source)} {
                    continue
                }
            }
            if {($x ne {}) || ($y ne {})} {
                set follow false
                if {($x ne {}) && ($y ne {}) && [my FollowsAxis $waveform]} {
                    set axis [$y configure -axis]
                    set follow [expr {($axis eq $x) || (($axis ne {}) && ([$x projectionInput] eq $axis) &&\
                                                                ([dict get [$x configure -projection] operation] eq\
                                                                         [$y configure -axisrepresentation]) &&\
                                                                ([$x configure -phaseunits] eq\
                                                                         [$y configure -axisphaseunits]))}]
                }
                dict set waveforms $waveform [list $x $y $follow]
            }
        }
        return $waveforms
    }
    method refreshSourceWaveforms {waveforms} {
        # Keep compatible waveforms in place and release unusable ones through the normal pen cleanup.
        #  waveforms - Snapshot returned by vectorWaveforms before the source was reloaded.
        set removed [list]
        dict for {waveform binding} $waveforms {
            if {![my RefreshWaveform $waveform {*}$binding]} {
                lappend removed $waveform
            }
        }
        my DeleteWaveforms $removed
    }
    method RefreshWaveform {waveform x y follow} {
        # Reconnect only coordinates whose vector command changed.
        #  waveform - Existing RBC waveform name.
        #  x - Original horizontal trace, or empty for a vector outside this source.
        #  y - Original vertical trace, or empty for a vector outside this source.
        #  follow - Whether the original X trace was the Y trace's associated axis.
        #
        # Returns: False when an input disappeared or no longer matches the waveform binding.
        if {$follow} {
            if {![info object isa object $y] || ([$y configure -axisstatus] ne {valid})} {
                return false
            }
            set x [$y configure -axis]
        } elseif {![my FollowsAxis $waveform]} {
            # A reload can change the length of either member of an independent pair.
            if {![info object isa object $y] || ([$y axisStatus $x] ne {valid})} {
                return false
            }
        }
        set options [list]
        set fields {-xdata -ydata}
        set types {real real}
        if {([my configure -type] in {polar smith}) && ([$Graph element cget $waveform -cdata] ne {})} {
            set fields {-param -cdata}
            set types {real complex}
        }
        foreach trace [list $x $y] option $fields numeric $types {
            if {$trace eq {}} {
                continue
            }
            if {![info object isa object $trace] || ([$trace configure -numtype] ne $numeric)} {
                return false
            }
            set vector [$trace getVector]
            if {[$Graph element cget $waveform $option] ne $vector} {
                lappend options $option $vector
            }
        }
        if {[my configure -type] eq {graph}} {
            set mapping {}
            foreach dimension {y x} trace [list $y $x] {
                if {($trace ne {}) && [my AutoMapping $waveform $dimension]} {
                    dict set mapping $dimension auto
                }
            }
            my ApplyMappings [list $waveform] $mapping [dict create x $x y $y] $options
        } elseif {[llength $options]} {
            $Graph element configure $waveform {*}$options
        }
        return true
    }
    method removeVectorWaveforms {owners} {
        # Remove dependent waveforms as part of a source edit, without issuing another user action.
        #  owners - Dictionary keyed by the vector commands that will be released.
        my DeleteWaveforms [dict keys [my vectorWaveforms $owners]]
    }
    method DeleteWaveforms {waveforms} {
        # Delete the requested waveforms and release unused automatic pens and axes.
        #  waveforms - List of waveform names in this plot.
        if {![llength $waveforms]} {
            return
        }
        if {$MoveState ne {}} {
            foreach waveform [dict get $MoveState waveforms] {
                if {$waveform in $waveforms} {
                    my CancelMove
                    break
                }
            }
        }
        set pens [dict create]
        set axes [dict create]
        foreach waveform $waveforms {
            if {[dict size $AxisSettings]} {
                dict set axes [$Graph element cget $waveform -mapx] 1
                dict set axes [$Graph element cget $waveform -mapy] 1
            }
            set pen [$Graph element cget $waveform -pen]
            if {[regexp {^auto[1-9][0-9]*$} $pen]} {
                dict set pens $pen 1
            }
        }
        $Graph element delete {*}$waveforms
        foreach waveform $waveforms {
            dict unset WaveformOverrides $waveform
            dict unset ManualMappings $waveform
        }
        my ReleaseAxes $axes
        foreach waveform [$Graph element names] {
            dict unset pens [$Graph element cget $waveform -pen]
        }
        foreach pen [dict keys $pens] {
            $Graph pen delete $pen
        }
        my SelectionChanged
    }
    method clearSelection {} {
        # Return all active legend entries in this graph to their normal state.
        foreach waveform [my selectedWaveforms] {
            $Graphtoolbar legend state $waveform normal
        }
    }

    ### Trace insertion and labels
    method refreshTraceLabels {args} {
        # Rebuild labels from live Y trace ownership without changing the local format.
        #  args - Optional vector ownership dictionary shared by the calling panel.
        #
        # Returns: Number of changed labels.
        return [my UpdateTraceLabels [my configure -tracelabelformat] {*}$args]
    }
    method UpdateTraceLabels {format args} {
        # Relabel recognised waveforms that still follow their Y trace.
        #  format - Label format to apply.
        #  args - Optional ownership snapshot from the panel.
        #
        # Returns: Number of changed labels.
        set waveforms [$Graph element names]
        if {[llength $args] > 1} {
            return -code error {Expected at most one vector ownership dictionary}
        }
        if {[llength $args]} {
            set owners [lindex $args 0]
        } elseif {[llength $waveforms]} {
            set owners [::spicetracesurfer::Trace vectorOwners]
        }
        set changed 0
        foreach waveform $waveforms {
            if {{label} in [dict getdef $WaveformOverrides $waveform {}]} {
                continue
            }
            set vector [lindex [my waveformVectors $waveform] 1]
            if {![dict exists $owners $vector]} {
                continue
            }
            set label [TraceLabel [dict get $owners $vector] $format]
            if {[$Graph element cget $waveform -label] ne $label} {
                $Graph element configure $waveform -label $label
                incr changed
            }
        }
        return $changed
    }
    method addTrace {trace {track {}}} {
        # Insert a trace using its associated axis and the window's current label format.
        #  trace - Trace to plot.
        #  track - Destination track for a Cartesian graph.
        #
        # Returns: Created waveform name.
        set status [$trace configure -axisstatus]
        if {$status ne {valid}} {
            return -code error -errorcode [list SPICETRACESURFER AXIS $status]\
                    "Cannot plot '[$trace configure -name]' with axis status '$status'"
        }
        set label [TraceLabel $trace [my configure -tracelabelformat]]
        return [my addWaveform $label [$trace configure -axis] $trace $track]
    }
    method FollowsAxis {waveform} {
        # Return whether changes to the associated trace axis should update this waveform.
        #  waveform - Graph-local waveform name.
        return [expr {![dict exists $ManualMappings $waveform xvector]}]
    }
    method addWaveform {label xTrace yTrace {track {}} {follow true}} {
        # Create an RBC waveform using a new automatic pen and two trace vectors.
        #  label - Literal display label.
        #  xTrace - Trace supplying the X vector.
        #  yTrace - Trace supplying the Y vector.
        #  track - Destination track. Omission selects the first track.
        #  follow - False for an explicit X vector, even if it equals the configured axis.
        #
        # Cartesian lines always use automatic decimation.
        # Resolve both axes after loading both vectors. A failed insertion releases the new
        # pen and any unused automatic axis.
        # Returns: The result of the RBC waveform creation command.
        foreach input [list $xTrace $yTrace] {
            if {($input ne {}) && [$input configure -stale]} {
                return -code error -errorcode {SPICETRACESURFER TRACE STALE} {Cannot plot a stale calculation}
            }
        }
        if {[my configure -type] eq {graph}} {
            set order [$Graph track order]
            if {$track eq {}} {
                set track [lindex $order 0]
            } elseif {$track ni $order} {
                return -code error "Unknown track '$track'"
            }
        } elseif {$track ne {}} {
            return -code error {Tracks require a Cartesian graph}
        }
        set xVec [$xTrace getVector]
        set yVec [$yTrace getVector]
        set waveform [NameGenerator nextName [$Graph element names] line]
        set pen [NameGenerator nextName [$Graph pen names] auto]
        set mapping [list]
        set allocated [dict create]
        $Graph pen create $pen {*}[my AutoPenStyle $pen]
        try {
            if {[my configure -type] eq {graph}} {
                lappend mapping -track $track -decimate auto
                foreach dimension {y x} trace [list $yTrace $xTrace] {
                    set axis [my AllocateAxis $trace $track $dimension]
                    dict set allocated $axis 1
                    lappend mapping -map$dimension $axis
                }
            }
            if {[my configure -type] in {polar smith} && [$yTrace configure -numtype] eq {complex}} {
                set coordinates [list -cdata $yVec -param $xVec]
            } else {
                set coordinates [list -x $xVec -y $yVec]
                if {[my configure -type] in {polar smith}} {
                    lappend coordinates -datacoordinates [my configure -datacoordinates]
                }
            }
            if {[my configure -type] in {polar smith}} {
                lappend coordinates -angleunits [my configure -angleunits]
            }
            if {[my configure -type] eq {smith}} {
                lappend coordinates -z0 [my configure -z0]
                if {[$yTrace configure -numtype] eq {complex}} {
                    lappend coordinates -cdataformat [my configure -cdataformat]
                }
            }
            $Graph element create $waveform -label $label {*}$coordinates -pen $pen {*}$mapping
        } on error {message options} {
            $Graph pen delete $pen
            my ReleaseAxes $allocated
            return -options $options $message
        }
        if {!$follow} {
            dict set ManualMappings $waveform xvector 1
        }
        my Notify <<PlotWindowTraceAdded>> [dict create waveform $waveform trace $yTrace axis $xTrace track $track]
        return $waveform
    }

    ### Selection
    method SelectionChanged {} {
        # Reconcile queued legend changes and waveform removal with the current selection.
        set current [my selectedWaveforms]
        if {$current ne $Selection} {
            set Selection $current
            my Notify <<PlotWindowSelectionChanged>> [dict create waveforms $Selection]
        }
    }
    method legendState {} {
        # Read the two disjoint name lists from the live graph in one pass.
        # Returns: Selection and hidden waveforms in graph enumeration order.
        set result [dict create selection {} hidden {}]
        foreach waveform [$Graph element names] {
            switch -- [$Graphtoolbar legend state $waveform] {
                active {
                    dict lappend result selection $waveform
                }
                hidden {
                    dict lappend result hidden $waveform
                }
            }
        }
        return $result
    }
    method selectedWaveforms {} {
        # Return the active waveforms in graph enumeration order.
        return [dict get [my legendState] selection]
    }
    method hiddenWaveforms {} {
        # Return the hidden waveforms in graph enumeration order.
        return [dict get [my legendState] hidden]
    }
    method ToggleWaveformSelection {waveform} {
        # Switch one legend entry between active and normal states.
        #  waveform - Graph waveform name.
        if {[$Graphtoolbar legend state $waveform] eq {active}} {
            $Graphtoolbar legend state $waveform normal
        } else {
            $Graphtoolbar legend state $waveform active
        }
    }
    method SetClickSelect {enabled} {
        # Reuse the Ctrl-click gesture without intercepting Shift-pan or graph controls.
        #  enabled - Enable selection with an unmodified primary click.
        set tag [namespace current]::traceSelect
        if {$enabled} {
            bind $tag <ButtonPress-1> [namespace code {
                if {!(%s & 1) && [my SelectionArea %x %y]} {
                    focus $Graph
                    my PressWaveform %x %y
                    break
                }
            }]
        } else {
            bind $tag <ButtonPress-1> {}
        }
    }
    method SelectionArea {x y} {
        # Leave legends, axes and resize handles to the graphtoolbar.
        #  x - Graph-local horizontal pixel.
        #  y - Graph-local vertical pixel.
        if {![$Graph inside $x $y]} {
            return 0
        }
        set boxes [list [$Graph extents legend]]
        if {[my configure -type] eq {graph}} {
            if {[$Graph track separator $x $y] ne {}} {
                return 0
            }
            foreach track [$Graph track order] {
                lappend boxes [$Graph track legend $track bbox]
            }
        }
        foreach box $boxes {
            if {[llength $box]} {
                lassign $box left top width height
                if {$x >= $left && $x < $left+$width && $y >= $top && $y < $top+$height} {
                    return 0
                }
            }
        }
        return 1
    }
    method PressWaveform {x y} {
        # Defer Ctrl-click until release when the graph supports track moves.
        #  x - Graph-local horizontal pixel.
        #  y - Graph-local vertical pixel.
        my CancelMove
        set hit {}
        if {[$Graph element closest $x $y info -halo 10 -interpolate yes]} {
            set hit $info(name)
        }
        if {($hit ne {}) && ([my configure -type] eq {graph}) && ([llength [$Graph track order]] > 1)} {
            focus $Graph
            my BeginMove $hit [list $x $y]
        } elseif {$hit ne {}} {
            my Action ToggleWaveformSelection $hit
        } elseif {[llength [my selectedWaveforms]]} {
            my Action clearSelection
        }
    }
    method BeginMove {waveform {origin {}}} {
        # Capture the selection once, without changing it.
        #  waveform - Grabbed visible waveform.
        #  origin - Optional press coordinates for mouse threshold detection.
        if {([my configure -type] ne {graph}) || ([llength [$Graph track order]] < 2)} {
            return -code error {A move requires multiple tracks}
        }
        if {($waveform ni [$Graph element names]) || ($waveform in [my hiddenWaveforms])} {
            return -code error "Expected a visible waveform, got '$waveform'"
        }
        my CancelMove
        set waveforms [my selectedWaveforms]
        if {$waveform ni $waveforms} {
            set waveforms [list $waveform]
        }
        set state [expr {$origin eq {} ? {dragging} : {pending}}]
        set MoveState [dict create state $state waveform $waveform waveforms $waveforms track {} origin $origin]
        return [my MoveInfo]
    }
    method MoveInfo {} {
        # Expose semantic drag state without widget coordinates.
        return [dict remove $MoveState origin]
    }
    method MovePointer {x y release} {
        # Consume only motions and releases owned by this gesture, even after Ctrl is released.
        #  x - Graph-local horizontal pixel.
        #  y - Graph-local vertical pixel.
        #  release - True on button release.
        if {($MoveState eq {}) || ([dict get $MoveState origin] eq {})} {
            return
        }
        try {
            if {[dict get $MoveState state] eq {pending}} {
                lassign [dict get $MoveState origin] x0 y0
                if {max(abs($x-$x0),abs($y-$y0)) < 5} {
                    if {$release} {
                        set waveform [dict get $MoveState waveform]
                        my CancelMove
                        my Action ToggleWaveformSelection $waveform
                    }
                    return -code break
                }
                dict set MoveState state dragging
            }
            set track [my TrackAt [expr {[winfo rootx $Graph]+$x}] [expr {[winfo rooty $Graph]+$y}]]
            my PreviewMove $track $x $y
            if {$release} {
                my FinishMove
            }
        } on error {message options} {
            my CancelMove
            puts stderr $message
        }
        return -code break
    }
    method PreviewMove {track {x {}} {y {}}} {
        # Draw four thin edges so traces beneath the preview remain visible.
        #  track - Drop destination or empty outside a track.
        #  x - Optional pointer X position.
        #  y - Optional pointer Y position.
        if {[dict getdef $MoveState state {}] ne {dragging}} {
            error {No active waveform drag}
        }
        set count 0
        if {$track ne {}} {
            set count [llength [my MovingWaveforms [dict get $MoveState waveforms] $track]]
        }
        dict set MoveState track $track
        if {!$count} {
            my ClearMovePreview
            return [my MoveInfo]
        }
        lassign [$Graph track bbox $track] left top right bottom
        set width [expr {$right-$left}]
        set height [expr {$bottom-$top}]
        if {$x eq {}} {
            set x $left
            set y $top
        }
        set color [ttk::style lookup SplitlayoutLeaf.TFrame -focuscolor {} #3285d1]
        foreach edge {top bottom left right} px [list $left $left $left [expr {$right-2}]]\
                py [list $top [expr {$bottom-2}] $top $top] w [list $width $width 2 2] h [list 2 2 $height $height] {
            set bar $Graph.move$edge
            if {![winfo exists $bar]} {
                frame $bar -background $color
            }
            place $bar -x $px -y $py -width $w -height $h
        }
        set label $Graph.movehint
        if {![winfo exists $label]} {
            ttk::label $label -padding 4 -relief solid
        }
        set noun [expr {$count == 1 ? {waveform} : {waveforms}}]
        $label configure -text "Move $count $noun to $track"
        place $label -x [expr {max(0,min($x+14,[winfo width $Graph]-[winfo reqwidth $label]))}]\
                -y [expr {max(0,min($y+14,[winfo height $Graph]-[winfo reqheight $label]))}]
        return [my MoveInfo]
    }
    method ClearMovePreview {} {
        # Release transient decorations, including on unmap and destruction.
        foreach part {top bottom left right hint} {
            destroy $Graph.move$part
        }
    }
    method CancelMove {} {
        # Abandon any pending click or active move without altering selection.
        if {[info exists MoveState] && $MoveState ne {}} {
            set MoveState {}
            my ClearMovePreview
        }
        return
    }
    method FinishMove {} {
        # Commit only a valid destination through the same operation as the submenu.
        set state $MoveState
        my CancelMove
        if {[dict getdef $state track {}] eq {}} {
            return {}
        }
        return [my Action MoveWaveformsToTrack [dict get $state waveforms] [dict get $state track]]
    }
}
