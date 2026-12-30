#!/usr/bin/env python3
"""Puts the chapters' code into their pages, so a page always shows code that runs.

The code is in code/<chapter>/main.odin and main.c, cut into parts by
lines like //[memory]. In the page, everything between

    <!-- code memory --> and <!-- /code -->

is replaced by that part, in both languages.

    python3 code/insert.py          write the pages
    python3 code/insert.py --check  only say which pages are out of date
"""
import html, pathlib, re, sys

BOOK = pathlib.Path(__file__).resolve().parent.parent
LANGUAGES = {'odin': 'main.odin', 'c': 'main.c'}

def parts(path):
    found, name = {}, None
    for line in path.read_text().splitlines():
        mark = re.fullmatch(r'//\[(\w+)\]', line)
        if mark:
            name = mark[1]
            found[name] = []
        else:
            found[name].append(line)
    return {name: '\n'.join(lines) for name, lines in found.items()}

def show(code):
    lines = html.escape(code.expandtabs(4), quote=False).split('\n')
    return '\n'.join(re.sub(r'(//.*)', r'<i>\1</i>', line) for line in lines)

stale = 0
for folder in sorted(p for p in (BOOK / 'code').iterdir() if p.is_dir()):
    page = next(BOOK.glob(folder.name + '_*.html'))
    code = {language: parts(folder / file) for language, file in LANGUAGES.items()}
    def fill(match):
        name = match[1]
        blocks = ''.join(f'<pre data-lang="{language}">{show(code[language][name])}</pre>\n' for language in LANGUAGES)
        return f'<!-- code {name} -->\n<div class="code" data-part="{name}">\n{blocks}</div>\n<!-- /code -->'
    old = page.read_text()
    new = re.sub(r'<!-- code (\w+) -->.*?<!-- /code -->', fill, old, flags=re.S)
    if new != old:
        stale += 1
        print(page.name, 'is out of date' if '--check' in sys.argv else 'updated')
        if '--check' not in sys.argv:
            page.write_text(new)
sys.exit(1 if stale and '--check' in sys.argv else 0)
