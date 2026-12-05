# Install Home Assistant for Control4

The Home Assistant Connection links Control4 to your Home Assistant server. Its
**Quick Setup** adds a Control4 driver for each Home Assistant device you
choose, such as a light, switch, sensor, thermostat, fan, blind, lock, alarm
panel or media player, and places it in a room. You add the drivers and choose
the rooms in Composer Pro.

## Before you start

- Use driver files from one release. The drivers require Control4 OS 3.3.0 or
  later.
- Use a current Home Assistant release. Ordinary lights and switches need
  nothing else in Home Assistant. The optional HA Gesture Bridge integration
  adds compatible wall switches, dimmers, remotes, button presses and
  indicators.
- Current releases are prereleases for testing. Read the release notes before
  changing an existing project.

## In Home Assistant

1. Open the devices you plan to use and verify they operate from Home Assistant.
   Give them recognizable names and set their areas. Those names appear during
   Control4 setup, and an area that matches one Control4 room can suggest the
   destination room.
1. In a Home Assistant administrator account, open the profile and select
   **Security → Long-lived access tokens**. Create a token. Copy it for **HA
   Token** in Composer. The driver needs an administrator token.
   [Home Assistant token help](https://www.home-assistant.io/docs/authentication/)
1. To add the optional HA Gesture Bridge, open **Settings → Marketplace → Add
   from link**, then enter `https://github.com/skialpine/HA-Gesture-Bridge`.
   Install **HA Gesture Bridge**, restart Home Assistant, and add it under
   **Settings → Devices & services → Integrations → Add integration**.
   [Home Assistant Marketplace](https://www.home-assistant.io/integrations/marketplace/)

If Marketplace cannot install the repository, use the manual installation steps
for the matching companion release. After restarting Home Assistant, look for
**HA Gesture Bridge** under **Add integration**.
[Companion manual installation](https://github.com/skialpine/HA-Gesture-Bridge#install)

## In Composer Pro

1. Save a project backup. Download **HA.Coordinator.c4z** from the chosen
   release. In Composer, choose **Driver → Add or Update Driver or Agent** and
   open that file. It is the only file you need: the Coordinator includes the
   other drivers, and Quick Setup installs each one on the controller the first
   time it creates that kind of device. Composer's Search lists only driver
   files imported on this computer, so the other drivers do not appear there
   until you import them. For manual installation, download and extract
   `control4-ha-drivers.zip` from the same release, then import the individual
   `.c4z` files you need.
   [Control4 manual driver installation](https://docs.control4.com/help/c4/software/cpro/dealer-composer-help/content/composerpro_userguide/adding_drivers_manually.htm)
1. Add only **Home Assistant Connection** to the project. In **Properties**,
   enter **HA Host**, choose **HA Protocol**, and enter **HA Token**. Leave **HA
   Port** blank to check common ports or enter the port you already use.
   Continue when **Driver Status** says **Connected to Home Assistant**.
1. Open **Quick Setup** to create drivers. Choose devices from Home Assistant
   and assign each to a Control4 room. Select **Review devices** and confirm the
   room, name and action for every row. The confirmation button says what will
   happen, such as **Create 1 driver** or **Finish setup for 1 driver**. On
   confirmation, Quick Setup installs any missing driver files for the devices
   it creates. Rows marked **Keep existing Control4 device** keep their
   settings. **Control4 setup results** shows what finished. For a driver added
   from Composer Search, open **Device Setup → Choose device**, select its Home
   Assistant device, and choose **Use selected device**. A single compatible
   connection is selected automatically. With multiple connections, choose the
   intended one under **Connections**. [Device setup guide](device-setup.md)
1. Open the new driver and verify the selected device and **Controls** if shown.
   If it controls a load, send a safe command from the Control4 app. Check the
   device response and the reported state. For a wall control with gestures,
   open Composer **Programming** and reselect the driver after refreshing the
   **Device Events** list. Configure a test action for a supported gesture, such
   as **Top - 2 taps** on a compatible Switch. Try the gesture and verify the
   programmed action runs. Reconnect Composer to Director if the event list is
   still stale.
   [Connected lighting, gestures and indicators](connected-control4-lighting.md)

## Existing Control4 drivers

Save a project backup and keep the original driver files first. Most BP Home
Assistant drivers update in place: import Home Assistant Connection from the
release first, and it updates each of them when it loads. Each keeps its room,
connections, Programming and selected device. A BP Switch and the drivers of the
older Home Assistant driver suite move with a guided migration instead. They
keep working as they are until you migrate them, and only a migration gives them
the suite's features and fixes. Open **Quick Setup** on Home Assistant
Connection, where **Migrate older drivers** lists them, and follow its steps.
Keep the backup until every moved driver passes its control and Programming
checks.
[Migrate older drivers](../drivers/coordinator/www/documentation/index.md#migrate-older-drivers)

Use the Coordinator’s **Check for driver updates** action to install a newer
verified suite release from the selected channel. **Automatic Updates** controls
scheduled checks and installations. [Update the drivers](updates.md)

## Find where setup stopped

| What you see                                                 | What to check                                                                                                                                                                                                                                                                                                                |
| ------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| The device fails in Home Assistant                           | Test the selected entity and any separate linked load in Home Assistant. For a paddle, verify its input under HA Gesture Bridge before retrying Device Setup.                                                                                                                                                                |
| The Coordinator is disconnected                              | In **Home Assistant Connection → Properties**, read **Driver Status** and check **HA Host**, **HA Port**, **HA Protocol** and **HA Token**. For HTTPS with your own certificate authority, check **CA Certificate**. [Connection details](../drivers/coordinator/www/documentation/index.md#connection-details)              |
| The Coordinator connects but the picker or preparation fails | Check **Driver Status** and **Next step** on the selected Light or Switch. Correct the named error and retry the failed step. The current choice stays in place while a replacement is checked. [Device Setup](device-setup.md#when-setup-needs-attention)                                                                   |
| A physical paddle or the app operates the wrong light        | Read **Selected Device** and **Controls** on the Light. Compare the app target with the separate paddle links in Composer **Connections**. [Connected lighting](connected-control4-lighting.md)                                                                                                                              |
| A migration stops or a replacement fails its test            | Read the affected row under **Migrate older drivers** in the Coordinator's **Quick Setup**. Keep the original and use the saved project backup if the prior settings, links or Programming cannot be restored and verified. [Migrate older drivers](../drivers/coordinator/www/documentation/index.md#migrate-older-drivers) |

For a support report, note the Coordinator and affected driver revisions, the HA
and optional companion versions, the step that failed, and the exact short
status shown. Share only the relevant error text. Keep tokens, certificate keys
and raw Home Assistant messages out of the report.

## Optional assistant setup

For a release that includes the assistant skill, download
`control4-ha-setup.zip` from the same release as the drivers. Extract the
`control4-ha-setup` folder and install it using your assistant's Agent Skills
instructions. Its reference map lists the matching manuals and the Home
Assistant connector requirements. Use the skill to check Home Assistant
readiness and prepare the Composer handoff.
[Suite releases](https://github.com/skialpine/Control4-HA/releases)
