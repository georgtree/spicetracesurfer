# Session commands for the embedded console. Each ensemble has one hidden session parameter.
namespace eval ::spicetracesurfer::gui::commands {
    variable Kinds {query mutation interface configuration control}
    variable Metadata [dict create]

    proc Register {spec} {
        # Build the calling group's ensemble and publish its metadata together.
        #  spec - Triples of public operation, handler prefix and declared kind.
        #
        # Relative handlers belong to the group. Shared handlers can bind leading arguments.
        # Validate every row before installing the ensemble. Registration precedes the procedure bodies.
        variable Metadata
        variable Kinds
        set ns [uplevel 1 {namespace current}]
        set group [namespace tail $ns]
        if {([namespace qualifiers $ns] ne [namespace current]) || [dict exists $Metadata $group]} {
            return -code error "Invalid or duplicate command group '$ns'"
        }
        if {![llength $spec] || ([llength $spec] % 3)} {
            return -code error "Expected operation, handler and kind triples for '$group'"
        }
        set map [dict create]
        set entries [dict create]
        foreach {operation handler kind} $spec {
            if {($operation in {{} -help}) || [dict exists $map $operation]} {
                return -code error "Invalid or duplicate operation '$group $operation'"
            }
            if {![llength $handler] || ([lindex $handler 0] eq {})} {
                return -code error "Missing handler for '$group $operation'"
            }
            if {$kind ni $Kinds} {
                return -code error "Unknown command kind '$kind' for '$group $operation'"
            }
            dict set map $operation $handler
            dict set entries $operation kind $kind
        }
        dict set map -help [list [namespace current]::Help $group]
        dict set entries -help kind query
        namespace eval $ns [list namespace ensemble create -parameters {session} -prefixes false -map $map]
        dict set Metadata $group $entries
        return
    }
    proc Groups {} {
        # Return the registered groups in declaration order.
        variable Metadata
        return [dict keys $Metadata]
    }
    proc CrosshairAction {argv} {
        # Separate transient pointer operations from recorded setting changes.
        #  argv - Plot followed by a pixel pair, info, clear or configuration options.
        if {([llength $argv] == 2) && ([lindex $argv 1] in {info clear})} {
            return [lindex $argv 1]
        }
        if {([llength $argv] == 3) && ([string is integer -strict [lindex $argv 1]])} {
            return set
        }
        return
    }
    proc CommandKind {group operation argv} {
        # Resolve a declaration for one call before recording or refreshing the inspector.
        #  group - Public ensemble name.
        #  operation - Requested operation or the group help switch.
        #  argv - Original arguments following the operation.
        #
        # Returns: Effective kind, or empty to let Tcl diagnose an unknown operation.
        variable Metadata
        if {$argv eq {-help}} {
            return query
        }
        set kind [dict getdef $Metadata $group $operation kind {}]
        if {($group eq {view}) && ($operation eq {crosshairs})} {
            switch -- [CrosshairAction $argv] {
                info {
                    return query
                }
                set -
                clear {
                    return interface
                }
            }
        }
        if {($group eq {cursor}) && ($operation in {row callback})} {
            switch -- [lindex $argv 0] {
                info -
                list {
                    return query
                }
                edit -
                refresh {
                    return interface
                }
                default {
                    return mutation
                }
            }
        }
        if {($group eq {cursor}) && ($operation eq {table}) && ([lindex $argv 0] in {tabs current values cell})} {
            return query
        }
        if {($group eq {cursor}) && ($operation eq {pair}) && ([lindex $argv 0] in {list info value values})} {
            return query
        }
        if {$kind ne {configuration}} {
            return $kind
        }
        if {[list $group $operation] in {{session clickselect} {console zoom} {data columns}}} {
            if {![llength $argv]} {
                return query
            }
        } elseif {$operation in {geometry state}} {
            # Only floating windows have a leading title. A literal -help uses two words.
            if {$group eq {session}} {
                if {![llength $argv]} {
                    return query
                }
            } elseif {([llength $argv] == 1) || ($argv eq {-- -help})} {
                return query
            }
        } elseif {$operation eq {proportions}} {
            # The first word is a literal pane name, even when it is named -weights.
            if {[lsearch -exact [lrange $argv 1 end] -weights] < 0} {
                return query
            }
        } elseif {[llength [ConfigurationQuery [list $group $operation] $argv]]} {
            return query
        }
        return mutation
    }
    proc Aliases {session} {
        # Build the application command prefixes for installation and ownership checks.
        #  session - Session object bound to each operation.
        set aliases [dict create]
        foreach group [Groups] {
            dict set aliases $group [list [namespace current]::Invoke [namespace current]::$group $session]
        }
        dict set aliases evaluate [list {*}[dict get $aliases session] evaluate]
        return $aliases
    }
    proc Install {session} {
        # Check every name before installing any aliases.
        set aliases [Aliases $session]
        foreach name [dict keys $aliases] {
            if {[info commands ::app::$name] ne {}} {
                return -code error "Application command '$name' already exists"
            }
        }
        dict for {name prefix} $aliases {
            interp alias {} ::app::$name {} {*}$prefix
        }
    }
    proc Uninstall {session} {
        # Remove only aliases that still belong to this session.
        dict for {name prefix} [Aliases $session] {
            if {[interp alias {} ::app::$name] eq $prefix} {
                interp alias {} ::app::$name {}
            }
        }
    }
    proc Invoke {ensemble session {operation -help} args} {
        # A bare group requests help. Tcl resolves the operation using the ensemble map.
        tailcall Call $session Execute [namespace tail $ensemble] $operation {*}$args
    }
    proc Operations {group {kind {}}} {
        # List public operations, excluding the automatically installed help entry.
        #  group - Registered group name.
        #  kind - Optional declared kind, independent of the arguments of any particular call.
        variable Metadata
        if {![dict exists $Metadata $group]} {
            return -code error "Unknown command group '$group'"
        }
        set names [list]
        dict for {operation entry} [dict get $Metadata $group] {
            if {($operation ne {-help}) && (($kind eq {}) || ([dict get $entry kind] eq $kind))} {
                lappend names $operation
            }
        }
        return $names
    }
    proc Help {group session args} {
        # List the operations available in this command group.
        #
        # Prints the available operations for this group. Append `-help` to an operation to see its arguments and
        # defaults.
        #
        # Returns: An empty string.
        set choices [Operations $group]
        argparse -hidehelp -exact -synopsiscmd $group -help "Use $group operation -help for details"\
                [list [list operation -enum $choices -help {Operation to perform}]] {-help}
    }
    proc RecordInterface {group operation argv} {
        # Interface commands include dual-purpose controls. Only their write forms own an action.
        # Leave the public classification intact for inspector refresh and cursor script restrictions.
        set count [llength $argv]
        switch -- [list $group $operation] {
            {plot exportdialog} -
            {plot exportdraft} -
            {plot exportreset} -
            {plot exportcancel} -
            {data browse} -
            {console saveas} -
            {dialog answer} -
            {record saveas} {
                # Native pickers and confirmation answers belong to the resolved operation.
                return 0
            }
            {session context} -
            {session inspector} -
            {session propertydraft} -
            {session propertyfilter} -
            {session namedraft} -
            {dialog filter} -
            {dialog representation} -
            {dialog representationfilter} -
            {dialog remember} -
            {dialog draft} -
            {prefs page} -
            {prefs section} -
            {console draft} -
            {console finddraft} -
            {console namespace} -
            {console select} -
            {console yview} -
            {console cursor} -
            {data focus} -
            {data xview} -
            {data yview} -
            {editor cursor} -
            {editor searchdraft} -
            {log sashpos} -
            {log filter} -
            {log selection} {
                return [expr {$count > 0}]
            }
            {session propertycolumn} -
            {session propertyview} -
            {dialog view} -
            {prefs filter} -
            {track view} -
            {editor view} -
            {prefs draft} {
                return [expr {$count > 1}]
            }
            {console recall} {
                # Executing history is equivalent to submitting a script. Keep its actions instead.
                return [expr {([lindex $argv 1] ne {-execute}) || ![string is true -strict [lindex $argv 2]]}]
            }
            {track sashpos} {
                return [expr {$count > 2}]
            }
            {cursor table} {
                return [expr {([lindex $argv 0] ne {view}) || ($count > 3)}]
            }
            {menu post} {
                return [expr {$argv ne {main -section Record}}]
            }
            default {
                return 1
            }
        }
    }
    proc Parse {command description spec argv} {
        # Tailcall keeps argparse's help return in the operation procedure, before any GUI action.
        if {$argv eq {-help}} {
            tailcall argparse -hidehelp -inline -exact -pfirst -synopsiscmd $command -help $description $spec $argv
        }
        if {$argv eq {-- -help}} {
            set argv {-help}
        }
        return [argparse -inline -exact -pfirst $spec $argv]
    }
    proc ConfigurationQuery {command argv} {
        # Classify reads before the session schedules a refresh or samples the recording.
        #  command - Public group and operation.
        #  argv - Original words following the operation.
        #
        # Returns: An address and optional switch, or an empty list for normal parsing.
        switch -- $command {
            {data sort} -
            {data filter} -
            {console configure} {
                set count 0
            }
            {data column} -
            {plot configure} -
            {view crosshairs} {
                set count 1
            }
            {cursor pair} {
                if {[lindex $argv 0] ne {configure}} {
                    return
                }
                set count 3
            }
            {cursor configure} -
            {waveform configure} -
            {axis configure} -
            {track configure} {
                set count 2
            }
            default {
                return
            }
        }
        if {($argv eq {-help}) || ([llength $argv] < $count)} {
            return
        }
        set address [lrange $argv 0 $count-1]
        set options [lrange $argv $count end]
        if {($count == 1) && ([lindex $argv 0] eq {-help})} {
            set address [list -- -help]
        } elseif {($count == 1) && ($argv eq {-- -help})} {
            return [list $argv]
        }
        if {$command eq {axis configure}} {
            if {([llength $options] >= 2) && ([lindex $options 0] eq {-track})} {
                lappend address -track [lindex $options 1]
                set options [lrange $options 2 end]
            } elseif {([llength $options] == 3) && ([lindex $options 1] eq {-track})} {
                lappend address -track [lindex $options 2]
                set options [lrange $options 0 0]
            }
        }
        if {![llength $options]} {
            return [list $address]
        }
        if {[llength $options] == 1} {
            return [list $address [lindex $options 0]]
        }
        return {}
    }
    proc ParseConfiguration {session command description spec argv} {
        # Read an option or pass complete option/value pairs to the usual setter parser.
        #  session - Owning session.
        #  command - Public group and operation.
        #  description - Interactive help text.
        #  spec - Argparse specification shared by queries and edits.
        #  argv - Original command arguments.
        #
        # Returns: A query flag followed by the answer or parsed setter options.
        if {$argv eq {-help}} {
            append description "\n" {Omit settings to list them. Give one switch to read it or option/value pairs to\
                                             edit.}
            tailcall Parse $command $description $spec $argv
        }
        set request [ConfigurationQuery $command $argv]
        if {![llength $request]} {
            return [list false [Parse $command $description $spec $argv]]
        }
        lassign $request address option
        set group [lindex $command 0]
        if {$command eq {view crosshairs}} {
            set opts [Parse $command $description $spec $address]
            set toolbar [dict get [Graph $session $opts] path]
            set values [$toolbar crosshairs get]
        } elseif {$command eq {console configure}} {
            set values [Call $session ConsoleSettings]
        } elseif {$command eq {data sort}} {
            set values [Call [Widget $session dataPanel] SortSettings]
        } elseif {$command eq {data filter}} {
            set values [Call [Widget $session dataPanel] FilterSettings]
        } elseif {$command eq {data column}} {
            set opts [Parse $command $description $spec $address]
            set values [Call [Widget $session dataPanel] ColumnSettings [dict get $opts column]]
        } else {
            set values [${group}::Info $session {*}$address]
            if {$group eq {track}} {
                foreach key {grid legend gridx gridy legendposition} {
                    dict set values $key [dict get $values ${key}policy]
                }
            }
            if {$group eq {waveform}} {
                foreach {field key} {datacoordinates coordinatepolicy angleunits angleunitpolicy cdataformat\
                                             cdataformatpolicy z0 z0policy} {
                    if {[dict exists $values $key]} {
                        dict set values $field [dict get $values $key]
                    }
                }
            }
        }
        set result [dict create]
        foreach field $spec {
            set name [string trimright [lindex $field 0] =]
            if {![string match -* $name] || ($name eq {-track})} {
                continue
            }
            set key [string range $name 1 end]
            if {[dict exists $values $key]} {
                dict set result $name [dict get $values $key]
            }
        }
        if {[llength $request] == 2} {
            if {![dict exists $result $option]} {
                return -code error "Unknown or unavailable option '$option' for $command"
            }
            return [list true [dict get $result $option]]
        }
        if {$command eq {view crosshairs}} {
            # Preserve the public crosshairs dictionary shared with plot info.
            return [list true $values]
        }
        return [list true $result]
    }
    proc ScrollArguments {opts} {
        # Validate a Tk viewport request before touching a widget.
        #  opts - Optional operation, amount and units returned by argparse.
        if {![dict exists $opts operation]} {
            return
        }
        if {![dict exists $opts amount]} {
            return -code error {Expected a fraction or scroll count}
        }
        set amount [dict get $opts amount]
        if {[dict get $opts operation] eq {moveto}} {
            if {($amount < 0) || ($amount > 1) || [dict exists $opts units]} {
                return -code error {Expected moveto fraction between 0 and 1}
            }
            return [list moveto $amount]
        }
        if {![dict exists $opts units] || ![string is integer -strict $amount]} {
            return -code error {Expected scroll count units|pages}
        }
        return [list scroll $amount [dict get $opts units]]
    }
    proc Widget {session key} {
        # Resolve a session widget at the time of the call.
        namespace upvar [info object namespace $session] WidgetsPaths widgets
        return $widgets($key)
    }
    proc WindowGeometry {window opts} {
        # Let Tk parse geometry, including position-only requests and signed offsets.
        #  window - Main toplevel or promoted splitlayout frame.
        #  opts - Parsed arguments with an optional geometry value.
        if {![dict exists $opts geometry]} {
            return [wm geometry $window]
        }
        set geometry [dict get $opts geometry]
        wm geometry $window $geometry
        return $geometry
    }
    proc PlotLayout {session} {
        # Locate the notebook inside the plots panel.
        namespace upvar [info object namespace [Widget $session plotsPanel]] Subwidgets sub
        return $sub(layoutManager)
    }
    proc Graph {session opts} {
        # Resolve a plot record by its current title.
        return [Lookup [Graphs [Widget $session plotsPanel]] [dict get $opts plot] plot]
    }
    proc Switches {options} {
        # Convert parsed keys to option/value pairs without evaluating values.
        set result [list]
        dict for {key value} $options {
            lappend result -$key $value
        }
        return $result
    }
    proc Call {object method args} {
        # Invoke a fixed GUI action in the owning object's context.
        return [namespace eval [info object namespace $object] [list my $method {*}$args]]
    }
    proc Lookup {records key kind} {
        # Resolve a literal name, including names containing glob metacharacters.
        if {![dict exists $records $key]} {
            return -code error "Unknown $kind '$key'"
        }
        return [dict get $records $key]
    }
    proc Properties {object keys} {
        # Read the explicitly exposed scalar properties.
        set result [dict create]
        foreach key $keys {
            dict set result $key [$object configure -$key]
        }
        return $result
    }
    proc TracePath {trace} {
        # Build a list from live owners, independently of the displayed label.
        if {$trace eq {}} {
            return
        }
        return [$trace path]
    }
    proc Tabs {manager} {
        # Resolve page paths by title in notebook order.
        set tabs [dict create]
        foreach page [$manager tabs] {
            dict set tabs [$manager tabtitle $page] $page
        }
        return $tabs
    }
    proc Graphs {panel} {
        # Flatten the panel's ordered destination records using unique plot titles.
        set result [dict create]
        dict for {state records} [$panel getGraphs] {
            if {$state eq {docked}} {
                set records [concat {*}[dict values $records]]
            }
            foreach record $records {
                dict set record state $state
                dict set result [dict get $record title] $record
            }
        }
        return $result
    }
    proc Ancestor {manager id level} {
        # Level zero denotes the reference pane itself.
        if {$level < 0} {
            return -code error {Level must be nonnegative}
        }
        for {set i 0} {$i < $level} {incr i} {
            set id [$manager parent $id]
            if {$id eq {}} {
                return -code error {No enclosing split at this level}
            }
        }
        return $id
    }
    proc Docked {records title} {
        # Require a docked reference for relative placement.
        set record [Lookup $records $title pane]
        if {[dict get $record state] ne {docked}} {
            return -code error "Pane '$title' must be docked"
        }
        return [dict get $record id]
    }
    proc LayoutTree {manager node} {
        # Expose the split tree without transient widget names or splitlayout IDs.
        if {$node eq {}} {
            return
        }
        if {[dict get $node type] eq {leaf}} {
            return [dict create title [$manager header [dict get $node id] -title]]
        }
        set children [lmap child [dict get $node children] {
            LayoutTree $manager $child
        }]
        return [dict create orient [dict get $node orient] proportions [dict get $node proportions] children $children]
    }
    proc Sources {session} {
        # Index source rows by their current display names.
        set tree [Widget $session dataPanel]
        set sources [dict create]
        foreach source [$tree treeview children {}] {
            dict set sources [$source configure -name] $source
        }
        return $sources
    }
    proc Owner {session opts} {
        # Select a source or a RAW plot within it.
        set owner [Lookup [Sources $session] [dict get $opts source] source]
        if {[dict exists $opts rawplot]} {
            set owner [Lookup [$owner getRawPlots] [dict get $opts rawplot] {RAW plot}]
        }
        return $owner
    }
    proc ResolveTrace {session path} {
        # Accept two or three literal path components.
        if {[llength $path] ni {2 3}} {
            return -code error {Expected a list of source, optional RAW plot and trace}
        }
        set opts [dict create source [lindex $path 0]]
        if {[llength $path] == 3} {
            dict set opts rawplot [lindex $path 1]
        }
        set owner [Owner $session $opts]
        return [Lookup [$owner getTraces] [lindex $path end] trace]
    }
    proc Panels {session manager} {
        # Identify top-level panels by their stable content frames.
        namespace upvar [info object namespace $session] ToggleablePanes panels
        set records [dict create]
        dict for {key panel} $panels {
            set frame [dict get $panel frame]
            set id [$manager locate $frame -state {docked floating hidden}]
            dict set records [dict get $panel name] [dict create id $id state [$manager state $frame]]
        }
        return $records
    }
    proc PaneInfo {manager title record} {
        # Return public pane properties for either layout.
        set id [dict get $record id]
        set state [dict get $record state]
        set result [dict create title $title state $state locked [$manager constraints $id -locked]]
        if {$state eq {floating}} {
            dict set result geometry [dict get [$manager floating $id] geometry]
        }
        return $result
    }
    proc AddPlot {panel manager records opts} {
        # Reuse the Add pane menu's placement checks, factory callback and notifications.
        if {[dict exists $opts relative]} {
            set leaf [Docked $records [dict get $opts relative]]
        } else {
            set leaf [lindex [$manager panes -state docked -tab {}] 0]
            if {$leaf eq {}} {
                return -code error {Create a tab first}
            }
        }
        set target [Ancestor $manager $leaf [dict get $opts level]]
        set side [dict get $opts side]
        set item [Call $panel PaneChoice [dict get $opts type]]
        set new [Call $manager AddAt $leaf $target $side $item]
        if {$new eq {}} {
            return -code error {This pane placement is unavailable}
        }
        return [$manager header $new -title]
    }
}

namespace eval ::spicetracesurfer::gui::commands::session {
    namespace path [namespace parent]
    Register {
        commands          Commands          query
        path              Path              query
        open              Open              control
        save              Save              control
        saveas            SaveAs            control
        geometry          Geometry          configuration
        state             State             configuration
        clickselect       ClickSelect       configuration
        context           Context           interface
        inspector         Inspector         interface
        properties        Inspect           interface
        propertytarget    PropertyTarget    query
        propertylist      PropertyList      query
        propertyinfo      PropertyInfo      query
        editproperty      EditProperty      interface
        pickcolor         PickColor         interface
        propertydraft     PropertyDraft     interface
        propertyfilter    PropertyFilter    interface
        propertychoices   PropertyChoices   query
        commitproperty    CommitProperty    interface
        cancelproperty    CancelProperty    interface
        resetproperties   ResetProperties   interface
        nameedit          NameEdit          query
        namedraft         NameDraft         interface
        commitname        CommitName        interface
        cancelname        CancelName        interface
        evaluate          Evaluate          control
        close             Close             control
        propertyactive    PropertyActive    query
        propertyactivate  PropertyActivate  interface
        propertysee       PropertySee       interface
        propertycolumn    PropertyColumn    interface
        propertyautofit   PropertyAutoFit   interface
        propertyview      PropertyView      interface
        focus             Focus             query
    }

    proc Path {session args} {
        # Read the absolute archive path of the current session, or empty before the first save.
        Parse {session path} {Read the session archive path} {} $args
        return [Call $session SessionPath]
    }
    proc Save {session args} {
        # Save the complete workspace. An unnamed session prompts for a filename.
        #  path - Optional destination. A successful save makes this the current archive.
        #  -storage mode - Use linked files or embed all inputs in a snapshot. Omit to retain the current mode.
        #  -history boolean - Override sessionIncludeHistory for this save only.
        # Synopsis: ?path? ?-storage linked|snapshot? ?-history boolean?
        # Returns: Absolute path, or empty on cancellation.
        set opts [Parse {session save} {Save this session} {
            {path -optional -help {Session filename}}
            {-storage= -enum {linked snapshot} -help {Link external files or embed copies}}
            {-history= -type boolean -help {Include console and activity history}}
        } $args]
        return [Call $session SessionFileAction save $opts]
    }
    proc SaveAs {session args} {
        # Choose a new destination even if this session already has an archive.
        #  path - Optional destination to use without a chooser.
        #  -storage mode - Use linked files or embed all inputs in a snapshot. Omit to retain the current mode.
        #  -history boolean - Override sessionIncludeHistory for this save only.
        # Synopsis: ?path? ?-storage linked|snapshot? ?-history boolean?
        # Returns: Absolute path, or empty on cancellation.
        set opts [Parse {session saveas} {Save this session as} {
            {path -optional -help {Session filename}}
            {-storage= -enum {linked snapshot} -help {Link external files or embed copies}}
            {-history= -type boolean -help {Include console and activity history}}
        } $args]
        return [Call $session SessionFileAction saveas $opts]
    }
    proc Open {session args} {
        # Open an independent session window, keeping the current workspace intact.
        #  path - Optional archive. Omit for interactive file selection and source recovery.
        #  -relink paths - Dictionary of source IDs and matching replacement files.
        #  -recover - Show the recovery dialog for unresolved inputs even with an explicit path.
        # Synopsis: ?path? ?-relink paths? ?-recover?
        # Returns: Absolute path on success, or empty on cancellation or pending recovery.
        set opts [Parse {session open} {Open a session in a new window} {
            {path -optional -help {Session filename}}
            {-relink= -type dict -help {Replacement paths by source ID}}
            {-recover -help {Offer interactive source recovery for an explicit path}}
        } $args]
        return [Call $session SessionFileAction open $opts]
    }
    proc ClickSelect {session args} {
        # Toggle waveform selection by plain click in all current and future plots.
        #  enabled - Optional boolean. Initially false. Ctrl-click remains available in either mode.
        #
        # Synopsis: ?enabled?
        # Returns: The current mode as 0 or 1.
        set opts [Parse {session clickselect} {Select waveforms with a single click} {
            {enabled -optional -type boolean -help {Use plain clicks for waveform selection}}
        } $args]
        return [Call $session ClickSelect [dict getdef $opts enabled {}]]
    }
    proc Focus {session args} {
        # Inspect keyboard focus without transferring it. Return control, class, panel and plot.
        Parse {session focus} {Identify the focused control and its enclosing panes} {} $args
        set w [focus -displayof [Widget $session topWinPath]]
        if {$w eq {}} {
            return
        }
        set panel [::spicetracesurfer::gui::commands::pane::Focused panel $session]
        set plot [::spicetracesurfer::gui::commands::pane::Focused plot $session]
        set tree [[Widget $session dataPanel] subwidget treeview]
        set sheet [Widget $session properties]
        set prefs [Call $session OpenPreferencesWindow]
        set form [Call $session ActiveDialog]
        set control other
        if {[::spicetracesurfer::gui::commands::menu::Root $session] ne {}} {
            set control menu
        } elseif {[::spicetracesurfer::gui::commands::dropdown::Current $session] ne {}} {
            set control dropdown
        } elseif {$w eq $::tkcon::PRIV(console)} {
            set control console
        } elseif {$w eq $tree} {
            set control tree
        } elseif {$w eq "$sheet.table"} {
            set control properties
        } elseif {$w eq "$sheet.table.input"} {
            set control property
        } elseif {($form ne {}) && ([winfo toplevel $w] eq $form)} {
            set control dialog
        } elseif {($prefs ne {}) && ([winfo toplevel $w] eq $prefs)} {
            set control preference
        } elseif {([winfo class $w] in {Entry TEntry}) && ([Call $session NameEdit] ne {})} {
            set control name
        } elseif {$plot ne {}} {
            set control plot
        } elseif {$panel ne {}} {
            set control panel
        }
        set result [dict create control $control class [winfo class $w] panel $panel plot $plot]
        if {$control in {dialog preference}} {
            dict set result field [winfo name $w]
        } elseif {$control eq {property}} {
            dict set result field [Call $sheet ActiveField]
        }
        return $result
    }
    proc PropertyActive {session args} {
        # Return the active row key or an empty string.
        Parse {session propertyactive} {Return the active row key or an empty string} {} $args
        Call $session PropertyAddress
        set editor [Widget $session properties]
        return [Call $editor ActiveField]
    }
    proc PropertyActivate {session args} {
        # Reveal and activate a property without opening an editor.
        #  field - Property key.
        set opts [Parse {session propertyactivate} {Reveal and activate a property without opening an editor} {
            {field -help {Property key}}
        } $args]
        Call $session NavigateProperty [dict get $opts field] activate
    }
    proc PropertySee {session args} {
        # Reveal a property without changing the active row.
        #  field - Property key.
        set opts [Parse {session propertysee} {Reveal a property without changing the active row} {
            {field -help {Property key}}
        } $args]
        Call $session NavigateProperty [dict get $opts field] see
    }
    proc PropertyColumn {session args} {
        # Read or adjust the requested column width on this sheet.
        #  column - Column name.
        #  -width value - Width in pixels or `auto` to fit the heading and all rows.
        #
        # Synopsis: column ?-width pixels|auto?
        # Returns: Requested width in pixels before stretching.
        set opts [Parse {session propertycolumn} {Read or adjust the requested column width on this sheet} {
            {column -enum {property value} -help {Column name}}
            {-width= -help {Width in pixels or auto to restore automatic sizing}}
        } $args]
        Call $session PropertyAddress
        set editor [Widget $session properties]
        return [Call $editor SheetColumn $opts]
    }
    proc PropertyAutoFit {session args} {
        # Fit both columns of the current sheet to their headings and contents.
        #
        # Returns: Requested pixel widths keyed by property and value, before stretching.
        Parse {session propertyautofit} {Restore automatic sizing for both property columns} {} $args
        Call $session PropertyAddress
        return [Call [Widget $session properties] FitColumns]
    }
    proc PropertyView {session args} {
        # Read or move the property sheet viewport.
        #  axis - Scroll direction.
        #  operation - Viewport operation.
        #  amount - Fraction or signed scroll count.
        #  units - Scroll distance unit.
        #
        # Synopsis: axis ?moveto fraction|scroll count units|pages?
        set opts [Parse {session propertyview} {Read or move the property sheet viewport} {
            {axis -enum {x y} -help {Scroll direction}}
            {operation -optional -enum {moveto scroll} -help {Viewport operation}}
            {amount -optional -type double -help {Fraction or signed scroll count}}
            {units -optional -enum {units pages} -help {Scroll distance unit}}
        } $args]
        Call $session PropertyAddress
        set editor [Widget $session properties]
        return [Call $editor SheetView [dict get $opts axis] [ScrollArguments $opts]]
    }
    proc Commands {session args} {
        # Discover groups and operations in registration order.
        #  -group name - Limit the result to one command group.
        #  -kind kind - Filter by query, mutation, interface, configuration or control.
        #
        # The filter uses the declared kind. A configuration operation stays in that category
        # whether the last call read or changed a setting. Help switches are omitted.
        #
        # ```tcl
        # session commands -kind interface
        # session commands -group axis -kind mutation
        # ```
        #
        # Synopsis: ?-group name? ?-kind kind?
        # Returns: Group names by default, operation names with -group, or a list of
        # {group operation} pairs with -kind alone. An empty match returns an empty list.
        namespace upvar [namespace parent] Kinds kinds
        set opts [Parse {session commands} {List groups or filter operations by declared kind}\
                          [list {-group= -help {Command group}}\
                                   [list -kind= -enum $kinds -help {Declared operation kind}]] $args]
        set kind [dict getdef $opts kind {}]
        if {[dict exists $opts group]} {
            return [Operations [dict get $opts group] $kind]
        }
        if {$kind eq {}} {
            return [Groups]
        }
        set result [list]
        foreach group [Groups] {
            foreach operation [Operations $group $kind] {
                lappend result [list $group $operation]
            }
        }
        return $result
    }
    proc Geometry {session args} {
        # Read or request the main window geometry without changing startup preferences.
        #  geometry - Optional Tk geometry, for example 1100x720+30+40.
        #
        # Use `session state normal` before resizing a maximized window.
        #
        # Synopsis: ?geometry?
        # Returns: Current Tk geometry on a query or the requested geometry on a write.
        set opts [Parse {session geometry} {Read or request the main window geometry} {
            {geometry -optional -help {Tk size, position or both}}
        } $args]
        return [WindowGeometry [Widget $session topWinPath] $opts]
    }

