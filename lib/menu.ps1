# suk3na — operator UI. Single-keypress control, gradient banner.
param(
    [Parameter(Mandatory = $true)][string]$KitRoot
)

# ---- brand (per-kit) ----
$Persona  = 'suk3na — the bench'
$AgentId  = 'v'

$OcHome = Join-Path $env:USERPROFILE '.config\opencode'
$BackupRoot = Join-Path $OcHome '.persona-kit-backups'
$ForgeDir = Join-Path $OcHome '.chain-forge'
$ErrorActionPreference = 'Continue'

# ---- console setup: VT colors on (the bat sets 65001) ----
$E = [char]27
try {
    Add-Type -Namespace Win32 -Name ForgeConsole -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern System.IntPtr GetStdHandle(int n);
[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern bool GetConsoleMode(System.IntPtr h, out int m);
[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern bool SetConsoleMode(System.IntPtr h, int m);
'@ -ErrorAction Stop
    $hOut = [Win32.ForgeConsole]::GetStdHandle(-11)
    $mode = 0
    [void][Win32.ForgeConsole]::GetConsoleMode($hOut, [ref]$mode)
    [void][Win32.ForgeConsole]::SetConsoleMode($hOut, $mode -bor 4)
} catch { <# legacy host: ANSI degrades, menu still works #> }
try {
    $raw = $Host.UI.RawUI
    if ($raw.BufferSize.Width -lt 112) { $raw.BufferSize = New-Object System.Management.Automation.Host.Size(112, [Math]::Max($raw.BufferSize.Height, 3000)) }
    if ($raw.WindowSize.Width -lt 112) { $raw.WindowSize = New-Object System.Management.Automation.Host.Size(112, 40) }
} catch { }

# palette — sampled from the reference: lavender-tinted text on black, no
# neutral gray and no saturated primaries. Status dots keep red/amber/green
# semantics but at the reference's softer saturation.
$P_KEY  = "${E}[38;2;203;184;240m"  # soft lavender (keys, links)
$P_TXT  = "${E}[38;2;185;169;214m"  # lavender-gray (menu text, values)
$P_LBL  = "${E}[38;2;216;204;239m"  # near-white lavender (status labels)
$P_DIM  = "${E}[38;2;138;127;160m"  # muted purple-gray (secondary)
$P_OK   = "${E}[38;2;152;195;121m"  # green
$P_WARN = "${E}[38;2;229;192;123m"  # amber
$P_BAD  = "${E}[38;2;224;108;117m"  # red
$P_R    = "${E}[0m"

function Read-Key { return [System.Console]::ReadKey($true).KeyChar.ToString().ToLower() }

function Write-Banner {
    Clear-Host
    Write-Host ''

    $font = @{
        'S' = @('01111','10000','01110','00001','00001','01110')
        'U' = @('10001','10001','10001','10001','10001','01110')
        'K' = @('10001','10010','10100','11000','10010','10001')
        '3' = @('01110','10001','00001','00110','10001','01110')
        'N' = @('10001','11001','10101','10011','10001','10001')
        'A' = @('01110','10001','10001','11111','10001','10001')
    }
    # Monochrome lavender ramp: near-white at the top, muted at the base.
    # No saturated violet anywhere — that is what burned in the old banner.
    $grad = @( @(238,232,255), @(228,218,252), @(216,204,245), @(202,188,235), @(188,172,226), @(174,156,216) )
    $ant = @('', '       /\', '       ||', '     <=||=>', '       ||', '       \/')
    $blk = [string][char]0x2588 * 2
    for ($row = 0; $row -lt 6; $row++) {
        $line = ''
        foreach ($ch in 'SUK3NA'.ToCharArray()) {
            $line += ($font[[string]$ch][$row] -replace '1', $blk -replace '0', '  ') + '  '
        }
        $c = $grad[$row]
        Write-Host ("  ${E}[38;2;{0};{1};{2}m{3}${E}[38;2;186;170;220m{4}${P_R}" -f $c[0], $c[1], $c[2], $line, $ant[$row])
    }
    Write-Host ''
    Write-Host "  ${P_DIM}$Persona · v4${P_R}"
    Write-Host ''
}

function Invoke-KitScript {
    param(
        [Parameter(Mandatory = $true)][string]$Script,
        [hashtable]$Params = @{}
    )
    # $LASTEXITCODE is sticky across native calls; a script that ends normally
    # does not clear it. Reset first or a stale code from an earlier git/opencode
    # invocation reports a healthy run as a failure.
    $global:LASTEXITCODE = 0
    try {
        & (Join-Path $KitRoot $Script) @Params
        if ($null -ne $LASTEXITCODE -and $LASTEXITCODE -ne 0) { throw "$Script exited with code $LASTEXITCODE" }
        return $true
    } catch {
        Write-Host ''
        Write-Host "  ${P_BAD}error: $($_.Exception.Message)${P_R}"
        return $false
    }
}

function Show-Status {
    try {
        $st = & (Join-Path $KitRoot 'lib\status.ps1') -OcHome $OcHome
        $bullet = { param($good, $warnIf) if ($good) { "${P_OK}●${P_R}" } elseif ($warnIf) { "${P_WARN}●${P_R}" } else { "${P_BAD}●${P_R}" } }

        $filesOk = $st.AgentsMd -and $st.AgentsBytes -gt 30000 -and $st.ChainFiles -and $st.PluginSource
        $chainTxt = if ($st.ChainFiles) { 'ok' } else { 'MISSING' }
        $plugTxt = if ($st.PluginSource) { 'ok' } else { 'MISSING' }
        Write-Host ("  {0} files        ${P_DIM}$Persona {1} bytes · chain {2}/6 $chainTxt · plugin $plugTxt${P_R}" -f (& $bullet $filesOk ($st.AgentsMd -or $st.PluginSource)), $st.AgentsBytes, $st.ChainCount)

        $cfgOk = $st.CfgDefaultAgentSet -and $st.CfgPluginKey -and $st.CfgPermissions
        $daTxt = if ($st.CfgDefaultAgentSet) { if ($st.CfgDefaultAgent) { 'set' } else { 'set (not v)' } } else { 'NOT SET' }
        $pkTxt = if ($st.CfgPluginKey) { 'set' } else { 'NOT SET' }
        $inTxt = if ($st.CfgInstructions -ge 7) { 'ok' } else { "$($st.CfgInstructions)/7" }
        $pmTxt = if ($st.CfgPermissions) { 'open' } else { 'blocked' }
        Write-Host ("  {0} config       ${P_DIM}default agent=$AgentId ${daTxt} · plugin key $pkTxt · instructions $inTxt · perms $pmTxt${P_R}" -f (& $bullet $cfgOk ($st.CfgDefaultAgentSet -or $st.CfgPluginKey)))

        # Enforcement is a liveness read, not a purity test: a green dot means
        # hooks fired recently, amber means the engine has fired before but the
        # bench is idle, red means nothing has ever fired and the plugin is
        # probably not arming.
        $encText = if ($null -eq $st.HeartbeatMin) {
            'no fires recorded yet — make one model call'
        } elseif ($st.HeartbeatMin -lt 10) {
            "ALIVE — last hook fire $($st.HeartbeatMin) min ago"
        } else {
            "idle — last hook fire $($st.HeartbeatMin) min ago"
        }
        $encColor = if ($null -eq $st.HeartbeatMin) { $P_BAD }
                    elseif ($st.HeartbeatMin -lt 10) { $P_OK }
                    else { $P_WARN }
        Write-Host ("  {0} enforcement  ${P_DIM}$encText${P_R}" -f "${encColor}●${P_R}")

        $driftText = if ($st.HashDrift -gt 0) { "drift: $($st.HashDrift) file(s) — repair will heal" } else { 'no drift' }
        Write-Host ("  {0} integrity    ${P_DIM}$driftText${P_R}" -f (& $bullet ($st.HashDrift -eq 0) $false))

        $sessions = 0
        $stateFile = Join-Path $ForgeDir 'state.json'
        if (Test-Path -LiteralPath $stateFile) {
            try { $sessions = @((Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json).sessions.PSObject.Properties).Count } catch { $sessions = 0 }
        }
        $wdTxt = if ($st.WatchdogTask) { 'on' } else { 'off' }
        Write-Host ("  {0} depth        ${P_DIM}$sessions session(s) tracked · watchdog $wdTxt${P_R}" -f (& $bullet ($sessions -gt 0) ($st.Installed)))

        if ($st.HashError) { Write-Host "  ${P_WARN}▸ hash baseline unreadable: $($st.HashError)${P_R}" }
        if ($st.ProjectOverride) { Write-Host "  ${P_WARN}▸ project override nearby: $($st.ProjectOverride)${P_R}" }
    } catch {
        Write-Host "  ${P_BAD}(status unavailable: $($_.Exception.Message))${P_R}"
    }
    Write-Host ''
}

function Show-Menu {
    $items = @(
        [pscustomobject]@{ k = '1'; t = 'install' },
        [pscustomobject]@{ k = '2'; t = 'repair' },
        [pscustomobject]@{ k = '3'; t = 'restart' },
        [pscustomobject]@{ k = '4'; t = 'deep restart' },
        [pscustomobject]@{ k = '5'; t = 'status' },
        [pscustomobject]@{ k = '6'; t = 'watchdog' },
        [pscustomobject]@{ k = '7'; t = 'open oc' },
        [pscustomobject]@{ k = '8'; t = 'revert' },
        [pscustomobject]@{ k = '9'; t = 'depth reset' },
        [pscustomobject]@{ k = 'L'; t = 'logs' },
        [pscustomobject]@{ k = 'B'; t = 'backups' },
        [pscustomobject]@{ k = 'Q'; t = 'quit' }
    )
    $colW = 21
    for ($r = 0; $r -lt 4; $r++) {
        $line = ''
        for ($c = 0; $c -lt 3; $c++) {
            $it = $items[$r * 3 + $c]
            $vis = '[' + $it.k + '] ' + $it.t
            $line += '  ' + $P_KEY + '[' + $it.k + ']' + $P_R + ' ' + $P_TXT + $it.t + $P_R + (' ' * ($colW - 2 - $vis.Length))
        }
        Write-Host $line
    }
    Write-Host ''
    Write-Host "  ${P_DIM}Made by : ${P_TXT}suk3na${P_R}"
    Write-Host "  ${P_DIM}Telegram: ${P_TXT}https://t.me/vdcry${P_R}  ${P_KEY}[click - T]${P_R}"
    Write-Host ''
}

function Pause-Key {
    Write-Host ''
    Write-Host "  ${P_DIM}any key to return${P_R}"
    [void][System.Console]::ReadKey($true)
}

function Invoke-DeepRestart {
    Write-Host ''
    Write-Host '  deep restart: resetting depth state, then guarded restart...'
    $stateFile = Join-Path $ForgeDir 'state.json'
    if (Test-Path -LiteralPath $stateFile) {
        Remove-Item -LiteralPath $stateFile -Force
        Write-Host '  [ok] depth state cleared — every session re-arms from stage 0'
    } else {
        Write-Host '  [i] no depth state on disk — nothing to clear'
    }
    Write-Host ''
    # Delegate to the guarded restart. It skips its own pid, refuses to kill the
    # session it was launched from, announces every process it stops, and gates
    # the multi-process case. This function must never grow its own kill loop.
    Invoke-KitScript 'lib\restart.ps1'
}

function Invoke-DepthReset {
    Write-Host ''
    Write-Host '  reset all depth state? every session returns to stage 0. [y/N]'
    if ((Read-Key) -eq 'y') {
        $stateFile = Join-Path $ForgeDir 'state.json'
        if (Test-Path -LiteralPath $stateFile) { Remove-Item -LiteralPath $stateFile -Force }
        Write-Host '  [ok] depth state cleared'
    } else { Write-Host '  cancelled' }
}

function Show-Logs {
    Write-Host ''
    Write-Host "  ${P_KEY}heartbeat${P_R}  ${P_DIM}(every hook fire)${P_R}"
    $hb = Join-Path $ForgeDir 'heartbeat.log'
    if (Test-Path -LiteralPath $hb) {
        Get-Content -LiteralPath $hb -Tail 12 | ForEach-Object { Write-Host "    $_" }
    } else { Write-Host '    (no heartbeat yet — make one model call in OpenCode)' }
    Write-Host ''
    Write-Host "  ${P_KEY}heal log${P_R}  ${P_DIM}(watchdog)${P_R}"
    $hl = Join-Path $ForgeDir 'heal.log'
    if (Test-Path -LiteralPath $hl) {
        Get-Content -LiteralPath $hl -Tail 8 | ForEach-Object { Write-Host "    $_" }
    } else { Write-Host '    (no watchdog runs yet)' }
}

function Show-Backups {
    Write-Host ''
    if (-not (Test-Path -LiteralPath $BackupRoot)) { Write-Host '  no backups yet'; return }
    $dirs = @(Get-ChildItem -LiteralPath $BackupRoot -Directory | Sort-Object Name -Descending | Select-Object -First 9)
    if ($dirs.Count -eq 0) { Write-Host '  no backups yet'; return }
    Write-Host "  ${P_KEY}backups${P_R}  ${P_DIM}newest first — press its number to revert${P_R}"
    $i = 1
    foreach ($d in $dirs) {
        Write-Host "    [$i] $($d.Name)"
        $i++
    }
    Write-Host '    [any other key] cancel'
    $pick = Read-Key
    if ($pick -match '^[1-9]$') {
        $idx = [int]$pick - 1
        if ($idx -lt $dirs.Count) {
            Write-Host ''
            Write-Host "  reverting from $($dirs[$idx].Name)..."
            $ok = Invoke-KitScript 'lib\revert.ps1' @{ OcHome = $OcHome; BackupStamp = $dirs[$idx].Name }
            if ($ok) { Write-Host '  [ok] reverted' }
        }
    }
}

function Toggle-Watchdog {
    try {
        $task = Get-ScheduledTask -TaskName 'ChainForgeHeal' -ErrorAction SilentlyContinue
        if ($task) {
            Unregister-ScheduledTask -TaskName 'ChainForgeHeal' -Confirm:$false -ErrorAction Stop
            Write-Host '  [ok] watchdog OFF'
        } else {
            $heal = Join-Path $KitRoot 'lib\verify-heal.ps1'
            $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$heal`" -Silent -OcHome `"$OcHome`""
            $trigger = New-ScheduledTaskTrigger -AtLogOn
            $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -DontStopOnIdleEnd -ExecutionTimeLimit ([TimeSpan]::Zero)
            $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
            Register-ScheduledTask -TaskName 'ChainForgeHeal' -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Description 'suk3na self-heal at logon' -Force -ErrorAction Stop | Out-Null
            if (-not (Get-ScheduledTask -TaskName 'ChainForgeHeal' -ErrorAction SilentlyContinue)) {
                throw 'task was not registered'
            }
            Write-Host '  [ok] watchdog ON — the chain heals itself at every logon'
        }
    } catch {
        Write-Host "  ${P_BAD}watchdog error: $($_.Exception.Message)${P_R}"
        Write-Host "  ${P_DIM}registration needs an elevated shell — run Setup.bat as administrator${P_R}"
    }
}

while ($true) {
    Write-Banner
    Show-Menu
    $k = Read-Key
    switch ($k) {
        '1' {
            Write-Host ''
            Write-Host '  full install: backup, files, config, restart.'
            # Install runs with -ForceAgentsMd, so a differing live sheet IS
            # replaced. Name the size delta before asking, never after.
            $liveSheet = Join-Path $OcHome 'AGENTS.md'
            $kitSheet  = Join-Path $KitRoot 'forge\persona\AGENTS.md'
            if ((Test-Path -LiteralPath $liveSheet) -and (Test-Path -LiteralPath $kitSheet)) {
                $liveB = (Get-Item -LiteralPath $liveSheet).Length
                $kitB  = (Get-Item -LiteralPath $kitSheet).Length
                if ($liveB -ne $kitB) {
                    Write-Host ("  AGENTS.md REPLACED: live {0}B -> kit {1}B (backup kept)" -f $liveB, $kitB)
                } else {
                    Write-Host ("  AGENTS.md re-written ({0}B, same size)" -f $liveB)
                }
            }
            Write-Host '  sure? [y/N]'
            if ((Read-Key) -eq 'y') {
                $ok = Invoke-KitScript 'lib\install.ps1' @{
                    KitRoot = $KitRoot
                    OcHome = $OcHome
                    BackupRoot = $BackupRoot
                    ForceAgentsMd = $true
                }
                if (-not $ok) { Write-Host "  ${P_BAD}install did not complete — see the output above${P_R}" }
            } else { Write-Host '  cancelled' }
            Pause-Key
        }
        '2' {
            Write-Host ''
            Write-Host '  repair: re-apply chain + plugin + config. overwrite live AGENTS.md too? [y/N]'
            $force = (Read-Key) -eq 'y'
            $ok = Invoke-KitScript 'lib\repair.ps1' @{
                KitRoot = $KitRoot
                OcHome = $OcHome
                KeepAgentsMd = (-not $force)
            }
            if ($ok) { Write-Host '  [ok] repaired — restart (3) to re-arm the plugin' }
            Pause-Key
        }
        '3' { Write-Host ''; Invoke-KitScript 'lib\restart.ps1'; Pause-Key }
        '4' { Invoke-DeepRestart; Pause-Key }
        '5' { Write-Host ''; Show-Status; Pause-Key }
        '6' { Write-Host ''; Toggle-Watchdog; Pause-Key }
        '7' {
            $exe = Get-Command opencode -ErrorAction SilentlyContinue
            if ($exe) { Start-Process -FilePath $exe.Source -WindowStyle Normal; Write-Host '  [ok] opencode launched' }
            else { Write-Host '  [warn] opencode not on PATH' }
            Pause-Key
        }
        '8' {
            Write-Host ''
            Write-Host '  full revert from latest backup (files + config keys + watchdog). sure? [y/N]'
            if ((Read-Key) -eq 'y') {
                $ok = Invoke-KitScript 'lib\revert.ps1' @{ OcHome = $OcHome }
                if ($ok) { Write-Host '  [ok] reverted — restart OpenCode' }
            } else { Write-Host '  cancelled' }
            Pause-Key
        }
        '9' { Invoke-DepthReset; Pause-Key }
        'l' { Show-Logs; Pause-Key }
        'b' { Show-Backups; Pause-Key }
        't' { Start-Process 'https://t.me/vdcry' }
        'q' { return }
        default { }
    }
}
