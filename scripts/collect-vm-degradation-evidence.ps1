[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$CaseId,
    [string]$OutputRoot = "C:\Temp\vm-degradation-evidence",
    [ValidateSet("before", "during", "after")]
    [string]$Phase = "during",
    [int]$PerfSampleSeconds = 60,
    [int]$PerfIntervalSeconds = 5,
    [string]$ResourceGroupName,
    [string]$VmName,
    [string]$SubscriptionId,
    [switch]$CollectAzure
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Write-Info {
    param([string]$Message)
    Write-Host "[INFO] $Message"
}

function Ensure-Dir {
    param([string]$Path)
    if (-not (Test-Path -Path $Path)) {
        New-Item -Path $Path -ItemType Directory -Force | Out-Null
    }
}

function Save-Text {
    param(
        [string]$Path,
        [string]$Text
    )
    Set-Content -Path $Path -Value $Text -Encoding UTF8
}

$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$caseFolder = Join-Path $OutputRoot $CaseId
$runFolder = Join-Path $caseFolder ("{0}-{1}" -f $Phase, $timestamp)

Ensure-Dir -Path $runFolder

$meta = [ordered]@{
    CaseId = $CaseId
    Phase = $Phase
    TimestampUtc = (Get-Date).ToUniversalTime().ToString("o")
    Hostname = $env:COMPUTERNAME
    User = "$env:USERDOMAIN\$env:USERNAME"
    Script = $MyInvocation.MyCommand.Path
    PerfSampleSeconds = $PerfSampleSeconds
    PerfIntervalSeconds = $PerfIntervalSeconds
    CollectAzure = [bool]$CollectAzure
    ResourceGroupName = $ResourceGroupName
    VmName = $VmName
    SubscriptionId = $SubscriptionId
}
$meta | ConvertTo-Json -Depth 4 | Set-Content -Path (Join-Path $runFolder "metadata.json") -Encoding UTF8

Write-Info "Evidence folder: $runFolder"

# 1) Commands and execution context
$historyPath = Join-Path $runFolder "commands-history.txt"
$lastCommands = Get-History | Select-Object -Last 100 | Format-Table -AutoSize | Out-String
Save-Text -Path $historyPath -Text $lastCommands

$contextPath = Join-Path $runFolder "session-context.txt"
$contextText = @(
    "Timestamp UTC: $((Get-Date).ToUniversalTime().ToString('o'))"
    "Current Path: $(Get-Location)"
    "PowerShell Version: $($PSVersionTable.PSVersion)"
    "Execution Policy: $(Get-ExecutionPolicy -List | Out-String)"
) -join [Environment]::NewLine
Save-Text -Path $contextPath -Text $contextText

# 2) Performance counters snapshot window
$perfCsv = Join-Path $runFolder "perf-counters.csv"
$counters = @(
    '\Processor(_Total)\% Processor Time',
    '\Memory\% Committed Bytes In Use',
    '\LogicalDisk(_Total)\% Free Space',
    '\PhysicalDisk(_Total)\Avg. Disk sec/Transfer',
    '\Network Interface(*)\Bytes Total/sec'
)

$maxSamples = [Math]::Max(1, [int]($PerfSampleSeconds / [Math]::Max(1, $PerfIntervalSeconds)))
Get-Counter -Counter $counters -SampleInterval $PerfIntervalSeconds -MaxSamples $maxSamples |
    Export-Counter -Path $perfCsv -FileFormat CSV -Force

# 3) Core machine state
Get-Process | Sort-Object CPU -Descending | Select-Object -First 30 |
    Export-Csv -Path (Join-Path $runFolder "top-processes.csv") -NoTypeInformation

Get-CimInstance Win32_OperatingSystem |
    Select-Object CSName, LastBootUpTime, FreePhysicalMemory, TotalVisibleMemorySize |
    Export-Csv -Path (Join-Path $runFolder "os-memory.csv") -NoTypeInformation

Get-PSDrive -PSProvider FileSystem |
    Select-Object Name, Used, Free, Root |
    Export-Csv -Path (Join-Path $runFolder "disk-usage.csv") -NoTypeInformation

# 4) Event logs around degradation timeline
$startWindow = (Get-Date).AddMinutes(-30)
Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $startWindow } -ErrorAction SilentlyContinue |
    Select-Object TimeCreated, Id, LevelDisplayName, ProviderName, Message |
    Export-Csv -Path (Join-Path $runFolder "system-events.csv") -NoTypeInformation

Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = $startWindow } -ErrorAction SilentlyContinue |
    Select-Object TimeCreated, Id, LevelDisplayName, ProviderName, Message |
    Export-Csv -Path (Join-Path $runFolder "application-events.csv") -NoTypeInformation

# 5) Optional Azure evidence: metrics, activity logs, and alert state
if ($CollectAzure) {
    if (-not $ResourceGroupName -or -not $VmName -or -not $SubscriptionId) {
        throw "CollectAzure requires ResourceGroupName, VmName, and SubscriptionId."
    }

    $vmId = "/subscriptions/$SubscriptionId/resourceGroups/$ResourceGroupName/providers/Microsoft.Compute/virtualMachines/$VmName"
    $lbList = az network lb list -g $ResourceGroupName --query "[].id" -o tsv

    Save-Text -Path (Join-Path $runFolder "azure-resource-ids.txt") -Text ("VM: $vmId`nLBs:`n$lbList")

    az monitor metrics list --resource $vmId --metric "Percentage CPU,Available Memory Bytes,Network In Total,Network Out Total" --interval PT1M --output json |
        Set-Content -Path (Join-Path $runFolder "azure-vm-metrics.json") -Encoding UTF8

    az monitor activity-log list --resource-id $vmId --offset 2h --output json |
        Set-Content -Path (Join-Path $runFolder "azure-activity-log.json") -Encoding UTF8

    az monitor metrics alert list -g $ResourceGroupName --output json |
        Set-Content -Path (Join-Path $runFolder "azure-metric-alerts.json") -Encoding UTF8

    az monitor scheduled-query list -g $ResourceGroupName --output json |
        Set-Content -Path (Join-Path $runFolder "azure-log-alerts.json") -Encoding UTF8
}

# 6) Integrity hash for chain-of-custody style evidence packaging
$hashes = Get-ChildItem -Path $runFolder -File | ForEach-Object {
    $h = Get-FileHash -Path $_.FullName -Algorithm SHA256
    [PSCustomObject]@{
        FileName = $_.Name
        SHA256 = $h.Hash
    }
}
$hashes | Export-Csv -Path (Join-Path $runFolder "evidence-sha256.csv") -NoTypeInformation

Write-Info "Evidence collection completed successfully."
Write-Info "Artifacts saved to: $runFolder"
