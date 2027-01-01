oo::class create ::spicetracesurfer::gui::FilteredList {
    classmethod _ruffClassHook {} {
        # Describe the shared selection model.
        return {
            preamble {
                Supply an ordered `-choices` dictionary of IDs to labels. The tree keeps one stable row per ID,
                including when labels repeat. `filter` changes row visibility and `visible` returns matching IDs. Set
                `-multiple true` for toggle selection or `-filter false` for a compact list without a search entry.
            }
        }
    }
    variable Frame Tree Pattern Rows Visible
    self method unknown {w args} {
        # Construct a list at a Tk pathname.
        #  w - Frame pathname or class method.
        #  args - List options.
        if {[string match .* $w]} {
            [self] new $w {*}$args
            return $w
        }
        next $w {*}$args
    }
    constructor {w args} {
        # Build a searchable tree with stable private row IDs.
        #  w - Frame pathname.
        #  args - Ordered -choices dictionary, -filter, -multiple and -height.
        argparse {
            {-choices= -required}
            {-filter= -type boolean -default true}
            {-multiple= -type boolean -default false}
            {-height= -type integer -default 7}
        }
        set Frame [ttk::frame $w]
        set Pattern {}
        set Rows [dict create]
        set Visible [dict create]
        set Tree [ttk::treeview $w.choices -columns label -show {} -height $height\
                          -selectmode [expr {$multiple ? {multiple} : {browse}}]\
                          -yscrollcommand [list $w.vertical set] -xscrollcommand [list $w.horizontal set]]
        ttk::scrollbar $w.vertical -orient vertical -command [list $Tree yview]
        ttk::scrollbar $w.horizontal -orient horizontal -command [list $Tree xview]
        grid columnconfigure $w 2 -weight 1
        grid rowconfigure $w 1 -weight 1
        if {$filter} {
            ttk::entry $w.filter -placeholder {Filter (* and ?)} -textvariable [my varname Pattern]
            grid $w.filter -row 0 -column 1 -columnspan 3 -sticky ew -pady {0 3}
            bind $w.filter <Down> [namespace code {my EnterList; break}]
            bind $w.filter <Return> [namespace code {my EnterList; break}]
            bind $w.filter <KP_Enter> [namespace code {my EnterList; break}]
        }
        grid $Tree -row 1 -column 2 -sticky nsew
        grid $w.vertical -row 1 -column 3 -sticky ns
        ::spicetracesurfer::gui::GridScrollbar $w.vertical 3 1
        grid $w.horizontal -row 2 -column 2 -sticky ew
        my replace $choices
        trace add variable [my varname Pattern] write [namespace code {my Match}]
        rename ::$w ::$w.fr
        rename [self] ::$w
        bind $w <Destroy> [list [self] destroy]
    }
    destructor {
        # Remove the filter trace before releasing the tree.
        if {[info exists Frame] && [winfo exists $Frame]} {
            trace remove variable [my varname Pattern] write [namespace code {my Match}]
            bind $Frame <Destroy> {}
            destroy $Frame
        }
    }
    method replace {choices} {
        # Replace rows in display order, resetting the old selection and search.
        #  choices - Dictionary mapping stable IDs to labels.
        dict size $choices
        $Tree delete [$Tree children {}]
        set Rows [dict create]
        set Visible [dict create]
        set Pattern {}
        set width 1
        set font [ttk::style lookup Treeview -font {} TkDefaultFont]
        dict for {id label} $choices {
            set row [$Tree insert {} end -values [list $label]]
            dict set Rows $row $id
            set width [expr {max($width, [font measure $font $label] + 16)}]
        }
        set Visible $Rows
        $Tree column label -width 240 -minwidth $width
    }
    method rows {} {
        # Return the complete mapping of tree rows to caller IDs.
        return $Rows
    }
    method visible {} {
        # Return matching IDs in display order, including duplicate labels.
        return [dict values $Visible]
    }
    method filter {args} {
        # Read or replace the search pattern. An empty string restores the full list.
        #  args - Optional case-insensitive substring or wildcard expression.
        if {[llength $args] > 1} {
            return -code error {Expected at most one pattern}
        }
        if {[llength $args]} {
            set Pattern [lindex $args 0]
        }
        return $Pattern
    }
    method Match {args} {
        # Hide unmatched rows without changing the selection or its order.
        #  args - Tk variable trace arguments.
        set glob [string map [list \\ \\\\ \[ \\\[ \] \\\]] $Pattern]
        if {([string first * $glob] < 0) && ([string first ? $glob] < 0)} {
            set glob *$glob*
        }
        set next [dict create]
        dict for {row id} $Rows {
            set match [string match -nocase $glob [$Tree set $row label]]
            if {$match != [dict exists $Visible $row]} {
                $Tree item $row -hidden [expr {!$match}]
            }
            if {$match} {
                dict set next $row $id
            }
        }
        set Visible $next
        event generate $Frame <<ListChanged>>
        if {![dict exists $Visible [$Tree focus]]} {
            $Tree focus [lindex [dict keys $Visible] 0]
        }
        if {[dict size $Visible]} {
            $Tree see [$Tree focus]
        }
    }
    method EnterList {} {
        # Move from the search entry to the focused match.
        if {[dict size $Visible]} {
            focus $Tree
            if {[$Tree cget -selectmode] eq {browse}} {
                $Tree selection set [$Tree focus]
            }
        }
    }
}
