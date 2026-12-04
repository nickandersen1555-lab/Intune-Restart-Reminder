#requires -Version 5.1
<#
.SYNOPSIS
    Detects whether a Windows device has exceeded the configured uptime threshold.

.DESCRIPTION
    Intended for use as a Microsoft Intune Remediations detection script. Returns
    exit code 1 when the device uptime is greater than or equal to the threshold,
    which causes Intune to run the paired remediation script.

.NOTES
    Run this script using the logged-on user's credentials when paired with the
    interactive remediation script.
#>

[CmdletBinding()]
param(
    [ValidateRange(1, 365)]
    [double]$DetectionThresholdDays = 7
)

$ErrorActionPreference = 'Stop'

try {
    $lastBootTime = (Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime
    $uptime = (Get-Date) - $lastBootTime
    $uptimeDisplay = '{0} day(s), {1} hour(s), {2} minute(s)' -f `
        [math]::Floor($uptime.TotalDays), $uptime.Hours, $uptime.Minutes

    if ($uptime.TotalDays -ge $DetectionThresholdDays) {
        Write-Output "Non-compliant: Uptime is $uptimeDisplay; threshold is $DetectionThresholdDays day(s)."
        exit 1
    }

    Write-Output "Compliant: Uptime is $uptimeDisplay; threshold is $DetectionThresholdDays day(s)."
    exit 0
}
catch {
    # Fail closed so Intune reports the detection problem and attempts remediation.
    Write-Output "Detection error: $($_.Exception.Message)"
    exit 1
}
