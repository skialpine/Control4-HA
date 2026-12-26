# <span style="color:#109EFF">Home Assistant Garage Door</span>

<!-- #embed ../../../../documentation/from-connector.md -->

On HA Extend Connector, open **Quick Setup** and choose **Garage doors**. Select
the door, check its room, and confirm. To select a different door later, open
**Device Setup**.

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
unknown.

A controller with a single Open-Close relay input can use **Relay** instead.
Each time the controller closes or pulses it, **Relay** acts like **Toggle**;
releasing it does nothing. The Open, Close and Stop relays work the same way:
each acts when the controller closes or pulses it.

## Keypads and Programming

Connect a keypad button to **Close Button Link**, **Open Button Link** or
**Toggle Button Link**, or to **Step-by-Step Button Link**, which stops a moving
door that can stop and otherwise acts like **Toggle**. In Programming, **Open**,
**Close**, **Stop**, **Toggle** and **Set Position** control the door.
**Toggle** closes an open or opening door and opens a closed or closing one.
**Stop** and **Set Position** work only when the door reports that it supports
them. Events report when the door opens, closes, starts opening or closing, or
becomes unavailable, and the conditions **Door is open**, **Door is closed** and
**Door is available** follow the same state. **Door status** in Properties shows
it too.

If Home Assistant shows the opener's light as its own device, add it with Quick
Setup as a Light in the same room. Add a remote lockout the same way, for
example as a Lock named **Lock remotes**.

## Updating a BP Garage Door

This driver keeps the BP Garage Door file name, model and connections.
Installing HA Extend Connector updates an existing BP Garage Door in place: its
room, relay, contacts, keypad links, Programming and selected door are kept.
After the update, open **Device Setup** to confirm the selected door. The update
also adds the Open Door, Close Door and Stop Door relays; connect them as above
to use a Relay Garage Door Controller with separate inputs. The BP Garage Door
opened the door when its relay opened and closed it when the relay closed, so a
pulse left the door open; this driver's **Relay** acts like **Toggle** instead.

## Moving from a legacy Blind

A legacy Home Assistant Blind that controls a garage door moves to this driver
with a guided migration in **Quick Setup**. Its Step-by-Step link, relay and
both contacts move to this driver's connections. Programming on the blind's
**Open**, **Fully Closed**, **Opening** and **Closing** events moves to **Door
opened**, **Door closed**, **Door started opening** and **Door started
closing**, and **State Unavailable** moves to **Door became unavailable**. This
driver has no blind control, so the room's blind tile goes away; add a Relay
Garage Door Controller as above for garage door control in the Control4 app.
