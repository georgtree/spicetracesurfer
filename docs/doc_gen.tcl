# Run with make doc. No display, application window or live recording is required.
package require ruff
package require fileutil
package require spicetracesurfer
set docDir [file dirname [file normalize [info script]]]
source [file join $docDir commandReference.tcl]
source [file join $docDir tableHelpers.tcl]

set reference [commandReference::prepare]
set namespaces [list $reference ::spicetracesurfer ::spicetracesurfer::gui]
set title SpiceTraceSurfer
set introduction {
    ## Getting started

    The command reference describes the application console. Use `session commands` to discover command groups.
    The data model and GUI sections document the implementation for developers.
}
set options [list -title $title -product $title -version [package provide spicetracesurfer] \
        -copyright {George Yashin} -preamble $introduction -sortnamespaces false -pagesplit namespace \
        -compact false -autopunctuate true -includeprivate true -includesource false -recurse false -diagrammer ditaa {*}$argv]

# Use the same drawing as a literal block on systems without the SVG-capable ditaa CLI.
set original $::spicetracesurfer::gui::_ruff_preamble
try {
    if {[auto_execok ditaa] eq {} && ![dict exists $argv -diagrammer]} {
        puts stderr {ditaa unavailable. Keeping the architecture drawing as preformatted text.}
        set ::spicetracesurfer::gui::_ruff_preamble [string map [list \
                {``` -caption {Recording and replay} diagram} {```} ] $original]
    }
    ruff::document $namespaces -format sphinx -outdir [file join $docDir sphinx] \
            -outfile spicetracesurfer.rst {*}$options
    # Keep Sphinx on the original Markdown. Only nroff needs literal, width-limited tables.
    set tableWidth [dict getdef $options -tablewidth 120]
    set saved [::spicetracesurferDoc::PreparePreambles $namespaces $tableWidth]
    try {
        set nroffOptions [dict replace $options -preamble \
                [::spicetracesurferDoc::TablesForRuff [dict get $options -preamble] $tableWidth]]
        ruff::document $namespaces -format nroff -outdir $docDir -outfile spicetracesurfer.n {*}$nroffOptions
    } finally {
        ::spicetracesurferDoc::RestorePreambles $saved
    }
} finally {
    set ::spicetracesurfer::gui::_ruff_preamble $original
}

# Ruff emits diagram SVGs next to its generated RST. Keep the published files in
# _static/assets and point the figure directives at that same copy.
set sphinxDir [file join $docDir sphinx]
# Ruff's index contains the toctree. Give the landing page a visible title.
::fileutil::insertIntoFile [file join $sphinxDir index.rst] 0 "SpiceTraceSurfer manual\n=======================\n\n"
set assetDir [file join $docDir _static assets]
set diagramRefs {}
foreach diagram [glob -nocomplain -directory [file join $sphinxDir assets] *.svg] {
    set name [file tail $diagram]
    file mkdir $assetDir
    set fonts [list {font-family='Courier'} {font-family='Fira Code, Consolas, monospace'}]
    ::fileutil::updateInPlace $diagram [list string map $fonts]
    file rename -force $diagram [file join $assetDir $name]
    lappend diagramRefs ".. figure:: assets/$name\n" ".. figure:: ../_static/assets/$name\n"
}
# Ruff formats the empty parameter in "Synopsis: {}" as an empty emphasis
# span. Remove that span only at the end of a generated command signature.
foreach rst [glob -directory $sphinxDir *.rst] {
    set content [::fileutil::cat $rst]
    regsub -all -line {^(   \*\*[^*]+\*\*) \*\*$} $content {\1} content
    # Keep inherited TclOO property accessors in the surrounding method definition list.
    regsub -all -line {^:(``[^
]+``):$} $content {\1} content
    ::fileutil::writeFile $rst [string map $diagramRefs $content]
}

::fileutil::appendToFile [file join $sphinxDir conf.py] {
extensions = list(dict.fromkeys(globals().get("extensions", []) + [
    "sphinx_rtd_theme",
    "sphinx.ext.githubpages",
]))
suppress_warnings = [
    "image.not_readable",
]
html_show_sourcelink = False
html_copy_source = False
html_theme = "sphinx_rtd_theme"
html_theme_options = {
    "collapse_navigation": False,
    "sticky_navigation": True,
    "navigation_depth": 4,
    "includehidden": True,
    "titles_only": False,
}
# manual.css is maintained directly in the published _static directory.
# Do not ask Sphinx to copy that directory onto itself.
html_static_path = []
html_css_files = list(globals().get("html_css_files", [])) + ["manual.css"]
from docutils import nodes
from sphinx.util.osutil import relative_uri
from pygments.lexers.tcl import TclLexer
from pygments.token import Operator

class MyTclLexer(TclLexer):
    def get_tokens_unprocessed(self, text):
        for i, t, v in super().get_tokens_unprocessed(text):
            if v == "=":
                yield i, Operator, v   # or Name.Builtin
            elif v == "$":
                yield i, Operator, v   # or Name.Builtin
            elif v == "\\":
                yield i, Operator, v   # or Name.Builtin
            elif v == "%":
                yield i, Operator, v   # or Name.Builtin
            elif v == "'":
                yield i, Operator, v   # or Name.Builtin
            else:
                yield i, t, v

def link_static_figures(app, doctree, docname):
    if app.builder.name != "html":
        return
    for image in doctree.findall(nodes.image):
        uri = image["uri"]
        if uri.startswith("../_static/assets/"):
            target = relative_uri(app.builder.get_target_uri(docname), uri[3:])
            image["uri"] = target
            # The SVG already lives at its published URL. Skip Sphinx's image copy.
            image["candidates"] = {"?": target}

def setup(app):
    app.connect("doctree-resolved", link_static_figures)
    from sphinx.highlighting import lexers
    lexers["tcl"] = MyTclLexer()
}

# Use one Python environment for Sphinx and the RTD theme; propagate failures.
set python python
if {[info exists ::env(DOC_PYTHON)] && $::env(DOC_PYTHON) ne {}} {
    set python $::env(DOC_PYTHON)
}
if {![file readable [file join $docDir _static manual.css]]} {
    error "missing documentation stylesheet: [file join $docDir _static manual.css]"
}
exec -- $python -m sphinx -E -a -b html [file join $docDir sphinx] $docDir >@stdout 2>@stderr

# Link the generated manual pages using their actual file names.
set pages [list spicetracesurfer]
foreach ns $namespaces {
    lappend pages spicetracesurfer-[string map {:: -} [string trimleft $ns :]]
}
set links "\n.SH SEE ALSO\n[join [lmap page $pages {format {%s(n)} [string tolower $page]}] "\n.br\n"]"
foreach page $pages {
    set path [file join $docDir $page.n]
    if {$page ne [string tolower $page]} {
        set temp [file join $docDir __temp_rename__.n]
        file rename -force $path $temp
        set path [file join $docDir [string tolower $page].n]
        file rename -force $temp $path
    }
    ::fileutil::appendToFile $path "$links\n"
}
