# The editing shortcuts, find navigation and grouped undo operations draw on
# Alex Plotnikov's apave project (https://github.com/aplsimple/pave, MIT).
# See setTextBinds in apavebase.tcl, findInText in apavedialog.tcl and
# undoIn/undoOut in obbit.tcl. The editor uses Tk directly.
#
# Keep the bundled lexer private. No Tk commands run when loading the data model.
source [file join [file dirname [info script]] hl_tcl hl_tcl.tcl]

### Script editor and shared tab controls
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
                The bundled hl_tcl lexer uses the TkCon palette in every theme.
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
    variable Path Host Layout LivePage ForcedPage Documents Preferences Palette Writing GestureTime RestoreFocus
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
    constructor {path {host {}} {saved {}}} {
        # Create the editor with its default document or a saved notebook.
        #  saved - Optional editor layout and document records.
        #  path - Pathname of the new frame.
        #  host - Optional command prefix receiving an editor operation followed by its public arguments.
        set Path [ttk::frame $path]
        set Host $host
        package require splitlayout
        namespace path [linsert [namespace path] 0 ::spicetracesurfer::gui]
        set LivePage {}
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
                            -tabclosevalcommand [namespace code {my BeforeClose}]\
                            -tabeditvalcommand [namespace code {my CanEdit}]\
                            -tabrenamevalcommand [namespace code {my Validate}]]
        grid $path.bar -sticky ew
        grid $Layout -sticky nsew
        grid columnconfigure $path 0 -weight 1
        grid rowconfigure $path 1 -weight 1
        if {$saved eq {}} {
            my Add
        } else {
            my RestoreLayout $saved
        }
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
        #  name - menubar, menu, layoutManager, recording, text, search, lines or status.
        switch -- $name {
            menu {
                return $Path.menu
            }
            recording {
                return [dict getdef $Documents $LivePage {}]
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
        set live [expr {[$Layout selecttab] eq $LivePage}]
        set writable [expr {$live ? "disabled" : "normal"}]
        set state [expr {[$T tag ranges sel] eq {} ? {disabled} : {normal}}]
        switch $section {
            File {
                $menu entryconfigure Save -state $writable
            }
            Evaluate {
                classvariable MenuSections
                foreach {label accel event action} [dict get $MenuSections $section] {
                    if {$label ne {-}} {
                        set enabled [expr {"-selection" in $action ? $state : "normal"}]
                        $menu entryconfigure $label -state [expr {$live ? "disabled" : $enabled}]
                    }
                }
            }
            Edit {
                $menu entryconfigure Copy -state $state
                $menu entryconfigure Cut -state [expr {$live ? "disabled" : $state}]
                foreach label {Paste Delete Replace...} {
                    $menu entryconfigure $label -state $writable
                }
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
    method Add {{path {}} {recording 0}} {
        # Create a separate frame and select it only after a successful load.
        #  path - Normalized file path or empty for a new scratch document.
        #  recording - Reserve a unique recording title and mark the page before selecting it.
        if {$recording} {
            set title Recording
            if {$title in [my Titles]} {
                set title [NameGenerator nextName [my Titles] {Recording }]
            }
        } elseif {$path eq {}} {
            set title [NameGenerator nextName [my Titles] {Untitled }]
        } else {
            set title [NameGenerator fileName [my Titles] $path]
        }
        set page [$Layout addtab $title]
        my Populate $page $title $path
        if {$recording} {
            set LivePage $page
        }
        $Layout selecttab $page
        return $title
    }
    method Populate {page title path} {
        # Construct a document and install the usual styles, menus and key bindings.
        #  page - New or restored notebook page.
        #  title - Existing tab label.
        #  path - Optional file to open for a new tab.
        classvariable MenuSections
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
        return $doc
    }
    method layoutSnapshot {} {
        # Save documents by stable content frame. The recording tab uses the session command list.
        set records {}
        dict for {page doc} $Documents {
            set frame [winfo parent $doc]
            if {$page eq $LivePage} {
                dict set records $frame [dict create recording true view [$doc viewSnapshot]]
            } else {
                dict set records $frame [$doc documentSnapshot]
            }
        }
        return [dict create snapshot [$Layout snapshot] documents $records]
    }
    variable PendingViews
    method restoreViews {} {
        # Apply document navigation after the recording buffer and page sizes are ready.
        if {[info exists PendingViews]} {
            dict for {doc state} $PendingViews {$doc restoreView $state}
            unset PendingViews
        }
    }
    method RestoreLayout {saved} {
        # Populate pages in restored order without selecting each one in turn.
        #  saved - Editor snapshot with one document per page.
        set map [$Layout restore [dict get $saved snapshot]]
        set records {}
        dict for {old record} [dict get $saved documents] {
            dict set records [dict get $map $old] $record
        }
        set pages [$Layout tabs]
        if {![llength $pages] || [llength $pages] != [dict size $map] || [dict size $records] != [dict size $map]} {
            error "Invalid editor page mapping"
        }
        set titles {}
        foreach page $pages {
            set frame [$Layout frame [$Layout root $page]]
            set record [dict get $records $frame]
            set title [$Layout tabtitle $page]
            if {[string trim $title] eq {} || $title in $titles} {error "Invalid editor title"}
            lappend titles $title
            set doc [my Populate $page $title {}]
            if {[dict exists $record view]} {dict set PendingViews $doc [dict get $record view]}
            if {[dict get $record recording]} {
                if {$LivePage ne {}} {error "Multiple recording tabs"}
                set LivePage $page
            } else {
                $doc restoreDocument $record
            }
        }
    }
    method Changed {change} {
        # Synchronize document state after a committed rename or close.
        #  change - Splitlayout change dictionary.
        switch -- [dict get $change operation] {
            tabtitle {
                [dict get $Documents [dict get $change page]] perform title [dict get $change title]
                event generate $Path <<ScriptTitleCommitted>> -data [list [dict get $change oldtitle] [dict get $change title]]
            }
            deletetab {
                if {[dict get $change page] eq $LivePage} {
                    set LivePage {}
                }
                dict unset Documents [dict get $change page]
                if {$RestoreFocus} {
                    focus [my subwidget text]
                }
            }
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
        return [expr {($page ne $LivePage) && [[dict get $Documents $page] perform filename] eq {}}]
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
            set initial [expr {$page eq $LivePage ? "recording.tcl" : [file tail [$doc perform filename]]}]
            set path [tk_getSaveFile -parent [winfo toplevel $Path] -defaultextension .tcl\
                              -initialfile $initial\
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
        # Only a completed Save As can turn the mirror into an independent file.
        if {$page eq $LivePage} {
            $doc detachRecording
            set LivePage {}
        }
        event generate $Path <<ScriptActivity>> -data [list Saved $path]
        return $path
    }
    method needsConfirmation {} {
        # Return true if any open document requires a save decision.
        if {![dict getdef $Preferences editorConfirmClose true]} {
            return false
        }
        foreach doc [dict values $Documents] {
            if {[$doc modified]} {
                return true
            }
        }
        return false
    }
    method ConfirmPage {page force rememberVar {saveVar {}}} {
        # Check an unsaved document, including a background tab.
        #  page - Stable layout page.
        #  force - Allow discarding edits without a question.
        #  rememberVar - Caller flag shared across all documents in one close request.
        #  saveVar - Optional caller variable for the path saved during a tab close.
        upvar 1 $rememberVar remember
        if {$saveVar ne {}} {
            upvar 1 $saveVar saved
        }
        set saved {}
        set doc [dict get $Documents $page]
        if {[$doc perform busy]} {
            return 0
        }
        if {(![$doc modified]) || $force || (![dict getdef $Preferences editorConfirmClose true])} {
            return 1
        }
        set title [$Layout tabtitle $page]
        set message "Save changes to \"$title\"?\nIf you turn off this prompt, unsaved edits will be lost on close."
        set answer [ModalDialog confirm $Path {Script editor} $message Save Discard checked]
        if {$answer eq {cancel}} {
            return 0
        }
        if {($answer eq {yes}) && ([set saved [my Save $page [$doc perform filename]]] eq {})} {
            return 0
        }
        if {$checked} {
            set remember true
        }
        return 1
    }
    method confirm {{force false}} {
        # Check every tab before shutdown. Leave all pages intact on cancellation.
        #  force - Skip save questions while checking for busy documents.
        set remember false
        foreach page [$Layout tabs] {
            if {![my ConfirmPage $page $force remember]} {
                return 0
            }
        }
        if {$remember} {
            event generate $Path <<ScriptDisableConfirmation>>
        }
        return 1
    }
    method close {force {title {}}} {
        # Close one document using the same validation as the tab close button.
        #  force - Discard changes without prompting.
        #  title - Document title, defaulting to the current document.
        # Returns: False on cancellation.
        set page [$Layout selecttab]
        if {$title ne {}} {
            set page [my Page $title]
        }
        if {$force} {
            set ForcedPage $page
        }
        try {
            $Layout deletetab $page
        } finally {
            if {$force} {
                unset ForcedPage
            }
        }
        return [expr {![dict exists $Documents $page]}]
    }
    method CanEdit {layout page} {
        # Allow inline editing only for a script without an associated file.
        #  layout - Owning splitlayout.
        #  page - Tab requested by double-click or edittab.
        return [my Scratch $page]
    }
    method BeforeClose {layout page} {
        # Keep the layout populated even when the last document is closed.
        #  layout - Owning splitlayout.
        #  page - Page about to be removed.
        set restore [expr {[string first $layout. [focus]] == 0}]
        set force [expr {([info exists ForcedPage]) && ($ForcedPage eq $page)}]
        set remember false
        set title [$layout tabtitle $page]
        if {![my ConfirmPage $page $force remember saved]} {
            return 0
        }
        event generate $Path <<ScriptClosing>> -data [list $title $saved [expr {$page ne [$layout selecttab]}]]
        if {[[dict get $Documents $page] modified]} {
            event generate $Path <<ScriptActivity>> -data [list {Discarded changes in} [$Layout tabtitle $page]]
        }
        # Closing the last ordinary script must still create the replacement scratch tab seen in replay.
        set keepLive [expr {($LivePage ne {}) && ($page ne $LivePage)}]
        if {[dict size $Documents] == 1 + $keepLive} {
            my Add
        }
        if {$remember} {
            event generate $Path <<ScriptDisableConfirmation>>
        }
        set RestoreFocus $restore
        return 1
    }
    method recording {} {
        # Return the live title or an empty string when no recording is attached.
        if {$LivePage ne {}} {
            return [$Layout tabtitle $LivePage]
        }
        return
    }
    method openRecording {} {
        # Select the existing live document or create a scratch tab for the recorder.
        if {$LivePage eq {}} {
            my Add {} 1
        } else {
            $Layout selecttab $LivePage
        }
        return [my recording]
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
    method palette {values selection {selectionFg white}} {
        # Apply the same palette to open and future documents.
        #  values - TkCon colour pairs.
        #  selection - Selection background.
        #  selectionFg - Text colour on the selection background.
        set Palette [list $values $selection $selectionFg]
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
        if {[$Layout selecttab] eq $LivePage} {
            return -code error {Use Save As before evaluating the recording tab}
        }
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
                    event generate $Path <<ScriptActivity>> -data [list Opened $path]
                } else {
                    $Layout selecttab $existing
                }
                return $path
            }
            save {
                if {$page eq $LivePage} {
                    return -code error {Use Record > Save to export or File > Save As to detach the recording tab}
                }
                return [my Save $page [[my Current] perform filename]]
            }
            saveas {
                return [my Save $page [lindex $args 0]]
            }
            close {
                return [my close false {*}$args]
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
                if {$page eq $LivePage} {
                    return -code error {Use Save As to name the recording file}
                }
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

### Individual script document
oo::class create ::spicetracesurfer::gui::ScriptDocument {
    classmethod _ruffClassHook {} {
        # Supply the class overview for Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                A single script buffer with its own file format, search controls, undo stack and lexer.
                The bundled hl_tcl lexer uses the TkCon palette in every theme.
            }
        }
    }
    variable Path T Host Title File Saved Eol Bom Font Options Status Pending LineJob Pattern Replacement MatchCase\
            Regexp Wrap Message SearchMode Busy LastMatch GoLine GutterInk RecordingStatus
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
        # Create an empty document, install the editor bindings and initialise its search controls.
        #  path - Pathname of the new frame.
        #  host - Optional command prefix receiving an editor operation followed by its public arguments.
        set Path [ttk::frame $path]
        set Host $host
        set Title Untitled
        set Pending {}
        set LineJob {}
        set Busy 0
        set File {}
        set Saved {}
        set Eol lf
        set Bom {}
        set Pattern {}
        set Replacement {}
        set LastMatch {}
        set MatchCase 0
        set Regexp 0
        set Wrap 1
        set Message {}
        set GoLine 1
        set SearchMode find
        set Font [font create {*}[font actual TkFixedFont]]
        set Options {editorTabWidth 4 editorIndent 1 editorHighlight 1 editorNumbers 1 editorCurrent 1 editorWrap 0}
        set T [text $path.text -width 1 -height 1 -font $Font -wrap none -undo 1 -maxundo 500 -exportselection 0\
                       -borderwidth 0 -highlightthickness 0 -padx 4 -yscrollcommand [namespace code {my Scroll}]\
                       -xscrollcommand [list $path.x set]]
        set GutterInk [$T cget -foreground]
        ttk::scrollbar $path.y -command [list $T yview]
        ttk::scrollbar $path.x -orient horizontal -command [list $T xview]
        canvas $path.lines -width 32 -height 1 -highlightthickness 0 -borderwidth 0
        ttk::label $path.status -textvariable [namespace which -variable Status] -anchor w -width 1
        my SearchBar
        grid $path.lines -row 1 -column 1 -sticky ns
        grid $T -row 1 -column 2 -sticky nsew
        grid $path.y -row 1 -column 3 -sticky ns
        ::spicetracesurfer::gui::GridScrollbar $path.y 3
        # Span the gutter and both possible vertical scrollbar columns without leaving a corner gap.
        grid $path.x -row 2 -column 0 -columnspan 4 -sticky ew
        grid $path.status -row 4 -column 0 -columnspan 4 -sticky ew
        grid columnconfigure $path 2 -weight 1
        grid rowconfigure $path 1 -weight 1
        bind $T <<Modified>> [namespace code {my Changed}]
        foreach ev {<KeyRelease> <ButtonRelease-1> <Configure> <Map>} {
            bind $T $ev [namespace code {my Queue}]
        }
        foreach {event action} {Return newline Tab indent Shift-Tab unindent ISO_Left_Tab unindent Control-a selectall\
                                        Control-y redo Control-Shift-Z redo} {
            bind $T <$event> "[namespace code [list my Dispatch $action]]\nbreak"
        }
        my style $Options
        rename ::$path ::$path.fr
        rename [self] ::$path
        bind $path <Destroy> +[list [self] destroy]
    }
    destructor {
        # Cancel pending display and lexer callbacks and release the frame and its private font.
        foreach id [list $Pending $LineJob] {
            if {$id ne {}} {
                after cancel $id
            }
        }
        if {[winfo exists $Path]} {
            bind $Path <Destroy> {}
            destroy $Path
        }
        font delete $Font
    }
    method subwidget {name} {
        # Return an editor component by name.
        #  name - One of `text`, `search`, `lines`, or `status`.
        #
        # Returns: Tk pathname of the requested component.
        return [dict get [dict create text $T search $Path.search lines $Path.lines status $Path.status] $name]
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
    method style {preferences} {
        # Apply fixed-font defaults and editor-specific overrides without editing the buffer.
        #  preferences - Session preferences including the editor font, tab width, wrapping and display flags.
        set Options $preferences
        set family [dict getdef $preferences editorFontFamily default]
        set size [dict getdef $preferences editorFontSize 0]
        if {$family eq {default}} {
            set family [font actual TkFixedFont -family]
        }
        if {!$size} {
            set size [font actual TkFixedFont -size]
        }
        font configure $Font -family $family -size $size
        $T configure -tabs [expr {[font measure $Font 0]*[dict get $Options editorTabWidth]}]\
                -wrap [expr {[dict get $Options editorWrap] ? "word" : "none"}]
        if {[dict get $Options editorNumbers]} {
            grid $Path.lines
        } else {
            grid remove $Path.lines
        }
        if {[dict get $Options editorWrap]} {
            grid remove $Path.x
        } else {
            grid $Path.x
        }
        my Queue 1
    }
    method palette {values selection {selectionFg white}} {
        # Reuse TkCon foreground, background, highlight and selection roles.
        #  values - TkCon colour pairs, including the background and foreground roles.
        #  selection - Background for selected text, including when focus leaves the editor.
        #  selectionFg - Text colour on the selection background.
        array set c $values
        $T configure -background $c(bg) -foreground $c(stdin) -insertbackground $c(cursor)\
                -selectbackground $selection -inactiveselectbackground $selection -selectforeground $selectionFg
        set plan9 [expr {[ttk::style theme use] in {plan9 plan9-dark}}]
        $T configure -padx [expr {$plan9 ? 2 : 4}]
        $Path.lines configure -background $c(bg)
        set GutterInk [expr {$plan9 ? $c(disabled) : $c(stdin)}]
        foreach {tag role} {tagCOM proc tagCOMTK proc tagPROC proc tagSTR prompt tagOPT stdout tagCMN disabled\
                                    tagCMN2 stderr errorLine stderr} {
            $T tag configure $tag -foreground $c($role)
        }
        $T tag configure tagVAR -background $c(var)
        $T tag configure pair -background $c(blink)
        $T tag configure current -background [ttk::style lookup TFrame -background]
        $T tag lower current
        $T tag raise sel
        my Queue
    }
    method Scroll {a b} {
        # Synchronise the vertical scrollbar and schedule a gutter refresh.
        #  a - First visible fraction reported by the text widget.
        #  b - Fraction just past the visible range.
        $Path.y set $a $b
        my Queue
    }
    method detachRecording {} {
        # Restore ordinary editing and start an empty undo history at the successful save point.
        unset RecordingStatus
        $T configure -state normal -undo 1
        $T edit reset
        my Queue
    }
    method displayRecording {script reset active mode count} {
        # Append complete commands without changing the active tab or its selection.
        #  script - Replay script fragment with a trailing newline, or empty for a status change.
        #  reset - Replace the contents on open or explicit clear.
        #  active - True while the session is recording.
        #  mode - Selected recorder mode.
        #  count - Total committed commands, including commands spanning multiple lines.
        set state [expr {$active ? "Recording · [string totitle $mode]" : "Stopped"}]
        set unit [expr {$count == 1 ? "command" : "commands"}]
        set RecordingStatus "$state · $count $unit"
        if {!$reset && $script eq {}} {
            my Queue
            return
        }
        set follow [expr {$reset || [lindex [$T yview] 1] >= 1.0}]
        $T configure -state normal -undo 0
        try {
            if {$reset} {
                $T delete 1.0 end
            }
            set line [lindex [split [$T index end-1c] .] 0]
            $T insert end $script
            $T edit modified 0
        } finally {
            $T configure -state disabled
        }
        # A pending lexer pass already reads through the current end of the document.
        if {$reset} {
            my Queue 1
        } elseif {$LineJob eq {}} {
            set LineJob [after idle [namespace code [list my Highlight $line 0]]]
        }
        if {$follow} {
            $T yview moveto 1
        }
        my Queue
    }
    method Changed {} {
        # Consume the Tk modification notification and invalidate stale search and error markers.
        #
        # The Tk flag is cleared to receive the next change. [modified] compares the buffer with the
        # saved document independently, so undoing an edit can also clear the unsaved indicator.
        if {[$T edit modified]} {
            $T edit modified 0
            $T tag remove errorLine 1.0 end
            if {[string match {Error on line *} $Message]} {
                set Message {}
            }
            set LastMatch {}
            my Queue 1
        }
    }
    method Queue {{syntax 0}} {
        # Coalesce display updates and optionally restart syntax highlighting.
        #  syntax - If true, cancel the previous lexer job and start at the first line when idle.
        if {$Pending eq {}} {
            set Pending [after idle [namespace code {my Refresh}]]
        }
        if {$syntax} {
            if {$LineJob ne {}} {
                after cancel $LineJob
            }
            set LineJob [after idle [namespace code {my Highlight 1 0}]]
        }
    }
    method Highlight {line quoted} {
        # Bound work per idle callback and carry multiline string state across chunks.
        #  line - One-based number of the next logical line.
        #  quoted - Lexer continuation state returned for the preceding line.
        set LineJob {}
        if {$line == 1} {
            ::spicetracesurfer::gui::syntax::RemoveTags $T 1.0 end
        }
        if {![dict get $Options editorHighlight]} {
            return
        }
        set last [lindex [split [$T index end-1c] .] 0]
        set stop [expr {min($last,$line+149)}]
        for {} {$line <= $stop} {incr line} {
            set quoted [::spicetracesurfer::gui::syntax::HighlightLine $T $line $quoted]
        }
        if {$line <= $last} {
            set LineJob [after 1 [namespace code [list my Highlight $line $quoted]]]
        }
    }
    method Refresh {} {
        # Use actual display line positions so wrapped lines and partial scrolling stay aligned.
        set Pending {}
        lassign [split [$T index insert] .] line col
        if {[info exists RecordingStatus]} {
            set status " $RecordingStatus    $Message"
        } else {
            set name $Title
            if {[my modified]} {
                append name *
            }
            set status " $name    Ln $line, Col [expr {$col+1}]    $Message"
        }
        if {![info exists Status] || ($Status ne $status)} {
            set Status $status
        }
        $T tag remove current 1.0 end
        if {[dict get $Options editorCurrent]} {
            $T tag add current $line.0 "$line.end +1c"
        }
        my Brackets
        set gutter $Path.lines
        if {![winfo ismapped $gutter]} {
            return
        }
        $gutter delete all
        set last [lindex [split [$T index end-1c] .] 0]
        set width [expr {max(3,[string length $last])*[font measure $Font 0]+10}]
        if {[$gutter cget -width] != $width} {
            $gutter configure -width $width
        }
        set n [lindex [split [$T index @0,0] .] 0]
        set end [lindex [split [$T index @0,[winfo height $T]] .] 0]
        for {} {$n <= $end} {incr n} {
            set box [$T dlineinfo $n.0]
            if {$box ne {}} {
                $gutter create text [expr {$width-6}] [lindex $box 1] -anchor ne -font $Font -text $n\
                        -fill $GutterInk
            }
        }
    }
    method Brackets {} {
        # Mark a matching bracket pair next to the cursor, searching at most 1024 characters.
        # Nested pairs of the same kind contribute to the depth.
        $T tag remove pair 1.0 end
        set pairs {()[]{}}
        foreach at {insert-1c insert} {
            set ch [$T get $at]
            set i [string first $ch $pairs]
            if {($i < 0) || ($ch eq {})} {
                continue
            }
            set step [expr {$i%2 ? -1 : 1}]
            set mate [string index $pairs [expr {$i+$step}]]
            set pos [$T index $at]
            set depth 1
            for {set count 0} {$count < 1024} {incr count} {
                set next [$T index "$pos + $step chars"]
                if {$next eq $pos} break
                set pos $next
                set other [$T get $pos]
                if {$other eq $ch} {
                    incr depth
                }
                if {($other eq $mate) && ([incr depth -1] == 0)} {
                    $T tag add pair $at "$at +1c" $pos "$pos +1c"
                    break
                }
            }
            break
        }
    }
    method get {} {
        # Exclude the implicit Tk newline, retaining any newline in the document.
        #
        # Returns: The complete document text, including any explicit final newline.
        return [$T get 1.0 end-1c]
    }
    method modified {} {
        # Compare the current text with the most recent open or save point.
        #
        # Returns: True for unsaved changes, even while the pane is hidden.
        return [expr {([$T cget -state] ne {disabled}) && ([my get] ne $Saved)}]
    }
    method viewSnapshot {} {
        # Capture text navigation independently of buffer ownership.
        set mode [expr {[winfo manager $Path.search] eq {} ? "close" : $SearchMode}]
        return [dict create selection [$T tag ranges sel] insert [$T index insert] mode $mode \
                search [my SearchDraft {}] x [lindex [$T xview] 0] y [lindex [$T yview] 0]]
    }
    method restoreView {state} {
        # Restore a literal search draft without searching, replacing or taking focus.
        #  state - Saved navigation for this document.
        set mode [dict get $state mode]
        if {$mode in {find replace goto}} {my ShowSearch $mode false}
        my SearchDraft [dict get $state search]
        $T mark set insert [dict get $state insert]
        $T tag remove sel 1.0 end
        foreach {first last} [dict get $state selection] {$T tag add sel $first $last}
        foreach axis {x y} {$T ${axis}view moveto [dict get $state $axis]}
        my Queue
    }
    method documentSnapshot {} {
        # Preserve the visible buffer and the last saved text for dirty-state and file checks.
        set text [my get]
        set record [dict create recording false text $text file $File insert [$T index insert] view [my viewSnapshot]]
        if {$File ne {} && $text ne $Saved} {
            dict set record saved $Saved
        }
        return $record
    }
    method restoreDocument {record} {
        # Restore text without evaluation. Reconnect a file only if its contents still match.
        #  record - Document data captured alongside the editor layout.
        set path [dict get $record file]
        set text [dict get $record text]
        # A missing or externally edited file becomes a scratch document. Save must
        # never silently overwrite the newer version with the archived text.
        if {$path ne {} && ([file pathtype $path] ne {absolute} || ![file isfile $path] ||
                [catch {my Load $path}] || $Saved ne [dict getdef $record saved $text])} {
            my Load {}
        }
        $T replace 1.0 end $text
        $T edit reset
        $T mark set insert [dict get $record insert]
        $T see insert
        my Queue 1
    }
    method Load {path} {
        # Replace the buffer and reset undo history after successfully reading a UTF-8 script.
        #  path - Source file or an empty string to start a new document.
        #
        # Returns: The normalised path, or an empty string for a new document.
        set contents {}
        set eol lf
        set bom {}
        if {$path ne {}} {
            set path [file normalize $path]
            set ch [open $path rb]
            try {
                set contents [encoding convertfrom -profile strict utf-8 [read $ch]]
            } finally {
                close $ch
            }
            if {[string index $contents 0] eq "\ufeff"} {
                set bom "\ufeff"
                set contents [string range $contents 1 end]
            }
            if {[regexp {\r\n|\r|\n} $contents ending]} {
                set eol [dict get [list "\r\n" crlf "\r" cr "\n" lf] $ending]
            }
            set contents [string map [list "\r\n" "\n" "\r" "\n"] $contents]
        }
        $T replace 1.0 end $contents
        $T mark set insert 1.0
        $T see 1.0
        $T edit reset
        $T tag remove sel 1.0 end
        set Saved $contents
        set File $path
        set Eol $eol
        set Bom $bom
        set Message {}
        set LastMatch {}
        my Queue 1
        return $File
    }
    method Save {path} {
        # Write to a temporary file in the destination directory and replace the target after closing it.
        #  path - Destination file.
        #
        # Preserve the document's line endings and optional UTF-8 byte order mark. Update the save
        # point only after the rename succeeds.
        #
        # Returns: The normalised path.
        set path [file normalize $path]
        if {[file exists $path] && ![file writable $path]} {
            return -code error "Cannot write script: $path"
        }
        if {[file isdirectory $path]} {
            return -code error "Cannot save a script to a directory: $path"
        }
        set contents [my get]
        set channel [file tempfile temp [file join [file dirname $path] .script-XXXXXX.tmp]]
        try {
            try {
                chan configure $channel -encoding utf-8 -translation $Eol
                puts -nonewline $channel $Bom$contents
            } finally {
                close $channel
            }
            if {($::tcl_platform(platform) eq {unix}) && [file exists $path]} {
                file attributes $temp -permissions [file attributes $path -permissions]
            }
            file rename -force $temp $path
        } finally {
            file delete -force $temp
        }
        $T edit separator
        set File $path
        set Saved $contents
        my Queue
        return $path
    }
    method WatchSearch {prefix} {
        # Each field is a Tk textvariable or checkbutton variable on this document.
        #  prefix - Callback for changes to search and navigation fields, or empty to stop watching.
        my variable SearchWatcher
        foreach name {Pattern Replacement MatchCase Regexp Wrap GoLine} {
            if {[info exists SearchWatcher] && ($SearchWatcher ne {})} {
                trace remove variable [my varname $name] write $SearchWatcher
            }
            if {$prefix ne {}} {
                trace add variable [my varname $name] write $prefix
            }
        }
        set SearchWatcher $prefix
    }
    method SearchDraft {options} {
        # Keep incomplete patterns and line numbers editable without starting a search.
        #  options - Dictionary of fields to update. An empty dictionary reads the current draft.
        set result [dict create]
        foreach {key name} {pattern Pattern replacement Replacement case MatchCase regexp Regexp wrap Wrap\
                                    line GoLine} {
            if {[dict exists $options $key]} {
                set $name [dict get $options $key]
            }
            dict set result $key [set $name]
        }
        return $result
    }
    method SearchBar {} {
        # Build the shared find, replace and line navigation controls and leave them hidden.
        set b [ttk::frame $Path.search]
        ttk::entry $b.query -textvariable [namespace which -variable Pattern] -width 8
        ttk::entry $b.value -textvariable [namespace which -variable Replacement] -width 8
        foreach {key label op} {prev Prev findprevious next Next findnext replace Replace replace all All replaceall} {
            ttk::button $b.$key -text $label -width [expr {max(3,[string length $label]+1)}]\
                    -command [namespace code [list my Search $op]]
        }
        ttk::frame $b.flags
        foreach {key label variable} {case {Match case} MatchCase regexp Regexp Regexp wrap Wrap Wrap} {
            ttk::checkbutton $b.flags.$key -text $label -variable [namespace which -variable $variable]
            pack $b.flags.$key -side left
        }
        ttk::button $b.close -text × -width 3 -command [namespace code {my Dispatch search close}]
        grid $b.query $b.prev $b.next $b.close -sticky ew
        grid $b.value $b.replace $b.all -sticky ew
        grid $b.flags -columnspan 4 -sticky ew
        grid columnconfigure $b 0 -weight 1
        foreach entry [list $b.query $b.value] {
            bind $entry <Escape> [namespace code {my Dispatch search close}]
            bind $entry <Return> [namespace code {my Search findnext}]
            bind $entry <Shift-Return> [namespace code {my Search findprevious}]
        }
        bind $b.value <Return> [namespace code {my Search replace}]
        grid $b -row 3 -column 0 -columnspan 4 -sticky ew
        grid remove $b
    }
    method ShowSearch {mode {takeFocus true}} {
        # Select the controls for the requested search mode and transfer keyboard focus.
        #  takeFocus - Transfer focus for interactive requests only.
        #  mode - `find`, `replace`, `goto` or `close`. Closing returns focus to the text widget.
        set b $Path.search
        set Message {}
        if {$mode eq {close}} {
            grid remove $b
            focus $T
            my Queue
            return
        }
        set SearchMode $mode
        foreach child {value replace all} {
            if {$mode eq {replace}} {
                grid $b.$child
            } else {
                grid remove $b.$child
            }
        }
        foreach child {prev flags} {
            if {$mode eq {goto}} {
                grid remove $b.$child
            } else {
                grid $b.$child
            }
        }
        if {$mode eq {goto}} {
            set GoLine [lindex [split [$T index insert] .] 0]
            set Message {Go to line}
        } elseif {[$T tag ranges sel] ne {}} {
            set Pattern [$T get sel.first sel.last]
        }
        if {$mode eq {goto}} {
            $b.query configure -textvariable [namespace which -variable GoLine]
            $b.next configure -text Go
        } else {
            $b.query configure -textvariable [namespace which -variable Pattern]
            $b.next configure -text Next
        }
        grid $b
        $b.query selection range 0 end
        if {$takeFocus} {focus $b.query}
        my Queue
    }
    method Search {op} {
        # Submit the current search bar values or navigate to the requested line.
        #  op - `findnext`, `findprevious`, `replace` or `replaceall`.
        if {$SearchMode eq {goto}} {
            my Dispatch goto $GoLine
            return
        }
        if {$Host eq {}} {
            if {$Pattern ne {}} {
                my Find $op
            }
            return
        }
        set args [list $Pattern]
        set backwards [expr {$op eq {findprevious}}]
        if {$op in {replace replaceall}} {
            lappend args $Replacement
        } else {
            set op find
        }
        lappend args -regexp $Regexp -case $MatchCase -wrap $Wrap
        if {$backwards} {
            lappend args -backwards
        }
        my Dispatch $op {*}$args
    }
    method Matches {} {
        # Collect matches using the current pattern, case and regular expression settings.
        #
        # Returns: Ordered pairs of start and exclusive end indices. An empty pattern produces no ranges.
        if {$Pattern eq {}} {
            return
        }
        set options {-all -count lengths}
        if {$Regexp} {
            lappend options -regexp
        }
        if {!$MatchCase} {
            lappend options -nocase
        }
        set starts [$T search {*}$options -- $Pattern 1.0 end-1c]
        set ranges [list]
        if {$starts ne {}} {
            foreach pos $starts length $lengths {
                lappend ranges [list $pos [$T index "$pos +$length chars"]]
            }
        }
        return $ranges
    }
    method Find {op} {
        # Navigate between matches or apply a literal replacement.
        #  op - `find`, `findnext`, `findprevious`, `replace` or `replaceall`.
        #
        # Replace All works from the last match towards the first and groups the changes for undo.
        #
        # Returns: The affected index, an empty string when no match was found, or the count for Replace All.
        set ranges [my Matches]
        set Message {}
        my Queue
        if {$op eq {replaceall}} {
            $T edit separator
            $T configure -autoseparators 0
            try {
                foreach pair [lreverse $ranges] {
                    $T replace {*}$pair $Replacement
                }
            } finally {
                $T configure -autoseparators 1
                $T edit separator
            }
            set Message "[llength $ranges] replaced"
            return [llength $ranges]
        }
        set back [expr {$op eq {findprevious}}]
        if {$back} {
            set ranges [lreverse $ranges]
        }
        set found {}
        set selected [$T tag ranges sel]
        if {($op eq {replace}) && ($selected in $ranges)} {
            set found $selected
        } else {
            set from [$T index insert]
            if {$selected ne {}} {
                set from [lindex $selected [expr {!$back}]]
            }
            foreach pair $ranges {
                lassign $pair first last
                if {($first eq $last) && ($first eq $LastMatch)} {
                    continue
                }
                if {$back ? [$T compare $last <= $from] : [$T compare $first >= $from]} {
                    set found $pair
                    break
                }
            }
            if {($found eq {}) && $Wrap} {
                set found [lindex $ranges 0]
            }
        }
        if {$found eq {}} {
            set Message {No match}
            return
        }
        lassign $found first last
        set LastMatch $first
        $T tag remove sel 1.0 end
        if {$op eq {replace}} {
            $T replace $first $last $Replacement
            $T mark set insert "$first +[string length $Replacement] chars"
        } else {
            $T tag add sel $first $last
            $T mark set insert $first
        }
        $T see $first
        return $first
    }
    method Indent {op} {
        # Insert a newline or adjust indentation using the configured tab width.
        #  op - `newline` copies leading whitespace when enabled. `indent` and `unindent` adjust
        #         selected lines as one undoable change.
        set width [dict get $Options editorTabWidth]
        set pad [string repeat { } $width]
        if {$op eq {newline}} {
            set prefix {}
            if {[dict get $Options editorIndent]} {
                set line [$T get {insert linestart} insert]
                regexp {^[ \t]*} $line prefix
                if {[string index [string trimright $line] end] eq "\{"} {
                    append prefix $pad
                }
            }
            tk::TextInsert $T "\n$prefix"
            return
        }
        set selection [$T tag ranges sel]
        if {($selection eq {}) && ($op eq {indent})} {
            set column [lindex [split [$T index insert] .] 1]
            tk::TextInsert $T [string range $pad [expr {$column%$width}] end]
            return
        }
        set first [set last [lindex [split [$T index insert] .] 0]]
        if {$selection ne {}} {
            set first [lindex [split [$T index sel.first] .] 0]
            set last [lindex [split [$T index sel.last-1c] .] 0]
        }
        $T edit separator
        $T configure -autoseparators 0
        try {
            for {set n $first} {$n <= $last} {incr n} {
                if {$op eq {indent}} {
                    $T insert $n.0 $pad
                } elseif {[regexp "^(\t| {1,$width})" [$T get $n.0 $n.end] spaces]} {
                    $T delete $n.0 "$n.0 +[string length $spaces] chars"
                }
            }
        } finally {
            $T configure -autoseparators 1
            $T edit separator
        }
        if {$selection ne {}} {
            my perform select $first.0 $last.end
        }
    }
    method run {prefix target selection} {
        # Evaluate the live buffer through a host-supplied execution prefix.
        #  prefix - Command prefix accepting the target and script text.
        #  target - `app` or `evaluator`.
        #  selection - Run only the selection when true. An empty selection then raises an error.
        #
        # Reject nested execution and mark a reported script line relative to the evaluated range.
        #
        # Returns: The script result. Tcl errors propagate with their original return options.
        if {$Busy} {
            return -code error {Cannot nest editor evaluations}
        }
        set first 1.0
        set script [my get]
        if {$selection} {
            if {[$T tag ranges sel] eq {}} {
                return -code error {Select some script text first}
            }
            set first [$T index sel.first]
            set script [$T get sel.first sel.last]
        }
        # Drain the pending change flag before marking a new runtime error.
        my Changed
        $T tag remove errorLine 1.0 end
        set Busy 1
        set Message {}
        my Queue
        try {
            return [{*}$prefix $target $script]
        } on error {message opts} {
            # namespace eval adds the script-relative location to the Tcl stack.
            set locations [regexp -all -inline {\(in namespace eval "[^"]+" script line ([0-9]+)\)}\
                    [dict get $opts -errorinfo]]
            if {[llength $locations]} {
                set offset [lindex $locations end]
                set n [expr {[lindex [split $first .] 0]+$offset-1}]
                $T tag add errorLine $n.0 $n.end
                $T tag raise errorLine
                $T tag raise sel
                $T see $n.0
                set Message "Error on line $n"
                my Queue
            }
            return -options $opts $message
        } finally {
            set Busy 0
        }
    }
    method perform {op args} {
        # Apply an editor operation. Public commands validate arguments before dispatch.
        #  op - Local document, clipboard, navigation, search or editing operation.
        #  args - Parsed arguments for the requested operation. Use [run] for evaluation.
        #
        # Returns: The requested value or the result of the edit.
        if {([$T cget -state] eq {disabled}) && ($op in {set insert splice separator delete undo redo cut paste
                indent unindent newline replace replaceall open} || ($op eq {search} && [lindex $args 0] eq {replace}))} {
            return -code error {The recording tab is read-only. Use Save As to edit a copy}
        }
        my Queue
        switch -- $op {
            open {
                return [my Load [lindex $args 0]]
            }
            saveas {
                return [my Save [lindex $args 0]]
            }
            busy {
                return $Busy
            }
            title {
                if {![llength $args]} {
                    return $Title
                }
                set Title [lindex $args 0]
            }
            modified {
                return [my modified]
            }
            filename {
                return $File
            }
            get {
                return [my get]
            }
            set {
                $T edit separator
                $T replace 1.0 end [lindex $args 0]
                $T edit separator
                $T mark set insert 1.0
                $T tag remove sel 1.0 end
                $T see insert
            }
            searchdraft {
                return [my SearchDraft [lindex $args 0]]
            }
            view {
                set axis [lindex $args 0]
                return [$T ${axis}view {*}[lrange $args 1 end]]
            }
            separator {
                $T edit separator
            }
            splice {
                $T edit separator
                $T replace {*}$args
                $T edit separator
            }
            insert {
                $T insert {*}$args
            }
            delete {
                if {[llength $args]} {
                    $T delete {*}$args
                } elseif {[$T tag ranges sel] ne {}} {
                    $T delete sel.first sel.last
                } else {
                    $T delete insert
                }
            }
            cut -
            copy -
            paste {
                event generate $T <<[string totitle $op]>>
            }
            undo -
            redo {
                if {[$T edit can$op]} {
                    $T edit $op
                }
                $T see insert
            }
            selectall {
                my perform select 1.0 end-1c
            }
            select {
                lassign $args start end
                set start [$T index $start]
                set end [$T index $end]
                set point $end
                if {[llength $args] > 2} {set point [$T index [lindex $args 2]]}
                $T tag remove sel 1.0 end
                $T tag add sel $start $end
                $T mark set insert $point
                $T see $start
            }
            selection {
                if {[$T tag ranges sel] ne {}} {
                    return [$T get sel.first sel.last]
                }
            }
            cursor {
                if {[llength $args]} {
                    $T mark set insert [lindex $args 0]
                    $T tag remove sel 1.0 end
                    $T see insert
                }
                return [$T index insert]
            }
            see {
                $T see [lindex $args 0]
            }
            goto {
                set line [lindex $args 0]
                if {($line < 1) || [$T compare $line.0 > end-1c]} {
                    return -code error {Line outside document}
                }
                my ShowSearch close
                return [my perform cursor $line.0]
            }
            search {
                my ShowSearch [lindex $args 0]
            }
            findnext -
            findprevious {
                if {$Pattern eq {}} {
                    my ShowSearch find
                    return
                }
                return [my Find $op]
            }
            find -
            replace -
            replaceall {
                lassign $args pattern value options
                if {$pattern eq {}} {
                    return -code error {Enter a search pattern}
                }
                set Pattern $pattern
                if {$op ne {find}} {
                    set Replacement $value
                }
                set MatchCase [dict getdef $options case 0]
                set Regexp [dict getdef $options regexp 0]
                set Wrap [dict getdef $options wrap 1]
                if {[dict exists $options backwards]} {
                    set op findprevious
                }
                return [my Find $op]
            }
            indent -
            unindent -
            newline {
                my Indent $op
            }
            default {
                return -code error "Unknown editor action '$op'"
            }
        }
        return
    }
}
