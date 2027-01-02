### Plots panel
oo::configurable create ::spicetracesurfer::gui::PlotsPanel {
    mixin ::spicetracesurfer::gui::PlotPreferences
    classmethod _ruffClassHook {} {
        # Supply the class overview and property descriptions to Ruff.
        #
        # Returns: Class documentation dictionary.
        return [::spicetracesurfer::gui::PlotPreferences describeWidget {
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
                    Resize panes and Cartesian tracks continuously when true, or on release when false.
                }
                -tooltips {
                    Enable the nested layout tooltips.
                }
                -showstructure {
                    Forward structure display to the nested layout.
                }
            }
        }]
    }
    variable PendingPlots FollowTrace KeepFocusCommand ActionCommand GraphPreferences Subwidgets TitleError PlotWindowCount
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
        foreach w [my plotWindows] {
            my ApplyTrackResizeMode $w
        }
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
    constructor {frameName args} {
        # Construct a nested layout with a default plot or a saved set of plot windows.
        #  frameName - New panel widget pathname.
        #  args - Panel properties, optional -layout snapshot, -keepfocuscommand and -actioncommand prefixes.
        #    The latter is passed to every plot window, including the initial graph.
        #
        # The prefix receives no arguments. Return true to preserve keyboard focus when following a
        # trace. The destination tab is still selected. By default the destination pane receives focus.
        if {[llength $args] % 2} {
            return -code error {Expected option/value pairs}
        }
        set KeepFocusCommand [dict getdef $args -keepfocuscommand {}]
        set ActionCommand [dict getdef $args -actioncommand {}]
        set saved [dict getdef $args -layout {}]
        set args [dict remove $args -keepfocuscommand -actioncommand -layout]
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
        my InitializeFonts
        my SetLayoutTheme
        bind [namespace current]::plotEvents <<PlotWindowTraceAdded>> [namespace code {my FollowTrace %W}]
        bind $frameName <<ThemeChanged>> +[namespace code {my SetLayoutTheme}]
        set manager $Subwidgets(layoutManager)
        if {$saved eq {}} {
            $manager addtab [NameGenerator nextName [my GetTabsTitles] {Tab }]
            my AddGraph graph {} [$manager root] [$manager frame [$manager root]]
        } else {
            my RestoreLayout $saved
        }
        $Subwidgets(layoutManager) configure -addpanechoicescommand [namespace code {my PaneChoices}]
        pack $Subwidgets(layoutManager) -side top -fill both -expand yes
        # Finish construction of the megawidget command.
        rename ::$frameName ::$frameName.fr
        rename [self] ::$frameName
        bind $frameName <Destroy> +[list [self] destroy]
    }
    method layoutSnapshot {} {
        # Associate each real pane with its plot type, leaving splitlayout vacancies empty.
        set types {}
        foreach w [my plotWindows] {
            dict set types [winfo parent $w] [$w configure -type]
        }
        return [dict create snapshot [$Subwidgets(layoutManager) snapshot] types $types]
    }
    method sessionSnapshot {ids} {
        # Attach plot contents to the layout using a single index of loaded vectors.
        #  ids - Model trace objects mapped to archive IDs.
        set vectors {}
        dict for {trace id} $ids {
            set vector [$trace getLoadedVector]
            if {$vector ne {}} {dict set vectors $vector $id}
        }
        set result [my layoutSnapshot]
        set contents {}
        foreach w [my plotWindows] {
            dict set contents [winfo parent $w] [$w plotSnapshot $vectors]
        }
        dict set result contents $contents
        return $result
    }
    method RestoreLayout {saved} {
        # Rebuild plot shells in the returned frames, including non-visible panes.
        #  saved - Nested splitlayout snapshot and plot types keyed by old frame.
        set snapshot [dict get $saved snapshot]
        set types [dict get $saved types]
        set PendingPlots {}
        if {[dict exists $saved contents] && [lsort [dict keys [dict get $saved contents]]] ne [lsort [dict keys $types]]} {
            error "Invalid plot contents mapping"
        }
        set expected [dict get $snapshot panes]
        foreach id [dict get $snapshot vacancies] {
            dict unset expected [dict get $snapshot nodes $id frame]
        }
        if {[lsort [dict keys $expected]] ne [lsort [dict keys $types]]} {
            error "Invalid plot frame mapping"
        }
        set manager $Subwidgets(layoutManager)
        set frames [$manager restore $snapshot]
        set tabs [my GetTabsTitles]
        if {![llength $tabs] || [llength [lsort -unique $tabs]] != [llength $tabs]} {
            error "Invalid plot tabs"
        }
        set titles {}
        dict for {old type} $types {
            set title [dict get $expected $old header -title]
            if {$type ni {graph polar smith} || [string trim $title] eq {} || $title in $titles} {
                error "Invalid plot type or title"
            }
            lappend titles $title
            set w [my CreateGraph $type [dict get $frames $old] $title]
            if {[dict exists $saved contents]} {
                dict set PendingPlots $w [dict get $saved contents $old]
            }
        }
    }
    method restoreContents {traces {runner {}}} {
        # Populate mapped frames once, after the theme and evaluator are ready.
        #  traces - Archive IDs mapped to restored Trace objects.
        #  runner - Session-owned callback for disabled measurement scripts.
        dict for {w state} $PendingPlots {
            $w restorePlot $state $traces $runner
        }
        unset PendingPlots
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
                event generate $Subwidgets(frame) <<ValidationFailed>> -data $message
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
                -size [expr {[dict get $arguments fontSize]+1}] -weight [font actual TkHeadingFont -weight]
        font configure PlotMarkerFont -family [dict get $arguments fixedFontFamily]\
                -size [dict get $arguments fixedFontSize]
    }
    ### Graph preferences
    method SetLayoutTheme {} {
        # Match the layout background to the plot surface during live resizing.
        set theme [ttk::style theme use]
        if {$theme in {arc equilux plan9 plan9-dark}} {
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
    method ApplyTrackResizeMode {w} {
        # Resize timing is global, even for plots with local graph preferences.
        #  w - Plot window owned by this panel.
        # Older RBC builds with the same package version only support live resizing.
        if {([$w configure -type] eq {graph}) && ![catch {$w graph cget -trackopaqueresize} current]} {
            set opaque [my configure -opaqueresize]
            if {$current != $opaque} {
                $w graph configure -trackopaqueresize $opaque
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
        set w [my CreateGraph $type $frame $title]
        event generate [winfo parent $Subwidgets(layoutManager)] <<PlotsPanelGraphAdded>> -data [list $leaf $w]
        return $w
    }
    method CreateGraph {type frame title} {
        # Populate a new or restored content frame without selecting a tab or changing the header.
        #  type - Application plot type.
        #  frame - Empty destination frame.
        #  title - Logical plot name.
        set w $frame.plotWin[incr PlotWindowCount]
        PlotWindow $w -type $type -title $title {*}[my GetGraphPreferences $type]\
                -preferencescommand [namespace code [list my GetGraphPreferences $type]]\
                -actioncommand $ActionCommand -destinationscommand [namespace code {my getGraphs}]
        my ApplyTrackResizeMode $w
        # A caller can replace its own event binding without disabling panel navigation.
        set tag [namespace current]::plotEvents
        bindtags $w [linsert [bindtags $w] 0 $tag]
        pack $w -fill both -expand yes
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

### Plot window
oo::configurable create ::spicetracesurfer::gui::PlotWindow {
    mixin ::spicetracesurfer::gui::PlotPreferences ::spicetracesurfer::gui::CursorNumbers
    classmethod _ruffClassHook {} {
        # Describe the window interface and its event contracts.
        #
        # Returns: Class documentation dictionary.
        return [::spicetracesurfer::gui::PlotPreferences describeWidget {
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

                * `<<PlotWindowMeasurementsChanged>>` invalidates measurement views. Its `preview` field
                  contains a provisional reading during a drag or an empty dictionary after a committed
                  edit, cancellation or structural refresh.
                * `<<PlotWindowProperties>>` requests graph inspection by default. A `track`, `cursor`, `pair` or
                  `waveform` field identifies the requested member by name or ID. An `axis` field selects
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
        }]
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
            Selection HiddenWaveforms MoveState WaveformOverrides ManualMappings TrackScrollbar PendingHeights\
            TrackOverrides Title Initialized preferencescommand destinationscommand ActionCommand AxisSettings\
            AxisSerial CursorStyle CursorTrackScope TrackChecks PairSides CursorGrabRadius Cursors CursorDrag\
            CursorDirty CursorTimer CursorMenu PropertyMenu PickHalo DragOwners DragOrder PairDrawn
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
        set HiddenWaveforms {}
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
        set PickHalo 6
        set menu [$Graphtoolbar subwidget contextMenu]
        $menu entryconfigure {Previous view} -accelerator {Middle-click}
        set PropertyMenu [menu $menu.properties -tearoff false]
        $menu insert 0 cascade -label Properties -menu $PropertyMenu
        $menu insert 1 separator
        $Graph configure -highlightthickness 0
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
            set TrackOverrides [dict create]
            set PendingHeights [dict create]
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
            set CursorMenu [$Graphtoolbar addContextMenu Cursors]
            set tracks [$Graphtoolbar addContextMenu Tracks]
            menu $tracks.add -tearoff 0
            menu $tracks.position -tearoff 0
            $Graphtoolbar configure -menupostcommand [namespace code [list my PostTrackMenu $tracks $axes]]
        } else {
            set CursorMenu [$Graphtoolbar addContextMenu Cursors]
            $Graphtoolbar configure -menupostcommand [namespace code {my PostChartMenu}]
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
        my SetCursorFormat
        set CursorStyle {horizontalLabel left color auto colormode fixed linewidth 1 dashes auto showlabel true\
                                 showpoints true pointsize 10 showcoordinate true showcrossings true}
        dict set CursorStyle labelposition [expr {$type eq {graph} ? {top} : {topright}}]
        set CursorTrackScope all
        set PairSides {vertical top horizontal left}
        set CursorGrabRadius 5
        set CursorTimer {}
        set CursorDirty [dict create]
        set CursorDrag {}
        set DragOwners [dict create]
        set DragOrder {}
        set PairDrawn {}
        my BindCursors
        bind $Graphtoolbar <<GraphtoolbarCrosshairsChanged>> +[namespace code {my QueueCursorLabels}]
        bind $Graphtoolbar <<GraphtoolbarViewChanged>> +[namespace code {my QueueCursorLabels}]
        bind $Graph <Configure> +[namespace code {my QueueCursorLabels}]
        set Initialized 1
    }
    destructor {
        # Release the private selection binding and dispose of the frame after either destruction path.
        if {[info exists Cursors]} {
            after cancel $CursorTimer
            $Cursors destroy
        }
        foreach tag [list [namespace current]::measure [namespace current]::measureDrag] {
            foreach event [bind $tag] {
                bind $tag $event {}
            }
        }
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
    ### Measurement overlays
    method cursorStyle {preferences} {
        # Update guide styling without changing the measurement model.
        #  preferences - Validated application preferences.
        set style [dict create]
        set CursorTrackScope [dict getdef $preferences cursorTrackScope all]
        set CursorGrabRadius [dict get $preferences cursorGrabRadius]
        dict for {key preference} [::spicetracesurfer::gui::CursorManager styleMap [my configure -type]] {
            dict set style $key [dict get $preferences $preference]
        }
        dict set style horizontalLabel [dict getdef $preferences cursorHorizontalLabelPosition left]
        set changed [my SetCursorFormat [dict getdef $preferences cursorDigits 9]\
                             [dict getdef $preferences cursorFormat %.*g]]
        set sides [dict create vertical [dict getdef $preferences cursorPairLabelPosition top]\
                           horizontal [dict getdef $preferences cursorHorizontalPairLabelPosition left]]
        if {($style ne $CursorStyle) || ($sides ne $PairSides)} {
            set PairSides $sides
            set CursorStyle $style
            my refreshCursors {} true
        } elseif {$changed} {
            my QueueCursorLabels
        }
    }
    method cursorAppearance {item} {
        # Resolve inherited and automatic settings for committed values and previews.
        #  item - Cursor definition or sampled reading.
        set style [dict remove $CursorStyle horizontalLabel]
        if {[dict getdef $item orientation {}] eq {horizontal}} {
            dict set style labelposition [dict get $CursorStyle horizontalLabel]
        }
        set style [dict merge $style [dict get $item overrides]]
        if {[dict get $style colormode] eq {sequence}} {
            scan [dict get $item id] cursor%d number
            dict set style color [LineStyle cursorColor [expr {$number - 1}] [my PaletteBackground]]
        } elseif {[dict get $style color] eq {auto}} {
            dict set style color [$Graph cget -foreground]
        }
        if {[dict get $style dashes] eq {auto}} {
            dict set style dashes [expr {[dict get $item locked] ? {solid} : {dashed}}]
        }
        return $style
    }
    method BindCursors {} {
        # Intercept only cursor gestures before selection and rectangle zoom.
        set tag [namespace current]::measure
        bindtags $Graph [linsert [bindtags $Graph] 1 $tag]
        if {[my configure -type] eq {graph}} {
            bind $tag <Control-Shift-Alt-ButtonPress-1> [namespace code {
                if {[my SelectionArea %x %y]} {
                    focus $Graph
                    my AddHorizontalCursor %x %y [my CursorWave %x %y]
                    break
                }
            }]
        }
        bind $tag <Control-Shift-ButtonPress-1> [namespace code {
            if {[my SelectionArea %x %y]} {
                focus $Graph
                my AddCursor %x %y [my CursorWave %x %y]
                break
            }
        }]
        bind $tag <ButtonPress-1> [namespace code {
            if {((%s & 5) == 0) && ([my BeginCursor %x %y])} {
                break
            }
        }]
        # Install this tag only while dragging, ahead of the toolbar's motion bindings.
        set tag [namespace current]::measureDrag
        bind $tag <Enter> {break}
        bind $tag <B1-Motion> [namespace code {
            my DragCursor %x %y false
            break
        }]
        bind $tag <ButtonRelease-1> [namespace code {
            my DragCursor %x %y true
            break
        }]
        bind $tag <Escape> [namespace code {
            my CancelCursor
            break
        }]
        bind $tag <Unmap> [namespace code {my CancelCursor}]
    }
    method LiftCursorMarkers {owners} {
        # Keep frames and text in display order while moving the preview above stationary markers.
        #  owners - Cursor and pair IDs newly included in this drag.
        set names [$Graph marker names]
        if {$DragOrder eq {}} {
            set DragOrder $names
        }
        set tail [lindex $names end]
        foreach id $owners {
            dict set DragOwners $id 1
        }
        foreach name $names {
            if {![regexp {^stsMeasure_(cursor[0-9]+|pair[0-9]+)_} $name -> id] || $id ni $owners} {
                continue
            }
            $Graph marker configure $name -transient yes
            if {$name ne $tail} {
                $Graph marker after $name $tail
                set tail $name
            }
        }
    }
    method RestoreCursorOrder {} {
        # Release and Escape reconcile guides and pair boxes at idle. Restore their original slots
        # relative to surviving neighbours without moving application or toolbar markers.
        set next {}
        foreach name [lreverse $DragOrder] {
            if {![$Graph marker exists $name]} {
                continue
            }
            if {($next ne {}) && [string match stsMeasure_* $name]} {
                $Graph marker before $name $next
            }
            set next $name
        }
        set DragOrder {}
    }
    method EndCursorDrag {} {
        # Release pointer handling without undoing unrelated binding changes.
        set tag [namespace current]::measureDrag
        bindtags $Graph [lsearch -all -inline -not -exact [bindtags $Graph] $tag]
        if {[dict size $DragOwners]} {
            dict for {owner ignored} $DragOwners {
                foreach name [$Graph marker names stsMeasure_${owner}_*] {
                    $Graph marker configure $name -transient no
                }
            }
            set DragOwners [dict create]
        }
        set CursorDrag {}
        my ScheduleCursorPaint
    }
    method measurementsChanged {{preview {}}} {
        # Notify measurement views without forcing a resample of inactive plots.
        #  preview - Optional provisional cursor reading for a pointer drag.
        if {($preview ne {}) && ([llength [$Cursors pair list]])} {
            my DrawPairs [$Cursors snapshot $preview]
        }
        my Notify <<PlotWindowMeasurementsChanged>> [dict create preview $preview]
    }
    method refreshCursors {{ids {}} {reuse false}} {
        # Coalesce edits at idle. Only retire hidden, removed or remapped owners immediately.
        #  ids - Changed cursor or pair IDs, or empty for the entire plot.
        #  reuse - Keep existing markers until the new readings are ready.
        if {![info exists Cursors]} {
            return
        }
        if {($CursorDrag ne {}) && (($ids eq {}) || ([lindex $CursorDrag 0] in $ids))} {
            my EndCursorDrag
        }
        if {!$reuse} {
            if {$ids eq {}} {
                set markers [$Graph marker names stsMeasure_*]
            } else {
                # Removed pairs are already included in ids. Live pairs can still
                # reference an endpoint's old axis when it is hidden or remapped.
                set patterns [lmap id $ids {format {stsMeasure_%s_*} $id}]
                foreach pair [$Cursors pair list] {
                    set info [$Cursors pair info $pair]
                    if {([dict get $info from] in $ids) || ([dict get $info to] in $ids)} {
                        lappend patterns stsMeasure_${pair}_*
                    }
                }
                set markers [$Graph marker names {*}$patterns]
            }
            if {[llength $markers]} {
                $Graph marker delete {*}$markers
            }
        }
        if {$ids eq {}} {set ids [$Cursors ids]}
        # A pair ID schedules a layout pass without repainting either endpoint.
        foreach key $ids {
            dict set CursorDirty $key 1
        }
        my ScheduleCursorPaint
        my measurementsChanged
    }
    method RetireWaveformMarkers {removed} {
        # Drop obsolete overlays before releasing axes or reusing element names.
        #  removed - Waveform IDs deleted in this batch.
        set live {}
        foreach id [concat [$Cursors ids] [$Cursors pair list]] {
            dict set live $id 1
        }
        set hits {}
        foreach wave $removed {
            dict set hits $wave 1
            dict set hits ${wave}:frame 1
        }
        set stale {}
        foreach name [$Graph marker names stsMeasure_*] {
            if {![regexp {^stsMeasure_(cursor[0-9]+|pair[0-9]+)_(.*)$} $name -> owner part]} {
                continue
            }
            # DrawCursor names the first point, extra intersections and crossing labels separately.
            if {![dict exists $live $owner] || ([regexp {^(?:point|extra[0-9]+_|crossing[0-9]+_)(.+)$} $part -> hit]
                    && [dict exists $hits $hit])} {
                lappend stale $name
            }
        }
        if {[llength $stale]} {
            $Graph marker delete {*}$stale
        }
    }
    method WaveformsChanged {} {
        # Reconcile surviving overlays at idle and invalidate the measurement table once per batch.
        if {[info exists Cursors]} {
            my QueueCursorLabels
            my measurementsChanged
        }
    }
    method QueueCursorLabels {} {
        # Reuse guides, points and labels. Defer committed readings until any drag preview ends.
        if {![info exists Cursors]} {
            return
        }
        foreach id [$Cursors ids] {
            dict set CursorDirty $id 1
        }
        my ScheduleCursorPaint
    }
    method ScheduleCursorPaint {} {
        # Coalesce changes and leave a drag preview on screen until EndCursorDrag.
        if {($CursorDrag eq {}) && ($CursorTimer eq {}) && ([dict size $CursorDirty] || $DragOrder ne {})} {
            set CursorTimer [after idle [namespace code {my PaintCursors}]]
        }
    }
    method PaintCursors {} {
        # Draw the final readings after all vector and track edits have settled.
        set CursorTimer {}
        if {$CursorDrag ne {}} {
            return
        }
        set dirty $CursorDirty
        set CursorDirty {}
        set snapshot {}
        if {[llength [$Cursors pair list]]} {
            set snapshot [$Cursors snapshot]
        }
        foreach id [$Cursors ids] {
            if {([dict exists $dirty $id]) && ([dict get [$Cursors configure $id {}] visible])} {
                if {$snapshot eq {}} {
                    my DrawCursor [$Cursors values $id]
                } else {
                    my DrawCursor [dict get $snapshot cursors $id]
                }
            }
        }
        if {$snapshot ne {}} {
            my DrawPairs $snapshot
        } else {
            set PairDrawn [dict create]
        }
        if {$DragOrder ne {}} {
            my RestoreCursorOrder
        }
    }
    method CursorTagOptions {style options} {
        # Share the opaque label palette and fixed font with pair boxes.
        #  style - Resolved appearance of the cursor or pair origin.
        #  options - Crosshair marker settings.
        return [dict create foreground [$Graph cget -foreground] background [$Graph cget -plotbackground]\
                        border [dict get $style color] font [dict get $options -font]]
    }
    method pairLabelPosition {orientation} {
        # Return the inherited edge for a pair without inspecting its local overrides.
        #  orientation - Vertical for vertical and trajectory pairs, horizontal for Y guides.
        return [dict get $PairSides $orientation]
    }
    method DrawPairs {snapshot} {
        # Lay out compatible signed readings, stacking overlapping boxes inward from each edge.
        #  snapshot - Committed or provisional cursor and pair readings.
        set stale [dict create]
        foreach marker [$Graph marker names stsMeasure_pair*] {
            dict set stale $marker 1
        }
        set occupied {}
        set drawn [dict create]
        dict for {id pair} [dict get $snapshot pairs] {
            set a [dict get $snapshot cursors [dict get $pair from]]
            set b [dict get $snapshot cursors [dict get $pair to]]
            set side [dict get $pair labelposition]
            if {($side eq {hidden}) || (![dict get $a visible]) || (![dict get $b visible])} {
                continue
            }
            set text [my CursorPairText $pair]
            if {$text eq {}} {
                continue
            }
            set options [my CursorTagOptions [my cursorAppearance $a] [$Graphtoolbar configure -crosshairsmarkopts]]
            set font [dict get $options font]
            set lines [split $text \n]
            set width 0
            foreach line $lines {
                set width [expr {max($width, [font measure $font $line])}]
            }
            incr width 10
            set height [expr {10 + [llength $lines] * [font metrics $font -linespace]}]
            set name stsMeasure_${id}_box
            set placement [my PairPlacement $side $a $b $width $height occupied]
            if {$placement ne {}} {
                # Even an unrelated pair can shift when two boxes start or stop overlapping.
                # Keep its layout slot but avoid invalidating the stationary cache on every motion.
                set signature [list $placement $text $options]
                set previous [dict getdef $PairDrawn $id {}]
                dict set drawn $id $signature
                if {($previous eq $signature) && [dict exists $stale $name] &&
                        [dict exists $stale ${name}:frame]} {
                    dict unset stale $name
                    dict unset stale ${name}:frame
                    continue
                }
                if {[dict size $DragOwners] && ![dict exists $DragOwners $id]} {
                    my LiftCursorMarkers [list $id]
                }
                lassign $placement track mapx mapy coords anchor dx dy
                # Reversing a pair can change its axis even on the same track.
                if {($track ne {}) && ([lrange [lindex $previous 0] 0 2] ne [list $track $mapx $mapy])} {
                    foreach part [list $name ${name}:frame] {
                        if {[dict exists $stale $part]} {
                            $Graph marker configure $part -track $track -mapx $mapx -mapy $mapy
                        }
                    }
                }
                my CursorTag $name $track $mapx $mapy $coords $anchor $text $options $dx $dy
                dict unset stale $name
                dict unset stale ${name}:frame
            }
        }
        if {[dict size $stale]} {
            $Graph marker delete {*}[dict keys $stale]
        }
        set PairDrawn $drawn
    }
    method PairPlacement {side a b width height slots} {
        # Measure spacing in pixels so that logarithmic and independent axes share a visual midpoint.
        #  side - Requested plot edge.
        #  a - Origin reading.
        #  b - Destination reading.
        #  width - Box width in pixels.
        #  height - Box height in pixels.
        #  slots - Caller variable holding occupied intervals on each edge.
        upvar 1 $slots occupied
        set horizontal [expr {$side in {left right}}]
        set key [expr {$horizontal ? {y} : {x}}]
        set pixels {}
        foreach item [list $a $b] {
            set axis [dict getdef $item axis x]
            lappend pixels [$Graph axis transform $axis [dict get $item $key]]
        }
        lassign [lsort -real $pixels] first last
        set middle [expr {round(($first + $last) / 2.0)}]
        set track {}
        set mapx [dict getdef $a axis x]
        set mapy y
        if {[my configure -type] eq {graph}} {
            if {$horizontal} {
                set track [dict get $a track]
                if {$track ne [dict get $b track]} {
                    set track [$Graph track identify $middle]
                    if {$track eq {}} {
                        set track [dict get $a track]
                    }
                }
                set mapx x
            } else {
                set index [expr {$side eq {top} ? 0 : {end}}]
                set common {}
                foreach candidate [$Graph track order] {
                    if {([$Cursors covers $a $candidate]) && ([$Cursors covers $b $candidate])} {
                        lappend common $candidate
                    }
                }
                set track [lindex $common $index]
            }
            if {$track eq {}} {
                return
            }
            if {($horizontal) && ($track eq [dict get $a track])} {
                set mapy [dict get $a axis]
            } else {
                set mapy [lindex [my MarginAxes $track left] 0]
            }
            lassign [$Graph track bbox $track] left top right bottom
        } else {
            lassign [$Graph extents plotarea] left top w h
            set right [expr {$left + $w}]
            set bottom [expr {$top + $h}]
        }
        if {$horizontal} {
            lassign [list $top $bottom $height $width] low high span depth
        } else {
            lassign [list $left $right $width $height] low high span depth
        }
        if {$high <= $low} {
            return
        }
        # An off-screen guide pins the label to its corner. Opposite overflows balance out.
        if {($first < $low) && ($last > $high)} {
            set middle [expr {($low + $high) / 2}]
        } elseif {$first < $low} {
            set middle $low
        } elseif {$last > $high} {
            set middle $high
        }
        set half [expr {min(($span + 1) / 2, ($high - $low) / 2)}]
        set center [expr {round(max($low + $half, min($high - $half, $middle)))}]
        set offset 0
        set edge [list $track $side]
        foreach slot [dict getdef $occupied $edge {}] {
            lassign $slot start end inset
            if {($center + $half >= $start) && ($center - $half <= $end)} {
                set offset [expr {max($offset, $inset)}]
            }
        }
        dict lappend occupied $edge [list [expr {$center - $half}] [expr {$center + $half}] [expr {$offset + $depth}]]
        set anchor [dict get {top n bottom s left w right e} $side]
        if {$horizontal} {
            set coords [list [expr {$side eq {left} ? -Inf : Inf}] [$Graph axis invtransform $mapy $center]]
            return [list $track $mapx $mapy $coords $anchor [expr {$side eq {left} ? $offset : -$offset}] 0]
        }
        set coords [list [$Graph axis invtransform $mapx $center] [expr {$side eq {top} ? Inf : -Inf}]]
        return [list $track $mapx $mapy $coords $anchor 0 [expr {$side eq {top} ? $offset : -$offset}]]
    }
    method CursorMarker {type name track axis yaxis coords args} {
        # Reuse the native marker while its track and axis mappings remain valid.
        #  type - RBC marker type.
        #  name - Private marker ID.
        #  track - Owning track, empty for a chart.
        #  axis - Shared X axis.
        #  yaxis - Track Y axis.
        #  coords - Marker coordinates.
        #  args - Style options.
        if {[$Graph marker exists $name]} {
            $Graph marker configure $name -coords $coords {*}$args
        } else {
            set mapping {}
            if {$track ne {}} {
                set mapping [list -track $track -mapx $axis -mapy $yaxis]
            }
            # Intersections can appear and pair labels can change tracks during a preview.
            if {[dict exists $DragOwners [lindex [split $name _] 1]]} {
                lappend mapping -transient yes
            }
            $Graph marker create $type -name $name {*}$mapping -coords $coords\
                    -bindtags {} -state disabled -under no {*}$args
        }
    }
    method CursorTag {name track mapx mapy coords anchor text options {dx 0} {dy 0}} {
        # Use the same text metrics for the coloured frame and its opaque inset.
        #  name - Visible label marker ID.
        #  track - Owning track or empty for a chart.
        #  mapx - Horizontal axis.
        #  mapy - Vertical axis.
        #  coords - Label position in graph units.
        #  anchor - Label edge or corner.
        #  text - Formatted label, possibly multiline.
        #  options - Shared font, plot colours and frame colour.
        #  dx - Horizontal offset in pixels.
        #  dy - Vertical offset in pixels.
        set border [dict get $options border]
        set common [list -text $text -anchor $anchor -font [dict get $options font] -shadow {}]
        if {[dict exists $options rotate]} {lappend common -rotate [dict get $options rotate]}
        my CursorMarker text ${name}:frame $track $mapx $mapy $coords {*}$common\
                -foreground $border -background $border -padx 4 -pady 4 -xoffset $dx -yoffset $dy
        # Shrinking symmetric padding moves only the unanchored edges. Inset the anchored edges too.
        incr dx [dict get {w 1 nw 1 sw 1 n 0 s 0 e -1 ne -1 se -1} $anchor]
        incr dy [dict get {n 1 nw 1 ne 1 w 0 e 0 s -1 sw -1 se -1} $anchor]
        my CursorMarker text $name $track $mapx $mapy $coords {*}$common\
                -foreground [dict get $options foreground] -background [dict get $options background]\
                -padx 3 -pady 3 -xoffset $dx -yoffset $dy
    }
    method CursorGuide {prefix index track mapx mapy dimension value side label style} {
        # Draw one guide, with the name and numeric value at opposite ends.
        #  prefix - Cursor marker prefix.
        #  index - Track or chart arm number.
        #  track - Track name, empty on a chart.
        #  mapx - Horizontal axis.
        #  mapy - Vertical axis.
        #  dimension - Fixed coordinate, x or y.
        #  value - Coordinate in graph units.
        #  side - Configured name anchor.
        #  label - Cursor name and optional lock indicator.
        #  style - Resolved cursor settings.
        set opposite [dict get {n s s n w e e w} $side]
        set ends {n Inf s -Inf w -Inf e Inf}
        set near [dict get $ends $side]
        set far [dict get $ends $opposite]
        if {$dimension eq {x}} {
            set start [list $value $near]
            set finish [list $value $far]
            set line [list $value -Inf $value Inf]
        } else {
            set start [list $near $value]
            set finish [list $far $value]
            set line [list -Inf $value Inf $value]
        }
        set colour [dict get $style color]
        set dashes [dict get {solid {} dashed {5 3} dotted {1 3} dashdot {5 3 1 3}} [dict get $style dashes]]
        my CursorMarker line ${prefix}line$index $track $mapx $mapy $line -outline $colour\
                -linewidth [dict get $style linewidth] -dashes $dashes
        set options [dict get $style tagoptions]
        # Both ends of a horizontal arm run along the Y axis, including chart arms.
        if {$dimension eq {y}} {dict set options rotate 90}
        if {[dict get $style showlabel]} {
            my CursorTag ${prefix}tag$index $track $mapx $mapy $start $side $label $options
        }
        if {[dict get $style showcoordinate]} {
            if {$track ne {}} {
                set axis [expr {$dimension eq {x} ? $mapx : $mapy}]
                set text [my CursorAxisText $dimension $axis $value]
            } elseif {$dimension eq {y}} {
                set text [my CursorImaginary $value j {}]
            } else {
                set text [my CursorNumber $value]
            }
            my CursorTag ${prefix}coordinate$index $track $mapx $mapy $finish $opposite $text $options
        }
    }
    method CursorAxisText {dimension axis value} {
        # Format a Cartesian guide coordinate or crossing with its current public axis name.
        #  dimension - x or y, independent of the guide orientation.
        #  axis - Mapped RBC axis ID.
        #  value - Scalar coordinate on that axis.
        set orientation [expr {$dimension eq {x} ? {h} : {v}}]
        set number [my CursorNumber $value]
        return "[my axisName $axis]($orientation)=$number"
    }
    method CursorCrossingText {wave dimension axis hit options} {
        # Format a sampled intersection without repeating a closest-point search.
        #  wave - Element ID.
        #  dimension - Dependent coordinate or empty for a chart.
        #  axis - Dependent axis ID on a Cartesian plot.
        #  hit - Scalar reading with RBC trajectory metadata on charts.
        #  options - Crosshair text settings.
        if {$dimension ne {}} {
            return [my CursorAxisText $dimension $axis [dict get $hit $dimension]]
        }
        set mode [dict get [$Graphtoolbar crosshairs get] format]
        switch -- $mode {
            axis {
                set text "real(h)=[my CursorNumber [dict get $hit x]]\nimag(v)=[my CursorNumber [dict get $hit y]]"
            }
            polar -
            polardegrees {
                set angle [dict get $hit angle]
                set degrees [expr {$mode eq {polardegrees}}]
                if {([dict get $hit angleUnits] eq {degrees}) != $degrees} {
                    set angle [expr {$angle * ($degrees ? 180.0 / acos(-1.0) : acos(-1.0) / 180.0)}]
                }
                set unit [expr {$degrees ? {deg} : {rad}}]
                set text "r=[my CursorNumber [dict get $hit radius]]\nangle=[my CursorNumber $angle] $unit"
            }
            complex -
            gamma -
            impedance -
            admittance -
            normalizedimpedance -
            normalizedadmittance {
                lassign [dict get {
                    complex {complexList z}
                    gamma {gamma Gamma}
                    impedance {impedance Z Ohm}
                    admittance {admittance Y S}
                    normalizedimpedance  {normalizedImpedance z}
                    normalizedadmittance {normalizedAdmittance y}
                } $mode] key symbol unit
                if {![dict exists $hit $key]} {
                    return
                }
                set text "$symbol=[my CursorComplex [dict get $hit $key] j]"
                if {$unit ne {}} {
                    append text " $unit"
                }
            }
            default {
                # Preserve callback-owned text and formats introduced by newer versions of RBC.
                return [namespace eval [info object namespace $Graphtoolbar] [list my ClosestMarkerText $wave\
                                                                                      [dict get $hit x]\
                                                                                      [dict get $hit y] $options $hit]]
            }
        }
        set label [$Graph element cget $wave -label]
        if {$label eq {}} {
            set label $wave
        }
        if {[dict exists $hit param]} {
            append text "\nparam=[my CursorNumber [dict get $hit param]]"
        }
        return "$label\n$text"
    }
    method CursorCrossing {name wave dimension reading hit options tagOptions} {
        # Offset the label towards the interior of its track, keeping the hit itself exposed.
        #  name - Text marker ID.
        #  wave - Element ID.
        #  dimension - Dependent coordinate or empty on charts.
        #  reading - Reading carrying the axis and track mapping.
        #  hit - One crossing, including its scalar coordinates.
        #  options - Crosshair text settings.
        #  tagOptions - Shared appearance of name, coordinate and crossing labels.
        set x [dict get $hit x]
        set y [dict get $hit y]
        set track [dict getdef $reading track {}]
        set mapx [dict getdef $reading xaxis x]
        set mapy [dict getdef $reading yaxis y]
        set axis [expr {$dimension eq {x} ? $mapx : $mapy}]
        set text [my CursorCrossingText $wave $dimension $axis $hit $options]
        if {$text eq {}} {
            return false
        }
        if {$track eq {}} {
            lassign [$Graph extents plotarea] left top width height
            set right [expr {$left + $width}]
            set bottom [expr {$top + $height}]
        } else {
            lassign [$Graph track bbox $track] left top right bottom
        }
        set east [expr {[$Graph axis transform $mapx $x] > ($left + $right) / 2.0}]
        set south [expr {[$Graph axis transform $mapy $y] > ($top + $bottom) / 2.0}]
        set anchor [expr {$south ? {s} : {n}}]
        append anchor [expr {$east ? {e} : {w}}]
        my CursorTag $name $track $mapx $mapy [list $x $y] $anchor $text $tagOptions [expr {$east ? -7 : 7}]\
                [expr {$south ? -7 : 7}]
        return true
    }
    method DrawCursor {item} {
        # Draw a Cartesian guide or chart cross, labels and visible waveform intersections.
        #  item - Committed reading or temporary preview.
        set id [dict get $item id]
        set axis [dict getdef $item axis {}]
        set x [dict get $item x]
        set prefix stsMeasure_${id}_
        set style [my cursorAppearance $item]
        set options [$Graphtoolbar configure -crosshairsmarkopts]
        set tagOptions [my CursorTagOptions $style $options]
        dict set style tagoptions $tagOptions
        set label [dict get $item name]
        if {[dict get $item locked]} {
            append label { [L]}
        }
        set position [dict get $style labelposition]
        set vertical [expr {[string match bottom* $position] ? {s} : {n}}]
        set horizontal [expr {[string match *left $position] ? {w} : {e}}]
        if {[my configure -type] ne {graph}} {
            if {[dict get $item status] ne {valid}} {
                # A trajectory can become unavailable between preview and paint.
                set stale [$Graph marker names ${prefix}*]
                if {[llength $stale]} {
                    $Graph marker delete {*}$stale
                }
                return
            }
            set dimension {}
            my CursorGuide $prefix 0 {} {} {} x $x $vertical $label $style
            my CursorGuide $prefix 1 {} {} {} y [dict get $item y] $horizontal $label $style
        } elseif {[dict get $item orientation] eq {horizontal}} {
            set dimension x
            my CursorGuide $prefix 0 [dict get $item track] x $axis y [dict get $item y] $horizontal $label $style
        } else {
            set dimension y
            set index 0
            foreach track [$Graph track order] {
                if {![$Cursors covers $item $track]} {
                    continue
                }
                set yaxis [lindex [my MarginAxes $track left] 0]
                my CursorGuide $prefix $index $track $axis $yaxis x $x $vertical $label $style
                incr index
            }
        }
        set dots [dict get $style showpoints]
        set values [dict get $style showcrossings]
        # Collect obsolete label frames as well as their text. A style change
        # can turn off both kinds of hit marker in a single edit.
        set patterns [list ${prefix}point* ${prefix}extra* ${prefix}crossing*]
        if {![dict get $style showlabel]} {
            lappend patterns ${prefix}tag*
        }
        if {![dict get $style showcoordinate]} {
            lappend patterns ${prefix}coordinate*
        }
        set stale [dict create]
        foreach marker [$Graph marker names {*}$patterns] {
            dict set stale $marker 1
        }
        if {!$dots && !$values} {
            if {[dict size $stale]} {
                $Graph marker delete {*}[dict keys $stale]
            }
            return
        }
        if {$dots} {
            set pointFont [list [font actual TkDefaultFont -family] [dict get $style pointsize]]
        }
        set readings [dict getdef $item readings [dict create [dict get $item waveform] $item]]
        dict for {wave reading} $readings {
            if {([dict get $reading status] ne {valid}) || ([$Graphtoolbar legend state $wave] eq {hidden})} {
                continue
            }
            if {$dots} {
                set pen [$Graph element cget $wave -pen]
                set colour [$Graph pen cget $pen -color]
            }
            set i 0
            set name ${prefix}point$wave
            foreach hit [dict getdef $reading hits [list $reading]] {
                if {$dots} {
                    my CursorMarker text $name [dict getdef $reading track {}] [dict getdef $reading xaxis $axis]\
                            [dict getdef $reading yaxis {}] [list [dict get $hit x] [dict get $hit y]]\
                            -text ● -anchor center -font $pointFont -foreground $colour -background {} -shadow {}
                    dict unset stale $name
                }
                set valueName ${prefix}crossing${i}_$wave
                if {($values) && ([my CursorCrossing $valueName $wave $dimension $reading $hit $options $tagOptions])} {
                    dict unset stale $valueName
                    dict unset stale ${valueName}:frame
                }
                set name ${prefix}extra[incr i]_$wave
            }
        }
        if {[dict size $stale]} {
            $Graph marker delete {*}[dict keys $stale]
        }
    }
    method CursorWave {x y} {
        # Find the nearest plotted waveform within the normal selection halo.
        #  x - Horizontal graph pixel.
        #  y - Vertical graph pixel.
        if {[$Graph element closest $x $y hit -halo 10 -interpolate yes]} {
            return $hit(name)
        }
        return
    }
    method AddHorizontalCursor {x y wave} {
        # Resolve a click relative to the waveform or the track's primary Y axis.
        #  x - Horizontal graph pixel.
        #  y - Vertical graph pixel.
        #  wave - Waveform name, -all or empty for a free guide.
        if {$wave in {{} -all}} {
            set track [my TrackAt [expr {$x + [winfo rootx $Graph]}] [expr {$y + [winfo rooty $Graph]}]]
            if {$track eq {}} {
                return
            }
            set axis [lindex [my MarginAxes $track left] 0]
            if {$wave eq {-all}} {
                set hit [my CursorWave $x $y]
                if {$hit ne {}} {
                    set axis [$Graph element cget $hit -mapy]
                }
                set options [list -axis $axis -all]
            } else {
                set options [list -axis $axis]
            }
        } else {
            set axis [$Graph element cget $wave -mapy]
            set options [list -waveform $wave]
        }
        return [my Action CursorAction add -y [$Graph axis invtransform $axis $y] {*}$options]
    }
    method AddCursor {x y wave {scope {}}} {
        # Resolve a click to a Cartesian X coordinate or trajectory sample and fraction.
        #  x - Horizontal graph pixel.
        #  y - Vertical graph pixel.
        #  wave - Local element, empty for free or -all for all waveforms.
        #  scope - Explicit all or current, otherwise use the gesture preference.
        if {[my configure -type] ne {graph}} {
            set options {}
            if {$wave eq {-all}} {
                set options -all
                set wave {}
            }
            set hit [[my cursors] pick $wave $x $y linear]
            if {$hit eq {}} {
                return
            }
            return [my Action CursorAction add -waveform [dict get $hit waveform] -index [dict get $hit index]\
                            -fraction [dict get $hit fraction] {*}$options]
        }
        set axis x
        set options {}
        if {$wave eq {-all}} {
            set options -all
        } elseif {$wave ne {}} {
            set axis [$Graph element cget $wave -mapx]
            set options [list -waveform $wave]
        }
        if {$scope eq {}} {
            set scope $CursorTrackScope
        }
        if {$scope eq {current}} {
            set track [my TrackAt [expr {$x + [winfo rootx $Graph]}] [expr {$y + [winfo rooty $Graph]}]]
            if {$track eq {}} {
                return
            }
            set options [list -tracks [list $track] {*}$options]
        }
        return [my Action CursorAction add -x [$Graph axis invtransform $axis $x] {*}$options]
    }
    method CursorGeometry {item track x y} {
        # Share visible guide geometry between dragging and property picking, including drag previews.
        #  item - Current cursor definition.
        #  track - Track at the pointer or empty for charts.
        #  x - Horizontal graph pixel.
        #  y - Vertical graph pixel.
        # Returns: Horizontal flag, primary pixel, chart row and nearest visible guide distance, or empty.
        set id [dict get $item id]
        set marker stsMeasure_${id}_line0
        if {(![dict get $item visible]) || (![$Graph marker exists $marker]) || (![$Cursors covers $item $track])} {
            return
        }
        set level [expr {[dict getdef $item orientation vertical] eq {horizontal}}]
        if {($level) && ([$Graph marker cget $marker -track] ne $track)} {
            return
        }
        set axis [dict get $item axis]
        set value [lindex [$Graph marker cget $marker -coords] $level]
        lassign [$Graph axis limits $axis] low high
        set pixel [$Graph axis transform $axis $value]
        set distance Inf
        if {($value >= $low) && ($value <= $high)} {
            set distance [expr {abs($pixel - ($level ? $y : $x))}]
        }
        set row $y
        if {[my configure -type] ne {graph}} {
            set value [lindex [$Graph marker cget stsMeasure_${id}_line1 -coords] 1]
            set row [$Graph axis transform y $value]
            lassign [$Graph axis limits y] low high
            if {($value >= $low) && ($value <= $high)} {
                set distance [expr {min($distance, abs($row - $y))}]
            }
        }
        return [list $level $pixel $row $distance]
    }
    method BeginCursor {x y} {
        # Use the rendered label on any track, otherwise prefer the newest nearby guide.
        #  x - Horizontal graph pixel.
        #  y - Vertical graph pixel.
        if {(![info exists Cursors]) || (![my SelectionArea $x $y])} {
            return false
        }
        # RBC accounts for the actual font, padding and track clipping of the text marker.
        set hit [$Graph marker find overlapping $x $y [expr {$x + 1}] [expr {$y + 1}]]
        set ids [$Cursors ids]
        set label [expr {([regexp {^stsMeasure_(cursor[0-9]+)_(?:(?:tag|coordinate)[0-9]+(?::frame)?|crossing[0-9]+_.+)$} $hit -> owner]) && ($owner in $ids)}]
        if {$label} {
            set ids [list $owner]
        }
        set track {}
        if {[my configure -type] eq {graph}} {
            set track [my TrackAt [expr {$x + [winfo rootx $Graph]}] [expr {$y + [winfo rooty $Graph]}]]
        }
        foreach id [lreverse $ids] {
            set item [$Cursors configure $id {}]
            set geometry [my CursorGeometry $item $track $x $y]
            if {$geometry eq {}} {
                continue
            }
            lassign $geometry level pixel row distance
            if {($label) || ($distance <= $CursorGrabRadius)} {
                set pointer [expr {$level ? $y : $x}]
                set axis [dict get $item axis]
                focus $Graph
                # The drag consumes motion until release. Resume tracking on the next ordinary motion.
                $Graphtoolbar cursor clear
                bindtags $Graph [linsert [bindtags $Graph] 0 [namespace current]::measureDrag]
                # Preserve the grab point across zoom levels and nonlinear X mappings.
                set offset [expr {$label ? $pointer - $pixel : 0}]
                set CursorDrag [list $id $axis $x [dict get $item locked] $offset $y $pixel $row $level]
                # Older RBC builds support the same gestures without the composed cache.
                if {![dict get $item locked] && ![catch {$Graph marker cget stsMeasure_${id}_line0 -transient}]} {
                    set owners [list $id]
                    foreach pair [$Cursors pair list] {
                        set info [$Cursors pair info $pair]
                        if {$id eq [dict get $info from] || $id eq [dict get $info to]} {
                            lappend owners $pair
                        }
                    }
                    my LiftCursorMarkers $owners
                }
                return true
            }
        }
        return false
    }
    method DragCursor {x y release} {
        # Preview without recording motion. Commit one data-space move on release.
        #  x - Horizontal graph pixel.
        #  y - Vertical graph pixel.
        #  release - True for the final mouse event.
        lassign $CursorDrag id axis origin locked offset start pixel row level
        if {$locked} {
            if {$release} {
                my EndCursorDrag
            }
            return
        }
        if {[my configure -type] ne {graph}} {
            set item [$Cursors configure $id {}]
            set wave [dict get $item waveform]
            set hit [$Cursors pick $wave [expr {$pixel + $x - $origin}] [expr {$row + $y - $start}]\
                             [dict get $item mode] [expr {[winfo width $Graph] + [winfo height $Graph]}]]
            if {$release} {
                my CancelCursor
                if {($hit ne {}) && (($origin != $x) || ($start != $y))} {
                    my Action CursorAction move $id -index [dict get $hit index] -fraction [dict get $hit fraction]
                }
            } elseif {$hit ne {}} {
                set reading [$Cursors preview $id [dict remove $hit waveform]]
                my DrawCursor $reading
                my measurementsChanged $reading
            }
            return
        }
        # Reuse the same drag and branch logic with the pointer dimensions exchanged.
        if {$level} {
            lassign [list $y $x $start $origin] x y origin start
        }
        lassign [$Graph axis limits $axis] low high
        set pixel [expr {$x - $offset}]
        set value [expr {max($low, min($high, [$Graph axis invtransform $axis $pixel]))}]
        if {$origin == $x} {
            # A vertical drag can select a different sample at the exact same X.
            set value [dict get [$Cursors configure $id {}] position]
        }
        set branches [$Cursors branches $id $value $y]
        if {$release} {
            my CancelCursor
            if {($branches ne {}) && (($origin != $x) || ($start != $y))} {
                my Action CursorAction move $id $value -branches $branches
            } elseif {$origin != $x} {
                my Action CursorAction move $id $value
            }
        } else {
            set reading [$Cursors preview $id $value $branches]
            my DrawCursor $reading
            my measurementsChanged $reading
        }
    }
    method CancelCursor {} {
        # Discard a preview on Escape, unmap or release.
        if {$CursorDrag ne {}} {
            my refreshCursors [lindex $CursorDrag 0] true
        }
    }
    ### Contextual property inspection
    method contextPickHalo {pixels} {
        # Apply the session's search radius independently of cursor dragging and crosshairs.
        #  pixels - Validated nonnegative pixel distance.
        set PickHalo $pixels
    }
    method PickAxis {x y} {
        # Ask RBC to resolve a margin without running application motion or drag bindings.
        #  x - Graph-local horizontal pixel.
        #  y - Graph-local vertical pixel.
        set tags [bindtags $Graph]
        try {
            bindtags $Graph [list [namespace current]::pick]
            event generate $Graph <Motion> -x $x -y $y
            return [$Graph axis get current]
        } finally {
            bindtags $Graph $tags
        }
    }
    method PickMeasurements {x y track halo types} {
        # Inspect rendered markers directly, including preview positions and locked guides.
        #  x - Horizontal widget pixel.
        #  y - Vertical widget pixel.
        #  track - Track at the pointer, empty on charts.
        #  halo - Search radius for guide lines.
        #  types - Requested object kinds.
        if {![info exists Cursors]} {
            return
        }
        set marker [$Graph marker find overlapping $x $y [expr {$x + 1}] [expr {$y + 1}]]
        # RBC returns the first overlapping marker. A guide may precede the label drawn over it.
        # The measurement boxes are rectangular. Confirm the same box on opposite sides of
        # the guide before treating its interior as a direct hit, even at a zero halo.
        if {[regexp {^stsMeasure_cursor[0-9]+_line} $marker]} {
            set a [$Graph marker find overlapping [expr {$x - 2}] [expr {$y - 2}] [expr {$x - 1}] [expr {$y - 1}]]
            set b [$Graph marker find overlapping [expr {$x + 2}] [expr {$y + 2}] [expr {$x + 3}] [expr {$y + 3}]]
            if {($a ne {}) && ($a eq $b)} {
                set marker $a
            }
        }
        set owner {}
        regexp {^stsMeasure_(cursor[0-9]+)_(tag|coordinate|crossing|point|extra)} $marker -> owner
        set matches {}
        if {{cursor} in $types} {
            foreach id [$Cursors ids] {
                set item [$Cursors configure $id {}]
                set geometry [my CursorGeometry $item $track $x $y]
                if {$geometry eq {}} {
                    continue
                }
                set distance [lindex $geometry end]
                if {$owner eq $id} {
                    set distance 0
                } elseif {$distance >= $halo} {
                    continue
                }
                lappend matches [dict create type cursor id $id name [dict get $item name] distance $distance]
            }
            # Keep cursor creation order on ties.
            set matches [lsort -real -index end $matches]
        }
        if {({pair} in $types) && ([regexp {^stsMeasure_(pair[0-9]+)_box(:frame)?$} $marker -> id]) &&\
                    ($id in [$Cursors pair list])} {
            set pair [$Cursors pair info $id]
            set from [dict get [$Cursors configure [dict get $pair from] {}] name]
            set to [dict get [$Cursors configure [dict get $pair to] {}] name]
            lappend matches [dict create type pair id $id name [dict get $pair name] from [dict get $pair from]\
                                     to [dict get $pair to] fromName $from toName $to distance 0]
        }
        return $matches
    }
    method Pick {x y options {nearestVar {}}} {
        # Resolve the ordered Inspector targets shared by plot pick and the plot menu.
        #  x - Horizontal widget pixel.
        #  y - Vertical widget pixel.
        #  options - Optional halo and types.
        #  nearestVar - Optional caller variable for the cursor creation menu's ten-pixel search.
        if {(![winfo ismapped $Graph]) || ($x < 0) || ($y < 0) || ($x >= [winfo width $Graph]) ||\
                    ($y >= [winfo height $Graph])} {
            return -code error {Expected a pixel inside the mapped graph widget}
        }
        set halo [dict getdef $options halo $PickHalo]
        if {($halo < 0) || ($halo > 2147483647)} {
            return -code error {Expected a nonnegative pixel halo up to 2147483647}
        }
        set kinds {cursor pair waveform axis track plot}
        set types [dict getdef $options types $kinds]
        foreach type $types {
            if {$type ni $kinds} {
                return -code error "Unknown plot pick type '$type'"
            }
        }
        set radius $halo
        if {$nearestVar ne {}} {
            upvar 1 $nearestVar nearest
            set nearest {}
            set radius [expr {max(10, $halo)}]
        }
        set hits {}
        set track {}
        if {[my configure -type] eq {graph}} {
            set track [my TrackAt [expr {$x + [winfo rootx $Graph]}] [expr {$y + [winfo rooty $Graph]}]]
            if {(![$Graph inside $x $y]) && (({axis} in $types) || ({track} in $types))} {
                set axis [my PickAxis $x $y]
                set placement [my axisOwnership $axis]
                if {[dict get $placement side] ne {}} {
                    set track [dict get $placement track]
                    if {{axis} in $types} {
                        lappend hits [dict create type axis id $axis name [my axisName $axis] track $track]
                    }
                }
            }
        }
        if {[my SelectionArea $x $y]} {
            if {({cursor} in $types) || ({pair} in $types)} {
                lappend hits {*}[my PickMeasurements $x $y $track $halo $types]
            }
            if {{waveform} in $types} {
                foreach match [$Graph element hits $x $y -halo $radius -interpolate yes] {
                    set id [dict get $match name]
                    set distance [dict get $match dist]
                    if {($nearestVar ne {}) && ($nearest eq {}) && ($distance < 10)} {
                        set nearest $id
                    }
                    if {$distance < $halo} {
                        lappend hits [dict create type waveform id $id label [$Graph element cget $id -label]\
                                              distance $distance]
                    }
                }
            }
        }
        if {($track ne {}) && ({track} in $types)} {
            lappend hits [dict create type track id $track]
        }
        if {{plot} in $types} {
            lappend hits [dict create type plot id $Title]
        }
        return $hits
    }
    method PopulateProperties {x y} {
        # Build the direct inspection menu and reuse its picks for the management menus.
        #  x - Graph-local horizontal pixel.
        #  y - Graph-local vertical pixel.
        set menu $PropertyMenu
        ClearMenu $menu
        set previous {}
        set axis {}
        set track {}
        foreach hit [my Pick $x $y {} wave] {
            set type [dict get $hit type]
            set id [dict get $hit id]
            set data [dict create $type $id]
            switch -- $type {
                cursor {
                    set group measurements
                    set parts [MenuName [dict get $hit name] $id {Cursor · }]
                }
                pair {
                    set group measurements
                    set parts [my PairFragments [dict get $hit name] [dict get $hit fromName]\
                                       [dict get $hit toName] $id {Cursor pair · } →]
                }
                waveform {
                    set group waveforms
                    set parts [my WaveformFragments $id {Waveform · }]
                }
                axis {
                    set group layout
                    set axis $id
                    set parts [MenuName [dict get $hit name] $id {Axis · }]
                }
                track {
                    set group layout
                    set track $id
                    set parts [MenuName Current $id {Track · }]
                }
                plot {
                    set group layout
                    set data {}
                    set parts [MenuName $id {} {Plot · }]
                }
            }
            if {($previous ne {}) && ($previous ne $group)} {
                $menu add separator
            }
            set previous $group
            StyledEntry $menu command $parts -command [namespace code [list my Notify <<PlotWindowProperties>> $data]]
        }
        my PopulateCursors $x $y $track $wave
        return [list $track $axis]
    }
    method PostChartMenu {menu X Y args} {
        # Populate the trajectory menu at the popup location.
        #  menu - Graphtoolbar menu.
        #  X - Root X pixel.
        #  Y - Root Y pixel.
        #  args - Additional posting options.
        set x [expr {$X - [winfo rootx $Graph]}]
        set y [expr {$Y - [winfo rooty $Graph]}]
        my PopulateProperties $x $y
        ::spicetracesurfer::gui::PresentTarget [list plot -plot $Title -x $x -y $y] $menu $X $Y {*}$args
    }
    method PairFragments {name from to id {prefix {}} {arrow ->}} {
        # Preserve the pair name and both endpoints independently of the arrow text.
        #  name - Display name.
        #  from - First cursor name.
        #  to - Second cursor name.
        #  id - Pair identifier.
        #  prefix - Optional category.
        #  arrow - Direction separator.
        return [concat [MenuName $name {} $prefix] [MenuName $from {} {  }] [MenuName $to $id " $arrow "]]
    }
    method trackLabels {{current {}} {styled false}} {
        # Map stable IDs to positions in the current display order.
        #  current - Optional track under the pointer for relative menu captions.
        #  styled - Return fragments instead of plain captions.
        set order [$Graph track order]
        set origin [lsearch -exact $order $current]
        set labels {}
        set index 0
        foreach track $order {
            if {$origin >= 0} {
                set label Current
                if {$index != $origin} {
                    append label [format { %+d} [expr {$index - $origin}]]
                }
            } else {
                set n [expr {$index + 1}]
                set suffix th
                if {(($n % 100) < 11) || (($n % 100) > 13)} {
                    set suffix [dict getdef {1 st 2 nd 3 rd} [expr {$n % 10}] th]
                }
                set label "$n$suffix from the top"
            }
            set parts [MenuName $label $track]
            if {$styled} {
                dict set labels $track $parts
            } else {
                dict set labels $track [MenuText $parts]
            }
            incr index
        }
        return $labels
    }
    method waveformMenuLabel {waveform} {
        # Read the live legend label for a menu or property choice.
        #  waveform - Exact plot-local element name used by the action.
        #
        # Returns: The label followed by the element name in parentheses.
        return [MenuText [my WaveformFragments $waveform]]
    }
    method WaveformFragments {waveform {prefix {}}} {
        # Use the live legend name and the exact plot-local identifier.
        #  waveform - Graph element.
        #  prefix - Optional action or category.
        set label [$Graph element cget $waveform -label]
        if {[string trim $label] eq {}} {
            set label {}
        }
        return [MenuName $label $waveform $prefix]
    }
    method PopulateCursors {x y current wave} {
        # Include hidden and off-screen cursors so every guide remains reachable.
        #  x - Horizontal graph pixel.
        #  y - Vertical graph pixel.
        #  current - Track under the pointer or empty.
        #  wave - Nearest waveform in the cursor attachment halo or empty.
        set menu $CursorMenu
        array unset TrackChecks
        ClearMenu $menu
        foreach child [winfo children $menu] {
            destroy $child
        }
        if {[my SelectionArea $x $y]} {
            if {$wave ne {}} {
                set target [my WaveformFragments $wave {Add on }]
                StyledEntry $menu command $target -accelerator Ctrl+Shift+click\
                        -command [namespace code [list my AddCursor $x $y $wave]]
            }
            if {[my configure -type] eq {graph}} {
                $menu add command -label {Add free cursor} -accelerator [expr {$wave eq {} ? {Ctrl+Shift+click} : {}}]\
                        -command [namespace code [list my AddCursor $x $y {}]]
                $menu add command -label {Add local vertical cursor}\
                        -command [namespace code [list my AddCursor $x $y $wave current]]
                if {$CursorTrackScope eq {current}} {
                    $menu add command -label {Add vertical cursor on all tracks}\
                            -command [namespace code [list my AddCursor $x $y $wave all]]
                }
                set horizontal [menu $menu.horizontal -tearoff false]
                $menu add cascade -label {Horizontal cursor} -menu $horizontal
                if {$wave ne {}} {
                    StyledEntry $horizontal command $target -accelerator Ctrl+Shift+Alt+click\
                            -command [namespace code [list my AddHorizontalCursor $x $y $wave]]
                }
                $horizontal add command -label {Add free cursor}\
                        -accelerator [expr {$wave eq {} ? {Ctrl+Shift+Alt+click} : {}}]\
                        -command [namespace code [list my AddHorizontalCursor $x $y {}]]
                $horizontal add command -label {Add on all waveforms}\
                        -command [namespace code [list my AddHorizontalCursor $x $y -all]]
            }
            if {($wave ne {}) || ([my configure -type] eq {graph})} {
                $menu add command -label {Add on all waveforms} -command [namespace code [list my AddCursor $x $y -all]]
            }
        }
        if {$ActionCommand ne {}} {
            $menu add command -label {Show measurements} -command [namespace code {my Action ShowMeasurements}]
        }
        if {(![info exists Cursors]) || (![llength [$Cursors ids]])} {
            if {[$menu index end] eq {none}} {
                $menu add command -label {No cursors} -state disabled
            }
            return
        }
        foreach action [$Cursors groupActions] {
            $menu add command -label "[string totitle $action] all cursors"\
                    -command [namespace code [list my Action CursorAction $action -all]]
        }
        $menu add command -label {Summon all cursors} -command [namespace code {my Action CursorAction summon -all}]
        $menu add command -label {Remove all cursors} -command [namespace code {my Action CursorAction remove -all}]
        $menu add separator
        if {[llength [$Cursors pair list]]} {
            set pairs [menu $menu.pairs -tearoff false]
            $menu add cascade -label {Pair properties} -menu $pairs
            foreach id [$Cursors pair list] {
                set pair [$Cursors pair info $id]
                set from [dict get [$Cursors configure [dict get $pair from] {}] name]
                set to [dict get [$Cursors configure [dict get $pair to] {}] name]
                set parts [my PairFragments [dict get $pair name] $from $to $id]
                lappend parts [list ...]
                StyledEntry $pairs command $parts\
                        -command [namespace code [list my Notify <<PlotWindowProperties>> [dict create pair $id]]]
            }
        }
        set references {}
        foreach id [$Cursors ids] {
            set item [$Cursors configure $id {}]
            set child [menu $menu.$id -tearoff false]
            StyledEntry $menu cascade [MenuName [dict get $item name]] -menu $child
            $child add command -label Properties...\
                    -command [namespace code [list my Notify <<PlotWindowProperties>> [dict create cursor $id]]]
            $child add separator
            my cursorTracksMenu $child $item $current
            set action [list my Action CursorAction]
            set visible [dict get $item visible]
            set locked [dict get $item locked]
            set toggle [expr {$visible ? {hide} : {show}}]
            $child add command -label [string totitle $toggle] -command [namespace code [list {*}$action $toggle $id]]
            $child add command -label Summon -state [expr {$locked ? {disabled} : {normal}}]\
                    -command [namespace code [list {*}$action summon $id]]
            $child add command -label [expr {$locked ? {Unlock} : {Lock}}]\
                    -command [namespace code [list {*}$action configure $id -locked [expr {!$locked}]]]
            set nearest [expr {[dict get $item mode] eq {nearest}}]
            $child add command -label [expr {$nearest ? {Interpolate} : {Snap to samples}}]\
                    -command [namespace code [list {*}$action configure $id -mode\
                                                      [expr {$nearest ? {linear} : {nearest}}]]]
            if {[dict get $item waveform] ne {}} {
                if {[dict exists $item crossing]} {
                    foreach direction {previous next} {
                        $child add command -label "[string totitle $direction] crossing" \
                                -state [expr {$locked ? {disabled} : {normal}}] \
                                -command [namespace code [list {*}$action crossing $id $direction]]
                    }
                }
                set disabled [expr {($locked) || ([dict getdef $item crossing {}] eq {all})}]
                foreach {label count} {{Previous sample} -1 {Next sample} 1} {
                    $child add command -label $label -state [expr {$disabled ? {disabled} : {normal}}]\
                            -command [namespace code [list {*}$action step $id $count]]
                }
            } else {
                set dimension [expr {[dict get $item orientation] eq {horizontal} ? {y} : {x}}]
                if {![dict exists $references $dimension]} {
                    dict set references $dimension [my axisReferences {} $dimension]
                }
                set axes [dict get $references $dimension]
                if {[dict size $axes] > 1} {
                    set choices [menu $child.axes -tearoff false]
                    $child add cascade -label "[string toupper $dimension] axis" -menu $choices
                    dict for {axis name} $axes {
                        StyledEntry $choices command [MenuName $name]\
                                -command [namespace code [list {*}$action configure $id -axis $axis]]
                    }
                }
            }
            $child add separator
            if {($wave ne {}) && ((![dict exists $item tracks]) ||\
                                          ([$Cursors covers $item [$Graph element cget $wave -track]]))} {
                StyledEntry $child command [my WaveformFragments $wave {Attach to }]\
                        -command [namespace code [list {*}$action attach $id $wave]]
            }
            $child add command -label {All waveforms} -command [namespace code [list {*}$action attach $id -all]]
            if {[my configure -type] eq {graph}} {
                $child add command -label Detach -command [namespace code [list {*}$action detach $id]]
            } else {
                set anchor [dict get $item waveform]
                StyledEntry $child command [my WaveformFragments $anchor {Anchor only: }]\
                        -command [namespace code [list {*}$action attach $id $anchor]]
            }
            $child add separator
            $child add command -label Remove -command [namespace code [list {*}$action remove $id]]
        }
    }
    method cursorTracksMenu {parent item {current {}}} {
        # Share track choices between the plot and measurement table context menus.
        #  parent - Menu for this cursor.
        #  item - Current cursor definition.
        #  current - Clicked track or empty for the measurement table.
        if {![dict exists $item tracks]} {
            return
        }
        set id [dict get $item id]
        set tracks [dict get $item tracks]
        set menu [menu $parent.tracks -tearoff false]
        $parent add cascade -label Tracks -menu $menu
        set wave [dict get $item waveform]
        set required {}
        if {$wave ne {}} {
            set required [$Graph element cget $wave -track]
        }
        set command [list my Action CursorAction configure $id -tracks]
        set TrackChecks($id,all) [expr {$tracks eq {all}}]
        $menu add checkbutton -label {All tracks} -variable [my varname TrackChecks]($id,all) \
                -command [namespace code [list {*}$command all]]
        $menu add separator
        dict for {track label} [my trackLabels $current true] {
            set selected [expr {$track in $tracks}]
            set TrackChecks($id,$track) $selected
            set next [::spicetracesurfer::gui::CursorManager toggleTrack $required $tracks $track]
            set disabled [expr {$next eq $tracks}]
            StyledEntry $menu checkbutton $label -variable [my varname TrackChecks]($id,$track)\
                    -state [expr {$disabled ? {disabled} : {normal}}] -command [namespace code [list {*}$command $next]]
        }
    }
    method CursorAction {operation args} {
        # Apply the same menu actions to an independent PlotWindow without a session.
        #  operation - Cursor subcommand.
        #  args - Resolved local arguments.
        set manager [my cursors]
        lassign $args id value option
        switch -- $operation {
            add {
                set opts [dict create]
                foreach {key setting} $args {
                    if {$key eq {-all}} {
                        dict set opts all true
                    } else {
                        dict set opts [string range $key 1 end] $setting
                    }
                }
                return [$manager add $opts]
            }
            crossing -
            step {
                return [$manager $operation $id $value]
            }
            configure {
                return [$manager configure $id [dict create [string range $value 1 end] $option]]
            }
            move {
                if {$value eq {-index}} {
                    $manager configure $id [dict create index $option fraction [lindex $args 4]]
                } else {
                    return [$manager move $id $value [lindex $args 3]]
                }
                return [$manager values $id]
            }
            remove {
                if {$id ne {-all}} {
                    return [$manager remove $id]
                }
                set ids [$manager ids]
                if {![llength $ids]} {
                    return 0
                }
                if {[ModalDialog confirm $Path {Remove all cursors}\
                        {Remove all cursors and their pairs from this plot, including hidden and locked cursors?}\
                        {Remove all cursors}] ne {yes}} {
                    return 0
                }
                if {[$manager ids] ne $ids} {
                    return -code error {The cursors changed during confirmation}
                }
                return [$manager removeAll]
            }
            lock -
            unlock {
                return [$manager lock $id [expr {$operation eq {lock}}]]
            }
            hide -
            show {
                return [$manager visibility $id [expr {$operation eq {show}}]]
            }
            attach {
                set all [expr {$value eq {-all}}]
                if {$all} {
                    set value {}
                }
                return [$manager configure $id [dict create waveform $value all $all]]
            }
            default {
                return [$manager $operation $id]
            }
        }
    }
    method cursors {} {
        # Return this plot's measurement manager, creating it on first use.
        if {![info exists Cursors]} {
            set Cursors [::spicetracesurfer::gui::CursorManager new [self]]
        }
        return $Cursors
    }
    method releaseCursorAxis {axis} {
        # Reconsider an automatic axis after a cursor leaves it.
        #  axis - Previously referenced axis ID.
        my ReleaseAxes [dict create $axis 1]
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
            return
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
        set changes [dict create]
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
        set remapped false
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
                    set remapped true
                }
            }
        }
        if {[my configure -type] ne {graph}} {
            my refreshCursors {} [expr {!$remapped}]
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
    method PaletteBackground {} {
        # Match the cursor and waveform palettes to the active application theme.
        return [dict getdef {equilux dark plan9 plan9 plan9-dark plan9-dark} [ttk::style theme use] light]
    }
    method GenerateLineStyle {index} {
        # Select a palette for the active ttk theme.
        #  index - Zero-based style index.
        #
        # Returns: The RBC pen options for this style index.
        return [LineStyle generate $index -background [my PaletteBackground]]
    }
    method AutoPenStyle {pen} {
        # Translate an automatic pen name into a zero-based style index.
        #  pen - Graph-local pen name.
        #
        # Returns: Pen options for a positive `autoN` suffix or an empty dictionary for other names.
        if {![regexp {^auto([1-9][0-9]*)$} $pen -> index]} {
            return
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
        if {[info exists TrackScrollbar] && [winfo manager $TrackScrollbar] eq {pack} &&
                [$TrackScrollbar cget -orient] eq {vertical}} {
            pack configure $TrackScrollbar -side [::spicetracesurfer::gui::ScrollbarSide]
        }
        my SetGraphTheme
        my SetLineStyles
        my QueueCursorLabels
    }
    method SetGraphTheme {} {
        # Apply theme colours to the graph, axes, grid, legends and interactive markers.
        set theme [ttk::style theme use]
        if {$theme ni {arc equilux plan9 plan9-dark}} {return}
        upvar #0 ::ttk::theme::${theme}::colors palette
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
            plan9-dark {
                set fg $palette(-fg)
                set grid #404539
                set guide $fg
                set accent $palette(-focuscolor)
                set separator $palette(-edge)
                set fill $palette(-bg)
                set active #ffffff
                set legendActiveBg $palette(-selectbg)
                set legendActiveFg $palette(-selectfg)
            }
            plan9 {
                set fg #000000
                set grid #ddddc5
                set guide #000000
                set accent #343488
                set separator #000000
                set fill #eaffff
                set active #000000
                set legendActiveBg #eeee9e
                set legendActiveFg #000000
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
        }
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
        set options [list]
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
        set sizes [dict create]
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
        set side [expr {$inverted ? {bottom} : [::spicetracesurfer::gui::ScrollbarSide]}]
        pack $TrackScrollbar -before $Graphtoolbar -side $side\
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
        if {![dict size $PendingHeights] || ([winfo width $Graph] <= 1) || ([winfo height $Graph] <= 1)} {
            return
        }
        set layout [$Graph cget -tracklayout]
        if {$layout eq {scroll}} {
            $Graph configure -tracklayout fit
        }
        try {
            set heights [dict create]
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
        set x [expr {$X - [winfo rootx $Graph]}]
        set y [expr {$Y - [winfo rooty $Graph]}]
        lassign [my PopulateProperties $x $y] track axis
        set GraphMenu(currentTrack) $track
        my PopulateAxesMenu $axes $track $axis
        ClearMenu $tracks
        ClearMenu $tracks.add
        ClearMenu $tracks.position
        if {$track eq {}} {
            $tracks add command -label {No track at pointer} -state disabled
        } else {
            set current [dict get [my trackLabels $track true] $track]
            StyledEntry $tracks command $current -state disabled
            set GraphMenu(localposition) [dict get [my TrackAppearance $track] legendpositionpolicy]
            dict for {anchor label} [dict merge {auto {Follow graph}} [PlotPreferences legendAnchors]] {
                $tracks.position add radiobutton -label $label -value $anchor\
                        -variable [my varname GraphMenu](localposition)\
                        -command [namespace code [list my Action ConfigureTrack $track [list -legendposition $anchor]]]
            }
            foreach side {before after} {
                StyledEntry $tracks.add command [linsert $current 0 [list "[string totitle $side] "]]\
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
        ::spicetracesurfer::gui::PresentTarget [list plot -plot $Title -x $x -y $y] $menu $X $Y {*}$args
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
        set refs [dict create]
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
        my refreshCursors {} true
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
    method AxisFragments {axis side} {
        # Build a common label for assignment and removal menus.
        #  axis - RBC axis name.
        #  side - Bottom, top, left or right margin.
        set name [my axisName $axis]
        set parts [MenuName $name {} "[string totitle $side] · "]
        set title [$Graph axis cget $axis -title]
        if {($title ne {}) && ($title ne $name)} {
            lappend parts [list " ($title)" -foreground secondary]
        }
        return $parts
    }
    method PopulateAxesMenu {menu track axis} {
        # Rebuild the Axes cascade for this popup, retaining the normal X and Y submenus.
        #  menu - Axes submenu.
        #  track - Track at the popup position, if any.
        #  axis - RBC axis under the pointer, or empty.
        ClearMenu $menu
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
        StyledEntry $menu command [my AxisFragments $axis $side] -state disabled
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
        ClearMenu $menu
        ClearMenu $menu.properties
        ClearMenu $menu.remove
        ClearMenu $menu.rename
        if {$dimension eq {y}} {
            if {$track eq {}} {
                $menu add command -label {No track at pointer} -state disabled
                return
            }
            if {[llength [$Graph track order]] > 1} {
                StyledEntry $menu command [dict get [my trackLabels $track true] $track] -state disabled
                $menu add separator
            }
        }
        dict for {axis side} [my PropertyAxes $dimension $track] {
            StyledEntry $menu.properties command [my AxisFragments $axis $side]\
                    -command [namespace code [list my Notify <<PlotWindowProperties>> [dict create axis $axis]]]
        }
        $menu add cascade -label {Axis properties} -menu $menu.properties
        $menu add separator
        set state disabled
        foreach side [my AxisSides $dimension] {
            $menu add command -label "Add $side axis" -command [namespace code [list my Action addAxis $side $track]]
            foreach axis [my MarginAxes $track $side] {
                if {[dict exists $AxisSettings $axis]} {
                    StyledEntry $menu.rename command [my AxisFragments $axis $side]\
                            -command [namespace code [list my Action EditAxisName $axis]]
                }
                set enabled [my CanRemoveAxis $axis $track]
                if {$enabled} {
                    set state normal
                }
                StyledEntry $menu.remove command [my AxisFragments $axis $side]\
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
        return [my CreateNamedAxis $axis $side $kind]
    }
    method CreateNamedAxis {axis side kind} {
        # Create and register an axis for interactive use or reconstruction.
        #  axis - Graph-local ID.
        #  side - Initial margin.
        #  kind - Ownership policy.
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
        if {([info exists Cursors]) && ([$Cursors uses $axis])} {
            return false
        }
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
        if {![dict size $candidates]} {
            return
        }
        # Toolbar readouts follow the pointer. Only durable users can retain an axis.
        set hoverAxes {}
        foreach marker [$Graph marker names] {
            foreach option {-mapx -mapy} {
                set axis [$Graph marker cget $marker $option]
                if {[string match gtbCrosshairs* $marker]} {
                    dict set hoverAxes $axis 1
                    continue
                }
                # A guide spans the plot using the other dimension's default axis.
                # That slot can be reset in place. CursorManager protects the measured axis below.
                if {[string match stsMeasure_* $marker] && [dict getdef $AxisSettings $axis kind {}] eq {default}} {
                    continue
                }
                dict unset candidates $axis
            }
        }
        foreach axis [dict keys $candidates] {
            if {([info exists Cursors]) && ([$Cursors uses $axis])} {
                continue
            }
            if {([dict getdef $AxisSettings $axis kind {}] ni {default extra}) || ![my AxisUnmodified $axis]} {
                continue
            }
            set placement [my axisOwnership $axis]
            set side [dict get $placement side]
            if {$side eq {}} {
                continue
            }
            set track [dict get $placement track]
            set default [expr {[dict get $placement kind] eq {default}}]
            if {!$default && [my GridUsesAxis $axis $track]} {
                continue
            }
            if {[dict exists $hoverAxes $axis]} {
                # Drop the stale annotation before resetting or deleting its mapped axis.
                $Graphtoolbar cursor clear
                set hoverAxes {}
            }
            if {$default} {
                $Graph axis configure $axis -title {} -hide [expr {$side in {right top}}]
                dict unset AxisSettings $axis name
                dict set AxisSettings $axis key {}
                dict set AxisSettings $axis title {}
            } else {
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
    method CreateNamedTrack {track left right} {
        # Install the track and its inherited legend defaults.
        #  track - Local track ID.
        #  left - Left margin axes.
        #  right - Right margin axes.
        $Graph track create $track -yaxes $left -y2axes $right
        my StyleTrackLegend $track
        $Graph track legend $track configure -anchor [my configure -tracklegendposition] -hide\
                [expr {![my configure -showplotlegend] || ([my configure -tracklegendmode] eq {global})}]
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
            my CreateNamedTrack $track [list $left] [list $right]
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
            my refreshCursors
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
            if {[string match stsMeasure_* $marker]} {
                continue
            }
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
        if {[info exists Cursors]} {
            $Cursors removingTrack $track
        }
        my DeleteWaveforms $waveforms
        set axes [concat [my MarginAxes $track left] [my MarginAxes $track right]]
        set gridX [$Graph track grid $track cget -mapx]
        my refreshCursors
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
                set parts [list [list {No waveforms selected}]]
            }
            1 {
                set parts [my WaveformFragments [lindex $selected 0]]
            }
            default {
                set parts [list [list "$count waveforms selected"]]
            }
        }
        StyledEntry $menu $titleIndex $parts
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
            return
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
        if {[my configure -type] ne {graph}} {
            dict set result paraminterpolation [$Graph element cget $waveform -paraminterpolation]
        }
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
                if {[my configure -type] ne {graph}} {
                    dict set edits paraminterpolation linear
                }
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
        # Coordinate changes can invalidate an entire trajectory. Pen edits only restyle hits.
        if {([my configure -type] ne {graph}) && ($reset ||
                [dict size [dict filter $options key datacoordinates angleunits cdataformat z0 paraminterpolation]])} {
            my refreshCursors
        } else {
            my QueueCursorLabels
            if {[dict exists $options label] || [dict exists $options followlabel]} {
                my measurementsChanged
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
        if {[dict exists $options paraminterpolation]} {
            if {[my configure -type] eq {graph}} {
                return -code error {Parameter interpolation requires a polar or Smith plot}
            }
            dict set changes -paraminterpolation [dict get $options paraminterpolation]
        }
        set edits [dict remove $options label followlabel hideplot datacoordinates angleunits cdataformat z0 paraminterpolation]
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
        ClearMenu $menu
        set current {}
        if {[info exists GraphMenu(currentTrack)]} {
            set current $GraphMenu(currentTrack)
        }
        set tracks [my trackLabels $current true]
        dict for {track label} $tracks {
            set moving [my MovingWaveforms $waveforms $track]
            StyledEntry $menu command $label -state [expr {[llength $moving] ? {normal} : {disabled}}]\
                    -command [namespace code [list my Action MoveWaveformsToTrack $waveforms $track]]
        }
        return [expr {[dict size $tracks] > 1}]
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
        ClearMenu $menu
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
                set label [list [list Automatic]]
            } else {
                set label [my AxisFragments $axis $side]
            }
            set state [expr {$current eq [list $axis] ? {disabled} : {normal}}]
            StyledEntry $menu command $label -state $state\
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
        if {($destination ne {}) && ([info exists Cursors])} {
            $Cursors movedToTrack $waveforms $destination
        }
        my refreshCursors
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
        ClearMenu $menu
        if {![llength $hidden]} {
            return false
        }
        $menu add command -label {Show all} -command [namespace code [list my Action SetVisibility $hidden false]]
        $menu add separator
        foreach waveform $hidden {
            StyledEntry $menu command [my WaveformFragments $waveform]\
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
        # The queued legend events reconcile the final visibility once for the whole batch.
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
            # Both X and Y may be projections, including Y with a separate file's X.
            if {$source ne {}} {
                set matches false
                foreach trace [list $x $y] {
                    if {$trace eq {}} {continue}
                    set input [$trace projectionInput]
                    if {[$trace configure -source] eq $source ||
                            ($input ne {} && [$input configure -source] eq $source)} {
                        set matches true
                        break
                    }
                }
                if {!$matches} {continue}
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
        if {[info exists Cursors]} {
            $Cursors invalidate
        }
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
        if {([my configure -type] ne {graph}) && ($fields eq {-xdata -ydata}) && ($x ne {})} {
            dict set options -param [$x getVector]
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
        if {[info exists Cursors]} {
            if {$CursorDrag ne {}} {
                set dragged [$Cursors configure [lindex $CursorDrag 0] {}]
                if {[dict get $dragged waveform] in $waveforms} {
                    my EndCursorDrag
                }
            }
            $Cursors removing $waveforms
        }
        $Graph element delete {*}$waveforms
        foreach waveform $waveforms {
            dict unset WaveformOverrides $waveform
            dict unset ManualMappings $waveform
        }
        if {[info exists Cursors]} {
            my RetireWaveformMarkers $waveforms
        }
        my ReleaseAxes $axes
        foreach waveform [$Graph element names] {
            dict unset pens [$Graph element cget $waveform -pen]
        }
        foreach pen [dict keys $pens] {
            $Graph pen delete $pen
        }
        my WaveformsChanged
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
        if {$changed} {my measurementsChanged}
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
    method WaveformCoordinates {xVec yVec yTrace} {
        # Build the same vector bindings for interactive and archived waveforms.
        #  xVec - X or sweep vector.
        #  yVec - Real or complex waveform vector.
        #  yTrace - Owner of the waveform samples.
        if {[my configure -type] in {polar smith} && [$yTrace configure -numtype] eq {complex}} {
            set coordinates [list -cdata $yVec -param $xVec]
        } else {
            set coordinates [list -x $xVec -y $yVec]
            if {[my configure -type] in {polar smith}} {
                lappend coordinates -datacoordinates [my configure -datacoordinates] -param $xVec
            }
        }
        if {[my configure -type] in {polar smith}} {
            lappend coordinates -angleunits [my configure -angleunits] -paraminterpolation linear
        }
        if {[my configure -type] eq {smith}} {
            lappend coordinates -z0 [my configure -z0]
            if {[$yTrace configure -numtype] eq {complex}} {
                lappend coordinates -cdataformat [my configure -cdataformat]
            }
        }
        return $coordinates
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
            set coordinates [my WaveformCoordinates $xVec $yVec $yTrace]
            $Graph element create $waveform -label $label {*}$coordinates -pen $pen {*}$mapping
        } on error {message options} {
            $Graph pen delete $pen
            my ReleaseAxes $allocated
            return -options $options $message
        }
        if {!$follow} {
            dict set ManualMappings $waveform xvector 1
        }
        my WaveformsChanged
        my Notify <<PlotWindowTraceAdded>> [dict create waveform $waveform trace $yTrace axis $xTrace track $track]
        return $waveform
    }

    ### Plot persistence
    method SavedAxisFields {} {
        # Persist editable fields only. Never install an archive-supplied formatter or binding.
        return {title min max logscale descending hide loose showticks stepsize subdivisions rotate
                ticklength linewidth titlealternate}
    }
    variable SavedOffset
    method restoreViewport {} {
        # Track scrolling requires the final plot height.
        if {[info exists SavedOffset]} {
            my TrackView moveto $SavedOffset
            unset SavedOffset
        }
    }
    method plotSnapshot {vectors} {
        # Capture durable plot state without runtime commands, vector names or sample copies.
        #  vectors - Loaded vector names mapped to archive trace IDs.
        set state [dict create version 1 type [my configure -type] crosshairs [$Graphtoolbar crosshairs get]]
        if {[my configure -type] eq {graph} && [my configure -trackscroll]} {
            dict set state offset [lindex [my TrackView] 0]
        }
        if {![my configure -inheritpreferences]} {
            dict set state preferences [dict remove $GraphPreferences -renderer]
        }
        if {[my configure -type] eq {graph}} {
            foreach side {bottom top} {
                dict set state $side [my MarginAxes {} $side]
            }
            dict for {axis settings} $AxisSettings {
                set fields {}
                foreach key [my SavedAxisFields] {
                    dict set fields $key [$Graph axis cget $axis -$key]
                }
                dict set state axes $axis [dict create policy [dict remove $settings serial] fields $fields]
            }
            foreach track [$Graph track order] {
                set record {}
                foreach key {weight height minheight yaxes y2axes} {
                    dict set record $key [$Graph track cget $track -$key]
                }
                set appearance [my TrackAppearance $track]
                foreach key {grid legend gridx gridy legendposition} {
                    set value [dict get $appearance ${key}policy]
                    if {$value ne {auto}} {dict set record $key $value}
                }
                dict set state tracks $track $record
            }
        } else {
            dict set state view [$Graphtoolbar view get]
        }
        set lines {}
        # RBC inserts new elements at the front of the display list.
        foreach line [lreverse [$Graph element show]] {
            set record [dict create pen [$Graph element cget $line -pen] legend [$Graphtoolbar legend state $line] \
                    manual [dict keys [dict getdef $ManualMappings $line {}]]]
            foreach dim {x y} vector [my waveformVectors $line] {
                if {![dict exists $vectors $vector]} {error "Waveform '$line' has an unregistered $dim vector"}
                dict set record $dim [dict get $vectors $vector]
            }
            set edits {}
            if {[my configure -type] eq {graph}} {
                foreach key {track mapx mapy} {
                    dict set record $key [$Graph element cget $line -$key]
                }
            } else {
                dict set edits paraminterpolation [$Graph element cget $line -paraminterpolation]
            }
            set properties [my WaveformProperties $line]
            foreach key [dict getdef $WaveformOverrides $line {}] {
                if {$key eq {label}} {
                    dict set edits label [$Graph element cget $line -label]
                } else {
                    dict set edits $key [dict get $properties $key]
                }
            }
            dict set record edits $edits
            dict set lines $line $record
        }
        dict set state lines $lines
        dict set state history [my NavigationSnapshot]
        if {[info exists Cursors]} {dict set state measurements [$Cursors sessionSnapshot]}
        return $state
    }
    method RestoreTracks {state} {
        # Replace the constructor's empty track. Saved IDs can have gaps and independent ordering.
        #  state - Cartesian plot snapshot.
        set axes [dict get $state axes]
        set tracks [dict get $state tracks]
        if {![dict size $tracks]} {error "Missing plot tracks"}
        set pending [dict create x bottom x2 top]
        foreach side {bottom top} {
            set margin [dict get $state $side]
            if {[lindex $margin 0] ne [dict get {bottom x top x2} $side]} {error "Invalid $side margin"}
            foreach axis [lrange $margin 1 end] {
                if {![regexp {^x(Extra|Manual)[1-9][0-9]*$} $axis] || [dict exists $pending $axis]} {
                    error "Invalid shared axis '$axis'"
                }
                dict set pending $axis $side
            }
        }
        dict for {track record} $tracks {
            if {![regexp {^track[1-9][0-9]*$} $track]} {error "Invalid track '$track'"}
            foreach key {yaxes y2axes} side {left right} {
                set margin [dict get $record $key]
                set prefix [dict get {left yAuto right yRight} $side]
                if {![string match ${prefix}* [lindex $margin 0]]} {error "Invalid $side margin on '$track'"}
                foreach axis $margin {
                    if {![regexp {^y(Auto|Right|Extra|Manual)[1-9][0-9]*$} $axis] || [dict exists $pending $axis]} {
                        error "Invalid local axis '$axis'"
                    }
                    dict set pending $axis $side
                }
            }
        }
        if {[lsort [dict keys $pending]] ne [lsort [dict keys $axes]]} {error "Invalid plot axis membership"}
        foreach track [$Graph track order] {$Graph track delete $track}
        set PendingHeights {}
        set TrackOverrides {}
        foreach axis [dict keys $AxisSettings] {
            if {![dict exists $axes $axis]} {my DeleteOwnedAxes [list $axis]}
        }
        dict for {axis record} $axes {
            set policy [dict get $record policy]
            set kind [dict get $policy kind]
            set expected default
            if {[string match ?Manual* $axis]} {set expected manual}
            if {[string match ?Extra* $axis]} {set expected extra}
            if {$kind ne $expected} {error "Invalid ownership for axis '$axis'"}
            foreach flag {follow edited} {
                if {![string is boolean -strict [dict get $policy $flag]]} {error "Invalid axis flag '$flag'"}
            }
            foreach field {key title} {dict get $policy $field}
            if {![dict exists $AxisSettings $axis]} {
                my CreateNamedAxis $axis [dict get $pending $axis] $kind
            }
            dict set policy serial [my AxisSerial $axis]
            dict set AxisSettings $axis $policy
            set options {}
            foreach key [my SavedAxisFields] {
                dict set options -$key [dict get $record fields $key]
            }
            $Graph axis configure $axis {*}$options
        }
        foreach side {bottom top} {my MarginAxes {} $side [dict get $state $side]}
        dict for {track record} $tracks {
            my CreateNamedTrack $track [dict get $record yaxes] [dict get $record y2axes]
            set options {}
            foreach key {weight height minheight grid legend gridx gridy legendposition} {
                if {[dict exists $record $key]} {dict set options -$key [dict get $record $key]}
            }
            my ConfigureTrack $track $options
        }
    }
    method RestoreLine {line record traces} {
        # Bind the precise stored coordinate pair without allocating or claiming new axes.
        #  line - Graph-local waveform name.
        #  record - Saved mapping, style overrides and legend state.
        #  traces - Archive ID to Trace map.
        set pen [dict get $record pen]
        if {![regexp {^line[1-9][0-9]*$} $line] || ![regexp {^auto[1-9][0-9]*$} $pen]} {
            error "Invalid saved waveform or pen"
        }
        set x [dict get $traces [dict get $record x]]
        set y [dict get $traces [dict get $record y]]
        set coords [my WaveformCoordinates [$x getVector] [$y getVector] $y]
        set mapping {}
        if {[my configure -type] eq {graph}} {
            set track [dict get $record track]
            if {$track ni [$Graph track order]} {error "Invalid waveform track '$track'"}
            set mapping [list -track $track -decimate auto]
            foreach dim {x y} {
                set axis [dict get $record map$dim]
                if {![dict exists [my GridAxes $track $dim] $axis]} {error "Invalid $dim mapping for '$line'"}
                lappend mapping -map$dim $axis
            }
        }
        foreach key [dict get $record manual] {
            if {$key ni {x y xvector}} {error "Invalid waveform policy '$key'"}
            dict set ManualMappings $line $key 1
        }
        set edits [dict get $record edits]
        foreach key [dict keys $edits] {
            if {$key ni {label color linewidth dashes symbol pixels outline fill paraminterpolation
                    datacoordinates angleunits cdataformat z0}} {error "Invalid waveform edit '$key'"}
        }
        if {[dict getdef $edits symbol none] ni {none circle square triangle diamond plus cross arrow splus scross}} {
            error "Invalid waveform symbol"
        }
        set label [TraceLabel $y [my configure -tracelabelformat]]
        $Graph pen create $pen {*}[my AutoPenStyle $pen]
        $Graph element create $line -label $label {*}$coords -pen $pen {*}$mapping
        if {[dict size $edits]} {
            # The new pen is exclusive. Avoid enumerating every previous line for every style.
            lassign [my PrepareWaveformEdit $line $edits [dict create $pen 1]] unused style changes fields
            if {[dict size $style]} {$Graph pen configure $pen {*}$style}
            if {[dict size $changes]} {$Graph element configure $line {*}$changes}
            if {[llength $fields]} {dict set WaveformOverrides $line [lsort $fields]}
        }
        set legend [dict get $record legend]
        if {$legend ni {normal active hidden}} {error "Invalid legend state"}
        if {$legend ne {normal}} {$Graphtoolbar legend state $line $legend}
    }
    method NavigationSnapshot {} {
        # A deleted axis can remain in RBC history until the next pop. Keep surviving parts of each step.
        set history [$Graphtoolbar history get]
        if {![llength $history]} {return {}}
        set axes [$Graphtoolbar view get]
        set result {}
        foreach step $history {
            set live {}
            dict for {axis range} $step {
                if {[dict exists $axes $axis]} {dict set live $axis $range}
            }
            if {[dict size $live]} {lappend result $live}
        }
        return $result
    }
    method RestoreNavigation {history} {
        # Refill the public toolbar stack oldest first before mapping the window.
        #  history - Newest-first list of complete, possibly axis-local snapshots.
        if {![llength $history]} {return}
        set current [$Graphtoolbar view get]
        set touched {}
        try {
            foreach step [lreverse $history] {
                if {![dict size $step]} {error "Empty navigation step"}
                dict for {axis range} $step {
                    if {![dict exists $current $axis]} {error "Unknown history axis '$axis'"}
                    # history push omits unchanged axes. A round trip can revisit the current
                    # limits, so temporarily distinguish those axes without adding a view change.
                    set upper [dict get $range -max]
                    set live [$Graph axis cget $axis -max]
                    if {$upper eq $live || ($upper ne {} && $live ne {} && $upper == $live)} {
                        dict set touched $axis [dict get $current $axis]
                        $Graph axis configure $axis -logscale 0 -min {} -max [expr {$upper eq {} ? 1 : {}}]
                    }
                }
                $Graphtoolbar history push $step
            }
        } finally {
            dict for {axis range} $touched {
                $Graph axis configure $axis {*}$range
            }
        }
    }
    method restorePlot {state traces {runner {}}} {
        # Populate a fresh plot exactly once without navigating the notebook or executing user scripts.
        #  state - Versioned plot snapshot.
        #  traces - Restored model traces indexed by archive ID.
        #  runner - Trusted script runner supplied by the current Session.
        if {[dict get $state version] ne {1} || [dict get $state type] ne [my configure -type]} {
            error "Incompatible plot snapshot"
        }
        if {[dict exists $state preferences]} {
            set options [dict get $state preferences]
            foreach key [dict keys $options] {
                if {![dict exists $GraphPreferences $key] || $key eq {-renderer}} {error "Invalid plot option '$key'"}
            }
            my ApplyOptions $options initial
        }
        if {[my configure -type] eq {graph}} {
            my RestoreTracks $state
        } else {
            foreach axis {x x2 y y2} {
                set range [dict get $state view $axis]
                $Graph axis configure $axis -min [dict get $range -min] -max [dict get $range -max] \
                        -logscale [dict get $range -logscale]
            }
        }
        dict for {line record} [dict get $state lines] {
            my RestoreLine $line $record $traces
        }
        my RestoreNavigation [dict getdef $state history {}]
        if {[dict exists $state crosshairs]} {
            set settings [dict get $state crosshairs]
            set current [$Graphtoolbar crosshairs get]
            dict for {key value} $settings {
                if {![dict exists $current $key]} {error "Invalid crosshair field '$key'"}
            }
            $Graphtoolbar crosshairs set $settings
        }
        if {[dict exists $state offset] && [my configure -type] eq {graph}} {
            set SavedOffset [dict get $state offset]
        }
        if {[dict exists $state measurements]} {
            [my cursors] restoreSession [dict get $state measurements] $runner
        }
        my SelectionChanged
        my WaveformsChanged
    }

    ### Selection
    method SelectionChanged {} {
        # Reconcile queued legend changes and waveform removal with the current selection.
        # Activation changes the highlight only. A hidden line can also become visible on selection.
        set state [my legendState]
        set hidden [dict get $state hidden]
        if {$hidden ne $HiddenWaveforms} {
            set HiddenWaveforms $hidden
            my QueueCursorLabels
        }
        set current [dict get $state selection]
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
            return -code error {No active waveform drag}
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
        $label configure -text "Move $count $noun to [dict get [my trackLabels] $track]"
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
