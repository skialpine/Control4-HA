# Update the drivers

In Composer, open the Coordinator's **Properties** to choose an **Update
channel**. Production selects stable releases and Pre-release includes previews.
In **Actions**, run **Check for driver updates** to install a newer verified
release from the selected channel. **Driver update status** in Properties
reports progress or explains why the check could not finish. **Driver Version**
shows the installed revision. **Automatic Updates** is off by default. Turn it
on to check and install updates shortly after enablement or startup and then
daily.

The configured GitHub repository is `skialpine/Control4-HA`. When a compatible
release is available, the status reports its revision. A partial release or
failed integrity check should be corrected in the release before installing. The
Coordinator stages every required archive before replacing any drivers. It
retains the previous archive bytes and installs the Coordinator last. Projects
with multiple Coordinators, or a certificate file kept in the Coordinator's
folder instead of pasted into Properties, need an installer-managed update: an
update replaces the files in that folder. To update a project manually, use
exact matching packages, update installed children first and Coordinator last,
then verify each original selection and binding.

If an installation stops partway through, **Driver update status** lists the
pending packages first and shows which packages have completed. Run **Check for
driver updates** to resume the saved batch. If the pending batch is a
prerelease, select **Pre-release** before running the check. An update saved
before channel verification needs installer review. Turning **Automatic
Updates** off stops scheduled checks and further package writes from a scheduled
installation. If files or installed drivers changed, have the installer review
the project and the same complete package set. Recheck selection, connections,
control and feedback on each affected driver. If the update changed project
settings or links and recovery cannot be verified, use the saved Control4
project backup and the corresponding driver packages to restore the working
setup.
