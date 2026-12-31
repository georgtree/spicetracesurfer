# Use installed section n filenames throughout, including NAME and SEE ALSO.
proc publishMan {dir base title pages} {
    global here
    set output [file join $here man]
    file mkdir $output
    set sections [dict create]
    set entries [dict create $base [list $title $base {}]]
    dict for {ns spec} $pages {
        lassign $spec key label section
        set name $base-$key
        set source $base-[string map {:: -} [string trimleft $ns :]]
        if {$key eq {api-gui}} {
            set label {GUI procedures and classes}
        }
        dict set entries $name [list $label $source $section]
        dict lappend sections $section $name
    }
    dict for {name spec} $entries {
        lassign $spec label source section
        set body [readText [file join $dir $source.n]]
        regsub -line {^\.TH "[^"]+" n } $body ".TH \"$name\" n " body
        regsub {\.SH NAME\n[^\n]*} $body ".SH NAME\n$name \\\\- $label" body
        regsub -line {^\.SH ::[^\n]+\n} $body {} body
        # Let long URLs wrap without expanding word spacing in narrow terminals.
        regsub -all -line {^.*\[URL: https?://.*$} $body ".na\n&" body
        regsub -all -command {https?://[^\]\s]+} $body {string map {/ /\\:}} body
        regsub -all -line { \(::(cmd::\w+|dispatch|classMethods)\)$} $body {} body
        if {$name eq $base} {
            dict for {category names} $sections {
                append body "\n.SH \"[string toupper $category]\"\n"
                foreach page $names {
                    append body ".TP\n${page}(n)\n[lindex [dict get $entries $page] 0]\n"
                }
            }
            set related [list [expr {$base eq {spicetracesurfer} ? {spicetracesurfer-dev} : {spicetracesurfer}}]]
        } else {
            set related [list $base {*}[dict get $sections $section]]
            if {$base eq {spicetracesurfer}} {
                foreach topic [relatedTopics [string range $name [expr {[string length $base] + 1}] end]] {
                    lappend related $base-$topic
                }
            }
        }
        set links [list]
        foreach other [lsort -unique $related] {
            if {$other ne $name} {
                lappend links ${other}(n)
            }
        }
        append body "\n.SH SEE ALSO\n[join $links \n.br\n]\n"
        writeText [file join $output $name.n] $body
        # Retire the previous location only after publishing its replacement.
        file delete [file join $here $name.n]
    }
}
