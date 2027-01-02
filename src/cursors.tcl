### Measurement scripts and callbacks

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
        set Errors [dict create]
        set Cache [dict create]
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
            return -code error "Unknown cursor $kind '$key'"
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
            return -code error {Supply a script name}
        }
        dict for {other item} [dict get $Definitions $kind] {
            if {($other ne $key) && ([dict get $item name] eq $name)} {
                return -code error "Duplicate $kind name '$name'"
            }
        }
        set body [dict get $spec script]
        if {[dict get $spec mode] eq {prefix}} {
            if {(![string is list -strict $body]) || ([lindex $body 0] eq {})} {
                return -code error {Supply a command prefix as a Tcl list with a nonempty command name}
            }
        } elseif {([string trim $body] eq {}) || (![info complete $body])} {
            return -code error {Supply a complete Tcl script}
        }
        set fields [dict get [[self class] defaults $kind] arguments]
        foreach field [dict get $spec arguments] {
            if {$field ni $fields} {
                return -code error "Unknown cursor argument '$field'. Expected one of $fields"
            }
        }
        if {[dict get $spec target] ni [my targets $kind]} {
            return -code error "Unknown $kind target '[dict get $spec target]'"
        }
        if {$key eq {}} {
            dict incr Serial $kind
            set key $kind[dict get $Serial $kind]
        }
        dict set spec id $key
        dict set Definitions $kind $key $spec
        dict unset Errors $key
        set Cache [dict create]
        $Window measurementsChanged
        return $key
    }
    method sessionSnapshot {} {
        # Only definitions and identity counters survive a new interpreter.
        return [dict create definitions $Definitions serial $Serial]
    }
    method restoreSession {saved} {
        # Validate targets against reconstructed cursors and pairs. Never trust a saved enabled flag.
        #  saved - Archived definitions and counters.
        foreach kind {row callback} {
            dict for {id spec} [dict get $saved definitions $kind] {
                set number [::spicetracesurfer::gui::CursorManager savedNumber $kind $id [dict get $Serial $kind]]
                if {[dict get $spec mode] ni {prefix script} || [dict get $spec context] ni {app evaluator}} {
                    error "Invalid saved $kind script"
                }
                set options [dict filter $spec key name script mode context arguments target]
                dict set options enabled false
                dict set Serial $kind [expr {$number - 1}]
                my put $kind {} $options
            }
            set value [dict get $saved serial $kind]
            if {![string is entier -strict $value] || $value < [dict get $Serial $kind]} {
                error "Invalid saved $kind counter"
            }
            dict set Serial $kind $value
        }
    }
    method remove {kind key} {
        # Delete one definition without changing any measurements.
        #  kind - row or callback.
        #  key - Stable ID.
        my get $kind $key
        dict unset Definitions $kind $key
        dict unset Errors $key
        set Cache [dict create]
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
        set Cache [dict create]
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
        set context [dict merge $snapshot [dict create plot $plot id $id item $item previous $previous\
                                                   preview $preview]]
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
            return -code error {Recursive cursor measurement}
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
        set Cache [dict create]
        dict for {key spec} [dict get $Definitions callback] {
            if {([dict get $spec enabled]) && ([dict get $spec target] in [list all $id])} {
                my Invoke $spec $id $item $snapshot $previous false
            }
        }
        my rows $snapshot false
    }
    method refresh {} {
        # Recompute after changing a variable or procedure used by a script.
        set Cache [dict create]
        set data [my rows [$Manager snapshot] false]
        $Window measurementsChanged
        return $data
    }
}

### Sampling and plot-local cursor management
oo::class create ::spicetracesurfer::gui::CursorSampler {
    classmethod _ruffClassHook {} {
        # Describe the numerical backend for Ruff.
        return {preamble {Indexes monotone runs of the original Cartesian X vectors. A turning
            point belongs to both adjacent runs. No samples are taken from rendered pixels.}}
    }
    variable Runs
    constructor {} {
        # Keep only run boundaries, never copies of whole vectors.
        my clear
    }
    method clear {} {
        # Forget source indices after replacement or removal of vectors.
        set Runs [dict create]
    }
    method Index {vector length} {
        # Split a sweep at direction changes and nonfinite coordinates.
        #  vector - Real X vector.
        #  length - Number of samples.
        if {([dict exists $Runs $vector]) && ([$vector readonly])} {
            return [dict get $Runs $vector]
        }
        set offset [$vector offset]
        set runs [list]
        set start -1
        set direction 0
        set i -1
        for {set first 0} {$first < $length} {incr first 4096} {
            set last [expr {min($length - 1,$first + 4095)}]
            foreach x [$vector range [expr {$offset + $first}] [expr {$offset + $last}]] {
                incr i
                if {!(($x > -Inf) && ($x < Inf))} {
                    if {$start >= 0} {
                        lappend runs [list $start [expr {$i - 1}] $direction]
                    }
                    set start -1
                    set direction 0
                    continue
                }
                if {$start < 0} {
                    set start $i
                } elseif {$x != $previous} {
                    set sign [expr {$x > $previous ? 1 : -1}]
                    if {($direction != 0) && ($sign != $direction)} {
                        lappend runs [list $start [expr {$i - 1}] $direction]
                        set start [expr {$i - 1}]
                    }
                    set direction $sign
                }
                set previous $x
            }
        }
        if {$start >= 0} {
            lappend runs [list $start $i $direction]
        }
        if {[$vector readonly]} {
            dict set Runs $vector $runs
        }
        return $runs
    }
    method sample {xv yv position mode {hint {}} {policy continuous}} {
        # Search the nearest eligible sweep in acquisition order, without extrapolation.
        #  xv - Real X vector.
        #  yv - Real Y vector.
        #  position - Requested X coordinate.
        #  mode - linear or nearest.
        #  hint - Previous sample index, or empty for the first crossing.
        #  policy - Select a branch or collect all valid intersections.
        # Returns: A reading with a crossing count and optional aligned lists.
        set missing [dict create status unavailable x $position y {} index {} fraction {} crossings 0]
        if {$policy eq {all}} {
            dict set missing hits {}
        }
        if {([namespace which -command $xv] eq {}) || ([namespace which -command $yv] eq {})} {
            return $missing
        }
        set n [$xv length]
        if {(!$n) || ($n != [$yv length]) || ([$xv type] ne {real}) || ([$yv type] ne {real})} {
            return $missing
        }
        set xo [$xv offset]
        set yo [$yv offset]
        dict set missing status outside
        set hits {}
        set count 0
        set best {}
        set distance Inf
        set previous -1
        foreach run [my Index $xv $n] {
            lassign $run lo hi direction
            set a [$xv index [expr {$xo + $lo}]]
            set b [$xv index [expr {$xo + $hi}]]
            if {($position < min($a,$b)) || ($position > max($a,$b))} {
                continue
            }
            dict set missing status unavailable
            set last $hi
            while {$lo < $hi} {
                set mid [expr {($lo + $hi) / 2}]
                set x [$xv index [expr {$xo + $mid}]]
                if {$direction < 0 ? $x > $position : $x < $position} {
                    set lo [expr {$mid + 1}]
                } else {
                    set hi $mid
                }
            }
            # A vertical segment contributes its recorded samples. Adjacent runs
            # share a turning point, including when both snap to the same sample.
            set exact [expr {[$xv index [expr {$xo + $lo}]] == $position}]
            while {true} {
                set hit [my At $xv $yv $xo $yo $position $mode $lo]
                if {($hit ne {}) && ([dict get $hit index] != $previous)} {
                    set previous [dict get $hit index]
                    incr count
                    if {$policy eq {all}} {
                        lappend hits $hit
                    }
                    set d [expr {(($hint eq {}) || ($policy eq {first})) ? 0 : abs($previous - $hint)}]
                    if {($d < $distance) || ($policy eq {last})} {
                        set best $hit
                        set distance $d
                    }
                }
                incr lo
                if {(!$exact) || ($lo > $last) || ([$xv index [expr {$xo + $lo}]] != $position)} {
                    break
                }
            }
        }
        if {$best eq {}} {
            return $missing
        }
        if {$policy eq {all}} {
            set best [dict create x $position hits $hits]
            foreach field {y index fraction} {
                dict set best $field [lmap hit $hits {dict get $hit $field}]
            }
        }
        dict set best status valid
        dict set best crossings $count
        return $best
    }
    method At {xv yv xo yo position mode lo} {
        # Evaluate an exact sample or the interval ending at the lower bound.
        #  xv - X vector.
        #  yv - Y vector.
        #  xo - X offset.
        #  yo - Y offset.
        #  position - Requested X.
        #  mode - Sampling policy.
        #  lo - Lower bound in acquisition order.
        set right [$xv index [expr {$xo + $lo}]]
        set fraction 0.0
        if {$right != $position} {
            incr lo -1
            set left [$xv index [expr {$xo + $lo}]]
            set span [expr {$right - $left}]
            if {abs($span) == Inf} {
                set fraction [expr {($position / 2.0 - $left / 2.0) / ($right / 2.0 - $left / 2.0)}]
            } else {
                set fraction [expr {($position - $left) / $span}]
            }
            if {$mode eq {nearest}} {
                if {$fraction > 0.5} {
                    incr lo
                }
                set position [$xv index [expr {$xo + $lo}]]
                set fraction 0.0
            }
        }
        set y [$yv index [expr {$yo + $lo}]]
        if {!(($y > -Inf) && ($y < Inf))} {
            return
        }
        if {$fraction > 0} {
            set next [$yv index [expr {$yo + $lo + 1}]]
            if {!(($next > -Inf) && ($next < Inf))} {
                return
            }
            set y [expr {(1.0 - $fraction) * $y + $fraction * $next}]
        }
        return [dict create x $position y $y index $lo fraction $fraction]
    }
}

