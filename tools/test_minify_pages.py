import unittest

from minify_pages import minify_css, minify_html, minify_js


class MinifyPagesTest(unittest.TestCase):
    def test_css_drops_comments_and_indentation_but_not_strings(self):
        css = '  a { content: "/* kept */"; }\n  /* gone */\n  b { color: red; }\n'
        self.assertEqual(
            minify_css(css), 'a { content: "/* kept */"; }\nb { color: red; }'
        )

    def test_js_keeps_literals_and_lines(self):
        js = (
            "  // a note\n"
            '  const url = "http://example";\n'
            "  const re = /a\\/\\/b/g; // trailing\n"
            "  const html = `\n    <p>${a ? `x` : 'y'}</p>\n  `;\n"
            "  /* one\n     two */\n"
            "  let n = 4 / 2 / 1\n"
            "  return n\n"
        )
        self.assertEqual(
            minify_js(js),
            'const url = "http://example";\n'
            "const re = /a\\/\\/b/g;\n"
            "const html = `\n    <p>${a ? `x` : 'y'}</p>\n  `;\n"
            "let n = 4 / 2 / 1\n"
            "return n",
        )

    def test_html_keeps_pre_and_external_scripts(self):
        html = (
            "<div>\n  <!-- note -->\n  <pre>\n  keep\n  </pre>\n</div>\n"
            '<script src="x.js"></script>\n'
        )
        self.assertEqual(
            minify_html(html),
            '<div>\n<pre>\n  keep\n  </pre>\n</div>\n<script src="x.js"></script>\n',
        )


if __name__ == "__main__":
    unittest.main()
