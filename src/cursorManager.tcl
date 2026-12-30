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
        set Runs {}
    }
    method Index {vector length} {
        # Split a sweep at direction changes and nonfinite coordinates.
        #  vector - Real X vector.
        #  length - Number of samples.
        if {([dict exists $Runs $vector]) && ([$vector readonly])} {
            return [dict get $Runs $vector]
        }
        set offset [$vector offset]
        set runs {}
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
    method sample {xv yv position mode {hint {}}} {
        # Search the nearest eligible sweep in acquisition order, without extrapolation.
        #  xv - Real X vector.
        #  yv - Real Y vector.
        #  position - Requested X coordinate.
        #  mode - linear or nearest.
        #  hint - Previous sample index, or empty for the first crossing.
        # Returns: Status, coordinates, zero-based index and fraction towards the next sample.
        set missing [dict create status unavailable x $position y {} index {} fraction {}]
        if {([namespace which -command $xv] eq {}) || ([namespace which -command $yv] eq {})} {
            return $missing
        }
        set n [$xv length]
        if {(!$n) || ($n != [$yv length]) || ([$xv type] ne {real}) || ([$yv type] ne {real})} {
            return $missing
        }
        set xo [$xv offset]
        set yo [$yv offset]
        set distance Inf
        foreach run [my Index $xv $n] {
            lassign $run first last direction
            set a [$xv index [expr {$xo + $first}]]
            set b [$xv index [expr {$xo + $last}]]
            if {($position < min($a,$b)) || ($position > max($a,$b))} {
                continue
            }
            set d [expr {$hint eq {} ? 0 : max(0,$first - $hint,$hint - $last)}]
            if {$d < $distance} {
                set distance $d
                set best $run
            }
            if {$d == 0} {
                break
            }
        }
        if {![info exists best]} {
            dict set missing status outside
            return $missing
        }
        lassign $best lo hi direction
        if {($hint ne {}) && ($hint >= $lo) && ($hint <= $hi) && ([$xv index [expr {$xo + $hint}]] == $position)} {
            set lo $hint
        } else {
            while {$lo < $hi} {
                set mid [expr {($lo + $hi) / 2}]
                set x [$xv index [expr {$xo + $mid}]]
                if {$direction < 0 ? $x > $position : $x < $position} {
                    set lo [expr {$mid + 1}]
                } else {
                    set hi $mid
                }
            }
        }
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
            return $missing
        }
        if {$fraction > 0} {
            set next [$yv index [expr {$yo + $lo + 1}]]
            if {!(($next > -Inf) && ($next < Inf))} {
                return $missing
            }
            set y [expr {(1.0 - $fraction) * $y + $fraction * $next}]
        }
        return [dict create status valid x $position y $y index $lo fraction $fraction]
    }
}

