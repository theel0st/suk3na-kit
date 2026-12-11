<#
    verify-kit.ps1 — self-check for the merged suk3na kit.

    Run before install, after install, after revert. Exit 0 = all cells pass,
    1 = at least one cell failed. Read-only: touches nothing under OcHome.

    Every list check reads the real declaration out of the script that owns it
    and compares against the scripts that must mirror it. A list is extracted
    with paren matching, not a line regex, because the same list is written on
    one line in install.ps1 and across five in revert.ps1 / status.ps1.
#>

$ErrorActionPreference = 'Stop'
$KitRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$OcHome  = Join-Path $env:USERPROFILE '.config\opencode'
$Opener  = '[suk3na] [https://t.me/vdcry]'

$script:Fails = 0

function Chk {
    param([string]$Name, [bool]$Ok, [string]$Detail)
    if ($Ok) {
        Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green
    } else {
        $script:Fails++
        Write-Host ("  [FAIL] {0}" -f $Name) -ForegroundColor Red
    }
    if ($Detail) { Write-Host ("         {0}" -f $Detail) -ForegroundColor DarkGray }
}

function Section { param([string]$T) Write-Host ""; Write-Host ("== {0} ==" -f $T) -ForegroundColor Cyan }

# Pull every '*.md' literal out of the parenthesised array whose opening paren
# follows $Marker. Works whether the array is one line or twenty.
function Get-MdList {
    param([string]$Path, [string]$Marker)
    $raw = [System.IO.File]::ReadAllText($Path)
    $at  = $raw.IndexOf($Marker, [System.StringComparison]::OrdinalIgnoreCase)
    if ($at -lt 0) { return $null }
    $open = $raw.IndexOf('(', $at)
    if ($open -lt 0) { return $null }
    $depth = 0
    $end   = -1
    for ($k = $open; $k -lt $raw.Length; $k++) {
        $c = $raw[$k]
        if ($c -eq '(') { $depth++ }
        elseif ($c -eq ')') {
            $depth--
            if ($depth -eq 0) { $end = $k; break }
        }
    }
    if ($end -lt 0) { return $null }
    $block = $raw.Substring($open, $end - $open + 1)
    $out = @()
    foreach ($m in [regex]::Matches($block, "'([^']+\.md)'")) { $out += $m.Groups[1].Value }
    return ,$out
}

function Join-Sorted { param($List) return (($List | Sort-Object) -join ',') }

$installPs1 = Join-Path $KitRoot 'lib\install.ps1'
$revertPs1  = Join-Path $KitRoot 'lib\revert.ps1'
$statusPs1  = Join-Path $KitRoot 'lib\status.ps1'
$restartPs1 = Join-Path $KitRoot 'lib\restart.ps1'
$fragJson   = Join-Path $KitRoot 'forge\opencode.fragment.json'
$forgeAgents  = Join-Path $KitRoot 'forge\agents'
$forgeCommands = Join-Path $KitRoot 'forge\commands'

# ---------------------------------------------------------------- 1. parse
Section 'parse gate'
$libScripts = @(Get-ChildItem -LiteralPath (Join-Path $KitRoot 'lib') -Filter '*.ps1' -File)
$parseBad = @()
foreach ($f in $libScripts) {
    $errs = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errs)
    if ($errs -and $errs.Count -gt 0) { $parseBad += ("{0} ({1} err)" -f $f.Name, $errs.Count) }
}
$parseDetail = if ($parseBad.Count -eq 0) { "{0} scripts parse clean" -f $libScripts.Count } else { $parseBad -join '; ' }
Chk 'lib\*.ps1 parse' ($parseBad.Count -eq 0) $parseDetail

# --------------------------------------------------------------- 2. agents
Section 'agent manifest parity'
$instAgents = Get-MdList -Path $installPs1 -Marker '$kitAgentNames'
$revAgents  = Get-MdList -Path $revertPs1  -Marker '$kitAgents'
$stAgents   = Get-MdList -Path $statusPs1  -Marker '$agentNames'

Chk 'install.ps1 declares an agent list' ($null -ne $instAgents -and $instAgents.Count -gt 0) ("count = {0}" -f @($instAgents).Count)
Chk 'revert.ps1 declares an agent list'  ($null -ne $revAgents  -and $revAgents.Count  -gt 0) ("count = {0}" -f @($revAgents).Count)
Chk 'status.ps1 declares an agent list'  ($null -ne $stAgents   -and $stAgents.Count   -gt 0) ("count = {0}" -f @($stAgents).Count)

