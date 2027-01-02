# spicetracesurfer.tcl
# Main file of spicetracesurfer package
#
# Copyright (c) 2026 George Yashin, georgtree@gmail.com
#
# GNU GPL 3 License
# See the file "LICENSE.txt" for information on usage and redistribution
# of this file, and for a DISCLAIMER OF ALL WARRANTIES.

package require Tcl 9.0-

namespace eval ::spicetracesurfer {
    variable packageDir [file dirname [file normalize [info script]]]
    variable sourceDir [file join $packageDir src]
}

# make bundled packages discoverable before requiring them.
lappend ::auto_path [file join $::spicetracesurfer::packageDir lib]

package require argparse 0.70
package require rbc::vector 0.8.5
package require tclsimrawreader
package require tclcsv
package require tclmeasure

namespace eval ::spicetracesurfer::gui {}

source [file join $::spicetracesurfer::sourceDir generalClasses.tcl]
source [file join $::spicetracesurfer::sourceDir sessionFile.tcl]
source [file join $::spicetracesurfer::sourceDir guiClasses.tcl]

proc ::spicetracesurfer::launchGui {args} {
    # Pass -configdir directory or -noconfig and optionally -session filename to the new session.
    # Use -relink with -session to supply matching replacement files indexed by source ID.
    package require Tk
    # Keep the root hidden even if a dependency processes idle events during loading.
    wm withdraw .
    wm attributes . -alpha 0.0
    package require ttkmenu 0.3
    foreach theme {arc equilux plan9} {
        source [file join $::spicetracesurfer::sourceDir themes $theme $theme.tcl]
    }
    namespace eval ::tkcon {
        variable OPT
        set OPT(embedded) 1
    }
    source [file join $::spicetracesurfer::sourceDir tkcon.tcl]
    package require rbc::graphtoolbar
    package require splitlayout
    package require tooltip

    return [::spicetracesurfer::gui::Session new . {*}$args]
}

package provide spicetracesurfer 0.1
