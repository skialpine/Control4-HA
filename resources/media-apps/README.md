# Media App sources

`apps.json` lists each app the suite knows: its name, the other names Home
Assistant may list it under, its Apple TV and Android TV app IDs, its icon and
the file of Control4's Universal Minidriver for it. `platform_names` lists names
an app has only on one platform, such as TV for the Apple TV app on an Apple TV,
where another player's TV is a TV input. Run `tools/media_apps.py --icons` after
editing it. That regenerates `src/ha/media-app-catalog.lua` and the Device Setup
tiles in `tiles/`. The suite ships no app driver: every app is Control4's
Universal Minidriver. `resources/media-apps/icons.lock.json` records what each
icon was drawn from; `make test` fails when a generated file or icon is out of
date.

The SVG marks come from [Simple Icons](https://simpleicons.org), released under
CC0 1.0, except ESPN and Peacock, whose public-domain wordmarks come from
[Wikimedia Commons](https://commons.wikimedia.org) (`ESPN wordmark.svg` and
`NBCUniversal Peacock Logo (2026).svg`). Peacock's dots are drawn in one color
each, the middle of its gradient band, and its icon sets `color` to keep them.
Path data is written with explicit separators, which the icon renderer needs.
Disney+ uses a text label because Simple Icons has no mark for it. Each mark is
a trademark of its owner, used only to identify the service a Media App opens.
