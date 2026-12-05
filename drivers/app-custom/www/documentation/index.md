# Home Assistant Custom App

A Media App for a service that has no Control4 Universal Minidriver, or that
opens by an app ID you set. Set **App Name** to the app's name as Home Assistant
lists it in the player's sources. For a player without a source list, also set
**Apple TV App ID** or **Android TV App ID**. The room's Watch menu shows the
App Name, unless the app was renamed in Composer.

Add it from **Device Setup** on a Home Assistant Media Player: under **Apps**,
choose **Custom App** and select **Add apps**. It is added to the player's room
and connected to the player's HA Media Apps driver. To connect it by hand,
connect its **App** output to a free **App** input on HA Media Apps.

In the room, the transport, navigation and menu buttons control the player.
**Connected Players** shows the players the app is connected to. If it says
**Not connected**, select **Add apps** again, or connect the app by hand. After
a connection made or removed by hand, or a renamed HA Media Apps driver, it
updates when the driver next starts.

Programming can send transport and navigation commands to the app. They go to
every player the app is connected to, since Programming names no room. To open
the app from Programming, use **Launch App** on the Media Player.
