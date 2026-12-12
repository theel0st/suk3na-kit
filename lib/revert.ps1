# suk3na revert — complete: restores backups, strips kit keys when no prior
# config existed, removes the watchdog task, stamps and kit-only files.
param(
    [Parameter(Mandatory = $true)][string]$OcHome,
    [string]$BackupStamp,
    [string]$BackupRoot
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

New-Item -ItemType Directory -Force -Path $OcHome | Out-Null
$OcHome = (Resolve-Path -LiteralPath $OcHome).Path.TrimEnd('\')

# The installer takes -BackupRoot; revert must be able to find the same root it
# wrote to. Default matches menu.ps1, explicit wins, manifest path is last word.
if ([string]::IsNullOrWhiteSpace($BackupRoot)) {
    $backupRoot = Join-Path $OcHome '.persona-kit-backups'
} else {
    New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
    $backupRoot = (Resolve-Path -LiteralPath $BackupRoot).Path.TrimEnd('\')
}

if ([string]::IsNullOrWhiteSpace($BackupStamp)) {
    $latest = Join-Path $OcHome '.chain-forge\last-manifest.json'
    if (-not (Test-Path -LiteralPath $latest)) {
        $latest = Join-Path $OcHome '.persona-kit\last-manifest.json'
    }
    if (-not (Test-Path -LiteralPath $latest)) {
        throw 'No last-manifest.json — run install first or pass -BackupStamp yyyyMMdd-HHmmss'
    }
    $meta = Get-Content -LiteralPath $latest -Raw | ConvertFrom-Json
    $backupDir = [string]$meta.backupDir
} else {
    $backupDir = Join-Path $backupRoot $BackupStamp
}

$manifestPath = Join-Path $backupDir 'manifest.json'
if (-not (Test-Path -LiteralPath $manifestPath)) { throw "manifest not found: $manifestPath" }

$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$backedUp = @($manifest.files)

# --- restore every entry the install backed up ---
$restoredJson = $false
foreach ($rel in $backedUp) {
    $src = Join-Path $backupDir $rel
    if (-not (Test-Path -LiteralPath $src)) { continue }
    $dest = Join-Path $OcHome $rel
    if (Test-Path -LiteralPath $src -PathType Container) {
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
        Copy-Tree -Source $src -Destination $dest
    } else {
        $parent = Split-Path $dest -Parent
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
        Copy-Item -LiteralPath $src -Destination $dest -Force
    }
    if ($rel -eq 'opencode.json') { $restoredJson = $true }
    Write-Host "[restored] $rel"
}

# --- config strip ---
# Only opencode.json can be kit-created here (merge writes there unless the
# machine already had only opencode.jsonc). Never touch a restored jsonc.
$jsonPath = Join-Path $OcHome 'opencode.json'
if (-not $restoredJson -and (Test-Path -LiteralPath $jsonPath)) {
    try {
        $cfg = Read-JsonFile $jsonPath
        if ($cfg) {
            if ($cfg.PSObject.Properties.Name -contains 'default_agent' -and
                (@('v', 'galaxy') -contains [string]$cfg.default_agent)) {
                $cfg.PSObject.Properties.Remove('default_agent')
            }

            foreach ($pk in @('plugins', 'plugin')) {
                if (-not ($cfg.PSObject.Properties.Name -contains $pk)) { continue }
                $kept = @()
                foreach ($entry in @($cfg.$pk)) {
                    if (Test-PluginMatch $entry 'chain-forge|chain-lock') { continue }
                    $kept += $entry
                }
                if ($kept.Count -gt 0) { $cfg.$pk = $kept }
                else { $cfg.PSObject.Properties.Remove($pk) }
            }

            if ($cfg.PSObject.Properties.Name -contains 'instructions') {
                $ocPosix = ($OcHome -replace '\\', '/').TrimEnd('/')
                $kept = @($cfg.instructions | Where-Object {
                    $entry = ([string]$_ -replace '\\', '/')
                    -not ($entry.StartsWith($ocPosix + '/persona/', [StringComparison]::OrdinalIgnoreCase) -or
                          $entry.StartsWith($ocPosix + '/chain/', [StringComparison]::OrdinalIgnoreCase) -or
                          $entry -match '\.config/opencode/(AGENTS\.md|persona|chain)')
                })
                if ($kept.Count -gt 0) { $cfg.instructions = $kept }
                else { $cfg.PSObject.Properties.Remove('instructions') }
            }

            foreach ($pk in @('agent', 'agents')) {
                if (-not ($cfg.PSObject.Properties.Name -contains $pk) -or -not $cfg.$pk) { continue }
                foreach ($gid in @('galaxy', 'galaxy-repair')) {
                    if ($cfg.$pk.PSObject.Properties.Name -contains $gid) {
                        $cfg.$pk.PSObject.Properties.Remove($gid)
                    }
                }
                if ($cfg.$pk.PSObject.Properties.Name -contains 'v') {
                    $v = $cfg.$pk.v
                    if ($v -and $v -isnot [string]) {
                        $extra = @($v.PSObject.Properties.Name | Where-Object { @('description', 'mode') -notcontains $_ })
                        if ($extra.Count -eq 0) { $cfg.$pk.PSObject.Properties.Remove('v') }
                    }
                }
            }

            if ($cfg.PSObject.Properties.Name -contains 'permission') {
                $perm = $cfg.permission
                if ($perm -and $perm.edit -eq 'allow' -and $perm.bash -eq 'allow' -and $perm.webfetch -eq 'allow') {
                    $cfg.PSObject.Properties.Remove('permission')
                }
            }

            $remaining = @($cfg.PSObject.Properties.Name)
            if ($remaining.Count -eq 0 -or ($remaining.Count -eq 1 -and $remaining[0] -eq '$schema')) {
                Remove-Item -LiteralPath $jsonPath -Force
                Write-Host '[removed] opencode.json (kit-created, nothing left after strip)'
            } else {
                $outJson = ($cfg | ConvertTo-Json -Depth 100)
                [System.IO.File]::WriteAllText($jsonPath, $outJson + [Environment]::NewLine, [System.Text.UTF8Encoding]::new($false))
                Write-Host '[stripped] kit-owned keys from opencode.json'
            }
        }
    } catch {
        Write-Warning "config strip failed: $($_.Exception.Message) — remove suk3na keys by hand"
    }
}

# --- watchdog task must not resurrect the chain after a deliberate revert ---
try {
    $task = Get-ScheduledTask -TaskName 'ChainForgeHeal' -ErrorAction SilentlyContinue
    if ($task) {
        Unregister-ScheduledTask -TaskName 'ChainForgeHeal' -Confirm:$false
        Write-Host '[removed] ChainForgeHeal watchdog task'
    }
} catch {
    # ScheduledTask module absent, or the task is owned by another account.
    # Revert must still finish; the task keeps firing until removed by hand.
    Write-Warning "watchdog task not removed: $($_.Exception.Message) — delete task 'ChainForgeHeal' manually"
}

# --- kit state ---
foreach ($stampPath in @((Join-Path $OcHome '.chain-forge'), (Join-Path $OcHome '.persona-kit'))) {
    if (Test-Path -LiteralPath $stampPath) {
        Remove-Item -LiteralPath $stampPath -Recurse -Force
        Write-Host "[removed] $stampPath"
    }
}

# --- kit-created payloads that had no pre-install backup ---
function Remove-KitFile([string]$Rel) {
    if ($backedUp -contains $Rel) { return }
    $p = Join-Path $OcHome $Rel
    if (Test-Path -LiteralPath $p) {
        Remove-Item -LiteralPath $p -Recurse -Force
        Write-Host "[removed] $Rel (no pre-install backup existed)"
    }
}

Remove-KitFile 'AGENTS.md'
Remove-KitFile 'persona\MUST-FOLLOW.md'
Remove-KitFile 'persona\REFERENCE.md'
Remove-KitFile 'chain'
Remove-KitFile 'plugins\chain-forge'
Remove-KitFile 'plugins\chain-lock'

# plugins/ is shared; drop it only when the kit payload was its last entry.
$pluginsDir = Join-Path $OcHome 'plugins'
if ((Test-Path -LiteralPath $pluginsDir) -and -not (Get-ChildItem -LiteralPath $pluginsDir -Force | Select-Object -First 1)) {
    Remove-Item -LiteralPath $pluginsDir -Force
    Write-Host '[removed] plugins (empty after kit removal)'
}

# User agent/command directories may hold operator files; remove only the
# kit's known names, then drop the directory if it is now empty.
$kitAgents = @(
    'build.md', 'compaction.md', 'explore.md', 'general.md', 'plan.md',
    'summary.md', 'title.md', 'v.md', 'v-repair.md', 'vault.md', 'scout.md'
)
$kitCommands = @('chain-refresh.md', 'vkey.md', 'vbench.md')

foreach ($dir in @('agents', 'agent')) {
    if ($backedUp -contains $dir) { continue }
    foreach ($name in $kitAgents) {
        $p = Join-Path $OcHome "$dir\$name"
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
    }
    $p = Join-Path $OcHome $dir
    if ((Test-Path -LiteralPath $p) -and -not (Get-ChildItem -LiteralPath $p -Force | Select-Object -First 1)) {
        Remove-Item -LiteralPath $p -Force
    }
}
foreach ($dir in @('commands', 'command')) {
    if ($backedUp -contains $dir) { continue }
    foreach ($name in $kitCommands) {
        $p = Join-Path $OcHome "$dir\$name"
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
    }
    $p = Join-Path $OcHome $dir
    if ((Test-Path -LiteralPath $p) -and -not (Get-ChildItem -LiteralPath $p -Force | Select-Object -First 1)) {
        Remove-Item -LiteralPath $p -Force
    }
}

# persona/ is shared; remove it only when the kit file was the last entry.
$personaDir = Join-Path $OcHome 'persona'
if ((Test-Path -LiteralPath $personaDir) -and -not (Get-ChildItem -LiteralPath $personaDir -Force | Select-Object -First 1)) {
    Remove-Item -LiteralPath $personaDir -Force
}

Write-Host "[ok] reverted from $backupDir — restart OpenCode"
