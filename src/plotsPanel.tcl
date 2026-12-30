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
                    Forward live resizing to the nested splitlayout.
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
