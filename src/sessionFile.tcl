# A file handle is independent of the models opened through it.
oo::class create ::spicetracesurfer::SessionFile {
    classmethod _ruffClassHook {} {
        # Describe the archive interface for Ruff.
        return {
            preamble {
                Read and write linked and self-contained session archives without Tk. An instance remembers a
                normalized filename. It opens files only for the duration of an operation. A save borrows
                an evaluator or a GUI Session. Each load returns a separately owned SessionModel.
            }
        }
    }
    variable Path ChunkBytes ManifestLimit CsvOptions
    constructor {path} {
        # Bind the archive to a filename without reading or creating it.
        # path - Session filename, resolved against the current directory once.
        set Path [file normalize $path]
        set ChunkBytes 8388608
        set ManifestLimit 67108864
        set CsvOptions {csvbatchsize csvdelimiter csvencoding csvheader csvnametemplate}
    }
    method path {} {
        # Return the absolute archive filename.
        return $Path
    }
    method save {subject args} {
        # Save a model or GUI session, replacing the archive only after verification.
        # subject - Borrowed Evaluator or GUI Session.
        # -storage - linked or snapshot. Defaults to the restored mode, initially linked.
        # -history - Override the GUI sessionIncludeHistory preference for this save.
        # Synopsis: subject ?-storage linked|snapshot? ?-history boolean?
        # Returns: Absolute path to the saved archive.
        set options [argparse -inline {
            {-storage= -enum {linked snapshot}}
            {-history= -type boolean}
        }]
        if {[file isdirectory $Path]} {error "Expected a session filename"}
        set dir [file tempdir [file join [file dirname $Path] sts]]
        try {
            file mkdir [file join $dir vectors]
            if {[info object isa typeof $subject ::spicetracesurfer::gui::Session]} {
                set evaluator [namespace inscope [info object namespace $subject] {my SessionEvaluator}]
                set session $subject
            } else {
                set evaluator $subject
                set session {}
            }
            if {![info object isa typeof $evaluator ::spicetracesurfer::Evaluator]} {error "Expected an Evaluator"}
            set storage [dict getdef $options storage [namespace inscope [info object namespace $evaluator] {my SessionStorage}]]
            set manifest [my Snapshot $dir $evaluator $storage $session [dict getdef $options history {}]]
            set bytes [encoding convertto utf-8 $manifest]
            if {[string length $bytes] > $ManifestLimit} {error "Session manifest too large"}
            set ch [open [file join $dir manifest.tcldict] wb]
            try {
                puts -nonewline $ch $bytes
            } finally {
                close $ch
            }
            set archive [file join $dir output.sts]
            set files [list [file join $dir manifest.tcldict] manifest.tcldict]
            foreach group {vectors sources} {
                foreach member [glob -nocomplain -directory [file join $dir $group] *.bin] {
                    lappend files $member $group/[file tail $member]
                }
            }
            # zipfs writes classic ZIP. Leave room for member headers and the central directory.
            set budget 0
            foreach {member key} $files {incr budget [expr {[file size $member] + 256}]}
            if {$budget >= 0xffffffff || [llength $files] >= 2 * 65535} {
                error "Session exceeds classic ZIP limits"
            }
            zipfs lmkzip $archive $files
            if {[my ReadManifest $archive] ne $manifest} {error "Failed to verify session manifest"}
            file rename -force $archive $Path
            return $Path
        } finally {
            file delete -force $dir
        }
    }
    method inspect {} {
        # Return the manifest dictionary without opening any linked sources.
        return [my ReadManifest $Path]
    }
    method load {args} {
        # Open an independent model. Destroy the returned SessionModel when finished.
        # -relink - Dictionary of replacement filenames keyed by saved source ID.
        # -changed - Reject changed files (error) or mark dependent results stale (stale).
        # -approved - Per-source signatures from review, for interactive recovery.
        # Synopsis: ?-relink paths? ?-changed error|stale? ?-approved signatures?
        set options [argparse -inline {
            {-relink= -default {}}
            {-changed= -enum {error stale} -default error}
            {-approved= -type dict -default {}}
        }]
        set root [zipfs mount $Path /sts-[pid]-[info object creationid [self]]]
        try {
            set data [my Manifest $root]
            dict for {sid replacement} [dict get $options relink] {
                if {[dict get $data sources $sid type] ne {file}} {error "Expected a linked file ID"}
            }
            set policy [dict get $options changed]
            if {[dict size [dict get $options approved]]} {
                if {$policy ne {error}} {error "Cannot combine -approved and -changed stale"}
                set policy [dict create approved [dict get $options approved]]
            }
            return [my Restore $root [file dirname $Path] $data [dict get $options relink] $policy]
        } finally {
            zipfs unmount $root
        }
    }
    method Snapshot {dir evaluator storage session history} {
        # Assign all identities before resolving links, which may contain cycles.
        # history - Include optional private GUI history.
        # dir - Temporary directory for archive members.
        # evaluator - Borrowed evaluator to snapshot.
        # storage - Whether to link or embed the file sources.
        # session - Optional GUI owner sharing this trace identity map.
        if {$storage eq {snapshot}} {file mkdir [file join $dir sources]}
        namespace inscope [info object namespace $evaluator] {my CheckIdle save}
        set sources {}
        set ids {}
        set entries {}
        set aliases {}
        set traces {}
        set plots {}
        # Assign every identity before traversing edges. Axes may form cycles.
        dict for {alias source} [$evaluator getSources] {
            if {![dict exists $sources $source]} {
                set sid s[dict size $sources]
                dict set sources $source $sid
                dict set entries $sid [my SourceRecord $source $storage $dir $sid]
                set owners [dict create {} $source]
                dict for {key plot} [$source getRawPlots] {
                    dict set owners $key $plot
                    dict set plots $sid $key [list [$plot configure -index] [$plot configure -plotname]]
                }
                dict for {key owner} $owners {
                    dict for {name trace} [$owner getTraces] {
                        set id t[dict size $ids]
                        dict set ids $trace $id
                        set t [dict create source $sid plot $key name $name]
                        foreach field {type numtype representation} {
                            dict set t $field [$trace configure -$field]
                        }
                        dict set traces $id $t
                    }
                }
            }
            dict set aliases $alias [dict get $sources $source]
        }
        dict for {trace id} $ids {
            set t [dict get $traces $id]
            # File defaults are inherited from their owner unless explicitly assigned.
            set links [namespace inscope [info object namespace $trace] {my SessionAxes}]
            if {[dict exists $links axis]} {
                dict set t axis [my Reference $ids [dict get $links axis]]
            }
            if {[dict exists $links override]} {
                lassign [dict get $links override] override operation units
                dict set t override [list [my Reference $ids $override] $operation $units]
            }
            if {[dict get $entries [dict get $t source] type] eq {calculation}} {
                dict set t samples [my Calculation $dir $id $trace $sources $ids]
            }
            dict set traces $id $t
        }
        set manifest [dict create format SpiceTraceSurfer version 1 storage $storage byteorder $::tcl_platform(byteOrder)\
                sources $entries aliases $aliases resultalias [$evaluator configure -resultalias]\
                defaultaxis [$evaluator configure -defaultaxis] plots $plots traces $traces]
        if {$session ne {}} {
            dict set manifest layout [namespace inscope [info object namespace $session] [list my SessionSnapshot $ids $history]]
        }
        return $manifest
    }
    method SourceRecord {source storage dir sid} {
        # Capture acquisition settings and check that the original file has not changed.
        # source - Owning data source.
        # storage - Linked or snapshot storage policy.
        # dir - Temporary staging directory.
        # sid - Generated source ID.
        $source checkIdle
        set type [$source configure -type]
        set record [dict create name [$source configure -name] type $type]
        if {$type eq {calculation}} {return $record}
        if {$type ne {file} || [$source configure -filetype] ni {raw csv}} {
            error "Only RAW, CSV and calculation sources can be saved"
        }
        set ns [info object namespace $source]
        set path [namespace inscope $ns {my SessionPath}]
        set origin [$source snapshotOrigin]
        if {$path eq $Path || [dict getdef $origin path {}] eq $Path} {
            error "Cannot replace a linked source with a session"
        }
        dict set record size [file size $path]
        if {$storage eq {snapshot}} {
            dict set record path [dict getdef $origin path $path]
            dict set record mtime [dict getdef $origin mtime [file mtime $path]]
            dict set record crc [my WriteSource $dir $sid $path [dict get $record size]]
        } else {
            if {$origin ne {}} {error "Cannot link an embedded source. Reopen with -relink first."}
            dict set record path $path
            dict set record relative [my Relative [file dirname $Path] $path]
            dict set record mtime [file mtime $path]
            dict set record crc [my Checksum $path]
        }
        namespace inscope $ns {my SessionPath}
        set format [$source configure -filetype]
        dict set record filetype $format
        foreach key [expr {$format eq {csv} ? $CsvOptions : {dialect}}] {
            dict set record $key [$source configure -$key]
        }
        return $record
    }
    method WriteSource {dir sid path size} {
        # Copy exact file bytes in bounded members without materializing RAW vectors.
        # dir - Temporary staging directory.
        # sid - Generated source ID.
        # path - Verified acquisition path.
        # size - Number of bytes expected.
        if {$size >= 0xffffffff} {error "Session exceeds classic ZIP limits"}
        set input [open $path rb]
        try {
            set crc 0
            for {set part 0} {$size > 0} {incr part} {
                set n [expr {min($ChunkBytes, $size)}]
                set bytes [read $input $n]
                if {[string length $bytes] != $n} {error "Short read for source $sid"}
                set crc [zlib crc32 $bytes $crc]
                set output [open [file join $dir sources $sid-$part.bin] wb]
                try {puts -nonewline $output $bytes} finally {close $output}
                incr size -$n
            }
            if {[read $input 1] ne {}} {error "Source $sid grew while saving"}
            return $crc
        } finally {
            close $input
        }
    }
    method ReadSource {root sid record path} {
        # Verify the complete embedded input before handing it to a file reader.
        # root - Mounted archive root.
        # sid - Validated source ID.
        # record - Source metadata.
        # path - Private filename generated locally.
        set output [open $path wb]
        try {
            set size [dict get $record size]
            set crc 0
            for {set part 0} {$size > 0} {incr part} {
                set member [file join $root sources $sid-$part.bin]
                set n [expr {min($ChunkBytes, $size)}]
                if {![file isfile $member] || [file size $member] != $n} {my Invalid "source size for $sid"}
                set input [open $member rb]
                try {set bytes [read $input $n]} finally {close $input}
                if {[string length $bytes] != $n} {my Invalid "short source member for $sid"}
                set crc [zlib crc32 $bytes $crc]
                puts -nonewline $output $bytes
                incr size -$n
            }
            if {$crc ne [dict get $record crc]} {my Invalid "source checksum for $sid"}
        } finally {
            close $output
        }
    }
    method Relative {directory path} {
        # Build a relocatable link, returning empty for different filesystem roots.
        # directory - Directory containing the archive.
        # path - Filename to read.
        set base [file split $directory]
        set parts [file split $path]
        set common 0
        foreach a $base b $parts {
            if {$a ne $b} {break}
            incr common
        }
        if {!$common} {return {}}
        return [file join {*}[lrepeat [expr {[llength $base] - $common}] ..] {*}[lrange $parts $common end]]
    }
    method Calculation {dir id trace sources ids} {
        # Capture sample storage, dependencies and inert provenance for a result.
        # dir - Temporary directory for archive members.
        # id - Archive trace ID.
        # trace - Trace object.
        # sources - Source object to archive ID map.
        # ids - Trace object to archive ID map.
        set v [$trace getLoadedVector]
        if {$v eq {}} {error "Calculation '$id' has no samples"}
        set record [my WriteSamples $dir $id $v]
        set stale [$trace configure -stale]
        set files {}
        dict for {file version} [$trace fileVersions] {
            if {[dict exists $sources $file]} {
                lappend files [dict get $sources $file]
            } elseif {!$stale} {
                error "Calculation '$id' depends on a detached file"
            }
        }
        set recipe [$trace provenance]
        dict set recipe inputs [lmap input [dict get $recipe inputs] {my Reference $ids $input}]
        set projection [$trace configure -projection]
        if {$projection ne {}} {
            dict unset projection id
            dict set projection trace [my Reference $ids [$trace projectionInput]]
        }
        return [dict merge $record [dict create stale $stale files $files recipe $recipe projection $projection]]
    }
    method Reference {ids object} {
        # Convert a live object link to a local trace ID, preserving empty links.
        # ids - Trace object to archive ID map.
        # object - Trace object or empty.
        if {$object eq {}} {return {}}
        if {![dict exists $ids $object]} {error "Trace link points outside the attached model: $object"}
        return [dict get $ids $object]
    }
    method WriteSamples {dir id vector} {
        # Stream binary64 samples into bounded members and return their metadata.
        # dir - Temporary directory for archive members.
        # id - Archive trace ID.
        # vector - Borrowed RBC vector.
        set step [expr {$ChunkBytes / ([$vector type] eq {real} ? 8 : 16)}]
        set length [$vector length]
        set checks {}
        for {set i 0} {$i < $length} {incr i $step} {
            set path [file join $dir vectors $id-[llength $checks].bin]
            set ch [open $path wb]
            try {
                set n [expr {min($step, $length - $i)}]
                if {[$vector binwrite $ch $n -at [expr {$i + [$vector offset]}] -format r8] != $n} {
                    error "Short vector write for $id"
                }
            } finally {
                close $ch
            }
            lappend checks [my Checksum $path]
        }
        return [dict create length $length checks $checks offset [$vector offset] readonly [$vector readonly]]
    }
    method ReadManifest {path} {
        # Temporarily mount an archive to inspect its manifest.
        # path - Filename to read.
        set root [zipfs mount [file normalize $path] /sts-[pid]-[info object creationid [self]]]
        try {
            return [my Manifest $root]
        } finally {
            zipfs unmount $root
        }
    }
    method Manifest {root} {
        # Read and validate the versioned UTF-8 dictionary without evaluating Tcl.
        # root - Mounted archive root.
        set path [file join $root manifest.tcldict]
        if {![file isfile $path] || [file size $path] > $ManifestLimit} {my Invalid "missing or oversized manifest"}
        set ch [open $path rb]
        try {
            set data [encoding convertfrom -profile strict utf-8 [read $ch]]
        } finally {
            close $ch
        }
        foreach {key value} {format SpiceTraceSurfer version 1} {
            if {[dict getdef $data $key {}] ne $value} {my Invalid "unsupported $key"}
        }
        if {[dict getdef $data storage {}] ni {linked snapshot}} {my Invalid "unsupported storage"}
        if {[dict get $data byteorder] ni {littleEndian bigEndian}} {my Invalid "byte order"}
        foreach {field prefix} {sources s traces t} {
            dict for {id record} [dict get $data $field] {
                if {[string index $id 0] ne $prefix || ![regexp {^[st][0-9]+$} $id]} {my Invalid "bad $field ID"}
                dict size $record
            }
        }
        set attached {}
        dict for {alias sid} [dict get $data aliases] {
            if {$alias eq {} || ![dict exists $data sources $sid]} {my Invalid "source alias"}
            dict set attached $sid 1
        }
        if {[dict size $attached] != [dict size [dict get $data sources]]} {my Invalid "unattached source"}
        set total 0
        if {[dict get $data storage] eq {snapshot}} {
            dict for {sid record} [dict get $data sources] {
                if {[dict get $record type] ne {file}} {continue}
                set size [dict get $record size]
                if {![string is wideinteger -strict $size] || $size < 0 || [incr total $size] >= 0xffffffff} {
                    my Invalid "source size for $sid"
                }
            }
        }
        dict for {id t} [dict get $data traces] {
            set source [dict get $data sources [dict get $t source]]
            if {[dict get $source type] eq {calculation}} {
                set n [dict get $t samples length]
                if {![string is wideinteger -strict $n] || $n < 0} {my Invalid "sample count for $id"}
                incr total [expr {$n * ([dict get $t numtype] eq {complex} ? 16 : 8)}]
                if {$total >= 0xffffffff} {my Invalid "sample data exceeds classic ZIP budget"}
            }
        }
        set result [dict get $data aliases [dict get $data resultalias]]
        if {[dict get $data sources $result type] ne {calculation}} {my Invalid "result source"}
        return $data
    }
    method review {{relink {}} {only {}}} {
        # Inspect external inputs without creating readers, vectors or a GUI.
        # relink - Candidate paths by archive source ID.
        # only - Optional list of source IDs to recheck.
        # Returns: Rows keyed by source ID. Changed files carry a signature for explicit approval.
        set data [my inspect]
        set rows {}
        dict for {sid record} [dict get $data sources] {
            if {[dict get $record type] ne {file} || ($only ne {} && $sid ni $only)} {continue}
            if {[dict get $data storage] eq {snapshot} && ![dict exists $relink $sid]} {continue}
            lassign [my Candidate [file dirname $Path] $sid $record $relink true] path status signature
            dict set rows $sid [dict create name [dict get $record name] original [dict get $record path] \
                    path $path status $status signature $signature]
        }
        return $rows
    }
    method Candidate {dir sid record relink sign} {
        # Prefer any exact match over a changed candidate.
        # dir - Directory containing the archive.
        # sid - Archive source ID.
        # record - Source metadata.
        # relink - Explicit replacement paths.
        # sign - Include a path, size and CRC signature for a changed candidate.
        set candidates {}
        if {[dict exists $relink $sid]} {
            lappend candidates [dict get $relink $sid]
        } else {
            set relative [dict get $record relative]
            if {$relative ne {} && [file pathtype $relative] eq {relative}} {
                lappend candidates [file join $dir $relative]
            }
            lappend candidates [dict get $record path]
        }
        set changed {}
        set checked {}
        foreach path $candidates {
            set path [file normalize $path]
            if {$path in $checked} {continue}
            lappend checked $path
            if {![file isfile $path] || ![file readable $path]} {continue}
            set size [file size $path]
            set crc {}
            if {$size == [dict get $record size]} {
                set crc [my Checksum $path]
                if {$crc == [dict get $record crc]} {return [list $path matched]}
            }
            if {$changed eq {}} {set changed [list $path $size $crc]}
        }
        if {$changed eq {}} {return [list [lindex $checked 0] missing]}
        lassign $changed path size crc
        if {!$sign} {return [list $path changed]}
        if {$crc eq {}} {set crc [my Checksum $path]}
        return [list $path changed [list $path $size $crc]]
    }
    method Resolve {dir sid record relink policy} {
        # Recheck each link during restore, including previously approved replacements.
        # dir - Archive directory.
        # sid - Archive source ID.
        # record - Saved file metadata.
        # relink - Explicit paths by ID.
        # policy - Strict, stale or individually approved changes.
        set sign [expr {$policy ni {error stale} && [dict exists $policy approved $sid]}]
        lassign [my Candidate $dir $sid $record $relink $sign] path status signature
        if {$status eq {matched}} {return [list $path 0]}
        if {$status eq {missing}} {
            return -code error -errorcode [list SPICETRACESURFER SESSION MISSING $sid] "Missing source $sid: [dict get $record path]"
        }
        if {$policy eq {stale} || ($sign && [dict get $policy approved $sid] eq $signature)} {
            return [list $path 1]
        }
        return -code error -errorcode [list SPICETRACESURFER SESSION CHANGED $sid] "Changed source $sid: $path"
    }
    method Restore {root dir data relink policy} {
        # Build an independent model, rolling back all staged resources on failure.
        # root - Mounted archive root.
        # dir - Directory containing the archive.
        # data - Validated manifest dictionary.
        # relink - Replacement paths keyed by source ID.
        # policy - Changed file policy.
        set sources {}
        set changed {}
        set traces {}
        set evaluator {}
        set working {}
        set storage [dict get $data storage]
        try {
            dict for {sid record} [dict get $data sources] {
                set type [dict get $record type]
                set options {}
                if {$type eq {file}} {
                    set format [dict get $record filetype]
                    if {$format ni {raw csv}} {my Invalid "file type"}
                    if {$storage eq {snapshot} && ![dict exists $relink $sid]} {
                        # Original names are metadata only. Never extract to a path from the archive.
                        set working [file tempdir]
                        set path [file join $working source.$format]
                        my ReadSource $root $sid $record $path
                        set modified 0
                    } else {
                        lassign [my Resolve $dir $sid $record $relink $policy] path modified
                    }
                    lappend options -filepath $path -filetype $format
                    foreach key [expr {$format eq {csv} ? $CsvOptions : {dialect}}] {
                        lappend options -$key [dict get $record $key]
                    }
                } elseif {$type ne {calculation}} {
                    my Invalid "source type"
                }
                set source [::spicetracesurfer::DataSource new [dict get $record name] $type {*}$options]
                dict set sources $sid $source
                if {$working ne {}} {
                    set origin [dict create path [dict get $record path] mtime [dict get $record mtime]]
                    namespace inscope [info object namespace $source] [list my AdoptSnapshot $working $origin]
                    set working {}
                }
                if {$type eq {file} && $modified} {lappend changed $sid}
                dict for {key meta} [dict getdef $data plots $sid {}] {
                    set plot [$source getRawPlot $key]
                    if {$meta ne [list [$plot configure -index] [$plot configure -plotname]]} {
                        my Invalid "RAW analysis changed for $sid $key"
                    }
                }
            }
            set seen {}
            dict for {id t} [dict get $data traces] {
                set source [dict get $sources [dict get $t source]]
                set plot [dict get $t plot]
                if {[$source configure -type] eq {calculation}} {
                    if {$plot ne {}} {my Invalid "calculation has RAW plot"}
                    set trace [my NewResult $root $id $t $source [dict get $data byteorder]]
                } else {
                    set owner $source
                    if {$plot ne {}} {set owner [$source getRawPlot $plot]}
                    set trace [$owner getTrace [dict get $t name]]
                    if {[dict exists $t samples] || [dict exists $seen $trace]} {my Invalid "duplicate or embedded file trace"}
                    foreach field {numtype type representation} {
                        if {[$trace configure -$field] ne [dict get $t $field]} {my Invalid "changed $field for $id"}
                    }
                }
                dict set seen $trace 1
                dict set traces $id $trace
            }
            set changedObjects [lmap sid $changed {dict get $sources $sid}]
            dict for {id t} [dict get $data traces] {
                my RestoreLinks $t [dict get $traces $id] $traces $sources $changedObjects
            }
            dict for {id t} [dict get $data traces] {
                if {[dict exists $t override]} {
                    lassign [dict get $t override] axis operation units
                    set ns [info object namespace [dict get $traces $id]]
                    namespace inscope $ns [list my RestoreOverride [dict get $traces $axis] $operation $units]
                }
            }
            set alias [dict get $data resultalias]
            set result [dict get $sources [dict get $data aliases $alias]]
            set evaluator [::spicetracesurfer::Evaluator new -resultsource $result -resultalias $alias]
            dict for {name sid} [dict get $data aliases] {
                if {$name ne $alias} {$evaluator attach [dict get $sources $sid] -name $name}
            }
            namespace inscope [info object namespace $evaluator] [list my RestoreDefaultAxis [dict get $data defaultaxis]]
            namespace inscope [info object namespace $evaluator] [list my SessionStorage $storage]
            return [::spicetracesurfer::SessionModel new $evaluator $sources $traces $changed [dict getdef $data layout {}]]
        } on error {message options} {
            if {$evaluator ne {}} {$evaluator destroy}
            dict for {sid source} $sources {$source destroy}
            return -options $options $message
        } finally {
            if {$working ne {}} {file delete -force $working}
        }
    }
    method NewResult {root id t source order} {
        # Register a calculation and transfer ownership of its restored vector.
        # root - Mounted archive root.
        # id - Archive trace ID.
        # t - Saved trace record.
        # source - Owning data source.
        # order - Stored byte order.
        set v [my ReadSamples $root $id $t $order $source]
        try {
            set trace [::spicetracesurfer::Trace new -vector $v -representation [dict get $t representation]\
                            -- [dict get $t name] [dict get $t type] $source]
            $source addTrace $trace
            return $trace
        } on error {message options} {
            if {[info exists trace]} {
                $trace destroy
            } elseif {$v in [::rbc::vector names]} {
                ::rbc::vector destroy $v
            }
            return -options $options $message
        }
    }
    method ReadSamples {root id t order source} {
        # Check chunk sizes and checksums while filling a newly allocated vector.
        # root - Mounted archive root.
        # id - Archive trace ID.
        # t - Saved trace record.
        # order - Stored byte order.
        # source - Calculation source whose namespace must outlive the archive handle.
        set samples [dict get $t samples]
        set type [dict get $t numtype]
        set length [dict get $samples length]
        set checks [dict get $samples checks]
        set width [expr {$type eq {complex} ? 16 : 8}]
        if {$type ni {real complex} || ![string is entier -strict $length] || $length < 0 ||
                ($length * $width + $ChunkBytes - 1) / $ChunkBytes != [llength $checks]} {
            my Invalid "sample dimensions for $id"
        }
        set swap {}
        if {$order ne $::tcl_platform(byteOrder)} {set swap -swap}
        set v [namespace inscope [info object namespace $source] [list ::rbc::vector create #auto -type $type -variable {}]]
        try {
            set part 0
            foreach crc $checks {
                set path [file join $root vectors $id-$part.bin]
                set bytes [expr {min($ChunkBytes, ($length - [$v length]) * $width)}]
                if {![file isfile $path] || [file size $path] != $bytes} {my Invalid "sample size for $id"}
                set ch [open $path rb]
                try {
                    if {[zlib crc32 [read $ch]] != $crc} {my Invalid "sample checksum for $id"}
                    seek $ch 0
                    if {[$v binread $ch -format r8 {*}$swap] != $bytes / $width} {my Invalid "short read for $id"}
                } finally {
                    close $ch
                }
                incr part
            }
            $v offset [dict get $samples offset]
            $v readonly [dict get $samples readonly]
            return $v
        } on error {message options} {
            ::rbc::vector destroy $v
            return -options $options $message
        }
    }
    method RestoreLinks {t trace traces sources changed} {
        # Reconnect axes, versions and projection metadata after all traces exist.
        # t - Saved trace record.
        # trace - Trace object.
        # traces - Trace objects indexed by archive ID.
        # sources - Source objects indexed by archive ID.
        # changed - Sources accepted with modified contents.
        if {[dict exists $t axis]} {
            $trace configure -axis [my Lookup $traces [dict get $t axis]]
        }
        if {![dict exists $t samples]} {return}
        set record [dict get $t samples]
        set stale [dict get $record stale]
        if {![string is boolean -strict $stale]} {my Invalid "stale flag"}
        set versions {}
        foreach sid [dict get $record files] {
            set file [dict get $sources $sid]
            if {[$file configure -type] ne {file}} {my Invalid "non-file dependency"}
            dict set versions $file [$file fileVersion]
            if {$file in $changed} {set stale 1}
        }
        # Even an opaque publish may rely on a file-backed coordinate.
        foreach axis [list [$trace defaultAxis] [my Lookup $traces [lindex [dict getdef $t override {}] 0]]] {
            if {$axis ne {} && [$axis configure -source] in $changed} {set stale 1}
        }
        set recipe [dict get $record recipe]
        set inputs [lmap id [dict get $recipe inputs] {my Lookup $traces $id}]
        dict unset recipe inputs
        set projection [dict get $record projection]
        switch -- [dict get $recipe kind] {
            derive {
                dict get $recipe expression
                if {[dict get $recipe numtype] ni {real complex auto}} {my Invalid "derive numeric type"}
            }
            snapshot {}
            projection {
                set input [my Lookup $traces [dict get $projection trace]]
                set operation [dict get $projection operation]
                if {$operation ni {real imag mag ph} || $inputs ne [list $input] ||
                        $operation ne [dict get $t representation] || $operation ne [dict get $recipe operation] ||
                        ($operation eq {ph} && [dict get $projection phaseunits] ni {degrees radians}) ||
                        ![string is boolean -strict [dict get $projection autoname]]} {
                    my Invalid "projection input or operation"
                }
                dict get $projection path
                dict set projection trace $input
                set identity -1
                if {$input ne {}} {set identity [info object creationid $input]}
                dict set projection id $identity
            }
            default {my Invalid "recipe kind"}
        }
        if {([dict get $recipe kind] eq {projection}) != ($projection ne {})} {my Invalid "projection metadata"}
        namespace inscope [info object namespace $trace] [list my SetCalculation $recipe $inputs $versions $stale $projection]
    }
    method Lookup {traces id} {
        # Resolve an optional trace ID in the staged model.
        # traces - Trace objects indexed by archive ID.
        # id - Archive trace ID.
        if {$id eq {}} {return {}}
        return [dict get $traces $id]
    }
    method Checksum {path} {
        # Compute CRC-32 incrementally without loading the entire file.
        # path - Filename to read.
        set ch [open $path rb]
        try {
            set crc 0
            while {![eof $ch]} {
                set crc [zlib crc32 [read $ch 1048576] $crc]
            }
            return $crc
        } finally {
            close $ch
        }
    }
    method Invalid {message} {
        # Report malformed archive data with a common error code.
        # message - Reason for rejection.
        return -code error -errorcode {SPICETRACESURFER SESSION INVALID} "Invalid session: $message"
    }
}

oo::class create ::spicetracesurfer::SessionModel {
    classmethod _ruffClassHook {} {
        # Describe the model lifetime for Ruff.
        return {
            preamble {
                Own the evaluator and distinct sources produced by SessionFile load. The trace map
                contains borrowed references. Destroying this object releases the model and its vectors.
                Objects attached by the caller after loading remain caller-owned.
            }
        }
    }
    variable Evaluator Sources Traces Changed Layout
    constructor {evaluator sources traces changed {layout {}}} {
        # Adopt a complete staged model. Applications obtain instances from SessionFile load.
        # evaluator - Restored evaluator.
        # sources - Owned sources keyed by archive ID.
        # traces - Borrowed traces keyed by archive ID.
        # changed - IDs of linked files accepted with modified contents.
        # layout - Optional GUI snapshot, kept as data until GUI startup.
        set Layout $layout
        set Evaluator $evaluator
        set Sources $sources
        set Traces $traces
        set Changed $changed
    }
    method layout {} {
        # Return the optional GUI layout dictionary, or empty for a model-only archive.
        return $Layout
    }
    method evaluator {} {
        # Return the borrowed evaluator.
        return $Evaluator
    }
    method sources {} {
        # Return the mapping of source IDs to source objects established at load time.
        return $Sources
    }
    method traces {} {
        # Return the mapping of trace IDs to trace objects established at load time.
        return $Traces
    }
    method changed {} {
        # Return the source IDs accepted under the stale policy.
        return $Changed
    }
    method destroy {} {
        # Reject destruction before releasing anything if the model is busy.
        if {[info object isa typeof $Evaluator ::spicetracesurfer::Evaluator]} {
            namespace inscope [info object namespace $Evaluator] {my CheckIdle destroy}
        }
        dict for {id source} $Sources {
            if {[info object isa typeof $source ::spicetracesurfer::DataSource]} {$source checkIdle}
        }
        next
    }
    destructor {
        # Release the evaluator before the distinct sources it borrows.
        if {[info object isa typeof $Evaluator ::spicetracesurfer::Evaluator]} {$Evaluator destroy}
        dict for {id source} $Sources {
            if {[info object isa typeof $source ::spicetracesurfer::DataSource]} {$source destroy}
        }
    }
}
