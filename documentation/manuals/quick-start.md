# Home Assistant for Control4: Quick Start

<!-- #version -->

This guide takes you from a project without the Home Assistant drivers to one
working device you can control from a Control4 app. It takes about fifteen
minutes. For every driver, migration from older drivers, updates and
troubleshooting, read the Installation Manual from the same release.

<!-- #contents -->

## What you need

- A Control4 controller on OS 3.3.0 or later, and Composer Pro for the project.
- Home Assistant on your network, with the devices you want to use already
  working there. This release is tested with Home Assistant 2026.12.0.
- A Home Assistant administrator account, to create an access token.
- `HA.Coordinator.c4z` from the release on
  [GitHub](https://github.com/skialpine/Control4-HA/releases). It carries every
  other driver in the suite.
- Optional: the **HA Gesture Bridge** integration in Home Assistant, if you want
  wall switches, dimmers or remotes with button presses and indicators. This
  release is tested with HA Gesture Bridge 0.1.4.

## 1. Prepare Home Assistant

1. Check that each device you plan to use works from Home Assistant.
1. Give each device a name you will recognize, and set its area. A device whose
   area matches a Control4 room is suggested for that room.
1. Open your profile and select **Security**. Under **Long-lived access
   tokens**, create a token named **Control4** and copy it. Keep it private: it
   gives full access to your Home Assistant.

## 2. Install the suite

1. Save a project backup in Composer.
1. Choose **Driver → Add or Update Driver or Agent** and open
   `HA.Coordinator.c4z`.
1. Add **Home Assistant Connection** to the project. Add no other suite driver
   yet: Quick Setup adds them for you.

## 3. Connect to Home Assistant

1. Open **Properties** on Home Assistant Connection.
1. Enter the host name or IPv4 address of Home Assistant in **HA Host**, and
   choose **HA Protocol**.
1. Leave **HA Port** blank to have the driver try `8123`, and `80` over HTTP or
   `443` over HTTPS. If Home Assistant uses another port, enter it.
1. Paste the token into **HA Token**.
1. For HTTPS with your own certificate authority, paste that authority's
   certificate, including its BEGIN and END lines, into **CA Certificate**.
1. Wait until **Driver Status** says **Connected to Home Assistant**. If it says
   something else, it names what to check.

## 4. Add your first device

1. Open **Quick Setup** on Home Assistant Connection.
1. Find a light, or another device that is safe to switch, by name or room.
   Select it and check its room.
1. Choose **Review devices**, check the Control4 name and room, and confirm. The
   button says what will happen, such as **Create 1 driver**.
1. Open the new driver's **Device Setup** tab and check that it shows the device
   you chose.
1. Turn the device on and off from a Control4 app. Check that it responds and
   that the app shows its state.

## Where to go next

- Add the rest of your devices the same way. The Installation Manual has a
  chapter for each kind of device, with its settings, Programming and limits.
- Updating from BP Home Assistant drivers or the older Home Assistant driver
  suite: read **Moving from older drivers** in the Installation Manual before
  changing the project.
- Home Assistant Connection keeps the drivers current with **Automatic
  Updates**. The Installation Manual explains the update settings.
- If something does not work, start with **Troubleshooting** in the Installation
  Manual.
