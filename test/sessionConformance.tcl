# Session persistence inventory. Compare the public interface, never the serializer's own output.
namespace eval ::workspaceTest {
    variable inventory {
        persistent {
            {plot focused} {panel focused} {session clickselect} {session context} {session inspector} {session propertytarget}
            {session propertyactive} {session propertycolumn property} {data filter} {data sort}
            {data selected} {data focus} {data expanded sample.csv} {data columns} {data column type}
            {data column axis -autowidth} {prefs get -key dataGroupByType} {prefs get -key dataShowHeadings}
            {prefs get -key cursorDigits} {cursor table tabs} {cursor table current}
            {view crosshairs {Plot 1}} {view crosshairs {Plot 2}} {editor selection} {editor cursor}
            {editor searchdraft} {console draft} {log filter}
        }
        optional {transcript commands entries selection}
        local {theme renderer confirmations sessionIncludeHistory}
        transient {recording evaluation callbacks drags undo propertyDraft}
    }
    proc capture {} {
        variable inventory
        update
        set state {}
        foreach query [dict get $inventory persistent] {
            lassign $query group
            dict set state $query [::app::$group {*}[lrange $query 1 end]]
        }
        set sheet [[::app::widget cursorTable] subwidget table]
        dict set state width [$sheet width 0]
        dict set state selection [$sheet curselection]
        dict set state rename [$::app::session sourceRenameEnabled [::app::sourceObject sample.csv]]
        return $state
    }
}

