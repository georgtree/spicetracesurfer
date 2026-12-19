# Session commands for the embedded console. Each ensemble has one hidden session parameter.
namespace eval ::spicetracesurfer::gui::commands {
    variable Groups {session prefs data rawplot trace tab panel plot track element axis view}

    proc Install {session} {
        # Check every name before installing any aliases.
        variable Groups
        foreach group $Groups {
            if {[info commands ::app::$group] ne {}} {
                error "Application command '$group' already exists"
            }
        }
        foreach group $Groups {
            interp alias {} ::app::$group {} [namespace current]::Invoke [namespace current]::$group $session
        }
    }

    proc Uninstall {session} {
        # Remove only aliases that still belong to this session.
        variable Groups
        foreach group $Groups {
            set prefix [list [namespace current]::Invoke [namespace current]::$group $session]
            if {[interp alias {} ::app::$group] eq $prefix} {
                interp alias {} ::app::$group {}
            }
        }
    }

    proc Invoke {ensemble session {operation -help} args} {
        # A bare group requests help. Tcl resolves the operation using the ensemble map.
        tailcall $ensemble $session $operation {*}$args
    }

    proc Operations {group} {
        # Use the live map as the only list of public operations.
        variable Groups
        if {$group ni $Groups} {
            error "Unknown command group '$group'"
        }
        set map [namespace ensemble configure [namespace current]::$group -map]
        return [dict keys [dict remove $map -help]]
    }

    proc Help {group session args} {
        # Print valid operations and the syntax for requesting detailed help.
        set choices [Operations $group]
        argparse -exact -synopsiscmd $group -help "Use $group operation -help for details" [list \
                [list operation -enum $choices -help {Operation to perform}]] {-help}
    }

    proc Parse {command description spec argv} {
        # Tailcall keeps argparse's help return in the operation procedure, before any GUI action.
        if {$argv eq {-help}} {
            tailcall argparse -inline -exact -pfirst -synopsiscmd $command -help $description $spec $argv
        }
        if {$argv eq {-- -help}} {
            set argv {-help}
        }
        return [argparse -inline -exact -pfirst $spec $argv]
    }

    proc Widget {session key} {
        # Resolve a session widget at the time of the call.
        namespace upvar [info object namespace $session] WidgetsPaths widgets
        return $widgets($key)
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
        set result {}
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
            error "Unknown $kind '$key'"
        }
        return [dict get $records $key]
    }

    proc Properties {object keys} {
        # Read the explicitly exposed scalar properties.
        set result {}
        foreach key $keys {
            dict set result $key [$object configure -$key]
        }
        return $result
    }

    proc TracePath {trace} {
        # Build a list from live owners, independently of the displayed label.
        if {$trace eq {}} {
            return {}
        }
        set path [list [[$trace configure -source] configure -name]]
        set raw [$trace configure -rawplot]
        if {$raw ne {}} {
            lappend path [$raw configure -name]
        }
        return [linsert $path end [$trace configure -name]]
    }

    proc Tabs {manager} {
        # Resolve page paths by title in notebook order.
        set tabs {}
        foreach page [$manager tabs] {
            dict set tabs [$manager tabtitle $page] $page
        }
        return $tabs
    }

    proc Graphs {panel} {
        # Flatten the panel's ordered destination records using unique plot titles.
        set result {}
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
            error {Level must be nonnegative}
        }
        for {set i 0} {$i < $level} {incr i} {
            set id [$manager parent $id]
            if {$id eq {}} {
                error {No enclosing split at this level}
            }
        }
        return $id
    }

    proc Docked {records title} {
        # Require a docked reference for relative placement.
        set record [Lookup $records $title pane]
        if {[dict get $record state] ne {docked}} {
            error "Pane '$title' must be docked"
        }
        return [dict get $record id]
    }

    proc LayoutTree {manager node} {
        # Expose the split tree without transient widget names or splitlayout IDs.
        if {$node eq {}} {
            return {}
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
        set sources {}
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
            error {Expected a list of source, optional RAW plot and trace}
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
        set records {}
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
                error {Create a tab first}
            }
        }
        set target [Ancestor $manager $leaf [dict get $opts level]]
        set side [dict get $opts side]
        set item [Call $panel PaneChoice [dict get $opts type]]
        set new [Call $manager AddAt $leaf $target $side $item]
        if {$new eq {}} {
            error {This pane placement is unavailable}
        }
        return [$manager header $new -title]
    }
}