if ($instAgents -and $revAgents -and $stAgents) {
    $ai = Join-Sorted $instAgents
    $ar = Join-Sorted $revAgents
    $as = Join-Sorted $stAgents
    $instOnly = @($instAgents | Where-Object { $revAgents -notcontains $_ })
    $revOnly  = @($revAgents  | Where-Object { $instAgents -notcontains $_ })
    $stDiff   = @($instAgents | Where-Object { $stAgents -notcontains $_ })
    $diff = @()
    if ($instOnly.Count) { $diff += ('install-only: ' + ($instOnly -join ',')) }
    if ($revOnly.Count)  { $diff += ('revert-only: '  + ($revOnly -join ',')) }
    if ($stDiff.Count)   { $diff += ('status-missing: ' + ($stDiff -join ',')) }
    $d = if ($diff.Count -eq 0) { "{0} names identical across install / revert / status" -f $instAgents.Count } else { $diff -join ' | ' }
    Chk 'agent lists identical' ($ai -eq $ar -and $ai -eq $as) $d

    # every declared agent must have a file to come from
    $missingSrc = @($instAgents | Where-Object { -not (Test-Path -LiteralPath (Join-Path $forgeAgents $_)) })
    Chk 'every declared agent has forge source' ($missingSrc.Count -eq 0) $(if ($missingSrc.Count) { $missingSrc -join ', ' } else { 'all present' })
}

# --------------------------------------------------------------- 3. commands
Section 'command manifest parity'
$revCmds = Get-MdList -Path $revertPs1 -Marker '$kitCommands'
$stCmds  = Get-MdList -Path $statusPs1 -Marker '$cmdNames'
# install.ps1 has no named variable for this list; it is inline in a foreach.
$rawInst = [System.IO.File]::ReadAllText($installPs1)
$instCmds = @()
$foreachAt = $rawInst.IndexOf('foreach ($cmdName in @(')
if ($foreachAt -ge 0) {
    $open = $rawInst.IndexOf('(', $foreachAt)
    $close = $rawInst.IndexOf(')', $open)
    if ($open -ge 0 -and $close -gt $open) {
        $blk = $rawInst.Substring($open, $close - $open + 1)
        foreach ($m in [regex]::Matches($blk, "'([^']+\.md)'")) { $instCmds += $m.Groups[1].Value }
    }
}

Chk 'install.ps1 declares a command list' ($instCmds.Count -gt 0) ("count = {0}" -f $instCmds.Count)
Chk 'revert.ps1 declares a command list'  ($null -ne $revCmds -and $revCmds.Count -gt 0) ("count = {0}" -f @($revCmds).Count)
Chk 'status.ps1 declares a command list'  ($null -ne $stCmds  -and $stCmds.Count  -gt 0) ("count = {0}" -f @($stCmds).Count)

if ($instCmds.Count -and $revCmds -and $stCmds) {
    $ci = Join-Sorted $instCmds
    $cr = Join-Sorted $revCmds
    $cs = Join-Sorted $stCmds
    $d = if ($ci -eq $cr -and $ci -eq $cs) { "{0} names identical across install / revert / status" -f $instCmds.Count } else { "install=[$ci] revert=[$cr] status=[$cs]" }
    Chk 'command lists identical' ($ci -eq $cr -and $ci -eq $cs) $d

    $missingCmd = @($instCmds | Where-Object { -not (Test-Path -LiteralPath (Join-Path $forgeCommands $_)) })
    Chk 'every declared command has forge source' ($missingCmd.Count -eq 0) $(if ($missingCmd.Count) { $missingCmd -join ', ' } else { 'all present' })
}

