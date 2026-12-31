# Share the chapter order and reference registrations with the coverage test.
foreach book {user developer} {
    source [file join $here $book chapters.tcl]
}
source [file join $here user commandReference.tcl]
source [file join $here developer classReference.tcl]
