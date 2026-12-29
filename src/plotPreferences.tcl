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
