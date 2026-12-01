# Home Assistant Garage Door

On Home Assistant Connection, open **Quick Setup** and choose **Garage doors**.
Select the door, check its room, and confirm. To select a different door later,
open **Device Setup**.

## Use a Relay Garage Door Controller

Control4's **Relay Garage Door Controller (OS2.9+)** gives the room its garage
door control in the Control4 app, with open, close and stop, and its own events
such as **Did Not Close** and **Still Open**. Add it to the same room, and in
Composer **Connections** connect it to this driver:

| Relay Garage Door Controller | This driver                                |
| ---------------------------- | ------------------------------------------ |
| Open                         | Open Door Relay                            |
| Close                        | Close Door Relay                           |
| Stop                         | Stop Door Relay, if the door supports stop |
| Closed Contact               | Closed Contact                             |
| Opened Contact               | Opened Contact                             |

The contacts tell the controller where the door is. Only **Closed Contact** is
closed when the door is closed, and only **Opened Contact** when the door has
stopped open or partly open. Neither is closed while the door moves. Both are
closed when Home Assistant cannot report the door, which the controller shows as
unknown. The Open, Close and Stop relays act when the controller turns them on
or pulses them.

A controller with a single relay input can use **Relay** instead. Closing it
closes the door, opening it opens the door, and a toggle or pulse opens a closed
door or closes an open one.

## Keypads and Programming

Connect a keypad button to **Open Button Link**, **Close Button Link** or
**Toggle Button Link**. In Programming, **Open**, **Close**, **Stop**,
**Toggle** and **Set Position** control the door. **Toggle** needs a door that
is open or closed, not moving. **Stop** and **Set Position** work only when the
door reports that it supports them. Events report when the door opens, closes,
starts opening or closing, or becomes unavailable, and the conditions **Door is
open**, **Door is closed** and **Door is available** follow the same state.
**Door status** in Properties shows it too.

If Home Assistant shows the opener's light as its own device, add it with Quick
Setup as a Light in the same room. Add a remote lockout the same way, for
example as a Lock named **Lock remotes**.

## Updating a BP Garage Door

This driver keeps the BP Garage Door file name, model and connections. Importing
it updates an existing BP Garage Door in place: its room, relay, contacts,
keypad links, Programming and selected door are kept. After the update, open
**Device Setup** to confirm the selected door. The update also adds the Open
Door, Close Door and Stop Door relays; connect them as above to use a Relay
Garage Door Controller with separate inputs.
