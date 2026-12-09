# Update the drivers

The drivers update through the driver template's GitHub updater, the same one
Finite Labs' own drivers use. In Composer, open **Properties** on Home Assistant
Connection:

- **Automatic Updates** is on by default: every 30 minutes, Home Assistant
  Connection checks for a newer release and installs it. A project updated from
  an earlier release keeps the setting it had. In a project with more than one
  Home Assistant Connection, the one with the lowest device ID checks.
- **Update Channel** chooses **Production** for stable releases, or
  **Prerelease** to include previews.
- **Driver Version** shows the installed release.

To update now, run **Update Drivers** in **Actions**. It installs the newest
release on the chosen channel, and installs the current release again if there
is no newer one. It never installs an older release. To see what it did, set
**Log Mode** to **Print** first: the **Lua** tab says which drivers it updated,
that none needed an update, or why it could not finish.

An update downloads every driver it needs before it replaces any, then updates
the project's drivers one at a time and Home Assistant Connection last. It
updates only the drivers the project uses. When the new Home Assistant
Connection loads, it also puts its copy of every other driver of the release in
the controller's driver store, so a driver added later starts on that release.
If an update stops partway, run **Update Drivers** to install the rest: a
scheduled check does not finish it.

Releases up to 2026120701 cannot update themselves to a later release. Update
one of them by hand once: import Home Assistant Connection from the new release.
It carries every driver of the release and updates each one in place when it
loads. Then check **Update Channel**, which starts at **Production**.

Update by hand also when a certificate file is kept in Home Assistant
Connection's folder rather than pasted into Properties, since an update replaces
that folder. To go back to an earlier release, first set **Automatic Updates**
to **Off**, or the next check installs the newer release again. Then import the
earlier release's drivers by hand: Home Assistant Connection and each driver the
project uses. After an update stopped partway or a return to an earlier release,
check each affected driver's device, connections, control and state, and each
driver's **Device Setup** tab. If you cannot restore a working setup, restore
the project backup and import the drivers from the release it used.
