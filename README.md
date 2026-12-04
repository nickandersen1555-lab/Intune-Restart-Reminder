# Intune Restart Reminder

A pair of PowerShell scripts for Microsoft Intune Remediations that notify signed-in Windows users when a device has gone too long without restarting. The reminders escalate and can schedule an automatic restart after a configurable uptime threshold.

## Behavior

| Uptime | Default action |
|---|---|
| Less than 7 days | Compliant; no remediation |
| 7 days / 168 hours | One-time restart recommendation |
| 8 days / 192 hours | One-time restart warning |
| 8.5 days / 204 hours | Restart required; restart scheduled within 60 minutes |

At each prompt, the user can choose **Acknowledge** or **Restart Now**. The close button and Alt+F4 are blocked. A popup closes automatically after 15 minutes so the Intune remediation does not remain open indefinitely. At the forced threshold, timeout or popup failure still schedules the required restart.

## Files

- `Detect-RestartRequired.ps1`: Returns exit code `1` when uptime is at least 7 days, causing Intune to run remediation.
- `Invoke-RestartReminder.ps1`: Displays the appropriate WPF prompt, tracks reminder state, logs activity, and schedules restarts.

## Intune configuration

Create a Remediations script package in the Microsoft Intune admin center and upload the two scripts.

Use these settings:

| Setting | Value |
|---|---|
| Run this script using the logged-on credentials | **Yes** |
| Enforce script signature check | Based on your signing policy |
| Run script in 64-bit PowerShell | **Yes** |
| Schedule | Daily is recommended; hourly provides tighter threshold timing |

Running in the logged-on user's context is required because Windows isolates the SYSTEM session from the interactive desktop. It is also intentional because reminder state is stored per user under `HKCU`.

## Configuration

Edit the defaults in the `param()` blocks before upload:

### Detection

```powershell
[double]$DetectionThresholdDays = 7
```

### Remediation

```powershell
[double]$FirstWarningHours = 168
[double]$SecondWarningHours = 192
[double]$ForcedRestartHours = 204
[int]$ForcedRestartDelayMinutes = 60
[int]$PopupTimeoutMinutes = 15
[int]$RestartNowDelaySeconds = 60
[string]$OrganizationName = 'IT'
[string]$RegistryPath = 'HKCU:\Software\RestartReminder'
```

Keep the detection threshold aligned with the first-warning threshold. For example, 7 days in detection should correspond to 168 hours in remediation.

## State and logging

Reminder state is stored at:

```text
HKCU\Software\RestartReminder
```

Logs are written to:

```text
%LOCALAPPDATA%\RestartReminder\Logs\RestartReminder.log
```

The log rotates to `RestartReminder.previous.log` at approximately 2 MB. Reminder flags are cleared when the script detects a new Windows boot time.

## Testing safely

Before broad deployment:

1. Assign the package to a small Intune test group.
2. Temporarily use low thresholds, such as 1, 2, and 3 hours.
3. Set the forced restart delay to at least 15 minutes.
4. Confirm popup visibility, Intune detection output, registry state, and log output.
5. Test **Restart Now**, **Acknowledge**, popup timeout, Alt+F4, and the window close button.
6. Restore production thresholds before expanding the assignment.

To cancel a restart during testing, run the following promptly from an elevated prompt:

```powershell
shutdown.exe /a
```

If a forced restart is manually canceled, remove the `ForcedRestartScheduled` registry value before retesting. The script otherwise assumes the restart remains scheduled until the next boot.

## Operational notes

- This is designed for Windows PowerShell 5.1 and Windows desktop devices with WPF available.
- A user must be signed in for the popup to appear.
- Reminder state is per user. Shared devices can therefore present a reminder once to each user profile.
- Intune Remediations must run again after each threshold is crossed. A daily schedule can trigger up to roughly 24 hours after a threshold; an hourly schedule reduces that window.
- The script uses `shutdown.exe`, so saved and unsaved application behavior is controlled by Windows and the application. Test line-of-business applications before production use.

## License

No license is included by default. Add a license before publishing if you want others to copy, modify, or redistribute the project. The MIT License is a common permissive option for this type of repository.
