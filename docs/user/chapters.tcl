# Order, filenames and navigation are shared by both formatters.
set chapters(user) {
    {Getting started} {
        introduction {Objects and commands}
        workspace {The workspace}
    }
    {Working with data} {
        data {Sources and traces}
        plots {Plots and tracks}
        waveforms {Waveforms and projections}
        axes {Axes and scales}
    }
    {Interaction and measurement} {
        navigation {Navigation and crosshairs}
        measurements {Measurement cursors}
        calculations {Calculations}
    }
    {Scripting and automation} {
        console {Tcl console}
        editor {Script editor}
        recording {Recording and replay}
        automation {Interface automation}
    }
    {Settings and output} {
        properties {Inspecting and editing properties}
        preferences {Global preferences}
        activity {Activity log}
        export {Exporting a plot}
    }
}
set commandGroups {
    Application {session panel tab}
    Data {data rawplot trace}
    Plotting {plot track waveform axis view}
    Measurements {cursor}
    Scripting {console editor record}
    Configuration {prefs log}
    Interface {dialog dropdown menu}
}
# Each pair connects a tutorial and its command group in both directions.
set topics {
    introduction session workspace panel workspace tab workspace plot data data data rawplot data trace plots plot
    plots track waveforms waveform axes axis navigation view measurements cursor measurements waveform measurements
    plot calculations trace calculations session console console editor editor recording record automation menu
    automation dialog automation dropdown properties session preferences prefs activity log export plot
}

proc relatedTopics {key} {
    global topics
    set related {}
    foreach {chapter group} $topics {
        if {$key eq $chapter} {
            lappend related cmd-$group
        } elseif {$key eq "cmd-$group"} {
            lappend related $chapter
        }
    }
    return $related
}
