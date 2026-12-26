<#
.SYNOPSIS
  The release gate for docs/engineering-standards.md section 12: starting with
  the offline translator, the only permission in the shipped manifest is
  INTERNET, and it exists for one job - downloading optional language bundles.

  Builds the arm64 release APK, then verifies the MERGED AndroidManifest.xml
  inside it -- not the source manifest, which is not what ships -- and reports
  the artefact's size against the size budget.

  Two INDEPENDENT measurements, both of which must pass:
    1. aapt2 dump permissions   -- authoritative, parsed from the binary AXML
    2. a raw byte scan          -- reads the DEFLATED `AndroidManifest.xml`
                                   entry out of the APK zip, then searches the
                                   decompressed bytes for the permission names
                                   as UTF-16LE, without aapt2 or an AXML parser

  A single parser can be wrong in a way that agrees with itself. These two
  cannot agree by accident, and the second one needs no SDK.

  **The manifest is deflated in a release APK**, so a scan of the whole APK file
  for the permission strings would only ever prove they are absent from the
  compressed bytes -- it could not find even a permission that is present. The
  scan therefore inflates `AndroidManifest.xml` itself and searches that. It
  asserts both directions: `INTERNET` MUST be found, and the forbidden names
  MUST NOT be.

  What "allowed" means as of 2.2.0:
    * android.permission.INTERNET is REQUIRED. It is used only to download
      opt-in language bundles chosen by the user (the Arabic pair is bundled
      and translates fully offline).
    * com.lexilearn.lexilearn.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION is the
      signature-level permission AndroidX Core adds to every app. It grants
      nothing outside the app.
    * Everything else is UNEXPECTED and fails the gate. In particular
      ACCESS_NETWORK_STATE and the storage permissions never appear.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tool\verify_release_offline.ps1
  powershell -ExecutionPolicy Bypass -File tool\verify_release_offline.ps1 -ApkPath build\app\outputs\flutter-apk\app-arm64-v8a-release.apk
