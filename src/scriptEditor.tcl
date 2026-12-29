# The editing shortcuts, find navigation and grouped undo operations draw on
# Alex Plotnikov's apave project (https://github.com/aplsimple/pave, MIT).
# See setTextBinds in apavebase.tcl, findInText in apavedialog.tcl and
# undoIn/undoOut in obbit.tcl. The editor uses Tk directly.
#
# Keep the bundled lexer private. No Tk commands run when loading the data model.
source [file join [file dirname [info script]] hl_tcl hl_tcl.tcl]

source [file join [file dirname [info script]] scriptDocument.tcl]
oo::class create ::spicetracesurfer::gui::ScriptEditor {
    classmethod _ruffClassHook {} {
        # Supply the class overview for Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                A tabbed Tcl editor with File, Edit and Evaluate menus, a search bar and a line-number gutter.
                Create the widget with `ScriptEditor .editor` and pack its frame. Supply a host command prefix
                as the second argument to route gestures through the application's command interface. Without
                a host, editing remains local and the Evaluate menu is disabled. The host selects the execution
                context and handles recording. Hiding the frame retains its buffer, undo history and selection.
                The bundled hl_tcl lexer colours the document using the current TkCon palette.
            }
        }
    }
    initialize {
        # Each section lists the label, displayed shortcut, Tk binding and public action.
        variable MenuSections
        const MenuSections {
            File {
                New Ctrl+N Control-n new
                Open... Ctrl+O Control-o open
                Save Ctrl+S Control-s save
                {Save As...} Ctrl+Shift+S Control-Shift-S saveas
                Close Ctrl+W Control-w close
            }
            Edit {
                Undo Ctrl+Z Control-z undo
                Redo Ctrl+Y Control-y redo
                - {} {} {}
                Cut Ctrl+X Control-x cut
                Copy Ctrl+C Control-c copy
                Paste Ctrl+V Control-v paste
                Delete Delete Delete delete
                {Select all} Ctrl+A Control-a selectall
                - {} {} {}
                Find... Ctrl+F Control-f {search find}
                {Find next} F3 F3 findnext
                {Find previous} Shift+F3 Shift-F3 findprevious
                Replace... Ctrl+H Control-h {search replace}
                {Go to line...} Ctrl+G Control-g {search goto}
            }
            Evaluate {
                {Evaluate script in application} F5 F5 {evaluate app}
                {Evaluate script in evaluator} Shift+F5 Shift-F5 {evaluate evaluator}
                - {} {} {}
                {Evaluate selection in application} Ctrl+Enter Control-Return {evaluate app -selection}
                {Evaluate selection in evaluator} Ctrl+Shift+Enter Control-Shift-Return {evaluate evaluator -selection}
            }
        }
    }
    variable Path Host Layout Documents Preferences Palette Writing GestureTime
    self method unknown {w args} {
        # Construct the editor at a Tk pathname or forward an unrecognised class operation.
        #  w - Widget pathname or class operation.
        #  args - Optional host callback or remaining class arguments.
        #
        # Returns: The editor pathname or delegated result.
        if {[string match .* $w]} {
            [self] new $w {*}$args
            return $w
        }
        next $w {*}$args
    }
    constructor {path {host {}}} {
        # Create an empty document, install the editor bindings and initialise its search and menu controls.
        #  path - Pathname of the new frame.
        #  host - Optional command prefix receiving an editor operation followed by its public arguments.
        set Path [ttk::frame $path]
        set Host $host
        package require splitlayout
        namespace path [linsert [namespace path] 0 ::spicetracesurfer::gui]
        set Documents {}
        set Preferences {}
        set GestureTime 0
        set Palette {}
        set Writing {}
        set ::spicetracesurfer::gui::syntax::data(commands) {evaluate {} trace {} derive {} publish {} measure {}}
        foreach group [::spicetracesurfer::gui::commands::Groups] {
            dict set ::spicetracesurfer::gui::syntax::data(commands) $group\
                    [::spicetracesurfer::gui::commands::Operations $group]
        }
        my Menus
        set Layout [::splitlayout::splitlayout $path.tabs -tabmanagement independent -taboverflow scroll\
                            -tabaddcommand [namespace code {my AddButton}]\
                            -tabrenamevalcommand [namespace code {my Validate}]]
        # Both native gestures call the layout's public methods. Guard just this instance.
        set [info object namespace $Layout]::Editor [namespace code my]
        oo::objdefine $Layout ::oo::objdefine::method deletetab {page} {
            # Ask the editor before destroying a document.
            #  page - Page requested by the close button or command.
            variable Editor
            set restore [expr {[string first [namespace tail [self]]. [focus]] == 0}]
            if {![{*}$Editor BeforeClose $page]} {
                return 0
            }
            next $page
            {*}$Editor Removed $page
            if {$restore} {
                focus [{*}$Editor subwidget text]
            }
            return 1
        }
        oo::objdefine $Layout ::oo::objdefine::method edittab {page} {
            # Only scratch documents have editable titles.
            #  page - Page requested by double-click or command.
            variable Editor
            if {[{*}$Editor Scratch $page]} {
                return [next $page]
            }
        }
        grid $path.bar -sticky ew
        grid $Layout -sticky nsew
        grid columnconfigure $path 0 -weight 1
        grid rowconfigure $path 1 -weight 1
        my Add
        bind $Layout <<SplitlayoutChanged>> +[namespace code {my Changed %d}]
        bind $Layout <<SplitlayoutTabSelected>> +[namespace code {my Focus}]
        rename ::$path ::$path.fr
        rename [self] ::$path
        bind $path <Destroy> +[list [self] destroy]
    }
    destructor {
        # Release the layout and all child documents.
        if {[winfo exists $Path]} {
            bind $Path <Destroy> {}
            destroy $Path
        }
    }
    method subwidget {name} {
        # Find a shared control or a component of the selected script.
        #  name - menubar, menu, layoutManager, text, search, lines or status.
        switch -- $name {
            menu {
                return $Path.menu
            }
            menubar {
                return $Path.bar
            }
            layoutManager {
                return $Layout
            }
            default {
                return [[my Current] subwidget $name]
            }
        }
    }
    method Menus {} {
        # Keyboard and menu gestures share one action path.
        classvariable MenuSections
        set model [menu $Path.menu -tearoff 0]
        dict for {section entries} $MenuSections {
            set m [menu $model.m$section -tearoff 0 -postcommand [namespace code [list my States $section]]]
            $model add cascade -label $section -menu $m -underline 0
            foreach {label accel event action} $entries {
                if {$label eq {-}} {
                    $m add separator
                    continue
                }
                set callback [namespace code [list my Dispatch {*}$action]]
                $m add command -label $label -accelerator $accel -command $callback
            }
        }
        if {$Host eq {}} {
            $model entryconfigure Evaluate -state disabled
        }
        ::ttkmenu::menubar $Path.bar -menu $model
    }
    method States {section} {
        # Update sensitivity just before posting.
        #  section - Menu heading. Selection, undo and redo availability come from the live text widget.
        set T [my subwidget text]
        set menu $Path.menu.m$section
        set state [expr {[$T tag ranges sel] eq {} ? {disabled} : {normal}}]
        switch $section {
            Evaluate {
                classvariable MenuSections
                foreach {label accel event action} [dict get $MenuSections $section] {
                    if {"-selection" in $action} {
                        $menu entryconfigure $label -state $state
                    }
                }
            }
            Edit {
                foreach label {Cut Copy} {$menu entryconfigure $label -state $state}
                foreach label {Undo Redo} {
                    $menu entryconfigure $label -state [expr {[$T edit can[string tolower $label]] ?\
                                                                      {normal} : {disabled}}]
                }
            }
        }
    }
    method Popup {x y} {
        # Show the Edit menu at the requested screen position.
        #  x - Horizontal root coordinate.
        #  y - Vertical root coordinate.
        my States Edit
        ::spicetracesurfer::gui::PresentMenu $Path.menu.mEdit $x $y
    }
    method Dispatch {op args} {
        # The application host reports errors through the console.
        #  op - Editor operation requested by a menu item or keyboard binding.
        #  args - Arguments forwarded to the host or the standalone editor.
        #
        # Returns: The operation result. A standalone editor ignores evaluation requests.
        if {$Host ne {}} {
            return [{*}$Host $op {*}$args]
        }
        if {$op eq {evaluate}} {
            return
        }
        return [my perform $op {*}$args]
    }
    method AddButton {layout} {
        # Route the plus button through the New action.
        #  layout - Owning splitlayout.
        my Dispatch new
    }
    method Add {{path {}}} {
        # Create a separate frame and select it only after a successful load.
        #  path - Normalized file path or empty for a new scratch document.
        classvariable MenuSections
        if {$path eq {}} {
            set title [NameGenerator nextName [my Titles] {Untitled }]
        } else {
            set title [NameGenerator fileName [my Titles] $path]
        }
        set page [$Layout addtab $title]
        set frame [$Layout frame [$Layout root $page]]
        set doc [ScriptDocument $frame.doc $Host]
        dict set Documents $page $doc
        try {
            $doc perform title $title
            if {$path ne {}} {
                $doc perform open $path
            }
            if {$Preferences ne {}} {
                $doc style $Preferences
            }
            if {$Palette ne {}} {
                $doc palette {*}$Palette
            }
            set text [$doc subwidget text]
            bind $text <ButtonPress-3> [namespace code {my Popup %X %Y}]
            dict for {section entries} $MenuSections {
                foreach {label accel event action} $entries {
                    if {$event ne {}} {
                        bind $text <$event> "[namespace code [list my Dispatch {*}$action]]\nbreak"
                    }
                }
            }
            pack $doc -fill both -expand 1
        } on error {message options} {
            $Layout deletetab $page
            return -options $options $message
        }
        $Layout selecttab $page
        return $title
    }
    method Changed {change} {
        # Keep the document status in sync with committed tab labels.
        #  change - Splitlayout change dictionary.
        if {[dict get $change operation] eq {tabtitle}} {
            [dict get $Documents [dict get $change page]] perform title [dict get $change title]
        }
    }
    method Focus {} {
        # Keep keyboard actions on the selected buffer without stealing focus from another pane.
        if {([string first $Path. [focus]] == 0) && ([$Layout titleedit] eq {})} {
            focus [my subwidget text]
        }
    }
    method Titles {{except {}}} {
        # Read titles in the current visual order, including changes made by dragging.
        #  except - Page to exclude when choosing its new title.
        return [lmap page [$Layout tabs] {
            if {$page eq $except} {
                continue
            }
            $Layout tabtitle $page
        }]
    }
    method Page {title} {
        # Resolve an exact public title to a stable page.
        #  title - Current label.
        foreach page [$Layout tabs] {
            if {[$Layout tabtitle $page] eq $title} {
                return $page
            }
        }
        return -code error "Unknown script tab \"$title\""
    }
    method Current {} {
        # Return the selected document.
        return [dict get $Documents [$Layout selecttab]]
    }
    method Scratch {page} {
        # Check whether the tab is independent of a file.
        #  page - Stable layout page.
        return [expr {[[dict get $Documents $page] perform filename] eq {}}]
    }
    method Validate {layout page old name} {
        # Validate a double-click edit or an explicit title change.
        #  layout - Owning layout.
        #  page - Stable layout page.
        #  old - Committed title.
        #  name - Proposed title.
        return [expr {($Writing eq $page) || ([my Scratch $page] && ([string trim $name] ne {}) &&\
                                                      ($name ni [my Titles $page]))}]
    }
    method FilePage {path} {
        # Find a document using the same platform rules as the source reader.
        #  path - Normalized path.
        set key [NameGenerator fileKey $path]
        dict for {page doc} $Documents {
            if {[NameGenerator fileKey [$doc perform filename]] eq $key} {
                return $page
            }
        }
        return
    }
    method Save {page path} {
        # Save a specific document without overwriting another open buffer.
        #  page - Stable layout page.
        #  path - Destination file or empty to prompt.
        set doc [dict get $Documents $page]
        if {$path eq {}} {
            set path [tk_getSaveFile -parent [winfo toplevel $Path] -defaultextension .tcl\
                              -initialfile [file tail [$doc perform filename]]\
                              -filetypes {{{Tcl scripts} {.tcl}} {{All files} *}}]
            if {$path eq {}} {
                return
            }
        }
        set path [file normalize $path]
        set other [my FilePage $path]
        if {($other ne {}) && ($other ne $page)} {
            return -code error "Script already open: $path"
        }
        $doc perform saveas $path
        if {$other eq {}} {
            set Writing $page
            try {
                $Layout canceltitle
                $Layout tabtitle $page [NameGenerator fileName [my Titles $page] $path]
            } finally {
                set Writing {}
            }
        }
        return $path
    }
    method ConfirmPage {page} {
        # Ask about unsaved changes, including when closing a background tab.
        #  page - Stable layout page.
        set doc [dict get $Documents $page]
        if {[$doc perform busy]} {return 0}
        if {![$doc modified]} {return 1}
        switch [tk_messageBox -parent [winfo toplevel $Path] -icon question -type yesnocancel -default cancel\
                        -title {Script editor} -message "Save changes to \"[$Layout tabtitle $page]\"?"] {
            yes {
                return [expr {[my Save $page [$doc perform filename]] ne {}}]
            }
            no {
                return 1
            }
            default {
                return 0
            }
        }
    }
    method confirm {} {
        # Check every tab before session shutdown. Leave all pages intact on cancellation.
        foreach page [$Layout tabs] {
            if {![my ConfirmPage $page]} {
                return 0
            }
        }
        return 1
    }
    method BeforeClose {page} {
        # Keep the layout populated even when the last document is closed.
        #  page - Page about to be removed.
        if {![my ConfirmPage $page]} {
            return 0
        }
        if {[dict size $Documents] == 1} {
            my Add
        }
        return 1
    }
    method Removed {page} {
        # Forget a document destroyed by the layout.
        #  page - Former layout page.
        dict unset Documents $page
    }
    method style {preferences} {
        # Apply editor preferences to all open and future documents.
        #  preferences - Session preferences.
        set Preferences $preferences
        dict for {page doc} $Documents {
            $doc style $preferences
        }
        $Path.bar refresh
    }
    method palette {values selection} {
        # Keep all documents consistent with TkCon.
        #  values - TkCon colour pairs.
        #  selection - Selection background.
        set Palette [list $values $selection]
        dict for {page doc} $Documents {
            $doc palette {*}$Palette
        }
    }
    method get {} {
        # Read the selected document.
        return [[my Current] get]
    }
    method modified {} {
        # Check the selected document against its save point.
        return [[my Current] modified]
    }
    method run {prefix target selection} {
        # Evaluate in the selected document and retain its error marker if the script changes tabs.
        #  prefix - Evaluation callback.
        #  target - Application or evaluator.
        #  selection - Evaluate only selected text.
        return [[my Current] run $prefix $target $selection]
    }
    method TabPoint {book page part} {
        # Locate a visible hit target using the themed notebook's own geometry.
        #  book - Tab strip widget.
        #  page - Requested page.
        #  part - Label, close element or drop side.
        set y [expr {[winfo y [$book select]] / 2}]
        set viewport [winfo parent $book]
        set start [expr {max(0, [winfo rootx $viewport] - [winfo rootx $book])}]
        set limit [expr {min([winfo width $book], $start + [winfo width $viewport])}]
        set index [$book index $page]
        if {[winfo ismapped $Layout.tabAdd]} {
            set limit [expr {min($limit, [winfo rootx $Layout.tabAdd] - [winfo rootx $book])}]
        }
        set hits [list]
        for {set x $start} {$x < $limit} {incr x} {
            if {[$book index @$x,$y] ne $index} {
                continue
            }
            if {($part in {label SplitlayoutClose}) && ([$book identify element $x $y] ne $part)} {
                continue
            }
            lappend hits $x
        }
        if {![llength $hits]} {
            return -code error {Script tab target is not visible}
        }
        set fraction [dict get {label 0.5 SplitlayoutClose 0.5 before 0.25 after 0.75} $part]
        set x [lindex $hits [expr {int($fraction * [llength $hits])}]]
        return [list -x $x -y $y]
    }
    method gesture {action args} {
        # Invoke a visible tab control without moving the system pointer.
        #  action - add, select, close, rename or move.
        #  args - Parsed titles and optional drop side.
        update idletasks
        if {![winfo viewable $Layout] || ([grab current $Layout] ne {})} {
            return -code error {Show the script editor and finish any active gesture first}
        }
        if {$action eq {add}} {
            $Layout.tabAdd invoke
            return
        }
        lassign $args title target side
        set page [my Page $title]
        if {$action eq {rename}} {
            return [my perform editname $title]
        }
        set book [winfo parent $page]
        set part [expr {$action eq {close} ? {SplitlayoutClose} : {label}}]
        set origin [my TabPoint $book $page $part]
        set end $origin
        if {$action eq {move}} {
            if {$target eq $title} {
                return
            }
            set end [my TabPoint $book [my Page $target] $side]
        }
        # Distinct timestamps keep successive commands from becoming a double-click.
        set stamp [incr GestureTime 1000]
        event generate $book <ButtonPress-1> {*}$origin -time $stamp
        try {
            if {$action eq {move}} {
                event generate $book <B1-Motion> {*}$end
            }
        } finally {
            event generate $book <ButtonRelease-1> {*}$end
        }
        return
    }
    method perform {op args} {
        # Manage tabs or dispatch an editing action to the selected document.
        #  op - Public editor operation.
        #  args - Parsed operation arguments.
        set page [$Layout selecttab]
        switch -- $op {
            tabs {
                return [my Titles]
            }
            tabscroll {
                return [$Layout tabscroll [lindex $args 0]]
            }
            current {
                return [$Layout tabtitle $page]
            }
            new {
                return [my Add]
            }
            open {
                set path [lindex $args 0]
                if {$path eq {}} {
                    set path [tk_getOpenFile -parent [winfo toplevel $Path]\
                                      -filetypes {{{Tcl scripts} {.tcl}} {{All files} *}}]
                    if {$path eq {}} {
                        return
                    }
                }
                set path [file normalize $path]
                set existing [my FilePage $path]
                if {$existing eq {}} {
                    my Add $path
                } else {
                    $Layout selecttab $existing
                }
                return $path
            }
            save {
                return [my Save $page [[my Current] perform filename]]
            }
            saveas {
                return [my Save $page [lindex $args 0]]
            }
            close {
                if {[llength $args]} {
                    set page [my Page [lindex $args 0]]
                }
                return [$Layout deletetab $page]
            }
            selecttab {
                $Layout selecttab [my Page [lindex $args 0]]
                return [my perform current]
            }
            movetab {
                lassign $args title where other
                $Layout movetab [my Page $title] $where [my Page $other]
                return [my Titles]
            }
            editname -
            rename {
                lassign $args title name
                set page [my Page $title]
                if {![my Scratch $page]} {
                    return -code error {Use Save As to rename a file-backed tab}
                }
                if {$op eq {editname}} {
                    $Layout edittab $page
                    return
                }
                if {![my Validate $Layout $page $title $name]} {
                    return -code error {Script tab names must be nonempty and unique}
                }
                $Layout canceltitle
                return [$Layout tabtitle $page $name]
            }
            default {
                return [[my Current] perform $op {*}$args]
            }
        }
    }
}
