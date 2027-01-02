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
    variable ForcedTab WidgetsPaths PropertyTarget PropertyAfter CalculationDataSource Evaluator EvalNamespace\
            Evaluating FileDataSources SourceRenameEnabled PreviousErrorHandler FocusAfter DragTag DragState\
            DragThreshold ToggleablePanes PaneVisibility Preferences DefaultFamilies Recording Recorded RecordingMode\
            Executing Managers Previous PendingAdd GraphState SelectedPage ToolbarAfter ClickSelect InterfaceState\
            InterfaceDirty EmitInterface TitleTag EditorText EditorEdits EditorPending EditorViews EditorNext\
            EditorClosing EditorBreak EditorRun EditorStart EditorSave MenuRoot MenuAction MenuTag RecordingOwner\
            RecordedDraft RecordedForm FormDraft PreviousConsoleFont PreviousConsoleSide PreviousGrips History\
            ActivityView FirstActivity PlotTitles InCursorScript ConsoleHooks ConsoleText ConsoleBusy ConsoleScroll\
            ObserverBindings DraftHooks ObserverTags ObserverForms Destroying
    self method openWindow {path config relink} {
        # Keep all opened windows in sibling interpreters so closing one cannot close another.
        #  path - Absolute archive path.
        #  config - Resolved preferences arguments for launchGui.
        #  relink - Replacement files keyed by archive source ID.
        if {[info commands ::spicetracesurfer::gui::OpenSibling] ne {}} {
            return [::spicetracesurfer::gui::OpenSibling $path $config $relink]
        }
        set child [interp create]
        try {
            $child eval [list set ::auto_path $::auto_path]
            # The standalone wish image registers Tk statically and has no Tk package index.
            if {[list {} Tk] in [info loaded]} {
                $child eval {
                    load {} Tk
                    wm withdraw .
                }
            }
            $child eval [list source [file join $::spicetracesurfer::packageDir spicetracesurfer.tcl]]
            interp alias $child ::spicetracesurfer::gui::OpenSibling {} [self] openWindow
            interp alias $child ::spicetracesurfer::gui::WindowClosed {} [self] releaseWindow $child
            $child eval [list ::spicetracesurfer::launchGui {*}$config -session $path -relink $relink]
            $child eval {
                bind . <Destroy> {+if {[string equal %W .]} {::spicetracesurfer::gui::WindowClosed}}
            }
        } on error {message options} {
            interp delete $child
            return -options $options $message
        }
        return $path
    }
    self method releaseWindow {child} {
        # Wait for Tk destruction and the Session destructor to finish before deleting the interpreter.
        #  child - Interpreter allocated by openWindow.
        after idle [list interp delete $child]
    }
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
                confirmSessionClose {label {Confirm session close} type boolean default true}
                sessionIncludeHistory {label {Include console and activity history in session files} type boolean default false}
                opaqueResize {label {Resize panes and tracks continuously} type boolean default true\
                                      targets {topLayout -opaqueresize plotsPanel -opaqueresize}}
                winMaximized {label {Start maximized} type boolean default true}
                winWidth {label {Window width} type integer default 1200 min 640 step 10}
                winHeight {label {Window height} type integer default 800 min 480 step 10}
            }
            appearance Appearance {
                theme {label Theme type enum default dark values {light dark plan9 plan9-dark}\
                               actions {setTheme setFonts}}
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
                editorFontSize {label {Font size (0 follows fixed font)} type integer default 0 min 0 max 72\
                                        actions {StyleEditor}}
                editorTabWidth {label {Spaces per tab} type integer default 4 min 1 max 16 actions {StyleEditor}}
                editorIndent {label {Automatic indentation} type boolean default true actions {StyleEditor}}
                editorHighlight {label {Syntax highlighting} type boolean default true actions {StyleEditor}}
                editorNumbers {label {Line numbers} type boolean default true actions {StyleEditor}}
                editorCurrent {label {Highlight current line} type boolean default true actions {StyleEditor}}
                editorWrap {label {Word wrap} type boolean default false actions {StyleEditor}}
                editorConfirmClose {label {Ask to save modified scripts before closing} type boolean default true\
                                            actions {StyleEditor}}
                editorFullTrace {label {Use fully qualified trace lookups on drop} type boolean default false}
            }
            data Data {
                confirmSourceRemoval {label {Confirm file source removal} type boolean default true}
                rawDialect {label {RAW dialect} type enum default ask values {ask generic ltspice}}
                confirmTraceRemoval {label {Confirm calculated trace removal} type boolean default true}
                dataGroupByType {label {Group traces by type} type boolean default true\
                                         targets {dataPanel -groupbytype}}
                dataShowHeadings {label {Show column headings} type boolean default true\
                                          targets {dataPanel -showheadings}}
            }
            plots Plots {sections {
                general General {
                    confirmTabRemoval {label {Confirm plot tab deletion} type boolean default true}
                    showPlotTitles {label {Show pane titles on graphs} type boolean default false\
                                            targets {plotsPanel -showplottitles}}
                    confirmPlotRemoval {label {Confirm plot pane deletion} type boolean default true}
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
                    contextPickHalo {label {Properties picking radius (pixels)} type integer default 6 min 0 max 100
                                     actions {UpdatePickHalo}}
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
            cursors Cursors {sections {
                general General {
                    cursorMode {label {Sampling for new cursors} type enum default linear values {linear nearest}}
                    cursorCrossing {label {Crossing for new Cartesian cursors} type enum default nearest
                                    values {continuous first last nearest all}}
                    cursorAutoPair {label {Pair the first two cursors per orientation} type boolean default true}
                    cursorTrackScope {label {Vertical cursor track scope on click} type enum default all
                                      values {all current} actions {StyleCursors}}
                    cursorGrabRadius {label {Drag radius (pixels)} type integer default 5 min 0 max 30\
                                              actions {StyleCursors}}
                    confirmAllCursorsRemoval {label {Confirm removal of all cursors} type boolean default true}
                }
                appearance Appearance {
                    cursorColorMode {label {Guide colour mode} type enum default fixed values {fixed sequence}\
                                             actions {StyleCursors}}
                    cursorColor {label {Fixed guide colour} type string default auto actions {StyleCursors}\
                                         colors {auto Auto}\
                                         validate {[::spicetracesurfer::gui::CursorManager validColor $arg]}\
                                         errormsg {Expected a Tk colour or auto}}
                    cursorLineWidth {label {Guide width (pixels)} type integer default 1 min 1 max 10\
                                             actions {StyleCursors}}
                    cursorDashes {label {Guide pattern} type enum default auto values {auto solid dashed dotted dashdot}
                                  actions {StyleCursors}}
                    cursorShowPoints {label {Mark waveform intersections} type boolean default true\
                                              actions {StyleCursors}}
                    cursorPointSize {label {Point font size (pt)} type integer default 10 min 1 max 48\
                                             actions {StyleCursors}}
                }
                labels Labels {
                    cursorShowLabels {label {Show cursor labels} type boolean default true actions {StyleCursors}}
                    cursorLabelPosition {label {Vertical cursor label} type enum default top values {top bottom}\
                                                 actions {StyleCursors}}
                    cursorHorizontalLabelPosition {label {Horizontal cursor label} type enum default left
                                                   values {left right} actions {StyleCursors}}
                    cursorChartLabelPosition {label {Polar and Smith labels} type enum default topright
                                              values {topleft topright bottomleft bottomright} actions {StyleCursors}}
                    cursorShowCoordinate {label {Cartesian: show guide coordinate} type boolean default true\
                                                  actions {StyleCursors}}
                    cursorShowCrossings {label {Cartesian: show crossing values} type boolean default true\
                                                 actions {StyleCursors}}
                    cursorChartShowCoordinate {label {Polar/Smith: show guide coordinates} type boolean default true\
                                                       actions {StyleCursors}}
                    cursorChartShowCrossings {label {Polar/Smith: show crossing values} type boolean default true\
                                                      actions {StyleCursors}}
                    cursorPairLabelPosition {label {Vertical and chart pair labels} type enum default top
                            values {top bottom hidden} actions {StyleCursors}}
                    cursorHorizontalPairLabelPosition {label {Horizontal pair labels} type enum default left
                            values {left right hidden} actions {StyleCursors}}
                }
                measurements Measurements {
                    cursorFormat {label {Cursor number format} type string default %.*g\
                                          actions {StyleCursors StyleCursorTable}
                                  examples {%.*g %.3f %.6f %.3e %.6g engineering eng:%.3f}
                                  validate {[::spicetracesurfer::gui::CursorTable validFormat $arg]}
                                  errormsg {Use one floating-point format such as %.3f, %.3e, %.*g or eng:%.3f}}
                    cursorDigits {label {Precision for .* formats and engineering} type integer default 9 min 1 max 17
                                  actions {StyleCursors StyleCursorTable}}
                    cursorFollowDrag {label {Select the plot's sheet while dragging} type boolean default true\
                                              actions {StyleCursorTable}}
                }
            }}
            activity {Activity log} {
                logLevel {label {Minimum recorded severity} type enum default info\
                                  values {debug info notice warn error critical} actions {ConfigureActivity}}
                logNotifyLevel {label {Minimum status bar severity} type enum default notice
                                values {debug info notice warn error critical}}
                logMaxEntries {label {Maximum entries} type integer default 5000 min 1 max 1000000\
                                        actions {ConfigureActivity}}
                logAutoScroll {label {Follow new entries} type boolean default true actions {ConfigureActivity}}
            }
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
        # An inherited flag marks overridable rows and enables the inherit choice.
        # A policy replaces the effective value. An editable row defaults to configure.
        variable PropertySpec
        const PropertySpec {
            source {
                name {editor text action rename}
                filepath {label File}
                filetype {label Format}
                csvdelimiter {label Delimiter}
                csvheader {label Header type boolean}
                csvencoding {label Encoding}
                csvbatchsize {label {Batch size}}
                csvnametemplate {label {Name template}}
                renameEnabled {label Renamable type boolean}
            }
            rawplot {
                plotname {label Analysis}
            }
            trace {
                name {editor text action rename}
                numtype {label {Number type}}
                stale {type boolean}
                axisstatus {label {Axis status}}
                axisoverride {label {Axis mode}}
                axis {action traceAxis}
                axisrepresentation {label {X representation} editor {choice real imag mag ph} action representation}
                phaseunits {label {Phase units}}
                axisphaseunits {label {X phase units}}
            }
            plot {
                locked {type boolean}
                title {editor text action plotRename}
                inheritpreferences {label Inherit editor boolean action inherit}
                showplottitles {label {Show title} preference showPlotTitles}
                showplotlegend {label {Show legends} preference showPlotLegend}
                renderer {label Renderer preference plotRenderer}
                plotgrid {label {Grid mode} preference plotGrid}
                tracelabelformat {label Labels preference traceLabelFormat}
                legendposition {preference @LegendPosition}
                legendrows {preference @LegendRows}
                trackresize {preference trackResize}
                trackscroll {preference trackScroll}
                tracklegendposition {preference trackLegendPosition}
                tracklegendmode {preference trackLegendMode}
                datacoordinates {label {Data coordinates} preference @DataCoordinates}
                angleunits {label {Angle units} preference @AngleUnits}
                smithgrid {preference smithGrid}
                cdataformat {label {Complex input} preference smithDataFormat}
                z0 {label {Reference impedance (Ω)} preference smithZ0}
                mode {label {Crosshairs mode} editor {choice current closest none disabled} action crosshairs}
                format {label {Closest format} action crosshairs}
                halo {label {Search halo (px)} editor text action crosshairs}
                interpolate {editor boolean action crosshairs}
                single {label {Single closest waveform} editor boolean action crosshairs}
                hide {label {Hide crosshair lines} editor boolean action crosshairs}
            }
            track {
                grid {label {Grid visibility} editor {choice auto on off} policy gridpolicy}
                legend {label {Legend visibility} editor {choice auto on off} policy legendpolicy}
                gridx {label {Grid X axis} policy gridxpolicy}
                gridy {label {Grid Y axis} policy gridypolicy}
                legendposition {label {Legend position} preference trackLegendPosition policy legendpositionpolicy}
                weight {label {Fit weight} editor text}
                height {label {Scroll height (px)} editor text}
                minheight {label {Minimum height (px)} editor text}
                yaxes {label {Left Y axes}}
                y2axes {label {Right Y axes}}
            }
            axis {
                id {label {Axis ID}}
                key {label {Quantity key}}
                name {editor text action axisRename}
                followname {label {Title follows name} editor boolean}
                title {editor text}
                limits {label {Displayed limits}}
                min {label Minimum editor text}
                max {label Maximum editor text}
                logscale {label Logarithmic editor boolean}
                descending {label Reversed editor boolean}
                hide {label Hidden editor boolean}
                loose {label {Round limits} editor {choice false true always}}
                showticks {label {Show ticks} editor boolean}
                stepsize {label {Major step} editor text}
                subdivisions {editor text}
                rotate {label {Label angle} editor text}
                ticklength {label {Tick length} editor text}
                linewidth {label {Line width} editor text}
                titlealternate {label {Alternate title} editor boolean}
            }
            pair {
                id {label {Pair ID}}
                name {editor text action pairRename}
                from {label From}
                to {label To}
                labelposition {label {Label position} preference cursorPairLabelPosition action pairPosition}
                overrides {label Overrides}
            }
            cursor {
                id {label {Cursor ID}}
                name {editor text}
                orientation {label Orientation}
                tracks {label Tracks}
                position {label {Requested X} editor text action cursorMove}
                param {label {Sweep parameter} editor text action cursorParameter}
                waveform {label {Attachment} action cursorAttach}
                axis {label {X axis}}
                mode {label {Sampling mode} preference cursorMode}
                crossing {label Crossing preference cursorCrossing}
                visible {editor boolean}
                locked {editor boolean}
                labelposition {preference cursorLabelPosition}
                colormode {preference cursorColorMode}
                color {preference cursorColor colors {auto Auto inherit Inherit}}
                linewidth {preference cursorLineWidth}
                dashes {preference cursorDashes}
                showlabel {preference cursorShowLabels}
                showpoints {preference cursorShowPoints}
                showcoordinate {label {Show guide coordinate} preference cursorShowCoordinate}
                showcrossings {label {Show crossing values} preference cursorShowCrossings}
                pointsize {preference cursorPointSize}
                overrides {label {Local overrides}}
            }
            waveform {
                selected {editor boolean action selection}
                hideplot {label {Hide waveform} editor boolean}
                label {editor text}
                followlabel {label {Follow trace label} editor boolean}
                mapx {label {X axis} action waveformAxis}
                mapy {label {Y axis} action waveformAxis}
                xdata {label {X trace}}
                ydata {label {Y trace}}
                datacoordinates {label {Data coordinates} preference @DataCoordinates policy coordinatepolicy}
                paraminterpolation {label {Parameter interpolation} editor {choice linear log index}}
                angleunits {label {Angle units} preference @AngleUnits policy angleunitpolicy}
                cdataformat {label {Complex input} preference smithDataFormat policy cdataformatpolicy}
                z0 {label {Reference impedance (Ω)} preference smithZ0 policy z0policy}
                color {label {Line colour} editor text colors {auto Auto}}
                linewidth {label {Line width} editor text}
                dashes {editor text}
                pixels {label {Symbol size} editor text}
                outline {label {Symbol outline} editor text colors {auto Auto}}
                fill {label {Symbol fill} editor text colors {auto Auto {} Hollow}}
                symbol {editor {choice auto none circle square triangle diamond plus cross arrow splus scross}}
            }
        }
    }
    variable PreferenceFile LoadedModel ArchivePath ArchiveBusy RestoringInspector
    constructor {path args} {
        # Initialise appearance, construct the panel layout and install the trace drag bindings.
        #  path - Existing Tk toplevel pathname.
        #  args - Optional `-configdir directory`, `-noconfig`, `-session filename` and `-relink paths`.
        set options [argparse -inline -exact {
            {-session= -help {Open a session archive at startup}}
            {-approved= -type dict -require session -help {Changed file signatures approved in source recovery}}
            {-relink= -type dict -require session -help {Matching replacement files by archive source ID}}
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
        set History [ActivityHistory new [namespace code {my NotifyActivity}]]
        set warnings {}
        set PreferenceFile [SettingsStore path $options]
        set ArchivePath {}
        set layout {}
        if {[dict exists $options session]} {
            set archive [::spicetracesurfer::SessionFile new [dict get $options session]]
            try {
                set LoadedModel [$archive load -relink [dict getdef $options relink {}] \
                        -approved [dict getdef $options approved {}]]
                set ArchivePath [$archive path]
                set layout [$LoadedModel layout]
                if {$layout ne {} && [dict get $layout version] ne {1}} {
                    error "Unsupported GUI layout version"
                }
            } finally {
                $archive destroy
            }
        }
        set pending [my StartupPreferences warnings]
        set workspace [dict getdef $layout workspace {}]
        foreach key [my WorkspaceKeys] {
            if {[dict exists $workspace preferences $key]} {
                dict set Preferences $key [my StartupPreference $key [dict get $workspace preferences $key]]
            }
        }
        my InitializeThemes
        my ActivateTheme
        my InitializeFonts
        if {$ArchivePath eq {}} {
            wm title $WidgetsPaths(topWinPath) {SpiceTraceSurfer}
        } else {
            my SessionPath $ArchivePath
        }
        my SetWindowGeometry
        set DragThreshold 5
        lassign [my preferenceUpdates $PreferenceFields $Preferences] actions options
        if {$layout ne {}} {
            wm geometry $path [dict get $layout geometry]
        }
        my CreateTopLayout $options $layout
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
        if {$layout ne {}} {
            set Recorded [dict get $layout commands]
            set RecordingMode [dict get $layout mode]
            if {$RecordingMode ni {mutation interface}} {error "Invalid saved recording mode"}
            my UpdateRecordingView $Recorded 1
        }
        ::spicetracesurfer::gui::commands::Install [self]
        my InitializeTraceDrag
        foreach action $actions {
            my $action
        }
        if {$layout ne {}} {
            # Apply inherited preferences and the current theme before rebuilding automatic pens.
            $WidgetsPaths(plotsPanel) restoreContents [$LoadedModel traces] [namespace code {my RunCursorScript}]
            if {[llength [$LoadedModel changed]]} {my RefreshCalculations {} {}}
        }
        wm protocol $WidgetsPaths(topWinPath) WM_DELETE_WINDOW [namespace code {my Close}]
        my ShowWindow [dict getdef $layout maximized [dict get $Preferences winMaximized]]
        trace add execution ::tkcon::WriteError enter [namespace code {my ConsoleError}]
        my Log notice session {SpiceTraceSurfer started}
        my Log debug session "Tcl [info patchlevel], Tk [package provide Tk], logger [package provide logger]"
        if {($PreferenceFile ne {}) && (![file exists $PreferenceFile])} {
            my Log debug preferences {No saved preferences found}
        }
        my Log debug evaluation {Initialized evaluator}
        foreach warning $warnings {
            my Log warn preferences $warning [dict create file $PreferenceFile]
            puts stderr "Preferences ($PreferenceFile): $warning"
        }
        if {$workspace ne {}} {my RestoreWorkspace $workspace}
        set PreviousErrorHandler [interp bgerror {}]
        interp bgerror {} [namespace code {my BackgroundError}]
    }
    destructor {
        # Cancel deferred work, uninstall application aliases and release windows before evaluator resources.
        if {[info commands ::tkcon::WriteError] ne {}} {
            trace remove execution ::tkcon::WriteError enter [namespace code {my ConsoleError}]
        }
        set Destroying 1
        set Recording 0
        my DetachObservers
        if {[info exists ActivityView]} {
            $ActivityView destroy
            unset ActivityView
        }
        if {[info exists History]} {
            my Log notice session {Closing SpiceTraceSurfer}
            $History destroy
        }
        my StopTraceScroll
        if {[info exists ToolbarAfter]} {
            after cancel $ToolbarAfter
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
        if {[info exists LoadedModel]} {
            $LoadedModel destroy
            return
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
    method Close {{force false}} {
        # Give unsaved documents priority over the general close question.
        #  force - Skip both prompts without bypassing busy checks.
        if {$Executing && $RecordingOwner eq {menu invoke}} {
            return [my DelegateMenu Close $force]
        }
        if {$Evaluating} {
            error {Cannot close the session during evaluation}
        }
        set editor $WidgetsPaths(editor)
        set remember false
        if {(!$force) && (![$editor needsConfirmation]) && ([dict get $Preferences confirmSessionClose])} {
            set message {Close this session and discard its plots and calculated traces?}
            if {![dict get $Preferences editorConfirmClose]} {
                append message { Unsaved script changes will also be lost.}
            }
            if {[ModalDialog confirm $WidgetsPaths(topWinPath) {Close session} $message Close {} remember] ne {yes}} {
                return
            }
        }
        if {[$editor confirm $force]} {
            if {$remember} {
                my DisableConfirmation confirmSessionClose
            }
            my destroy
        }
    }
    method DisableConfirmation {key} {
        # Apply an explicit opt-out without recording it or saving unrelated session edits.
        #  key - Confirmation preference selected by the owning action.
        my preferences -$key false
        if {$PreferenceFile eq {}} {
            return
        }
        try {
            set saved {}
            if {[file exists $PreferenceFile]} {
                set saved [SettingsStore read $PreferenceFile]
            }
            dict set saved $key false
            SettingsStore write $PreferenceFile $saved
        } on error {message options} {
            my Log warn preferences "Could not save $key: $message" [dict create file $PreferenceFile]
            puts stderr "Preferences ($PreferenceFile): $message"
        }
    }
    method ConfirmRemoval {kind name parent} {
        # Ask before removing an object from the session.
        #  kind - Source, Trace, Tab, Plot or AllCursors.
        #  name - Current display name, used literally.
        #  parent - Widget owning the question.
        # Returns: Approval and the requested preference change.
        if {![dict get $Preferences confirm${kind}Removal]} {
            return {true false}
        }
        switch -- $kind {
            AllCursors {
                set title {Remove all cursors}
                set question "Remove all cursors and their pairs from '$name', including hidden and locked cursors?"
            }
            Source {
                set title {Remove source}
                set question "Remove source '$name' and its waveforms? The file will remain on disk."
            }
            Trace {
                set title {Remove calculated trace}
                set question "Remove calculated trace '$name' and its waveforms?"
            }
            Tab {
                set title {Delete plot tab}
                set question "Delete tab '$name' and all its plots, including hidden and floating plots?"
            }
            Plot {
                set title {Delete plot}
                set question "Delete plot '$name' and its waveforms? Source data will remain available."
            }
        }
        set answer [ModalDialog confirm $parent $title $question $title {} remember]
        return [list [expr {$answer eq {yes}}] $remember]
    }
    method ConfirmLayoutRemoval {kind name parent} {
        # Answer a splitlayout validation callback after its constraint checks.
        #  kind - Tab or Plot.
        #  name - Tab or pane title.
        #  parent - Owner widget.
        lassign [my ConfirmRemoval $kind $name $parent] approved remember
        if {($approved) && ($remember)} {
            my DisableConfirmation confirm${kind}Removal
        }
        return $approved
    }
    method ConfirmTab {manager page} {
        # Validate both splitlayout close gestures and tab remove after constraint checks.
        #  manager - Plot layout.
        #  page - Stable tab identity.
        if {([info exists ForcedTab]) && ($ForcedTab eq $page)} {
            return true
        }
        return [my ConfirmLayoutRemoval Tab [$manager tabtitle $page] $manager]
    }
    method DeleteTab {manager page force} {
        # Limit a forced deletion to the requested page.
        #  manager - Plot layout.
        #  page - Validated page.
        #  force - Skip the question for this invocation.
        if {$force} {
            set ForcedTab $page
        }
        try {
            $manager deletetab $page
        } finally {
            if {$force} {
                unset ForcedTab
            }
        }
        if {$page in [$manager tabs]} {
            return 0
        }
        return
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
    method ShowWindow {maximized} {
        # Process pending startup geometry and theme changes before showing the session window.
        #  maximized - Initial maximized state from the session or preferences.
        set w $WidgetsPaths(topWinPath)
        update idletasks
        if {$maximized && ([tk windowingsystem] in {win32 x11})} {
            my WindowState $w zoomed
        }
        wm deiconify $w
    }
    method InitializeThemes {} {
        # Prepare the bundled styles used by the session and its panels.
        foreach theme {arc equilux plan9 plan9-dark} {
            ttk::style theme settings $theme {
                set bg [ttk::style lookup TFrame -background]
                set fg [ttk::style lookup TLabel -foreground]
                set field [ttk::style lookup Treeview -background]
                set accent [ttk::style lookup Treeview -background selected]
                set border [ColorsBlender blendColors $bg $fg 0.25]
                set grip [ColorsBlender blendColors $bg $fg 0.35]
                set sash [ColorsBlender blendColors $bg $fg 0.10]
                if {$theme in {plan9 plan9-dark}} {
                    upvar #0 ::ttk::theme::${theme}::colors palette
                    set border $palette(-edge)
                    set grip $palette(-focuscolor)
                    set sash $bg
                }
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
                ttk::style configure TPopupMenu -indicatormode [expr {$theme in {plan9 plan9-dark} ? {canvas} : {svg}}]
                set errorColor [expr {$theme eq {equilux} ? {#ffb454} : {#a64400}}]
                ttk::style configure DialogError.TLabel -foreground $errorColor
                if {$theme in {plan9 plan9-dark}} {
                    ttk::style configure SplitlayoutLeaf.TFrame -bordercolor $bg -focuscolor $grip
                    ttk::style configure SplitlayoutPreview.TFrame -background $grip
                    ttk::style configure SplitlayoutStructure.TFrame -activecolor $grip
                    set menuFg [expr {$theme eq {plan9} ? {black} : $fg}]
                    foreach style {TMenubar TPopupMenu} {
                        ttk::style configure $style -activebackground $palette(-active) -activeforeground $menuFg \
                                -bordercolor $border -separatorcolor $border
                    }
                    ttk::style configure DialogError.TLabel\
                            -foreground [expr {$theme eq {plan9} ? {#990000} : {#ff9393}}]
                }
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
        lassign [::ttk::theme::plan9::families $DefaultFamilies(fontFamily) $DefaultFamilies(fixedFontFamily)]\
                DefaultFamilies(plan9,fontFamily) DefaultFamilies(plan9,fixedFontFamily)
        option add *font TkDefaultFont
        option add *Text.font TkFixedFont
        option add *Menu.font TkMenuFont
        ::tooltip::tooltip configure -font TkTooltipFont
    }
    method ApplyNamedFonts {} {
        # Resolve defaults at display time so switching themes never changes saved preferences.
        #
        # Returns: Interface and fixed-width families used by the plots.
        set plan9 [expr {[dict get $Preferences theme] in {plan9 plan9-dark}}]
        set prefix [expr {$plan9 ? {plan9,} : {}}]
        set fontFamily [dict get $Preferences fontFamily]
        set fixedFontFamily [dict get $Preferences fixedFontFamily]
        if {$fontFamily eq {default}} {
            set fontFamily $DefaultFamilies(${prefix}fontFamily)
        }
        if {$fixedFontFamily eq {default}} {
            set fixedFontFamily $DefaultFamilies(${prefix}fixedFontFamily)
        }
        font configure TkDefaultFont -family $fontFamily -size [dict get $Preferences fontSize]
        font configure TkTextFont -family $fontFamily -size [dict get $Preferences fontSize]
        font configure TkTooltipFont -family $fontFamily -size [dict get $Preferences fontSize]
        font configure TkHeadingFont -family $fontFamily -size [dict get $Preferences fontSize]\
                -weight [expr {$plan9 ? {normal} : {bold}}]
        font configure TkFixedFont -family $fixedFontFamily -size [dict get $Preferences fixedFontSize]
        font configure TkMenuFont -family $fontFamily -size [dict get $Preferences fontSize]
        return [list $fontFamily $fixedFontFamily]
    }
    method setFonts {} {
        # Apply the current interface and fixed-width font preferences to the named fonts and plots.
        lassign [my ApplyNamedFonts] fontFamily fixedFontFamily
        # Canvas headings cache measured text widths.
        $WidgetsPaths(menubarPath) refresh
        my StyleEditor
        $WidgetsPaths(properties) refreshStyle
        $WidgetsPaths(dataPanel) refreshGroupStyle
        $WidgetsPaths(cursorTable) refreshStyle
        $WidgetsPaths(plotsPanel) setFonts -fontFamily $fontFamily -fontSize [dict get $Preferences fontSize]\
                -fixedFontFamily $fixedFontFamily -fixedFontSize [dict get $Preferences fixedFontSize]
    }
    method ApplyConsoleFont {theme} {
        # Let Plan 9 follow the shared fixed font. Preserve a separate console font or zoom on exit.
        #  theme - Active ttk theme name.
        if {$theme in {plan9 plan9-dark}} {
            if {![info exists PreviousConsoleFont]} {
                set PreviousConsoleFont [::tkcon::tkcon console cget -font]
                ::tkcon::tkcon console configure -font TkFixedFont
            }
        } elseif {[info exists PreviousConsoleFont]} {
            if {[::tkcon::tkcon console cget -font] eq {TkFixedFont}} {
                ::tkcon::tkcon console configure -font $PreviousConsoleFont
            }
            unset PreviousConsoleFont
        }
    }
    method ApplyPaneGrips {theme} {
        # Keep each manager's original defaults, including values from the Tk option database.
        #  theme - Active ttk theme name.
        foreach manager [dict values $Managers] {
            if {$theme in {plan9 plan9-dark}} {
                set header [$manager configure -headeropts]
                # Older splitlayout builds share the same package version.
                if {![dict exists $header -griponly]} {
                    continue
                }
                if {![info exists PreviousGrips($manager)]} {
                    set PreviousGrips($manager) [list -showgrip [dict get $header -showgrip]\
                                                         -griponly [dict get $header -griponly]]
                }
                $manager configure -headeropts {-showgrip true -griponly true}
            } elseif {[info exists PreviousGrips($manager)]} {
                $manager configure -headeropts $PreviousGrips($manager)
                unset PreviousGrips($manager)
            }
        }
    }
    method ApplyConsoleSide {theme} {
        # Use the same live setting as the console menu, without recording a user command.
        #  theme - Active ttk theme name.
        if {$theme in {plan9 plan9-dark}} {
            if {![info exists PreviousConsoleSide]} {
                set PreviousConsoleSide $::tkcon::OPT(scrollypos)
                my ConsoleSettings {scrollbar left}
            }
        } elseif {[info exists PreviousConsoleSide]} {
            if {$::tkcon::OPT(scrollypos) eq {left}} {
                my ConsoleSettings [dict create scrollbar $PreviousConsoleSide]
            }
            unset PreviousConsoleSide
        }
    }
    method ActivateTheme {} {
        # Select the session theme and match the classic Tk toplevel to the frame background.
        # This step can run before any child widgets exist.
        #
        # Returns: The active ttk theme name.
        set theme [dict get {light arc dark equilux plan9 plan9 plan9-dark plan9-dark} [dict get $Preferences theme]]
        if {[ttk::style theme use] ne $theme} {
            ttk::style theme use $theme
        }
        $WidgetsPaths(topWinPath) configure -background [ttk::style lookup TFrame -background]
        return $theme
    }
    method setTheme {} {
        # Apply the selected theme to the existing menus, tooltips and embedded console.
        set theme [my ActivateTheme]
        my ApplyPaneGrips $theme
        my ApplyConsoleSide $theme
        foreach manager [list {*}[dict values $Managers] [$WidgetsPaths(editor) subwidget layoutManager]] {
            Icons layoutIcons $manager
        }
        $ActivityView configure $Preferences
        set book $WidgetsPaths(dataBook)
        foreach frame [linsert [$book tabs] 0 $book.body] {
            $frame configure -background [ttk::style lookup TFrame -background]
        }
        # tooltip options
        ::tooltip::tooltip configure -background [ttk::style lookup Treeview -background]\
                -foreground [ttk::style lookup TLabel -foreground]
        # drop-down menu options
        set selectionFg white
        if {$theme in {plan9 plan9-dark}} {
            set selectionFg [ttk::style lookup TPopupMenu -activeforeground]
        }
        option add *Menu.activeForeground $selectionFg
        option add *Menu.foreground [ttk::style lookup TLabel -foreground]
        if {$theme in {plan9 plan9-dark}} {
            option add *Menu.background [ttk::style lookup TPopupMenu -background]
            option add *Menu.activeBackground [ttk::style lookup TPopupMenu -activebackground]
        } else {
            option add *Menu.background [ttk::style lookup TFrame -background]
            option add *Menu.activeBackground [ttk::style lookup SplitlayoutLeaf.TFrame -focuscolor]
        }
        option add *Menu.disabledForeground [ttk::style lookup TLabel -foreground disabled]
        option add *Menu.selectColor [ttk::style lookup TLabel -foreground]
        my SetMenusTheme .
        my ApplyConsoleFont $theme
        set relief [expr {$theme in {plan9 plan9-dark} ? {flat} : {sunken}}]
        $::tkcon::PRIV(tabframe) configure -relief $relief
        $::tkcon::PRIV(statusbar).cursor configure -relief $relief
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
            plan9-dark {
                array set colors {prompt #ffbb88 stdout #99ccff stderr #ff9393 proc #99dd99}
                set colors(stdin) $palette(-fg)
                set colors(var) $palette(-bg)
                set colors(blink) $palette(-active)
                set selection $palette(-selectbg)
            }
            plan9 {
                array set colors {stdin #000000 prompt #853600 stdout #204585 stderr #990000 proc #126039 var #eaffff\
                                          blink #aaffff}
                set selection $palette(-selectbg)
            }
        }
        set colors(cursor) $colors(stdin)
        $WidgetsPaths(editor) palette [array get colors] $selection $selectionFg
        ::tkcon::tkcon console configure -background $colors(bg) -foreground $colors(stdin) -insertbackground\
                $colors(cursor) -selectbackground $selection -selectforeground $selectionFg -inactiveselectbackground\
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
        set bar [string trimright $WidgetsPaths(topWinPath) .].toolbar
        set ClickSelect 0
        set WidgetsPaths(toolbar) [Toolbar $bar [my varname ClickSelect]\
                [namespace code {my GuiAction session clickselect $ClickSelect}] [namespace code {my ToolbarView}]]
        my WatchToolbarFocus $WidgetsPaths(topWinPath)
        my WatchToolbarFocus [winfo parent $WidgetsPaths(plotsPanel)]
        pack $bar -side top -fill x -before $WidgetsPaths(topLayout)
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
        if {(![info exists Managers]) || (![winfo exists $WidgetsPaths(toolbar)])} {
            return
        }
        lassign [my ToolbarTarget] - type state
        $WidgetsPaths(toolbar) target $type {*}$state
    }
    method ToolbarTarget {} {
        # Read live focus for both the button states and their commands.
        # Returns: Plot title, type and cursor group state, or an empty list outside a plot.
        set plot [::spicetracesurfer::gui::commands::pane::Focused plot [self]]
        if {$plot ne {}} {
            set record [::spicetracesurfer::gui::commands::Graph [self] [dict create plot $plot]]
            set manager [[dict get $record window] cursors]
            return [list $plot [dict get $record type] [$manager groupActions]]
        }
    }
    method ToolbarView {operation} {
        # Resolve the current title at invocation so renames and tab changes are respected.
        #  operation - Plot toolbar button key.
        lassign [my ToolbarTarget] plot type state
        if {$plot eq {}} {
            return
        }
        lassign $state visibility locking
        if {$operation in {cursorVisibility cursorLock}} {
            if {$visibility ne {}} {
                set action [expr {$operation eq {cursorLock} ? $locking : $visibility}]
                my GuiAction cursor $action $plot -all
            }
        } elseif {$operation eq {summonCursors}} {
            if {$locking eq {lock}} {
                my GuiAction cursor summon $plot -all
            }
        } elseif {$operation in {autoscaleX autoscaleY}} {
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
    ### Session files
    method SessionPath {{path {}}} {
        # Return the current archive path. Commit a new path only after successful loading or saving.
        #  path - Normalized filename, or empty for a query.
        if {$path ne {}} {
            set ArchivePath $path
            wm title $WidgetsPaths(topWinPath) "[file tail $path] - SpiceTraceSurfer"
        }
        return $ArchivePath
    }
    method SessionShortcut {widget operation} {
        # Reserve local text bindings, including the editor's file keys and TkCon search.
        #  widget - Focused widget in the main toplevel.
        #  operation - Session file command.
        if {[winfo class $widget] in {Text Entry TEntry TCombobox TSpinbox Spinbox} || [my ConsoleHasFocus]} {
            return
        }
        my GuiAction session $operation
        return -code break
    }
    method SessionFileAction {operation options} {
        # Resolve a path from a command or native chooser. Cancellation leaves the current path unchanged.
        #  operation - open, save or saveas.
        #  options - Parsed file command options.
        if {$Evaluating} {error "Cannot open or save a session during evaluation"}
        if {[info exists Recovery]} {error "Finish source recovery before opening or saving a session"}
        if {[info exists ArchiveBusy]} {error "A session file operation is already in progress"}
        set ArchiveBusy 1
        try {
            set storage [dict getdef $options storage [namespace inscope [info object namespace $Evaluator] {my SessionStorage}]]
            set interactive [expr {![dict exists $options path]}]
            if {!$interactive} {
                set path [dict get $options path]
                if {$path eq {}} {error "Expected a session filename"}
            } elseif {$operation eq {save} && $ArchivePath ne {}} {
                set path $ArchivePath
            } else {
                set args [list -parent $WidgetsPaths(topWinPath) -defaultextension .sts \
                        -filetypes {{{SpiceTraceSurfer session} {.sts}} {{All files} *}}]
                if {$ArchivePath ne {}} {lappend args -initialdir [file dirname $ArchivePath]}
                if {$operation eq {open}} {
                    set path [tk_getOpenFile {*}$args -title {Open Session}]
                } else {
                    set name [file tail $ArchivePath]
                    if {$name eq {}} {set name session.sts}
                    set title [expr {$storage eq {snapshot} ? "Save Snapshot As" : "Save Session As"}]
                    set path [tk_getSaveFile {*}$args -title $title -initialfile $name]
                }
                if {$path eq {}} {return}
            }
            set path [file normalize $path]
            if {$operation eq {open}} {
                set recover [expr {$interactive || [dict exists $options recover]}]
                return [my OpenSession $path $recover [dict getdef $options relink {}]]
            }
            set key [my FilePathKey $path]
            if {[dict exists $FileDataSources $key] || $key eq [my FilePathKey $PreferenceFile] ||
                    [::spicetracesurfer::gui::commands::Call $WidgetsPaths(editor) FilePage $path] ne {}} {
                error "Cannot overwrite a source, open script or preferences file with a session: $path"
            }
            set archive [::spicetracesurfer::SessionFile new $path]
            try {
                set args [list -storage $storage]
                if {[dict exists $options history]} {lappend args -history [dict get $options history]}
                $archive save [self] {*}$args
            } finally {
                $archive destroy
            }
            namespace inscope [info object namespace $Evaluator] [list my SessionStorage $storage]
            my SessionPath $path
            my Log notice session "Saved $storage session to $path" [dict create file $path]
            return $path
        } finally {
            unset ArchiveBusy
        }
    }
    method OpenSession {path interactive relink} {
        # Offer recovery only on request or when opening from the native chooser.
        #  path - Normalized session filename.
        #  interactive - Whether to open a recovery dialog for unresolved files.
        #  relink - Explicit source replacements, if any.
        try {
            return [my OpenPeer $path $relink {}]
        } trap {SPICETRACESURFER SESSION MISSING} {message options} - \
          trap {SPICETRACESURFER SESSION CHANGED} {message options} {
            if {!$interactive} {return -options $options $message}
            my ShowRecovery $path $relink
        }
    }
    method OpenPeer {path relink approved} {
        # Open an independent window only after the loader checks every replacement.
        #  path - Session archive.
        #  relink - Explicit replacement paths.
        #  approved - Changed input signatures explicitly approved by the user.
        set config {-noconfig}
        if {$PreferenceFile ne {}} {set config [list -configdir [file dirname $PreferenceFile]]}
        if {[dict size $approved]} {lappend config -approved $approved}
        set result [Session openWindow $path $config $relink]
        my Log notice session "Opened session in a new window: $path" [dict create file $path]
        return $result
    }

    ### Source recovery
    variable Recovery
    method RecoveryInfo {} {
        # Return the active recovery draft without widget names or private callbacks.
        if {![info exists Recovery]} {return}
        return [dict remove $Recovery window focus grab grabstatus relink]
    }
    method ShowRecovery {path relink} {
        # Collect every external link in a single nonblocking modal window.
        #  path - Archive that could not open.
        #  relink - Any replacements already supplied by the caller.
        set owner $WidgetsPaths(topWinPath)
        set w [string trimright $owner .].recovery
        set previous [grab current $owner]
        set status [expr {$previous eq {} ? "none" : [grab status $previous]}]
        set Recovery [dict create type recovery title {Recover session sources} path $path relink $relink \
                window $w focus [focus] grab $previous grabstatus $status rows {} selected {} message {} ready 0]
        try {
            toplevel $w
            wm withdraw $w
            WindowReveal prepare $w
            wm transient $w $owner
            wm title $w [dict get $Recovery title]
            wm protocol $w WM_DELETE_WINDOW [namespace code {my GuiAction dialog cancel}]
            bind $w <Escape> [namespace code {my GuiAction dialog cancel}]
            set f [ttk::frame $w.form -padding 12]
            pack $f -expand true -fill both
            ttk::label $f.title -text "Locate files for [file tail $path]"
            grid $f.title -row 0 -columnspan 3 -sticky w -pady {0 8}
            set t [ttk::treeview $f.files -show headings -columns {name status file} -height 7 -selectmode browse]
            foreach {key title width} {name Source 165 status Status 110 file {Candidate file} 390} {
                $t heading $key -text $title -anchor w
                $t column $key -width $width -stretch [expr {$key eq {file}}]
            }
            ttk::scrollbar $f.scroll -command [list $t yview]
            $t configure -yscrollcommand [list $f.scroll set]
            grid $t -row 1 -column 1 -sticky nsew
            grid $f.scroll -row 1 -column 2 -sticky ns
            GridScrollbar $f.scroll
            grid columnconfigure $f 1 -weight 1
            grid rowconfigure $f 1 -weight 1
            bind $t <<TreeviewSelect>> [namespace code {my RecoverySelection}]
            ttk::label $f.original -wraplength 630 -justify left
            grid $f.original -row 2 -columnspan 3 -sticky ew -pady 6
            set a [ttk::frame $f.actions]
            grid $a -row 3 -columnspan 3 -sticky w
            foreach {op label} {locate {Locate file...} directory {Locate directory...} usechanged {Use changed file}} {
                pack [ttk::button $a.$op -text $label -command [namespace code [list my RecoveryButton $op]]] \
                        -side left -padx {0 6}
            }
            ttk::label $f.warning -wraplength 630 -justify left -text {Using a changed file marks dependent calculations\
                    stale and removes their waveforms. Check the selected file before accepting.}
            grid $f.warning -row 4 -columnspan 3 -sticky ew -pady {10 4}
            ttk::label $f.error -style DialogError.TLabel -wraplength 630 -justify left
            grid $f.error -row 5 -columnspan 3 -sticky ew
            set b [ttk::frame $f.buttons]
            grid $b -row 6 -columnspan 3 -sticky e -pady {6 0}
            foreach {op label} {accept {Open Session} cancel Cancel} {
                pack [ttk::button $b.$op -text $label -command [namespace code [list my RecoveryButton $op]]] \
                        -side left -padx {6 0}
            }
            my ReviewRecovery $relink
            ::tk::PlaceWindow $w widget $owner
            grab set $w
            focus $t
        } on error {message options} {
            my CloseRecovery
            return -options $options $message
        }
        return
    }
    method CloseRecovery {} {
        # Release the dialog and return focus and any previous grab to their owners.
        set state $Recovery
        unset Recovery
        destroy [dict get $state window]
        set grab [dict get $state grab]
        if {$grab ne {} && [winfo exists $grab]} {
            if {[dict get $state grabstatus] eq {global}} {grab set -global $grab} else {grab set $grab}
        }
        set focus [dict get $state focus]
        if {$focus ne {} && [winfo exists $focus]} {focus $focus}
        return
    }
    method RecoverySelection {} {
        # Send native changes through the same operation as scripted selection.
        if {![info exists Recovery]} {return}
        set t [dict get $Recovery window].form.files
        set id [lindex [$t selection] 0]
        if {$id ne {} && $id ne [dict get $Recovery selected]} {my GuiAction dialog select $id}
    }
    method RecoveryButton {operation} {
        # Supply the current source ID to controls that act on a single row.
        #  operation - Public dialog operation.
        set id [dict get $Recovery selected]
        set args {}
        if {$operation in {locate usechanged}} {lappend args $id}
        if {$operation eq {usechanged}} {lappend args [expr {![dict get $Recovery rows $id approved]}]}
        my GuiAction dialog $operation {*}$args
    }
    method ReviewRecovery {relink {only {}} {directory false}} {
        # Commit checked candidates together. Keep approvals only for unchanged signatures.
        #  relink - Candidate filenames.
        #  only - Optional subset of IDs.
        #  directory - Only adopt exact matches from a bulk directory search.
        set archive [::spicetracesurfer::SessionFile new [dict get $Recovery path]]
        try {
            set rows [$archive review $relink $only]
        } finally {
            $archive destroy
        }
        set count 0
        dict for {id row} $rows {
            if {$directory && [dict get $row status] ne {matched}} {continue}
            set old [dict getdef $Recovery rows $id {}]
            dict set row approved [expr {[dict getdef $old approved 0] &&
                    [dict get $old signature] eq [dict get $row signature]}]
            dict set Recovery rows $id $row
            if {[dict exists $relink $id]} {dict set Recovery relink $id [dict get $relink $id]}
            incr count
        }
        if {[dict get $Recovery selected] eq {}} {
            dict for {id row} [dict get $Recovery rows] {
                dict set Recovery selected $id
                if {[dict get $row status] ne {matched}} {break}
            }
        }
        my RenderRecovery
        return $count
    }
    method RenderRecovery {{message {}}} {
        # Synchronize the visible rows, draft and acceptance state.
        #  message - Optional validation error to show inline.
        set f [dict get $Recovery window].form
        set t $f.files
        set ready 1
        dict for {id row} [dict get $Recovery rows] {
            set status [dict get $row status]
            if {[dict get $row approved]} {set status approved}
            if {$status in {missing changed}} {set ready 0}
            if {![$t exists $id]} {$t insert {} end -id $id}
            $t item $id -values [list [dict get $row name] [string totitle $status] [dict get $row path]]
        }
        set id [dict get $Recovery selected]
        set row [dict get $Recovery rows $id]
        if {[$t selection] ne $id} {$t selection set $id}
        $t focus $id
        $t see $id
        $f.original configure -text "Original: [dict get $row original]\nCandidate: [dict get $row path]"
        $f.actions.usechanged configure -state [expr {[dict get $row status] eq {changed} ? "normal" : "disabled"}] \
                -text [expr {[dict get $row approved] ? "Revoke approval" : "Use changed file"}]
        $f.buttons.accept configure -state [expr {$ready ? "normal" : "disabled"}]
        $f.error configure -text $message
        dict set Recovery ready $ready
        dict set Recovery message $message
    }
    method RecoveryAction {operation {options {}}} {
        # Apply a control operation to the pending open, never to the current model.
        #  operation - select, locate, directory, usechanged, accept or cancel.
        #  options - Parsed arguments for the operation.
        if {![info exists Recovery]} {error {No recovery dialog is active}}
        if {[info exists ArchiveBusy]} {error {A session file operation is already in progress}}
        set ArchiveBusy 1
        try {
            set w [dict get $Recovery window]
            set path [dict get $Recovery path]
            set relink [dict get $Recovery relink]
            if {[dict exists $options id]} {
                set id [dict get $options id]
                if {![dict exists $Recovery rows $id]} {error "Unknown source ID '$id'"}
                set row [dict get $Recovery rows $id]
                dict set Recovery selected $id
            }
            switch $operation {
                select {
                    my RenderRecovery
                    return $id
                }
                locate {
                    if {[dict exists $options path]} {
                        set candidate [dict get $options path]
                    } else {
                        set candidate [tk_getOpenFile -parent $w -title "Locate [dict get $row name]" \
                                -initialdir [file dirname $path]]
                        if {$candidate eq {}} {return}
                    }
                    dict set relink $id [file normalize $candidate]
                    my ReviewRecovery $relink [list $id]
                    return [dict get $Recovery rows $id status]
                }
                directory {
                    if {[dict exists $options path]} {
                        set dir [dict get $options path]
                    } else {
                        set dir [tk_chooseDirectory -parent $w -title {Locate source directory} \
                                -initialdir [file dirname $path] -mustexist 1]
                        if {$dir eq {}} {return}
                    }
                    if {![file isdirectory $dir]} {error "Not a directory: $dir"}
                    set ids {}
                    dict for {sid item} [dict get $Recovery rows] {
                        if {[dict get $item status] eq {matched} || [dict get $item approved]} {continue}
                        set tail [file tail [string map {\\ /} [dict get $item original]]]
                        if {$tail in {{} . ..} || [file pathtype $tail] ne {relative}} {continue}
                        dict set relink $sid [file normalize [file join $dir $tail]]
                        lappend ids $sid
                    }
                    if {![llength $ids]} {return 0}
                    set count [my ReviewRecovery $relink $ids true]
                    if {!$count} {my RenderRecovery {No matching files found in this directory.}}
                    return $count
                }
                usechanged {
                    if {[dict get $row status] ne {changed}} {error "Source $id has no changed file to approve"}
                    set enabled [expr {!![dict get $options enabled]}]
                    dict set Recovery rows $id approved $enabled
                    my RenderRecovery
                    return $enabled
                }
                cancel {return [my CloseRecovery]}
                accept {
                    if {$Evaluating} {error {Cannot open a session during evaluation}}
                    if {![dict get $Recovery ready]} {error {Resolve all missing and changed files before opening.}}
                    set approved {}
                    dict for {sid item} [dict get $Recovery rows] {
                        if {[dict get $item approved]} {dict set approved $sid [dict get $item signature]}
                    }
                    try {
                        set result [my OpenPeer $path $relink $approved]
                    } on error {message opts} {
                        my ReviewRecovery $relink
                        return -options $opts $message
                    }
                    my CloseRecovery
                    return $result
                }
            }
        } on error {message opts} {
            if {[info exists Recovery]} {my RenderRecovery $message}
            return -options $opts $message
        } finally {
            unset ArchiveBusy
        }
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
        foreach {label operation accelerator key} {
            {Open Session...} open Ctrl+O Control-o
            {Save Session} save Ctrl+S Control-s
            {Save Session As...} saveas Ctrl+Shift+S Control-Shift-S
        } {
            $fileMenu add command -label $label -accelerator $accelerator \
                    -command [namespace code [list my GuiAction session $operation]]
            bind $WidgetsPaths(topWinPath) <$key> +[namespace code [list my SessionShortcut %W $operation]]
        }
        $fileMenu add command -label {Save Snapshot As...} \
                -command [namespace code {my GuiAction session saveas -storage snapshot}]
        $fileMenu add separator
        $fileMenu add command -label "Open raw..." -underline 0\
                -command [namespace code {my GuiAction data browse -type raw}]
        $fileMenu add command -label "Open CSV..." -underline 0\
                -command [namespace code {my GuiAction data browse -type csv}]
        $fileMenu add separator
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
        set WidgetsPaths(dataPanel) [DataPanel $view.dataPanel\
                                             -actioncommand [namespace code {my GuiAction data}] {*}$options]
        bind $WidgetsPaths(dataPanel) <<ValidationFailed>> [namespace code {my Log warn source %d}]
        set WidgetsPaths(properties) [PropertyEditor $view.properties [namespace code {my GuiAction session pickcolor}]]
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
    method SessionEvaluator {} {
        # Check the GUI evaluation guard before saving any samples.
        if {$Evaluating} {error "Cannot save the session during evaluation"}
        return $Evaluator
    }
    method WorkspaceKeys {} {
        # Only interpretation and data presentation travel between user profiles.
        return {phaseUnits polarAngleUnits polarDataCoordinates smithAngleUnits smithDataCoordinates
            smithDataFormat smithZ0 dataGroupByType dataShowHeadings traceLabelFormat
            showPlotTitles showPlotLegend plotGrid trackScroll trackLegendMode trackLegendPosition
            graphLegendPosition graphLegendRows polarLegendPosition polarLegendRows smithGrid smithLegendPosition
            smithLegendRows cursorDigits cursorFormat cursorShowLabels cursorShowCoordinate cursorShowCrossings cursorShowPoints
            cursorChartShowCoordinate cursorChartShowCrossings cursorLabelPosition cursorHorizontalLabelPosition
            cursorChartLabelPosition cursorPairLabelPosition cursorHorizontalPairLabelPosition}
    }
    method BranchState {tree parent} {
        # Record only expandable rows using public paths.
        #  tree - Data treeview.
        #  parent - Current parent.
        set result {}
        foreach row [$tree children $parent] {
            if {[$tree tag has trace $row]} {continue}
            set path [::spicetracesurfer::gui::commands::data::ItemPath $tree $row]
            dict set result $path [$tree item $row -open]
            set result [dict merge $result [my BranchState $tree $row]]
        }
        return $result
    }
    method WorkspaceSnapshot {history} {
        # Capture navigation without activating property editors or computing measurements.
        #  history - Include optional console and activity history.
        set tree [$WidgetsPaths(dataPanel) subwidget treeview]
        set target [my PropertyAddress]
        set props [::spicetracesurfer::gui::commands::Call $WidgetsPaths(properties) RecordingState]
        set state [dict create preferences [dict filter $Preferences key {*}[my WorkspaceKeys]] \
                click [my ClickSelect] context [my ConsoleContext {}] filter [my Execute data filter] \
                sort [my Execute data sort] columns [my Execute data columns] branches [my BranchState $tree {}] \
                selected [my Execute data selected] focus [my Execute data focus] inspector [my InspectorPage {}] \
                target $target properties [dict filter $props key active widths x y] \
                sheets [$WidgetsPaths(cursorTable) workspace] plot [my Execute plot focused] panel [my Execute panel focused] \
                log [$ActivityView filter {}]]
        foreach axis {x y} {dict set state $axis [lindex [$tree ${axis}view] 0]}
        foreach col {name type numtype length axis} {
            dict set state column $col [::spicetracesurfer::gui::commands::Call $WidgetsPaths(dataPanel) ColumnSettings $col]
        }
        foreach source [$tree children {}] {
            set id [info object creationid $source]
            if {[info exists SourceRenameEnabled($id)]} {
                dict set state rename [$source configure -name] $SourceRenameEnabled($id)
            }
        }
        lassign [::spicetracesurfer::gui::commands::Call $ActivityView RecordingState] ids position
        dict set state sash $position
        set w $::tkcon::PRIV(console)
        if {[$w compare limit < end]} {
            dict set state draft [$w get limit end-1c]
            dict set state caret [expr {max(0,[$w count -chars limit insert])}]
            dict set state consoleY [lindex [$w yview] 0]
        }
        if {$history} {
            # A save submitted in TkCon runs with limit at end until the next prompt.
            set end [expr {[$w compare limit < end] ? "output" : "end-1c"}]
            dict set state transcript [$w get 1.0 $end]
            dict set state commands [dict values [my Execute console history]]
            dict set state entries [$History entries]
            dict set state selection $ids
        }
        return $state
    }
    method RestoreInspector {state} {
        # Resolve navigation against the new tree. Relinked inputs can lack a saved row.
        #  state - Workspace dictionary.
        set tree [$WidgetsPaths(dataPanel) subwidget treeview]
        set sources [::spicetracesurfer::gui::commands::Sources [self]]
        dict for {name enabled} [dict getdef $state rename {}] {
            if {[dict exists $sources $name]} {my sourceRenameEnabled [dict get $sources $name] $enabled}
        }
        my Execute data columns [dict get $state columns]
        foreach col {name type numtype length axis} {
            set options [dict get $state column $col]
            if {[dict getdef $options autowidth false]} {dict unset options width}
            my Execute data column $col {*}[::spicetracesurfer::gui::commands::Switches $options]
        }
        set filter [dict get $state filter]
        my Execute data filter -enabled [dict get $filter -enabled] -pattern [dict get $filter -pattern] \
                -mode [dict get $filter -mode]
        set sort [dict get $state sort]
        my Execute data sort -column [dict get $sort -column] -direction [dict get $sort -direction]
        set item ::spicetracesurfer::gui::commands::data::Item
        dict for {path open} [dict get $state branches] {
            if {![catch {$item [self] $path $sources} row]} {$tree item $row -open $open}
        }
        ::spicetracesurfer::gui::commands::Call $WidgetsPaths(dataPanel) SyncFoldButton
        set rows {}
        foreach path [dict get $state selected] {
            if {![catch {$item [self] $path $sources} row]} {lappend rows $row}
        }
        $tree selection set $rows
        if {![catch {$item [self] [dict get $state focus] $sources} row]} {$tree focus $row}
        set target [dict get $state target]
        set RestoringInspector 1
        try {
            if {[llength $target] && ![catch {my Execute session properties {*}$target}]} {
                set sheet [dict get $state properties]
                dict for {column width} [dict get $sheet widths] {
                    my Execute session propertycolumn $column -width $width
                }
                set field [dict get $sheet active]
                if {$field in [my Execute session propertylist]} {
                    ::spicetracesurfer::gui::commands::Call $WidgetsPaths(properties) NavigateRow $field activate
                }
            }
            my InspectorPage [dict get $state inspector]
            my ShowInspectorPage
        } finally {
            unset RestoringInspector
        }
    }
    method RestoreWorkspace {state} {
        # Apply content first, then position viewports after Tk has measured the restored panes.
        #  state - Workspace dictionary from the archive.
        my ClickSelect [dict get $state click]
        my RestoreInspector $state
        $WidgetsPaths(cursorTable) restoreWorkspace [dict get $state sheets]
        set filter [dict get $state log]
        my Execute log filter -level [dict get $filter level] -category [dict get $filter category]
        if {[dict exists $state entries]} {
            set mapping [$History restoreEntries [dict get $state entries]]
            set selected {}
            foreach id [dict get $state selection] {
                if {[dict exists $mapping $id]} {lappend selected [dict get $mapping $id]}
            }
            catch {$ActivityView selection [dict create ids $selected]}
        }
        my RestoreConsole $state
        update idletasks
        $WidgetsPaths(editor) restoreViews
        foreach plot [$WidgetsPaths(plotsPanel) plotWindows] {$plot restoreViewport}
        set tree [$WidgetsPaths(dataPanel) subwidget treeview]
        foreach axis {x y} {
            $tree ${axis}view moveto [dict get $state $axis]
            if {[my PropertyAddress] ne {}} {
                my Execute session propertyview $axis moveto [dict get $state properties $axis]
            }
        }
        if {[dict get $state sash] ne {}} {catch {$ActivityView sashpos [dict get $state sash]}}
        if {[dict exists $state consoleY]} {$::tkcon::PRIV(console) yview moveto [dict get $state consoleY]}
        if {[dict get $state plot] ne {}} {
            catch {my Execute plot focus [dict get $state plot]}
        } elseif {[dict get $state panel] ne {}} {
            catch {my Execute panel focus [dict get $state panel]}
        }
    }
    method RestoreConsole {state} {
        # Insert plain text and import history without submitting the draft.
        #  state - Saved workspace, optionally including the console transcript.
        my ConsoleContext [dict get $state context]
        set w $::tkcon::PRIV(console)
        if {[dict exists $state transcript]} {
            $w delete 1.0 output
            $w insert 1.0 [dict get $state transcript] stdout
            $w mark set output "1.0 + [string length [dict get $state transcript]] chars"
        }
        if {[dict exists $state draft]} {
            ::spicetracesurfer::gui::commands::console::ReplaceInput [dict get $state draft]
            set caret [dict get $state caret]
            if {![string is integer -strict $caret] || $caret < 0} {error "Invalid console caret"}
            $w mark set insert "limit + $caret chars"
        }
        # A peer has its own interpreter. Never clear an embedding application's history.
        if {[dict exists $state commands]} {
            set previous [dict values [my Execute console history]]
            set scripts [dict get $state commands]
            if {$scripts ne $previous} {
                foreach script $scripts {::tkcon::EvalSlave history add $script}
            }
            set ::tkcon::PRIV(event) [::tkcon::EvalSlave history nextid]
        }
    }
    method SessionSnapshot {ids {history {}}} {
        # Capture GUI state using the same identities as the model.
        #  ids - Trace object to archive ID map.
        #  history - Per-save override, or empty to use the committed preference.
        if {$history eq {}} {set history [dict get $Preferences sessionIncludeHistory]}
        set roles {}
        dict for {role pane} $ToggleablePanes {
            dict set roles $role [dict get $pane frame]
        }
        set w $WidgetsPaths(topWinPath)
        set layout [dict create version 1 geometry [wm geometry $w] maximized [expr {[my WindowState $w {}] eq {zoomed}}]\
                main [$WidgetsPaths(topLayout) snapshot] roles $roles firstActivity $FirstActivity\
                plots [$WidgetsPaths(plotsPanel) sessionSnapshot $ids] editor [$WidgetsPaths(editor) layoutSnapshot]\
                commands $Recorded mode $RecordingMode workspace [my WorkspaceSnapshot $history]]
        return $layout
    }
    method DefaultFrames {manager} {
        # Build the initial topology and reserve the three initially hidden return slots.
        #  manager - Fresh main splitlayout.
        set rootNode [$manager root]
        lassign [$manager split $rootNode -orient horizontal -ratio 0.2] leftNode rightNode
        $manager constraints $leftNode -nodestroy yes
        $manager constraints $rightNode -nodestroy yes
        lassign [$manager split $rightNode -orient vertical -ratio 0.8] topRightNode bottomRightNode
        set leftNodeFrame [$manager frame $leftNode]
        $manager header $leftNode -title Inspector
        set topRightNodeFrame [$manager frame $topRightNode]
        $manager header $topRightNode -title {Plots panel}
        # Reserve the lower half of the Inspector column for the measurement sheet.
        lassign [$manager split $leftNode -orient vertical -ratio 0.5] inspectorNode tableNode
        set tableFrame [$manager frame $tableNode]
        $manager header $tableNode -title {Cursor measurements} -closeaction hide
        $manager minsize $tableNode 300 150
        $manager hide $tableNode
        # Establish the editor's return slot before hiding it.
        lassign [$manager split $bottomRightNode -orient horizontal -ratio 0.5] bottomRightNode editorNode
        set bottomRightNodeFrame [$manager frame $bottomRightNode]
        $manager header $bottomRightNode -title Console
        set editorFrame [$manager frame $editorNode]
        $manager header $editorNode -title {Script editor}
        $manager minsize $editorNode 300 200
        # Reserve a docking position below the console without mapping an extra window.
        lassign [$manager split [$manager locate $bottomRightNodeFrame] -orient vertical] consoleNode logNode
        set frame [$manager frame $logNode]
        $manager header $logNode -title {Activity log} -closeaction hide
        $manager minsize $logNode 320 200
        $manager hide $logNode
        $manager hide $editorNode
        return [dict create dataPanel $leftNodeFrame plotsPanel $topRightNodeFrame cursorTable $tableFrame\
                console $bottomRightNodeFrame editor $editorFrame activity $frame]
    }
    method RestoreFrames {manager layout} {
        # Map saved frame tokens to freshly allocated frames, including hidden and floating panes.
        #  manager - Fresh main splitlayout.
        #  layout - GUI snapshot containing the main layout and the six panel roles.
        set roles [dict get $layout roles]
        set snapshot [dict get $layout main]
        set required {activity console cursorTable dataPanel editor plotsPanel}
        if {[lsort [dict keys $roles]] ne $required ||
                [lsort [dict values $roles]] ne [lsort [dict keys [dict get $snapshot panes]]]} {
            error "Invalid main panel mapping"
        }
        set mapping [$manager restore $snapshot]
        return [dict map {role old} $roles {dict get $mapping $old}]
    }
    method CreateTopLayout {options layout} {
        # Populate default or restored frames through the same widget factories and callback bindings.
        #  options - Dictionary of constructor option lists keyed by widget role.
        #  layout - GUI snapshot or empty for the initial workspace.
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
        if {$layout eq {}} {
            set frames [my DefaultFrames $manager]
            set plots {}
            set editor {}
            set FirstActivity true
        } else {
            set frames [my RestoreFrames $manager $layout]
            set plots [dict get $layout plots]
            set editor [dict get $layout editor]
            if {$plots eq {} || $editor eq {}} {error "Missing nested layout"}
            set FirstActivity [dict get $layout firstActivity]
        }
        set leftNodeFrame [dict get $frames dataPanel]
        set topRightNodeFrame [dict get $frames plotsPanel]
        set bottomRightNodeFrame [dict get $frames console]
        set editorFrame [dict get $frames editor]
        my CreateInspector $leftNodeFrame [dict getdef $options dataPanel {}]
        dict set ToggleablePanes dataPanel [dict create name Inspector frame $leftNodeFrame]
        bind $WidgetsPaths(dataPanel) <<DataPanelContext>> [namespace code {my DataContextMenu %d}]
        set WidgetsPaths(plotsPanel) [PlotsPanel $topRightNodeFrame.plotsPanel\
                -layout $plots -actioncommand [namespace code {my PlotAction}]\
                -keepfocuscommand [namespace code {my ConsoleHasFocus}] {*}[dict getdef $options plotsPanel {}]]
        bind $WidgetsPaths(plotsPanel) <<ValidationFailed>> [namespace code {my Log warn plot %d}]
        pack $WidgetsPaths(plotsPanel) -expand 1 -fill both
        dict set ToggleablePanes plotsPanel [dict create name {Plots panel} frame $topRightNodeFrame]
        set frame [dict get $frames cursorTable]
        set WidgetsPaths(cursorTable) [CursorTable $frame.table [namespace code {my MeasurementPlots}]\
                [namespace code {my CursorTableAction}]]
        pack $WidgetsPaths(cursorTable) -fill both -expand 1
        dict set ToggleablePanes cursorTable [dict create name {Cursor measurements} frame $frame]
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
        dict set ToggleablePanes console [dict create name Console frame $bottomRightNodeFrame]
        set WidgetsPaths(editor) [ScriptEditor $editorFrame.editor [namespace code {my EditorAction}] $editor]
        pack $WidgetsPaths(editor) -fill both -expand 1
        bind $WidgetsPaths(editor) <<ScriptDisableConfirmation>>\
                [namespace code {my DisableConfirmation editorConfirmClose}]
        bind $WidgetsPaths(editor) <<ScriptActivity>> [namespace code {my EditorActivity %d}]
        dict set ToggleablePanes editor [dict create name {Script editor} frame $editorFrame]
        set frame [dict get $frames activity]
        set ActivityView [ActivityLog new $frame.log $History [namespace code {my GuiAction log}]]
        dict set ToggleablePanes activity [dict create name {Activity log} frame $frame]
        # Keep the menu, toolbar and status bar outside the serialized layout.
        my CreateMenu
        pack $WidgetsPaths(menubarPath) -side top -fill x -before $WidgetsPaths(topLayout)
        my CreateToolbar
        # Keep the activity row anchored to the main window when the console floats or hides.
        set bar [string trimright $WidgetsPaths(topWinPath) .].statusBar
        set WidgetsPaths(statusBar) [StatusBar $bar $History [namespace code {my GuiAction log show}]]
        pack $WidgetsPaths(statusBar) -side bottom -fill x -before $manager
    }
    ### Activity history and notifications
    method Log {level category message {details {}}} {
        # Record an outcome without changing the return value of its caller.
        #  level - Logger severity.
        #  category - Originating subsystem.
        #  message - Short result summary.
        #  details - Structured fields for inspection and export.
        $History write $level $category $message $details
    }
    method NotifyActivity {entry} {
        # Update the view once it exists.
        #  entry - Accepted activity dictionary or empty on clear.
        if {([info exists ActivityView]) && ([info exists WidgetsPaths(statusBar)])} {
            $ActivityView notify $entry
            $WidgetsPaths(statusBar) notify $entry [dict get $Preferences logNotifyLevel]
        }
    }
    method ConfigureActivity {} {
        # Apply the live collection and display preferences.
        $History configure [dict get $Preferences logLevel] [dict get $Preferences logMaxEntries]
        $ActivityView configure $Preferences
    }
    method ShowActivity {manager id state} {
        # Float once, then honour the user's last placement.
        #  manager - Outer splitlayout.
        #  id - Pane identifier or hidden frame.
        #  state - Current placement.
        if {$state eq {hidden}} {
            if {$FirstActivity} {
                $manager show $id -state floating -onclose hide
                wm title $id {Activity log}
                wm geometry $id 780x400
                set FirstActivity false
            } else {
                $manager show $id
            }
        }
        $WidgetsPaths(statusBar) acknowledge
    }
    method Activity {operation args} {
        # Dispatch non-recorded activity operations.
        #  operation - Public history or view command.
        #  args - Parsed options.
        switch -- $operation {
            status -
            acknowledge {
                return [$WidgetsPaths(statusBar) $operation]
            }
            entries -
            clear {
                return [$History $operation {*}$args]
            }
            show {
                my CheckFocusRequest
                set previous $Executing
                set Executing 1
                try {
                    ::spicetracesurfer::gui::commands::panel [self] show {Activity log}
                    if {$Recording} {
                        my RememberLayout panel
                    }
                } finally {
                    set Executing $previous
                }
                set frame [dict get $ToggleablePanes activity frame]
                set top [winfo toplevel $frame]
                if {[wm state $top] in {withdrawn iconic}} {
                    wm deiconify $top
                }
                raise $top
                focus $frame.log.entries
                return
            }
            default {
                return [$ActivityView $operation {*}$args]
            }
        }
    }
    method SaveActivity {opts} {
        # Write the filtered view, using the file dialog's overwrite confirmation when interactive.
        #  opts - Parsed file and force switches.
        set flags {WRONLY CREAT}
        if {[dict exists $opts file]} {
            set path [dict get $opts file]
            lappend flags [expr {[dict exists $opts force] ? {TRUNC} : {EXCL}}]
        } else {
            set path [tk_getSaveFile -parent [winfo toplevel [dict get $ToggleablePanes activity frame]]\
                              -defaultextension .log -initialfile activity.log]
            if {$path eq {}} {
                return
            }
            lappend flags TRUNC
        }
        set text [$ActivityView format]
        set channel [open $path $flags]
        try {
            fconfigure $channel -encoding utf-8 -translation lf
            if {$text ne {}} {
                puts $channel $text
            }
        } finally {
            close $channel
        }
        return $path
    }
    method ConsoleError {command operation} {
        # Observe only rendered errors. Caught script failures and ordinary stderr never reach WriteError.
        #  command - TkCon error command with widget, message and stack.
        #  operation - Execution trace phase.
        lassign $command name widget message stack
        # Host errors were recorded with their original return options by ReportError.
        if {[llength $command] == 5} {
            my Log error evaluation $message [dict create errorInfo $stack]
        }
    }
    method RevealConsole {} {
        # Restore a hidden console in its previous docking state after TkCon displays an error.
        my RevealPanel console
    }
    method RevealPanel {key} {
        # Reveal a pane for transient feedback or navigation without recording a layout edit.
        #  key - Toggleable pane key, such as console, editor or dataPanel.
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
    method ReportError {message options {category session} {level error}} {
        # Display one diagnostic with the original stack available through TkCon's error link.
        #  message - User-facing description.
        #  options - Tcl return options from catch, try or the background exception handler.
        #  category - Originating subsystem.
        #  level - Warnings for rejected drafts, errors for failed operations.
        set stack [dict getdef $options -errorinfo {}]
        my Log $level $category $message [dict create errorCode [dict getdef $options -errorcode {}] errorInfo $stack]
        ::tkcon::EmbeddedError $message $stack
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
            set categories {data source trace trace prefs preferences editor editor record record\
                                    plot plot axis plot waveform plot track plot view plot}
            set category [dict getdef $categories $group session]
            if {$operation eq {evaluate}} {
                set category evaluation
            } elseif {$operation in {export exportdialog exportaccept}} {
                set category export
            }
            my ReportError $message $options $category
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
        set result [SettingsStore write $file $values]
        my Log notice preferences "Saved preferences to $file" [dict create file $file]
        return $result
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
        my Log notice preferences "Loaded preferences from $file" [dict create file $file]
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
        set pending [dict create]
        if {($PreferenceFile eq {}) || ![file exists $PreferenceFile]} {
            return
        }
        if {[catch {SettingsStore read $PreferenceFile} values]} {
            lappend warnings $values
            return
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
        if {$Executing && $RecordingOwner eq {menu invoke}} {
            # File operations need resolved paths and any pending preferences draft.
            return [my DelegateMenu PreferenceFileAction $action]
        }
        set arguments [list]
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
            my ReportError $message $options preferences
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
                                                   -actioncommand [namespace code {my Execute prefs}]\
                                                   -applycommand [namespace code {my Execute prefs set}]\
                                                   -storagecommand [namespace code {my PreferenceFileAction}]\
                                                   -globalenabled [expr {$PreferenceFile ne {}}]]
        }
        if {$Recording && ($RecordingMode eq {interface})} {
            my ObservePreferenceEvents
        }
        bind $WidgetsPaths(preferences) <<ValidationFailed>> [namespace code {my Log warn preferences %d}]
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
        #  frame - Stable content frame associated with the selected View menu entry.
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
        #  kind - Source, RAW plot, trace, plot, track, waveform, cursor, pair or axis identifier.
        #  object - Model object or PlotWindow.
        #  member - Track name, waveform name, cursor ID, pair ID, RBC axis ID or empty.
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
            plot - track - waveform - axis - cursor - pair {
                dict for {title record} [::spicetracesurfer::gui::commands::Graphs $WidgetsPaths(plotsPanel)] {
                    if {[dict get $record window] eq $object} {
                        if {$kind eq {plot}} {
                            return [list $title]
                        }
                        if {$kind eq {pair}} {
                            if {$member ni [[$object cursors] pair list]} {
                                return
                            }
                            return [list $title $member]
                        }
                        if {$kind eq {cursor}} {
                            if {$member ni [[$object cursors] ids]} {
                                return
                            }
                            return [list $title $member]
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
        #  member - Optional track name, waveform name, cursor ID, pair ID or RBC axis ID.
        set path [my PropertyPath $kind $object $member]
        if {[llength $path]} {
            my GuiAction session properties $kind {*}$path
        }
    }
    method ShowProperties {kind object member} {
        # Pin the requested object and reveal the shared page, even in a hidden data pane.
        #  kind - Target kind.
        #  object - Object resolved by the public command.
        #  member - Track name, waveform name, cursor ID, pair ID, RBC axis ID or empty.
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
            if {![info exists RestoringInspector]} {my RevealPanel dataPanel}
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
    method PickColor {field} {
        # Open a themed picker for a colour field on the currently pinned object.
        #  field - Inspector key.
        my PropertyAddress
        set editor $WidgetsPaths(properties)
        set policies [$editor colorOptions $field]
        if {[my ActiveDialog] ne {}} {
            error {An application dialog is already open}
        }
        my InspectorPage properties
        $editor cancel
        set info [::spicetracesurfer::gui::commands::Call $editor FieldInfo $field]
        set spec [dict create type color title [dict get $info label] initial [dict get $info value] policies $policies]
        set callback [namespace code [list my ApplyColor $PropertyTarget $field]]
        set form [ModalDialog $editor.color -spec $spec -applycommand $callback]
        bind $form <<ValidationFailed>> [namespace code {my Log warn preferences %d}]
        $form show
    }
    method ApplyColor {target field value} {
        # Reject a stale dialog before using the ordinary validated property edit.
        #  target - Pinned identity at opening.
        #  field - Inspector key.
        #  value - Colour or special policy.
        if {(![llength [my PropertyAddress]]) || ($target ne $PropertyTarget)} {
            error {The inspected object has changed}
        }
        if {$value ne [$WidgetsPaths(properties) value $field]} {
            my ApplyProperty false $field $value
        }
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
        if {$kind eq {pair}} {
            return [my Execute cursor pair info {*}$path]
        }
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
    method CursorWaveformChoices {window tracks} {
        # Map attachment keys to the labels shown in this plot's menus.
        #  window - PlotWindow that owns the cursor.
        #  tracks - Allowed track IDs or all for unrestricted attachments.
        set choices {}
        if {[$window configure -type] eq {graph}} {
            dict set choices free free
        }
        dict set choices -all -all
        foreach wave [$window graph element names] {
            if {($tracks ne {all}) && ([$window graph element cget $wave -track] ni $tracks)} {
                continue
            }
            dict set choices $wave [$window waveformMenuLabel $wave]
        }
        return $choices
    }
    method PrepareCursorProperties {object values fields} {
        # Present effective values and identify explicit appearance overrides.
        #  object - Owning PlotWindow.
        #  values - Cursor definition with resolved guide settings.
        #  fields - Sheet-local definitions.
        set wave [dict get $values waveform]
        if {[$object configure -type] ne {graph}} {
            dict unset fields axis
            dict unset fields crossing
            dict unset fields orientation
            dict set fields labelposition preference cursorChartLabelPosition
            dict set fields position label {Sample + fraction}
            set reading [[$object cursors] values [dict get $values id]]
            dict set values param [dict getdef $values location param [dict getdef $reading param {}]]
            if {[dict exists $values location param]} {
                dict set values position {}
                if {[dict get $reading status] eq {valid}} {
                    dict set values position [expr {[dict get $reading index] + [dict get $reading fraction]}]
                }
            }
            if {[dict get $values locked]} {
                dict unset fields param editor
            }
            if {[dict get $values all]} {
                dict set values waveform -all
            }
        } else {
            dict unset fields param
            set dimension x
            if {[dict get $values orientation] eq {horizontal}} {
                set dimension y
                dict set fields position label {Requested Y}
                dict set fields axis label {Y axis}
                dict set fields labelposition preference cursorHorizontalLabelPosition
            }
            set axes [$object axisReferences {} $dimension]
            if {$wave eq {}} {
                dict set values waveform [expr {[dict get $values all] ? {-all} : {free}}]
                dict set fields axis editor [list choice {*}[dict values $axes]]
            }
            dict set values axis [dict get $axes [dict get $values axis]]
        }
        if {[dict exists $values tracks]} {
            set choices [dict merge {all {All tracks}} [$object trackLabels]]
            set required {}
            if {$wave ne {}} {
                set required [$object graph element cget $wave -track]
            }
            dict set fields tracks editor [list checks $choices [list ::spicetracesurfer::gui::CursorManager\
                                                                         toggleTrack $required]]
            dict set fields tracks display [join [lmap track [dict get $values tracks] {
                dict get $choices $track
            }] {, }]
        } else {
            dict unset fields tracks
        }
        dict set fields waveform display [dict get $values waveform]
        if {[dict get $values waveform] ni {free -all}} {
            dict set fields waveform display [$object waveformMenuLabel $wave]
        }
        set tracks [dict getdef $values tracks all]
        set attachment [dict get $values waveform]
        dict set fields waveform editor [list mapped [namespace code [list my CursorWaveformChoices $object $tracks]]\
                                                 $attachment $attachment]
        if {[dict get $values locked]} {
            dict unset fields position editor
        }
        dict for {key preference} [CursorManager styleMap [$object configure -type]] {
            if {$key in {showcoordinate showcrossings}} {
                dict set fields $key preference $preference
            }
            dict set fields $key inherited [expr {![dict exists $values overrides $key]}]
        }
        dict set values overrides [dict keys [dict get $values overrides]]
        set ordered [dict create]
        foreach key [dict keys $fields] {
            dict set ordered $key [dict get $values $key]
        }
        return [list $ordered $fields]
    }
    method PrepareWaveformProperties {object member values fields} {
        # Defer axis enumeration until the user or a command requests choices.
        #  object - Plot window.
        #  member - Waveform name.
        #  values - Waveform info dictionary.
        #  fields - Local copy of the waveform definitions.
        set values [dict remove $values pen overrides]
        dict set fields name display [$object waveformMenuLabel $member]
        if {[dict getdef $values track {}] ne {}} {
            dict set fields track display [dict get [$object trackLabels] [dict get $values track]]
        }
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
                if {[dict get $values track] ne {}} {
                    dict set fields track display [dict get [$object trackLabels] [dict get $values track]]
                }
                if {![dict exists $values followname]} {
                    dict unset fields name editor
                }
                set loose [dict get $values loose]
                if {[string is boolean -strict $loose]} {
                    dict set values loose [expr {$loose ? {true} : {false}}]
                }
            }
            pair {
                set manager [$object cursors]
                foreach key {from to} {
                    set id [dict get $values $key]
                    set endpoint($key) [$manager configure $id {}]
                    dict set fields $key display "[dict get $endpoint($key) name] ($id)"
                }
                if {[dict getdef $endpoint(from) orientation vertical] eq {horizontal}} {
                    dict set fields labelposition preference cursorHorizontalPairLabelPosition
                }
                dict set fields labelposition inherited [expr {![dict exists $values overrides labelposition]}]
                dict set values overrides [dict keys [dict get $values overrides]]
            }
            cursor {
                return [my PrepareCursorProperties $object $values $fields]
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
            boolean {
                set editor boolean
            }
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
            integer -
            double {
                set editor text
            }
        }
        dict set field editor $editor
        return $field
    }
    method PropertyRows {values fields type} {
        # Build the same ordered rows for PropertyEditor and session propertyinfo.
        #  values - Visible metadata in display order.
        #  fields - Target-specific field definitions.
        #  type - Plot type or empty for unrelated targets.
        set rows [dict create]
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
            if {[dict exists $field inherited]} {
                if {[dict get $field inherited]} {
                    append label { (inherited)}
                }
                if {[lindex $editor 0] eq {choice}} {
                    lappend editor inherit
                }
            }
            dict set rows $key [list $label $value $editor]
            if {[dict exists $field colors]} {
                dict lappend rows $key [dict get $field colors]
            } elseif {[dict exists $field display]} {
                dict lappend rows $key {} [dict get $field display]
            }
        }
        return $rows
    }
    method PropertyTitle {kind path values} {
        # Format a caption without changing the address used by commands.
        #  kind - Target kind.
        #  path - Current public address.
        #  values - Visible metadata.
        switch -- $kind {
            trace {
                set path [lindex $path 0]
            }
            pair -
            cursor -
            track -
            waveform {
                set path [join $path { · }]
            }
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
        if {$kind eq {track}} {
            lset path 1 [dict get [$object trackLabels] $member]
        } elseif {($kind eq {axis}) && ([dict exists $fields track display])} {
            dict set values track [dict get $fields track display]
        } elseif {$kind eq {waveform}} {
            lset path 1 [dict get $fields name display]
        }
        set title [my PropertyTitle $kind $path $values]
        set reset {}
        if {($kind in {plot axis cursor pair}) || (($kind eq {waveform}) && [dict exists $values followlabel])} {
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
        if {$kind eq {pair}} {
            return [my Execute cursor pair reset {*}$path]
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
                pairRename {
                    my Execute cursor pair rename {*}$path $value
                }
                pairPosition {
                    my Execute cursor pair configure {*}$path -labelposition $value
                }
                cursorParameter {
                    set reading [[$object cursors] values $waveform]
                    set hint {}
                    if {[dict exists $reading index]} {
                        set hint [list -hint [dict get $reading index]]
                    }
                    my Execute cursor move {*}$path -param $value {*}$hint
                }
                cursorMove {
                    if {[$object configure -type] eq {graph}} {
                        my Execute cursor move {*}$path $value
                    } else {
                        set index [expr {entier(floor($value))}]
                        my Execute cursor move {*}$path -index $index -fraction [expr {$value - $index}]
                    }
                }
                cursorAttach {
                    if {$value eq {free}} {
                        my Execute cursor detach {*}$path
                    } else {
                        my Execute cursor attach {*}$path $value
                    }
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
            my ReportError $message $options preferences warn
            return false
        }
        return true
    }
    method DataContextMenu {data} {
        # Post the menu for the source, RAW plot or trace under the pointer.
        #  data - Event dictionary with `item`, `tags`, `X` and `Y` fields.
        dict with data {}
        if {{source} in $tags} {
            set menu [my BuildSourceMenu $item]
        } elseif {{trace} in $tags} {
            set menu [my BuildTraceMenu $item]
        } elseif {{rawplot} in $tags} {
            set menu $WidgetsPaths(dataPanel).rawMenu
            destroy $menu
            menu $menu -tearoff 0
            $menu add command -label Properties... -command [namespace code [list my RequestProperties rawplot $item]]
        } else {
            return
        }
        ::spicetracesurfer::gui::PresentTarget [list row $item] $menu $X $Y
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
        set owned [expr {$source in [dict values $FileDataSources]}]
        foreach operation {reload remove} {
            set enabled [expr {$owned && ($operation ne {reload} || [$source snapshotOrigin] eq {})}]
            set state [expr {$enabled ? {normal} : {disabled}}]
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
        set edit [[$WidgetsPaths(editor) subwidget layoutManager] titleedit]
        if {$edit ne {}} {
            return [dict create kind editor target [dict get $edit title] draft [dict get $edit draft]]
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
        set manager [dict get $Managers plot]
        if {[dict get $edit kind] eq {editor}} {
            set manager [$WidgetsPaths(editor) subwidget layoutManager]
        }
        if {[dict exists $opts name]} {
            set name [dict get $opts name]
            if {$tree} {
                set draft [::spicetracesurfer::gui::commands::Call $WidgetsPaths(dataPanel) SetNameDraft $name]
            } else {
                set words [list $name]
                if {$name eq {-help}} {
                    set words [list -- -help]
                }
                set draft [$manager titledraft {*}$words]
            }
        }
        if {$submit} {
            if {$tree} {
                ::spicetracesurfer::gui::commands::Call $WidgetsPaths(dataPanel) SubmitName true false
            } elseif {[dict get $edit kind] eq {editor}} {
                $WidgetsPaths(editor) perform rename [dict get $edit target] $draft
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
        if {($item ne {}) && [[$WidgetsPaths(dataPanel) subwidget treeview] item $item -hidden]} {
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
        set paths [list]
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
        set enabled [list]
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
        bind $w <<ValidationFailed>> [namespace code {my Log warn trace %d}]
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
            return -code error {Select an X vector.}
        }
        set x [dict get $targets [lindex $selected 0]]
        set path [my PropertyPath plot $window {}]
        if {![llength $path] || ![info object isa object $x]} {
            return -code error {The plot or one of the traces is no longer available}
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
        StyledEntry $menu cascade [MenuName $label] -menu $submenu
        foreach record $records {
            set widget [dict get $record path]
            set command [namespace code [list my PlotTrace $action $traces [$widget subwidget graph]]]
            set tracks [dict getdef $record tracks {}]
            if {[llength $tracks] > 1} {
                set choices [menu $submenu.tracks[llength [winfo children $submenu]] -tearoff 0]
                dict for {track caption} [[dict get $record window] trackLabels {} true] {
                    StyledEntry $choices command $caption -command [list {*}$command $track]
                }
                StyledEntry $submenu cascade [MenuName [dict get $record title]] -menu $choices
            } else {
                StyledEntry $submenu command [MenuName [dict get $record title]] -command [list {*}$command {*}$tracks]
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
        return [NameGenerator fileName [my UnavailableSourceNames] $path]
    }
    method FilePathKey {path} {
        # Return the session lookup key for a normalized file path.
        #  path - Absolute normalized path.
        return [NameGenerator fileKey $path]
    }
    method SourceSummary {source verb started} {
        # Count metadata without materialising lazy vectors.
        #  source - Loaded file source.
        #  verb - Completed operation.
        #  started - Start time in milliseconds.
        set plots [$source getRawPlots]
        set traces [dict size [$source getTraces]]
        dict for {key plot} $plots {
            incr traces [dict size [$plot getTraces]]
        }
        set name [$source configure -name]
        set elapsed [expr {[clock milliseconds] - $started}]
        set message [format {%s "%s" — %d plots, %d traces (%d ms)} $verb $name [dict size $plots] $traces $elapsed]
        my Log notice source $message [dict create source $name file [$source configure -filepath]\
                                               plots [dict size $plots] traces $traces durationMs $elapsed]
    }
    method AxisOverrides {} {
        # Inspect only rows with manual axes, without reading any samples.
        set overrides [dict create]
        foreach trace [$WidgetsPaths(dataPanel) treeview tag has axisOverride] {
            dict set overrides $trace [$trace configure -axisstatus]
        }
        return $overrides
    }
    method CheckAxes {before} {
        # Report lost or incompatible manual axes as one consequence of a file change.
        #  before - Trace identities and statuses before replacement or removal.
        set affected [dict create]
        dict for {trace status} $before {
            if {![info object isa object $trace]} {
                continue
            }
            if {[$trace configure -axisoverride] eq {}} {
                dict set affected [$trace path] default
            } elseif {($status eq {valid}) && ([$trace configure -axisstatus] ne {valid})} {
                dict set affected [$trace path] [$trace configure -axisstatus]
            }
        }
        if {[dict size $affected]} {
            my Log warn trace "Manual axes lost or incompatible for [dict size $affected] traces"\
                    [dict create axes $affected]
        }
    }
    method WaveformCount {} {
        # Count plotted copies, including stale results removed by a source change.
        set count 0
        foreach window [$WidgetsPaths(plotsPanel) plotWindows] {
            incr count [llength [$window graph element names]]
        }
        return $count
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
            set started [clock milliseconds]
            my Log debug source "Opening $path"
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
            my SourceSummary $source Loaded $started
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
            if {(($target eq {}) && ([$input configure -source] eq $source)) ||
                    (($axis ne {}) && ([$axis configure -source] eq $source) && (($target eq {}) || ($axis eq $target)))} {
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
        set started [clock milliseconds]
        set count [my WaveformCount]
        set overrides [my AxisOverrides]
        $source reload
        $WidgetsPaths(dataPanel) refreshDataSource $source
        my RefreshCalculations $bindings $inherited
        my SourceSummary $source Reloaded $started
        my CheckAxes $overrides
        set lost [expr {$count - [my WaveformCount]}]
        if {$lost > 0} {
            my Log warn source "Reloading [$source configure -name] removed $lost waveforms"\
                    [dict create source [$source configure -name] removed $lost]
        }
    }
    method RemoveFileSource {source {force false}} {
        # Close a session-owned file and reconnect surviving traces to their fallback axes.
        #  source - DataSource resolved from the current tree.
        #  force - Skip the source removal prompt.
        set key [my FileSourceKey $source]
        set name [$source configure -name]
        set remember false
        if {!$force} {
            lassign [my ConfirmRemoval Source $name $WidgetsPaths(dataPanel)] approved remember
            if {!$approved} {
                return 0
            }
            set key [my FileSourceKey $source]
        }
        set count [my WaveformCount]
        set overrides [my AxisOverrides]
        $Evaluator detach $name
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
        set removed [expr {$count - [my WaveformCount]}]
        my Log notice source "Removed $name and $removed associated waveforms"\
                [dict create source $name removed $removed]
        my CheckAxes $overrides
        if {$remember} {
            my DisableConfirmation confirmSourceRemoval
        }
        return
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
            set title [lindex [my PropertyPath plot $window {}] 0]
            set count [llength $waveforms]
            set created [expr {[dict size [$CalculationDataSource getTraces]] - [dict size $before]}]
            if {$created > 0} {
                my Log debug trace "Created $created projections"
            }
            set target $title
            if {$track ne {}} {
                append target ", $track"
            }
            my Log info plot "Added $count waveforms from [llength $traces] traces to $target"\
                    [dict create plot $title track $track traces [llength $traces] waveforms $count]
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
    method RemoveCalculation {trace {force false}} {
        # Remove a result from this session and reconcile plots using it on either coordinate.
        #  trace - Trace resolved from the current data tree.
        #  force - Skip the calculated trace removal prompt.
        if {[$trace getOwner] ne $CalculationDataSource} {
            return -code error {Only traces from this session's calculation source can be removed}
        }
        set remember false
        if {!$force} {
            lassign [my ConfirmRemoval Trace [$trace configure -name] $WidgetsPaths(dataPanel)] approved remember
            if {!$approved} {
                return 0
            }
        }
        set bindings [$WidgetsPaths(plotsPanel) sourceWaveforms $CalculationDataSource $trace]
        set inherited [my InheritedCoordinates $CalculationDataSource $trace]
        $Evaluator removeResult [$trace configure -name]
        my RefreshCalculations $bindings $inherited
        if {$remember} {
            my DisableConfirmation confirmTraceRemoval
        }
        return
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
        if {[info exists LoadedModel]} {
            set Evaluator [$LoadedModel evaluator]
            set CalculationDataSource [$Evaluator configure -resultsource]
            set panel $WidgetsPaths(dataPanel)
            set names {}
            dict for {id source} [$LoadedModel sources] {
                set name [$source configure -name]
                if {$name in $names || ($source ne $CalculationDataSource && [$source configure -type] ne {file})} {
                    error "Incompatible GUI source '$name'"
                }
                lappend names $name
                set alias [dict getdef [$Evaluator getSources] $name {}]
                if {$alias eq {}} {
                    $Evaluator attach $source
                } elseif {$alias ne $source} {
                    error "Conflicting GUI source alias '$name'"
                }
                $panel addDataSource $source
                if {$source ne $CalculationDataSource} {
                    set path [$source configure -filepath]
                    set key [my FilePathKey $path]
                    if {[dict exists $FileDataSources $key]} {error "Duplicate GUI file '$path'"}
                    dict set FileDataSources $key $source
                    if {[$source snapshotOrigin] ne {}} {
                        set path "Snapshot of [dict get [$source snapshotOrigin] path]"
                    }
                    ::tooltip::tooltip [$panel subwidget treeview] -item [list $source] $path
                }
            }
        } else {
            set CalculationDataSource [::spicetracesurfer::DataSource new calculation calculation]
            set Evaluator [::spicetracesurfer::Evaluator new -resultsource $CalculationDataSource]
            $Evaluator attach $CalculationDataSource
            $WidgetsPaths(dataPanel) addDataSource $CalculationDataSource
        }
        set EvalNamespace [$Evaluator evaluate {namespace current}]
        interp alias {} ${EvalNamespace}::session {} ::app::session
        interp alias {} ${EvalNamespace}::log {} ::app::log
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
        set name [$trace configure -name]
        set verb [dict get {derive Derived publish Published} $operation]
        set size [$trace configure -length]
        my Log info trace "$verb $name — $size [$trace configure -numtype] samples"\
                [dict create trace $name length $size type [$trace configure -numtype]]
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
    method EditorActivity {data} {
        # Collect completed edits, including saves requested while closing a tab.
        #  data - Action and document path or scratch title.
        lassign $data verb name
        my Log info editor "$verb script $name" [dict create document $name]
    }
    method EditorAction {operation args} {
        # Menus and keyboard shortcuts use the same validation as console input.
        #  operation - Editor command selected by the user.
        #  args - Public command arguments.
        #
        # Reveal the console for a nonempty evaluation result without changing its active namespace.
        set result [my GuiAction editor $operation {*}$args]
        if {($operation eq {evaluate}) && ($result ne {})} {
            my RevealConsole
            puts $result
        }
    }
    method RunEditor {target selection} {
        # Keep the original Tcl error stack for the console and the editor's line marker.
        #  target - Execution context, either `app` or `evaluator`.
        #  selection - If true, pass only the selection to the execution callback.
        #
        # Returns: The result of evaluating the requested range.
        set started [clock milliseconds]
        set title [$WidgetsPaths(editor) perform current]
        my Log debug evaluation "Evaluating $title in $target"
        set result [$WidgetsPaths(editor) run [namespace code {my EditorScript}] $target $selection]
        set duration [expr {[clock milliseconds] - $started}]
        set subject [expr {$selection ? "selection in $title" : $title}]
        my Log [expr {$selection ? {info} : {notice}}] evaluation "Evaluated $subject in $target ($duration ms)"\
                [dict create script $title target $target selection $selection durationMs $duration]
        return $result
    }
    method EditorScript {target script} {
        # Evaluate without changing the interactive console namespace.
        #  target - `app` for the application namespace or `evaluator` for the persistent evaluator.
        #  script - Tcl commands from the document or its selected range.
        #
        # Returns: The script result. Clear the evaluation guard for every completion code.
        if {$target eq {evaluator}} {
            return [my EvaluateScript $script]
        }
        if {$Evaluating} {
            return -code error {Cannot nest session evaluations}
        }
        set Evaluating 1
        try {
            namespace eval ::app $script
        } finally {
            set Evaluating 0
        }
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
        bind $w <<ValidationFailed>> [namespace code {my Log error source %d}]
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
                # A vector lookup does not need a usable plotting axis. Cache plot eligibility
                # once per gesture so motion over a graph stays cheap for large selections.
                set plottable 1
                foreach trace $traces {
                    if {[$trace configure -stale] || ([$trace configure -axisstatus] ne {valid})} {
                        set plottable 0
                        break
                    }
                }
                set DragState [dict create state pending item $item traces $traces click $click startX $X startY $Y\
                                       plottable $plottable]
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
                }
                my TraceHover $X $Y
                return -code break
            }
            release {
                my StopTraceScroll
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
                    # Restore before inserting so cleanup cannot move the post-drop cursor back.
                    my TraceDropCaret {}
                    if {$target ne {}} {
                        set traces [dict get $DragState traces]
                        if {[lindex $target 0] in {editor console}} {
                            my GuiAction data inserttrace {*}$target {*}[my TraceArguments $traces]
                        } else {
                            my PlotTrace add $traces {*}$target
                        }
                    }
                } finally {
                    my TraceDrag cancel
                }
            }
            cancel {
                my StopTraceScroll
                my TraceDropCaret {}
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
    method TraceHover {X Y} {
        # Refresh the hit target after either pointer motion or an editor scroll.
        #  X - Pointer screen X coordinate.
        #  Y - Pointer screen Y coordinate.
        set target [my FindDropTarget $X $Y]
        dict set DragState target $target
        my TraceDropCaret $target
        if {$target eq {}} {
            set cursor [expr {[dict get $DragState plottable] ? {X_cursor} : [dict get $DragState cursor]}]
        } else {
            set cursor plus
        }
        $WidgetsPaths(dataPanel) treeview configure -cursor $cursor
        if {[lindex $target 0] eq {editor}} {
            set text [dict get $DragState caret]
            if {[llength [my TraceScrollSteps $text $X $Y]]} {
                # Keep the first deadline while motion events update the pointer position.
                dict set DragState point [list $X $Y]
                if {![dict exists $DragState scroll]} {
                    dict set DragState scroll [after 180 [namespace code {my ScrollTraceDrop}]]
                }
                return
            }
        }
        my StopTraceScroll
    }
    method TraceScrollSteps {text X Y} {
        # Compute signed character and display-line steps inside the editor's edge bands.
        #  text - Active script text widget.
        #  X - Pointer screen X coordinate.
        #  Y - Pointer screen Y coordinate.
        # Returns: View commands and step counts for axes with more content in that direction.
        set steps {}
        set band [winfo pixels $text 15p]
        foreach {view size offset} [list yview [winfo height $text] [expr {$Y - [winfo rooty $text]}]\
                                            xview [winfo width $text] [expr {$X - [winfo rootx $text]}]] {
            if {($view eq {xview}) && ([$text cget -wrap] ne {none})} {
                continue
            }
            set edge [expr {min($band, $size / 4)}]
            set distance [expr {min($offset, $size - 1 - $offset)}]
            if {($distance < 0) || ($distance >= $edge)} {
                continue
            }
            lassign [$text $view] first last
            set speed [expr {$distance < $edge / 3 ? 2 : 1}]
            if {($offset < $edge) && ($first > 0)} {
                lappend steps $view [expr {-$speed}]
            } elseif {($offset >= $size - $edge) && ($last < 1)} {
                lappend steps $view $speed
            }
        }
        return $steps
    }
    method ScrollTraceDrop {} {
        # Continue scrolling under a stationary pointer, only in the original document.
        dict unset DragState scroll
        lassign [dict get $DragState point] X Y
        set text [dict get $DragState caret]
        if {![winfo exists $text] || ($text ne [$WidgetsPaths(editor) subwidget text]) ||\
                    ([winfo containing -displayof $text $X $Y] ne $text) || ([$text cget -state] ne {normal})} {
            my TraceDrag cancel
            return
        }
        set steps [my TraceScrollSteps $text $X $Y]
        if {![llength $steps]} {
            return
        }
        foreach {view count} $steps {
            $text $view scroll $count units
        }
        dict set DragState scroll [after 60 [namespace code {my ScrollTraceDrop}]]
        my TraceHover $X $Y
    }
    method StopTraceScroll {} {
        # Cancel pending edge scrolling before a drop, cancellation or session shutdown.
        if {[info exists DragState] && [dict exists $DragState scroll]} {
            after cancel [dict get $DragState scroll]
            dict unset DragState scroll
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
        lassign [dict getdef $DragState target {}] destination position
        if {$destination in {editor console}} {
            dict set result target $destination
            dict set result index $position
        } elseif {($destination ne {}) && [winfo exists $destination]} {
            set manager [dict get $Managers plot]
            set id [$manager locate $destination -state {docked floating}]
            if {$id ne {}} {
                dict set result plot [$manager header $id -title]
                dict set result track $position
            }
        }
        return $result
    }
    method TraceDropCaret {target} {
        # Let Tk redraw the caret with the text instead of moving a child window over it.
        #  target - Destination returned by FindDropTarget, or empty to restore the cursor.
        lassign $target destination index
        switch -- $destination {
            editor {
                set text [$WidgetsPaths(editor) subwidget text]
            }
            console {
                set text $::tkcon::PRIV(console)
            }
            default {
                set text {}
            }
        }
        set previous [dict getdef $DragState caret {}]
        set origin [namespace current]::dropOrigin
        if {$previous ne $text} {
            if {($previous ne {}) && [winfo exists $previous]} {
                $previous mark set insert $origin
                $previous mark unset $origin
                $previous configure {*}[dict get $DragState caretOptions]
            }
            dict set DragState caret $text
            if {$text ne {}} {
                # A mark follows any console output inserted ahead of the draft during the drag.
                $text mark set $origin insert
                dict set DragState caretOptions [list -insertunfocussed [$text cget -insertunfocussed]\
                                                         -insertwidth [$text cget -insertwidth]]
                $text configure -insertunfocussed solid -insertwidth 2p
            }
        }
        if {($text ne {}) && [$text compare insert != $index]} {
            $text mark set insert $index
        }
    }
    method FindDropTarget {X Y} {
        # Hit-test the active document, editable console draft or a managed plot.
        #  X - Horizontal screen coordinate.
        #  Y - Vertical screen coordinate.
        #
        # Returns: A text destination and index, a graph and optional track, or empty outside a valid destination.
        set target [winfo containing -displayof [$WidgetsPaths(dataPanel) subwidget treeview] $X $Y]
        if {$target eq {}} {
            return
        }
        if {$target eq [$WidgetsPaths(editor) subwidget text]} {
            if {[$target cget -state] eq {disabled}} {
                return
            }
            set destination editor
        } elseif {$target eq $::tkcon::PRIV(console)} {
            set destination console
        } elseif {[dict get $DragState plottable] && ({traceDropTarget} in [bindtags $target])} {
            return [$WidgetsPaths(plotsPanel) dropTarget $target $X $Y]
        } else {
            return
        }
        # Use the same half-character rounding as a normal click, including on wrapped lines.
        set index [::tk::TextClosestGap $target [expr {$X - [winfo rootx $target]}] [expr {$Y - [winfo rooty $target]}]]
        if {[$target compare $index > end-1c]} {
            set index [$target index end-1c]
        }
        if {![my WritableIndex $destination $target $index]} {
            return
        }
        return [list $destination $index]
    }
    method WritableIndex {destination text index} {
        # Reject protected TkCon output and disabled widgets before moving the insertion cursor.
        #  destination - editor or console.
        #  text - Tk text widget.
        #  index - Resolved insertion position.
        return [expr {([$text cget -state] eq {normal}) && [$text compare $index <= end-1c] &&\
                              (($destination eq {editor}) || [$text compare $index >= limit])}]
    }
    method InsertTrace {destination index traces} {
        # Insert literal vector lookups as one edit without evaluating the draft or loading samples.
        #  destination - editor or console.
        #  index - Text position in the current document or console draft.
        #  traces - Resolved trace objects in insertion order.
        # Returns: The inserted text.
        if {$destination eq {editor}} {
            set text [$WidgetsPaths(editor) subwidget text]
            set context [expr {[dict get $Preferences editorFullTrace] ? {qualified} : {evaluator}}]
        } else {
            set text $::tkcon::PRIV(console)
            set context [my ConsoleContext {}]
        }
        if {$index eq {end}} {
            set index end-1c
        }
        set index [$text index $index]
        if {![my WritableIndex $destination $text $index]} {
            return -code error "Expected a writable position in the $destination"
        }
        set expressions [list]
        foreach trace $traces {
            set path [$trace path]
            switch -- $context {
                evaluator {
                    set command [list trace {*}$path]
                }
                app {
                    set command [list trace vector $path]
                }
                default {
                    set command [list ::app::trace vector $path]
                }
            }
            lappend expressions "\[$command\]"
        }
        set value [join $expressions { }]
        $text tag remove sel 1.0 end
        $text mark set insert $index
        if {$destination eq {editor}} {
            $text edit separator
            $WidgetsPaths(editor) perform insert insert $value
            $text edit separator
        } else {
            $text insert insert $value
            ::tkcon::TagInput $text
        }
        $text see insert
        focus $text
        return $value
    }
    method TraceVector {path} {
        # Use the evaluator's own lookup to preserve input and axis tracking inside derive.
        #  path - Source, optional RAW plot and trace name.
        return [$Evaluator trace {*}$path]
    }
    ### Recording menu
    method CreateRecordingMenu {model} {
        # Add the Record cascade to the application menu and register its posting callback.
        #  model - Tk menu model used by the application menubar.
        set menu [menu $model.record -tearoff 0\
                          -postcommand [namespace code [list my RecordingMenuState $model.record]]]
        $model add cascade -label Record -menu $menu
        set start [menu $menu.start -tearoff 0]
        $menu add cascade -label Start -menu $start
        foreach mode {mutation interface} {
            $start add command -label [string totitle $mode]\
                    -command [namespace code [list my GuiAction record start -mode $mode]]
        }
        $menu add command -label Stop -command [namespace code {my GuiAction record stop}]
        $menu add command -label Clear -command [namespace code {my GuiAction record clear}]
        $menu add separator
        $menu add command -label {Open in Script Editor} -command [namespace code {my GuiAction record editor}]
        $menu add command -label Save... -command [namespace code {my GuiAction record saveas}]
    }
    method RecordingMenuState {menu} {
        # Refresh the Record menu just before posting it.
        #  menu - Record submenu whose entries reflect the current session.
        #
        # Collect pending graph changes before deciding whether Clear and Save are available.
        my SampleInterface 1
        my SampleGraphs 1
        $menu entryconfigure Start -state [expr {$Recording ? {disabled} : {normal}}]
        $menu entryconfigure Stop -state [expr {$Recording ? {normal} : {disabled}}]
        foreach label {Clear Save...} {
            $menu entryconfigure $label -state [expr {[llength $Recorded] ? {normal} : {disabled}}]
        }
    }
    method RecordingLine {command} {
        # Serialize one command for both the live document and the UTF-8 replay file.
        #  command - Recorded command list with an unqualified group name.
        return [list ::app::[lindex $command 0] {*}[lrange $command 1 end]]
    }
    method RecordingEditor {close} {
        # Show the persistent read-only recording tab in either recorder state.
        #  close - Dismiss only the live recording tab.
        set editor $WidgetsPaths(editor)
        set title [$editor recording]
        if {$close} {
            if {$title ne {}} {
                $editor close true $title
            }
            return
        }
        my RecordingControl commands
        my RevealPanel editor
        $editor openRecording
        if {$title eq {}} {
            my UpdateRecordingView $Recorded 1
        }
        my FocusWidget [dict get $ToggleablePanes editor frame]
        return
    }
    method UpdateRecordingView {commands {reset 0}} {
        # Serialize only new commands unless opening or clearing the tab.
        #  commands - New command lists or the entire recording on open.
        #  reset - Replace the previous contents.
        set doc [$WidgetsPaths(editor) subwidget recording]
        if {$doc eq {}} {
            return
        }
        set script {}
        foreach command $commands {
            append script [my RecordingLine $command] "\n"
        }
        $doc displayRecording $script $reset $Recording $RecordingMode [llength $Recorded]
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
        set InterfaceState [dict create]
        set InterfaceDirty [dict create]
        set Recording 0
        set RecordingOwner {}
        set RecordingMode mutation
        set Executing 0
        set Recorded {}
        set panel $WidgetsPaths(plotsPanel)
        set book [::spicetracesurfer::gui::commands::PlotLayout [self]]
        set PlotTitles [dict create]
        set Managers [dict create plot $book panel $WidgetsPaths(topLayout)]
        dict for {kind manager} $Managers {
            bind $manager <<SplitlayoutChanged>> +[namespace code [list my LayoutChanged $kind %d]]
            $manager configure -headeractioncommand [namespace code [list my HeaderAction $kind]]
        }
        $book configure -tabaddcommand [namespace code {my NewTab}] -tabclosevalcommand [namespace code {my ConfirmTab}]
        bind $panel <<PlotsPanelGraphAdded>> +[namespace code {my GraphAdded %d}]
        foreach w [$panel plotWindows] {
            my WatchGraph $w
        }
        set data $WidgetsPaths(dataPanel)
        set tree [$data subwidget treeview]
        set MenuRoot {}
        set MenuAction {}
        set MenuTag [self namespace]::menuActivity
        set TitleTag [self namespace]::inlineTitle
        set ObserverBindings [dict create]
        set ObserverForms [dict create]
        set ObserverTags [dict create]
        set DraftHooks [dict create]
        set modifier [expr {[tk windowingsystem] eq {aqua} ? {Option} : {Alt}}]
        # Reserve the first heading press for the fit-all gesture, before Tk queues a sort.
        bind $tree <$modifier-Button-1> {
            if {[%W identify region %x %y] eq {heading}} {
                break
            }
        }
        bind $tree <$modifier-Double-Button-1> [namespace code {
            my GuiAction data autofit
            break
        }]
        bind $tree <asterisk> [namespace code {
            my ExpandSubtree
            break
        }]
    }
    ### Recording observer lifecycle
    method ObserverBind {widget event script} {
        # Append one session-owned line. Keep the widget's own binding order and
        # any other listeners installed before or during the recording.
        #  widget - Widget receiving the binding.
        #  event - Tk event pattern to observe.
        #  script - Single line of Tcl to append and later remove.
        set key [list $widget $event $script]
        if {$script ni [split [bind $widget $event] \n]} {
            bind $widget $event +$script
            dict set ObserverBindings $key 1
        }
    }
    method ObserverTag {widget tag} {
        # Prepend a private bindtag once and remember which widget needs it removed.
        #  widget - Widget receiving the tag.
        #  tag - Session tag to run before ordinary bindings.
        if {$tag ni [bindtags $widget]} {
            bindtags $widget [linsert [bindtags $widget] 0 $tag]
            dict set ObserverTags [list $widget $tag] 1
        }
    }
    method DetachObservers {} {
        # A session can be destroyed before InstallActions or after a widget vanished.
        if {![info exists ObserverBindings]} {
            return
        }
        my WatchEditor {}
        my WatchConsole 0
        foreach key [dict keys $ObserverBindings] {
            lassign $key w event script
            if {![winfo exists $w]} {
                continue
            }
            set lines [split [bind $w $event] \n]
            if {$script in $lines} {
                bind $w $event [join [lsearch -all -inline -not -exact $lines $script] \n]
            }
        }
        set ObserverBindings [dict create]
        foreach key [dict keys $ObserverTags] {
            lassign $key w tag
            if {[winfo exists $w]} {
                bindtags $w [lsearch -all -inline -not -exact [bindtags $w] $tag]
            }
        }
        set ObserverTags [dict create]
        bind $MenuTag <<TtkmenuActivity>> {}
        bind $TitleTag <Escape> {}
        foreach key [dict keys $DraftHooks] {
            lassign $key entry prefix
            if {[winfo exists $entry]} {
                trace remove execution $entry leave $prefix
            }
        }
        set DraftHooks [dict create]
        foreach form [dict keys $ObserverForms] {
            if {[info object isa typeof ::$form ::spicetracesurfer::gui::ModalDialog]} {
                ::spicetracesurfer::gui::commands::Call $form ActionCommand {}
            }
        }
        set ObserverForms [dict create]
        foreach key {properties dataPanel} {
            if {[winfo exists $WidgetsPaths($key)]} {
                ::spicetracesurfer::gui::commands::Call $WidgetsPaths($key) RecordingCommit {}
            }
        }
        if {$MenuAction ne {}} {
            set MenuAction {}
            set RecordingOwner {}
            set Executing 0
        }
        set InterfaceDirty [dict create]
        set InterfaceState [dict create]
        set RecordedForm {}
        set FormDraft [dict create]
        set RecordedDraft [dict create]
    }
    method ObserveGraphEvents {w} {
        # Watch a plot for track sizing, view, legend and crosshair changes in either recording mode.
        #  w - Plot window whose toolbar reports the changes.
        set toolbar [$w subwidget graphtoolbar]
        my ObserverBind $w <<PlotWindowHeightsInitialized>> [namespace code [list my SampleWindow $w 1]]
        foreach event {GraphtoolbarViewChanged GraphtoolbarLegendChanged GraphtoolbarCrosshairsChanged} {
            my ObserverBind $toolbar <<$event>> [namespace code [list my SampleWindow $w 1]]
        }
    }
    method ObservePreferenceEvents {} {
        # Track filtering and page navigation in the current Preferences window.
        my ObserverBind $WidgetsPaths(preferences) <<PreferenceFilterChanged>>\
                [namespace code {my DirtyInterface preferences}]
        my ObserverBind $WidgetsPaths(preferences) <<PreferencePageChanged>>\
                [namespace code {my NativeNavigation preferences}]
    }
    method AttachObservers {} {
        # Both modes capture native mutations. Interface-only widgets are bound
        # before the silent snapshot, including editors already open at start.
        set book [dict get $Managers plot]
        set tree [$WidgetsPaths(dataPanel) subwidget treeview]
        my ObserverBind $book <<SplitlayoutTabSelected>> [namespace code {my TabSelected}]
        my ObserverBind $tree <<TreeviewOpen>> [namespace code {my BranchChanged expand}]
        my ObserverBind $tree <<TreeviewClose>> [namespace code {my BranchChanged collapse}]
        foreach w [$WidgetsPaths(plotsPanel) plotWindows] {
            my ObserveGraphEvents $w
        }
        if {$RecordingMode ne {interface}} {
            return
        }
        my ObserverBind $tree <<TreeviewSelect>> [namespace code {my NativeNavigation data}]
        foreach event {<KeyRelease> <ButtonRelease-1> <<DataViewportChanged>>} {
            my ObserverBind $tree $event [namespace code {my DirtyInterface data}]
        }
        my ObserverBind $WidgetsPaths(properties) <<PropertyOpened>> [namespace code {my WatchDraft properties %d}]
        my ObserverBind $WidgetsPaths(properties) <<PropertyNavigation>> [namespace code {my DirtyInterface properties}]
        my ObserverBind $WidgetsPaths(dataPanel) <<NameOpened>> [namespace code {my WatchDraft name %d}]
        my ObserverBind $WidgetsPaths(dataPanel) <<NameClosed>> [namespace code {my NativeNavigation name}]
        my ObserverBind $WidgetsPaths(dataBook) <<NotebookTabChanged>> [namespace code {my NativeNavigation inspector}]
        bind $MenuTag <<TtkmenuActivity>> [namespace code {my MenuActivity %d}]
        my ObserverTag . $MenuTag
        bind $TitleTag <Escape> [namespace code {my CancelNativeTitle}]
        my WatchTitleEditors $WidgetsPaths(topWinPath)
        ::spicetracesurfer::gui::commands::Call $ActivityView WatchSelection [namespace code {my ObserverBind}]\
                [namespace code {my NativeNavigation log}]
        my ObserverBind $WidgetsPaths(properties) <<PropertyEditChanged>>\
                [namespace code {my NativeNavigation properties}]
        my ObserverBind $WidgetsPaths(dataPanel) <<NameClosing>> [namespace code {my NativeNavigation name}]
        set scriptBook [$WidgetsPaths(editor) subwidget layoutManager]
        my ObserverBind $scriptBook <<SplitlayoutTabSelected>> [namespace code {my EditorTab select}]
        my ObserverBind $scriptBook <<SplitlayoutChanged>> [namespace code {my EditorTab change %d}]
        my ObserverBind $scriptBook <<SplitlayoutTabScrolled>> [namespace code {my EditorTab scroll %d}]
        my ObserverBind $WidgetsPaths(editor) <<ScriptClosing>> [namespace code {my EditorTab closing %d}]
        my ObserverBind $WidgetsPaths(editor) <<ScriptTitleCommitted>> [namespace code {my NativeTitle editor {*}%d}]
        foreach manager [dict values $Managers] {
            foreach id [$manager panes -state floating] {
                my WatchTitleEditors [$manager frame $id]
            }
        }
        foreach manager [list $book $scriptBook] {
            set edit [$manager titleedit]
            if {$edit eq {}} {
                continue
            }
            if {[dict get $edit kind] eq {tab}} {
                set entry $manager.notebook.tabEditor
            } else {
                set entry [::spicetracesurfer::gui::commands::Call $manager HeaderGrip [dict get $edit id]].titleEditor
            }
            if {[winfo exists $entry]} {
                my WatchTitleEntry $entry
            }
        }
        if {[info exists WidgetsPaths(preferences)] && [winfo exists $WidgetsPaths(preferences)]} {
            my ObservePreferenceEvents
        }
        foreach {key surface method} {properties properties NativeProperty dataPanel name NativeTreeCommit} {
            set input [::spicetracesurfer::gui::commands::Call $WidgetsPaths($key) RecordingCommit\
                               [namespace code [list my $method]]]
            if {[winfo exists $input]} {
                my WatchDraft $surface $input
            }
        }
    }
    ### Native interface recording
    method RecordingInterface {} {
        # Return true when interface recording can accept an independent native action.
        return [expr {[info exists Recording] && $Recording && !$Executing && ($RecordingMode eq {interface})}]
    }
    method RecordAction {source args} {
        # Sole writer for complete public command lists. Only the current owner may publish
        # while Execute is running. A staged draft and its acceptance are appended together.
        #  source - Origin of the commands. Only the owner can publish during execution.
        #  args - Complete replay commands in execution order.
        if {!$Recording || ($Executing && ($source ne {owner}))} {
            return
        }
        lappend Recorded {*}$args
        my UpdateRecordingView $args
    }
    method RecordValue {group operation value {source native}} {
        # The single-word help switch is also a valid name or draft.
        #  group - Public command group.
        #  operation - Operation taking a single value.
        #  value - Literal argument to preserve on replay.
        #  source - Origin passed to RecordAction.
        if {$value eq {-help}} {
            my RecordAction $source [list $group $operation -- -help]
        } else {
            my RecordAction $source [list $group $operation $value]
        }
    }
    method Observe {key value command} {
        # Store widget identities separately from replay arguments. A rename must not reselect a row.
        #  key - Session state key for this field.
        #  value - Current widget value to compare and remember.
        #  command - Replay command to append when the value changes.
        if {$EmitInterface && [dict exists $InterfaceState $key] && ([dict get $InterfaceState $key] ne $value)} {
            my RecordAction native $command
        }
        dict set InterfaceState $key $value
    }
    method ObserveData {} {
        # Compare selection, focus and scroll positions and resolve changed rows to public data paths.
        set tree [$WidgetsPaths(dataPanel) subwidget treeview]
        set rows [$tree selection]
        set focus [$tree focus]
        if {$EmitInterface && ($rows ne [dict getdef $InterfaceState rows {}])} {
            if {[llength $rows]} {
                my RecordValue data select [::spicetracesurfer::gui::commands::data::Selection $tree]
            } else {
                my RecordAction native {data clear}
            }
        }
        if {$EmitInterface && ($focus ne {}) && ($focus ne [dict getdef $InterfaceState focus {}])} {
            my RecordValue data focus [::spicetracesurfer::gui::commands::data::ItemPath $tree $focus]
        }
        dict set InterfaceState rows $rows
        dict set InterfaceState focus $focus
        foreach axis {x y} {
            set first [lindex [$tree ${axis}view] 0]
            my Observe data$axis $first [list data ${axis}view moveto $first]
        }
    }
    method ObservePreferences {} {
        # Remember navigation and filter values, emitting section changes only for the active page.
        set window [my OpenPreferencesWindow]
        if {$window eq {}} {
            dict unset InterfaceState preferences
            return
        }
        set state [::spicetracesurfer::gui::commands::Call $window Navigation]
        set old [dict getdef $InterfaceState preferences {}]
        if {$EmitInterface && [dict size $old]} {
            dict for {op value} $state {
                if {$value eq [dict getdef $old $op {}]} {
                    continue
                }
                if {[lindex $op 0] eq {section}} {
                    if {[lindex $op 1] ne [dict get $state page]} {
                        continue
                    }
                    set op section
                }
                my RecordAction native [list prefs {*}$op $value]
            }
        }
        dict set InterfaceState preferences $state
    }
    method ObserveForm {} {
        # Capture pending edits and list navigation in the active recorded dialog.
        if {($RecordedForm eq {}) || ![winfo exists $RecordedForm] || ([my ActiveDialog] ne $RecordedForm)} {
            return
        }
        set current [::spicetracesurfer::gui::commands::Call $RecordedForm RecordingState]
        if {$EmitInterface} {
            dict for {op value} $current {
                if {$value eq [dict getdef $FormDraft $op {}]} {
                    continue
                }
                if {$op eq {activate}} {
                    # Replacing the selection focuses the first visible selected row already.
                    if {$value eq {}} {
                        continue
                    }
                    if {([dict get $current draft] ne [dict get $FormDraft draft]) &&\
                                ($value eq [lindex [dict get $current draft] 0])} {
                        continue
                    }
                }
                if {[lindex $op 0] eq {view}} {
                    if {![dict exists $FormDraft $op]} {
                        continue
                    }
                    my RecordAction native [list dialog {*}$op moveto $value]
                } else {
                    my RecordValue dialog $op $value
                }
            }
        }
        set FormDraft $current
    }
    method ObserveProperties {} {
        # Track property editing, cell navigation, column widths and scroll positions.
        set state [::spicetracesurfer::gui::commands::Call $WidgetsPaths(properties) RecordingState]
        set old [dict getdef $InterfaceState properties {}]
        dict set InterfaceState properties $state
        if {!$EmitInterface || ![dict size $old]} {
            return
        }
        set key [dict get $state key]
        set previous [dict get $old key]
        if {$previous ne $key} {
            if {$previous ne {}} {
                my RecordAction native {session cancelproperty}
            }
            if {$key ne {}} {
                my RecordAction native [list session editproperty $key]
            }
        }
        if {($key eq {}) && ([dict get $state active] ne {}) && ([dict get $state active] ne [dict get $old active])} {
            my RecordAction native [list session propertyactivate [dict get $state active]]
        }
        foreach op {propertyfilter propertydraft} {
            if {[dict exists $state $op] && ($previous eq $key) &&\
                        ([dict get $state $op] ne [dict getdef $old $op {}])} {
                my RecordValue session $op [dict get $state $op]
            }
        }
        foreach column {property value} {
            set width [dict getdef $state widths $column auto]
            if {$width ne [dict getdef $old widths $column auto]} {
                my RecordAction native [list session propertycolumn $column -width $width]
            }
        }
        foreach axis {x y} {
            if {($previous eq $key) && ([dict get $state $axis] ne [dict get $old $axis])} {
                my RecordAction native [list session propertyview $axis moveto [dict get $state $axis]]
            }
        }
    }
    method ObserveName {} {
        # Follow an inline rename from opening the editor through changes or cancellation.
        set edit [my NameEdit]
        set old [dict getdef $InterfaceState name {}]
        dict set InterfaceState name $edit
        if {!$EmitInterface} {
            return
        }
        if {[dict remove $old draft] ne [dict remove $edit draft]} {
            if {$old ne {}} {
                my RecordAction native {session cancelname}
            }
            if {$edit eq {}} {
                return
            }
            set kind [dict get $edit kind]
            if {$kind eq {source}} {
                set kind data
            }
            set target [dict get $edit target]
            my RecordValue $kind editname $target
            set old [dict create draft $target]
            if {$kind eq {trace}} {
                dict set old draft [lindex $target end]
            }
        }
        if {$edit ne {}} {
            my RecordNameDraft $old [dict get $edit draft]
        }
    }
    method RecordNameDraft {edit draft} {
        # Append a draft only when it differs from the last observed name.
        #  edit - Previous inline editor state.
        #  draft - Text to preserve before the editor closes.
        if {$draft ne [dict get $edit draft]} {
            my RecordValue session namedraft $draft
        }
    }
    method NativeTitle {kind old title} {
        # Splitlayout has already destroyed the entry when it reports a committed rename.
        #  kind - Target kind identifying the tab, plot or script editor.
        #  old - Title before the change.
        #  title - Accepted title supplied by the layout.
        set edit [dict getdef $InterfaceState name {}]
        if {![my RecordingInterface] || ([dict getdef $edit kind {}] ne $kind) || ([dict get $edit target] ne $old)} {
            return false
        }
        my RecordNameDraft $edit $title
        my RecordAction native {session commitname}
        dict set InterfaceState name {}
        return true
    }
    method DirtyInterface {args} {
        # Notifications during an owned action also matter. They refresh its silent baseline.
        #  args - Names of the interface areas to sample at the next boundary.
        if {![info exists Recording] || !$Recording || ($RecordingMode ne {interface})} {
            return
        }
        foreach surface $args {
            dict set InterfaceDirty $surface 1
        }
    }
    method NativeNavigation {surface} {
        # Preserve discrete transitions, such as switching to a page and immediately back.
        #  surface - Interface area whose pending changes must be sampled immediately.
        my DirtyInterface $surface
        if {[my RecordingInterface]} {
            my SampleInterface 1
        }
    }
    method CommandSurfaces {group operation} {
        # Some setters have no event, or queue one after Execute returns. Include nested
        # setters so menu and dialog callbacks refresh just the state they changed.
        #  group - Public command group.
        #  operation - Setter or action whose effects need a fresh baseline.
        switch -- $group {
            data - trace {
                my DirtyInterface data
                if {$operation in {editname editaxis}} {
                    my DirtyInterface inspector name
                }
            }
            prefs {
                my DirtyInterface preferences
            }
            log {
                my DirtyInterface log
            }
            session {
                switch -- $operation {
                    inspector {
                        my DirtyInterface inspector
                    }
                    namedraft -
                    commitname -
                    cancelname {
                        my DirtyInterface name
                    }
                }
                if {[string match *propert* $operation] || ($operation eq {pickcolor})} {
                    my DirtyInterface properties
                    if {$operation in {properties editproperty propertyactivate propertysee pickcolor}} {
                        my DirtyInterface inspector
                    }
                }
            }
            tab -
            plot -
            editor {
                if {($group eq {editor}) && ($operation in {new open close selecttab gesture})} {
                    my DirtyInterface editor
                }
                if {$operation in {editname rename}} {
                    my DirtyInterface name
                }
            }
            dialog {
                my DirtyInterface dialog
            }
            dropdown {
                if {$RecordedForm ne {}} {
                    my DirtyInterface dialog
                } elseif {[my OpenPreferencesWindow] ne {}} {
                    my DirtyInterface preferences
                } else {
                    my DirtyInterface properties
                }
            }
        }
    }
    method ObserveInspector {} {
        # Remember the selected Inspector page and record page changes.
        set page [my InspectorPage {}]
        my Observe inspector $page [list session inspector $page]
    }
    method ObserveActivity {} {
        # Capture the selected activity rows and the visible details divider position.
        lassign [::spicetracesurfer::gui::commands::Call $ActivityView RecordingState] ids position
        my Observe logSelection $ids [list log selection $ids]
        if {$position eq {}} {
            dict unset InterfaceState logPosition
        } else {
            my Observe logPosition $position [list log sashpos $position]
        }
    }
    ### Native TkCon recording
    method WatchConsole {enabled} {
        # Attach only while recording an interface. TkCon shares its procedures
        # between sessions, so remove exactly this session's callbacks.
        #  enabled - True to install the TkCon observers, false to release them.
        if {[info exists ConsoleHooks]} {
            foreach hook $ConsoleHooks {
                catch {trace remove {*}$hook}
            }
        }
        set ConsoleHooks [list]
        set ConsoleBusy 0
        set ConsoleScroll {}
        if {!$enabled} {
            return
        }
        set ConsoleText $::tkcon::PRIV(console)
        my ConsoleHook execution $ConsoleText leave ConsoleChanged
        foreach op {EvalCmd Event Expand Copy Cut Paste clear Context FindBox Find Load Save About InterpPkgs edit} {
            if {[llength [info commands ::tkcon::$op]]} {
                my ConsoleHook execution ::tkcon::$op {enter leave} ConsoleAction $op
            }
        }
        foreach key {find find,case find,reg} {
            my ConsoleHook variable ::tkcon::PRIV($key) write ConsoleSearchChanged
        }
        my WatchConsoleFind
        my ObserveConsole 0
    }
    method ConsoleHook {kind name operations method args} {
        # Register a session trace and retain its exact removal arguments across widget recreation.
        #  kind - Tcl trace category.
        #  name - Variable or command to trace.
        #  operations - Trace operations to subscribe to.
        #  method - Session method to call.
        #  args - Fixed arguments to pass before the Tcl trace arguments.
        set hook [list $kind $name $operations [namespace code [list my $method {*}$args]]]
        if {$hook in $ConsoleHooks} {
            # A destroyed Find dialog may have been recreated at the same path.
            trace remove {*}$hook
        } else {
            lappend ConsoleHooks $hook
        }
        trace add {*}$hook
    }
    method WatchConsoleFind {} {
        # Observe the buttons and window manager closure of an existing TkCon Find dialog.
        set box $::tkcon::PRIV(base).find
        if {[winfo exists $box]} {
            # The window manager destroys the toplevel without invoking Dismiss.
            my ObserverBind $box <Destroy> [namespace code {my ConsoleFindDestroyed %W}]
            foreach button {clr dis} {
                my ConsoleHook execution $box.btn.$button {enter leave} ConsoleAction $button
            }
        }
    }
    method ConsoleFindDestroyed {widget} {
        # The toplevel also receives destruction events from each child.
        #  widget - Path from the destroy event, checked against the Find toplevel.
        if {($widget eq "$::tkcon::PRIV(base).find") && !$ConsoleBusy && [my RecordingInterface]} {
            my SampleInterface 1
            my RecordAction native {console findclose -destroy}
        }
    }
    method ConsoleSearchChanged {args} {
        # Schedule a console snapshot after a Find field changes.
        #  args - Variable name, array index and operation supplied by the write trace.
        my DirtyInterface console
    }
    method ConsoleChanged {command code result op} {
        # Transcript output and colouring are not input. Only an explicit scroll
        # records a viewport change, never a see issued by puts or Prompt.
        #  command - Text widget command after execution.
        #  code - Completion code used to exclude failed operations.
        #  result - Widget result supplied by Tcl.
        #  op - Execution trace phase.
        if {$code || $ConsoleBusy} {
            return
        }
        switch -- [lindex $command 1] {
            insert -
            delete -
            replace {
                if {[lindex $command 2] eq {output}} {
                    return
                }
            }
            mark {
                if {[lrange $command 2 3] ne {set insert}} {
                    return
                }
            }
            tag {
                if {([lindex $command 2] ni {add remove}) || ([lindex $command 3] ne {sel})} {
                    return
                }
            }
            yview -
            scan {
                if {([llength $command] < 3) || ([lindex $command 2] eq {mark})} {
                    return
                }
                set ConsoleScroll [lindex [$ConsoleText yview] 0]
            }
            default {
                return
            }
        }
        my DirtyInterface console
    }
    method ConsoleIndex {index} {
        # Keep draft positions stable across prompts and intervening stdout.
        #  index - Tk text index to express relative to the prompt when possible.
        set w $ConsoleText
        if {[$w compare $index < limit]} {
            return [$w index $index]
        }
        set n [$w count -chars limit $index]
        if {!$n} {
            return limit
        }
        return limit+${n}c
    }
    method ObserveConsole {emit} {
        # Compare editable text, insertion point, selection, explicit scrolling and search fields.
        #  emit - True to record differences, false to refresh the baseline only.
        set w $ConsoleText
        if {![winfo exists $w]} {
            return
        }
        set old [dict getdef $InterfaceState console {}]
        set input {}
        set point limit
        set selection {}
        if {!$ConsoleBusy && [$w compare limit < end]} {
            set input [$w get limit end-1c]
            if {[$w compare insert >= limit]} {
                set point [my ConsoleIndex insert]
            }
            set selection [lmap i [$w tag ranges sel] {my ConsoleIndex $i}]
        }
        set find [::spicetracesurfer::gui::commands::console::FindState]
        if {$emit && ($old ne {})} {
            lassign $old draft cursor ranges previous
            if {$input ne $draft} {
                if {$input eq {}} {
                    my RecordAction native {console cancel}
                    set cursor limit
                } else {
                    my RecordValue console draft $input
                    set cursor [my ConsoleIndex end-1c]
                }
            }
            if {($point ne {}) && ($point ne $cursor)} {
                my RecordAction native [list console cursor $point]
            }
            if {($selection ne $ranges) || (($selection ne {}) && ($input ne $draft))} {
                if {$selection eq {}} {
                    my RecordAction native {console select none}
                } else {
                    my RecordAction native [list console select {*}[lrange $selection 0 1]]
                }
            }
            if {$ConsoleScroll ne {}} {
                my RecordAction native [list console yview moveto $ConsoleScroll]
            }
            set changes [list]
            dict for {key value} $find {
                if {$value ne [dict get $previous $key]} {
                    lappend changes -$key $value
                }
            }
            if {[llength $changes]} {
                my RecordAction native [list console finddraft {*}$changes]
            }
        }
        set ConsoleScroll {}
        dict set InterfaceState console [list $input $point $selection $find]
    }
    method ConsoleAction {action command args} {
        # Observe completed TkCon actions without calling their public setters.
        #  action - TkCon procedure or Find button being observed.
        #  command - Expanded command line supplied by the trace.
        #  args - Trace phase, preceded on leave by the completion code and result.
        set enter [expr {[lindex $args end] eq {enter}}]
        set words [lrange $command 1 end]
        if {($action in {FindBox Find Copy Cut Paste EvalCmd Expand}) && [lindex $words 0] ne $ConsoleText} {
            return
        }
        if {($action in {clr dis}) && ($words ne {invoke})} {
            return
        }
        if {($action eq {Context}) && ([lindex $words 0] ne {namespace})} {
            return
        }
        if {$enter && ($action in {Load Save EvalCmd Paste}) && ($RecordingOwner eq {menu invoke})} {
            # Never replay a file picker, an executing History item or clipboard Tcl.
            my RecordAction owner {menu close}
            set RecordingOwner {}
            set Executing 0
        }
        if {$action eq {EvalCmd}} {
            if {$enter} {
                if {$RecordingOwner eq {console paste}} {
                    set RecordingOwner {}
                    set Executing 0
                }
                # Eval already appended a newline. Discard the submitted suffix.
                # Keep recording the application actions inside the script.
                incr ConsoleBusy
                my NativeNavigation console
            } else {
                if {$ConsoleBusy > 0} {
                    incr ConsoleBusy -1
                }
                my DirtyInterface console
            }
            return
        }
        if {($action eq {FindBox}) && !$enter} {
            my WatchConsoleFind
        }
        if {$ConsoleBusy || ![my RecordingInterface]} {
            return
        }
        if {$enter} {
            if {$action ni {Load Save}} {
                my SampleInterface 1
            }
            return
        }
        if {[lindex $args 0] != 0} {
            return
        }
        switch -- $action {
            Event -
            Expand -
            Paste {
                # Resolve history, completion and paste to the resulting literal draft.
                my NativeNavigation console
                return
            }
            Copy -
            Cut {
                if {[lindex [dict get $InterfaceState console] 2] eq {}} {
                    return
                }
                my RecordAction native [list console [string tolower $action]]
            }
            clear {
                if {[llength $words] && ([lindex $words 0] ne {100})} {
                    return
                }
                my RecordAction native {console clear}
                return
            }
            Context {
                set target [my ConsoleContext {}]
                if {$target in {app evaluator}} {
                    my RecordAction native [list session context $target]
                } else {
                    my RecordAction native [list console namespace $target]
                }
            }
            FindBox {
                my RecordAction native {console find}
            }
            Find {
                set flags {}
                foreach {key value} [lrange $words 2 end] {
                    dict set flags $key $value
                }
                set regexp [dict getdef $flags -reg [dict getdef $flags -regexp 0]]
                # A literal search can itself be an option such as -case.
                set options [list -case [dict getdef $flags -case 0] -regexp $regexp]
                set pattern [lindex $words 1]
                if {[string match -* $pattern]} {
                    my RecordAction native [list console find {*}$options -- $pattern]
                } else {
                    my RecordAction native [list console find $pattern {*}$options]
                }
            }
            clr {
                my RecordAction native {console finddraft -text {}} {console find {}}
            }
            dis {
                my RecordAction native {console findclose}
            }
            About {
                my RecordAction native {console about}
            }
            InterpPkgs {
                my RecordAction native {console packages}
            }
            edit {
                if {([lindex $words end-3] ne {-type}) || ([lindex $words end-1] ne {--})} {
                    return
                }
                set kind [lindex $words end-2]
                if {$kind eq {error}} {
                    my RecordAction native {console error}
                    return
                }
                if {$kind ni {proc var file}} {
                    return
                }
                my RecordAction native [list console inspect $kind [lindex $words end]]
            }
            default {return}
        }
        my ObserveConsole 0
    }
    ### Native script editor recording
    method WatchEditor {text} {
        # Only the active document has traces, and only during interface recording.
        #  text - Text widget for the active document, or empty to detach.
        # The live tab is absent during replay. Keep the previous ordinary editor as the logical selection.
        if {($text ne {}) && ([winfo parent $text] eq [$WidgetsPaths(editor) subwidget recording])} {
            set EditorClosing 0
            if {[winfo exists $EditorText]} {
                return
            }
            set text {}
        }
        if {[info exists EditorText] && ($EditorText ne {}) && [winfo exists $EditorText]} {
            trace remove execution $EditorText {enter leave} [namespace code {my EditorCommand}]
            ::spicetracesurfer::gui::commands::Call [winfo parent $EditorText] WatchSearch {}
        }
        set EditorText $text
        set EditorEdits [list]
        set EditorViews [dict create]
        set EditorPending {}
        set EditorClosing 0
        set EditorBreak 0
        set EditorStart {}
        set EditorRun {}
        set EditorSave [list]
        if {$text eq {}} {
            return
        }
        trace add execution $text {enter leave} [namespace code {my EditorCommand}]
        ::spicetracesurfer::gui::commands::Call [winfo parent $text] WatchSearch [namespace code {my SearchChanged}]
        my ObserveEditor 0
    }
    method SearchChanged {args} {
        # Schedule a script editor snapshot after a search field changes.
        #  args - Variable name, element and operation supplied by the write trace.
        my DirtyInterface editor
    }
    method EditorCommand {command args} {
        # Capture indices before an edit invalidates insert, sel.first or end. Ignore
        # the syntax highlighter, gutter, status queries and non-selection tags.
        #  command - Expanded text widget command.
        #  args - Trace phase, preceded on leave by the completion code and result.
        set op [lindex $command 1]
        switch -- $op {
            insert -
            replace -
            delete {}
            mark {
                if {[lrange $command 2 3] ne {set insert}} {
                    return
                }
            }
            tag {
                if {([lindex $command 3] ne {sel}) || ([lindex $command 2] ni {add remove})} {
                    return
                }
            }
            xview -
            yview {
                if {[llength $command] < 3} {
                    return
                }
            }
            scan {
                if {[lindex $command 2] ne {dragto}} {
                    return
                }
            }
            edit {
                if {[lindex $command 2] ni {undo redo separator}} {
                    return
                }
            }
            default {
                return
            }
        }
        set t $EditorText
        if {[lindex $args end] eq {enter}} {
            set EditorPending {}
            if {$Executing} {
                return
            }
            if {$op in {insert replace delete}} {
                if {[$t cget -state] eq {disabled}} {
                    return
                }
                # Leave malformed widget commands to Tk, including its original error.
                if {[catch {my EditorRange $t $op $command} edit]} {
                    return
                }
                set EditorPending $edit
            } elseif {$op in {xview yview scan}} {
                foreach axis {x y} {
                    if {(($op eq {scan}) || ($op eq "${axis}view")) && ![dict exists $EditorViews $axis]} {
                        dict set EditorViews $axis [lindex [$t ${axis}view] 0]
                    }
                }
            } elseif {$op eq {edit}} {
                set EditorPending [list editor [lindex $command 2]]
            }
            return
        }
        if {[lindex $args 0] != 0} {
            return
        }
        if {$op eq {edit} && [lindex $command 2] eq {separator}} {
            # Defer the boundary until an edit actually follows navigation.
            if {!$Executing} {
                set EditorBreak 1
            }
            return
        }
        my DirtyInterface editor
        if {$Executing} {
            return
        }
        if {$EditorPending ne {}} {
            my QueueEditorEdit $EditorPending
        }
        set EditorPending {}
    }
    method EditorRange {t op command} {
        # Resolve an edit against the original text and return a replay command or an empty result for a no-op.
        #  t - Document text widget.
        #  op - Text operation to translate, one of insert, delete or replace.
        #  command - Widget command with indices and optional tagged text.
        set first [$t index [lindex $command 2]]
        if {[$t compare $first > end-1c]} {
            set first [$t index end-1c]
        }
        if {$op ne {insert}} {
            if {($op eq {delete}) && ([llength $command] == 3)} {
                set last [$t index "$first +1c"]
            } else {
                set last [$t index [lindex $command 3]]
            }
            if {[$t compare $last > end-1c]} {
                set last [$t index end-1c]
            }
            if {$op eq {delete}} {
                if {[$t compare $last <= $first]} {
                    return
                }
                return [list editor delete $first $last]
            }
        }
        set value {}
        foreach {chars tags} [lrange $command [expr {$op eq {insert} ? 3 : 4}] end] {
            append value $chars
        }
        if {$op eq {replace}} {
            return [list editor splice $first $last $value]
        }
        if {$value ne {}} {
            return [list editor insert $first $value]
        }
        return
    }
    method FlushEditorRun {} {
        # Move a pending run of contiguous typing into the ordered edit queue.
        if {$EditorStart eq {}} {
            return
        }
        lappend EditorEdits [list editor insert $EditorStart $EditorRun]
        set EditorRun {}
        set EditorStart {}
    }
    method QueueEditorEdit {edit} {
        # Append a typing run in place. Preserve compound selection replacements
        # and separate undo groups without reading any unchanged document text.
        #  edit - Replay command describing a successful insertion, deletion or replacement.
        lassign $edit group op first value
        if {($EditorStart ne {}) && ($EditorBreak || ($op ne {insert}) || ($first ne $EditorNext))} {
            my FlushEditorRun
        }
        if {$EditorBreak && ($op in {insert delete})} {
            lappend EditorEdits {editor separator}
        }
        set EditorBreak 0
        set previous [lindex $EditorEdits end]
        if {$op eq {insert}} {
            if {([lindex $previous 1] eq {delete}) && ($first eq [lindex $previous 2]) &&\
                        ![$EditorText cget -autoseparators]} {
                lset EditorEdits end [list editor splice $first [lindex $previous 3] $value]
                return
            }
            if {$EditorStart eq {}} {
                set EditorStart $first
            }
            append EditorRun $value
            set EditorNext [$EditorText index "$first + [string length $value] chars"]
            return
        }
        if {($op eq {delete}) && ([lindex $previous 1] eq {delete}) && ($value eq [lindex $previous 2])} {
            lset EditorEdits end [list editor delete $first [lindex $previous 3]]
            return
        }
        lappend EditorEdits $edit
    }
    method ObserveEditor {{emit 1}} {
        # Drain pending edits and compare the caret, selection, search fields and viewport with the previous snapshot.
        #  emit - True to publish changes, false to update the baseline silently.
        set t $EditorText
        if {($t eq {}) || ![winfo exists $t]} {
            return
        }
        my FlushEditorRun
        set point [$t index insert]
        set selection [$t tag ranges sel]
        set search [::spicetracesurfer::gui::commands::Call [winfo parent $t] SearchDraft {}]
        if {$emit} {
            lassign [dict get $InterfaceState editor] old ranges draft
            foreach edit $EditorEdits {
                my RecordAction native $edit
                # Insertion at the caret advances it. Backspace leaves it at the start.
                lassign $edit group op first last
                if {$op eq {separator}} {
                    continue
                }
                if {($op eq {insert}) && ($first eq $old)} {
                    set lines [split $last \n]
                    lassign [split $old .] line col
                    if {[llength $lines] > 1} {
                        incr line [expr {[llength $lines]-1}]
                        set col 0
                    }
                    incr col [string length [lindex $lines end]]
                    set old $line.$col
                } elseif {($op eq {delete}) && ($old in [list $first $last])} {
                    set old $first
                } else {
                    set old {}
                }
            }
            if {($point ne $old) || ($selection ne $ranges) || (($selection ne {}) && [llength $EditorEdits])} {
                if {$selection eq {}} {
                    my RecordAction native [list editor cursor $point]
                } else {
                    set cmd [list editor select {*}[lrange $selection 0 1]]
                    if {$point ne [lindex $selection 1]} {
                        lappend cmd -insert $point
                    }
                    my RecordAction native $cmd
                }
            }
            set changes [list]
            dict for {key value} $search {
                if {$value ne [dict get $draft $key]} {
                    lappend changes -$key $value
                }
            }
            if {[llength $changes]} {
                my RecordAction native [list editor searchdraft {*}$changes]
            }
            dict for {axis initial} $EditorViews {
                set fraction [lindex [$t ${axis}view] 0]
                if {$fraction != $initial} {
                    my RecordAction native [list editor view $axis moveto $fraction]
                }
            }
        }
        dict set InterfaceState editor [list $point $selection $search]
        set EditorEdits {}
        set EditorViews {}
    }
    method EditorTab {operation {data {}}} {
        # Handle tab selection, layout edits, scrolling and closing while preserving pending document edits.
        #  operation - Kind of editor notification.
        #  data - Event data for the layout change or close request.
        if {!$Recording || ($RecordingMode ne {interface})} {
            return
        }
        set editor $WidgetsPaths(editor)
        if {$operation eq {change}} {
            set operation [dict get $data operation]
            if {$operation ni {movetab deletetab}} {
                return
            }
        }
        set live [$editor recording]
        if {($operation eq {deletetab}) && ($EditorClosing eq {live})} {
            # The layout already removed the live page. Its selection notification will
            # identify any real change of ordinary document.
            set EditorClosing 0
            return
        }
        if {$live ne {}} {
            if {($operation eq {closing}) && ([lindex $data 0] eq $live)} {
                set EditorClosing live
                return
            }
            if {($operation eq {select}) && ([$editor perform current] eq $live)} {
                my SampleInterface 1
                return
            }
        }
        if {$operation eq {closing}} {
            # A Save chosen in the close prompt can rename a background tab.
            # Stage its resolved path until splitlayout confirms the removal.
            lassign $data title path background
            set EditorSave {}
            if {$path ne {}} {
                set active [$editor perform current]
                if {$background && ($active eq $live) && [winfo exists $EditorText]} {
                    set active [[winfo parent $EditorText] perform title]
                }
                if {$background} {
                    lappend EditorSave [list editor selecttab $title]
                }
                lappend EditorSave [list editor saveas $path]
                if {$background && ($active ne $live)} {
                    lappend EditorSave [list editor selecttab $active]
                }
            }
        }
        if {$Executing} {
            my DirtyInterface editor
            if {($operation eq {deletetab}) && ($EditorSave ne {}) && ($RecordingOwner eq {editor close})} {
                my RecordAction owner {*}$EditorSave [list editor close [dict get $data title] -force]
                set RecordingOwner {}
                set EditorSave {}
            }
            return
        }
        if {($operation eq {select}) && ($EditorClosing ne {0})} {
            return
        }
        # The old text widget is still available when selection moves to another page.
        my SampleInterface 1
        switch -- $operation {
            closing {
                set EditorClosing 1
                return
            }
            select {
                if {[$editor subwidget text] eq $EditorText} {
                    return
                }
                my RecordValue editor selecttab [$editor perform current]
            }
            movetab {
                set titles [$editor perform tabs]
                set moved [lindex $titles [dict get $data index]]
                if {$live ne {}} {
                    if {$moved eq $live} {
                        return
                    }
                    set titles [lsearch -all -inline -not -exact $titles $live]
                    if {[llength $titles] < 2} {
                        return
                    }
                }
                set i [lsearch -exact $titles $moved]
                set target [lindex $titles [expr {$i ? $i-1 : 1}]]
                my RecordAction native [list editor movetab [lindex $titles $i] $target\
                                                -side [expr {$i ? "after" : "before"}]]
                return
            }
            scroll {
                my RecordAction native [list editor tabscroll [dict get $data direction]]
                return
            }
            deletetab {
                my RecordAction native {*}$EditorSave [list editor close [dict get $data title] -force]
            }
        }
        my WatchEditor [$editor subwidget text]
    }
    method SampleInterface {emit} {
        # Consume each pending surface once in notification order. Any new notification
        # generated by sampling remains pending for the next boundary.
        #  emit - True to record changes, false to synchronize the affected fields silently.
        if {![my RecordingInterface] || ![dict size $InterfaceDirty]} {
            return
        }
        set pending $InterfaceDirty
        set InterfaceDirty {}
        set EmitInterface $emit
        dict for {surface flag} $pending {
            switch -- $surface {
                inspector {
                    my ObserveInspector
                }
                data {
                    my ObserveData
                }
                log {
                    my ObserveActivity
                }
                preferences {
                    my ObservePreferences
                }
                properties {
                    my ObserveProperties
                }
                name {
                    my ObserveName
                }
                console {my ObserveConsole $emit}
                editor {
                    if {!$emit && [$WidgetsPaths(editor) subwidget text] ne $EditorText} {
                        my WatchEditor [$WidgetsPaths(editor) subwidget text]
                    } else {
                        my ObserveEditor $emit
                    }
                }
                dialog {
                    my ObserveForm
                }
            }
        }
    }
    method ResetInterface {} {
        # Start and Clear use the same teardown and silent baseline. Do not leave
        # partially attached observers if a widget disappears during setup.
        my DetachObservers
        try {
            my AttachObservers
            if {$RecordingMode ne {interface}} {
                return
            }
            my WatchEditor [$WidgetsPaths(editor) subwidget text]
            my WatchConsole 1
            my RememberInterface
            my DirtyInterface inspector data log preferences properties name
            my SampleInterface 0
        } on error {message options} {
            set Recording 0
            my DetachObservers
            my UpdateRecordingView $Recorded 1
            return -options $options $message
        } finally {
            $WidgetsPaths(statusBar) recording $Recording $RecordingMode
        }
    }
    method NativeTreeCommit {} {
        # Submit a tree rename through the session during interface recording and report whether it was handled.
        if {![my RecordingInterface]} {
            return false
        }
        my DirtyInterface name
        my Execute session commitname
        return true
    }
    method NativeProperty {selected} {
        # Use the public commit so the validated mutation belongs to the editor action.
        #  selected - True when a choice was explicitly selected, even if its displayed value stayed the same.
        if {![my RecordingInterface]} {
            return false
        }
        my DirtyInterface properties
        try {
            if {$selected} {
                set value [::spicetracesurfer::gui::commands::Call $WidgetsPaths(properties) Draft {}]
                if {$value eq [dict getdef $InterfaceState properties propertydraft {}]} {
                    # Explicitly selecting an inherited axis pins its effective value.
                    if {$value eq {-help}} {
                        my Execute session commitproperty -- -help
                    } else {
                        my Execute session commitproperty $value
                    }
                    return true
                }
            }
            my Execute session commitproperty
        } on error {message options} {
            my ReportError $message $options preferences warn
        }
        return true
    }
    method WatchDraft {surface entry} {
        # Temporary entries can also be edited by paste, input methods or widget commands.
        # The trace belongs to the entry command and disappears with it.
        #  surface - Interface area containing the editor.
        #  entry - Temporary widget whose successful edits should trigger sampling.
        set prefix [namespace code [list my DraftChanged $surface]]
        if {[list leave $prefix] ni [trace info execution $entry]} {
            trace add execution $entry leave $prefix
            dict set DraftHooks [list $entry $prefix] 1
        }
    }
    method DraftChanged {surface command code result op} {
        # Mark the corresponding draft dirty after a successful editing command.
        #  surface - Interface area owning the draft.
        #  command - Expanded widget command.
        #  code - Tcl completion code.
        #  result - Result supplied by the execution trace.
        #  op - Trace phase.
        if {($code == 0) && ([lindex $command 1] in {insert delete replace set current}) &&\
                    ([llength $command] > 2)} {
            my DirtyInterface $surface
        }
    }
    method WatchTitleEditors {top} {
        # Splitlayout promotes existing frames to toplevels. Install the binding once per frame.
        #  top - Main window or detached frame whose child editors may become visible.
        my ObserverBind $top <Map> [namespace code {my TitleMapped %W}]
    }
    method TitleMapped {entry} {
        # Recognize a newly mapped inline title editor and capture its initial state.
        #  entry - Widget receiving the map event.
        if {![winfo exists $entry] || ([winfo name $entry] ni {tabEditor titleEditor})} {
            return
        }
        my NativeNavigation name
        my WatchTitleEntry $entry
    }
    method WatchTitleEntry {entry} {
        # Observe title edits and intercept Escape before splitlayout removes the entry.
        #  entry - Live tab or pane title entry.
        my WatchDraft name $entry
        # Cancel before splitlayout destroys the entry.
        my ObserverTag $entry $TitleTag
    }
    method CancelNativeTitle {} {
        # Flush pending title text and record cancellation while the inline editor still exists.
        if {![my RecordingInterface]} {
            return
        }
        my NativeNavigation name
        if {[dict getdef $InterfaceState name kind {}] in {tab plot editor}} {
            my RecordAction native {session cancelname}
            dict set InterfaceState name {}
        }
    }

    ### Native menu recording
    method MenuTarget {root} {
        # Resolve only the posted model. Do not run lazy builders.
        #  root - Posted menu model to resolve to a public replay target.
        namespace upvar ::spicetracesurfer::gui Posting posting
        if {[info exists posting($root)]} {
            set target $posting($root)
            if {[lindex $target 0] eq {row}} {
                set tree [$WidgetsPaths(dataPanel) subwidget treeview]
                set path [::spicetracesurfer::gui::commands::data::ItemPath $tree [lindex $target 1]]
                return [list data -path $path]
            }
            return $target
        }
        if {[info exists ::tkcon::PRIV(popup)] && $root eq $::tkcon::PRIV(popup)} {return console}
        foreach {target model} [list main [$WidgetsPaths(menubarPath) cget -menu]\
                                        editor [$WidgetsPaths(editor) subwidget menu] console $::tkcon::PRIV(menubar)] {
            if {($target eq {editor}) && ([$WidgetsPaths(editor) subwidget recording] eq
                    [winfo parent [$WidgetsPaths(editor) subwidget text]])} {
                continue
            }
            if {[winfo parent $root] ne $model} {
                continue
            }
            for {set i 0} {$i <= [$model index end]} {incr i} {
                if {([$model type $i] eq {cascade}) && ([$model entrycget $i -menu] eq $root)} {
                    set section [$model entrycget $i -label]
                    if {($target eq {main}) && ($section eq {Record})} {
                        return
                    }
                    return [list $target -section $section]
                }
            }
        }
        if {[winfo name [winfo parent $root]] eq {add}} {
            set book [dict get $Managers plot]
            foreach id [$book panes -state docked -tab [$book selecttab]] {
                set grip [::spicetracesurfer::gui::commands::Call $book HeaderGrip $id]
                if {$root eq "$grip.add.menu"} {
                    return [list addpane -plot [$book header $id -title]]
                }
            }
        }
        return
    }
    method MenuActivity {event} {
        # Only a known posting may own a native invocation. A callback can destroy the model.
        #  event - Notification carrying the phase, menu model and phase-specific detail.
        lassign $event phase root detail
        if {($phase ne {finish}) && (!$Recording || ($RecordingMode ne {interface}))} {
            return
        }
        switch -- $phase {
            post {
                if {$Executing && ($RecordingOwner ne {menu post})} {
                    return
                }
                if {[::spicetracesurfer::gui::commands::menu::Root [self]] ne $root} {
                    return
                }
                set target [my MenuTarget $root]
                if {$target eq {}} {
                    return
                }
                set MenuRoot $root
                if {!$Executing} {
                    my SampleInterface 1
                    my RecordAction native [list menu post {*}$target]
                }
            }
            close {
                if {$root ne $MenuRoot} {
                    return
                }
                set MenuRoot {}
                if {!$Executing} {
                    my SampleInterface 1
                    my RecordAction native {menu close}
                }
            }
            begin {
                if {$Executing || ($root ne $MenuRoot)} {
                    return
                }
                set path [::spicetracesurfer::gui::commands::menu::ActionPath $root $detail]
                my SampleInterface 1
                my TabSelected
                my SampleGraphs 1
                set before {}
                if {[my OpenPreferencesWindow] ne {}} {
                    set before [::spicetracesurfer::gui::commands::Call $WidgetsPaths(preferences) Draft]
                }
                set MenuAction [list $root $path $before]
                set RecordingOwner {menu invoke}
                set Executing 1
            }
            finish {
                if {$root ne [lindex $MenuAction 0]} {
                    return
                }
                lassign $MenuAction model path before
                set MenuAction {}
                try {
                    if {$RecordingOwner eq {menu invoke}} {
                        if {$detail eq {0}} {
                            my RecordValue menu invoke $path owner
                            my RememberInterface menu invoke $before
                        } else {
                            my RecordAction owner {menu close}
                        }
                    }
                } finally {
                    my FinishRecordingAction
                }
            }
        }
    }
    method DelegateMenu {method args} {
        # Release the menu owner while a resolved action (or a cancellation) is handled.
        #  method - Session method handling the resolved action.
        #  args - Arguments forwarded to the method.
        my RecordAction owner {menu close}
        set native [expr {$MenuAction ne {}}]
        set RecordingOwner {}
        set Executing 0
        try {
            return [my $method {*}$args]
        } finally {
            # A recording control can detach the listener before the native finish event.
            set Executing [expr {!$native || ($MenuAction ne {})}]
        }
    }
    method FinishRecordingAction {} {
        # Native activation and explicit execution share the same suppression boundary.
        set RecordingOwner {}
        set Executing 0
        my Baseline
        my SampleInterface 0
    }
    method OwnInterface {group operation argv} {
        # An unresolved RAW choice has no replayable opener. Keep its final data open instead.
        #  group - Public command group.
        #  operation - Interface operation being considered for ownership.
        #  argv - Arguments used to distinguish queries, setters and delegated actions.
        if {($group in {dialog dropdown}) && ([my ActiveDialog] eq "$WidgetsPaths(dataPanel).rawDialect")} {
            return 0
        }
        if {$group eq {editor}} {
            set editor $WidgetsPaths(editor)
            set live [$editor recording]
            if {$live ne {}} {
                # Let ordinary tab notifications resolve gestures involving the extra page.
                switch -- $operation {
                    selecttab - movetab - gesture {return 0}
                    close {
                        if {($live in $argv) || (($argv in {{} -force}) && ([$editor perform current] eq $live))} {
                            return 0
                        }
                    }
                    new - open - saveas - rename - editname - tabscroll {}
                    default {
                        if {[$editor perform current] eq $live} {
                            return 0
                        }
                    }
                }
            }
        }
        if {$group eq {menu}} {
            set editor $WidgetsPaths(editor)
            set live [$editor recording]
            if {($live ne {}) && ([$editor perform current] eq $live) && ($operation eq {post}) &&
                    ([lindex $argv 0] eq {editor})} {
                return 0
            }
            if {$operation in {invoke close}} {
                set root [::spicetracesurfer::gui::commands::menu::Root [self]]
                if {$root eq "[$WidgetsPaths(menubarPath) cget -menu].record"} {
                    return 0
                }
                if {($live ne {}) && ($root ne {}) && ([winfo parent $root] eq [$editor subwidget menu]) &&
                        ([$editor perform current] eq $live)} {
                    return 0
                }
            }
        }
        return [::spicetracesurfer::gui::commands::RecordInterface $group $operation $argv]
    }
    method Execute {group operation args} {
        # Run the same public operation for a GUI callback, a console command or a replay script.
        #  group - Registered ensemble name without its namespace, such as trace.
        #  operation - Public subcommand, such as add, or the help switch.
        #  args - Remaining public arguments as separate Tcl words, excluding the session.
        #
        # Flush earlier tab and graph changes before executing a recordable command. Guard nested calls
        # and synchronous events. Append the successful outer action and refresh the baseline even on
        # error so queued notifications cannot duplicate work. In mutation mode interface calls
        # pass through so their underlying mutations can claim the action instead.
        #
        # Returns: The ensemble result. Command errors propagate to the caller.
        set ensemble ::spicetracesurfer::gui::commands::$group
        set kind [::spicetracesurfer::gui::commands::CommandKind $group $operation $args]
        # Recovery belongs to session open. Shared form commands must also stay out of replay.
        if {[info exists Recovery] && $group eq {dialog} && $operation in {select accept cancel}} {
            set kind control
        }
        if {[info exists InCursorScript]} {
            set writingLog [expr {($group eq {log}) && ($operation in {debug info notice warn error critical})}]
            if {(($kind ne {query}) && (!$writingLog)) || (($group eq {cursor}) && ($operation eq {table}))} {
                return -code error {Cursor scripts may query measurements and write logs but cannot edit the session\
                                            or read the table}
            }
        }
        if {$kind eq {mutation}} {
            my QueueProperties
        }
        if {!$Recording} {
            tailcall $ensemble [self] $operation {*}$args
        }
        if {$Executing && ($RecordingMode eq {interface}) && ($kind in {mutation interface})} {
            my CommandSurfaces $group $operation
        }
        if {$Executing && ($RecordingOwner eq {menu invoke}) &&\
                    (($kind eq {control}) ||\
                             ([list $group $operation] in {{data browse} {editor open} {editor save} {editor saveas}\
                                                                   {editor close} {plot exportdialog}\
                                                                   {console saveas}}) ||\
                             (($operation eq {remove}) && ($group in {data trace plot tab cursor})))} {
            # An interactive chooser or destructive confirmation would block a sourced script.
            # Replay dismissal and let the resolved child supply its path or approved -force.
            return [my DelegateMenu Execute $group $operation {*}$args]
        }
        if {$Executing || ($kind ni {mutation interface})} {
            tailcall $ensemble [self] $operation {*}$args
        }
        if {($kind eq {interface}) && (($RecordingMode ne {interface}) || ![my OwnInterface $group $operation $args])} {
            tailcall $ensemble [self] $operation {*}$args
        }
        if {($group eq {dialog}) && ($operation in {accept cancel})} {
            my DirtyInterface dialog
        }
        if {($group eq {session}) && ($operation in {commitname cancelname})} {
            my DirtyInterface name
        }
        if {($group eq {session}) && ($operation in {commitproperty cancelproperty})} {
            my DirtyInterface properties
        }
        my SampleInterface 1
        my TabSelected
        my SampleGraphs 1
        set Executing 1
        set RecordingOwner [list $group $operation]
        if {$RecordingMode eq {interface}} {my CommandSurfaces $group $operation}
        set previousPreferences $Preferences
        try {
            if {$kind eq {interface}} {
                return [my ExecuteInterface $ensemble $group $operation $args]
            }
            set result [$ensemble [self] $operation {*}$args]
            if {($group eq {cursor}) && ($operation eq {remove}) && ([lindex $args 1] eq {-all})} {
                if {$result eq {0}} {
                    return 0
                }
                set args [list [lindex $args 0] -all -force]
            }
            if {($operation eq {remove}) && ($group in {data trace tab plot})} {
                if {$result eq {0}} {
                    return 0
                }
                # Record the approved decision once, including literal switch-like names.
                if {$args eq {-- -help}} {
                    set args [list -help -force]
                } else {
                    set args [list [lindex $args 0] -force]
                }
            }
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
            if {($group eq {cursor}) && ($operation eq {add})} {
                set opts [::spicetracesurfer::gui::commands::cursor::CreationOptions [self] $args]
                set args [list [dict get $opts plot] {*}[::spicetracesurfer::gui::commands::Switches\
                                                                 [dict remove $opts plot all]]]
                if {[dict get $opts all]} {
                    lappend args -all
                }
            }
            my RecordAction owner [list $group $operation {*}$args]
            return $result
        } finally {
            my FinishRecordingAction
        }
    }
    method ExecuteInterface {ensemble group operation argv} {
        # Stage native edits until validation succeeds. A failed Apply leaves the draft editable.
        #  ensemble - Command ensemble implementing the operation.
        #  group - Public command group.
        #  operation - Operation to run and record on success.
        #  argv - Original public arguments before replay normalization.
        set pending {}
        set before {}
        set syncDraft [expr {($group in {prefs dialog dropdown menu}) &&\
                                     !(($group eq {prefs}) && ($operation in {page section filter}))}]
        if {$syncDraft && ([my OpenPreferencesWindow] ne {})} {
            set before [::spicetracesurfer::gui::commands::Call $WidgetsPaths(preferences) Draft]
        }
        if {($group eq {prefs}) && ($operation in {accept apply})} {
            set changes {}
            dict for {key value} $before {
                if {$value ne [dict getdef $RecordedDraft $key {}]} {
                    lappend changes -$key $value
                }
            }
            if {[llength $changes]} {
                lappend pending [list prefs draft {*}$changes]
            }
        }
        set detach [expr {($group eq {editor}) && ($operation eq {saveas}) &&
                          ([$WidgetsPaths(editor) recording] eq [$WidgetsPaths(editor) perform current])}]
        set result [$ensemble [self] $operation {*}$argv]
        if {$RecordingOwner eq {}} {
            return $result
        }
        if {($group eq {editor}) && ($operation in {open saveas save})} {
            if {$result eq {}} {
                return $result
            }
            set argv [list $result]
            if {$detach} {
                # Replay needs the new file as the active document, without repeating the write.
                set operation open
                my DirtyInterface editor
            } elseif {$operation eq {save}} {
                set operation saveas
            }
        }
        if {($group eq {editor}) && ($operation eq {close})} {
            if {!$result} {
                return $result
            }
            if {{-force} ni $argv} {
                lappend argv -force
            }
        }
        my RecordAction owner {*}$pending [list $group $operation {*}$argv]
        if {$syncDraft || ($operation in {editaxis adddialog pickcolor}) ||\
                    (($group eq {axis}) && ($operation eq {editname})) ||\
                    (($group eq {cursor}) && ($operation in {row callback}))} {
            my RememberInterface $group $operation $before
        }
        return $result
    }
    method RememberInterface {{group {}} {operation {}} {before {}}} {
        # Snapshot only replayable input. A page change must not consume unsubmitted field edits.
        #  group - Command group that completed, or empty during initialization.
        #  operation - Completed operation, if any.
        #  before - Preference draft from before the operation.
        set window [my OpenPreferencesWindow]
        if {$window eq {}} {
            set RecordedDraft {}
        } else {
            set draft [::spicetracesurfer::gui::commands::Call $window Draft]
            if {![dict size $before] || (($group eq {prefs}) && ($operation in {show apply defaults}))} {
                set RecordedDraft $draft
            } else {
                # Include changes made by a nested colour picker, leaving earlier typed values pending.
                dict for {key value} $draft {
                    if {$value ne [dict get $before $key]} {
                        dict set RecordedDraft $key $value
                    }
                }
            }
        }
        set form [my ActiveDialog]
        if {($form eq {}) || ($form eq "$WidgetsPaths(dataPanel).rawDialect")} {
            set RecordedForm {}
            set FormDraft {}
        } elseif {($group eq {}) || ($form ne $RecordedForm) || ($group in {dialog dropdown})} {
            set RecordedForm $form
            dict set ObserverForms $form 1
            my DirtyInterface dialog
            ::spicetracesurfer::gui::commands::Call $form ActionCommand [namespace code {my Execute dialog}]\
                    [namespace code {my NativeNavigation dialog}] [namespace code {my DirtyInterface dialog}]\
                    [namespace code {my WatchDraft dialog}] [namespace code {my ObserverBind}]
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
        #  operation - One of start, mode, stop, clear, status, commands or save.
        # args - For start, the recording mode and a flag to discard earlier commands. For save, the output path
        #  followed by a boolean allowing replacement. Otherwise empty.
        #
        # Flush an active segment before switching modes. Discard pending work only on an explicit
        # clear. A stopped session resumes with a silent baseline, omitting activity during the pause.
        #
        # Returns: The selected mode for mode, the recording flag for status, command lists for commands or stop, the
        # path for save, or an empty string for start or clear.
        if {$operation eq {start}} {
            lassign $args mode clear
        }
        if {$Recording && (($operation in {stop commands save}) || (($operation eq {start}) && !$clear))} {
            my SampleInterface 1
            my TabSelected
            my SampleGraphs 1
        }
        if {$operation in {start clear stop}} {
            set MenuRoot {}
        }
        switch -- $operation {
            mode {
                return $RecordingMode
            }
            start {
                set RecordingMode $mode
                my Baseline
                set Recording 1
                my ResetInterface
                if {$clear} {
                    set Recorded {}
                }
                my UpdateRecordingView {} $clear
                my Log notice record {Started command recording}
            }
            stop {
                set Recording 0
                my DetachObservers
                $WidgetsPaths(statusBar) recording $Recording $RecordingMode
                my UpdateRecordingView {}
                my Log notice record "Stopped recording — [llength $Recorded] commands"\
                        [dict create count [llength $Recorded]]
                return $Recorded
            }
            clear {
                if {$Recording} {
                    my Baseline
                    my ResetInterface
                }
                set Recorded {}
                my UpdateRecordingView {} 1
                my Log info record {Cleared recording}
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
                        puts $channel [my RecordingLine $command]
                    }
                } finally {
                    close $channel
                }
                my Log notice record "Saved [llength $Recorded] commands to $path" [dict create file $path]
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
        if {($kind eq {panel}) && ($action eq {undock}) &&\
                ([$manager frame [dict get $data id]] eq [dict get $ToggleablePanes activity frame])} {
            my GuiAction panel undock {Activity log}
            return false
        }
        if {($kind eq {plot}) && ($action eq {destroy})} {
            set id [dict get $data id]
            return [my ConfirmLayoutRemoval Plot [$manager header $id -title] [$manager frame $id]]
        }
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
        my RecordAction native [list data $operation -path $path]
    }
    method RecordTitle {group operation title} {
        # Append a command that takes one literal title, escaping the help switch if necessary.
        #  group - Public ensemble name.
        #  operation - Subcommand accepting a single title.
        #  title - Tab or pane title as it should appear during replay.
        if {($operation eq {remove}) && ($group in {tab plot})} {
            my RecordAction native [list $group $operation $title -force]
        } elseif {$title eq {-help}} {
            my RecordAction native [list $group $operation -- $title]
        } else {
            my RecordAction native [list $group $operation $title]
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
        # A title entry can lose focus and commit while sibling panes are being destroyed.
        if {[info exists Destroying]} {return}
        my QueueProperties
        if {$Recording && $RecordingMode eq {interface} && [dict get $change operation] eq {undock}} {
            my WatchTitleEditors [dict get $change frame]
        }
        if {($kind eq {panel}) && ([dict get $change operation] in {undock show})} {
            # A tear-off gesture calls splitlayout's undock directly with its default close policy.
            set frame [dict get $ToggleablePanes activity frame]
            set manager $WidgetsPaths(topLayout)
            if {([dict getdef $change frame {}] eq $frame) && ([$manager state $frame] eq {floating})} {
                set token [$manager locate $frame -state floating]
                if {[dict get [$manager floating $token] onclose] ne {hide}} {
                    wm title $frame {Activity log}
                    wm protocol $frame WM_DELETE_WINDOW [namespace code {my GuiAction panel hide {Activity log}}]
                }
            }
        }
        if {$kind eq {plot}} {
            $WidgetsPaths(cursorTable) reconcile
            switch -- [dict get $change operation] {
                addtab {
                    my Log info session "Created tab [dict get $change title]"
                }
                tabtitle {
                    my Log info session "Renamed tab [dict get $change oldtitle] to [dict get $change title]"
                }
                deletetab {
                    my Log info session "Removed tab [dict get $change title]"
                }
                remove {
                    foreach frame [dict get $change removed] {
                        if {[dict exists $PlotTitles $frame]} {
                            my Log info plot "Removed plot [dict get $PlotTitles $frame]"
                        }
                    }
                }
                panetitle {
                    set old [dict get $change oldtitle]
                    dict set PlotTitles [dict get $change frame] [dict get $change title]
                    if {$old ne {}} {
                        my Log info plot "Renamed plot $old to [dict get $change title]"
                    }
                }
            }
            foreach frame [dict getdef $change removed {}] {
                dict unset PlotTitles $frame
            }
        }
        if {!$Recording || $Executing} {
            return
        }
        set manager [dict get $Managers $kind]
        set before [dict get $Previous $kind]
        set operation [dict get $change operation]
        switch -- $operation {
            tabtitle {
                if {![my NativeTitle tab [dict get $change oldtitle] [dict get $change title]]} {
                    my RecordAction native [list tab rename [dict get $change oldtitle] [dict get $change title]]
                }
            }
            deletetab {
                my RecordTitle tab remove [dict get $change title]
                set SelectedPage [$manager selecttab]
            }
            movetab {
                set index [dict get $change index]
                set tabs [$manager tabs]
                set other [lindex $tabs [expr {$index ? $index - 1 : 1}]]
                my RecordAction native [list tab move [$manager tabtitle [dict get $change page]]\
                                          [$manager tabtitle $other] -side [expr {$index ? {after} : {before}}]]
            }
            panetitle {
                set old [dict get $change oldtitle]
                if {($old ne {}) && ([dict getdef $before frames [dict get $change frame] {}] eq $old)} {
                    if {![my NativeTitle plot $old [dict get $change title]]} {
                        my RecordAction native [list plot rename $old [dict get $change title]]
                    }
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
                    my RecordAction native [list $kind move $name $title {*}$placement]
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
                my RecordAction native [list $kind swap [dict get $before frames $a] [dict get $before frames $b]]
            }
            hide -
            show -
            dock -
            undock {
                set name [dict get $before frames [dict get $change frame]]
                if {$operation eq {undock}} {
                    set geometry [dict get [$manager floating [dict get $change token]] geometry]
                    my RecordAction native [list $kind undock $name -geometry $geometry]
                } elseif {$operation eq {dock}} {
                    my RecordDock $kind $manager $name [dict get $change leaf]
                } else {
                    my RecordTitle $kind $operation $name
                }
            }
            proportions {
                lassign [dict get $before targets [dict get $change node]] title level
                my RecordAction native [list $kind proportions $title -level [expr {$level - 1}]\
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
        my RecordAction native [list $kind dock $name\
                                        -relative [$manager header $target -title] -level $level -side $edge]
        my RecordAction native [list $kind proportions $name -weights [dict get $split proportions]]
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
                ShowMeasurements {
                    set frame [dict get $ToggleablePanes cursorTable frame]
                    if {[$WidgetsPaths(topLayout) state $frame] eq {hidden}} {
                        my Execute panel show {Cursor measurements}
                    }
                    raise [winfo toplevel $frame]
                    return [my Execute cursor table select $title]
                }
                CursorAction {
                    return [my Execute cursor [lindex $args 0] {*}$path {*}[lrange $args 1 end]]
                }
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
            my ReportError $message $options plot
            return
        }
    }
    method PlotProperties {data} {
        # Inspect the graph, track, axis, cursor, pair or waveform identified by its menu.
        #  data - PlotWindowProperties dictionary.
        set window [dict get $data window]
        if {[dict exists $data track]} {
            my RequestProperties track $window [dict get $data track]
        } elseif {[dict exists $data axis]} {
            my RequestProperties axis $window [dict get $data axis]
        } elseif {[dict exists $data pair]} {
            my RequestProperties pair $window [dict get $data pair]
        } elseif {[dict exists $data cursor]} {
            my RequestProperties cursor $window [dict get $data cursor]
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
    method ExportDialog {window command} {
        # Observe the actual write only while the native export form is active.
        #  window - PlotWindow owning the form.
        #  command - Original graphtoolbar menu callback.
        set graph [$window subwidget graph]
        set callback [namespace code [list my ExportResult $window]]
        trace add execution $graph leave $callback
        try {
            uplevel #0 $command
        } finally {
            if {[winfo exists $graph]} {
                trace remove execution $graph leave $callback
            }
        }
    }
    method ExportResult {window command code result operation} {
        # Ignore configuration, cancellation and failed writes.
        #  window - PlotWindow owning the form.
        #  command - Graph subcommand executed by the export form.
        #  code - Tcl completion code.
        #  result - Graph command result.
        #  operation - Execution trace phase.
        lassign $command graph format action file
        if {($code == 0) && ($format in {svg pdf postscript}) && ($action eq {output}) && ($file ne {})} {
            set title [$window configure -title]
            my Log notice export "Exported $title to $file" [dict create plot $title file $file]
        }
    }
    ### Cursor scripts
    method RunCursorScript {operation spec context args} {
        # Run a Tcl body or invoke a command prefix in the selected namespace.
        #  operation - run or error.
        #  spec - Registered definition.
        #  context - Named snapshot arguments.
        #  args - Failure message and completion options.
        if {$operation eq {error}} {
            lassign $args message options
            set title [dict get $context plot]
            set column [dict get $context id]
            set name [dict get $spec name]
            my Log error evaluation "$title · $name ($column): $message" [dict create plot $title column $column\
                    script [dict get $spec id] errorInfo [dict getdef $options -errorinfo $message]]
            return
        }
        set ns ::app
        if {[dict get $spec context] eq {evaluator}} {
            set ns $EvalNamespace
        }
        if {[info exists InCursorScript]} {
            error {Recursive cursor script}
        }
        set InCursorScript true
        try {
            set script [dict get $spec script]
            if {[dict get $spec mode] eq {prefix}} {
                # Build one list so neither fixed arguments nor snapshot values undergo substitution.
                set values [lmap field [dict get $spec arguments] {dict get $context $field}]
                set command [list {*}$script {*}$values]
                set code [catch {namespace eval $ns $command} result options]
            } else {
                set lambda [list [dict keys $context] $script $ns]
                set code [catch {apply $lambda {*}[dict values $context]} result options]
            }
            if {$code == 1} {
                return -options $options $result
            }
            if {$code != 0} {
                error "Unexpected cursor script completion code $code"
            }
            return $result
        } finally {
            unset InCursorScript
        }
    }
    method EditCursorScript {window registry kind id} {
        # Open a non-blocking script form owned by the measurement pane.
        #  window - Target plot.
        #  registry - Plot-local script definitions.
        #  kind - row or callback.
        #  id - Existing definition or empty to create one.
        set draft [dict merge [CursorScripts defaults $kind] {name {} script {}}]
        if {$id ne {}} {
            set draft [dict remove [$registry get $kind $id] id errors]
        }
        set title [$window configure -title]
        set spec [dict create type script title "$title - Cursor $kind" targets [$registry targets $kind]\
                          label {Script variables: $plot, $id, $item, $cursors, $pairs, $previous and $preview}\
                          initial $draft oktext Apply]
        set callback [namespace code [list my ApplyCursorScript $window $kind $id]]
        set form [ModalDialog $WidgetsPaths(cursorTable).script -spec $spec -applycommand $callback]
        $form show
    }
    method ApplyCursorScript {window kind id draft} {
        # Translate dialog acceptance into a single recordable public command.
        #  window - Original plot widget.
        #  kind - row or callback.
        #  id - Empty for a new script.
        #  draft - Complete validated form fields.
        set plot [$window configure -title]
        if {$id eq {}} {
            set action [list add $plot [dict get $draft name] [dict get $draft script]]
            set draft [dict remove $draft name script]
        } else {
            set action [list configure $plot $id]
        }
        my Execute cursor $kind {*}$action {*}[::spicetracesurfer::gui::commands::Switches $draft]
    }
    method CursorTableAction {operation args} {
        # Route a column menu request through the same public command as the plot menu.
        #  operation - Properties request or cursor operation.
        #  args - Plot title and operation arguments.
        if {$operation eq {pairProperties}} {
            return [my GuiAction session properties pair {*}$args]
        }
        if {$operation eq {properties}} {
            return [my GuiAction session properties cursor {*}$args]
        }
        return [my GuiAction cursor $operation {*}$args]
    }
    method UpdatePickHalo {} {
        # Update hidden and floating plots as well as the visible tab.
        foreach w [$WidgetsPaths(plotsPanel) plotWindows] {
            $w contextPickHalo [dict get $Preferences contextPickHalo]
        }
    }
    method StyleCursors {} {
        # Update overlays across all plots, including hidden and floating ones.
        foreach w [$WidgetsPaths(plotsPanel) plotWindows] {
            $w cursorStyle $Preferences
        }
    }
    method StyleCursorTable {} {
        # Refresh the measurement view without changing stored or exported readings.
        $WidgetsPaths(cursorTable) displayOptions [dict get $Preferences cursorDigits] \
                [dict get $Preferences cursorFollowDrag] [dict get $Preferences cursorFormat]
    }
    method MeasurementPlots {} {
        # Return plot windows keyed by stable widget path, including hidden and floating plots.
        set plots {}
        dict for {title record} [::spicetracesurfer::gui::commands::Graphs $WidgetsPaths(plotsPanel)] {
            dict set plots [dict get $record window] $title
        }
        return $plots
    }
    method MeasurementsChanged {data} {
        # Follow committed cursor edits without updating toolbar controls during drag previews.
        #  data - Measurement event from a plot window.
        if {[dict get $data preview] eq {}} {
            my QueueToolbarFocus
        }
        $WidgetsPaths(cursorTable) changed $data
    }
    method WatchGraph {w} {
        # Connect property requests, committed edits and graphtoolbar notifications to the session.
        #  w - PlotWindow widget to observe for the rest of its lifetime.
        dict set PlotTitles [winfo parent $w] [$w configure -title]
        my WatchToolbarFocus [winfo parent $w]
        ::spicetracesurfer::gui::commands::Call $w SetClickSelect $ClickSelect
        bind $w <<PlotWindowProperties>> +[namespace code {my PlotProperties %d}]
        bind $w <<PlotWindowTraceAdded>> +[namespace code {my CheckReplacement waveform %d}]
        $w contextPickHalo [dict get $Preferences contextPickHalo]
        $w cursorStyle $Preferences
        bind $w <<PlotWindowMeasurementsChanged>> +[namespace code {my MeasurementsChanged %d}]
        $WidgetsPaths(cursorTable) reconcile
        if {[$w configure -type] eq {graph}} {
            bind $w <<PlotWindowTrackRemoved>> +[namespace code {my CheckReplacement track %d}]
            bind $w <<PlotWindowHeightsInitialized>> +[namespace code [list my RefreshTrackSize $w]]
            bind [$w subwidget graph] <ButtonRelease-1> +[namespace code [list my RefreshTrackSize $w]]
        }
        foreach event {SelectionChanged TrackAdded TrackRemoved WaveformsRemoved WaveformsReset WaveformsAxisChanged\
                               AxisAdded AxisRemoved AxisRenamed PreferencesChanged} {
            bind $w <<PlotWindow$event>> +[namespace code {my QueueProperties}]
        }
        set toolbar [$w subwidget graphtoolbar]
        set menu [$toolbar subwidget exportMenu]
        foreach label {PostScript... SVG... PDF...} {
            set command [$menu entrycget $label -command]
            $menu entryconfigure $label -command [namespace code [list my ExportDialog $w $command]]
        }
        foreach event {GraphtoolbarViewChanged GraphtoolbarLegendChanged GraphtoolbarCrosshairsChanged} {
            bind $toolbar <<$event>> +[namespace code {my QueueProperties}]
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
        if {$Recording} {my ObserveGraphEvents $w}
        set title [$w configure -title]
        my Log info plot "Created [$w configure -type] plot $title" [dict create plot $title type [$w configure -type]]
        if {!$Recording || $Executing} {
            return
        }
        if {[dict exists $PendingAdd $leaf]} {
            my RecordAction native [list {*}[dict get $PendingAdd $leaf] -type [$w configure -type]]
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
            my RecordAction native [list waveform hide $title -waveforms $hide]
        }
        if {[llength $show]} {
            my RecordAction native [list waveform show $title -waveforms $show]
        }
        set remaining [lmap name [dict get $previous selection] {
            if {$name in $hide} {
                continue
            }
            set name
        }]
        if {$remaining ne $selected} {
            my RecordAction native [list waveform select $title $selected]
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
                            my RecordAction native [list track configure $title $track {*}$changes]
                        }
                    }
                }
                legend {
                    my RecordLegend $title [dict get $previous legend] $value
                }
                view {
                    my RecordAction native [list view set $title [$w namedView $value]]
                }
                crosshairs {
                    set command [list view crosshairs $title]
                    dict for {field setting} $value {
                        if {$setting ne [dict get $previous crosshairs $field]} {
                            lappend command -$field $setting
                        }
                    }
                    my RecordAction native $command
                }
            }
        }
    }
}
