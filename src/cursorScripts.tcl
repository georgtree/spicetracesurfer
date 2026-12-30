oo::class create ::spicetracesurfer::gui::CursorScripts {
    classmethod _ruffClassHook {} {
        # Describe the lifetime of a plot's script registry.
        return {preamble {
            One CursorManager owns these measurement rows and movement callbacks.
            The host executes trusted Tcl bodies or list-valued command prefixes. Only committed
            moves dispatch callbacks. Calculation previews never replace the committed cache.
        }}
    }
    self method defaults {kind} {
        # Share definition defaults between command registration and the editor.
        #  kind - row or callback.
        set target [expr {$kind eq {row} ? {cursors} : {all}}]
        return [dict create target $target context app enabled true mode script\
                arguments {plot id item cursors pairs previous preview}]
    }
    variable Window Manager Runner Definitions Serial Errors Cache Busy
    constructor {window manager runner} {
        # Initialise the plot-local registry.
        #  window - Owning PlotWindow.
        #  manager - Source of stable IDs and snapshots.
        #  runner - Host prefix accepting the context, body and argument dictionary.
        set Window $window
        set Manager $manager
        set Runner $runner
        set Definitions {row {} callback {}}
        set Serial {row 0 callback 0}
        set Errors {}
        set Cache {}
        set Busy false
    }
    method ids {kind} {
        # Return IDs in registration order.
        #  kind - row or callback.
        return [dict keys [dict get $Definitions $kind]]
    }
    method get {kind key} {
        # Read a definition and the latest failure for each affected column.
        #  kind - row or callback.
        #  key - Stable script ID.
        if {![dict exists $Definitions $kind $key]} {
            error "Unknown cursor $kind '$key'"
        }
        return [dict merge [dict get $Definitions $kind $key] [dict create errors [dict getdef $Errors $key {}]]]
    }
    method watches {id} {
        # Avoid sampling a plot on movement when no enabled definition needs the snapshot.
        #  id - Cursor being moved.
        dict for {key spec} [dict get $Definitions row] {
            if {[dict get $spec enabled]} {
                return true
            }
        }
        dict for {key spec} [dict get $Definitions callback] {
            if {([dict get $spec enabled]) && ([dict get $spec target] in [list all $id])} {
                return true
            }
        }
        return false
    }
    method targets {kind} {
        # List valid column selectors for a script.
        #  kind - row or callback.
        set targets [list all {*}[$Manager ids]]
        if {$kind eq {row}} {
            lappend targets cursors pairs {*}[$Manager pair list]
        }
        return $targets
    }
    method put {kind key options} {
        # Validate a proposed definition before allocating its ID or changing a live script.
        #  kind - row or callback.
        #  key - Existing ID or empty for creation.
        #  options - Replacement fields.
        if {$key eq {}} {
            set spec [[self class] defaults $kind]
        } else {
            set spec [dict remove [my get $kind $key] errors]
        }
        set spec [dict merge $spec $options]
        set name [dict get $spec name]
        if {[string trim $name] eq {}} {
            error {Supply a script name}
        }
        dict for {other item} [dict get $Definitions $kind] {
            if {($other ne $key) && ([dict get $item name] eq $name)} {
                error "Duplicate $kind name '$name'"
            }
        }
        set body [dict get $spec script]
        if {[dict get $spec mode] eq {prefix}} {
            if {(![string is list -strict $body]) || ([lindex $body 0] eq {})} {
                error {Supply a command prefix as a Tcl list with a nonempty command name}
            }
        } elseif {([string trim $body] eq {}) || (![info complete $body])} {
            error {Supply a complete Tcl script}
        }
        set fields [dict get [[self class] defaults $kind] arguments]
        foreach field [dict get $spec arguments] {
            if {$field ni $fields} {
                error "Unknown cursor argument '$field'. Expected one of $fields"
            }
        }
        if {[dict get $spec target] ni [my targets $kind]} {
            error "Unknown $kind target '[dict get $spec target]'"
        }
        if {$key eq {}} {
            dict incr Serial $kind
            set key $kind[dict get $Serial $kind]
        }
        dict set spec id $key
        dict set Definitions $kind $key $spec
        dict unset Errors $key
        set Cache {}
        $Window measurementsChanged
        return $key
    }
    method remove {kind key} {
        # Delete one definition without changing any measurements.
        #  kind - row or callback.
        #  key - Stable ID.
        my get $kind $key
        dict unset Definitions $kind $key
        dict unset Errors $key
        set Cache {}
        $Window measurementsChanged
    }
    method prune {} {
        # Drop single-column definitions whose target has just been removed.
        set live [concat [$Manager ids] [$Manager pair list]]
        dict for {key failures} $Errors {
            foreach id [dict keys $failures] {
                if {$id ni $live} {
                    dict unset Errors $key $id
                }
            }
        }
        foreach kind {row callback} {
            set targets [my targets $kind]
            dict for {key spec} [dict get $Definitions $kind] {
                if {[dict get $spec target] ni $targets} {
                    my remove $kind $key
                }
            }
        }
        set Cache {}
    }
    method Invoke {spec id item snapshot previous preview} {
        # Isolate one failure and report it once until the script succeeds again.
        #  spec - Validated script definition.
        #  id - Current column.
        #  item - Current cursor or pair reading.
        #  snapshot - All readings in this plot.
        #  previous - Previous reading for movement callbacks.
        #  preview - True for provisional display only.
        set key [dict get $spec id]
        set plot [$Window configure -title]
        set context [dict merge $snapshot [dict create plot $plot id $id item $item previous $previous preview $preview]]
        set Busy true
        try {
            set result [{*}$Runner run $spec $context]
        } on error {message options} {
            if {$preview} {
                return #ERROR
            }
            if {(![dict exists $Errors $key $id]) || ([dict get $Errors $key $id] ne $message)} {
                dict set Errors $key $id $message
                {*}$Runner error $spec $context $message $options
            }
            return #ERROR
        } finally {
            set Busy false
        }
        if {(!$preview) && ([dict exists $Errors $key $id])} {
            dict unset Errors $key $id
        }
        return $result
    }
    method rows {snapshot preview} {
        # Build scripted cells from the same snapshot as the built-in measurements.
        #  snapshot - Cursor and pair dictionaries.
        #  preview - Whether the readings include a pending drag.
        if {$Busy} {
            error {Recursive cursor measurement}
        }
        if {![dict size [dict get $Definitions row]]} {
            return {rows {} cells {}}
        }
        set stamp [list [$Window configure -title] $snapshot]
        if {(!$preview) && ([dict getdef $Cache stamp {}] eq $stamp)} {
            return [dict get $Cache data]
        }
        set data {rows {} cells {}}
        dict for {key spec} [dict get $Definitions row] {
            if {![dict get $spec enabled]} {
                continue
            }
            dict set data rows $key [dict get $spec name]
            set target [dict get $spec target]
            foreach group {cursors pairs} {
                dict for {id item} [dict get $snapshot $group] {
                    if {$target in [list all $group $id]} {
                        dict set data cells $id $key [my Invoke $spec $id $item $snapshot {} $preview]
                    }
                }
            }
        }
        if {!$preview} {
            set Cache [dict create stamp $stamp data $data]
        }
        return $data
    }
    method moved {id previous} {
        # Notify matching callbacks synchronously, even if the table is hidden.
        #  id - Moved cursor.
        #  previous - Its reading before the edit.
        set snapshot [$Manager snapshot]
        set item [dict get $snapshot cursors $id]
        if {$previous eq $item} {
            return
        }
        set Cache {}
        dict for {key spec} [dict get $Definitions callback] {
            if {([dict get $spec enabled]) && ([dict get $spec target] in [list all $id])} {
                my Invoke $spec $id $item $snapshot $previous false
            }
        }
        my rows $snapshot false
    }
    method refresh {} {
        # Recompute after changing a variable or procedure used by a script.
        set Cache {}
        set data [my rows [$Manager snapshot] false]
        $Window measurementsChanged
        return $data
    }
}
