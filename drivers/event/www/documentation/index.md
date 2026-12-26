# <span style="color:#109EFF">Home Assistant Event</span>

<!-- #embed ../../../../documentation/from-connector.md -->

Use Quick Setup on HA Extend Connector to add an event entity, such as a
doorbell or a remote's button, to a Control4 room. To choose a different entity
later, open **Device Setup** on the driver.

The driver adds one Programming event for each event type the entity reports,
such as **pressed** or **double_press**, and runs it once each time Home
Assistant reports a new event of that type. An event that happened while the
driver was disconnected does not run when it reconnects. Composer **Properties**
shows the last event and its time, and Programming can read them through the
**Last Event Type** and **Last Event Time** variables.

An event type keeps its Programming event after the entity stops reporting it,
so saved Programming is not lost. It does not run unless the entity reports that
type again. Programming can check **Event entity is available**, and **Device
became unavailable** runs when the entity stops reporting.
