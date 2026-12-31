# Read Markdown as data. Never evaluate the README as a Tcl script.
proc startPage {root} {
    set markdown [readText [file join $root README.md]]
    regsub -all -line {^\[!\[Tests\].*$} $markdown {} markdown
    return [string trim [regsub {^# SpiceTraceSurfer\s+} $markdown {}]]
}
