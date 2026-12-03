namespace eval ::spicetracesurfer::gui {}


oo::configurable create ::spicetracesurfer::gui::Session {
    variable widgetsPaths
    variable CalculationDataSource
    variable FileDataSources
    variable FileDataSourcesId

    constructor {path} {
        namespace import ::splitlayout::splitlayout
        namespace import ::rbc::graphtoolbar::graphtoolbar
        set widgetsPaths(topWinPath) $path
        wm title $widgetsPaths(topWinPath) {SpaceTraceSurfer}
        my CreateMenu
        my CreateTopLayout

        wm protocol $widgetsPaths(topWinPath) WM_DELETE_WINDOW [list [self] destroy]
    }
    destructor {
        if {[winfo exists $widgetsPaths(topWinPath)]} {
            destroy $widgetsPaths(topWinPath)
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
    destructor {

    }

}
