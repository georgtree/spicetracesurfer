# Ruff 3.1 walks instance definitions. TclOO also permits methods on the class
# object itself. Expose their signatures and leading comments to Ruff in this
# documentation interpreter only. No application objects are renamed or edited.
proc applicationClasses {ns} {
    set classes [list]
    foreach name [info commands ${ns}::*] {
        if {[info object isa class $name]} {
            lappend classes $name
        }
    }
    return [lsort $classes]
}

proc classReference {groups} {
    set gui ::spicetracesurfer::gui
    set assigned [list]
    foreach {key title classes} $groups {
        foreach name $classes {
            lappend assigned ${gui}::$name
        }
    }
    if {[lsort $assigned] ne [applicationClasses $gui]} {
        return -code error {Assign each GUI class once in docs/developer/chapters.tcl}
    }
    namespace eval ::classMethods {
        variable _ruff_preamble {
            These commands belong to the class object. Call them using the class name.
            The unknown handlers implement widget construction syntax.
        }
    }
    foreach class [concat [applicationClasses ::spicetracesurfer] $assigned] {
        foreach method [info object methods $class -private] {
            if {$method in [info class methods $class -private]} {
                continue
            }
            lassign [info object definition $class $method] params body
            proc "::classMethods::[namespace tail $class] $method" $params $body
        }
    }
    # Extract helper procedures separately. Session-bound ensemble handlers are
    # already covered by the public reference and have hidden leading arguments.
    namespace eval ::dispatch {}
    set root ::spicetracesurfer::gui::commands
    set handlers [dict create]
    foreach group [${root}::Groups] {
        dict for {op prefix} [namespace ensemble configure ${root}::$group -map] {
            dict set handlers [lindex $prefix 0] true
        }
    }
    foreach ns [linsert [namespace children $root] 0 $root] {
        foreach name [info procs ${ns}::*] {
            if {[dict exists $handlers $name]} {
                continue
            }
            set params [list]
            foreach arg [info args $name] {
                if {[info default $name $arg value]} {
                    lappend params [list $arg $value]
                } else {
                    lappend params $arg
                }
            }
            proc "::dispatch::[namespace tail $ns] [namespace tail $name]" $params [info body $name]
        }
    }
    return [list ::spicetracesurfer $gui ::classMethods ::dispatch]
}
