<#
  TrailerSaver - Winhanced data inventory (READ-ONLY)

  What it does:
    Looks for Winhanced folders in %APPDATA%, %LOCALAPPDATA%,
    %LOCALAPPDATA%\Packages, %PROGRAMDATA% and Program Files, and writes a
    report to your Desktop: winhanced-report.txt

  What it reports:
    - every file's name, size, date and type (SQLite, LiteDB, LevelDB, JSON, XML...)
    - for databases: table / field NAMES only (the structure)
    - for JSON files: the structure (key names and value types), plus up to
      2 sample game entries with anything that looks private blanked out

  What it never does:
    - change, move, copy or delete any file (it only opens files for reading)
    - read browser/web-login caches (EBWebView, Cookies, Local Storage...),
      log files, or anything whose name suggests credentials or tokens
    - send anything anywhere. The report stays on your Desktop; read it
      before sharing.

  How to run:
    Right-click this file > Run with PowerShell.
    If Windows refuses, open PowerShell and run:
      powershell -ExecutionPolicy Bypass -File "<path to this file>"
#>

$ErrorActionPreference = 'SilentlyContinue'
$report = Join-Path ([Environment]::GetFolderPath('Desktop')) 'winhanced-report.txt'
$out = New-Object System.Collections.Generic.List[string]
function W($s) { $out.Add([string]$s) }

# Folders and files that can hold logins, cookies or tokens: list them, never open them.
$skipDirPattern  = '(?i)(EBWebView|WebView2|Cookies|Local Storage|Session Storage|IndexedDB|Network|Cache|GPUCache|Code Cache|blob_storage|Service Worker|Crashpad|logs?)$'
$skipFilePattern = '(?i)(token|auth|cred|secret|password|cookie|session|account|login|oauth|\.log$|\.dmp$|\.pfx$|\.key$)'
# JSON keys whose values must never be shown.
$sensitiveKey    = '(?i)(token|auth|secret|password|passwd|cookie|session|refresh|access|apikey|api_key|credential|email|account|user(name)?$|login|steamid|sid$|cert|signature)'

function Get-FileKind([string]$path) {
  $fs = [System.IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
  try {
    $buf = New-Object byte[] 96
    $n = $fs.Read($buf, 0, 96)
  } finally { $fs.Close() }
  if ($n -le 0) { return 'empty' }
  $ascii = [System.Text.Encoding]::ASCII.GetString($buf, 0, $n)
  if ($ascii.StartsWith('SQLite format 3')) { return 'SQLite' }
  if ($ascii -match 'LiteDB') { return 'LiteDB' }
  $text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $n).TrimStart([char]0xFEFF, ' ', "`r", "`n", "`t")
  if ($text.StartsWith('{') -or $text.StartsWith('[')) { return 'JSON' }
  if ($text.StartsWith('<')) { return 'XML' }
  $name = [System.IO.Path]::GetFileName($path)
  if ($name -match '^(CURRENT|LOCK|LOG|MANIFEST-\d+)$' -or $name -match '\.(ldb|sst)$') { return 'LevelDB part' }
  return 'binary/other'
}

