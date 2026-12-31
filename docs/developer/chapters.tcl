# Order, filenames and navigation are shared by both formatters.
set chapters(developer) {
    Architecture {
        architecture {Application architecture}
        model {Data model and ownership}
        commands {Command dispatch}
    }
    Implementation {
        conventions {Development conventions}
        widgets {Megawidgets and dialogs}
        preferences {Preferences and properties}
        plotting {Rendering and waveform ownership}
        cursors {Cursor engine}
        scripting {Console and editor integration}
    }
    Maintenance {
        testing {Testing and debugging}
        distribution {Distribution and release builds}
        documentation {Maintaining the manuals}
    }
}
set apiGroups {
    application {Application and settings} {Session SettingsStore WindowReveal}
    plots {Plot widgets} {PlotsPanel PlotWindow PlotPreferences}
    measurements {Measurement engine and table} {CursorManager CursorSampler CursorScripts CursorNumbers CursorTable}
    inspector {Inspector and preferences} {DataPanel PropertyEditor PreferencesWindow}
    editor {Script documents} {ScriptEditor ScriptDocument}
    activity {Activity services} {ActivityHistory ActivityLog}
    controls {Main window controls} {Toolbar StatusBar}
    widgets {Shared controls} {ModalDialog ColorPicker FilterCombobox FilteredList}
    utilities {Styles and naming} {Icons LineStyle NameGenerator ColorsBlender}
}
