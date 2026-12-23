# Embedded wish startup script. Tk_Main runs the event loop after this returns.
wm withdraw .

namespace eval ::standalone {
    variable root [file dirname [info script]]

    proc start {} {
        variable root
        set ::auto_path [list [file join $root lib] [info library] $::tk_library]
        foreach path [::tcl::tm::path list] {
            ::tcl::tm::path remove $path
        }
        ::tcl::tm::roots [list $root]
        package require spicetracesurfer
        ::spicetracesurfer::launchGui
    }

    proc check {} {
        variable root
        start
        update idletasks
        if {![llength [::app::plot list]]} {
            error "No initial plot"
        }
        foreach path [list [info library] $::tk_library $::spicetracesurfer::packageDir] {
            if {![string match "$root/*" $path]} {
                error "Unexpected external library $path"
            }
        }
        foreach name {Argparse Rbc Tclcsv Tclmeasure Tclsimrawreader Tktable} {
            set match [lsearch -inline -index 1 -exact [info loaded] $name]
            if {![string match "$root/lib/*" [lindex $match 0]]} {
                error "Expected $name inside $root/lib, got [info loaded]"
            }
        }
    }
}

if {$argc == 1 && [lindex $argv 0] eq {--self-test}} {
    # Windows wish may have no standard channels. Never overwrite an existing file.
    if {[catch {open self-test.log {WRONLY CREAT EXCL}} log]} {
        exit 1
    }
    chan configure $log -translation lf -encoding utf-8
    if {[catch {::standalone::check} message options]} {
        puts $log [dict get $options -errorinfo]
        close $log
        exit 1
    }
    puts $log "SpiceTraceSurfer image OK"
    close $log
    exit 0
}
::standalone::start
