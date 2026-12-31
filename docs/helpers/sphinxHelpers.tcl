# Ruff emits one page per runtime namespace. Split GUI classes at their
# structural index directives, keeping the original, fully qualified labels.
proc splitGui {contentVar} {
    global apiGroups
    upvar 1 $contentVar text
    set first [string first {.. _r-3a3aspicetracesurfer3a3aguiqzClasses:} $text]
    set starts [regexp -all -inline -indices -line {^\.\. index::$\n   single: (\w+)$\n\.\. index::$\n   single: spicetracesurfer::gui namespace;\1$} $text]
    if {($first < 0) || (![llength $starts])} {
        return -code error {Unexpected Ruff GUI class layout}
    }
    set blocks [dict create]
    set end [string length $text]
    foreach {name match} [lreverse $starts] {
        set start [lindex $match 0]
        if {$start > $first} {
            dict set blocks [string range $text {*}$name] [string range $text $start $end-1]
            set end $start
        }
    }
    set text [string range $text 0 $first-1]
    set pages [dict create]
    foreach {key label classes} $apiGroups {
        set page "$label\n[string repeat * [string length $label]]\n\n"
        foreach name $classes {
            append page [dict get $blocks $name] \n
            dict unset blocks $name
        }
        dict set pages api-$key $page
    }
    if {[dict size $blocks]} {
        error "Unassigned GUI classes: [dict keys $blocks]"
    }
    return $pages
}

proc buildHtml {dir base title pages output developer} {
    global here env
    set python [dict getdef [array get env] DOC_PYTHON python]
    set index "$title\n[string repeat * [string length $title]]\n\n"
    if {$developer} {
        set other {User manual <../../index.html>}
    } else {
        set other {Developer manual <developer/html/index.html>}
    }
    append index "`$other`__\n\n" [readText [file join $dir $base.rst]] \n
    set sections [dict create]
    dict for {ns spec} $pages {
        lassign $spec key label section
        set path [file join $dir $base-[string map {:: -} [string trimleft $ns :]].rst]
        set text [readText $path]
        set heading "$ns\n[string repeat * [string length $ns]]"
        if {[string first $heading $text] < 0} {
            error "Missing Ruff heading for $ns"
        }
        set text [string map [list $heading "$label\n[string repeat * [string length $label]]"] $text]
        # Docutils folds target case. Preserve both PlotWindow methods.
        set text [string map {PlotWindow3a3aAxisKey PlotWindow3a3aprivateAxisKey} $text]
        # Empty synopsis and inherited TclOO accessor entries in Ruff 3.1.
        regsub -all -line {^(   \*\*[^*]+\*\*) \*\*$} $text {\1} text
        regsub -all -line {^:(``[^\n]+``):$} $text {\1} text
        regsub -all -line {^\.\. index::\n   single: cmd::\w+ namespace;[^\n]+\n} $text {} text
        dict lappend sections $section $key
        if {$ns eq {::spicetracesurfer::gui}} {
            dict for {group body} [splitGui text] {
                writeText [file join $dir $group.rst] $body
                dict lappend sections $section $group
            }
        }
        if {!$developer} {
            set links [list]
            foreach topic [relatedTopics $key] {
                lappend links ":doc:`$topic`"
            }
            if {[llength $links]} {
                append text "\n.. seealso:: [join $links {, }]\n"
            }
        }
        writeText [file join $dir $key.rst] $text
        file delete $path
    }
    file delete [file join $dir $base.rst]
    dict for {section keys} $sections {
        append index "\n.. toctree::\n   :caption: $section\n   :maxdepth: 1\n\n"
        foreach key $keys {
            append index "   $key\n"
        }
    }
    writeText [file join $dir index.rst] $index
    file copy -force [file join $here theme manual.css] [file join $dir _static]
    set conf [file join $dir conf.py]
    writeText $conf "[readText $conf]\n[readText [file join $here theme manual.py]]"
    set site [file join [file dirname $dir] site]
    file delete -force $site
    exec -- $python -m sphinx -q -W --keep-going -E -a -b html -d [file join [file dirname $dir] doctrees]\
            $dir $site >@stdout 2>@stderr
    normalizeSite $site
    file mkdir $output
    foreach entry [glob -directory $site *] {
        set target [file join $output [file tail $entry]]
        if {[file isdirectory $entry]} {
            file delete -force $target
        }
        file rename -force $entry $target
    }
}

proc normalizeSite {site} {
    # Remove template whitespace from generated pages and the bundled RTD font.
    foreach path [glob -directory $site *.html _static/css/fonts/fontawesome-webfont.svg] {
        regsub -all -line {[ \t]+$} [readText $path] {} text
        writeText $path "[string trimright $text]\n"
    }
}
