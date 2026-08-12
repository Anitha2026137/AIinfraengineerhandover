[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$Lint,
    [string]$WorkDir = "C:\Temp\vm-chaos",
    [string]$TargetScriptPath = ".\vm-performance-degradation.ps1"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$LockFile = Join-Path $WorkDir "degradation.lock"
$PayloadFile = Join-Path $WorkDir "disk-pressure.bin"
$WorkerScript = Join-Path $WorkDir "cpu-worker.ps1"

function Write-Info {
    param([string]$Message)
    Write-Host "[INFO] $Message"
}

function Write-WarnMsg {
    param([string]$Message)
    Write-Warning $Message
}

function Test-BoundedScope {
    $resolved = [System.IO.Path]::GetFullPath($WorkDir)
    $resolved = $resolved.TrimEnd('\\')

    if ($resolved.Length -lt 7) {
        throw "Bounded scope check failed: WorkDir path is too short or unsafe: $resolved"
    }

    if ($resolved -match '^[A-Za-z]:$') {
        throw "Bounded scope check failed: WorkDir cannot be a drive root."
    }

    $blocked = @(
        "C:\\",
        "C:\\Windows",
        "C:\\Program Files",
        "C:\\Program Files (x86)",
        "C:\\Users"
    )

    if ($blocked -contains $resolved) {
        throw "Bounded scope check failed: WorkDir cannot be a protected system path: $resolved"
    }

    return $resolved
}

function Invoke-Lint {
    param([string]$ScriptPath)

    if (-not (Test-Path -Path $ScriptPath)) {
        throw "Linting failed: script not found at $ScriptPath"
    }

    $cmd = Get-Command Invoke-ScriptAnalyzer -ErrorAction SilentlyContinue
    if (-not $cmd) {
        Write-WarnMsg "PSScriptAnalyzer not found. Install with: Install-Module PSScriptAnalyzer -Scope CurrentUser"
        return
    }

    Write-Info "Running lint checks for $ScriptPath"
    $results = Invoke-ScriptAnalyzer -Path $ScriptPath -Severity Error,Warning
    if ($results) {
        $results | Format-Table RuleName, Severity, Line, Message -AutoSize
        throw "Linting reported issues."
    }

    Write-Info "Linting passed with no warnings or errors."
}

function Get-WorkerProcesses {
    param([string]$WorkerPath)

    $escaped = [Regex]::Escape($WorkerPath)
    $all = Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'"
    $matches = $all | Where-Object { $_.CommandLine -and $_.CommandLine -match $escaped }
    return $matches
}

function Remove-FileSafe {
    param([string]$PathToDelete, [string]$ScopeRoot)

    if (-not (Test-Path -Path $PathToDelete)) {
        return $false
    }

    $full = [System.IO.Path]::GetFullPath($PathToDelete)
    if (-not $full.StartsWith($ScopeRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Bounded scope check failed: refusing to delete outside WorkDir: $full"
    }

    Remove-Item -Path $full -Force
    return $true
}

try {
    $scopeRoot = Test-BoundedScope

    if ($Lint) {
        Invoke-Lint -ScriptPath $TargetScriptPath
    }

    $workers = if (Test-Path -Path $scopeRoot) {
        Get-WorkerProcesses -WorkerPath ([System.IO.Path]::GetFullPath($WorkerScript))
    }
    else {
        @()
    }

    $hasLock = Test-Path -Path $LockFile
    $hasPayload = Test-Path -Path $PayloadFile
    $hasWorkerScript = Test-Path -Path $WorkerScript

    if (-not $workers -and -not $hasLock -and -not $hasPayload -and -not $hasWorkerScript) {
        Write-Info "Idempotency check: nothing to restore. System is already clean."
        exit 0
    }

    if ($DryRun) {
        Write-Info "Dry-run restore summary:"
        Write-Info "WorkDir=$scopeRoot"
        Write-Info "Worker processes to stop: $($workers.Count)"
        Write-Info "Lock file present: $hasLock"
        Write-Info "Disk payload present: $hasPayload"
        Write-Info "Worker script present: $hasWorkerScript"
        Write-Info "No changes were made."
        exit 0
    }

    foreach ($proc in $workers) {
        try {
            Stop-Process -Id $proc.ProcessId -Force -ErrorAction Stop
            Write-Info "Stopped worker process ID $($proc.ProcessId)"
        }
        catch {
            Write-WarnMsg "Failed to stop process ID $($proc.ProcessId): $($_.Exception.Message)"
        }
    }

    $removedLock = Remove-FileSafe -PathToDelete $LockFile -ScopeRoot $scopeRoot
    $removedPayload = Remove-FileSafe -PathToDelete $PayloadFile -ScopeRoot $scopeRoot
    $removedWorker = Remove-FileSafe -PathToDelete $WorkerScript -ScopeRoot $scopeRoot

    Write-Info "Cleanup completed. Removed lock=$removedLock payload=$removedPayload workerScript=$removedWorker"
}
catch {
    Write-WarnMsg $_.Exception.Message
    exit 1
}
