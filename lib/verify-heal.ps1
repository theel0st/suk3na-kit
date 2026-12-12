# suk3na watchdog body. Runs from the ChainForgeHeal logon task (or menu).
# Restores drifted/deleted kit files from the kit root recorded at install and
# re-merges config when keys went missing. Never kills a running OpenCode —
# repaired files arm on its next start.
param(
    [string]$OcHome = (Join-Path $env:USERPROFILE '.config\opencode'),
    [switch]$Silent
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'common.ps1')

$forge = Join-Path $OcHome '.chain-forge'
$logFile = Join-Path $forge 'heal.log'

function Log([string]$msg) {
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $msg"
    try {
        if (-not (Test-Path -LiteralPath $forge)) { New-Item -ItemType Directory -Force -Path $forge | Out-Null }
        Add-Content -LiteralPath $logFile -Value $line
    } catch { }
    if (-not $Silent) { Write-Host $line }
}

if (-not (Test-Path -LiteralPath $OcHome)) { Log "oc home missing ($OcHome) — nothing to heal"; exit 0 }

$stampFile = Join-Path $forge 'install.json'
if (-not (Test-Path -LiteralPath $stampFile)) { Log 'no install stamp — nothing to heal against'; exit 0 }

$KitRoot = $null
try {
    $stamp = Get-Content -LiteralPath $stampFile -Raw | ConvertFrom-Json
    $KitRoot = [string]$stamp.kitRoot
} catch {
    Log "install stamp unreadable ($($_.Exception.Message)) — cannot heal"
    exit 1
}
if ([string]::IsNullOrWhiteSpace($KitRoot) -or -not (Test-Path -LiteralPath $KitRoot)) {
    Log "kit root gone ($KitRoot) — cannot heal"
    exit 1
}

$repairs = 0
$unrestorable = @()

# 0. Supersede holds: the other persona kit's agent files stay gone.
foreach ($stale in @(
    (Join-Path $OcHome 'agents\galaxy.md'),
    (Join-Path $OcHome 'agents\galaxy-repair.md'),
    (Join-Path $OcHome 'agent\galaxy.md'),
    (Join-Path $OcHome 'agent\galaxy-repair.md')
)) {
    if (Test-Path -LiteralPath $stale) {
        Remove-Item -LiteralPath $stale -Force
        Log "[heal] re-removed superseded agent file: $stale"
        $repairs++
    }
}

# 1. AGENTS.md: restore only if MISSING (operator edits are respected).
$agentsTarget = Join-Path $OcHome 'AGENTS.md'
if (-not (Test-Path -LiteralPath $agentsTarget)) {
    $agentsSource = Join-Path $KitRoot 'forge\persona\AGENTS.md'
    if (Test-Path -LiteralPath $agentsSource) {
        Copy-Item -LiteralPath $agentsSource -Destination $agentsTarget -Force
        Log '[heal] AGENTS.md was missing — restored'
        $repairs++
    } else {
        $unrestorable += 'AGENTS.md (kit source missing)'
    }
}

