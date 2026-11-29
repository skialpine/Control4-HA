# Media App sources

`apps.json` lists each Media App: its name, the other names Home Assistant may
list it under, its Apple TV and Android TV app IDs and its icon. Run
`tools/media_apps.py --icons` after editing it. That regenerates the
`drivers/app-*` drivers, their icons and `src/ha/media-app-catalog.lua`.
`resources/media-apps/icons.lock.json` records what each icon was drawn from;
`make test` fails when a generated file or icon is out of date.

The SVG marks come from [Simple Icons](https://simpleicons.org), released under
CC0 1.0, except ESPN and Peacock, whose public-domain wordmarks come from
[Wikimedia Commons](https://commons.wikimedia.org) (`ESPN wordmark.svg` and
`NBCUniversal Peacock Logo (2026).svg`). Peacock's dots are drawn in one color
each, the middle of its gradient band, and its icon sets `color` to keep them.
Path data is written with explicit separators, which the icon renderer needs.
Disney+ and the Custom App use a text label because Simple Icons has no mark for
them. Each mark is a trademark of its owner, used only to identify the service a
Media App opens.