oo::class create ::spicetracesurfer::gui::CursorManager {
    classmethod _ruffClassHook {} {
        # Describe ownership and stable identities for Ruff.
        return {preamble {One Cartesian plot owns this collection of vertical cursors and ordered pairs.
            Cursor identities are independent of display names. Measurements use live axis mappings.}}
    }
    variable Window Graph Sampler Cursors Pairs Serial PairSerial Hints Scripts
    constructor {window} {
        # Initialise an empty set for a Cartesian PlotWindow.
        #  window - Owning plot widget.
        set Window $window
        set Graph [$Window subwidget graph]
        set Sampler [::spicetracesurfer::gui::CursorSampler new]
        set Cursors {}
        set Pairs {}
        set Hints {}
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
        set Hints {}
    }
    method Current {id} {
        # Resolve a cursor and follow any live remapping of its waveform.
        #  id - Cursor ID.
        if {![dict exists $Cursors $id]} {
            error "Unknown cursor '$id'"
        }
        set item [dict get $Cursors $id]
        set wave [dict get $item waveform]
        if {$wave ne {}} {
            dict set item axis [$Graph element cget $wave -mapx]
        }
        return $item
    }
    method uses {axis} {
        # Protect free and all-waveform X axes from automatic deletion.
        #  axis - Native axis ID.
        dict for {id item} $Cursors {
            if {([dict get $item waveform] eq {}) && ([dict get $item axis] eq $axis)} {
                return true
            }
        }
        return false
    }
    method removing {waves} {
        # Detach before an element name can be reused.
        #  waves - Element names about to be removed.
        dict for {id item} $Cursors {
            if {[dict get $item waveform] in $waves} {
                my detach $id
            }
        }
        my invalidate
    }
    method Options {item options} {
        # Validate a complete proposed edit before committing any fields.
        #  item - Existing or initial cursor.
        #  options - Parsed changes.
        #  sample - Exact acquisition index when stepping through duplicate X values.
        if {[dict exists $options x]} {
            set x [dict get $options x]
            if {!(($x > -Inf) && ($x < Inf))} {
                error {Expected a finite X coordinate}
            }
            if {[dict get $item locked]} {
                error {Unlock the cursor before moving it}
            }
            dict set item position [expr {double($x)}]
            dict unset options x
        }
        if {[dict exists $options axis]} {
            set axis [$Window resolveAxis [dict get $options axis]]
            if {![dict exists [$Window axisReferences {} x] $axis]} {
                error {Expected a shared X axis}
            }
            dict set options axis $axis
        }
        set item [dict merge $item $options]
        set wave [dict get $item waveform]
        if {$wave ne {}} {
            if {[dict get $item all]} {
                error {Choose one waveform or all waveforms}
            }
            if {$wave ni [$Graph element names]} {
                error "Unknown waveform '$wave'"
            }
            set axis [$Graph element cget $wave -mapx]
            if {([dict exists $options axis]) && ($axis ne [dict get $options axis])} {
                error {A waveform cursor must use the waveform's X axis}
            }
            dict set item axis $axis
        }
        set name [dict get $item name]
        if {[string trim $name] eq {}} {
            error {Cursor name cannot be blank}
        }
        dict for {other existing} $Cursors {
            if {($other ne [dict get $item id]) && ([dict get $existing name] eq $name)} {
                error "Duplicate cursor name '$name'"
            }
        }
        return $item
    }
    method add {options} {
        # Create a cursor and form the classic pair when the second cursor arrives.
        #  options - Parsed initial settings.
        set number [expr {$Serial + 1}]
        set id cursor$number
        set names [lmap existing [dict values $Cursors] {dict get $existing name}]
        set label $number
        while {"C$label" in $names} {
            incr label
        }
        set defaults [dict create id $id name C$label waveform {} all false axis x mode linear locked false visible true]
        set item [my Options $defaults $options]
        set Serial $number
        dict set Cursors $id $item
        $Window refreshCursors $id
        if {[dict size $Cursors] == 2} {
            my pair add {*}[dict keys $Cursors]
        }
        return $id
    }
    method ids {} {
        # Return cursor IDs in creation order.
        return [dict keys $Cursors]
    }
    method configure {id options {sample {}}} {
        # Apply settings atomically and return the current definition.
        #  id - Cursor ID.
        #  options - Parsed changes.
        #  sample - Exact acquisition index when stepping through duplicate X values.
        set current [my Current $id]
        if {![dict size $options]} {
            return $current
        }
        set item [my Options $current $options]
        if {([info exists Scripts]) && ([dict exists $options x]) && ([$Scripts watches $id])} {
            set previous [my values $id]
        }
        if {([dict exists $options waveform]) || ([dict exists $options axis]) || ([dict exists $options all])} {
            dict unset Hints $id
        }
        dict set Cursors $id $item
        $Window refreshCursors $id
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
        # Retain the measured X when releasing an attached waveform.
        #  id - Cursor ID.
        set item [my Current $id]
        dict set item position [dict get [my values $id] x]
        dict set item waveform {}
        dict set item all false
        dict set Cursors $id $item
        $Window refreshCursors $id
        dict unset Hints $id
        return $id
    }
    method remove {id} {
        # Delete only pairs touching the removed cursor.
        #  id - Cursor ID.
        set current [my Current $id]
        dict unset Cursors $id
        $Window refreshCursors $id
        $Window releaseCursorAxis [dict get $current axis]
        dict unset Hints $id
        dict for {key pair} $Pairs {
            if {$id in [list [dict get $pair from] [dict get $pair to]]} {
                dict unset Pairs $key
            }
        }
        if {[info exists Scripts]} {
            $Scripts prune
        }
        return
    }
    method Reading {item wave remember} {
        # Sample a single waveform at the requested position.
        #  item - Resolved cursor definition.
        #  wave - Element name.
        #  remember - Update the branch hint only for committed readings.
        set id [dict get $item id]
        set hint [dict getdef $Hints $id $wave {}]
        set data [$Sampler sample {*}[$Window waveformVectors $wave] [dict get $item position] [dict get $item mode] $hint]
        if {($remember) && ([dict get $data status] eq {valid})} {
            dict set Hints $id $wave [dict get $data index]
        }
        dict set data waveform $wave
        dict set data track [$Graph element cget $wave -track]
        dict set data yaxis [$Graph element cget $wave -mapy]
        return $data
    }
    method values {{id {}}} {
        # Read one cursor or an ordered dictionary of all cursor measurements.
        #  id - Optional cursor ID.
        if {$id eq {}} {
            set result {}
            foreach key [my ids] {
                dict set result $key [my values $key]
            }
            return $result
        }
        return [my Measure [my Current $id] true]
    }
    method preview {id x} {
        # Sample a proposed drag without changing stored coordinates or branch hints.
        #  id - Cursor being dragged.
        #  x - Proposed X coordinate.
        set item [my Current $id]
        if {[dict get $item locked]} {
            error {Unlock the cursor before moving it}
        }
        dict set item position $x
        return [my Measure $item false]
    }
    method summon {id} {
        # Reveal a cursor at the centre of its current X viewport without changing the view.
        #  id - Cursor ID.
        set axis [dict get [my Current $id] axis]
        lassign [$Graph axis limits $axis] low high
        if {[$Graph axis cget $axis -logscale]} {
            set x [expr {exp((log($low) + log($high)) / 2.0)}]
        } else {
            set x [expr {$low / 2.0 + $high / 2.0}]
        }
        set snapped [dict get [my preview $id $x] x]
        if {($snapped < $low) || ($snapped > $high)} {
            error {No visible sample. Switch to linear mode or adjust the view}
        }
        my configure $id [dict create x $x visible true]
        return [my values $id]
    }
    method Measure {item remember} {
        # Resolve a stored or provisional cursor against live waveforms.
        #  item - Cursor definition.
        #  remember - Preserve the chosen branch for subsequent movement.
        set wave [dict get $item waveform]
        if {$wave ne {}} {
            return [dict merge $item [my Reading $item $wave $remember]]
        }
        dict set item x [dict get $item position]
        dict set item y {}
        dict set item status free
        if {[dict get $item all]} {
            dict set item status all
            dict set item readings {}
            foreach line [$Graph element names] {
                if {[$Graph element cget $line -mapx] eq [dict get $item axis]} {
                    dict set item readings $line [my Reading $item $line $remember]
                }
            }
        }
        return $item
    }
    method step {id count} {
        # Move by recorded samples, preserving duplicate X positions and branch identity.
        #  id - Single-waveform cursor.
        #  count - Signed number of samples.
        set item [my values $id]
        if {[dict get $item status] ne {valid}} {
            error {Stepping requires a valid single-waveform reading}
        }
        if {$count == 0} {
            return $item
        }
        set xv [lindex [$Window waveformVectors [dict get $item waveform]] 0]
        set i [expr {[dict get $item index] + $count}]
        if {($count < 0) && ([dict get $item fraction] > 0)} {
            incr i
        }
        if {($i < 0) || ($i >= [$xv length])} {
            error {Step outside the waveform}
        }
        my configure $id [dict create x [$xv index [expr {[$xv offset] + $i}]]] $i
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
    method Differences {a b compatible} {
        # Calculate directed differences, leaving undefined results empty.
        #  a - First reading.
        #  b - Second reading.
        #  compatible - Whether the X axes are comparable.
        set data [dict create dx {} dy {} absdx {} absdy {} reciprocal {} slope {} xratio {} yratio {} gain {}]
        if {$compatible} {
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
        if {([dict get $a status] eq {valid}) && ([dict get $b status] eq {valid}) &&\
                ([my Compatible [dict get $a yaxis] [dict get $b yaxis]])} {
            set dy [expr {[dict get $b y] - [dict get $a y]}]
            dict set data dy $dy
            dict set data absdy [expr {abs($dy)}]
            if {($compatible) && ($dx != 0)} {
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
    method snapshot {{preview {}}} {
        # Sample each cursor once and compute every directed pair from the same readings.
        #  preview - Optional transient reading for the cursor being dragged.
        set measurements {}
        foreach id [my ids] {
            if {$id eq [dict getdef $preview id {}]} {
                dict set measurements $id $preview
            } else {
                dict set measurements $id [my values $id]
            }
        }
        set pairs {}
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
        set compatible [my Compatible [dict get $a axis] [dict get $b axis]]
        set result [dict merge $pair [my Differences $a $b $compatible]]
        if {([dict get $a all]) || ([dict get $b all])} {
            dict set result readings {}
            set first [dict getdef $a readings [dict create [dict get $a waveform] $a]]
            set last [dict getdef $b readings [dict create [dict get $b waveform] $b]]
            dict for {wave value} $first {
                if {[dict exists $last $wave]} {
                    dict set result readings $wave [my Differences $value [dict get $last $wave] $compatible]
                }
            }
        }
        return $result
    }
    method pair {operation args} {
        # Manage ordered pairs without changing either endpoint.
        #  operation - add, list, info, values, value, rename, reverse or remove.
        #  args - Validated arguments for this operation.
        lassign $args key value
        switch -- $operation {
            list {
                return [dict keys $Pairs]
            }
            add {
                my Current $key
                my Current $value
                if {$key eq $value} {
                    error {A pair requires two different cursors}
                }
                dict for {id record} $Pairs {
                    if {([dict get $record from] eq $key) && ([dict get $record to] eq $value)} {
                        return $id
                    }
                }
                set id pair[incr PairSerial]
                dict set Pairs $id [dict create id $id name P$PairSerial from $key to $value]
                $Window measurementsChanged
                return $id
            }
        }
        if {![dict exists $Pairs $key]} {
            error "Unknown cursor pair '$key'"
        }
        set pair [dict get $Pairs $key]
        switch -- $operation {
            info {
                return $pair
            }
            values {
                return [my Compare $pair]
            }
            value {
                return [dict get [my Compare $pair] $value]
            }
            rename {
                if {[string trim $value] eq {}} {
                    error {Pair name cannot be blank}
                }
                dict set Pairs $key name $value
            }
            reverse {
                set a [dict get $pair from]
                set b [dict get $pair to]
                dict for {id existing} $Pairs {
                    if {([dict get $existing from] eq $b) && ([dict get $existing to] eq $a)} {
                        error "Reverse pair already exists as '$id'"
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
                $Window measurementsChanged
                return
            }
            default {
                error "Unknown pair operation '$operation'"
            }
        }
        $Window measurementsChanged
        return $key
    }
}
