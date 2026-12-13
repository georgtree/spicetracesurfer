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


oo::configurable create ::spicetracesurfer::gui::Session {
    variable widgetsPaths
    variable CalculationDataSource
    variable FileDataSources
    variable FileDataSourcesId
    variable DragTag
    variable DragState
    variable DragThreshold

    constructor {path} {
        namespace import ::splitlayout::splitlayout
        namespace import ::rbc::graphtoolbar::graphtoolbar
        set widgetsPaths(topWinPath) $path
        wm title $widgetsPaths(topWinPath) {SpaceTraceSurfer}
        set DragThreshold 5
        my CreateMenu
        my CreateTopLayout
        my InitializeTraceDrag

        wm protocol $widgetsPaths(topWinPath) WM_DELETE_WINDOW [list [self] destroy]
    }
    destructor {
        if {[winfo exists $widgetsPaths(topWinPath)]} {
            destroy $widgetsPaths(topWinPath)
        }
        foreach event [bind $DragTag] {
            bind $DragTag $event {}
        }
    }
    method Close {} {
        my destroy
    }
    method CreateMenu {} {
        set widgetsPaths(menubarPath) [menu [string trimright $widgetsPaths(topWinPath) .].menubar -tearoff 0]
        set fileMenu [menu $widgetsPaths(menubarPath).file -tearoff 0]

        $widgetsPaths(menubarPath) add cascade -label File -underline 0 -menu $fileMenu
        $fileMenu add command -label "Open raw..." -underline 0\
                -command [namespace code {my CreateDataSource -filetype raw file}]
        $fileMenu add command -label "Open CSV..." -underline 0\
                -command [namespace code {my CreateDataSource -filetype csv file}]
        $fileMenu add command -label "Close session" -underline 0 -command [namespace code {my Close}]

        $widgetsPaths(topWinPath) configure -menu $widgetsPaths(menubarPath)
        set FileDataSourcesId 0
    }
    method CreateTopLayout {} {
        set widgetsPaths(topLayoutManagerPath) [splitlayout [string trimright $widgetsPaths(topWinPath) .].topLayout\
                                                        -width 800 -height 600 -opaqueresize false\
                                                        -draghandles true -showstructure true\
                                                        -tooltips true -lockbuttonmode outer]
        set manager $widgetsPaths(topLayoutManagerPath)
        pack $manager -fill both -expand 1
        set rootNode [$manager root]
        lassign [$manager split $rootNode -orient horizontal -ratio 0.2] leftNode rightNode
        $manager constraints $leftNode -nodestroy yes
        $manager header $leftNode -closeaction hide
        $manager header  $leftNode -title Waveforms
        $manager constraints $rightNode -nodestroy yes
        lassign [$manager split $rightNode -orient vertical -ratio 0.8] topRightNode bottomRightNode

        set leftNodeFrame [$manager frame $leftNode]
        set widgetsPaths(dataPanel) [::spicetracesurfer::gui::DataPanel $leftNodeFrame.dataPanel]
        pack $widgetsPaths(dataPanel) -expand 1 -fill both

        set topRightNodeFrame [$manager frame $topRightNode]
        set widgetsPaths(plotsPanel) [::spicetracesurfer::gui::PlotsPanel $topRightNodeFrame.plotsPanel]
        pack $widgetsPaths(plotsPanel) -expand 1 -fill both

        set bottomRightNodeFrame [$manager frame $bottomRightNode]
        ::tkcon::Embed $bottomRightNodeFrame.console
        pack $bottomRightNodeFrame.console -fill both -expand 1
        
        $widgetsPaths(plotsPanel) getGraphs
    }
    method GenerateFileDataSourceId {} {
        set id dataSource$FileDataSourcesId
        incr FileDataSourcesId
        return $id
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
            set dataSource [::spicetracesurfer::DataSource new [my GenerateFileDataSourceId] file -filepath $filePath\
                             -filetype [dict get $arguments filetype]]
            dict append DatasSources [$dataSource configure -name] $dataSource
            $widgetsPaths(dataPanel) addDataSource $dataSource
        }
    }
    method InitializeTraceDrag {} {
        set treeview [$widgetsPaths(dataPanel) subwidget treeview]
        set DragTag [info object namespace [self]]::drag
        set tags [bindtags $treeview]
        set index [lsearch -exact $tags Treeview]
        bindtags $treeview [linsert $tags $index $DragTag]

        bind $DragTag <ButtonPress-1> [namespace code {my DragPress %x %y %X %Y}]
        bind $DragTag <B1-Motion> [namespace code {my DragMotion %X %Y}]
        bind $DragTag <ButtonRelease-1> [namespace code {my DragRelease %X %Y}]
        bind $DragTag <Escape> [namespace code {my DragCancel}]
    }
    method DragPress {x y X Y} {
        set DragState {}
        if {[$widgetsPaths(dataPanel) treeview identify region $x $y] ni {tree cell}} {
            return
        }
        set item [$widgetsPaths(dataPanel) treeview identify item $x $y]
        if {$item eq {}} {
            return
        }
        set trace [$widgetsPaths(dataPanel) getTrace $item]
        if {$trace eq {}} {
            return
        }
        set DragState [dict create state pending item $item trace $trace startX $X startY $Y]
    }
    method DragMotion {X Y} {
        if {$DragState eq {}} {
            return
        }
        if {[dict get $DragState state] eq {pending}} {
            set dx [expr {abs($X - [dict get $DragState startX])}]
            set dy [expr {abs($Y - [dict get $DragState startY])}]
            if {max($dx,$dy) < $DragThreshold} {
                return
            }
            my DragStart
        }
        my DragUpdate $X $Y
        return -code break
    }
    method DragStart {} {
        dict set DragState state dragging
        dict set DragState cursor [$widgetsPaths(dataPanel) treeview cget -cursor]

        $widgetsPaths(dataPanel) treeview configure -cursor hand2
    }
    method DragUpdate {X Y} {
        set target [my FindDropTarget $X $Y]
        dict set DragState target $target
        if {$target eq {}} {
            $widgetsPaths(dataPanel) treeview configure -cursor X_cursor
        } else {
            $widgetsPaths(dataPanel) treeview configure -cursor plus
        }
    }
    method FindDropTarget {X Y} {
        set target [winfo containing -displayof [$widgetsPaths(dataPanel) subwidget treeview] $X $Y]
        if {$target eq {}} {
            return
        }
        if {{traceDropTarget} in [bindtags $target]} {
            return $target
        } else {
            return
        }
    }
    method DragRelease {X Y} {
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
                $widgetsPaths(plotsPanel) addTraceFromDrag [dict get $DragState trace] $target
            }
        } finally {
            my DragCancel
        }
    }
    method DragCancel {} {
        if {[dict exists $DragState cursor]} {
            $widgetsPaths(dataPanel) treeview configure -cursor [dict get $DragState cursor]
        }
        set DragState {}
    }
}

