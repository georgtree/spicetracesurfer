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
        search           Search             interface
        findnext         FindNext           interface
        findprevious     FindPrevious       interface
        find             Find               interface
        replace          Replace            interface
        replaceall       ReplaceAll         interface
        evaluate         Evaluate           control
    }
    proc New {session args} {
        # Start an empty script after checking for unsaved changes.
        Parse {editor new} {Start an empty script after checking for unsaved changes} {} $args
        return [[Widget $session editor] perform new]
    }
    proc Open {session args} {
        # Open a UTF-8 script or show the file picker.
        # Synopsis: ?path?
        set opts [Parse {editor open} {Open a UTF-8 script or show the file picker} {{path -optional -help {Path}}} $args]
        return [[Widget $session editor] perform open [dict getdef $opts path {}]]
    }
    proc Save {session args} {
        # Save the current document or prompt for a name.
        Parse {editor save} {Save the current document or prompt for a name} {} $args
        return [[Widget $session editor] perform save]
    }
    proc SaveAs {session args} {
        # Save to the given path or show the file picker.
        # Synopsis: ?path?
        set opts [Parse {editor saveas} {Save to the given path or show the file picker} {{path -optional -help {Path}}} $args]
        return [[Widget $session editor] perform saveas [dict getdef $opts path {}]]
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
    proc Insert {session args} {
        # Insert text at a Tk text index.
        # Synopsis: index text
        set opts [Parse {editor insert} {Insert text at a Tk text index} {{index -help {Index}} {text -help {Text}}} $args]
        return [[Widget $session editor] perform insert [dict get $opts index] [dict get $opts text]]
    }
    proc Delete {session args} {
        # Delete a range, selection or character at the cursor.
        # Synopsis: ?index? ?last?
        set opts [Parse {editor delete} {Delete a range, selection or character at the cursor} {{index -optional -help {Index}} {last -optional -help {Last}}} $args]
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
        # Synopsis: first last
        set opts [Parse {editor select} {Select a range with an exclusive end} {{first -help {First}} {last -help {Last}}} $args]
        return [[Widget $session editor] perform select [dict get $opts first] [dict get $opts last]]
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
        set opts [Parse {editor search} {Open or dismiss the search bar} {{mode -enum {find replace goto close} -help {Mode}}} $args]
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
        set opts [Parse {editor evaluate} {Run the unsaved script in the application or persistent evaluator without switching the console} {
            {target -enum {app evaluator} -help {Execution namespace}}
            {-selection -help {Run only selected text}}
        } $args]
        return [Call $session RunEditor [dict get $opts target] [dict exists $opts selection]]
    }
}