    proc State {session args} {
        # Read or request the main window state without changing startup preferences.
        #  state - Optional normal, zoomed (maximized) or iconic (minimized).
        #
        # Synopsis: ?state?
        # Returns: Current state on a query or the requested state on a write.
        set opts [Parse {session state} {Read or request the main window state} {
            {state -optional -enum {normal zoomed iconic} -help {Window state}}
        } $args]
        return [Call $session WindowState [Widget $session topWinPath] [dict getdef $opts state {}]]
    }
    proc Inspector {session args} {
        # Query or reveal a fixed Inspector page without replacing the inspected object.
        #  page - Optional page name, data or properties.
        #
        # Synopsis: ?page?
        # Returns: The selected page name, even when the pane is hidden.
        set opts [Parse {session inspector} {Query or show an Inspector page} {
            {page -optional -enum {data properties} -help {Page to reveal}}
        } $args]
        return [Call $session InspectorPage [dict getdef $opts page {}]]
    }
    proc Inspect {session args} {
        # Show an object in the fixed Properties page without changing the tree or waveform selection.
        #  kind - One of source, rawplot, trace, plot, track, waveform, cursor, pair or axis.
        #  target - Source name, trace path or plot title.
        #  member - RAW plot, track, waveform, cursor ID, pair ID or axis name.
        #  -track track - Track scope for a local Y axis name.
        #
        # `session properties track {Plot 1} track1` opens the track sheet.
        # Edits use `track configure` and preserve plot inheritance.
        #
        # Synopsis: kind target ?member? ?-track track?
        # Returns: An empty string.
        set opts [Parse {session properties} {Open the property editor} {
            {kind -enum {source rawplot trace plot track waveform axis cursor pair} -help {Object kind}}
            {target -help {Source name, trace path or plot title}}
            {member -optional -help {RAW plot, track, waveform, cursor ID, pair ID or axis name}}
            {-track= -help {Track scope for an axis}}
        } $args]
        dict with opts {}
        if {($kind in {rawplot track waveform axis cursor pair}) != [dict exists $opts member]} {
            return -code error {Supply a member name only for rawplot, track, waveform, cursor, pair and axis}
        }
        if {($kind ne {axis}) && [dict exists $opts track]} {
            return -code error {-track requires an axis target}
        }
        set reference {}
        switch -- $kind {
            source -
            rawplot {
                set owner [dict create source $target]
                if {$kind eq {rawplot}} {
                    dict set owner rawplot $member
                }
                set object [Owner $session $owner]
            }
            trace {
                set object [ResolveTrace $session $target]
            }
            plot -
            track -
            waveform -
            cursor -
            pair -
            axis {
                set object [dict get [Graph $session [dict create plot $target]] window]
                if {$kind eq {axis}} {
                    set reference [$object resolveAxis $member [dict getdef $opts track {}]]
                    Call $object CheckEditableAxis $reference
                } elseif {$kind eq {track}} {
                    if {$member ni [::spicetracesurfer::gui::commands::track::Order $object]} {
                        return -code error "Unknown track '$member'"
                    }
                    set reference $member
                } elseif {$kind eq {pair}} {
                    [$object cursors] pair info $member
                    set reference $member
                } elseif {$kind eq {cursor}} {
                    [$object cursors] configure $member {}
                    set reference $member
                } elseif {$kind eq {waveform}} {
                    set reference $member
                    if {$reference ni [$object graph element names]} {
                        return -code error "Unknown waveform '$reference'"
                    }
                }
            }
        }
        return [Call $session ShowProperties $kind $object $reference]
    }
    proc PropertyTarget {session args} {
        # Read the pinned object's current public address without revealing the Inspector.
        #
        # Returns: Arguments for `session properties`, or an empty list if no live target remains.
        Parse {session propertytarget} {Identify the inspected object} {} $args
        return [Call $session PropertyAddress]
    }
    proc PropertyList {session args} {
        # List field keys on the pinned sheet, including read-only rows.
        #
        # Returns: Keys in display order or an empty list when nothing is pinned.
        Parse {session propertylist} {List inspected property keys} {} $args
        Call $session PropertyAddress
        return [Call [Widget $session properties] Fields]
    }
    proc PropertyInfo {session args} {
        # Read a field without opening its editor.
        #  field - Key from `session propertylist`.
        #
        # Synopsis: field
        # Returns: A dictionary with label, value, editable, choices and editing. An active
        # editor also supplies draft. Choices are accepted command values in dropdown order.
        # For labelled references, display is the visible caption and value retains the key or key list.
        # For a colour field, colors maps supported special values to picker captions.
        set opts [Parse {session propertyinfo} {Inspect a property row} {
            {field -help {Property key}}
        } $args]
        Call $session PropertyAddress
        return [Call [Widget $session properties] FieldInfo [dict get $opts field]]
    }
    proc PickColor {session args} {
        # Open a colour picker for the pinned cursor or waveform.
        #  field - color, outline or fill where supported.
        #
        # Use `dialog draft` to set a Tk colour, then `dialog accept` or `dialog cancel`.
        set opts [Parse {session pickcolor} {Open the property colour picker} {
            {field -help {Colour property key}}
        } $args]
        Call $session PickColor [dict get $opts field]
        return
    }
    proc EditProperty {session args} {
        # Reveal the pinned sheet and start editing a writable field.
        #  field - Key from `session propertylist`.
        #
        # Synopsis: field
        # Returns: An empty string.
        set opts [Parse {session editproperty} {Open an inline property editor} {
            {field -help {Writable property key}}
        } $args]
        Call $session EditProperty [dict get $opts field]
        return
    }
    proc PropertyFilter {session args} {
        # Read or change the filter without changing the draft or committing a value.
        #  pattern - Optional substring or wildcard expression. Empty restores all choices.
        #
        # Synopsis: ?pattern?
        # Returns: Current pattern for the active choice editor.
        set opts [Parse {session propertyfilter} {Filter property choices} {
            {pattern -optional -help {Case-insensitive substring or pattern with * and ?}}
        } $args]
        Call $session PropertyAddress
        return [Call [Widget $session properties] FilterChoices $opts]
    }
    proc PropertyChoices {session args} {
        # Read the matching public keys of the active property dropdown.
        #
        # Returns: Choice keys in display order. Use propertyinfo for the complete list.
        Parse {session propertychoices} {List filtered property keys} {} $args
        Call $session PropertyAddress
        return [Call [Widget $session properties] FilterChoices {visible true}]
    }
    proc PropertyDraft {session args} {
        # Read or replace the active property draft without applying it.
        #  value - Optional literal text or a key from `session propertyinfo` choices.
        #    For a track checklist supply all or a Tcl list of track IDs.
        #
        # Invalid choices leave the current draft unchanged. Text validation runs on submission.
        #
        # Synopsis: ?value?
        # Returns: Entry text or a choice key. Raises an error without an active property editor.
        set opts [Parse {session propertydraft} {Read or replace the active property draft} {
            {value -optional -help {Replacement text or choice key}}
        } $args]
        Call $session PropertyAddress
        return [Call [Widget $session properties] Draft $opts]
    }
    proc CommitProperty {session args} {
        # Submit the current editor text or an explicit replacement through the owning command.
        #  value - Optional literal text or choice key. Use default to restore a trace's default axis.
        #
        # Validation errors leave the editor open for correction.
        #
        # Synopsis: ?value?
        # Returns: An empty string.
        set opts [Parse {session commitproperty} {Commit the active property edit} {
            {value -optional -help {Replacement text or choice key}}
        } $args]
        Call $session CommitProperty $opts
        return
    }
    proc CancelProperty {session args} {
        # Discard an unfinished property edit. Safe when no editor is open.
        #
        # Returns: An empty string.
        Parse {session cancelproperty} {Discard the active property edit} {} $args
        [Widget $session properties] cancel
        return
    }
    proc ResetProperties {session args} {
        # Discard any draft and reset the pinned plot, cursor, pair, axis or supported waveform.
        #
        # Returns: An empty string.
        Parse {session resetproperties} {Reset the inspected object's properties} {} $args
        Call $session PropertyAddress
        Call $session ResetProperties
        return
    }
    proc NameEdit {session args} {
        # Inspect the inline name editor without moving focus.
        #
        # Returns: A dictionary with kind, target and draft, or empty when idle.
        # The target is a source name, calculated trace path, script tab, plot tab or plot title.
        Parse {session nameedit} {Inspect the current inline rename} {} $args
        return [Call $session NameEdit]
    }
    proc NameDraft {session args} {
        # Read or replace the active source, calculated trace, script tab, plot tab or plot name without submitting it.
        #  name - Optional literal text. An empty string clears the entry.
        #
        # Synopsis: ?name?
        # Returns: Current entry text. Raises an error without an active inline name editor.
        set opts [Parse {session namedraft} {Read or replace the active inline name draft} {
            {name -optional -help {Replacement name or title}}
        } $args]
        return [Call $session NameDraft $opts]
    }
    proc CommitName {session args} {
        # Submit an inline rename, leaving rejected input open for correction.
        #  name - Optional replacement text. Omit to submit the current draft.
        #
        # Synopsis: ?name?
        # Returns: An empty string. Raises an error when idle or on validation failure.
        set opts [Parse {session commitname} {Submit the current inline rename} {
            {name -optional -help {Replacement name or title}}
        } $args]
        Call $session NameDraft $opts true
        return
    }
    proc CancelName {session args} {
        # Discard the current inline rename without changing the target.
        #
        # Returns: An empty string, including when idle.
        Parse {session cancelname} {Discard the current inline rename} {} $args
        Call [Widget $session dataPanel] CloseEditor
        [PlotLayout $session] canceltitle
        [[Widget $session editor] subwidget layoutManager] canceltitle
        return
    }
    proc Context {session args} {
        # Query or switch the embedded console namespace.
        #  target - Optional app or evaluator context.
        #
        # Both contexts expose `session`. Use `session context app` to return to the application.
        #
        # Synopsis: ?target?
        # Returns: The current context name, or the target of a custom TkCon context.
        set opts [Parse {session context} {Query or switch the console context} {
            {target -optional -enum {app evaluator} -help {Console context}}
        } $args]
        return [Call $session ConsoleContext [dict getdef $opts target {}]]
    }
    proc Evaluate {session args} {
        # Run a synchronous calculation without changing the console context.
        #  script - Tcl script evaluated in the persistent evaluator namespace.
        #
        # The application shorthand is `evaluate {script}`. Variables, procedures and completed
        # publications survive errors. Use braces to defer command substitution to the evaluator.
        #
        # Synopsis: script
        # Returns: The script result.
        set opts [Parse {session evaluate} {Run a calculation in the evaluator namespace} {
            {script -help {Tcl script to evaluate}}
        } $args]
        return [Call $session EvaluateScript [dict get $opts script]]
    }
    proc Close {session args} {
        # Close the application.
        #  -force - Skip all close questions and discard unsaved scripts.
        #
        # Enabled save prompts take precedence over the general question. Cancellation leaves the session open.
        # Closing the session destroys its window and removes its application command aliases.
        #
        # Synopsis: ?-force?
        # Returns: An empty string.
        set opts [Parse {session close} {Close the application} {
            {-force -help {Discard unsaved changes without prompting}}
        } $args]
        Call $session Close [dict exists $opts force]
        return
    }
}

namespace eval ::spicetracesurfer::gui::commands::dialog {
    namespace path [namespace parent]
    Register {
        info                  Info                  query
        locate                Locate                control
        directory             Directory             control
        usechanged            UseChanged            control
        choices               Choices               query
        visible               Visible               query
        filter                Filter                interface
        representation        Representation        interface
        representationfilter  RepresentationFilter  interface
        representationchoices RepresentationChoices query
        remember              Remember              interface
        draft                 Draft                 interface
        select                Select                interface
        toggle                Toggle                interface
        selectall             SelectAll             interface
        clear                 Clear                 interface
        accept                Accept                interface
        answer                Answer                interface
        cancel                Cancel                interface
        active                ActiveRow             query
        activate              Activate              interface
        see                   See                   interface
        view                  View                  interface
    }
    proc Locate {session args} {
        # Check a candidate file for one source in the recovery dialog.
        #  id - Saved source ID from dialog info.
        #  path - Replacement file. Omit to browse.
        # Synopsis: id ?path?
        set opts [Parse {dialog locate} {Locate a replacement file} {
            {id -help {Source ID}}
            {path -optional -help {Replacement path}}
        } $args]
        return [Call $session RecoveryAction locate $opts]
    }
    proc Directory {session args} {
        # Find matching files by basename and checksum in one directory.
        #  path - Directory to search. Omit to browse.
        # Synopsis: ?path?
        set opts [Parse {dialog directory} {Locate matching files together} {
            {path -optional -help {Directory to search}}
        } $args]
        return [Call $session RecoveryAction directory $opts]
    }
    proc UseChanged {session args} {
        # Approve or revoke the selected version of a changed file.
        #  id - Saved source ID.
        #  enabled - Boolean approval, default true.
        # Synopsis: id ?enabled?
        set opts [Parse {dialog usechanged} {Accept changed samples and mark dependent results stale} {
            {id -help {Source ID}}
            {enabled -optional -type boolean -default true -help {Approve this version}}
        } $args]
        return [Call $session RecoveryAction usechanged $opts]
    }
    proc ActiveRow {session args} {
        # Return the active selection-list key independently of the selection.
        Parse {dialog active} {Read the active list key} {} $args
        return [Call [Active $session] NavigateList active]
    }

