# <span style="color:#109EFF">Home Assistant Light</span>

<!-- #embed ../../../../documentation/from-connector.md -->

A Home Assistant light, dimmer or lighting switch as a Control4 light. It offers
only what the device can do: a light without color shows no color controls.

Use it like any other Control4 light, in the app, scenes, groups and
Programming. Set presets, **Default On** and fade rates in the light's own
editor.

## Choose a Device

<!-- #embed ../../../../documentation/device-setup.md -->

## Program the Buttons

In Composer **Programming**, select the light. Under its button events, choose
**Top**, **Bottom** or **Toggle**, then **Pressed**, **Released**, **Single
Tap**, **Double Tap** or **Triple Tap**. A hold runs **Pressed** once, then
**Released** when you let go. Other buttons, such as **Extra 1 - 2 taps**, are
under **Device Specific Event**. If a new device's events do not appear, refresh
Composer.

<!-- #embed ../../../../documentation/connected-control4-lighting.md -->

<!-- #embed ../../../../documentation/device-indicators.md -->

To have the indicators follow a connected Control4 light, choose **Follow the
linked light** in Device Setup. If the buttons control different lights, choose
one under **Follow the light linked to**. **Set LED On Color** and **Set LED Off
Color** save the colors it uses, and black turns the indicator off.

## White and Color from a Keypad

In **Connections**, connect a keypad button to a **White Temperature** or
**Hue** link. A tap on **Cooler** or **Warmer** goes to the light's coolest or
warmest white, and **Toggle** goes to the farther end. A tap on **Hue Up** or
**Hue Down** moves the color a sixth of the way round. Hold any of them to keep
moving. These links do not light the button.

If the light has effects, choose one under **Effect** in the app.

## Wrong Light Type or Color

In **Device Setup**, open **Light compatibility**. **Light type override**
changes the controls offered, **Color format override** changes how colors are
sent, and the Kelvin range, such as `2700-6500`, sets tunable white.
**Automatic** goes back to what was detected.

## Move Button Programming After an Update

Earlier versions gave **Top**, **Bottom** and **Toggle** a second set of events,
such as **Top - 1 tap**, which no longer run. A light keeps each one that has
actions until you move them:

1. In **Programming**, open **Device Specific Event** on the light. Each event
   to move names its replacement, such as **Top - 1 tap (move to Top Single
   Tap)**.
1. Copy its actions there, then delete them from the old event. For one that
   says **move to an HA Event device**, add HA Event in Quick Setup and use its
   event. For **Hold Repeat**, start the action on **Pressed** and stop it on
   **Released**.
1. With Home Assistant connected, open **Device Setup**. When **Programming to
   move** is gone, the light is done.

If a single tap used to run actions on **Released**, move them to **Single
Tap**.

<!-- #embed ../../../../documentation/device-status.md -->
