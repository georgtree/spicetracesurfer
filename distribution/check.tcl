# A mounted ZIP lets us catch accidental dependencies on the source checkout.
proc checkStage {} {
    global auto_path
    wm withdraw .
    set lib [file normalize prefix/lib]
    zipfs mkzip ../.busy/probe.zip $lib $lib
    set mount [zipfs mount ../.busy/probe.zip /stage]
    set auto_path [list $mount [info library] $::tk_library]
    package require spicetracesurfer
    ::spicetracesurfer::launchGui -noconfig
    update idletasks
    ::app::log notice {Staged activity probe}
    if {[dict get [lindex [::app::log entries -category user -limit 1] 0] message] ne {Staged activity probe}} {
        return -code error {Activity history unavailable in staged application}
    }
    if {![llength [::app::plot list]]} {
        return -code error {Missing initial plot}
    }
    foreach name {Argparse Rbc Tclcsv Tclmeasure Tclsimrawreader Tktable} {
        set match [lsearch -inline -index 1 -exact [info loaded] $name]
        if {![string match "$mount/*" [lindex $match 0]]} {
            return -code error "Expected native $name in $mount, got [info loaded]"
        }
    }
}

# A GUI wish on Windows may have no standard channels. Never open a modal
# error dialog during automated testing.
set log [open logs/check.log w]
if {[catch {checkStage} message options]} {
    puts $log [dict get $options -errorinfo]
    close $log
    exit 1
}
puts $log {Staged session and six native extensions loaded from ZIP}
close $log
exit 0
