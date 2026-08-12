[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch]$DryRun,
    [switch]$Stop,
    [switch]$EnableCpu = $true,
    [switch]$EnableMemory,
    [switch]$EnableDisk,
    [ValidateRange(1, 900)]
    [int]$DurationSeconds = 300,
    [ValidateRange(1, 80)]
    [int]$CpuThreads = 2,
    [ValidateRange(128, 1024)]
    [int]$MemoryMB = 256,
    [ValidateRange(1, 200)]
    [int]$DiskWriteMB = 50,
    [ValidateRange(1, 95)]
    [int]$MaxCpuPercent = 85,
    [ValidateRange(1, 95)]
    [int]$MaxMemoryPercent = 85,
    [ValidateRange(1, 95)]
    [int]$MaxDiskPercent = 90,
    [string]$WorkDir = "C:\Temp\vm-chaos"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$global:LockFile = Join-Path $WorkDir "degradation.lock"
$global:PayloadFile = Join-Path $WorkDir "disk-pressure.bin"
$global:WorkerScript = Join-Path $WorkDir "cpu-worker.ps1"

function Write-Info {
    param([string]$Message)
    Write-Host "[INFO] $Message"
}

function Write-WarnMsg {
    param([string]$Message)
    Write-Warning $Message
}

function Ensure-WorkDir {
    if (-not (Test-Path -Path $WorkDir)) {
        New-Item -Path $WorkDir -ItemType Directory -Force | Out-Null
    }
}

function Test-SystemBounds {
    $os = Get-CimInstance Win32_OperatingSystem
    $cpuSample = Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 1
    $cpuCurrent = [int][math]::Round($cpuSample.CounterSamples[0].CookedValue)

    $totalMemBytes = [double]$os.TotalVisibleMemorySize * 1KB
    $freeMemBytes = [double]$os.FreePhysicalMemory * 1KB
    $usedMemPercent = [int][math]::Round((($totalMemBytes - $freeMemBytes) / $totalMemBytes) * 100)

    $driveLetter = ([System.IO.Path]::GetPathRoot($WorkDir)).TrimEnd('\\')
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$driveLetter'"
    if (-not $disk) {
        throw "Unable to find disk metrics for drive $driveLetter"
    }
    $usedDiskPercent = if ($disk.Size -gt 0) {
        [int][math]::Round((($disk.Size - $disk.FreeSpace) / $disk.Size) * 100)
    }
    else {
        0
    }

    Write-Info "Current usage: CPU ${cpuCurrent}% | Memory ${usedMemPercent}% | Disk ${usedDiskPercent}%"

    if ($cpuCurrent -ge $MaxCpuPercent) {
        throw "Safety stop: CPU usage ($cpuCurrent%) already exceeds MaxCpuPercent ($MaxCpuPercent%)."
    }
    if ($usedMemPercent -ge $MaxMemoryPercent) {
        throw "Safety stop: Memory usage ($usedMemPercent%) already exceeds MaxMemoryPercent ($MaxMemoryPercent%)."
    }
    if ($usedDiskPercent -ge $MaxDiskPercent) {
        throw "Safety stop: Disk usage ($usedDiskPercent%) already exceeds MaxDiskPercent ($MaxDiskPercent%)."
    }
}

function Save-Lock {
    $state = [ordered]@{
        StartTime       = (Get-Date).ToString("o")
        DurationSeconds = $DurationSeconds
        EnableCpu       = $EnableCpu
        EnableMemory    = $EnableMemory
        EnableDisk      = $EnableDisk
        CpuThreads      = $CpuThreads
        MemoryMB        = $MemoryMB
        DiskWriteMB     = $DiskWriteMB
    }
    $state | ConvertTo-Json | Set-Content -Path $global:LockFile -Encoding UTF8
}

function Remove-Lock {
    if (Test-Path -Path $global:LockFile) {
        Remove-Item -Path $global:LockFile -Force
    }
}

function Stop-Degradation {
    Write-Info "Stopping active degradation workers if present..."
    Get-Process -Name "powershell" -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path -like "*System32*WindowsPowerShell*" } |
        ForEach-Object {
            try {
                $cmd = (Get-CimInstance Win32_Process -Filter "ProcessId=$($_.Id)").CommandLine
                if ($cmd -and $cmd -like "*cpu-worker.ps1*") {
                    Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
                }
            }
            catch {
            }
        }

    if (Test-Path -Path $global:PayloadFile) {
        Remove-Item -Path $global:PayloadFile -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path -Path $global:WorkerScript) {
        Remove-Item -Path $global:WorkerScript -Force -ErrorAction SilentlyContinue
    }
    Remove-Lock
    Write-Info "Degradation cleanup completed."
}