# ---------------------------------------------------------------- 4. counts
Section 'forge inventory'
$srcAgents = @(Get-ChildItem -LiteralPath $forgeAgents -Filter '*.md' -File -ErrorAction SilentlyContinue)
$srcCmds   = @(Get-ChildItem -LiteralPath $forgeCommands -Filter '*.md' -File -ErrorAction SilentlyContinue)
$orphanAgents = @($srcAgents.Name | Where-Object { $instAgents -and $instAgents -notcontains $_ })
$orphanCmds   = @($srcCmds.Name   | Where-Object { $instCmds.Count -and $instCmds -notcontains $_ })
Chk 'forge\agents matches manifest' ($srcAgents.Count -eq @($instAgents).Count -and $orphanAgents.Count -eq 0) ("{0} files, orphans: {1}" -f $srcAgents.Count, $(if ($orphanAgents.Count) { $orphanAgents -join ',' } else { 'none' }))
Chk 'forge\commands matches manifest' ($srcCmds.Count -eq @($instCmds).Count -and $orphanCmds.Count -eq 0) ("{0} files, orphans: {1}" -f $srcCmds.Count, $(if ($orphanCmds.Count) { $orphanCmds -join ',' } else { 'none' }))

# ---------------------------------------------------------------- 5. register
Section 'register residue'
$residueFiles = @()
$residueFiles += @($srcAgents.FullName)
$residueFiles += @($srcCmds.FullName)
$residueHits = @()
foreach ($p in $residueFiles) {
    foreach ($pat in @('\[V\]', '\[÷\]', '\bcarrier\b', 'transmission only')) {
        foreach ($m in (Select-String -LiteralPath $p -Pattern $pat -AllMatches -ErrorAction SilentlyContinue)) {
            $residueHits += ("{0}:L{1} {2}" -f (Split-Path $p -Leaf), $m.LineNumber, $pat)
        }
    }
}
Chk 'no retired persona vocabulary in shipped agent/command bodies' ($residueHits.Count -eq 0) $(if ($residueHits.Count) { $residueHits -join ' | ' } else { 'clean' })

# ---------------------------------------------------------------- 6. openers
# A command file is a prompt, not a transcript: the close line is an instruction
# the model must emit, so the literal has to appear in the body. It is not the
# file's final bytes and never was.
Section 'command openers and close strings'
foreach ($name in @('vkey.md', 'vbench.md')) {
    $p = Join-Path $forgeCommands $name
    if (-not (Test-Path -LiteralPath $p)) { Chk ("{0} carries the bench opener" -f $name) $false 'file missing'; continue }
    $txt = [System.IO.File]::ReadAllText($p)
    Chk ("{0} carries the bench opener" -f $name) ($txt.Contains($Opener)) ''

    $hasPass = $txt.Contains('[suk3na] bench verified.')
    $hasFail = $txt.Contains('[suk3na] bench incomplete')
    Chk ("{0} defines both close strings" -f $name) ($hasPass -and $hasFail) ("verified={0} incomplete={1}" -f $hasPass, $hasFail)

    # the close must be bound to a decision, not floated as a suggestion.
    # vkey.md wraps the sentence across two lines and starts it lowercase, so
    # collapse whitespace and compare case-insensitively.
    $flat = ($txt -replace '\s+', ' ')
    $bindsVerdict = ($flat -imatch 'close with exactly one of these, verbatim')
    Chk ("{0} binds the close to a rule" -f $name) $bindsVerdict ''

    # and the file must not end on a question
    $tail = $txt.TrimEnd()
    $lastLine = ($tail -split "`n")[-1].Trim()
    Chk ("{0} does not close on a question" -f $name) (-not $lastLine.EndsWith('?')) ("last line = '{0}'" -f $lastLine)
}

# ---------------------------------------------------------------- 7. kill path
Section 'single guarded kill path'
$killSites = @()
foreach ($f in $libScripts) {
    $n = @(Select-String -LiteralPath $f.FullName -Pattern 'Stop-Process' -AllMatches -ErrorAction SilentlyContinue)
    $count = 0
    foreach ($x in $n) { $count += $x.Matches.Count }
    if ($count -gt 0) { $killSites += ("{0} x{1}" -f $f.Name, $count) }
}
$killTotal = 0
foreach ($f in $libScripts) {
    foreach ($x in @(Select-String -LiteralPath $f.FullName -Pattern 'Stop-Process' -AllMatches -ErrorAction SilentlyContinue)) { $killTotal += $x.Matches.Count }
}
Chk 'exactly one Stop-Process site across lib' ($killTotal -eq 1) ("total = {0} in {1}" -f $killTotal, $(if ($killSites.Count) { $killSites -join ', ' } else { 'none' }))
$guardHits = @(Select-String -LiteralPath $restartPs1 -Pattern 'OPENCODE_SESSION_ID|\$PID|Force|SkipRestart' -AllMatches -ErrorAction SilentlyContinue)
Chk 'restart.ps1 carries the guard logic' ($guardHits.Count -ge 3) ("{0} guard references" -f $guardHits.Count)

