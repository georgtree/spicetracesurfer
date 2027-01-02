oo::configurable create ::spicetracesurfer::gui::PreferencesWindow {
    classmethod _ruffClassHook {} {
        # Supply the class overview and property descriptions to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                A reusable modal editor generated from the session preference specification. The apply callback
                receives option/value pairs and must return the committed dictionary.  Pages may contain a top notebook
                of sections. Navigation never reloads the draft.  Choice controls bind [FilterCombobox] to the draft
                array. On reopening, refresh each distinct values provider once before loading the draft.
            }
        }
    }
    self method unknown {w args} {
        # Construct the megawidget for a dot-prefixed pathname and delegate other class calls.
        #  w - Requested widget pathname or unrecognised class subcommand.
        #  args - Constructor arguments or arguments forwarded to the next implementation.
        #
        # Returns: The widget pathname on successful construction or the delegated result.
        if {[string match .* $w]} {
            set instance [[self] new $w {*}$args]
            if {$instance eq {}} {
                return
            }
            return $w
        }
        next $w {*}$args
    }
    variable Subwidgets Draft Fields Providers ApplyCommand ActionCommand PreviousFocus
    constructor {args} {
        # Build a withdrawn preferences window and bind its controls to the draft.
        #  args - Window pathname followed by required `-spec` and `-applycommand` options.
        #    Optional `-storagecommand` receives save, load, import or export. Set `-globalenabled`
        #    to false to offer only import and export.
        set arguments [argparse -inline -pfirst {
            path
            {-applycommand= -required}
            {-actioncommand= -default {}}
            {-storagecommand= -default {}}
            {-globalenabled= -type boolean -default true}
            {-spec= -required}
        }]
        namespace path [linsert [namespace path] 0 ::spicetracesurfer::gui]
        set windowName [dict get $arguments path]
        set ApplyCommand [dict get $arguments applycommand]
        set ActionCommand [dict get $arguments actioncommand]
        set PreviousFocus {}
        set pages [dict get $arguments spec]
        set Fields [dict create]
        set Providers [dict create]
        set Subwidgets(window) [toplevel $windowName]
        wm withdraw $windowName
        WindowReveal prepare $windowName
        wm title $windowName Preferences
        wm transient $windowName [winfo toplevel [winfo parent $windowName]]
        wm minsize $windowName 500 350
        set Subwidgets(container) [ttk::frame $windowName.container]
        pack $Subwidgets(container) -expand 1 -fill both
        my CreateNotebook $pages
        my LoadDraft {}
        my CreateButtons [dict get $arguments storagecommand] [dict get $arguments globalenabled]
        rename ::$windowName ::$windowName.top
        rename [self] ::$windowName
        wm protocol $windowName WM_DELETE_WINDOW [namespace code {my Dismiss}]
        bind $windowName <Escape> [namespace code {my Dismiss}]
        bind $windowName <Destroy> +[namespace code {my WindowDestroyed %W}]
    }
    method show {preferences} {
        # Raise the window and take a local grab when opening it.
        #  preferences - Dictionary of preference keys and values.
        #
        # Opening a withdrawn window refreshes dynamic choices and reloads the draft. Raising an already visible
        # window preserves pending edits.
        set w $Subwidgets(window)
        if {[wm state $w] eq {withdrawn}} {
            set PreviousFocus [focus]
            my RefreshChoices
            my LoadDraft $preferences
            $w.top configure -background [ttk::style lookup TFrame -background]
            wm deiconify $w
            tkwait visibility $w
            grab set $w
        }
        raise $w
        focus $w
    }
    method hide {} {
        # Release the dialog grab, withdraw the window and restore focus if possible.
        set w $Subwidgets(window)
        if {[winfo exists $w.color]} {
            $w.color destroy
        }
        if {[info exists Subwidgets(file)] && [::ttkmenu::posted] eq "$Subwidgets(file).menu"} {
            ::ttkmenu::unpost
        }
        set input [::spicetracesurfer::gui::FilterCombobox postedIn $w]
        if {($input ne {}) && [winfo toplevel $input] eq $w} {
            $input unpost
        }
        if {[grab current $w] eq $w} {
            grab release $w
        }
        wm withdraw $w
        if {($PreviousFocus ne {}) && [winfo exists $PreviousFocus]} {
            focus $PreviousFocus
        }
    }
    method Navigation {} {
        # Compare each notebook with its own previous section, including across page changes.
        set state {}
        foreach index [lsort [array names Subwidgets choice,*]] {
            set key [string range $index 7 end]
            dict set state [list filter -$key] [$Subwidgets($index) filter]
        }
        dict set state page [my Page {}]
        foreach page [$Subwidgets(notebook) tabs] {
            if {[winfo exists $page.sections] && ([winfo class $page.sections] eq {TNotebook})} {
                dict set state [list section [winfo name $page]] [winfo name [$page.sections select]]
            }
        }
        return $state
    }
    method Page {name} {
        # Select a validated page or read the live notebook selection.
        #  name - Page name or empty for a query.
        set book $Subwidgets(notebook)
        if {$name ne {}} {
            $book select $book.$name
        }
        return [winfo name [$book select]]
    }
    method Section {name} {
        # Query or select a top tab on the current page.
        #  name - Section identifier or empty for a query.
        set page [$Subwidgets(notebook) select]
        set book $page.sections
        if {![winfo exists $book] || ([winfo class $book] ne {TNotebook})} {
            if {$name ne {}} {
                return -code error {The selected preference page has no sections}
            }
            return {}
        }
        if {$name ne {}} {
            if {"$book.$name" ni [$book tabs]} {
                return -code error "Unknown preference section '$name'"
            }
            $book select $book.$name
        }
        return [winfo name [$book select]]
    }
    method FilterChoices {opts} {
        # Access the live search for an enum or provider-backed preference on any page.
        #  opts - Field switch in option, optional pattern to set or visible to list matches.
        #
        # Returns: The filter text or matching values in the original order.
        set option [dict get $opts option]
        set key [string range $option 1 end]
        if {![string match -* $option] || ![dict exists $Fields $key]} {
            return -code error "Unknown preference '$option'"
        }
        if {![info exists Subwidgets(choice,$key)]} {
            return -code error "Preference '$option' has no dropdown"
        }
        set input $Subwidgets(choice,$key)
        if {[dict exists $opts widget]} {
            return $input
        }
        if {[dict exists $opts visible]} {
            return [$input matches]
        }
        if {[dict exists $opts pattern]} {
            return [$input filter [dict get $opts pattern]]
        }
        return [$input filter]
    }
    method Draft {{changes {}}} {
        # Update only validated fields and read the same variables as the controls.
        #  changes - Optional dictionary of parsed preference values.
        #
        # Returns: The draft in specification order, including unfinished text.
        dict for {key value} $changes {
            if {[dict get $Fields $key type] eq {boolean}} {
                set value [expr {$value ? {true} : {false}}]
            }
            set Draft($key) $value
        }
        return [dict map {key field} $Fields {
            set Draft($key)
        }]
    }
    method CommitDraft {close} {
        # Submit the full draft and refresh it with the values accepted by the session.
        #  close - Withdraw the dialog after a successful submission.
        #
        # Returns: Committed preferences. Errors propagate before the window or draft changes.
        set arguments [list]
        dict for {key value} [my Draft] {
            lappend arguments -$key $value
        }
        set preferences [uplevel #0 [list {*}$ApplyCommand {*}$arguments]]
        my LoadDraft $preferences
        if {$close} {
            my hide
        }
        return $preferences
    }
    method Request {operation args} {
        # Route a preference action through the host or use the standalone window implementation.
        #  operation - Defaults or colour picker request.
        #  args - Arguments for the operation, including the option to edit for colour requests.
        if {$ActionCommand ne {}} {
            return [uplevel #0 [list {*}$ActionCommand $operation {*}$args]]
        }
        if {$operation eq {defaults}} {
            my LoadDraft {}
        } else {
            my pickColor [string range [lindex $args 0] 1 end]
        }
    }
    method Dismiss {} {
        # Hide the standalone preferences window or request dismissal through the session.
        if {$ActionCommand eq {}} {
            my hide
        } else {
            uplevel #0 [list {*}$ActionCommand hide]
        }
    }
    method Apply {close} {
        # Report button errors in the console while keeping rejected input editable.
        #  close - True for OK, false for Apply.
        try {
            if {$ActionCommand eq {}} {
                my CommitDraft $close
            } else {
                uplevel #0 [list {*}$ActionCommand [expr {$close ? {accept} : {apply}}]]
            }
        } on error {message options} {
            event generate $Subwidgets(window) <<ValidationFailed>> -data $message
            puts stderr "Invalid preferences: $message"
            return false
        }
        return true
    }
    method WindowDestroyed {w} {
        # Destroy the object when the toplevel itself receives a destruction event.
        #  w - Widget pathname received by the callback.
        if {$w eq $Subwidgets(window)} {
            my destroy
        }
    }
    method CreateNotebook {pages} {
        # Create a notebook tab for each nonempty page in specification order.
        #  pages - Ordered page triples from the session specification.
        #
        # Section identifiers belong to each page. Field names belong to the entire draft.
        set w $Subwidgets(container)
        set Subwidgets(notebook) [ttk::notebook $w.notebook -style Preferences.TNotebook]
        set changed [list event generate $Subwidgets(window) <<PreferencePageChanged>>]
        bind $Subwidgets(notebook) <<NotebookTabChanged>> $changed
        foreach {name title options} $pages {
            if {![dict size $options]} {
                continue
            }
            set frame [ttk::frame $w.notebook.$name -padding 15]
            $Subwidgets(notebook) add $frame -text $title -sticky nsew
            if {[dict exists $options sections]} {
                set book [ttk::notebook $frame.sections]
                bind $book <<NotebookTabChanged>> $changed
                pack $book -fill both -expand yes
                foreach {section label fields} [dict get $options sections] {
                    set tab [ttk::frame $book.$section -padding 10]
                    $book add $tab -text $label -sticky nsew
                    my CreateFields $tab $fields
                }
            } else {
                my CreateFields $frame $options
            }
        }
        grid $Subwidgets(notebook) -row 0 -column 0 -sticky nsew
        grid rowconfigure $w 0 -weight 1
        grid columnconfigure $w 0 -weight 1
    }
    method CreateFields {frame options} {
        # Populate a page or section with controls sharing one draft.
        #  frame - Parent of the generated controls.
        #  options - Ordered field specifications.
        grid columnconfigure $frame 1 -weight 1
        set row 0
        dict for {key field} $options {
            if {[dict exists $Fields $key]} {
                return -code error "Duplicate preference '$key'"
            }
            dict set Fields $key $field
            my CreateControl $frame $row $key $field
            incr row
        }
    }
    method CreateControl {frame row key field} {
        # Place a field editor and bind it to the corresponding draft entry.
        #  frame - Parent frame for the preference page.
        #  row - Zero-based grid row.
        #  key - Preference name without the leading dash.
        #  field - Field specification dictionary.
        #
        # Booleans use checkbuttons, integers use spinboxes and enums use filterable comboboxes. Strings with a
        # provider use a combobox. Other strings and doubles use entries so partial input can survive until
        # validation.
        set w $frame.$key
        set label [dict get $field label]
        set var [my varname Draft]($key)
        switch -exact -- [dict get $field type] {
            boolean {
                ttk::checkbutton $w -text $label -variable $var -onvalue true -offvalue false
                grid $w -row $row -column 0 -columnspan 2 -sticky w -pady 5
                return
            }
            integer {
                ttk::spinbox $w -from [dict get $field min] -to [dict getdef $field max 10000]\
                        -increment [dict getdef $field step 1] -textvariable $var
            }
            enum {
                set Subwidgets(choice,$key) [FilterCombobox $w -values [dict get $field values] -textvariable $var]
            }
            double {
                # Permit partial input such as a sign or incomplete exponent until Apply.
                ttk::entry $w -textvariable $var
            }
            string {
                if {[dict exists $field valuescommand]} {
                    set Subwidgets(choice,$key) [FilterCombobox $w -textvariable $var]
                    dict lappend Providers [dict get $field valuescommand] $w
                } elseif {[dict exists $field examples]} {
                    ttk::combobox $w -textvariable $var -values [dict get $field examples]
                } else {
                    ttk::entry $w -textvariable $var
                }
            }
            default {
                return -code error "Unknown preference type for '$key'"
            }
        }
        if {[info exists Subwidgets(choice,$key)]} {
            bind $w <<FilterChanged>> [list event generate $Subwidgets(window) <<PreferenceFilterChanged>>]
            bind $w <<FilterClearing>> [list event generate $Subwidgets(window) <<PreferencePageChanged>>]
        }
        ttk::label $frame.${key}Label -text $label
        grid $frame.${key}Label -row $row -column 0 -sticky w -pady 5 -padx {0 15}
        grid $w -row $row -column 1 -sticky ew -pady 5
        if {[dict exists $field colors]} {
            set Subwidgets(swatch,$key) [canvas $frame.${key}Swatch -width 20 -height 14 -highlightthickness 1]
            ttk::button $frame.${key}Pick -text {Choose…} -command [namespace code [list my Request pickcolor -$key]]
            grid $frame.${key}Pick -row $row -column 3 -padx {5 0}
            grid $frame.${key}Swatch -row $row -column 2 -padx {5 0}
            ::trace add variable $var write [namespace code [list my Swatch $key]]
        }
    }
    method Swatch {key args} {
        # Refresh a colour sample on edits, loads, defaults and picker acceptance.
        #  key - Draft colour preference.
        #  args - Variable trace arguments.
        set chip $Subwidgets(swatch,$key)
        if {![winfo exists $chip]} {
            return
        }
        set value $Draft($key)
        if {[dict exists $Fields $key colors $value]} {
            set value [ttk::style lookup TLabel -foreground]
        }
        if {[catch {winfo rgb $chip $value}]} {
            set value [ttk::style lookup TFrame -background]
        }
        $chip configure -background $value
    }
    method pickColor {key} {
        # Edit the draft with the same themed picker as the Inspector.
        #  key - Colour preference name without a leading dash.
        set w $Subwidgets(window)
        if {![dict exists $Fields $key colors]} {
            return -code error "Not a colour preference: $key"
        }
        if {[grab current $w] ne $w} {
            return -code error {Close the active dialog before choosing a colour}
        }
        set spec [dict create type color title [dict get $Fields $key label] initial $Draft($key) \
                policies [dict get $Fields $key colors]]
        set form [ModalDialog $w.color -spec $spec -applycommand [list set [my varname Draft]($key)]]
        $form show
    }
    method RefreshChoices {} {
        # Call each distinct provider once and share its choices among the associated controls.
        dict for {command widgets} $Providers {
            set values [uplevel #0 [list {*}$command]]
            foreach widget $widgets {
                $widget configure -values $values
            }
        }
    }
    method LoadDraft {preferences} {
        # Populate draft values, using field defaults for missing keys.
        #  preferences - Dictionary of preference keys and values.
        dict for {key field} $Fields {
            if {[dict exists $preferences $key]} {
                set Draft($key) [dict get $preferences $key]
            } else {
                set Draft($key) [Session preferenceDefault $field]
            }
        }
    }
    method PostFileMenu {} {
        # Use the shared themed presenter and let it restore the Preferences grab on dismissal.
        set button $Subwidgets(file)
        if {![winfo viewable $button] || [grab current $button] ne $Subwidgets(window)} {
            return -code error {The Preferences window must be active}
        }
        ::spicetracesurfer::gui::PresentTarget prefs $button.menu [winfo rootx $button]\
                [expr {[winfo rooty $button] + [winfo height $button]}]
    }
    method CreateButtons {storage enabled} {
        # Build the dialog actions for accepting, cancelling and applying changes.
        #  storage - Optional callback prefix for preference file operations.
        #  enabled - Whether the session has a global file.
        set w $Subwidgets(container)
        set frame [ttk::frame $w.buttons]
        ttk::button $frame.defaults -text {Restore defaults} -command [namespace code {my Request defaults}]
        pack $frame.defaults -side left -padx 4
        if {$storage ne {}} {
            set Subwidgets(file) [ttk::button $frame.file -text {File ▾} -width 7 -command [namespace code {my PostFileMenu}]]
            bind $frame.file <Down> [namespace code {my PostFileMenu}]
            set menu [menu $frame.file.menu -tearoff 0]
            $menu add command -label {Save as defaults} -command [list {*}$storage save]
            $menu add command -label {Reload saved} -command [list {*}$storage load]
            if {!$enabled} {
                $menu entryconfigure 0 -state disabled
                $menu entryconfigure 1 -state disabled
            }
            $menu add separator
            $menu add command -label {Import...} -command [list {*}$storage import]
            $menu add command -label {Export...} -command [list {*}$storage export]
            pack $frame.file -side left -padx 4
        }
        set Subwidgets(ok) [ttk::button $frame.ok -text OK -command [namespace code {my Apply true}]]
        set Subwidgets(cancel) [ttk::button $frame.cancel -text Cancel -command [namespace code {my Dismiss}]]
        set Subwidgets(apply) [ttk::button $frame.apply -text Apply -command [namespace code {my Apply false}]]
        pack $Subwidgets(apply) $Subwidgets(cancel) $Subwidgets(ok) -side right -padx 4
        grid $frame -row 1 -column 0 -sticky ew -padx 4 -pady {0 8}
    }
    destructor {
        # Remove the destruction binding and dispose of the toplevel if it still exists.
        if {[info exists Subwidgets(window)] && [winfo exists $Subwidgets(window)]} {
            bind $Subwidgets(window) <Destroy> {}
            destroy $Subwidgets(window)
        }
    }
}
