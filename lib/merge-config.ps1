# Merges forge\opencode.fragment.json into the live OpenCode config ADDITIVELY.
# - Adds missing kit keys; never overwrites an existing key.
# - Appends missing kit instructions and the chain-forge plugin; never removes.
# - Leaves the file untouched when every kit entry is already present.
# - Refuses to write when the existing config cannot be parsed.
param(
    [Parameter(Mandatory = $true)][string]$OcHome,
    [Parameter(Mandatory = $true)][string]$FragmentPath
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

function To-Hashtable($InputObject) {
    if ($null -eq $InputObject) { return @{} }
    if ($InputObject -is [hashtable]) { return $InputObject }
    $h = @{}
    foreach ($p in $InputObject.PSObject.Properties) {
        $val = $p.Value
        if ($val -is [pscustomobject]) { $h[$p.Name] = To-Hashtable $val }
        elseif ($val -is [System.Array]) { $h[$p.Name] = @($val) }
        else { $h[$p.Name] = $val }
    }
    return $h
}

# The fragment declares paths against the default global config dir. When the
# installer targets a different OcHome (tests, portable layout), rewrite that
# prefix so the config points at the tree that was actually installed.
$OcHomePosix = ($OcHome -replace '\\', '/').TrimEnd('/')
$DefaultHomePosix = (($HOME -replace '\\', '/').TrimEnd('/')) + '/.config/opencode'

function Resolve-KitPath([string]$Path) {
    $expanded = Expand-HomePath $Path
    if ([string]::IsNullOrWhiteSpace($expanded)) { return $expanded }
    if ($expanded.StartsWith($DefaultHomePosix + '/')) {
        return $OcHomePosix + $expanded.Substring($DefaultHomePosix.Length)
    }
    return $expanded
}

function Test-KitInstructionPath([string]$Path) {
    $p = $Path -replace '\\', '/'
    foreach ($root in @($OcHomePosix, $DefaultHomePosix)) {
        foreach ($sub in @('/persona/', '/chain/')) {
            if ($p.StartsWith($root + $sub, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
    }
    return $false
}

function New-PluginEntry($Entry) {
    $pkg = Get-PluginPackage $Entry
    if ([string]::IsNullOrWhiteSpace($pkg)) { return $null }
    $out = [ordered]@{ package = (Resolve-KitPath $pkg) }
    $opts = $null
    $hasOpts = $false
    if ($Entry -is [System.Collections.IDictionary]) {
        $hasOpts = $Entry.Contains('options')
        if ($hasOpts) { $opts = $Entry['options'] }
    } elseif ($Entry -isnot [string] -and $Entry.PSObject.Properties.Name -contains 'options') {
        $hasOpts = $true
        $opts = $Entry.options
    }
    if ($hasOpts -and $null -ne $opts) { $out.options = $opts }
    return $out
}

$jsonPath = Join-Path $OcHome 'opencode.json'
$jsoncPath = Join-Path $OcHome 'opencode.jsonc'

# Write back to the config the machine already uses. If only JSONC exists,
# merge into it; a second opencode.json would shadow or duplicate the first.
$target = $jsonPath
if (-not (Test-Path -LiteralPath $jsonPath) -and (Test-Path -LiteralPath $jsoncPath)) {
    $target = $jsoncPath
}

$fragObj = Read-JsonFile $FragmentPath
if ($null -eq $fragObj) { throw "fragment not found or empty: $FragmentPath" }
if ($fragObj -isnot [System.Management.Automation.PSCustomObject]) {
    throw "fragment root is not a JSON object: $FragmentPath"
}
$patch = To-Hashtable $fragObj

$base = @{}
$exists = Test-Path -LiteralPath $target
if ($exists) {
    try {
        $baseObj = Read-JsonFile $target
    } catch {
        throw "config parse failed ($target): $($_.Exception.Message) — file left untouched"
    }
    if ($null -ne $baseObj) {
        if ($baseObj -isnot [System.Management.Automation.PSCustomObject]) {
            throw "config root is not a JSON object: $target — file left untouched"
        }
        $base = To-Hashtable $baseObj
    }
}

$changed = $false

# $schema — add only when absent.
if ($patch.ContainsKey('$schema') -and -not $base.ContainsKey('$schema')) {
    $base['$schema'] = $patch['$schema']
    $changed = $true
}

# default_agent — add only when absent or empty. An operator's choice stands.
if ($patch.ContainsKey('default_agent')) {
    $current = ''
    if ($base.ContainsKey('default_agent')) { $current = [string]$base['default_agent'] }
    if ([string]::IsNullOrWhiteSpace($current)) {
        $base['default_agent'] = $patch['default_agent']
        $changed = $true
    }
}

# instructions — append missing kit entries, keep every operator entry in place.
if ($patch.ContainsKey('instructions')) {
    $existing = @()
    if ($base.ContainsKey('instructions')) { $existing = @($base['instructions']) }
    $merged = New-Object System.Collections.ArrayList
    foreach ($item in $existing) { [void]$merged.Add([string]$item) }
    foreach ($item in @($patch['instructions'])) {
        $s = Resolve-KitPath ([string]$item)
        if ([string]::IsNullOrWhiteSpace($s)) { continue }
        if ((Test-KitInstructionPath $s) -and -not (Test-Path -LiteralPath $s)) {
            Write-Host "[skip] dead kit instruction path: $s" -ForegroundColor Yellow
            continue
        }
        if (-not ($merged -contains $s)) {
            [void]$merged.Add($s)
            $changed = $true
        }
    }
    if ($merged.Count -gt 0) { $base['instructions'] = $merged.ToArray() }
}

# plugins — append the kit entry only when no chain-forge entry exists in
# either plugins[] or the deprecated plugin[] key. Existing entries stay.
if ($patch.ContainsKey('plugins')) {
    $existing = @()
    if ($base.ContainsKey('plugins')) { $existing = @($base['plugins']) }
    $legacy = @()
    if ($base.ContainsKey('plugin')) { $legacy = @($base['plugin']) }
    $hasKit = $false
    foreach ($entry in @($existing) + @($legacy)) {
        if (Test-PluginMatch $entry 'chain-forge|chain-lock') { $hasKit = $true; break }
    }
    if (-not $hasKit) {
        foreach ($entry in @($patch['plugins'])) {
            $newEntry = New-PluginEntry $entry
            if ($null -eq $newEntry) { continue }
            $existing += $newEntry
            $base['plugins'] = $existing
            $changed = $true
            break
        }
    }
}

if (-not $changed) {
    Write-Host "[ok] config already carries the kit entries — left untouched ($target)"
    return
}

$out = ($base | ConvertTo-Json -Depth 100)
[System.IO.File]::WriteAllText($target, $out + [Environment]::NewLine, [System.Text.UTF8Encoding]::new($false))
if ($target -match '\.jsonc$') {
    Write-Warning 'JSONC comments are not preserved on rewrite; the original is in the full backup'
}
Write-Host "[ok] config updated additively: $target"
