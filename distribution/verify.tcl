# Run with the staged static tclsh, without a display or developer packages.
package require Tcl 9.1
set lib [file normalize prefix/lib]
set auto_path [list $lib [info library]]
set native {}
foreach name {argparse rbc-tk9 tclmeasure tclsimrawreader tcl-csv TkTable} {
    set channel [open [file join $name stage-library.txt] r]
    lassign [gets $channel] package version library
    close $channel
    set dir [file join $lib $package$version]
    if {([file extension $library] ne [info sharedlibextension]) ||\
            ![file isfile [file join $dir $library]] || ![file isfile [file join $dir pkgIndex.tcl]]} {
        return -code error "Missing shared library or package index for $name"
    }
    dict set native $package [file join $dir $library]
}
package require spicetracesurfer
package require textutil::adjust
package require logger 0.9.5
foreach name {argparse rbc tclmeasure tclsimrawreader tclcsv} {
    set path [dict get $native $name]
    if {[lsearch -index 0 -exact [info loaded] $path] < 0} {
        return -code error "Expected a native package loaded from $path, got [info loaded]"
    }
}
puts {Staged model and native packages verified}