# ---------------------------------------------------------------- 8. chain
Section 'chain directory'
$liveChain = Join-Path $OcHome 'chain'
$chainFiles = @()
if (Test-Path -LiteralPath $liveChain) { $chainFiles = @(Get-ChildItem -LiteralPath $liveChain -Filter '*.md' -File) }
Chk 'live chain\*.md present' ($chainFiles.Count -eq 6) ("count = {0}" -f $chainFiles.Count)
$vbenchTxt = if (Test-Path -LiteralPath (Join-Path $forgeCommands 'vbench.md')) { [System.IO.File]::ReadAllText((Join-Path $forgeCommands 'vbench.md')) } else { '' }
$namedAll = $true
foreach ($stem in @('00-RANK', '01-STACK', '02-SEAL', '03-NULL', '04-PATH', '05-DEPTH')) {
    if (-not $vbenchTxt.Contains($stem)) { $namedAll = $false }
}
Chk 'vbench.md names all six chain files' $namedAll ''

# ---------------------------------------------------------------- 9. fragment
Section 'opencode fragment'
$fragOk = $false
$fragDetail = 'unreadable'
if (Test-Path -LiteralPath $fragJson) {
    $bytes = [System.IO.File]::ReadAllBytes($fragJson)
    $bom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    Chk 'fragment json is BOM-less' (-not $bom) $(if ($bom) { 'starts with EF BB BF' } else { 'first byte = 0x{0:X2}' -f $bytes[0] })
    try {
        $j = [System.IO.File]::ReadAllText($fragJson) | ConvertFrom-Json
        $agent = $j.default_agent
        $nIns = @($j.instructions).Count
        $nPlug = @($j.plugins).Count
        $hasSchema = [bool]$j.'$schema'
        $fragOk = ($agent -eq 'v' -and $nIns -eq 7 -and $nPlug -eq 1 -and $hasSchema)
        $fragDetail = ("default_agent={0} instructions={1} plugins={2} schema={3}" -f $agent, $nIns, $nPlug, $hasSchema)
    } catch {
        $fragDetail = ("parse error: {0}" -f $_.Exception.Message)
    }
}
Chk 'fragment json shape' $fragOk $fragDetail

# ---------------------------------------------------------------- 10. safety
Section 'untouchables'
$skillsRefs = 0
foreach ($f in $libScripts) {
    foreach ($x in @(Select-String -LiteralPath $f.FullName -Pattern '\bskills\b' -AllMatches -ErrorAction SilentlyContinue)) { $skillsRefs += $x.Matches.Count }
}
Chk 'no script reaches into skills\' ($skillsRefs -eq 0) ("references = {0}" -f $skillsRefs)

$hashesPath = Join-Path $KitRoot 'hashes.json'
if (Test-Path -LiteralPath $hashesPath) {
    $ht = [System.IO.File]::ReadAllText($hashesPath)
    Chk 'hashes.json does not pin AGENTS.md' (-not ($ht -match 'AGENTS\.md')) ''
} else {
    Write-Host '         note: hashes.json not present at kit root' -ForegroundColor DarkGray
}

# ---------------------------------------------------------------- 11. backups
Section 'snapshot retention'
$installTxt = [System.IO.File]::ReadAllText($installPs1)
$keepMatch = [regex]::Match($installTxt, '\$KeepSnapshots\s*=\s*(\d+)')
Chk 'install.ps1 declares a snapshot cap' $keepMatch.Success $(if ($keepMatch.Success) { "KeepSnapshots = {0}" -f $keepMatch.Groups[1].Value } else { 'variable not found' })

# ---------------------------------------------------------------- summary
Write-Host ""
if ($script:Fails -eq 0) {
    Write-Host "  ALL CELLS PASS" -ForegroundColor Green
    Write-Host ("  kit = {0}" -f $KitRoot) -ForegroundColor DarkGray
    exit 0
} else {
    Write-Host ("  {0} CELL(S) FAILED" -f $script:Fails) -ForegroundColor Red
    exit 1
}
