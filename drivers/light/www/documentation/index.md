# Home Assistant Light

Choose this driver for lamps, dimmers and lighting relays. It uses Home
Assistant's reported power, brightness and color capabilities. Binary loads show
on/off controls. When a supported color is chosen while the light is off, the
next On applies that color.

Native HA loads use Control4's Light controls for presets, On modes, groups and
scenes. A basic On uses the Light's Default On Brightness (100% unless changed)
until you choose a Control4 brightness On mode. A light that reports transition
support fades over the rate itself; the Light steps any other dimmer through the
fade four times a second. Releasing a hold on a light with transitions sends an
estimated replacement level. The device may finish an already accepted
transition if it cannot interrupt it.

To drive white temperature or hue from a keypad button, connect it to one of the
White Temperature or Hue links in **Connections**. A tap on **Cooler** or
**Warmer** goes to the light's coolest or warmest white, and **Toggle** goes to
the end farther from the current white. Holding one of them moves the white
until you release it. A tap on **Hue Up** or **Hue Toggle** moves the color a
sixth of the way round the color wheel, and **Hue Down** moves it back. Holding
one keeps moving the color. White links need a light with white temperature and
Hue links a color light; until the light reports its color, only a Cooler or
Warmer tap works. These links don't light the button's LED.

If the selected light offers effects, choose **Effect** in Navigator to apply
one. The displayed effect follows Home Assistant.

In Composer Programming, select the Light. For a single paddle tap, choose **Top
\- 1 tap** or **Bottom - 1 tap**. Custom button names replace Top and Bottom. Use
the button release event for the end of a hold. If you used a release action for
a single tap, move that action to the matching single tap.

Double taps, triple taps, holds and the toggle button keep their existing
events. Additional buttons and gestures appear when the wall control supports
them.

<!-- #embed ../../../../documentation/device-setup.md -->

**Set LED On Color** and **Set LED Off Color** save tracking preferences. **Set
LED Current Color** changes the indicator immediately. **Set All LED Colors**
changes all available indicators and saves both tracking colors for each. Each
indicator must support changing color.

To have the indicators follow a connected light, open Device Setup and choose
**Follow the linked light** in the indicator lights section. **Follow the light
linked to** selects which connected paddle supplies the light's state. When
several paddles control different lights, choose one here to start tracking. Use
**Refresh LED Feedback** in Actions to ask that light for its current state.
Black in a saved tracking color switches the indicator off. **Keep current LED
setting** stops following the light and leaves the indicator in its current
setting.
