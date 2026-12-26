# <span style="color:#109EFF">Home Assistant Select</span>

<!-- #embed ../../../../documentation/from-connector.md -->

Use Quick Setup on HA Extend Connector to add a select entity, such as a device
mode or a scene list, to a Control4 room. To choose a different entity later,
open **Device Setup** on the driver.

The driver adds one Programming event for each option the entity offers, and
runs it when Home Assistant confirms that option as the selection. Composer
**Properties** shows the current option, and Programming can read it through the
**Selected Option** variable. **Options** lists the options the entity offers
now.

Use **Set Option** in Programming to choose an option. Its list comes from the
current entity. If a saved action names an option the entity no longer offers,
the driver sends nothing and shows the current options in the **Last Command
Result** variable. An option keeps its Programming event after the entity stops
offering it, so saved Programming is not lost. Programming can check **Select
entity is available**, and **Device became unavailable** runs when the entity
stops reporting.
