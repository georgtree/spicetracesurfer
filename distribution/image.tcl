# Run in the stage build directory with its own Tcl shell.
package require Tcl 9.1
lassign $argv wish output
set here [file dirname [file normalize [info script]]]

source [file join $here audit.tcl]

proc addTree {filesVar directory target} {
    # Preserve relative names, including platform subdirectories in TclCSV.
    upvar 1 $filesVar files
    set base [file normalize $directory]
    if {![file isdirectory $base]} {
        return -code error "Missing runtime directory $base"
    }
    set start [expr {[string length $base] + 1}]
    foreach path [lsort [zipfs find $base]] {
        if {![file isfile $path] || [file extension $path] in {.a .lib .la .pdb .exp .o .obj}} {
            continue
        }
        set name [file join $target [string range $path $start end]]
        dict set files $name $path
    }
}

proc packageFiles {here runtime} {
    # lmkimg replaces the original archive. Retain both core libraries from wish.
    set files [dict create main.tcl [file join $here main.tcl] sources.lock sources.lock]
    foreach dir {tcl_library tk_library} {
        addTree files [file join $runtime $dir] $dir
    }
    addTree files prefix/lib/tcl9 tcl9
    addTree files prefix/licenses licenses
    foreach index [glob -directory prefix/lib */pkgIndex.tcl] {
        set dir [file dirname $index]
        set name [file tail $dir]
        # Some core installers also emit indexes for dynamically linked Tk.
        if {[regexp {^(tcl|tk)[0-9]+\.[0-9]+$} $name]} {
            continue
        }
        addTree files $dir lib/$name
    }
    foreach name {argparse rbc-tk9 tclmeasure tclsimrawreader tcl-csv TkTable} {
        set channel [open [file join $name stage-library.txt]]
        lassign [gets $channel] package version library
        close $channel
        set entry [file join lib $package$version $library]
        if {![dict exists $files $entry]} {
            return -code error "Missing staged library $entry"
        }
    }
    foreach pattern {lib/spicetracesurfer*/spicetracesurfer.tcl lib/spicetracesurfer*/src/scriptEditor.tcl\
                             lib/spicetracesurfer*/src/cursorScripts.tcl\
                             lib/spicetracesurfer*/src/cursorManager.tcl lib/spicetracesurfer*/src/cursorTable.tcl\
                             lib/spicetracesurfer*/src/toolbar.tcl lib/spicetracesurfer*/src/statusBar.tcl\
                             lib/spicetracesurfer*/src/activityLog.tcl lib/log/pkgIndex.tcl lib/log/logger.tcl\
                             lib/spicetracesurfer*/src/guiCommands.tcl lib/spicetracesurfer*/src/hl_tcl/hl_tcl.tcl\
                             lib/spicetracesurfer*/src/hl_tcl/LICENSE lib/splitlayout*/pkgIndex.tcl\
                             lib/ttkmenu*/pkgIndex.tcl lib/textutil/pkgIndex.tcl lib/tooltip/pkgIndex.tcl\
                             tcl_library/init.tcl tk_library/tk.tcl} {
        if {![llength [dict keys $files $pattern]]} {
            return -code error "Missing runtime input $pattern"
        }
    }
    return $files
}

proc writeImage {wish output files} {
    # Write beside the destination so a failed rebuild leaves the previous image intact.
    set pairs [list]
    dict for {name path} $files {
        lappend pairs $path $name
    }
    set channel [file tempfile temp [file join [file dirname $output] .image-XXXXXX.tmp]]
    close $channel
    try {
        zipfs lmkimg $temp $pairs {} $wish
        set mount [zipfs mount $temp /inspect]
        try {
            ::audit::check $temp $mount
            dict for {name path} $files {
                set entry [file join $mount $name]
                if {![file isfile $entry] || ([file size $entry] != [file size $path])} {
                    return -code error "Incomplete archive entry $name"
                }
            }
        } finally {
            zipfs unmount $mount
        }
        if {$::tcl_platform(platform) eq {unix}} {
            file attributes $temp -permissions 0755
        }
        file rename -force $temp $output
    } finally {
        file delete $temp
    }
    puts "Created $output with [dict size $files] embedded files"
}

set runtime [zipfs mount $wish /runtime]
try {
    writeImage $wish $output [packageFiles $here $runtime]
} finally {
    zipfs unmount $runtime
}
