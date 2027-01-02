oo::configurable create ::spicetracesurfer::DataSource {
    classmethod _ruffClassHook {} {
        # Supplies class and property documentation to Ruff.
        #
        # Returns: Ruff class metadata dictionary.
        return {
            preamble {
                A named owner of waveform data, raw plots and traces.

                RAW files create plot/trace metadata at construction and load individual RBC vectors on demand. CSV
                files populate all vectors immediately in bounded batches and attach traces directly to the
                source. Calculation sources hold results published by an Evaluator. Other source/file types are
                accepted as metadata but do not yet have acquisition implementations.

                Use inherited `configure -property` to read a property and `configure -property value` to set it.
                Construction and reconfiguration share the property setters. Invalid values leave that property's old
                value intact; a multi-property configure call is not transactional. Loaded RAW/CSV acquisition
                settings are locked. The source display name and trace axis association remain editable.

                #### CSV input
                CSV input defaults to UTF-8, automatic delimiter detection and a header in the first nonblank
                record. Header presence is explicit, not guessed. With `-csvheader false`, the first record determines
                the column count and remains data. `-csvnametemplate` is a Tcl format template receiving a one-based
                column number; the default yields column1, column2, and so on.

                ```tcl
                set source [::spicetracesurfer::DataSource new measurements file -filepath measurements.csv\
                                    -filetype csv -csvheader false -csvnametemplate {signal_%03d} -csvdelimiter {;}\
                                    -csvbatchsize 4096]
                set trace [$source getTrace signal_002]
                set vector [$trace getVector]
                puts [$trace configure -name]
                ```

                Column names must be nonempty and unique. Header names retain punctuation and spaces; internal vector
                names are generated independently. Each data record must have the same field count.

                The first data cell in each column fixes its numeric type for that import. A single Tcl number selects
                real storage. A pair of numbers selects complex storage, in real then imaginary order. Separate the
                components with a comma or one or more spaces. For example, `"1.5,-2e-3"` and `1.5 -2e-3` both
                represent the same complex sample. Quote the entire pair when its separator is also the CSV field
                delimiter. Use a decimal point for fractions. Both pair forms may occur in the same complex column.
                Every subsequent real cell must contain one number and every complex cell must contain both
                components, even when the imaginary part is zero. Reload determines the types again from the file.

                Surrounding whitespace is ignored. Empty cells, text and SPICE suffixes such as 10k are rejected.
                tclcsv handles quoting and skips blank lines. Diagnostics count logical CSV records, which can span
                physical lines. Header-only input creates empty real vectors; input with no records is an error.
                CSV trace physical types start as unknown. The first column supplies the default X axis.

                The loader reads rows in batches, transposes each batch and appends one list per column. Temporary list
                storage is bounded by the batch size; all completed vectors remain resident. Loading is synchronous and
                does not yield to the Tk event loop. The file channel and parser are closed after loading. No RawPlot
                objects are created for CSV sources.

                #### Ownership
                A source owns its directly registered traces and raw plots; each plot owns its traces, and each
                trace owns its vector. Destroying the source destroys this owned data and closes a RAW reader.
                addTrace rejects a different object with an existing name before changing either object; registering
                the identical object again is a no-op. Failed registration leaves the incoming trace caller-owned.
                A trace cannot be registered with two owners. Calculation metadata remains editable, but changing
                a registered name does not rekey its dictionary.

                Ownership is established through addTrace or Trace.attachTo, which update both sides together.
                Trace.getOwner reports membership; rawplot is a read-only view of that owner. Public sealFileData
                only adds protection. Owner protocol methods (addTraceOwned, removeTraceOwned, registerOwner,
                updateFrom, updateIndex and disposeOwned) check the TclOO caller before bypassing file locks.
                These checks prevent accidental API misuse; Tcl introspection remains outside the protection model.

                #### File protection and reload
                Loaded RAW/CSV sources lock type, filepath, filetype, dialect and all CSV settings. Their plot
                names/indices/source links, trace metadata/vector references and collection membership are sealed.
                Public destroy of sealed child objects is rejected; destroy the source or use reload instead.
                CSV vectors are protected immediately and RAW vectors when first loaded, using RBC `readonly true`.
                RBC 0.8.1 is required. This is accidental-change protection, not a security boundary: users can
                deliberately unlock, rename or destroy an RBC vector or bypass TclOO setters via introspection.

                Construction and reload share private loaders that return a staging dictionary containing plain
                metadata records, temporary vectors and a RAW reader when applicable. Staging creates no DataSource,
                RawPlot or Trace objects. Temporary vectors live in a private namespace; adopted vectors are renamed
                into their owning Trace namespace. Cleanup releases all resources not transferred during commit.

                Nested reload and source destruction are rejected until the active reload and its cleanup finish.

                `$source reload` stages replacement data, then updates matching plots and traces in place. Plots match
                by plot key/index; traces match by local name, so CSV column reordering preserves identity. Matching
                Trace objects retain explicit axis assignments. Loaded same-type vectors are updated using dup and
                retain their identity and graph connections. Numeric-type changes replace the vector only; reacquire
                that vector reference and rebind its consumers. Added entries are created; removed entries are
                destroyed. Current real, imaginary, magnitude and phase projections of matching complex file traces
                refresh after commit, loading their inputs if needed. Other calculations keep their saved samples.
                Source identity and acquisition settings are preserved.

                CSV reload stages all samples. RAW reload stages metadata and samples only for matching traces with
                loaded vectors; other traces remain lazy and sample errors may surface on a later getVector. Staging
                failures preserve existing objects and loaded vectors. Temporary memory includes replacement data for
                loaded traces. Commit-time copy/allocation errors do not roll back earlier updates, and notifications
                are not batched across vectors. Protection is restored after each in-place copy, including errors.

                RAW readers open the original file directly: there is no temporary copy. Keep that file unchanged while
                using unloaded traces. Before and after lazy reads, file size, timestamps and available file identity
                fields are checked; a detected change requires reload. These checks are best effort, not a content hash
                or a guarantee against concurrent writes. A failed reload cannot restore overwritten file bytes, so
                unloaded old traces may no longer be readable. Already loaded vectors remain usable.
            }
            propertydescriptions {
                -name {
                    Nonempty display name. Application-level uniqueness is the caller's responsibility.
                }
                -type {
                    Source category: file, calculation, network or spreadsheet. Defaults to file.
                }
                -filetype {
                    File format: raw, csv or touchstone. Can be assigned only when type is file. RAW and CSV
                    acquisition are implemented.
                }
                -filepath {
                    File path. Can be assigned only when type is file; construction opens it for RAW or CSV input.
                }
                -dialect {
                    RAW reader dialect. Defaults to generic for RAW construction and is passed to tclsimrawreader.
                }
                -csvbatchsize {
                    Positive integer batch size; default 8192 records. Validated before assignment.
                }
                -csvdelimiter {
                    A single ASCII delimiter or auto (default). On open and reload, auto uses tclcsv to choose
                    among comma, semicolon, colon and tab. Comma is the fallback. Set the delimiter explicitly
                    for ambiguous files or other separators. Header and quoting settings are independent.
                }
                -csvencoding {
                    Valid Tcl channel encoding; default utf-8. The setter validates the name through encoding
                    convertfrom.
                }
                -csvheader {
                    Tcl boolean indicating a header record; default true. Locked after file acquisition.
                }
                -csvnametemplate {
                    Tcl format template for headerless column names; default column%d. Receives a one-based index. The
                    setter checks nonempty, distinct names for indices 1 and 2; loading checks uniqueness for every
                    actual column.
                }
            }
        }
    }
    # This class models general source of data - raw file, csv file, result of calculation, network or spreadsheet.
    # Class abstracts operations of data acquisition from different sources and produce Dataset.
    property name -set {
        if {$value eq {}} {
            return -code error {Name cannot be empty string}
        } else {
            set name $value
        }
    }
    property type -set {
        my CheckMetadataWritable
        classvariable SourceTypes
        if {$value ni $SourceTypes} {
            return -code error "Source type '$value' is not one of the allowed types: [join $SourceTypes {, }]"
        } else {
            set type $value
        }
    }
    property filetype -set {
        my CheckMetadataWritable
        classvariable FileTypes
        if {$type ne {file}} {
            return -code error "To set filetype type must be file, but type is '[my configure -type]'"
        } else {
            if {$value ni $FileTypes} {
                return -code error "File type '$value' is not one of the allowed types: [join $FileTypes {, }]"
            } else {
                set filetype $value
            }
        }
    }
    property filepath -set {
        my CheckMetadataWritable
        if {$type ne {file}} {
            return -code error "To set filepath type must be file, but type is '[my configure -type]'"
        } else {
            set filepath $value
        }
    }
    property dialect -set {
        my CheckMetadataWritable
        set dialect $value
    }
    property csvbatchsize -set {
        my CheckMetadataWritable
        if {![string is integer -strict $value] || ($value <= 0)} {
            return -code error {CSV batch size must be a positive integer}
        }
        set csvbatchsize $value
    }
    property csvdelimiter -set {
        my CheckMetadataWritable
        if {$value ne {auto} && (([string length $value]!=1) || ![string is ascii -strict $value])} {
            return -code error {CSV delimiter must be auto or a single ASCII character}
        }
        set csvdelimiter $value
    }
    property csvencoding -set {
        my CheckMetadataWritable
        # Asking Tcl to convert an empty string validates the encoding name
        # without opening a file, and supports lazily loaded encodings.
        if {[catch {encoding convertfrom $value {}} message]} {
            return -code error "Invalid CSV encoding '$value': $message"
        }
        set csvencoding $value
    }
    property csvheader -set {
        my CheckMetadataWritable
        if {![string is boolean -strict $value]} {
            return -code error {CSV header flag must be a boolean}
        }
        set csvheader $value
    }
    property csvnametemplate -set {
        my CheckMetadataWritable
        if {[catch {
            set firstName [format $value 1]
            set secondName [format $value 2]
        } message]} {
            return -code error "Invalid CSV name template: $message"
        }
        if {([string trim $firstName] eq {}) || ([string trim $secondName] eq {})} {
            return -code error {CSV name template must produce nonempty column names}
        }
        if {$firstName eq $secondName} {
            return -code error {CSV name template must produce distinct column names}
        }
        set csvnametemplate $value
    }
    variable name type filepath filetype dialect FileHandle RawPlots Traces csvbatchsize csvdelimiter csvencoding\
            csvheader csvnametemplate FileLocked RawFileStamp RawPath CsvPath CsvStamp StageSerial Reloading Users Revision
    initialize {
        variable SourceTypes
        const SourceTypes {file calculation network spreadsheet}
        variable FileTypes
        const FileTypes {raw csv touchstone}
    }
    constructor {args} {
        # Constructs a source and acquires its initial data or metadata.
        # name - Nonempty source display name.
        # type - Source category: file (default), calculation, network or spreadsheet.
        # -filepath - path: File path; required for a file source.
        # -filetype - format: File format: raw, csv or touchstone; required for a file source.
        # -dialect - dialect: RAW reader dialect; defaults to generic.
        # -csvbatchsize - count: Positive number of records per batch; defaults to 8192.
        # -csvdelimiter - delimiter: Single ASCII field separator or auto (default).
        # -csvencoding - encoding: Tcl input encoding; defaults to utf-8.
        # -csvheader - boolean: Whether the first nonblank record contains names; defaults to true.
        # -csvnametemplate - template: Headerless column-name format receiving a one-based index; defaults to column%d.
        #
        # The name is required and the source type defaults to file. File sources require filepath and
        # filetype. RAW input builds plot metadata; CSV input eagerly loads numeric vectors.
        # CSV settings are configured through their property setters before acquisition.
        #
        # Synopsis: name ?type? ?-filepath path? ?-filetype format? ?-dialect dialect? ?-csvbatchsize count?
        # ?-csvdelimiter delimiter? ?-csvencoding encoding? ?-csvheader boolean? ?-csvnametemplate template?
        # Returns: The new DataSource object command.
        set arguments [argparse -inline -pfirst {
            name 
            {type -optional -default file}
            -filepath=
            -filetype=
            {-dialect= -default generic}
            {-csvbatchsize= -default 8192}
            {-csvdelimiter= -default auto}
            {-csvencoding= -default utf-8}
            {-csvheader= -default true}
            {-csvnametemplate= -default column%d}
        }]
        set FileLocked 0
        set Reloading 0
        set Users {}
        set StageSerial 0
        set Revision 0
        set Traces [dict create]
        set RawPlots [dict create]
        my configure -name [dict get $arguments name]
        my configure -type [dict get $arguments type]
        foreach option {csvbatchsize csvdelimiter csvencoding csvheader csvnametemplate} {
            my configure -$option [dict get $arguments $option]
        }
        if {[dict get $arguments type] eq {file}} {
            my configure -filepath [dict get $arguments filepath]
            my configure -filetype [dict get $arguments filetype]
        }
        try {
            if {$type eq {file} && $filetype in {raw csv}} {
                if {$filetype eq {raw}} {
                    my configure -dialect [dict get $arguments dialect]
                }
                set stage [my StageFile]
                try {
                    my CommitStage stage
                    my sealFileData
                } finally {
                    my DisposeStage $stage
                }
            }
        } on error {message options} {
            my DisposeData
            return -options $options $message
        }
    }
    method checkNotInUse {} {
        # Rejects destructive operations while asynchronous evaluators borrow this source.
        #
        # Returns: Nothing when unused; a structured busy error otherwise.
        if {[dict size $Users]} {
            return -code error -errorcode {SPICETRACESURFER SOURCE INUSE}\
                    {DataSource is in use by an asynchronous evaluation}
        }
    }
    method beginUse {evaluator} {
        # Borrows this source for an asynchronous evaluation, preventing reload and deletion.
        # evaluator - Evaluator acquiring the borrow on its own behalf.
        #
        # Owner protocol; validates the actual calling object. Multiple evaluators may borrow a source.
        # Returns: Nothing.
        if {[catch {self caller} caller] || ([lindex $caller 1] ne $evaluator) ||\
                    ![info object isa typeof $evaluator ::spicetracesurfer::Evaluator]} {
            return -code error {Only the borrowing evaluator may acquire source use}
        }
        my CheckNotReloading
        dict set Users $evaluator 1
    }
    method endUse {evaluator} {
        # Releases an evaluator's borrow after completion or cancellation.
        # evaluator - Evaluator releasing its own borrow.
        #
        # Returns: Nothing. Repeated release is harmless.
        if {[catch {self caller} caller] || ([lindex $caller 1] ne $evaluator)} {
            return -code error {Only the borrowing evaluator may release source use}
        }
        dict unset Users $evaluator
    }
    method CheckNotReloading {} {
        # Rejects reentrant reload and destruction while replacement data is being prepared or committed.
        #
        # Returns: Nothing when idle; a structured busy error during reload, including staging cleanup.
        if {[info exists Reloading] && $Reloading} {
            return -code error -errorcode {SPICETRACESURFER SOURCE BUSY} {DataSource reload is in progress}
        }
    }
    method checkIdle {} {
        # Check whether the source can be reloaded or destroyed before changing dependent widgets.
        #
        # Returns: Nothing when idle. Raises the same busy error as [destroy] during reload or evaluation.
        my CheckNotReloading
        my checkNotInUse
    }
    method destroy {} {
        # Destroys the source and its owned data when no reload is active.
        #
        # Returns: Nothing. Reentrant destruction during reload is rejected before cleanup starts.
        my checkIdle
        next
    }
    destructor {
        # Destroys owned traces and raw plots, then closes an existing RAW reader.
        #
        # Registered objects and vectors must not be shared between owners.
        # Returns: Nothing.
        my DisposeData
        # Close the RAW reader before removing its private working copy on Windows.
        if {[info exists SnapshotDirectory]} {file delete -force $SnapshotDirectory}
    }
    variable SnapshotDirectory SnapshotOrigin
    method AdoptSnapshot {directory origin} {
        # Take ownership of a private directory created by the archive reader.
        # directory - Local extraction directory, independent of the saved filename.
        # origin - Original file metadata for display and subsequent snapshots.
        set SnapshotDirectory $directory
        set SnapshotOrigin $origin
    }
    method snapshotOrigin {} {
        # Return the original path and timestamp of an embedded input, or empty for a live source.
        if {[info exists SnapshotOrigin]} {return $SnapshotOrigin}
        return
    }
    method CheckMetadataWritable {} {
        # Rejects changes to the acquisition settings of a loaded file source.
        #
        # Returns: Nothing on success; an error when metadata is locked.
        if {[info exists FileLocked] && $FileLocked} {
            return -code error {File source metadata is locked; use reload to reread its data}
        }
    }
    method DisposeData {} {
        # Releases owned payload objects and the RAW reader, including partial loads.
        #
        # Internal cleanup is allowed to dispose locked children.
        # Returns: Nothing.
        foreach collection {Traces RawPlots} {
            if {[info exists $collection]} {
                dict for {key object} [set $collection] {
                    if {[info object isa object $object]} {
                        catch {$object disposeOwned}
                    }
                }
                set $collection {}
            }
        }
        if {[info exists FileHandle]} {
            catch {$FileHandle close}
            unset FileHandle
        }
        unset -nocomplain RawFileStamp RawPath
    }
    method sealFileData {} {
        # Locks registered metadata and any already loaded file vectors.
        #
        # Returns: Nothing.
        dict for {key object} $Traces {
            $object sealFileData
        }
        dict for {key object} $RawPlots {
            $object sealFileData
        }
        set FileLocked 1
    }
    method fileVersion {} {
        # Identify this source and its most recent successful load, independently of its name.
        #
        # Returns: An opaque token for comparing a saved input with the current source.
        return [list [info object creationid [self]] $Revision]
    }
    variable ProjectionResults
    method reload {} {
        # Stages replacement data before updating the source's owned objects.
        #
        # Matching plot keys and local trace names preserve object identity and explicit axis assignments.
        # Loaded matching vectors of the same numeric type are updated with dup and retain identity.
        # A numeric-type change replaces the vector, requiring consumers to reacquire its reference.
        # Current built-in projections of surviving complex inputs refresh in place after commit.
        # A failed projection retains its stale snapshot. No user calculations are evaluated.
        # CSV stages all samples. RAW stages samples only for matching traces already loaded in this source.
        # Other RAW traces load on demand, including during projection refresh.
        # Read failures preserve objects and loaded vectors, but cannot restore externally overwritten RAW bytes.
        # Commit-time copy/allocation errors are propagated without rollback of earlier updates. Notifications
        # are not batched across vectors. The owner restores vector protection even when a copy fails.
        # Nested reload and source destruction are rejected until staging, commit and cleanup finish.
        # Returns: This DataSource object.
        my checkIdle
        if {[info exists SnapshotDirectory]} {
            error {Cannot reload an embedded source. Open the session with -relink to reconnect it to a file.}
        }
        if {($type ne {file}) || ($filetype ni {raw csv})} {
            return -code error {Reload requires a RAW or CSV file source}
        }
        set Reloading 1
        try {
            set stage [my StageFile]
            try {
                # Capture eligibility before the revision changes. Older stale snapshots may
                # coexist with newer projections of exactly the same input.
                set current {}
                foreach {result id} [array get ProjectionResults] {
                    if {[info object isa object $result] && [info object creationid $result] == $id &&
                            ![$result configure -stale]} {
                        dict set current $result $id
                    }
                }
                my CommitStage stage
                incr Revision
                dict for {result id} $current {
                    if {[info object isa object $result] && [info object creationid $result] == $id} {
                        namespace inscope [info object namespace $result] [list my RefreshProjection [self]]
                    }
                }
                return [self]
            } finally {
                my DisposeStage $stage
            }
        } finally {
            set Reloading 0
        }
    }
    method NewStage {} {
        # Allocates a private staging dictionary and a namespace for temporary vector commands.
        #
        # Internal schema: traces maps names to records containing type and optional vector; plots maps
        # keys to records containing index and traces. Reader, rawpath and rawstamp describe RAW input.
        # No DataSource, RawPlot or Trace objects are created. The caller must use DisposeStage.
        # Returns: A staging dictionary with namespace, traces, plots and reader fields.
        set ns [info object namespace [self]]::stage[incr StageSerial]
        namespace eval $ns {}
        return [dict create namespace $ns traces {} plots {} reader {}]
    }
    method DisposeStage {stage} {
        # Releases resources still owned by a staging dictionary.
        # stage - Dictionary returned by NewStage or StageFile.
        #
        # Transferred vectors have been renamed outside the temporary namespace. Commit clears reader
        # when transferring it to the source. Safe for partial loads and after partial commit errors.
        # Returns: Nothing.
        set reader [dict get $stage reader]
        if {$reader ne {}} {
            catch {$reader close}
        }
        set ns [dict get $stage namespace]
        # Deleting the namespace deletes remaining vector commands and their RBC storage.
        if {[namespace exists $ns]} {
            namespace delete $ns
        }
    }
    method StageFile {} {
        # Reads replacement data into a dedicated staging dictionary.
        #
        # Internal method shared by construction and reload. CSV stages every column; RAW stages headers
        # and samples only for matching traces whose vectors are already loaded. Failure cleans up all
        # staging resources before returning an error and leaves existing objects untouched.
        # Returns: A complete staging dictionary owned by the caller; dispose it with DisposeStage.
        set stage [my NewStage]
        try {
            if {$filetype eq {raw}} {
                my StageRaw stage
            } else {
                set path [file normalize $filepath]
                dict set stage csvpath $path
                dict set stage csvstamp [my RawSignature $path]
                my StageCsv stage
                if {[my RawSignature $path] ne [dict get $stage csvstamp]} {
                    error "CSV changed while reading '$path'"
                }
            }
            return $stage
        } on error {message options} {
            my DisposeStage $stage
            return -options $options $message
        }
    }
    method CommitStage {stageVar} {
        # Updates owned objects from prepared metadata and vectors without reading samples.
        # stageVar - Caller variable holding a staging dictionary; reader ownership is updated in place.
        #
        # Internal method. Matching objects survive; new entries are constructed and removed entries
        # are destroyed. Copy/allocation errors propagate without rollback of earlier updates.
        # Returns: Nothing. The caller must dispose the remaining stage in a finally block.
        upvar 1 $stageVar stage
        my MergeTraces [self] [dict get $stage traces]
        set incomingPlots [dict get $stage plots]
        dict for {key replacement} $incomingPlots {
            if {[dict exists $RawPlots $key]} {
                set current [dict get $RawPlots $key]
            } else {
                set current [::spicetracesurfer::RawPlot new $key [dict get $replacement index] [self]]
                dict set RawPlots $key $current
                $current sealFileData
            }
            my MergeTraces $current [dict get $replacement traces]
            $current updateIndex [dict get $replacement index] [dict getdef $replacement plotname {}]
            $current sealFileData
        }
        dict for {key current} $RawPlots {
            if {![dict exists $incomingPlots $key]} {
                $current disposeOwned
                dict unset RawPlots $key
            }
        }
        if {[dict exists $stage csvpath]} {
            set CsvPath [dict get $stage csvpath]
            set CsvStamp [dict get $stage csvstamp]
        }
        set reader [dict get $stage reader]
        if {$reader ne {}} {
            set oldHandle {}
            if {[info exists FileHandle]} {
                set oldHandle $FileHandle
            }
            set FileHandle $reader
            set RawPath [dict get $stage rawpath]
            set RawFileStamp [dict get $stage rawstamp]
            dict set stage reader {}
            if {$oldHandle ne {}} {
                catch {$oldHandle close}
            }
        }
    }
    method MergeTraces {owner incoming} {
        # Commits staged trace records into an existing source or plot.
        # owner - Surviving DataSource or RawPlot that owns the destination collection.
        # incoming - Dictionary mapping trace names to metadata records with type and optional vector.
        #
        # Internal method. Matching traces are updated; only new names create Trace objects. A newly
        # created trace is cleaned up if its initialization fails. Removed names are disposed by the owner.
        # Returns: Nothing. Commit errors propagate and do not roll back earlier updates.
        set existing [$owner getTraces]
        dict for {key replacement} $incoming {
            if {[dict exists $existing $key]} {
                set current [dict get $existing $key]
                $current updateFrom $replacement
            } else {
                set current [::spicetracesurfer::Trace new -- $key [dict get $replacement type] [self]]
                try {
                    $current updateFrom $replacement
                    $owner addTraceOwned $current
                    $current sealFileData
                } on error {message options} {
                    # Before registration, the source owns cleanup of the new descriptor.
                    if {[$current getOwner] eq {}} {
                        $current disposeOwned
                    }
                    return -options $options $message
                }
            }
        }
        dict for {key current} $existing {
            if {![dict exists $incoming $key]} {
                $owner removeTraceOwned $key
            }
        }
    }
    method StageRaw {stageVar} {
        # Stages RAW metadata and any samples required by already loaded matching traces.
        # stageVar - Caller variable holding a staging dictionary, updated in place.
        #
        # Opens the original file directly. Initial loading and new traces remain lazy. Generated vector
        # names avoid using file variable names as command syntax. File signatures bracket staging reads.
        # Returns: Nothing. StageFile owns failure cleanup, including partially created vectors.
        upvar 1 $stageVar stage
        set path [file normalize $filepath]
        dict set stage rawpath $path
        dict set stage rawstamp [my RawSignature $path]
        set reader [tclsimrawreader::openraw -dialect $dialect -output vector -ifexists error $path]
        dict set stage reader $reader
        set vectorIndex 0
        foreach plotInfo [$reader plots] {
            set index [dict get $plotInfo index]
            set key plot$index
            if {[dict exists $stage plots $key]} {
                return -code error "Duplicate RAW plot '$key'"
            }
            set traces [dict create]
            set header [$reader header -plot $index]
            set variables [dict get $header variables]
            foreach variable $variables {
                set traceName [dict get $variable name]
                if {[dict exists $traces $traceName]} {
                    return -code error "Duplicate RAW variable '$traceName' in '$key'"
                }
                set numtype [expr {[dict get $variable storage] eq "complex128" ? "complex" : "real"}]
                set record [dict create type [dict get $variable type] numtype $numtype\
                                    length [dict get $header npoints]]
                dict set record defaultAxis [dict get [lindex $variables 0] name]
                if {[dict exists $RawPlots $key]} {
                    set oldTraces [[dict get $RawPlots $key] getTraces]
                    if {[dict exists $oldTraces $traceName]} {
                        if {[[dict get $oldTraces $traceName] getLoadedVector] ne {}} {
                            set vector [$reader vector -plot $index $traceName\
                                                -name [dict get $stage namespace]::v[incr vectorIndex]]
                            $vector readonly true
                            dict set record vector $vector
                        }
                    }
                }
                dict set traces $traceName $record
            }
            dict set stage plots $key [dict create index $index plotname [dict get $header plotname] traces $traces]
        }
        if {[my RawSignature $path] ne [dict get $stage rawstamp]} {
            return -code error -errorcode {SPICETRACESURFER RAW CHANGED}\
                    {RAW file changed during staging; retry reload with a stable file}
        }
    }
    method SessionPath {} {
        # Resolve the path actually loaded, even after a working directory change.
        if {$filetype eq {raw}} {
            set path $RawPath
            set stamp $RawFileStamp
        } else {
            set path $CsvPath
            set stamp $CsvStamp
        }
        if {[my RawSignature $path] ne $stamp} {
            return -code error -errorcode {SPICETRACESURFER SESSION CHANGED} "Reload changed file '$path' before saving"
        }
        return $path
    }
    method RawSignature {{path {}}} {
        # Reads inexpensive filesystem metadata for a RAW or CSV path.
        # path - Optional filename; defaults to the current source RAW path.
        #
        # Internal method. Excludes access time, which reads may change. File identity fields are platform
        # dependent and timestamps may have coarse resolution; this is not a content fingerprint.
        # Returns: A list of available identity, size and timestamp fields; errors if the path is unavailable.
        if {$path eq {}} {
            set path $RawPath
        }
        file stat $path stat
        set signature [list]
        foreach field {dev ino size mtime ctime} {
            if {[info exists stat($field)]} {
                lappend signature $field $stat($field)
            }
        }
        return $signature
    }
    method CheckRawUnchanged {} {
        # Rejects further lazy reads after a detected change to the RAW file.
        #
        # Internal method. Does not read file contents. Loaded vectors need no filesystem check.
        # Returns: Nothing on success; an error if the path is missing or its signature differs.
        if {[catch {my RawSignature} current] || ($current ne $RawFileStamp)} {
            return -code error -errorcode {SPICETRACESURFER RAW CHANGED}\
                    {RAW file changed or is unavailable; reload the source before reading unloaded traces}
        }
    }
    method DetectCsvDelimiter {channel} {
        # Only offer separators that actually split the first records. Otherwise sniff
        # can prefer a consistently absent separator when a quoted field contains a comma.
        #  channel - Seekable CSV input channel positioned at the beginning of the file.
        set candidates {}
        foreach char [list , {;} : "\t"] {
            set failed [catch {tclcsv::csv_read -delimiter $char -nrows 2 $channel} rows]
            seek $channel 0
            if {!$failed && ([llength [lindex $rows 0]] > 1) &&\
                        (([llength $rows] == 1) || ([llength [lindex $rows 1]] > 1))} {
                lappend candidates $char
            }
        }
        switch [llength $candidates] {
            0 {
                return ,
            }
            1 {
                return [lindex $candidates 0]
            }
            default {
                return [dict get [tclcsv::sniff -delimiters $candidates $channel] -delimiter]
            }
        }
    }
    method StageCsv {stageVar} {
        # Parses numeric CSV data in batches into staged column vectors and metadata.
        # stageVar - Caller variable holding a staging dictionary, updated in place.
        #
        # Shared by construction and reload. Validates headers, row widths and numeric cells before commit.
        # The parser/channel are closed here; StageFile cleans up staged vectors if any operation fails.
        # Returns: Nothing. The stage contains trace records but no Trace objects.
        upvar 1 $stageVar stage
        set channel [open $filepath r]
        set reader {}
        set vectors [list]
        try {
            chan configure $channel -encoding $csvencoding -translation auto
            set delimiter $csvdelimiter
            if {$delimiter eq {auto}} {
                set delimiter [my DetectCsvDelimiter $channel]
            }
            set reader [tclcsv::reader new -delimiter $delimiter $channel]
            # Keep this reader alive: it may buffer data beyond the first row.
            set firstRows [$reader next 1]
            if {[llength $firstRows]==0} {
                return -code error {CSV file has no records}
            }
            set firstRow [lindex $firstRows 0]
            # Accept the common UTF-8 BOM, but preserve names otherwise.
            lset firstRow 0 [string trimleft [lindex $firstRow 0] \ufeff]
            set columnCount [llength $firstRow]
            if {$csvheader} {
                set headers $firstRow
                set rows [$reader next $csvbatchsize]
                set recordNumber 1
            } else {
                set headers {}
                for {set i 1} {$i<=$columnCount} {incr i} {
                    # Tcl format template with a one-based column number.
                    lappend headers [format $csvnametemplate $i]
                }
                set rows [list $firstRow]
                set recordNumber 0
            }
            set seen {}
            foreach header $headers {
                if {[string trim $header] eq {}} {
                    return -code error {CSV column names must not be empty}
                }
                if {[dict exists $seen $header]} {
                    return -code error "Duplicate CSV column name '$header'"
                }

                dict set seen $header 1
            }
            set firstData [lindex $rows 0]
            if {[llength $rows] && ([llength $firstData] != $columnCount)} {
                return -code error "CSV record [expr {$recordNumber + 1}] has [llength $firstData] fields;\
                        expected $columnCount"
            }
            for {set i 0} {$i<$columnCount} {incr i} {
                # Generated internal names avoid treating header punctuation
                # (e.g. v(2), spaces or ::) as vector-name syntax.
                set vecName [dict get $stage namespace]::csvColumn$i
                if {[namespace which -command $vecName] ne {}} {
                    return -code error "CSV vector command '$vecName' already exists"
                }
                set types($i) real
                if {[llength $rows] && ![string is double -strict [string trim [lindex $firstData $i]]]} {
                    set types($i) complex
                }
                lappend vectors [rbc::vector create $vecName -variable {} -type $types($i)]
            }
            while {1} {
                # Process buffered data before reading the next batch.
                if {[llength $rows]==0} {
                    set rows [$reader next $csvbatchsize]
                }
                if {[llength $rows]==0} {
                    break
                }
                for {set i 0} {$i < $columnCount} {incr i} {
                    set columns($i) {}
                }
                foreach row $rows {
                    incr recordNumber
                    if {[llength $row] != $columnCount} {
                        return -code error "CSV record $recordNumber has [llength $row] fields; expected $columnCount"
                    }
                    set i 0
                    foreach value $row {
                        set value [string trim $value]
                        if {$types($i) eq {complex}} {
                            if {![regexp {^([^,[:space:]]+)(?:[ ]*,[ ]*|[ ]+)([^,[:space:]]+)$} $value -> re im] ||\
                                        ![string is double -strict $re] || ![string is double -strict $im]} {
                                return -code error "CSV record $recordNumber, column '[lindex $headers $i]':\
                                        expected a real/imaginary pair, got '$value'"
                            }
                            set value [list $re $im]
                        } elseif {![string is double -strict $value]} {
                            return -code error "CSV record $recordNumber, column '[lindex $headers $i]':\
                                    expected a number, got '$value'"
                        }
                        lappend columns($i) $value
                        incr i
                    }
                }
                # One vector append per column per batch, not per sample.
                set i 0
                foreach vec $vectors {
                    $vec append $columns($i)
                    incr i
                }
                unset columns
                set rows [list]
            }
            foreach header $headers vec $vectors {
                $vec readonly true
                dict set stage traces $header [dict create type unknown vector $vec defaultAxis [lindex $headers 0]]
            }
            # Close input before returning a successful stage.
            $reader destroy
            set reader {}
            close $channel
            set channel {}
        } finally {
            if {$reader ne {}} {
                catch {$reader destroy}
            }
            if {$channel ne {}} {
                catch {close $channel}
            }
        }
    }
    method readRawVector {plot name namespace} {
        # Reads one RAW variable into a named RBC vector.
        # plot - RAW plot index.
        # name - RAW variable name.
        # namespace - Namespace prefix for the destination vector name.
        #
        # Requires a file source whose filetype is raw. The reader constructs namespace::name and uses its configured
        # collision policy. Called by Trace.getVector for lazy loading. Checks the original file signature
        # before and after reading; a detected change discards the new vector and requires reload.
        # Returns: The RBC vector name returned by the RAW reader.
        if {$type eq {file}} {
            if {$filetype eq {raw}} {
                my CheckRawUnchanged
                set result [$FileHandle vector -plot $plot $name -name ${namespace}::#auto]
                try {
                    my CheckRawUnchanged
                } on error {message options} {
                    catch {rbc::vector destroy $result}
                    return -options $options $message
                }
                return $result
            } else {
                return -code error {Raw vector cannot be readed because file type of data source is not raw}
            }
        } else {
            return -code error {Raw vector cannot be readed because data source is not a file type}
        }
    }
    method getRawPlot {name} {
        # Looks up a registered RAW plot.
        # name - Local plot name, such as plot0.
        #
        # An unknown name raises a dictionary lookup error.
        # Returns: The RawPlot object command.
        return [dict get $RawPlots $name]
    }
    method getRawPlots {} {
        # Returns the registered RAW plot dictionary.
        #
        # CSV and calculation sources normally have an empty dictionary.
        # Returns: Dictionary mapping local plot names to RawPlot objects.
        return $RawPlots
    }
    method addTrace {trace} {
        # Registers a trace using its local name and assigns both sides of ownership.
        # trace - Unattached Trace from the same DataSource, or an already registered identical object.
        #
        # Duplicate names and conflicting owners are rejected without mutation. Sealed collections reject
        # additions; registering the identical object again is a no-op.
        # Returns: No public result.
        my RegisterTrace $trace false
    }
    method addTraceOwned {trace} {
        # Registers a newly committed trace in a potentially sealed collection.
        # trace - New Trace belonging to this collection's DataSource.
        #
        # Owner protocol: callable only from a method of the owning DataSource, not from a script.
        # The caller is checked from TclOO call context; an owner name supplied as an argument is insufficient.
        # Returns: No public result.
        if {[catch {self caller} caller] || ([lindex $caller 1] ne [self])} {
            return -code error {Only the owning DataSource may commit collection changes}
        }
        my RegisterTrace $trace true
    }
    method renameTrace {old new} {
        # Rename a directly owned calculation without changing its position or vector.
        # old - Registered local result name.
        # new - Unique nonblank name, compared literally.
        #
        # Returns: The accepted name.
        if {$type ne {calculation}} {
            return -code error {Only calculation traces can be renamed individually}
        }
        my checkIdle
        set trace [dict get $Traces $old]
        if {$old eq $new} {
            return $old
        }
        if {[string trim $new] eq {}} {
            return -code error {Enter a nonblank trace name.}
        }
        if {[dict exists $Traces $new]} {
            return -code error "Result trace '$new' already exists."
        }
        set renamed {}
        dict for {key item} $Traces {
            if {$key eq $old} {
                set key $new
            }
            dict set renamed $key $item
        }
        $trace configure -name $new
        set Traces $renamed
        return $new
    }
    method removeTrace {name} {
        # Remove one directly owned calculation trace and release its vector.
        # name - Literal local trace name.
        #
        # File traces are managed by reload. A borrowed source must be idle before deletion.
        # Returns: An empty string. Unknown names raise a lookup error.
        if {$type ne {calculation}} {
            return -code error {Only calculation traces can be removed individually}
        }
        my checkIdle
        my removeTraceOwned $name
        return
    }
    method removeTraceOwned {name} {
        # Removes and destroys a registered trace on behalf of the source.
        # name - Registered local trace name.
        #
        # Owner protocol: callable only from a method of the owning DataSource.
        # Returns: Nothing.
        if {[catch {self caller} caller] || ([lindex $caller 1] ne [self])} {
            return -code error {Only the owning DataSource may commit collection changes}
        }
        set trace [dict get $Traces $name]
        $trace disposeOwned
        dict unset Traces $name
    }
    method RegisterTrace {trace internal} {
        # Validates collection membership and asks the trace to accept this owner.
        # trace - Trace object to register.
        # internal - True only for the checked owner commit path, which bypasses collection locking.
        #
        # Internal method shared by public registration and source commit. No user callbacks or event-loop
        # processing occur between accepting ownership and inserting the dictionary entry.
        # Returns: No public result.
        if {![info object isa typeof $trace ::spicetracesurfer::Trace]} {
            return -code error {Expected a live Trace object}
        }
        set key [$trace configure -name]
        if {[dict exists $Traces $key]} {
            if {[dict get $Traces $key] eq $trace} {
                return
            }
            return -code error "Trace '$key' already exists"
        }
        if {!$internal} {
            my CheckMetadataWritable
        }
        if {[$trace configure -source] ne [self]} {
            return -code error {Trace belongs to a different data source}
        }
        $trace registerOwner [self]
        dict set Traces $key $trace
    }
    method getTrace {name} {
        # Looks up a directly owned trace.
        # name - Local trace name.
        #
        # Does not search RAW plots. An unknown name raises a dictionary lookup error.
        # Returns: The Trace object command.
        return [dict get $Traces $name]
    }
    method getTraces {} {
        # Returns directly registered traces without loading vectors.
        #
        # Returns: Dictionary mapping local trace names to Trace objects.
        return $Traces
    }
}

oo::configurable create ::spicetracesurfer::RawPlot {
    classmethod _ruffClassHook {} {
        # Supplies class and property documentation to Ruff.
        #
        # Returns: Ruff class metadata dictionary.
        return {
            preamble {
                Metadata and trace ownership for one plot within a RAW data source.

                The source constructs plots when committing staged RAW metadata. Plot construction alone does not read
                sample vectors.

                Loaded file plots have locked names, indices, source references and trace membership. Public destroy
                is rejected after sealing. Source destruction or reload disposes plots and their registered traces.
                A duplicate trace name is rejected; registering the same object again is a no-op. Trace and vector
                ownership must be unique.
            }
            propertydescriptions {
                -name {
                    Local plot name, normally plot followed by the RAW plot index. No automatic registry rekeying on
                    change.
                }
                -plotname {
                    Original Plotname field from the RAW header.
                }
                -index {
                    Plot index passed to the RAW reader when fetching a vector.
                }
                -source {
                    Owning DataSource object, validated by the setter. Supplied at construction.
                }
            }
        }
    }
    property name -set {
        my CheckMetadataWritable
        set name $value
    }
    property plotname -kind readable
    property index -set {
        my CheckMetadataWritable
        set index $value
    }
    property source -set {
        my CheckMetadataWritable
        if {![info object class $value ::spicetracesurfer::DataSource]} {
            return -code error "Source must be an object of class ::spicetracesurfer::DataSource"
        } else {
            set source $value
        }
    }
    variable name source index plotname Traces FileLocked
    method CheckMetadataWritable {} {
        # Rejects public metadata or membership changes after file data is sealed.
        #
        # Returns: Nothing on success.
        if {[info exists FileLocked] && $FileLocked} {
            return -code error {File-backed metadata is locked}
        }
    }
    method destroy {} {
        # Destroys an editable object. Locked file children are disposed by their source.
        #
        # Returns: Nothing.
        $source checkNotInUse
        my CheckMetadataWritable
        next
    }
    method disposeOwned {} {
        # Allows the owning source or collection to release this object despite file protection.
        #
        # Owner protocol: validates the actual TclOO caller before bypassing the public destroy lock.
        # Returns: Nothing.
        if {[catch {self caller} caller] || [lindex $caller 1] ne $source} {
            return -code error {Only the owning object may dispose this object}
        }
        set FileLocked 0
        my destroy
    }
    constructor {args} {
        # Constructs metadata for a RAW plot with an empty trace collection.
        # name - Local plot name, normally plot followed by its index.
        # index - RAW reader plot index.
        # source - Owning DataSource object.
        #
        # Synopsis: name index source
        # Returns: The new RawPlot object command.
        set arguments [argparse -inline {
            name
            index
            source
        }]
        dict for {elName elValue} $arguments {
            my configure -$elName $elValue
        }
        set plotname {}
        set Traces [dict create]
    }
    destructor {
        # Destroys every registered trace and its owned vector.
        #
        # Returns: Nothing.
        if {[info exists Traces]} {
            if {$Traces ne {}} {
                dict for {name trace} $Traces {
                    $trace disposeOwned
                }
            }
        }
    }
    method addTrace {trace} {
        # Registers a trace using its local name and assigns both sides of ownership.
        # trace - Unattached Trace from the same DataSource, or an already registered identical object.
        #
        # Duplicate names and conflicting owners are rejected without mutation. Sealed collections reject
        # additions; registering the identical object again is a no-op.
        # Returns: No public result.
        my RegisterTrace $trace false
    }
    method addTraceOwned {trace} {
        # Registers a newly committed trace in a potentially sealed collection.
        # trace - New Trace belonging to this collection's DataSource.
        #
        # Owner protocol: callable only from a method of the owning DataSource, not from a script.
        # The caller is checked from TclOO call context; an owner name supplied as an argument is insufficient.
        # Returns: No public result.
        if {[catch {self caller} caller] || ([lindex $caller 1] ne $source)} {
            return -code error {Only the owning DataSource may commit collection changes}
        }
        my RegisterTrace $trace true
    }
    method removeTraceOwned {name} {
        # Removes and destroys a trace during source commit.
        # name - Registered local trace name.
        #
        # Owner protocol: callable only from a method of the owning DataSource.
        # Returns: Nothing.
        if {[catch {self caller} caller] || ([lindex $caller 1] ne $source)} {
            return -code error {Only the owning DataSource may commit collection changes}
        }
        set trace [dict get $Traces $name]
        $trace disposeOwned
        dict unset Traces $name
    }
    method RegisterTrace {trace internal} {
        # Validates collection membership and asks the trace to accept this owner.
        # trace - Trace object to register.
        # internal - True only for the checked owner commit path, which bypasses collection locking.
        #
        # Internal method shared by public registration and source commit. No user callbacks or event-loop
        # processing occur between accepting ownership and inserting the dictionary entry.
        # Returns: No public result.
        if {![info object isa typeof $trace ::spicetracesurfer::Trace]} {
            return -code error {Expected a live Trace object}
        }
        set key [$trace configure -name]
        if {[dict exists $Traces $key]} {
            if {[dict get $Traces $key] eq $trace} {
                return
            }
            return -code error "Trace '$key' already exists"
        }
        if {!$internal} {
            my CheckMetadataWritable
        }
        if {[$trace configure -source] ne $source} {
            return -code error {Trace belongs to a different data source}
        }
        $trace registerOwner [self]
        dict set Traces $key $trace
    }
    method sealFileData {} {
        # Seals file metadata and all registered traces.
        #
        # Returns: Nothing.
        dict for {key trace} $Traces {
            $trace sealFileData
        }
        set FileLocked 1
    }
    method updateIndex {value {rawName {}}} {
        # Updates the RAW reader index and header plot name during source reload.
        # value - Replacement plot index from staged metadata.
        # rawName - Original plot name from the RAW header.
        #
        # Owner protocol: callable only from a method of this plot's source.
        # Returns: Nothing.
        if {[catch {self caller} caller] || ([lindex $caller 1] ne $source)} {
            return -code error {Only the owning DataSource may update a plot index}
        }
        set index $value
        set plotname $rawName
    }
    method getTrace {name} {
        # Looks up a trace within this plot.
        # name - Local trace name; unknown names raise a dictionary lookup error.
        #
        # Returns: The Trace object command.
        return [dict get $Traces $name]
    }
    method getTraces {} {
        # Returns trace metadata without loading vectors.
        #
        # Returns: Dictionary mapping local trace names to Trace objects.
        return $Traces
    }
}

oo::configurable create ::spicetracesurfer::Trace {
    classmethod _ruffClassHook {} {
        # Supplies class and property documentation to Ruff.
        #
        # Returns: Ruff class metadata dictionary.
        return {
            preamble {
                A named waveform descriptor owning an optional RBC vector.

                RAW traces are initially metadata-only. Calling getVector reads and caches the vector through the
                source and plot. CSV and derived traces receive populated vectors immediately. Physical type (for
                example voltage or time) is separate from numeric type (real or complex).

                Use `Trace findByVector $vector` for one reverse lookup or `Trace vectorOwners` for a batch.
                These class methods inspect assigned command names without reading samples or parsing namespaces.

                Evaluator lookups take the source alias, optional plot name and local trace name as separate arguments.

                After loading, file traces lock name, type, numtype, representation, length, source, rawplot and vector.
                The owner may internally assign the first lazy RAW vector, already marked readonly.
                Axis remains editable. Public destruction of sealed traces is rejected; their owner handles cleanup.
                The trace destroys its assigned nonempty vector on destruction. Vector ownership must be unique. The
                vector property is a low-level assignment: replacing it does not destroy the former vector. An unset
                vector means not loaded; assigning an empty vector name is intended for ownership cleanup, not for
                subsequent length, numtype or getVector queries. RAW headers supply length and numeric type before
                the vector is loaded. RAW and CSV traces default to the first trace in their plot or source.
                That first trace has no default axis of its own. An override survives reload while its
                target survives. Losing the override restores the current file default.
            }
            propertydescriptions {
                -name {
                    Local trace name. Direct assignment does not rekey the owner dictionary. Use
                    `renameResult` on the evaluator to rename a registered calculation.
                }
                -type {
                    Physical data type or unit category; CSV and derived traces default to unknown.
                }
                -numtype {
                    Numeric type. When a vector exists, getter and setter use its actual type; assignment does not
                    convert the vector. Otherwise stores supplied metadata.
                }
                -vector {
                    Owned RBC vector command name. Optional at construction; getVector loads RAW data when unset.
                }
                -length {
                    Sample count. When a vector exists, getter and setter use its actual length; assignment does not
                    resize it. Otherwise stores supplied metadata.
                }
                -source {
                    Owning DataSource object, validated by the setter.
                }
                -rawplot {
                    Read-only RawPlot owner, or empty for directly source-owned and unattached traces.
                    Derived from getOwner; use attachTo or the owner's addTrace to register a trace.
                }
                -stale {
                    True when a file read by the calculation expression, directly or through another
                    result, was reloaded or destroyed. A display axis alone creates no such dependency.
                    A direct projection refreshed on reload tracks the new version. Other results retain their
                    saved samples. File traces always represent the current version.
                }
                -representation {
                    Meaning of the samples, independent of physical type and storage. Defaults to `default`.
                    The values `mag`, `ph`, `real`, `imag` and `db` require real data. This property never
                    converts samples. An automatic projection keeps its original representation after renaming.
                }
                -projection {
                    Read-only origin of an automatic calculation, or an empty dictionary. The operation,
                    input trace and creation ID identify a projection even after manual renaming. The path
                    records the input names used for the generated name. The autoname flag controls display.
                }
                -axisstatus {
                    Live compatibility of the associated axis for real-valued plotting. Returns `valid`,
                    `missing`, `stale`, `complex`, `lengthMismatch` or `unknown` for unavailable metadata.
                    A representation incompatible with a reloaded axis reports `representation`.
                    This checks the X trace independently of the result's own freshness and numeric type.
                }
                -phaseunits {
                    Read-only degrees or radians for automatic phase results. Empty for other traces.
                }
                -axisphaseunits {
                    Units captured by a phase axis override. Empty for other axis selections.
                }
                -axisrepresentation {
                    Read-only effective projection of the X samples. Complex RAW frequency defaults to
                    `real`. Other complex coordinates require an explicit operation through `setAxisOverride`.
                    Real axes use an empty value. This is independent of the waveform's `-representation`.
                }
                -axisoverride {
                    Optional display axis. Assign a compatible Trace or clear with an empty value. A file
                    reload retains the override while the same object survives, even after reordering.
                    Losing that object restores the underlying axis. Overrides do not affect stale status.
                }
                -axis {
                    Effective X trace object or empty for no axis. Direct assignment sets the underlying
                    association and clears a display override. Legacy application-defined values are accepted.
                }
            }
        }
    }
    variable Projection
    property projection -kind readable -get {
        return $Projection
    }
    method path {} {
        # Return the public Tcl list path using the current names of the owners.
        set path [list [$source configure -name]]
        set plot [my configure -rawplot]
        if {$plot ne {}} {
            lappend path [$plot configure -name]
        }
        return [linsert $path end $name]
    }
    method projectionName {operation results {units {}}} {
        # Allocate a literal calculation name without interpreting hierarchy components.
        #  operation - real, imag, mag or ph.
        #  results - Existing calculation name to trace dictionary.
        #  units - Phase units when generating a phase name.
        # Returns: The unique name and its optional collision suffix.
        if {($operation eq {ph}) && ($units eq {radians})} {
            set operation phRad
        }
        set base "${operation}([my path])"
        set suffix {}
        set number 1
        while {[dict exists $results $base$suffix]} {
            set suffix " #[incr number]"
        }
        return [list $base$suffix $suffix]
    }
    method projectionInput {} {
        # Resolve an automatic calculation's input, checking identity after deletion.
        # Returns: Live input object or empty for a missing input or ordinary trace.
        set input [dict getdef $Projection trace {}]
        if {[info object isa object $input] && ([info object creationid $input] == [dict get $Projection id])} {
            return $input
        }
        return
    }
    method refreshProjectionName {} {
        # Follow an input rename while preserving manually named and stale results.
        # Returns: True if this projection changed its name.
        if {($Projection eq {}) || ![dict get $Projection autoname] || [my configure -stale]} {
            return false
        }
        set input [my projectionInput]
        if {($input eq {}) || ([$input path] eq [dict get $Projection path])} {
            return false
        }
        lassign [$input projectionName [dict get $Projection operation] [$source getTraces]\
                         [my configure -phaseunits]] new suffix
        $source renameTrace $name $new
        dict set Projection suffix $suffix
        dict set Projection path [$input path]
        dict set Projection autoname true
        return true
    }
    method complexFrequency {} {
        # RAW frequency coordinates can occupy complex slots in an AC file.
        return [expr {([my configure -rawplot] ne {}) && [string equal -nocase $type frequency] &&\
                              ([my configure -numtype] eq {complex})}]
    }
    property name -set {
        my CheckMetadataWritable
        if {($Projection ne {}) && [info exists name] && ($name ne $value)} {
            dict set Projection autoname false
        }
        set name $value
    }
    property type -set {
        my CheckMetadataWritable
        set type $value
    }
    property representation -set {
        my CheckMetadataWritable
        if {$value ni {default mag ph real imag db}} {
            return -code error {Representation must be default, mag, ph, real, imag or db}
        }
        if {($Projection ne {}) && ($value ne [dict get $Projection operation])} {
            return -code error {Cannot change the representation of an automatic projection}
        }
        if {($value ne {default}) && ([info exists vector] || [info exists numtype]) &&\
                    ([my configure -numtype] ne {real})} {
            return -code error {Non-default representations require real samples}
        }
        set representation $value
    }
    property numtype -get {
        if {[info exists vector]} {
            return [$vector type]
        } else {
            return $numtype
        }
    } -set {
        my CheckMetadataWritable
        if {[info exists vector]} {
            set numtype [$vector type]
        } else {
            if {($representation ne {default}) && ($value ne {real})} {
                return -code error {Non-default representations require real samples}
            }
            set numtype $value
        }
    }
    property vector -set {
        my CheckMetadataWritable
        if {($representation ne {default}) && ($value ne {}) && ([$value type] ne {real})} {
            return -code error {Non-default representations require real samples}
        }
        set vector $value
    }
    property length -get {
        if {[info exists vector]} {
            return [$vector length]
        } else {
            return $length
        }
    } -set {
        my CheckMetadataWritable
        if {[info exists vector]} {
            set length [$vector length]
        } else {
            set length $value
        }
    }
    property source -set {
        my CheckMetadataWritable
        if {($Owner ne {}) && ($value ne $source)} {
            return -code error {Cannot change the source of a registered trace}
        }
        if {![info object class $value ::spicetracesurfer::DataSource]} {
            return -code error {Source must be an object of class ::spicetracesurfer::DataSource}
        } else {
            set source $value
        }
    }
    variable FileVersions Recipe DirectInputs SavedStale
    method provenance {} {
        # Describe the calculation without evaluating its expression.
        #
        # Returns: A dictionary with kind, direct input objects (empty for deleted inputs) and optional expression.
        set inputs {}
        foreach pair $DirectInputs {
            lassign $pair input id
            if {![info object isa object $input] || [info object creationid $input] != $id} {
                set input {}
            }
            lappend inputs $input
        }
        return [dict merge $Recipe [dict create inputs $inputs]]
    }
    method SetCalculation {recipe inputs versions stale projection} {
        # Capture identities and dependencies for a new or restored trace.
        # recipe - Inert calculation description.
        # inputs - Direct trace objects or empty slots for removed inputs.
        # versions - Live source versions for transitive dependencies.
        # stale - Whether a prior reload or removal already invalidated the result.
        # projection - Projection metadata with remapped runtime identities.
        set Recipe $recipe
        set DirectInputs {}
        foreach input $inputs {
            if {$input eq {}} {
                lappend DirectInputs [list {} -1]
            } else {
                lappend DirectInputs [list $input [info object creationid $input]]
            }
        }
        set FileVersions $versions
        set SavedStale $stale
        set Projection $projection
        # Only direct file projections need a reload notification. Session restoration
        # uses this same path after remapping input identities.
        set input [my projectionInput]
        if {$input ne {} && [dict get $recipe kind] eq {projection}} {
            set file [$input configure -source]
            if {[$file configure -type] eq {file}} {
                set ProjectionRegistry [info object namespace $file]
                namespace upvar $ProjectionRegistry ProjectionResults results
                set results([self]) [info object creationid [self]]
            }
        }
    }
    variable ProjectionRegistry
    classmethod projectionVector {input operation units destination} {
        # Compute one built-in projection into fresh storage for publication or reload.
        #  input - Complex trace.
        #  operation - real, imag, mag or ph.
        #  units - Phase units, ignored for other operations.
        #  destination - Name of the new RBC vector.
        switch $operation {
            real {
                set expression {real($samples)}
            }
            imag {
                set expression {imag($samples)}
            }
            mag {
                set expression {abs($samples)}
            }
            ph {
                if {$units eq {radians}} {
                    set expression {arg($samples)}
                } else {
                    set degrees [expr {180.0 / acos(-1.0)}]
                    set expression {arg($samples) * $degrees}
                }
            }
            default {error {Unknown projection operation}}
        }
        set samples [$input getVector]
        return [rbc::vector expr -name $destination $expression]
    }
    method RefreshProjection {file} {
        # Replace samples only after computing the complete projection successfully.
        #  file - Source that just committed its new revision.
        set input [my projectionInput]
        if {$input eq {} || [$input configure -source] ne $file || [$input configure -numtype] ne {complex}} {
            return
        }
        try {
            set fresh [::spicetracesurfer::Trace projectionVector $input [dict get $Projection operation] \
                    [my configure -phaseunits] [info object namespace [self]]::#auto]
            try {
                # RBC dup also copies the source offset.
                $fresh offset [$vector offset]
                set protected [$vector readonly]
                if {$protected} {$vector readonly false}
                try {
                    $fresh dup $vector
                } finally {
                    if {$protected} {$vector readonly true}
                }
                set FileVersions [$input fileVersions]
            } finally {
                rbc::vector destroy $fresh
            }
        } on error {message} {
            # A projection error must not turn a committed file reload into a failed read.
            # Unchanged file versions keep this result stale.
            return
        }
    }
    property stale -kind readable -get {
        if {$SavedStale} {return 1}
        dict for {input version} $FileVersions {
            if {![info object isa typeof $input ::spicetracesurfer::DataSource] || ([$input fileVersion] ne $version)} {
                return 1
            }
        }
        return 0
    }
    method fileVersions {} {
        # Return the file versions used by this trace, including indirect inputs.
        #
        # Returns: Dictionary keyed by source object, independent of display names and aliases.
        if {[$source configure -type] eq {file}} {
            return [dict create $source [$source fileVersion]]
        }
        return $FileVersions
    }
    property rawplot -kind readable -get {
        if {($Owner ne {}) && ($Owner ne $source)} {
            return $Owner
        }
        return
    }
    property axisstatus -kind readable -get {
        return [my axisStatus [my configure -axis] [my configure -axisrepresentation]]
    }
    method axisStatus {x {operation {}}} {
        # Check a candidate display axis using metadata without loading RAW samples.
        #  x - Candidate trace or an empty value.
        #  operation - Optional projection of complex samples onto a real coordinate.
        #
        # Returns: The same compatibility status as the -axisstatus property.
        if {![info object isa typeof $x ::spicetracesurfer::Trace]} {
            return missing
        }
        if {[$x configure -stale]} {
            return stale
        }
        if {[catch {$x configure -numtype} numeric] || [catch {$x configure -length} nx] ||\
                    [catch {my configure -length} ny]} {
            return unknown
        }
        if {($operation ne {}) && (($numeric ne {complex}) || ($operation ni {real imag mag ph}))} {
            return representation
        }
        if {($numeric eq {complex}) && ($operation eq {}) && ![$x complexFrequency]} {
            return complex
        }
        if {$nx != $ny} {
            return lengthMismatch
        }
        return valid
    }
    variable Override OverrideId OverrideOperation OverrideUnits
    property phaseunits -kind readable -get {
        return [dict getdef $Projection phaseunits {}]
    }
    property axisphaseunits -kind readable -get {
        if {[my configure -axisrepresentation] eq {ph}} {
            return $OverrideUnits
        }
        return
    }
    property axisrepresentation -kind readable -get {
        if {([my configure -axisoverride] ne {}) && ($OverrideOperation ne {})} {
            return $OverrideOperation
        }
        set x [my configure -axis]
        if {[info object isa typeof $x ::spicetracesurfer::Trace] && [$x complexFrequency]} {
            return real
        }
        return
    }
    property axisoverride -get {
        if {[info exists Override] && [info object isa object $Override] &&
                [info object creationid $Override] == $OverrideId} {
            return $Override
        }
        return
    } -set {
        my setAxisOverride $value
    }
    method setAxisOverride {value {operation {}} {units degrees}} {
        # Validate and install the association and representation together.
        #  value - Candidate trace or empty to restore inheritance.
        #  operation - Optional real, imag, mag or ph projection.
        #  units - Capture the phase unit when the axis is chosen.
        if {($operation eq {ph}) && ($units ni {degrees radians})} {
            return -code error {Expected degrees or radians for phase units}
        }
        if {$value eq {}} {
            if {$operation ne {}} {
                return -code error {A representation requires an explicit complex axis}
            }
            unset -nocomplain Override OverrideId OverrideOperation OverrideUnits
        } else {
            set status [my axisStatus $value $operation]
            if {$status ne {valid}} {
                return -code error -errorcode [list SPICETRACESURFER AXIS $status]\
                        "Cannot use this axis for '$name' (status: $status)"
            }
            my RestoreOverride $value $operation $units
        }
    }
    method SessionAxes {} {
        # Distinguish explicit defaults from inheritance without loading RAW samples.
        set links {}
        if {[info exists axis]} {dict set links axis [my defaultAxis]}
        set override [my configure -axisoverride]
        if {$override ne {}} {
            dict set links override [list $override $OverrideOperation $OverrideUnits]
        }
        return $links
    }
    method RestoreOverride {input operation units} {
        # Reconnect a previously accepted association, including one invalidated by a later reload.
        # input - Restored trace.
        # operation - Saved projection or empty.
        # units - Saved phase units.
        if {$operation ni {{} real imag mag ph} || ($operation eq {ph} && $units ni {degrees radians})} {
            error "Invalid saved axis representation"
        }
        set Override $input
        set OverrideId [info object creationid $input]
        set OverrideOperation $operation
        set OverrideUnits $units
    }
    method defaultAxis {} {
        # Resolve the axis that would be used after clearing the display override.
        #
        # Returns: The original association, current file default or an empty value.
        if {[info exists axis] && (![info exists AxisId] || ([info object isa object $axis] &&\
                                                                     ([info object creationid $axis] == $AxisId)))} {
            return $axis
        }
        if {[info exists DefaultAxis] && ($DefaultAxis ne $name)} {
            return [$Owner getTrace $DefaultAxis]
        }
        return
    }
    property axis -get {
        set override [my configure -axisoverride]
        if {$override ne {}} {
            return $override
        }
        return [my defaultAxis]
    } -set {
        unset -nocomplain Override OverrideId OverrideOperation OverrideUnits
        my SetDefaultAxis $value
    }
    method setProjectionAxis {value} {
        # Refresh a generated trace's inherited coordinate without clearing a local override.
        #  value - Resolved coordinate trace or empty.
        if {[my configure -projection] eq {}} {
            return -code error {Only generated projections inherit a coordinate}
        }
        my SetDefaultAxis $value
    }
    method SetDefaultAxis {value} {
        # Store the default separately from any user selection.
        #  value - Axis association, possibly empty.
        set axis $value
        unset -nocomplain AxisId
        if {[info object isa typeof $axis ::spicetracesurfer::Trace]} {
            set AxisId [info object creationid $axis]
        }
    }
    variable DefaultAxis AxisId
    variable name type numtype representation length vector source axis
    variable FileLocked Owner
    method CheckMetadataWritable {} {
        # Rejects public metadata or membership changes after file data is sealed.
        #
        # Returns: Nothing on success.
        if {[info exists FileLocked] && $FileLocked} {
            return -code error {File-backed metadata is locked}
        }
    }
    method destroy {} {
        # Destroys an editable object. Locked file children are disposed by their source.
        #
        # Returns: Nothing.
        if {$Owner ne {}} {
            $source checkNotInUse
        }
        my CheckMetadataWritable
        next
    }
    method disposeOwned {} {
        # Allows the owning source or collection to release this object despite file protection.
        #
        # Owner protocol: validates the actual TclOO caller before bypassing the public destroy lock.
        # Returns: Nothing.
        if {[catch {self caller} caller] || (([lindex $caller 1] ne $source) && ([lindex $caller 1] ne $Owner))} {
            return -code error {Only the owning object may dispose this object}
        }
        set FileLocked 0
        my destroy
    }
    constructor {args} {
        # Constructs a waveform descriptor, optionally taking ownership of an existing vector.
        # name - Local trace name.
        # type - Physical data type, for example voltage or time.
        # source - Owning DataSource object.
        # -vector - vectorName: Optional existing RBC vector whose ownership is assigned to the trace.
        # -representation - kind: Sample interpretation, initially `default`.
        # -projection - Internal origin and naming metadata for a projected result.
        # -recipe - Inert provenance metadata supplied by the evaluator.
        # -inputs - traces: Input trace objects whose file versions are captured for this calculation.
        #
        # The constructor validates the source through its setter. Registration with a source or plot is a separate
        # operation performed by that owner's addTrace method.
        # Synopsis: name type source ?-vector vectorName? ?-inputs traces? ?-representation kind?
        # Returns: The new Trace object command.
        set Owner {}
        set arguments [argparse -inline  {
            name
            type
            source
            -vector=
            {-inputs= -type list -default {}}
            {-projection= -default {}}
            {-recipe= -default {kind snapshot}}
            {-representation= -default default}
        }]
        set Projection [dict get $arguments projection]
        # Validate the representation before the constructor can take ownership of a vector.
        my configure -representation [dict get $arguments representation]
        dict unset arguments representation
        dict unset arguments projection
        set versions {}
        foreach input [dict get $arguments inputs] {
            if {[$input configure -stale]} {
                return -code error -errorcode {SPICETRACESURFER TRACE STALE}\
                        "Calculation '[$input configure -name]' is stale"
            }
            set versions [dict merge $versions [$input fileVersions]]
        }
        my SetCalculation [dict get $arguments recipe] [dict get $arguments inputs] $versions 0 $Projection
        dict unset arguments recipe
        dict unset arguments inputs
        dict for {elName elValue} $arguments {
            my configure -$elName $elValue
        }
    }
    destructor {
        # Destroys the assigned vector when its property exists and is nonempty.
        #
        # Returns: Nothing.
        if {[info exists ProjectionRegistry] && [namespace exists $ProjectionRegistry]} {
            namespace upvar $ProjectionRegistry ProjectionResults results
            unset -nocomplain results([self])
        }
        if {[info exists vector]} {
            if {$vector ne {}} {
                rbc::vector destroy $vector
            }
        }
    }
    method sealFileData {} {
        # Protects metadata and already loaded vector data using RBC readonly.
        #
        # Returns: Nothing.
        if {[info exists vector] && ($vector ne {})} {
            $vector readonly true
        }
        set FileLocked 1
    }
    method getOwner {} {
        # Returns the registered collection owner without exposing object variables.
        #
        # Returns: A DataSource or RawPlot command, or an empty string when unattached.
        return $Owner
    }
    method attachTo {owner} {
        # Registers this trace through an owner's public collection interface.
        # owner - DataSource or RawPlot that should own this trace.
        #
        # Delegates to addTrace so ownership and collection membership change together. Duplicate names,
        # conflicting owners and locked collections are rejected; existing identical membership is a no-op.
        # Returns: This Trace object.
        if {![info object isa typeof $owner ::spicetracesurfer::DataSource] &&\
                    ![info object isa typeof $owner ::spicetracesurfer::RawPlot]} {
            return -code error {Owner must be a DataSource or RawPlot}
        }
        $owner addTrace [self]
        return [self]
    }
    method registerOwner {owner} {
        # Accepts ownership as part of the owner's registration operation.
        # owner - DataSource or RawPlot registering this trace.
        #
        # Owner protocol: only that owner's RegisterTrace method may call this operation. Public callers
        # should use attachTo or owner addTrace, which also maintain the collection dictionary.
        # Returns: Nothing. An already assigned different owner is rejected without mutation.
        if {[catch {self caller} caller] || ([lindex $caller 1] ne $owner) || ([lindex $caller 2] ne {RegisterTrace})} {
            return -code error {Ownership must be assigned through addTrace or attachTo}
        }
        if {($Owner ne {}) && ($Owner ne $owner)} {
            return -code error {Trace is already registered with another owner}
        }
        if {[info object isa typeof $owner ::spicetracesurfer::DataSource]} {
            set ownerSource $owner
        } elseif {[info object isa typeof $owner ::spicetracesurfer::RawPlot]} {
            set ownerSource [$owner configure -source]
        } else {
            return -code error {Owner must be a DataSource or RawPlot}
        }
        if {$ownerSource ne $source} {
            return -code error {Trace belongs to a different data source}
        }
        set Owner $owner
    }
    classmethod findByVector {vector} {
        # Find the trace assigned to one RBC vector without loading RAW samples.
        # vector - Fully qualified vector command name.
        #
        # Returns: The trace object, or an empty string for an empty or unknown name.
        if {$vector eq {}} {
            return
        }
        return [dict getdef [my vectorOwners $vector] $vector {}]
    }
    classmethod vectorOwners {{only {}}} {
        # Build a temporary index of assigned vectors across traces and their subclasses.
        # only - Optional fully qualified vector name to stop at the first match.
        #
        # Includes unattached traces. Discard the snapshot after use because a reload or
        # ownership transfer can replace a vector. Unloaded traces have no entry.
        # Returns: Dictionary mapping vector command names to trace objects.
        set owners [dict create]
        set classes [list ::spicetracesurfer::Trace]
        set visited [dict create]
        for {set i 0} {$i < [llength $classes]} {incr i} {
            set class [lindex $classes $i]
            if {[dict exists $visited $class]} {
                continue
            }
            dict set visited $class 1
            lappend classes {*}[info class subclasses $class]
            foreach object [info class instances $class] {
                set vector [$object getLoadedVector]
                if {$vector eq {}} {
                    continue
                }
                if {$only eq {}} {
                    dict set owners $vector $object
                } elseif {$vector eq $only} {
                    return [dict create $vector $object]
                }
            }
        }
        return $owners
    }
    method getLoadedVector {} {
        # Inspects assigned vector storage without triggering lazy loading.
        #
        # Returns: The current vector command, or an empty string when none is assigned.
        if {[info exists vector]} {
            return $vector
        }
        return
    }
    method updateFrom {replacement} {
        # Updates this trace from a staged metadata record without public metadata setters.
        # replacement - Trace type, optional readonly vector, and length and numtype for RAW traces.
        #
        # Owner protocol: only a method of this trace's DataSource may invoke it.
        # Preserves this object and any explicit axis association. Same-type vectors are
        # copied in place; different types transfer the staged vector into this object's namespace and
        # destroy the old vector. An unloaded replacement keeps an unloaded destination lazy.
        # Returns: Nothing. Copy failures restore readonly protection but do not undo prior source updates.
        if {[catch {self caller} caller] || ([lindex $caller 1] ne $source)} {
            return -code error {Only the owning DataSource may update trace data}
        }
        if {[dict exists $replacement vector]} {
            set incoming [dict get $replacement vector]
            if {[info exists vector] && ($vector ne {}) && ([$vector type] eq [$incoming type])} {
                $vector readonly false
                try {
                    $incoming dup $vector
                } finally {
                    $vector readonly true
                }
            } else {
                # Staging namespace serials are unique for this source across repeated reloads.
                set suffix [namespace tail [namespace qualifiers $incoming]]_[namespace tail $incoming]
                # Do not retain an array mapping in the namespace that staging will delete.
                $incoming variable {}
                set adopted [rbc::vector rename $incoming [info object namespace [self]]::reload_$suffix]
                set previous {}
                if {[info exists vector]} {
                    set previous $vector
                }
                set vector $adopted
                if {$previous ne {}} {
                    rbc::vector destroy $previous
                }
            }
        }
        if {[dict exists $replacement defaultAxis]} {
            set DefaultAxis [dict get $replacement defaultAxis]
        }
        set type [dict get $replacement type]
        if {[dict exists $replacement length]} {
            set length [dict get $replacement length]
            set numtype [dict get $replacement numtype]
        } else {
            unset -nocomplain numtype length
        }
    }
    method getVector {} {
        # Returns the assigned vector, lazily loading RAW samples when it is unset.
        #
        # Lazy loading requires a source and rawplot with a valid reader index. The resulting vector name is cached in
        # the vector property. CSV and calculated traces return their already assigned vector directly; this method does
        # not copy its data.
        # Returns: The RBC vector command name.
        if {[info exists vector]} {
            return [my configure -vector]
        } else {
            set loaded [$source readRawVector [[my configure -rawplot] configure -index] $name\
                                [info object namespace [self]]]
            try {
                if {[info exists FileLocked] && $FileLocked} {
                    $loaded readonly true
                }
            } on error {message options} {
                rbc::vector destroy $loaded
                return -options $options $message
            }
            set vector $loaded
            return $vector
        }
    }
}

# Session evaluator. Sources are borrowed; result traces belong to ResultSource.
oo::configurable create ::spicetracesurfer::Evaluator {
    classmethod _ruffClassHook {} {
        # Supplies class and property documentation to Ruff.
        #
        # Returns: Ruff class metadata dictionary.
        return {
            preamble {
                Persistent calculation session with explicitly attached, borrowed DataSource objects.

                The supplied result source must have type calculation. It is automatically attached as results, or the
                alias specified by -resultalias. Aliases are literal strings, remain stable when source display names
                change, and must be nonempty and unique. The trace resolver consults only attached sources. Separate
                arguments permit filenames and trace names containing dots, spaces and parentheses.

                ```tcl
                set calculations [::spicetracesurfer::DataSource new derived calculation]
                set evaluator [::spicetracesurfer::Evaluator new -resultsource $calculations]
                $evaluator attach $rawSource -name simulation
                $evaluator evaluate {
                    set scale 1000
                    derive output_mV {
                        $scale * [trace simulation plot0 {v(out)}]
                    } -type voltage
                    derive magnitude {abs([trace results output_mV])}
                }
                set resultVector [[$calculations getTrace magnitude] getVector]
                ```

                #### Execution environment
                User variables and helper procedures persist in a child namespace of the evaluator object namespace.
                The commands `trace`, `derive` and `publish` are aliases to evaluator methods. RBC substitutions execute
                in the script namespace, allowing session variables, helper procedures and trace lookups in expressions.
                Separate evaluator objects have separate script namespaces. This is organisation for trusted scripts,
                not a security sandbox: fully qualified Tcl commands can access other application state.

                #### Evaluation errors and reset
                Evaluation errors propagate with their Tcl error options and stack trace. Variables, helper procedures
                and completed results remain available for inspection and continued work; an error does not reset the
                session. The busy state is cleared on every exit. During evaluation, nested evaluate, reset, destroy,
                attach and detach calls are rejected. `trace`, `derive` and `publish` remain available to the running
                script.

                `$evaluator reset` explicitly replaces the script namespace, restoring built-in aliases and configured
                imports. Attached sources, published calculation traces, configuration and the result-vector name
                counter survive. Variables, procedures, extra imports and temporary vector commands in the old script
                namespace are removed. The replacement is fully initialized first; import failure leaves the old
                environment intact.  Reset also rejects reentrant lifecycle changes while deleting the old
                environment. Arbitrary after callbacks and resources created outside the script namespace are not
                tracked or canceled. These guards prevent overlapping operations; they do not interrupt a long-running
                script or keep the GUI responsive.

                #### Preloaded commands
                The spicetracesurfer package loads tclmeasure. By default each evaluator imports its exported
                `::tclmeasure::measure` command as `measure` in the script namespace. Imports persist across evaluate
                calls and are local to that evaluator; loaded packages and their package-level state remain shared.
                Destroying the evaluator removes imports without deleting the original extension commands.

                The constructor's `-imports` option replaces the default with a list of explicit fully qualified
                exported command names. Use `-imports {}` for no imports. Packages must already be loaded; the
                evaluator does not infer package names or load packages from command names. Wildcards, missing or
                unexported commands, duplicate short names and collisions with `trace`, `derive` or `publish` are
                errors. The measure command is wrapped by the evaluator for cooperative checkpoints; other commands
                use ordinary namespace imports. Imports never use `-force`. The read-only `-imports` property reports
                the configured list.

                With a vector-enabled build of tclmeasure, a script can measure real trace vectors directly:

                ```tcl
                $evaluator evaluate {
                    measure -xname [trace simulation plot0 time] -avg [list -vec [trace simulation plot0 {v(out)}]]
                }
                ```

                This reads the vectors without converting samples to lists or changing their protection. Direct
                vector input requires tclmeasure built with `--with-rbc`; complex input is not supported by measure.

                #### Asynchronous evaluation
                `evaluateAsync` schedules a coroutine on this interpreter's event loop; it does not use threads. Calls
                to `trace`, `derive`, `publish` and the wrapped `tclmeasure` measure yield automatically at outer
                command boundaries when `-timeslice` expires. No yield occurs during ownership changes or nested native
                expression substitutions. Pure Tcl loops without these commands and long native operations still block
                the GUI. The event loop must run (Tk main loop, or vwait in headless tests).

                Use `-oncomplete {command prefix}` to receive the result and `-onerror {command prefix}` to receive a
                message and Tcl options dictionary. Callbacks execute globally after the evaluator becomes idle.
                Without `-onerror`, failures are background errors. `cancel` requests normal error unwinding at the
                next checkpoint, with error code `SPICETRACESURFER EVALUATOR CANCELLED`. Published results and script
                state survive errors and cancellation. No automatic reset occurs. External direct calls to predefined
                evaluator commands are rejected while an async job is active; scripts continue using those commands
                normally.

                Attached sources (including results) are borrowed until completion. Source reload and destruction and
                registered child destruction are blocked. Borrows do not protect against deliberate vector destruction,
                readonly removal or namespace manipulation. Multiple evaluators can borrow a source concurrently.

                Run `derive -help` or `publish -help` in the evaluator namespace to print the available
                parameters, switches and defaults without creating a trace or transferring a vector.
                Only a sole `-help` argument requests help.

                #### X axes
                In a RAW plot the first variable supplies the default X trace for its siblings. In CSV input the
                first column serves the same purpose. The first trace itself has an empty axis. File reload follows
                the new column order for defaults. An explicit override stays attached to a matching
                trace. If it disappears, the current file default applies.

                Both `derive` and `publish` accept `-axis` as a Tcl list: `{traceName}` within the result source,
                `{alias traceName}` for a source, or `{alias plotName traceName}` for a RAW plot. Use list to preserve
                literal names containing spaces. An explicit path must resolve at publication. The result stores
                the `Trace` object, and querying its `-axis` returns empty if that object has been destroyed.
                An explicit `-axis {}` disables automatic assignment for this result.

                Without `-axis`, `derive` observes successful trace calls made while evaluating its expression,
                including calls from helper procedures. A single distinct live input axis is inherited. Conflicting
                axes leave the result unassigned, even with a configured default. Inputs without a trace axis
                contribute no candidate. Each nested derive tracks its own expression independently.

                Configure `-defaultaxis` once to supply a fallback when derive observes no axis or publish receives
                a vector directly. The default is a trace path resolved in this evaluator. An unavailable default
                leaves the result unassigned. Automatic assignment requires a known axis length equal to the result
                length. Direct vector reads supply no trace lookup evidence. Specify `-axis` explicitly for operations
                that change the independent variable, such as an FFT, even when the output length is unchanged.

                ```tcl
                $evaluator configure -defaultaxis {simulation plot0 time}
                $evaluator evaluate {
                    derive mv {1000 * [trace simulation plot0 v(out)]}
                    publish filtered $filteredVector
                    derive scalar {1} -axis {}
                }
                ```

                #### Calculation inputs and display axes

                Every successful `trace` lookup inside the expression contributes its file dependencies,
                even when the result has an explicit axis or no axis. Only expression inputs propagate to
                later calculations. The inferred, explicit or default axis is a live association. Changing
                it never clears or sets `-stale`. Reading the axis itself in an expression, for example
                `derive dt {[trace simulation plot0 time] * 1000}`, makes it a calculation input as well.

                A published vector has no recorded expression inputs. An axis supplied to `publish` can
                change independently. Query `-axisstatus` again after reload or reassignment. A result
                with an unusable axis can still supply its samples to another expression if it is current.

                #### Results and ownership
                The calculation source owns published traces and vectors. The evaluator borrows sources and never
                destroys them. Destroying the evaluator removes its script namespace, aliases and user procedures;
                published results survive. Destroying the calculation source destroys its traces and their vectors.
                Lookups validate source liveness; external renaming of source object commands is not tracked.

                Automatic numeric typing requires RBC's named expression result API, added in rbc-tk9 commit 8c1713e.
                The evaluator evaluates each expression once without converting its result through a Tcl list.
                Complex inputs can produce real results, such as abs of a complex vector. Explicit real and complex
                modes remain available. The physical `-type` option is independent of numeric type.

                #### Sample representation

                Use `-representation` on `derive` or `publish` to describe an already computed result.
                The default is `default` for both real and complex vectors. Other choices require real samples.
                Use `mag` for linear magnitude, `ph` for phase in degrees, `real` or `imag` for a component
                and `db` for decibels. The evaluator neither infers representation from an expression nor
                applies the indicated operation. A manually labelled result has no projection metadata.

                ```tcl
                $evaluator evaluate {
                    derive z {{3 4}} -type voltage
                    derive amplitude {abs([trace results z])} -type voltage -representation mag
                    set v [rbc::vector create #auto -variable {}]
                    $v set {53.130102}
                    publish angle $v -type voltage -representation ph
                }
                ```

                #### Automatic projections

                The evaluator registers results through `derive`, `publish` and the `projection` method.
                Use `$evaluator projection $input $operation` with `real`, `imag`, `mag` or `ph` to
                obtain one real result. Magnitude is linear. Phase defaults to degrees.
                Use `$evaluator projection $input ph radians` for an independent radian result.
                Each calculation captures its input file versions. Use `$evaluator coordinate $trace`
                to obtain the real coordinate for a waveform. The evaluator shares projections by
                operation, input identity and phase units. Changing the coordinate leaves the sample vector intact.

                Temporary user vectors remain unregistered. Publication moves the vector into the calculation source's
                namespace without copying samples, and removes any mapped array association. The old command name
                becomes invalid; retrieve the new command through the returned trace's getVector method.

                Result names must be nonempty and unique. Failed evaluation does not register its result trace and
                cleans up its uncommitted destination. User-script side effects, including successful nested derives,
                are not rolled back. Supplying a vector already assigned to any existing `Trace` is rejected.
            }
            propertydescriptions {
                -imports {
                    Read-only list of explicitly imported exported commands. Defaults to ::tclmeasure::measure.
                    Set only at construction; an empty list disables imports.
                }
                -resultsource {
                    Read-only supplied DataSource with type calculation. Owns result traces and vectors; borrowed by
                    the evaluator.
                }
                -defaultaxis {
                    Fallback X trace path for derive and publish. Set after attaching the source. An empty list clears
                    it.
                }
                -resultalias {
                    Read-only alias under which the result source is attached. Defaults to results and cannot be
                    detached.
                }
            }
        }
    }
    variable ArchiveStorage
    method SessionStorage {{mode {}}} {
        # Remember the storage policy of a restored model or a successful GUI save.
        # mode - Optional validated archive storage mode.
        if {$mode ne {}} {set ArchiveStorage $mode}
        if {[info exists ArchiveStorage]} {return $ArchiveStorage}
        return linked
    }
    method RestoreDefaultAxis {path} {
        # Restore a previously accepted path even if its trace has since been removed.
        # path - Saved evaluator-relative trace path, resolved on demand by ResultAxis.
        if {[llength $path] > 3} {error "Invalid saved default axis path"}
        set defaultaxis $path
    }
    property defaultaxis -set {
        my ResolveAxis $value
        set defaultaxis $value
    }
    property resultsource -kind readable -get {
        return $ResultSource
    }
    property resultalias -kind readable -get {
        return $ResultAlias
    }
    property imports -kind readable -get {
        return $Imports
    }
    variable Sources ResultSource ResultAlias ScriptNamespace Serial Imports Busy NamespaceSerial Async JobSerial\
            NativeDepth DeriveInputs defaultaxis
    constructor {args} {
        # Creates a persistent script environment borrowing a calculation source.
        # -resultsource - source: Required live DataSource of type calculation; borrowed by the evaluator.
        # -resultalias - alias: Nonempty source lookup alias for results; defaults to results.
        # -imports - commands: Explicit fully qualified exported commands; defaults to ::tclmeasure::measure.
        #
        # Validates and automatically attaches the result source, then installs trace, derive and publish aliases in a
        # child namespace of the evaluator object namespace, followed by imports from already loaded packages.
        # Import errors fail construction and remove the partial script namespace without destroying borrowed sources.
        # Synopsis: -resultsource source ?-resultalias alias? ?-imports commands?
        # Returns: The new Evaluator object command.
        set arguments [argparse -inline {
            -resultsource=
            {-resultalias= -default results}
            {-imports= -default {::tclmeasure::measure ::rbc::vector}}
        }]
        set Async {}
        set JobSerial 0
        set NativeDepth 0
        set defaultaxis {}
        set Busy {}
        set NamespaceSerial 0
        set Sources {}
        set Serial 0
        set ResultSource [dict get $arguments resultsource]
        set ResultAlias [dict get $arguments resultalias]
        set Imports [dict get $arguments imports]
        my CheckResultSource
        my attach $ResultSource -name $ResultAlias
        set ScriptNamespace [my CreateScriptNamespace]
    }

    method CheckIdle {operation} {
        # Rejects operations that would replace or mutate an active evaluator environment.
        # operation - Operation name included in the error message.
        #
        # Internal method. Call before setting a busy state or entering the finally block that clears it.
        # Returns: Nothing when idle; a structured busy error otherwise.
        if {$Busy ne {}} {
            return -code error -errorcode {SPICETRACESURFER EVALUATOR BUSY} "Cannot $operation while evaluator is $Busy"
        }
    }
    method destroy {} {
        # Destroys an idle evaluator's script environment without destroying borrowed sources or results.
        #
        # Returns: Nothing. Destruction is rejected during evaluation and reset.
        my CheckIdle destroy
        set Busy destroying
        next
    }
    method CreateScriptNamespace {} {
        # Builds a fresh script namespace with evaluator aliases and configured extension imports.
        #
        # Internal method shared by construction and reset. Does not change the active ScriptNamespace.
        # On initialization failure the candidate is removed and the previous environment remains active.
        # Returns: The new fully qualified namespace, owned by the evaluator.
        while {1} {
            set candidate [info object namespace [self]]::script[incr NamespaceSerial]
            if {![namespace exists $candidate]} {
                break
            }
        }
        namespace eval $candidate {}
        try {
            foreach command {trace derive publish} {
                interp alias {} ${candidate}::$command {} [self] $command
            }
            my ImportCommands $candidate
            return $candidate
        } on error {message options} {
            namespace delete $candidate
            return -options $options $message
        }
    }
    method reset {} {
        # Replaces the scripting environment while retaining attachments, configuration and published results.
        #
        # Removes script variables, helper procedures, user-added imports and commands residing in the old
        # namespace, including temporary vectors. Restores evaluator aliases and configured imports. The result
        # vector-name counter is preserved. Initialization failure preserves the old environment. Arbitrary
        # after callbacks and resources created outside the script namespace are not tracked or canceled.
        # Returns: This Evaluator object. Reset is rejected while evaluating or already resetting.
        my CheckIdle reset
        set Busy resetting
        try {
            set replacement [my CreateScriptNamespace]
            set previous $ScriptNamespace
            set ScriptNamespace $replacement
            namespace delete $previous
            return [self]
        } finally {
            set Busy {}
        }
    }
    method ImportCommands {target} {
        # Imports the configured exported commands into a prepared script namespace.
        # target - Fully qualified destination namespace created by CreateScriptNamespace.
        #
        # Internal initialization helper. Requires literal fully qualified names and checks local name collisions
        # before importing. Uses namespace import without -force, then verifies an import actually occurred:
        # Tcl silently ignores existing commands that are not exported by their namespace.
        # Returns: Nothing. An invalid import aborts construction or replacement environment preparation.
        set names [dict create trace 1 derive 1 publish 1]
        foreach command $Imports {
            if {![string match ::* $command] || [regexp {[*?\[\]]} $command]} {
                return -code error "Import must be an explicit fully qualified command name: '$command'"
            }
            if {[namespace which -command $command] eq {}} {
                return -code error "Import command '$command' does not exist; load its package first"
            }
            set tail [namespace tail $command]
            if {[dict exists $names $tail]} {
                return -code error "Import name '$tail' conflicts with an evaluator command or another import"
            }
            dict set names $tail 1
            namespace eval $target [list ::namespace import $command]
            if {[namespace which -command ${target}::$tail] eq {}} {
                return -code error "Import command '$command' is not exported by its namespace"
            }
            if {$command eq {::tclmeasure::measure}} {
                rename ${target}::measure {}
                interp alias {} ${target}::measure {} [self] measure
            }
        }
    }
    method CheckSource {source} {
        # Checks that a source is a live DataSource object or subclass instance.
        # source - Object command to validate.
        #
        # Internal method. Invalid or destroyed objects raise an error.
        # Returns: Nothing on success.
        if {![info object isa typeof $source ::spicetracesurfer::DataSource]} {
            return -code error {Source must be a live spicetracesurfer::DataSource object}
        }
    }
    method CheckResultSource {} {
        # Checks that the borrowed result source is live and has type calculation.
        #
        # Internal method. Used before creating or publishing result data.
        # Returns: Nothing on success.
        my CheckSource $ResultSource
        if {[$ResultSource configure -type] ne {calculation}} {
            return -code error {Result source must have type calculation}
        }
    }
    method attach {args} {
        # Attaches a borrowed source under a stable evaluator-local alias.
        # source - Live DataSource object to borrow.
        # -name - alias: Optional attachment alias; defaults to the source's current name.
        #
        # Defaults to the source's current name. Empty or already attached aliases are rejected. No data is copied or
        # loaded, and changing the source name later does not change this alias. Requires an idle evaluator.
        # Synopsis: source ?-name alias?
        # Returns: The attachment alias.
        my CheckIdle attach
        set arguments [argparse -inline -pfirst {
            source
            -name=
        }]
        my CheckSource [dict get $arguments source]
        set alias [[dict get $arguments source] configure -name]
        if {[dict exists $arguments name]} {
             set alias [dict get $arguments name]
        }
        if {$alias eq {}} {
            return -code error {Source alias must not be empty}
        }
        if {[dict exists $Sources $alias]} {
            return -code error "Source alias '$alias' is already attached"
        }
        dict set Sources $alias [dict get $arguments source]
        return $alias
    }
    method detach {alias} {
        # Removes an attachment without destroying its source.
        # alias - Attached source alias.
        #
        # The designated result alias cannot be detached. Unknown aliases raise an error. Requires an idle evaluator.
        # Returns: No public result.
        my CheckIdle detach
        if {$alias eq $ResultAlias} {
            return -code error {Cannot detach the result source alias}
        }
        if {![dict exists $Sources $alias]} {
            return -code error "Source alias '$alias' is not attached"
        }
        dict unset Sources $alias
    }
    method getSources {} {
        # Returns a snapshot of the source attachment registry.
        #
        # The returned objects are borrowed references, not copies or newly owned objects.
        # Returns: Dictionary mapping evaluator aliases to DataSource objects.
        return $Sources
    }
    method evaluate {script} {
        # Evaluates a Tcl script in the persistent session namespace.
        # script - Tcl script to execute.
        #
        # Variables and helper procedures survive subsequent calls. The trace, derive and publish commands forward to
        # this evaluator's methods. Errors propagate; earlier script side effects are not rolled back. Execution is
        # synchronous in the application's interpreter.
        # Errors preserve script definitions and completed results. The busy guard is cleared for every completion
        # code; reset, destroy, attachment changes and nested evaluate calls are rejected until evaluation returns.
        # Returns: The script result, subject to normal Tcl completion semantics.
        my CheckIdle evaluate
        set Busy evaluating
        try {
            namespace eval $ScriptNamespace $script
        } finally {
            set Busy {}
        }
    }
    method measure {args} {
        # Invokes tclmeasure with automatic async checkpoints in the evaluator script namespace.
        # measurementArguments - Options accepted by ::tclmeasure::measure, forwarded unchanged.
        #
        # Direct vector names and caller namespace resolution are preserved. No sample lists are created here.
        # Synopsis: ?measurementArguments ...?
        # Returns: The measurement result.
        return [my RunCommand measure $args]
    }
    method RunCommand {command arguments} {
        # Runs one predefined operation with checkpoints only at outermost command boundaries.
        # command - trace, derive, publish or measure.
        # arguments - Argument list forwarded to the implementation.
        #
        # Nested calls, including RBC expression substitutions, never yield across a native C evaluation stack.
        # External callbacks cannot use this evaluator's commands while its async coroutine is suspended.
        # Returns: The operation result; errors propagate after restoring nesting depth.
        if {($Busy eq {asynchronous}) && ([info coroutine] ne [dict get $Async coroutine])} {
            return -code error -errorcode {SPICETRACESURFER EVALUATOR BUSY}\
                    {Async evaluator commands belong to its running job}
        }
        if {$NativeDepth == 0} {
            my Checkpoint
        }
        incr NativeDepth
        try {
            switch -- $command {
                trace {
                    set result [my TraceImpl {*}$arguments]
                }
                derive {
                    set result [my DeriveImpl {*}$arguments]
                }
                publish {
                    set result [my PublishImpl {*}$arguments]
                }
                measure {
                    set result [namespace eval $ScriptNamespace [list ::tclmeasure::measure {*}$arguments]]
                }
            }
        } finally {
            incr NativeDepth -1
        }
        if {$NativeDepth == 0} {
            my Checkpoint
        }
        return $result
    }
    method evaluateAsync {args} {
        # Schedules a cooperative evaluation and returns before executing the script.
        # script - Tcl script evaluated in the persistent session namespace.
        # -oncomplete - commandPrefix: Global callback receiving the script result; defaults to no callback.
        # -onerror - commandPrefix: Global callback receiving message and Tcl options; defaults to background error.
        # -timeslice - milliseconds: Nonnegative checkpoint time budget; defaults to 10. Zero yields every checkpoint.
        #
        # Callbacks run after busy state and source borrows are released. Callback errors become background errors.
        # Automatic checkpoints exist only in trace, derive, publish and wrapped measure. Long native commands and loops
        # without these calls still block. Reset, destruction and attachment changes remain blocked while suspended.
        # Synopsis: script ?-oncomplete commandPrefix? ?-onerror commandPrefix? ?-timeslice milliseconds?
        # Returns: A monotonically increasing job number local to this evaluator.
        my CheckIdle evaluateAsync
        set arguments [argparse -inline -pfirst {
            script
            {-oncomplete= -default {}}
            {-onerror= -default {}}
            {-timeslice= -default 10}
        }]
        set budget [dict get $arguments timeslice]
        if {![string is integer -strict $budget] || ($budget < 0)} {
            return -code error {Async timeslice must be a nonnegative integer}
        }
        foreach option {oncomplete onerror} {
            llength [dict get $arguments $option]
        }
        set id [incr JobSerial]
        set Async [dict create id $id coroutine [info object namespace [self]]::job$id timer {} cancel 0\
                           started 0 budget $budget last 0 script [dict get $arguments script] sources {}\
                           oncomplete [dict get $arguments oncomplete] onerror [dict get $arguments onerror]]
        set Busy asynchronous
        try {
            foreach source [lsort -unique [dict values $Sources]] {
                my CheckSource $source
                $source beginUse [self]
                dict lappend Async sources $source
            }
            dict set Async timer [after 0 [namespace code [list my ResumeAsync $id]]]
        } on error {message options} {
            my ReleaseAsync
            return -options $options $message
        }
        return $id
    }
    method cancel {} {
        # Requests cancellation of the active asynchronous evaluation.
        #
        # Cancellation is observed at the next checkpoint or before script start. It raises an error in the
        # coroutine so finally blocks execute; completed work remains. It cannot interrupt a native operation.
        # Returns: One if a job is active, otherwise zero.
        if {$Busy ne {asynchronous}} {
            return 0
        }
        dict set Async cancel 1
        return 1
    }
    method CheckCancellation {} {
        # Raises a sticky cancellation error in the running async job when requested.
        #
        # Returns: Nothing unless cancellation was requested.
        if {[dict get $Async cancel]} {
            return -code error -errorcode {SPICETRACESURFER EVALUATOR CANCELLED} {Evaluation cancelled}
        }
    }
    method Checkpoint {} {
        # Suspends the evaluator coroutine at a consistent outer command boundary when its budget expires.
        #
        # Synchronous evaluation is unaffected. The resume callback, rather than yield itself, returns control
        # to the event loop and schedules the next interval. No callbacks or timers are created here.
        # Returns: Nothing after resumption; cancellation raises an error and unwinds normally.
        if {$Busy ne {asynchronous}} {
            return
        }
        my CheckCancellation
        if {([clock clicks -milliseconds] - [dict get $Async last]) >= [dict get $Async budget]} {
            yield
            my CheckCancellation
        }
    }
    method AsyncBody {script} {
        # Executes the script inside the job coroutine with normal Tcl method return semantics.
        # script - User script.
        #
        # Returns: Script result; script errors and cancellation propagate to ResumeAsync.
        my CheckCancellation
        namespace eval $ScriptNamespace $script
    }
    method ResumeAsync {id} {
        # Starts or resumes one coroutine interval from a scheduled event-loop callback.
        # id - Job generation; obsolete callbacks are ignored.
        #
        # Releases all lifecycle guards before notifying completion. A 1 ms timer between intervals allows
        # other events to run. Raw user yield also suspends, but only predefined checkpoints check cancellation.
        # Returns: Nothing; unhandled job errors and callback errors follow Tcl background-error handling.
        if {($Busy ne {asynchronous}) || ([dict get $Async id] != $id)} {
            return
        }
        dict set Async timer {}
        dict set Async last [clock clicks -milliseconds]
        set coroutine [dict get $Async coroutine]
        set code [catch {
            if {![dict get $Async started]} {
                dict set Async started 1
                coroutine $coroutine {*}[namespace code [list my AsyncBody [dict get $Async script]]]
            } else {
                $coroutine
            }
        } result options]
        if {!$code && ([namespace which -command $coroutine] ne {})} {
            dict set Async timer [after 1 [namespace code [list my ResumeAsync $id]]]
            return
        }
        if {!$code && [dict get $Async cancel]} {
            set code [catch {my CheckCancellation} result options]
        }
        if {$code} {
            set callback [dict get $Async onerror]
        } else {
            set callback [dict get $Async oncomplete]
        }
        my ReleaseAsync
        if {$callback ne {}} {
            if {$code} {
                uplevel #0 [list {*}$callback $result $options]
            } else {
                uplevel #0 [list {*}$callback $result]
            }
        } elseif {$code} {
            return -options $options $result
        }
    }
    method ReleaseAsync {} {
        # Cancels the pending resume timer and releases every acquired source borrow.
        #
        # Internal finalization for startup errors and completed jobs. The coroutine has already finished.
        # Returns: Nothing. Busy state is cleared before application callbacks run.
        set timer [dict get $Async timer]
        if {$timer ne {}} {
            after cancel $timer
        }
        foreach source [dict get $Async sources] {
            $source endUse [self]
        }
        set Async {}
        set Busy {}
    }
    method trace {args} {
        # Resolves an attached waveform and returns its vector.
        # alias - Evaluator-local alias of an attached source.
        # plotname - Optional RAW plot name; omit for directly owned traces.
        # tracename - Local trace name within the source or selected plot.
        #
        # With two arguments, looks up a directly owned trace. With three, looks within a RAW plot. Rejects unattached
        # or destroyed sources. Missing names raise lookup errors. Calling the trace's getVector method can trigger lazy
        # RAW loading. Names are separate literal arguments.
        # Synopsis: alias tracename
        # Synopsis: alias plotname tracename
        # Returns: The resolved RBC vector command name.
        return [my RunCommand trace $args]
    }
    method TraceImpl {args} {
        # Read a trace vector and remember the contributing trace and axis during derivation.
        #  args - Source alias, optional RAW plot name and local trace name.
        #
        # Returns: The RBC vector command, loading samples if necessary.
        set object [my ResolveTrace {*}$args]
        set vector [$object getVector]
        if {[info exists DeriveInputs]} {
            dict set DeriveInputs traces $object 1
            set axis [$object configure -axis]
            if {[info object isa typeof $axis ::spicetracesurfer::Trace]} {
                dict set DeriveInputs axes [info object creationid $axis] $axis
            }
        }
        return $vector
    }
    method ResolveTrace {args} {
        # Resolves the same literal path as trace, without reading samples.
        #  args - Source alias, optional RAW plot name and local trace name.
        #
        # Returns: The matching Trace object.
        set arguments [argparse -inline {
            alias
            {plotname -optional}
            tracename
        }]
        if {![dict exists $Sources [dict get $arguments alias]]} {
            return -code error "Source alias '[dict get $arguments alias]' is not attached"
        }
        set source [dict get $Sources [dict get $arguments alias]]
        my CheckSource $source
        if {![dict exists $arguments plotname]} {
            set object [$source getTrace [dict get $arguments tracename]]
        } else {
            set object [[$source getRawPlot [dict get $arguments plotname]] getTrace [dict get $arguments tracename]]
        }
        return $object
    }
    method ResolveAxis {path} {
        # Resolve an explicit axis reference relative to the calculation source or a named attachment.
        #  path - Empty list, local result name, or source alias followed by an optional plot and trace name.
        #
        # Returns: The axis Trace object or an empty string for an explicitly omitted axis.
        switch [llength $path] {
            0 {
                return {}
            }
            1 {
                return [my ResolveTrace $ResultAlias {*}$path]
            }
            2 -
            3 {
                return [my ResolveTrace {*}$path]
            }
            default {
                return -code error {Expected an axis trace path of one to three names}
            }
        }
    }
    method ResultAxis {arguments vector inputs} {
        # Choose an explicit axis, a default for a calculation without input axes, or a single shared input axis.
        #  arguments - Parsed calculation or publication options.
        #  vector - Result vector used to check the length of an inferred axis.
        #  inputs - Dictionary mapping input axis creation IDs to their Trace objects.
        #
        # Returns: The axis Trace object, or an empty string if inference is ambiguous or the lengths differ.
        if {[dict exists $arguments axis]} {
            return [my ResolveAxis [dict get $arguments axis]]
        }
        switch [dict size $inputs] {
            0 {
                if {($defaultaxis eq {}) || [catch {my ResolveAxis $defaultaxis} axis]} {
                    return
                }
            }
            1 {
                dict for {id axis} $inputs {
                    if {![info object isa object $axis] || ([info object creationid $axis] != $id)} {
                        return
                    }
                }
            }
            default {
                return
            }
        }
        if {![catch {$axis configure -length} length] && ($length == [$vector length])} {
            return $axis
        }
        return
    }
    method CheckResultEdit {action} {
        # Require an idle evaluator and a live calculation source before editing a result.
        # action - Verb for the busy diagnostic.
        my CheckIdle "$action a result"
        if {$NativeDepth} {
            return -code error -errorcode {SPICETRACESURFER EVALUATOR BUSY}\
                    "Cannot $action a result during an evaluator operation"
        }
        my CheckResultSource
    }
    method coordinate {trace} {
        # Resolve a display axis to a real trace, materializing complex coordinates on demand.
        #  trace - Waveform whose effective axis is needed.
        if {[$trace configure -axisstatus] ne {valid}} {
            return
        }
        set x [$trace configure -axis]
        if {[$x configure -numtype] eq {complex}} {
            return [my projection $x [$trace configure -axisrepresentation] [$trace configure -axisphaseunits]]
        }
        return $x
    }
    variable Resolving
    method projection {input operation {units degrees}} {
        # Create or reuse a real calculation for a complex trace.
        #  input - Current complex Trace object.
        #  operation - real, imag, mag (linear) or ph.
        #  units - degrees or radians for ph. Ignored for other operations.
        #
        # Results are keyed by input identity, operation and phase units, independently of their names.
        # Resolve the coordinate independently of the cached sample vector.
        # Returns: The calculation Trace object.
        my CheckResultEdit project
        if {$operation ni {real imag mag ph}} {
            return -code error {Expected real, imag, mag or ph}
        }
        if {[$input configure -numtype] ne {complex} || [$input configure -stale]} {
            return -code error {Projection requires a current complex trace}
        }
        set id [info object creationid $input]
        # Axis choices can reference the same trace or form cycles. Only the outer
        # request needs to connect the inherited coordinate.
        if {$operation ne {ph}} {
            set units {}
        } elseif {$units ni {degrees radians}} {
            error {Expected degrees or radians for phase units}
        }
        set key [list $id $operation $units]
        if {[info exists Resolving($key)]} {
            return [my ProjectionSamples $input $operation $id $units {}]
        }
        set Resolving($key) 1
        try {
            set axis [my coordinate $input]
            set result [my ProjectionSamples $input $operation $id $units $axis]
            $result setProjectionAxis $axis
            return $result
        } finally {
            unset Resolving($key)
        }
    }
    method ProjectionSamples {input operation id units axis} {
        # Reuse a live sample vector or publish a new calculated trace.
        #  input - Complex source trace.
        #  operation - Projection name.
        #  id - Input creation identity.
        #  units - Phase units or empty.
        #  axis - Initial display coordinate.
        set results [$ResultSource getTraces]
        dict for {name result} $results {
            set meta [$result configure -projection]
            if {($meta ne {}) && ([dict get $meta id] == $id) && ([dict get $meta operation] eq $operation) &&\
                        ([$result configure -phaseunits] eq $units) && ![$result configure -stale]} {
                return $result
            }
        }
        set metadata [dict create operation $operation trace $input id $id path [$input path] autoname true]
        set type [$input configure -type]
        if {$operation eq {ph}} {
            dict set metadata phaseunits $units
        }
        set vector [::spicetracesurfer::Trace projectionVector $input $operation $units [my NewVectorName]]
        try {
            lassign [$input projectionName $operation [$ResultSource getTraces] $units] name suffix
            dict set metadata suffix $suffix
            set inputs [dict create traces [dict create $input 1] resolvedAxis $axis]
            set arguments [dict create name $name type $type representation $operation]
            return [my PublishVector $arguments $vector $inputs $metadata]
        } on error {message options} {
            catch {rbc::vector destroy $vector}
            return -options $options $message
        }
    }
    method renameResult {old new} {
        # Rename an existing result while preserving its axis and calculation dependencies.
        # old - Current local name.
        # new - Proposed local name.
        #
        # Returns: The accepted name.
        my CheckResultEdit rename
        return [$ResultSource renameTrace $old $new]
    }
    method removeResult {name} {
        # Delete a published or derived result when the evaluator is idle.
        # name - Local trace name in the result source.
        #
        # Other snapshots retain their samples. A future publication may reuse the name.
        # Returns: An empty string.
        my CheckResultEdit remove
        $ResultSource removeTrace $name
    }
    method CheckResultName {name} {
        # Validates a proposed result name against the calculation source.
        # name - Proposed local trace name.
        #
        # Internal method. Requires a live calculation source and a nonempty, unused name.
        # Returns: Nothing on success.
        my CheckResultSource
        if {$name eq {}} {
            return -code error {Result trace name must not be empty}
        }
        if {[dict exists [$ResultSource getTraces] $name]} {
            return -code error "Result trace '$name' already exists"
        }
    }
    method NewVectorName {} {
        # Generates an unused internal vector name in the result source namespace.
        #
        # Internal method. Combines the evaluator's creation identifier and increasing serial, checking both command and
        # vector registries. It does not create or reserve the vector.
        # Returns: A fully qualified candidate vector name.
        my CheckResultSource
        set prefix [info object namespace $ResultSource]::eval[info object creationid [self]]_
        while {1} {
            set name $prefix[incr Serial]
            if {([namespace which -command $name] eq {}) && ($name ni [rbc::vector names])} {
                return $name
            }
        }
    }
    method derive {args} {
        # Evaluates an RBC expression once and publishes its result as a new trace.
        # name - Nonempty, unused trace name in the calculation source.
        # expression - RBC vector expression evaluated in the script namespace.
        # -axis - tracePath: Tcl list containing a result trace name, alias and trace name, or alias, plot and trace
        #  name.
        # -type - physicalType: Physical data type assigned to the trace; defaults to unknown.
        # -representation - kind: default, mag, ph (degrees), real, imag or db. Describes samples without conversion.
        # -numtype - numericType: Destination numeric type: auto (default), real or complex.
        #
        # The physical type defaults to unknown. Numeric type defaults to auto, using RBC expr with -name to preserve
        # the evaluated real or complex type without a Tcl result list.  Explicit real rejects complex results; explicit
        # complex promotes real results with zero imaginary components. Variable and command substitutions run in the
        # script namespace.
        #
        # An unused result name is required. Failed evaluation/publication cleans up the uncommitted vector. Arbitrary
        # expression side effects, including nested successful derives, remain.
        # Synopsis: name expression ?-type physicalType? ?-numtype numericType? ?-representation kind? ?-axis tracePath?
        # Synopsis: -help
        # Returns: The newly registered Trace object command, or an empty result after printing help.
        return [my RunCommand derive $args]
    }
    method DeriveImpl {args} {
        # Evaluates an RBC expression once and publishes its result as a new trace.
        # name - Nonempty, unused trace name in the calculation source.
        # expression - RBC vector expression evaluated in the script namespace.
        # -axis - tracePath: Tcl list containing a result trace name, alias and trace name, or alias, plot and trace
        #  name.
        # -type - physicalType: Physical data type assigned to the trace; defaults to unknown.
        # -representation - kind: default, mag, ph (degrees), real, imag or db. Describes samples without conversion.
        # -numtype - numericType: Destination numeric type: auto (default), real or complex.
        #
        # The physical type defaults to unknown. Numeric type defaults to auto, using RBC expr with -name to preserve
        # the evaluated real or complex type without a Tcl result list.  Explicit real rejects complex results; explicit
        # complex promotes real results with zero imaginary components. Variable and command substitutions run in the
        # script namespace.
        #
        # An unused result name is required. Failed evaluation/publication cleans up the uncommitted vector. Arbitrary
        # expression side effects, including nested successful derives, remain.
        # Synopsis: name expression ?-type physicalType? ?-numtype numericType? ?-representation kind? ?-axis tracePath?
        # Returns: The newly registered Trace object command.
        # Only the single argument requests help. Names and option values can literally be -help.
        set help {}
        if {$args eq {-help}} {
            set help {-hidehelp -synopsiscmd derive -help {Evaluate an RBC vector expression and publish its result}}
        }
        set arguments [argparse -inline -pfirst {*}$help {
            {name -help {Unused trace name in the calculation source}}
            {expression -help {RBC expression. Use braces to defer substitutions, e.g. {[trace input.csv y] * 2}}}
            {-axis= -help {Axis path: {result}, {source trace} or {source plot trace}. Omit to infer, use {} for none}}
            {-type= -default unknown -help {Physical type of the result, e.g. voltage}}
            {-representation= -enum {default mag ph real imag db} -default default
                -help {Sample meaning only. Non-default values require real samples. Phase is in degrees}}
            {-numtype= -default auto -help {Numeric type: auto, real or complex}}
        }]
        my CheckResultName [dict get $arguments name]
        set numtype [dict get $arguments numtype]
        if {$numtype ni {auto real complex}} {
            return -code error {Numeric type must be auto, real or complex}
        }
        set vector {}
        set committed 0
        if {[info exists DeriveInputs]} {
            set outerInputs $DeriveInputs
        }
        set DeriveInputs {}
        try {
            if {$numtype eq {auto}} {
                set vector [namespace eval $ScriptNamespace [list ::rbc::vector expr -name [my NewVectorName]\
                                                                     [dict get $arguments expression]]]
            } else {
                set vector [rbc::vector create [my NewVectorName] -type $numtype -variable {}]
                namespace eval $ScriptNamespace [list $vector expr [dict get $arguments expression]]
            }
            # An expression may have published another result with our proposed name.
            my CheckResultName [dict get $arguments name]
            set object [my PublishVector $arguments $vector $DeriveInputs]
            set committed 1
            return $object
        } finally {
            if {[info exists outerInputs]} {
                set DeriveInputs $outerInputs
            } else {
                unset DeriveInputs
            }
            if {!$committed && ($vector ne {}) && ($vector in [rbc::vector names])} {
                rbc::vector destroy $vector
            }
        }
    }
    method publish {args} {
        # Transfers an existing vector into a new trace owned by the calculation source.
        # name - Nonempty, unused trace name in the calculation source.
        # vector - Existing, unowned RBC vector with its standard command name; relative names resolve in the session
        #   namespace.
        # -axis - tracePath: Tcl list containing a result trace name, alias and trace name, or alias, plot and trace
        #   name.
        # -type - physicalType: Physical data type assigned to the trace; defaults to unknown.
        # -representation - kind: default, mag, ph (degrees), real, imag or db. Describes samples without conversion.
        #
        # Relative commands resolve in the session namespace even for direct method calls. Requires an existing vector
        # with its standard RBC command name; aliases/custom commands and vectors already assigned to another Trace are
        # rejected. Duplicate result names are rejected.
        #
        # Renames the vector into the result source namespace without copying samples and removes its mapped array
        # association, including watchunset-based session lifetime coupling. The old vector command name is invalid
        # after success; use the returned trace's getVector.  On an unsuccessful transfer, cleanup attempts to restore
        # the original name and mapping.
        #
        # ```tcl
        # $evaluator evaluate {
        #     rbc::vector create temporary -variable {}
        #     temporary set {1 2 3}
        #     set resultTrace [publish samples temporary -type voltage]
        #     set resultVector [$resultTrace getVector]
        # }
        # ```
        # Synopsis: name vector ?-type physicalType? ?-representation kind? ?-axis tracePath?
        # Synopsis: -help
        # Returns: The newly registered Trace object command, or an empty result after printing help.
        return [my RunCommand publish $args]
    }
    method PublishImpl {args} {
        # Transfers an existing vector into a new trace owned by the calculation source.
        # name - Nonempty, unused trace name in the calculation source.
        # vector - Existing, unowned RBC vector with its standard command name; relative names resolve in the session
        #   namespace.
        # -axis - tracePath: Tcl list containing a result trace name, alias and trace name, or alias, plot and trace
        #   name.
        # -type - physicalType: Physical data type assigned to the trace; defaults to unknown.
        # -representation - kind: default, mag, ph (degrees), real, imag or db. Describes samples without conversion.
        #
        # Relative commands resolve in the session namespace even for direct method calls. Requires an existing vector
        # with its standard RBC command name; aliases/custom commands and vectors already assigned to another Trace are
        # rejected. Duplicate result names are rejected.
        #
        # Renames the vector into the result source namespace without copying samples and removes its mapped array
        # association, including watchunset-based session lifetime coupling. The old vector command name is invalid
        # after success; use the returned trace's getVector.  On an unsuccessful transfer, cleanup attempts to restore
        # the original name and mapping.
        #
        # ```tcl
        # $evaluator evaluate {
        #     rbc::vector create temporary -variable {}
        #     temporary set {1 2 3}
        #     set resultTrace [publish samples temporary -type voltage]
        #     set resultVector [$resultTrace getVector]
        # }
        # ```
        # Synopsis: name vector ?-type physicalType? ?-representation kind? ?-axis tracePath?
        # Returns: The newly registered Trace object command.
        set help {}
        if {$args eq {-help}} {
            set help {-hidehelp -synopsiscmd publish -help {Transfer an existing RBC vector to a new calculation trace}}
        }
        set arguments [argparse -inline -pfirst {*}$help {
            {name -help {Unused trace name in the calculation source}}
            {vector -help {Unowned RBC vector command. Its original name becomes invalid after transfer}}
            {-axis= -help {Axis path: {result}, {source trace} or {source plot trace}. Omit for the default, use {}\
                                   for none}}
            {-type= -default unknown -help {Physical type of the result, e.g. voltage}}
            {-representation= -enum {default mag ph real imag db} -default default
                -help {Sample meaning only. Non-default values require real samples. Phase is in degrees}}
        }]
        my CheckResultName [dict get $arguments name]
        # Relative vector commands are resolved in the user session, even when
        # publish is invoked directly as an evaluator method.
        set vector [namespace eval $ScriptNamespace [list namespace which -command [dict get $arguments vector]]]
        if {($vector eq {}) || ($vector ni [rbc::vector names])} {
            return -code error {Publish requires an existing RBC vector with its standard command name}
        }
        return [my PublishVector $arguments $vector {}]
    }
    method PublishVector {arguments vector inputs {projection {}}} {
        # Transfer a vector to a new result trace and register it with the calculation source.
        #  arguments - Publication options including the result name and physical type.
        #  vector - RBC vector command to transfer without copying samples.
        #  inputs - Input traces and axis candidates, optionally including a resolved projection axis.
        #  projection - Optional projection metadata for the new trace.
        #
        # Restore the original vector name and variable mapping if registration fails after the move.
        #
        # Returns: The registered Trace object.
        if {[dict exists $inputs resolvedAxis]} {
            # A projection may deliberately have no X coordinate, even with -defaultaxis set.
            set axis [dict get $inputs resolvedAxis]
        } else {
            set axis [my ResultAxis $arguments $vector [dict getdef $inputs axes {}]]
        }
        set traces [dict getdef $inputs traces {}]
        # Only expression reads contribute file versions. Resolve the display axis independently.
        set owner [::spicetracesurfer::Trace findByVector $vector]
        if {$owner ne {}} {
            return -code error "Vector is already owned by trace '$owner'"
        }
        # Reject complex inputs before renaming or detaching the caller's vector.
        set representation [dict get $arguments representation]
        if {$representation ne {default} && [$vector type] ne {real}} {
            return -code error {Non-default representations require real samples}
        }
        set recipe [dict create kind snapshot]
        if {$projection ne {}} {
            set recipe [dict create kind projection operation [dict get $projection operation]]
        } elseif {[dict exists $arguments expression]} {
            set recipe [dict create kind derive expression [dict get $arguments expression]\
                                numtype [dict get $arguments numtype]]
        }
        set object [::spicetracesurfer::Trace new -recipe $recipe -inputs [dict keys $traces] -projection $projection\
                            -representation $representation -- [dict get $arguments name]\
                            [dict get $arguments type] $ResultSource]
        set original $vector
        set mapping [$vector variable]
        set moved 0
        set committed 0
        try {
            if {$axis ne {}} {
                $object configure -axis $axis
            }
            # Move the vector command out of the evaluator namespace so it
            # survives evaluator destruction. RBC rename does not copy samples.
            set vector [rbc::vector rename $vector [my NewVectorName]]
            set moved 1
            # A mapped array may live in the script namespace and have
            # -watchunset enabled. Remove that association on ownership transfer.
            $vector variable {}
            $object configure -vector $vector
            $ResultSource addTrace $object
            set committed 1
            return $object
        } finally {
            if {!$committed} {
                # Keep caller ownership on failure after a successful move.
                if {$moved && ($vector in [rbc::vector names])} {
                    catch {rbc::vector rename $vector $original}
                    if {$mapping ne {}} {
                        catch {$original variable $mapping}
                    }
                }
                if {[info object isa object $object]} {
                    $object configure -vector {}
                    $object destroy
                }
            }
        }
    }
}