    proc Activate {session args} {
        # Reveal and activate a visible choice without selecting it.
        #  key - Public choice key.
        set opts [Parse {dialog activate} {Activate a visible choice} {
            {key -help {Visible choice key}}
        } $args]
        Call [Active $session] NavigateList activate [dict get $opts key]
    }
    proc See {session args} {
        # Scroll to a visible choice without activating it.
        #  key - Public choice key.
        set opts [Parse {dialog see} {Reveal a visible choice} {
            {key -help {Visible choice key}}
        } $args]
        Call [Active $session] NavigateList see [dict get $opts key]
    }
    proc View {session args} {
        # Inspect or scroll the selection list.
        #  axis - x or y.
        #  operation - Optional moveto or scroll.
        #  amount - Fraction or signed count.
        #  units - Units or pages for scroll.
        #
        # Synopsis: axis ?moveto fraction|scroll count units|pages?
        set opts [Parse {dialog view} {Read or move the selection viewport} {
            {axis -enum {x y} -help {Direction}}
            {operation -optional -enum {moveto scroll} -help {Viewport operation}}
            {amount -optional -type double -help {Fraction or signed scroll count}}
            {units -optional -enum {units pages} -help {Scroll distance unit}}
        } $args]
        return [Call [Active $session] NavigateList view [dict get $opts axis] {*}[ScrollArguments $opts]]
    }
    proc Active {session} {
        # Require an active application form in the calling session.
        #  session - Owning session.
        set form [Call $session ActiveDialog]
        if {$form eq {}} {
            error {No application dialog is active}
        }
        return $form
    }
    proc Info {session args} {
        # Inspect the active application form without changing its grab or focus.
        #
        # Returns: An empty dictionary when idle. Otherwise type, title, label, draft, message, oktext and
        # canceltext. Colour forms use type color and a literal draft.
        # Script forms include targets. Choice forms expose choices and an optional remember flag. List forms include
        # multiple and choices. Recovery dialogs report path, rows, selected, ready and message.
        Parse {dialog info} {Inspect the active application dialog} {} $args
        set recovery [Call $session RecoveryInfo]
        if {$recovery ne {}} {return $recovery}
        set form [Call $session ActiveDialog]
        if {$form eq {}} {
            return
        }
        return [$form describe]
    }
    proc Choices {session args} {
        # List available choices on the current selection form.
        #
        # Returns: A dictionary mapping literal keys to labels in display order.
        Parse {dialog choices} {List choice keys and labels} {} $args
        return [[Active $session] choices]
    }
    proc Visible {session args} {
        # Read the filtered subset of dialog choices.
        #
        # Returns: Ordered dictionary of matching keys and labels.
        Parse {dialog visible} {List filtered dialog choices} {} $args
        return [[Active $session] visible]
    }
    proc Filter {session args} {
        # Change the selection filter without discarding hidden selections.
        #  pattern - Optional substring or wildcard expression. Empty restores all choices.
        #
        # Synopsis: ?pattern?
        # Returns: The current filter.
        set opts [Parse {dialog filter} {Filter a selection dialog} {
            {pattern -optional -help {Case-insensitive substring or pattern with * and ?}}
        } $args]
        set form [Active $session]
        if {[dict exists $opts pattern]} {
            return [$form filter [dict get $opts pattern]]
        }
        return [$form filter]
    }
    proc Representation {session args} {
        # Read or set the secondary choice on a single-selection form.
        #  value - Optional representation, e.g. real, imag, mag or ph for complex X.
        #
        # Synopsis: ?value?
        # Returns: Current value or empty if disabled.
        set opts [Parse {dialog representation} {Read or stage a representation} {
            {value -optional -help {Representation for the selected choice}}
        } $args]
        set form [Active $session]
        if {[dict exists $opts value]} {
            return [$form representation [dict get $opts value]]
        }
        return [$form representation]
    }
    proc RepresentationFilter {session args} {
        # Read or change the enabled representation filter without staging a choice.
        #  pattern - Optional case-insensitive substring or wildcard pattern. Empty restores all values.
        #
        # Synopsis: ?pattern?
        # Returns: The current pattern, independent of the main selection filter.
        set opts [Parse {dialog representationfilter} {Filter the representation dropdown} {
            {pattern -optional -help {Case-insensitive substring or pattern with * and ?}}
        } $args]
        set form [Active $session]
        if {[dict exists $opts pattern]} {
            return [$form representationfilter [dict get $opts pattern]]
        }
        return [$form representationfilter]
    }
    proc RepresentationChoices {session args} {
        # List matches in the enabled representation dropdown without opening it.
        #
        # Returns: Representation values in display order, or an empty list if none match.
        Parse {dialog representationchoices} {List matching representations} {} $args
        return [[Active $session] representationchoices]
    }
    proc Remember {session args} {
        # Read or change Remember this choice or Don't ask again on the active form.
        #  value - Optional boolean. Changes take effect only after successful acceptance.
        #
        # Synopsis: ?value?
        # Returns: Current boolean setting.
        set opts [Parse {dialog remember} {Read or set the active dialog checkbox} {
            {value -optional -type boolean -help {Remember the choice after acceptance}}
        } $args]
        set form [Active $session]
        if {[dict exists $opts value]} {
            return [$form remember [dict get $opts value]]
        }
        return [$form remember]
    }
    proc Draft {session args} {
        # Read or replace the entire draft without submitting it.
        #  value - Entry text, a script dictionary, one combobox value or a list of choice keys. Omit to query.
        #
        # Synopsis: ?value?
        # Returns: Entry text, a combobox value or selected keys in display order.
        set opts [Parse {dialog draft} {Read or replace the dialog draft} {
            {value -optional -help {Literal text or list of choice keys}}
        } $args]
        set form [Active $session]
        if {[dict exists $opts value]} {
            return [$form draft [dict get $opts value]]
        }
        return [$form value]
    }
    proc Select {session args} {
        # Replace the selection with one choice.
        #  key - Literal key from `dialog choices`, such as a trace path or default.
        #
        # Synopsis: key
        # Returns: A combobox value or a one-item list containing the selected key.
        set opts [Parse {dialog select} {Select a single choice by key} {
            {key -help {Choice key}}
        } $args]
        if {[Call $session RecoveryInfo] ne {}} {
            return [Call $session RecoveryAction select [dict create id [dict get $opts key]]]
        }
        return [[Active $session] choose select [dict get $opts key]]
    }
    proc Toggle {session args} {
        # Toggle a choice. Adding a key in single-selection mode replaces the previous one.
        #  key - Literal key from `dialog choices`.
        #
        # Synopsis: key
        # Returns: Selected keys in display order.
        set opts [Parse {dialog toggle} {Toggle a choice by key} {
            {key -help {Choice key}}
        } $args]
        return [[Active $session] choose toggle [dict get $opts key]]
    }
    proc SelectAll {session args} {
        # Select all visible choices on a multiple-selection form.
        #
        # Returns: Selected keys in display order, including hidden selections.
        Parse {dialog selectall} {Select all visible choices in a multiple-selection dialog} {} $args
        return [[Active $session] choose selectall]
    }
    proc Clear {session args} {
        # Clear visible choices in multiple mode or clear a single selection.
        #
        # Returns: Remaining selection. Use an empty draft to clear every key.
        Parse {dialog clear} {Clear the selection} {} $args
        return [[Active $session] choose clear]
    }
    proc Answer {session args} {
        # Answer the active confirmation. The no response discards unsaved changes on a Save prompt.
        #  response - yes, no or cancel.
        # Synopsis: yes|no|cancel
        set opts [Parse {dialog answer} {Answer a confirmation dialog} {
            {response -enum {yes no cancel} -help {Confirmation response}}
        } $args]
        return [[Active $session] answer [dict get $opts response]]
    }
    proc Accept {session args} {
        # Submit the current draft through the OK callback.
        #
        # Returns: An empty string on success. Validation errors leave the form open.
        Parse {dialog accept} {Submit the active dialog} {} $args
        if {[Call $session RecoveryInfo] ne {}} {return [Call $session RecoveryAction accept]}
        Call [Active $session] Submit false
        return
    }
    proc Cancel {session args} {
        # Close the active application form without invoking the callback.
        #
        # Returns: An empty string, including when idle.
        Parse {dialog cancel} {Discard the active dialog} {} $args
        if {[Call $session RecoveryInfo] ne {}} {return [Call $session RecoveryAction cancel]}
        set form [Call $session ActiveDialog]
        if {$form ne {}} {
            $form destroy
        }
        return
    }
}

namespace eval ::spicetracesurfer::gui::commands::prefs {
    namespace path [namespace parent]
    Register {
        get           Get           query
        set           Set           mutation
        reset         Reset         mutation
        path          Path          query
        directory     Directory     query
        save          Save          control
        load          Load          control
        show          Show          interface
        visible       Visible       query
        pages         Pages         query
        page          Page          interface
        sections      Sections      query
        section       Section       interface
        draft         Draft         interface
        pickcolor     PickColor     interface
        filter        Filter        interface
        choices       Choices       query
        defaults      Defaults      interface
        apply         Apply         interface
        accept        Accept        interface
        hide          Hide          interface
    }
    proc Options {} {
        # Derive identical switches, validators and help for committed and draft edits.
        set class ::spicetracesurfer::gui::Session
        set fields [$class preferenceFields [$class preferenceSpec]]
        set options [list]
        foreach option [$class preferenceArguments $fields] key [dict keys $fields] {
            set help [dict get $fields $key label]
            if {$key eq {plotRenderer}} {
                append help " ([join [::spicetracesurfer::gui::PlotPreferences renderers] {, }])"
            }
            lappend options [linsert $option end -help $help]
        }
        return $options
    }
    proc Window {session} {
        # Require an open dialog so a command cannot access a discarded draft.
        #  session - Owning session.
        set window [Call $session OpenPreferencesWindow]
        if {$window eq {}} {
            return -code error {Preferences window is closed. Use "prefs show" first.}
        }
        return $window
    }
    proc Get {session args} {
        # Read all preferences or one key.
        #  -key name - Preference name without a dash.
        #
        # Keys are case-sensitive. For example, use `prefs get -key traceLabelFormat`.
        #
        # Synopsis: ?-key name?
        # Returns: The current preference dictionary or the value of the requested key.
        set opts [Parse {prefs get} {Read all preferences or one key} {
            {-key= -help {Preference name without a dash}}
        } $args]
        if {[dict exists $opts key]} {
            return [$session preferences -[dict get $opts key]]
        }
        return [$session preferences]
    }
    proc Set {session args} {
        # Apply one or more session preferences.
        #  -opaqueResize boolean - Resize panes and Cartesian tracks continuously while dragging, or on release if
        #   false.
        #  -winMaximized boolean - Start the main window maximized.
        #  -winWidth pixels - Initial window width, at least 640 pixels.
        #  -winHeight pixels - Initial window height, at least 480 pixels.
        #  -theme theme - Use `light`, `dark`, `plan9` or `plan9-dark`.
        #  -fontFamily family - Interface font family or `default`.
        #  -fontSize points - Interface font size from 6 to 40 points.
        #  -fixedFontFamily family - Fixed-width font family or `default`.
        #  -fixedFontSize points - Fixed-width font size from 6 to 40 points.
        #  -rawDialect mode - RAW reader default, ask (default), generic or ltspice.
        #  -dataGroupByType boolean - Group traces by physical type within each owner.
        #  -dataShowHeadings boolean - Show column headings in the data tree.
        #  -showPlotTitles boolean - Display pane titles on graphs.
        #  -showPlotLegend boolean - Display graph legends.
        #  -graphLegendPosition site - Cartesian global legend margin, left, right (default), top or bottom.
        #  -graphLegendRows count - Top or bottom rows, 0 for automatic wrapping or 1 for a horizontal row.
        #  -polarLegendPosition site - Outside margin (default top) or inside Tk anchor for polar plots.
        #  -polarLegendRows count - Polar top or bottom legend rows, initially automatic.
        #  -smithLegendPosition site - Outside margin (default top) or inside Tk anchor for Smith charts.
        #  -smithLegendRows count - Smith top or bottom legend rows, initially automatic.
        #  -smithAngleUnits units - Smith angle input and closest results, radians (default) or degrees.
        #  -smithDataCoordinates mode - Real Gamma pairs, cartesian (default) or polar (angle, radius).
        #  -smithGrid mode - Smith grid family, impedance (default), admittance or both.
        #  -smithDataFormat quantity - Complex Smith input, gamma (default), impedance or admittance.
        #  -smithZ0 ohms - Positive finite Smith reference impedance, initially 50 ohms.
        #  -polarDataCoordinates mode - Default real polar input, cartesian or polar (angle, radius).
        #  -polarAngleUnits units - Polar angle input and closest results, radians (default) or degrees.
        #  -phaseUnits units - Degrees or radians for new automatic phase results. Existing samples are preserved.
        #  -traceLabelFormat format - Use `short`, `plot` or `full` waveform labels.
        #  -trackResize boolean - Allow interactive Cartesian track resizing. Defaults to true.
        #  -trackScroll boolean - Scroll fixed-height tracks. Defaults to false.
        #  -trackLegendPosition anchor - Default anchor inside Cartesian tracks, initially `ne` (top right).
        #  -trackLegendMode mode - Use `global`, `perTrack` or `both` for track legends.
        #  -plotRenderer preset - Screen renderer for following plots. Starts at cairo-fast when available.
        #    Use default to restore the original RBC and Tk settings.
        #  -plotGrid mode - Set grid visibility to `default`, `on` or `off`.
        #  -followTrace boolean - Reveal the destination and focus it unless the console has focus.
        #  -plotTooltips boolean - Show plot pane tooltips.
        #  -plotShowStructure boolean - Outline plot split regions.
        #  -cursorTrackScope scope - New vertical cursor gestures use all tracks or the current track.
        #  -cursorCrossing policy - Crossing for new Cartesian cursors, continuous, first, last, nearest (default) or
        #   all.
        #  -cursorShowCoordinate boolean - Show the fixed X or Y on Cartesian guides.
        #  -cursorShowCrossings boolean - Label Cartesian intersections.
        #  -cursorChartShowCoordinate boolean - Show real and imaginary guide coordinates on polar and Smith charts.
        #  -cursorChartShowCrossings boolean - Label chart intersections in the current crosshair format.
        #  -cursorFormat pattern - Table and cursor label format such as %.*g, %.3f, %.3e, engineering or eng:%.3f.
        #  -cursorDigits digits - Precision from 1 to 17 for dynamic precision and engineering.
        #  -cursorPairLabelPosition side - Vertical and chart pair boxes, top, bottom or hidden.
        #  -cursorHorizontalPairLabelPosition side - Horizontal pair boxes, left, right or hidden.
        #  -cursorLabelPosition side - Vertical guide label end, top or bottom.
        #  -cursorHorizontalLabelPosition side - Horizontal guide label end, left or right.
        #  -cursorChartLabelPosition ends - Polar and Smith label ends, topleft, topright, bottomleft or bottomright.
        #  -cursorColorMode mode - Fixed colour (fixed) or a stable per-plot palette (sequence).
        #  -cursorColor colour - Fixed Tk colour or auto to use the foreground.
        #
        # Supply at least one option and value. Omitted keys retain their values. Plot settings propagate to plots
        # that follow session preferences. The startup geometry options take effect when a window is created.
        #
        # Synopsis: option value ?option value ...?
        # Returns: The complete preference dictionary after the update.
        set opts [Parse {prefs set} {Apply one or more session preferences} [Options] $args]
        if {![dict size $opts]} {
            return -code error {Supply at least one preference}
        }
        set before [$session preferences]
        set result [$session preferences {*}[Switches $opts]]
        set changes [list]
        dict for {key value} $result {
            if {$value ne [dict get $before $key]} {
                lappend changes $key
            }
        }
        if {[llength $changes]} {
            set level [expr {[llength $changes] == 1 ? {debug} : {info}}]
            Call $session Log $level preferences "Applied [llength $changes] preferences" [dict create fields $changes]
        }
        return $result
    }
    proc Reset {session args} {
        # Restore the application defaults.
        #
        # Applies the defaults through the same update path as `prefs set`. Local plot overrides remain in effect.
        #
        # Returns: The complete dictionary of default preferences.
        Parse {prefs reset} {Restore the application defaults} {} $args
        $session resetPreferences
        Call $session Log notice preferences {Restored default preferences}
        return [$session preferences]
    }
    proc Path {session args} {
        # Return the default preferences filename without creating it.
        #
        # Returns: Absolute filename or an empty string when global settings are disabled.
        Parse {prefs path} {Read the default preferences filename} {} $args
        return [Call $session PreferencePath]
    }
    proc Directory {session args} {
        # Return the default configuration directory without creating it.
        #
        # Returns: Absolute directory or an empty string when global settings are disabled.
        Parse {prefs directory} {Read the configuration directory} {} $args
        set path [Call $session PreferencePath]
        if {$path ne {}} {
            return [file dirname $path]
        }
        return
    }
    proc Save {session args} {
        # Save committed preferences for future launches or export them to a file.
        #  file - Optional destination. An existing file is replaced.
        #
        # Use prefs apply first to include an open draft. Saving never enters the recording.
        #
        # Synopsis: ?file?
        # Returns: Absolute destination filename.
        set opts [Parse {prefs save} {Save committed preferences} {
            {file -optional -help {Destination file, defaults to the global preferences file}}
        } $args]
        if {[dict exists $opts file] && ([dict get $opts file] eq {})} {
            return -code error {Expected a non-empty preferences filename}
        }
        set path [Call $session PreferencePath [dict getdef $opts file {}]]
        if {$path eq {}} {
            return -code error {Global preferences are disabled. Supply an explicit filename.}
        }
        return [Call $session SavePreferences $path]
    }
    proc Load {session args} {
        # Replace current preferences and any open draft with saved values.
        #  file - Optional source file. Omit to reload the global preferences.
        #
        # Missing fields revert to factory defaults. Only changed settings enter the recording as prefs set.
        #
        # Synopsis: ?file?
        # Returns: Committed preferences dictionary.
        set opts [Parse {prefs load} {Load saved preferences} {
            {file -optional -help {Source file, defaults to the global preferences file}}
        } $args]
        if {[dict exists $opts file] && ([dict get $opts file] eq {})} {
            return -code error {Expected a non-empty preferences filename}
        }
        set path [Call $session PreferencePath [dict getdef $opts file {}]]
        if {$path eq {}} {
            return -code error {Global preferences are disabled. Supply an explicit filename.}
        }
        return [Call $session LoadPreferences $path]
    }
    proc Show {session args} {
        # Open the preferences window.
        #
        # Opens the preferences dialog with the current settings. Apply or OK commits the draft.
        #
        # Returns: An empty string.
        Parse {prefs show} {Open the preferences window} {} $args
        $session showPreferences
        return
    }
    proc PickColor {session args} {
        # Open the themed colour picker in Preferences. Acceptance edits only the draft.
        #  option - Colour option such as -cursorColor.
        set opts [Parse {prefs pickcolor} {Choose a draft preference colour} {
            {option -help {Colour preference switch}}
        } $args]
        set key [string trimleft [dict get $opts option] -]
        [Window $session] pickColor $key
    }
    proc Visible {session args} {
        # Check whether the preferences window is open without creating it.
        #
        # Returns: 1 while open or 0 when closed.
        Parse {prefs visible} {Check whether Preferences is open} {} $args
        return [expr {[Call $session OpenPreferencesWindow] ne {}}]
    }
    proc Pages {session args} {
        # List available preference pages without opening the window.
        #
        # Returns: Page names in notebook order.
        Parse {prefs pages} {List preference page names} {} $args
        set names {}
        foreach {name title fields} [::spicetracesurfer::gui::Session preferenceSpec] {
            if {[dict size $fields]} {
                lappend names $name
            }
        }
        return $names
    }
    proc Page {session args} {
        # Query or select a page in the open window.
        #  name - Optional page name from `prefs pages`.
        #
        # Synopsis: ?name?
        # Returns: The selected page name.
        set opts [Parse {prefs page} {Query or select a preference page}\
                          [list [list name -optional -enum [Pages $session] -help {Page name}]] $args]
        return [Call [Window $session] Page [dict getdef $opts name {}]]
    }
    proc Sections {session args} {
        # List the top tabs of a preference page without opening the window.
        #  page - Page name from prefs pages.
        #
        # Synopsis: page
        # Returns: Ordered section names, or an empty list for a flat page.
        set opts [Parse {prefs sections} {List preference sections}\
                          [list [list page -enum [Pages $session] -help {Page name}]] $args]
        foreach {name title fields} [::spicetracesurfer::gui::Session preferenceSpec] {
            if {$name eq [dict get $opts page]} {
                return [lmap {section label options} [dict getdef $fields sections {}] {set section}]
            }
        }
    }
    proc Section {session args} {
        # Query or select a section of the current preference page.
        #  name - Optional section name from prefs sections.
        #
        # Synopsis: ?name?
        # Returns: Active section name or an empty string for a flat page.
        set opts [Parse {prefs section} {Query or select the current preference section} {
            {name -optional -help {Section name}}
        } $args]
        return [Call [Window $session] Section [dict getdef $opts name {}]]
    }
    proc Draft {session args} {
        # Read or update the open dialog's draft using the switches accepted by `prefs set`.
        #  option - Preference switch such as `-theme`.
        #  value - Proposed value. Omit it for a single-option query.
        #
        # A write validates every supplied pair before changing any field. Unrelated fields retain
        # their current text, including incomplete input. Apply or accept to commit.
        #
        # Synopsis: ?option ?value ?option value ...???
        # Returns: One value for a single switch, otherwise the draft dictionary keyed like `prefs get`.
        if {[llength $args] == 1 && $args ne {-help}} {
            set option [lindex $args 0]
            set key [string range $option 1 end]
            set values [Call [Window $session] Draft]
            if {![string match -* $option] || ![dict exists $values $key]} {
                return -code error "Unknown preference '$option'"
            }
            return [dict get $values $key]
        }
        set opts [Parse {prefs draft} {Read all fields, query one switch or edit option/value pairs} [Options] $args]
        return [Call [Window $session] Draft $opts]
    }
    proc Filter {session args} {
        # Read or change one preference search without selecting a value or opening its dropdown.
        #  option - Choice field switch such as `-fontFamily` or `-theme`.
        #  pattern - Optional case-insensitive substring or wildcard pattern. Empty restores all choices.
        #
        # Synopsis: option ?pattern?
        # Returns: Current filter for this field in the open Preferences window.
        set opts [Parse {prefs filter} {Filter a preference dropdown without editing the draft} {
            {option -help {Choice preference switch such as -fontFamily}}
            {pattern -optional -help {Case-insensitive substring or pattern with * and ?}}
        } $args]
        return [Call [Window $session] FilterChoices $opts]
    }
    proc Choices {session args} {
        # List the current matches for a preference in the open window.
        #  option - Choice field switch such as `-fixedFontFamily`.
        #
        # Synopsis: option
        # Returns: Values in display order. Stage a selection with `prefs draft`.
        set opts [Parse {prefs choices} {List matching preference values} {
            {option -help {Choice preference switch such as -fontFamily}}
        } $args]
        dict set opts visible true
        return [Call [Window $session] FilterChoices $opts]
    }
    proc Defaults {session args} {
        # Restore defaults in the open draft, leaving committed preferences unchanged.
        #
        # Returns: The updated draft dictionary.
        Parse {prefs defaults} {Restore defaults in the draft} {} $args
        set window [Window $session]
        Call $window LoadDraft {}
        return [Call $window Draft]
    }
    proc Apply {session args} {
        # Commit the open draft through `prefs set` and keep the window open.
        #
        # Returns: The committed preferences. Validation errors leave the draft available for correction.
        Parse {prefs apply} {Apply the draft and keep Preferences open} {} $args
        return [Call [Window $session] CommitDraft false]
    }
    proc Accept {session args} {
        # Commit the open draft through `prefs set` and close the window on success.
        #
        # Returns: The committed preferences.
        Parse {prefs accept} {Apply the draft and close Preferences} {} $args
        return [Call [Window $session] CommitDraft true]
    }
    proc Hide {session args} {
        # Cancel pending changes without reversing a previous Apply. Safe when already closed.
        #
        # Returns: An empty string.
        Parse {prefs hide} {Close Preferences without applying pending edits} {} $args
        set window [Call $session OpenPreferencesWindow]
        if {$window ne {}} {
            $window hide
        }
        return
    }
}

namespace eval ::spicetracesurfer::gui::commands::console {
    namespace path [namespace parent]
    Register {
        configure         Configure     configuration
        text              Text          query
        clear             Clear         interface
        draft             Draft         interface
        cancel            Cancel        interface
        submit            Submit        control
        history           History       query
        recall            Recall        interface
        previous          Previous      interface
        next              Next          interface
        searchhistory     Searchhistory interface
        namespace         Namespace     interface
        load              Load          control
        save              Save          control
        saveas            Saveas        interface
        select            Select        interface
        copy              Copy          interface
        cut               Cut           interface
        paste             Paste         interface
        find              Find          interface
        finddraft         FindDraft     interface
        findclose         FindClose     interface
        error             ShowError     interface
        packages          Packages      interface
        about             About         interface
        inspect           Inspect       interface
        zoom              Zoom          configuration
        yview             YView         interface
        see               See           interface
        cursor            Cursor        interface
        complete          Complete      interface
    }
    proc YView {session args} {
        # Inspect or scroll the console viewport.
        #  operation - Optional moveto or scroll.
        #  amount - Fraction or signed count.
        #  units - Units or pages for scroll.
        #
        # Synopsis: ?moveto fraction|scroll count units|pages?
        set opts [Parse {console yview} {Read or move the console viewport} {
            {operation -optional -enum {moveto scroll} -help {Viewport operation}}
            {amount -optional -type double -help {Fraction or signed scroll count}}
            {units -optional -enum {units pages} -help {Scroll distance unit}}
        } $args]
        set w $::tkcon::PRIV(console)
        $w yview {*}[ScrollArguments $opts]
        return [$w yview]
    }
    proc See {session args} {
        # Reveal a Tk text index without moving the insertion cursor.
        #  index - Text index, including insert or end.
        set opts [Parse {console see} {Reveal a console text index} {
            {index -help {Tk text index}}
        } $args]
        $::tkcon::PRIV(console) see [dict get $opts index]
    }
    proc Cursor {session args} {
        # Read or move the insertion point within the editable draft.
        #  index - Optional Tk text index. The draft begins at limit.
        #
        # Synopsis: ?index?
        set opts [Parse {console cursor} {Read or position the console insertion cursor} {
            {index -optional -help {Text index from limit to end-1c}}
        } $args]
        set w $::tkcon::PRIV(console)
        if {[dict exists $opts index]} {
            set index [$w index [dict get $opts index]]
            if {[$w compare $index < limit] || [$w compare $index > end-1c]} {
                error {Expected a position within the console draft}
            }
            $w mark set insert $index
            $w see insert
        }
        return [$w index insert]
    }
    proc Complete {session args} {
        # Apply TkCon completion at the insertion point and return the draft.
        #  kind - auto, command, variable or file.
        #
        # Synopsis: ?kind?
        set opts [Parse {console complete} {Complete the current console token} {
            {kind -optional -enum {auto command variable file} -default auto -help {Completion source}}
        } $args]
        set w $::tkcon::PRIV(console)
        if {[$w compare insert > limit] && [$w compare insert <= end-1c]} {
            ::tkcon::Expand $w [dict get {auto {} command proc variable var file path} [dict get $opts kind]]
        }
        return [$w get limit end-1c]
    }
    proc Namespace {session args} {
        # Read or switch to an existing absolute Tcl namespace.
        #  name - Absolute namespace name.
        #
        # Synopsis: ?name?
        set opts [Parse {console namespace} {Read or switch to an existing absolute Tcl namespace} {
            {name -optional -help {Absolute namespace name}}
        } $args]
        if {[dict exists $opts name]} {
            set name [dict get $opts name]
            if {![string match ::* $name] || ![namespace exists $name]} {
                return -code error {Expected an existing absolute namespace}
            }
            ::tkcon::Context namespace $name
        }
        return [lindex [::tkcon::Context] 1]
    }
    proc Load {session args} {
        # Source a trusted Tcl script in the current console context.
        #  file - Script path or omit to open the file picker.
        #
        # Synopsis: ?file?
        set opts [Parse {console load} {Source a trusted Tcl script in the current console context} {
            {file -optional -help {Script path or omit to open the file picker}}
        } $args]
        if {[dict exists $opts file]} {
            return [::tkcon::EvalAttached [list source [dict get $opts file]]]
        }
        return [::tkcon::Load]
    }
    proc Save {session args} {
        # Save a console transcript to a file.
        #  file - Destination file.
        #  -type value - Part of the transcript to save.
        #  -force value - Replace an existing file.
        #
        # Synopsis: file ?-type part? ?-force boolean?
        set opts [Parse {console save} {Save a console transcript to a file} {
            {file -help {Destination file}}
            {-type= -enum {all history stdin stdout stderr} -default all -help {Part of the transcript to save}}
            {-force= -type boolean -default false -help {Replace an existing file}}
        } $args]
        set file [file normalize [dict get $opts file]]
        set mode {WRONLY CREAT EXCL}
        if {[dict get $opts force]} {
            set mode w
        }
        ::tkcon::Save $file [dict get $opts type] {} $mode
        return $file
    }
    proc Saveas {session args} {
        # Choose a console transcript destination.
        #  -type value - Part of the transcript to save.
        #
        # Synopsis: ?-type part?
        set opts [Parse {console saveas} {Choose a console transcript destination} {
            {-type= -enum {all history stdin stdout stderr} -default all -help {Part of the transcript to save}}
        } $args]
        ::tkcon::Save {} [dict get $opts type]
        return
    }
    proc Select {session args} {
        # Query or change the console text selection.
        #  first - Tk text index, all or none.
        #  last - Exclusive end index.
        #
        # Synopsis: ?all|none|first last?
        set opts [Parse {console select} {Query or change the console text selection} {
            {first -optional -help {Tk text index, all or none}}
            {last -optional -help {Exclusive end index}}
        } $args]
        set w $::tkcon::PRIV(console)
        if {[dict exists $opts first]} {
            set first [dict get $opts first]
            if {[dict exists $opts last]} {
                set first [$w index $first]
                set last [$w index [dict get $opts last]]
            } elseif {$first eq {all}} {
                set first 1.0
                set last end-1c
            } elseif {$first eq {none}} {
                set first 1.0
                set last 1.0
            } else {
                return -code error {Expected all, none or two text indices}
            }
            $w tag remove sel 1.0 end
            $w tag add sel $first $last
        }
        return [$w tag ranges sel]
    }
    proc Copy {session args} {
        # Copy selected text.
        Parse {console copy} {Copy selected text} {} $args
        ::tkcon::Copy $::tkcon::PRIV(console)
        return
    }
    proc Cut {session args} {
        # Cut selected input or copy protected output.
        Parse {console cut} {Cut selected input or copy protected output} {} $args
        ::tkcon::Cut $::tkcon::PRIV(console)
        return
    }
    proc Paste {session args} {
        # Paste clipboard text using TkCon including multiline execution.
        Parse {console paste} {Paste clipboard text using TkCon including multiline execution} {} $args
        ::tkcon::Paste $::tkcon::PRIV(console)
        return
    }
    proc FindState {} {
        # Read the shared search fields without mapping a dialog.
        return [dict create text $::tkcon::PRIV(find) case $::tkcon::PRIV(find,case) regexp $::tkcon::PRIV(find,reg)]
    }
    proc FindDraft {session args} {
        # Read or change search fields without evaluating an incomplete pattern.
        # Synopsis: ?-text pattern? ?-case bool? ?-regexp bool?
        set opts [Parse {console finddraft} {Read or edit the console search fields} {
            {-text= -help {Pattern draft}}
            {-case= -type boolean -help {Case sensitive}}
            {-regexp= -type boolean -help {Use regular expressions}}
        } $args]
        dict for {key value} $opts {
            set field [dict get {text find case find,case regexp find,reg} $key]
            set ::tkcon::PRIV($field) $value
        }
        return [FindState]
    }
    proc FindClose {session args} {
        # Dismiss the Find window and remove its match highlighting.
        #  -destroy - Reproduce window manager closure, preserving existing matches.
        # Synopsis: ?-destroy?
        set opts [Parse {console findclose} {Close the console search window} {
            {-destroy -help {Destroy the window without clearing highlighted matches}}
        } $args]
        set box $::tkcon::PRIV(base).find
        if {[winfo exists $box]} {
            if {[dict exists $opts destroy]} {
                destroy $box
            } else {
                $box.btn.dis invoke
            }
        }
        return
    }
    proc Find {session args} {
        # Highlight matches or open the Find dialog.
        #  text - Search text, empty clears matches.
        #  -case value - Case sensitive.
        #  -regexp value - Use a regular expression.
        #
        # Synopsis: ?text? ?-case boolean? ?-regexp boolean?
        set opts [Parse {console find} {Highlight matches or open the Find dialog} {
            {text -optional -help {Search text, empty clears matches}}
            {-case= -type boolean -default false -help {Case sensitive}}
            {-regexp= -type boolean -default false -help {Use a regular expression}}
        } $args]
        set w $::tkcon::PRIV(console)
        if {![dict exists $opts text]} {
            ::tkcon::FindBox $w
            return
        }
        return [::tkcon::Find $w [dict get $opts text] -case [expr {!![dict get $opts case]}]\
                        -regexp [expr {!![dict get $opts regexp]}]]
    }
    proc ShowError {session args} {
        # Show the last TkCon error details.
        Parse {console error} {Show the last TkCon error details} {} $args
        if {![info exists ::tkcon::PRIV(errorInfo)]} {
            set ::tkcon::PRIV(errorInfo) {}
        }
        ::tkcon::tkcon error
        return
    }
    proc Packages {session args} {
        # Open the embedded package manager.
        Parse {console packages} {Open the embedded package manager} {} $args
        ::tkcon::InterpPkgs {} slave
        return
    }
    proc About {session args} {
        # Show TkCon version information.
        Parse {console about} {Show TkCon version information} {} $args
        ::tkcon::About
        return
    }
    proc Inspect {session args} {
        # Open the TkCon viewer for a procedure, variable or file.
        #  kind - Object kind.
        #  name - Object name or file path.
        set opts [Parse {console inspect} {Open the TkCon viewer for a procedure, variable or file} {
            {kind -enum {proc var file} -help {Object kind}}
            {name -help {Object name or file path}}
        } $args]
        ::tkcon::edit -type [dict get $opts kind] -- [dict get $opts name]
        return
    }
    proc Zoom {session args} {
        # Read or adjust the local TkCon font size.
        #  size - Point size from 6 to 64 or in, out or reset.
        #
        # Synopsis: ?size?
        set opts [Parse {console zoom} {Read or adjust the local TkCon font size} {
            {size -optional -help {Point size from 6 to 64 or in, out or reset}}
        } $args]
        set font [::tkcon::FontName tkconfixed]
        if {[dict exists $opts size]} {
            set size [dict get $opts size]
            switch -- $size {
                in {
                    ::tkcon::ResizeUp
                }
                out {
                    ::tkcon::ResizeDn
                }
                reset {
                    ::tkcon::ResizeReset
                }
                default {
                    if {![string is integer -strict $size] || $size < 6 || $size > 64} {
                        return -code error {Expected in, out, reset or a point size from 6 to 64}
                    }
                    ::tkcon::ResizeSet [expr {$size - [font configure $font -size]}]
                }
            }
        }
        return [font configure $font -size]
    }
    proc Text {session args} {
        # Return the complete transcript including pending input.
        Parse {console text} {Return the complete transcript including pending input} {} $args
        return [$::tkcon::PRIV(console) get 1.0 end-1c]
    }
    proc Clear {session args} {
        # Clear the transcript and retain pending input.
        Parse {console clear} {Clear the transcript and retain pending input} {} $args
        set w $::tkcon::PRIV(console)
        if {[$w compare limit == end]} {
            # The submitting evaluator will issue its own prompt on return.
            ::tkcon::clear
            return
        }
        set input [$w get limit end-1c]
        ::tkcon::clear
        ::tkcon::Prompt
        ::tkcon::Recall $w $input
        return
    }
    proc Draft {session args} {
        # Read or replace pending input without executing it.
        #  text - Literal input including newlines.
        #
        # Synopsis: ?text?
        set opts [Parse {console draft} {Read or replace pending input without executing it} {
            {text -optional -help {Literal input including newlines}}
        } $args]
        set w $::tkcon::PRIV(console)
        if {[dict exists $opts text]} {
            ReplaceInput [dict get $opts text]
        }
        return [$w get limit end-1c]
    }
    proc Cancel {session args} {
        # Discard pending input.
        Parse {console cancel} {Discard pending input} {} $args
        ReplaceInput {}
    }
    proc Submit {session args} {
        # Submit pending input through TkCon in the active context.
        Parse {console submit} {Submit pending input through TkCon in the active context} {} $args
        set w $::tkcon::PRIV(console)
        if {[$w compare limit < end-1c]} {
            ::tkcon::Eval $w
        }
        return
    }
    proc History {session args} {
        # Return retained command IDs and scripts in chronological order.
        Parse {console history} {Return retained command IDs and scripts in chronological order} {} $args
        set next [::tkcon::EvalSlave history nextid]
        set first [expr {max(1, $next - [::tkcon::EvalSlave history keep])}]
        set result [dict create]
        for {set id $first} {$id < $next} {incr id} {
            if {![catch {::tkcon::EvalSlave history event $id} script]} {
                dict set result $id $script
            }
        }
        return $result
    }
    proc Recall {session args} {
        # Recall a retained history entry into the input.
        #  id - Positive history ID.
        #  -execute value - Immediately submit as in the History menu.
        #
        # Synopsis: id ?-execute boolean?
        set opts [Parse {console recall} {Recall a retained history entry into the input} {
            {id -type integer -help {Positive history ID}}
            {-execute= -type boolean -default false -help {Immediately submit as in the History menu}}
        } $args]
        set id [dict get $opts id]
        if {($id < 1) || [catch {::tkcon::EvalSlave history event $id} script]} {
            return -code error "Unknown history ID '$id'"
        }
        ReplaceInput $script
        set ::tkcon::PRIV(event) $id
        if {[dict get $opts execute]} {
            ::tkcon::Eval $::tkcon::PRIV(console)
        }
        return
    }
    proc Previous {session args} {
        # Recall the previous command.
        Parse {console previous} {Recall the previous command} {} $args
        return [Navigate -1]
    }
    proc Next {session args} {
        # Recall the next command or restore saved input.
        Parse {console next} {Recall the next command or restore saved input} {} $args
        return [Navigate 1]
    }
    proc Searchhistory {session args} {
        # Search history by literal substring and return matching input.
        #  text - Nonempty substring.
        #  -direction value - Search direction.
        #
        # Synopsis: text ?-direction previous|next?
        set opts [Parse {console searchhistory} {Search history by literal substring and return matching input} {
            {text -help {Nonempty substring}}
            {-direction= -enum {previous next} -default previous -help {Search direction}}
        } $args]
        set text [dict get $opts text]
        if {$text eq {}} {
            return -code error {Expected nonempty search text}
        }
        set step [expr {[dict get $opts direction] eq {previous} ? -1 : 1}]
        set entries [History $session]
        set id $::tkcon::PRIV(event)
        while {[dict exists $entries [incr id $step]]} {
            set script [dict get $entries $id]
            if {[string first $text $script] >= 0} {
                Recall $session $id
                return $script
            }
        }
        return
    }
    proc ReplaceInput {text} {
        # Replace the editable suffix using the same highlighting as history recall.
        #  text - Literal command draft.
        set w $::tkcon::PRIV(console)
        if {[$w compare limit == end]} {
            error {Use the draft after the active TkCon command returns}
        }
        set ::tkcon::PRIV(event) [::tkcon::EvalSlave history nextid]
        set ::tkcon::PRIV(cmdbuf) $text
        ::tkcon::Recall $w $text
        $w mark set insert end-1c
        return
    }
    proc Navigate {step} {
        # Return the command recalled by TkCon, preserving its saved draft.
        #  step - Signed history increment.
        ::tkcon::Event $step
        return [$::tkcon::PRIV(console) get limit end-1c]
    }
    proc Configure {session args} {
        # Query or edit the embedded console's Prefs menu settings.
        #  -bracehighlighting boolean - Highlight matching delimiters while typing.
        #  -commandhighlighting boolean - Highlight recognised commands in console input.
        #  -historysubstitution boolean - Enable history substitution on submission.
        #  -hoterrors boolean - Make new errors with details clickable.
        #  -showmultiplematches boolean - List multiple completion matches.
        #  -showmenubar boolean - Show the local console menubar.
        #  -showstatusbar boolean - Show the console status bar.
        #  -scrollbar side - Place the vertical scrollbar on the left or right.
        #
        # Synopsis: ?-option?
        # Synopsis: ?-option value ...?
        # Returns: A settings dictionary, one value or an empty string after a change.
        lassign [ParseConfiguration $session {console configure} {Configure embedded TkCon} {
            {-bracehighlighting= -type boolean -help {Highlight matching delimiters}}
            {-commandhighlighting= -type boolean -help {Highlight recognised commands}}
            {-historysubstitution= -type boolean -help {Expand history references on submission}}
            {-hoterrors= -type boolean -help {Enable clickable error details}}
            {-showmultiplematches= -type boolean -help {List multiple completion matches}}
            {-showmenubar= -type boolean -help {Show the console menubar}}
            {-showstatusbar= -type boolean -help {Show the console status bar}}
            {-scrollbar= -enum {left right} -help {Vertical scrollbar position}}
        } $args] query opts
        if {$query} {
            return $opts
        }
        Call $session ConsoleSettings $opts
        return
    }
}

namespace eval ::spicetracesurfer::gui::commands::data {
    namespace path [namespace parent]
    Register {
        list          List          query
        browse        Browse        interface
        open          Open          mutation
        info          Info          query
        editname      EditName      interface
        rename        Rename        mutation
        reload        Reload        mutation
        remove        Remove        mutation
        expand        Expand        mutation
        collapse      Collapse      mutation
        select        Select        interface
        selected      Selected      query
        clear         Clear         interface
        focus         Focus         interface
        activate      Activate      interface
        hasfocus      HasFocus      query
        see           See           interface
        expanded      Expanded      query
        columns       Columns       configuration
        column        Column        configuration
        sort          Sort          configuration
        filter        Filter        configuration
        matches       Matches       query
        autofit       AutoFit       mutation
        xview         XView         interface
        yview         YView         interface
        selectall     SelectAll     interface
        invert        Invert        interface
        copy          Copy          interface
        draginfo      DragInfo      query
        dragcancel    DragCancel    interface
        inserttrace   InsertTrace   interface
    }
    proc InsertTrace {session args} {
        # Insert vector lookups at a text index without executing them.
        #  target - editor or console.
        #  index - Tk text index in the active document or editable console input.
        #  path - One trace path or an ordered list of paths with -multiple true.
        #  -multiple boolean - Treat path as a list of paths.
        # Synopsis: target index path ?-multiple boolean?
        # Returns: The inserted text.
        set opts [Parse {data inserttrace} {Insert trace references in a script or console draft} {
            {target -enum {editor console} -help {Destination}}
            {index -help {Tk insertion index}}
            {path -type list -help {Trace path}}
            {-multiple= -type boolean -default false -help {Treat path as an ordered list of trace paths}}
        } $args]
        set paths [dict get $opts path]
        if {![dict get $opts multiple]} {
            set paths [list $paths]
        }
        if {![llength $paths]} {
            return -code error {Supply at least one trace path}
        }
        set traces [lmap path $paths {ResolveTrace $session $path}]
        return [Call $session InsertTrace [dict get $opts target] [dict get $opts index] $traces]
    }
    proc DragInfo {session args} {
        # Return drag state, pressed path, ordered trace paths, destination plot and track, or empty when idle.
        #
        # Text destinations report target and index. The path key identifies the pressed row. The paths key lists every
        # trace in the drag.
        Parse {data draginfo} {Inspect a pending or active tree drag} {} $args
        return [Call $session DragInfo]
    }
    proc DragCancel {session args} {
        # Cancel a pending press or drag and restore the tree cursor.
        Parse {data dragcancel} {Cancel a trace drag without adding a waveform} {} $args
        Call $session TraceDrag cancel
    }
    proc XView {session args} {
        # Read or scroll the data tree on the x axis.
        #  operation - Viewport operation.
        #  amount - Fraction or signed scroll count.
        #  units - Scroll distance unit.
        #
        # Synopsis: ?moveto fraction|scroll count units|pages?
        set opts [Parse {data xview} {Read or scroll the data tree on the x axis} {
            {operation -optional -enum {moveto scroll} -help {Viewport operation}}
            {amount -optional -type double -help {Fraction or signed scroll count}}
            {units -optional -enum {units pages} -help {Scroll distance unit}}
        } $args]
        set tree [[Widget $session dataPanel] subwidget treeview]
        set request [ScrollArguments $opts]
        if {[llength $request]} {
            $tree xview {*}$request
        }
        return [$tree xview]
    }
    proc YView {session args} {
        # Read or scroll the data tree on the y axis.
        #  operation - Viewport operation.
        #  amount - Fraction or signed scroll count.
        #  units - Scroll distance unit.
        #
        # Synopsis: ?moveto fraction|scroll count units|pages?
        set opts [Parse {data yview} {Read or scroll the data tree on the y axis} {
            {operation -optional -enum {moveto scroll} -help {Viewport operation}}
            {amount -optional -type double -help {Fraction or signed scroll count}}
            {units -optional -enum {units pages} -help {Scroll distance unit}}
        } $args]
        set tree [[Widget $session dataPanel] subwidget treeview]
        set request [ScrollArguments $opts]
        if {[llength $request]} {
            $tree yview {*}$request
        }
        return [$tree yview]
    }
    proc SelectAll {session args} {
        # Select all visible rows in the data tree.
        Parse {data selectall} {Select all visible rows in the data tree} {} $args
        set tree [[Widget $session dataPanel] subwidget treeview]
        ::ttk::treeview::SelectionSet $tree all
        return [Selection $tree]
    }
    proc Invert {session args} {
        # Invert selection among visible rows.
        Parse {data invert} {Invert selection among visible rows} {} $args
        set tree [[Widget $session dataPanel] subwidget treeview]
        ::ttk::treeview::SelectionSet $tree invert
        return [Selection $tree]
    }
    proc Copy {session args} {
        # Copy selected rows in visible column order using Tk clipboard formatting.
        Parse {data copy} {Copy selected rows in visible column order using Tk clipboard formatting} {} $args
        set tree [[Widget $session dataPanel] subwidget treeview]
        ::ttk::treeview::CopyToClipboard $tree
        return
    }
    proc AutoFit {session args} {
        # Size visible columns once using Tk's heading and row measurements.
        #  columns - Optional list of visible column names. Omit for all visible columns.
        #
        # Returns: Final pixel widths keyed by logical name.
        #
        # Synopsis: ?columns?
        set opts [Parse {data autofit} {Fit visible columns to their contents} {
            {columns -optional -type list -help {Visible columns to fit}}
        } $args]
        set panel [Widget $session dataPanel]
        set tree [$panel subwidget treeview]
        set visible [Call $panel DisplayColumns]
        set columns [dict getdef $opts columns $visible]
        if {![llength $columns]} {
            return -code error {Expected at least one visible column}
        }
        foreach name $columns {
            if {$name ni $visible} {
                return -code error "Unknown or hidden column '$name'"
            }
        }
        set result [dict create]
        foreach name $columns {
            set id [expr {$name eq {name} ? {#0} : $name}]
            ::ttk::treeview::AutoSizeColumn $tree $id
            dict set result $name [$tree column $id -width]
            if {$name eq {axis}} {
                Call $panel ColumnSettings axis {autowidth false}
            }
        }
        Call $panel PositionEditor
        return $result
    }
    proc Filter {session args} {
        # Filter traces by local name in the Data tree, independently of the type grouping preference.
        #  -enabled boolean - Enable or bypass the filter without clearing its pattern.
        #  -mode mode - Use glob for whole names or regexp for regular expression searches.
        #  -pattern pattern - Case-insensitive Tcl pattern. An empty pattern shows all traces.
        #
        # Synopsis: ?-option?
        # Synopsis: ?-option value ...?
        # Returns: Settings dictionary, one setting, or an empty string after an edit.
        lassign [ParseConfiguration $session {data filter} {Filter data tree traces by name} {
            {-enabled= -type boolean -help {Enable trace name matching}}
            {-mode= -enum {glob regexp} -help {Match whole names with glob or search with regexp}}
            {-pattern= -help {Case-insensitive pattern, empty for all names}}
        } $args] query opts
        if {$query} {
            return $opts
        }
        Call [Widget $session dataPanel] FilterSettings $opts
        return
    }
    proc Sort {session args} {
        # Order sibling traces in the Data tree, including filtered and collapsed rows.
        #  -column name - Logical column or none to restore model order.
        #  -direction order - Ascending or descending. New columns default to ascending.
        #
        # Synopsis: ?-option?
        # Synopsis: ?-option value ...?
        # Returns: Settings dictionary, one setting, or an empty string after an edit.
        lassign [ParseConfiguration $session {data sort} {Sort traces in the Data tree} {
            {-column= -enum {none name type numtype length axis} -help {Column to sort by, or none for model order}}
            {-direction= -enum {ascending descending} -help {Sort direction}}
        } $args] query opts
        if {$query} {
            return $opts
        }
        Call [Widget $session dataPanel] SortSettings $opts
        return
    }
    proc Matches {session args} {
        # List matching trace paths in tree order, including matches under folded branches.
        #
        # Returns: A list of public trace paths. With filtering off this includes all traces.
        Parse {data matches} {List matching trace paths} {} $args
        set tree [[Widget $session dataPanel] subwidget treeview]
        return [lmap row [$tree tag has trace] {
            if {[$tree item $row -hidden]} {
                continue
            }
            ItemPath $tree $row
        }]
    }
    proc Columns {session args} {
        # Read or replace the visible tree columns in display order.
        #  order - Optional list starting with name followed by any subset of type, numtype, length and axis.
        #
        # Synopsis: ?order?
        # Returns: The visible column names in order.
        set opts [Parse {data columns} {Read or set visible data tree columns} {
            {order -optional -help {List starting with name, then any of type, numtype, length and axis in display\
                                            order}}
        } $args]
        return [Call [Widget $session dataPanel] DisplayColumns $opts]
    }
    proc Column {session args} {
        # Query or edit a data tree column, including a hidden one.
        #  column - Logical name from name, type, numtype, length or axis.
        #  -width pixels - Set a fixed width, disabling automatic Axis growth.
        #  -minwidth pixels - Lower bound for separator drags.
        #  -anchor anchor - Tk alignment of cell contents.
        #  -autowidth boolean - Refit Axis to existing rows and allow growth, or freeze its width.
        #
        # Synopsis: column ?-option?
        # Synopsis: column ?-option value ...?
        # Returns: A settings dictionary, one value or an empty string after a change.
        lassign [ParseConfiguration $session {data column} {Read or configure a data tree column} {
            {column -help {One of name, type, numtype, length or axis}}
            {-width= -type integer -help {Fixed width in pixels, from the minimum to 32767}}
            {-minwidth= -type integer -help {Positive minimum width in pixels}}
            {-anchor= -enum {n ne e se s sw w nw center} -help {Cell alignment}}
            {-autowidth= -type boolean -help {Refit and grow the Axis column automatically}}
        } $args] query opts
        if {$query} {
            return $opts
        }
        Call [Widget $session dataPanel] ColumnSettings [dict get $opts column] [dict remove $opts column]
        return
    }
    proc Item {session path {sources {}}} {
        # Resolve a literal tree path without reading waveform samples.
        #  session - Owning session.
        #  path - Source, optional RAW plot and optional trace or @type label pair.
        #  sources - Optional source index shared by all paths in this request.
        if {![llength $path]} {
            return -code error {Expected a source, optional RAW plot and optional trace or type group}
        }
        if {$sources eq {}} {
            set sources [Sources $session]
        }
        set owner [Lookup $sources [lindex $path 0] source]
        set tail [lrange $path 1 end]
        if {[llength $tail] && [dict size [$owner getRawPlots]]} {
            set owner [Lookup [$owner getRawPlots] [lindex $tail 0] {RAW plot}]
            set tail [lrange $tail 1 end]
        }
        switch -- [llength $tail] {
            0 {
                return $owner
            }
            1 {
                return [Lookup [$owner getTraces] [lindex $tail 0] trace]
            }
            2 {
                if {[lindex $tail 0] eq {@type}} {
                    set panel [Widget $session dataPanel]
                    set group [Call $panel GroupId $owner [lindex $tail 1]]
                    if {![$panel treeview exists $group]} {
                        return -code error "Unknown trace group '[lindex $tail 1]'"
                    }
                    return $group
                }
            }
        }
        return -code error {Expected a source, optional RAW plot and optional trace or type group}
    }
    proc Selection {tree} {
        # Return selected paths in tree order, including rows under closed branches.
        #  tree - Data treeview widget.
        return [lmap row [$tree selection] {ItemPath $tree $row}]
    }
    proc ItemPath {tree row} {
        # Read the current names from the row and its parents.
        #  tree - Data treeview widget.
        #  row - Item ID or empty when there is no focus item.
        set path {}
        while {$row ne {}} {
            if {[$tree tag has typeGroup $row]} {
                if {![llength $path]} {
                    set path [list @type [$tree item $row -text]]
                }
            } else {
                set path [linsert $path 0 [$row configure -name]]
            }
            set row [$tree parent $row]
        }
        return $path
    }
    proc Branches {session op opts} {
        # Apply a fold request to the full tree or to one branch.
        set tree [Widget $session dataPanel]
        if {![dict exists $opts path]} {
            $tree ${op}All
            return
        }
        set path [dict get $opts path]
        set owner [Item $session $path]
        if {[$tree treeview tag has trace $owner]} {
            return -code error {Expected a source, RAW plot or type group}
        }
        if {[dict getdef $opts recursive false]} {
            $tree treeview $op -recurse [list $owner]
        } else {
            $tree treeview item $owner -open [expr {$op eq {expand}}]
        }
        Call $tree SyncFoldButton
        return
    }
    proc List {session args} {
        # List registered sources in opening order.
        #
        # Pass a name directly to `data info` or `rawplot list`. Names may contain spaces and punctuation.
        #
        # Returns: A list of source names in tree order.
        Parse {data list} {List registered sources in opening order} {} $args
        return [dict keys [Sources $session]]
    }
    proc Browse {session args} {
        # Choose a file and submit the selected path to `data open`.
        #  -type type - Reader and chooser filter, raw (default) or csv.
        #  -dialect name - Specify generic or ltspice to bypass the RAW prompt.
        #
        # Synopsis: ?-type type? ?-dialect name?
        # Returns: The source name, or empty on cancellation or while a dialect choice is pending.
        # Use `dialog select`, `dialog remember` and `dialog accept` to finish a pending choice.
        set opts [Parse {data browse} {Choose a file to open} {
            {-type= -enum {raw csv} -default raw -help {Reader and file filter}}
            {-dialect= -enum {generic ltspice} -help {RAW dialect, bypasses the choice dialog}}
        } $args]
        set type [dict get $opts type]
        return [Call $session OpenFileDialog $type [Dialect $type $opts]]
    }
    proc Dialect {type opts} {
        # Validate an explicit dialect against the effective reader before opening a picker or file.
        #  type - Resolved reader.
        #  opts - Parsed options.
        if {($type ne {raw}) && [dict exists $opts dialect]} {
            return -code error {-dialect is only valid for RAW files}
        }
        return [dict getdef $opts dialect {}]
    }
    proc Open {session args} {
        # Open a file or select its existing source and return the source name.
        #  path - File to read.
        #  -type type - Reader, either `raw` or `csv`. Defaults to `raw` for .raw files and `csv` otherwise.
        #  -dialect name - RAW only, generic or ltspice. Defaults to the rawDialect preference.
        #    The ask preference resolves to generic here. This command never opens a chooser.
        #
        # Opening a registered file selects its existing row without reloading the samples. If two files have the
        # same name, the new source name includes enough of its path to distinguish it.
        #
        # Synopsis: path ?-type type? ?-dialect name?
        # Returns: The display name assigned to the source.
        set opts [Parse {data open} {Open a file or select its existing source and return the source name} {
            {path -help {File to read}}
            {-type= -enum {raw csv} -help {Defaults to raw for .raw and csv otherwise}}
            {-dialect= -enum {generic ltspice} -help {RAW dialect, defaults to rawDialect or generic for ask}}
        } $args]
        set file [dict get $opts path]
        set type [expr {[string tolower [file extension $file]] eq {.raw} ? {raw} : {csv}}]
        set type [dict getdef $opts type $type]
        set source [Call $session OpenFileSource $file $type [Dialect $type $opts]]
        return [$source configure -name]
    }
    proc Info {session args} {
        # Read source properties.
        #  source - Source name.
        #
        # Synopsis: source
        # Returns: A dictionary with name, type and renameEnabled. File sources also report filepath, filetype and
        # the RAW dialect or CSV reader settings. Embedded files include their original path in snapshotOrigin.
        set opts [Parse {data info} {Read source properties} {
            {source -help {Source name}}
        } $args]
        set owner [Owner $session $opts]
        set result [Properties $owner {name type}]
        if {[dict get $result type] eq {file}} {
            set result [dict merge $result [Properties $owner {filepath filetype}]]
            if {[$owner snapshotOrigin] ne {}} {
                dict set result snapshotOrigin [dict get [$owner snapshotOrigin] path]
            }
            if {[dict get $result filetype] eq {csv}} {
                set keys {csvdelimiter csvheader csvencoding csvbatchsize csvnametemplate}
            } else {
                set keys {dialect}
            }
            set result [dict merge $result [Properties $owner $keys]]
        }
        dict set result renameEnabled [$session sourceRenameEnabled $owner]
        return $result
    }
    proc EditName {session args} {
        # Open the source name editor. Acceptance uses the normal `data rename` recording path.
        #  source - Source name.
        #
        # Synopsis: source
        # Returns: An empty string without waiting for the edit.
        set opts [Parse {data editname} {Open the source name editor} {
            {source -help {Source name}}
        } $args]
        Call $session EditName [Owner $session $opts]
        return
    }
    proc Rename {session args} {
        # Rename a source and refresh plotted labels.
        #  source - Current source name.
        #  name - New unique name.
        #
        # Updates the tree and labels of plotted waveforms. A blank, reserved or duplicate name raises an error.
        # Check renameEnabled with `data info` before offering a rename.
        #
        # Synopsis: source name
        # Returns: The accepted source name.
        set opts [Parse {data rename} {Rename a source and refresh plotted labels} {
            {source -help {Current source name}}
            {name -help {New unique name}}
        } $args]
        set owner [Owner $session $opts]
        Call $session CommitSourceName $owner [dict get $opts name]
        if {[dict get $opts source] ne [$owner configure -name]} {
            Call $session Log info source "Renamed source [dict get $opts source] to [$owner configure -name]"
        }
        return [$owner configure -name]
    }
    proc Reload {session args} {
        # Reread an open RAW or CSV file and refresh the tree and dependent waveforms.
        #  source - Current display name of the file source.
        #
        # Keeps the source name and reader settings. Matching real waveforms retain their styling
        # and selection. Waveforms that lose a required trace or change numeric type are removed.
        # A recording reads the file available at replay time.
        #
        # Synopsis: source
        # Returns: An empty string.
        set opts [Parse {data reload} {Reload a file source and update its plotted waveforms} {
            {source -help {File source name}}
        } $args]
        Call $session ReloadFileSource [Owner $session $opts]
        return
    }
    proc Remove {session args} {
        # Remove a file source and its plotted waveforms from this session.
        #  source - Current display name of a RAW or CSV source opened by this session.
        #
        # Removes waveforms using the source for either axis, including hidden and floating plots.
        # The input file stays on disk and can be opened again. Calculation sources and files in
        # use by an asynchronous evaluation or reload cannot be removed.
        #
        #  -force - Skip the confirmation for this operation.
        # Synopsis: source ?-force?
        # Returns: An empty string on success or 0 on cancellation.
        set opts [Parse {data remove} {Remove a file source and its plotted waveforms} {
            {source -help {File source name}}
            {-force -help {Skip the confirmation prompt}}
        } $args]
        return [Call $session RemoveFileSource [Owner $session $opts] [dict exists $opts force]]
    }
    proc Select {session args} {
        # Change tree selection without moving item focus or opening branches.
        #  paths - List of tree paths. Wrap even a single path in a list.
        #  -mode mode - Replace the selection (default), add rows or toggle each distinct row once.
        #
        # Synopsis: paths ?-mode mode?
        # Returns: Selected paths in tree order.
        set opts [Parse {data select} {Select data tree rows} {
            {paths -type list -help {List of source, RAW plot, type group or trace paths}}
            {-mode= -enum {replace add toggle} -default replace -help {Selection mode}}
        } $args]
        set sources [Sources $session]
        set rows [dict create]
        foreach path [dict get $opts paths] {
            dict set rows [Item $session $path $sources] 1
        }
        set mode [dict get $opts mode]
        if {$mode eq {replace}} {
            set mode set
        }
        set tree [[Widget $session dataPanel] subwidget treeview]
        $tree selection $mode [dict keys $rows]
        return [Selection $tree]
    }
    proc Selected {session args} {
        # Inspect the data tree selection.
        #
        # Returns: Selected paths in tree order.
        Parse {data selected} {List selected data tree paths} {} $args
        return [Selection [[Widget $session dataPanel] subwidget treeview]]
    }
    proc Clear {session args} {
        # Clear tree selection while preserving item focus.
        #
        # Returns: An empty string.
        Parse {data clear} {Clear the data tree selection} {} $args
        [Widget $session dataPanel] treeview selection set {}
        return
    }
    proc Focus {session args} {
        # Query or set the tree focus item without taking keyboard focus.
        #  path - Optional source, RAW plot, type group or trace path.
        #
        # Synopsis: ?path?
        # Returns: The focused path or an empty list if no item has focus.
        set opts [Parse {data focus} {Query or set the data tree focus item} {
            {path -optional -type list -help {Tree item path}}
        } $args]
        set tree [[Widget $session dataPanel] subwidget treeview]
        if {[dict exists $opts path]} {
            $tree focus [Item $session [dict get $opts path]]
        }
        return [ItemPath $tree [$tree focus]]
    }
    proc Activate {session args} {
        # Reveal Data and give the tree keyboard focus, preserving its selection.
        #  path - Optional source, RAW plot, type group or trace path to reveal and focus.
        #
        # Omit the path to preserve the current navigation row. Use `data focus` to set
        # the row without transferring keyboard focus.
        #
        # Synopsis: ?path?
        # Returns: An empty string.
        set opts [Parse {data activate} {Give the data tree keyboard focus} {
            {path -optional -type list -help {Tree item path to reveal and focus}}
        } $args]
        set row {}
        if {[dict exists $opts path]} {
            set row [Item $session [dict get $opts path]]
        }
        Call $session RevealData $row true
        return
    }
    proc HasFocus {session args} {
        # Check whether the tree itself has keyboard focus, excluding the inline name editor.
        #
        # Returns: 1 if the tree has focus, otherwise 0.
        Parse {data hasfocus} {Check keyboard focus in the data tree} {} $args
        set tree [[Widget $session dataPanel] subwidget treeview]
        return [expr {[focus -displayof $tree] eq $tree}]
    }
    proc See {session args} {
        # Reveal Data, open ancestors and scroll to a row without selecting it.
        #  path - Source, RAW plot, type group or trace path.
        #
        # Synopsis: path
        # Returns: An empty string.
        set opts [Parse {data see} {Reveal a data tree row} {
            {path -type list -help {Tree item path}}
        } $args]
        set row [Item $session [dict get $opts path]]
        Call $session RevealData $row false
        return
    }
    proc Expanded {session args} {
        # Read the tree item's open flag without revealing it.
        #  path - Source, RAW plot, type group or trace path.
        #
        # Synopsis: path
        # Returns: A boolean indicating whether the item is open.
        set opts [Parse {data expanded} {Query the open state of a data tree item} {
            {path -type list -help {Tree item path}}
        } $args]
        set row [Item $session [dict get $opts path]]
        return [expr {!![[Widget $session dataPanel] treeview item $row -open]}]
    }
    proc Expand {session args} {
        # Expand all branches or one source, RAW plot or type group.
        #  -path path - Owner path, optionally followed by `@type` and a physical type.
        #
        # Omit `-path` to affect all branches. To address one RAW plot, use `data expand -path [list $source
        # plot0]`.
        #
        #  -recursive boolean - Include descendants of the requested branch.
        #
        # Synopsis: ?-path path? ?-recursive boolean?
        # Returns: An empty string.
        set opts [Parse {data expand} {expand all branches or one source, RAW plot or type group} {
            {-recursive= -type boolean -help {Apply to descendants too}}
            {-path= -type list -help {Source, RAW plot or @type group path}}
        } $args]
        Branches $session expand $opts
    }
    proc Collapse {session args} {
        # Collapse all branches or one source, RAW plot or type group.
        #  -path path - Owner path, optionally followed by `@type` and a physical type.
        #
        # Omit `-path` to affect all branches. To address one RAW plot, use `data collapse -path [list $source
        # plot0]`.
        #
        #  -recursive boolean - Include descendants of the requested branch.
        #
        # Synopsis: ?-path path? ?-recursive boolean?
        # Returns: An empty string.
        set opts [Parse {data collapse} {collapse all branches or one source, RAW plot or type group} {
            {-recursive= -type boolean -help {Apply to descendants too}}
            {-path= -type list -help {Source, RAW plot or @type group path}}
        } $args]
        Branches $session collapse $opts
    }
}

namespace eval ::spicetracesurfer::gui::commands::rawplot {
    namespace path [namespace parent]
    Register {
        list          List          query
        info          Info          query
    }
    proc List {session args} {
        # List RAW plots in a source.
        #  source - Source name.
        #
        # These names identify data in the source file. Use `plot list` to inspect the plots displayed in the GUI.
        #
        # Synopsis: source
        # Returns: A list of local RAW plot names, empty for sources without RAW plots.
        set opts [Parse {rawplot list} {List RAW plots in a source} {
            {source -help {Source name}}
        } $args]
        set owner [Owner $session $opts]
        return [dict keys [$owner getRawPlots]]
    }
    proc Info {session args} {
        # Read RAW plot metadata.
        #  source - Source name.
        #  rawplot - RAW plot name.
        #
        # Synopsis: source rawplot
        # Returns: A dictionary with the local name, zero-based index and original plotname from the file.
        set opts [Parse {rawplot info} {Read RAW plot metadata} {
            {source -help {Source name}}
            {rawplot -help {RAW plot name}}
        } $args]
        return [Properties [Owner $session $opts] {name index plotname}]
    }
}

namespace eval ::spicetracesurfer::gui::commands::trace {
    namespace path [namespace parent]
    Register {
        list          List          query
        info          Info          query
        vector        Vector        query
        editaxis      EditAxis      interface
        axis          Axis          mutation
        editname      EditName      interface
        rename        Rename        mutation
        remove        Remove        mutation
    }
    proc Vector {session args} {
        # Resolve a public trace path through the session evaluator, loading samples if needed.
        #  path - Tcl list of source, optional RAW plot and local trace name.
        # Synopsis: path
        # Returns: The live RBC vector command.
        set opts [Parse {trace vector} {Resolve a trace to its vector} {
            {path -type list -help {Trace path}}
        } $args]
        set path [dict get $opts path]
        if {[llength $path] ni {2 3}} {
            return -code error {Expected a list of source, optional RAW plot and trace}
        }
        return [Call $session TraceVector $path]
    }
    proc List {session args} {
        # List trace names in a source or RAW plot.
        #  source - Source name.
        #  -rawplot name - RAW plot name.
        #
        # Use `trace list $source -rawplot plot0` for a RAW plot and `trace list $source` for CSV columns.
        #
        # Synopsis: source ?-rawplot name?
        # Returns: A list of trace names directly owned by the selected source or RAW plot.
        set opts [Parse {trace list} {List trace names in a source or RAW plot} {
            {source -help {Source name}}
            {-rawplot= -help {RAW plot name}}
        } $args]
        return [dict keys [[Owner $session $opts] getTraces]]
    }
    proc Info {session args} {
        # Read trace metadata without loading samples.
        #  path - Tcl list of source and trace names, with the RAW plot name between them for RAW files.
        #
        # Synopsis: path
        # Returns: A dictionary with name, type, numtype, representation, length and axis.
        # The axis is a trace path or an empty list if no axis is associated.
        # The stale flag reports changes to expression inputs. The independent
        # axisstatus field is valid, missing, stale, complex, representation, lengthMismatch or unknown.
        # axisrepresentation gives the effective X projection or an empty value. The axisoverride
        # field contains the assigned path or an empty list when using the default.
        # Automatic phase results report phaseunits. Phase axes report axisphaseunits.
        set opts [Parse {trace info} {Read trace metadata without loading samples} {
            {path -type list -help {List of source, optional RAW plot and trace}}
        } $args]
        set trace [ResolveTrace $session [dict get $opts path]]
        set result [Properties $trace {name type numtype representation length stale axisstatus axisrepresentation}]
        foreach key {phaseunits axisphaseunits} {
            set units [$trace configure -$key]
            if {$units ne {}} {
                dict set result $key $units
            }
        }
        dict set result axis [TracePath [$trace configure -axis]]
        dict set result axisoverride [TracePath [$trace configure -axisoverride]]
        return $result
    }
    proc EditName {session args} {
        # Open the calculated trace name editor. Acceptance uses the normal `trace rename` recording path.
        #  path - Calculated trace path.
        #
        # Synopsis: path
        # Returns: An empty string without waiting for the edit.
        set opts [Parse {trace editname} {Open the calculated trace name editor} {
            {path -type list -help {Calculated trace path}}
        } $args]
        Call $session EditName [ResolveTrace $session [dict get $opts path]]
        return
    }
    proc Rename {session args} {
        # Rename a calculation trace in place and refresh plotted labels and axis paths.
        #  path - Tcl list containing the calculation source and current result name.
        #  name - New nonblank name unique within the calculation source.
        #
        # ```tcl
        # trace rename {calculation scaled} {scaled output}
        # ```
        #
        # Synopsis: path name
        # Returns: The accepted local name.
        set opts [Parse {trace rename} {Rename a calculated trace} {
            {path -type list -help {Calculation source and result name}}
            {name -help {New unique trace name}}
        } $args]
        set result [Call $session RenameCalculation [ResolveTrace $session [dict get $opts path]] [dict get $opts name]]
        Call $session Log info trace "Renamed [dict get $opts path] to [dict get $opts name]"
        return $result
    }
    proc Remove {session args} {
        # Delete a calculation trace, its vector and its plotted waveforms.
        #  path - Tcl list containing the calculation source and local result name.
        #
        # Both current and stale results can be removed. Other snapshots keep their samples.
        # Use `waveform remove` to remove a waveform from a graph while retaining the trace.
        #
        # ```tcl
        # trace remove {calculation scaled}
        # ```
        #
        #  -force - Skip the confirmation for this operation.
        # Synopsis: path ?-force?
        # Returns: An empty string on success or 0 on cancellation.
        set opts [Parse {trace remove} {Delete a trace from the calculation source} {
            {path -type list -help {Calculation source and result name}}
            {-force -help {Skip the confirmation prompt}}
        } $args]
        set trace [ResolveTrace $session [dict get $opts path]]
        if {[Call $session RemoveCalculation $trace [dict exists $opts force]] eq {0}} {
            return 0
        }
        Call $session Log info trace "Removed calculated trace [dict get $opts path]"
        return
    }
    proc EditAxis {session args} {
        # Open the trace axis chooser. Acceptance submits `trace axis`.
        #  path - List of source, optional RAW plot and trace name.
        #
        # Synopsis: path
        # Returns: An empty string without waiting for the choice.
        set opts [Parse {trace editaxis} {Open the trace axis chooser} {
            {path -type list -help {Source, optional RAW plot and trace name}}
        } $args]
        Call $session EditAxis [ResolveTrace $session [dict get $opts path]]
        return
    }
    proc Axis {session args} {
        # Change a trace's display axis and update its existing waveforms.
        #  path - Tcl list of source, optional RAW plot and trace name.
        #  axis - Trace path for the X coordinates or the literal word default.
        #  -representation - Project a complex axis using real, imag, mag or ph (current phaseUnits).
        #
        # Complex RAW frequency defaults to real. Other complex axes require a projection.
        # Choose a current trace with the same number of samples. Use default to restore
        # the file's first vector or column, or the association set when publishing a result.
        #
        # ```tcl
        # trace axis {input.csv voltage} {reference.csv time}
        # trace axis {input.csv voltage} default
        # ```
        #
        # Synopsis: path axis ?-representation operation?
        # Returns: Effective axis path or an empty list if unassigned.
        set opts [Parse {trace axis} {Change or reset a trace display axis} {
            {path -type list -help {Source, optional RAW plot and trace name}}
            {axis -type list -help {Axis trace path or default}}
            {-representation= -enum {real imag mag ph} -help {Complex X projection (ph captures phaseUnits)}}
        } $args]
        set trace [ResolveTrace $session [dict get $opts path]]
        set axis [dict get $opts axis]
        if {$axis eq {default}} {
            set axis {}
        } else {
            set axis [ResolveTrace $session $axis]
        }
        Call $session ChangeAxis $trace $axis [dict getdef $opts representation {}]
        set path [TracePath [$trace configure -axis]]
        Call $session Log info trace "Changed axis of [dict get $opts path] to $path"
        return $path
    }
}

namespace eval ::spicetracesurfer::gui::commands::tab {
    namespace path [namespace parent]
    Register {
        list          List          query
        current       Current       query
        add           Add           mutation
        select        Select        mutation
        remove        Remove        mutation
        info          Info          query
        editname      EditName      interface
        rename        Rename        mutation
        move          Move          mutation
        layout        Layout        query
    }
    proc List {session args} {
        # List tab titles in display order.
        #
        # Returns: A list of tab titles in notebook order.
        Parse {tab list} {List tab titles in display order} {} $args
        return [dict keys [Tabs [PlotLayout $session]]]
    }
    proc Current {session args} {
        # Return the selected tab title.
        #
        # Returns: The selected title or an empty string when no tab is selected.
        Parse {tab current} {Return the selected tab title} {} $args
        set manager [PlotLayout $session]
        set page [$manager selecttab]
        if {$page eq {}} {
            return
        }
        return [$manager tabtitle $page]
    }
    proc Add {session args} {
        # Create and select a tab with a Cartesian plot and return its title.
        #
        # The new tab contains one Cartesian graph with a single track. Use `plot list -tab $title` to find its name.
        #
        # Returns: The generated title of the selected tab.
        Parse {tab add} {Create and select a tab with a Cartesian plot and return its title} {} $args
        set page [Call [Widget $session plotsPanel] AddTabButton]
        return [[PlotLayout $session] tabtitle $page]
    }
    proc Select {session args} {
        # Select a tab.
        #  tab - Tab title.
        #
        # Synopsis: tab
        # Returns: An empty string.
        set opts [Parse {tab select} {Select a tab} {
            {tab -help {Tab title}}
        } $args]
        set manager [PlotLayout $session]
        set tabs [Tabs $manager]
        set tab [dict get $opts tab]
        set page [Lookup $tabs $tab tab]
        $manager selecttab $page
        return
    }
    proc Remove {session args} {
        # Delete a tab and its panes.
        #  tab - Tab title.
        #
        # Deletes the tab and its docked plots, including hidden and floating panes whose remembered home is this
        # tab. Source data remains available.
        #
        #  -force - Skip the confirmation for this operation.
        # Synopsis: tab ?-force?
        # Returns: An empty string on success or 0 on cancellation.
        set opts [Parse {tab remove} {Delete a tab and its panes} {
            {tab -help {Tab title}}
            {-force -help {Skip the confirmation prompt}}
        } $args]
        set manager [PlotLayout $session]
        set tabs [Tabs $manager]
        set tab [dict get $opts tab]
        set page [Lookup $tabs $tab tab]
        return [Call $session DeleteTab $manager $page [dict exists $opts force]]
    }
    proc Info {session args} {
        # Read tab properties.
        #  tab - Tab title.
        #
        # Synopsis: tab
        # Returns: A dictionary with title, selected and plots. The plots field contains docked titles in layout
        # order.
        set opts [Parse {tab info} {Read tab properties} {
            {tab -help {Tab title}}
        } $args]
        set manager [PlotLayout $session]
        set tabs [Tabs $manager]
        set tab [dict get $opts tab]
        set page [Lookup $tabs $tab tab]
        set titles [lmap id [$manager panes -tab $page -state docked] {
            $manager header $id -title
        }]
        return [dict create title $tab selected [expr {[$manager selecttab] eq $page}] plots $titles]
    }
    proc EditName {session args} {
        # Open the tab name editor. Acceptance uses the normal `tab rename` recording path.
        #  tab - Visible tab title.
        #
        # Synopsis: tab
        # Returns: An empty string without waiting for the edit.
        set opts [Parse {tab editname} {Open the tab name editor} {
            {tab -help {Visible tab title}}
        } $args]
        set manager [PlotLayout $session]
        $manager edittab [Lookup [Tabs $manager] [dict get $opts tab] tab]
        Call [Widget $session dataPanel] CloseEditor
        return
    }
    proc Rename {session args} {
        # Rename a tab.
        #  tab - Tab title.
        #  name - New unique title.
        #
        # The title must be nonblank and unique among tabs.
        #
        # Synopsis: tab name
        # Returns: The accepted tab title.
        set opts [Parse {tab rename} {Rename a tab} {
            {tab -help {Tab title}}
            {name -help {New unique title}}
        } $args]
        set manager [PlotLayout $session]
        set tabs [Tabs $manager]
        set tab [dict get $opts tab]
        set page [Lookup $tabs $tab tab]
        set name [dict get $opts name]
        if {$tab ne $name} {
            Call [Widget $session plotsPanel] CheckTitle tab $name
            $manager tabtitle $page $name
            if {[$manager tabtitle $page] ne $name} {
                return -code error {Enter a unique nonblank tab title}
            }
        }
        return $name
    }
    proc Move {session args} {
        # Reorder a tab.
        #  tab - Tab title.
        #  target - Reference tab title.
        #  -side side - Position relative to target. Choose from `before`, `after`. Defaults to `after`.
        #
        # Reorders the tab together with its panes.
        #
        # Synopsis: tab target ?-side side?
        # Returns: An empty string.
        set opts [Parse {tab move} {Reorder a tab} {
            {tab -help {Tab title}}
            {target -help {Reference tab title}}
            {-side= -enum {before after} -default after -help {Position relative to target}}
        } $args]
        set manager [PlotLayout $session]
        set tabs [Tabs $manager]
        set tab [dict get $opts tab]
        set page [Lookup $tabs $tab tab]
        $manager movetab $page -[dict get $opts side] [Lookup $tabs [dict get $opts target] tab]
        return
    }
    proc Layout {session args} {
        # Read a tab hierarchy and split proportions.
        #  tab - Tab title.
        #
        # Reports the docked hierarchy without selecting the tab.
        #
        # Synopsis: tab
        # Returns: A nested dictionary or an empty dictionary for an empty layout. A leaf has a title. A split has
        # orient, proportions and an ordered list of children.
        set opts [Parse {tab layout} {Read a tab hierarchy and split proportions} {
            {tab -help {Tab title}}
        } $args]
        set manager [PlotLayout $session]
        set tabs [Tabs $manager]
        set tab [dict get $opts tab]
        set page [Lookup $tabs $tab tab]
        set root [$manager root $page]
        if {$root eq {}} {
            return
        }
        return [LayoutTree $manager [$manager tree $root]]
    }
}

# The panel and plot ensembles bind the layout kind in their command prefixes.
namespace eval ::spicetracesurfer::gui::commands::pane {
    namespace path [namespace parent]
    proc Subject {group {options {}}} {
        # Use the public group name for the leading title argument.
        return [linsert $options 0 [list $group -help "Visible $group title"]]
    }
    proc Resolve {session group opts} {
        # Resolve both the reference pane and the set of possible destinations.
        if {$group eq {panel}} {
            set manager [Widget $session topLayout]
            set records [Panels $session $manager]
        } else {
            set manager [PlotLayout $session]
            set records [Graphs [Widget $session plotsPanel]]
        }
        set title [dict get $opts $group]
        set record [Lookup $records $title $group]
        return [list $manager [dict get $record id] [dict get $record state] $records $title]
    }
    proc FloatingWindow {session group opts} {
        # Resolve a fresh floating token and guard against targeting a docked pane's parent.
        #  session - Owning session.
        #  group - Panel or plot ensemble.
        #  opts - Parsed arguments including the pane title.
        lassign [Resolve $session $group $opts] manager id state
        if {$state ne {floating}} {
            error "The $group '[dict get $opts $group]' must be floating"
        }
        return [dict get [$manager floating $id] frame]
    }
    proc Geometry {group session args} {
        # Read or request the geometry of a floating pane.
        #  pane - Title of a floating panel or plot.
        #  geometry - Optional Tk geometry, for example 640x400+40+60.
        #
        # Synopsis: pane ?geometry?
        # Returns: Current Tk geometry on a query or the requested geometry on a write.
        set opts [Parse [list $group geometry] {Read or request floating window geometry} [Subject $group {
            {geometry -optional -help {Tk size, position or both}}
        }] $args]
        return [WindowGeometry [FloatingWindow $session $group $opts] $opts]
    }
    proc State {group session args} {
        # Read or request the window state of a floating pane. Use `info` to query docking.
        #  pane - Title of a floating panel or plot.
        #  state - Optional normal, zoomed (maximized) or iconic (minimized).
        #
        # Synopsis: pane ?state?
        # Returns: Current state on a query or the requested state on a write.
        set opts [Parse [list $group state] {Read or request floating window state} [Subject $group {
            {state -optional -enum {normal zoomed iconic} -help {Window state}}
        }] $args]
        return [Call $session WindowState [FloatingWindow $session $group $opts] [dict getdef $opts state {}]]
    }
    proc Focused {group session args} {
        # Find the pane containing live keyboard focus, including its header and descendants.
        #
        # A docked plot can also belong to the focused outer panel. A floating plot has
        # its own toplevel and does not give focus to its former host.
        #
        # Returns: The current title or an empty string when no pane in this layout has focus.
        Parse [list $group focused] "Identify the focused $group" {} $args
        if {$group eq {panel}} {
            set manager [Widget $session topLayout]
        } else {
            set manager [PlotLayout $session]
        }
        foreach id [$manager panes -state {docked floating}] {
            if {[$manager hasfocus $id]} {
                return [$manager header $id -title]
            }
        }
        return
    }
    proc Focus {group session args} {
        # Focus a visible pane.
        #  pane - Title of the pane in this layout.
        #
        # Selects the containing tab for a docked plot and raises the window. Show a hidden pane before focusing it.
        # The Console and Script editor panels focus their text inputs. Other panes focus the content frame.
        #
        # Synopsis: pane
        # Returns: An empty string.
        set opts [Parse [list $group focus] {Focus a visible pane} [Subject $group] $args]
        lassign [Resolve $session $group $opts] manager id state
        if {$state eq {hidden}} {
            return -code error {Show the pane before focusing it}
        }
        if {($group eq {plot}) && ($state eq {docked}) &&\
                ([[Widget $session topLayout] state [winfo parent [Widget $session plotsPanel]]] eq {hidden})} {
            return -code error {Show the Plots panel before focusing a docked plot}
        }
        Call $session CheckFocusRequest
        set page [$manager tab $id]
        if {($state eq {docked}) && ($page ne {})} {
            $manager selecttab $page
        }
        set frame [$manager frame $id]
        Call $session FocusWidget $frame
        return
    }
    proc Hide {group session args} {
        # Hide a pane.
        #  pane - Title of the pane in this layout.
        #
        # Preserves the contents and remembers the docked or floating placement. Hiding an already hidden pane has
        # no effect.
        #
        # Synopsis: pane
        # Returns: An empty string.
        set opts [Parse [list $group hide] {Hide a pane} [Subject $group] $args]
        lassign [Resolve $session $group $opts] manager id state
        if {$state ne {hidden}} {
            $manager hide $id
        }
        return
    }
    proc Show {group session args} {
        # Restore a hidden pane.
        #  pane - Title of the pane in this layout.
        #
        # Restores the previous placement. Showing a visible pane has no effect.
        #
        # Synopsis: pane
        # Returns: An empty string.
        set opts [Parse [list $group show] {Restore a hidden pane} [Subject $group] $args]
        lassign [Resolve $session $group $opts] manager id state records title
        if {($group eq {panel}) && ($title eq {Activity log})} {
            Call $session ShowActivity $manager $id $state
        } elseif {$state eq {hidden}} {
            $manager show $id
        }
        return
    }
    proc Undock {group session args} {
        # Float a pane in a separate window.
        #  pane - Title of the pane in this layout.
        #  -geometry geometry - Window geometry such as 640x400+80+60.
        #
        # The pane must be docked and allow undocking. Its contents remain available under the same title.
        #
        # Synopsis: pane ?-geometry geometry?
        # Returns: An empty string.
        set opts [Parse [list $group undock] {Float a pane in a separate window} [Subject $group {
            {-geometry= -help {Window geometry such as 640x400+80+60}}
        }] $args]
        lassign [Resolve $session $group $opts] manager id state records title
        Docked $records $title
        set switches [Switches [dict remove $opts $group]]
        if {($group eq {panel}) && ($title eq {Activity log})} {
            lappend switches -onclose hide -title $title
        }
        $manager undock $id {*}$switches
        return
    }
    proc Dock {group session args} {
        # Dock at the remembered location or beside another pane.
        #  pane - Title of the pane in this layout.
        #  -relative title - Docked destination title.
        #  -side side - Destination edge, defaults to right. Choose from `left`, `right`, `top`, `bottom`, `before`,
        #    `after`.
        #  -level count - Extra levels above the destination. Defaults to zero.
        #
        # With no options, restores the remembered position of a floating pane. Placement options require a docked
        # reference pane in the same manager.
        #
        # Synopsis: pane ?-relative title? ?-side side? ?-level count?
        # Returns: An empty string.
        set opts [Parse [list $group dock] {Dock at the remembered location or beside another pane} [Subject $group {
            {-relative= -help {Docked destination title}}
            {-side= -enum {left right top bottom before after} -help {Destination edge, defaults to right}}
            {-level= -type integer -help {Extra levels above the destination}}
        }] $args]
        lassign [Resolve $session $group $opts] manager id state records title
        if {$state ne {floating}} {
            return -code error {Only floating panes can be docked}
        }
        if {[dict exists $opts relative]} {
            set target [Docked $records [dict get $opts relative]]
            set target [Ancestor $manager $target [dict getdef $opts level 0]]
            $manager dock $id -[dict getdef $opts side right] $target
        } elseif {[dict exists $opts side] || [dict exists $opts level]} {
            return -code error {Supply -relative for an explicit destination}
        } else {
            $manager dock $id
        }
        return
    }
    proc Lock {group session args} {
        # Change pane locking.
        #  pane - Title of the pane in this layout.
        #  enabled - Boolean indicating whether to lock the pane.
        #
        # Locking a docked pane prevents moving and undocking it and protects the edges selected by the layout lock
        # policy.
        #
        # Synopsis: pane enabled
        # Returns: An empty string.
        set opts [Parse [list $group lock] {Change pane locking} [Subject $group {
            {enabled -type boolean -help {Lock the pane}}
        }] $args]
        lassign [Resolve $session $group $opts] manager id state records title
        set enabled [dict get $opts enabled]
        if {$enabled} {
            Docked $records $title
            $manager constraints $id -locked true -lockedside [Call $manager LockButtonSides $id]
        } else {
            $manager constraints $id -locked false
        }
        return
    }
    proc Swap {group session args} {
        # Exchange two docked panes.
        #  pane - Title of the pane in this layout.
        #  target - Other pane title.
        #
        # Both panes must be docked in the same manager and allow movement.
        #
        # Synopsis: pane target
        # Returns: An empty string.
        set opts [Parse [list $group swap] {Exchange two docked panes} [Subject $group {
            {target -help {Other pane title}}
        }] $args]
        lassign [Resolve $session $group $opts] manager id state records title
        Docked $records $title
        set other [Docked $records [dict get $opts target]]
        $manager swap $id $other
        return
    }
    proc Move {group session args} {
        # Move a docked pane.
        #  pane - Title of the pane in this layout.
        #  target - Reference pane title.
        #  -side side - Position relative to target. Choose from `left`, `right`, `top`, `bottom`, `before`,
        #    `after`. Defaults to `right`.
        #  -level count - Number of ancestors above the target. Defaults to zero.
        #
        # Both panes must be docked. Edge placements can create a new split. The before and after placements insert
        # a sibling within the existing parent.
        #
        # Synopsis: pane target ?-side side? ?-level count?
        # Returns: An empty string.
        set opts [Parse [list $group move] {Move a docked pane} [Subject $group {
            {target -help {Reference pane title}}
            {-side= -enum {left right top bottom before after} -default right -help {Position relative to target}}
            {-level= -type integer -default 0 -help {Number of ancestors above the target}}
        }] $args]
        lassign [Resolve $session $group $opts] manager id state records title
        Docked $records $title
        set other [Docked $records [dict get $opts target]]
        $manager move $id -[dict get $opts side] [Ancestor $manager $other [dict get $opts level]]
        return
    }
    proc Proportions {group session args} {
        # Read or set the enclosing split proportions.
        #  pane - Title of the pane in this layout.
        #  -level count - Extra levels above the parent. Defaults to zero.
        #  -weights weights - One positive weight per child.
        #
        # Omit `-weights` to read the current split. For two children, weights of `{2 1}` give the first child twice
        # the share of the second.
        #
        # Synopsis: pane ?-level count? ?-weights weights?
        # Returns: The normalized list of proportions in child order.
        set opts [Parse [list $group proportions] {Read or set the enclosing split proportions} [Subject $group {
            {-level= -type integer -default 0 -help {Extra levels above the parent}}
            {-weights= -type list -help {One positive weight per child}}
        }] $args]
        lassign [Resolve $session $group $opts] manager id state records title
        Docked $records $title
        set parent [Ancestor $manager [Ancestor $manager $id [dict get $opts level]] 1]
        if {[dict exists $opts weights]} {
            return [$manager proportions $parent [dict get $opts weights]]
        }
        return [$manager proportions $parent]
    }
}

namespace eval ::spicetracesurfer::gui::commands::panel {
    namespace path [namespace parent]
    Register {
        info          Info                                                          query
        focus         {::spicetracesurfer::gui::commands::pane::Focus panel}        mutation
        focused       {::spicetracesurfer::gui::commands::pane::Focused panel}      query
        hide          {::spicetracesurfer::gui::commands::pane::Hide panel}         mutation
        show          {::spicetracesurfer::gui::commands::pane::Show panel}         mutation
        undock        {::spicetracesurfer::gui::commands::pane::Undock panel}       mutation
        dock          {::spicetracesurfer::gui::commands::pane::Dock panel}         mutation
        lock          {::spicetracesurfer::gui::commands::pane::Lock panel}         mutation
        swap          {::spicetracesurfer::gui::commands::pane::Swap panel}         mutation
        move          {::spicetracesurfer::gui::commands::pane::Move panel}         mutation
        geometry      {::spicetracesurfer::gui::commands::pane::Geometry panel}     configuration
        state         {::spicetracesurfer::gui::commands::pane::State panel}        configuration
        proportions   {::spicetracesurfer::gui::commands::pane::Proportions panel}  configuration
        layout        Layout                                                        query
        list          List                                                          query
    }
    proc Info {session args} {
        # Read the state and placement of a main panel.
        #  panel - Visible panel title.
        #
        # Synopsis: panel
        # Returns: A dictionary with title, state and locked. Floating panels also report geometry.
        set opts [Parse {panel info} {Read pane properties} {
            {panel -help {Visible panel title}}
        } $args]
        set manager [Widget $session topLayout]
        set title [dict get $opts panel]
        return [PaneInfo $manager $title [Lookup [Panels $session $manager] $title panel]]
    }
    proc Layout {session args} {
        # Read the hierarchy and proportions of the main panels.
        #
        # Only docked main panels appear in this tree.
        #
        # Returns: A nested dictionary or an empty dictionary for an empty layout. A leaf has a title. A split has
        # orient, proportions and an ordered list of children.
        Parse {panel layout} {Read the hierarchy and proportions of the main panels} {} $args
        set manager [Widget $session topLayout]
        return [LayoutTree $manager [$manager tree]]
    }
    proc List {session args} {
        # List main panel titles.
        #
        # Returns: A list of main panel titles including hidden and floating panels.
        Parse {panel list} {List main panel titles} {} $args
        set manager [Widget $session topLayout]
        return [dict keys [Panels $session $manager]]
    }
}

namespace eval ::spicetracesurfer::gui::commands::plot {
    namespace path [namespace parent]
    Register {
        info          Info                                                         query
        pick          Pick                                                         query
        focus         {::spicetracesurfer::gui::commands::pane::Focus plot}        mutation
        focused       {::spicetracesurfer::gui::commands::pane::Focused plot}      query
        hide          {::spicetracesurfer::gui::commands::pane::Hide plot}         mutation
        show          {::spicetracesurfer::gui::commands::pane::Show plot}         mutation
        remove        Remove                                                       mutation
        undock        {::spicetracesurfer::gui::commands::pane::Undock plot}       mutation
        dock          {::spicetracesurfer::gui::commands::pane::Dock plot}         mutation
        lock          {::spicetracesurfer::gui::commands::pane::Lock plot}         mutation
        swap          {::spicetracesurfer::gui::commands::pane::Swap plot}         mutation
        move          {::spicetracesurfer::gui::commands::pane::Move plot}         mutation
        geometry      {::spicetracesurfer::gui::commands::pane::Geometry plot}     configuration
        state         {::spicetracesurfer::gui::commands::pane::State plot}        configuration
        proportions   {::spicetracesurfer::gui::commands::pane::Proportions plot}  configuration
        list          List                                                         query
        add           Add                                                          mutation
        editname      EditName                                                     interface
        rename        Rename                                                       mutation
        configure     Configure                                                    configuration
        inherit       Inherit                                                      mutation
        reset         Reset                                                        mutation
        exportdialog  ExportDialog                                                 interface
        export        Export                                                       control
        exportinfo    ExportInfo                                                   query
        exportdraft   ExportDraft                                                  interface
        exportreset   ExportReset                                                  interface
        exportcancel  ExportCancel                                                 interface
        exportaccept  ExportAccept                                                 control
    }
    proc ExportInfo {session args} {
        # Return format and draft or empty if the vector export dialog is closed.
        #  plot - Plot title.
        set opts [Parse {plot exportinfo} {Return format and draft or empty if the vector export dialog is closed} {
            {plot -help {Plot title}}
        } $args]
        set toolbar [dict get [Graph $session $opts] path]
        return [$toolbar exportform info]
    }
    proc ExportDraft {session args} {
        # Read or edit the open vector export form.
        #  plot - Plot title.
        #  changes - Field values keyed by export option name without a dash.
        #
        # Synopsis: plot ?changes?
        set opts [Parse {plot exportdraft} {Read or edit the open vector export form} {
            {plot -help {Plot title}}
            {changes -optional -type dict -help {Field values keyed by export option name without a dash}}
        } $args]
        set toolbar [dict get [Graph $session $opts] path]
        if {[dict exists $opts changes]} {
            return [$toolbar exportform draft [dict get $opts changes]]
        }
        return [$toolbar exportform draft]
    }
    proc ExportReset {session args} {
        # Reset the open export draft from current graph settings.
        #  plot - Plot title.
        set opts [Parse {plot exportreset} {Reset the open export draft from current graph settings} {
            {plot -help {Plot title}}
        } $args]
        set toolbar [dict get [Graph $session $opts] path]
        return [$toolbar exportform reset]
    }
    proc ExportCancel {session args} {
        # Dismiss the vector export form without applying its draft.
        #  plot - Plot title.
        set opts [Parse {plot exportcancel} {Dismiss the vector export form without applying its draft} {
            {plot -help {Plot title}}
        } $args]
        set toolbar [dict get [Graph $session $opts] path]
        return [$toolbar exportform cancel]
    }
    proc ExportAccept {session args} {
        # Write the draft and dismiss the form after success.
        #  plot - Plot title.
        #  file - Destination to write or omit for a file picker.
        #
        # Synopsis: plot ?file?
        set opts [Parse {plot exportaccept} {Write the draft and dismiss the form after success} {
            {plot -help {Plot title}}
            {file -optional -help {Destination to write or omit for a file picker}}
        } $args]
        set toolbar [dict get [Graph $session $opts] path]
        if {[dict exists $opts file]} {
            return [$toolbar exportform accept [dict get $opts file]]
        }
        return [$toolbar exportform accept]
    }
    proc Pick {session args} {
        # List inspection targets at a graph-local pixel without changing waveform selection.
        #  plot - Visible plot title.
        #  x - Horizontal widget pixel.
        #  y - Vertical widget pixel.
        #  -halo pixels - Nonnegative radius for guides and curves. Defaults to contextPickHalo.
        #  -types list - Restrict results to cursor, pair, waveform, axis, track or plot.
        #
        # Synopsis: plot x y ?-halo pixels? ?-types list?
        # Returns: Ordered dictionaries with type and id, plus applicable name, label, distance and axis ownership.
        set opts [Parse {plot pick} {Find objects at a graph pixel} {
            {plot -help {Visible plot title}}
            {x -type integer -help {Horizontal widget pixel}}
            {y -type integer -help {Vertical widget pixel}}
            {-halo= -type integer -help {Search radius in pixels}}
            {-types= -type list -help {Object types to include}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        return [Call $w Pick [dict get $opts x] [dict get $opts y] $opts]
    }
    proc Info {session args} {
        # Read placement, configured preferences and current RBC display values.
        #  plot - Visible plot title.
        #
        # For a detached pane, tab identifies its remembered home.
        #
        # Synopsis: plot
        # Returns: A dictionary with title, state, locked, tab, type, inheritpreferences and configured settings.
        # The renderer setting is the requested preset. The screenrenderer and antialias fields
        # report the actual RBC options, including the resolution of default.
        # Other live fields are displaytitle, titlevisible, gridvisible and legendvisible (global legend).
        # Cartesian graphs include visibletrackgrids and visibletracklegends in track order.
        # The crosshairs field contains the settings returned by `view crosshairs`.
        # Floating panes also report geometry.
        set opts [Parse {plot info} {Read pane properties} {
            {plot -help {Visible plot title}}
        } $args]
        set manager [PlotLayout $session]
        set title [dict get $opts plot]
        set record [Graph $session $opts]
        set w [dict get $record window]
        set id [dict get $record id]
        set result [PaneInfo $manager $title $record]
        dict set result tab [$manager tabtitle [$manager tab $id]]
        dict set result crosshairs [[dict get $record path] crosshairs get]
        if {[$w configure -type] in {polar smith}} {
            dict set result datacoordinates [$w configure -datacoordinates]
            dict set result angleunits [$w configure -angleunits]
        }
        if {[$w configure -type] eq {smith}} {
            set result [dict merge $result [Properties $w {smithgrid cdataformat z0}]]
        }
        if {[$w configure -type] eq {graph}} {
            set result [dict merge $result [Properties $w {trackresize trackscroll tracklegendposition}]]
        }
        return [dict merge $result [Properties $w {type inheritpreferences showplottitles showplotlegend\
                                                           renderer plotgrid legendposition legendrows tracklegendmode\
                                                           tracelabelformat}] [$w rendering]]
    }
    proc Remove {session args} {
        # Delete a plot and its waveforms.
        #  plot - Visible plot title.
        #
        # Deletes the pane and its plotted waveforms while retaining their source data. Layout constraints protect
        # the last docked pane.
        #
        #  -force - Skip the confirmation for this operation.
        # Synopsis: plot ?-force?
        # Returns: An empty string on success or 0 on cancellation.
        set opts [Parse {plot remove} {Delete a plot and its waveforms} {
            {plot -help {Visible plot title}}
            {-force -help {Skip the confirmation prompt}}
        } $args]
        set manager [PlotLayout $session]
        set graph [Graph $session $opts]
        set remember false
        if {![dict exists $opts force]} {
            lassign [Call $session ConfirmRemoval Plot [dict get $opts plot] [dict get $graph window]] approved remember
            if {!$approved} {
                return 0
            }
            if {[dict get [Graph $session $opts] window] ne [dict get $graph window]} {
                return -code error {The plot changed during confirmation}
            }
        }
        $manager remove [dict get $graph id]
        if {$remember} {
            Call $session DisableConfirmation confirmPlotRemoval
        }
        return
    }
    proc List {session args} {
        # List plots in tab order followed by floating and hidden plots.
        #  -tab title - Restrict to plots docked on this tab.
        #  -state state - Restrict to a pane state. Choose from `docked`, `floating`, `hidden`.
        #
        # Docked plots appear in tab and layout order, followed by floating and hidden plots. A tab filter includes
        # only plots docked on that tab.
        #
        # Synopsis: ?-tab title? ?-state state?
        # Returns: A list of matching plot titles.
        set opts [Parse {plot list} {List plots in tab order followed by floating and hidden plots} {
            {-tab= -help {Restrict to plots docked on this tab}}
            {-state= -enum {docked floating hidden} -help {Restrict to a pane state}}
        } $args]
        set manager [PlotLayout $session]
        set panel [Widget $session plotsPanel]
        set records [Graphs $panel]
        if {[dict exists $opts tab]} {
            set page [Lookup [Tabs $manager] [dict get $opts tab] tab]
        }
        set titles [list]
        dict for {title record} $records {
            if {[info exists page] && [dict getdef $record tab {}] ne $page} {
                continue
            }
            if {[dict exists $opts state] && [dict get $opts state] ne [dict get $record state]} {
                continue
            }
            lappend titles $title
        }
        return $titles
    }
    proc Add {session args} {
        # Create a plot beside a docked plot or an enclosing group.
        #  -type type - Graph type. Choose from `graph`, `polar`, `smith`. Defaults to `graph`.
        #  -relative title - Docked plot title, defaults to the first on the selected tab.
        #  -side side - Placement edge. Choose from `left`, `right`, `top`, `bottom`. Defaults to `right`.
        #  -level count - Number of ancestors above the reference plot. Defaults to zero.
        #
        # Uses the same placement constraints as the Add pane menu. A positive level places the new plot beside an
        # enclosing group. A Cartesian graph starts with one track. Use `track add` to
        # split the same plot into additional tracks without recreating its waveforms.
        #
        # ```tcl
        # plot add -type graph -relative {Plot 1} -side bottom
        # ```
        #
        # Synopsis: ?-type type? ?-relative title? ?-side side? ?-level count?
        # Returns: The generated plot title.
        set opts [Parse {plot add} {Add a pane and return its title} {
            {-type= -enum {graph polar smith} -default graph -help {Graph type}}
            {-relative= -help {Docked plot title, defaults to the first on the selected tab}}
            {-side= -enum {left right top bottom} -default right -help {Placement edge}}
            {-level= -type integer -default 0 -help {Number of ancestors above the reference plot}}
        } $args]
        set manager [PlotLayout $session]
        set panel [Widget $session plotsPanel]
        set records [Graphs $panel]
        return [AddPlot $panel $manager $records $opts]
    }
    proc EditName {session args} {
        # Open the plot name editor. Acceptance uses the normal `plot rename` recording path.
        #  plot - Plot title with a visible docked or floating header.
        #
        # Synopsis: plot
        # Returns: An empty string without waiting for the edit.
        set opts [Parse {plot editname} {Open the plot name editor} {
            {plot -help {Plot title with a visible docked or floating header}}
        } $args]
        set id [dict get [Graph $session $opts] id]
        [PlotLayout $session] editpane $id
        Call [Widget $session dataPanel] CloseEditor
        return
    }
    proc Rename {session args} {
        # Rename a plot.
        #  plot - Plot title.
        #  name - New unique title.
        #
        # Titles must be nonblank and unique across docked, floating and hidden plots.
        #
        # Synopsis: plot name
        # Returns: The accepted plot title.
        set opts [Parse {plot rename} {Rename a plot} {
            {plot -help {Plot title}}
            {name -help {New unique title}}
        } $args]
        set manager [PlotLayout $session]
        set title [dict get $opts plot]
        set id [dict get [Graph $session $opts] id]
        set name [dict get $opts name]
        if {$title ne $name} {
            Call [Widget $session plotsPanel] CheckTitle plot $name
            $manager header $id -title $name
            if {[$manager header $id -title] ne $name} {
                return -code error {Enter a unique nonblank plot title}
            }
        }
        return $name
    }
    proc Configure {session args} {
        # Read local graph settings or edit them to disable inheritance.
        #  plot - Plot title.
        #  -showplottitles boolean - Display plot title.
        #  -showplotlegend boolean - Display legend.
        #  -legendposition site - Outside margin `left`, `right`, `top` or `bottom`. Polar and Smith plots
        #    also accept inside anchors `nw`, `n`, `ne`, `w`, `center`, `e`, `sw`, `s` and `se`.
        #  -legendrows count - Requested top or bottom rows from 0 to 10000. Zero wraps automatically.
        #  -renderer preset - Use default, native, cairo-default, cairo-none, cairo-gray, cairo-fast, cairo-good
        #    or cairo-best. Cairo presets require a Cairo-enabled RBC build.
        #  -plotgrid mode - Grid visibility. Choose from `on`, `off`, `default`.
        #  -trackresize boolean - Enable separator dragging on a Cartesian plot.
        #  -trackscroll boolean - Capture current track heights and scroll the stack. False restores fit.
        #  -tracklegendposition anchor - Default inside anchor for unpinned Cartesian tracks.
        #    Choose `nw`, `n`, `ne`, `w`, `center`, `e`, `sw`, `s` or `se`.
        #  -tracklegendmode mode - Track legend placement. Choose from `global`, `perTrack`, `both`.
        #  -smithgrid mode - Smith grid family, impedance, admittance or both. Preserves input quantities.
        #  -cdataformat quantity - Complex Smith input, gamma, impedance (ohms) or admittance (siemens).
        #  -z0 ohms - Positive finite reference impedance for Smith conversions and closest readings.
        #  -datacoordinates mode - Polar plots and Smith charts. Use cartesian or polar (angle, radius).
        #  -angleunits units - Default radians or degrees for polar input and closest hits on this plot.
        #  -tracelabelformat format - Label depth. Use `short` for the trace, `plot` to include its RAW plot, or
        #    `full` to include the source.
        #
        # A local edit disables inheritance for the entire plot. Queries preserve it. Use `plot info`
        # to compare configured settings with rendering and `plot inherit` to resume following changes.
        #
        # Omit settings to read all available options. Give one switch to read its value.
        #
        # Synopsis: plot ?option?
        # Synopsis: plot option value ?option value ...?
        # Returns: A dictionary with dash-prefixed keys, one value, or an empty string after editing.
        set spec {
            {plot -help {Plot title}}
            {-showplottitles= -type boolean -help {Display plot title}}
            {-showplotlegend= -type boolean -help {Display legend}}
            {-legendposition= -enum {left right top bottom nw n ne w center e sw s se}\
                     -help {Margin or polar/Smith inside anchor}}
            {-legendrows= -type integer -validate {$arg >= 0 && $arg <= 10000}
             -help {Top/bottom legend rows, 0 automatic, 1 horizontal}}
            {-plotgrid= -enum {on off default} -help {Grid visibility}}
            {-trackresize= -type boolean -help {Resize tracks by dragging separators}}
            {-trackscroll= -type boolean -help {Scroll tracks instead of fitting them}}
            {-tracklegendposition= -enum {nw n ne w center e sw s se} -help {Default anchor inside each track}}
            {-tracklegendmode= -enum {global perTrack both} -help {Track legend placement}}
            {-smithgrid= -enum {impedance admittance both} -help {Smith grid family}}
            {-cdataformat= -enum {gamma impedance admittance} -help {Smith complex input quantity}}
            {-z0= -type double -validate {$arg > 0 && $arg < Inf} -help {Smith reference impedance in ohms}}
            {-angleunits= -enum {radians degrees} -help {Polar angle input and closest units}}
            {-datacoordinates= -enum {cartesian polar} -help {Polar or Smith default for real pairs}}
            {-tracelabelformat= -enum {short plot full} -help {Waveform label format}}
        }
        lappend spec [list -renderer= -enum [::spicetracesurfer::gui::PlotPreferences renderers]\
                              -help {Screen renderer}]
        lassign [ParseConfiguration $session {plot configure}\
                         {Read or edit local graph settings. Editing disables inheritance} $spec $args] query opts
        if {$query} {
            return $opts
        }
        set w [dict get [Graph $session $opts] window]
        dict unset opts plot
        if {[dict exists $opts legendposition] && ([dict get $opts legendposition] ni\
                                                           [::spicetracesurfer::gui::PlotPreferences legendPositions\
                                                                    [$w configure -type]])} {
            return -code error {Inside legend positions require a polar plot or Smith chart}
        }
        if {([$w configure -type] ne {graph}) && [dict exists $opts tracklegendposition]} {
            return -code error {Track legend positions require a Cartesian graph}
        }
        if {([$w configure -type] ne {graph}) && ([dict exists $opts trackresize] || [dict exists $opts trackscroll])} {
            return -code error {Track resizing and scrolling require a Cartesian graph}
        }
        if {([$w configure -type] ne {smith}) && ([dict exists $opts smithgrid] ||\
                                                          [dict exists $opts cdataformat] || [dict exists $opts z0])} {
            return -code error {Smith grid, complex input and reference impedance require a Smith chart}
        }
        if {([dict exists $opts datacoordinates] || [dict exists $opts angleunits]) &&\
                    ([$w configure -type] ni {polar smith})} {
            return -code error {Coordinate mode and angle units require a polar plot or Smith chart}
        }
        if {![dict size $opts]} {
            return -code error {Supply at least one plot option}
        }
        $w configure {*}[Switches $opts]
        return
    }
    proc Inherit {session args} {
        # Enable or disable following session preferences.
        #  plot - Plot title.
        #  enabled - Boolean indicating whether to follow session preferences.
        #
        # Enabling inheritance immediately applies current session defaults. Disabling it keeps the present
        # settings.
        #
        # Synopsis: plot enabled
        # Returns: An empty string.
        set opts [Parse {plot inherit} {Enable or disable following session preferences} {
            {plot -help {Plot title}}
            {enabled -type boolean -help {Enable inheritance and apply current defaults}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        $w configure -inheritpreferences [dict get $opts enabled]
        return
    }
    proc Reset {session args} {
        # Apply current defaults once.
        #  plot - Plot title.
        #
        # Copies the current session defaults once and restores the graphtoolbar crosshair defaults.
        # Preserves the inheritance flag, axes and waveforms.
        #
        # Synopsis: plot
        # Returns: An empty string.
        set opts [Parse {plot reset} {Apply current defaults once} {
            {plot -help {Plot title}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        $w resetPreferences
        return
    }
    proc ExportDialog {session args} {
        # Open the corresponding plot export dialog and wait for it to close.
        #  plot - Plot title.
        #  format - png, ps, eps, svg or pdf. Both ps and eps open the PostScript settings.
        #
        # Use `plot export` for unattended output.
        #
        # Synopsis: plot format
        # Returns: An empty string.
        set opts [Parse {plot exportdialog} {Open an interactive plot export dialog} {
            {plot -help {Plot title}}
            {format -enum {png ps eps svg pdf} -help {Export format}}
        } $args]
        set record [Graph $session $opts]
        set format [dict get $opts format]
        if {$format eq {png}} {
            Call $session SaveSnapshot [dict get $record window]
        } else {
            set menu [[dict get $record path] subwidget exportMenu]
            $menu invoke [dict get {ps PostScript... eps PostScript... svg SVG... pdf PDF...} $format]
        }
        return
    }
    proc Export {session args} {
        # Save the plot using its current export settings.
        #  plot - Plot title.
        #  file - Output path ending in .png, .ps, .eps, .svg or .pdf.
        #  -decorations boolean - Include decorations in vector output.
        #  -width value - Vector output width.
        #  -height value - Vector output height.
        #  -embedfonts boolean - Embed fonts in SVG or PDF.
        #  -center boolean - Center PostScript output.
        #  -landscape boolean - Rotate PostScript output.
        #  -maxpect boolean - Maximize PostScript size preserving aspect ratio.
        #  -padx value - PostScript horizontal padding.
        #  -pady value - PostScript vertical padding.
        #  -paperwidth value - PostScript paper width.
        #  -paperheight value - PostScript paper height.
        #  -colormode value - PostScript color mode, one of `color`, `grayscale`, `greyscale` or `monochrome`.
        #
        # The filename extension selects the output format. PNG captures the current widget and accepts no vector
        # export options. PDF and SVG support font embedding. PostScript settings apply only to PS and EPS files.
        #
        # Synopsis: plot file ?-decorations boolean? ?-width value? ?-height value? ?-embedfonts boolean? ?-center
        # boolean? ?-landscape boolean? ?-maxpect boolean? ?-padx value? ?-pady value? ?-paperwidth value?
        # ?-paperheight value? ?-colormode value?
        # Returns: The requested output path.
        set opts [Parse {plot export} {Save the plot using its current export settings} {
            {plot -help {Plot title}}
            {file -help {Output path ending in .png, .ps, .eps, .svg or .pdf}}
            {-decorations= -type boolean -help {Include decorations in vector output}}
            {-width= -help {Vector output width}}
            {-height= -help {Vector output height}}
            {-embedfonts= -type boolean -help {Embed fonts in SVG or PDF}}
            {-center= -type boolean -help {Center PostScript output}}
            {-landscape= -type boolean -help {Rotate PostScript output}}
            {-maxpect= -type boolean -help {Maximize PostScript size preserving aspect ratio}}
            {-padx= -help {PostScript horizontal padding}}
            {-pady= -help {PostScript vertical padding}}
            {-paperwidth= -help {PostScript paper width}}
            {-paperheight= -help {PostScript paper height}}
            {-colormode= -help {PostScript color mode}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set title [dict get $opts plot]
        dict unset opts plot
        set started [clock milliseconds]
        set file [dict get $opts file]
        set format [string tolower [file extension $file]]
        set options [Switches [dict remove $opts file]]
        switch -- $format {
            .png {
                if {[llength $options]} {
                    return -code error {PNG snapshots use the current graph dimensions and appearance}
                }
                set image [image create photo]
                try {
                    $w graph snap $image
                    $image write $file -format png
                } finally {
                    image delete $image
                }
            }
            .ps -
            .eps {
                $w graph postscript output $file {*}$options
            }
            .svg -
            .pdf {
                $w graph [string range $format 1 end] output $file {*}$options
            }
            default {
                return -code error {Expected .png, .ps, .eps, .svg or .pdf}
            }
        }
        set duration [expr {[clock milliseconds] - $started}]
        Call $session Log notice export "Exported $title to $file ($duration ms)"\
                [dict create plot $title file $file durationMs $duration]
        return $file
    }
}

namespace eval ::spicetracesurfer::gui::commands::track {
    namespace path [namespace parent]
    Register {
        list          List          query
        info          Info          query
        add           Add           mutation
        remove        Remove        mutation
        configure     Configure     configuration
        bbox          Bbox          query
        sashpos       Sashpos       interface
        view          View          interface
        identify      Identify      query
        separator     Separator     query
    }
    proc Identify {session args} {
        # Return the track at graph-local pixels, including data within the resize handle.
        #  plot - Cartesian plot title.
        #  x - Horizontal pixel.
        #  y - Vertical pixel.
        set opts [Parse {track identify} {Identify a track at a graph pixel} {
            {plot -help {Cartesian plot title}}
            {x -type integer -help {Horizontal pixel}}
            {y -type integer -help {Vertical pixel}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        Order $w
        set x [dict get $opts x]
        set y [dict get $opts y]
        if {![$w graph inside $x $y]} {
            return
        }
        return [$w graph track identify [expr {[$w graph cget -invertxy] ? $x : $y}]]
    }
    proc Separator {session args} {
        # Identify the track preceding a divider or its extended resize handle.
        #  plot - Cartesian plot title.
        #  x - Horizontal pixel.
        #  y - Vertical pixel.
        set opts [Parse {track separator} {Identify a track divider at a graph pixel} {
            {plot -help {Cartesian plot title}}
            {x -type integer -help {Horizontal pixel}}
            {y -type integer -help {Vertical pixel}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        Order $w
        return [$w graph track separator [dict get $opts x] [dict get $opts y]]
    }
    proc Order {w} {
        # Require a Cartesian graph before using any track operations.
        if {[$w configure -type] ne {graph}} {
            return -code error {Tracks require a graph}
        }
        return [$w graph track order]
    }
    proc List {session args} {
        # List track names.
        #  plot - Plot title.
        #
        # Every Cartesian graph starts with one track. Names are local to the plot.
        #
        # Synopsis: plot
        # Returns: Track names in display order.
        set opts [Parse {track list} {List track names} {
            {plot -help {Plot title}}
        } $args]
        return [Order [dict get [Graph $session $opts] window]]
    }
    proc Info {session args} {
        # Read track properties.
        #  plot - Plot title.
        #  track - Track name.
        #
        # Synopsis: plot track
        # Returns: A dictionary with name, yaxes (left), y2axes (right), weight, height, minheight,
        # effective `grid` and `legend` (`on` or `off`), grid axis names `gridx` and `gridy`, and `legendposition`.
        # Each appearance field also has a `policy` suffix for the requested value, for example `gridypolicy`.
        # Use `track bbox` for the visible rectangle, which can be shorter than the requested height.
        set opts [Parse {track info} {Read track properties} {
            {plot -help {Plot title}}
            {track -help {track name}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set order [Order $w]
        set track [dict get $opts track]
        if {$track ni $order} {
            return -code error "Unknown track '$track'"
        }
        return [dict create name $track {*}[Call $w TrackAppearance $track]\
                        weight [$w graph track cget $track -weight]\
                        height [$w graph track cget $track -height] minheight [$w graph track cget $track -minheight]\
                        yaxes [lmap id [$w graph track cget $track -yaxes] {$w axisName $id}]\
                        y2axes [lmap id [$w graph track cget $track -y2axes] {$w axisName $id}]]
    }
    proc Configure {session args} {
        # Read or edit track size, grid and local legend without changing plot inheritance.
        #  plot - Cartesian graph title.
        #  track - Local track name.
        #  -grid mode - Use `on`, `off` or `auto` to follow plot grid visibility.
        #  -legend mode - Use `on` or `off` to override local legend visibility, or `auto` to follow plot settings.
        #  -gridx axis - Shared X axis for vertical lines. Use `auto` for the primary X axis.
        #  -gridy axis - Local Y axis for horizontal lines. Use `auto` for the first left axis.
        #  -legendposition anchor - Use `auto` to follow the plot or pin the legend to `nw`, `n`, `ne`,
        #    `w`, `center`, `e`, `sw`, `s` or `se`. A query returns the policy. Read `track info` for the live anchor.
        #  -weight number - Relative share of spare space in fit mode.
        #  -height pixels - Requested extent in scroll mode. Entering scroll mode captures the fitted extent.
        #  -minheight pixels - Minimum extent in either layout, subject to available space in fit mode.
        #
        # Synopsis: plot track ?option?
        # Synopsis: plot track option value ?option value ...?
        # Returns: A dictionary of settings, one setting or an empty string after an edit.
        lassign [ParseConfiguration $session {track configure} {Track settings} {
            {plot -help {Cartesian graph title}}
            {track -help {Track name}}
            {-grid= -enum {auto on off} -help {Track grid visibility or auto to follow the plot}}
            {-legend= -enum {auto on off} -help {Local legend visibility or auto to follow the plot}}
            {-gridx= -help {Shared X axis for grid ticks or auto}}
            {-gridy= -help {Track Y axis for grid ticks or auto}}
            {-legendposition= -enum {auto nw n ne w center e sw s se} -help {Inside anchor or auto to follow the plot}}
            {-weight= -type double -help {Positive fit weight}}
            {-height= -type integer -help {Scroll height in pixels}}
            {-minheight= -type integer -help {Minimum height in pixels}}
        } $args] query opts
        if {$query} {
            return $opts
        }
        set w [dict get [Graph $session $opts] window]
        Order $w
        Call $w ConfigureTrack [dict get $opts track] [Switches [dict remove $opts plot track]]
        return
    }
    proc Bbox {session args} {
        # Read the visible part of a track in widget coordinates.
        #  plot - Cartesian graph title.
        #  track - Local track name.
        #
        # Returns: Left, top, right and bottom in pixels. Offscreen tracks have zero visible extent.
        set opts [Parse {track bbox} {Read the visible track rectangle} {
            {plot -help {Cartesian graph title}}
            {track -help {Track name}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        Order $w
        return [$w graph track bbox [dict get $opts track]]
    }
    proc Sashpos {session args} {
        # Read or move the separator following a track. Recording captures the resulting sizes.
        #  plot - Cartesian graph title.
        #  track - Name of the preceding track, which must have a neighbour.
        #  position - Optional widget coordinate in pixels along the stacking direction.
        #
        # Synopsis: plot track ?position?
        # Returns: The actual separator position after clamping.
        set opts [Parse {track sashpos} {Read or move a track separator} {
            {plot -help {Cartesian graph title}}
            {track -help {Track preceding the separator}}
            {position -optional -type integer -help {New pixel coordinate}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        Order $w
        set result [$w graph track sashpos [dict get $opts track] {*}[dict getdef $opts position {}]]
        if {[dict exists $opts position]} {
            Call $session RefreshTrackSize $w
        }
        return $result
    }
    proc View {session args} {
        # Inspect or scroll the track stack without changing data ranges or navigation history.
        #  plot - Cartesian graph title.
        #  operation - Optional moveto or scroll.
        #  amount - Fraction or signed scroll count.
        #  units - Units or pages for relative movement.
        #
        # Synopsis: plot ?moveto fraction|scroll count units|pages?
        # Returns: First and last visible fractions. A fitted stack returns 0.0 1.0.
        set opts [Parse {track view} {Read or scroll the track viewport} {
            {plot -help {Cartesian graph title}}
            {operation -optional -enum {moveto scroll} -help {Viewport operation}}
            {amount -optional -type double -help {Fraction or signed scroll count}}
            {units -optional -enum {units pages} -help {Scroll distance unit}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        Order $w
        return [Call $w TrackView {*}[ScrollArguments $opts]]
    }
    proc Add {session args} {
        # Add a track and return its name.
        #  plot - Cartesian graph title.
        #  -relative track - Reference track, omit to append.
        #  -side side - Placement relative to the reference. Choose from `before`, `after`. Defaults to `after`.
        #
        # Creates a track with independent left and right Y axes. Without a reference track, the new track is appended.
        #
        # Synopsis: plot ?-relative track? ?-side side?
        # Returns: The generated track name.
        set opts [Parse {track add} {Add a track and return its name} {
            {plot -help {Cartesian graph title}}
            {-relative= -default {} -help {Reference track, omit to append}}
            {-side= -enum {before after} -default after -help {Placement relative to the reference}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set order [Order $w]
        set anchor [dict get $opts relative]
        if {($anchor ne {}) && ($anchor ni $order)} {
            return -code error "Unknown track '$anchor'"
        }
        set track [$w addTrack $anchor [dict get $opts side]]
        Call $session Log info plot "Added $track to [dict get $opts plot]"
        return $track
    }
    proc Remove {session args} {
        # Remove a track and its plotted waveforms.
        #  plot - Cartesian graph title.
        #  track - Track name.
        #
        # Removes the plotted waveforms and all generated Y axes. Source vectors survive. Removing the last
        # or a protected track raises an error.
        #
        # Synopsis: plot track
        # Returns: An empty string.
        set opts [Parse {track remove} {Remove a track and its plotted waveforms} {
            {plot -help {Cartesian graph title}}
            {track -help {Track name}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set order [Order $w]
        set track [dict get $opts track]
        if {$track ni $order} {
            return -code error "Unknown track '$track'"
        }
        if {![Call $w CanRemoveTrack $track]} {
            return -code error {The last or a protected track cannot be removed}
        }
        $w removeTrack $track
        Call $session Log info plot "Removed $track from [dict get $opts plot]"
        return
    }
}

namespace eval ::spicetracesurfer::gui::commands::waveform {
    namespace path [namespace parent]
    Register {
        list          List          query
        info          Info          query
        add           Add           mutation
        adddialog     AddDialog     interface
        axis          Axis          mutation
        move          Move          mutation
        dragstart     DragStart     interface
        dragto        DragTo        interface
        draginfo      DragInfo      query
        dragcancel    DragCancel    interface
        drop          Drop          interface
        configure     Configure     configuration
        reset         Reset         mutation
        selected      Selected      query
        hidden        Hidden        query
        hide          Hide          mutation
        show          Show          mutation
        clear         Clear         mutation
        select        Select        mutation
        remove        Remove        mutation
        identify      Identify      query
    }
    proc Destination {session opts} {
        # Validate all Y traces and resolve the current plot and track for both insertion paths.
        #  session - Owning application session.
        #  opts - Parsed arguments with plot, path, multiple and optional track.
        set paths [dict get $opts path]
        if {![dict get $opts multiple]} {
            set paths [list $paths]
        }
        if {![llength $paths]} {
            return -code error {Supply at least one trace path}
        }
        set traces [list]
        foreach path $paths {
            set trace [ResolveTrace $session $path]
            if {[$trace configure -stale]} {
                return -code error -errorcode {SPICETRACESURFER TRACE STALE} {Cannot plot a stale calculation}
            }
            lappend traces $trace
        }
        set record [Graph $session $opts]
        set tracks [dict getdef $record tracks {}]
        set track [dict getdef $opts track [lindex $tracks 0]]
        if {[dict exists $opts track] && ($track ni $tracks)} {
            return -code error "Unknown track '$track'"
        }
        return [list $traces [dict get $record window] $track]
    }
    proc AddDialog {session args} {
        # Choose an independent X vector for one insertion. Acceptance submits waveform add.
        #  plot - Destination plot title.
        #  path - Y trace path.
        #  -multiple boolean - Interpret path as a nonempty list of paths, preserving input order.
        #  -track name - Destination track, defaults to the first.
        #
        # Synopsis: plot path ?-multiple boolean? ?-track name?
        # Returns: An empty string while the dialog is open.
        set opts [Parse {waveform adddialog} {Choose the X vector for a new waveform} {
            {plot -help {Plot title}}
            {path -type list -help {Y trace path}}
            {-multiple= -type boolean -default false -help {Treat path as an ordered list of trace paths}}
            {-track= -help {Destination track}}
        } $args]
        lassign [Destination $session $opts] traces window track
        set lengths [lsort -unique [lmap trace $traces {$trace configure -length}]]
        if {[llength $lengths] > 1} {
            return -code error {A shared X vector requires traces of equal length}
        }
        Call $session EditAxis [lindex $traces 0] $window $track $traces
        return
    }
    proc Add {session args} {
        # Plot a trace and return its waveform name or the magnitude and phase pair.
        #  plot - Plot title.
        #  path - Tcl list of source and trace names, with the RAW plot name between them for RAW files.
        #  -multiple boolean - Interpret path as a nonempty list of paths, preserving input order.
        #  -track name - Destination track, defaults to the first.
        #  -xvector path - Independent X trace, also used for the parameter of complex polar and Smith data.
        #  -representation mode - real (default), imag, mag or ph for a complex X vector.
        #
        # By default uses the associated trace for X and the selected trace for Y. The plot assigns shared X and local Y
        # axes by quantity and representation. Omitting -track selects the first track in display order.  All Cartesian
        # waveforms use automatic display decimation. The original samples remain available.  Use `waveform info` to
        # query its path in xdata. A stale result, incompatible axis or invalid track raises an error. The `followTrace`
        # preference reveals a docked destination and leaves keyboard focus in the console when typing there.
        #
        # ```tcl
        # set source [data open test/tran.raw]
        # set scope [plot add -type graph]
        # waveform add $scope [list $source plot0 v(vdd)] -track [track add $scope]
        # ```
        #
        # Synopsis: plot path ?-multiple boolean? ?-track name? ?-xvector path ?-representation mode??
        # Returns: One local waveform name for real data or a polar or Smith plot. For complex data on Cartesian plots,
        # returns two waveform names in magnitude and phase order. Phase uses phaseUnits.
        # With -multiple true the result is a flat list in input order. Any failure rolls back
        # all waveforms created by this call. An explicit X vector applies to every trace.
        set opts [Parse {waveform add} {Plot a trace and return its waveform name or the magnitude and phase pair} {
            {plot -help {Plot title}}
            {path -type list -help {List of source, optional RAW plot and trace}}
            {-multiple= -type boolean -default false -help {Treat path as an ordered list of trace paths}}
            {-track= -help {Destination track, defaults to the first}}
            {-xvector= -type list -help {Independent X trace path for this insertion}}
            {-representation= -enum {real imag mag ph} -help {Complex X projection, defaults to real}}
        } $args]
        lassign [Destination $session $opts] traces window track
        if {[dict exists $opts xvector]} {
            set x [ResolveTrace $session [dict get $opts xvector]]
            set operation {}
            if {[$x configure -numtype] eq {complex}} {
                set operation [dict getdef $opts representation real]
            } elseif {[dict exists $opts representation]} {
                return -code error {-representation requires a complex X vector}
            }
            foreach trace $traces {
                set status [$trace axisStatus $x $operation]
                if {$status ne {valid}} {
                    return -code error "Incompatible X vector ($status)"
                }
            }
            return [Call $session PlotTraces $traces $window $track $x $operation]
        }
        if {[dict exists $opts representation]} {
            return -code error {-representation requires -xvector}
        }
        foreach trace $traces {
            if {[$trace configure -axis] eq {}} {
                return -code error {This trace has no associated axis}
            }
        }
        return [Call $session PlotTraces $traces $window $track]
    }
    proc Move {session args} {
        # Move waveforms within a Cartesian graph. Only local Y mappings are reassigned.
        #  plot - Destination and source plot title.
        #  -track name - Existing destination track.
        #  -waveforms names - Waveforms to move, defaulting to the current selection.
        #
        # Synopsis: plot -track name ?-waveforms names?
        # Returns: Names actually moved. Waveforms already there keep their manual axes.
        set opts [Parse {waveform move} {Move waveforms and resolve local Y axes automatically} {
            {plot -help {Cartesian plot title}}
            {-track= -required -help {Destination track}}
            {-waveforms= -type list -help {Waveform names, defaults to the selection}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set names [Call $w MoveWaveformsToTrack [Waveforms $w $opts] [dict get $opts track]]
        if {[llength $names]} {
            Call $session Log info plot "Moved [llength $names] waveforms to [dict get $opts track] on\
                                                 [dict get $opts plot]"
        }
        return $names
    }
    proc DragStart {session args} {
        # Begin a move preview using the selection if it contains the grabbed waveform.
        #  plot - Cartesian plot title.
        #  waveform - Visible waveform name.
        #
        # Synopsis: plot waveform
        set opts [Parse {waveform dragstart} {Begin a waveform move preview} {
            {plot -help {Cartesian plot title}}
            {waveform -help {Grabbed waveform}}
        } $args]
        return [Call [dict get [Graph $session $opts] window] BeginMove [dict get $opts waveform]]
    }
    proc DragTo {session args} {
        # Preview the destination without moving any waveforms.
        #  plot - Cartesian plot title.
        #  track - Existing target in this plot.
        #
        # Synopsis: plot track
        set opts [Parse {waveform dragto} {Preview a track destination} {
            {plot -help {Cartesian plot title}}
            {track -help {Destination track}}
        } $args]
        return [Call [dict get [Graph $session $opts] window] PreviewMove [dict get $opts track]]
    }
    proc DragInfo {session args} {
        # Return the pending or active drag state, waveforms and track, or empty when idle.
        #  plot - Plot title.
        #
        # Synopsis: plot
        set opts [Parse {waveform draginfo} {Return the pending or active drag state, waveforms and track, or empty\
                                                     when idle} {
            {plot -help {Plot title}}
        } $args]
        return [Call [dict get [Graph $session $opts] window] MoveInfo]
    }
    proc DragCancel {session args} {
        # Discard a move preview without changing selection.
        #  plot - Plot title.
        #
        # Synopsis: plot
        set opts [Parse {waveform dragcancel} {Discard a move preview without changing selection} {
            {plot -help {Plot title}}
        } $args]
        return [Call [dict get [Graph $session $opts] window] CancelMove]
    }
    proc Drop {session args} {
        # Commit the preview through waveform move, or discard an invalid drop.
        #  plot - Plot title.
        #
        # Synopsis: plot
        set opts [Parse {waveform drop} {Commit the preview through waveform move, or discard an invalid drop} {
            {plot -help {Plot title}}
        } $args]
        return [Call [dict get [Graph $session $opts] window] FinishMove]
    }
    proc Identify {session args} {
        # Return the closest waveform name without changing selection.
        #  plot - Plot title.
        #  x - Graph-local horizontal pixel.
        #  y - Graph-local vertical pixel.
        #  -halo value - Maximum pixel distance.
        #  -interpolate value - Search between samples.
        #
        # Synopsis: plot x y ?-halo pixels? ?-interpolate boolean?
        set opts [Parse {waveform identify} {Return the closest waveform name without changing selection} {
            {plot -help {Plot title}}
            {x -type integer -help {Graph-local horizontal pixel}}
            {y -type integer -help {Graph-local vertical pixel}}
            {-halo= -type integer -help {Maximum pixel distance}}
            {-interpolate= -type boolean -help {Search between samples}}
        } $args]
        set toolbar [dict get [Graph $session $opts] path]
        set hit [$toolbar cursor closest [dict get $opts x] [dict get $opts y]\
                         {*}[Switches [dict remove $opts plot x y]]]
        return [dict getdef $hit name {}]
    }
    proc Waveforms {w opts {default selectedWaveforms}} {
        # Validate all names before changing selection, visibility or waveform membership.
        #  w - Target plot window.
        #  opts - Parsed options with an optional waveforms list.
        #  default - Window method supplying targets only when the list was omitted.
        set names [$w graph element names]
        if {[dict exists $opts waveforms]} {
            set waveforms [dict get $opts waveforms]
        } else {
            set waveforms [$w $default]
        }
        foreach name $waveforms {
            if {$name ni $names} {
                return -code error "Unknown waveform '$name'"
            }
        }
        return [lsort -unique $waveforms]
    }
    proc List {session args} {
        # List waveform names.
        #  plot - Plot title.
        #
        # A waveform name is local to its plot. Its displayed label can change
        # independently.
        #
        # Synopsis: plot
        # Returns: A list of waveform names in graph enumeration order.
        set opts [Parse {waveform list} {List waveform names} {
            {plot -help {Plot title}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        return [$w graph element names]
    }
    proc Reset {session args} {
        # Restore labels, visibility, normal pen styles and coordinate inheritance for a batch of waveforms.
        #  plot - Plot title.
        #  -waveforms names - Local waveform names. Omit to reset the selection.
        #
        # An explicit empty list does nothing. All targets must have a trace and an exclusive automatic
        # pen. Selection, vectors, track and axis assignments are preserved.
        #
        # Synopsis: plot ?-waveforms names?
        # Returns: The unique waveform names reset, in sorted order.
        set opts [Parse {waveform reset} {Restore waveform defaults} {
            {plot -help {Plot title}}
            {-waveforms= -type list -help {Waveform names, defaulting to the selection}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        return [Call $w ResetWaveforms [Waveforms $w $opts]]
    }
    proc Configure {session args} {
        # Read or edit a waveform on a Cartesian, polar or Smith plot.
        #  plot - Plot title.
        #  waveform - Local waveform name.
        #  -label text - Use a fixed legend label.
        #  -paraminterpolation mode - Polar or Smith sweep mapping, linear, log or index.
        #  -cdataformat quantity - Complex Smith traces accept auto, gamma, impedance or admittance.
        #  -z0 ohms - Smith reference impedance in positive finite ohms or auto to follow the chart.
        #  -angleunits units - On polar plots and Smith charts, use auto to inherit, or pin radians or degrees.
        #  -datacoordinates mode - For real polar pairs, auto follows the plot, cartesian or polar pins the mode.
        #  -followlabel boolean - Regenerate the label from the Y trace or freeze the current label.
        #  -hideplot boolean - Hide the waveform while retaining its legend entry.
        #  -color color - Line colour.
        #  -linewidth pixels - Integer line width from 0 to 32767.
        #  -dashes pattern - Up to ten integer lengths from 1 to 255 or an empty list for a solid line.
        #  -symbol name - Symbol shape or `none`.
        #  -pixels size - Integer symbol size from 1 to 32767.
        #  -outline color - Symbol outline colour.
        #  -fill color - Symbol fill colour or an empty string for hollow symbols.
        #
        # Use `auto` for any pen option to restore that field. Supply -label and -followlabel separately.
        # Queries read the normal pen even while selected. Unavailable pen fields are omitted.
        # Use `waveform axis` to change X or Y mappings. Hiding clears selection for this waveform.
        # Use `waveform hide` or `waveform show` for batch visibility changes.
        #
        # Omit settings to read all available options. Give one switch to read its value.
        #
        # Synopsis: plot waveform ?option?
        # Synopsis: plot waveform option value ?option value ...?
        # Returns: A dictionary with dash-prefixed keys, one value, or an empty string after editing.
        lassign [ParseConfiguration $session {waveform configure}\
                {Read or edit a waveform. Use auto to restore individual pen options} {
            {plot -help {Plot title}}
            {waveform -help {Waveform name}}
            {-label= -help {Fixed legend label}}
            {-paraminterpolation= -enum {linear log index} -help {Trajectory parameter interpolation}}
            {-cdataformat= -enum {auto gamma impedance admittance} -help {Inherit or override complex Smith input}}
            {-z0= -help {Smith reference impedance in ohms or auto}}
            {-angleunits= -enum {auto radians degrees} -help {Inherit or override polar angle units}}
            {-datacoordinates= -enum {auto cartesian polar} -help {Inherit or override real polar coordinates}}
            {-followlabel= -type boolean -help {Follow the Y trace label}}
            {-hideplot= -type boolean -help {Hide waveform but keep legend entry}}
            {-color= -help {Line colour}}
            {-linewidth= -help {Line width in pixels}}
            {-dashes= -help {Dash lengths or empty for solid}}
            {-symbol= -enum {auto none circle square triangle diamond plus cross arrow splus scross} -help {Symbol}}
            {-pixels= -help {Symbol size in pixels}}
            {-outline= -help {Symbol outline colour}}
            {-fill= -help {Symbol fill colour or empty for hollow}}
        } $args] query opts
        if {$query} {
            return $opts
        }
        set w [dict get [Graph $session $opts] window]
        Call $w ConfigureWaveform [dict get $opts waveform] [dict remove $opts plot waveform]
    }
    proc Info {session args} {
        # Read waveform properties.
        #  plot - Plot title.
        #  waveform - Waveform name.
        #
        # The xdata and ydata fields are trace paths. An empty path indicates that the vector has no known trace
        # owner. For complex polar or Smith waveforms xdata is the sweep parameter and ydata is the original waveform.
        #
        # Synopsis: plot waveform
        # Cartesian waveforms also report automapx and automapy. A false flag pins that scale
        # across trace coordinate changes without fixing the underlying data vector.
        # Returns: A dictionary with name, selected, hideplot, label, pen, mapx, mapy, xdata and ydata.
        # followaxis is false for a pinned X vector, independent of automatic scale mappings.
        # Cartesian graphs also report track. All three plot types include followlabel, normal pen values
        # and explicit overrides. Real polar pairs report effective datacoordinates and coordinatepolicy.
        # Polar and Smith waveforms report effective angleunits and the separate angleunitpolicy.
        # Smith waveforms report z0 and z0policy. Complex Smith inputs also report cdataformat
        # and cdataformatpolicy. Real pairs always describe gamma.
        set opts [Parse {waveform info} {Read waveform properties} {
            {plot -help {Plot title}}
            {waveform -help {Waveform name}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set names [$w graph element names]
        set name [dict get $opts waveform]
        if {$name ni $names} {
            return -code error "Unknown waveform '$name'"
        }
        set result [dict create name $name selected [expr {$name in [$w selectedWaveforms]}]]
        dict set result followaxis [Call $w FollowsAxis $name]
        foreach dimension {x y} {
            dict set result map$dimension [$w axisName [$w graph element cget $name -map$dimension]]
            if {[$w configure -type] eq {graph}} {
                dict set result automap$dimension [Call $w AutoMapping $name $dimension]
            }
        }
        foreach key {label pen hideplot} {
            dict set result $key [$w graph element cget $name -$key]
        }
        if {[$w configure -type] eq {graph}} {
            dict set result track [$w graph element cget $name -track]
        }
        foreach key {xdata ydata} vector [$w waveformVectors $name] {
            dict set result $key [TracePath [::spicetracesurfer::Trace findByVector $vector]]
        }
        return [dict merge $result [Call $w WaveformProperties $name]]
    }
    proc Hidden {session args} {
        # List hidden waveforms in graph enumeration order.
        #  plot - Cartesian, polar or Smith plot title.
        #
        # Synopsis: plot
        # Returns: Waveform names whose curves are hidden but whose legend entries remain available.
        set opts [Parse {waveform hidden} {List hidden waveforms} {
            {plot -help {Plot title}}
        } $args]
        return [[dict get [Graph $session $opts] window] hiddenWaveforms]
    }
    proc Hide {session args} {
        # Hide waveforms and remove them from the active selection.
        #  plot - Cartesian, polar or Smith plot title.
        #  -waveforms names - List of waveform names. Defaults to the selection.
        #
        # The legend, data bindings, axes and styles remain available. An empty list changes nothing.
        #
        # Synopsis: plot ?-waveforms names?
        # Returns: The waveform names that changed.
        set opts [Parse {waveform hide} {Hide waveforms, keeping their legend entries} {
            {plot -help {Plot title}}
            {-waveforms= -type list -help {Waveform names, defaulting to the selection}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        return [Call $w SetVisibility [Waveforms $w $opts] true]
    }
    proc Show {session args} {
        # Restore hidden waveforms to the normal state without selecting them.
        #  plot - Cartesian, polar or Smith plot title.
        #  -waveforms names - List of waveform names. Defaults to all hidden waveforms.
        #
        # Visible waveforms keep their selection state. An explicit empty list changes nothing.
        #
        # Synopsis: plot ?-waveforms names?
        # Returns: The waveform names that changed.
        set opts [Parse {waveform show} {Restore hidden waveforms} {
            {plot -help {Plot title}}
            {-waveforms= -type list -help {Waveform names, defaulting to all hidden waveforms}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        return [Call $w SetVisibility [Waveforms $w $opts hiddenWaveforms] false]
    }
    proc Selected {session args} {
        # List selected waveforms.
        #  plot - Plot title.
        #
        # Synopsis: plot
        # Returns: Selected waveform names in graph enumeration order.
        set opts [Parse {waveform selected} {List selected waveforms} {
            {plot -help {Plot title}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        return [$w selectedWaveforms]
    }
    proc Clear {session args} {
        # Clear the selection.
        #  plot - Plot title.
        #
        # Clears the active legend entries and keeps the plotted waveforms.
        #
        # Synopsis: plot
        # Returns: An empty string.
        set opts [Parse {waveform clear} {Clear the selection} {
            {plot -help {Plot title}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        $w clearSelection
        return
    }
    proc Select {session args} {
        # Replace, extend or toggle the selection.
        #  plot - Plot title.
        #  waveforms - List of waveform names.
        #  -mode mode - Selection mode. Choose from `replace`, `add`, `toggle`. Defaults to `replace`.
        #
        # All names are checked before the selection changes. Duplicate names are processed once.
        # Selecting a hidden waveform also restores its visibility.
        #
        # Synopsis: plot waveforms ?-mode mode?
        # Returns: The resulting list of selected waveform names.
        set opts [Parse {waveform select} {Replace, extend or toggle the selection} {
            {plot -help {Plot title}}
            {waveforms -type list -help {List of waveform names}}
            {-mode= -enum {replace add toggle} -default replace -help {Selection mode}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set waveforms [Waveforms $w $opts]
        set mode [dict get $opts mode]
        if {$mode eq {replace}} {
            $w clearSelection
        }
        set selected [$w selectedWaveforms]
        foreach name $waveforms {
            if {($mode eq {toggle}) || ($name ni $selected)} {
                Call $w ToggleWaveformSelection $name
            }
        }
        return [$w selectedWaveforms]
    }
    proc Axis {session args} {
        # Pin one or both Cartesian scales, or restore automatic allocation for each waveform.
        #  plot - Plot title.
        #  -x axis - Shared X axis name, ID or auto.
        #  -y axis - Local Y axis name, ID or auto. Targets must share a track.
        #  -waveforms names - Waveforms to change. Omit for the current selection.
        #
        # Supply at least one dimension. Data vectors and omitted mappings remain unchanged.
        # Synopsis: plot ?-x axis? ?-y axis? ?-waveforms names?
        # Returns: Target waveform names, or an empty list when nothing changed.
        set opts [Parse {waveform axis} {Assign X or Y scales to Cartesian waveforms} {
            {plot -help {Plot title}}
            {-x= -help {Shared X axis name, ID or auto}}
            {-y= -help {Local Y axis name, ID or auto}}
            {-waveforms= -type list -help {Waveform names, defaulting to the current selection}}
        } $args]
        if {![dict exists $opts x] && ![dict exists $opts y]} {
            return -code error {Supply -x or -y or both}
        }
        set w [dict get [Graph $session $opts] window]
        if {[$w configure -type] ne {graph}} {
            return -code error {Axis mapping requires a Cartesian graph}
        }
        set waveforms [Waveforms $w $opts]
        if {![llength $waveforms]} {
            return {}
        }
        set mapping {}
        foreach dimension {x y} {
            if {![dict exists $opts $dimension]} {
                continue
            }
            set name [dict get $opts $dimension]
            set track {}
            if {$dimension eq {y}} {
                set track [$w graph element cget [lindex $waveforms 0] -track]
            }
            if {$name ne {auto}} {
                set name [$w resolveAxis $name $track]
            }
            dict set mapping $dimension $name
        }
        set names [Call $w ChangeWaveformsAxis $waveforms $mapping]
        if {[llength $names]} {
            Call $session Log info plot "Changed axes for [llength $names] waveforms on [dict get $opts plot]"
        }
        return $names
    }
    proc Remove {session args} {
        # Remove waveforms, defaulting to the current selection.
        #  plot - Plot title.
        #  -waveforms names - List of waveform names.
        #
        # Omitting `-waveforms` removes the selection. Supplying an empty list removes nothing. Unused automatic pens
        # are released and source data is preserved.
        #
        # Synopsis: plot ?-waveforms names?
        # Returns: An empty string.
        set opts [Parse {waveform remove} {Remove waveforms, defaulting to the current selection} {
            {plot -help {Plot title}}
            {-waveforms= -type list -help {List of waveform names}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set names [Waveforms $w $opts]
        Call $w RemoveWaveforms $names
        if {[llength $names]} {
            Call $session Log info plot "Removed [llength $names] waveforms from [dict get $opts plot]"
        }
        return
    }
}

namespace eval ::spicetracesurfer::gui::commands::axis {
    namespace path [namespace parent]
    Register {
        list          List          query
        info          Info          query
        add           Add           mutation
        editname      EditName      interface
        rename        Rename        mutation
        configure     Configure     configuration
        reset         Reset         mutation
        remove        Remove        mutation
    }
    proc Add {session args} {
        # Create a persistent manual axis on a shared X margin or a local Y margin. X axes span all tracks.
        #  plot - Plot title.
        #  -side side - X uses `bottom` or `top`. Y uses `left` (default) or `right`.
        #  -track track - Y only. Defaults to the first track on a Cartesian graph.
        #  -name name - Unique local name. Defaults to the first free numbered Axis name.
        #  -title text - Independent display title, including an explicit empty string. Omit to follow the name.
        #
        # Use the returned name with `waveform axis`. Automatic allocation skips manual axes.
        #
        # Synopsis: plot ?-name name? ?-side side? ?-track track? ?-title text?
        # Returns: The new local axis name.
        set opts [Parse {axis add} {Add a manual axis} {
            {plot -help {Plot title}}
            {-side= -enum {left right bottom top} -default left -help {Bottom/top for shared X, left/right for Y}}
            {-track= -default {} -help {Destination track}}
            {-name= -help {Unique axis name within this graph or track}}
            {-title= -help {Independent display title}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set id [Call $w CreateManualAxis [dict get $opts side] [dict get $opts track] $opts]
        set name [$w axisName $id]
        Call $session Log info plot "Created axis $name on [dict get $opts plot]"
        return $name
    }
    proc EditName {session args} {
        # Open the axis name editor. Acceptance uses the normal `axis rename` recording path.
        #  plot - Plot title.
        #  axis - Managed axis name or ID.
        #  -track track - Track scope for repeated names.
        #
        # Synopsis: plot axis ?-track track?
        # Returns: An empty string without waiting for the edit.
        set opts [Parse {axis editname} {Open the axis name editor} {
            {plot -help {Plot title}}
            {axis -help {Managed axis name or ID}}
            {-track= -default {} -help {Track scope}}
        } $args]
        set window [dict get [Graph $session $opts] window]
        set id [$window resolveAxis [dict get $opts axis] [dict get $opts track]]
        Call $window EditAxisName $id
        return
    }
    proc Rename {session args} {
        # Rename a managed axis without changing its RBC ID or quantity mapping.
        #  plot - Plot title.
        #  axis - Current name or RBC ID.
        #  name - New name, unique within the graph or track.
        #  -track track - Disambiguate repeated names.
        #
        # Synopsis: plot axis name ?-track track?
        # Returns: The new name.
        set opts [Parse {axis rename} {Rename an axis} {
            {plot -help {Plot title}}
            {axis -help {Current axis name or ID}}
            {name -help {New axis name}}
            {-track= -default {} -help {Track scope}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set id [$w resolveAxis [dict get $opts axis] [dict get $opts track]]
        set result [$w renameAxis $id [dict get $opts name]]
        Call $session Log info plot "Renamed axis [dict get $opts axis] to [dict get $opts name]"
        return $result
    }
    proc Remove {session args} {
        # Remove an unused manual or extra axis.
        #  plot - Plot title.
        #  axis - Local name or RBC ID.
        #  -track track - Disambiguate names shared by several tracks.
        #
        # Default axes and axes referenced by waveforms, markers or grids are protected.
        #
        # Synopsis: plot axis ?-track track?
        # Returns: An empty string.
        set opts [Parse {axis remove} {Remove an unused axis} {
            {plot -help {Plot title}}
            {axis -help {axis name}}
            {-track= -default {} -help {Track scope}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set result [$w removeAxis [$w resolveAxis [dict get $opts axis] [dict get $opts track]]]
        Call $session Log info plot "Removed axis [dict get $opts axis] from [dict get $opts plot]"
        return $result
    }
    proc List {session args} {
        # List axis names or inspect one Axis properties submenu.
        #  plot - Plot title.
        #  -track track - Restrict to the track and shared X axes.
        #  -dimension dimension - Select x or y on a Cartesian graph.
        #
        # The filtered lists include hidden axes in margin order. Without a track, y spans all
        # tracks in display order. Omit the dimension to list all axes in scope.
        #
        # Synopsis: plot ?-track track? ?-dimension x|y?
        # Returns: Names in scope. Repeated names across tracks use their unique IDs.
        set opts [Parse {axis list} {List axis names} {
            {plot -help {Plot title}}
            {-track= -default {} -help {Track scope}}
            {-dimension= -enum {x y} -help {List X or Y axes from Axis properties}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        return [dict values [$w axisReferences [dict get $opts track] [dict getdef $opts dimension {}]]]
    }
    proc Reset {session args} {
        # Restore the appearance and automatic linear range of one axis.
        #  plot - Plot title.
        #  axis - Local axis name or RBC ID.
        #  -track name - Scope of a track axis.
        #
        # Preserve the name, placement, quantity and waveform mappings. Managed titles follow
        # their names again. Manual axes remain manual.
        #
        # Synopsis: plot axis ?-track name?
        # Returns: An empty string.
        set opts [Parse {axis reset} {Restore one axis to its defaults} {
            {plot -help {Plot title}}
            {axis -help {Axis name or ID}}
            {-track= -default {} -help {Track scope}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        Call $w ResetAxis [$w resolveAxis [dict get $opts axis] [dict get $opts track]]
    }
    proc Configure {session args} {
        # Read or edit the appearance and scale of one managed X or Y axis.
        #  plot - Cartesian graph title.
        #  axis - Public name or RBC ID.
        #  -track track - Scope for a repeated Y name.
        #  -title text - Independent display title. An empty string clears the title.
        #  -followname boolean - Follow the axis name or freeze the current title.
        #  -min value - Lower bound. Empty restores automatic scaling.
        #  -max value - Upper bound. Empty restores automatic scaling.
        #  -logscale boolean - Enable logarithmic scaling. Fixed bounds must be positive.
        #  -descending boolean - Reverse the axis direction.
        #  -hide boolean - Hide the axis without removing its waveforms.
        #  -loose mode - Round limits to ticks, using false, true or always.
        #  -showticks boolean - Display ticks and labels.
        #  -stepsize number - Major tick spacing. Zero selects automatic spacing.
        #  -subdivisions count - Number of subdivisions between major ticks.
        #  -rotate degrees - Rotation of tick labels in degrees.
        #  -ticklength pixels - Signed tick length in pixels.
        #  -linewidth pixels - Width of the axis line.
        #  -titlealternate boolean - Use the alternate title placement.
        #
        # Use `axis rename` to change the public name. Supply either a title or a follow mode.
        # Range changes share one navigation history entry. The track selects the axis for reads and
        # edits. Automatic bounds return empty values. Use `axis info` for the displayed limits.
        #
        # Omit settings to read all available options. Give one switch to read its value.
        #
        # Synopsis: plot axis ?-track track? ?option?
        # Synopsis: plot axis ?-track track? option value ?option value ...?
        # Returns: A dictionary with dash-prefixed keys, one value, or an empty string after editing.
        lassign [ParseConfiguration $session {axis configure}\
                {Read or edit one graph or track axis} {
            {plot -help {Plot title}}
            {axis -help {Axis name or ID}}
            {-track= -help {Track scope}}
            {-title= -help {Independent title, empty to clear}}
            {-followname= -type boolean -help {Follow the axis name}}
            {-min= -help {Minimum or empty for automatic}}
            {-max= -help {Maximum or empty for automatic}}
            {-logscale= -type boolean -help {Logarithmic scale}}
            {-descending= -type boolean -help {Reverse direction}}
            {-hide= -type boolean -help {Hide axis}}
            {-loose= -help {Round bounds to ticks: false, true or always}}
            {-showticks= -type boolean -help {Display ticks}}
            {-stepsize= -type double -help {Major step, zero for automatic}}
            {-subdivisions= -type integer -help {Major interval subdivisions}}
            {-rotate= -type double -help {Tick label rotation in degrees}}
            {-ticklength= -type integer -help {Signed tick length in pixels}}
            {-linewidth= -type integer -help {Line width in pixels}}
            {-titlealternate= -type boolean -help {Alternate title position}}
        } $args] query opts
        if {$query} {
            return $opts
        }
        set w [dict get [Graph $session $opts] window]
        set id [$w resolveAxis [dict get $opts axis] [dict getdef $opts track {}]]
        set result [Call $w ConfigureAxis $id [dict remove $opts plot axis track]]
        if {[dict exists $opts logscale]} {
            set mode [expr {[dict get $opts logscale] ? {log} : {linear}}]
            Call $session Log info plot "Set [dict get $opts axis] on [dict get $opts plot] to $mode scale"
        }
        return $result
    }
    proc Info {session args} {
        # Read axis properties.
        #  plot - Plot title.
        #  axis - Local name or RBC ID.
        #  -track track - Disambiguate names shared by several tracks.
        #
        # The limits field reports the displayed range. Empty configured min or max values indicate automatic
        # limits.
        #
        # Synopsis: plot axis ?-track track?
        # Returns: A dictionary with name, id, limits, title, min, max, logscale, hide and key.
        # Also includes kind (default, extra, manual or unmanaged), side and track. The key is the automatic
        # quantity mapping or an empty list for unassigned, manual and unmanaged axes. Includes the settings
        # accepted by `axis configure`. Only managed axes have a followname setting.
        set opts [Parse {axis info} {Read axis properties} {
            {plot -help {Plot title}}
            {axis -help {axis name}}
            {-track= -default {} -help {Track scope}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set axis [$w resolveAxis [dict get $opts axis] [dict get $opts track]]
        set result [dict create name [$w axisName $axis] id $axis limits [$w graph axis limits $axis]\
                            key [$w axisKey $axis] {*}[$w axisOwnership $axis]]
        if {[dict get $result kind] ne {unmanaged}} {
            dict set result followname [Call $w AxisFollowsName $axis]
        }
        foreach key {title min max logscale descending hide loose showticks stepsize subdivisions rotate\
                             ticklength linewidth titlealternate} {
            dict set result $key [$w graph axis cget $axis -$key]
        }
        return $result
    }
}

namespace eval ::spicetracesurfer::gui::commands::view {
    namespace path [namespace parent]
    Register {
        get           Get           query
        autoscale     Autoscale     mutation
        set           Set           mutation
        zoom          Zoom          mutation
        pan           Pan           mutation
        scale         Scale         mutation
        previous      Previous      mutation
        reset         Reset         mutation
        cancel        Cancel        interface
        crosshairs    Crosshairs    configuration
        coordinates   Coordinates   query
        closest       Closest       query
    }
    proc Coordinates {session args} {
        # Read axis coordinates and track at a point.
        #  plot - Plot title.
        #  x - Graph-local horizontal pixel.
        #  y - Graph-local vertical pixel.
        set opts [Parse {view coordinates} {Read axis coordinates and track at a point} {
            {plot -help {Plot title}}
            {x -type integer -help {Graph-local horizontal pixel}}
            {y -type integer -help {Graph-local vertical pixel}}
        } $args]
        set toolbar [dict get [Graph $session $opts] path]
        return [$toolbar cursor coordinates [dict get $opts x] [dict get $opts y]]
    }
    proc Closest {session args} {
        # Return the nearest hit dictionary or empty on a miss.
        # Polar hits report angle in the matched waveform's angleUnits (radians or degrees).
        #  plot - Plot title.
        #  x - Graph-local horizontal pixel.
        #  y - Graph-local vertical pixel.
        #  -halo value - Maximum pixel distance.
        #  -interpolate value - Search between samples.
        #
        # Synopsis: plot x y ?-halo pixels? ?-interpolate boolean?
        set opts [Parse {view closest} {Return the nearest hit dictionary or empty on a miss} {
            {plot -help {Plot title}}
            {x -type integer -help {Graph-local horizontal pixel}}
            {y -type integer -help {Graph-local vertical pixel}}
            {-halo= -type integer -help {Maximum pixel distance}}
            {-interpolate= -type boolean -help {Search between samples}}
        } $args]
        set toolbar [dict get [Graph $session $opts] path]
        set hit [$toolbar cursor closest [dict get $opts x] [dict get $opts y]\
                         {*}[Switches [dict remove $opts plot x y]]]
        return $hit
    }
    proc Navigate {session operation opts} {
        # Translate public axis references at the navigation boundary and keep RBC history ID-based.
        #  session - Owning session.
        #  operation - Navigation operation returning a state dictionary.
        #  opts - Parsed public arguments.
        set w [dict get [Graph $session $opts] window]
        set toolbar [$w subwidget graphtoolbar]
        set track [dict getdef $opts track {}]
        if {[dict exists $opts axes]} {
            dict set opts axes [lmap name [dict get $opts axes] {$w resolveAxis $name $track}]
        }
        if {$operation eq {autoscale}} {
            if {[$w configure -type] ne {graph}} {
                set axes [dict getdef $opts axes {}]
                if {[dict exists $opts dimension] || ([llength $axes] &&
                        [lsort -unique $axes] ne [lsort [dict keys [$toolbar view get]]])} {
                    return -code error {Polar and Smith charts support only autoscaling all axes}
                }
            } elseif {[dict exists $opts dimension]} {
                if {[dict exists $opts axes]} {
                    return -code error {Choose either -dimension or -axes}
                }
                set ids [dict keys [$w axisReferences $track [dict get $opts dimension]]]
                if {![llength $ids]} {
                    # An empty -axes list means all axes to the graphtoolbar.
                    return {}
                }
                dict unset opts dimension
                dict set opts axes $ids
            }
        }
        foreach key {ranges centers} {
            if {[dict exists $opts $key]} {
                set values [dict create]
                dict for {name value} [dict get $opts $key] {
                    set id [$w resolveAxis $name $track]
                    if {[dict exists $values $id]} {
                        return -code error "Multiple references to the same axis '$name'"
                    }
                    dict set values $id $value
                }
                dict set opts $key $values
            }
        }
        switch -- $operation {
            scale {
                set args [list [$w resolveAxis [dict get $opts axis] $track] [dict get $opts mode]]
            }
            set {
                set args [list [dict get $opts ranges]]
            }
            default {
                set args [list]
                foreach key {factor dx dy} {
                    if {[dict exists $opts $key]} {
                        lappend args [dict get $opts $key]
                    }
                }
                lappend args {*}[Switches [dict remove $opts plot factor dx dy]]
            }
        }
        return [$w namedView [$toolbar view $operation {*}$args]]
    }
    proc Get {session args} {
        # Read axis ranges.
        #  plot - Plot title.
        #  -axes axes - List of axis names. Omit to use all eligible axes in the selected scope.
        #  -track name - Track name. Includes the shared X axes and the selected track's Y axes.
        #
        # The result can be passed to `view set`. Use `axis info` for the current numerical limits of an
        # automatically scaled axis.
        #
        # Synopsis: plot ?-axes axes? ?-track name?
        # Returns: A dictionary keyed by axis name with -min, -max and -logscale settings for the affected axes.
        set opts [Parse {view get} {Read axis ranges} {
            {plot -help {Plot title}}
            {-axes= -type list -help {Axis names}}
            {-track= -help {Restrict to one track}}
        } $args]
        return [Navigate $session get $opts]
    }
    proc Autoscale {session args} {
        # Fit the displayed ranges to the data.
        #  plot - Plot title.
        #  -axes axes - List of axis names. Omit to use all eligible axes in the selected scope.
        #  -dimension dimension - Fit all Cartesian x or y axes in scope. Mutually exclusive with -axes.
        #  -track name - Track name. Includes the shared X axes and the selected track's Y axes.
        #
        # Restores automatic limits for the selected axes without changing their scale.
        # The Cartesian axis menu uses `view autoscale $plot -axes [list $name]` for one axis,
        # adding `-track $track` for a local Y axis.
        #
        # Polar and Smith charts support only a full fit. Omit both axis selectors for all axes.
        # Synopsis: plot ?-axes axes|-dimension x|y? ?-track name?
        # Returns: A dictionary keyed by axis name with -min, -max and -logscale settings for the affected axes.
        set opts [Parse {view autoscale} {Fit data} {
            {plot -help {Plot title}}
            {-dimension= -enum {x y} -help {Fit one Cartesian dimension across the selected tracks}}
            {-axes= -type list -help {Axis names}}
            {-track= -help {Restrict to one track}}
        } $args]
        return [Navigate $session autoscale $opts]
    }
    proc Set {session args} {
        # Restore axis ranges.
        #  plot - Plot title.
        #  ranges - Dictionary returned by view get.
        #  -track track - Resolve axis names in this track.
        #
        # Restores the supplied settings through the navigation history.
        #
        # ```tcl
        # set saved [view get $plot]
        # view zoom $plot 0.5
        # view set $plot $saved
        # ```
        #
        # Synopsis: plot ranges ?-track track?
        # Returns: A dictionary keyed by axis name with -min, -max and -logscale settings for the affected axes.
        set opts [Parse {view set} {Restore axis ranges} {
            {plot -help {Plot title}}
            {ranges -type dict -help {Dictionary returned by view get}}
            {-track= -help {Track scope for axis names}}
        } $args]
        return [Navigate $session set $opts]
    }
    proc Zoom {session args} {
        # Zoom selected axes.
        #  plot - Plot title.
        #  factor - Below one zooms in.
        #  -axes axes - List of axis names. Omit to use all eligible axes in the selected scope.
        #  -track name - Track name. Includes the shared X axes and the selected track's Y axes.
        #  -centers dict - Dictionary mapping selected axis names to zoom centers.
        #
        # A factor below one zooms in. A factor above one zooms out. The change shares navigation history with mouse
        # gestures.
        #
        # Synopsis: plot factor ?-axes axes? ?-track name? ?-centers dict?
        # Returns: A dictionary keyed by axis name with -min, -max and -logscale settings for the affected axes.
        set opts [Parse {view zoom} {Zoom selected axes} {
            {plot -help {Plot title}}
            {factor -type double -help {Below one zooms in}}
            {-axes= -type list -help {Axis names}}
            {-track= -help {Restrict to one track}}
            {-centers= -type dict -help {Center per axis}}
        } $args]
        return [Navigate $session zoom $opts]
    }
    proc Pan {session args} {
        # Pan selected axes.
        #  plot - Plot title.
        #  dx - Horizontal shift.
        #  dy - Vertical shift.
        #  -axes axes - List of axis names. Omit to use all eligible axes in the selected scope.
        #  -track name - Track name. Includes the shared X axes and the selected track's Y axes.
        #  -units units - Distance units. Choose from `fraction`, `pixels`.
        #
        # Positive distances move the viewport toward increasing axis values.
        #
        # Synopsis: plot dx dy ?-axes axes? ?-track name? ?-units units?
        # Returns: A dictionary keyed by axis name with -min, -max and -logscale settings for the affected axes.
        set opts [Parse {view pan} {Pan selected axes} {
            {plot -help {Plot title}}
            {dx -type double -help {Horizontal shift}}
            {dy -type double -help {Vertical shift}}
            {-axes= -type list -help {Axis names}}
            {-track= -help {Restrict to one track}}
            {-units= -enum {fraction pixels} -help {Distance units}}
        } $args]
        return [Navigate $session pan $opts]
    }
    proc Scale {session args} {
        # Change axis scale.
        #  plot - Plot title.
        #  axis - Axis name.
        #  mode - Scale mode. Choose from `linear`, `log`, `toggle`.
        #  -track track - Resolve axis names in this track.
        #
        # Changes one axis and records its previous scale in navigation history.
        #
        # Synopsis: plot axis mode ?-track track?
        # Returns: A dictionary keyed by axis name with -min, -max and -logscale settings for the affected axes.
        set opts [Parse {view scale} {Change axis scale} {
            {plot -help {Plot title}}
            {axis -help {Axis name}}
            {mode -enum {linear log toggle} -help {Scale mode}}
            {-track= -help {Track scope for axis names}}
        } $args]
        set result [Navigate $session scale $opts]
        Call $session Log info plot "Changed scale of [dict get $opts axis] on [dict get $opts plot]" $result
        return $result
    }
    proc Previous {session args} {
        # Undo the previous view change.
        #  plot - Plot title.
        #
        # Restores the most recent saved ranges and scales. An empty history leaves the view unchanged.
        #
        # Synopsis: plot
        # Returns: An empty string.
        set opts [Parse {view previous} {Undo the previous view change} {
            {plot -help {Plot title}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        return [$graphtoolbar view previous]
    }
    proc Reset {session args} {
        # Restore the initial view.
        #  plot - Plot title.
        #
        # Restores the oldest saved view and clears navigation history. An empty history leaves the view unchanged.
        #
        # Synopsis: plot
        # Returns: An empty string.
        set opts [Parse {view reset} {Restore the initial view} {
            {plot -help {Plot title}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        return [$graphtoolbar view reset]
    }
    proc Cancel {session args} {
        # Cancel the current gesture.
        #  plot - Plot title.
        #
        # Leaves completed navigation steps in history.
        #
        # Synopsis: plot
        # Returns: True if a pan or rectangle zoom was cancelled, otherwise false.
        set opts [Parse {view cancel} {Cancel the current gesture} {
            {plot -help {Plot title}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        return [$graphtoolbar view cancel]
    }
    proc Crosshairs {session args} {
        # Position transient crosshairs, inspect or clear them, or change their settings.
        #  x - Graph-local horizontal pixel.
        #  y - Graph-local vertical pixel.
        #  plot - Plot title.
        #  -mode mode - Crosshair mode. Choose current, closest, none or disabled.
        #  -format format - Closest-point coordinate format supported by the plot representation.
        #  -interpolate boolean - Search between samples.
        #  -halo pixels - Nonnegative integer search radius.
        #  -single boolean - Show one result across all waveforms or one per waveform.
        #  -hide boolean - Hide ordinary crosshair lines in closest mode.
        #
        # A partial edit preserves the other values and plot inheritance.
        # Closest-point options can be set while another mode is active.
        #
        # Omit settings to read all available options. Give one switch to read its value.
        #
        # Synopsis: plot x y
        # Synopsis: plot info|clear
        # Synopsis: plot ?option?
        # Synopsis: plot option value ?option value ...?
        # Returns: Live data for info, one value for a switch or the settings dictionary.
        set action [CrosshairAction $args]
        if {$action ne {}} {
            set toolbar [dict get [Graph $session [dict create plot [lindex $args 0]]] path]
            if {$action eq {set}} {
                if {![string is integer -strict [lindex $args 2]]} {
                    error {Expected an integer Y pixel}
                }
                return [$toolbar cursor set {*}[lrange $args 1 end]]
            }
            return [$toolbar cursor $action]
        }
        lassign [ParseConfiguration $session {view crosshairs}\
                {Set crosshairs with plot x y, use plot info or plot clear, or configure settings} {
            {plot -help {Plot title}}
            {-mode= -enum {current closest none disabled} -help {Crosshair mode}}
            {-format= -help {Closest coordinate format for this plot}}
            {-interpolate= -type boolean -help {Search between samples}}
            {-halo= -type integer -help {Search radius in pixels}}
            {-single= -type boolean -help {Show only the nearest waveform}}
            {-hide= -type boolean -help {Hide crosshair lines in closest mode}}
        } $args] query opts
        if {$query} {
            return $opts
        }
        set graphtoolbar [dict get [Graph $session $opts] path]
        dict unset opts plot
        return [$graphtoolbar crosshairs set $opts]
    }
}

namespace eval ::spicetracesurfer::gui::commands::record {
    namespace path [namespace parent]
    Register {
        start         Start         control
        mode          Mode          query
        stop          Stop          control
        clear         Clear         control
        status        Status        query
        commands      Commands      query
        editor        Editor        control
        saveas        SaveAs        interface
        save          Save          control
    }
    proc Start {session args} {
        # Start or resume recording, appending commands to the session buffer.
        #
        #  -mode mode - Record mutations (default) or include interface actions with interface.
        #  -clear - Discard previous commands and begin a fresh recording.
        #
        # Resuming samples the current state silently. Changes made while stopped are omitted.
        #
        # Synopsis: ?-mode mutation|interface? ?-clear?
        # Returns: An empty string.
        set opts [Parse {record start} {Start or resume recording actions} {
            {-mode= -enum {mutation interface} -default mutation -help {Record mutations or include interface actions}}
            {-clear -help {Discard previously recorded commands}}
        } $args]
        Call $session RecordingControl start [dict get $opts mode] [dict exists $opts clear]
    }
    proc Mode {session args} {
        # Return the mode of the current or most recent recording.
        Parse {record mode} {Return mutation or interface} {} $args
        return [Call $session RecordingControl mode]
    }
    proc Stop {session args} {
        # Finish recording and retain the buffer for inspection or saving.
        #
        # Returns: A list of Tcl command lists in execution order.
        Parse {record stop} {Stop recording and return the recorded commands} {} $args
        return [Call $session RecordingControl stop]
    }
    proc Status {session args} {
        # Check whether the current session is recording.
        #
        # Returns: One while recording, otherwise zero.
        Parse {record status} {Return whether recording is active} {} $args
        return [Call $session RecordingControl status]
    }
    proc Clear {session args} {
        # Discard recorded commands without changing the recording state.
        #
        # Returns: An empty string.
        Parse {record clear} {Clear the buffer without stopping recording} {} $args
        Call $session RecordingControl clear
    }
    proc Commands {session args} {
        # Inspect the recording without stopping it.
        #
        # Returns: A list of Tcl command lists using the short names available in the application console.
        Parse {record commands} {List recorded commands} {} $args
        return [Call $session RecordingControl commands]
    }
    proc Editor {session args} {
        # Open or select the read-only recording tab. It follows the buffer across Stop, Start and Clear.
        # Use `editor saveas` to detach the tab as an editable file or `record save` to export without detaching.
        #  -close - Close only the live tab without stopping recording or clearing the buffer.
        #
        # Synopsis: ?-close?
        # Returns: An empty string.
        set opts [Parse {record editor} {Show the recorded script in the editor} {
            {-close -help {Close the live recording tab}}
        } $args]
        Call $session RecordingEditor [dict exists $opts close]
    }
    proc SaveAs {session args} {
        # Choose a replay script destination and submit it to `record save`.
        #
        # The native chooser confirms replacement. Saving preserves the recording mode and buffer.
        #
        # Returns: The chosen path, or an empty string on cancellation.
        Parse {record saveas} {Choose where to save the recording} {} $args
        return [Call $session SaveRecording]
    }
    proc Save {session args} {
        # Write a replay script using fully qualified application commands.
        #  file - Destination Tcl script.
        #  -force boolean - Allow replacement of an existing file. Defaults to false.
        #
        # Replay with `source -encoding utf-8 session.tcl`. Data files are referenced by absolute path.
        # Saving leaves the recording state unchanged.
        #
        # Synopsis: file ?-force boolean?
        # Returns: The supplied file path.
        set opts [Parse {record save} {Save a UTF-8 Tcl replay script} {
            {file -help {Destination file}}
            {-force= -type boolean -default false -help {Overwrite an existing script}}
        } $args]
        return [Call $session RecordingControl save [dict get $opts file] [dict get $opts force]]
    }
}

namespace eval ::spicetracesurfer::gui::commands::dropdown {
    namespace path [namespace parent]
    Register {
        post      Post      interface
        info      Info      query
        step      Step      interface
        accept    Accept    interface
        close     Close     interface
    }
    proc Current {session} {
        # Resolve the active FilterCombobox belonging to this session.
        #  session - Owning session.
        set top [Widget $session topWinPath]
        set input [::spicetracesurfer::gui::FilterCombobox postedIn $top]
        for {set w $input} {$w ne {}} {set w [winfo parent $w]} {
            if {$w eq $top} {
                return $input
            }
        }
        return
    }
    proc Require {session} {
        # Require an open dropdown before navigation or acceptance.
        set input [Current $session]
        if {$input eq {}} {
            return -code error {No dropdown is open}
        }
        return $input
    }
    proc Post {session args} {
        # Open a visible choice editor. Select the preference page or start property editing first.
        #  target - preference, property, dialog or representation.
        #  -option name - Preference switch, required only for preference.
        #
        # Synopsis: preference -option switch
        # Synopsis: property|dialog|representation
        set opts [Parse {dropdown post} {Open a visible choice editor} {
            {target -enum {preference property dialog representation} -help {Editor to open}}
            {-option= -help {Preference switch, for example -theme}}
        } $args]
        set target [dict get $opts target]
        if {($target eq {preference}) && ![dict exists $opts option]} {
            return -code error {A preference dropdown requires -option}
        }
        if {($target ne {preference}) && [dict exists $opts option]} {
            return -code error {-option applies only to a preference dropdown}
        }
        switch -- $target {
            preference {
                set owner [::spicetracesurfer::gui::commands::prefs::Window $session]
                set input [Call $owner FilterChoices [dict create option [dict get $opts option] widget true]]
            }
            property {
                set input [Call [Widget $session properties] FilterChoices {widget true}]
            }
            default {
                set form [::spicetracesurfer::gui::commands::dialog::Active $session]
                set input [Call $form Dropdown $target]
            }
        }
        set current [Current $session]
        if {$current eq $input} {
            return
        }
        set grab [grab current $input]
        if {($grab ne {}) && ($grab ne [winfo toplevel $input])} {
            return -code error {Close the current popup first}
        }
        update idletasks
        if {![winfo exists $input] || ![winfo viewable $input] || [$input instate disabled]} {
            return -code error {The requested dropdown is hidden or disabled}
        }
        $input post
        return
    }
    proc Info {session args} {
        # Return the open dropdown's filter and candidate (original zero-based index and label).
        # Checklist candidates also report checked.
        # Returns: Empty when closed. A missing candidate is an empty dictionary.
        Parse {dropdown info} {Inspect the open choice list} {} $args
        set input [Current $session]
        if {$input eq {}} {
            return
        }
        return [dict create filter [$input filter] candidate [$input candidate]]
    }
    proc Step {session args} {
        # Highlight a visible neighbour without committing the draft.
        #  direction - next or previous.
        set opts [Parse {dropdown step} {Move the highlighted candidate} {
            {direction -enum {next previous} -help {Navigation direction}}
        } $args]
        set input [Require $session]
        Call $input Step [expr {[dict get $opts direction] eq {next} ? 1 : -1}]
        return [$input candidate]
    }
    proc Accept {session args} {
        # Select the candidate. A checklist toggles its draft and stays open for further selections.
        Parse {dropdown accept} {Accept the highlighted candidate} {} $args
        set input [Require $session]
        if {[$input candidate] eq {}} {
            return -code error {No matching candidate}
        }
        $input accept
        return
    }
    proc Close {session args} {
        # Dismiss the list and keep the original draft.
        Parse {dropdown close} {Dismiss the open choice list} {} $args
        set input [Current $session]
        if {$input ne {}} {
            $input unpost
        }
        return
    }
}

namespace eval ::spicetracesurfer::gui::commands::menu {
    namespace path [namespace parent]
    Register {
        post       Post       interface
        posted     Posted     query
        entries    Entries    query
        invoke     Invoke     interface
        close      Close      interface
    }
    proc Root {session} {
        # Restrict menu operations to models owned by the session.
        set top [Widget $session topWinPath]
        set root [::ttkmenu::posted]
        for {set w $root} {($w ne {}) && [winfo exists $w]} {set w [winfo parent $w]} {
            if {$w eq $top} {
                return $root
            }
        }
        return
    }
    proc Post {session args} {
        # Open an application menu without waiting for dismissal.
        #  target - main, console, editor, prefs, filter, data, plot, measurements or addpane.
        #  -section name - File, View or Record for main. File, Edit or Evaluate for editor.
        #  -path list - Public data path for data.
        #  -plot title - Plot name for plot, measurements or addpane.
        #  -column id - Measurement cursor or pair ID, or empty for the whole table.
        #  -x pixel - Graph-local click X for plot.
        #  -y pixel - Graph-local click Y for plot.
        #
        # Use `menu entries Properties` to inspect the targets returned by `plot pick` for this location.
        # On a Cartesian axis, `menu entries Axes` lists actions for that axis alone. Elsewhere
        # on a Cartesian plot, the same path lists the X axes and Y axes submenus.
        #
        # Synopsis: main -section File|View|Record
        # Synopsis: editor -section File|Edit|Evaluate
        # Synopsis: prefs
        # Synopsis: console ?-section File|Console|Edit|Interp|Prefs|History?
        # Synopsis: filter
        # Synopsis: data -path path
        # Synopsis: plot -plot title -x x -y y
        # Synopsis: measurements -plot title -column id
        # Synopsis: addpane -plot title
        set opts [Parse {menu post} {Open a live menu at a logical target} {
            {target -enum {main console editor prefs filter data plot measurements addpane} -help {Menu source}}
            {-column= -help {Measurement column ID or empty}}
            {-section= -enum {File View Record Edit Evaluate Console Interp Prefs History}\
                     -help {Main, editor or console heading}}
            {-path= -type list -help {Data tree path}}
            {-plot= -help {Plot title}}
            {-x= -type integer -help {Graph-local horizontal pixel}}
            {-y= -type integer -help {Graph-local vertical pixel}}
        } $args]
        set target [dict get $opts target]
        set required [dict get {main section editor section console {} prefs {} filter {} data path addpane plot\
                                        measurements {column plot} plot {plot x y}} $target]
        if {$target eq {console} && [dict exists $opts section]} {
            set required section
            if {[dict get $opts section] ni {File Console Edit Interp Prefs History}} {
                return -code error {Unknown console heading}
            }
        }
        if {[lsort [dict keys [dict remove $opts target]]] ne $required} {
            if {![llength $required]} {
                return -code error "The $target menu takes no options"
            }
            return -code error "Expected $target options -[join $required { -}]"
        }
        if {[Root $session] ne {}} {
            ::ttkmenu::unpost
        }
        if {$target eq {prefs}} {
            Call [::spicetracesurfer::gui::commands::prefs::Window $session] PostFileMenu
            return
        }
        Call $session CheckFocusRequest
        switch -- $target {
            filter {
                Call [Widget $session dataPanel] PostFilterMenu
            }
            measurements {
                Call [Widget $session cursorTable] PostColumn [dict get $opts plot] [dict get $opts column]
            }
            addpane {
                set record [Graph $session $opts]
                if {([dict get $record state] ne {docked}) || ![winfo viewable [dict get $record window]]} {
                    return -code error {The Add pane menu requires a visible docked plot}
                }
                Call [PlotLayout $session] PostAddMenu [dict get $record id]
            }
            plot {
                set toolbar [dict get [Graph $session $opts] path]
                $toolbar postcontext [dict get $opts x] [dict get $opts y]
            }
            data {
                set panel [Widget $session dataPanel]
                set tree [$panel subwidget treeview]
                set item [::spicetracesurfer::gui::commands::data::Item $session [dict get $opts path]]
                if {[$tree tag has typeGroup $item]} {
                    return -code error {Trace type groups have no context menu}
                }
                set tags [Call $panel GetItemTags $item]
                set box [$tree bbox $item]
                if {![winfo viewable $tree] || ![llength $box]} {
                    return -code error {Reveal the data row with data see first}
                }
                lassign $box x y width height
                Call $session DataContextMenu [dict create item $item tags $tags\
                                                       X [expr {[winfo rootx $tree]+$x+10}]\
                                                       Y [expr {[winfo rooty $tree]+$y+$height}]]
            }
            main -
            editor -
            console {
                if {$target ne {console}} {
                    if {$target eq {editor}} {
                        set anchor [[Widget $session editor] subwidget menubar]
                    } else {
                        set anchor [Widget $session menubarPath]
                    }
                    set model [$anchor cget -menu]
                    set root [$model entrycget [dict get $opts section] -menu]
                } else {
                    set anchor $::tkcon::PRIV(console)
                    set root $::tkcon::PRIV(popup)
                    if {[dict exists $opts section]} {
                        set anchor $::tkcon::PRIV(menustrip)
                        set root [$::tkcon::PRIV(menubar) entrycget [dict get $opts section] -menu]
                    }
                }
                if {![winfo viewable $anchor]} {
                    return -code error "The $target menu is not visible"
                }
                ::spicetracesurfer::gui::PresentMenu $root [winfo rootx $anchor] [winfo rooty $anchor]
            }
        }
        return
    }
    proc Posted {session args} {
        # Report whether a session menu is open.
        Parse {menu posted} {Check for an open menu} {} $args
        return [expr {[Root $session] ne {}}]
    }
    proc Index {model key} {
        # Resolve an exact label or a numeric selector such as #2 without Tk glob matching.
        #  model - Current Tk menu.
        #  key - Label or selector.
        set last [$model index end]
        if {$last eq {none}} {
            return -code error {Empty menu}
        }
        if {[regexp {^#(0|[1-9][0-9]*)$} $key -> index] && $index <= $last} {
            return $index
        }
        set found {}
        for {set i 0} {$i <= $last} {incr i} {
            if {[$model type $i] ni {separator tearoff} && [$model entrycget $i -label] eq $key} {
                if {$found ne {}} {
                    return -code error "Ambiguous menu label '$key', use #index"
                }
                set found $i
            }
        }
        if {$found eq {}} {
            return -code error "Unknown menu entry '$key'"
        }
        return $found
    }
    proc ActionPath {model indices} {
        # Read just the activated branch. Reuse the command selector rules for ambiguous labels.
        set path {}
        foreach i $indices {
            set key [$model entrycget $i -label]
            if {[regexp {^#[0-9]+$} $key] || [catch {Index $model $key} resolved] || $resolved != $i} {
                set key #$i
            }
            lappend path $key
            if {[$model type $i] eq {cascade}} {set model [$model entrycget $i -menu]}
        }
        return $path
    }
    proc Resolve {session path} {
        # Follow an exact cascade path and run lazy menu builders in posting order.
        #  path - List of labels or numeric selectors.
        set model [Root $session]
        if {$model eq {}} {
            return -code error {No menu is posted}
        }
        foreach key $path {
            set index [Index $model $key]
            if {([$model type $index] ne {cascade}) || ([$model entrycget $index -state] eq {disabled})} {
                return -code error "Expected an enabled submenu at '$key'"
            }
            set model [$model entrycget $index -menu]
            set script [$model cget -postcommand]
            if {$script ne {}} {
                uplevel #0 $script
            }
        }
        return $model
    }
    proc Entries {session args} {
        # List menu rows with literal labels, styled fragments, accelerator hints, state and selection.
        #  path - Optional list of cascade labels or #index selectors.
        #
        # Synopsis: ?path?
        set opts [Parse {menu entries} {Inspect a menu or submenu} {
            {path -optional -type list -help {Cascade path from the open menu}}
        } $args]
        set model [Resolve $session [dict getdef $opts path {}]]
        set result [list]
        set last [$model index end]
        for {set i 0} {($last ne {none}) && ($i <= $last)} {incr i} {
            set type [$model type $i]
            set row [dict create index $i type $type label {} state disabled selected 0 fragments {} accelerator {}]
            if {$type ni {separator tearoff}} {
                set label [$model entrycget $i -label]
                dict set row label $label
                dict set row fragments [::spicetracesurfer::gui::MenuLabelStyle $model $i $label]
                dict set row accelerator [$model entrycget $i -accelerator]
                dict set row state [$model entrycget $i -state]
                if {$type in {radiobutton checkbutton}} {
                    set var [$model entrycget $i -variable]
                    set option [expr {$type eq {radiobutton} ? {-value} : {-onvalue}}]
                    set value [$model entrycget $i $option]
                    dict set row selected [expr {[uplevel #0 [list info exists $var]] &&\
                                                         ([uplevel #0 [list set $var]] eq $value)}]
                }
            }
            lappend result $row
        }
        return $result
    }
    proc Invoke {session args} {
        # Dismiss the popup before invoking the enabled action, preserving ordinary recording.
        #  path - Nonempty list of labels or #index selectors ending at an action.
        set opts [Parse {menu invoke} {Invoke a menu action by exact path} {
            {path -type list -help {Cascade labels followed by an action}}
        } $args]
        set path [dict get $opts path]
        if {![llength $path]} {
            return -code error {Expected a nonempty action path}
        }
        set model [Resolve $session [lrange $path 0 end-1]]
        set index [Index $model [lindex $path end]]
        if {([$model type $index] ni {command checkbutton radiobutton}) ||\
                    ([$model entrycget $index -state] eq {disabled})} {
            return -code error {Expected an enabled menu action}
        }
        ::ttkmenu::unpost
        return [$model invoke $index]
    }
    proc Close {session args} {
        # Dismiss the session popup and all cascades.
        Parse {menu close} {Close the open menu} {} $args
        if {[Root $session] ne {}} {
            ::ttkmenu::unpost
        }
        return
    }
}

namespace eval ::spicetracesurfer::gui::commands::editor {
    namespace path [namespace parent]
    Register {
        new              New                interface
        open             Open               interface
        save             Save               interface
        saveas           SaveAs             interface
        filename         Filename           query
        modified         Modified           query
        get              Get                query
        set              Set                interface
        insert           Insert             interface
        splice           Splice             interface
        separator        Separator          interface
        delete           Delete             interface
        undo             Undo               interface
        redo             Redo               interface
        cut              Cut                interface
        copy             Copy               interface
        paste            Paste              interface
        select           Select             interface
        selection        Selection          query
        selectall        SelectAll          interface
        cursor           Cursor             interface
        see              See                interface
        goto             Goto               interface
        indent           Indent             interface
        unindent         Unindent           interface
        newline          Newline            interface
        searchdraft      SearchDraft        interface
        view             View               interface
        search           Search             interface
        findnext         FindNext           interface
        findprevious     FindPrevious       interface
        find             Find               interface
        replace          Replace            interface
        replaceall       ReplaceAll         interface
        evaluate         Evaluate           control
        tabs             TabList            query
        current          Current            query
        selecttab        SelectTab          interface
        movetab          MoveTab            interface
        rename           Rename             interface
        editname         EditName           interface
        close            Close              interface
        tabscroll        TabScroll          interface
        gesture          Gesture            interface
    }
    proc Gesture {session args} {
        # Invoke the visible editor tab strip, including the drag and close bindings.
        #  action - add, select, move, rename or close.
        #  tab - Script title for all actions except add.
        #  target - Destination title for move.
        #  -side side - Drop before or after the destination.
        # Synopsis: action ?tab? ?target? ?-side side?
        set opts [Parse {editor gesture} {Operate the visible script tab controls} {
            {action -enum {add select move rename close} -help {Tab gesture}}
            {tab -optional -help {Script title}}
            {target -optional -help {Destination for move}}
            {-side= -enum {before after} -help {Drop position for move}}
        } $args]
        set action [dict get $opts action]
        if {([dict exists $opts tab] != ($action ne {add})) ||\
                    ([dict exists $opts target] != ($action eq {move})) ||\
                    ([dict exists $opts side] && $action ne {move})} {
            return -code error {Expected add, select|rename|close tab, or move tab target ?-side before|after?}
        }
        [Widget $session editor] gesture $action [dict getdef $opts tab {}]\
                [dict getdef $opts target {}] [dict getdef $opts side after]
        if {$action eq {rename}} {
            Call [Widget $session dataPanel] CloseEditor
            [PlotLayout $session] canceltitle
        }
        return
    }
    proc TabScroll {session args} {
        # Scroll the script tab strip by one viewport and return the pixel offset.
        #  direction - Scroll left or right without changing selection.
        # Synopsis: direction
        set opts [Parse {editor tabscroll} {Scroll the script tab strip} {
            {direction -enum {left right} -help {Scroll direction}}
        } $args]
        return [[Widget $session editor] perform tabscroll [dict get $opts direction]]
    }
    proc TabList {session args} {
        # List script titles in display order.
        Parse {editor tabs} {List script titles in display order} {} $args
        return [[Widget $session editor] perform tabs]
    }
    proc Current {session args} {
        # Return the selected script title.
        Parse {editor current} {Return the selected script title} {} $args
        return [[Widget $session editor] perform current]
    }
    proc SelectTab {session args} {
        # Select a script and return its title.
        #  tab - Script title.
        # Synopsis: tab
        set opts [Parse {editor selecttab} {Select a script} {{tab -help {Script title}}} $args]
        return [[Widget $session editor] perform selecttab [dict get $opts tab]]
    }
    proc MoveTab {session args} {
        # Move a script without changing selection and return the new order.
        #  tab - Script title.
        #  target - Reference script title.
        #  -side side - Place before or after the target.
        # Synopsis: tab target ?-side side?
        set opts [Parse {editor movetab} {Reorder a script tab} {
            {tab -help {Script title}}
            {target -help {Reference script title}}
            {-side= -enum {before after} -default after -help {Position relative to target}}
        } $args]
        return [[Widget $session editor] perform movetab [dict get $opts tab] -[dict get $opts side]\
                        [dict get $opts target]]
    }
    proc Rename {session args} {
        # Change the title of a script without a file.
        #  tab - Current script title.
        #  name - New unique nonblank title.
        # Synopsis: tab name
        set opts [Parse {editor rename} {Rename an unsaved script tab} {
            {tab -help {Script title}}
            {name -help {New title}}
        } $args]
        return [[Widget $session editor] perform rename [dict get $opts tab] [dict get $opts name]]
    }
    proc EditName {session args} {
        # Begin the same inline edit as a double-click on a scratch tab.
        #  tab - Visible script title.
        # Synopsis: tab
        set opts [Parse {editor editname} {Open the inline script title editor} {{tab -help {Script title}}} $args]
        [Widget $session editor] perform editname [dict get $opts tab]
        Call [Widget $session dataPanel] CloseEditor
        [PlotLayout $session] canceltitle
        return
    }
    proc Close {session args} {
        # Close one script, returning false if cancelled.
        #  tab - Script title, defaulting to the selected script.
        #  -force - Skip the confirmation for this operation.
        # Synopsis: ?tab? ?-force?
        set opts [Parse {editor close} {Close one script, prompting for unsaved changes} {
            {tab -optional -help {Script title}}
            {-force -help {Skip the confirmation prompt}}
        } $args]
        return [[Widget $session editor] close [dict exists $opts force] {*}[dict values [dict remove $opts force]]]
    }
    proc New {session args} {
        # Create a blank script tab and return its title.
        Parse {editor new} {Create a blank script tab and return its title} {} $args
        return [[Widget $session editor] perform new]
    }
    proc Open {session args} {
        # Open a UTF-8 script or show the file picker.
        # Synopsis: ?path?
        set opts [Parse {editor open} {Open a UTF-8 script or show the file picker} {{path -optional -help {Path}}}\
                          $args]
        return [[Widget $session editor] perform open [dict getdef $opts path {}]]
    }
    proc Save {session args} {
        # Save the current document or prompt for a name.
        Parse {editor save} {Save the current document or prompt for a name} {} $args
        return [[Widget $session editor] perform save]
    }
    proc SaveAs {session args} {
        # Save to the given path or show the file picker.
        # Saving the recording tab detaches it as an editable file after a successful write.
        # Synopsis: ?path?
        set opts [Parse {editor saveas} {Save to the given path or show the file picker}\
                          {{path -optional -help {Path}}} $args]
        set editor [Widget $session editor]
        if {[$editor recording] eq [$editor perform current]} {
            # Include pending graph and interface changes just as record save does.
            Call $session RecordingControl commands
        }
        return [$editor perform saveas [dict getdef $opts path {}]]
    }
    proc Filename {session args} {
        # Return the absolute path or an empty string.
        Parse {editor filename} {Return the absolute path or an empty string} {} $args
        return [[Widget $session editor] perform filename]
    }
    proc Modified {session args} {
        # Report whether the buffer differs from the saved text.
        Parse {editor modified} {Report whether the buffer differs from the saved text} {} $args
        return [[Widget $session editor] perform modified]
    }
    proc Get {session args} {
        # Read the complete script.
        Parse {editor get} {Read the complete script} {} $args
        return [[Widget $session editor] perform get]
    }
    proc Set {session args} {
        # Replace the document text as an undoable edit.
        # Synopsis: text
        set opts [Parse {editor set} {Replace the document text as an undoable edit} {{text -help {Text}}} $args]
        return [[Widget $session editor] perform set [dict get $opts text]]
    }
    proc Separator {session args} {
        # Start a new undo group without changing the document.
        Parse {editor separator} {Separate consecutive undo groups} {} $args
        return [[Widget $session editor] perform separator]
    }
    proc Splice {session args} {
        # Replace an exclusive range as one Tk text edit.
        # Synopsis: first last text
        set opts [Parse {editor splice} {Replace a range of script text} {
            {first -help {First index}} {last -help {Exclusive end index}} {text -help {Replacement text}}
        } $args]
        return [[Widget $session editor] perform splice [dict get $opts first] [dict get $opts last]\
                        [dict get $opts text]]
    }
    proc SearchDraft {session args} {
        # Read or update the active document's search fields without submitting them.
        # Synopsis: ?-pattern text? ?-replacement text? ?-case bool? ?-regexp bool? ?-wrap bool? ?-line text?
        set opts [Parse {editor searchdraft} {Read or change search bar fields} {
            {-pattern= -help {Search text}} {-replacement= -help {Replacement text}}
            {-case= -type boolean -help {Match case}} {-regexp= -type boolean -help {Use regular expressions}}
            {-wrap= -type boolean -help {Wrap search}} {-line= -help {Go to line draft}}
        } $args]
        return [[Widget $session editor] perform searchdraft $opts]
    }
    proc View {session args} {
        # Inspect or scroll the selected document's viewport.
        # Synopsis: x|y ?moveto fraction|scroll count units|pages|pixels?
        set opts [Parse {editor view} {Read or change the text viewport} {
            {axis -enum {x y} -help {Viewport axis}}
            {operation -optional -enum {moveto scroll} -help {Move or scroll}}
            {amount -optional -type double -help {Fraction or count}}
            {units -optional -enum {units pages pixels} -help {Scroll units}}
        } $args]
        return [[Widget $session editor] perform view [dict get $opts axis] {*}[ScrollArguments $opts]]
    }
    proc Insert {session args} {
        # Insert text at a Tk text index.
        # Synopsis: index text
        set opts [Parse {editor insert} {Insert text at a Tk text index} {{index -help {Index}} {text -help {Text}}}\
                          $args]
        return [[Widget $session editor] perform insert [dict get $opts index] [dict get $opts text]]
    }
    proc Delete {session args} {
        # Delete a range, selection or character at the cursor.
        # Synopsis: ?index? ?last?
        set opts [Parse {editor delete} {Delete a range, selection or character at the cursor}\
                          {{index -optional -help {Index}} {last -optional -help {Last}}} $args]
        return [[Widget $session editor] perform delete {*}[dict values $opts]]
    }
    proc Undo {session args} {
        # Undo one edit.
        Parse {editor undo} {Undo one edit} {} $args
        return [[Widget $session editor] perform undo]
    }
    proc Redo {session args} {
        # Redo one edit.
        Parse {editor redo} {Redo one edit} {} $args
        return [[Widget $session editor] perform redo]
    }
    proc Cut {session args} {
        # Cut the selection.
        Parse {editor cut} {Cut the selection} {} $args
        return [[Widget $session editor] perform cut]
    }
    proc Copy {session args} {
        # Copy the selection.
        Parse {editor copy} {Copy the selection} {} $args
        return [[Widget $session editor] perform copy]
    }
    proc Paste {session args} {
        # Paste clipboard text.
        Parse {editor paste} {Paste clipboard text} {} $args
        return [[Widget $session editor] perform paste]
    }
    proc Select {session args} {
        # Select a range with an exclusive end.
        # Synopsis: first last ?-insert index?
        set opts [Parse {editor select} {Select a range with an exclusive end} {
            {first -help {First}} {last -help {Last}} {-insert= -help {Caret location, defaults to last}}
        } $args]
        return [[Widget $session editor] perform select [dict get $opts first] [dict get $opts last]\
                        [dict getdef $opts insert [dict get $opts last]]]
    }
    proc Selection {session args} {
        # Read the selection.
        Parse {editor selection} {Read the selection} {} $args
        return [[Widget $session editor] perform selection]
    }
    proc SelectAll {session args} {
        # Select the entire document.
        Parse {editor selectall} {Select the entire document} {} $args
        return [[Widget $session editor] perform selectall]
    }
    proc Cursor {session args} {
        # Read or set the insertion index.
        # Synopsis: ?index?
        set opts [Parse {editor cursor} {Read or set the insertion index} {{index -optional -help {Index}}} $args]
        return [[Widget $session editor] perform cursor {*}[dict values $opts]]
    }
    proc See {session args} {
        # Scroll to a text index.
        # Synopsis: index
        set opts [Parse {editor see} {Scroll to a text index} {{index -help {Index}}} $args]
        return [[Widget $session editor] perform see [dict get $opts index]]
    }
    proc Goto {session args} {
        # Move to a one-based line number.
        # Synopsis: line
        set opts [Parse {editor goto} {Move to a one-based line number} {{line -type integer -help {Line}}} $args]
        return [[Widget $session editor] perform goto [dict get $opts line]]
    }
    proc Indent {session args} {
        # Indent the selection or insert spaces to the next tab stop.
        Parse {editor indent} {Indent the selection or insert spaces to the next tab stop} {} $args
        return [[Widget $session editor] perform indent]
    }
    proc Unindent {session args} {
        # Remove one level of indentation.
        Parse {editor unindent} {Remove one level of indentation} {} $args
        return [[Widget $session editor] perform unindent]
    }
    proc Newline {session args} {
        # Insert a newline using the indentation preference.
        Parse {editor newline} {Insert a newline using the indentation preference} {} $args
        return [[Widget $session editor] perform newline]
    }
    proc Search {session args} {
        # Open or dismiss the search bar.
        # Synopsis: mode
        set opts [Parse {editor search} {Open or dismiss the search bar} {{mode -enum {find replace goto close}\
                                                                                   -help {Mode}}} $args]
        return [[Widget $session editor] perform search [dict get $opts mode]]
    }
    proc FindNext {session args} {
        # Find the next occurrence.
        Parse {editor findnext} {Find the next occurrence} {} $args
        return [[Widget $session editor] perform findnext]
    }
    proc FindPrevious {session args} {
        # Find the previous occurrence.
        Parse {editor findprevious} {Find the previous occurrence} {} $args
        return [[Widget $session editor] perform findprevious]
    }
    proc Find {session args} {
        # Select a match and return its index.
        # Synopsis: pattern ?-backwards? ?-case bool? ?-regexp bool? ?-wrap bool?
        set opts [Parse {editor find} {Select a match and return its index} {
            {pattern -help {Literal text or regular expression}}
            {-backwards -help {Search towards the beginning}}
            {-case= -type boolean -default false -help {Match case}}
            {-regexp= -type boolean -default false -help {Use a regular expression}}
            {-wrap= -type boolean -default true -help {Wrap at document boundaries}}
        } $args]
        return [[Widget $session editor] perform find [dict get $opts pattern] {} $opts]
    }
    proc Replace {session args} {
        # Replace the selected or next match with literal text.
        # Synopsis: pattern replacement ?-case bool? ?-regexp bool? ?-wrap bool?
        set opts [Parse {editor replace} {Replace the selected or next match with literal text} {
            {pattern -help {Literal text or regular expression}}
            {replacement -help {Literal replacement text}}
            {-case= -type boolean -default false -help {Match case}}
            {-regexp= -type boolean -default false -help {Use a regular expression}}
            {-wrap= -type boolean -default true -help {Wrap at document boundaries}}
        } $args]
        return [[Widget $session editor] perform replace [dict get $opts pattern] [dict get $opts replacement] $opts]
    }
    proc ReplaceAll {session args} {
        # Replace all matches as one edit and return the count.
        # Synopsis: pattern replacement ?-case bool? ?-regexp bool? ?-wrap bool?
        set opts [Parse {editor replaceall} {Replace all matches as one edit and return the count} {
            {pattern -help {Literal text or regular expression}}
            {replacement -help {Literal replacement text}}
            {-case= -type boolean -default false -help {Match case}}
            {-regexp= -type boolean -default false -help {Use a regular expression}}
            {-wrap= -type boolean -default true -help {Wrap at document boundaries}}
        } $args]
        return [[Widget $session editor] perform replaceall [dict get $opts pattern] [dict get $opts replacement] $opts]
    }
    proc Evaluate {session args} {
        # Run the unsaved script in the application or persistent evaluator without switching the console.
        # Synopsis: app|evaluator ?-selection?
        set opts [Parse {editor evaluate} {Run the unsaved script in the application or persistent evaluator without\
                                                   switching the console} {
            {target -enum {app evaluator} -help {Execution namespace}}
            {-selection -help {Run only selected text}}
        } $args]
        return [Call $session RunEditor [dict get $opts target] [dict exists $opts selection]]
    }
}

namespace eval ::spicetracesurfer::gui::commands::log {
    namespace path [namespace parent]
    Register {
        entries       Entries          query
        status        Status           query
        sashpos       Sashpos          interface
        filter        Filter           interface
        selection     Selection        interface
        clear         Clear            control
        acknowledge   Acknowledge      control
        show          Show             interface
        copy          Copy             interface
        save          Save             control
        debug         {Write debug}    control
        info          {Write info}     control
        notice        {Write notice}   control
        warn          {Write warn}     control
        error         {Write error}    control
        critical      {Write critical} control
    }
    proc Filters {} {
        # Common selection criteria for queries and the view.
        return {
            {-level= -enum {debug info notice warn warning error critical} -help {Minimum severity}}
            {-category= -enum {all session source trace plot editor evaluation export preferences record user}
                -help {Activity category}}
        }
    }
    proc Normalize {opts} {
        # Accept the long spelling of the warning level.
        #  opts - Parsed criteria.
        if {[dict getdef $opts level {}] eq {warning}} {
            dict set opts level warn
        }
        return $opts
    }
    proc Entries {session args} {
        # Return chronological history independently of the graphical filter.
        #  -level level - Minimum severity.
        #  -category category - Category or all.
        #  -limit count - Last count matches.
        #
        # Synopsis: ?-level level? ?-category category? ?-limit count?
        set opts [Parse {log entries} {List activity dictionaries} [linsert [Filters] end\
                {-limit= -type integer -validate {$arg >= 0} -help {Maximum matches}}] $args]
        return [Call $session Activity entries [Normalize $opts]]
    }
    proc Filter {session args} {
        # Read or update the activity view.
        #  -level level - Minimum severity.
        #  -category category - Category or all.
        #
        # Synopsis: ?-level level? ?-category category?
        set opts [Parse {log filter} {Read or change the activity filter} [Filters] $args]
        return [Call $session Activity filter [Normalize $opts]]
    }
    proc Selection {session args} {
        # Read selected entry IDs or select matching rows and reveal the last one.
        #  ids - Optional list of entry identifiers. Pass an empty list to clear the selection.
        #
        # Synopsis: ?ids?
        set opts [Parse {log selection} {Read or select activity entries by ID} {
            {ids -optional -type list -help {Entry IDs returned by log entries}}
        } $args]
        return [Call $session Activity selection $opts]
    }
    proc Write {level session args} {
        # Emit a user message without raising a Tcl error.
        #  message - Text to log.
        #  -details dictionary - Optional named fields.
        #
        # Synopsis: message ?-details dictionary?
        set opts [Parse [list log $level] {Write a user activity} {
            {message -help {Message text}}
            {-details= -help {Metadata dictionary}}
        } $args]
        set details [dict getdef $opts details {}]
        dict size $details
        Call $session Log $level user [dict get $opts message] $details
        return
    }
    proc Save {session args} {
        # Save the filtered view as UTF-8 text.
        #  file - Optional destination. Omit to open the chooser.
        #  -force - Allow overwriting an explicitly named file.
        #
        # Synopsis: ?file? ?-force?
        set opts [Parse {log save} {Save the filtered activity history} {
            {file -optional -help {Output filename}}
            {-force -help {Replace an existing file}}
        } $args]
        return [Call $session SaveActivity $opts]
    }
    proc Sashpos {session args} {
        # Read or move the divider above the details in the visible activity log.
        # Synopsis: ?position?
        #  position - Pixel offset from the top of the list.
        # Returns: Actual divider position after clamping.
        set opts [Parse {log sashpos} {Read or move the activity log divider} {
            {position -optional -type integer -help {New pixel coordinate}}
        } $args]
        # Resolve pending geometry after a scripted log show or panel dock.
        update idletasks
        return [Call $session Activity sashpos {*}[dict getdef $opts position {}]]
    }
    proc Status {session args} {
        # Return the status bar message and unacknowledged counts.
        Parse {log status} {Return the status bar message and unacknowledged counts} {} $args
        return [Call $session Activity status]
    }
    proc Clear {session args} {
        # Clear the history and notifications.
        Parse {log clear} {Clear the history and notifications} {} $args
        return [Call $session Activity clear]
    }
    proc Acknowledge {session args} {
        # Dismiss activity notifications.
        Parse {log acknowledge} {Dismiss activity notifications} {} $args
        return [Call $session Activity acknowledge]
    }
    proc Show {session args} {
        # Reveal and focus the activity log.
        Parse {log show} {Reveal and focus the activity log} {} $args
        return [Call $session Activity show]
    }
    proc Copy {session args} {
        # Copy selected entries or the filtered view.
        Parse {log copy} {Copy selected entries or the filtered view} {} $args
        return [Call $session Activity copy]
    }
}

namespace eval ::spicetracesurfer::gui::commands::cursor {
    namespace path [namespace parent]
    Register {
        add        Add        mutation
        list       List       query
        info       Info       query
        configure  Configure  configuration
        reset      Reset      mutation
        rename     Rename     mutation
        move       Move       mutation
        hide       Hide       mutation
        show       Show       mutation
        lock       Lock       mutation
        unlock     Unlock     mutation
        summon     Summon     mutation
        step       Step       mutation
        crossing   Crossing   mutation
        crossings  Crossings  query
        attach     Attach     mutation
        detach     Detach     mutation
        values     Values     query
        value      Value      query
        remove     Remove     mutation
        pair       Pair       configuration
        table      Table      interface
        row        Row        configuration
        callback   Callback   configuration
    }
    proc Manager {session opts} {
        # Resolve the live plot instead of retaining a title across renames.
        #  session - Owning session.
        #  opts - Arguments containing the plot title.
        return [[dict get [Graph $session $opts] window] cursors]
    }
    proc Address {{help {Cursor ID}}} {
        # Common plot and cursor arguments.
        #  help - Description of accepted cursor identifiers.
        return [list {plot -help {Plot title}} [list id -help $help]]
    }
    proc Settings {} {
        # Shared switch definitions for creation and configuration.
        return {
            {-axis= -help {Shared X or track Y axis ID or name}}
            {-tracks= -help {Vertical cursor scope, all or a nonempty list of track IDs}}
            {-crossing= -enum {continuous first last nearest all} -help {Cartesian crossing selection}}
            {-mode= -enum {linear nearest} -help {Sampling policy}}
            {-visible= -type boolean -help {Draw measurement markers}}
            {-locked= -type boolean -help {Prevent movement}}
            {-name= -help {Unique display name}}
            {-labelposition= -help {top or bottom for vertical, left or right for horizontal, topleft, topright,\
                                            bottomleft or bottomright for charts, or inherit}}
            {-colormode= -help {fixed, sequence or inherit}}
            {-color= -help {Fixed guide colour, auto or inherit}}
            {-linewidth= -help {Guide width in pixels, 1 to 10 or inherit}}
            {-dashes= -help {auto, solid, dashed, dotted, dashdot or inherit}}
            {-showlabel= -help {Show guide label, boolean or inherit}}
            {-showcoordinate= -help {Show coordinate opposite the guide name, boolean or inherit}}
            {-showcrossings= -help {Label crossing values, boolean or inherit}}
            {-showpoints= -help {Mark waveform readings, boolean or inherit}}
            {-pointsize= -help {Point font size in points, 1 to 48 or inherit}}
        }
    }
    proc Add {session args} {
        # Create a measurement cursor using explicit settings or the global creation defaults.
        #  plot - Plot title.
        #  -x value - Finite X coordinate for a vertical guide.
        #  -y value - Finite Y coordinate for a horizontal guide.
        #  -param value - Sweep value on a polar or Smith waveform.
        #  -hint index - Preferred source index when a sweep repeats.
        #  -index index - Zero-based trajectory sample.
        #  -fraction value - Fraction toward the next sample.
        #  -waveform id - Attach to one waveform, also used as the chart anchor.
        #  -all - Sample all waveforms on the selected axis or at the chart anchor parameter.
        #  -tracks tracks - Vertical Cartesian only. Use all or a nonempty Tcl list of track IDs.
        #  -axis axis - Shared X axis or track Y axis. Defaults to x or the first Y axis.
        #  -mode mode - linear or nearest.
        #  -autopair boolean - Automatically pair the first two cursors of each orientation.
        #  -visible boolean - Initially draw markers, default true.
        #  -locked boolean - Prevent movement.
        #  -name name - Display name.
        # -crossing policy - Override cursorCrossing for this Cartesian cursor. Choose continuous, first, last, nearest
        #  or all.
        # -labelposition ends - Vertical top or bottom, horizontal left or right, or chart topleft, topright, bottomleft
        #  or bottomright.
        #  -colormode mode - Use fixed or sequence for this cursor.
        #  -color colour - Fixed guide and label colour or auto for the graph foreground.
        #  -linewidth pixels - Guide width from 1 to 10 pixels.
        #  -dashes pattern - auto, solid, dashed, dotted or dashdot.
        #  -showlabel boolean - Draw the name at the selected guide ends.
        #  -showpoints boolean - Draw dots at waveform readings.
        #  -showcoordinate boolean - Label the guide coordinate opposite the name.
        #  -showcrossings boolean - Label each measured intersection independently of the dots.
        #  -pointsize points - Font size of the dots from 1 to 48 points.
        #
        # Each visual option accepts inherit to follow the global preference.
        #
        # Synopsis: plot -x value|-y value ?-waveform id|-all? ?-axis axis? ?-tracks tracks? ?-mode mode?
        #           ?-crossing policy? ?-autopair boolean?
        #           ?-visible boolean? ?-locked boolean? ?-name name?
        #           ?-labelposition ends? ?-colormode mode? ?-color colour? ?-linewidth pixels? ?-dashes pattern?
        #           ?-showlabel boolean? ?-showpoints boolean? ?-pointsize points?
        #           ?-showcoordinate boolean? ?-showcrossings boolean?
        # Synopsis: plot -waveform id -param value ?-hint index? ?-all? ?options ...?
        # Synopsis: plot -waveform id -index index ?-fraction value? ?-all? ?options ...?
        # Returns: Stable plot-local cursor ID.
        set opts [CreationOptions $session $args]
        return [[Manager $session $opts] add [dict remove $opts plot]]
    }
    proc Location {} {
        # Shared trajectory address for creation and movement.
        return {
            {-param= -type double -help {Sweep parameter}}
            {-hint= -type integer -help {Preferred source branch index}}
            {-index= -type integer -help {Zero-based sample index}}
            {-fraction= -type double -help {Fraction toward the next sample}}
        }
    }
    proc CreationOptions {session argv} {
        # Resolve creation defaults consistently for execution and portable recordings.
        #  session - Owning session.
        #  argv - Original cursor add arguments.
        set spec [concat {
            {plot -help {Plot title}}
            {-x= -type double -help {Vertical cursor X coordinate}}
            {-y= -type double -help {Horizontal cursor Y coordinate}}
            {-waveform= -help {Waveform name}}
            {-all -help {Read all waveforms on this axis or at this sweep parameter}}
            {-autopair= -type boolean -help {Automatically pair the first two cursors per orientation}}
        } [Location] [Settings]]
        set help {Add a measurement cursor}
        if {$argv eq {-help}} {
            tailcall Parse {cursor add} $help $spec $argv
        }
        set opts [Parse {cursor add} $help $spec $argv]
        dict set opts all [dict exists $opts all]
        set defaults [dict create mode [$session preferences -cursorMode]\
                autopair [$session preferences -cursorAutoPair]]
        # Trajectories use a parameter or sample index and reject crossing options.
        if {([dict exists $opts x]) || ([dict exists $opts y])} {
            dict set defaults crossing [$session preferences -cursorCrossing]
        }
        return [dict merge $defaults $opts]
    }
    proc List {session args} {
        # List cursor IDs in creation order.
        #  plot - Plot title.
        set opts [Parse {cursor list} {List measurement cursors} {{plot -help {Plot title}}} $args]
        return [[Manager $session $opts] ids]
    }
    proc Info {session args} {
        # Read the definition, including position, resolved axis, effective appearance and explicit overrides.
        #  plot - Plot title.
        #  id - Cursor ID.
        set opts [Parse {cursor info} {Read a cursor definition} [Address] $args]
        return [[Manager $session $opts] definition [dict get $opts id]]
    }
    proc Reset {session args} {
        # Restore inheritance for every visual option without moving or detaching the cursor.
        #  plot - Plot title.
        #  id - Cursor ID.
        set opts [Parse {cursor reset} {Restore inherited cursor appearance} [Address] $args]
        return [[Manager $session $opts] reset [dict get $opts id]]
    }
    proc Configure {session args} {
        # Read all settings, query one switch or change settings together.
        #  plot - Plot title.
        #  id - Cursor ID.
        #  -orientation - Query the Cartesian orientation, vertical or horizontal. Read-only.
        #  -tracks tracks - Vertical Cartesian only. Use all or a nonempty Tcl list of track IDs.
        #  -axis axis - X or Y axis matching the orientation of a free or all-waveform cursor.
        #  -mode mode - Sampling policy, linear or nearest.
        #  -name name - Unique display name.
        #  -visible boolean - Show the cursor.
        #  -locked boolean - Prevent movement.
        #  -crossing policy - Cartesian only. continuous, first, last, nearest or all.
        # -labelposition ends - Vertical top or bottom, horizontal left or right, or chart topleft, topright, bottomleft
        #   or bottomright.
        #  -colormode mode - Use fixed or sequence for this cursor.
        #  -color colour - Fixed guide and label colour or auto for the graph foreground.
        #  -linewidth pixels - Guide width from 1 to 10 pixels.
        #  -dashes pattern - auto, solid, dashed, dotted or dashdot.
        #  -showlabel boolean - Draw the name at the selected guide ends.
        #  -showpoints boolean - Draw dots at waveform readings.
        #  -showcoordinate boolean - Label the guide coordinate opposite the name.
        #  -showcrossings boolean - Label each measured intersection independently of the dots.
        #  -pointsize points - Font size of the dots from 1 to 48 points.
        #
        # Each visual option accepts inherit to follow the global preference.
        #
        # Synopsis: plot id ?option?
        # Synopsis: plot id ?-axis axis? ?-tracks tracks? ?-mode mode? ?-crossing policy? ?-name name?
        #           ?-visible boolean? ?-locked boolean?
        #           ?-labelposition ends? ?-colormode mode? ?-color colour? ?-linewidth pixels? ?-dashes pattern?
        #           ?-showlabel boolean? ?-showpoints boolean? ?-pointsize points?
        #           ?-showcoordinate boolean? ?-showcrossings boolean?
        # Returns: Effective settings or the requested option value.
        set query [ConfigurationQuery {cursor configure} $args]
        set option {}
        if {[llength $query] == 2} {
            lassign $query args option
            if {($option ne {-orientation}) &&\
                        ($option ni [lmap spec [Settings] {string trimright [lindex $spec 0] =}])} {
                return -code error "Unknown cursor option '$option'"
            }
        }
        set opts [Parse {cursor configure} {Give one switch to query it or option/value pairs to edit}\
                          [concat [Address] [Settings]] $args]
        set manager [Manager $session $opts]
        set id [dict get $opts id]
        if {[dict size $opts] > 2} {
            $manager configure $id [dict remove $opts plot id]
        }
        set state [$manager definition $id]
        if {($option eq {-tracks}) && (![dict exists $state tracks])} {
            return -code error {Track scope requires a vertical Cartesian cursor}
        }
        if {[dict exists $state location]} {
            if {$option in {-crossing -orientation}} {
                return -code error "Option '$option' requires a Cartesian plot"
            }
            if {$option eq {-axis}} {
                return -code error {Trajectory cursors do not have a selectable X axis}
            }
            dict unset state axis
        }
        if {$option ne {}} {
            return [dict get $state [string range $option 1 end]]
        }
        return [dict remove $state position location waveform all id overrides]
    }
    proc Rename {session args} {
        # Change a display name without changing the cursor ID.
        #  plot - Plot title.
        #  id - Cursor ID.
        #  name - New name.
        set opts [Parse {cursor rename} {Rename a cursor} [concat [Address] {{name -help {Display name}}}] $args]
        set state [[Manager $session $opts] configure [dict get $opts id] [dict remove $opts plot id]]
        return [dict get $state name]
    }
    proc Move {session args} {
        # Set a data coordinate and return the resulting reading.
        #  plot - Plot title.
        #  id - Cursor ID.
        #  position - Requested X for a vertical cursor or Y for a horizontal cursor.
        #  -param value - Sweep parameter.
        #  -hint index - Preferred branch of a repeated sweep.
        #  -index index - Zero-based source sample.
        #  -fraction value - Position in the source interval, from 0 to 1.
        #  -branches dictionary - Preferred sample index per waveform for nearest crossing selection.
        # Synopsis: plot id position ?-branches dictionary?
        # Synopsis: plot id -param value ?-hint index?
        # Synopsis: plot id -index index ?-fraction value?
        set opts [Parse {cursor move} {Move a measurement cursor} [concat [Address] {
            {position -optional -type double -help {New Cartesian X or Y coordinate}}
            {-branches= -help {Waveform to source sample index dictionary for nearest crossing selection}}
        } [Location]] $args]
        set manager [Manager $session $opts]
        set id [dict get $opts id]
        set location [dict remove $opts plot id]
        if {[dict exists $location position]} {
            if {[dict size [dict remove $location position branches]]} {
                return -code error {Cannot combine Cartesian and trajectory positions}
            }
            return [$manager move $id [dict get $location position] [dict getdef $location branches {}]]
        }
        if {![dict size $location]} {
            return -code error {Supply a coordinate, -param or -index}
        }
        $manager configure $id $location
        return [$manager values $id]
    }
    proc Hide {session args} {
        # Hide markers without changing measurements.
        #  plot - Plot title.
        #  id - Cursor ID or -all to include every cursor in the plot.
        # Returns: One cursor definition or the IDs whose visibility changed.
        set opts [Parse {cursor hide} {Hide markers without changing measurements} [Address {Cursor ID or -all}] $args]
        return [[Manager $session $opts] visibility [dict get $opts id] false]
    }
    proc Show {session args} {
        # Reveal markers at the stored position.
        #  plot - Plot title.
        #  id - Cursor ID or -all to include every cursor in the plot.
        # Returns: One cursor definition or the IDs whose visibility changed.
        set opts [Parse {cursor show} {Reveal markers at the stored position} [Address {Cursor ID or -all}] $args]
        return [[Manager $session $opts] visibility [dict get $opts id] true]
    }
    proc Lock {session args} {
        # Prevent cursor movement without hiding the guide.
        #  plot - Plot title.
        #  id - Cursor ID or -all to include hidden cursors as well.
        # Returns: One cursor definition or the IDs newly locked.
        set opts [Parse {cursor lock} {Lock cursor positions} [Address {Cursor ID or -all}] $args]
        return [[Manager $session $opts] lock [dict get $opts id] true]
    }
    proc Unlock {session args} {
        # Allow movement without changing positions or visibility.
        #  plot - Plot title.
        #  id - Cursor ID or -all to include hidden cursors as well.
        # Returns: One cursor definition or the IDs newly unlocked.
        set opts [Parse {cursor unlock} {Unlock cursor positions} [Address {Cursor ID or -all}] $args]
        return [[Manager $session $opts] lock [dict get $opts id] false]
    }
    proc Summon {session args} {
        # Reveal an unlocked cursor near the viewport centre or spread movable cursors across the view.
        #  plot - Plot title.
        #  id - Cursor ID or -all for every unlocked cursor, including hidden cursors.
        # Returns: One reading, or a dictionary with summoned IDs and skipped reasons.
        set opts [Parse {cursor summon} {Reveal a cursor or distribute all unlocked cursors}\
                [Address {Cursor ID or -all}] $args]
        return [[Manager $session $opts] summon [dict get $opts id]]
    }
    proc Crossings {session args} {
        # List valid Cartesian intersections in acquisition order without changing the selection.
        #  plot - Plot title.
        #  id - Attached cursor.
        # Returns: A list of x, y, index and fraction dictionaries, keyed by waveform for -all.
        set opts [Parse {cursor crossings} {List Cartesian intersections} [Address] $args]
        return [[Manager $session $opts] crossings [dict get $opts id]]
    }
    proc Crossing {session args} {
        # Cycle at fixed X or Y and resume continuous tracking.
        #  plot - Plot title.
        #  id - Cursor attached to one Cartesian waveform.
        #  direction - previous or next.
        set opts [Parse {cursor crossing} {Select another Cartesian crossing} [concat [Address] {
            {direction -enum {previous next} -help {Direction in acquisition order}}
        }] $args]
        return [[Manager $session $opts] crossing [dict get $opts id] [dict get $opts direction]]
    }
    proc Step {session args} {
        # Step along the attached vector in acquisition order.
        #  plot - Plot title.
        #  id - Cursor ID.
        #  count - Signed sample count.
        set opts [Parse {cursor step} {Move by samples} [concat [Address] {
            {count -type integer -help {Signed sample count}}
        }] $args]
        return [[Manager $session $opts] step [dict get $opts id] [dict get $opts count]]
    }
    proc Attach {session args} {
        # Attach to one waveform or read all on the shared axis or at the chart parameter.
        #  plot - Plot title.
        #  id - Cursor ID.
        #  waveform - Waveform ID or -all.
        set opts [Parse {cursor attach} {Change cursor attachment} [concat [Address] {
            {waveform -help {Waveform ID or -all}}
        }] $args]
        set wave [dict get $opts waveform]
        set all [expr {$wave eq {-all}}]
        if {$all} {
            set wave {}
        }
        return [[Manager $session $opts] configure [dict get $opts id] [dict create waveform $wave all $all]]
    }
    proc Detach {session args} {
        # Release a Cartesian attachment while retaining the measured coordinate.
        #  plot - Plot title.
        #  id - Cursor ID.
        set opts [Parse {cursor detach} {Detach a cursor} [Address] $args]
        return [[Manager $session $opts] detach [dict get $opts id]]
    }
    proc Values {session args} {
        # Return live readings for one cursor or an ID-keyed dictionary for the plot.
        #  plot - Plot title.
        #  id - Optional cursor ID.
        #  -complexformat format - Return complex as string or list, including all-waveform readings.
        # Synopsis: plot ?id? ?-complexformat format?
        set opts [Parse {cursor values} {Read cursor measurements} {
            {plot -help {Plot title}}
            {id -optional -help {Cursor ID}}
            {-complexformat= -enum {string list} -default string -help {Plotted complex value format}}
        } $args]
        return [[Manager $session $opts] values [dict getdef $opts id {}] [dict get $opts complexformat]]
    }
    proc Value {session args} {
        # Return one field from a cursor reading.
        #  plot - Plot title.
        #  id - Cursor ID.
        #  field - Reading key such as x, y, status or readings.
        #  -complexformat format - Return complex as signed text (string) or a numeric pair (list).
        # Synopsis: plot id field ?-complexformat format?
        set opts [Parse {cursor value} {Read one measurement} [concat [Address] {
            {field -help {Measurement field}}
            {-complexformat= -enum {string list} -default string -help {Plotted complex value format}}
        }] $args]
        return [dict get [[Manager $session $opts] values [dict get $opts id] [dict get $opts complexformat]]\
                        [dict get $opts field]]
    }
    proc Remove {session args} {
        # Remove one cursor and its incident pairs or clear the plot after confirmation.
        #  plot - Plot title.
        #  id - Cursor ID or -all for all cursors, including locked and hidden ones.
        #  -force - Bypass the group confirmation without changing preferences.
        # Synopsis: plot id
        # Synopsis: plot -all ?-force?
        # Returns: Empty on success or 0 on cancellation or an already empty group.
        set opts [Parse {cursor remove} {Remove one cursor or all cursors from a plot}\
                          [concat [Address {Cursor ID or -all}] {{-force -help {Skip confirmation for -all}}}] $args]
        set manager [Manager $session $opts]
        set id [dict get $opts id]
        if {$id ne {-all}} {
            if {[dict exists $opts force]} {
                return -code error {-force requires -all}
            }
            return [$manager remove $id]
        }
        set ids [$manager ids]
        if {![llength $ids]} {
            return 0
        }
        set remember false
        if {![dict exists $opts force]} {
            set window [dict get [Graph $session $opts] window]
            lassign [Call $session ConfirmRemoval AllCursors [dict get $opts plot] $window] approved remember
            if {!$approved} {
                return 0
            }
            if {([Manager $session $opts] ne $manager) || ([$manager ids] ne $ids)} {
                return -code error {The plot or cursors changed during confirmation}
            }
        }
        $manager removeAll
        if {$remember} {
            Call $session DisableConfirmation confirmAllCursorsRemoval
        }
        return
    }
    proc Row {session args} {
        # Define a calculated measurement for cursor or pair columns.
        #  action - add, configure, list, info, remove, edit or refresh.
        #  plot - Plot title.
        #  name - Row caption.
        #  script - Tcl body or command prefix returning the cell value.
        #  -target selector - cursors (default), pairs, all or one column ID.
        #  -mode mode - script (default) or prefix.
        #  -arguments fields - Ordered prefix arguments, default plot id item cursors pairs previous preview.
        #  -context namespace - app (default) or evaluator.
        #  -enabled boolean - Show and calculate this row.
        # Synopsis: add plot name script ?-mode mode? ?-arguments fields?
        #           ?-target selector? ?-context namespace? ?-enabled boolean?
        #           configure plot id ?-name name? ?-script script? ?-mode mode? ?-arguments fields?
        #           ?-target selector? ?-context namespace? ?-enabled boolean?
        #           list|refresh plot
        #           info|remove plot id
        #           edit plot ?id?
        tailcall Script row $session {*}$args
    }
    proc Callback {session args} {
        # Bind a named Tcl body or command prefix to committed cursor movement.
        #  action - add, configure, list, info, remove or edit.
        #  plot - Plot title.
        #  name - Callback name.
        #  script - Tcl body or command prefix.
        #  -target selector - all (default) or one cursor ID.
        #  -mode mode - script (default) or prefix.
        #  -arguments fields - Ordered prefix arguments, default plot id item cursors pairs previous preview.
        #  -context namespace - app (default) or evaluator.
        #  -enabled boolean - Dispatch this callback on movement.
        # Synopsis: add plot name script ?-mode mode? ?-arguments fields?
        #           ?-target selector? ?-context namespace? ?-enabled boolean?
        #           configure plot id ?-name name? ?-script script? ?-mode mode? ?-arguments fields?
        #           ?-target selector? ?-context namespace? ?-enabled boolean?
        #           list plot
        #           info|remove plot id
        #           edit plot ?id?
        tailcall Script callback $session {*}$args
    }
    proc Script {kind session args} {
        # Parse script operations and share validation between dialogs and direct commands.
        #  kind - row or callback.
        #  session - Owning session.
        #  args - Public arguments.
        set actions {add configure list info remove edit}
        if {$kind eq {row}} {
            lappend actions refresh
        }
        set spec [list [list action -enum $actions -help {Script operation}] {plot -help {Plot title}}]
        set action [lindex $args 0]
        switch -- $action {
            add {
                lappend spec {name -help {Display name}} {script -help {Tcl body or command prefix}}
            }
            configure {
                lappend spec {id -help {Script ID}} {-name= -help {Display name}}\
                        {-script= -help {Tcl body or command prefix}}
            }
            info -
            remove {
                lappend spec {id -help {Script ID}}
            }
            edit {
                lappend spec {id -optional -help {Existing script ID, omit to create}}
            }
        }
        if {$action in {add configure -help}} {
            lappend spec {-mode= -enum {script prefix} -help {Run a Tcl body or invoke a command prefix}}\
                    {-arguments= -help {Prefix fields in order, default plot id item cursors pairs previous preview}}\
                    {-target= -help {Column selector}} {-context= -enum {app evaluator} -help {Execution namespace}}\
                    {-enabled= -type boolean -help {Run this script}}
        }
        set opts [Parse [list cursor $kind] "Manage plot-local $kind scripts" $spec $args]
        set window [dict get [Graph $session $opts] window]
        set registry [[$window cursors] scripts [list ::spicetracesurfer::gui::commands::Call $session RunCursorScript]]
        set id [dict getdef $opts id {}]
        switch -- $action {
            list {
                return [$registry ids $kind]
            }
            info {
                return [$registry get $kind $id]
            }
            edit {
                return [Call $session EditCursorScript $window $registry $kind $id]
            }
            refresh {
                return [$registry refresh]
            }
            remove {
                $registry remove $kind $id
                return
            }
            add - configure {
                set changes [dict remove $opts action plot id]
                if {![dict size $changes]} {
                    error {Supply at least one script option}
                }
                if {$action eq {configure}} {
                    $registry get $kind $id
                }
                return [$registry put $kind $id $changes]
            }
        }
    }
    proc Table {session args} {
        # Inspect or control the measurement sheets. Use panel show {Cursor measurements} to reveal them.
        #  operation - Page, measurement or viewport operation.
        #  plot - Plot title for operations addressing a page.
        # Synopsis: tabs|current
        #           select|copy plot
        #           values plot ?-complexformat string|list?
        #           cell plot column row ?-complexformat string|list?
        #           move plot before|after other
        #           tabscroll left|right
        #           view plot x|y ?moveto fraction|scroll count units|pages?
        set spec {
            {action -enum {tabs current select values cell copy move tabscroll view} -help {Table operation}}
        }
        set op [lindex $args 0]
        if {$op ni {tabs current tabscroll -help}} {
            lappend spec {plot -help {Plot title}}
        }
        switch -- $op {
            cell {
                lappend spec {column -help {Cursor or pair ID}} {row -help {Measurement key}}
            }
            move {
                lappend spec {where -enum {before after} -help {Placement}} {other -help {Reference plot}}
            }
            tabscroll {
                lappend spec {direction -enum {left right} -help {Tab scroll direction}}
            }
            view {
                lappend spec {axis -enum {x y} -help {Scroll direction}}\
                        {operation -optional -enum {moveto scroll} -help {Viewport operation}}\
                        {amount -optional -type double -help {Fraction or signed count}}\
                        {units -optional -enum {units pages} -help {Distance unit}}
            }
        }
        if {$op in {values cell}} {
            lappend spec {-complexformat= -enum {string list} -default string -help {Plotted complex value format}}
        }
        set opts [Parse {cursor table} {Manage plot measurement tabs and read full precision values} $spec $args]
        set table [Widget $session cursorTable]
        if {$op eq {cell}} {
            return [$table perform cell [dict get $opts plot] [dict get $opts column] [dict get $opts row]\
                            [dict get $opts complexformat]]
        }
        if {$op eq {values}} {
            return [$table perform values [dict get $opts plot] [dict get $opts complexformat]]
        }
        if {$op eq {view}} {
            return [$table perform view [dict get $opts plot] [dict get $opts axis] {*}[ScrollArguments $opts]]
        }
        return [$table perform {*}$args]
    }
    proc Pair {session args} {
        # Manage directed pairs and query their measurements. Deltas are destination minus origin.
        #  operation - add, list, info, configure, reset, values, value, rename, reverse or remove.
        #  plot - Plot title.
        #  -labelposition side - Use top or bottom for vertical and chart pairs, left or right for horizontal
        #    pairs, hidden for no box or inherit for the global preference.
        #
        # Synopsis: add plot from to ?-labelposition side?
        #           configure plot pair ?-labelposition ?side??
        #           reset plot pair
        #           list plot
        #           info|values|reverse|remove plot pair
        #           value plot pair field
        #           rename plot pair name
        set spec {
            {operation -enum {add list info configure reset values value rename reverse remove} -help {Pair operation}}
            {plot -help {Plot title}}
        }
        set position {-labelposition= -enum {inherit hidden top bottom left right}\
                              -help {Pair label edge, hidden or inherit}}
        set query {}
        switch -- [lindex $args 0] {
            list {}
            add {
                lappend spec {from -help {Origin cursor}} {to -help {Destination cursor}} $position
            }
            configure {
                lappend spec {id -help {Pair ID}} $position
                set query [ConfigurationQuery {cursor pair} $args]
                if {[llength $query] == 2} {
                    if {[lindex $query 1] ne {-labelposition}} {
                        return -code error "Unknown pair option '[lindex $query 1]'"
                    }
                    set args [lindex $query 0]
                }
            }
            default {
                lappend spec {id -help {Pair ID}}
                switch -- [lindex $args 0] {
                    value {
                        lappend spec {field -help {Measurement field}}
                    }
                    rename {
                        lappend spec {name -help {Display name}}
                    }
                }
            }
        }
        set opts [Parse {cursor pair} {Manage directed pairs. Use add plot from to or list plot} $spec $args]
        set manager [Manager $session $opts]
        set operation [dict get $opts operation]
        switch -- $operation {
            add {
                return [$manager pair add [dict get $opts from] [dict get $opts to]\
                                [dict getdef $opts labelposition inherit]]
            }
            configure -
            reset {
                set id [dict get $opts id]
                if {[llength $query]} {
                    set state [$manager pair info $id]
                    if {[llength $query] == 2} {
                        return [dict get $state labelposition]
                    }
                } else {
                    set state [$manager pair $operation $id [dict getdef $opts labelposition inherit]]
                }
                return [dict create labelposition [dict get $state labelposition]]
            }
            default {
                return [$manager pair $operation {*}[lrange $args 2 end]]
            }
        }
    }
}
