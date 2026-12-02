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

Control4 universal mini-apps and older Home Assistant app drivers also connect
to the **App** inputs. Each one opens the app named by its name.

## Properties

- **Passthrough Mode**: **On** keeps the app selected in the room and passes the
  room's transport, navigation and volume controls to the player. **Off**
  selects the player in the room once the app opens.
- **Media Player** shows the connected player.
- **Last App** shows the most recently opened app.

HA Media Apps has no Programming of its own. To open an app from Programming,
use **Launch App** on the Media Player.
