# Edit Notes

## Detection script

1. Added comment-based help and a PowerShell 5.1 requirement.
2. Renamed the threshold to `DetectionThresholdDays` and exposed it as a validated parameter.
3. Changed the comparison from `-gt 7` to `-ge 7`. The original could report a device compliant at exactly seven days even though remediation begins at 168 hours.
4. Expanded output to days, hours, and minutes and included the configured threshold.
5. Retained fail-closed behavior on detection errors so Intune surfaces the problem and attempts remediation.

## Remediation script

1. Removed organization-specific names and registry paths. Branding is now set with `OrganizationName`; state defaults to `HKCU:\Software\RestartReminder`.
2. Converted operational values into validated parameters and added a guard requiring thresholds to be in ascending order.
3. Moved user-context logs from `C:\Temp` to `%LOCALAPPDATA%\RestartReminder\Logs`. This avoids a shared, broadly writable location and matches the script's required logged-on-user context.
4. Added simple 2 MB log rotation.
5. Added an explicit interactive-session check with an actionable error for incorrect Intune configuration.
6. Escaped title and message values before inserting them into XAML so characters such as `&`, `<`, and `>` cannot break the window definition.
7. Replaced script-scoped popup variables with a state object local to the function, reducing cross-call state leakage.
8. Kept the protected close behavior and 15-minute timeout.
9. Kept forced-threshold fail-safe behavior: if the popup times out or cannot open, the delayed restart is still scheduled.
10. Renamed the registry values to generic first-warning and second-warning names.
11. Added safe handling when a registry property does not yet exist under StrictMode.
12. Used the explicit `%SystemRoot%\System32\shutdown.exe` path and validated its exit code.
13. Added public-facing help, comments, consistent naming, and README deployment guidance.

## Important behavior retained

- One reminder per threshold per boot.
- State reset after a successful restart.
- Restart Now schedules a restart after 60 seconds by default.
- Final enforcement occurs at 204 hours with a 60-minute grace period by default.
- Earlier popup failures do not count as acknowledgement, allowing the reminder to be attempted again on the next Intune run.

## Known limitation documented instead of hidden

If an administrator or user with sufficient rights runs `shutdown.exe /a` after the forced restart is scheduled, the registry flag remains set. The script will not schedule another restart during that boot unless `ForcedRestartScheduled` is removed. Automatically proving that a shutdown remains pending is not exposed through a clean, dependable Windows API suitable for this lightweight script, so the repository documents the test/reset procedure.
