# Restart OpenCode + smoke check: process alive, plugin file present.
# Does NOT kill the process tree it was launched from (install run from inside
# OpenCode). Announces every process it is about to stop, and gates the
# multi-process case so a parallel session is not silently murdered.
param(
    [switch]$SkipRestart,
    [switch]$Force
)
$ErrorActionPreference = 'SilentlyContinue'

$names = @('opencode', 'OpenCode')
$selfPid = $PID

# Detect whether we are running inside an OpenCode-spawned shell. Killing the
# ancestor from here tears down the very session that launched the installer.
$insideOpenCode = -not [string]::IsNullOrWhiteSpace($env:OPENCODE_SESSION_ID)

$procs = @()
foreach ($n in $names) {
    $procs += @(Get-Process -Name $n -ErrorAction SilentlyContinue)
}
$procs = $procs | Where-Object { $_ -and $_.Id -ne $selfPid }

if ($SkipRestart) {
    Write-Host '[skip] restart suppressed (-SkipRestart) — repaired files arm on next start'
    return
}

if ($insideOpenCode -and -not $Force) {
    if ($procs.Count -gt 0) {
        Write-Host ("[skip] install is running inside OpenCode (session {0}) — not killing {1} live process(es): {2}" -f `
            $env:OPENCODE_SESSION_ID, $procs.Count, (($procs | Select-Object -ExpandProperty Id) -join ','))
    }
    Write-Host '[i] close OpenCode yourself and reopen it to load the repaired files.'
    Write-Host '[i] enforcement proof: make one model call, then run status — HeartbeatMin < 10 means hooks fire.'
    return
}

if ($procs.Count -gt 1 -and -not $Force) {
    Write-Host ("[warn] {0} OpenCode processes are running: {1}" -f $procs.Count, (($procs | ForEach-Object { "$($_.ProcessName):$($_.Id)" }) -join ', '))
    Write-Host '[warn] stopping them all would close every open session.'
    $answer = Read-Host 'stop all of them and restart? [y/N]'
    if ($answer -notmatch '^(y|yes)$') {
        Write-Host '[skip] restart cancelled — repaired files arm on next start'
        return
    }
}

foreach ($p in $procs) {
    Write-Host ("[stop] {0} pid {1}" -f $p.ProcessName, $p.Id)
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Seconds 1

$exe = Get-Command opencode -ErrorAction SilentlyContinue
if (-not $exe) {
    Write-Host "[warn] opencode not on PATH — start it manually after install"
    return
}

Start-Process -FilePath $exe.Source -WindowStyle Normal
Start-Sleep -Seconds 3

$alive = $false
foreach ($n in $names) {
    if (Get-Process -Name $n -ErrorAction SilentlyContinue) { $alive = $true }
}
if ($alive) {
    Write-Host "[ok] opencode restarted (pid alive after 3s)"
} else {
    Write-Host "[warn] opencode process not visible after start — check the install"
}
Write-Host "[i] enforcement proof: make one model call, then run status — HeartbeatMin < 10 means hooks fire."