# Schema text from a SQLite file without any SQLite tools: CREATE statements
# are stored as plain text in the file. Values are not read.
function Get-SqliteSchema([string]$path) {
  $fs = [System.IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
  try {
    $len = [Math]::Min($fs.Length, 8MB)
    $buf = New-Object byte[] $len
    [void]$fs.Read($buf, 0, $len)
  } finally { $fs.Close() }
  $text = [System.Text.Encoding]::UTF8.GetString($buf)
  $m = [regex]::Matches($text, 'CREATE (TABLE|INDEX|VIEW|UNIQUE INDEX)[^\x00]{0,1500}?\)(?=[\x00-\x1F]|$)')
  $seen = @{}
  foreach ($x in $m) {
    $s = ($x.Value -replace '[^\x20-\x7E]', ' ') -replace '\s+', ' '
    if (-not $seen.ContainsKey($s)) { $seen[$s] = 1; W "      $s" }
  }
  if ($seen.Count -eq 0) { W '      (no schema text found in the first 8 MB)' }
}

# Likely field names in a LiteDB/BSON or other binary file: short identifier-like strings.
function Get-FieldNames([string]$path) {
  $fs = [System.IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
  try {
    $len = [Math]::Min($fs.Length, 8MB)
    $buf = New-Object byte[] $len
    [void]$fs.Read($buf, 0, $len)
  } finally { $fs.Close() }
  $text = [System.Text.Encoding]::ASCII.GetString($buf)
  # BSON field names are null-terminated and preceded by a type byte.
  $m = [regex]::Matches($text, '[\x01-\x13]([A-Za-z_][A-Za-z0-9_]{1,31})\x00')
  $counts = @{}
  foreach ($x in $m) { $k = $x.Groups[1].Value; if ($counts.ContainsKey($k)) { $counts[$k]++ } else { $counts[$k] = 1 } }
  $top = $counts.GetEnumerator() | Where-Object { $_.Value -ge 3 } | Sort-Object Value -Descending | Select-Object -First 80
  if (-not $top) { W '      (no field names found)'; return }
  W ('      field names (count): ' + (($top | ForEach-Object { "$($_.Key)($($_.Value))" }) -join ', '))
}

function Describe-Json($node, [string]$indent, [int]$depth) {
  if ($depth -gt 6) { return }
  if ($node -is [System.Management.Automation.PSCustomObject]) {
    foreach ($p in $node.PSObject.Properties) {
      $v = $p.Value
      $type = if ($null -eq $v) { 'null' } elseif ($v -is [array]) { "array[$($v.Count)]" } elseif ($v -is [System.Management.Automation.PSCustomObject]) { 'object' } else { $v.GetType().Name }
      W "$indent$($p.Name): $type"
      if ($v -is [System.Management.Automation.PSCustomObject]) { Describe-Json $v ($indent + '  ') ($depth + 1) }
      elseif ($v -is [array] -and $v.Count -gt 0) { W "$indent  [first item]"; Describe-Json $v[0] ($indent + '    ') ($depth + 1) }
    }
  }
}

function Redact($node, [int]$depth) {
  if ($depth -gt 6) { return '...' }
  if ($node -is [System.Management.Automation.PSCustomObject]) {
    $o = [ordered]@{}
    foreach ($p in $node.PSObject.Properties) {
      if ($p.Name -match $sensitiveKey) { $o[$p.Name] = '<hidden>' }
      else { $o[$p.Name] = Redact $p.Value ($depth + 1) }
    }
    return $o
  }
  if ($node -is [array]) { return @($node | Select-Object -First 3 | ForEach-Object { Redact $_ ($depth + 1) }) }
  if ($node -is [string]) {
    # Long or random-looking strings could be tokens: hide them.
    if ($node.Length -gt 120 -or $node -match '^[A-Za-z0-9+/=_\-\.]{40,}$' -or $node -match '^ey[A-Za-z0-9_\-]{10,}\.') { return '<hidden: long/random text>' }
  }
  return $node
}

# Finds the biggest list of objects in a JSON document (most likely the games).
function Find-BiggestList($node, [string]$path, [int]$depth) {
  $best = $null
  if ($depth -gt 6) { return $null }
  if ($node -is [array]) {
    if ($node.Count -gt 0 -and $node[0] -is [System.Management.Automation.PSCustomObject]) { $best = @{ Path = $path; List = $node } }
    foreach ($item in ($node | Select-Object -First 5)) {
      $c = Find-BiggestList $item "$path[]" ($depth + 1)
      if ($c -and (-not $best -or $c.List.Count -gt $best.List.Count)) { $best = $c }
    }
  } elseif ($node -is [System.Management.Automation.PSCustomObject]) {
    foreach ($p in $node.PSObject.Properties) {
      $c = Find-BiggestList $p.Value "$path.$($p.Name)" ($depth + 1)
      if ($c -and (-not $best -or $c.List.Count -gt $best.List.Count)) { $best = $c }
    }
  }
  return $best
}

W "TrailerSaver - Winhanced inventory   $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
W "Windows: $([Environment]::OSVersion.VersionString)"
W ''

$roots = @($env:APPDATA, $env:LOCALAPPDATA, (Join-Path $env:LOCALAPPDATA 'Packages'), $env:ProgramData, $env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ -and (Test-Path $_) }
Write-Host 'TrailerSaver: looking for Winhanced folders (read-only)...'
$dirs = foreach ($r in $roots) { Get-ChildItem -LiteralPath $r -Directory -Force | Where-Object { $_.Name -match '(?i)winhanced' } }

# Also report how Winhanced is registered with Windows (launch links).
# Only keys with "winhanced" in their name are read, so this stays fast.
Write-Host 'Checking Winhanced launch links...'
W '== Registered URL schemes / classes mentioning Winhanced (for launching) =='
foreach ($classes in @('HKCU:\Software\Classes', 'HKLM:\Software\Classes')) {
  Get-ChildItem -LiteralPath $classes | Where-Object { $_.PSChildName -match '(?i)winhanced' } | ForEach-Object {
    $cmd = (Get-ItemProperty -LiteralPath (Join-Path $_.PSPath 'shell\open\command')).'(default)'
    $isUrl = $null -ne (Get-ItemProperty -LiteralPath $_.PSPath).'URL Protocol'
    W "  $($_.PSChildName)$(if ($isUrl) { '://  (URL scheme)' } else { '' })   ->  $cmd"
  }
}
W ''
Write-Host 'Checking installed programs...'
W '== Installed program entries =='
Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' |
  Where-Object { $_.DisplayName -match '(?i)winhanced' } |
  ForEach-Object { W "  $($_.DisplayName) $($_.DisplayVersion)  at: $($_.InstallLocation)" }
W ''

if (-not $dirs) { W 'No Winhanced folders found in AppData, LocalAppData, Packages, ProgramData or Program Files.' }

foreach ($d in $dirs) {
  Write-Host "Reading folder: $($d.FullName)"
  W "=================================================================="
  W "FOLDER: $($d.FullName)"
  W "=================================================================="
  $files = Get-ChildItem -LiteralPath $d.FullName -Recurse -File -Force
  $skippedDirs = @{}
  foreach ($f in $files) {
    $rel = $f.FullName.Substring($d.FullName.Length).TrimStart('\', '/')
    $parts = $rel.Split([char[]]@('\', '/'))
    $blocked = $parts | Select-Object -SkipLast 1 | Where-Object { $_ -match $skipDirPattern } | Select-Object -First 1
    if ($blocked) { $skippedDirs[$blocked] = 1 + [int]$skippedDirs[$blocked]; continue }
    if ($f.Extension -match '(?i)^\.(dll|exe|pdb|png|jpg|jpeg|webp|gif|ico|mp4|webm|wav|ogg|mp3|ttf|otf|pri|winmd|msix|cab)$') { continue }

    $kb = [Math]::Round($f.Length / 1KB, 1)
    if ($f.Name -match $skipFilePattern) { W "- $rel  ($kb KB)  [not opened: name suggests private data]"; continue }
    Write-Host "  $rel"
    $kind = Get-FileKind $f.FullName
    W "- $rel  ($kb KB, $($f.LastWriteTime.ToString('yyyy-MM-dd')), $kind)"

    if ($kind -eq 'SQLite') { Get-SqliteSchema $f.FullName }
    elseif ($kind -eq 'LiteDB' -or ($kind -eq 'binary/other' -and $f.Extension -match '(?i)^\.(db|dat|bin|cache|litedb)$')) { Get-FieldNames $f.FullName }
    elseif ($kind -eq 'JSON' -and $f.Length -lt 200MB) {
      try {
        $json = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        W '    structure:'
        if ($json -is [array]) { W "    (top level is array[$($json.Count)]) first item:"; if ($json.Count -gt 0) { Describe-Json $json[0] '      ' 0 } }
        else { Describe-Json $json '      ' 0 }
        $list = Find-BiggestList $json '$' 0
        if ($list -and $list.List.Count -ge 3) {
          W "    biggest list: $($list.Path) with $($list.List.Count) entries. Samples (private-looking values hidden):"
          foreach ($e in ($list.List | Select-Object -First 2)) {
            W ('      ' + ((Redact $e 0) | ConvertTo-Json -Depth 6 -Compress))
          }
        }
      } catch { W '    (could not parse as JSON)' }
    }
  }
  foreach ($k in $skippedDirs.Keys) { W "- [skipped $($skippedDirs[$k]) files inside '$k' folders: browser/login data or caches]" }
  W ''
}

$out | Set-Content -LiteralPath $report -Encoding UTF8
Write-Host ''
Write-Host "Done. Report saved to: $report" -ForegroundColor Green
Write-Host 'Nothing was changed. Please read the report before sharing it.'
Read-Host 'Press Enter to close'
