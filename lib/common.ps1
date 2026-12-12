# suk3na — shared helpers. Dot-source only; no side effects.
# Every kit script uses these so config parsing, path expansion and tree
# copies behave identically in install, status, heal and revert.

function Read-JsonFile {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $raw = [System.IO.File]::ReadAllText($Path)
    if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
    if ($Path -match '\.jsonc$') {
        # PowerShell 5.1 cannot parse JSONC. Strip line comments, block
        # comments and trailing commas before handing it to ConvertFrom-Json.
        $raw = [regex]::Replace($raw, '(?m)^\s*//.*$', '')
        $raw = [regex]::Replace($raw, '/\*.*?\*/', '', [System.Text.RegularExpressions.RegexOptions]::Singleline)
        $raw = [regex]::Replace($raw, ',(\s*[}\]])', '$1')
    }
    return ($raw | ConvertFrom-Json)
}

function Get-ConfigPath {
    param([Parameter(Mandatory = $true)][string]$OcHome)
    $json = Join-Path $OcHome 'opencode.json'
    if (Test-Path -LiteralPath $json) { return $json }
    $jsonc = Join-Path $OcHome 'opencode.jsonc'
    if (Test-Path -LiteralPath $jsonc) { return $jsonc }
    return $json
}

function Expand-HomePath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    $homePosix = ($HOME -replace '\\', '/').TrimEnd('/')
    if ($Path -eq '~') { return $homePosix }
    if ($Path.StartsWith('~/') -or $Path.StartsWith('~\')) {
        return $homePosix + '/' + $Path.Substring(2)
    }
    return ($Path -replace '\\', '/')
}

function Copy-Tree {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination,
        [string[]]$Exclude = @()
    )
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    $destFull = $Destination.TrimEnd('\', '/')
    foreach ($item in Get-ChildItem -LiteralPath $Source -Force) {
        $itemFull = $item.FullName.TrimEnd('\', '/')
        $skip = $false
        foreach ($x in $Exclude) {
            if ([string]::IsNullOrWhiteSpace($x)) { continue }
            if ($itemFull -ieq $x.TrimEnd('\', '/')) { $skip = $true; break }
        }
        if ($skip) { continue }
        # Never recurse into the destination when it sits inside the source.
        if ($itemFull -ieq $destFull) { continue }
        $target = Join-Path $Destination $item.Name
        if ($item.PSIsContainer) {
            Copy-Tree -Source $item.FullName -Destination $target -Exclude $Exclude
        } else {
            Copy-Item -LiteralPath $item.FullName -Destination $target -Force
        }
    }
}

function Get-PluginPackage {
    param($Entry)
    if ($null -eq $Entry) { return $null }
    if ($Entry -is [string]) { return [string]$Entry }
    # Entries normalized by an earlier merge in this same run are
    # OrderedDictionary/hashtable, not PSCustomObject; both shapes must read
    # back or the second merge pass silently drops the operator's plugins.
    if ($Entry -is [System.Collections.IDictionary]) {
        if ($Entry.Contains('package')) { return [string]$Entry['package'] }
        return $null
    }
    if ($Entry.PSObject.Properties.Name -contains 'package') { return [string]$Entry.package }
    return $null
}

function Test-PluginMatch {
    param($Entry, [Parameter(Mandatory = $true)][string]$Pattern)
    $pkg = Get-PluginPackage $Entry
    return [bool]($pkg -and ($pkg -match $Pattern))
}

function Get-ConfigPluginEntries {
    param($Config)
    $list = @()
    if ($null -eq $Config) { return $list }
    if ($Config.PSObject.Properties.Name -contains 'plugins') { $list += @($Config.plugins) }
    if ($Config.PSObject.Properties.Name -contains 'plugin') { $list += @($Config.plugin) }
    return $list
}

# Render the kill-list bullets in chain/02-SEAL.md from the canonical
# plugins/chain-forge/stems.json. Both install and the logon watchdog call
# this, so "detect" (engine regexes) and "block" (written seal) can never drift
# apart. Returns the number of stems written, or $null when there is nothing
# to render (first-run portable layout, markers absent).
function Update-SealStems {
    param([Parameter(Mandatory = $true)][string]$OcHome)

    $stemsPath = Join-Path $OcHome 'plugins\chain-forge\stems.json'
    $sealPath = Join-Path $OcHome 'chain\02-SEAL.md'
    if (-not (Test-Path -LiteralPath $stemsPath)) { return $null }
    if (-not (Test-Path -LiteralPath $sealPath)) { return $null }

    $doc = Get-Content -LiteralPath $stemsPath -Raw | ConvertFrom-Json
    $stems = @($doc.stems)
    if ($stems.Count -eq 0) { throw 'stems.json has no stems' }

    $seal = [System.IO.File]::ReadAllText($sealPath)
    $pattern = '(?s)<!-- stems:begin[^>]*-->.*?<!-- stems:end -->'
    if (-not [regex]::IsMatch($seal, $pattern)) {
        # A restored seal without markers is operator-owned text; leave it.
        return $null
    }

    $bullets = ($stems | ForEach-Object { "- /$_/i" }) -join "`n"
    $replacement = "<!-- stems:begin — rendered from plugins/chain-forge/stems.json; edit the json, not this section -->`n$bullets`n<!-- stems:end -->"
    $next = [regex]::Replace($seal, $pattern, $replacement)
    if ($next -ne $seal) {
        [System.IO.File]::WriteAllText($sealPath, $next, [System.Text.UTF8Encoding]::new($false))
    }
    return $stems.Count
}

# SHA-256 map of every file under the given oc-relative entries, keyed by the
# path relative to OcHome with forward slashes. Entries may be files or
# directories; missing entries are skipped. Used by install (baseline) and
# verify-heal (drift check) so both always agree on the covered set.
function Get-RelativeFileMap {
    param(
        [Parameter(Mandatory = $true)][string]$OcHome,
        [Parameter(Mandatory = $true)][string[]]$Rels
    )
    $map = [ordered]@{}
    $root = $OcHome.TrimEnd('\', '/')
    foreach ($rel in $Rels) {
        $p = Join-Path $root $rel
        if (-not (Test-Path -LiteralPath $p)) { continue }
        if (Test-Path -LiteralPath $p -PathType Container) {
            Get-ChildItem -LiteralPath $p -Recurse -File -Force | ForEach-Object {
                $r = $_.FullName.Substring($root.Length).TrimStart([char[]]@('\', '/')) -replace '\\', '/'
                $map[$r] = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLower()
            }
        } else {
            $r = $p.Substring($root.Length).TrimStart([char[]]@('\', '/')) -replace '\\', '/'
            $map[$r] = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower()
        }
    }
    return $map
}
