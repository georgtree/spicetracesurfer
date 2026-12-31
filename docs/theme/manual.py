from pygments.lexers.tcl import TclLexer
from pygments.token import Operator


class ManualTclLexer(TclLexer):
    """Handle colour literals, escaped patterns and CSV delimiters in Tcl examples."""

    def get_tokens_unprocessed(self, text):
        for offset, token, value in super().get_tokens_unprocessed(text):
            if value in {"=", "#", "{", "}", ";", "$", "\\", "%", "'"}:
                token = Operator
            yield offset, token, value


extensions = ["sphinx_rtd_theme", "sphinx.ext.githubpages"]
html_theme = "sphinx_rtd_theme"
html_theme_options = {"collapse_navigation": True, "navigation_depth": 3}
html_show_sourcelink = False
html_copy_source = False
html_css_files = ["manual.css"]
highlight_language = "none"
exclude_patterns = ["_build", "Thumbs.db", ".DS_Store"]


def setup(app):
    app.add_lexer("tcl", ManualTclLexer)
