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

        ### GUI source layout

        Load `guiClasses.tcl` to register the GUI without starting Tk. It contains shared helpers and
        sources the widget files. [DataPanel] lives in `dataPanel.tcl`. [PlotsPanel] and [PlotWindow]
        share `plots.tcl`. The measurement classes and [CursorTable] share `cursors.tcl`.
        The [Session] controller lives in `session.tcl`. [PlotPreferences] is a shared mixin defined
        here in `guiClasses.tcl` before either plot widget is loaded.
        All application ensembles, including `editor`, are registered in `guiCommands.tcl`.

        ### Ownership and identity

        [Session] coordinates the Inspector, Plots panel, Console, Script editor, Cursor measurements
        and Activity log in the outer splitlayout.
        [PlotsPanel] owns a second splitlayout for plot tabs and panes. Keep cross-panel decisions in the
        session. For example, [DataPanel] reports a context request and the session asks the plots panel
        for destinations when it builds the menu.

        The toolbar, status bar, plot, panel and preferences classes accept a dot-prefixed pathname through their class-level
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
        | Tree drag          | `data draginfo`                       | `data dragcancel`, `data inserttrace`                |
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

        **Dropping traces into text.** Drag a trace from Data onto the active script or the
        editable part of the console. The release position chooses the gap between characters,
        including on wrapped lines. A steady caret previews that gap in the editor or console
        using the native text cursor. Leaving editable text or cancelling restores its previous
        position. On release the cursor follows the inserted lookup. Dropping on a
        selection keeps the surrounding text. A drop never runs the script or loads RAW samples.
        Prompt text and previous output are protected. Escape or `data dragcancel` cancels a drag.

        To reach hidden code, hold the dragged trace just inside the top or bottom edge of
        the script text. Scrolling starts after a short pause and speeds up closer to the edge.
        With word wrap off, the left and right edges scroll long lines horizontally. A corner
        can scroll both ways. The preview and `data draginfo` follow the text under the pointer
        even when the mouse is still. Move back toward the centre to stop scrolling and fine-tune
        the position. Releasing inserts the lookup there. Cancelling leaves the new view in place
        and restores the original text cursor. The console does not auto-scroll during a trace drag.

        Selected traces appear in tree order, separated by spaces. One Undo removes the whole
        insertion in the editor. A time or frequency trace can be inserted without an X axis.
        The existing axis and freshness checks still apply to graph drops.

        | Destination | Example for a RAW trace |
        |---|---|
        | Script editor by default or evaluator prompt | `[trace tran.raw plot0 v(vdd)]` |
        | Application prompt | `[trace vector {tran.raw plot0 v(vdd)}]` |
        | Script editor with full qualification or a custom console namespace | `[::app::trace vector {tran.raw plot0 v(vdd)}]` |

        The short form is for evaluator scripts. For a script that runs in either context,
        enable **Preferences → Script editor → Use fully qualified trace lookups on drop**
        or run `prefs set -editorFullTrace true`. This affects future editor insertions.
        The console follows its active namespace independently. CSV columns and calculated
        results omit the RAW plot component, for example `[trace calculation scaled]`.

        Use `data inserttrace target index path` to insert at a Tk text index and return
        the inserted text. Use `insert` for the caret, `end` to append, or `limit` for the
        beginning of the console draft. With `-multiple true`, supply an ordered list of paths.
        A failed lookup leaves the document unchanged. While dragging over writable text,
        `data draginfo` includes `target` (`editor` or `console`) and `index`.

        ```tcl
        set source [data open test/tran.raw]
        set path [list $source plot0 v(vdd)]
        panel show {Script editor}
        editor new
        editor set {set voltage }
        data inserttrace editor end $path
        editor evaluate evaluator
        ```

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
        | `editor editname tab`                        | Visible script tab without a file   | `editor rename`        |
        | `tab editname tab`                           | Visible tab                         | `tab rename`           |
        | `plot editname plot`                         | Visible docked or floating header   | `plot rename`          |
        | `axis editname plot axis ?-track track?`     | Managed axis                        | `axis rename`          |

        Tree name editors reveal Data and scroll to the row. For a plot on another tab, select
        its tab first. Specify a track when several Y axes share a name. Opening or cancelling an
        editor produces no recording. Tree and axis callbacks submit accepted values through
        `Execute`. Splitlayout reports committed tab and pane titles through its change events.

        #### Inline names

        The five inline editors share these session commands. They also work after starting an
        edit with the mouse. The modal axis dialog and the Properties sheet have separate lifetimes.

        | Command                     | Behaviour                                                             |
        |-----------------------------|-----------------------------------------------------------------------|
        | `session nameedit`          | Return `kind`, `target` and `draft`, or an empty dictionary when idle |
        | `session namedraft ?name?`  | Read or replace the current entry without submitting it               |
        | `session commitname ?name?` | Submit replacement text or the current entry when omitted             |
        | `session cancelname`        | Discard pending text. Safe when idle                                  |

        The kind is `source`, `trace`, `editor`, `tab` or `plot`. The target is the committed source name,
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
        | Cursor     | Position, attachment, name, mode, lock and appearance  | `cursor move`, `cursor attach`, `cursor configure` |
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

        #### Choosing colours

        Click the swatch beside a waveform's line colour, symbol outline or symbol fill,
        or beside a measurement cursor's guide colour. The same [ColorPicker] uses the
        current application theme on Windows and Linux. Double-click the text to type
        directly in the table. Hover over a swatch to read a value in a narrow column.

        Choose a hue on the vertical strip. Drag across the large square to adjust saturation
        and up or down to adjust brightness. You can also click a preset, edit the red,
        green and blue channels (0 to 255), or type a Tk colour name or hexadecimal value.
        Compare **Current** and **New** before pressing **OK**. Cancel or Escape discards
        the draft. Invalid colours leave the form open for correction.

        **Auto** restores automatic waveform styling or follows the graph foreground for a
        cursor. **Inherit** returns the cursor to its global guide colour. **Hollow** clears
        the symbol fill and displays a slash in the swatch. These buttons appear only for
        fields that support them. The `colors` dictionary in `session propertyinfo` maps
        each available special value to its caption.

        ```tcl
        set p {Plot 1}
        session properties waveform $p line1
        session pickcolor color
        dialog draft #27ac8c
        dialog accept
        session pickcolor fill
        dialog draft {}
        dialog accept
        ```

        Use `session pickcolor outline` for the symbol outline. For a cursor, run
        `session properties cursor $p cursor1` followed by `session pickcolor color`.
        The picker uses the normal `waveform configure` or `cursor configure` command
        on acceptance. Only a successful change enters the recording. Opening the picker,
        previewing a colour and cancelling it leave the plot unchanged.

        #### Driving the property editor

        Use these commands to inspect or operate the same sheet as the user. Inspection resolves
        pending changes without switching pages. A rename updates the address immediately. With no
        live target, both the address and the field list are empty.

        | Command                            | Result or action                                                |
        |------------------------------------|-----------------------------------------------------------------|
        | `session propertytarget`           | Current arguments for `session properties`, including any track |
        | `session propertylist`             | Field keys in display order, including read-only rows           |
        | `session propertyinfo field`       | Row label, committed value, editability, choices and edit state |
        | `session pickcolor field`          | Open the themed picker for a colour field                        |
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
        target. The button appears for plots, editable axes and waveforms on all three plot types
        and for measurement cursors.
        The inspector stays on the same target even if the selection changes.

        | Target   | Command          | Restored settings                               | Preserved state                            |
        |----------|------------------|-------------------------------------------------|--------------------------------------------|
        | Plot     | `plot reset`     | Session plot preferences and crosshair defaults | Name, inheritance flag, axes and waveforms |
        | Cursor   | `cursor reset`   | Inheritance of all visual settings              | Position, attachment, name, mode and pairs |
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

        ### Activity log

        Choose **View → Activity log**, click the message or counts at the bottom of the main window or run
        `log show`. The pane starts hidden and first opens in its own window. Use its dock button
        to place it below the console, or drag it to another edge of the main layout. Closing
        the pane keeps collecting messages. Reopening restores its last position during this session.
        The application status bar stays visible when the console is hidden or floating. TkCon's own
        context and cursor indicators follow the console and its `-showstatusbar` setting.
        Clicking the application status bar raises the log and acknowledges notifications. No message opens
        the log automatically. The console retains its usual error display and clickable stack.

        Drag the horizontal divider above the details to give a long message more room. The list
        absorbs changes in window height. With the log visible, use `log sashpos` to read the divider
        position or `log sashpos 150` to place it 150 pixels below the top of the list.

        The severity and category selectors filter the display. Select a row to inspect the complete
        message, metadata and any stack trace. **Copy** copies the selection or all matching entries
        if nothing is selected. **Save** writes all matching entries as UTF-8 text. **Clear** discards
        the entire history, including rows excluded by the current filter, and resets the counters.
        The history lives in memory until the session closes. Review file paths and exception details
        before sharing an exported log.

        ```tcl
        log show
        panel dock {Activity log}
        panel hide {Activity log}
        panel show {Activity log}
        panel undock {Activity log}
        log filter -level warn -category source
        log selection
        log copy
        log save sources.log
        log filter -level debug -category all
        log status
        log acknowledge
        ```

        Use `log entries` for structured data. The query ignores the display filter and returns entries
        oldest first. `-limit` takes the last matching entries. Each dictionary contains a session-local
        `id`, a `timestamp` in milliseconds since the Unix epoch, `level`, `category`, `message` and
        a `details` dictionary. The viewer displays local time. `log save` refuses to overwrite an
        explicitly named file unless given `-force`. Omitting the filename opens the save dialog.
        Pass a list of matching IDs to `log selection` to select rows and reveal the last one.
        Use `log selection {}` to clear it and `log selection` to query it.

        ```tcl
        log notice {Sweep completed} -details [dict create points 501 durationMs 83]
        log warn {Result contains gaps}
        foreach row [log entries -level warn -limit 10] {
            puts [dict get $row message]
        }
        log entries -category user
        log save activity.log -force
        log clear
        ```

        Both the application and evaluator expose `log`. User messages use category `user`.
        `log error` and `log critical` write messages without raising Tcl exceptions.
        `log entries -level warning` accepts the longer spelling of `warn` as does `log filter`.
        Use the canonical `warn` for preferences and writing messages.

        #### Severity and notification policy

        Thresholds include the selected level and all higher levels. Choose the lowest severity
        that describes the outcome. The two higher Tcllib levels, alert and emergency, are reserved.

        | Level | When to use it | Status bar lifetime when enabled |
        | --- | --- | --- |
        | debug | Internal decisions, projection creation and diagnostic context | 3 seconds |
        | info | Routine successful work such as adding a group of waveforms | 3 seconds |
        | notice | Significant completion such as loading a source, running a script or exporting a plot | 5 seconds |
        | warn | A recoverable consequence or rejected edit, such as losing an axis during reload | 8 seconds |
        | error | A requested operation failed and the application can continue | Until acknowledged or superseded |
        | critical | Continued operation or data integrity is at risk after recovery failed | Until acknowledged or superseded |

        A lower severity cannot displace a more severe notification while it is visible.
        Warning and error counts include collected messages even when the message threshold is
        higher. Critical messages count as errors. Counts persist after temporary feedback expires.
        `log acknowledge` resets the counters and message without clearing history.

        **Preferences → Activity log** uses the same fields as `prefs set`. Save preferences to
        retain them across launches. Entries filtered out during collection cannot be recovered.

        | Option | Default | Effect |
        | --- | --- | --- |
        | `-logLevel` | info | Minimum severity retained by Tcllib logger |
        | `-logNotifyLevel` | notice | Minimum retained severity to display in the status bar |
        | `-logMaxEntries` | 5000 | Retain the newest 1 to 1000000 entries, trimming immediately |
        | `-logAutoScroll` | true | Follow newly displayed rows |

        ```tcl
        prefs set -logLevel info -logNotifyLevel info -logMaxEntries 2000 -logAutoScroll false
        prefs get -key logLevel
        prefs save
        ```

        #### Logging conventions for new features

        [Session] owns one [ActivityHistory] service backed by Tcllib `logger` 0.9.5 or later.
        The standalone image includes it. [ActivityLog] in `activityLog.tcl` presents the history.
        [StatusBar] in `statusBar.tcl` owns the notification timer and counts. [Toolbar] in
        `toolbar.tcl` owns the navigation buttons and icons. [Session] resolves focus and routes commands.
        Keep collection independent of Tk. Use the existing categories below when adding operations.

        | Category | Typical outcomes |
        | --- | --- |
        | session | Startup, shutdown, tab lifecycle and background failures |
        | source | RAW and CSV open, reload, rename, removal and lost waveforms |
        | trace | Calculated results, publication, axis reassignment and fallback |
        | plot | Plots, tracks, axes and waveform batches |
        | evaluation | Completed scripts, selections and interactive Tcl exceptions |
        | editor | File open, save and deliberately discarded edits |
        | export | Completed output files and export failures |
        | preferences | Settings changes, persistence and invalid startup values |
        | record | Recorder start, stop, clear and written scripts |
        | user | Messages explicitly submitted through the log ensemble |

        For each new feature, decide which result a user can act on. Emit it once at the shared
        implementation after a successful commit. Use a completion event if both the native gesture
        and command reach that event. Use `my Log` in Session or `Call $session Log` in a command
        handler. Preserve the original result, Tcl return options and recording behaviour.

        ```tcl
        set details [dict create plot $title count [llength $names]]
        my Log info plot "Added [llength $names] waveforms to $title" $details
        ```

        - Aggregate a selection into one entry. Include names, counts, elapsed milliseconds or output
          paths where useful. Keep additional fields in `details` and avoid logging whole scripts,
          vector values, credentials or command arguments.
        - Report unexpected losses separately at warn level. A script may publish results before a
          later error. Keep those completed entries and omit the script success message.
        - Preserve intentional `catch` handling. Command errors propagate to their caller. Record errors
          when displayed by the GUI, interactive console or background handler. A command invoked
          directly by a Tcl script can handle or explicitly log its own error. Ordinary stderr output
          and stdout do not create entries.
        - Keep cancellation, draft typing, queries, selection, cursor movement, zoom, pan, scrolling,
          rearrangement and focus changes silent. Never feed automatic reporting back through the
          recorder or recursively log the log viewer's operations.
        - Add regression tests for the command and GUI path, an unsuccessful or cancelled operation,
          and the number of messages for a batch. Update this category table, command help and the
          relevant feature section together.

        ### Script editor

        Choose **View → Script editor** or run `panel show {Script editor}`. The editor starts hidden.
        Its initial position is to the right of the Console. Move it, undock it or hide it like any other
        panel. Hiding the pane preserves every script. Use `panel focus {Script editor}` to focus the
        selected script. Each tab has its own text frame, selection, cursor, scroll position, search
        bar and undo history. The tab strip uses splitlayout independent frames. Changing tabs
        switches frames without placing the text widgets inside native notebook pages.
        [ScriptEditor] and its per-tab [ScriptDocument] are defined together in `scriptEditor.tcl`.
        The editor uses `-tabclosevalcommand` to check for unsaved changes and `-tabeditvalcommand`
        to limit inline renaming to scripts without files. It removes a document from its registry
        when splitlayout reports a completed `deletetab` operation.

        **File** provides New (Ctrl+N), Open (Ctrl+O), Save (Ctrl+S), Save As (Ctrl+Shift+S)
        and Close (Ctrl+W). New creates a blank tab. Opening a script selects the existing tab for
        that path, including its unsaved edits, or adds a tab. As with RAW sources, the first
        `run.tcl` keeps its name. Another file with the same name uses the shortest unused suffix,
        such as `other/run.tcl`. Save As updates the label and refuses to overwrite another open
        document. Double-click a tab without a file to give it a unique, nonblank title.

        `editor tabs` lists the labels in display order. `editor current` returns the selected
        label. Editing, searching, evaluating, `editor filename` and `editor modified` refer to
        the selected script. Direct operations work with the pane hidden. To open the inline
        entry or invoke a gesture, show the editor first. Both drag endpoints must be visible.
        Use `editor tabscroll left` or `editor tabscroll right` to scroll without selecting.

        | Action | Direct command | Visible control |
        |---|---|---|
        | Add with + | `editor new` | `editor gesture add` |
        | Click a tab | `editor selecttab A` | `editor gesture select A` |
        | Drag B before A | `editor movetab B A -side before` | `editor gesture move B A -side before` |
        | Double-click A | `editor rename A Sweep` | `editor gesture rename A` then `session commitname Sweep` |
        | Close with × | `editor close A` | `editor gesture close A` |

        Both move commands default to `-side after`. `editor editname A` opens the same inline
        entry as a double-click. Return commits and Escape cancels. For example, to prepare
        two scripts and edit a draft title from the console, start with unused labels.

        ```tcl
        panel show {Script editor}
        editor rename [editor new] Setup
        editor rename [editor new] Sweep
        editor movetab Sweep Setup -side before
        editor editname Sweep
        session namedraft {AC sweep}
        session commitname
        ```

        The status bar shows the tab title, an asterisk for unsaved edits, and the current line and
        column. `editor close` defaults to the selected tab and returns false on cancellation.
        Closing the last script leaves a fresh blank tab. Closing the session checks every
        modified script, including hidden tabs, when enabled. Choose Save, Discard or Cancel to
        keep editing. Open reads UTF-8. Save preserves the byte order mark, the first line-ending
        convention and the presence of a final newline. New files use LF. An explicit
        `editor saveas path` replaces the destination without a file chooser.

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
        `editorCurrent`, `editorWrap` and `editorFullTrace`. For example, `prefs set -editorTabWidth 2 -editorWrap true`.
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
        view crosshairs $p 180 120
        view crosshairs $p info
        view crosshairs $p clear
        ```

        Select by resolved waveform name to keep recordings independent of plot size. Manual
        crosshair placement uses the existing mode and marker styles without moving the system pointer. Motion
        or a mode change returns control to the mouse. Info reports the nearest hit for closest
        mode. Placement and clearing are transient. Recordings capture configuration changes.
        The former `view cursor`, `view cursorinfo` and `view clearcursor` commands have been
        removed. Use the three positional forms of `view crosshairs` shown above.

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
        The application query `trace vector $path` accepts one path list. It resolves through
        the same evaluator, preserving dependency and axis tracking inside `derive`.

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
        | Cursor script dialog            | Session applies the accepted draft    | cursor row or callback add or configure  |
        | Measurement sheet column menu   | CursorTable through GuiAction          | cursor edits and directed pair commands  |
        | Cursor drag and cursor menus    | PlotAction with coordinates or IDs     | cursor move or selected cursor command   |
        | Click selection and clearing    | PlotAction with hit test result        | waveform select or clear                 |
        | Ctrl+drag or Move to track      | PlotAction with resolved targets       | waveform move                            |
        | Selected waveforms menu         | PlotAction with explicit waveforms     | waveform axis, reset, hide, show, remove |
        | Source or result name           | RenameItem from either editor          | data rename or trace rename              |
        | Trace axis                      | SetTraceAxis from dialog or inspector  | trace axis                               |
        | File and calculated result menu | Session callbacks with live paths      | data reload/remove or trace remove       |
        | Tree toolbar                    | DataPanel prefix with live fold state  | data expand or collapse                  |
        | Add to graph with X vector      | AddWithX on chooser acceptance         | waveform add with -xvector               |
        | Plot destination or drop        | PlotTrace with resolved destination    | waveform add                             |
        | Trace drop into text            | InsertTrace with resolved text index   | None, interface edit only                |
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

        ### Confirming destructive actions

        The main menu, window close button, context menus, plot header and tab close buttons
        use the same confirmation settings as their commands. All six settings default to true.
        Change them in Preferences or with `prefs set`. Save the preferences to carry them into
        the next session.

        | Preferences section | Option | Command |
        | --- | --- | --- |
        | General | `-confirmSessionClose` | `session close ?-force?` |
        | Script editor | `-editorConfirmClose` | `editor close ?tab? ?-force?` |
        | Data | `-confirmSourceRemoval` | `data remove source ?-force?` |
        | Data | `-confirmTraceRemoval` | `trace remove path ?-force?` |
        | Plots → General | `-confirmTabRemoval` | `tab remove tab ?-force?` |
        | Plots → General | `-confirmPlotRemoval` | `plot remove plot ?-force?` |

        **Don't ask again** starts unchecked. Check it and approve the action to disable only
        the matching preference. This also saves that one setting for the next launch, preserving
        other saved values and leaving unrelated session edits unsaved. With `-noconfig` the
        change lasts for this session. To restore a prompt, enable it in Preferences and choose
        **Save as defaults**. Cancel, Escape, closing the question and `-force` leave settings alone.

        On the editor prompt, both Save and Discard can turn off future questions. This disables
        future save prompts, so closing a modified script will discard its changes. A cancelled
        Save As or a failed save leaves the preference unchanged. During shutdown, all modified
        tabs still get their own question and the change applies only after all are accepted.

        `dialog remember` reads the checkbox. Use `dialog remember true` to check it before
        `dialog answer yes`. The `remember` field of `dialog info` reports the same state.
        The recorder keeps the approved action with `-force` and omits the preference change.

        Removing a file source leaves the file on disk. Removing a calculated trace can lose a
        result held only in memory. Deleting a plot tab asks once for the tab and all its plots,
        including detached and hidden plots. Hiding a pane keeps its contents and needs no decision.

        When closing a session, the editor asks about each modified document first, including
        background tabs. If these questions are enabled and at least one document is modified,
        they replace the general session question. Cancel or a cancelled Save As keeps the session
        and all tabs open. Any files already saved remain saved. Disabling `-editorConfirmClose`
        allows unsaved edits to be discarded. The session question still applies independently.

        Append `-force` to skip the questions for one command. In particular, `session close -force`
        discards every unsaved script. Busy checks and layout constraints still apply. Cancelled
        removals return 0 and leave the recording unchanged. Successful removals return an empty
        string and are recorded with `-force` for unattended replay.

        ```tcl
        prefs set -confirmPlotRemoval false
        prefs set -confirmTabRemoval true
        data remove sample.csv -force
        ```

        Confirmation dialogs wait for a decision. Cancel has initial focus. Escape and the window
        close button cancel. A scheduled callback can inspect `dialog info` and respond with
        `dialog answer yes`, `dialog answer no` or `dialog answer cancel`. Yes activates the named
        action. No means Discard on a Save prompt and cancels a two-button question. The existing
        `dialog accept` and `dialog cancel` commands also work. Use `-force` for unattended scripts.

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
        | `dialog remember ?boolean?`             | Read or set the optional checkbox on choices or prompts    |
        | `dialog draft ?value?`                  | Read or replace text or the complete list of selected keys |
        | `dialog select key`                     | Replace the selection with one key                         |
        | `dialog toggle key`                     | Toggle one key, respecting the selection mode              |
        | `dialog selectall`                      | Select all visible keys in multiple mode                   |
        | `dialog clear`                          | Clear visible keys in multiple mode or the single choice   |
        | `dialog answer response`                 | Respond to a confirmation                                 |
        | `dialog accept`                         | Run the OK callback and close on success                   |
        | `dialog cancel`                         | Discard the form without applying it. Safe when idle       |

        For confirmations, `type` is `confirmation` and `notext` names the optional Discard button.
        `dialog info` returns `type`, `title`, `label`, `draft`, `message`, `oktext` and `canceltext`.
        A colour form reports `type` as `color` and its draft as a literal colour or policy.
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
        Closing the application does not save pending settings. An accepted **Don't ask again**
        request writes only its own setting, even during shutdown. A later **Save as defaults**
        replaces the saved settings with the current session's committed values.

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

        ### Measurement cursors

        A cursor stores a Cartesian X coordinate or a position on a polar or Smith trajectory. Its ID
        survives renaming the cursor, renaming the plot, docking and changing tabs. Each plot has
        its own ID sequence, with no fixed cursor limit. Destroying the plot releases its cursors.
        New cursors are visible by default. The mouse crosshairs and
        `view crosshairs` remain independent.

        In the application console, open the example transient data and measure two positions
        inside the first waveform's sweep. In an evaluator script use `::app::cursor`.

        ```tcl
        set p {Plot 1}
        set src [data open test/tran.raw]
        set w [waveform add $p [list $src plot0 v(vdd)]]
        set a [cursor add $p -waveform $w -x 1e-9 -name Start]
        set b [cursor add $p -waveform $w -x 2e-9 -name End -autopair true]
        set pair [lindex [cursor pair list $p] 0]
        cursor pair values $p $pair
        cursor move $p $a 1.5e-9
        cursor value $p $a y
        ```

        #### Cursor preferences

        Open **Preferences → Cursors** or use `prefs set`. These settings belong to the user
        profile. The plot still owns the individual cursors, pairs and scripts.

        | Preference | Default | Effect |
        | --- | --- | --- |
        | `cursorMode` | `linear` | Interpolate or use `nearest` to snap new cursors to samples. |
        | `cursorAutoPair` | true | Create a directed pair when the cursor count reaches two. |
        | `cursorShowLabels` | true | Show cursor names at the selected guide ends. |
        | `cursorShowPoints` | true | Mark waveform readings with dots. |
        | `cursorLabelPosition` | `top` | Cartesian labels at the `top` or `bottom` of each track. |
        | `cursorChartLabelPosition` | `topright` | Polar and Smith guide ends, one of `topleft`, `topright`, `bottomleft`, `bottomright`. |
        | `cursorColorMode` | `fixed` | Use the fixed colour or assign a `sequence` by creation order. |
        | `cursorColor` | `auto` | Fixed guide and tag colour. Automatic colour follows the graph foreground. |
        | `cursorDashes` | `auto` | Automatic pattern is solid when locked and dashed otherwise. |
        | `cursorPointSize` | 10 | Font size of waveform dots in points, from 1 to 48. |
        | `cursorLineWidth` | 1 | Guide width in pixels, from 1 to 10. |
        | `cursorGrabRadius` | 5 | Grab radius for each guide, from 0 to 30 pixels. |
        | `cursorFormat` | `%.*g` | Numeric display format for built-in table measurements. |
        | `cursorDigits` | 9 | Precision from 1 to 17 for `.*` formats and `engineering`. |
        | `cursorFollowDrag` | true | Select the dragged cursor's plot in the visible table. |

        The first two settings apply when adding a cursor with the mouse or a command.
        They leave existing cursors and pairs unchanged. Use `-mode` and `-autopair` on
        `cursor add` to override them for one addition. Recordings include both effective
        options so replay uses the original sampling and pairing decisions. The other
        settings apply immediately across all plots, respecting local overrides.
        Table formatting leaves script results, command queries, sample indices and clipboard data unchanged.

        In **Preferences → Cursors**, select a number format or type a single Tcl floating-point
        conversion. The supported conversions are `f`, `e`, `E`, `g` and `G`. Width and precision can
        each contain up to two digits. A precision of `.*` uses `cursorDigits`. Fixed precision in the
        format takes precedence. Complex measurements use the same format for both components.

        | Format | Display of 0.0000123456 |
        | --- | --- |
        | `%.7f` | 0.0000123 |
        | `%.3e` | 1.235e-05 |
        | `eng:%.3f` | 12.346e-06 |

        Engineering notation uses a multiple of three for the exponent. The application accepts
        `engineering` as shorthand for `eng:%.*f`. Use `eng:` with a fixed-point conversion to specify
        decimal places independently. Rounding a mantissa to 1000 advances the exponent by three.

        **Choose…** opens the themed colour picker beside the fixed colour sample. The equivalent
        command is `prefs pickcolor -cursorColor` while Preferences is open. Use `dialog draft`,
        `dialog accept` or `dialog cancel` as in the Inspector. Accepting the picker changes only
        the draft. Apply or OK commits the preferences. The fixed colour is retained while the
        sequence is selected. Each plot has its own sequence, with separate light and dark palettes.
        Renaming or deleting a cursor leaves other colours stable. The palette repeats after 256 IDs.

        ```tcl
        prefs set -cursorMode nearest -cursorAutoPair false
        prefs set -cursorLineWidth 2 -cursorDigits 6
        set digits [prefs get -key cursorDigits]
        ```

        #### Individual cursor properties

        Right-click a graph and choose **Cursors → cursor name → Properties...** or
        right-click a cursor column in the measurement table and choose **Properties...**.
        Both open the Inspector for that plot and cursor ID. Renaming the cursor or plot
        keeps the sheet pinned. Removing the cursor clears the sheet.

        Edit **Requested X** to move an unlocked cursor. This is the requested coordinate
        even when sampling snaps to a different X. **Attachment** accepts a waveform ID,
        `free` or `-all`. A single waveform supplies the X axis. Detach or select all
        waveforms to choose a shared X axis yourself. The remaining measurement controls
        change the name, visibility, lock and sampling mode.

        | Local option | Global preference | Accepted values |
        | --- | --- | --- |
        | `-labelposition` | `cursorLabelPosition` or `cursorChartLabelPosition` | The positions for this plot type |
        | `-colormode` | `cursorColorMode` | `fixed` or `sequence` |
        | `-color` | `cursorColor` | Tk colour or `auto` for the graph foreground in fixed mode |
        | `-linewidth` | `cursorLineWidth` | 1 to 10 pixels |
        | `-dashes` | `cursorDashes` | `auto`, `solid`, `dashed`, `dotted`, `dashdot` |
        | `-showlabel` | `cursorShowLabels` | Boolean |
        | `-showpoints` | `cursorShowPoints` | Boolean |
        | `-pointsize` | `cursorPointSize` | 1 to 48 points for the dot font |

        Omitted appearance options follow the current global preferences. The sheet marks
        these rows **(inherited)**. An explicit value pins that field even if it matches the
        current default. Select or type `inherit` to return one field to its global setting.
        An explicit `auto` selects the graph foreground or the lock-dependent pattern even
        if the global preference specifies a different colour or pattern. The guide and
        name tag share a colour. Dots retain their waveform colours.

        ```tcl
        set p {Plot 1}
        set id [cursor add $p -x 1.5e-9 -name Reference -color #e59037]
        session properties cursor $p $id
        cursor configure $p $id -linewidth 3 -dashes dotted -showpoints false
        cursor configure $p $id -labelposition bottom -colormode fixed -color #e59037
        cursor configure $p $id -colormode inherit -labelposition inherit
        set width [cursor configure $p $id -linewidth]
        set pinned [dict get [cursor info $p $id] overrides]
        cursor configure $p $id -linewidth inherit
        cursor reset $p $id
        ```

        `cursor configure` reports effective values. The `overrides` dictionary in
        `cursor info` contains only explicit appearance settings. **Reset to defaults**
        and `cursor reset` restore inheritance for all appearance fields. They preserve the
        measurement definition, pairs, rows and callbacks. Recordings replay the edits
        and resets, so inherited fields follow the receiving session's preferences.

        #### Cartesian cursor overlays and gestures

        Visible cursors draw a guide and name on each Cartesian track. A coloured dot marks
        each valid reading on its own waveform. Hiding a waveform suppresses its dot while
        keeping its readings available to scripts. In all-waveforms mode the guide stays at
        the requested X, so snapped dots can lie on either side of it.

        | Gesture | Effect | Command |
        | --- | --- | --- |
        | Ctrl+Shift+click a waveform | Add a cursor attached to that waveform | `cursor add $p -x $x -waveform $w` |
        | Ctrl+Shift+click empty plot space | Add a free cursor on the primary X axis | `cursor add $p -x $x` |
        | Drag a guide or its label with button 1 | Preview the reading and commit at release | `cursor move $p $a $x` |
        | Escape during a drag | Restore the original reading | No command recorded |
        | Right-click a different waveform, choose Cursors, the cursor name and Attach to | Follow the new waveform and its X axis | `cursor attach $p $a $w` |
        | Cursors, Add on all waveforms | Read the primary X group at the pointer | `cursor add $p -x $x -all` |
        | Cursor submenu, All waveforms or Detach | Change the attachment on the current axis | `cursor attach $p $a -all` or `cursor detach $p $a` |
        | Cursor submenu, X axis | Change a free or all-waveforms cursor's axis | `cursor configure $p $a -axis $axis` |
        | Cursor submenu, Previous or Next sample | Step along a single waveform | `cursor step $p $a -1` or `cursor step $p $a 1` |
        | Cursor submenu, Lock or Unlock | Toggle movement protection | `cursor configure $p $a -locked true` or `false` |
        | Cursor submenu, Snap to samples or Interpolate | Change the sampling mode | `cursor configure $p $a -mode nearest` or `linear` |
        | Cursor submenu, Remove | Delete the cursor and dependent pairs | `cursor remove $p $a` |

        Dragging a guide or label temporarily clears the mouse crosshairs and current or closest
        annotation. The next ordinary pointer motion resumes the configured mode after
        release or Escape. This leaves plot settings and recordings unchanged.

        Start a drag anywhere inside a visible cursor label on any track. The guide keeps
        its horizontal offset from the pointer, even when grabbed near the end of a long name.
        Hiding the label removes its hit area. You can still drag within five pixels of the
        vertical guide by default. When guides overlap, the newest visible guide wins.
        Use the Cursors submenu to hide one temporarily. Locked guides are solid and carry
        an L in brackets. Unlocked guides are dashed. Shift+drag still pans and Ctrl+drag
        retains waveform handling. Axes, legends and track separators keep their own gestures.
        Recording stores data coordinates and waveform IDs. Intermediate preview positions
        leave the committed cursor, its sweep branch and pair results unchanged.

        #### Visibility and summon

        **Cursors → Summon all cursors** on the plot and **Summon all cursors** in the table's
        context menu run `cursor summon $p -all`. The action distributes unlocked cursors in
        creation order across the visible width, including hidden cursors. Log axes use equal
        logarithmic spacing. Chart cursors seek the nearest visible point on each anchor to their
        assigned target. Snapping or overlapping traces can put multiple cursors at the same point.
        Locked cursors and those without a visible reading keep their previous state. The command
        returns a list of successful IDs under `summoned` and a dictionary of reasons under `skipped`.
        The whole action records one command.

        Right-click the plot and open Cursors. Each cursor has a submenu even if hidden or
        outside the view. Hide and Show preserve position, attachment, locks and pairs.
        Show leaves an off-screen cursor at its original X. Summon reveals an unlocked cursor
        at the centre of its own visible X range without zooming or panning. Logarithmic axes
        use the geometric mean. Nearest mode still applies. If snapping would move the guide
        outside the viewport, the command fails without changing visibility or position.

        ```tcl
        cursor hide $p $a
        cursor value $p $a y
        cursor show $p $a
        cursor summon $p $a
        set visible [cursor configure $p $a -visible]
        set hidden [cursor add $p -x 4e-9 -visible false]
        cursor configure $p $hidden -visible true
        ```

        The plot reserves RBC marker names beginning with `stsMeasure_`. It refreshes the
        overlays at idle after edits and releases them before deleting tracks or unused axes.
        Scripts inspecting native markers immediately after an edit can run `update idletasks`
        first. The measurement commands return current values synchronously.

        #### Attachments and measurements

        * `cursor add $p -x 1` creates a free cursor on the primary X axis. Supply `-axis`
          with a shared X axis name or ID to use a different axis. A free cursor supplies X only.
        * `cursor attach $p $a $w` follows that waveform's X axis, track and Y axis, including
          subsequent remapping. A conflicting explicit X axis is rejected. `cursor detach $p $a`
          retains the measured X. Removing a waveform does the same before its ID can be reused.
        * `cursor add $p -x 1 -all` or `cursor attach $p $a -all` samples every waveform mapped
          to the cursor's X axis across all tracks, including hidden waveforms. Set `-axis` to
          change the group. Each waveform uses its own sample grid. No single Y is implied.

        ```tcl
        set c [cursor add $p -x 3e-9 -all]
        dict for {wave reading} [cursor value $p $c readings] {
            puts [list $wave [dict get $reading status] [dict get $reading x] [dict get $reading y]]
        }
        set snapshot [cursor values $p]
        set startX [dict get $snapshot $a x]
        cursor configure $p $a -mode nearest
        cursor step $p $a 1
        ```

        `cursor list` returns IDs in creation order. Use IDs for all commands. `cursor rename`
        changes a unique display label. `cursor info` returns the definition, including the requested
        `position` and stable X axis ID. `cursor values plot id` adds measurements. Without an ID,
        `cursor values plot` returns a dictionary keyed by cursor ID. Use `cursor configure` with
        `-locked true` to prevent moving or stepping the cursor.

        | Field | Meaning |
        | --- | --- |
        | `x`, `y` | Measured coordinates in original data units. An absent Y is empty. |
        | `axis`, `yaxis`, `track` | Native X axis ID and, for an attached reading, Y axis and track. |
        | `index`, `fraction` | Zero-based storage index and fraction towards the following sample. |
        | `status` | `free`, `all`, `valid`, `outside` or `unavailable`. |
        | `readings` | Per-waveform dictionaries for all-waveform cursors. |

        Linear interpolation uses the original vectors, independent of zoom, log display and
        decimation. In `nearest` mode, equal distances select the earlier sample in acquisition
        order. The requested position stays available separately from the snapped X. Stepping
        follows acquisition order, including descending sweeps and repeated X values. A step
        beyond the data raises an error. Out-of-range positions are never extrapolated. Nonfinite
        X values split runs and an invalid Y produces an unavailable reading.

        [CursorSampler] indexes monotone runs on first use and searches each eligible run by
        binary search. Read-only vectors share an index within their plot. Reload invalidates
        the index. Writable vectors are rescanned. At multiple crossings, the first eligible
        run wins initially. Further readings prefer the run nearest the previous sample index.
        Use `cursor step` to select another occurrence of a repeated X.

        #### Multiple Cartesian crossings

        Set **Crossing** in cursor properties, or pass `-crossing` to `cursor add` or
        `cursor configure`. This choice is independent of `-mode linear|nearest`, which
        controls interpolation or snapping inside each sweep.

        | Crossing | Selection |
        | --- | --- |
        | continuous | Start at the first valid intersection and follow the previous sample index. This is the default. |
        | first | Always take the earliest valid crossing in acquisition order. |
        | last | Always take the latest valid crossing. |
        | nearest | During a drag, choose the point closest to the mouse vertically on each mapped Y axis. Otherwise follow the previous branch. |
        | all | Show a point at every valid intersection and return aligned lists. |

        A shared turning sample counts once. Repeated X samples at different indices
        count separately, including both ends of a vertical step. No extra samples
        are invented along that step. Invalid readings are skipped. Snapping can
        merge hits that resolve to the same source sample. In all-crossings mode
        the guide and scalar `x` stay at the requested X. Read each hit's `x` for
        its actual snapped coordinate.

        On a single attached waveform, **Previous crossing** and **Next crossing**
        in the plot or table menu wrap at the ends and switch to continuous tracking.
        From `all`, Next selects the first and Previous the last. These actions
        preserve requested X, respect locking and trigger movement callbacks.
        Select one crossing before stepping by sample. A sample step resumes
        continuous tracking. Nearest drags record `cursor move $p $a $x -branches
        $indices`, where `indices` maps each waveform to its preferred sample index.

        ```tcl
        set a [cursor add $p -waveform $wave -x 1 -crossing all]
        foreach hit [cursor crossings $p $a] {
            puts [list [dict get $hit index] [dict get $hit y]]
        }
        cursor row add $p {Hysteresis width} {
            set ys [dict get $item y]
            if {[llength $ys] != 2} {
                return {}
            }
            expr {abs([lindex $ys 1] - [lindex $ys 0])}
        } -target $a
        cursor crossing $p $a next
        cursor configure $p $a -crossing all
        ```

        The read-only `cursor crossings` query works in every crossing mode. It
        returns a list of dictionaries containing `x`, `y`, `index` and `fraction`.
        With all waveforms attached it returns a dictionary keyed by waveform.
        Free cursors and polar or Smith trajectories have no Cartesian crossings.

        The **Crossings** row and `crossings` field give the valid count per waveform.
        With `-crossing all`, the `y`, `index` and `fraction` fields are lists in
        acquisition order, including a one-element list for a single hit and empty
        lists for no hits. The `hits` field holds the detailed dictionaries.
        Script rows and callbacks receive the same full-precision values in
        `item`, `cursors` and, for callbacks, `previous`. With `-all`, use
        `dict get $item readings $wave y` for each waveform. The table formats
        each Y and fraction individually. X differences still use the cursor X
        coordinates. Y differences, slope, ratio and gain stay empty unless each
        side supplies one valid, compatible Y value.

        #### Directed cursor pairs

        By default, adding a second cursor creates a pair in creation order. Additional cursors leave
        existing pairs alone. Adding an existing ordered pair returns its ID. The opposite
        direction can coexist. Reversing into an existing pair is rejected. Removing a cursor
        deletes only pairs using it. Removing a pair preserves both cursors.

        ```tcl
        set ac [cursor pair add $p $a $c]
        set ca [cursor pair add $p $c $a]
        cursor pair rename $p $ac Delay
        cursor pair value $p $ac dx
        cursor pair info $p $ca
        cursor pair remove $p $ca
        cursor pair reverse $p $ac
        ```

        On Cartesian plots, deltas are destination minus origin. `cursor pair values` exposes `dx`, `dy`, `absdx`,
        `absdy`, `reciprocal` (one over absolute delta X), `slope` (delta Y over delta X),
        `xratio`, `yratio` (destination divided by origin) and `gain` (20 times the base-10
        logarithm of the absolute Y ratio). Undefined results such as division by zero are empty.
        Axes compare when their IDs match or both share a known automatic quantity and component.
        X and Y compatibility are independent. For all-waveform comparisons, use the `readings`
        dictionary for results matched by common waveform ID, including individual snapped X values.

        #### Polar and Smith measurement cursors

        On a polar or Smith chart the cross follows an anchor waveform. Its vertical and horizontal
        guides carry the same label at two edges, initially top and right. The intersection is the plotted
        complex value, which is the reflection coefficient Gamma on a Smith chart. The independent
        mouse crosshairs pause during a drag. This feature requires RBC with `element evaluate`.

        Ctrl+Shift+click a trace or right-click it and choose **Cursors → Add on**. Empty space has
        no sweep position. Drag either guide or label to follow the anchor. Escape cancels the preview.
        Releasing commits one source index and fraction, so replay is independent of window size and zoom.
        The Inspector exposes **Sample + fraction** and **Sweep parameter**. Entering 2.25 in the first
        field selects a quarter of the interval from sample 2 to sample 3. Editing the second prefers the
        current branch of a repeated sweep. Locking disables both edits.

        For example, given a loaded CSV named `sweep.csv` with frequency in the first column and a
        complex reflection coefficient named `s11`, measure two points on a logarithmic sweep.

        ```tcl
        set p [plot add -type smith]
        set w [waveform add $p {sweep.csv s11}]
        waveform configure $p $w -cdataformat gamma -paraminterpolation log
        set a [cursor add $p -waveform $w -param 1e6]
        set b [cursor add $p -waveform $w -index 2 -fraction 0.5]
        cursor value $p $a complex
        lassign [cursor value $p $a complex -complexformat list] real imag
        cursor table cell $p $a complex -complexformat list
        cursor move $p $b -param 1e7 -hint 3
        cursor step $p $a 1
        cursor pair value $p pair1 dparam
        ```

        * `-index` is zero based. The optional `-fraction` goes from 0 to 1. At the last sample only
          zero is valid. Use this form to revisit a particular branch or a point without a parameter.
        * `-param` uses the waveform's sweep (the first input vector for real pairs). The waveform's
          **Parameter interpolation** property accepts `linear` (default), `log` for positive sweeps or
          `index` for exact matches. Use `-hint` to prefer a nearby source index. Without a hint the first
          match wins. Out-of-range moves fail without changing the cursor. Reloading data can leave a
          stored location unavailable until a valid location or data source is restored.
        * Cursor `-mode nearest` snaps to an original sample. The default `linear` follows RBC's
          interpolated path. Smith input is converted to Gamma before interpolation. At 50 Ω, halfway
          between the plotted points for 0 Ω and 150 Ω, the equivalent impedance is 30 Ω.
        * **All waveforms** or `cursor attach $p $a -all` keeps the anchor and samples other elements at
          its measured parameter. Supply `-waveform $w -all` on creation to choose the anchor explicitly.
          With only `-all`, the first element supplies it. Read `readings` by waveform ID. Missing matches
          have status `unavailable`. Select **Anchor only** or attach to a particular waveform to leave
          this mode. Reattachment preserves the measured parameter when available.
        * **Summon** selects the closest visible point to the viewport centre without changing the zoom.
          Hide, show, styling, script rows, callbacks and pair operations work as on Cartesian plots.
          Chart cursors require an anchor. Removing that waveform also removes its cursors, dependent
          pairs and targeted scripts. Hiding a waveform retains its measurements.

        **Reading fields.** The `location` dictionary stores the requested parameter or sample address.
        The measured `index`, `fraction`, `param` and `paramsource` follow RBC. The last two are optional.
        Use `x` and `y` for real and imaginary components, `radius` for magnitude and `angle` with
        `angleUnits` for phase. The `complex` row displays signed text such as `0.25-i0.5`. Request
        `-complexformat list` on `cursor value`, `cursor values`, `cursor table cell` or `cursor table values`
        for a pair of Tcl numbers. Script snapshots also expose `complexList` directly.

        Smith readings include `gamma`, `z0`, `impedance`, `admittance`, their normalized equivalents,
        resistance, reactance, conductance and susceptance where defined. `vswr` is (1 + magnitude)
        divided by (1 − magnitude) below unit magnitude. `returnLoss` is −20 log10(magnitude) in dB
        for nonzero magnitude. Singular quantities are omitted and display as a dash.

        Chart pairs report destination minus origin for `dparam`, `dx`, `dy`, `dcomplex` and `dradius`.
        Phase difference `dangle` is in degrees from −180 inclusive to +180 exclusive, even across
        different angle units. Gain is 20 log10 of the magnitude ratio. Smith pairs additionally
        report `dimpedance`, `dadmittance`, their component differences, `dvswr` and `dreturnLoss`
        when defined. Complex differences are numeric pairs in scripts.

        #### Cursor measurement table

        Choose **View → Cursor measurements** to show the pane below the Inspector.
        Initially they share the left column equally. Drag the divider to resize them. To jump directly
        to a plot's sheet, right-click the graph and choose **Cursors → Show measurements**.
        The pane starts hidden. Use its header to move, float, dock or hide it. Closing the pane
        preserves the measurements. The same layout actions are available from the console.

        ```tcl
        panel show {Cursor measurements}
        cursor table select $p
        panel undock {Cursor measurements}
        panel dock {Cursor measurements}
        panel hide {Cursor measurements}
        ```

        Each plot has its own tab, including hidden and floating plots. Tabs follow
        plot renames. Removing a plot removes its sheet. Drag tabs to reorder them independently of the plots. Switching sheets leaves
        the plot layout unchanged. Each page retains its own column widths and scroll position.

        Each cursor has one column. Directed pairs follow the cursors, with both endpoint names
        in the heading. Delta X and Delta Y are destination minus origin. The remaining pair
        rows show absolute differences, reciprocal time or frequency, slope, ratios and gain.
        The waveform, axis, track, sample and status rows describe the cursor attachment.
        A dash marks an undefined or inapplicable value. Hidden cursors remain in the table.
        All-waveform cursors add rows per waveform, including individual snapped positions.
        For a pair involving an all-waveform cursor, per-waveform results use matching element IDs.

        By default, dragging a cursor selects its live sheet while the pane is visible. The sheet previews
        the cursor and dependent pairs together. Escape restores the original measurements.
        Commands and clipboard copies always use committed data. Built-in readings default to
        nine significant digits. Queries and tab-separated clipboard text retain full precision.

        Right-click a cursor column to show, hide, summon, lock, unlock or remove that cursor.
        Choose **Pair with** to create a directed pair starting at the clicked cursor. Right-click
        a pair column to reverse or remove the pair. These actions use the same cursor commands
        and recording rules as graph edits. Use **Copy table** or the Copy shortcut to copy the
        whole sheet, including headings. Copying, selecting, scrolling and rearranging sheets
        do not add cursor edits to the recording.

        | Command | Result |
        | --- | --- |
        | `cursor table tabs` | Plot titles in sheet order |
        | `cursor table current` | Selected title or empty when no plots exist |
        | `cursor table select $p` | Select the plot's sheet without showing the pane |
        | `cursor table move $p before $other` | Reorder sheets using before or after |
        | `cursor table tabscroll right` | Scroll the tab strip left or right |
        | `cursor table view $p y scroll 1 pages` | Move the X or Y viewport. Omit the scroll arguments to read fractions |
        | `cursor table values $p` | Ordered column headings, row labels and sparse cells |
        | `cursor table cell $p $a y` | One value by cursor or pair ID and row key |
        | `cursor table copy $p` | Copy and return tab-separated text |

        Read a sheet even when its plot or the pane is hidden. Column IDs stay stable across
        renames. Ordinary row keys match cursor and pair fields. A waveform-specific key is
        a two-element list of waveform ID and field. A valid empty cell returns an empty
        string. Unknown plots, columns and row keys raise errors.

        ```tcl
        set sheet [cursor table values $p]
        set headings [dict get $sheet columns]
        set labels [dict get $sheet rows]
        set dx [dict get $sheet cells $pair dx]
        set y [cursor table cell $p $c [list $w y]]
        ```

        [CursorTable] uses independent splitlayout pages and a scrollable treeview with a
        fixed measurement column. [CursorManager] computes each snapshot once per cursor,
        then derives the pair cells from those same readings. The view coalesces changes
        at idle and redraws only the visible sheet. Scripts can query any sheet synchronously.

        #### Scripted measurements and movement callbacks

        Right-click the measurement table, including the empty area. Choose **Measurement rows**
        or **Movement callbacks**, then **Add...**. Enter a name, choose the target and execution
        context, enter a Tcl body or command prefix and press **Apply**. The default mode
        is `script`, including for existing commands and recordings. Return inserts a new line.
        Existing entries have **Edit...**, **Disable** or **Enable**, and **Remove** actions.
        **Recalculate** refreshes rows after external inputs change. Closing the pane keeps
        definitions active. Removing the plot releases them.

        A row returns one cell per matching column. A movement callback runs once for each
        matching committed movement. Its return value is ignored. Both receive all cursor
        and pair readings from their own plot, including hidden cursors and waveforms.
        Use the stable IDs returned by the commands, since the displayed names can change.

        The following console example creates a fresh plot and reports the distance of each
        cursor from the leftmost cursor. The callback logs the new span after a move.

        ```tcl
        set p [plot add]
        set a [cursor add $p -x 1e-6]
        set b [cursor add $p -x 4e-6]
        set c [cursor add $p -x 8e-6]
        set row [cursor row add $p {From first (us)} {
            set positions [dict map {key reading} $cursors {dict get $reading x}]
            set left [tcl::mathfunc::min {*}[dict values $positions]]
            format %.3f [expr {1e6 * ([dict get $item x] - $left)}]
        }]
        set watch [cursor callback add $p Span {
            set xs [lmap reading [dict values $cursors] {dict get $reading x}]
            set span [expr {[tcl::mathfunc::max {*}$xs] - [tcl::mathfunc::min {*}$xs]}]
            log info "$plot, moved $id, span $span"
        } -target $a]
        cursor move $p $a 2e-6
        cursor table cell $p $c $row
        panel show {Cursor measurements}
        cursor table select $p
        ```

        The last cursor's row now reads `6.000`. A row can also calculate pair results.
        For example, express the signed difference in nanoseconds for a time-domain plot.

        ```tcl
        set delay [cursor row add $p {Delay (ns)} {
            set dx [dict get $item dx]
            if {$dx eq {}} {
                return {}
            }
            expr {1e9 * $dx}
        } -target pairs]
        set pair [cursor pair add $p $a $c]
        cursor table cell $p $pair $delay
        ```

        | Local variable | Meaning |
        | --- | --- |
        | `$plot` | Current plot title |
        | `$id` | Column ID for a row or moved cursor ID for a callback |
        | `$item` | Reading dictionary for this ID, including any per-waveform readings |
        | `$cursors` | Every cursor reading keyed by cursor ID |
        | `$pairs` | All directed pair readings keyed by pair ID, including from and to |
        | `$previous` | Previous reading of the moved cursor, empty for a row |
        | `$preview` | True during a provisional drag calculation, false for committed readings |

        Row targets are `cursors` (default), `pairs`, `all`, or an individual cursor or pair ID.
        For a mixed row use `dict exists $pairs $id` to identify a pair. Callback targets are
        `all` (default) or one cursor ID. Removing a cursor or pair also removes definitions
        explicitly targeting that ID. Group targets apply to future columns too.

        For an all-waveforms cursor, iterate over `dict get $item readings` and check each
        reading's status before using its Y value. A single-waveform cursor provides Y when
        its status is `valid`. Return an empty string for an unavailable result. The sheet
        preserves the string returned by Tcl, including deliberate decimal formatting.

        **Calling a procedure.** Both rows and movement callbacks accept `-mode prefix`.
        Supply a Tcl list containing the command name followed by any fixed arguments.
        The application appends the selected snapshot values, one Tcl word per field.
        Use `-arguments` to match an existing procedure's signature. Omit dollar signs in
        the field list. The default order is `plot id item cursors pairs previous preview`.
        An empty list passes only the fixed arguments. The field meanings are the same as
        the local variables above.

        Define these procedures in the application console. The example uses the plot
        and cursor IDs from the preceding example.

        ```tcl
        proc calculateOffset {item cursors} {
            expr {[dict get $item x] - [dict get $cursors cursor1 x]}
        }
        proc onCursorMove {plot id item cursors pairs} {
            set x [dict get $item x]
            log info "$plot moved $id to $x with [dict size $pairs] pairs"
        }

        set offset [cursor row add $p Relative calculateOffset -mode prefix -arguments {item cursors}]
        set observer [cursor callback add $p Monitor onCursorMove -mode prefix \
                -target $a -arguments {plot id item cursors pairs}]
        cursor move $p $a 3e-6
        cursor table cell $p $c $offset
        ```

        Build prefixes with `list` to preserve spaces and special characters in fixed arguments.
        For instance, the first word after the procedure name below is a fixed scale factor.
        The pair reading is appended as its second argument.

        ```tcl
        proc scaledDelta {factor item} {
            set dx [dict get $item dx]
            if {$dx ne {}} {
                return [expr {$factor * $dx}]
            }
            return {}
        }
        set scaled [cursor row add $p Nanoseconds [list scaledDelta 1e9] \
                -mode prefix -target pairs -arguments item]
        cursor row configure $p $scaled -script [list scaledDelta 1e6] -name Microseconds
        cursor row info $p $scaled
        cursor callback configure $p $observer -mode script -script {log info "Moved $id"}
        ```

        The editor's **Mode** selector and **Arguments** field correspond to `-mode` and
        `-arguments`. In prefix mode, enter the command list itself in the multiline box,
        for example `scaledDelta 1e9`. Enter `item` in Arguments. In script mode, the box
        contains a Tcl body and the argument order is retained but ignored. The `script`
        field in `info` and `dialog draft` holds the body or prefix in either mode.

        Prefix lookup happens at invocation in the selected application or evaluator namespace.
        After redefining a procedure, use `cursor row refresh $p` to refresh cached cells.
        Recordings store the prefix and argument selection. Define the procedure in the
        appropriate namespace before replay. A missing command or wrong argument count
        follows the same error handling as a failing script body.

        **Timing and execution context.** Scripts and prefixes run synchronously. Each script
        body has a fresh local scope.
        The default `-context app` resolves application commands directly. Use
        `-context evaluator` for procedures and trace access in the session evaluator.
        In that context use `::app::cursor` for direct cursor queries. Use the supplied
        dictionaries for preview values. Ordinary cursor queries see committed positions.
        Namespace variables and procedures are shared with the chosen context. Declare
        persistent variables explicitly with `variable` or a fully qualified name.

        Movement includes a drag release, `cursor move`, `cursor step` and `cursor summon`
        when the resulting reading changes. Callbacks run in registration order, then
        rows recalculate against the same snapshot, even with the table hidden. Creating,
        hiding, renaming and deleting cursors do not dispatch movement callbacks. Neither
        hovering, dragging before release nor cancelling with Escape dispatches a callback.
        A visible table can evaluate rows many times while dragging. Keep rows fast and
        free of side effects. Use a callback for side effects such as logging.

        Committed row results are reused for an unchanged snapshot. Table queries, clipboard
        copies and redraws use that cache. After changing an external variable or helper,
        use `cursor row refresh $p`. Preview results are temporary. A failed cell displays
        `#ERROR`. Committed failures are available under `errors` in the definition and in
        the evaluation activity log. Repeated identical failures in one column are logged
        once until recovery. A failure leaves other calculations and the cursor move intact.

        These are trusted Tcl scripts in the application interpreter. Run only definitions
        and recordings you trust. The session blocks nested edits and measurement table
        calls during evaluation to prevent recursion. Cursor queries and log messages are
        supported. Avoid running the event loop from a script.

        **Command and recording examples.** Both groups support `list`, `info`, `add`,
        `configure`, `edit` and `remove`. Names must be unique within each group and plot.
        The `edit` action opens the same form as the popup. Omit the ID to create a new
        definition. Use `dialog info`, `dialog draft`, `dialog accept` and `dialog cancel`
        to drive it. Applying records a single add or configure command, including the
        literal Tcl body or command prefix. Recording includes definition changes and committed moves.
        Replay invokes callbacks from those moves. Dialog drafts, queries, previews and
        manual recalculation are excluded.

        ```tcl
        cursor row list $p
        cursor row info $p $row
        cursor row configure $p $row -name Offset -enabled true
        cursor callback configure $p $watch -target all -enabled false
        cursor callback info $p $watch
        cursor row refresh $p
        cursor callback remove $p $watch
        cursor row remove $p $delay
        ```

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
        set colors(cursor,light) {#ab244e #006f73 #7146bb #996100}
        set colors(cursor,dark) {#ff8998 #65e4cf #c7a2ff #f3d66b}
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
    classmethod cursorColor {index background} {
        # Return a stable guide colour without consuming or changing waveform colours.
        #  index - Zero-based creation number within the plot.
        #  background - Light or dark palette.
        return [my Color $index $background cursor]
    }
    classmethod Color {index background {palette line}} {
        # Extend the palette lazily by maximising distance from earlier colours.
        #  index - Zero-based style index.
        #  background - Palette background, either `light` or `dark`.
        #  palette - Independent line or cursor seed and distance cache.
        #
        # Returns: A Tk colour from the repeating 256-entry palette.
        my variable colors points nearest
        set key [expr {$palette eq {cursor} ? "cursor,$background" : $background}]
        set index [expr {$index % 256}]
        if {$index < [llength $colors($key)]} {
            return [lindex $colors($key) $index]
        }
        # The first extension processes all four seeds. Later calls resume with
        # the last colour selected, which has yet to update the distances.
        if {![info exists points($key)]} {
            set points($key) [my Candidates $background]
            set nearest($key) [lrepeat [expr {[llength $points($key)] / 4}] Inf]
            set next 0
        } else {
            set next [expr {[llength $colors($key)] - 1}]
        }
        for {} {$next < $index} {incr next} {
            scan [lindex $colors($key) $next] "#%2x%2x%2x" r g b
            lassign [my Lab [my Linear $r] [my Linear $g] [my Linear $b]] u v w
            # Maximise the minimum squared distance. Grid order breaks ties.
            set best -1
            set nearest($key) [lmap {L A B hex} $points($key) d $nearest($key) {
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
            if {$next + 1 == [llength $colors($key)]} {
                lappend colors($key) $chosen
            }
        }
        if {$index == 255} {
            unset points($key) nearest($key)
        }
        return [lindex $colors($key) $index]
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
    classmethod fileName {names path} {
        # Find the shortest unused path suffix, falling back to a numbered file name.
        #  names - Reserved display names.
        #  path - Normalized absolute path.
        set parts [file split $path]
        for {set i [expr {[llength $parts] - 1}]} {$i >= 0} {incr i -1} {
            set name [file join {*}[lrange $parts $i end]]
            if {$name ni $names} {
                return $name
            }
        }
        return [my nextName $names "[file tail $path] #"]
    }
    classmethod fileKey {path} {
        # Return the lookup key for a normalized file path.
        #  path - Absolute normalized path.
        if {$::tcl_platform(platform) eq {windows}} {
            return [string tolower $path]
        }
        return $path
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
    classmethod _ruffClassHook {} {
        # Supply the class overview for Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Prepare a Windows toplevel for its first paint before mapping it. Each instance tracks one
                window with a private bindtag, cancels pending callbacks when it is hidden and can repeat
                the reveal for reusable dialogs. The class also watches registered parents for new dialogs.
            }
        }
    }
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
    self method describeWidget {documentation} {
        # Include the mixin's property descriptions in a plot widget's Ruff entry.
        #  documentation - Class overview and descriptions of the widget's own properties.
        #
        # Returns: Combined documentation, with local descriptions taking precedence.
        set shared [dict get [my _ruffClassHook] propertydescriptions]
        dict set documentation propertydescriptions [dict merge $shared [dict get $documentation propertydescriptions]]
        return $documentation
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

# Widget definitions and the session controller.
source [file join [file dirname [info script]] filteredList.tcl]
source [file join [file dirname [info script]] filterCombobox.tcl]
source [file join [file dirname [info script]] colorPicker.tcl]
source [file join [file dirname [info script]] modalDialog.tcl]
source [file join [file dirname [info script]] preferencesWindow.tcl]
source [file join [file dirname [info script]] toolbar.tcl]
source [file join [file dirname [info script]] statusBar.tcl]
source [file join [file dirname [info script]] activityLog.tcl]
source [file join [file dirname [info script]] session.tcl]
source [file join [file dirname [info script]] propertyEditor.tcl]
source [file join [file dirname [info script]] dataPanel.tcl]
source [file join [file dirname [info script]] cursors.tcl]
source [file join [file dirname [info script]] plots.tcl]