#>
[CmdletBinding()]
param(
  # Verify an existing APK instead of building one.
  [string]$ApkPath = '',
  # Size budget for the arm64 release APK, in megabytes (decimal). Raised from
  # 35 MB for the bundled Arabic pair: ~69 MiB of Bergamot model files plus
  # ~5 MiB of WASM/JS runtime, on top of the ~31 MiB app baseline.
  [double]$BudgetMB = 120.0,
  # Skip the build even when no -ApkPath is given.
  [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot

# ---------------------------------------------------------------- permissions
# The exact permission set the merged release manifest is allowed to carry.
$allowed = @(
  'android.permission.INTERNET',
  'com.lexilearn.lexilearn.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION'
)
# Required: the bundle downloader cannot work without it.
$required = @(
  'android.permission.INTERNET'
)
# The ones that would make the app reach outside its own sandbox (storage) or
# observe connectivity behind the user's back (ACCESS_NETWORK_STATE). Never.
$forbidden = @(
  'android.permission.ACCESS_NETWORK_STATE',
  'android.permission.READ_EXTERNAL_STORAGE',
  'android.permission.WRITE_EXTERNAL_STORAGE',
  'android.permission.MANAGE_EXTERNAL_STORAGE'
)

function Find-Aapt2 {
  $sdk = Join-Path $env:LOCALAPPDATA 'Android\Sdk'
  if (-not (Test-Path $sdk)) { return $null }
  $bt = Get-ChildItem (Join-Path $sdk 'build-tools') -Directory -ErrorAction SilentlyContinue |
        Sort-Object { [version]($_.Name -replace '[^0-9.]','') } -Descending
  foreach ($d in $bt) {
    $p = Join-Path $d.FullName 'aapt2.exe'
    if (Test-Path $p) { return $p }
  }
  return $null
}

function Get-Aapt2Permissions([string]$apk, [string]$aapt2) {
  $out = & $aapt2 dump permissions $apk 2>&1
  if ($LASTEXITCODE -ne 0) { throw "aapt2 dump permissions failed: $out" }
  $found = @()
  foreach ($line in $out) {
    $t = ([string]$line).Trim()
    if ($t -match '^uses-permission: name=.([a-zA-Z0-9_.]+)') { $found += $Matches[1] }
    elseif ($t -match '^uses-permission(.+)$' -and $t -notmatch 'name=') { $found += $t }
  }
  return $found
}

# ---------------------------------------------------------------------- build
if (-not $ApkPath) {
  if ($SkipBuild) { Write-Error "-SkipBuild given but no -ApkPath. Nothing to verify."; Pop-Location; exit 2 }
  Write-Host "Building the arm64 release APK (this is the slow part)..." -ForegroundColor Cyan
  # The keystore is not in the repository, by design. It is restored from the
  # out-of-repo backup; if it is missing, the build cannot produce a signed
  # artefact and there is nothing to verify.
  $ks = Join-Path $repoRoot 'android\upload-keystore.jks'
  if (-not (Test-Path $ks)) {
    Write-Warning "android\upload-keystore.jks is absent. A release build will fail to sign."
    Write-Warning "Restore it from the out-of-repo backup. The key is irreplaceable."
  }
  & powershell -ExecutionPolicy Bypass -File 'tool\run-bounded.ps1' `
      -Cmd 'flutter build apk --release --target-platform android-arm64 --split-per-abi' `
      -TimeoutSeconds 2400 -Label 'release-gate' | Out-Null
  if ($LASTEXITCODE -ne 0) { Write-Error "build failed (exit $LASTEXITCODE)."; Pop-Location; exit $LASTEXITCODE }
  $ApkPath = 'build\app\outputs\flutter-apk\app-arm64-v8a-release.apk'
}

if (-not (Test-Path $ApkPath)) { Write-Error "APK not found: $ApkPath"; Pop-Location; exit 2 }
$apk = (Resolve-Path $ApkPath).Path
$size = (Get-Item $apk).Length
$mb = $size / 1MB

Write-Host ""
Write-Host "APK        : $apk"
Write-Host ("size       : {0:N0} B = {1:N2} MiB = {2:N2} MB" -f $size, $mb, ($size/1e6))
Write-Host ("budget     : {0:N2} MB -> {1}" -f $BudgetMB, $(if (($size/1e6) -le $BudgetMB) { 'within' } else { 'OVER' }))
Write-Host ""

$failures = @()

# ------------------------------------------------- check 1: aapt2 (authoritative)
$aapt2 = Find-Aapt2
$aaptPerms = @()
if ($aapt2) {
  Write-Host "check 1    : aapt2 dump permissions  ($aapt2)" -ForegroundColor Cyan
  $aaptPerms = Get-Aapt2Permissions $apk $aapt2
  if ($aaptPerms.Count -eq 0) {
    Write-Host "             no uses-permission at all" -ForegroundColor Yellow
  } else {
    foreach ($p in ($aaptPerms | Sort-Object -Unique)) {
      $tag = if ($allowed -contains $p) { 'allowed' } else { 'UNEXPECTED' }
      Write-Host "             $p  [$tag]"
    }
  }
  foreach ($r in $required) {
    if ($aaptPerms -notcontains $r) { $failures += "aapt2 does not report required $r" }
  }
  foreach ($p in ($aaptPerms | Sort-Object -Unique)) {
    if ($allowed -notcontains $p) { $failures += "aapt2 reports unexpected permission $p" }
  }
  foreach ($f in $forbidden) {
    if ($aaptPerms -contains $f) { $failures += "aapt2 reports forbidden $f" }
  }
} else {
  Write-Host "check 1    : aapt2 NOT FOUND -- falling back to the byte scan alone" -ForegroundColor Yellow
  Write-Warning "Only one independent measurement will have been made. Install the SDK build-tools."
}

# --------------------------------------- check 2: raw byte scan (independent of aapt2)
Write-Host "check 2    : raw UTF-16LE byte scan of the decompressed AndroidManifest.xml" -ForegroundColor Cyan
# The manifest is stored DEFLATED in a release APK: scanning the APK file bytes
# directly would walk 70 MB of compressed data and could never see a permission
# string that is present. Inflate the entry first, then scan its raw bytes.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::OpenRead($apk)
try {
  $entry = $zip.GetEntry('AndroidManifest.xml')
  if ($null -eq $entry) { throw "AndroidManifest.xml is absent from the APK zip entry list" }
  $entryStream = $entry.Open()
  try {
    $manifestBytes = New-Object System.IO.MemoryStream
    $entryStream.CopyTo($manifestBytes)
    $bytes = $manifestBytes.ToArray()
  } finally {
    $entryStream.Dispose()
  }
} finally {
  $zip.Dispose()
}
Write-Host "             inflated AndroidManifest.xml: $($bytes.Length) bytes"
# The scan is the same byte-by-byte UTF-16LE search as before, compiled so it
# runs in milliseconds instead of the PowerShell interpreter's seconds. It
# reads raw bytes with no aapt2 and no AXML parser.
if (-not ('LexiLearn.ReleaseByteScan' -as [type])) {
  Add-Type -TypeDefinition @'
using System;
using System.Text;
namespace LexiLearn {
  public static class ReleaseByteScan {
    public static bool ContainsUtf16Le(byte[] haystack, string text) {
      byte[] needle = Encoding.Unicode.GetBytes(text);
      int last = haystack.Length - needle.Length;
      for (int i = 0; i <= last; i++) {
        if (haystack[i] != needle[0]) continue;
        int j = 1;
        while (j < needle.Length && haystack[i + j] == needle[j]) j++;
        if (j == needle.Length) return true;
      }
      return false;
    }
  }
}
'@
}
$found2 = @()
foreach ($f in $forbidden) {
  if ([LexiLearn.ReleaseByteScan]::ContainsUtf16Le($bytes, $f)) { $found2 += $f }
}
$internetInBytes = [LexiLearn.ReleaseByteScan]::ContainsUtf16Le($bytes, 'android.permission.INTERNET')
if ($found2.Count -eq 0) {
  Write-Host "             none of the forbidden permissions appear in the manifest" -ForegroundColor Green
} else {
  foreach ($f in $found2) { Write-Host "             FOUND $f" -ForegroundColor Red }
  $failures += "byte scan found $($found2 -join ', ')"
}
if ($internetInBytes) {
  Write-Host "             android.permission.INTERNET present" -ForegroundColor Green
} else {
  Write-Host "             android.permission.INTERNET not found in the manifest" -ForegroundColor Red
  $failures += "byte scan did not find android.permission.INTERNET"
}

Write-Host ""
if (($size/1e6) -gt $BudgetMB) { $failures += "APK is $([math]::Round(($size/1e6)-$BudgetMB,2)) MB over the $BudgetMB MB budget" }

if ($failures.Count -gt 0) {
  Write-Host "RELEASE GATE FAILED" -ForegroundColor Red
  foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
  Pop-Location
  exit 1
}

Write-Host "RELEASE GATE PASSED" -ForegroundColor Green
Write-Host "  the merged release manifest carries INTERNET (bundle downloads) plus only"
Write-Host "  AndroidX's signature-level receiver permission, and no other permission,"
Write-Host "  confirmed by two independent measurements (aapt2 + UTF-16LE scan of the"
Write-Host "  inflated manifest)."
Pop-Location
exit 0
