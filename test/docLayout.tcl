# Check generated and staged manuals with the configured Tcl interpreter.
package require htmlparse
package require uri::urn

proc readPage {path} {
    set channel [open $path r]
    try {
        fconfigure $channel -encoding utf-8
        return [read $channel]
    } finally {
        close $channel
    }
}

proc collectLinks {tag slash attributes body} {
    # Sphinx emits quoted IDs, navigation links and asset references.
    global ids links
    if {$slash ne {}} {
        return
    }
    foreach {match key quote value} [regexp -all -inline {(?i)(?:^|\s)(id|href|src)=(["'])([^"']*)\2} $attributes] {
        set value [htmlparse::mapEscapes $value]
        if {[string tolower $key] eq {id}} {
            dict set ids $value 1
        } elseif {($value ne {}) && (![regexp {^([a-zA-Z][a-zA-Z0-9+.-]*:|//)} $value])} {
            lappend links $value
        }
    }
}

proc checkLinks {root pages} {
    # Resolve relative URLs from the page containing the reference.
    dict for {page data} $pages {
        set targets {}
        foreach url [dict get $data links] {
            regexp {^([^?#]*)(?:\?[^#]*)?(?:#(.*))?$} $url -> path anchor
            set target $page
            if {$path ne {}} {
                set target [file normalize [file join [file dirname $page] [uri::urn::unquote $path]]]
            }
            if {(![file isfile $target]) || ([string first "$root/" $target] != 0)} {
                error "Broken local link in $page to $url"
            }
            if {($anchor ne {}) && ([dict exists $pages $target]) &&
                    (![dict exists $pages $target ids [uri::urn::unquote $anchor]])} {
                error "Missing anchor in $page linking to $url"
            }
            dict set targets $target 1
        }
        if {[file tail $page] eq {index.html}} {
            dict for {other unused} $pages {
                set name [file tail $other]
                if {($other eq $page) || ($name in {search.html genindex.html})} {
                    continue
                }
                if {(($name eq {index.html}) || ([file dirname $page] eq [file dirname $other])) &&
                        (![dict exists $targets $other])} {
                    error "Missing navigation link from $page to $other"
                }
            }
        }
    }
}

proc checkMan {directory expected} {
    set names [glob -tails -directory $directory spicetracesurfer*.n]
    foreach file [lsort -unique $expected] {
        if {$file ni $names} {
            error "Missing section n page $file in $directory"
        }
    }
    foreach file $names {
        if {$file ni $expected} {
            error "Unexpected section n page $file in $directory"
        }
        set name [file rootname $file]
        set path [file join $directory $file]
        set text [readPage $path]
        foreach marker [list ".TH \"$name\" n " ".SH NAME\n$name " {.SH SEE ALSO}] {
            if {[string first $marker $text] < 0} {
                error "Missing $marker in $file"
            }
        }
        set related [string range $text [string last {.SH SEE ALSO} $text] end]
        foreach {match ref} [regexp -all -inline {(spicetracesurfer[\w-]*)\(n\)} $related] {
            if {($ref eq $name) || ("$ref.n" ni $names)} {
                error "Invalid reference to $ref in $file"
            }
        }
        if {[auto_execok groff] ne {}} {
            exec -- groff -Kutf8 -Tutf8 -man $path 2>@stderr
        }
    }
    puts "Checked [llength $names] section n pages."
}

lassign $argv root man
set root [file normalize $root]
if {[glob -nocomplain -directory $root spicetracesurfer*.n] ne {}} {
    error "Unexpected section n pages in HTML root $root"
}
set pages {}
set expected {}
foreach {site base forbidden} [list $root spicetracesurfer {api-*.html spicetracesurfer*.html} \
        [file join $root developer html] spicetracesurfer-dev {cmd-*.html}] {
    foreach asset {index.html objects.inv searchindex.js _static/manual.css} {
        if {[file size [file join $site $asset]] == 0} {
            error "Empty $asset in $site"
        }
    }
    if {[llength [glob -nocomplain -directory $site {*}$forbidden]]} {
        error "Unexpected reference pages in $site"
    }
    set search [readPage [file join $site searchindex.js]]
    if {[regexp -nocase {spicetracesurfer-(commandreference-public|spicetracesurfer)} $search]} {
        error "Obsolete search index in $site"
    }
    lappend expected $base.n
    foreach page [glob -directory $site *.html] {
        set links {}
        set ids {}
        htmlparse::parse -cmd collectLinks [readPage $page]
        dict set pages $page [dict create ids $ids links $links]
        set key [file rootname [file tail $page]]
        if {$key in {index search genindex}} {
            continue
        }
        # The topical GUI class pages share one section n reference.
        if {([string match api-* $key]) && ($key ni {api-model api-dispatch api-class})} {
            set key api-gui
        }
        lappend expected $base-$key.n
    }
}
checkLinks $root $pages
puts "Checked [dict size $pages] HTML pages."
checkMan $man $expected
