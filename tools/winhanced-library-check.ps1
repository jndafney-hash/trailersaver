<#
  TrailerSaver - Winhanced library check, part 2 (READ-ONLY)

  Opens Winhanced's library.db strictly read-only (SQLite "immutable" mode:
  no locks, no writes, no journal files) using the SQLite engine that ships
  with Windows (winsqlite3.dll), and writes a short summary to your Desktop:
  winhanced-library-check.txt

  It reports:
    - the columns of the games table (names and types only)
    - how many games each store has, and how many are installed/owned
    - the SHAPE of launch commands per store, with ids masked (e.g.
      steam://rungameid/#), never full values
    - whether a media/trailer column exists and what kind of links it holds
      (video file extensions and hosts only)

  It never prints account names, tokens, friends, emails or any column
  whose name suggests private data, and it never changes any file.

  Run: open PowerShell and paste
    powershell -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\winhanced-library-check.ps1"
#>
param(
  [string]$DbPath = (Join-Path $env:LOCALAPPDATA 'Winhanced\library.db'),
  [string]$SqliteLib = 'winsqlite3.dll'
)
$ErrorActionPreference = 'Stop'
$out = New-Object System.Collections.Generic.List[string]
function W($s) { $out.Add([string]$s); Write-Host $s }
$report = Join-Path ([Environment]::GetFolderPath('Desktop')) 'winhanced-library-check.txt'

$src = @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class WhSqlite {
  const string L = "__LIB__";
  [DllImport(L, CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_open_v2(byte[] f, out IntPtr db, int flags, IntPtr vfs);
  [DllImport(L, CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_prepare16_v2(IntPtr db, [MarshalAs(UnmanagedType.LPWStr)] string sql, int n, out IntPtr st, IntPtr tail);
  [DllImport(L, CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_step(IntPtr st);
  [DllImport(L, CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_column_count(IntPtr st);
  [DllImport(L, CallingConvention = CallingConvention.Cdecl)] static extern IntPtr sqlite3_column_text16(IntPtr st, int i);
  [DllImport(L, CallingConvention = CallingConvention.Cdecl)] static extern IntPtr sqlite3_column_name16(IntPtr st, int i);
  [DllImport(L, CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_finalize(IntPtr st);
  [DllImport(L, CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_close(IntPtr db);
  [DllImport(L, CallingConvention = CallingConvention.Cdecl)] static extern IntPtr sqlite3_errmsg16(IntPtr db);
  public static IntPtr Open(string uri) {
    IntPtr db;
    // SQLITE_OPEN_READONLY (0x1) | SQLITE_OPEN_URI (0x40)
    var bytes = System.Text.Encoding.UTF8.GetBytes(uri + "\0");
    int rc = sqlite3_open_v2(bytes, out db, 0x1 | 0x40, IntPtr.Zero);
    if (rc != 0) throw new Exception("open failed (" + rc + "): " + Marshal.PtrToStringUni(sqlite3_errmsg16(db)));
    return db;
  }
  public static List<Dictionary<string, string>> Query(IntPtr db, string sql) {
    IntPtr st;
    if (sqlite3_prepare16_v2(db, sql, -1, out st, IntPtr.Zero) != 0)
      throw new Exception(Marshal.PtrToStringUni(sqlite3_errmsg16(db)));
    var rows = new List<Dictionary<string, string>>();
    try {
      int n = sqlite3_column_count(st);
      while (sqlite3_step(st) == 100) {
        var r = new Dictionary<string, string>();
        for (int i = 0; i < n; i++)
          r[Marshal.PtrToStringUni(sqlite3_column_name16(st, i))] = Marshal.PtrToStringUni(sqlite3_column_text16(st, i));
        rows.Add(r);
      }
    } finally { sqlite3_finalize(st); }
    return rows;
  }
  public static void Close(IntPtr db) { sqlite3_close(db); }
}
"@
Add-Type -TypeDefinition $src.Replace('__LIB__', $SqliteLib)

$private = '(?i)(token|auth|secret|password|cookie|session|account|email|user|login|friend|handle|avatar|profile|credential|key$)'

W "TrailerSaver - Winhanced library check   $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
if (-not (Test-Path -LiteralPath $DbPath)) { W "Not found: $DbPath"; $out | Set-Content $report; return }
# file: URI with spaces etc. escaped, e.g. file:///C:/Users/Thing%201/...
$segments = ((Resolve-Path -LiteralPath $DbPath).Path -replace '\\', '/').Split('/') |
  ForEach-Object { [System.Uri]::EscapeDataString($_) -replace '%3A', ':' }
$joined = $segments -join '/'
if (-not $joined.StartsWith('/')) { $joined = '/' + $joined }
$uri = 'file://' + $joined + '?mode=ro&immutable=1'
$db = [WhSqlite]::Open($uri)
try {
  W ''
  W '== Tables =='
  foreach ($t in [WhSqlite]::Query($db, "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name")) { W "  $($t.name)" }

  W ''
  W '== games table columns =='
  $cols = [WhSqlite]::Query($db, 'PRAGMA table_info(games)')
  foreach ($c in $cols) { W ("  {0,-34} {1}" -f $c.name, $c.type) }
  $names = $cols | ForEach-Object { $_.name }
  function Col([string]$pattern) { $names | Where-Object { $_ -match $pattern -and $_ -notmatch $private } | Select-Object -First 1 }

  $source    = Col '^source$'
  $installed = Col '(?i)^is_installed$|installed'
  $owned     = Col '(?i)^is_owned$'
  $catalog   = Col '(?i)catalog_only'
  $hidden    = Col '(?i)^is_hidden$'
  $gameTile  = Col '(?i)non_game|is_game_tile|kind|tile_type'
  $launch    = Col '(?i)^launch_command$|launch_command|launch_uri|launch_url'
  $media     = Col '(?i)media|trailer|video'

  W ''
  W '== Games per store =='
  $sel = "$source AS src, COUNT(*) AS total"
  if ($installed) { $sel += ", SUM(CASE WHEN $installed THEN 1 ELSE 0 END) AS installed" }
  if ($owned)     { $sel += ", SUM(CASE WHEN $owned THEN 1 ELSE 0 END) AS owned" }
  if ($catalog)   { $sel += ", SUM(CASE WHEN $catalog THEN 1 ELSE 0 END) AS catalog_only" }
  if ($hidden)    { $sel += ", SUM(CASE WHEN $hidden THEN 1 ELSE 0 END) AS hidden" }
  foreach ($r in [WhSqlite]::Query($db, "SELECT $sel FROM games GROUP BY $source ORDER BY total DESC")) {
    W ('  ' + (($r.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '  '))
  }
  if ($gameTile) {
    W ''
    W "== Values of $gameTile =="
    foreach ($r in [WhSqlite]::Query($db, "SELECT $gameTile AS v, COUNT(*) AS n FROM games GROUP BY $gameTile ORDER BY n DESC LIMIT 15")) { W "  $($r.v): $($r.n)" }
  }

  if ($launch) {
    W ''
    W "== Launch command shapes ($launch), ids masked =="
    $rows = [WhSqlite]::Query($db, "SELECT $source AS src, $launch AS cmd FROM games WHERE $launch IS NOT NULL AND $launch <> ''")
    $shapes = @{}
    foreach ($r in $rows) {
      $c = $r.cmd
      $c = $c -replace '(?i)[A-Z]:\\[^"]*?\\([^\\"]+\.exe)', '<path>\$1'      # local paths -> <path>\game.exe
      $c = $c -replace '[0-9a-fA-F]{8,}', '#'                                   # hex ids
      $c = $c -replace '\d+', '#'                                               # numeric ids
      $c = $c -replace '(?<=[/:=])[A-Za-z][A-Za-z0-9_\-\.]{12,}', '<id>'        # long word ids
      if ($c.Length -gt 140) { $c = $c.Substring(0, 140) + '...' }
      $k = "$($r.src) | $c"
      if ($shapes.ContainsKey($k)) { $shapes[$k]++ } else { $shapes[$k] = 1 }
    }
    $shapes.GetEnumerator() | Sort-Object { $_.Key } | Group-Object { $_.Key.Split('|')[0].Trim() } | ForEach-Object {
      $_.Group | Sort-Object Value -Descending | Select-Object -First 4 | ForEach-Object { W ("  {0}   (x{1})" -f $_.Key, $_.Value) }
    }
  }

  if ($media) {
    W ''
    W "== Media column ($media): what kind of links it holds =="
    $rows = [WhSqlite]::Query($db, "SELECT $media AS m FROM games WHERE $media IS NOT NULL AND length($media) > 4 LIMIT 3000")
    $exts = @{}; $hosts = @{}; $withVideo = 0
    foreach ($r in $rows) {
      $urls = [regex]::Matches($r.m, 'https?://[^"\s,\]]+')
      $hasVideo = $false
      foreach ($u in $urls) {
        $h = ([System.Uri]$u.Value).Host
        $e = [System.IO.Path]::GetExtension(([System.Uri]$u.Value).AbsolutePath).ToLower()
        if ($e -in '.mp4', '.webm', '.m3u8', '.mpd', '.mov') { $hasVideo = $true; $exts[$e] = 1 + [int]$exts[$e]; $hosts[$h] = 1 + [int]$hosts[$h] }
      }
      if ($hasVideo) { $withVideo++ }
    }
    W "  rows with media: $($rows.Count); rows with a video link: $withVideo"
    W ('  video types: ' + (($exts.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ', '))
    W ('  video hosts: ' + (($hosts.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 8 | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ', '))
    if ($rows.Count -gt 0) {
      $sample = $rows[0].m -replace '(https?://[^/"]+)/[^"\s]*', '$1/...'
      if ($sample.Length -gt 400) { $sample = $sample.Substring(0, 400) + '...' }
      W "  shape of one entry (paths trimmed): $sample"
    }
  }
} finally { [WhSqlite]::Close($db) }

$out | Set-Content -LiteralPath $report -Encoding UTF8
Write-Host ''
Write-Host "Done. Saved to: $report  (nothing was changed)" -ForegroundColor Green
Read-Host 'Press Enter to close'
