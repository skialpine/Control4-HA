# Home Assistant Media Apps

Connects Media Apps to one Home Assistant Media Player. Each Media App puts one
service, such as Netflix or HBO Max, in the room. Selecting it opens that app on
the player, waking the player first. Media Apps are Control4's Universal
Minidrivers; the suite carries no app driver of its own.

Add apps from **Device Setup** on the Media Player: under **Apps**, choose the
apps and select **Add apps**. The first time, this driver is added to the
player's room and connected to the player. Each app is connected to a free
**App** input. Up to 25 apps connect to one player.

When the player has no video connection, this driver's **Room Selection** output
becomes the room's video endpoint, or its additional video endpoint when the
room already has one, as the room watches the player and its apps here.

## Two room setups

- **The Media Player is the room's player.** Leave **Room Player** empty. The
  room watches and controls the Apple TV or Android TV through the Media Player.

- **Control4's own Apple TV or Android TV driver is the room's player.**
  Control4's driver keeps its own video connection to the room's TV. Add a Media
  Player for the same device only to open apps: leave its video output
  unconnected and hide it from the room in Composer. When you add apps, HA Media
  Apps becomes the room's additional video endpoint, with nothing on its
  outputs. Set **Room Player** to Control4's driver, not a Media Player, and
  **Passthrough Mode** to **Off**. Choosing an app opens it through Home
  Assistant, and the room then switches to Control4's driver for video, the
  remote and Now Playing.

  On Control4's Apple TV driver, set **Send Menu Tap on ON** to **False**.
  Otherwise, when the room switches to it after an app opens, it taps Menu on
  the Apple TV, which leaves the app just opened and returns to the home screen.
  The Media Player wakes the Apple TV itself before it opens an app.

Each app opens by its name. On an Android TV player, a Universal Minidriver also
opens by its Android TV package, so the app opens even when Home Assistant
doesn't list it. A Universal Minidriver has no Apple TV ID, so on an Apple TV it
opens when Home Assistant lists the app, or when it is an app the suite knows,
such as Netflix or Hulu.

## Apps added in Composer

When you add a Universal Minidriver to this driver's room in Composer, this
driver connects it to its first free **App** input, and the app appears in the
room's Watch menu. It does this only when it is the only device in the room with
**App** inputs. **Added App** shows what happened to the last app added:

- **Hulu is connected to App 3.**
- **Hulu is not connected: Den TV in this room also has App inputs. Connect it
  in Composer.** Another device in the room, such as a TV with its own apps,
  could take the app too, so you choose where it goes.
- **Hulu is not connected: all 25 App inputs are in use.**
- **Hulu is not connected: Director did not connect it. Connect it in
  Composer.**
- **Netflix is not connected: the old Den Apple TV Virtual Switcher in this room
  also has App inputs. Remove the old Den Apple TV Virtual Switcher in Composer,
  then connect Netflix, or migrate it in Quick Setup.** A legacy player's
  Virtual Switcher is in the room. Its migration in Quick Setup connects the app
  for you.

It never disconnects anything, and it doesn't connect apps that were already in
the project. When you connect the last app it left unconnected, in Composer or
through Device Setup, **Added App** says where it is connected, such as **Hulu
is connected to App 4.** or **Hulu is connected to Den TV.**

## Properties

- **Passthrough Mode**: **On** keeps the app selected in the room and passes the
  room's transport, navigation and volume controls to the player. **Off**
  selects the player in the room once the app opens. The player is **Room
  Player** when set.
- **Room Player**: the room's own player, such as Control4's Apple TV or Android
  TV driver, when the Media Player only opens apps. With **Passthrough Mode**
  **On**, the room's controls go to it; with **Off**, the room switches to it
  once the app opens. Empty uses the Media Player. For Control4's Apple TV
  driver, set its **Send Menu Tap on ON** to **False** (see Two room setups).
- **Media Player** shows the connected player.
- **Last App** shows the most recently opened app.
- **Added App** shows whether the last app added to this room, in Composer or by
  the Media Player's Device Setup, was connected, and why not when it wasn't.

HA Media Apps has no Programming of its own. To open an app from Programming,
use **Launch App** on the Media Player.
