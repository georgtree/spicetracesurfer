# Ruff expects each ensemble map value to be a single procedure name. The live ensembles
# take a leading session parameter and bind extra arguments for shared pane operations.
# Give Ruff a separate namespace with just the public names and their leading comments.

namespace eval ::commandReference {
    proc prepare {groups} {
        # Build a documentation namespace from the current application ensemble maps.
        #  groups - Ordered subject and group lists.
        # Returns: Documentation namespaces in navigation order.
        set root ::spicetracesurfer::gui::commands
        set references [list]
        set implementations [namespace current]::implementations
        namespace eval $implementations {}
        set order [list]
        foreach {subject names} $groups {
            lappend order {*}$names
        }
        if {[lsort $order] ne [lsort [${root}::Groups]]} {
            return -code error {Update the command group list in docs/user/chapters.tcl}
        }
        foreach group $order {
            set reference ::cmd::$group
            namespace eval $reference {}
            lappend references $reference
            set ${reference}::_ruff_preamble\
                    "Run `$group -help` for operations or `$group operation -help` for arguments."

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
                    return -code error "Missing documentation for $group $operation"
                }
                set name ${implementations}::${group}_$operation
                set kind [dict get [set ${root}::Metadata] $group $operation kind]
                append comments "#\n# Command kind: `$kind`.\n"
                proc $name $positional $comments
                dict set map $operation $name
            }
            namespace ensemble create -command ${reference}::$group -prefixes false -map $map
        }
        return $references
    }
}
