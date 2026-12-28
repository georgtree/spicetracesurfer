# Inspect direct imports without running the image or loading its libraries.
package require Tcl 9.1

namespace eval ::audit {
    proc imports {platform output} {
        # Parse GNU binutils output in the C locale.
        set names {}
        foreach line [split $output \n] {
            if {$platform eq {windows}} {
                if {[regexp -nocase {^\s*DLL Name:\s*(\S.*?)\s*$} $line -> name]} {
                    lappend names [string tolower $name]
                }
            } elseif {[regexp {\(NEEDED\)[^\[]*\[([^]]+)\]} $line -> name]} {
                lappend names $name
            }
        }
        if {![llength $names]} {
            return -code error {no direct imports found in tool output}
        }
        return [lsort -unique $names]
    }

    proc policy {platform name} {
        # System libraries are expected. Unknown imports require review.
        set base [string tolower [file tail [string map {\\ /} $name]]]
        if {[regexp {^(lib)?(cairo|pixman|winpthread|tcl[0-9.]|tk[0-9.])} $base]} {
            return forbidden
        }
        if {$platform eq {windows}} {
            if {[regexp {^(libgcc|libstdc\+\+|msys-|cygwin)} $base]} {
                return forbidden
            }
            if {[regexp {^(api-ms-win-|ext-ms-win-)} $base] || $base in {
                advapi32.dll bcrypt.dll comctl32.dll comdlg32.dll crypt32.dll d2d1.dll
                d3d11.dll dwmapi.dll dwrite.dll dxgi.dll gdi32.dll imm32.dll kernel32.dll kernelbase.dll
                msimg32.dll msvcrt.dll netapi32.dll ntdll.dll ole32.dll oleacc.dll oleaut32.dll rpcrt4.dll
                secur32.dll setupapi.dll shell32.dll shlwapi.dll ucrtbase.dll user32.dll userenv.dll
                usp10.dll uxtheme.dll version.dll windowscodecs.dll winmm.dll winspool.drv
                ws2_32.dll
            }} {
                return system
            }
        } elseif {$base eq {ld-linux-x86-64.so.2}} {
            # Ubuntu can list the glibc loader as a direct dependency of wish.
            return system
        } elseif {[regexp {^lib(.+)\.so(\.[0-9]+)*$} $base -> library] && $library in {
            c m dl rt pthread resolv z gcc_s x11 xext xrender xft xss xcb fontconfig freetype
            fribidi harfbuzz cups atk-1.0 atk-bridge-2.0 glib-2.0 gobject-2.0 gio-2.0
        }} {
            return system
        }
        return review
    }

    proc inspect {platform path label strict} {
        global env
        if {$platform eq {windows}} {
            set command [list [dict getdef [array get env OBJDUMP] OBJDUMP objdump] -p]
        } else {
            set command [list [dict getdef [array get env READELF] READELF readelf] -W -d]
        }
        try {
            set names [imports $platform [exec {*}$command $path 2>@1]]
        } on error {message} {
            return -code error "Cannot inspect $label with [lindex $command 0]: $message"
        }
        puts "$label: [join $names {, }]"
        set errors [list]
        foreach name $names {
            set status [policy $platform $name]
            if {$status eq {forbidden} || ($status eq {review} && $strict)} {
                lappend errors "$label: $status import $name"
            } elseif {$status eq {review}} {
                puts stderr "Review dependency of $label: $name"
            }
        }
        return $errors
    }

    proc check {image mount} {
        # Never use an archive member's name as a native extraction path.
        global env tcl_platform
        set env(LC_ALL) C
        set platform $tcl_platform(platform)
        set strict [dict getdef [array get env AUDIT_STRICT] AUDIT_STRICT 0]
        if {$strict ni {0 1}} {
            return -code error "AUDIT_STRICT must be 0 or 1"
        }
        set errors [inspect $platform $image executable $strict]
        set required {argparse rbc tclmeasure tclsimrawreader tclcsv tktable}
        set count 0
        foreach entry [lsort [zipfs list $mount/*]] {
            if {![regexp -nocase {\.(dll|so(\.[0-9]+)*)$} $entry] || ![file isfile $entry]} {
                continue
            }
            set label [string range $entry [string length $mount/] end]
            close [file tempfile temp]
            try {
                file copy -force $entry $temp
                lappend errors {*}[inspect $platform $temp $label $strict]
            } finally {
                file delete -force $temp
            }
            incr count
            if {[regexp {^lib/([a-z]+)[0-9]} [string tolower $label] -> package]} {
                set required [lsearch -all -inline -not -exact $required $package]
            }
        }
        if {[llength $required]} {
            lappend errors "Missing embedded extensions: [join $required {, }]"
        }
        if {[llength $errors]} {
            return -code error "Dependency audit failed:\n[join $errors \n]"
        }
        puts "Audited executable and $count embedded libraries"
    }

    proc image {path} {
        set path [file normalize $path]
        set mount [zipfs mount $path /audit]
        try {
            check $path $mount
        } finally {
            zipfs unmount $mount
        }
    }
}

if {[file normalize [info script]] eq [file normalize $argv0]} {
    if {$argc != 1} {
        return -code error {Usage: tclsh9.1 audit.tcl executable}
    }
    ::audit::image [lindex $argv 0]
}