oo::configurable create ::spicetracesurfer::gui::DataPanel {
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
    variable TreeviewHierarchy
    initialize {
        variable ColumnsNames
        const ColumnsNames [dict create datasourcetype {Data source type} tracetype {Trace type}\
                                    tracenumtype {Trace numerical type} tracelength {Trace length} axis {Axis}]
    }
    constructor {args} {
        classvariable ColumnsNames
        set arguments [argparse -inline -pfirst {
            path
        }]
        set frameName [dict get $arguments path]
        ttk::frame $frameName

        set Subwidgets(toolbarFrame) [ttk::frame $frameName.toolbarFr]
        set Subwidgets(toolbarButton1) [ttk::button $Subwidgets(toolbarFrame).button1 -text 1]
        set Subwidgets(treeview) [ttk::treeview $frameName.treeview -columns [dict keys $ColumnsNames]]
        dict for {columnId columnLabel} $ColumnsNames {
            $Subwidgets(treeview) heading $columnId -text $columnLabel
            $Subwidgets(treeview) column $columnId -width 20
        }

        pack $Subwidgets(toolbarFrame) -side top -fill x
        pack $Subwidgets(toolbarButton1) -side left
        pack $Subwidgets(treeview) -side top -after $Subwidgets(toolbarFrame) -fill both -expand yes
        # Finish construction of the megawidget command.
        rename ::$frameName ::$frameName.fr
        rename [self] ::$frameName
        bind $frameName <Destroy> +[list [self] destroy]
    }
    method addDataSource {source} {
        set sourceName [$source configure -name]
        $Subwidgets(treeview) insert {} end -id $source -text $sourceName -tags {object source}
        $Subwidgets(treeview) set $source datasourcetype [$source configure -type]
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
        $Subwidgets(treeview) set $trace tracetype [$trace configure -type]\
                tracenumtype [$trace configure -numtype] tracelength [$trace configure -length]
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

    }

}

