# HA Extend Quick Start

Control a Home Assistant device from Control4. This takes about fifteen minutes.

## What you need

- Composer Pro, and Control4 OS 3.3.0 or later.
- Home Assistant on your network, with the device already working there. It
  needs a reserved IP address or a host name.
- A Home Assistant administrator account.

## 1. Prepare Home Assistant

1. Give the device a name you will recognize, and set its area. An area with the
   same name as a Control4 room suggests that room.
1. Open your profile and select **Security**. Under **Long-lived access
   tokens**, create a token named **Control4** and copy it. Keep it private: it
   gives full access to your Home Assistant.

## 2. Install the driver

> [!IMPORTANT]
> **HA Extend Connector is the only HA Extend driver you load.** It contains all
> the others. Quick Setup adds the ones you choose, and updates come with the
> Connector.

If the project already has Home Assistant drivers, read **Replace Older
Drivers** in the HA Extend Connector documentation before you install.

<!-- #ifdef DRIVERCENTRAL -->

1. Download **HA Extend Connector** from
   [DriverCentral](https://drivercentral.io). The DriverCentral Cloud driver
   must be in the project.

<!-- #else -->

1. Download `HA.Coordinator.c4z` from the latest
   [release](https://github.com/skialpine/Control4-Extend-HA/releases/latest).
   Ignore any other driver file there.

<!-- #endif -->

1. In Composer, save a backup of the project.
1. Choose **Driver → Add or Update Driver or Agent** and open the file.
1. Add **HA Extend Connector** to the project.

## 3. Connect to Home Assistant

1. Open **Properties** on HA Extend Connector.
1. Enter the address of Home Assistant in **HA Host**, choose **HA Protocol**,
   and leave **HA Port** blank unless Home Assistant uses its own port.
1. Paste the token into **HA Token**.
1. Wait until **Driver Status** says **Connected to Home Assistant**. If it says
   something else, it names what to check.

## 4. Add your first device

1. Select HA Extend Connector, open its **Quick Setup** tab and select a light,
   or another device that is safe to switch. Check its name and room.
1. Choose **Review devices**, then **Create 1 driver**.
1. Turn the new device on and off in the Control4 app. The real device follows
   and the app shows its state.

## If something stops you

| What you see                       | What to do                                                                                                                |
| ---------------------------------- | ------------------------------------------------------------------------------------------------------------------------- |
| Driver Status is not **Connected** | Check the host, protocol and token. Open the same address in a browser on the same network.                               |
| A device is missing                | Refresh the list. Only [supported devices](https://github.com/skialpine/Control4-Extend-HA#supported-devices) are listed. |
| The new device does not respond    | Open its **Device Setup** tab. The status says what to do.                                                                |

## Next steps

- Add the rest of your devices the same way.
- For wall switches, dimmers and remotes with button presses, add the optional
  [HA Gesture Bridge](https://github.com/skialpine/HA-Gesture-Bridge) to Home
  Assistant.
- Each driver has its own guide on its **Documentation** tab in Composer.
