# Update the drivers

In Composer, open **Properties** on Home Assistant Connection and choose an
**Update channel**: **Production** for stable releases, or **Pre-release** to
include previews. While the suite has only prereleases, choose **Pre-release**.
In **Actions**, run **Check for driver updates** to install a newer release from
that channel. **Driver update status** in Properties shows progress, or says why
the check could not finish. **Driver Version** shows the installed release.
**Automatic Updates** is off by default. Turn it on to check and install updates
shortly after you turn it on or the controller starts, and then daily.

An update installs every driver of the release, checks each file before
replacing anything, and updates Home Assistant Connection last. It keeps a copy
of each driver file it replaces until the update finishes, and puts a file back
if writing its replacement fails. Update by hand instead when the project has
more than one Home Assistant Connection, or when a certificate file is kept in
the driver's folder rather than pasted into Properties, since an update replaces
that folder: import Home Assistant Connection from the release first. It carries
every driver of the release and updates each one in place when it loads. Then
check each driver's **Device Setup** tab.

If an update stops partway through, **Driver update status** lists the drivers
still to install and those already done. Run **Check for driver updates** to
finish it. If it was a prerelease, choose **Pre-release** first. If the
project's drivers change during an update, for example a device is added or a
driver is imported by hand, the update stops: **Driver update status** lists the
drivers it updated, and **Check for driver updates** starts a new update for the
rest. Turning **Automatic Updates** off stops scheduled checks and any scheduled
installation still in progress. After an interrupted update, check each affected
driver's device, connections, control and state. If you cannot restore a working
setup, restore the project backup and import the drivers from the release it
used.
