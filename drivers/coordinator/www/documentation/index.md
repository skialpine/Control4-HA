# <span style="color:#109EFF">HA Extend Connector</span>

> DISCLAIMER: This software is neither affiliated with nor endorsed by either
> Control4 or Home Assistant.

Use the devices you already run in
[Home Assistant](https://www.home-assistant.io) from Control4. **HA Extend
Connector** connects to your Home Assistant server. Its **Quick Setup** then
lists your Home Assistant devices and adds a Control4 driver for each one you
choose, in the room you pick. The connection stays on your network.

New to HA Extend? Start with the **HA Extend Quick Start**, a PDF with each
release: from a fresh install to a first working device in about fifteen
minutes.

<!-- #ifndef DRIVERCENTRAL -->

> [!NOTE]
> These drivers are in beta. Install the **Latest** release. Pre-releases are
> for testing.

<!-- #endif -->

# <span style="color:#109EFF">Index</span>

<div style="font-size: small">

- [System Requirements](#system-requirements)
- [Supported Devices](#supported-devices)
- [Installer Setup](#installer-setup): [install](#driver-installation),
  [connect](#connect-to-home-assistant), [add devices](#add-devices),
  [replace older drivers](#replace-older-drivers),
  [change a device](#change-a-device),
  [button presses and indicators](#button-presses-and-indicators)
- [Troubleshooting](#troubleshooting)
- [Updating the Drivers](#updating-the-drivers)
- [Properties and Actions](#properties-and-actions)
- [Programming](#programming)
- [Custom Certificates](#custom-certificates)
- [Documentation](#documentation)
- [Support](#support)

</div>

# <span style="color:#109EFF">System Requirements</span>

- Composer Pro
- Control4 OS 3.3.0 or later
- A current Home Assistant release, tested with 2026.12.0, that the controller
  can reach by host name or IPv4 address. Reserve its IP address if you use one
- A Home Assistant administrator account, for the access token
- Optional: [HA Gesture Bridge](https://github.com/skialpine/HA-Gesture-Bridge),
  tested with 0.1.4, for wall controls and remotes with button presses and
  indicators
- Optional: [Lock Code Manager](https://github.com/raman325/lock_code_manager),
  for lock users and their codes

# <span style="color:#109EFF">Supported Devices</span>

| Home Assistant device                  | Driver added           | In Control4                                                      |
| -------------------------------------- | ---------------------- | ---------------------------------------------------------------- |
| Light                                  | Home Assistant Light   | A light with level, color and white where the device has them    |
| Switch, outlet or on/off equipment     | Home Assistant Switch  | An on/off button and a relay                                     |
| Switch that works as a relay           | HA Relay               | A relay for another driver, with no button in the app            |
| Door, window, motion or other sensor   | HA Binary Sensor       | A contact, with optional notifications                           |
| Temperature, humidity or other reading | HA Generic Sensor      | A reading with its unit, and variables for Programming           |
| Thermostat                             | HA Thermostat          | A thermostat with modes, setpoints, presets, schedules and holds |
| Humidifier or dehumidifier             | HA Humidifier          | A humidity control with its modes and target                     |
| Fan                                    | HA Fan (1 to 9 speeds) | A fan with on/off and its speeds                                 |
| Blind, shade or cover                  | HA Blinds              | A blind with open, close and level, and tilt where it has it     |
| Garage door                            | HA Garage Door         | Relays and contacts for a garage door controller                 |
| Lock                                   | HA Lock                | A lock with jam reporting and users                              |
| Alarm panel                            | HA Alarm Panel         | A security panel and partition                                   |
| Media player                           | HA Media Player        | A media source with volume, browsing and Now Playing             |
| Streaming apps on a media player       | HA Media Apps          | Control4's Universal Minidrivers for Netflix, YouTube and others |
| Event, such as a button or doorbell    | HA Event               | Programming events for each press or ring                        |
| Choice list, such as a mode            | HA Select              | The current option, and a command to choose another              |

Other types, such as cameras, vacuums, valves and water heaters, have no driver
yet.

# <span style="color:#109EFF">Installer Setup</span>

## Driver Installation

> [!IMPORTANT]
> **HA Extend Connector is the only HA Extend driver you load.** It contains all
> the others. Quick Setup adds the ones you choose, and updates come with the
> Connector.

If the project already has Home Assistant drivers, read
[Replace Older Drivers](#replace-older-drivers) before you install.

1. In Composer Pro, save a backup of the project.

<!-- #ifdef DRIVERCENTRAL -->

1. Add the
   [DriverCentral Cloud driver](https://drivercentral.io/platforms/control4-drivers/utility/drivercentral-cloud-driver/)
   to the project. It manages licensing and updates.
1. Download **HA Extend Connector** from
   [DriverCentral](https://drivercentral.io).

<!-- #else -->

1. Download `HA.Coordinator.c4z` from the latest
   [release](https://github.com/skialpine/Control4-Extend-HA/releases/latest).

<!-- #endif -->

1. [Install](https://docs.control4.com/help/c4/software/cpro/dealer-composer-help/content/composerpro_userguide/adding_drivers_manually.htm)
   the file and add **HA Extend Connector** to the project.

## Connect to Home Assistant

1. In Home Assistant, sign in as an administrator, open your profile and select
   **Security**. Under **Long-lived access tokens**, create a token named
   **Control4** and copy it. Keep it private: it gives full access to your Home
   Assistant.
1. In Composer, open **Properties** on HA Extend Connector. Enter the host name
   or IPv4 address in **HA Host** and choose **HA Protocol**. Use the address
   Home Assistant answers at itself, not one that redirects to it.
1. Leave **HA Port** blank to have the driver find it, or enter your own.
1. Paste the token into **HA Token**.
1. Wait until **Driver Status** says **Connected to Home Assistant**.

Use HTTP only on a trusted network. For HTTPS with your own certificate
authority, see [Custom Certificates](#custom-certificates).

## Add Devices

1. Open **Quick Setup**. Search by name or room, or choose a **Device type**.
1. Select the devices you want, and check the name and room on each row. A
   device whose Home Assistant area matches a Control4 room starts with that
   room.
1. Choose **Review devices**, check the list, and confirm.
1. Try each new device in the Control4 app, then add its Programming.

The list hides devices you already added. **Show all devices** includes them. If
adding was interrupted, review the same devices again to finish them.

## Replace Older Drivers

Save a project backup first, and keep the original driver files.

**BP drivers**, whose manufacturer in Composer is **BP**, update in place.
Install the file, but don't add another Connector: the BP Coordinator in the
project becomes HA Extend Connector and keeps its address, token and certificate
settings. The others keep their room, connections, Programming and selected
device. Check **Driver Status** and each driver's **Device Setup** tab
afterwards. The exception is the BP Switch.

**The BP Switch and drivers from any other older Home Assistant suite** move
with a guided migration, and keep working as they are until you start it:

1. Open **Quick Setup**. **Migrate older drivers** lists every driver to move.
   Review the list and choose **Start migration**.
1. Follow the steps shown for each driver. Quick Setup adds the new driver in
   the same room and moves its device and connections.
1. If it lists Programming, make the change shown for each event in Composer. In
   another device's event, such as a keypad press, put the new driver's action
   where the old driver's was. For the old driver's own event, copy its script
   to the event named on the new driver, point its actions at the new driver,
   then remove them from the old event.
1. If it listed changes, choose **Check Composer changes**. The old driver keeps
   control until this check passes.
1. Test each new driver, then choose **Confirm testing**.
1. Choose **Show old drivers to remove**, then **Remove old drivers**. Only a
   project backup brings them back.

Migrate an older alarm's zone sensors before the alarm. A legacy Apple TV or
Android TV player's apps are replaced by Control4's Universal Minidrivers: **Add
the missing apps** lists any you must add in Composer first.

If a driver update interrupts a migration, choose **Restore original
connections**. If Quick Setup says to restore the project backup, do that before
you continue.

## Change a Device

To point a driver at another Home Assistant device, open its **Device Setup**
tab, choose **Change device**, select the new one and choose **Use selected
device**. The driver keeps its room, connections and Programming.

If a device is gone from Home Assistant, **Quick Setup** also offers **Review
missing source** to choose its replacement.

## Button Presses and Indicators

Ordinary lights and switches need nothing extra in Home Assistant. To use the
buttons and indicator lights of compatible wall controls and remotes, add
[HA Gesture Bridge](https://github.com/skialpine/HA-Gesture-Bridge#install) to
Home Assistant, then refresh the list in Quick Setup. The Light and Switch
guides explain how to program them.

# <span style="color:#109EFF">Troubleshooting</span>

Start with **Driver Status** on HA Extend Connector. When it is connected, open
the device's own **Device Setup** tab.

| What you see                                                   | What to do                                                                                                                                                                                          |
| -------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Driver Status is not **Connected**                             | It names the setting to check: **HA Host**, **HA Port**, **HA Protocol** or **HA Token**. After a rejected token, the driver waits until you enter a new one. It retries everything else by itself. |
| Two Home Assistant connections are saved                       | An updated BP driver had two sets of settings. Clear the address and token you no longer use.                                                                                                       |
| A device is missing from the list                              | Refresh the list and choose **Show all devices**. Check that the device works in Home Assistant and is a [supported type](#supported-devices).                                                      |
| Not configured                                                 | Choose a device in **Device Setup**. If you can't, connect the driver to HA Extend Connector in Composer **Connections**.                                                                           |
| Device unavailable                                             | Check the device in Home Assistant.                                                                                                                                                                 |
| Home Assistant denied access                                   | Use a token from an administrator account.                                                                                                                                                          |
| A command does nothing                                         | Choose **Print device diagnostics to Lua** under **Actions** on the device's driver. The Lua tab says why the last command failed.                                                                  |
| Update the driver and HA Gesture Bridge to compatible versions | Update HA Extend Connector, and install the HA Gesture Bridge release listed under [System Requirements](#system-requirements).                                                                     |

# <span style="color:#109EFF">Updating the Drivers</span>

<!-- #ifdef DRIVERCENTRAL -->

With **Automatic Updates** on, DriverCentral keeps the drivers current.

<!-- #else -->

With **Automatic Updates** on, HA Extend Connector checks GitHub every 30
minutes and updates itself and every HA Extend driver in the project. **Update
Channel** chooses stable releases only (**Production**) or pre-releases too
(**Prerelease**). To update now, choose **Update Drivers** under **Actions**.
Set **Log Mode** to **Print** first: the Lua tab then says **Updated driver(s)**
or **No driver updates available**. **Driver Version** shows the installed
release. If an update stops partway, choose **Update Drivers** again.

Update by hand, by installing the new `HA.Coordinator.c4z`, if the installed
release is older than 2026122501, or if you keep a certificate file in the
driver's folder.

To go back to an earlier release, turn **Automatic Updates** off, then install
that release's `HA.Coordinator.c4z` and, for this case only, the file of each
driver the project uses. If the release doesn't list those files, take them from
the `c4z` folder inside `HA.Coordinator.c4z`, which opens as a ZIP file. Check
each driver's **Device Setup** tab. If a driver doesn't work, restore the
project backup and install the drivers from the release it used.

<!-- #endif -->

# <span style="color:#109EFF">Properties and Actions</span>

| Property                                          | What it does                                                                                                                                                                                                                    |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Driver Status                                     | What the connection is doing, or what to check                                                                                                                                                                                  |
| Notify when disconnected, Notify when reconnected | Sends a push notification, an email or both through the project's notification agents. Enter the address in **Notification email**. Needs a 4Sight or Connect subscription. **Notification status** says whether it can be sent |
| Last action                                       | Whether the last action or Programming request worked, or what to check                                                                                                                                                         |
| Log Mode                                          | **Print** sends logs to the Lua tab and **Log** to the controller's log. It goes back to **Off** after three hours                                                                                                              |
| Log Level                                         | How much to log. **3 - Info** is the default. **6 - Ultra** also prints the access token, so use it only when asked                                                                                                             |
| Latency Diagnostics                               | Records timing samples. **Print timing summary to Lua** shows them and **Reset Timing Samples** clears them                                                                                                                     |

| Action                                                                      | What it does                                              |
| --------------------------------------------------------------------------- | --------------------------------------------------------- |
| Connect to Home Assistant, Disconnect from Home Assistant                   | Opens or closes the connection                            |
| Retry linked device connections                                             | Asks every linked driver to check its connection again    |
| Run a Home Assistant service                                                | Runs a Home Assistant action now. It operates the device  |
| Print Home Assistant services to Lua                                        | Lists every action Home Assistant offers, with its fields |
| Print connection diagnostics to Lua, Print linked Home Assistant IDs to Lua | Reports for a support request                             |

# <span style="color:#109EFF">Programming</span>

**Home Assistant Connected** and **Home Assistant Disconnected** run when the
connection changes.

**Call Service** runs any Home Assistant action. To turn on a light at half
brightness, enter:

- **Service**: `light.turn_on`
- **Entity ID**: the light's Home Assistant ID
- **Data**: `{"brightness_pct":50}`

Leave Entity ID or Data blank when the action does not need it. To use Control4
variables in Data, write `${VAR1}` to `${VAR3}` and choose the variables below
it, as in `{"brightness_pct":${VAR1}}`. Put quotes around one that holds text.
Try the action first with **Run a Home Assistant service**.

# <span style="color:#109EFF">Custom Certificates</span>

For HTTPS with your own certificate authority, paste its certificate, including
the BEGIN and END lines, into **CA Certificate**. If Home Assistant requires a
client certificate, paste it into **Client Certificate** and its unencrypted
private key into **Client Private Key**.

The driver keeps them, the key encrypted, through updates. The path fields name
a file on the controller instead. An update replaces files in the driver's
folder, so pasting is safer.

# <span style="color:#109EFF">Documentation</span>

Each driver has its own guide, on its **Documentation** tab in Composer and as a
PDF with each release.

<!-- #ifndef DRIVERCENTRAL -->

Download the PDFs from the
[release](https://github.com/skialpine/Control4-Extend-HA/releases/latest). The
[changelog](https://github.com/skialpine/Control4-Extend-HA/blob/main/CHANGELOG.md)
lists what changed.

<!-- #endif -->

# <span style="color:#109EFF">Support</span>

If you have a question or a problem, file an issue on GitHub. Include the
release, your Home Assistant version, the driver and the exact status it showed.
Leave out tokens, certificate keys and private names.

https://github.com/skialpine/Control4-Extend-HA/issues/new
