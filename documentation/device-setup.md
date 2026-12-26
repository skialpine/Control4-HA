Add this driver with **Quick Setup** on HA Extend Connector, which also chooses
its device. To choose another one later:

1. Open **Device Setup** and choose **Change device**.
1. Search by name, room or exact Home Assistant entity ID. Choose **Reload
   devices** if the list is out of date.
1. Select a result and choose **Use selected device**.

**Selected Device** in Properties names your choice. When a wall control
operates a different light or switch, **Controls** names what it operates. If
the project has several HA Extend Connectors, connect this driver to the right
one in Composer **Connections**.

The buttons and indicator lights of wall controls and remotes need the optional
[HA Gesture Bridge](https://github.com/skialpine/HA-Gesture-Bridge) in Home
Assistant.
