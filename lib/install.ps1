# suk3na — full install. Backup -> copy -> render SEAL -> hashes -> merge -> supersede -> restart.
param(
    [Parameter(Mandatory = $true)][string]$KitRoot,
    [Parameter(Mandatory = $true)][string]$OcHome,
    [Parameter(Mandatory = $true)][string]$BackupRoot,
    [switch]$ForceAgentsMd,
    [switch]$SkipRestart,
    [int]$KeepSnapshots = 5
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$KitRoot = (Resolve-Path -LiteralPath $KitRoot).Path.TrimEnd('\')
New-Item -ItemType Directory -Force -Path $OcHome | Out-Null
$OcHome = (Resolve-Path -LiteralPath $OcHome).Path.TrimEnd('\')
New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
$BackupRoot = (Resolve-Path -LiteralPath $BackupRoot).Path.TrimEnd('\')

# --- pre-flight: never touch a config this kit cannot parse. ---
$configPath = Get-ConfigPath $OcHome
if (Test-Path -LiteralPath $configPath) {
    try {
        $null = Read-JsonFile $configPath
    } catch {
        throw "config parse failed ($configPath): $($_.Exception.Message) — install aborted before any change"
    }
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupDir = Join-Path $BackupRoot $stamp
New-Item -ItemType Directory -Force -Path $backupDir | Out-Null

$manifest = [ordered]@{
    timestamp  = $stamp
    backupDir  = $backupDir
    kitRoot    = $KitRoot
    files      = @()
    fullBackup = 'opencode'
}

# --- full snapshot of the live opencode home before anything is written ---
$fullBackup = Join-Path $backupDir 'opencode'
$excludeDirs = @()
if ($BackupRoot.StartsWith($OcHome + '\', [StringComparison]::OrdinalIgnoreCase)) {
    $excludeDirs += $BackupRoot
}
Copy-Tree -Source $OcHome -Destination $fullBackup -Exclude $excludeDirs
Write-Host '[ok] full opencode folder backup'

function Backup-IfExists([string]$Rel) {
    $src = Join-Path $OcHome $Rel
    if (-not (Test-Path -LiteralPath $src)) { return }
    $dest = Join-Path $backupDir $Rel
    if (Test-Path -LiteralPath $src -PathType Container) {
        Copy-Tree -Source $src -Destination $dest
    } else {
        $parent = Split-Path $dest -Parent
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
        Copy-Item -LiteralPath $src -Destination $dest -Force
    }
    $manifest['files'] = @($manifest['files']) + $Rel
}

function Install-Tree([string]$RelFromForge, [string]$RelToOc) {
    $src = Join-Path $KitRoot $RelFromForge
    if (-not (Test-Path -LiteralPath $src)) {
        Write-Warning "missing forge path: $src"
        return
    }
    $dest = Join-Path $OcHome $RelToOc
    Copy-Tree -Source $src -Destination $dest
    Write-Host "[ok] $RelToOc"
}

Write-Host ''
Write-Host '=== suk3na: install ===' -ForegroundColor Cyan

# --- backup everything the install can touch ---
foreach ($rel in @(
    'AGENTS.md',
    'opencode.json',
    'opencode.jsonc',
    'chain',
    'commands',
    'command',
    'agents',
    'agent',
    'plugins\chain-forge',
    'plugins\chain-lock',
    'persona\MUST-FOLLOW.md'
)) {
    Backup-IfExists $rel
}

# --- persona ---
$personaDir = Join-Path $OcHome 'persona'
New-Item -ItemType Directory -Force -Path $personaDir | Out-Null
$mustFollowSrc = Join-Path $KitRoot 'forge\persona\MUST-FOLLOW.md'
if (-not (Test-Path -LiteralPath $mustFollowSrc)) { throw "kit is incomplete: $mustFollowSrc missing" }
Copy-Item -LiteralPath $mustFollowSrc -Destination (Join-Path $personaDir 'MUST-FOLLOW.md') -Force
Write-Host '[ok] persona\MUST-FOLLOW.md'

$agentsSrc = Join-Path $KitRoot 'forge\persona\AGENTS.md'
$agentsDst = Join-Path $OcHome 'AGENTS.md'
if (-not (Test-Path -LiteralPath $agentsSrc)) { throw "kit is incomplete: $agentsSrc missing" }
$kitAgentsBytes = (Get-Item -LiteralPath $agentsSrc).Length

if ($ForceAgentsMd -or -not (Test-Path -LiteralPath $agentsDst)) {
    if (Test-Path -LiteralPath $agentsDst) {
        # Never swap an operator sheet silently: report both sizes and, when the
        # kit copy is smaller, say so out loud. The snapshot at $backupDir holds
        # the original either way.
        $liveAgentsBytes = (Get-Item -LiteralPath $agentsDst).Length
        $same = $false
        try {
            $same = (Get-FileHash -LiteralPath $agentsDst -Algorithm SHA256).Hash -eq `
                    (Get-FileHash -LiteralPath $agentsSrc -Algorithm SHA256).Hash
        } catch { $same = $false }
        if ($same) {
            Write-Host ("[skip] AGENTS.md identical to kit copy ({0}B) — left untouched" -f $liveAgentsBytes)
        } else {
            Write-Host ("[over] AGENTS.md {0}B -> {1}B (kit)" -f $liveAgentsBytes, $kitAgentsBytes)
            if ($kitAgentsBytes -lt $liveAgentsBytes) {
                Write-Host ("[warn] live sheet was {0}B larger — original kept in {1}" -f `
                    ($liveAgentsBytes - $kitAgentsBytes), $backupDir)
            }
            Copy-Item -LiteralPath $agentsSrc -Destination $agentsDst -Force
            Write-Host '[ok] suk3na AGENTS.md installed'
        }
    } else {
        Copy-Item -LiteralPath $agentsSrc -Destination $agentsDst -Force
        Write-Host ("[ok] suk3na AGENTS.md installed (new, {0}B)" -f $kitAgentsBytes)
    }
} else {
    $liveAgentsBytes = (Get-Item -LiteralPath $agentsDst).Length
    Write-Host ("[skip] AGENTS.md exists ({0}B, kit {1}B) — repair with force (menu 2 -> y) to overwrite" -f `
        $liveAgentsBytes, $kitAgentsBytes)
}

# --- agents: V2 prefers agents/; legacy agent/ copies from older installs are
#     cleaned so the same ID never loads twice. ---
Install-Tree 'forge\agents' 'agents'

# --- commands: V2 prefers commands/; legacy command/ copy is cleaned. ---
Install-Tree 'forge\commands' 'commands'

$kitAgentNames = @('build.md', 'compaction.md', 'explore.md', 'general.md', 'plan.md', 'summary.md', 'title.md', 'v.md', 'v-repair.md', 'vault.md', 'scout.md')
foreach ($dir in @('agent')) {
    $legacyDir = Join-Path $OcHome $dir
    if (-not (Test-Path -LiteralPath $legacyDir)) { continue }
    foreach ($name in $kitAgentNames) {
        $p = Join-Path $legacyDir $name
        if (Test-Path -LiteralPath $p) {
            Remove-Item -LiteralPath $p -Force
            Write-Host "[clean] removed duplicate legacy agent\$name"
        }
    }
    if (-not (Get-ChildItem -LiteralPath $legacyDir -Force | Select-Object -First 1)) {
        Remove-Item -LiteralPath $legacyDir -Force
    }
}
$legacyCommandDir = Join-Path $OcHome 'command'
if (Test-Path -LiteralPath $legacyCommandDir) {
    foreach ($cmdName in @('chain-refresh.md', 'vkey.md', 'vbench.md')) {
        $legacyCmd = Join-Path $legacyCommandDir $cmdName
        if (Test-Path -LiteralPath $legacyCmd) {
            Remove-Item -LiteralPath $legacyCmd -Force
            Write-Host "[clean] removed duplicate legacy command\$cmdName"
        }
    }
    if (-not (Get-ChildItem -LiteralPath $legacyCommandDir -Force | Select-Object -First 1)) {
        Remove-Item -LiteralPath $legacyCommandDir -Force
    }
}

# --- chain static layer ---
Install-Tree 'forge\chain' 'chain'

# --- plugin ---
Install-Tree 'forge\plugins\chain-forge' 'plugins\chain-forge'

# --- supersede: one persona owns the bench. Remove the other kit's agents
#     and the retired v3 plugin so the picker and the spine carry suk3na only. ---
foreach ($stale in @(
    (Join-Path $OcHome 'agents\galaxy.md'),
    (Join-Path $OcHome 'agents\galaxy-repair.md'),
    (Join-Path $OcHome 'agent\galaxy.md'),
    (Join-Path $OcHome 'agent\galaxy-repair.md')
)) {
    if (Test-Path -LiteralPath $stale) {
        Remove-Item -LiteralPath $stale -Force
        Write-Host "[supersede] removed $stale" -ForegroundColor Yellow
    }
}
$oldPlugin = Join-Path $OcHome 'plugins\chain-lock'
if (Test-Path -LiteralPath $oldPlugin) {
    Remove-Item -LiteralPath $oldPlugin -Recurse -Force
    Write-Host '[supersede] removed retired chain-lock v3 plugin' -ForegroundColor Yellow
}

# --- render 02-SEAL.md stems section from stems.json (single source) ---
try {
    $stemCount = Update-SealStems -OcHome $OcHome
    if ($null -eq $stemCount) { Write-Warning 'SEAL render skipped: markers or stems.json missing' }
    else { Write-Host "[ok] 02-SEAL.md rendered from stems.json ($stemCount stems)" }
} catch {
    Write-Warning "SEAL render skipped: $($_.Exception.Message)"
}

# --- hashes manifest for watchdog drift detection (AGENTS.md excluded: operator-editable) ---
$hashFile = Join-Path $OcHome '.chain-forge\hashes.json'
New-Item -ItemType Directory -Force -Path (Join-Path $OcHome '.chain-forge') | Out-Null
$tracked = @('chain', 'agents', 'commands', 'plugins\chain-forge', 'persona\MUST-FOLLOW.md')
$hashes = Get-RelativeFileMap -OcHome $OcHome -Rels $tracked
$hashes | ConvertTo-Json | Set-Content -LiteralPath $hashFile -Encoding UTF8
Write-Host "[ok] hashes.json ($($hashes.Count) files tracked)"

# --- config merge ---
& (Join-Path $KitRoot 'lib\merge-config.ps1') -OcHome $OcHome -FragmentPath (Join-Path $KitRoot 'forge\opencode.fragment.json')

# Config edits are additive only. Nothing here removes or rewrites an
# operator's existing keys — merge-config.ps1 owns that contract.

# --- stamp (watchdog reads kitRoot from here) ---
$installStamp = [ordered]@{
    kit          = 'suk3na-4.1.0'
    installed    = $stamp
    kitRoot      = $KitRoot
    configTarget = $configPath
}
$installStamp | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $OcHome '.chain-forge\install.json') -Encoding UTF8

$manifestPath = Join-Path $backupDir 'manifest.json'
$manifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $manifestPath -Encoding UTF8
Copy-Item -LiteralPath $manifestPath -Destination (Join-Path $OcHome '.chain-forge\last-manifest.json') -Force
Write-Host "[ok] backup: $backupDir"

# --- retention: snapshots are whole-home copies (auth.json included), so they
#     grow without bound. Keep the newest N, delete only directories this kit
#     made (a manifest.json naming themselves), never the one just written. ---
if ($KeepSnapshots -gt 0) {
    try {
        $snapshots = @(Get-ChildItem -LiteralPath $BackupRoot -Directory -ErrorAction Stop |
            Where-Object { $_.Name -match '^\d{8}-\d{6}$' -and $_.Name -ne $stamp } |
            Sort-Object Name -Descending)
        $doomed = @($snapshots | Select-Object -Skip ($KeepSnapshots - 1))
        foreach ($old in $doomed) {
            $m = Join-Path $old.FullName 'manifest.json'
            if (-not (Test-Path -LiteralPath $m)) {
                Write-Host "[keep] $($old.Name) — no manifest, not ours to delete" -ForegroundColor DarkGray
                continue
            }
            try {
                $owner = Read-JsonFile $m
                if (-not $owner -or -not $owner.backupDir) { throw 'manifest has no backupDir' }
            } catch {
                Write-Host "[keep] $($old.Name) — unreadable manifest ($($_.Exception.Message))" -ForegroundColor DarkGray
                continue
            }
            Remove-Item -LiteralPath $old.FullName -Recurse -Force
            Write-Host "[prune] removed old snapshot $($old.Name)" -ForegroundColor Yellow
        }
        if ($doomed.Count -eq 0) {
            Write-Host "[ok] retention: $($snapshots.Count + 1) snapshot(s) within keep=$KeepSnapshots"
        }
    } catch {
        Write-Warning "retention skipped: $($_.Exception.Message)"
    }
}

# --- post-check ---
$st = & (Join-Path $KitRoot 'lib\status.ps1') -OcHome $OcHome
$problems = @()
if ($st.ChainCount -ne 6) { $problems += "chain files $($st.ChainCount)/6" }
if (-not $st.PluginSource) { $problems += 'plugin source missing' }
if ($st.AgentsBytes -lt 30000) { $problems += "AGENTS.md too small ($($st.AgentsBytes) bytes)" }
if (-not $st.CfgDefaultAgentSet) { $problems += 'default_agent is not set' }
if ($st.CfgDefaultAgentSet -and -not $st.CfgDefaultAgent) {
    Write-Warning "default_agent is '$($st.CfgDefaultAgentValue)' — left untouched; set it to v to make suk3na the default"
}
if (-not $st.CfgPluginKey) { $problems += 'plugins[] has no chain-forge entry' }
if (-not $st.SubagentsOk) { $problems += "subagents missing: expected all 11 of build,compaction,explore,general,plan,summary,title,v,v-repair,vault,scout — got '$($st.Subagents)'" }
if (-not $st.CommandsOk) { $problems += "commands missing: expected chain-refresh.md,vkey.md,vbench.md — got '$($st.Commands)'" }
if ($st.DuplicateVAgent) { Write-Warning 'legacy agent\v.md is present alongside agents\v.md — the picker loads the same id twice; remove agent\v.md' }
if ($problems.Count -gt 0) {
    throw ('install post-check failed: ' + ($problems -join '; '))
}
Write-Host "[ok] post-check: chain $($st.ChainCount)/6 · AGENTS.md $($st.AgentsBytes) bytes · plugin armed · config bound"

if (-not $SkipRestart) {
    Write-Host ''
    & (Join-Path $KitRoot 'lib\restart.ps1')
}

Write-Host ''
Write-Host "[done] suk3na active at $OcHome" -ForegroundColor Green
Write-Host '       open a NEW session — the picker shows suk3na; make one model call, then status.'