oo::class create ::spicetracesurfer::gui::CursorManager {
    classmethod _ruffClassHook {} {
        # Describe ownership and stable identities for Ruff.
        return {preamble {One plot owns this collection of measurement cursors and ordered pairs.
            Cursor identities are independent of display names. Measurements use live axis mappings.}}
    }
    self method styleMap {{type graph}} {
        # Map appearance switches to their shared preference names.
        #  type - Plot type controlling the available label locations.
        set fields {
            color cursorColor colormode cursorColorMode linewidth cursorLineWidth dashes cursorDashes
            showlabel cursorShowLabels showpoints cursorShowPoints pointsize cursorPointSize
        }
        if {$type eq {graph}} {
            dict set fields showcoordinate cursorShowCoordinate
            dict set fields showcrossings cursorShowCrossings
        } else {
            dict set fields showcoordinate cursorChartShowCoordinate
            dict set fields showcrossings cursorChartShowCrossings
        }
        dict set fields labelposition [expr {$type eq {graph} ? {cursorLabelPosition} : {cursorChartLabelPosition}}]
        return $fields
    }
    self method validColor {value} {
        # Check a guide colour before committing preferences or a local override.
        #  value - Tk colour or auto for the graph foreground.
        return [expr {($value eq {auto}) || (![catch {winfo rgb . $value}])}]
    }
    variable Window Graph Chart Sampler Cursors Pairs Serial PairSerial Hints Scripts
    constructor {window} {
        # Initialise an empty set for a PlotWindow.
        #  window - Owning plot widget.
        set Window $window
        set Graph [$Window subwidget graph]
        set Chart [expr {[$Window configure -type] ne {graph}}]
        set Sampler [::spicetracesurfer::gui::CursorSampler new]
        set Cursors [dict create]
        set Pairs [dict create]
        set Hints [dict create]
        set Serial 0
        set PairSerial 0
    }
    destructor {
        # Release the per-plot sampling index.
        if {[info exists Scripts]} {
            $Scripts destroy
        }
        $Sampler destroy
    }
    method scripts {{runner {}}} {
        # Resolve the optional script registry without allocating it during ordinary redraws.
        #  runner - Session callback for initial creation.
        if {![info exists Scripts]} {
            if {$runner eq {}} {
                return
            }
            set Scripts [::spicetracesurfer::gui::CursorScripts new $Window [self] $runner]
        }
        return $Scripts
    }
    method invalidate {} {
        # Forget vector topology and sweep hints after a source refresh.
        $Window refreshCursors
        $Sampler clear
        set Hints [dict create]
    }
    method Coordinate {item} {
        # Return the independent Cartesian coordinate for a guide.
        #  item - Cursor definition or reading.
        if {[dict getdef $item orientation {}] eq {horizontal}} {
            return y
        }
        return x
    }
    method Current {id} {
        # Resolve a cursor and follow any live remapping of its waveform.
        #  id - Cursor ID.
        if {![dict exists $Cursors $id]} {
            return -code error "Unknown cursor '$id'"
        }
        set item [dict get $Cursors $id]
        set wave [dict get $item waveform]
        if {(!$Chart) && ($wave ne {})} {
            dict set item axis [$Graph element cget $wave -map[my Coordinate $item]]
        }
        return $item
    }
    method uses {axis} {
        # Protect free and all-waveform axes from automatic deletion.
        #  axis - Native axis ID.
        dict for {id item} $Cursors {
            if {([dict get $item waveform] eq {}) && ([dict get $item axis] eq $axis)} {
                return true
            }
        }
        return false
    }
    self method toggleTrack {required tracks track} {
        # Resolve a checkbox click for both the plot menu and the Inspector draft.
        #  required - Attached waveform's track, or empty.
        #  tracks - Current selection or all.
        #  track - Clicked ID or all.
        if {$track eq {all}} {
            return all
        }
        if {$tracks eq {all}} {
            set next [list $track]
            if {($required ne {}) && ($required ne $track)} {
                lappend next $required
            }
            return $next
        }
        if {$track ni $tracks} {
            return [linsert $tracks end $track]
        }
        if {($track eq $required) || ([llength $tracks] == 1)} {
            return $tracks
        }
        return [lsearch -all -inline -not -exact $tracks $track]
    }
    method covers {item track} {
        # Test track membership without expanding the dynamic all-tracks selection.
        #  item - Cursor definition or reading. A horizontal guide is constrained by its Y axis.
        #  track - Plot-local track ID.
        set tracks [dict getdef $item tracks all]
        return [expr {($tracks eq {all}) || ($track in $tracks)}]
    }
    method movedToTrack {waves track} {
        # Extend explicit scopes after a successful waveform move, preserving existing tracks.
        #  waves - Waveforms moved within this plot.
        #  track - Destination track.
        dict for {id item} $Cursors {
            if {([dict get $item waveform] in $waves) && (![my covers $item $track])} {
                dict lappend item tracks $track
                dict set Cursors $id $item
            }
        }
    }
    method TrackSelection {tracks} {
        # Validate and canonicalize a nonempty list of plot-local track IDs.
        #  tracks - Explicit list or the dynamic all sentinel.
        if {$tracks eq {all}} {
            return all
        }
        if {![llength $tracks]} {
            return -code error {Select at least one track or use all}
        }
        set order [$Graph track order]
        set result [list]
        foreach track $tracks {
            if {$track ni $order} {
                return -code error "Unknown cursor track '$track'"
            }
            if {$track in $result} {
                return -code error "Duplicate cursor track '$track'"
            }
            lappend result $track
        }
        return $result
    }
    method removingTrack {track} {
        # Retire guides before their track-local Y axes disappear.
        #  track - Track being deleted.
        foreach id [my ids] {
            set item [my Current $id]
            if {[dict exists $item tracks]} {
                set tracks [dict get $item tracks]
                if {($tracks eq {all}) || ($track ni $tracks)} {
                    continue
                }
                if {[llength $tracks] == 1} {
                    my remove $id
                } else {
                    dict set Cursors $id tracks [lsearch -all -inline -not -exact $tracks $track]
                }
            } elseif {([my Coordinate $item] eq {y}) &&\
                              ([dict get [$Window axisOwnership [dict get $item axis]] track] eq $track)} {
                my remove $id
            }
        }
    }
    method removing {waves} {
        # Resolve attached positions while the elements still exist. The plot reconciles
        # markers and notifies measurement views once the whole batch is gone.
        #  waves - Element names about to be removed.
        dict for {id item} $Cursors {
            if {[dict get $item waveform] in $waves} {
                if {$Chart} {
                    my ForgetCursor $id
                } else {
                    my DetachWaveform $id
                }
            }
        }
        # A reused element name must not inherit a branch from its previous samples.
        $Sampler clear
        dict for {id hints} $Hints {
            dict set Hints $id [dict remove $hints {*}$waves]
        }
    }
    method StyleOverrides {overrides optionsVar coordinate} {
        # Extract and validate visual changes before committing any cursor edits.
        #  overrides - Current explicit settings.
        #  optionsVar - Caller variable containing all changes.
        #  coordinate - Independent coordinate for Cartesian label placement.
        upvar 1 $optionsVar options
        dict for {key preference} [[self class] styleMap] {
            if {![dict exists $options $key]} {
                continue
            }
            set value [dict get $options $key]
            dict unset options $key
            if {$value eq {inherit}} {
                dict unset overrides $key
                continue
            }
            switch -- $key {
                colormode {
                    if {$value ni {fixed sequence}} {
                        return -code error {Expected fixed, sequence or inherit}
                    }
                }
                labelposition {
                    set choices [expr {$Chart ? {topleft topright bottomleft bottomright} : {top bottom}}]
                    if {$coordinate eq {y}} {
                        set choices {left right}
                    }
                    if {$value ni $choices} {
                        return -code error "Expected one of $choices or inherit"
                    }
                }
                color {
                    if {![[self class] validColor $value]} {
                        return -code error {Expected a Tk colour, auto or inherit}
                    }
                }
                linewidth - pointsize {
                    set limit [expr {$key eq {linewidth} ? 10 : 48}]
                    if {(![string is integer -strict $value]) || ($value < 1) || ($value > $limit)} {
                        return -code error "Expected $key from 1 to $limit or inherit"
                    }
                }
                dashes {
                    if {$value ni {auto solid dashed dotted dashdot}} {
                        return -code error {Expected auto, solid, dashed, dotted, dashdot or inherit}
                    }
                }
                showlabel - showpoints - showcoordinate - showcrossings {
                    if {![string is boolean -strict $value]} {
                        return -code error "Expected a boolean or inherit for $key"
                    }
                    set value [expr {$value ? {true} : {false}}]
                }
            }
            dict set overrides $key $value
        }
        return $overrides
    }
    method definition {id} {
        # Return the effective appearance and explicit overrides alongside the definition.
        #  id - Cursor ID.
        set item [my Current $id]
        if {$Chart} {
            dict unset item axis
        }
        return [dict merge $item [$Window cursorAppearance $item]]
    }
    method reset {id} {
        # Remove visual overrides while preserving measurement state and attachments.
        #  id - Cursor ID.
        my configure $id [dict create overrides {}]
        return
    }
    method TrajectoryOptions {item options} {
        # Validate a source location before committing any part of a chart edit.
        #  item - Current definition or creation defaults.
        #  options - Parsed add, attach or movement arguments.
        if {([dict exists $options x]) || ([dict exists $options y]) || ([dict exists $options axis])} {
            return -code error {Use -param or -index for a polar or Smith cursor}
        }
        set location [dict filter $options key param index fraction hint]
        set result [dict merge $item [dict remove $options param index fraction hint]]
        set wave [dict get $result waveform]
        if {($wave eq {}) && ([dict get $result all])} {
            set wave [dict get $item waveform]
            if {$wave eq {}} {
                set wave [lindex [$Graph element names] 0]
            }
            dict set result waveform $wave
        }
        if {($wave eq {}) || ($wave ni [$Graph element names])} {
            return -code error {A polar or Smith cursor needs a waveform}
        }
        if {[dict size $location]} {
            if {[dict get $item locked]} {
                return -code error {Unlock the cursor before moving it}
            }
            dict set result location $location
        } elseif {![dict exists $item location]} {
            return -code error {Supply -param or -index for a trajectory cursor}
        } elseif {$wave ne [dict get $item waveform]} {
            set old [my Measure $item false]
            if {[dict exists $old param]} {
                dict set result location [dict create param [dict get $old param]]
            }
        } elseif {![dict exists $options all]} {
            return $result
        }
        set location [dict get $result location]
        set sample [my Evaluate $wave $location linear]
        if {[dict exists $location param]} {
            dict set result position [dict get $location param]
        } else {
            dict set result position [expr {[dict get $sample index] + [dict get $sample fraction]}]
        }
        return $result
    }
    method Evaluate {wave location mode} {
        # Evaluate the plotted trajectory in RBC, including its Smith conversions.
        #  wave - Plot-local element.
        #  location - Parameter and optional branch hint, or index and optional fraction.
        #  mode - Interpolate or snap to an original source sample.
        set args {}
        dict for {key value} $location {
            lappend args -$key $value
        }
        set hit [$Graph element evaluate $wave {*}$args]
        if {($mode eq {nearest}) && ([dict get $hit fraction] > 0)} {
            set index [dict get $hit index]
            if {[dict get $hit fraction] > 0.5} {
                incr index
            }
            set hit [$Graph element evaluate $wave -index $index]
        }
        dict unset hit name
        dict set hit waveform $wave
        dict set hit status valid
        dict set hit complexList [list [dict get $hit x] [dict get $hit y]]
        if {[$Window configure -type] eq {smith}} {
            set rho [dict get $hit radius]
            if {$rho < 1} {
                dict set hit vswr [expr {(1.0 + $rho) / (1.0 - $rho)}]
            }
            if {$rho > 0} {
                dict set hit returnLoss [expr {-20.0 * log10($rho)}]
            }
        }
        return $hit
    }
    method Trajectory {item} {
        # Sample the anchor and optionally every other element at the same sweep value.
        #  item - Definition or provisional drag position.
        set wave [dict get $item waveform]
        set mode [dict get $item mode]
        set missing {status unavailable x {} y {}}
        if {[catch {my Evaluate $wave [dict get $item location] $mode} hit]} {
            set hit $missing
        }
        set result [dict merge [dict remove $item axis] $hit]
        if {[dict get $item all]} {
            foreach other [$Graph element names] {
                if {$other eq $wave} {
                    set reading $hit
                } elseif {(![dict exists $hit param]) || ([catch {
                    my Evaluate $other [dict create param [dict get $hit param]] $mode
                } reading])} {
                    set reading $missing
                }
                dict set result readings $other $reading
            }
        }
        return $result
    }
    method pick {wave x y mode {halo 10}} {
        # Resolve a graph pixel to a reproducible source position.
        #  wave - Restrict the search to this element, or empty for any visible trace.
        #  x - Horizontal pixel.
        #  y - Vertical pixel.
        #  mode - Sampling policy.
        #  halo - Search radius in pixels.
        set names [list]
        if {$wave ne {}} {
            if {[[$Window subwidget graphtoolbar] legend state $wave] eq {hidden}} {
                return
            }
            lappend names $wave
        }
        set interpolate [expr {$mode eq {linear}}]
        if {![$Graph element closest $x $y hit -interpolate $interpolate -halo $halo -- {*}$names]} {
            return
        }
        return [dict create waveform $hit(name) index $hit(index) fraction [dict getdef [array get hit] fraction 0]]
    }
    method ChartDifferences {a b} {
        # Compute directed differences using the plotted complex plane and the source sweep.
        #  a - Origin measurement.
        #  b - Destination measurement.
        set data [dict create]
        if {([dict get $a status] ne {valid}) || ([dict get $b status] ne {valid})} {
            return $data
        }
        foreach field {param x y radius resistance reactance conductance susceptance vswr returnLoss} {
            if {([dict exists $a $field]) && ([dict exists $b $field])} {
                dict set data d$field [expr {[dict get $b $field] - [dict get $a $field]}]
            }
        }
        set pi [expr {acos(-1)}]
        foreach item [list $a $b] key {start end} {
            set angle [dict get $item angle]
            if {[dict get $item angleUnits] eq {radians}} {
                set angle [expr {$angle * 180.0 / $pi}]
            }
            set $key $angle
        }
        dict set data dangle [expr {fmod($end - $start + 540.0, 360.0) - 180.0}]
        dict set data dcomplex [list [dict get $data dx] [dict get $data dy]]
        foreach {key real imag} {dimpedance dresistance dreactance dadmittance dconductance dsusceptance} {
            if {([dict exists $data $real]) && ([dict exists $data $imag])} {
                dict set data $key [list [dict get $data $real] [dict get $data $imag]]
            }
        }
        if {([dict get $a radius] > 0) && ([dict get $b radius] > 0)} {
            dict set data gain [expr {20.0 * (log10([dict get $b radius]) - log10([dict get $a radius]))}]
        }
        return $data
    }
    method Options {item options} {
        # Validate a complete proposed edit before committing any fields.
        #  item - Existing or initial cursor.
        #  options - Parsed changes.
        set key [my Coordinate $item]
        if {[dict exists $options tracks]} {
            if {($Chart) || ($key ne {x})} {
                return -code error {Track scope requires a vertical Cartesian cursor}
            }
            dict set options tracks [my TrackSelection [dict get $options tracks]]
        }
        dict set item overrides [my StyleOverrides [dict get $item overrides] options $key]
        if {$Chart} {
            if {[dict exists $options crossing]} {
                return -code error {Crossings require a Cartesian plot}
            }
            set item [my TrajectoryOptions $item $options]
            set options [dict create]
        } else {
            set other [expr {$key eq {x} ? {y} : {x}}]
            if {([dict size [dict filter $options key param index hint fraction $other]]) ||\
                        ((![dict exists $item position]) && (![dict exists $options $key]))} {
                return -code error {Use exactly one of -x or -y to create a Cartesian cursor}
            }
            if {[dict exists $options $key]} {
                set value [dict get $options $key]
                if {!(($value > -Inf) && ($value < Inf))} {
                    return -code error "Expected a finite [string toupper $key] coordinate"
                }
                if {[dict get $item locked]} {
                    return -code error {Unlock the cursor before moving it}
                }
                dict set item position [expr {double($value)}]
                dict unset options $key
            }
            if {[dict exists $options axis]} {
                set axis [$Window resolveAxis [dict get $options axis]]
                if {![dict exists [$Window axisReferences {} $key] $axis]} {
                    return -code error "Expected a [string toupper $key] axis"
                }
                dict set options axis $axis
            }
        }
        set item [dict merge $item $options]
        set wave [dict get $item waveform]
        if {(!$Chart) && ($wave ne {})} {
            if {[dict get $item all]} {
                return -code error {Choose one waveform or all waveforms}
            }
            if {$wave ni [$Graph element names]} {
                return -code error "Unknown waveform '$wave'"
            }
            if {![my covers $item [$Graph element cget $wave -track]]} {
                return -code error "Waveform '$wave' is outside the selected cursor tracks"
            }
            set axis [$Graph element cget $wave -map$key]
            if {([dict exists $options axis]) && ($axis ne [dict get $options axis])} {
                return -code error {A waveform cursor must use the waveform's mapped axis}
            }
            dict set item axis $axis
        }
        set name [dict get $item name]
        if {[string trim $name] eq {}} {
            return -code error {Cursor name cannot be blank}
        }
        dict for {other existing} $Cursors {
            if {($other ne [dict get $item id]) && ([dict get $existing name] eq $name)} {
                return -code error "Duplicate cursor name '$name'"
            }
        }
        return $item
    }
    method NewCursor {number options} {
        # Construct a validated definition before publishing it.
        #  number - Stable numeric suffix.
        #  options - Creation fields without the pairing policy.
        set id cursor$number
        set names [lmap existing [dict values $Cursors] {dict get $existing name}]
        set label $number
        while {"C$label" in $names} {
            incr label
        }
        set defaults [dict create id $id name C$label waveform {} all false axis x mode linear locked false visible\
                              true overrides {}]
        if {!$Chart} {
            dict set defaults crossing nearest
            dict set defaults orientation vertical
            if {[dict exists $options y]} {
                dict set defaults orientation horizontal
                dict set defaults axis [lindex [dict keys [$Window axisReferences {} y]] 0]
            } else {
                dict set defaults tracks all
            }
        }
        return [my Options $defaults $options]
    }
    method add {options} {
        # Create a cursor and form the classic pair when the second cursor arrives.
        #  options - Parsed initial settings.
        set number [expr {$Serial + 1}]
        set id cursor$number
        set autopair [dict getdef $options autopair true]
        set item [my NewCursor $number [dict remove $options autopair]]
        set Serial $number
        dict set Cursors $id $item
        $Window refreshCursors $id true
        if {$autopair} {
            set peers [my partners $id]
            if {[llength $peers] == 1} {
                my pair add [lindex $peers 0] $id
            }
        }
        return $id
    }
    method partners {id} {
        # List the other cursors eligible for a directed pair in creation order.
        #  id - Source cursor.
        set key [my Coordinate [my Current $id]]
        set result [list]
        dict for {other item} $Cursors {
            if {($other ne $id) && ([my Coordinate $item] eq $key)} {
                lappend result $other
            }
        }
        return $result
    }
    method move {id value {branches {}}} {
        # Move along the guide's axis without changing orientation.
        #  id - Cartesian cursor.
        #  value - Requested X or Y coordinate.
        #  branches - Optional source indices from nearest crossing selection.
        set options [dict create [my Coordinate [my Current $id]] $value]
        if {$branches ne {}} {
            dict set options branches $branches
        }
        my configure $id $options
        return [my values $id]
    }
    method ids {} {
        # Return cursor IDs in creation order.
        return [dict keys $Cursors]
    }
    method configure {id options {sample {}}} {
        # Apply settings atomically and return the current definition.
        #  id - Cursor ID.
        #  options - Parsed changes.
        #  sample - Exact acquisition index when stepping through duplicate coordinates.
        set current [my Current $id]
        if {![dict size $options]} {
            return $current
        }
        set branches [dict getdef $options branches {}]
        set item [my Options $current [dict remove $options branches]]
        set key [my Coordinate $item]
        if {[dict exists $options branches]} {
            if {($Chart) || (![dict exists $options $key]) || ([dict get $item crossing] ne {nearest})} {
                return -code error {Branch indices require a Cartesian move with -crossing nearest}
            }
            dict for {wave index} $branches {
                if {(![string is integer -strict $index]) || ($index < 0) ||
                        (($wave ne [dict get $item waveform]) && (![dict get $item all])) ||
                        ($wave ni [$Graph element names]) ||
                        (![my covers $item [$Graph element cget $wave -track]]) ||
                        ([$Graph element cget $wave -map$key] ne [dict get $item axis])} {
                    return -code error {Expected a waveform and a nonnegative sample index for each branch}
                }
            }
        }
        if {([info exists Scripts]) && ([dict size [dict filter $options key x y param index]]) &&\
                    ([$Scripts watches $id])} {
            set previous [my values $id]
        }
        if {([dict exists $options waveform]) || ([dict exists $options axis]) || ([dict exists $options all])} {
            dict unset Hints $id
        }
        dict for {wave index} $branches {
            dict set Hints $id $wave $index
        }
        dict set Cursors $id $item
        # Keep markers for appearance and sampling edits, including step and summon.
        # Hidden guides and obsolete mappings must be retired before releasing axes.
        set reuse [dict get $item visible]
        foreach field {axis tracks waveform all} {
            if {[dict getdef $current $field {}] ne [dict getdef $item $field {}]} {
                set reuse false
                break
            }
        }
        $Window refreshCursors $id $reuse
        if {[dict get $current axis] ne [dict get $item axis]} {
            $Window releaseCursorAxis [dict get $current axis]
        }
        if {$sample ne {}} {
            dict set Hints $id [dict get $item waveform] $sample
        }
        if {[info exists previous]} {
            $Scripts moved $id $previous
        }
        return $item
    }
    method detach {id} {
        # Retain the measured coordinate when releasing an attached Cartesian waveform.
        #  id - Cursor ID.
        my DetachWaveform $id
        $Window refreshCursors $id
        return $id
    }
    method DetachWaveform {id} {
        # Convert an attached Cartesian cursor to a free guide without repainting.
        #  id - Cursor ID.
        set item [my Current $id]
        if {$Chart} {
            return -code error {A trajectory cursor must stay attached to a waveform}
        }
        dict set item position [dict get [my values $id] [my Coordinate $item]]
        dict set item waveform {}
        dict set item all false
        dict set Cursors $id $item
        dict unset Hints $id
    }
    method removeAll {} {
        # Clear the plot in one refresh, keeping ID counters and untargeted scripts.
        if {![dict size $Cursors]} {
            return
        }
        set axes [dict create]
        if {!$Chart} {
            foreach id [my ids] {
                dict set axes [dict get [my Current $id] axis] 1
            }
        }
        set Cursors [dict create]
        set Hints [dict create]
        set Pairs [dict create]
        $Window refreshCursors
        foreach axis [dict keys $axes] {
            $Window releaseCursorAxis $axis
        }
        if {[info exists Scripts]} {
            $Scripts prune
        }
        return
    }
    method remove {id} {
        # Delete only pairs touching the removed cursor.
        #  id - Cursor ID.
        set current [my Current $id]
        set retired [my ForgetCursor $id]
        $Window refreshCursors $retired
        if {!$Chart} {
            $Window releaseCursorAxis [dict get $current axis]
        }
        return
    }
    method ForgetCursor {id} {
        # Drop an endpoint and dependent pairs before the plot reconciles their markers.
        #  id - Cursor ID.
        # Returns: IDs of all retired marker owners.
        set retired [list $id]
        dict unset Cursors $id
        dict unset Hints $id
        dict for {key pair} $Pairs {
            if {$id in [list [dict get $pair from] [dict get $pair to]]} {
                lappend retired $key
                dict unset Pairs $key
            }
        }
        if {[info exists Scripts]} {
            $Scripts prune
        }
        return $retired
    }
    method SwapCoordinates {reading} {
        # Restore physical coordinates after sampling against the Y vector.
        #  reading - Summary or individual crossing.
        return [dict replace $reading x [dict get $reading y] y [dict get $reading x]]
    }
    method Reading {item wave remember} {
        # Sample a single waveform at the requested position.
        #  item - Resolved cursor definition.
        #  wave - Element name.
        #  remember - Update the branch hint only for committed readings.
        set id [dict get $item id]
        set hint [dict getdef $item branches $wave [dict getdef $Hints $id $wave {}]]
        set policy [dict get $item crossing]
        # The sampler indexes its first vector. Restore physical X/Y in every public hit.
        set vectors [$Window waveformVectors $wave]
        set horizontal [expr {[my Coordinate $item] eq {y}}]
        if {$horizontal} {
            set vectors [lreverse $vectors]
        }
        set data [$Sampler sample {*}$vectors [dict get $item position] [dict get $item mode] $hint $policy]
        if {$horizontal} {
            set data [my SwapCoordinates $data]
            if {[dict exists $data hits]} {
                dict set data hits [lmap hit [dict get $data hits] {my SwapCoordinates $hit}]
            }
        }
        if {($remember) && ($policy ne {all}) && ([dict get $data status] eq {valid})} {
            dict set Hints $id $wave [dict get $data index]
        }
        dict set data waveform $wave
        dict set data track [$Graph element cget $wave -track]
        dict set data xaxis [$Graph element cget $wave -mapx]
        dict set data yaxis [$Graph element cget $wave -mapy]
        return $data
    }
    method crossings {id} {
        # Return an ordered list per attached waveform without changing the branch.
        #  id - Cartesian cursor ID.
        set item [my Current $id]
        if {($Chart) || ((![dict get $item all]) && ([dict get $item waveform] eq {}))} {
            return -code error {Crossings require an attached Cartesian cursor}
        }
        dict set item crossing all
        set reading [my Measure $item false]
        if {[dict get $item all]} {
            return [dict map {wave value} [dict get $reading readings] {dict get $value hits}]
        }
        return [dict get $reading hits]
    }
    method crossing {id direction} {
        # Cycle through the acquisition order at the requested coordinate and resume continuous tracking.
        #  id - Cursor attached to one waveform.
        #  direction - next or previous.
        set item [my Current $id]
        if {[dict get $item all]} {
            return -code error {Select one waveform to change crossings}
        }
        set hits [my crossings $id]
        if {![llength $hits]} {
            return -code error {No crossing at this position}
        }
        set index [dict get [my Measure $item false] index]
        set offset [expr {$direction eq {next} ? 1 : -1}]
        set i [lsearch -exact [lmap hit $hits {dict get $hit index}] $index]
        if {[dict get $item crossing] eq {all}} {
            set i [expr {$offset == 1 ? -1 : 0}]
        }
        set hit [lindex $hits [expr {($i + $offset) % [llength $hits]}]]
        my configure $id [dict create [my Coordinate $item] [dict get $item position] crossing continuous]\
                [dict get $hit index]
        return [my values $id]
    }
    method values {{id {}} {format string}} {
        # Read one cursor or an ordered dictionary of all cursor measurements.
        #  id - Optional cursor ID.
        #  format - Complex display string or numeric list.
        if {$id eq {}} {
            set result [dict create]
            foreach key [my ids] {
                dict set result $key [my values $key $format]
            }
            return $result
        }
        set result [my Measure [my Current $id] true]
        if {($format eq {list}) && ($Chart)} {
            if {[dict exists $result complexList]} {
                dict set result complex [dict get $result complexList]
            }
            dict for {wave reading} [dict getdef $result readings {}] {
                if {[dict exists $reading complexList]} {
                    dict set result readings $wave complex [dict get $reading complexList]
                }
            }
        }
        return $result
    }
    method branches {id position pixel} {
        # Pick the nearest crossing along the other axis and record data indices for replay.
        #  id - Cartesian cursor.
        #  position - Proposed axis.
        #  pixel - Graph-relative pointer on the other axis.
        set item [my Current $id]
        if {[dict get $item crossing] ne {nearest}} {
            return
        }
        dict set item position $position
        dict set item crossing all
        set reading [my Measure $item false]
        set other [expr {[my Coordinate $item] eq {y} ? {x} : {y}}]
        set result [dict create]
        dict for {wave line} [dict getdef $reading readings [dict create [dict get $item waveform] $reading]] {
            set distance Inf
            foreach hit [dict getdef $line hits {}] {
                set row [$Graph axis transform [dict get $line ${other}axis] [dict get $hit $other]]
                set d [expr {abs($pixel - $row)}]
                if {$d < $distance} {
                    dict set result $wave [dict get $hit index]
                    set distance $d
                }
            }
        }
        return $result
    }
    method preview {id position {branches {}}} {
        # Sample a proposed drag without changing stored coordinates or branch hints.
        #  id - Cursor being dragged.
        #  position - Proposed axis coordinate or trajectory location dictionary.
        #  branches - Optional waveform to sample index mapping for pointer selection.
        set item [my Current $id]
        if {[dict get $item locked]} {
            return -code error {Unlock the cursor before moving it}
        }
        if {$Chart} {
            dict set item location $position
            dict set item position [expr {[dict get $position index] + [dict get $position fraction]}]
        } else {
            dict set item position $position
            dict set item branches $branches
        }
        return [my Measure $item false]
    }
    method groupState {} {
        # Return the next visibility action and whether any cursor can be summoned.
        # Inspect definitions without sampling waveforms or running measurement scripts.
        set action {}
        set movable 0
        dict for {id item} $Cursors {
            if {[dict get $item visible]} {
                set action hide
            } elseif {$action eq {}} {
                set action show
            }
            if {![dict get $item locked]} {
                set movable 1
            }
            if {($action eq {hide}) && ($movable)} {
                break
            }
        }
        return [list $action $movable]
    }
    method groupActions {} {
        # Return the next visibility and lock actions, or an empty list without cursors.
        lassign [my groupState] visibility movable
        if {$visibility ne {}} {
            return [list $visibility [expr {$movable ? {lock} : {unlock}}]]
        }
        return
    }
    method visibility {id visible} {
        # Change marker visibility without moving cursors, including locked ones.
        #  id - Cursor ID or -all.
        #  visible - Boolean visibility.
        # Returns: The definition for one cursor or the IDs changed by a group operation.
        return [my SetFlag $id visible $visible]
    }
    method lock {id locked} {
        # Change movement protection without changing position or visibility.
        #  id - Cursor ID or -all.
        #  locked - Boolean movement lock.
        # Returns: The definition for one cursor or the IDs changed by a group operation.
        return [my SetFlag $id locked $locked]
    }
    method SetFlag {id key value} {
        # Refresh the plot once for a group edit and skip unchanged definitions.
        #  id - Cursor ID or -all.
        #  key - visible or locked.
        #  value - Requested boolean.
        if {$id ne {-all}} {
            return [my configure $id [dict create $key $value]]
        }
        set changed [list]
        dict for {cursor item} $Cursors {
            if {(![dict get $item $key]) != (!$value)} {
                dict set Cursors $cursor $key $value
                lappend changed $cursor
            }
        }
        if {[llength $changed]} {
            $Window refreshCursors $changed [expr {$key eq {locked} || $value}]
        }
        return $changed
    }
    method summon {id} {
        # Bring a single cursor to the centre or distribute all movable guides across the view.
        #  id - Cursor ID or -all. A group result separates successful IDs from skipped diagnostics.
        if {$id ne {-all}} {
            return [my SummonAt $id 0.5]
        }
        set result [dict create summoned {} skipped {}]
        set movable [dict create]
        set totals [dict create]
        set indices [dict create]
        dict for {key item} $Cursors {
            if {[dict get $item locked]} {
                dict set result skipped $key locked
            } else {
                set dimension [my Coordinate $item]
                dict incr totals $dimension
                dict set movable $key $dimension
            }
        }
        dict for {key dimension} $movable {
            dict incr indices $dimension
            set fraction [expr {double([dict get $indices $dimension]) / (1 + [dict get $totals $dimension])}]
            if {[catch {my SummonAt $key $fraction} reason]} {
                dict set result skipped $key $reason
            } else {
                dict lappend result summoned $key
            }
        }
        return $result
    }
    method SummonAt {id fraction} {
        # Resolve a visible target using the cursor's own axis or attached trajectory.
        #  id - Cursor ID.
        #  fraction - Fraction of the visible axis range.
        if {$Chart} {
            set item [my Current $id]
            lassign [$Graph extents plotarea] left top width height
            set hit [my pick [dict get $item waveform] [expr {$left + round($width * $fraction)}]\
                             [expr {$top + $height / 2}]\
                             [dict get $item mode] [expr {max($width, $height)}]]
            if {$hit eq {}} {
                return -code error {No visible trajectory point}
            }
            set options [dict remove $hit waveform]
            set preview [my preview $id $options]
            if {([dict get $preview status] ne {valid}) ||\
                        (![$Graph inside {*}[$Graph transform [dict get $preview x] [dict get $preview y]]])} {
                return -code error {No visible trajectory point}
            }
            dict set options visible true
            my configure $id $options
            return [my values $id]
        }
        set axis [dict get [my Current $id] axis]
        lassign [$Graph axis limits $axis] low high
        if {[$Graph axis cget $axis -logscale]} {
            set position [expr {exp((1.0 - $fraction) * log($low) + $fraction * log($high))}]
        } else {
            set position [expr {(1.0 - $fraction) * $low + $fraction * $high}]
        }
        set key [my Coordinate [my Current $id]]
        set snapped [dict get [my preview $id $position] $key]
        if {($snapped < $low) || ($snapped > $high)} {
            return -code error {No visible sample. Switch to linear mode or adjust the view}
        }
        my configure $id [dict create $key $position visible true]
        return [my values $id]
    }
    method Measure {item remember} {
        # Resolve a stored or provisional cursor against live waveforms.
        #  item - Cursor definition.
        #  remember - Preserve the chosen branch for subsequent movement.
        if {$Chart} {
            return [my Trajectory $item]
        }
        set wave [dict get $item waveform]
        if {$wave ne {}} {
            return [dict merge $item [my Reading $item $wave $remember]]
        }
        set key [my Coordinate $item]
        dict set item x {}
        dict set item y {}
        dict set item $key [dict get $item position]
        dict set item ${key}axis [dict get $item axis]
        if {$key eq {y}} {
            dict set item track [dict get [$Window axisOwnership [dict get $item axis]] track]
        }
        dict set item status free
        if {[dict get $item all]} {
            dict set item status all
            dict set item readings {}
            foreach line [$Graph element names] {
                if {([$Graph element cget $line -map$key] eq [dict get $item axis]) &&
                        ([my covers $item [$Graph element cget $line -track]])} {
                    dict set item readings $line [my Reading $item $line $remember]
                }
            }
        }
        return $item
    }
    method step {id count} {
        # Move by recorded samples, preserving duplicate positions and branch identity.
        #  id - Cursor attached to one Cartesian waveform or a trajectory anchor.
        #  count - Signed number of samples.
        set item [my values $id]
        if {[dict get $item status] ne {valid}} {
            return -code error {Stepping requires a valid single-waveform reading}
        }
        if {$count == 0} {
            return $item
        }
        if {[dict getdef $item crossing {}] eq {all}} {
            return -code error {Select a single crossing before stepping}
        }
        set i [expr {[dict get $item index] + $count}]
        if {($count < 0) && ([dict get $item fraction] > 0)} {
            incr i
        }
        if {$Chart} {
            my configure $id [dict create index $i]
            return [my values $id]
        }
        set key [my Coordinate $item]
        set xv [lindex [$Window waveformVectors [dict get $item waveform]] [expr {$key eq {y}}]]
        if {($i < 0) || ($i >= [$xv length])} {
            return -code error {Step outside the waveform}
        }
        my configure $id [dict create $key [$xv index [expr {[$xv offset] + $i}]] crossing continuous] $i
        return [my values $id]
    }
    method Compatible {a b} {
        # Compare stable axis identities or matching known automatic quantity keys.
        #  a - First axis.
        #  b - Second axis.
        if {$a eq $b} {
            return true
        }
        set key [$Window axisKey $a]
        return [expr {($key ne {}) && ([lindex $key 0] ne {unknown}) && ($key eq [$Window axisKey $b])}]
    }
    method Differences {a b} {
        # Calculate directed differences, leaving undefined results empty.
        #  a - First reading.
        #  b - Second reading.
        if {$Chart} {
            return [my ChartDifferences $a $b]
        }
        set data [dict create dx {} dy {} absdx {} absdy {} reciprocal {} slope {} xratio {} yratio {} gain {}]
        foreach key {x y} {
            set valid($key) [expr {([llength [dict get $a $key]] == 1) && ([llength [dict get $b $key]] == 1) &&\
                                           ([my Compatible [dict get $a ${key}axis] [dict get $b ${key}axis]])}]
        }
        if {$valid(x)} {
            set dx [expr {[dict get $b x] - [dict get $a x]}]
            dict set data dx $dx
            dict set data absdx [expr {abs($dx)}]
            if {$dx != 0} {
                dict set data reciprocal [expr {1.0 / abs($dx)}]
            }
            if {[dict get $a x] != 0} {
                dict set data xratio [expr {double([dict get $b x]) / [dict get $a x]}]
            }
        }
        if {$valid(y)} {
            set dy [expr {[dict get $b y] - [dict get $a y]}]
            dict set data dy $dy
            dict set data absdy [expr {abs($dy)}]
            if {($valid(x)) && ($dx != 0)} {
                dict set data slope [expr {double($dy) / $dx}]
            }
            if {[dict get $a y] != 0} {
                set ratio [expr {double([dict get $b y]) / [dict get $a y]}]
                dict set data yratio $ratio
                if {$ratio != 0} {
                    dict set data gain [expr {20.0 * log10(abs($ratio))}]
                }
            }
        }
        return $data
    }
    ### Session persistence
    self method savedNumber {kind id previous} {
        # Validate creation order while allowing gaps left by deletions.
        #  kind - Literal ID prefix.
        #  id - Saved local ID.
        #  previous - Last assigned number.
        if {![string is entier -strict $previous] || $previous < 0} {error "Invalid $kind counter"}
        if {![regexp {^([a-z]+)([1-9][0-9]*)$} $id -> prefix number] || $prefix ne $kind || $number <= $previous} {
            error "Invalid saved $kind ID '$id'"
        }
        return $number
    }
    method sessionSnapshot {} {
        # Store committed definitions and branch choices, never marker geometry or computed readings.
        set guides {}
        foreach id [my ids] {
            set item [my Current $id]
            set options [dict filter $item key name waveform all mode locked visible]
            if {$Chart} {
                set options [dict merge $options [dict get $item location]]
            } else {
                dict set options [my Coordinate $item] [dict get $item position]
                foreach key {axis tracks crossing} {
                    if {[dict exists $item $key]} {dict set options $key [dict get $item $key]}
                }
            }
            dict set guides $id [dict merge $options [dict get $item overrides]]
        }
        set result [dict create serial $Serial pairSerial $PairSerial guides $guides pairs $Pairs hints $Hints]
        if {[info exists Scripts]} {dict set result scripts [$Scripts sessionSnapshot]}
        return $result
    }
    method restoreSession {saved runner} {
        # Rebuild a fresh manager after the plot has live axes and waveforms.
        #  saved - Measurement definitions in creation order.
        #  runner - Trusted host prefix for explicitly re-enabled scripts.
        if {$Serial || $PairSerial || [info exists Scripts]} {error "Expected a fresh cursor manager"}
        set allowed [concat {name waveform all mode locked visible} [dict keys [[self class] styleMap]]]
        if {$Chart} {
            lappend allowed param index fraction hint
        } else {
            lappend allowed x y axis tracks crossing
        }
        dict for {id options} [dict get $saved guides] {
            set Serial [[self class] savedNumber cursor $id $Serial]
            foreach key [dict keys $options] {
                if {$key ni $allowed} {error "Invalid saved cursor field '$key'"}
            }
            foreach flag {all locked visible} {
                if {![string is boolean -strict [dict get $options $flag]]} {error "Invalid cursor flag '$flag'"}
            }
            if {[dict get $options mode] ni {linear nearest}} {error "Invalid cursor sampling mode"}
            if {$Chart} {
                if {[dict get $options waveform] eq {}} {error "Missing trajectory anchor"}
            } else {
                if {[dict get $options crossing] ni {continuous first last nearest all}} {
                    error "Invalid cursor crossing policy"
                }
                set dim [expr {[dict exists $options x] ? {x} : {y}}]
                if {![dict exists [$Window axisReferences {} $dim] [dict get $options axis]]} {
                    error "Invalid saved cursor axis"
                }
            }
            dict set Cursors $id [my NewCursor $Serial $options]
        }
        dict for {id hints} [dict get $saved hints] {
            my Current $id
            dict for {wave index} $hints {
                if {$Chart || $wave ni [$Graph element names] || ![string is entier -strict $index] || $index < 0} {
                    error "Invalid crossing hint for '$id'"
                }
                dict set Hints $id $wave $index
            }
        }
        dict for {id pair} [dict get $saved pairs] {
            set number [[self class] savedNumber pair $id $PairSerial]
            set from [dict get $pair from]
            set to [dict get $pair to]
            set name [dict get $pair name]
            if {[string trim $name] eq {} || [dict get $pair id] ne $id} {error "Invalid saved pair '$id'"}
            set side [dict getdef $pair overrides labelposition inherit]
            set created [my NewPair $number $from $to $side]
            if {$created ne $id} {error "Duplicate saved pair '$id'"}
            dict set Pairs $id name $name
        }
        foreach key {serial pairSerial} current [list $Serial $PairSerial] {
            set value [dict get $saved $key]
            if {![string is entier -strict $value] || $value < $current} {error "Invalid saved $key"}
        }
        set Serial [dict get $saved serial]
        set PairSerial [dict get $saved pairSerial]
        if {[dict exists $saved scripts]} {
            if {$runner eq {}} {error "Missing measurement script host"}
            [my scripts $runner] restoreSession [dict get $saved scripts]
        }
    }
    method snapshot {{preview {}}} {
        # Sample each cursor once and compute every directed pair from the same readings.
        #  preview - Optional transient reading for the cursor being dragged.
        set measurements [dict create]
        foreach id [my ids] {
            if {$id eq [dict getdef $preview id {}]} {
                dict set measurements $id $preview
            } else {
                dict set measurements $id [my values $id]
            }
        }
        set pairs [dict create]
        dict for {id pair} $Pairs {
            dict set pairs $id [my Compare $pair $measurements]
        }
        return [dict create cursors $measurements pairs $pairs]
    }
    method Compare {pair {measurements {}}} {
        # Match multi-waveform readings by element identity.
        #  pair - Directed pair record.
        #  measurements - Optional complete snapshot keyed by cursor ID.
        if {[dict size $measurements]} {
            set a [dict get $measurements [dict get $pair from]]
            set b [dict get $measurements [dict get $pair to]]
        } else {
            set a [my values [dict get $pair from]]
            set b [my values [dict get $pair to]]
        }
        set result [dict merge [my PairDefinition $pair] [my Differences $a $b]]
        if {([dict get $a all]) || ([dict get $b all])} {
            dict set result readings {}
            set first [dict getdef $a readings [dict create [dict get $a waveform] $a]]
            set last [dict getdef $b readings [dict create [dict get $b waveform] $b]]
            dict for {wave value} $first {
                if {[dict exists $last $wave]} {
                    dict set result readings $wave [my Differences $value [dict get $last $wave]]
                }
            }
        }
        return $result
    }
    method PairDefinition {pair} {
        # Resolve the live default without storing it in the directed pair.
        #  pair - Stored pair record.
        set origin [dict get $Cursors [dict get $pair from]]
        set orientation [dict getdef $origin orientation vertical]
        set side [$Window pairLabelPosition $orientation]
        dict set pair labelposition [dict getdef $pair overrides labelposition $side]
        return $pair
    }
    method PairOverrides {from position} {
        # Validate a pair box edge before changing the pair or allocating its ID.
        #  from - Origin cursor ID. Both endpoints share an orientation.
        #  position - Explicit edge, hidden or inherit.
        if {$position eq {inherit}} {
            return
        }
        set sides {top bottom hidden}
        if {[dict getdef $Cursors $from orientation vertical] eq {horizontal}} {
            set sides {left right hidden}
        }
        if {$position ni $sides} {
            return -code error "Expected [join $sides {, }] or inherit for the pair label position"
        }
        return [dict create labelposition $position]
    }
    method NewPair {number key value args} {
        # Register a directed pair without scheduling a paint.
        #  number - Numeric suffix to use for a new pair.
        #  key - Origin cursor.
        #  value - Destination cursor.
        #  args - Optional label position.
        my Current $key
        my Current $value
        if {$key eq $value} {
            return -code error {A pair requires two different cursors}
        }
        if {$value ni [my partners $key]} {
            return -code error {Cannot pair horizontal and vertical cursors}
        }
        set overrides {}
        if {[llength $args]} {
            set overrides [my PairOverrides $key [lindex $args 0]]
        }
        dict for {id record} $Pairs {
            if {([dict get $record from] eq $key) && ([dict get $record to] eq $value)} {
                return $id
            }
        }
        set PairSerial $number
        set id pair$number
        dict set Pairs $id [dict create id $id name P$PairSerial from $key to $value overrides $overrides]
        return $id
    }
    method pair {operation args} {
        # Manage ordered pairs without changing either endpoint.
        #  operation - add, list, info, configure, reset, values, value, rename, reverse or remove.
        #  args - Validated arguments for this operation.
        lassign $args key value
        switch -- $operation {
            list {
                return [dict keys $Pairs]
            }
            add {
                set number [expr {$PairSerial + 1}]
                set id [my NewPair $number $key $value {*}[lrange $args 2 end]]
                if {$PairSerial != $number} {return $id}
                $Window refreshCursors $id true
                return $id
            }
        }
        if {![dict exists $Pairs $key]} {
            return -code error "Unknown cursor pair '$key'"
        }
        set pair [dict get $Pairs $key]
        switch -- $operation {
            info {
                return [my PairDefinition $pair]
            }
            configure - reset {
                set overrides {}
                if {$operation eq {configure}} {
                    set overrides [my PairOverrides [dict get $pair from] $value]
                }
                dict set Pairs $key overrides $overrides
                set definition [my PairDefinition [dict get $Pairs $key]]
                $Window refreshCursors $key [expr {[dict get $definition labelposition] ne {hidden}}]
                return $definition
            }
            values {
                return [my Compare $pair]
            }
            value {
                return [dict get [my Compare $pair] $value]
            }
            rename {
                if {[string trim $value] eq {}} {
                    return -code error {Pair name cannot be blank}
                }
                dict set Pairs $key name $value
            }
            reverse {
                set a [dict get $pair from]
                set b [dict get $pair to]
                dict for {id existing} $Pairs {
                    if {([dict get $existing from] eq $b) && ([dict get $existing to] eq $a)} {
                        return -code error "Reverse pair already exists as '$id'"
                    }
                }
                dict set Pairs $key from $b
                dict set Pairs $key to $a
            }
            remove {
                dict unset Pairs $key
                if {[info exists Scripts]} {
                    $Scripts prune
                }
                $Window refreshCursors $key
                return
            }
            default {
                return -code error "Unknown pair operation '$operation'"
            }
        }
        $Window refreshCursors $key true
        return $key
    }
}

### Shared cursor display formatting
oo::class create ::spicetracesurfer::gui::CursorNumbers {
    classmethod _ruffClassHook {} {
        # Describe the numeric display mixin.
        return {preamble {
            CursorTable and PlotWindow use the same conversion for built-in measurements.
            Only the display text is rounded. Script results and sampled values remain untouched.
        }}
    }
    variable Conversion Engineering
    self method validFormat {pattern} {
        # Accept one bounded Tcl floating-point conversion or engineering notation.
        #  pattern - User-supplied display format. No substitution or evaluation is performed.
        if {$pattern eq {engineering}} {
            return true
        }
        if {![regexp {^(eng:)?%[-+ #0]{0,5}[0-9]{0,2}(?:\.(?:[0-9]{1,2}|\*))?([efgEG])$} $pattern -> prefix type]} {
            return false
        }
        if {($prefix ne {}) && ($type ne {f})} {
            return false
        }
        return true
    }
    method SetCursorFormat {{digits 9} {pattern %.*g}} {
        # Prepare the conversion once per preference change.
        #  digits - Precision for dynamic conversions.
        #  pattern - Tcl floating-point conversion or engineering format.
        # Returns: Whether the effective format changed.
        if {![::spicetracesurfer::gui::CursorNumbers validFormat $pattern]} {
            return -code error {Invalid cursor number format}
        }
        set engineering [expr {($pattern eq {engineering}) || ([string match eng:* $pattern])}]
        if {$pattern eq {engineering}} {
            set pattern %.*f
        } elseif {$engineering} {
            set pattern [string range $pattern 4 end]
        }
        set conversion [list $pattern]
        if {[string first * $pattern] >= 0} {
            lappend conversion $digits
        }
        if {([info exists Conversion]) && ($Conversion eq $conversion) && ($Engineering == $engineering)} {
            return false
        }
        set Conversion $conversion
        set Engineering $engineering
        return true
    }
    method CursorNumber {value} {
        # Format one numeric component. Split its decimal exponent before scaling to handle subnormals.
        #  value - A built-in numeric reading, never a script result.
        if {(!$Engineering) || (abs($value) == Inf)} {
            return [format {*}$Conversion $value]
        }
        lassign [split [format %.16e $value] e] mantissa power
        scan $power %d exponent
        set shift [expr {$exponent % 3}]
        set exponent [expr {$exponent - $shift}]
        set scaled [expr {$mantissa * (10 ** $shift)}]
        set text [format {*}$Conversion $scaled]
        if {abs($text) >= 1000} {
            incr exponent 3
            set text [format {*}$Conversion [expr {$scaled / 1000.0}]]
        }
        return [format {%se%+03d} $text $exponent]
    }
    method CursorPairText {pair} {
        # Format the signed scalar rows of a directed pair for its plot label.
        #  pair - Pair reading from the measurement snapshot.
        set lines [list]
        foreach {field label} {dx ΔX dy ΔY dparam Δparameter} {
            set value [dict getdef $pair $field {}]
            if {$value ne {}} {
                lappend lines "$label=[my CursorNumber $value]"
            }
        }
        if {[llength $lines]} {
            return [join [linsert $lines 0 [dict get $pair name]] \n]
        }
        return
    }
    method CursorImaginary {value symbol {positive +}} {
        # Place the sign before the imaginary unit, even for explicitly signed conversions.
        #  value - Imaginary component.
        #  symbol - i in the table or j on a chart.
        #  positive - Positive sign, empty for an isolated guide coordinate.
        set sign [expr {$value < 0 ? {-} : $positive}]
        set magnitude [string trimleft [my CursorNumber [expr {abs($value)}]] { +}]
        return "$sign$symbol$magnitude"
    }
    method CursorComplex {pair symbol} {
        # Format both components independently, including their engineering exponents.
        #  pair - Real and imaginary values.
        #  symbol - Imaginary unit for the destination.
        lassign $pair real imag
        return "[my CursorNumber $real][my CursorImaginary $imag $symbol]"
    }
}

### Cursor measurement table
oo::class create ::spicetracesurfer::gui::CursorTable {
    mixin ::spicetracesurfer::gui::CursorNumbers
    classmethod _ruffClassHook {} {
        # Describe the measurement view and its two host callbacks.
        return {preamble {
            A read-only measurement sheet with independent splitlayout pages. Each PlotWindow owns its
            measurements. The provider returns a dictionary of windows and titles. The optional action prefix receives
            public cursor subcommands. Call reconcile after plot changes and changed on measurement notifications.
        }}
    }
    self method unknown {w args} {
        # Construct a table at a widget path.
        #  w - Frame pathname or class operation.
        #  args - Provider and optional action prefix.
        if {[string match .* $w]} {
            [self] new $w {*}$args
            return $w
        }
        next $w {*}$args
    }
    self method validFormat {pattern} {
        # Validate a shared display conversion for the preferences editor.
        #  pattern - Proposed numeric format.
        return [::spicetracesurfer::gui::CursorNumbers validFormat $pattern]
    }
    variable FollowDrag Path Provider Host Layout Pages Tables Preview Pending SyncNeeded Rows Columns
    constructor {path provider {host {}}} {
        # Create a tab strip without independent add, close or rename controls.
        #  path - New frame.
        #  provider - Command returning plot paths and titles.
        #  host - Optional prefix handling cursor actions.
        package require Tktable 2.12
        package require splitlayout
        set Path [ttk::frame $path]
        my SetCursorFormat
        set FollowDrag true
        set Provider $provider
        set Host $host
        set Pages [dict create]
        set Tables [dict create]
        set Preview {}
        set Pending {}
        set SyncNeeded true
        set Layout [::splitlayout::splitlayout $path.tabs -tabmanagement independent -taboverflow scroll\
                            -tabaddbutton false -tabclosebutton none -tabrename false]
        ttk::label $path.empty -text {Add a plot to display measurements.} -anchor center
        pack $path.empty -fill both -expand true
        rename ::$path ::$path.fr
        rename [self] ::$path
        bind $path <Destroy> +[list [self] destroy]
        bind $path <Map> +[namespace code {my reconcile}]
        bind $Layout <<SplitlayoutTabSelected>> +[namespace code {my Queue}]
    }
    destructor {
        # Cancel pending draws before destroying any child frames.
        after cancel $Pending
        if {[winfo exists $Path]} {
            bind $Path <Destroy> {}
            destroy $Path
        }
    }
    method refreshStyle {} {
        # Follow changes to the application fonts and the current ttk palette.
        dict for {page table} $Tables {my StyleSheet $table}
    }
    method StyleSheet {table} {
        # Use ordinary cell text throughout, including the waveform and track captions.
        #  table - A page's TkTable widget.
        set bg [ttk::style lookup Treeview -background {} white]
        set fg [ttk::style lookup TLabel -foreground {} black]
        set height [expr {[font metrics TkDefaultFont -linespace] + 6}]
        $table configure -background $bg -foreground $fg -font TkDefaultFont -rowheight -$height
        $table tag configure title -font TkDefaultFont -foreground $fg -background $bg -relief flat
        $table tag configure heading -anchor center -font TkDefaultFont -relief flat -foreground $fg \
                -background [ttk::style lookup TFrame -background {} $bg]
        $table tag row heading 0
        $table tag raise heading title
        $table tag configure field -anchor w
        $table tag col field 0
        foreach tag {sel active} {
            $table tag configure $tag -relief flat -background [ttk::style lookup Treeview -background \
                    {selected focus} #356893] -foreground [ttk::style lookup Treeview -foreground {selected focus} white]
        }
    }
    method displayOptions {digits follow {pattern %.*g}} {
        # Apply table-only preferences to the current and future sheets.
        #  digits - Significant digits for built-in numeric readings.
        #  follow - Select the dragged cursor's plot during preview.
        #  pattern - Tcl numeric format, engineering or eng: followed by a fixed-point conversion.
        my SetCursorFormat $digits $pattern
        set FollowDrag $follow
        my Queue
    }
    method reconcile {} {
        # Defer layout discovery until splitlayout has completed its edit.
        set SyncNeeded true
        my Queue
    }
    method changed {change} {
        # Retain only the latest drag preview. A committed change clears it.
        #  change - PlotWindowMeasurementsChanged payload.
        set window [dict get $change window]
        set preview [dict get $change preview]
        if {$preview eq {}} {
            dict unset Preview $window
        } else {
            if {![winfo ismapped $Path]} {
                return
            }
            dict set Preview $window $preview
            if {($FollowDrag) && ([dict exists $Pages $window]) && ([$Layout selecttab] ne [dict get $Pages $window])} {
                $Layout selecttab [dict get $Pages $window]
            }
        }
        if {[dict getdef $Pages $window {}] eq [$Layout selecttab]} {
            my Queue
        }
    }
    method Queue {} {
        # Coalesce mouse motion and batch operations while the sheet is visible.
        if {($Pending eq {}) && ([winfo ismapped $Path])} {
            set Pending [after idle [namespace code {my Paint}]]
        }
    }
    method Sync {} {
        # Keep stable pages across plot renames, floating and tab reordering.
        if {!$SyncNeeded} {
            return
        }
        set SyncNeeded false
        set plots [{*}$Provider]
        dict for {window page} $Pages {
            if {![dict exists $plots $window]} {
                set cells [[dict get $Tables $page] cget -variable]
                $Layout deletetab $page
                unset -nocomplain $cells
                dict unset Rows $page
                dict unset Columns $page
                dict unset Pages $window
                dict unset Tables $page
                dict unset Preview $window
            }
        }
        set selected [$Layout selecttab]
        dict for {window title} $plots {
            if {![dict exists $Pages $window]} {
                set page [$Layout addtab $title]
                dict set Pages $window $page
                my CreateSheet $page
            } else {
                set page [dict get $Pages $window]
                if {[$Layout tabtitle $page] ne $title} {
                    $Layout tabtitle $page $title
                }
            }
        }
        if {[dict size $Pages]} {
            pack forget $Path.empty
            pack $Layout -fill both -expand true
            if {$selected eq {}} {
                set selected [lindex [$Layout tabs] 0]
            }
            if {[$Layout selecttab] ne $selected} {
                $Layout selecttab $selected
            }
        } else {
            pack forget $Layout
            pack $Path.empty -fill both -expand true
        }
    }
    method CreateSheet {page} {
        # Give each plot independent column widths, scroll positions and row selection.
        #  page - New splitlayout page.
        set leaf [$Layout root $page]
        if {$leaf eq {}} {
            set leaf [$Layout addleaf $page]
        }
        set f [$Layout frame $leaf]
        set cells [info object namespace [self]]::cells$f
        set table [::table $f.sheet -variable $cells -cols 2 -rows 2 -titlecols 1 -titlerows 1 \
                -width 2 -height 6 -state disabled -selectmode browse -selecttype row -exportselection false \
                -anchor e -relief flat -borderwidth 1 -highlightthickness 0 -ipadx 4 -multiline 0 \
                -resizeborders col -drawmode slow -ellipsis … -xscrollcommand [list $f.x set] \
                -yscrollcommand [list $f.y set]]
        dict set Tables $page $table
        dict set Rows $page {}
        dict set Columns $page {}
        my StyleSheet $table
        $table width 0 -160 1 -145
        bind $table <<ThemeChanged>> [namespace code [list my StyleSheet $table]]
        ttk::scrollbar $f.x -orient horizontal -command [list $table xview]
        ttk::scrollbar $f.y -orient vertical -command [list $table yview]
        grid $table $f.y -column 1 -sticky nsew
        grid $f.x -column 1 -sticky ew
        grid columnconfigure $f 1 -weight 1
        ::spicetracesurfer::gui::GridScrollbar $f.y
        grid rowconfigure $f 0 -weight 1
        bind $table <Button-3> [namespace code [list my Popup $page %x %y %X %Y]]
        bind $table <<Copy>> [namespace code {
            my Copy [$Layout selecttab]
            break
        }]
    }
    method Page {title} {
        # Resolve literal titles, including glob and Tcl metacharacters.
        #  title - Plot title.
        foreach page [$Layout tabs] {
            if {[$Layout tabtitle $page] eq $title} {
                return $page
            }
        }
        return -code error "Unknown plot '$title'"
    }
    method Window {page} {
        # Find the plot owning a sheet.
        #  page - Existing page.
        dict for {window candidate} $Pages {
            if {$candidate eq $page} {
                return $window
            }
        }
        return -code error {No plot selected}
    }
    method Sheet {page {live false} {format string}} {
        # Build the full-precision matrix shared by display, clipboard and commands.
        #  page - Plot page.
        #  live - Include uncommitted pointer feedback and menu captions for display only.
        #  format - Numeric list or signed text for plotted complex values.
        set window [my Window $page]
        set preview {}
        if {$live} {
            set preview [dict getdef $Preview $window {}]
        }
        set snapshot [[$window cursors] snapshot $preview]
        set cursors [dict get $snapshot cursors]
        set pairs [dict get $snapshot pairs]
        set columns [dict create]
        set cells [dict create]
        set rows {x X y Y crossings Crossings}
        set differences {dx {ΔX} dy {ΔY} absdx {|ΔX|} absdy {|ΔY|} reciprocal {1/|ΔX|}\
                                 slope Slope xratio {X ratio} yratio {Y ratio} gain {Gain (dB)}}
        set chart [expr {[$window configure -type] ne {graph}}]
        if {$chart} {
            set rows {param Parameter complex Complex x Real y Imaginary radius Magnitude angle Angle angleUnits Units}
            set differences {dparam {Δparameter} dcomplex {Δ complex} dx {Δ real} dy {Δ imaginary}
                dradius {Δ magnitude} dangle {Δ angle (deg)} gain {Gain (dB)}}
            if {[$window configure -type] eq {smith}} {
                lappend rows gamma Gamma z0 {Z0 (Ω)} impedance {Z (Ω)} admittance {Y (S)} resistance {R (Ω)}\
                        reactance {X (Ω)} conductance {G (S)} susceptance {B (S)} vswr VSWR\
                        returnLoss {Return loss (dB)}
                lappend rows normalizedImpedance {Normalized Z} normalizedAdmittance {Normalized Y}
                lappend differences dimpedance {Δ Z (Ω)} dadmittance {ΔY (S)} dresistance {Δ R} dreactance {ΔX}\
                        dconductance {Δ G} dsusceptance {Δ B} dvswr {Δ VSWR} dreturnLoss {Δ return loss (dB)}
            }
        }
        set singles $rows
        if {!$chart} {
            dict set rows orientation Orientation
            dict set rows tracks Tracks
        }
        if {[dict size $pairs]} {
            set rows [dict merge $rows $differences]
        }
        set rows [dict merge $rows {waveform Waveform axis {X axis} yaxis {Y axis} track Track index Sample\
                                            fraction Fraction mode Sampling status Status visible Visible\
                                            locked Locked}]
        if {$chart} {
            set rows [dict remove $rows axis yaxis track]
            dict set rows all {All waveforms}
        }
        dict for {id item} $cursors {
            dict set columns $id [dict get $item name]
        }
        dict for {id pair} $pairs {
            set a [dict get $columns [dict get $pair from]]
            set b [dict get $columns [dict get $pair to]]
            dict set columns $id "[dict get $pair name]  $a -> $b"
        }
        # Resolve labels only for the visible table. Keep script, clipboard and row IDs unchanged.
        set captions {}
        if {$live && !$chart} {
            set tracks [dict merge {all {All tracks}} [$window trackLabels]]
        }
        dict for {id item} [dict merge $cursors $pairs] {
            if {[dict getdef $item orientation {}] eq {horizontal}} {
                dict set item axis [dict getdef $item xaxis {}]
            }
            if {$live && [dict exists $cursors $id]} {
                foreach key {axis yaxis} {
                    set axis [dict getdef $item $key {}]
                    if {$axis ne {}} {dict set item $key [$window axisName $axis]}
                }
                foreach key {track tracks} {
                    if {!$chart && [dict exists $item $key]} {
                        set names [lmap track [dict get $item $key] {dict getdef $tracks $track $track}]
                        dict set item $key [join $names {, }]
                    }
                }
                set wave [dict get $item waveform]
                if {$wave ne {}} {
                    if {![dict exists $captions $wave]} {dict set captions $wave [$window waveformMenuLabel $wave]}
                    dict set item waveform [dict get $captions $wave]
                }
            }
            dict for {field label} $rows {
                if {[dict exists $item $field]} {
                    if {($field eq {complex}) && ($format eq {list})} {
                        dict set cells $id $field [dict get $item complexList]
                    } else {
                        dict set cells $id $field [dict get $item $field]
                    }
                }
            }
            dict for {wave reading} [dict getdef $item readings {}] {
                if {[dict exists $cursors $id]} {
                    set fields [dict merge $singles {status Status}]
                } else {
                    set fields $differences
                }
                if {$live && ![dict exists $captions $wave]} {
                    dict set captions $wave [$window waveformMenuLabel $wave]
                }
                set caption [dict getdef $captions $wave $wave]
                dict for {field label} $fields {
                    set key [list $wave $field]
                    dict set rows $key "$caption / $label"
                    if {($field eq {complex}) && ($format eq {list})} {
                        dict set cells $id $key [dict getdef $reading complexList {}]
                    } else {
                        dict set cells $id $key [dict getdef $reading $field {}]
                    }
                }
            }
        }
        set scripts [[$window cursors] scripts]
        if {$scripts ne {}} {
            set extra [$scripts rows $snapshot [expr {$preview ne {}}]]
            set rows [dict merge $singles [dict get $extra rows] $rows]
            dict for {id values} [dict get $extra cells] {
                dict set cells $id [dict merge [dict get $cells $id] $values]
            }
        }
        return [dict create columns $columns rows $rows cells $cells]
    }
    method Paint {} {
        # Refresh the selected view in place without replacing the table on every motion.
        set Pending {}
        if {![winfo ismapped $Path]} {
            return
        }
        my Sync
        set page [$Layout selecttab]
        if {$page eq {}} {
            return
        }
        my Render $page
    }
    method cellIndex {row column} {
        # Translate stable keys into a TkTable index on the selected sheet.
        #  row - Measurement key or empty for the heading.
        #  column - Cursor or pair ID, or #0 for the field caption.
        my Sync
        set page [$Layout selecttab]
        set r [lsearch -exact [linsert [dict get $Rows $page] 0 {}] $row]
        set c [lsearch -exact [linsert [dict get $Columns $page] 0 #0] $column]
        if {$r < 0 || $c < 0} {error "Unknown measurement column or row"}
        return $r,$c
    }
    method SheetState {page} {
        # Store widths and selection by logical key, independent of physical cell indices.
        #  page - Existing page.
        set table [dict get $Tables $page]
        set state [dict create selection {}]
        set col 0
        foreach id [linsert [dict get $Columns $page] 0 #0] {
            dict set state widths $id [expr {abs([$table width $col])}]
            incr col
        }
        set selected [lindex [$table curselection] 0]
        if {$selected ne {}} {
            set row [$table index $selected row]
            if {$row > 0} {dict set state selection [list [lindex [dict get $Rows $page] $row-1]]}
        }
        return $state
    }
    method ApplySheetState {page state} {
        # Reattach surviving widths and the selected measurement to the current matrix.
        #  page - Existing page.
        #  state - Logical sheet state from an earlier render or a session archive.
        set table [dict get $Tables $page]
        set col 0
        set widths {}
        foreach id [linsert [dict get $Columns $page] 0 #0] {
            if {[dict exists $state widths $id]} {
                set width [dict get $state widths $id]
                lappend widths $col [expr {-max(1,$width)}]
            }
            incr col
        }
        if {[llength $widths]} {$table width {*}$widths}
        $table selection clear all
        foreach key [dict get $state selection] {
            set i [lsearch -exact [dict get $Rows $page] $key]
            if {$i >= 0} {$table selection set [expr {$i+1}],1}
        }
    }
    method Render {page} {
        # Resize only when identities change. During a drag write only changed display strings.
        #  page - Existing page.
        set table [dict get $Tables $page]
        upvar #0 [$table cget -variable] cells
        set data [my Sheet $page true list]
        set ids [dict keys [dict get $data columns]]
        set rows [dict get $data rows]
        if {![llength $ids]} {set rows {empty {No cursors}}}
        set keys [dict keys $rows]
        if {$ids ne [dict get $Columns $page] || $keys ne [dict get $Rows $page]} {
            set state [my SheetState $page]
            dict set Columns $page $ids
            dict set Rows $page $keys
            array unset cells *,*
            $table configure -cols [expr {max(2,1+[llength $ids])}] -rows [expr {1+[llength $keys]}]
            set cells(0,0) Measurement
            foreach id $ids {
                if {[dict exists $state widths $id]} {continue}
                set width 145
                foreach key {waveform track tracks axis yaxis} {
                    set caption [dict getdef $data cells $id $key {}]
                    set width [expr {max($width, min(320, 18 + [font measure TkDefaultFont $caption]))}]
                }
                dict set state widths $id $width
            }
            my ApplySheetState $page $state
        }
        set col 0
        dict for {id name} [dict get $data columns] {
            incr col
            if {![info exists cells(0,$col)] || $cells(0,$col) ne $name} {set cells(0,$col) $name}
        }
        set row 0
        dict for {key label} $rows {
            incr row
            if {![info exists cells($row,0)] || $cells($row,0) ne $label} {set cells($row,0) $label}
            set col 0
            foreach id $ids {
                incr col
                set value [dict getdef $data cells $id $key {}]
                if {$value eq {}} {
                    set value -
                } elseif {(![string match row* $key]) &&\
                                  ([lindex $key end] in {complex dcomplex impedance admittance gamma\
                                                                 normalizedImpedance normalizedAdmittance dimpedance\
                                                                 dadmittance})} {
                    set value [my CursorComplex $value i]
                } elseif {(![string match row* $key]) && ([lindex $key end] in {x y fraction})} {
                    set value [join [lmap number $value {my CursorNumber $number}] {, }]
                } elseif {(![string match row* $key]) && ([lindex $key end] ni {index crossings visible locked all axis yaxis track tracks waveform}) &&\
                                  ([string is double -strict $value])} {
                    set value [my CursorNumber $value]
                }
                if {![info exists cells($row,$col)] || $cells($row,$col) ne $value} {
                    set cells($row,$col) $value
                }
            }
        }
    }
    method Copy {page} {
        # Dispatch the copy gesture through the host or handle it locally.
        #  page - Source page.
        set title [$Layout tabtitle $page]
        if {$Host ne {}} {
            return [{*}$Host table copy $title]
        }
        return [my perform copy $title]
    }
    method Popup {page x y X Y} {
        # Resolve the clicked column by ID and route edits to the cursor commands.
        #  page - Source page.
        #  x - Local horizontal coordinate.
        #  y - Local vertical coordinate.
        #  X - Screen X.
        #  Y - Screen Y.
        set table [dict get $Tables $page]
        set col [$table index @$x,$y col]
        lassign [$table bbox 0,$col] left top width height
        set id {}
        if {$col > 0 && $left ne {} && $x >= $left && $x < $left+$width} {
            set id [lindex [dict get $Columns $page] $col-1]
        }
        my ShowColumn $page $id $X $Y
        return -code break
    }
    method PostColumn {title id} {
        # Validate the requested measurement column and post its menu on the visible sheet.
        #  title - Plot title identifying the sheet.
        #  id - Column identifier, or empty for the general menu.
        my Sync
        set page [my Page $title]
        set table [dict get $Tables $page]
        if {![winfo viewable $table]} {
            return -code error {Reveal the measurement sheet first}
        }
        if {($id ne {}) && ($id ni [dict get $Columns $page])} {
            return -code error "Unknown measurement column '$id'"
        }
        my ShowColumn $page $id [winfo rootx $table] [winfo rooty $table]
    }
    method ShowColumn {page id X Y} {
        # Build and post the measurement menu at a screen position.
        #  page - Measurement page containing the table.
        #  id - Selected column identifier, or empty for sheet actions.
        #  X - Horizontal screen coordinate.
        #  Y - Vertical screen coordinate.
        set table [dict get $Tables $page]
        set title [$Layout tabtitle $page]
        set menu $table.popup
        destroy $menu
        menu $menu -tearoff false
        set copyKey [expr {[tk windowingsystem] eq {aqua} ? {Cmd+C} : {Ctrl+C}}]
        $menu add command -label {Copy table} -accelerator $copyKey -command [namespace code [list my Copy $page]]
        if {$Host ne {}} {
            set manager [[my Window $page] cursors]
            set actions [$manager groupActions]
            foreach action $actions {
                $menu add command -label "[string totitle $action] all cursors"\
                        -command [list {*}$Host $action $title -all]
            }
            $menu add command -label {Summon all cursors} -command [list {*}$Host summon $title -all]
            if {[llength $actions]} {
                $menu add command -label {Remove all cursors} -command [list {*}$Host remove $title -all]
            }
            my ScriptMenus $menu $title $manager
        }
        if {($Host ne {}) && ($id ne {})} {
            $menu add separator
            if {$id in [$manager ids]} {
                set state [$manager configure $id {}]
                [my Window $page] cursorTracksMenu $menu $state
                set op [expr {[dict get $state visible] ? {hide} : {show}}]
                $menu add command -label [string totitle $op] -command [list {*}$Host $op $title $id]
                set locked [dict get $state locked]
                $menu add command -label Summon -state [expr {$locked ? {disabled} : {normal}}]\
                        -command [list {*}$Host summon $title $id]
                $menu add command -label [expr {$locked ? {Unlock} : {Lock}}]\
                        -command [list {*}$Host configure $title $id -locked [expr {!$locked}]]
                if {([dict exists $state crossing]) && ([dict get $state waveform] ne {})} {
                    foreach direction {previous next} {
                        $menu add command -label "[string totitle $direction] crossing" \
                                -state [expr {$locked ? {disabled} : {normal}}] \
                                -command [list {*}$Host crossing $title $id $direction]
                    }
                }
                set partners [$manager partners $id]
                if {[llength $partners]} {
                    menu $menu.to -tearoff false
                    $menu add cascade -label {Pair with} -menu $menu.to
                    foreach other $partners {
                        set name [dict get [$manager configure $other {}] name]
                        ::spicetracesurfer::gui::StyledEntry $menu.to command [::spicetracesurfer::gui::MenuName $name]\
                                -command [list {*}$Host pair add $title $id $other]
                    }
                }
                $menu add command -label Properties... -command [list {*}$Host properties $title $id]
                $menu add command -label {Remove cursor} -command [list {*}$Host remove $title $id]
            } elseif {$id in [$manager pair list]} {
                $menu add command -label Properties... -command [list {*}$Host pairProperties $title $id]
                $menu add command -label {Reverse pair} -command [list {*}$Host pair reverse $title $id]
                $menu add command -label {Remove pair} -command [list {*}$Host pair remove $title $id]
            }
        }
        ::spicetracesurfer::gui::PresentTarget [list measurements -plot $title -column $id] $menu $X $Y
    }
    method ScriptMenus {menu title manager} {
        # Build script actions even on an empty sheet, before any cursor is created.
        #  menu - Column popup.
        #  title - Current plot title.
        #  manager - Plot-local cursor manager.
        set scripts [$manager scripts]
        foreach {kind label} {row {Measurement rows} callback {Movement callbacks}} {
            set child [menu $menu.$kind -tearoff false]
            $menu add cascade -label $label -menu $child
            set prefix [list {*}$Host $kind]
            $child add command -label {Add...} -command [list {*}$prefix edit $title]
            if {$scripts eq {}} {
                continue
            }
            if {$kind eq {row}} {
                $child add command -label Recalculate -command [list {*}$prefix refresh $title]
            }
            foreach key [$scripts ids $kind] {
                set spec [$scripts get $kind $key]
                set actions [menu $child.$key -tearoff false]
                set name [dict get $spec name]
                ::spicetracesurfer::gui::StyledEntry $child cascade [::spicetracesurfer::gui::MenuName $name]\
                        -menu $actions
                $actions add command -label {Edit...} -command [list {*}$prefix edit $title $key]
                set enabled [dict get $spec enabled]
                $actions add command -label [expr {$enabled ? {Disable} : {Enable}}]\
                        -command [list {*}$prefix configure $title $key -enabled [expr {!$enabled}]]
                $actions add command -label Remove -command [list {*}$prefix remove $title $key]
            }
        }
    }
    method Clipboard {data} {
        # Copy tab-separated full precision readings with a single line per row.
        #  data - Committed matrix.
        set headings [dict get $data columns]
        set clean [list \t { } \n { } \r { }]
        set lines [list [join [linsert [lmap name [dict values $headings] {string map $clean $name}] 0 Measurement] \t]]
        dict for {key label} [dict get $data rows] {
            set line [list [string map $clean $label]]
            foreach id [dict keys $headings] {
                lappend line [string map $clean [dict getdef $data cells $id $key {}]]
            }
            lappend lines [join $line \t]
        }
        set text [join $lines \n]
        clipboard clear -displayof $Path
        clipboard append -displayof $Path -- $text
        return $text
    }
    method workspace {} {
        # Read existing sheets without computing new measurements.
        set state [dict create current [my perform current] pages {}]
        foreach page [$Layout tabs] {
            set table [dict get $Tables $page]
            set sheet [my SheetState $page]
            foreach axis {x y} {dict set sheet $axis [lindex [$table ${axis}view] 0]}
            dict set state pages [$Layout tabtitle $page] $sheet
        }
        return $state
    }
    method restoreWorkspace {state} {
        # Reorder independently of plot pages. Ignore rows belonging to disabled calculations.
        #  state - Selected plot and ordered per-plot navigation.
        set titles [my perform tabs]
        set last {}
        dict for {title sheet} [dict get $state pages] {
            if {$title ni $titles} {continue}
            set page [my Page $title]
            if {$last ne {}} {$Layout movetab $page -after $last}
            set last $page
            # An untouched, hidden sheet has no cells. Keep its first render lazy.
            if {[dict size [dict get $sheet widths]] == 1 && ![llength [dict get $sheet selection]]
                    && ![dict get $sheet x] && ![dict get $sheet y]} {
                my ApplySheetState $page $sheet
                continue
            }
            my Render $page
            set table [dict get $Tables $page]
            my ApplySheetState $page $sheet
            foreach axis {x y} {$table ${axis}view moveto [dict get $sheet $axis]}
        }
        set title [dict get $state current]
        if {$title in $titles} {my perform select $title}
    }
    method perform {operation args} {
        # Query or control pages using the same operations as the cursor table command.
        #  operation - Public table action.
        #  args - Validated operation arguments.
        my Sync
        switch -- $operation {
            tabs {
                return [lmap page [$Layout tabs] {$Layout tabtitle $page}]
            }
            current {
                set page [$Layout selecttab]
                if {$page ne {}} {
                    return [$Layout tabtitle $page]
                }
                return
            }
            tabscroll {
                return [$Layout tabscroll {*}$args]
            }
        }
        lassign $args title key field
        set page [my Page $title]
        switch -- $operation {
            select {
                $Layout selecttab $page
                my Queue
                return $title
            }
            move {
                $Layout movetab $page -$key [my Page $field]
                return [my perform tabs]
            }
            values {
                return [my Sheet $page false [lindex $args 1]]
            }
            cell {
                set data [my Sheet $page false [lindex $args 3]]
                if {(![dict exists $data columns $key]) || (![dict exists $data rows $field])} {
                    error {Unknown measurement column or row}
                }
                return [dict getdef $data cells $key $field {}]
            }
            copy {
                return [my Clipboard [my Sheet $page]]
            }
            view {
                my Render $page
                set table [dict get $Tables $page]
                $table ${key}view {*}[lrange $args 2 end]
                return [$table ${key}view]
            }
            default {
                return -code error "Unknown measurement table operation '$operation'"
            }
        }
    }
    method subwidget {name} {
        # Resolve a child for integration and tests.
        #  name - layout or table for the selected sheet.
        my Sync
        switch -- $name {
            layout {
                return $Layout
            }
            tree -
            table {
                return [dict getdef $Tables [$Layout selecttab] {}]
            }
            default {
                return -code error "Unknown cursor table subwidget '$name'"
            }
        }
    }
}
