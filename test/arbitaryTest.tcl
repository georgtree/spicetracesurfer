package require spicetracesurfer


set dir [file dirname [file normalize [info script]]]

set dataSource [::spicetracesurfer::DataSource new source1 file -filepath [file join $dir ac_multiplot.raw]\
                        -filetype raw]

set rawPlots [$dataSource getRawPlots]
set plot0Traces [[dict get $rawPlots plot0] getTraces]
set firstVec [dict get $plot0Traces v(2)]
puts [$firstVec getVector]
puts [$firstVec configure -fullname]

puts [$firstVec configure -len]
puts [$firstVec configure -type]
puts [$firstVec configure -numtype]

set resultSource [::spicetracesurfer::DataSource new derived calculation]
set evaluator [::spicetracesurfer::Evaluator new -resultsource $resultSource]
$evaluator attach $dataSource -name {acdata}

$evaluator evaluate {
    set scale 3
    proc twice {x} {
        expr {2*$x}
    }
    vector create x
    x seq 0 5 0.01
    publish x x
    derive answer {
        $scale + [trace acdata plot0 v(2)]
    } -type voltage
}

set calculatedTraces [$resultSource getTraces]
set calculatedTrace [dict get $calculatedTraces answer]
set calculatedVector [$calculatedTrace getVector]
puts $calculatedVector

set publishedTrace [dict get $calculatedTraces x]
set publishedVector [$publishedTrace getVector]
puts $publishedVector
