# Embedded wish startup script. Tk_Main runs the event loop after this returns.
wm withdraw .

namespace eval ::standalone {
    variable root [file dirname [info script]]

    proc start {args} {
        variable root
        set ::auto_path [list [file join $root lib] [info library] $::tk_library]
        foreach path [::tcl::tm::path list] {
            ::tcl::tm::path remove $path
        }
        ::tcl::tm::roots [list $root]
        package require spicetracesurfer
        ::spicetracesurfer::launchGui {*}$args
    }

    proc check {} {
        variable root
        start -noconfig
        update idletasks
        if {![llength [::app::plot list]]} {
            return -code error "No initial plot"
        }
        ::app::log notice {Image activity probe}
        set entry [lindex [::app::log entries -category user -limit 1] 0]
        if {[dict get $entry message] ne {Image activity probe}} {
            return -code error {Missing embedded activity logger}
        }
        foreach path [list [info library] $::tk_library $::spicetracesurfer::packageDir] {
            if {![string match "$root/*" $path]} {
                return -code error "Unexpected external library $path"
            }
        }
        foreach name {Argparse Rbc Tclcsv Tclmeasure Tclsimrawreader Tktable} {
            set match [lsearch -inline -index 1 -exact [info loaded] $name]
            if {![string match "$root/lib/*" [lindex $match 0]]} {
                return -code error "Expected $name inside $root/lib, got [info loaded]"
            }
        }
    }
}

if {($argc == 1) && ([lindex $argv 0] eq {--self-test})} {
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
if {$argv eq {--portable}} {
    ::standalone::start -configdir [file join [file dirname [info nameofexecutable]] SpiceTraceSurfer-data]
} elseif {$argv eq {--no-config}} {
    ::standalone::start -noconfig
} elseif {([llength $argv] == 2) && ([lindex $argv 0] eq {--config-dir}) &&\
                  ([lindex $argv 1] ni {{} --portable --no-config --config-dir --self-test})} {
    ::standalone::start -configdir [lindex $argv 1]
} elseif {[llength $argv] && ([lindex $argv 0] in {--portable --no-config --config-dir})} {
    return -code error {Usage: SpiceTraceSurfer [--portable | --no-config | --config-dir directory]}
} else {
    ::standalone::start
}