namespace eval ::spicetracesurfer::gui::commands::session {
    namespace path [namespace parent]
    namespace ensemble create -parameters {session} -prefixes false -map {
        commands      Commands
        close         Close
        -help         {::spicetracesurfer::gui::commands::Help session}
    }

    proc Commands {session args} {
        # List groups or the operations in one group.
        set opts [Parse {session commands} {List groups or the operations in one group} {
            {-group= -help {Command group}}
        } $args]
        if {[dict exists $opts group]} {
            return [Operations [dict get $opts group]]
        }
        return $::spicetracesurfer::gui::commands::Groups
    }

    proc Close {session args} {
        # Close the application.
        Parse {session close} {Close the application} {} $args
        $session destroy
        return
    }
}

namespace eval ::spicetracesurfer::gui::commands::prefs {
    namespace path [namespace parent]
    namespace ensemble create -parameters {session} -prefixes false -map {
        get           Get
        set           Set
        reset         Reset
        show          Show
        -help         {::spicetracesurfer::gui::commands::Help prefs}
    }

    proc Get {session args} {
        # Read all preferences or one key.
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
        set class ::spicetracesurfer::gui::Session
        set fields [$class preferenceFields [$class preferenceSpec]]
        set options {}
        foreach option [$class preferenceArguments $fields] key [dict keys $fields] {
            lappend options [linsert $option end -help [dict get $fields $key label]]
        }
        set opts [Parse {prefs set} {Apply one or more session preferences} $options $args]
        if {![dict size $opts]} {
            error {Supply at least one preference}
        }
        return [$session preferences {*}[Switches $opts]]
    }

    proc Reset {session args} {
        # Restore the application defaults.
        Parse {prefs reset} {Restore the application defaults} {} $args
        $session resetPreferences
        return [$session preferences]
    }

    proc Show {session args} {
        # Open the preferences window.
        Parse {prefs show} {Open the preferences window} {} $args
        $session showPreferences
        return
    }
}

namespace eval ::spicetracesurfer::gui::commands::data {
    namespace path [namespace parent]
    namespace ensemble create -parameters {session} -prefixes false -map {
        list          List
        open          Open
        info          Info
        rename        Rename
        expand        Expand
        collapse      Collapse
        -help         {::spicetracesurfer::gui::commands::Help data}
    }

    proc Branches {session op opts} {
        # Apply a fold request to the full tree or to one branch.
        set tree [Widget $session dataPanel]
        if {![dict exists $opts path]} {
            $tree ${op}All
            return
        }
        set path [dict get $opts path]
        if {[llength $path] ni {1 2}} {
            error {Expected a source and optional RAW plot}
        }
        set owner [Lookup [Sources $session] [lindex $path 0] source]
        if {[llength $path] == 2} {
            set owner [Lookup [$owner getRawPlots] [lindex $path 1] {RAW plot}]
        }
        $tree treeview item $owner -open [expr {$op eq {expand}}]
        Call $tree SyncFoldButton
        return
    }

    proc List {session args} {
        # List registered sources in opening order.
        Parse {data list} {List registered sources in opening order} {} $args
        return [dict keys [Sources $session]]
    }

    proc Open {session args} {
        # Open a file or select its existing source and return the source name.
        set opts [Parse {data open} {Open a file or select its existing source and return the source name} {
            {path -help {File to read}}
            {-type= -enum {raw csv} -help {Defaults to raw for .raw and csv otherwise}}
        } $args]
        set file [dict get $opts path]
        set type [expr {[string tolower [file extension $file]] eq {.raw} ? {raw} : {csv}}]
        set source [Call $session OpenFileSource $file [dict getdef $opts type $type]]
        return [$source configure -name]
    }

