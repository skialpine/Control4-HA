# <span style="color:#109EFF">Home Assistant Media Apps</span>

> [!NOTE]
> HA Extend Connector contains this driver. It is added from the Media Player's
> **Device Setup**. Don't load this driver's own file.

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

## Setting up a room

A room uses one of two setups. Choose by what plays video in the room.

### The Media Player is the room's player

Use this when the suite's Media Player is the only driver for the Apple TV or
Android TV. For a new room:

1. In **Quick Setup** on HA Extend Connector, add the Media Player to the room.
1. In Composer **Connections**, connect the Media Player's **Video output** to
   the TV's or receiver's video input, and its **Audio output** to the
   receiver's audio input. Connect its **Room Audio** to the room's **Audio
   End-Point**, and to the room's **Audio Volume** only when the player is the
   room's volume device.
1. In the Media Player's **Device Setup**, under **Apps**, choose the apps and
   select **Add apps**. This driver is added to the room and placed between the
   player and the TV: the player now feeds this driver, and this driver feeds
   what the player fed.
1. Leave **Room Player** empty.

When it is done, the room's connections are:

| From                          | To                                                                      |
| ----------------------------- | ----------------------------------------------------------------------- |
| Media Player **Video output** | HA Media Apps **Player Video In**                                       |
| Media Player **Audio output** | HA Media Apps **Player Audio In**                                       |
| HA Media Apps **Video Out**   | TV or receiver video input                                              |
| HA Media Apps **Audio Out**   | Receiver audio input                                                    |
| Media Player **Room Audio**   | Room **Audio End-Point**                                                |
| Media Player **Room Audio**   | Room **Audio Volume**, only when the player is the room's volume device |
| Each app's output             | HA Media Apps **App 1** to **App 25**                                   |

If the player feeds no TV or receiver when you add apps, as in a room whose
display has no driver, this driver's **Room Selection** becomes the room's
**Video End-Point** instead, with nothing on its outputs.

### Control4's Apple TV or Android TV driver is the room's player

Use this when Control4's own driver already handles the room's video, remote and
Now Playing, and the suite only opens apps. For a new room:

1. Leave Control4's driver as it is: it keeps its video connection to the TV or
   receiver.
1. In **Quick Setup**, add a Media Player for the same Apple TV or Android TV,
   and set its **Remote Entity ID**. Don't connect its **Video output**, **Audio
   output** or **Room Audio** to the TV, receiver or room, and hide it from the
   room in Composer.
1. In the Media Player's **Device Setup**, add the apps. This driver's **Room
   Selection** becomes the room's **Additional Video End-Point**, with nothing
   on its outputs.
1. Set **Room Player** to Control4's driver, not a Media Player, and
   **Passthrough Mode** to **Off**.
1. On Control4's Apple TV driver, set **Send Menu Tap on ON** to **False**.
   Otherwise, when the room switches to it after an app opens, it taps Menu on
   the Apple TV, which leaves the app just opened and returns to the home
   screen. The Media Player wakes the Apple TV itself before it opens an app.

When it is done, the room's connections are:

| From                                       | To                                    |
| ------------------------------------------ | ------------------------------------- |
| Control4's driver video and audio          | TV or receiver inputs, unchanged      |
| Media Player **Video output**              | HA Media Apps **Player Video In**     |
| Media Player **Audio output**              | HA Media Apps **Player Audio In**     |
| HA Media Apps **Room Selection**           | Room **Additional Video End-Point**   |
| HA Media Apps **Video Out**, **Audio Out** | Nothing                               |
| Each app's output                          | HA Media Apps **App 1** to **App 25** |

Choosing an app opens it through Home Assistant, and the room then switches to
Control4's driver for video, the remote and Now Playing.

In either setup, apps added through **Add apps** are connected for you. A
Universal Minidriver you add to the room directly in Composer is connected by
this driver only when it is the room's only device with **App** inputs; in a
room with another, such as a TV with its own apps, connect it in Composer (see
Apps added in Composer).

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
  driver, set its **Send Menu Tap on ON** to **False** (see Setting up a room).
- **Media Player** shows the connected player.
- **Last App** shows the most recently opened app.
- **Added App** shows whether the last app added to this room, in Composer or by
  the Media Player's Device Setup, was connected, and why not when it wasn't.

HA Media Apps has no Programming of its own. To open an app from Programming,
use **Launch App** on the Media Player.
