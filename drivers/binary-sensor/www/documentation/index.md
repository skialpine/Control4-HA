# <span style="color:#109EFF">Home Assistant Binary Sensor</span>

<!-- #embed ../../../../documentation/from-connector.md -->

Use Quick Setup on HA Extend Connector to add the sensor to the Control4 room
where it belongs. To change the choice later, open **Device Setup** on the
sensor and choose it by name. Composer **Properties** shows its current signal,
such as Open, Closed, Occupied or No motion.

In Composer **Connections**, use **Contact Sensor** to supply a contact signal
to a compatible device. The contact opens when Home Assistant reports an active
signal and closes when it reports an inactive signal. Programming can test the
confirmed active or inactive signal, check availability, and respond to either
transition or a loss of signal. During an outage the contact connection keeps
its last value. Check **Sensor is available** before relying on a reading.
Reconnecting initializes the contact from the current state.

To be told about the sensor without Programming, set **Notify when active**,
**Notify when inactive** or **Notify when unavailable** in Properties.

<!-- #embed ../../../../documentation/notifications.md -->

A notification names the sensor and its new signal, such as Wet or Open. Losing
the connection to Home Assistant does not count as the sensor becoming
unavailable; HA Extend Connector can notify about that.

A guided migration from an older Home Assistant Binary Sensor driver carries its
notification choices and email address to these settings. If its automatic
notifications were turned off, the Notify settings stay Off.

The package retains the legacy HA Binary Sensor identity and contact output for
an in-place update. Verify the selected sensor and the connected contact after
updating the drivers on a backed-up project.