    proc Info {session args} {
        # Read source properties.
        set opts [Parse {data info} {Read source properties} {
            {source -help {Source name}}
        } $args]
        set owner [Owner $session $opts]
        set result [Properties $owner {name type}]
        if {[dict get $result type] eq {file}} {
            set result [dict merge $result [Properties $owner {filepath filetype}]]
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

    proc Rename {session args} {
        # Rename a source and refresh plotted labels.
        set opts [Parse {data rename} {Rename a source and refresh plotted labels} {
            {source -help {Current source name}}
            {name -help {New unique name}}
        } $args]
        set owner [Owner $session $opts]
        Call $session CommitSourceName $owner [dict get $opts name]
        return [$owner configure -name]
    }

    proc Expand {session args} {
        # Expand all branches or one source or RAW plot.
        set opts [Parse {data expand} {expand all branches or one source or RAW plot} {
            {-path= -type list -help {List of source and optional RAW plot}}
        } $args]
        Branches $session expand $opts
    }

    proc Collapse {session args} {
        # Collapse all branches or one source or RAW plot.
        set opts [Parse {data collapse} {collapse all branches or one source or RAW plot} {
            {-path= -type list -help {List of source and optional RAW plot}}
        } $args]
        Branches $session collapse $opts
    }
}

namespace eval ::spicetracesurfer::gui::commands::rawplot {
    namespace path [namespace parent]
    namespace ensemble create -parameters {session} -prefixes false -map {
        list          List
        info          Info
        -help         {::spicetracesurfer::gui::commands::Help rawplot}
    }

    proc List {session args} {
        # List RAW plots in a source.
        set opts [Parse {rawplot list} {List RAW plots in a source} {
            {source -help {Source name}}
        } $args]
        set owner [Owner $session $opts]
        return [dict keys [$owner getRawPlots]]
    }

    proc Info {session args} {
        # Read RAW plot metadata.
        set opts [Parse {rawplot info} {Read RAW plot metadata} {
            {source -help {Source name}}
            {rawplot -help {RAW plot name}}
        } $args]
        return [Properties [Owner $session $opts] {name index plotname}]
    }
}

namespace eval ::spicetracesurfer::gui::commands::trace {
    namespace path [namespace parent]
    namespace ensemble create -parameters {session} -prefixes false -map {
        list          List
        info          Info
        add           Add
        -help         {::spicetracesurfer::gui::commands::Help trace}
    }

    proc List {session args} {
        # List trace names in a source or RAW plot.
        set opts [Parse {trace list} {List trace names in a source or RAW plot} {
            {source -help {Source name}}
            {-rawplot= -help {RAW plot name}}
        } $args]
        return [dict keys [[Owner $session $opts] getTraces]]
    }

    proc Info {session args} {
        # Read trace metadata without loading samples.
        set opts [Parse {trace info} {Read trace metadata without loading samples} {
            {path -type list -help {List of source, optional RAW plot and trace}}
        } $args]
        set trace [ResolveTrace $session [dict get $opts path]]
        set result [Properties $trace {name type numtype length}]
        dict set result axis [TracePath [$trace configure -axis]]
        return $result
    }

    proc Add {session args} {
        # Plot a trace against its axis and return the new element name.
        set opts [Parse {trace add} {Plot a trace against its axis and return the new element name} {
            {plot -help {Plot title}}
            {path -type list -help {List of source, optional RAW plot and trace}}
            {-track= -help {Destination track, defaults to the first}}
        } $args]
        set trace [ResolveTrace $session [dict get $opts path]]
        set panel [Widget $session plotsPanel]
        set record [Lookup [Graphs $panel] [dict get $opts plot] plot]
        set tracks [dict getdef $record tracks {}]
        set track [dict getdef $opts track [lindex $tracks 0]]
        if {[dict exists $opts track] && $track ni $tracks} {
            error "Unknown track '$track'"
        }
        if {[$trace configure -axis] eq {}} {
            error {This trace has no associated axis}
        }
        set window [dict get $record window]
        return [$panel addTrace $trace [$window subwidget graph] $track]
    }
}

namespace eval ::spicetracesurfer::gui::commands::tab {
    namespace path [namespace parent]
    namespace ensemble create -parameters {session} -prefixes false -map {
        list          List
        current       Current
        add           Add
        select        Select
        remove        Remove
        info          Info
        rename        Rename
        move          Move
        layout        Layout
        -help         {::spicetracesurfer::gui::commands::Help tab}
    }

    proc List {session args} {
        # List tab titles in display order.
        Parse {tab list} {List tab titles in display order} {} $args
        return [dict keys [Tabs [PlotLayout $session]]]
    }

    proc Current {session args} {
        # Return the selected tab title.
        Parse {tab current} {Return the selected tab title} {} $args
        set manager [PlotLayout $session]
        set page [$manager selecttab]
        if {$page eq {}} {
            return
        }
        return [$manager tabtitle $page]
    }

    proc Add {session args} {
        # Create and select a tab with an ordinary plot and return its title.
        Parse {tab add} {Create and select a tab with an ordinary plot and return its title} {} $args
        set page [Call [Widget $session plotsPanel] AddTabButton]
        return [[PlotLayout $session] tabtitle $page]
    }

    proc Select {session args} {
        # Select a tab.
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
        set opts [Parse {tab remove} {Delete a tab and its panes} {
            {tab -help {Tab title}}
        } $args]
        set manager [PlotLayout $session]
        set tabs [Tabs $manager]
        set tab [dict get $opts tab]
        set page [Lookup $tabs $tab tab]
        $manager deletetab $page
        return
    }

    proc Info {session args} {
        # Read tab properties.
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

    proc Rename {session args} {
        # Rename a tab.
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
            $manager tabtitle $page $name
            if {[$manager tabtitle $page] ne $name} {
                error {Enter a unique nonblank tab title}
            }
        }
        return $name
    }

    proc Move {session args} {
        # Reorder a tab.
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
        set opts [Parse {tab layout} {Read a tab hierarchy and split proportions} {
            {tab -help {Tab title}}
        } $args]
        set manager [PlotLayout $session]
        set tabs [Tabs $manager]
        set tab [dict get $opts tab]
        set page [Lookup $tabs $tab tab]
        set root [$manager root $page]
        if {$root eq {}} {
            return {}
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

    proc Focus {group session args} {
        # Focus a visible pane.
        set opts [Parse [list $group focus] {Focus a visible pane} [Subject $group] $args]
        lassign [Resolve $session $group $opts] manager id state
        if {$state eq {hidden}} {
            error {Show the pane before focusing it}
        }
        set page [$manager tab $id]
        if {$state eq {docked} && $page ne {}} {
            $manager selecttab $page
        }
        set frame [$manager frame $id]
        raise [winfo toplevel $frame]
        focus $frame
        return
    }

    proc Hide {group session args} {
        # Hide a pane.
        set opts [Parse [list $group hide] {Hide a pane} [Subject $group] $args]
        lassign [Resolve $session $group $opts] manager id state
        if {$state ne {hidden}} {
            $manager hide $id
        }
        return
    }

    proc Show {group session args} {
        # Restore a hidden pane.
        set opts [Parse [list $group show] {Restore a hidden pane} [Subject $group] $args]
        lassign [Resolve $session $group $opts] manager id state
        if {$state eq {hidden}} {
            $manager show $id
        }
        return
    }

    proc Undock {group session args} {
        # Float a pane in a separate window.
        set opts [Parse [list $group undock] {Float a pane in a separate window} [Subject $group {
            {-geometry= -help {Window geometry such as 640x400+80+60}}
        }] $args]
        lassign [Resolve $session $group $opts] manager id state records title
        Docked $records $title
        $manager undock $id {*}[Switches [dict remove $opts $group]]
        return
    }

    proc Dock {group session args} {
        # Dock at the remembered location or beside another pane.
        set opts [Parse [list $group dock] {Dock at the remembered location or beside another pane} [Subject $group {
            {-relative= -help {Docked destination title}}
            {-side= -enum {left right top bottom before after} -help {Destination edge, defaults to right}}
            {-level= -type integer -help {Extra levels above the destination}}
        }] $args]
        lassign [Resolve $session $group $opts] manager id state records title
        if {$state ne {floating}} {
            error {Only floating panes can be docked}
        }
        if {[dict exists $opts relative]} {
            set target [Docked $records [dict get $opts relative]]
            set target [Ancestor $manager $target [dict getdef $opts level 0]]
            $manager dock $id -[dict getdef $opts side right] $target
        } elseif {[dict exists $opts side] || [dict exists $opts level]} {
            error {Supply -relative for an explicit destination}
        } else {
            $manager dock $id
        }
        return
    }

    proc Lock {group session args} {
        # Change pane locking.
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
    namespace ensemble create -parameters {session} -prefixes false -map {
        info          Info
        focus         {::spicetracesurfer::gui::commands::pane::Focus panel}
        hide          {::spicetracesurfer::gui::commands::pane::Hide panel}
        show          {::spicetracesurfer::gui::commands::pane::Show panel}
        undock        {::spicetracesurfer::gui::commands::pane::Undock panel}
        dock          {::spicetracesurfer::gui::commands::pane::Dock panel}
        lock          {::spicetracesurfer::gui::commands::pane::Lock panel}
        swap          {::spicetracesurfer::gui::commands::pane::Swap panel}
        move          {::spicetracesurfer::gui::commands::pane::Move panel}
        proportions   {::spicetracesurfer::gui::commands::pane::Proportions panel}
        layout        Layout
        list          List
        -help         {::spicetracesurfer::gui::commands::Help panel}
    }

    proc Info {session args} {
        # Read pane properties.
        set opts [Parse {panel info} {Read pane properties} {
            {panel -help {Visible panel title}}
        } $args]
        set manager [Widget $session topLayout]
        set title [dict get $opts panel]
        return [PaneInfo $manager $title [Lookup [Panels $session $manager] $title panel]]
    }

    proc Layout {session args} {
        # Read the hierarchy and proportions of the main panels.
        Parse {panel layout} {Read the hierarchy and proportions of the main panels} {} $args
        set manager [Widget $session topLayout]
        return [LayoutTree $manager [$manager tree]]
    }

    proc List {session args} {
        # List main panel titles.
        Parse {panel list} {List main panel titles} {} $args
        set manager [Widget $session topLayout]
        return [dict keys [Panels $session $manager]]
    }
}

namespace eval ::spicetracesurfer::gui::commands::plot {
    namespace path [namespace parent]
    namespace ensemble create -parameters {session} -prefixes false -map {
        info          Info
        focus         {::spicetracesurfer::gui::commands::pane::Focus plot}
        hide          {::spicetracesurfer::gui::commands::pane::Hide plot}
        show          {::spicetracesurfer::gui::commands::pane::Show plot}
        remove        Remove
        undock        {::spicetracesurfer::gui::commands::pane::Undock plot}
        dock          {::spicetracesurfer::gui::commands::pane::Dock plot}
        lock          {::spicetracesurfer::gui::commands::pane::Lock plot}
        swap          {::spicetracesurfer::gui::commands::pane::Swap plot}
        move          {::spicetracesurfer::gui::commands::pane::Move plot}
        proportions   {::spicetracesurfer::gui::commands::pane::Proportions plot}
        list          List
        add           Add
        rename        Rename
        configure     Configure
        inherit       Inherit
        reset         Reset
        export        Export
        -help         {::spicetracesurfer::gui::commands::Help plot}
    }

    proc Info {session args} {
        # Read pane properties.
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
        return [dict merge $result [Properties $w {type inheritpreferences showplottitles showplotlegend
                                                  plotgrid tracklegendmode tracelabelformat}]]
    }

    proc Remove {session args} {
        # Delete a plot and its waveforms.
        set opts [Parse {plot remove} {Delete a plot and its waveforms} {
            {plot -help {Visible plot title}}
        } $args]
        set manager [PlotLayout $session]
        $manager remove [dict get [Graph $session $opts] id]
        return
    }

    proc List {session args} {
        # List plots in tab order followed by floating and hidden plots.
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
        set titles {}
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
        # Add a pane and return its title.
        set opts [Parse {plot add} {Add a pane and return its title} {
            {-type= -enum {graph trackgraph polar} -default graph -help {Graph type}}
            {-relative= -help {Docked plot title, defaults to the first on the selected tab}}
            {-side= -enum {left right top bottom} -default right -help {Placement edge}}
            {-level= -type integer -default 0 -help {Number of ancestors above the reference plot}}
        } $args]
        set manager [PlotLayout $session]
        set panel [Widget $session plotsPanel]
        set records [Graphs $panel]
        return [AddPlot $panel $manager $records $opts]
    }

    proc Rename {session args} {
        # Rename a plot.
        set opts [Parse {plot rename} {Rename a plot} {
            {plot -help {Plot title}}
            {name -help {New unique title}}
        } $args]
        set manager [PlotLayout $session]
        set title [dict get $opts plot]
        set id [dict get [Graph $session $opts] id]
        set name [dict get $opts name]
        if {$title ne $name} {
            $manager header $id -title $name
            if {[$manager header $id -title] ne $name} {
                error {Enter a unique nonblank plot title}
            }
        }
        return $name
    }

    proc Configure {session args} {
        # Edit local graph settings, disabling preference inheritance.
        set opts [Parse {plot configure} {Edit local graph settings, disabling preference inheritance} {
            {plot -help {Plot title}}
            {-showplottitles= -type boolean -help {Display plot title}}
            {-showplotlegend= -type boolean -help {Display legend}}
            {-plotgrid= -enum {on off default} -help {Grid visibility}}
            {-tracklegendmode= -enum {global perTrack both} -help {Track legend placement}}
            {-tracelabelformat= -enum {short plot full} -help {Waveform label format}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        dict unset opts plot
        if {![dict size $opts]} {
            error {Supply at least one plot option}
        }
        $w configure {*}[Switches $opts]
        return
    }

    proc Inherit {session args} {
        # Enable or disable following session preferences.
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
        set opts [Parse {plot reset} {Apply current defaults once} {
            {plot -help {Plot title}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        $w resetPreferences
        return
    }

    proc Export {session args} {
        # Save the plot using its current export settings.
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
        dict unset opts plot
        set file [dict get $opts file]
        set format [string tolower [file extension $file]]
        set options [Switches [dict remove $opts file]]
        switch -- $format {
            .png {
                if {[llength $options]} {
                    error {PNG snapshots use the current graph dimensions and appearance}
                }
                set image [image create photo]
                try {
                    $w graph snap $image
                    $image write $file -format png
                } finally {
                    image delete $image
                }
            }
            .ps - .eps {
                $w graph postscript output $file {*}$options
            }
            .svg - .pdf {
                $w graph [string range $format 1 end] output $file {*}$options
            }
            default {
                error {Expected .png, .ps, .eps, .svg or .pdf}
            }
        }
        return $file
    }
}

namespace eval ::spicetracesurfer::gui::commands::track {
    namespace path [namespace parent]
    namespace ensemble create -parameters {session} -prefixes false -map {
        list          List
        info          Info
        add           Add
        remove        Remove
        -help         {::spicetracesurfer::gui::commands::Help track}
    }

    proc Order {w} {
        # Require a track graph before using any track operations.
        if {[$w configure -type] ne {trackgraph}} {
            error {Tracks require a trackgraph}
        }
        return [$w graph track order]
    }

    proc List {session args} {
        # List track names.
        set opts [Parse {track list} {List track names} {
            {plot -help {Plot title}}
        } $args]
        return [Order [dict get [Graph $session $opts] window]]
    }

    proc Info {session args} {
        # Read track properties.
        set opts [Parse {track info} {Read track properties} {
            {plot -help {Plot title}}
            {track -help {track name}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set order [Order $w]
        set track [dict get $opts track]
        if {$track ni $order} {
            error "Unknown track '$track'"
        }
        return [dict create name $track yaxes [$w graph track cget $track -yaxes]]
    }

    proc Add {session args} {
        # Add a track and return its name.
        set opts [Parse {track add} {Add a track and return its name} {
            {plot -help {Track graph title}}
            {-relative= -default {} -help {Reference track, omit to append}}
            {-side= -enum {before after} -default after -help {Placement relative to the reference}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set order [Order $w]
        set anchor [dict get $opts relative]
        if {$anchor ne {} && $anchor ni $order} {
            error "Unknown track '$anchor'"
        }
        return [$w addTrack $anchor [dict get $opts side]]
    }

    proc Remove {session args} {
        # Remove a track and its plotted waveforms.
        set opts [Parse {track remove} {Remove a track and its plotted waveforms} {
            {plot -help {Track graph title}}
            {track -help {Track name}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set order [Order $w]
        set track [dict get $opts track]
        if {$track ni $order} {
            error "Unknown track '$track'"
        }
        if {![Call $w CanRemoveTrack $track]} {
            error {The last or a protected track cannot be removed}
        }
        $w removeTrack $track
        return
    }
}

namespace eval ::spicetracesurfer::gui::commands::element {
    namespace path [namespace parent]
    namespace ensemble create -parameters {session} -prefixes false -map {
        list          List
        info          Info
        selected      Selected
        clear         Clear
        select        Select
        remove        Remove
        -help         {::spicetracesurfer::gui::commands::Help element}
    }

    proc Elements {w opts} {
        # Validate all names before changing selection or deleting elements.
        set names [$w graph element names]
        set elements [dict getdef $opts elements [$w selectedElements]]
        foreach name $elements {
            if {$name ni $names} {
                error "Unknown element '$name'"
            }
        }
        return [lsort -unique $elements]
    }

    proc List {session args} {
        # List element names.
        set opts [Parse {element list} {List element names} {
            {plot -help {Plot title}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        return [$w graph element names]
    }

    proc Info {session args} {
        # Read element properties.
        set opts [Parse {element info} {Read element properties} {
            {plot -help {Plot title}}
            {element -help {element name}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set names [$w graph element names]
        set name [dict get $opts element]
        if {$name ni $names} {
            error "Unknown element '$name'"
        }
        set result [dict create name $name selected [expr {$name in [$w selectedElements]}]]
        foreach key {label pen mapx mapy} {
            dict set result $key [$w graph element cget $name -$key]
        }
        if {[$w configure -type] eq {trackgraph}} {
            dict set result track [$w graph element cget $name -track]
        }
        foreach key {xdata ydata} {
            set vector [$w graph element cget $name -$key]
            dict set result $key [TracePath [::spicetracesurfer::Trace findByVector $vector]]
        }
        return $result
    }

    proc Selected {session args} {
        # List selected elements.
        set opts [Parse {element selected} {List selected elements} {
            {plot -help {Plot title}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        return [$w selectedElements]
    }

    proc Clear {session args} {
        # Clear the selection.
        set opts [Parse {element clear} {Clear the selection} {
            {plot -help {Plot title}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        $w clearSelection
        return
    }

    proc Select {session args} {
        # Replace, extend or toggle the selection.
        set opts [Parse {element select} {Replace, extend or toggle the selection} {
            {plot -help {Plot title}}
            {elements -type list -help {List of element names}}
            {-mode= -enum {replace add toggle} -default replace -help {Selection mode}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set elements [Elements $w $opts]
        set mode [dict get $opts mode]
        if {$mode eq {replace}} {
            $w clearSelection
        }
        set selected [$w selectedElements]
        foreach name $elements {
            if {$mode eq {toggle} || $name ni $selected} {
                Call $w ToggleElementSelection $name
            }
        }
        return [$w selectedElements]
    }

    proc Remove {session args} {
        # Remove elements, defaulting to the current selection.
        set opts [Parse {element remove} {Remove elements, defaulting to the current selection} {
            {plot -help {Plot title}}
            {-elements= -type list -help {List of element names}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        Call $w DeleteElements [Elements $w $opts]
        return
    }
}

namespace eval ::spicetracesurfer::gui::commands::axis {
    namespace path [namespace parent]
    namespace ensemble create -parameters {session} -prefixes false -map {
        list          List
        info          Info
        -help         {::spicetracesurfer::gui::commands::Help axis}
    }

    proc List {session args} {
        # List axis names.
        set opts [Parse {axis list} {List axis names} {
            {plot -help {Plot title}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        return [$w graph axis names]
    }

    proc Info {session args} {
        # Read axis properties.
        set opts [Parse {axis info} {Read axis properties} {
            {plot -help {Plot title}}
            {axis -help {axis name}}
        } $args]
        set w [dict get [Graph $session $opts] window]
        set axis [dict get $opts axis]
        set result [dict create name $axis limits [$w graph axis limits $axis]]
        foreach key {title min max logscale hide} {
            dict set result $key [$w graph axis cget $axis -$key]
        }
        return $result
    }
}

namespace eval ::spicetracesurfer::gui::commands::view {
    namespace path [namespace parent]
    namespace ensemble create -parameters {session} -prefixes false -map {
        get           Get
        autoscale     Autoscale
        set           Set
        zoom          Zoom
        pan           Pan
        scale         Scale
        previous      Previous
        reset         Reset
        cancel        Cancel
        closest       Closest
        crosshairs    Crosshairs
        -help         {::spicetracesurfer::gui::commands::Help view}
    }

    proc Get {session args} {
        # Read axis ranges.
        set opts [Parse {view get} {Read axis ranges} {
            {plot -help {Plot title}}
            {-axes= -type list -help {Axis names}}
            {-track= -help {Restrict to one track}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        set switches [Switches [dict remove $opts plot]]
        return [$graphtoolbar view get {*}$switches]
    }

    proc Autoscale {session args} {
        # Fit data.
        set opts [Parse {view autoscale} {Fit data} {
            {plot -help {Plot title}}
            {-axes= -type list -help {Axis names}}
            {-track= -help {Restrict to one track}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        set switches [Switches [dict remove $opts plot]]
        return [$graphtoolbar view autoscale {*}$switches]
    }

    proc Set {session args} {
        # Restore axis ranges.
        set opts [Parse {view set} {Restore axis ranges} {
            {plot -help {Plot title}}
            {ranges -type dict -help {Dictionary returned by view get}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        return [$graphtoolbar view set [dict get $opts ranges]]
    }

    proc Zoom {session args} {
        # Zoom selected axes.
        set opts [Parse {view zoom} {Zoom selected axes} {
            {plot -help {Plot title}}
            {factor -type double -help {Below one zooms in}}
            {-axes= -type list -help {Axis names}}
            {-track= -help {Restrict to one track}}
            {-centers= -type dict -help {Center per axis}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        set switches [Switches [dict remove $opts plot factor]]
        return [$graphtoolbar view zoom [dict get $opts factor] {*}$switches]
    }

    proc Pan {session args} {
        # Pan selected axes.
        set opts [Parse {view pan} {Pan selected axes} {
            {plot -help {Plot title}}
            {dx -type double -help {Horizontal shift}}
            {dy -type double -help {Vertical shift}}
            {-axes= -type list -help {Axis names}}
            {-track= -help {Restrict to one track}}
            {-units= -enum {fraction pixels} -help {Distance units}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        set switches [Switches [dict remove $opts plot dx dy]]
        return [$graphtoolbar view pan [dict get $opts dx] [dict get $opts dy] {*}$switches]
    }

    proc Scale {session args} {
        # Change axis scale.
        set opts [Parse {view scale} {Change axis scale} {
            {plot -help {Plot title}}
            {axis -help {Axis name}}
            {mode -enum {linear log toggle} -help {Scale mode}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        return [$graphtoolbar view scale [dict get $opts axis] [dict get $opts mode]]
    }

    proc Previous {session args} {
        # Undo the previous view change.
        set opts [Parse {view previous} {Undo the previous view change} {
            {plot -help {Plot title}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        return [$graphtoolbar view previous]
    }

    proc Reset {session args} {
        # Restore the initial view.
        set opts [Parse {view reset} {Restore the initial view} {
            {plot -help {Plot title}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        return [$graphtoolbar view reset]
    }

    proc Cancel {session args} {
        # Cancel the current gesture.
        set opts [Parse {view cancel} {Cancel the current gesture} {
            {plot -help {Plot title}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        return [$graphtoolbar view cancel]
    }

    proc Closest {session args} {
        # Read or change the closest crosshair coordinate format.
        set opts [Parse {view closest} {Read or change the closest crosshair coordinate format} {
            {plot -help {Plot title}}
            {-format= -help {Format supported by the plot, for example axis or polar}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        if {[dict exists $opts format]} {
            $graphtoolbar configure -coordclosestmark [dict get $opts format]
        }
        return [$graphtoolbar configure -coordclosestmark]
    }

    proc Crosshairs {session args} {
        # Read or change the crosshair mode.
        set opts [Parse {view crosshairs} {Read or change the crosshair mode} {
            {plot -help {Plot title}}
            {-mode= -enum {current closest none disabled} -help {Crosshair mode}}
        } $args]
        set graphtoolbar [dict get [Graph $session $opts] path]
        if {[dict exists $opts mode]} {
            $graphtoolbar configure -crosshairsmode [dict get $opts mode]
        }
        return [$graphtoolbar configure -crosshairsmode]
    }
}
