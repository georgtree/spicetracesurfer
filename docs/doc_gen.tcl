# Usage: doc_gen.tcl user|developer|both html|nroff|both ?Ruff options?
package require ruff 3.1
package require spicetracesurfer
set here [file dirname [file normalize [info script]]]
source [file join $here helpers references.tcl]
source [file join $here user startPage.tcl]
source [file join $here helpers tableHelpers.tcl]

proc readText {path} {
    set channel [open $path r]
    try {
        fconfigure $channel -encoding utf-8
        return [read $channel]
    } finally {
        close $channel
    }
}

proc writeText {path text} {
    set channel [open $path w]
    try {
        fconfigure $channel -encoding utf-8 -translation lf
        puts -nonewline $channel $text
    } finally {
        close $channel
    }
}

proc buildManual {book format flags} {
    global here chapters commandGroups apiGroups env
    set developer [expr {$book eq {developer}}]
    set base spicetracesurfer
    set title {SpiceTraceSurfer user manual}
    set output $here
    if {$developer} {
        append base -dev
        set title {SpiceTraceSurfer developer manual}
        set intro [readText [file join $here developer index.ruff]]
        set output [file join $here developer html]
    } else {
        set intro [startPage [file dirname $here]]
    }
    set pages [dict create]
    foreach {section entries} $chapters($book) {
        foreach {key label} $entries {
            set ns ::guide::$key
            namespace eval $ns {}
            set text [readText [file join $here $book $key.ruff]]
            if {([auto_execok ditaa] eq {}) && (![dict exists $flags -diagrammer])} {
                set text [string map [list {``` -caption {Recording and replay} diagram} {```}] $text]
            }
            set ${ns}::_ruff_preamble $text
            dict set pages $ns [list $key $label $section]
        }
    }
    if {$developer} {
        foreach ns [classReference $apiGroups] {key label} {api-model {Data model API} api-gui {GUI procedures}\
                                                                    api-class {Class object methods}\
                                                                    api-dispatch {Command helpers}} {
            dict set pages $ns [list $key $label {Internal reference}]
        }
    } else {
        commandReference::prepare $commandGroups
        foreach {subject groups} $commandGroups {
            foreach group $groups {
                dict set pages ::cmd::$group [list cmd-$group "[string totitle $group] commands" "$subject commands"]
            }
        }
    }
    set options [list -title $title -product SpiceTraceSurfer -version [package provide spicetracesurfer]\
                         -copyright {George Yashin} -sortnamespaces false -pagesplit namespace -compact false\
                         -autopunctuate true -includeprivate $developer -includesource false -recurse false\
                         -diagrammer ditaa {*}$flags]
    set namespaces [dict keys $pages]
    set work [file join $here sphinx $book]
    foreach kind {html nroff} {
        if {($format ne {both}) && ($kind ne $format)} {
            continue
        }
        set dir [file join $work $kind]
        file delete -force $dir
        file mkdir $dir
        puts "Generating $book $kind"
        if {$kind eq {html}} {
            ruff::document $namespaces -format sphinx -outdir $dir -outfile $base.rst -preamble $intro {*}$options
            buildHtml $dir $base $title $pages $output $developer
        } else {
            set width [dict getdef $options -tablewidth 120]
            set saved [::spicetracesurferDoc::PreparePreambles $namespaces $width]
            try {
                ruff::document $namespaces -format nroff -outdir $dir -outfile $base.n -section n\
                        -preamble [::spicetracesurferDoc::TablesForRuff $intro $width] {*}$options
                publishMan $dir $base $title $pages
            } finally {
                ::spicetracesurferDoc::RestorePreambles $saved
            }
        }
    }
}

source [file join $here helpers sphinxHelpers.tcl]
source [file join $here helpers nroffHelpers.tcl]
set audience both
set format both
if {[lindex $argv 0] in {user developer both}} {
    lassign $argv audience format
    set argv [lrange $argv 2 end]
}
if {$format ni {html nroff both}} {
    error {Expected html, nroff or both}
}
foreach book {user developer} {
    if {($audience eq {both}) || ($audience eq $book)} {
        buildManual $book $format $argv
    }
}
