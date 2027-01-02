# Sourced by sessionIntegration.test after its GUI fixtures and state readers.
# Each row is both a gesture inventory entry and two independently runnable tests.
namespace eval ::conformance {
    variable inventory [dict create]
    proc gesture {id fixture probe mutation interface drive} {
        variable inventory
        if {[dict exists $inventory $id]} {
            error "Duplicate recording gesture $id"
        }
        dict set inventory $id [dict create fixture $fixture probe $probe mutation $mutation interface $interface\
                                        drive $drive]
    }
    proc prepare {fixture} {
        ::app::setup
        switch -- $fixture {
            empty {}
            source {
                ::app::openSample
                ::app::data clear
                [::app::tree] focus {}
            }
            branch {
                ::app::data open $::app::fixture
                ::app::data expand -path ac_multiplot.raw
                ::app::data collapse -path {ac_multiplot.raw plot0}
                ::app::data select {{ac_multiplot.raw plot0}}
                ::app::data focus {ac_multiplot.raw plot0}
                focus -force [::app::tree]
            }
            wide {
                ::app::openSample
                ::app::data column name -width 1000
            }
            wave {
                ::app::openSample
                ::app::waveform add {Plot 1} {sample.csv signal}
                focus -force [::app::graph]
            }
            tabs {
                ::app::tab add
            }
            tracks {
                ::app::track add {Plot 1}
            }
            cursor {
                ::app::cursor add {Plot 1} -x 1
            }
            documents {
                ::app::panel show {Script editor}
                ::app::editor new
            }
            split {
                ::app::plot add -relative {Plot 1} -side right
            }
            property {
                ::app::session properties plot {Plot 1}
            }
            preferences {
                ::app::prefs show
                ::app::prefs page appearance
            }
            form {
                ::app::openSample
                ::app::waveform adddialog {Plot 1} {sample.csv signal}
            }
            log {
                ::app::log show
            }
            editor {
                ::app::panel show {Script editor}
                update
                focus -force [[::app::widget editor] subwidget text]
            }
            console {
                ::app::console finddraft -text {} -case 0 -regexp 0
                focus -force $::tkcon::PRIV(console)
            }
            default {
                error "Unknown fixture $fixture"
            }
        }
        update
    }
    proc observe {probe} {
        set p {Plot 1}
        switch -- $probe {
            rows {
                return [list [::app::data selected] [::app::data focus]]
            }
            branch {
                return [::app::data expanded {ac_multiplot.raw plot0}]
            }
            scroll {
                return [lindex [::app::data xview] 0]
            }
            sources {
                return [::app::data list]
            }
            inspector {
                return [::app::session inspector]
            }
            halo {
                return [::app::view crosshairs $p -halo]
            }
            preferences {
                return [list [::app::prefs page] [::app::prefs section] [::app::prefs filter -theme]]
            }
            form {
                return [list [::app::dialog filter] [::app::dialog draft]]
            }
            log {
                return [list [::app::log selection] [::app::log sashpos]]
            }
            filter {
                return [list [[[::app::widget dataPanel] subwidget filterMode] cget -text] [::app::menu posted]]
            }
            tab {
                return [::app::tab current]
            }
            pane {
                return [::app::plot list]
            }
            split {
                return [lmap w [::app::plot proportions $p] {format %.2f $w}]
            }
            legend {
                return [list [::app::waveform selected $p] [::app::waveform hidden $p]]
            }
            zoom {
                return [::app::view get $p]
            }
            cursors {
                return [lmap id [::app::cursor list $p] {
                    list $id [::app::cursor value $p $id waveform] [::app::cursor value $p $id x]
                }]
            }
            editor {
                set w [[::app::widget editor] subwidget text]
                return [list [::app::editor get] [::app::editor cursor] [$w tag ranges sel]]
            }
            console {
                return [::integration::consoleState $::tkcon::PRIV(console)]
            }
            sash {
                return [::app::track sashpos $p track1]
            }
            traces {
                return [::app::waveform list $p]
            }
            visible {
                return [::app::cursor value $p [lindex [::app::cursor list $p] 0] visible]
            }
            documents {
                return [list [::app::editor tabs] [::app::editor current]]
            }
            search {
                return [::app::editor searchdraft]
            }
            find {
                set box $::tkcon::PRIV(base).find
                return [list [::app::console finddraft] [winfo exists $box]\
                                [expr {[winfo exists $box] && [wm state $box] ne "withdrawn"}]]
            }
            width {
                return [::app::data column name -width]
            }
            default {
                error "Unknown replay probe $probe"
            }
        }
    }

