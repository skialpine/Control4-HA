"""Shrink the setup pages a build packages: drop comments and indentation.

The Coordinator carries every driver's package within Control4's size limit,
and each device driver has a setup page of HTML, CSS and JavaScript. This
removes comments and leading whitespace only. It never joins lines, so
JavaScript's automatic semicolons are unaffected, and it leaves strings,
template literals, regular expressions and <pre>/<textarea> content as they
are. Each minified script must still parse (node --check) or the build fails.

Usage: minify_pages.py PAGE.html...
"""

import re
import subprocess
import sys
import tempfile
from pathlib import Path

REGEX_BEFORE = set("(,=:[!&|?{};+-*%<>~^")
REGEX_KEYWORDS = ("return", "typeof", "case", "do", "else", "in", "of", "void")


def strip_lines(text):
    """Drop indentation, trailing spaces and blank lines."""
    return "\n".join(line.strip() for line in text.split("\n") if line.strip())


def minify_css(css):
    out, i, quote = [], 0, None
    while i < len(css):
        c = css[i]
        if quote:
            out.append(c)
            if c == "\\" and i + 1 < len(css):
                out.append(css[i + 1])
                i += 1
            elif c == quote:
                quote = None
        elif c in "\"'":
            quote = c
            out.append(c)
        elif css.startswith("/*", i):
            end = css.find("*/", i + 2)
            end = len(css) if end < 0 else end + 2
            out.append("\n" if "\n" in css[i:end] else " ")
            i = end
            continue
        else:
            out.append(c)
        i += 1
    return strip_lines("".join(out))


def regex_allowed(code):
    """True when a / here starts a regular expression rather than division."""
    before = code.rstrip()
    if not before:
        return True
    if before[-1] in REGEX_BEFORE:
        return True
    word = re.search(r"[A-Za-z_$][\w$]*$", before)
    return bool(word) and word.group() in REGEX_KEYWORDS


def minify_js(js):
    """Remove comments, and the indentation, trailing spaces and blank lines
    outside strings and template literals."""
    out, i, n = [], 0, len(js)
    line_start = True  # the next character begins a line outside any literal

    def emit(text):
        nonlocal line_start
        for ch in text:
            if line_start and ch in " \t\n":
                continue  # indentation, or a blank line
            if ch == "\n":
                while out and out[-1] in (" ", "\t"):
                    out.pop()  # trailing spaces; literals are never popped
            out.append(ch)
            line_start = ch == "\n"

    def literal(text):
        nonlocal line_start
        out.append(text)
        line_start = False

    while i < n:
        c = js[i]
        if js.startswith("//", i):
            end = js.find("\n", i)
            i = n if end < 0 else end
            continue
        if js.startswith("/*", i):
            end = js.find("*/", i + 2)
            end = n if end < 0 else end + 2
            emit("\n" if "\n" in js[i:end] else " ")
            i = end
            continue
        if c in "\"'`":
            j = i + 1
            depth = 0
            while j < n:
                if js[j] == "\\":
                    j += 2
                    continue
                if c == "`" and js.startswith("${", j):
                    # A template expression: keep it as it is, braces balanced.
                    depth += 1
                    j += 2
                    continue
                if c == "`" and depth and js[j] == "}":
                    depth -= 1
                elif js[j] == c and not depth:
                    break
                elif c != "`" and js[j] == "\n":
                    raise ValueError("unterminated string")
                j += 1
            literal(js[i : j + 1])
            i = j + 1
            continue
        if c == "/" and regex_allowed("".join(out[-40:])):
            j, in_class = i + 1, False
            while j < n and js[j] != "\n":
                if js[j] == "\\":
                    j += 2
                    continue
                if js[j] == "[":
                    in_class = True
                elif js[j] == "]":
                    in_class = False
                elif js[j] == "/" and not in_class:
                    break
                j += 1
            literal(js[i : j + 1])
            i = j + 1
            continue
        emit(c)
        i += 1
    return "".join(out).strip()


BLOCK = re.compile(
    r"(<(style|script|pre|textarea)\b[^>]*>)(.*?)(</\2\s*>)", re.S | re.I
)


def minify_html(html):
    parts, last = [], 0
    for match in BLOCK.finditer(html):
        parts.append(("html", html[last : match.start()]))
        tag, body = match.group(2).lower(), match.group(3)
        if tag == "style":
            body = minify_css(body)
        elif tag == "script" and "src=" not in match.group(1):
            body = minify_js(body)
        parts.append(("keep", match.group(1) + body + match.group(4)))
        last = match.end()
    parts.append(("html", html[last:]))
    out = []
    for kind, text in parts:
        if kind == "html":
            text = re.sub(r"<!--(?!\s*\[).*?-->", "", text, flags=re.S)
            text = strip_lines(text)
            if text:
                out.append(text)
        else:
            out.append(text)
    return "\n".join(out) + "\n"


def scripts(html):
    return [
        m.group(3)
        for m in BLOCK.finditer(html)
        if m.group(2).lower() == "script" and "src=" not in m.group(1)
    ]


def check_scripts(path, html):
    for index, script in enumerate(scripts(html), 1):
        with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False) as f:
            f.write(script)
        try:
            result = subprocess.run(
                ["node", "--check", f.name], capture_output=True, text=True
            )
        finally:
            Path(f.name).unlink()
        if result.returncode != 0:
            raise SystemExit(
                f"{path}: script {index} does not parse after minifying:\n{result.stderr}"
            )


def main(paths):
    for name in paths:
        path = Path(name)
        html = path.read_text(encoding="utf-8")
        small = minify_html(html)
        check_scripts(path, small)
        path.write_text(small, encoding="utf-8")


if __name__ == "__main__":
    main(sys.argv[1:])
