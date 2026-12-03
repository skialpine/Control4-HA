# Home Assistant Media Apps

Connects Media Apps to one Home Assistant Media Player. Each Media App puts one
service, such as Netflix or HBO Max, in the room. Selecting it opens that app on
the player, waking the player first.

Add apps from **Device Setup** on the Media Player: under **Apps**, choose the
apps the player has and select **Add apps**. The first time, this driver is
added to the player's room and connected to the player. Each app is added to the
room and connected to a free **App** input. Up to 25 apps connect to one player.

When the player has no video connection, this driver's **Room Selection** output
becomes the room's video endpoint, as the room watches the player and its apps
here.

## Two room setups

- **The Media Player is the room's player.** Leave **Room Player** empty. The
  room watches and controls the Apple TV or Android TV through the Media Player.
- **Control4's own Apple TV or Android TV driver is the room's player.** Add a
  Media Player for the same device only to open apps, and hide it from the room
  in Composer. HA Media Apps becomes the room's additional video endpoint with
  nothing on its outputs. Set **Room Player** to Control4's driver. Choosing an
  app opens it through Home Assistant, and the room stays on Control4's driver
  for video, the remote and Now Playing.

Control4 universal mini-apps and older Home Assistant app drivers also connect
to the **App** inputs. Each one opens the app named by its name.

## Properties

- **Passthrough Mode**: **On** keeps the app selected in the room and passes the
  room's transport, navigation and volume controls to the player. **Off**
  selects the player in the room once the app opens.
- **Room Player**: the room's own player, such as Control4's Apple TV or Android
  TV driver, when the Media Player only opens apps. With **Passthrough Mode**
  **On**, the room's controls go to it; with **Off**, the room switches to it
  once the app opens. Empty uses the Media Player.
- **Media Player** shows the connected player.
- **Last App** shows the most recently opened app.

HA Media Apps has no Programming of its own. To open an app from Programming,
use **Launch App** on the Media Player.
