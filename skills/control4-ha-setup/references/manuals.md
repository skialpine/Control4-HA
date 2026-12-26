# Release manuals and tools

Each [release](https://github.com/skialpine/Control4-Extend-HA/releases)
attaches the Quick Start and every driver's guide as PDFs. Use the ones from the
installed release. The sources under `drivers/` and `documentation/` are not
finished text: they hold build conditions and leave out shared parts. Read the
README and Compatibility at the installed release's tag: on GitHub, switch from
`main` to that tag.

| Task                                                                                                               | Document                                                                                                                        |
| ------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------- |
| Install the suite and add a first device                                                                           | HA Extend Quick Start PDF                                                                                                       |
| Set the connection, token or certificates, add devices, replace older drivers, update, or find where setup stopped | [README](https://github.com/skialpine/Control4-Extend-HA/blob/main/README.md), which is HA Extend Connector's guide, or its PDF |
| Set up one kind of device, choose its device, or program its buttons and indicators                                | That driver's PDF, or its Documentation tab in Composer                                                                         |
| Check supported versions, original driver identities, and migration types                                          | [Compatibility](https://github.com/skialpine/Control4-Extend-HA/blob/main/documentation/compatibility.md)                       |
| Check how the connection works, or which older settings move into it                                               | [HA connection](https://github.com/skialpine/Control4-Extend-HA/blob/main/documentation/connection.md)                          |

Use an assistant that loads Agent Skills, such as Codex or Claude Code. To
inspect or configure Home Assistant from the assistant, connect an
[HA-MCP server](https://github.com/homeassistant-ai/ha-mcp) to the intended HA
instance using its documented client setup. The connector's credentials and HA
Extend Connector's Home Assistant token are configured separately. With no HA
connection, use the manuals for guidance and ask the user for the verified
settings and readback. A Control4 connection is optional for guidance. Composer
Pro and a Control4 installer are required when an installation or project
operation has no supported connected tool.