oo::configurable create ::spicetracesurfer::gui::PlotsPanel {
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
    constructor {args} {
        set arguments [argparse -inline -pfirst {
            path
        }]
        namespace import ::rbc::graphtoolbar::graphtoolbar
        set frameName [dict get $arguments path]
        ttk::frame $frameName
        set Subwidgets(layoutManager) [::splitlayout::splitlayout $frameName.topLayout -width 800 -height 600\
                                               -opaqueresize false -draghandles true -showstructure true -tooltips true\
                                               -lockbuttonmode outer -protectlastpane true]
        $Subwidgets(layoutManager) configure -tabaddcommand [namespace code {my AddTabButton}]
        my AddOrdinaryGraph {} {} [$Subwidgets(layoutManager) frame [$Subwidgets(layoutManager) root]]
        my addTab
        set PlotWindowCount 0
        $Subwidgets(layoutManager) configure -addpanechoicescommand [namespace code {my PaneChoices}]
        #bind $Subwidgets(layoutManager) <<SplitlayoutChanged>> [namespace code {my LayoutChanged %d}]
        pack $Subwidgets(layoutManager) -side top -fill both -expand yes
        # Finish construction of the megawidget command.
        rename ::$frameName ::$frameName.fr
        rename [self] ::$frameName
        bind $frameName <Destroy> +[list [self] destroy]
    }
    method addTab {{tabname Tab0}} {
        $Subwidgets(layoutManager) addtab $tabname
    }
    method LayoutChanged {change} {
        # The caller populates restored frames from its saved application data.
        if {[dict get $change operation] eq {addtab}} {
            set page [dict get $change page]
            puts $page
            set root [$Subwidgets(layoutManager) root $page]
            puts $root
            set rootFrame [$Subwidgets(layoutManager) frame $root]
            my AddOrdinaryGraph $Subwidgets(layoutManager) $root $rootFrame
        }

    }
    method AddTabButton {args} {
        set titles [lmap page [$Subwidgets(layoutManager) tabs] {
            $Subwidgets(layoutManager) tabtitle $page
        }]
        set page [$Subwidgets(layoutManager) addtab [::spicetracesurfer::gui::NameGenerator nextName $titles {Tab }]]
        set leaf [$Subwidgets(layoutManager) root $page]
        if {$leaf eq {}} {
            set leaf [$Subwidgets(layoutManager) addleaf $page]
        }
        set frame [$Subwidgets(layoutManager) frame $leaf]
        my AddOrdinaryGraph $Subwidgets(layoutManager) $leaf $frame
        $Subwidgets(layoutManager) selecttab $page
        return $page
    }

    method PaneChoices {layout source target side} {
        return [list [dict create label {Ordinary graph} command [namespace code [list my AddOrdinaryGraph]]]\
                        [dict create label {Track graph} command [namespace code [list my AddTrackGraph]]]\
                        [dict create label {Polar graph} command [namespace code [list my AddPolarGraph]]]]
    }
    method AddTrackGraph {layout leaf frame} {
        set graph [graphtoolbar $frame.plotWin[incr PlotWindowCount] -width 300 -height 600 -type trackgraph\
                           -controlmode context -interactive]
        pack $graph -fill both -expand yes
        bindtags [$graph subwidget graph] [linsert [bindtags [$graph subwidget graph]] 0 traceDropTarget]
    }
    method AddOrdinaryGraph {layout leaf frame} {
        set graph [graphtoolbar $frame.plotWin[incr PlotWindowCount] -width 300 -height 600 -type graph\
                            -controlmode context -interactive]
        pack $graph -fill both -expand yes
        bindtags [$graph subwidget graph] [linsert [bindtags [$graph subwidget graph]] 0 traceDropTarget]
    }
    method AddPolarGraph {layout leaf frame} {
        set graph [graphtoolbar $frame.plotWin[incr PlotWindowCount] -width 300 -height 600 -type polar\
                           -controlmode context -interactive]
        pack $graph -fill both -expand yes
        bindtags [$graph subwidget graph] [linsert [bindtags [$graph subwidget graph]] 0 traceDropTarget]
    }
    method getGraphs {} {
        set content [$Subwidgets(layoutManager) contents]
        if {$content eq {}} {
            return
        }
        foreach widget $content {
            dict lappend graphs [$widget configure -type] $widget
        }
        return $graphs
    }
    method addTraceFromDrag {trace target} {
        set axis [$trace configure -axis]
        my addElement $axis $trace $target
    }
    method addElement {xTrace yTrace target} {
        set nElements [llength [$target element show]]
        set xVec [$xTrace getVector]
        set yVec [$yTrace getVector]
        $target element create line$nElements -x $xVec -y $yVec\
                {*}[::spicetracesurfer::gui::LineStyle generate $nElements]
    }
    destructor {

    }

}
