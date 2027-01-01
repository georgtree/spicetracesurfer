namespace eval ::spicetracesurfer::gui {}

source [file join [file dirname [info script]] guiIcons.tcl]
source [file join [file dirname [info script]] settingsStore.tcl]
source [file join [file dirname [info script]] guiCommands.tcl]
source [file join [file dirname [info script]] scriptEditor.tcl]

proc ::spicetracesurfer::gui::GridScrollbar {bar {right 2} {left 0}} {
    # Reserve outer columns for the same scrollbar so the viewport never needs to be unmapped.
    #  bar - Gridded vertical scrollbar or its fixed heading corner.
    #  right - Column after the content.
    #  left - Column before the content.
    set command [list ::spicetracesurfer::gui::PositionScrollbar $bar $right $left]
    bind $bar <<ThemeChanged>> +$command
    {*}$command
}

proc ::spicetracesurfer::gui::PositionScrollbar {bar right left} {
    # A hidden control stays hidden until its owner maps it.
    if {[winfo manager $bar] eq {grid}} {
        grid configure $bar -column [expr {[ttk::style theme use] in {plan9 plan9-dark} ? $left : $right}]
    }
}

proc ::spicetracesurfer::gui::ScrollbarSide {} {
    # Side for packed vertical scrollbars.
    return [expr {[ttk::style theme use] in {plan9 plan9-dark} ? {left} : {right}}]
}

proc ::spicetracesurfer::gui::MenuName {name {id {}} {prefix {}}} {
    # Construct literal fragments before concatenation, even for names containing parentheses.
    #  name - Display name, empty for an unnamed waveform.
    #  id - Optional stable identifier.
    #  prefix - Ordinary text preceding the name, including spacing.
    set parts {}
    if {$prefix ne {}} {
        lappend parts [list $prefix]
    }
    if {$name ne {}} {
        lappend parts [list $name -weight bold]
    }
    if {$id ne {}} {
        set suffix "($id)"
        if {$name ne {}} {
            set suffix " $suffix"
        }
        lappend parts [list $suffix -foreground secondary]
    }
    return $parts
}

proc ::spicetracesurfer::gui::MenuText {parts} {
    # Return the exact Tk label used for lookup and invocation.
    #  parts - List of ttkmenu label fragments.
    return [join [lmap part $parts {lindex $part 0}] {}]
}

proc ::spicetracesurfer::gui::ClearMenu {menu} {
    # Discard presentation metadata when repopulating a persistent menu.
    #  menu - Tk menu path.
    variable MenuStyles
    if {[info exists MenuStyles($menu)]} {
        set MenuStyles($menu) {}
    }
    $menu delete 0 end
}

proc ::spicetracesurfer::gui::StyledEntry {menu type parts args} {
    # Add an entry or update a fixed row, keeping the original Tk command and model.
    #  menu - Tk menu path.
    #  type - Entry type to add or existing numeric index to update.
    #  parts - List of literal ttkmenu fragments.
    #  args - Remaining Tk entry options.
    variable MenuStyles
    set label [MenuText $parts]
    if {[string is integer -strict $type]} {
        set index $type
        $menu entryconfigure $index -label $label {*}$args
    } else {
        $menu add $type -label $label {*}$args
        set index [$menu index end]
    }
    if {![info exists MenuStyles($menu)]} {
        # Unmapped Windows menu models need an event target for destruction.
        winfo id $menu
        bind $menu <Destroy> +[list ::spicetracesurfer::gui::ForgetMenu %W]
        set MenuStyles($menu) {}
    }
    dict set MenuStyles($menu) $index $parts
}

proc ::spicetracesurfer::gui::ForgetMenu {menu} {
    # Release entries when a submenu is destroyed or its pathname reused.
    #  menu - Destroyed model.
    variable MenuStyles
    unset -nocomplain MenuStyles($menu)
}

proc ::spicetracesurfer::gui::MenuLabelStyle {menu index label} {
    # Return styles only for the exact row that registered them.
    #  menu - Current menu model, including lazy cascades.
    #  index - Original Tk entry index.
    #  label - Literal label from Tk.
    variable MenuStyles
    if {[info exists MenuStyles($menu)]} {
        set parts [dict getdef $MenuStyles($menu) $index {}]
        if {[MenuText $parts] eq $label} {
            return $parts
        }
    }
    return {}
}

proc ::spicetracesurfer::gui::PresentTarget {target menu X Y args} {
    # Retain only the logical address during the synchronous post notification.
    # A new posting can replace another popup before the presenter returns.
    variable Posting
    set Posting($menu) $target
    try {
        return [PresentMenu $menu $X $Y {*}$args]
    } finally {
        unset -nocomplain Posting($menu)
    }
}

proc ::spicetracesurfer::gui::PresentMenu {menu X Y args} {
    # Present an application menu without blocking the calling script on Windows.
    #  menu - Tk menu model.
    #  X - Root X coordinate.
    #  Y - Root Y coordinate.
    #  args - Presenter options including the owner's dismissal callback.
    return [::ttkmenu::popup $menu $X $Y -labelcommand ::spicetracesurfer::gui::MenuLabelStyle\
            {*}$args -wait false]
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
        set colors(plan9) {#000000 #0000aa #aa0000 #006600 #880088 #008888 #995500 #444488}
        set colors(plan9-dark) {#ffffde #88bbff #ff8888 #99dd88 #ee99dd #66dddd #ffbb66 #bbbbff}
        set colors(cursor,plan9-dark) {#ffaacc #88eeee #ccaaee #eedd88}
        set colors(cursor,plan9) {#883355 #005566 #553388 #885500}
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
        #  background - Palette background, `light`, `dark`, `plan9` or `plan9-dark`.
        #
        # Returns: Flat groups of three OKLab coordinates and a Tk colour.
        set grid [list]
        for {set i 0} {$i < 256} {incr i 24} {
            lappend grid $i [my Linear $i]
        }
        set points [list]
        set dark [expr {$background in {dark plan9-dark}}]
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
        #  background - Light, dark or Plan 9 palette.
        return [my Color $index $background cursor]
    }
    classmethod Color {index background {palette line}} {
        # Extend the palette lazily by maximising distance from earlier colours.
        #  index - Zero-based style index.
        #  background - Palette background, `light`, `dark`, `plan9` or `plan9-dark`.
        #  palette - Independent line or cursor seed and distance cache.
        #
        # Returns: A Tk colour from the repeating 256-entry palette.
        my variable colors points nearest
        set key [expr {$palette eq {cursor} ? "cursor,$background" : $background}]
        set index [expr {$index % 256}]
        if {$index < [llength $colors($key)]} {
            return [lindex $colors($key) $index]
        }
        # The first extension processes all seeds. Later calls resume with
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
        #  background - Palette background, `light`, `dark`, `plan9` or `plan9-dark`.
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
        if {$background in {dark plan9-dark}} {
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
        # `-color`. Choose `light`, `dark`, `plan9` or `plan9-dark` for `-background`. The defaults are colour
        # mode, a light background and a line width of two. Symbols are disabled by default.
        #
        # Returns: A dictionary of pen options suitable for argument expansion.
        my variable patterns symbols
        argparse -exact -pfirst {
            {index -validate {[string is entier -strict $arg] && $arg >= 0}\
                     -errormsg {index must be a non-negative integer}}
            {-mode= -enum {color greyscale grayscale dash} -default color}
            {-background= -enum {light dark plan9 plan9-dark} -default light}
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
                    set color [expr {$background in {dark plan9-dark} ? {white} : {black}}]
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