function Start-CpuPressure {
    param([int]$Threads, [datetime]$Until)

    $script = @"
param(
    [datetime]
    `$Until
)
while ((Get-Date) -lt `$Until) {
    `$n = 5000
    while (`$n -gt 0) {
        [void][Math]::Sqrt(`$n * 12345)
        `$n--
    }
}
"@

    $script | Set-Content -Path $global:WorkerScript -Encoding UTF8

    for ($i = 1; $i -le $Threads; $i++) {
        Start-Process -FilePath "powershell.exe" -ArgumentList "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $global:WorkerScript, "-Until", $Until.ToString("o") -WindowStyle Hidden | Out-Null
    }

    Write-Info "Started $Threads CPU worker process(es)."
}

function Start-MemoryPressure {
    param([int]$SizeMb)

    $bytes = $SizeMb * 1MB
    $buffer = New-Object byte[] $bytes
    for ($i = 0; $i -lt $buffer.Length; $i += 4096) {
        $buffer[$i] = 1
    }

    $script:MemoryHolder = $buffer
    Write-Info "Allocated approximately $SizeMb MB memory pressure in current process."
}

function Start-DiskPressure {
    param([int]$SizeMb)

    $bytes = $SizeMb * 1MB
    $stream = [System.IO.File]::Open($global:PayloadFile, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $chunk = New-Object byte[] (1MB)
        $remaining = $bytes
        while ($remaining -gt 0) {
            $toWrite = [Math]::Min($chunk.Length, $remaining)
            $stream.Write($chunk, 0, $toWrite)
            $remaining -= $toWrite
        }
        $stream.Flush()
    }
    finally {
        $stream.Dispose()
    }

    Write-Info "Wrote $SizeMb MB temporary disk payload at $global:PayloadFile."
}

try {
    Ensure-WorkDir

    if ($Stop) {
        if ($DryRun) {
            Write-Info "Dry-run: would stop all degradation workers and remove lock/payload files."
            exit 0
        }

        Stop-Degradation
        exit 0
    }

    if (Test-Path -Path $global:LockFile) {
        throw "Idempotency check failed: lock file exists at $global:LockFile. Use -Stop first."
    }

    if (-not ($EnableCpu -or $EnableMemory -or $EnableDisk)) {
        throw "Nothing to do: enable at least one scope (-EnableCpu, -EnableMemory, -EnableDisk)."
    }

    Test-SystemBounds

    if ($DryRun) {
        Write-Info "Dry-run summary:"
        Write-Info "DurationSeconds=$DurationSeconds, CpuThreads=$CpuThreads, MemoryMB=$MemoryMB, DiskWriteMB=$DiskWriteMB"
        Write-Info "Scopes: CPU=$EnableCpu, Memory=$EnableMemory, Disk=$EnableDisk"
        Write-Info "Safety thresholds: MaxCpuPercent=$MaxCpuPercent, MaxMemoryPercent=$MaxMemoryPercent, MaxDiskPercent=$MaxDiskPercent"
        Write-Info "No changes were made."
        exit 0
    }

    Save-Lock
    $until = (Get-Date).AddSeconds($DurationSeconds)

    if ($EnableCpu) {
        Start-CpuPressure -Threads $CpuThreads -Until $until
    }
    if ($EnableMemory) {
        Start-MemoryPressure -SizeMb $MemoryMB
    }
    if ($EnableDisk) {
        Start-DiskPressure -SizeMb $DiskWriteMB
    }

    Write-Info "Resource pressure is active for up to $DurationSeconds second(s)."
    Write-Info "Press Ctrl+C to abort early, then rerun with -Stop for cleanup."

    while ((Get-Date) -lt $until) {
        Start-Sleep -Seconds 2
    }

    Stop-Degradation
    Write-Info "Completed bounded degradation window successfully."
}
catch {
    Write-WarnMsg $_.Exception.Message
    if (-not $DryRun) {
        Stop-Degradation
    }
    exit 1
}