    proc compare {stage expected actual} {
        foreach key [lsort -unique [concat [dict keys $expected] [dict keys $actual]]] {
            if {![dict exists $expected $key] || ![dict exists $actual $key] ||\
                        [dict get $expected $key] ne [dict get $actual $key]} {
                error "$stage mismatch for $key, expected [dict getdef $expected $key <absent>], got\
                               [dict getdef $actual $key <absent>]"
            }
        }
    }

    proc checkOperations {expected commands} {
        set operations [lmap cmd $commands {join [lrange $cmd 0 1] .}]
        if {$operations ne [list {*}$expected]} {
            error "Expected operations {$expected}, recorded {$commands}"
        }
    }
    proc run {id mode file} {
        variable inventory
        set row [dict get $inventory $id]
        set fixture [dict get $row fixture]
        set probe [dict get $row probe]
        set expected [dict get $row $mode]
        prepare $fixture
        set initial [::integration::sessionState]
        set before [observe $probe]
        ::app::record start -mode $mode
        apply [list {} [dict get $row drive] ::conformance]
        update
        set after [observe $probe]
        set captured [::integration::sessionState]
        if {$after eq $before} {
            error "Gesture did not change $probe ($before)"
        }
        set commands [::app::record stop]
        checkOperations $expected $commands
        ::app::record save $file -force true
        ::app::cleanup
        prepare $fixture
        compare fixture $initial [::integration::sessionState]
        compare fixture [dict create $probe $before] [dict create $probe [observe $probe]]
        uplevel #0 [list source -encoding utf-8 $file]
        update
        compare replay $captured [::integration::sessionState]
        # An interface-only gesture must leave the replay fixture untouched in mutation mode.
        set target $after
        if {![llength $expected]} {
            set target $before
        }
        compare replay [dict create $probe $target] [dict create $probe [observe $probe]]
    }
    # id, starting fixture, observable state, mutation operations, interface operations, native input
    gesture data-selection source rows {} {data.select data.focus} {
        set tree [::app::tree]
        set item [::app::sourceObject sample.csv]
        $tree selection set $item
        $tree focus $item
    }
    gesture data-branch branch branch data.expand data.expand {
        event generate [::app::tree] <Right>
    }
    gesture data-scroll wide scroll {} data.xview {
        set tree [::app::tree]
        $tree xview moveto 0.1
        $tree xview moveto 0.3
    }
    gesture data-rename source sources data.rename\
            {menu.post menu.close data.editname session.namedraft session.commitname} {
        set e [::app::edit [::app::sourceObject sample.csv]]
        $e delete 0 end
        $e insert 0 {Run λ [literal] $gain}
        event generate $e <Return>
    }
    gesture inspector-page empty inspector {} session.inspector {
        [::app::widget dataBook] select 1
    }
    gesture property-commit property halo view.crosshairs\
            {session.editproperty session.propertydraft session.commitproperty} {
        set ed [::app::widget properties]
        set e [$ed edit halo]
        $e delete 0 end
        $e insert 0 23
        $ed commit
    }
    gesture preferences-navigation preferences preferences {} {prefs.filter prefs.page prefs.section} {
        set nb .app.preferences.container.notebook
        $nb.appearance.theme filter dark
        $nb select $nb.plots
        update
        $nb.plots.sections select $nb.plots.sections.graph
    }
    gesture dialog-filter form form {} {dialog.filter dialog.draft} {
        set form [grab current .app]
        $form filter *signal*
        $form draft {{sample.csv signal}}
    }
    gesture activity-selection log log {} {log.selection log.sashpos} {
        set m [::app::widget topLayout]
        set log [$m frame [lindex [$m floating] 0]].log
        $log.entries selection set [lindex [$log.entries children {}] 0]
        update
        set y [$log.split sashpos 0]
        event generate $log.split <ButtonPress-1> -x 25 -y [expr {$y+1}]
        event generate $log.split <B1-Motion> -x 25 -y [expr {$y-24}]
        event generate $log.split <ButtonRelease-1> -x 25 -y [expr {$y-24}]
    }
    gesture menu-filter empty filter data.filter {menu.post menu.invoke} {
        [[::app::widget dataPanel] subwidget filterMode] invoke
        ::integration::menuKey End Return
    }
    gesture layout-tab empty tab tab.rename {tab.editname session.namedraft session.commitname} {
        set book [::app::layout]
        set e [$book edittab [$book selecttab]]
        $e insert end A
        event generate $e <Return>
    }
    gesture layout-pane empty pane plot.rename {plot.editname session.namedraft session.commitname} {
        set book [::app::layout]
        set e [$book editpane [$book locate [::app::graph]]]
        $e insert end B
        event generate $e <Return>
    }
    gesture layout-sash split split plot.proportions plot.proportions {
        set book [::app::layout]
        set pw [$book panedwindow [$book root]]
        set x [expr {[$pw sashpos 0]+1}]
        event generate $pw <ButtonPress-1> -x $x -y 20
        foreach delta {10 20 30} {
            event generate $pw <B1-Motion> -x [expr {$x+$delta}] -y 20
            update
        }
        event generate $pw <ButtonRelease-1> -x [expr {$x+30}] -y 20
    }
    gesture graph-legend wave legend {waveform.select waveform.hide} {waveform.select waveform.hide} {
        set g [::app::graph]
        foreach state {active hidden} {
            ::integration::clickGraph $g {*}[::integration::legendPoint $g line1]
        }
    }
    gesture graph-zoom wave zoom view.set view.set {
        set g [::app::graph]
        lassign [$g extents plotarea] left top width height
        set x [expr {$left+$width/4}]
        set y [expr {$top+$height/4}]
        event generate $g <ButtonPress-1> -x $x -y $y
        incr x [expr {$width/2}]
        incr y [expr {$height/2}]
        event generate $g <B1-Motion> -x $x -y $y
        update
        event generate $g <ButtonRelease-1> -x $x -y $y
    }
    gesture cursor-drag wave cursors {cursor.add cursor.move} {cursor.add cursor.move} {
        set g [::app::graph]
        set x [$g axis transform x 2]
        set y [$g axis transform [$g element cget line1 -mapy] 2]
        set to [$g axis transform x 2.5]
        event generate $g <Control-Shift-ButtonPress-1> -x $x -y $y
        event generate $g <ButtonRelease-1> -x $x -y $y
        update
        event generate $g <ButtonPress-1> -x $x -y $y
        event generate $g <B1-Motion> -x $to -y $y
        update
        event generate $g <ButtonRelease-1> -x $to -y $y
    }
    gesture editor-typing editor editor {} {editor.insert editor.delete editor.cursor editor.newline} {
        set t [[::app::widget editor] subwidget text]
        foreach key {a b c d BackSpace BackSpace Left Return} {
            event generate $t <KeyPress-$key>
            event generate $t <KeyRelease-$key>
            update
        }
    }
    gesture editor-selection editor editor {} {editor.insert editor.select} {
        set t [[::app::widget editor] subwidget text]
        $t insert insert {puts [$x]}
        $t tag add sel 1.0 1.4
        $t mark set insert 1.0
    }
    gesture editor-search editor search {} {editor.search editor.searchdraft editor.search} {
        set ed [::app::widget editor]
        event generate [$ed subwidget text] <Control-f>
        update
        set b [$ed subwidget search]
        $b.query insert end abc
        $b.flags.regexp invoke
        $b.close invoke
    }
    gesture console-typing console console {} {console.draft console.cursor console.select} {
        set w $::tkcon::PRIV(console)
        foreach key {a b c BackSpace} {event generate $w <KeyPress-$key>}
        $w mark set insert limit+1c
        $w tag add sel limit limit+1c
    }
    gesture console-submit console width data.column data.column {
        set w $::tkcon::PRIV(console)
        ::tkcon::Insert $w {data column name -width 147}
        event generate $w <<TkCon_Eval>>
    }
    gesture console-find console find {} {console.find console.finddraft console.find console.findclose} {
        ::tkcon::FindBox $::tkcon::PRIV(console)
        update
        set box $::tkcon::PRIV(base).find
        $box.e delete 0 end
        $box.e insert 0 -case
        $box.btn.fnd invoke
        $box.btn.dis invoke
    }
    gesture console-window-close console find {} {console.find console.finddraft console.findclose} {
        ::tkcon::FindBox $::tkcon::PRIV(console)
        update
        set box $::tkcon::PRIV(base).find
        $box.e insert end pending
        # Drive the same close path as the window manager, including Tk's default.
        set close [wm protocol $box WM_DELETE_WINDOW]
        if {$close eq {}} {destroy $box} else {uplevel #0 $close}
    }
    gesture layout-select tabs tab tab.select tab.select {
        set book [::app::layout]
        $book selecttab [lindex [$book tabs] 0]
    }
    gesture graph-track tracks sash {track.configure track.configure} {track.configure track.configure} {
        set g [::app::graph]
        set x [expr {[winfo width $g]/2}]
        set y [::app::track sashpos {Plot 1} track1]
        event generate $g <ButtonPress-1> -x $x -y $y
        event generate $g <B1-Motion> -x $x -y [expr {$y+20}]
        event generate $g <ButtonRelease-1> -x $x -y [expr {$y+20}]
    }
    gesture graph-crosshairs empty halo view.crosshairs view.crosshairs {
        [[::app::plotWindow] subwidget graphtoolbar] configure -crosshairsclosestopts {-halo 42 -interpolate no}
    }
    gesture data-drop source traces waveform.add {data.select data.focus waveform.add} {
        set g [::app::graph]
        set trace [[::app::sourceObject sample.csv] getTrace signal]
        ::app::drop $trace $g [expr {[winfo width $g]/2}] [expr {[winfo height $g]/2}]
    }
    gesture editor-tabs documents documents {} {editor.selecttab editor.movetab} {
        set book [[::app::widget editor] subwidget layoutManager]
        lassign [$book tabs] a b
        $book selecttab $a
        $book movetab $b -before $a
    }
    gesture menu-cursor cursor visible cursor.hide {menu.post menu.invoke} {
        ::integration::hideCursorsViaMenu [::app::graph]
    }
}

# Direct invocation prints the inventory without starting Tk or loading the application.
if {[file normalize [info script]] eq [file normalize $::argv0]} {
    puts [join {Gesture Fixture Probe Mutation Interface} \t]
    dict for {id row} $::conformance::inventory {
        set fields [lmap key {fixture probe mutation interface} {dict get $row $key}]
        puts [join [list $id {*}$fields] \t]
    }
    return
}
test conformance-inventory {required surfaces and declared public operations are present} -body {
    set surfaces {}
    dict for {id row} $::conformance::inventory {
        dict set surfaces [lindex [split $id -] 0] 1
        foreach field {fixture probe interface drive} {
            if {[string trim [dict get $row $field]] eq {}} {error "Missing $field for $id"}
        }
        foreach action [concat [dict get $row mutation] [dict get $row interface]] {
            lassign [split $action .] group operation
            if {($action ne "$group.$operation") ||\
                        ($operation ni [::spicetracesurfer::gui::commands::Operations $group])} {
                error "Unknown operation $action for $id"
            }
        }
    }
    list [lsort [dict keys $surfaces]] [dict size $::conformance::inventory]
} -result {{activity console cursor data dialog editor graph inspector layout menu preferences property} 29}

proc ::conformance::findMatches {w} {
    # Verbose tcltest output is inserted before the prompt between setup and body.
    # Keep the boundaries and text of every match relative to the editable input.
    return [lmap {first last} [$w tag ranges find] {
        list [$w count -chars limit $first] [$w count -chars limit $last] [$w get $first $last]
    }]
}

test conformance-find-lifecycle {window closure preserves highlights and reopens with one active observer}\
        -constraints displayAvailable -setup {
    ::conformance::prepare console
    set w $::tkcon::PRIV(console)
    set box $::tkcon::PRIV(base).find
    ::app::console draft {a unique test pattern}
    ::app::console find
    ::app::console find {unique test pattern}
    set matches [::conformance::findMatches $w]
    ::app::record start -mode interface
} -body {
    # Exercise a transcript shift even when the runner writes to a separate file.
    ::tkcon::EmbeddedPuts stdout {output before the prompt}
    ::app::console findclose -destroy
    set preserved [expr {$matches eq {{2 21 {unique test pattern}}} && $matches eq [::conformance::findMatches $w]}]
    ::tkcon::FindBox $w
    $box.btn.dis invoke
    set actions [::app::record stop]
    list $preserved $actions [$w tag ranges find] [regexp -all ConsoleFindDestroyed [bind $box <Destroy>]]
} -cleanup ::app::cleanup -result {1 {{console findclose -destroy} {console find} {console findclose}} {} 0}

test conformance-detectors {reject missing, repeated, reordered actions and different replay fields} -body {
    set expected {data.select data.focus}
    set errors {}
    foreach commands {
        {{data select A}}
        {{data select A} {data focus A} {data focus A}}
        {{data focus A} {data select A}}
    } {
        lappend errors [catch {::conformance::checkOperations $expected $commands}]
    }
    foreach state {{x 2} {x 1 y 2} {}} {
        lappend errors [catch {::conformance::compare replay {x 1} $state}]
    }
    set errors
} -result {1 1 1 1 1 1}

dict for {id row} $::conformance::inventory {
    foreach mode {mutation interface} {
        test conformance-$id-$mode "Native $id and saved $mode replay" -constraints displayAvailable -setup {
            set file [makeFile {} conformance-$id-$mode.tcl]
        } -body {
            ::conformance::run $id $mode $file
        } -cleanup {
            try {
                ::app::cleanup
            } finally {
                removeFile conformance-$id-$mode.tcl
            }
        } -result {}
    }
}