# 2. Hash drift on chain / agents / commands / plugins / persona short file.
$hashFile = Join-Path $forge 'hashes.json'
if (Test-Path -LiteralPath $hashFile) {
    $hashes = $null
    try {
        $hashes = Get-Content -LiteralPath $hashFile -Raw | ConvertFrom-Json
    } catch {
        Log "hashes.json unreadable ($($_.Exception.Message)) — baseline will be rebuilt"
    }
    if ($hashes) {
        foreach ($p in $hashes.PSObject.Properties) {
            $rel = ([string]$p.Name) -replace '\\', '/'
            $target = Join-Path $OcHome ($rel -replace '/', '\')
            $bad = $false
            if (-not (Test-Path -LiteralPath $target)) { $bad = $true }
            elseif ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLower() -ne $p.Value) { $bad = $true }
            if (-not $bad) { continue }

            # Map the oc-relative path back onto the forge tree.
            $forgeRel = $rel -replace '^agent(s)?/', 'agents/' -replace '^command(s)?/', 'commands/'
            $source = Join-Path $KitRoot ("forge\" + ($forgeRel -replace '/', '\'))
            if (Test-Path -LiteralPath $source) {
                $parent = Split-Path $target -Parent
                if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
                Copy-Item -LiteralPath $source -Destination $target -Force
                Log "[heal] restored drifted file: $rel"
                $repairs++
            } else {
                Log "[heal] cannot restore ${rel}: kit has no $forgeRel"
                $unrestorable += $rel
            }
        }
    }
}

# 3. Plugin payload must exist even if the hash baseline was deleted with the
#    state dir; the config entry alone arms nothing.
$pluginEntry = Join-Path $OcHome 'plugins\chain-forge\index.ts'
if (-not (Test-Path -LiteralPath $pluginEntry)) {
    $pluginSource = Join-Path $KitRoot 'forge\plugins\chain-forge'
    if (Test-Path -LiteralPath $pluginSource) {
        Copy-Tree -Source $pluginSource -Destination (Join-Path $OcHome 'plugins\chain-forge')
        Log '[heal] plugin payload was missing — restored'
        $repairs++
    } else {
        $unrestorable += 'plugins/chain-forge (kit source missing)'
    }
}

# 3b. The SEAL kill-list is written from stems.json; re-render it after any
#     restore so the block list the model reads always matches the regexes the
#     engine compiles. A no-op when the two already agree.
$sealPath = Join-Path $OcHome 'chain\02-SEAL.md'
if (Test-Path -LiteralPath $sealPath) {
    $sealBefore = ''
    try { $sealBefore = (Get-FileHash -LiteralPath $sealPath -Algorithm SHA256).Hash } catch { }
    try {
        $stemCount = Update-SealStems -OcHome $OcHome
        if ($null -ne $stemCount) {
            $sealAfter = (Get-FileHash -LiteralPath $sealPath -Algorithm SHA256).Hash
            if ($sealBefore -ne $sealAfter) {
                Log "[heal] 02-SEAL.md re-rendered from stems.json ($stemCount stems)"
                $repairs++
            }
        }
    } catch {
        Log "[heal] SEAL render skipped: $($_.Exception.Message)"
    }
}

# 4. Config keys (V2: plugins[] entries are strings or { package }).
$configPath = Get-ConfigPath $OcHome
$needMerge = $false
if (Test-Path -LiteralPath $configPath) {
    try {
        $cfg = Read-JsonFile $configPath
        if (-not $cfg) { $needMerge = $true }
        else {
            # Additive merge only fills missing values; an operator's
            # default_agent is never overwritten, so only absence triggers.
            if ([string]::IsNullOrWhiteSpace([string]$cfg.default_agent)) { $needMerge = $true }
            $plugged = $false
            foreach ($entry in (Get-ConfigPluginEntries $cfg)) {
                if (Test-PluginMatch $entry 'chain-forge') { $plugged = $true }
            }
            if (-not $plugged) { $needMerge = $true }
            # Count kit-owned instruction entries specifically; operator
            # entries can already push the raw count past seven.
            $kitInstr = @(@($cfg.instructions) | ForEach-Object { ([string]$_ -replace '\\', '/') } |
                Where-Object { $_ -match '/(persona/MUST-FOLLOW\.md|chain/0[0-5]-[A-Z]+\.md)$' })
            if ($kitInstr.Count -lt 7) { $needMerge = $true }
        }
    } catch { $needMerge = $true }
} else { $needMerge = $true }

if ($needMerge) {
    try {
        & (Join-Path $KitRoot 'lib\merge-config.ps1') -OcHome $OcHome -FragmentPath (Join-Path $KitRoot 'forge\opencode.fragment.json')
        Log '[heal] re-merged opencode config fragment'
        $repairs++
    } catch {
        Log "[heal] config merge failed: $($_.Exception.Message)"
        $unrestorable += 'config (merge failed)'
    }
}

# 5. Refresh hashes after any repair so healed state is the new baseline.
if ($repairs -gt 0) {
    try {
        $tracked = @('chain', 'agents', 'commands', 'plugins\chain-forge', 'persona\MUST-FOLLOW.md')
        $newHashes = Get-RelativeFileMap -OcHome $OcHome -Rels $tracked
        $newHashes | ConvertTo-Json | Set-Content -LiteralPath $hashFile -Encoding UTF8
        Log "[heal] $repairs repair(s); baseline refreshed. OpenCode picks files up on next start."
        if (-not $Silent) { Write-Host "[heal] $repairs repair(s) applied" -ForegroundColor Yellow }
    } catch {
        Log "[heal] $repairs repair(s) applied; baseline refresh failed: $($_.Exception.Message)"
    }
} else {
    Log '[heal] chain intact — no repairs'
}
if ($unrestorable.Count -gt 0) {
    Log ("[heal] unrestorable: " + ($unrestorable -join ', '))
}
exit 0
