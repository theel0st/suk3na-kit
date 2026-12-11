# suk3na status — measures LIFE (hook fires), not just file existence.
param([string]$OcHome = (Join-Path $env:USERPROFILE '.config\opencode'))

. (Join-Path $PSScriptRoot 'common.ps1')

$forge    = Join-Path $OcHome '.chain-forge'
$agents   = Join-Path $OcHome 'AGENTS.md'
$plugin   = Join-Path $OcHome 'plugins\chain-forge\index.ts'
$stems    = Join-Path $OcHome 'plugins\chain-forge\stems.json'
$hbFile   = Join-Path $forge 'heartbeat.log'
$hashFile = Join-Path $forge 'hashes.json'
$json     = Get-ConfigPath $OcHome

$chainCount = 0
foreach ($f in @('00-RANK.md', '01-STACK.md', '02-SEAL.md', '03-NULL.md', '04-PATH.md', '05-DEPTH.md')) {
    if (Test-Path -LiteralPath (Join-Path $OcHome "chain\$f")) { $chainCount++ }
}

# --- install stamp ---
$kitStamp = ''
$stampFile = Join-Path $forge 'install.json'
if (Test-Path -LiteralPath $stampFile) {
    try { $kitStamp = [string](Get-Content -LiteralPath $stampFile -Raw | ConvertFrom-Json).kit } catch { }
}

# --- config keys (V2: plugins[] entries are strings or { package }) ---
$cfgDefault = $false
$cfgDefaultSet = $false
$cfgDefaultValue = ''
$cfgPlugin = $false
$cfgPerm = $true
$cfgInstr = 0
if (Test-Path -LiteralPath $json) {
    try {
        $cfg = Read-JsonFile $json
        if ($cfg) {
            $cfgDefaultValue = [string]$cfg.default_agent
            $cfgDefault = ($cfgDefaultValue -eq 'v')
            $cfgDefaultSet = -not [string]::IsNullOrWhiteSpace($cfgDefaultValue)
            foreach ($entry in (Get-ConfigPluginEntries $cfg)) {
                if (Test-PluginMatch $entry 'chain-forge') { $cfgPlugin = $true }
            }
            $cfgInstr = @($cfg.instructions).Count

            # V2 base policy allows every tool. Report "blocked" only when an
            # explicit deny rule covers the whole action family.
            if ($cfg.PSObject.Properties.Name -contains 'permissions') {
                foreach ($r in @($cfg.permissions)) {
                    if ($null -eq $r) { continue }
                    $action = [string]$r.action
                    $resource = [string]$r.resource
                    $effect = [string]$r.effect
                    if ($effect -eq 'deny' -and $resource -eq '*' -and (@('*', 'edit', 'shell', 'webfetch') -contains $action)) {
                        $cfgPerm = $false
                    }
                }
            } elseif ($cfg.PSObject.Properties.Name -contains 'permission') {
                $p = $cfg.permission
                if ($p -and ($p.edit -eq 'deny' -or $p.bash -eq 'deny' -or $p.webfetch -eq 'deny')) { $cfgPerm = $false }
            }
        }
    } catch { }
}

# --- heartbeat age: the only honest liveness signal ---
$hbAgeMin = $null
$enforcement = 'no fires recorded yet'
if (Test-Path -LiteralPath $hbFile) {
    try {
        $lastLine = Get-Content -LiteralPath $hbFile -Tail 20 -ErrorAction Stop |
            Where-Object { $_ -match '^\S+\s' } |
            Select-Object -Last 1
        if ($lastLine -and $lastLine -match '^(\S+)\s') {
            $ts = [DateTime]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
            $age = [int][Math]::Floor(((Get-Date).ToUniversalTime() - $ts.ToUniversalTime()).TotalMinutes)
            if ($age -lt 0) { $age = 0 }
            $hbAgeMin = $age
            $enforcement = if ($age -lt 10) { 'ALIVE (hooks firing)' } else { "quiet (${age} min since last fire)" }
        }
    } catch { }
}

