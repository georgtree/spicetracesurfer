# Compare published reference coverage with a fresh, display-free package load.
package require spicetracesurfer
set here [file dirname [file normalize [info script]]]
source [file join $here helpers references.tcl]

proc content {file} {
    global here
    set fd [open [file join $here $file]]
    try {
        fconfigure $fd -encoding utf-8
        return [read $fd]
    } finally {
        close $fd
    }
}

proc requireText {body needle source} {
    if {[string first $needle $body] < 0} {
        error "Missing '$needle' in $source"
    }
}

set root ::spicetracesurfer::gui::commands
set operations 0
commandReference::prepare $commandGroups
foreach group [${root}::Groups] {
    set html [content cmd-$group.html]
    set man [content man/spicetracesurfer-cmd-$group.n]
    set map [namespace ensemble configure ${root}::$group -map]
    if {[dict keys $map] ne [dict keys [namespace ensemble configure ::cmd::${group}::$group -map]]} {
        error "Wrong documented operation order for $group"
    }
    foreach op [dict keys $map] {
        incr operations
        requireText $man [format {\fB%s %s\fR} $group $op] "$group man page"
        set symbol [string map {- 2d _ 5f} [string tolower $op]]
        requireText $html [format {id="r-symbolqz3a3acmd3a3a%s3a3a%s20%s"} $group $group $symbol] "$group HTML"
    }
}

classReference $apiGroups
set classes 0
set methods 0
set objects 0
set properties 0
set classMan [content man/spicetracesurfer-dev-api-class.n]
foreach {ns key} {::spicetracesurfer model ::spicetracesurfer::gui gui} {
    set man [content man/spicetracesurfer-dev-api-$key.n]
    foreach class [applicationClasses $ns] {
        incr classes
        set name [namespace tail $class]
        requireText $man [format {\fB%s\fR (%s)} $name $ns] "$key API"
        set local [info class methods $class -private]
        foreach method $local {
            # Ruff consumes the hook and represents accessor methods as properties.
            if {($method eq {_ruffClassHook}) || ([regexp {^<(Read|Write)Prop-} $method])} {
                continue
            }
            requireText $man [format {\fB%s\fR (%s)} $method $class] "$key API"
            incr methods
        }
        foreach method [info object methods $class -private] {
            if {$method ni $local} {
                requireText $classMan [format {\fB%s %s\fR} $name $method] {class object API}
                incr objects
            }
        }
        set fields [concat [info class properties $class -readable] [info class properties $class -writable]]
        foreach field [lsort -unique $fields] {
            requireText $man "\n$field\n" "$class properties"
            incr properties
        }
    }
}
puts "Covered $operations operations, $classes classes, $methods local methods, $objects class-object methods, $properties properties."
