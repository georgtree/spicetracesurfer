namespace eval ::spicetracesurfer::gui {}

oo::abstract create ::spicetracesurfer::gui::LineStyle {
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
        set c [expr {$value / 255.0}]
        return [expr {$c <= 0.04045 ? $c / 12.92 : (($c + 0.055) / 1.055) ** 2.4}]
    }
    # Convert linear sRGB to OKLab.
    classmethod Lab {r g b} {
        set l [expr {(0.41222147*$r + 0.53633254*$g + 0.05144599*$b) ** (1.0/3)}]
        set m [expr {(0.21190350*$r + 0.68069955*$g + 0.10739696*$b) ** (1.0/3)}]
        set s [expr {(0.08830246*$r + 0.28171884*$g + 0.62997870*$b) ** (1.0/3)}]
        return [list [expr {0.21045426*$l + 0.79361779*$m - 0.00407205*$s}]\
                        [expr {1.97799850*$l - 2.42859221*$m + 0.45059371*$s}]\
                        [expr {0.02590404*$l + 0.78277177*$m - 0.80867577*$s}]]
    }

    classmethod Candidates {background} {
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
    # Start at both extremes, then bisect the gaps at each level.
    classmethod Grey {index background} {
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
    classmethod nextName {names prefix} {
        # Generates a name using the smallest available positive integer.
        #  names - List of existing names.
        #  prefix - Literal prefix for the generated name.
        #
        # Returns: First available name starting from index 1.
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
    classmethod blendColors {color1 color2 weight} {
        set rgb [lmap a [winfo rgb . $color1] b [winfo rgb . $color2] {
            expr {round(($a*(1.0-$weight)+$b*$weight)/257.0)}
        }]
        return [format "#%02x%02x%02x" {*}$rgb]
    }
}

oo::configurable create ::spicetracesurfer::gui::PreferencesWindow {
    self method unknown {w args} {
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
        if {[my Apply]} {
            my hide
        }
    }
    method WindowDestroyed {w} {
        if {$w eq $Subwidgets(window)} {
            my destroy
        }
    }
    method CreateNotebook {pages} {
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
        # Bind each control to its draft value. Only Apply or OK commits the draft.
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
        # Execute each distinct command prefix once per opening, including shared font lists.
        dict for {command widgets} $Providers {
            set values [uplevel #0 [list {*}$command]]
            foreach widget $widgets {
                $widget configure -values $values
            }
        }
    }
    method LoadDraft {preferences} {
        # An empty dictionary restores defaults locally until the user applies them.
        dict for {key field} $Fields {
            set Draft($key) [dict getdef $preferences $key [dict get $field default]]
        }
    }
    method CreateButtons {} {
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
        if {[info exists Subwidgets(window)] && [winfo exists $Subwidgets(window)]} {
            bind $Subwidgets(window) <Destroy> {}
            destroy $Subwidgets(window)
        }
    }
}

oo::configurable create ::spicetracesurfer::gui::Session {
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
        # Index the fields independently of their presentation order.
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
        # Build the partial-update parser without injecting defaults for omitted switches.
        # A trusted argparse validate expression sees $arg and is combined with the built-in checks.
        # For example: type double min 0 max 1 validate {$arg != 0.5} errormsg {Invalid ratio}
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
        # Group constructor or configure arguments by widget and preserve the first use of each action.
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
        # Return the ordered pages used by the preferences dialog.
        my variable PreferenceSpec
        return $PreferenceSpec
    }

    classmethod fontFamilies {} {
        # Resolve both font lists at display time. Keep the platform default selectable.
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
        if {[winfo exists $WidgetsPaths(topWinPath)]} {
            destroy $WidgetsPaths(topWinPath)
        }
        foreach event [bind $DragTag] {
            bind $DragTag $event {}
        }
    }
    method Close {} {
        my destroy
    }
    method SetWindowGeometry {} {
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
        # Capture the platform defaults before setFonts modifies the named fonts.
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
        # create top splitlayout manager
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
        if {![info exists WidgetsPaths(preferences)] || ![winfo exists $WidgetsPaths(preferences)]} {
            set parent [string trimright $WidgetsPaths(topWinPath) .]
            set WidgetsPaths(preferences) [PreferencesWindow $parent.preferences -spec [Session preferenceSpec]\
                    -applycommand [namespace code {my preferences}]]
        }
        $WidgetsPaths(preferences) show [my preferences]
    }
    method resetPreferences {} {
        classvariable DefaultPreferences
        set arguments [list]
        dict for {key value} $DefaultPreferences {
            lappend arguments -$key $value
        }
        return [my preferences {*}$arguments]
    }
    method PropagatePreferences {changed} {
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
        dict for {name data} $ToggleablePanes {
            set displayedName [dict get $data name]
            set frame [dict get $data frame]
            set PaneVisibility($name) [expr {[$WidgetsPaths(topLayout) state $frame] ne {hidden}}]
        }
    }
    method TogglePane {frame} {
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
        dict with data {}
        if {{trace} in $tags} {
            ttkmenu::popup [my BuildTraceMenu $item] $X $Y
        }
    }
    method BuildTraceMenu {trace} {
        # Build the graph destinations from the current layout each time the menu is requested.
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
        # Use generated widget names so tab and plot titles remain literal labels.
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
    property showheadings -get {
        return [expr {{headings} in [$Subwidgets(treeview) cget -show]}]
    } -set {
        if {![string is boolean -strict $value]} {
            return -code error {Expected boolean for -showheadings}
        }
        $Subwidgets(treeview) configure -show [expr {$value ? {tree headings} : {tree}}]
    }
    self method unknown {w args} {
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
        set tree $Subwidgets(treeview)
        set item [$tree identify item $x $y]
        if {$item eq {}} {
            return
        }
        set tags [my GetItemTags $item]
        event generate $Subwidgets(frame) <<DataPanelContext>> -data [dict create item $item tags $tags X $X Y $Y]
    }
    method GetItemTags {item} {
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
        # Returns the Tk pathname of a named subwidget.
        #  name - subwidget name as returned by [names].
        #
        # Returns: Tk pathname of the requested subwidget.
        if {[info exists Subwidgets($name)]} {
            return $Subwidgets($name)   
        } else {
            return -code error "Widget with name '$name' does not exist in a list of availible subwidgets"
        }
    }
    method treeview {args} {
        tailcall $Subwidgets(treeview) {*}$args
    }
    method getTrace {item} {
        if {[$Subwidgets(treeview) tag has trace $item]} {
            return $item
        } else {
            return
        }
    }
    destructor {
        # Construction can fail before the frame and object commands are renamed.
        if {[info exists Subwidgets(frame)] && [winfo exists $Subwidgets(frame)]} {
            bind $Subwidgets(frame) <Destroy> {}
            destroy $Subwidgets(frame)
        }
    }

}

oo::configurable create ::spicetracesurfer::gui::PlotsPanel {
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
        if {[llength $args] % 2} {
            return -code error {Expected option/value pairs}
        }
        namespace import ::rbc::graphtoolbar::graphtoolbar
        namespace path [linsert [namespace path] 0 ::spicetracesurfer::gui]
        set Subwidgets(frame) [ttk::frame $frameName]
        set FollowTrace 1
        set GraphSettings {}
        set GraphPreferences [dict create title 0 legend 1 mode global grid default]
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
        set titles [lmap page [$Subwidgets(layoutManager) tabs] {
            $Subwidgets(layoutManager) tabtitle $page
        }]
    }
    method ValidateTabTitle {layout id oldTitle newTitle} {
        if {([string trim $newTitle] ne {}) && ($newTitle ni [my GetTabsTitles])} {
            return true
        } else {
            return false
        }
    }
    method GetPanesTitles {args} {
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
        if {([string trim $newTitle] ne {}) && ($newTitle ni [my GetPanesTitles])} {
            return true
        } else {
            return false
        }
    }
    method AddTabButton {args} {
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
        return [list [dict create label {Ordinary graph} command [namespace code [list my AddGraph graph]]]\
                        [dict create label {Track graph} command [namespace code [list my AddGraph trackgraph]]]\
                        [dict create label {Polar graph} command [namespace code [list my AddGraph polar]]]]
    }
    method InitializeFonts {} {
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
        # Query or change inheritance for one graphtoolbar. Enabling applies the current preferences.
        # Disabling preserves the current graph. Theme and font updates are independent of this flag.
        argparse -pfirst {
            {toolbar -help {Managed graphtoolbar pathname}}
            {value -optional -type boolean -help {Follow global graph preferences}}
        }
        if {![dict exists $GraphSettings $toolbar]} {
            return -code error "Unknown graph '$toolbar'"
        }
        if {[info exists value]} {
            if {$value} {
                my ApplyGraphPreferences $toolbar
            }
            dict set GraphSettings $toolbar inheritPreferences [expr {!!$value}]
        }
        return [dict get $GraphSettings $toolbar inheritPreferences]
    }
    method SetGraphPreference {key value} {
        # Only propagate the changed property. New graphs receive the complete set on creation.
        if {$key eq {grid}} {
            if {$value ni {default on off}} {
                return -code error {Expected default, on or off for -plotgrid}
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
        dict for {toolbar settings} $GraphSettings {
            if {[dict get $settings inheritPreferences]} {
                my ApplyGraphOption $toolbar $key $value
            }
        }
    }
    method ApplyGraphPreferences {toolbar} {
        # Apply global values once, leaving the inheritance flag unchanged.
        my ApplyGraphOption $toolbar title [dict get $GraphPreferences title]
        my ApplyGraphOption $toolbar grid [dict get $GraphPreferences grid]
        my SetLegends $toolbar [dict get $GraphPreferences legend] [dict get $GraphPreferences mode]
    }
    method SetLegends {toolbar visible mode} {
        # Remember the placement even while all legends are hidden.
        set graph [$toolbar subwidget graph]
        if {[$toolbar configure -type] eq {trackgraph}} {
            $graph legend configure -hide [expr {!$visible || $mode eq {perTrack}}]
            foreach track [$graph track order] {
                $graph track legend $track configure -hide [expr {!$visible || $mode eq {global}}]
            }
            dict set GraphSettings $toolbar mode $mode
            dict set GraphSettings $toolbar legend $visible
        } else {
            $graph legend configure -hide [expr {!$visible}]
        }
    }
    method ApplyGraphOption {toolbar key value} {
        set graph [$toolbar subwidget graph]
        switch -- $key {
            title {
                set title {}
                if {$value} {
                    set manager $Subwidgets(layoutManager)
                    set id [$manager locate $toolbar -state {docked floating hidden}]
                    set title [$manager header $id -title]
                }
                $graph configure -title $title
            }
            legend {
                my SetLegends $toolbar $value [dict getdef $GraphSettings $toolbar mode global]
            }
            mode {
                if {[$toolbar configure -type] eq {trackgraph}} {
                    my SetLegends $toolbar [dict get $GraphSettings $toolbar legend] $value
                }
            }
            grid {
                if {$value eq {default}} {
                    set value [dict get $GraphSettings $toolbar defaultGrid]
                }
                $graph grid configure -hide [expr {!$value}]
            }
        }
    }
    method GraphPaneChanged {change} {
        # Keep inherited titles in sync with edits to the owning pane, including detached panes.
        if {([dict get $change operation] ne {panetitle}) || ![dict get $GraphPreferences title]} {
            return
        }
        foreach toolbar [winfo children [dict get $change frame]] {
            if {[dict getdef $GraphSettings $toolbar inheritPreferences 0]} {
                $toolbar graph configure -title [dict get $change title]
            }
        }
    }
    method RegisterGraph {toolbar} {
        # The toolbar pathname survives pane moves, hiding and undocking.
        set grid [expr {![$toolbar graph grid cget -hide]}]
        dict set GraphSettings $toolbar [dict create inheritPreferences 1 defaultGrid $grid]
        bind $toolbar <Destroy> +[namespace code {dict unset GraphSettings %W}]
        my ApplyGraphPreferences $toolbar
        set menu [$toolbar addContextMenu {Graph preferences}\
                          -postcommand [namespace code [list my PostGraphPreferences $toolbar]]]
        $menu add checkbutton -label {Follow global preferences} -variable [my varname GraphMenu](inherit)\
                -command [namespace code [list my EditGraphPreference $toolbar inherit]]
        $menu add command -label {Reset to global preferences}\
                -command [namespace code [list my ApplyGraphPreferences $toolbar]]
        $menu add separator
        foreach {key label} {title {Show pane title} legend {Show legend} grid {Show grid}} {
            $menu add checkbutton -label $label -variable [my varname GraphMenu]($key)\
                    -command [namespace code [list my EditGraphPreference $toolbar $key]]
        }
        if {[$toolbar configure -type] eq {trackgraph}} {
            menu $menu.mode -tearoff 0
            $menu add cascade -label {Track legends} -menu $menu.mode
            foreach {mode label} {global Global perTrack {Per track} both Both} {
                $menu.mode add radiobutton -label $label -value $mode -variable [my varname GraphMenu](mode)\
                        -command [namespace code [list my EditGraphPreference $toolbar mode]]
            }
        }
    }
    method PostGraphPreferences {toolbar} {
        # Read the live settings on posting. The menu variables are temporary checkbutton values.
        set GraphMenu(inherit) [dict get $GraphSettings $toolbar inheritPreferences]
        set GraphMenu(title) [expr {[$toolbar graph cget -title] ne {}}]
        if {[$toolbar configure -type] eq {trackgraph}} {
            set GraphMenu(mode) [dict get $GraphSettings $toolbar mode]
            set GraphMenu(legend) [dict get $GraphSettings $toolbar legend]
        } else {
            set GraphMenu(legend) [expr {![$toolbar graph legend cget -hide]}]
        }
        set GraphMenu(grid) [expr {![$toolbar graph grid cget -hide]}]
    }
    method EditGraphPreference {toolbar key} {
        if {$key eq {inherit}} {
            my inheritPreferences $toolbar $GraphMenu(inherit)
        } else {
            my ApplyGraphOption $toolbar $key $GraphMenu($key)
            my inheritPreferences $toolbar false
        }
    }
    ### Graph appearance
    method GenerateLineStyle {index} {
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
        if {![regexp {^auto([1-9][0-9]*)$} $pen -> index]} {
            return {}
        }
        return [my GenerateLineStyle [expr {$index - 1}]]
    }
    method SetLineStyles {graph} {
        foreach pen [$graph pen names auto*] {
            set style [my AutoPenStyle $pen]
            if {$style ne {}} {
                $graph pen configure $pen {*}$style
            }
        }
    }
    method SetTheme {graphtoolbar} {
        my SetGraphTheme $graphtoolbar
        my SetLineStyles [$graphtoolbar subwidget graph]
    }
    method SetGraphTheme {graphtoolbar} {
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
        # Keep local legends consistent with the themed graph legend.
        set options {}
        foreach option {-background -foreground -activebackground -activeforeground -activerelief} {
            lappend options $option [$graph legend cget $option]
        }
        $graph track legend $track configure {*}$options
    }
    method AddGraph {type layout leaf frame} {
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
        # Handle selection before the toolbar starts a rectangle zoom on Button-1.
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
        # Convert the original screen coordinates to the graph's row or inverted column.
        set x [expr {$X - [winfo rootx $graph]}]
        set y [expr {$Y - [winfo rooty $graph]}]
        if {![$graph inside $x $y]} {
            return
        }
        return [$graph track identify [expr {[$graph cget -invertxy] ? $x : $y}]]
    }
    method dropTarget {graph X Y} {
        # Return the destination arguments for addTrace. Gaps and margins reject track drops.
        if {[[winfo parent $graph] configure -type] ne {trackgraph}} {
            return [list $graph]
        }
        set track [my TrackAt $graph $X $Y]
        if {$track eq {}} {
            return
        }
        return [list $graph $track]
    }
    method PostTrackMenu {toolbar tracks menu X Y args} {
        # Capture the right-click before the pointer moves into the nested menus.
        set graph [$toolbar subwidget graph]
        set track [my TrackAt $graph $X $Y]
        $tracks delete 0 end
        $tracks.add delete 0 end
        if {$track eq {}} {
            $tracks add command -label {No track at pointer} -state disabled
        } else {
            $tracks add command -label $track -state disabled
            foreach side {before after} {
                $tracks.add add command -label "[string totitle $side] $track"\
                        -command [namespace code [list my AddTrack $toolbar $track $side]]
            }
        }
        $tracks add separator
        $tracks add cascade -label {Add track} -menu $tracks.add\
                -state [expr {$track eq {} ? {disabled} : {normal}}]
        $tracks add command -label {Remove track} -command [namespace code [list my RemoveTrack $graph $track]]\
                -state [expr {[my CanRemoveTrack $graph $track] ? {normal} : {disabled}}]
        ttkmenu::popup $menu $X $Y {*}$args
    }
    method AddTrack {toolbar {anchor {}} {side after}} {
        # Create the initial track or insert a new track beside the clicked one.
        set graph [$toolbar subwidget graph]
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
            if {[dict exists $GraphSettings $toolbar]} {
                my StyleTrackLegend $graph $track
                set settings [dict get $GraphSettings $toolbar]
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
        # Keep a drop target and protect annotations owned by other code.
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
        # Delete the plotted elements before releasing the track and its generated Y axis.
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
        return
    }
    method ChangeElementsX {graphtoolbar} {
        return
    }
    method ChangeElementsAxis {graphtoolbar} {
        return
    }
    method MoveElementsToPlot {graphtoolbar} {
        return
    }
    method MoveElementsToTrack {graphtoolbar} {
        return
    }
    method ExportElements {graphtoolbar} {
        return
    }
    method HideElements {graphtoolbar} {
        return
    }
    method RemoveElements {graphtoolbar} {
        my DeleteElements [$graphtoolbar subwidget graph] [my SelectedElements $graphtoolbar]
    }
    method DeleteElements {graph elements} {
        # Retain source vectors and pens still used by other elements.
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
        foreach element [my SelectedElements $graphtoolbar] {
            $graphtoolbar legend state $element normal
        }
    }
    method getGraphs {} {
        # Group graph records by pane state, omitting empty groups.
        # Docked records are grouped by unique tab title in notebook order. Floating and hidden
        # records are lists in registration order. Each record contains path, id, title and type.
        # Docked records also retain the tab pathname independently of its displayed title.
        # Track graphs include a tracks list in display order.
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
        # Collect the toolbars in pane order. Only docked graphs carry a tab pathname.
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
    method addTrace {trace target {track {}}} {
        # For a track graph, pass the destination track name as the third argument.
        set axis [$trace configure -axis]
        set element [my addElement [$trace configure -name] $axis $trace $target $track]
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
        # Resolve the first local Y axis at insertion time, including for reordered tracks.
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
        set selected [list]
        foreach element [$graphtoolbar graph element names] {
            if {[$graphtoolbar legend state $element] eq {active}} {
                lappend selected $element
            }
        }
        return $selected
    }
    method ToggleElementSelection {graphtoolbar element} {
        if {[$graphtoolbar legend state $element] eq {active}} {
            $graphtoolbar legend state $element normal
        } else {
            $graphtoolbar legend state $element active
        }
    }
    method IdentifyElement {x y graph} {
        set graphtoolbar [winfo parent $graph]
        if {[$graph element closest $x $y info -halo 10 -interpolate yes]} {
            my ToggleElementSelection $graphtoolbar $info(name)
        } else {
            my ClearSelection $graphtoolbar
        }
    }
    destructor {
        bind [namespace current]::traceSelect <Control-ButtonPress-1> {}
        # Construction can fail before the frame and object commands are renamed.
        if {[info exists Subwidgets(frame)] && [winfo exists $Subwidgets(frame)]} {
            bind $Subwidgets(frame) <Destroy> {}
            destroy $Subwidgets(frame)
        }
    }

}