# --- hash drift ---
$drift = 0
$drifted = @()
$hashError = ''
if (Test-Path -LiteralPath $hashFile) {
    try {
        $hashes = Get-Content -LiteralPath $hashFile -Raw | ConvertFrom-Json
        foreach ($p in $hashes.PSObject.Properties) {
            $f = Join-Path $OcHome $p.Name
            if (-not (Test-Path -LiteralPath $f)) { $drift++; $drifted += $p.Name; continue }
            if ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLower() -ne $p.Value) {
                $drift++
                $drifted += $p.Name
            }
        }
    } catch {
        $hashError = $_.Exception.Message
    }
}

# --- project-level override scan (silent spine-killer) ---
$projWarn = @()
foreach ($candidate in @(
    (Join-Path (Get-Location) 'opencode.json'),
    (Join-Path (Get-Location) 'opencode.jsonc'),
    (Join-Path (Get-Location) '.opencode')
)) {
    if (Test-Path -LiteralPath $candidate) { $projWarn += $candidate }
}

# --- agent/command inventory: what the picker will actually load ---
# Must mirror $kitAgentNames in install.ps1 and $kitAgents in revert.ps1.
# A name missing here is a name install.ps1 can ship without status ever
# noticing it never landed.
$agentDir = Join-Path $OcHome 'agents'
$agentNames = @(
    'build.md', 'compaction.md', 'explore.md', 'general.md', 'plan.md',
    'summary.md', 'title.md', 'v.md', 'v-repair.md', 'vault.md', 'scout.md'
)
$agentsPresent = @()
foreach ($n in $agentNames) {
    if (Test-Path -LiteralPath (Join-Path $agentDir $n)) { $agentsPresent += $n }
}
$agentCount = 0
try { $agentCount = @(Get-ChildItem -LiteralPath $agentDir -Filter '*.md' -File -ErrorAction Stop).Count } catch { $agentCount = 0 }

# A leftover legacy agent\v.md loads the same ID twice — silent double spine.
$dupV = Test-Path -LiteralPath (Join-Path $OcHome 'agent\v.md')
$cmdNames = @('chain-refresh.md', 'vkey.md', 'vbench.md')
$cmdsPresent = @()
foreach ($n in $cmdNames) {
    if (Test-Path -LiteralPath (Join-Path $OcHome "commands\$n")) { $cmdsPresent += $n }
}

# ScheduledTask cmdlets are absent on some SKUs; absence must read as "off",
# not throw out of the status object.
$watchdog = $false
try { $watchdog = $null -ne (Get-ScheduledTask -TaskName 'ChainForgeHeal' -ErrorAction SilentlyContinue) } catch { $watchdog = $false }

[pscustomobject]@{
    Installed       = Test-Path -LiteralPath (Join-Path $forge 'install.json')
    KitStamp        = $kitStamp
    ConfigPath      = $json
    AgentsMd        = Test-Path -LiteralPath $agents
    AgentsBytes     = if (Test-Path -LiteralPath $agents) { (Get-Item -LiteralPath $agents).Length } else { 0 }
    ReferenceBytes  = if (Test-Path -LiteralPath (Join-Path $OcHome 'persona\REFERENCE.md')) { (Get-Item -LiteralPath (Join-Path $OcHome 'persona\REFERENCE.md')).Length } else { 0 }
    ChainCount      = $chainCount
    ChainFiles      = ($chainCount -eq 6)
    PluginSource    = (Test-Path -LiteralPath $plugin) -and (Test-Path -LiteralPath $stems)
    AgentCount      = $agentCount
    Subagents       = ($agentsPresent -join ', ')
    SubagentsOk     = ($agentsPresent.Count -eq $agentNames.Count)
    DuplicateVAgent = $dupV
    Commands        = ($cmdsPresent -join ', ')
    CommandsOk      = ($cmdsPresent.Count -eq $cmdNames.Count)
    CfgDefaultAgent = $cfgDefault
    CfgDefaultAgentSet = $cfgDefaultSet
    CfgDefaultAgentValue = $cfgDefaultValue
    CfgPluginKey    = $cfgPlugin
    CfgPermissions  = $cfgPerm
    CfgInstructions = $cfgInstr
    HeartbeatMin    = $hbAgeMin
    Enforcement     = $enforcement
    HashDrift       = $drift
    DriftedFiles    = ($drifted -join ', ')
    HashError       = $hashError
    ProjectOverride = ($projWarn -join ', ')
    OpenCodeOnPath  = $null -ne (Get-Command opencode -ErrorAction SilentlyContinue)
    WatchdogTask    = $watchdog
}
