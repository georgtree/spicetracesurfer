namespace eval ::spicetracesurfer::gui {
    variable _ruff_preamble {
        ## GUI architecture

        These notes describe the current implementation for maintainers. The interfaces are still evolving.
        Loading the class definitions does not start Tk. The package entry point `launchGui` loads the GUI
        dependencies and constructs a [Session] around the existing root window.

        ### Ownership and identity

        [Session] coordinates the data panel, plots panel and embedded console in the outer splitlayout.
        [PlotsPanel] owns a second splitlayout for plot tabs and panes. Keep cross-panel decisions in the
        session. For example, [DataPanel] reports a context request and the session asks the plots panel
        for destinations when it builds the menu.

        The panel and preferences classes accept a dot-prefixed pathname through their class-level
        `unknown` methods. For example, `DataPanel .data -showheadings true` creates the panel and
        returns `.data`. Other unknown subcommands are passed to the next implementation.

        A panel replaces the Tk frame command with its TclOO object command. Use the widget pathname to
        call the object. Moving a pane preserves its content widgets. A graph record's `path` identifies
        the RBC graphtoolbar. Its `graph` subwidget owns the elements, pens, axes and tracks. Use the
        graphtoolbar for preference inheritance and the graph for element creation. Resolve pane and tab
        membership from the layout when needed, since either can change independently of the widget.

        ### Preference flow

        The session specification groups fields into pages. A field supplies a default and type, and can
        name several session actions and widget targets. The same definitions drive the dialog, argument
        validation and initial widget options. To add a field, choose its editor through its type and
        route it to the component that owns the setting. Use a values provider for dynamic choices.

        Two methods on the session class prepare the schema during initialisation. The call
        `Session preferenceFields $pages` indexes fields by key and checks for duplicates.
        `Session preferenceArguments $fields` builds the argparse definition for partial updates.
        Keep defaults out of this parser so changing one field preserves the remaining values.

        [PreferencesWindow] edits a draft. Apply and OK pass option/value pairs to the session, which
        validates the request, stores changed values, runs each affected action once and then configures
        each affected widget. Programmatic writes use the same path. A failure during propagation does
        not roll back earlier changes. Reopening the dialog reloads the committed values.

        ### Graph preference inheritance

        Each plots panel keeps the latest defaults and one inheritance flag per graphtoolbar. New graphs
        receive all defaults. Later changes reach following graphs even on inactive tabs or in hidden or
        floating panes. Pane renames update inherited titles when title display is enabled.

        A local menu edit stops propagation for the entire graph. Reset copies the current defaults once
        and leaves the flag unchanged. Enabling inheritance copies them and resumes propagation. Direct
        RBC calls bypass this policy. A future property editor should disable inheritance after a successful
        local edit. Theme changes, automatic pen colours and named fonts remain independent of this flag.

        The grid setting `default` restores the visibility recorded at graph creation. Tracks use the
        graph grid until explicitly configured in RBC. Changing the graph grid leaves such overrides
        intact. For track graphs, `trackLegendMode` selects a shared legend (`global`), local legends
        (`perTrack`) or `both`. Hiding legends preserves this choice. A new track uses the graph's
        current settings, including local edits made while inheritance is disabled.

        ### Trace labels

        The `traceLabelFormat` preference controls legend text. For a RAW trace, `short` shows the trace
        name, `plot` adds the plot name and `full` (the default) also includes the source name. A trace
        directly owned by a source omits the plot component. The arrow is a display separator only.

        A format change updates existing elements in following graphs. A local choice also applies to
        future additions to that graph. After renaming a source, call `$plotsPanel refreshTraceLabels`
        to update all managed graphs, including those with local formats. Renaming alone emits no
        notification. Each refresh matches Y vector commands against a temporary ownership dictionary.
        It leaves unknown vectors alone and replaces custom labels on recognised Y vectors. Independent
        X vectors, element names and pen assignments do not participate in the lookup.

        ### From a trace to a plotted element

        Tree item IDs are model object commands. Display names need not identify a trace uniquely.
        Both menu selection and dragging resolve a graph and, for a track graph, a track name. The
        plots panel obtains the axis and waveform vectors at insertion time and maps the element to
        the track's first Y axis. Following a trace selects and focuses a docked destination after
        insertion. Selection lives in each graph's legend state. Removing a plotted element leaves
        the source trace and its vectors available for reuse.
    }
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

oo::configurable create ::spicetracesurfer::gui::PreferencesWindow {
    classmethod _ruffClassHook {} {
        # Supply the class overview and property descriptions to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                A reusable modal editor generated from the session preference specification. The apply callback
                receives option/value pairs and must return the committed dictionary.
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
    variable Subwidgets
    variable Draft
    variable Fields
    variable Providers
    variable ApplyCommand
    variable PreviousFocus
    constructor {args} {
        # Build a withdrawn preferences window and bind its controls to the draft.
        #  args - Window pathname followed by the required `-spec` and `-applycommand` options.
        set arguments [argparse -inline -pfirst {
            path
            {-applycommand= -required}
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
        wm title $windowName Preferences
        wm transient $windowName [winfo toplevel [winfo parent $windowName]]
        wm minsize $windowName 500 350
        set Subwidgets(container) [ttk::frame $windowName.container]
        pack $Subwidgets(container) -expand 1 -fill both
        my CreateNotebook $pages
        my LoadDraft {}
        my CreateButtons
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
        if {[grab current $w] eq $w} {
            grab release $w
        }
        wm withdraw $w
        if {($PreviousFocus ne {}) && [winfo exists $PreviousFocus]} {
            focus $PreviousFocus
        }
    }
    method Apply {} {
        # Submit the draft and reload the values returned by the callback.
        #
        # Returns: True on success or false after displaying an error.
        set arguments [list]
        foreach key [dict keys $Fields] {
            lappend arguments -$key $Draft($key)
        }
        try {
            set preferences [uplevel #0 [list {*}$ApplyCommand {*}$arguments]]
            my LoadDraft $preferences
        } on error {message options} {
            tk_messageBox -parent $Subwidgets(window) -icon error -type ok -title {Invalid preferences}\
                    -message $message
            return false
        }
        return true
    }

    method Accept {} {
        # Apply the draft and close the dialog only on success.
        if {[my Apply]} {
            my hide
        }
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
        set w $Subwidgets(container)
        set Subwidgets(notebook) [ttk::notebook $w.notebook -style Preferences.TNotebook]
        foreach {name title options} $pages {
            if {![dict size $options]} {
                continue
            }
            set frame [ttk::frame $w.notebook.$name -padding 15]
            $Subwidgets(notebook) add $frame -text $title -sticky nsew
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
        grid $Subwidgets(notebook) -row 0 -column 0 -sticky nsew
        grid rowconfigure $w 0 -weight 1
        grid columnconfigure $w 0 -weight 1
    }
    method CreateControl {frame row key field} {
        # Place a field editor and bind it to the corresponding draft entry.
        #  frame - Parent frame for the preference page.
        #  row - Zero-based grid row.
        #  key - Preference name without the leading dash.
        #  field - Field specification dictionary.
        #
        # Booleans use checkbuttons, integers use spinboxes and enums use read-only comboboxes. Strings with a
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
                ttk::combobox $w -state readonly -values [dict get $field values] -textvariable $var
            }
            double {
                # Permit partial input such as a sign or incomplete exponent until Apply.
                ttk::entry $w -textvariable $var
            }
            string {
                if {[dict exists $field valuescommand]} {
                    ttk::combobox $w -state readonly -textvariable $var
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
            set Draft($key) [dict getdef $preferences $key [dict get $field default]]
        }
    }
    method CreateButtons {} {
        # Build the dialog actions for accepting, cancelling and applying changes.
        set w $Subwidgets(container)
        set frame [ttk::frame $w.buttons]
        ttk::button $frame.defaults -text {Restore defaults} -command [namespace code {my LoadDraft {}}]
        pack $frame.defaults -side left -padx 4
        set Subwidgets(ok) [ttk::button $frame.ok -text OK -command [namespace code {my Accept}]]
        set Subwidgets(cancel) [ttk::button $frame.cancel -text Cancel -command [namespace code {my hide}]]
        set Subwidgets(apply) [ttk::button $frame.apply -text Apply -command [namespace code {my Apply}]]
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
    variable WidgetsPaths
    variable CalculationDataSource
    variable FileDataSources
    variable DragTag
    variable DragState
    variable DragThreshold
    variable ToggleablePanes
    variable PaneVisibility
    variable Preferences
    variable DefaultFamilies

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
        variable PreferenceSpec
        # Each page supplies a widget name, a title and ordered preference definitions.
        # Boolean fields create checkbuttons, integers create spinboxes and enums use readonly
        # comboboxes. Doubles use entries with optional inclusive min and max limits checked
        # on submission. A string uses an entry unless a valuescommand supplies choices.
        # A valuescommand is a trusted Tcl command prefix returning a list of strings.
        # targets lists widget and option pairs. actions lists Session methods without arguments.
        # A field can use both. Shared actions run once in declaration order, before runtime configuration.
        # Settings without either are read at startup. Keep this definition usable without Tk.
        const PreferenceSpec {
            general General {
                opaqueResize {label {Resize panes continuously} type boolean default true
                              targets {topLayout -opaqueresize plotsPanel -opaqueresize}}
                winMaximized {label {Start maximized} type boolean default true}
                winWidth     {label {Window width} type integer default 1200 min 640 step 10}
                winHeight    {label {Window height} type integer default 800 min 480 step 10}
            }
            appearance Appearance {
                theme           {label Theme type enum default dark values {light dark} actions {setTheme}}
                fontFamily      {label {Interface font} type string default default actions {setFonts}
                                 valuescommand {::spicetracesurfer::gui::Session fontFamilies}}
                fontSize        {label {Interface font size} type integer default 10 min 6 max 40 actions {setFonts}}
                fixedFontFamily {label {Fixed-width font} type string default default actions {setFonts}
                                 valuescommand {::spicetracesurfer::gui::Session fontFamilies}}
                fixedFontSize   {label {Fixed-width font size} type integer default 10 min 6 max 40 actions {setFonts}}
            }
            data Data {
                dataShowHeadings {label {Show column headings} type boolean default true
                                  targets {dataPanel -showheadings}}
            }
            plots Plots {
                showPlotTitles    {label {Show pane titles on graphs} type boolean default false
                                   targets {plotsPanel -showplottitles}}
                showPlotLegend    {label {Show graph legends} type boolean default true
                                   targets {plotsPanel -showplotlegend}}
                traceLabelFormat  {label {Trace label format} type enum default full values {short plot full}
                                   targets {plotsPanel -tracelabelformat}}
                trackLegendMode   {label {Track graph legends} type enum default global values {global perTrack both}
                                   targets {plotsPanel -tracklegendmode}}
                plotGrid          {label {Graph grid} type enum default default values {default on off}
                                   targets {plotsPanel -plotgrid}}
                followTrace       {label {Focus the destination pane when adding a trace} type boolean default true
                                   targets {plotsPanel -followtrace}}
                plotTooltips      {label {Show pane tooltips} type boolean default true targets {plotsPanel -tooltips}}
                plotShowStructure {label {Outline split regions} type boolean default true
                                   targets {plotsPanel -showstructure}}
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
    }
    constructor {path} {
        # Initialise appearance, construct the panel layout and install the trace drag bindings.
        #  path - Existing Tk toplevel pathname.
        classvariable DefaultPreferences PreferenceFields
        namespace import ::splitlayout::splitlayout
        namespace import ::rbc::graphtoolbar::graphtoolbar
        namespace path [linsert [namespace path] 0 ::spicetracesurfer::gui]
        set Preferences $DefaultPreferences
        my InitializeThemes
        my InitializeFonts
        set WidgetsPaths(topWinPath) $path
        wm title $WidgetsPaths(topWinPath) {SpiceTraceSurfer}
        my SetWindowGeometry
        set DragThreshold 5
        lassign [my preferenceUpdates $PreferenceFields $Preferences] actions options
        my CreateTopLayout $options
        my InitializeTraceDrag
        foreach action $actions {
            my $action
        }
        wm protocol $WidgetsPaths(topWinPath) WM_DELETE_WINDOW [list [self] destroy]
    }
    destructor {
        # Destroy the main window and remove the session's drag bindings.
        if {[winfo exists $WidgetsPaths(topWinPath)]} {
            destroy $WidgetsPaths(topWinPath)
        }
        foreach event [bind $DragTag] {
            bind $DragTag $event {}
        }
    }
    method Close {} {
        # Destroy the session in response to a close request.
        my destroy
    }
    method SetWindowGeometry {} {
        # Apply the configured initial dimensions and minimum size, then request maximisation when enabled on
        # Windows or X11.
        set w $WidgetsPaths(topWinPath)
        set width [dict get $Preferences winWidth]
        set height [dict get $Preferences winHeight]
        wm geometry $w ${width}x${height}
        wm minsize $w 640 480
        if {[dict get $Preferences winMaximized]} {
            switch [tk windowingsystem] {
                win32 {
                    wm state $w zoomed
                }
                x11 {
                    wm attributes $w -zoomed 1
                }
            }
        }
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
        $WidgetsPaths(plotsPanel) setFonts -fontFamily $fontFamily -fontSize [dict get $Preferences fontSize]\
                -fixedFontFamily $fixedFontFamily -fixedFontSize [dict get $Preferences fixedFontSize]
    }
    method setTheme {} {
        # Activate Arc or Equilux and update the menu, tooltip and console colours.
        if {[dict get $Preferences theme] eq {light}} {
            set theme arc
        } else {
            set theme equilux
        }
        ttk::style theme use $theme
        # some options has to be applied after theme switch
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
    method CreateMenu {} {
        # Construct the application menu bar and its session commands.
        set parent [string trimright $WidgetsPaths(topWinPath) .]
        set model [menu $parent.mainMenu -tearoff 0]
        set fileMenu [menu $model.file -tearoff 0]
        set viewMenu [menu $model.view -tearoff 0 -postcommand [namespace code {my UpdateViewMenu}]]
        $model add cascade -label File -underline 0 -menu $fileMenu
        $model add cascade -label View -underline 0 -menu $viewMenu
        set WidgetsPaths(menubarPath) [::ttkmenu::menubar $parent.menubar -menu $model]
        $fileMenu add command -label "Open raw..." -underline 0\
                -command [namespace code {my CreateDataSource -filetype raw file}]
        $fileMenu add command -label "Open CSV..." -underline 0\
                -command [namespace code {my CreateDataSource -filetype csv file}]
        $fileMenu add command -label Preferences... -command [namespace code {my showPreferences}]
        $fileMenu add command -label {Close session} -underline 0 -command [namespace code {my Close}]
        dict for {name data} $ToggleablePanes {
            set displayedName [dict get $data name]
            set frame [dict get $data frame]
            $viewMenu add checkbutton -label $displayedName -variable [namespace current]::PaneVisibility($name)\
                    -command [namespace code [list my TogglePane $frame]]
        }
        set FileDataSourcesId 0
    }
    method CreateTopLayout {options} {
        # Create the outer splitlayout, populate its panes and connect the panel callbacks.
        #  options - Dictionary of constructor option lists keyed by widget role.
        set WidgetsPaths(topLayout)\
                [splitlayout [string trimright $WidgetsPaths(topWinPath) .].topLayout\
                         -resizeinterval 32 -draghandles true -showstructure true -tabmanagement independent\
                         -tooltips true -lockbuttonmode outer -protectlastpane true\
                         -leafopts {-border true -borderwidth 1 -focusoutline true -focuswidth 1}\
                         -menupostcommand ::ttkmenu::popup\
                         -headeropts {-titlealign left -closeaction hide -buttons {lock dock close} -borderwidth 1\
                                              -relief flat} {*}[dict getdef $options topLayout {}]]
        set manager $WidgetsPaths(topLayout)
        pack $manager -fill both -expand 1
        set rootNode [$manager root]
        lassign [$manager split $rootNode -orient horizontal -ratio 0.2] leftNode rightNode
        $manager constraints $leftNode -nodestroy yes
        $manager constraints $rightNode -nodestroy yes
        lassign [$manager split $rightNode -orient vertical -ratio 0.8] topRightNode bottomRightNode
        # create DataPanel
        set leftNodeFrame [$manager frame $leftNode]
        set WidgetsPaths(dataPanel) [DataPanel $leftNodeFrame.dataPanel {*}[dict getdef $options dataPanel {}]]
        $manager header $leftNode -title {Data panel}
        pack $WidgetsPaths(dataPanel) -expand 1 -fill both
        dict append ToggleablePanes dataPanel [dict create name {Data panel} frame $leftNodeFrame]
        bind $WidgetsPaths(dataPanel) <<DataPanelContext>> [namespace code {my DataContextMenu %d}]
        # create PlotsPanel
        set topRightNodeFrame [$manager frame $topRightNode]
        $manager header $topRightNode -title {Plots panel}
        set WidgetsPaths(plotsPanel) [PlotsPanel $topRightNodeFrame.plotsPanel {*}[dict getdef $options plotsPanel {}]]
        pack $WidgetsPaths(plotsPanel) -expand 1 -fill both
        dict append ToggleablePanes plotsPanel [dict create name {Plots panel} frame $topRightNodeFrame]
        # create console
        set bottomRightNodeFrame [$manager frame $bottomRightNode]
        $manager header $bottomRightNode -title Console
        ::tkcon::Embed $bottomRightNodeFrame.console -ttkmenu 1
        set WidgetsPaths(console) $bottomRightNodeFrame.console
        pack $WidgetsPaths(console) -fill both -expand 1
        dict append ToggleablePanes console [dict create name Console frame $bottomRightNodeFrame]
        # create menubar
        my CreateMenu
        pack $WidgetsPaths(menubarPath) -side top -fill x -before $WidgetsPaths(topLayout)
        #$WidgetsPaths(plotsPanel) getGraphs
    }
    method showPreferences {} {
        # Create the preferences window on first use and show it with the current session values.
        if {![info exists WidgetsPaths(preferences)] || ![winfo exists $WidgetsPaths(preferences)]} {
            set parent [string trimright $WidgetsPaths(topWinPath) .]
            set WidgetsPaths(preferences) [PreferencesWindow $parent.preferences -spec [Session preferenceSpec]\
                    -applycommand [namespace code {my preferences}]]
        }
        $WidgetsPaths(preferences) show [my preferences]
    }
    method resetPreferences {} {
        # Submit the complete set of defaults through the normal preference update path.
        #
        # Returns: The resulting preferences dictionary.
        classvariable DefaultPreferences
        set arguments [list]
        dict for {key value} $DefaultPreferences {
            lappend arguments -$key $value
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
        # Show a hidden frame or hide its current docked or floating pane.
        #  frame - Content frame pathname.
        if {$frame in [$WidgetsPaths(topLayout) hidden]} {
            $WidgetsPaths(topLayout) show $frame
            return
        }
        set leaf [$WidgetsPaths(topLayout) node $frame]
        if {$leaf ne {}} {
            $WidgetsPaths(topLayout) hide $leaf
            return
        }
        foreach token [$WidgetsPaths(topLayout) floating] {
            if {[$WidgetsPaths(topLayout) frame $token] eq $frame} {
                $WidgetsPaths(topLayout) hide $token
                return
            }
        }
    }
    method DataContextMenu {data} {
        # Post the trace menu for a trace row reported by the data panel.
        #  data - Event dictionary with `item`, `tags`, `X` and `Y` fields.
        dict with data {}
        if {{trace} in $tags} {
            ttkmenu::popup [my BuildTraceMenu $item] $X $Y
        }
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
        menu $menu.addTo -tearoff 0
        dict for {title records} [dict getdef $graphs docked {}] {
            my AddGraphSubmenu $menu.addTo $title $records $trace
        }
        foreach state {floating hidden} {
            if {[dict exists $graphs $state]} {
                my AddGraphSubmenu $menu.addTo [string totitle $state] [dict get $graphs $state] $trace
            }
        }
        $menu add cascade -label {Add to graph} -menu $menu.addTo\
                -state [expr {[dict size $graphs] ? {normal} : {disabled}}]
        return $menu
    }
    method AddGraphSubmenu {menu label records trace} {
        # Append one destination group with a nested choice for each track graph.
        #  menu - Parent menu pathname.
        #  label - Literal display label.
        #  records - Graph records belonging to this group.
        #  trace - Trace object command.
        set submenu [menu $menu.group[llength [winfo children $menu]] -tearoff 0]
        $menu add cascade -label $label -menu $submenu
        foreach record $records {
            set widget [dict get $record path]
            set command [list $WidgetsPaths(plotsPanel) addTrace $trace [$widget subwidget graph]]
            if {[dict get $record type] eq {trackgraph}} {
                set tracks [dict get $record tracks]
                set choices [menu $submenu.tracks[llength [winfo children $submenu]] -tearoff 0]
                foreach track $tracks {
                    $choices add command -label $track -command [list {*}$command $track]
                }
                $submenu add cascade -label [dict get $record title] -menu $choices\
                        -state [expr {[llength $tracks] ? {normal} : {disabled}}]
            } else {
                $submenu add command -label [dict get $record title] -command $command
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
                lappend result {*}[dict keys $FileDataSources]
            }
        }
        if {[dict get $arguments type] in {calculation all}} {
            if {[info exists CalculationDataSource]} {
                lappend result [$CalculationDataSource configure -name]
            }
        }
        return $result
    }
    method CreateDataSource {args} {
        # Create the calculation source or prompt for a file and populate the data panel.
        #  args - Source category `calculation` or `file`. For files supply `-filetype raw` or `-filetype csv`.
        #
        # Cancelling the file chooser leaves the source collection unchanged.
        set arguments [argparse -inline {
            {type -enum {file calculation}}
            {-filetype= -enum {raw csv}}
        }]
        if {[dict get $arguments type] eq {calculation}} {
            set CalculationDataSource [::spicetracesurfer::DataSource new calculation calculation]
        } elseif {[dict get $arguments type] eq {file}} {
            if {[dict get $arguments filetype] eq {raw}} {
                set filePath [tk_getOpenFile -filetypes {{{RAW-file} {raw}} {{All files} *}}]
            } elseif {[dict get $arguments filetype] eq {csv}} {
                set filePath [tk_getOpenFile -filetypes {{{CSV file} {csv txt}} {{All files} *}}]
            }
            if {$filePath eq {}} {
                return
            }
             set name [NameGenerator nextName [my GetDataSourcesNames all] source]
            set dataSource [::spicetracesurfer::DataSource new $name file -filepath $filePath\
                                    -filetype [dict get $arguments filetype]]
            dict append FileDataSources [$dataSource configure -name] $dataSource
            $WidgetsPaths(dataPanel) addDataSource $dataSource
        }
    }
    method InitializeTraceDrag {} {
        # Install a session-specific bindtag for mouse gestures and Escape on the data tree.
        set treeview [$WidgetsPaths(dataPanel) subwidget treeview]
        set DragTag [info object namespace [self]]::drag
        set tags [bindtags $treeview]
        set index [lsearch -exact $tags Treeview]
        bindtags $treeview [linsert $tags $index $DragTag]
        set DragState {}
        bind $DragTag <ButtonPress-1> [namespace code {my TraceDrag press %x %y %X %Y}]
        bind $DragTag <B1-Motion> [namespace code {my TraceDrag motion %x %y %X %Y}]
        bind $DragTag <ButtonRelease-1> [namespace code {my TraceDrag release %x %y %X %Y}]
        bind $DragTag <Escape> [namespace code {my TraceDrag cancel}]
    }
    method TraceDrag {action {x {}} {y {}} {X {}} {Y {}}} {
        # Handle one transition of the trace drag gesture.
        #  action - Gesture phase, one of `press`, `motion`, `release` or `cancel`.
        #  x - Horizontal coordinate relative to the event widget.
        #  y - Vertical coordinate relative to the event widget.
        #  X - Horizontal screen coordinate.
        #  Y - Vertical screen coordinate.
        #
        # A press on a trace becomes a drag once either coordinate reaches the movement threshold. Release
        # resolves the target again. Cancellation restores the saved cursor and clears the gesture.
        switch -exact -- $action {
            press {
                set DragState {}
                if {[$WidgetsPaths(dataPanel) treeview identify region $x $y] ni {tree cell}} {
                    return
                }
                set item [$WidgetsPaths(dataPanel) treeview identify item $x $y]
                if {$item eq {}} {
                    return
                }
                set trace [$WidgetsPaths(dataPanel) getTrace $item]
                if {$trace eq {}} {
                    return
                }
                set DragState [dict create state pending item $item trace $trace startX $X startY $Y]
            }
            motion {
                if {$DragState eq {}} {
                    return
                }
                if {[dict get $DragState state] eq {pending}} {
                    set dx [expr {abs($X - [dict get $DragState startX])}]
                    set dy [expr {abs($Y - [dict get $DragState startY])}]
                    if {max($dx,$dy) < $DragThreshold} {
                        return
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
                    set DragState {}
                    return
                }
                try {
                    set target [my FindDropTarget $X $Y]
                    if {$target ne {}} {
                        $WidgetsPaths(plotsPanel) addTrace [dict get $DragState trace] {*}$target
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
}

oo::configurable create ::spicetracesurfer::gui::DataPanel {
    classmethod _ruffClassHook {} {
        # Supply the class overview and property descriptions to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Displays sources, raw plots and traces in a tree. Object commands identify rows. The panel reports
                context requests through `<<DataPanelContext>>` and leaves destination selection to the session.
            }
            propertydescriptions {
                -showheadings {
                    Show the column headings while retaining the tree column.
                }
            }
        }
    }
    property showheadings -get {
        return [expr {{headings} in [$Subwidgets(treeview) cget -show]}]
    } -set {
        if {![string is boolean -strict $value]} {
            return -code error {Expected boolean for -showheadings}
        }
        $Subwidgets(treeview) configure -show [expr {$value ? {tree headings} : {tree}}]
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
    variable Subwidgets
    variable ContextCommand
    initialize {
        variable ColumnsNames
        const ColumnsNames [dict create type Type numtype {Num. type} length Length axis Axis]
    }
    constructor {frameName args} {
        # Build the source tree, its scrollbars and the data panel controls.
        #  frameName - New panel widget pathname.
        #  args - Panel property/value pairs.
        classvariable ColumnsNames
        if {[llength $args] % 2} {
            return -code error {Expected option/value pairs}
        }
        namespace path [linsert [namespace path] 0 ::spicetracesurfer::gui]
        set Subwidgets(frame) [ttk::frame $frameName]
        ttk::style configure Treeview -indent 12
        set Subwidgets(toolbarFrame) [ttk::frame $frameName.toolbarFr]
        set Subwidgets(toolbarButton1) [ttk::button $Subwidgets(toolbarFrame).button1 -text 1]
        set Subwidgets(treeviewFrame) [ttk::frame $frameName.treeviewFr]
        set Subwidgets(treeview) [ttk::treeview $Subwidgets(treeviewFrame).treeview -columns [dict keys $ColumnsNames]\
                                          -yscrollcommand [list $Subwidgets(treeviewFrame).vscroll set]\
                                          -xscrollcommand [list $Subwidgets(treeviewFrame).hscroll set]]
        if {[llength $args]} {
            my configure {*}$args
        }
        $Subwidgets(treeview) column #0 -width 100 -stretch false
        dict for {columnId columnLabel} $ColumnsNames {
            $Subwidgets(treeview) heading $columnId -text $columnLabel
            $Subwidgets(treeview) column $columnId -width 100 -stretch false
        }
        set Subwidgets(vscroll) [ttk::scrollbar $Subwidgets(treeviewFrame).vscroll -orient vertical\
                                          -command [list $Subwidgets(treeview) yview]]
        set Subwidgets(hscroll) [ttk::scrollbar $Subwidgets(treeviewFrame).hscroll -orient horizontal\
                                          -command [list $Subwidgets(treeview) xview]]
        pack $Subwidgets(vscroll) -side right -fill y
        pack $Subwidgets(hscroll) -side bottom -fill x
        pack $Subwidgets(treeview) -side left -fill both -expand true
        pack $Subwidgets(toolbarFrame) -side top -fill x
        pack $Subwidgets(toolbarButton1) -side left
        pack $Subwidgets(treeviewFrame) -side top -after $Subwidgets(toolbarFrame) -fill both -expand yes
        # context menu event on treeview
        bind $Subwidgets(treeview) <ButtonPress-3> [namespace code {my ContextMenu %x %y %X %Y}]
        # Finish construction of the megawidget command.
        rename ::$frameName ::$frameName.fr
        rename [self] ::$frameName
        bind $frameName <Destroy> +[list [self] destroy]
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
        # Returns: A subset of `object`, `source`, `rawplot` and `trace`.
        set tags [list]
        puts $item
        foreach tag {object source rawplot trace} {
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
        set rawPlots [$source getRawPlots]
        if {$rawPlots eq {}} {
            set traces [$source getTraces]
            dict for {traceName trace} $traces {
                my addTrace $trace
            }
        } else {
            dict for {rawPlotName rawPlot} $rawPlots {
                $Subwidgets(treeview) insert $source end -id $rawPlot -text $rawPlotName -tags {object rawplot}
                set traces [$rawPlot getTraces]
                dict for {traceName trace} $traces {
                    my addTrace $trace
                }
            }
        }
    }
    method addTrace {trace} {
        # Insert a trace beneath its owner and display its metadata and optional axis name.
        #  trace - Trace object command.
        set owner [$trace getOwner]
        $Subwidgets(treeview) insert $owner end -id $trace -text [$trace configure -name] -tags {object trace}
        $Subwidgets(treeview) set $trace type [$trace configure -type] numtype [$trace configure -numtype]\
                length [$trace configure -length]
        if {[$trace configure -axis] ne {}} {
            $Subwidgets(treeview) set $trace axis [[$trace configure -axis] configure -name]
        } else {
            $Subwidgets(treeview) set $trace axis {}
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
        # Detach the frame destruction binding and release any frame created during construction.
        if {[info exists Subwidgets(frame)] && [winfo exists $Subwidgets(frame)]} {
            bind $Subwidgets(frame) <Destroy> {}
            destroy $Subwidgets(frame)
        }
    }

}

oo::configurable create ::spicetracesurfer::gui::PlotsPanel {
    classmethod _ruffClassHook {} {
        # Supply the class overview and property descriptions to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Manages a splitlayout of RBC plots. A graphtoolbar remains registered across tab switches, pane
                moves, hiding and undocking. Its destruction releases the associated preference state.
            }
            propertydescriptions {
                -showplottitles {
                    Display the pane title inside each following graph.
                }
                -showplotlegend {
                    Control the visibility of shared and local legends.
                }
                -tracelabelformat {
                    Choose `short`, `plot` or `full` for new traces and existing following graphs.
                }
                -tracklegendmode {
                    Choose `global`, `perTrack` or `both` for track graph legends.
                }
                -plotgrid {
                    Use `default`, `on` or `off` for graph grid visibility.
                }
                -followtrace {
                    Select and focus a docked destination after adding a trace.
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
    variable FollowTrace
    variable GraphSettings
    variable GraphPreferences
    variable GraphMenu
    property showplottitles -get {
        return [dict get $GraphPreferences title]
    } -set {
        my SetGraphPreference title $value
    }
    property showplotlegend -get {
        return [dict get $GraphPreferences legend]
    } -set {
        my SetGraphPreference legend $value
    }
    property tracelabelformat -get {
        return [dict get $GraphPreferences labels]
    } -set {
        my SetGraphPreference labels $value
    }
    property tracklegendmode -get {
        return [dict get $GraphPreferences mode]
    } -set {
        my SetGraphPreference mode $value
    }
    property plotgrid -get {
        return [dict get $GraphPreferences grid]
    } -set {
        my SetGraphPreference grid $value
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
    variable Subwidgets
    variable PlotWindowCount
    initialize {
        variable ElementActions
        const ElementActions {
            {Properties... EditElement 1 {graph barchart stripchart polar trackgraph}}
            {{Change X vector...} ChangeElementsX 1 {graph barchart stripchart}}
            {{Change axis...} ChangeElementsAxis 1 {graph barchart stripchart trackgraph}}
            {separator}
            {{Move to plot...} MoveElementsToPlot 1+ {graph barchart stripchart polar trackgraph}}
            {{Move to track...} MoveElementsToTrack 2+ trackgraph}
            {Export... ExportElements 1+ {graph barchart stripchart polar trackgraph}}
            {separator}
            {Hide HideElements 1+ {graph barchart stripchart polar trackgraph}}
            {Remove RemoveElements 1+ {graph barchart stripchart polar trackgraph}}
            {{Clear selection} ClearSelection 1+ {graph barchart stripchart polar trackgraph}}
        }
    }
    constructor {frameName args} {
        # Construct the nested layout and create the first ordinary plot using the supplied preferences.
        #  frameName - New panel widget pathname.
        #  args - Panel property/value pairs.
        if {[llength $args] % 2} {
            return -code error {Expected option/value pairs}
        }
        namespace import ::rbc::graphtoolbar::graphtoolbar
        namespace path [linsert [namespace path] 0 ::spicetracesurfer::gui]
        set Subwidgets(frame) [ttk::frame $frameName]
        set FollowTrace 1
        set GraphSettings {}
        set GraphPreferences [dict create title 0 legend 1 mode global grid default labels full]
        set Subwidgets(layoutManager)\
                [::splitlayout::splitlayout $frameName.topLayout -draghandles true\
                         -lockbuttonmode outer -protectlastpane true\
                         -panerename true -resizeinterval 8 -tabmanagement independent\
                         -menupostcommand ::ttkmenu::popup\
                         -leafopts {-border true -borderwidth 1 -focusoutline true -focuswidth 1 -focusonclick true}\
                         -headeropts {-titlealign left -borderwidth 1 -relief flat}]
        if {[llength $args]} {
            my configure {*}$args
        }
        bind $Subwidgets(layoutManager) <<SplitlayoutChanged>> +[namespace code {my GraphPaneChanged %d}]
        $Subwidgets(layoutManager) configure -tabaddcommand [namespace code {my AddTabButton}]
        $Subwidgets(layoutManager) configure -tabrenamevalcommand [namespace code {my ValidateTabTitle}]
        $Subwidgets(layoutManager) configure -panerenamevalcommand [namespace code {my ValidatePaneTitle}]
        $Subwidgets(layoutManager) addtab [NameGenerator nextName [my GetTabsTitles] {Tab }]
        my InitializeFonts
        my AddGraph graph {} [$Subwidgets(layoutManager) root]\
                [$Subwidgets(layoutManager) frame [$Subwidgets(layoutManager) root]]
        set PlotWindowCount 0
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
    method ValidateTabTitle {layout id oldTitle newTitle} {
        # Check a proposed tab title against all current tab labels.
        #  layout - Splitlayout manager supplied by the callback.
        #  id - Identifier of the item being renamed.
        #  oldTitle - Previous display title.
        #  newTitle - Proposed display title.
        #
        # Returns: True for a nonblank title absent from the current list.
        if {([string trim $newTitle] ne {}) && ($newTitle ni [my GetTabsTitles])} {
            return true
        } else {
            return false
        }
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
    method ValidatePaneTitle {layout id oldTitle newTitle} {
        # Check a proposed title against docked, floating and hidden pane titles.
        #  layout - Splitlayout manager supplied by the callback.
        #  id - Identifier of the item being renamed.
        #  oldTitle - Previous display title.
        #  newTitle - Proposed display title.
        #
        # Returns: True for a nonblank title absent from the current list.
        if {([string trim $newTitle] ne {}) && ($newTitle ni [my GetPanesTitles])} {
            return true
        } else {
            return false
        }
    }
    method AddTabButton {args} {
        # Create and select a uniquely named tab containing an ordinary graph.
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
        # Returns: Menu records for ordinary, track and polar graphs.
        return [list [dict create label {Ordinary graph} command [namespace code [list my AddGraph graph]]]\
                        [dict create label {Track graph} command [namespace code [list my AddGraph trackgraph]]]\
                        [dict create label {Polar graph} command [namespace code [list my AddGraph polar]]]]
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
    method inheritPreferences {args} {
        # Query or change preference inheritance for a managed graphtoolbar.
        #  args - Managed graphtoolbar pathname followed by an optional boolean.
        #
        # Enabling immediately applies all current graph defaults. Disabling preserves the current appearance.
        # Fonts and theme updates remain independent.
        #
        # Returns: The resulting boolean inheritance flag.
        argparse -pfirst {
            {graphtoolbar -help {Managed graphtoolbar pathname}}
            {value -optional -type boolean -help {Follow global graph preferences}}
        }
        if {![dict exists $GraphSettings $graphtoolbar]} {
            return -code error "Unknown graph '$graphtoolbar'"
        }
        if {[info exists value]} {
            if {$value} {
                my ApplyGraphPreferences $graphtoolbar
            }
            dict set GraphSettings $graphtoolbar inheritPreferences [expr {!!$value}]
        }
        return [dict get $GraphSettings $graphtoolbar inheritPreferences]
    }
    method SetGraphPreference {key value} {
        # Validate and store a panel default and propagate changes to following graphs only.
        #  key - Graph setting, one of `title`, `legend`, `mode`, `grid` or `labels`.
        #  value - Proposed panel default.
        if {$key eq {grid}} {
            if {$value ni {default on off}} {
                return -code error {Expected default, on or off for -plotgrid}
            }
        } elseif {$key eq {labels}} {
            if {$value ni {short plot full}} {
                return -code error {Expected short, plot or full for -tracelabelformat}
            }
        } elseif {$key eq {mode}} {
            if {$value ni {global perTrack both}} {
                return -code error {Expected global, perTrack or both for -tracklegendmode}
            }
        } else {
            if {![string is boolean -strict $value]} {
                return -code error "Expected boolean for graph preference '$key'"
            }
            set value [expr {!!$value}]
        }
        if {[dict get $GraphPreferences $key] eq $value} {
            return
        }
        dict set GraphPreferences $key $value
        set following [dict keys [dict filter $GraphSettings script {path settings} {
            dict get $settings inheritPreferences
        }]]
        if {$key eq {labels}} {
            my UpdateTraceLabels $following $value
            return
        }
        foreach graphtoolbar $following {
            my ApplyGraphOption $graphtoolbar $key $value
        }
    }
    method ApplyGraphPreferences {graphtoolbar} {
        # Copy all panel defaults to one graph without changing its inheritance flag.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        my ApplyGraphOption $graphtoolbar labels [dict get $GraphPreferences labels]
        my ApplyGraphOption $graphtoolbar title [dict get $GraphPreferences title]
        my ApplyGraphOption $graphtoolbar grid [dict get $GraphPreferences grid]
        my SetLegends $graphtoolbar [dict get $GraphPreferences legend] [dict get $GraphPreferences mode]
    }
    method SetLegends {graphtoolbar visible mode} {
        # Set legend visibility and remember the placement for track graphs.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        #  visible - Master legend visibility flag.
        #  mode - Legend placement, one of `global`, `perTrack` or `both`.
        #
        # A hidden legend retains its mode so adding a track or restoring visibility uses the same placement.
        set graph [$graphtoolbar subwidget graph]
        if {[$graphtoolbar configure -type] eq {trackgraph}} {
            $graph legend configure -hide [expr {!$visible || $mode eq {perTrack}}]
            foreach track [$graph track order] {
                $graph track legend $track configure -hide [expr {!$visible || $mode eq {global}}]
            }
            dict set GraphSettings $graphtoolbar mode $mode
            dict set GraphSettings $graphtoolbar legend $visible
        } else {
            $graph legend configure -hide [expr {!$visible}]
        }
    }
    method ApplyGraphOption {graphtoolbar key value} {
        # Apply one title, label, legend, placement or grid setting to a graph.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        #  key - Graph setting, one of `title`, `legend`, `mode`, `grid` or `labels`.
        #  value - Validated option value.
        #
        # The default grid value restores the visibility captured at registration. Grid changes use RBC's graph
        # grid and preserve explicit track overrides.
        set graph [$graphtoolbar subwidget graph]
        switch -- $key {
            title {
                set title {}
                if {$value} {
                    set manager $Subwidgets(layoutManager)
                    set id [$manager locate $graphtoolbar -state {docked floating hidden}]
                    set title [$manager header $id -title]
                }
                $graph configure -title $title
            }
            labels {
                my UpdateTraceLabels [list $graphtoolbar] $value
            }
            legend {
                my SetLegends $graphtoolbar $value [dict getdef $GraphSettings $graphtoolbar mode global]
            }
            mode {
                if {[$graphtoolbar configure -type] eq {trackgraph}} {
                    my SetLegends $graphtoolbar [dict get $GraphSettings $graphtoolbar legend] $value
                }
            }
            grid {
                if {$value eq {default}} {
                    set value [dict get $GraphSettings $graphtoolbar defaultGrid]
                }
                $graph grid configure -hide [expr {!$value}]
            }
        }
    }
    method GraphPaneChanged {change} {
        # Synchronise a renamed pane's title with its following graphs when titles are enabled.
        #  change - Splitlayout change event dictionary.
        if {([dict get $change operation] ne {panetitle}) || ![dict get $GraphPreferences title]} {
            return
        }
        foreach graphtoolbar [winfo children [dict get $change frame]] {
            if {[dict getdef $GraphSettings $graphtoolbar inheritPreferences 0]} {
                $graphtoolbar graph configure -title [dict get $change title]
            }
        }
    }
    method RegisterGraph {graphtoolbar} {
        # Capture the initial grid state, apply defaults and install the preferences menu and destruction binding.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        set grid [expr {![$graphtoolbar graph grid cget -hide]}]
        dict set GraphSettings $graphtoolbar [dict create inheritPreferences 1 defaultGrid $grid]
        bind $graphtoolbar <Destroy> +[namespace code {dict unset GraphSettings %W}]
        my ApplyGraphPreferences $graphtoolbar
        set menu [$graphtoolbar addContextMenu {Graph preferences}\
                          -postcommand [namespace code [list my PostGraphPreferences $graphtoolbar]]]
        $menu add checkbutton -label {Follow global preferences} -variable [my varname GraphMenu](inherit)\
                -command [namespace code [list my EditGraphPreference $graphtoolbar inherit]]
        $menu add command -label {Reset to global preferences}\
                -command [namespace code [list my ApplyGraphPreferences $graphtoolbar]]
        $menu add separator
        foreach {key label} {title {Show pane title} legend {Show legend} grid {Show grid}} {
            $menu add checkbutton -label $label -variable [my varname GraphMenu]($key)\
                    -command [namespace code [list my EditGraphPreference $graphtoolbar $key]]
        }
        menu $menu.labels -tearoff 0
        $menu add cascade -label {Trace label format} -menu $menu.labels
        foreach format {short plot full} {
            $menu.labels add radiobutton -label [string totitle $format] -value $format\
                    -variable [my varname GraphMenu](labels)\
                    -command [namespace code [list my EditGraphPreference $graphtoolbar labels]]
        }
        if {[$graphtoolbar configure -type] eq {trackgraph}} {
            menu $menu.mode -tearoff 0
            $menu add cascade -label {Track legends} -menu $menu.mode
            foreach {mode label} {global Global perTrack {Per track} both Both} {
                $menu.mode add radiobutton -label $label -value $mode -variable [my varname GraphMenu](mode)\
                        -command [namespace code [list my EditGraphPreference $graphtoolbar mode]]
            }
        }
    }
    method PostGraphPreferences {graphtoolbar} {
        # Refresh the menu variables from the selected graph before posting.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        #
        # Track graphs store the master visibility and placement separately because the shared legend may be
        # hidden in per-track mode.
        set GraphMenu(inherit) [dict get $GraphSettings $graphtoolbar inheritPreferences]
        set GraphMenu(labels) [dict get $GraphSettings $graphtoolbar labels]
        set GraphMenu(title) [expr {[$graphtoolbar graph cget -title] ne {}}]
        if {[$graphtoolbar configure -type] eq {trackgraph}} {
            set GraphMenu(mode) [dict get $GraphSettings $graphtoolbar mode]
            set GraphMenu(legend) [dict get $GraphSettings $graphtoolbar legend]
        } else {
            set GraphMenu(legend) [expr {![$graphtoolbar graph legend cget -hide]}]
        }
        set GraphMenu(grid) [expr {![$graphtoolbar graph grid cget -hide]}]
    }
    method EditGraphPreference {graphtoolbar key} {
        # Handle a menu edit, disabling inheritance after a successful local change.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        #  key - Menu setting, one of `inherit`, `title`, `legend`, `mode`, `grid` or `labels`.
        #
        # The inheritance checkbutton itself delegates to the public inheritance method.
        if {$key eq {inherit}} {
            my inheritPreferences $graphtoolbar $GraphMenu(inherit)
        } else {
            my ApplyGraphOption $graphtoolbar $key $GraphMenu($key)
            my inheritPreferences $graphtoolbar false
        }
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
    method SetLineStyles {graph} {
        # Refresh automatic pens for the current theme and leave other named pens untouched.
        #  graph - RBC graph widget pathname.
        foreach pen [$graph pen names auto*] {
            set style [my AutoPenStyle $pen]
            if {$style ne {}} {
                $graph pen configure $pen {*}$style
            }
        }
    }
    method SetTheme {graphtoolbar} {
        # Refresh graph colours and then restyle automatic pens.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        my SetGraphTheme $graphtoolbar
        my SetLineStyles [$graphtoolbar subwidget graph]
    }
    method SetGraphTheme {graphtoolbar} {
        # Apply theme colours to the graph, axes, grid, legends and interactive markers.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        set graph [$graphtoolbar subwidget graph]
        set theme [ttk::style theme use]
        switch $theme {
            arc {
                set fg #414b59
                set grid #dce2eb
                set accent #285fa6
                set cross #54677f
                set box {-fill #edf5ff -outline #608bc1}
                set text {-foreground #18385e}
                set active #181c24
                set legendActiveBg #e2edfc
                set legendActiveFg #18385e
            }
            equilux {
                set fg #dddddd
                set grid #505050
                set accent #91caff
                set cross #bdcbd9
                set box {-fill #25394c -outline #83b5df}
                set text {-foreground #ecf5ff}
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
        $graph pen configure activeLine -symbol {} -color $active -linewidth 3
        $Subwidgets(layoutManager) configure -leafopts [list -background $plot]
        # graph appearance
        $graph configure -background $bg -foreground $fg -plotbackground $plot -highlightbackground $bg\
                -highlightcolor $accent -plotrelief flat -markersaboveactive true
        # track separators
        if {[$graphtoolbar configure -type] eq {trackgraph}} {
            $graph configure -trackseparatorcolor $cross
        }
        # axes
        set axes [$graph axis names]
        if {[llength $axes]} {
            $graph axis configure {*}$axes -color $fg -titlecolor $fg -limitscolor $fg
        }
        # grid
        $graph grid configure -color $grid
        # legend
        $graph legend configure -background $plot -foreground $fg  -activebackground $legendActiveBg \
                -activeforeground $legendActiveFg -activerelief flat
        if {[$graphtoolbar configure -type] eq {trackgraph}} {
            foreach track [$graph track order] {
                my StyleTrackLegend $graph $track
            }
        }
        # interactive markers
        set title [list -foreground $accent -shadow {}]
        set line [list -outline $accent]
        $graphtoolbar configure -zoomtitleopts $title -zoomboxopts $line -zoommarkopts $text -zoommarkboxopts $box\
                -pointeropts $line -crosshairsmarkopts $text -crosshairsmarkboxopts $box -crosshairsbarlineopts $line\
                -crosshairsopts [list -color $cross] 
        # update an existing zoom title
        if {[$graph marker exists gtbZoomTitle]} {
            $graph marker configure gtbZoomTitle {*}$title
        }
    }
    method StyleTrackLegend {graph track} {
        # Copy shared legend colours and active relief to a track without changing visibility.
        #  graph - RBC graph widget pathname.
        #  track - Track name within the graph.
        set options {}
        foreach option {-background -foreground -activebackground -activeforeground -activerelief} {
            lappend options $option [$graph legend cget $option]
        }
        $graph track legend $track configure {*}$options
    }
    method AddGraph {type layout leaf frame} {
        # Populate a pane with an RBC graphtoolbar and install the appropriate menus and bindings.
        #  type - RBC graph type requested for this pane.
        #  layout - Splitlayout manager supplied by the callback.
        #  leaf - New leaf identifier.
        #  frame - Content frame pathname.
        $Subwidgets(layoutManager) header $leaf -title [NameGenerator nextName [my GetPanesTitles] {Plot }]
        set graphtoolbar [graphtoolbar $frame.plotWin[incr PlotWindowCount] -type $type -controlmode context\
                                  -interactive -menupostcommand ::ttkmenu::popup]
        if {$type eq {trackgraph}} {
            my AddTrack $graphtoolbar
            set tracks [$graphtoolbar addContextMenu Tracks]
            menu $tracks.add -tearoff 0
            $graphtoolbar configure -menupostcommand [namespace code [list my PostTrackMenu $graphtoolbar $tracks]]
        }
        my CreateElementMenu $graphtoolbar
        my SetTheme $graphtoolbar
        my RegisterGraph $graphtoolbar
        bind $graphtoolbar <<ThemeChanged>> +[namespace code {my SetTheme %W}]
        # Handle selection before the graphtoolbar starts a rectangle zoom on Button-1.
        set graph [$graphtoolbar subwidget graph]
        set tag [namespace current]::traceSelect
        bind $tag <Control-ButtonPress-1> [namespace code {
            my IdentifyElement %x %y %W
            break
        }]
        bindtags $graph [linsert [bindtags $graph] 0 traceDropTarget $tag]
        pack $graphtoolbar -fill both -expand yes
    }
    method TrackAt {graph X Y} {
        # Identify the track under a screen position, accounting for inverted axes.
        #  graph - RBC graph widget pathname.
        #  X - Horizontal screen coordinate.
        #  Y - Vertical screen coordinate.
        #
        # Returns: The track name or an empty string outside a track.
        set x [expr {$X - [winfo rootx $graph]}]
        set y [expr {$Y - [winfo rooty $graph]}]
        if {![$graph inside $x $y]} {
            return
        }
        return [$graph track identify [expr {[$graph cget -invertxy] ? $x : $y}]]
    }
    method dropTarget {graph X Y} {
        # Resolve a graph destination for trace insertion.
        #  graph - RBC graph widget pathname.
        #  X - Horizontal screen coordinate.
        #  Y - Vertical screen coordinate.
        #
        # Returns: A list containing the graph and optional track, or an empty list for track margins or gaps.
        if {[[winfo parent $graph] configure -type] ne {trackgraph}} {
            return [list $graph]
        }
        set track [my TrackAt $graph $X $Y]
        if {$track eq {}} {
            return
        }
        return [list $graph $track]
    }
    method PostTrackMenu {graphtoolbar tracks menu X Y args} {
        # Resolve the clicked track before posting and rebuild the insertion and removal choices.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        #  tracks - Tracks submenu pathname.
        #  menu - Parent menu pathname.
        #  X - Horizontal screen coordinate.
        #  Y - Vertical screen coordinate.
        #  args - Remaining arguments passed to the popup command.
        set graph [$graphtoolbar subwidget graph]
        set track [my TrackAt $graph $X $Y]
        $tracks delete 0 end
        $tracks.add delete 0 end
        if {$track eq {}} {
            $tracks add command -label {No track at pointer} -state disabled
        } else {
            $tracks add command -label $track -state disabled
            foreach side {before after} {
                $tracks.add add command -label "[string totitle $side] $track"\
                        -command [namespace code [list my AddTrack $graphtoolbar $track $side]]
            }
        }
        $tracks add separator
        $tracks add cascade -label {Add track} -menu $tracks.add\
                -state [expr {$track eq {} ? {disabled} : {normal}}]
        $tracks add command -label {Remove track} -command [namespace code [list my RemoveTrack $graph $track]]\
                -state [expr {[my CanRemoveTrack $graph $track] ? {normal} : {disabled}}]
        ttkmenu::popup $menu $X $Y {*}$args
    }
    method AddTrack {graphtoolbar {anchor {}} {side after}} {
        # Create a track with a generated Y axis and optionally insert it beside another track.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        #  anchor - Existing track name or an empty string to append.
        #  side - Position relative to the anchor, either `before` or `after`.
        #
        # On failure the newly created track and axis are removed. Later additions use the graph's current legend
        # settings.
        #
        # Returns: The new track name or an empty string for a stale anchor.
        set graph [$graphtoolbar subwidget graph]
        set order [$graph track order]
        if {($anchor ne {}) && ($anchor ni $order)} {
            return
        }
        set track [NameGenerator nextName $order track]
        set axis [NameGenerator nextName [$graph axis names] yAuto]
        # Match the themed axis colors without changing existing axes or navigation settings.
        $graph axis create $axis -title {} -color [$graph axis cget x -color]\
                -titlecolor [$graph axis cget x -titlecolor] -limitscolor [$graph axis cget x -limitscolor]
        try {
            $graph track create $track -yaxes [list $axis]
            # Registration handles the first track. Later additions follow this graph's local settings.
            if {[dict exists $GraphSettings $graphtoolbar]} {
                my StyleTrackLegend $graph $track
                set settings [dict get $GraphSettings $graphtoolbar]
                $graph track legend $track configure -hide \
                        [expr {![dict get $settings legend] || [dict get $settings mode] eq {global}}]
            }
            if {$anchor ne {}} {
                set index [lsearch -exact $order $anchor]
                if {$side eq {after}} {
                    incr index
                }
                $graph track order [linsert $order $index $track]
            }
        } on error {message options} {
            if {[$graph track exists $track]} {
                $graph track delete $track
            }
            $graph axis delete $axis
            return -options $options $message
        }
        return $track
    }
    method CanRemoveTrack {graph track} {
        # Check whether the requested track can be removed safely.
        #  graph - RBC graph widget pathname.
        #  track - Track name within the graph.
        #
        # Returns: True for an existing track with no attached markers when another track would remain.
        set order [$graph track order]
        if {([llength $order] < 2) || ($track ni $order)} {
            return 0
        }
        foreach marker [$graph marker names] {
            if {[$graph marker cget $marker -track] eq $track} {
                return 0
            }
        }
        return 1
    }
    method RemoveTrack {graph track} {
        # Remove an eligible track, its plotted elements and its generated primary Y axis.
        #  graph - RBC graph widget pathname.
        #  track - Track name within the graph.
        #
        # Source vectors survive removal. A missing, protected or last track is left in place.
        if {![my CanRemoveTrack $graph $track]} {
            return
        }
        set axis [lindex [$graph track cget $track -yaxes] 0]
        set elements {}
        foreach element [$graph element names] {
            if {[$graph element cget $element -track] eq $track} {
                lappend elements $element
            }
        }
        my DeleteElements $graph $elements
        $graph track delete $track
        if {[regexp {^yAuto[1-9][0-9]*$} $axis]} {
            $graph axis delete $axis
        }
    }
    method CreateElementMenu {graphtoolbar} {
        # Build the waveform context menu and record the requirements for each action.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        classvariable ElementActions
        set menu [$graphtoolbar addContextMenu {Selected waveforms}]
        $menu add command -label {No waveforms selected} -state disabled
        set titleIndex [$menu index end]
        $menu add separator
        set requirements {}
        foreach action $ElementActions {
            lassign $action label method number graphtype
            if {$label eq {separator}} {
                $menu add separator
                continue
            }
            $menu add command -label $label -state disabled -command [namespace code [list my $method $graphtoolbar]]
            dict set requirements [$menu index end] [list $number $graphtype]
        }
        $menu configure -postcommand [namespace code [list my PostElementMenu $graphtoolbar $menu $titleIndex\
                                                              $requirements]]
        return $menu
    }
    method PostElementMenu {graphtoolbar menu titleIndex requirements} {
        # Refresh the selection label and enable actions by graph type and selection count.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        #  menu - Parent menu pathname.
        #  titleIndex - Index of the selection summary entry.
        #  requirements - Dictionary mapping menu indices to count rules and supported graph types.
        set selected [my SelectedElements $graphtoolbar]
        set currentGraphType [$graphtoolbar configure -type]
        set count [llength $selected]
        switch $count {
            0 {
                set title {No waveforms selected}
            }
            1 {
                set title [$graphtoolbar graph element cget [lindex $selected 0] -label]
            }
            default {
                set title "$count waveforms selected"
            }
        }
        $menu entryconfigure $titleIndex -label $title
        dict for {index requirement} $requirements {
            lassign $requirement number graphtype
            if {$currentGraphType in $graphtype} {
                if {[string index $number end] eq {+}} {
                    set enabled [expr {$count >= [string range $number 0 end-1]}]
                } else {
                    set enabled [expr {$count == $number}]
                }
            } else {
                set enabled 0 
            }
            $menu entryconfigure $index -state [expr {$enabled ? {normal} : {disabled}}]
        }
    }
    method EditElement {graphtoolbar} {
        # Reserve the selected waveform properties action. This callback currently does nothing.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        return
    }
    method ChangeElementsX {graphtoolbar} {
        # Reserve the action for replacing selected X vectors. This callback currently does nothing.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        return
    }
    method ChangeElementsAxis {graphtoolbar} {
        # Reserve the axis reassignment action. This callback currently does nothing.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        return
    }
    method MoveElementsToPlot {graphtoolbar} {
        # Reserve the action for moving waveforms between plots. This callback currently does nothing.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        return
    }
    method MoveElementsToTrack {graphtoolbar} {
        # Reserve the action for moving waveforms between tracks. This callback currently does nothing.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        return
    }
    method ExportElements {graphtoolbar} {
        # Reserve the selected waveform export action. This callback currently does nothing.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        return
    }
    method HideElements {graphtoolbar} {
        # Reserve the selected waveform hide action. This callback currently does nothing.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        return
    }
    method RemoveElements {graphtoolbar} {
        # Remove the selected waveforms from the graph while retaining their source data.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        my DeleteElements [$graphtoolbar subwidget graph] [my SelectedElements $graphtoolbar]
    }
    method DeleteElements {graph elements} {
        # Delete the requested elements and release automatic pens no longer referenced by surviving elements.
        #  graph - RBC graph widget pathname.
        #  elements - List of graph element names.
        if {![llength $elements]} {
            return
        }
        set pens {}
        foreach element $elements {
            set pen [$graph element cget $element -pen]
            if {[regexp {^auto[1-9][0-9]*$} $pen]} {
                dict set pens $pen 1
            }
        }
        $graph element delete {*}$elements
        foreach element [$graph element names] {
            dict unset pens [$graph element cget $element -pen]
        }
        foreach pen [dict keys $pens] {
            $graph pen delete $pen
        }
    }
    method ClearSelection {graphtoolbar} {
        # Return all active legend entries in this graph to their normal state.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        foreach element [my SelectedElements $graphtoolbar] {
            $graphtoolbar legend state $element normal
        }
    }
    method getGraphs {} {
        # Group graph records by pane state, omitting empty groups.
        #
        # Docked records are grouped by unique tab title in notebook order. Floating and hidden groups contain
        # lists in registration order. Each record contains `path`, `id`, `title` and `type`. Docked records
        # include the tab pathname in `tab`. Track graphs include `tracks` in display order.
        #
        # Returns: A dictionary keyed by the available states `docked`, `floating` and `hidden`.
        set manager $Subwidgets(layoutManager)
        set graphs {}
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
        set records {}
        foreach id $ids {
            set title [$manager header $id -title]
            foreach widget [$manager contents $id] {
                set record [dict create path $widget id $id title $title type [$widget configure -type]]
                if {[dict get $record type] eq {trackgraph}} {
                    dict set record tracks [$widget graph track order]
                }
                if {$tab ne {}} {
                    dict set record tab $tab
                }
                lappend records $record
            }
        }
        return $records
    }
    method refreshTraceLabels {} {
        # Refresh trace labels after a source or trace rename, preserving each graph's format.
        #
        # Includes hidden, floating and locally configured graphs. Labels on elements without
        # an identifiable Y trace are preserved. No graph or element is recreated.
        # Returns: The number of labels changed.
        return [my UpdateTraceLabels [dict keys $GraphSettings]]
    }
    method UpdateTraceLabels {graphtoolbars {format {}}} {
        # Apply a format or refresh the current labels using one ownership snapshot per batch.
        # graphtoolbars - Managed graphtoolbar pathnames.
        # format - Optional replacement format. Omit to retain each graph's setting.
        #
        # Returns: The number of labels changed.
        set changed 0
        foreach graphtoolbar $graphtoolbars {
            if {$format ne {}} {
                dict set GraphSettings $graphtoolbar labels $format
            }
            set style [dict get $GraphSettings $graphtoolbar labels]
            set graph [$graphtoolbar subwidget graph]
            foreach element [$graph element names] {
                if {![info exists owners]} {
                    set owners [::spicetracesurfer::Trace vectorOwners]
                }
                set vector [$graph element cget $element -ydata]
                if {![dict exists $owners $vector]} {
                    continue
                }
                set label [my TraceLabel [dict get $owners $vector] $style]
                if {[$graph element cget $element -label] ne $label} {
                    $graph element configure $element -label $label
                    incr changed
                }
            }
        }
        return $changed
    }
    method TraceLabel {trace format} {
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
        lappend parts [$trace configure -name]
        return [join $parts " \u2192 "]
    }
    method addTrace {trace target {track {}}} {
        # Plot a trace against its associated axis and optionally follow its docked destination.
        #  trace - Trace object command.
        #  target - Destination RBC graph pathname.
        #  track - Destination track name for a track graph, otherwise empty.
        #
        # With trace following enabled, a successful insertion selects the destination tab when necessary and
        # focuses its pane. Floating and hidden destinations do not change the selected tab.
        #
        # Returns: The result of element creation.
        set axis [$trace configure -axis]
        set graphtoolbar [winfo parent $target]
        set format [dict getdef $GraphSettings $graphtoolbar labels [dict get $GraphPreferences labels]]
        set element [my addElement [my TraceLabel $trace $format] $axis $trace $target $track]
        if {$FollowTrace} {
            # Resolve the live destination only after the graph accepts the trace.
            # The default lookup excludes floating and hidden panes.
            set manager $Subwidgets(layoutManager)
            set id [$manager locate $target]
            if {$id ne {}} {
                set tab [$manager tab $id]
                if {($tab ne {}) && ($tab ne [$manager selecttab])} {
                    $manager selecttab $tab
                }
                if {![$manager hasfocus $id]} {
                    focus [$manager frame $id]
                }
            }
        }
        return $element
    }
    method addElement {label xTrace yTrace target {track {}}} {
        # Create an RBC element using a new automatic pen and two trace vectors.
        #  label - Literal display label.
        #  xTrace - Trace supplying the X vector.
        #  yTrace - Trace supplying the Y vector.
        #  target - Destination RBC graph pathname.
        #  track - Optional track whose first Y axis receives the waveform.
        #
        # The first local Y axis is resolved when a track is supplied. If element creation fails, the new pen is
        # deleted and the original error is propagated.
        #
        # Returns: The result of the RBC element creation command.
        set mapping {}
        if {$track ne {}} {
            set yAxis [lindex [$target track cget $track -yaxes] 0]
            if {$yAxis eq {}} {
                return -code error "Track '$track' has no Y axis"
            }
            set mapping [list -track $track -mapy $yAxis]
        }
        set xVec [$xTrace getVector]
        set yVec [$yTrace getVector]
        set element [NameGenerator nextName [$target element names] line]
        set pen [NameGenerator nextName [$target pen names] auto]
        $target pen create $pen {*}[my AutoPenStyle $pen]
        try {
            $target element create $element -label $label -x $xVec -y $yVec -pen $pen {*}$mapping
        } on error {message options} {
            $target pen delete $pen
            return -options $options $message
        }
    }
    method SelectedElements {graphtoolbar} {
        # Read the active legend entries for this graph.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        #
        # Returns: Selected element names in graph enumeration order.
        set selected [list]
        foreach element [$graphtoolbar graph element names] {
            if {[$graphtoolbar legend state $element] eq {active}} {
                lappend selected $element
            }
        }
        return $selected
    }
    method ToggleElementSelection {graphtoolbar element} {
        # Switch one legend entry between active and normal states.
        #  graphtoolbar - Pathname of the RBC graphtoolbar containing the graph.
        #  element - Graph element name.
        if {[$graphtoolbar legend state $element] eq {active}} {
            $graphtoolbar legend state $element normal
        } else {
            $graphtoolbar legend state $element active
        }
    }
    method IdentifyElement {x y graph} {
        # Toggle the closest waveform within ten pixels or clear the selection when no waveform is nearby.
        #  x - Horizontal coordinate relative to the event widget.
        #  y - Vertical coordinate relative to the event widget.
        #  graph - RBC graph widget pathname.
        set graphtoolbar [winfo parent $graph]
        if {[$graph element closest $x $y info -halo 10 -interpolate yes]} {
            my ToggleElementSelection $graphtoolbar $info(name)
        } else {
            my ClearSelection $graphtoolbar
        }
    }
    destructor {
        # Remove the panel selection binding and dispose of the frame if it still exists.
        bind [namespace current]::traceSelect <Control-ButtonPress-1> {}
        # Construction can fail before the frame and object commands are renamed.
        if {[info exists Subwidgets(frame)] && [winfo exists $Subwidgets(frame)]} {
            bind $Subwidgets(frame) <Destroy> {}
            destroy $Subwidgets(frame)
        }
    }

}
