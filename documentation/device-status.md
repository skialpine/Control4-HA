## When Something Is Wrong

Open **Device Setup**. The status says what is wrong.

| What you see                | What to do                                                                                             |
| --------------------------- | ------------------------------------------------------------------------------------------------------ |
| Not configured              | Choose a device. If you can't, connect this driver to HA Extend Connector in Composer **Connections**. |
| Waiting for device          | Wait for Home Assistant to report its state. If it stays, check the device in Home Assistant.          |
| Device unavailable          | Check the device in Home Assistant, then choose **Refresh device state** if it appears.                |
| Home Assistant disconnected | Check **Driver Status** on HA Extend Connector.                                                        |
| Waiting for buttons         | Check the device in HA Gesture Bridge.                                                                 |
| Setup needs attention       | Choose **Retry setup**, or choose the device again.                                                    |

**Print device diagnostics to Lua** under **Actions** shows why the last command
failed, in Composer's Lua tab. Copy that report for a support request.