foreach storage {linked snapshot} {
    test sessionContinuity-$storage.1 {inherited Smith and polar interpretation survives a fresh profile} \
            -constraints displayAvailable -setup {
        ::app::setup
        set path [makeFile {} charts.sts]
    } -body {
        ::app::data open [makeFile "theta,r,z\n90,0.5,75 0\n180,0.2,50 0" charts.csv]
        ::app::prefs set -smithZ0 75 -smithDataFormat impedance -polarDataCoordinates polar \
                -polarAngleUnits degrees -phaseUnits radians
        set p [::app::plot add -type polar]
        set s [::app::plot add -type smith]
        set a [::app::waveform add $p {charts.csv r}]
        set b [::app::waveform add $s {charts.csv z}]
        set c [::app::cursor add $s -waveform $b -index 0]
        set before [::app::cursor values $s $c]
        ::app::session save $path -storage $storage
        ::app::cleanup
        ::app::setup false -noconfig -session $path
        set after [::app::cursor values $s $c]
        set wave [::app::waveform info $p $a]
        list [expr {$before eq $after}] [dict get $after resistance] [dict get $after dataFormat] \
                [dict get $wave datacoordinates] [dict get $wave angleunits] [::app::prefs get -key phaseUnits]
    } -cleanup {
        ::app::cleanup
        removeFile charts.csv
        removeFile charts.sts
    } -result {1 75.0 impedance polar degrees radians}

    test sessionContinuity-$storage.2 {independent sheet, Inspector, console and editor navigation round trip} \
            -constraints displayAvailable -setup {
        set session [::app::setup]
        set path [makeFile {} workspace.sts]
    } -body {
        ::app::prefs set -dataGroupByType false -dataShowHeadings false -cursorDigits 6
        ::app::openSample
        set p {Plot 1}
        set q [::app::plot add -type graph]
        foreach plot [list $p $q] {
            set w [::app::waveform add $plot {sample.csv signal}]
            ::app::cursor add $plot -waveform $w -x 2
        }
        ::app::view crosshairs $p -mode closest -halo 29 -hide true -single false
        ::app::view crosshairs $q -mode disabled
        ::app::session clickselect true
        ::app::data expand
        ::app::data select {{sample.csv signal}}
        ::app::data focus {sample.csv signal}
        ::app::data filter -enabled true -pattern sig*
        ::app::data sort -column length -direction descending
        ::app::data columns {name type axis}
        ::app::data column type -width 213 -minwidth 50 -anchor e
        $session sourceRenameEnabled [::app::sourceObject sample.csv] 0
        ::app::session properties waveform $p line1
        ::app::session propertyactivate color
        ::app::session propertycolumn property -width 178
        ::app::panel show {Script editor}
        ::app::editor set [string repeat "set ans 42\n" 200]
        ::app::editor select 1.0 1.3
        ::app::editor search replace
        ::app::editor searchdraft -pattern {a[b} -replacement {$x} -regexp true
        ::app::session context evaluator
        ::app::console draft {error neverSubmitted}
        ::app::log filter -level notice -category user
        ::app::panel show {Cursor measurements}
        ::app::cursor table move $q before $p
        ::app::cursor table select $q
        ::app::plot focus $p
        update
        set sheet [[::app::widget cursorTable] subwidget table]
        $sheet width 0 -197
        $sheet selection set [[::app::widget cursorTable] cellIndex x cursor1]
        ::app::editor view y moveto 0.4
        set before [::workspaceTest::capture]
        ::app::session save $path -storage $storage
        ::app::cleanup
        ::app::setup false -noconfig -session $path
        set after [::workspaceTest::capture]
        set differences {}
        dict for {key value} $before {
            if {[dict get $after $key] ne $value} {lappend differences $key $value [dict get $after $key]}
        }
        list $differences [expr {abs([lindex [::app::editor view y] 0]-0.4)<0.02}]
    } -cleanup {
        ::app::cleanup
        removeFile workspace.sts
        removeFile sample.csv
    } -result {{} 1}
}

test sessionContinuity-privacy.1 {opt-in history is inert and does not opt the next window in} \
        -constraints displayAvailable -setup {
    ::app::setup
    set before [interp slaves]
    set archive [::spicetracesurfer::SessionFile new [makeFile {} history.sts]]
} -body {
    ::app::console draft {expr {23 * 19}}
    ::app::console submit
    ::tkcon::EvalSlave history add {set ::unexpectedHistory 1}
    ::app::console draft {set ::unexpectedDraft 1}
    ::app::log show
    update
    set sash [::app::log sashpos 100]
    ::app::log notice {retained notice}
    ::app::log filter -category user
    ::app::log selection [list [dict get [lindex [::app::log entries -category user] end] id]]
    set path [$archive path]
    ::app::session save $path
    set result {}
    set state [dict get [$archive inspect] layout workspace]
    foreach key [dict get $::workspaceTest::inventory optional] {lappend result [dict exists $state $key]}
    ::app::prefs set -sessionIncludeHistory true
    ::app::session save
    set state [dict get [$archive inspect] layout workspace]
    foreach key [dict get $::workspaceTest::inventory optional] {lappend result [dict exists $state $key]}
    ::app::session open $path
    set peer [lindex [lmap i [interp slaves] {if {$i in $before} continue; set i}] 0]
    lappend result {*}[$peer eval {
        set entry [lindex [::app::log entries -category user] end]
        list [dict get $entry message] [expr {[::app::log selection] eq [dict get $entry id]}] \
                [string match *437* [::app::console text]] [::app::console draft] \
                [expr {{set ::unexpectedHistory 1} in [dict values [::app::console history]]}] \
                [info exists ::unexpectedHistory] [info exists ::unexpectedDraft]
    }]
    lappend result [expr {abs([$peer eval {::app::log sashpos}] - $sash) < 3}]
    $peer eval {::app::session save}
    lappend result [dict exists [$archive inspect] layout workspace transcript]
    set result
} -cleanup {
    if {[info exists peer] && [interp exists $peer]} {$peer eval {::app::session close -force}}
    update
    ::app::cleanup
    $archive destroy
    removeFile history.sts
} -result {0 0 0 0 1 1 1 1 {retained notice} 1 1 {set ::unexpectedDraft 1} 1 0 0 1 0}

test sessionContinuity-privacy.2 {global defaults, pending drafts and one-save history overrides} \
        -constraints displayAvailable -setup {
    set dir [makeDirectory historyPrefs]
    set session [::app::setup false -configdir $dir]
    set archive [::spicetracesurfer::SessionFile new [makeFile {} preferences.sts]]
} -body {
    set path [$archive path]
    set result [list [::app::prefs get -key sessionIncludeHistory] \
            [catch {.app.mainMenu.file index {Include Console and Activity History}}]]
    ::app::prefs show
    .app.preferences.container.notebook.general.sessionIncludeHistory invoke
    $archive save $session
    lappend result [dict exists [$archive inspect] layout workspace transcript]
    .app.preferences.container.buttons.file.menu invoke {Save as defaults}
    ::app::prefs hide
    $archive save $session -storage snapshot
    set state [dict get [$archive inspect] layout workspace]
    lappend result [dict exists $state transcript] [dict exists $state preferences sessionIncludeHistory]
    ::app::cleanup
    ::app::setup false -configdir $dir -session $path
    lappend result [::app::prefs get -key sessionIncludeHistory]
    ::app::session save -history false
    lappend result [dict exists [$archive inspect] layout workspace transcript]
    ::app::session save
    lappend result [dict exists [$archive inspect] layout workspace transcript]
    ::app::prefs reset
    ::app::session saveas $path -storage linked -history true
    lappend result [dict exists [$archive inspect] layout workspace transcript]
    ::app::session save
    lappend result [dict exists [$archive inspect] layout workspace transcript]
} -cleanup {
    ::app::cleanup
    $archive destroy
    removeFile preferences.sts
    removeDirectory $dir
} -result {false 1 0 1 0 true 0 1 1 0}

test sessionContinuity-scroll.1 {restore the track viewport independently of axis zoom} \
        -constraints displayAvailable -setup {
    ::app::setup
    set path [makeFile {} tracks.sts]
    set p {Plot 1}
} -body {
    ::app::track add $p
    ::app::prefs set -trackScroll true
    foreach t {track1 track2} {::app::track configure $p $t -height 900}
    update
    ::app::track view $p moveto 0.25
    update
    set first [lindex [::app::track view $p] 0]
    ::app::session saveas $path -history false
    ::app::cleanup
    ::app::setup false -noconfig -session $path
    set restored [lindex [::app::track view $p] 0]
    expr {$first > 0 && abs($first - $restored) < 0.01}
} -cleanup {
    ::app::cleanup
    removeFile tracks.sts
} -result 1

test sessionContinuity-policy.1 {archive data cannot set host policy, enable recording or reveal a hidden Inspector} \
        -constraints displayAvailable -setup {
    set session [::app::setup]
    set archive [::spicetracesurfer::SessionFile new [makeFile {} policy.sts]]
} -body {
    set theme [::app::prefs get -key theme]
    ::app::session properties plot {Plot 1}
    ::app::panel hide Inspector
    ::app::record start
    ::app::session clickselect true
    $archive save $session
    ::app::cleanup
    set original [$archive inspect]
    set result {}
    foreach part {policy legacy} {
        set data $original
        if {$part eq {policy}} {
            dict set data layout workspace preferences theme plan9
            dict set data layout workspace preferences confirmSessionClose false
            dict set data layout workspace preferences plotRenderer bogus
            dict set data layout workspace recording true
            dict set data layout workspace context {set ::unexpectedContext 1}
        } else {
            dict unset data layout workspace
            dict for {frame plot} [dict get $data layout plots contents] {
                dict unset data layout plots contents $frame crosshairs
            }
            dict for {frame doc} [dict get $data layout editor documents] {
                dict unset data layout editor documents $frame view
            }
        }
        set path [makeFile $data policy.txt]
        file delete [$archive path]
        zipfs lmkzip [$archive path] [list $path manifest.tcldict]
        ::app::setup false -noconfig -session [$archive path]
        lappend result [expr {[::app::prefs get -key theme] eq $theme && [::app::prefs get -key confirmSessionClose]}] \
                [::app::record status] [::app::session clickselect] [::app::session propertytarget] \
                [dict get [::app::panel info Inspector] state] [::app::session context] [info exists ::unexpectedContext]
        ::app::cleanup
    }
    set result
} -cleanup {
    if {[info commands ::app::session] ne {}} {::app::cleanup}
    $archive destroy
    removeFile policy.sts
    removeFile policy.txt
} -result {1 0 1 {plot {Plot 1}} hidden app 0 1 0 0 {} hidden app 0}
