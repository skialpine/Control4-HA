# Release manuals and tools

The documents below are in the
[Control4-HA repository](https://github.com/skialpine/Control4-HA). Read them at
the tag of the installed release: on GitHub, switch from `main` to that tag. Each
release also attaches the Quick Start and Installation Manual PDFs. In a source
checkout, read the same paths from the repository root.

| Task | Document |
| --- | --- |
| Start a fresh installation, select driver packages, or hand off to an installer | [Installation](https://github.com/skialpine/Control4-HA/blob/main/documentation/installation.md) |
| Check supported versions, original driver identities, and migration types | [Compatibility](https://github.com/skialpine/Control4-HA/blob/main/documentation/compatibility.md) |
| Set the Coordinator address, authentication, or certificate properties | [Connection](https://github.com/skialpine/Control4-HA/blob/main/documentation/connection.md) |
| Choose a native or companion device, recover selection, or program buttons and indicators | [Device Setup](https://github.com/skialpine/Control4-HA/blob/main/documentation/device-setup.md) |
| Connect a paddle to an existing Control4 light or group | [Connected lighting](https://github.com/skialpine/Control4-HA/blob/main/documentation/connected-control4-lighting.md) |
| Review the exact Quick Setup and switch migration steps in Composer | [Coordinator Documentation](https://github.com/skialpine/Control4-HA/blob/main/drivers/coordinator/www/documentation/index.md) |
| Set up any kind of device, with its settings, Programming and limits | The Installation Manual PDF attached to the release, which has a chapter for each driver; the same text is on each driver's Documentation tab in Composer |
| Check the current release channel and update behavior | [Update the drivers](https://github.com/skialpine/Control4-HA/blob/main/documentation/updates.md) |

Use an assistant that loads Agent Skills, such as Codex or Claude Code. To
inspect or configure Home Assistant from the assistant, connect an
[HA-MCP server](https://github.com/homeassistant-ai/ha-mcp) to the intended HA
instance using its documented client setup. The connector's credentials and
the Coordinator's Home Assistant token are configured separately. With no HA
connection, use the manuals for guidance and ask the user for the verified
settings and readback. A Control4 connection is optional for guidance.
Composer Pro and a Control4 installer are required when an installation or
project operation has no supported connected tool.
