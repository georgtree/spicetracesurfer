# Source after guiCommands.tcl in the documentation interpreter. No GUI session is needed.
#
#     source src/guiCommands.tcl
#     source docs/commandReference.tcl
#     package require ruff
#     ruff::document [commandReference::prepare] -format nroff -outdir docs -outfile commands.n
#
# Ruff expects each ensemble map value to be a single procedure name. The live ensembles
# take a leading session parameter and bind extra arguments for shared pane operations.
# Give Ruff a separate namespace with just the public names and their leading comments.

namespace eval ::commandReference {
    proc prepare {} {
        # Build a documentation namespace from the current application ensemble maps.
        # Returns: The namespace to pass to Ruff.
        set root ::spicetracesurfer::gui::commands
        set reference [namespace current]::public
        set implementations [namespace current]::implementations
        namespace eval $reference {}
        namespace eval $implementations {}
        foreach group [set ${root}::Groups] {
            set map {}
            dict for {operation prefix} [namespace ensemble configure ${root}::$group -map] {
                set body [info body [lindex $prefix 0]]
                set comments {}
                set positional {}
                foreach line [split [string trim $body] \n] {
                    set line [string trimleft $line]
                    if {![string match {#*} $line]} {
                        break
                    }
                    # Keep positional parameters ahead of options in Ruff's parameter list.
                    if {[regexp {^#  (\w+) - } $line -> argument]} {
                        lappend positional $argument
                    }
                    append comments $line \n
                }
                if {$comments eq {}} {
                    error "Missing documentation for $group $operation"
                }
                set name ${implementations}::${group}_$operation
                proc $name $positional $comments
                dict set map $operation $name
            }
            namespace ensemble create -command ${reference}::$group -prefixes false -map $map
        }
        return $reference
    }
}
