#requires -Version 5.1
<#
.SYNOPSIS
    Displays escalating restart reminders based on Windows device uptime.

.DESCRIPTION
    Intended for use as a Microsoft Intune Remediations remediation script.
    The script displays one reminder at the first-warning threshold, another at
    the second-warning threshold, and schedules a restart at the forced-restart
    threshold. Reminder state is reset after Windows records a new boot time.

    IMPORTANT: Run this script using the logged-on user's credentials. WPF UI
    cannot be shown to the signed-in user from the SYSTEM session, and this
    script intentionally stores per-user state under HKCU.
#>

[CmdletBinding()]
param(
    [ValidateRange(1, 8760)]
    [double]$FirstWarningHours = 168,

    [ValidateRange(1, 8760)]
    [double]$SecondWarningHours = 192,

    [ValidateRange(1, 8760)]
    [double]$ForcedRestartHours = 204,

    [ValidateRange(1, 1440)]
    [int]$ForcedRestartDelayMinutes = 60,

    [ValidateRange(1, 1440)]
    [int]$PopupTimeoutMinutes = 15,

    [ValidateRange(5, 3600)]
    [int]$RestartNowDelaySeconds = 60,

    [ValidateNotNullOrEmpty()]
    [string]$OrganizationName = 'IT',

    [ValidateNotNullOrEmpty()]
    [string]$RegistryPath = 'HKCU:\Software\RestartReminder'
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

if (-not ($FirstWarningHours -lt $SecondWarningHours -and $SecondWarningHours -lt $ForcedRestartHours)) {
    throw 'Thresholds must be ordered: FirstWarningHours < SecondWarningHours < ForcedRestartHours.'
}

$logFolder = Join-Path $env:LOCALAPPDATA 'RestartReminder\Logs'
$logFile = Join-Path $logFolder 'RestartReminder.log'
$maxLogSizeBytes = 2MB

function Initialize-Log {
    if (-not (Test-Path -LiteralPath $logFolder)) {
        New-Item -Path $logFolder -ItemType Directory -Force | Out-Null
    }

    if ((Test-Path -LiteralPath $logFile) -and (Get-Item -LiteralPath $logFile).Length -ge $maxLogSizeBytes) {
        $archivePath = Join-Path $logFolder 'RestartReminder.previous.log'
        Move-Item -LiteralPath $logFile -Destination $archivePath -Force
    }
}

function Write-Log {
    param(
        [Parameter(Mandatory)]
        [string]$Message,

        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )

    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'
    Add-Content -LiteralPath $logFile -Value "$timestamp [$Level] $Message" -Encoding UTF8
}

function Set-ReminderFlag {
    param([Parameter(Mandatory)][string]$Name)

    New-ItemProperty -Path $RegistryPath -Name $Name -Value 1 -PropertyType DWord -Force | Out-Null
    Write-Log "Set registry flag '$Name'."
}

function Invoke-RestartCommand {
    param(
        [Parameter(Mandatory)][ValidateRange(0, 315360000)][int]$DelaySeconds,
        [Parameter(Mandatory)][string]$Reason
    )

    & "$env:SystemRoot\System32\shutdown.exe" /r /t $DelaySeconds /c $Reason
    $exitCode = $LASTEXITCODE
    Write-Log "shutdown.exe returned exit code $exitCode."

    if ($exitCode -ne 0) {
        throw "Unable to schedule restart. shutdown.exe returned exit code $exitCode."
    }
}

function ConvertTo-XamlText {
    param([AllowEmptyString()][string]$Text)
    return [System.Security.SecurityElement]::Escape($Text)
}

function Show-RestartPopup {
    param(
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][string]$Message
    )

    Write-Log "Opening popup '$Title'."
    $reader = $null
    $popupTimer = $null

    try {
        Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase -ErrorAction Stop

        $safeTitle = ConvertTo-XamlText $Title
        $safeMessage = ConvertTo-XamlText $Message

        [xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="$safeTitle"
        Height="275"
        Width="520"
        Topmost="True"
        WindowStartupLocation="CenterScreen"
        ResizeMode="NoResize"
        ShowInTaskbar="True"
        WindowStyle="ToolWindow">
    <Grid Margin="24">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto" />
            <RowDefinition Height="*" />
            <RowDefinition Height="Auto" />
        </Grid.RowDefinitions>
        <TextBlock Grid.Row="0" FontSize="18" FontWeight="Bold" Text="$safeTitle" />
        <TextBlock Grid.Row="1" Margin="0,16,0,20" TextWrapping="Wrap" Text="$safeMessage" />
        <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Center">
            <Button Name="AcknowledgeButton" Width="120" Height="36" Margin="0,0,12,0">Acknowledge</Button>
            <Button Name="RestartButton" Width="120" Height="36">Restart Now</Button>
        </StackPanel>
    </Grid>
</Window>
"@

        $reader = [System.Xml.XmlNodeReader]::new($xaml)
        $window = [Windows.Markup.XamlReader]::Load($reader)
        $acknowledgeButton = $window.FindName('AcknowledgeButton')
        $restartButton = $window.FindName('RestartButton')

        if ($null -eq $acknowledgeButton -or $null -eq $restartButton) {
            throw 'One or more popup controls could not be loaded.'
        }

        $popupState = [pscustomobject]@{
            Result = 'NoSelection'
            AllowClose = $false
        }

        $acknowledgeButton.Add_Click({
            $popupState.Result = 'Acknowledge'
            $popupState.AllowClose = $true
            $window.Close()
        })

        $restartButton.Add_Click({
            $popupState.Result = 'RestartNow'
            $popupState.AllowClose = $true
            $window.Close()
        })

        $window.Add_Closing({
            param($sender, $eventArgs)
            if (-not $popupState.AllowClose) {
                $eventArgs.Cancel = $true
                Write-Log 'Blocked a popup close attempt.' 'WARN'
                $window.Activate() | Out-Null
            }
        })

        $popupTimer = [System.Windows.Threading.DispatcherTimer]::new()
        $popupTimer.Interval = [TimeSpan]::FromMinutes($PopupTimeoutMinutes)
        $popupTimer.Add_Tick({
            $popupTimer.Stop()
            $popupState.Result = 'PopupTimedOut'
            $popupState.AllowClose = $true
            Write-Log "Popup timed out after $PopupTimeoutMinutes minute(s)." 'WARN'
            $window.Close()
        })
        $popupTimer.Start()

        [void]$window.ShowDialog()
        Write-Log "Popup closed with result '$($popupState.Result)'."
        return $popupState.Result
    }
    catch {
        Write-Log "Popup error: $($_.Exception.GetType().FullName): $($_.Exception.Message)" 'ERROR'
        return 'PopupFailed'
    }
    finally {
        if ($null -ne $popupTimer) { $popupTimer.Stop() }
        if ($null -ne $reader) { $reader.Close() }
    }
}

try {
    Initialize-Log
    Write-Log '========== Script started =========='
    Write-Log "User=$env:USERDOMAIN\$env:USERNAME; PowerShell=$($PSVersionTable.PSVersion); PID=$PID."

    if (-not [Environment]::UserInteractive) {
        throw 'No interactive user session is available. Configure the Intune remediation to run using logged-on credentials.'
    }

    if (-not (Test-Path -LiteralPath $RegistryPath)) {
        New-Item -Path $RegistryPath -Force | Out-Null
        Write-Log "Created registry path '$RegistryPath'."
    }

    $currentBootTime = (Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime
    $storedBootTimeText = (Get-ItemProperty -Path $RegistryPath -Name BootTime -ErrorAction SilentlyContinue).BootTime
    $bootChanged = $true

    if (-not [string]::IsNullOrWhiteSpace($storedBootTimeText)) {
        $storedBootTime = [DateTimeOffset]::MinValue
        if ([DateTimeOffset]::TryParse($storedBootTimeText, [ref]$storedBootTime)) {
            $currentBootOffset = [DateTimeOffset]$currentBootTime
            $differenceSeconds = [math]::Abs(
                ($currentBootOffset.ToUniversalTime() - $storedBootTime.ToUniversalTime()).TotalSeconds
            )
            $bootChanged = $differenceSeconds -gt 2
        }
        else {
            Write-Log 'Stored boot time could not be parsed and will be replaced.' 'WARN'
        }
    }

    if ($bootChanged) {
        'FirstWarningShown', 'SecondWarningShown', 'ForcedRestartScheduled' | ForEach-Object {
            Remove-ItemProperty -Path $RegistryPath -Name $_ -ErrorAction SilentlyContinue
        }
        New-ItemProperty -Path $RegistryPath -Name BootTime -Value $currentBootTime.ToString('o') -PropertyType String -Force | Out-Null
        Write-Log 'Stored current boot time and cleared reminder flags.'
    }

    $state = Get-ItemProperty -Path $RegistryPath
    $firstWarningProperty = $state.PSObject.Properties['FirstWarningShown']
    $secondWarningProperty = $state.PSObject.Properties['SecondWarningShown']
    $forcedRestartProperty = $state.PSObject.Properties['ForcedRestartScheduled']
    $firstWarningShown = $null -ne $firstWarningProperty -and $firstWarningProperty.Value -eq 1
    $secondWarningShown = $null -ne $secondWarningProperty -and $secondWarningProperty.Value -eq 1
    $forcedRestartScheduled = $null -ne $forcedRestartProperty -and $forcedRestartProperty.Value -eq 1
    $uptimeHours = ((Get-Date) - $currentBootTime).TotalHours
    Write-Log "Uptime=$([math]::Round($uptimeHours, 2)) hour(s)."

    if ($uptimeHours -ge $ForcedRestartHours) {
        if (-not $forcedRestartScheduled) {
            $choice = Show-RestartPopup `
                -Title "$OrganizationName: Restart Required" `
                -Message "This computer has exceeded $ForcedRestartHours hours without a restart and will automatically restart in $ForcedRestartDelayMinutes minutes.`n`nSave your work and restart as soon as possible."

            if ($choice -eq 'RestartNow') {
                $delaySeconds = $RestartNowDelaySeconds
                $reason = 'Restart initiated by the signed-in user.'
            }
            else {
                # At the forced threshold, a failed or unattended popup must not bypass enforcement.
                $delaySeconds = $ForcedRestartDelayMinutes * 60
                $reason = 'Required restart due to excessive uptime.'
            }

            Invoke-RestartCommand -DelaySeconds $delaySeconds -Reason $reason
            Set-ReminderFlag -Name 'ForcedRestartScheduled'
        }
        else {
            Write-Log 'A forced restart was already scheduled; no additional action was taken.'
        }
    }
    elseif ($uptimeHours -ge $SecondWarningHours) {
        if (-not $secondWarningShown) {
            $choice = Show-RestartPopup `
                -Title "$OrganizationName: Restart Required Soon" `
                -Message "This computer has exceeded $SecondWarningHours hours without a restart.`n`nIt will automatically restart after reaching $ForcedRestartHours hours of uptime. Save your work and restart as soon as possible."

            if ($choice -eq 'RestartNow') {
                Invoke-RestartCommand -DelaySeconds $RestartNowDelaySeconds -Reason 'Restart initiated by the signed-in user.'
            }
            if ($choice -in 'Acknowledge', 'RestartNow') {
                Set-ReminderFlag -Name 'SecondWarningShown'
            }
        }
    }
    elseif ($uptimeHours -ge $FirstWarningHours) {
        if (-not $firstWarningShown) {
            $choice = Show-RestartPopup `
                -Title "$OrganizationName: Restart Recommended" `
                -Message "This computer has exceeded $FirstWarningHours hours without a restart. Please restart at your earliest convenience."

            if ($choice -eq 'RestartNow') {
                Invoke-RestartCommand -DelaySeconds $RestartNowDelaySeconds -Reason 'Restart initiated by the signed-in user.'
            }
            if ($choice -in 'Acknowledge', 'RestartNow') {
                Set-ReminderFlag -Name 'FirstWarningShown'
            }
        }
    }
    else {
        Write-Log 'Uptime is below the first-warning threshold; no action was taken.'
    }

    Write-Log '========== Script finished successfully =========='
    exit 0
}
catch {
    try {
        if (-not (Test-Path -LiteralPath $logFolder)) { Initialize-Log }
        Write-Log "Unhandled error: $($_.Exception.GetType().FullName): $($_.Exception.Message)" 'ERROR'
        Write-Log '========== Script failed ==========' 'ERROR'
    }
    catch {
        Write-Error "Restart reminder failed and could not write to its log: $($_.Exception.Message)"
    }
    exit 1
}
