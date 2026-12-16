# DartNative Go — CLI (`dngo`) installer for Windows (PowerShell).
#
#   irm https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.ps1 | iex
#
# Detects your CPU architecture (x64 or arm64), downloads the matching `dngo`
# zip archive from the unified DartNative Go GitHub Release (`v*`), caches it
# under %USERPROFILE%\.dngo\versions\<tag>\dngo.exe (so `dngo use <version>`
# can switch back without re-downloading), activates it at
# %USERPROFILE%\.dngo\bin\dngo.exe, and adds %USERPROFILE%\.dngo\bin to your
# User PATH. Re-run any time to update.
#
# Env overrides:
#   $env:DNGO_INSTALL_DIR  Install root (default: $HOME\.dngo)
#   $env:DNGO_VERSION      Release version/tag to install (default: latest, e.g. 1.0 or v1.0)
#   $env:DNGO_REPO         GitHub owner/repo (default: crazidev/dartnative_go)
#   $env:DNGO_FORCE        Set to "1" or "true" to re-download even when cached

$ErrorActionPreference = 'Stop'

$Repo = if ($env:DNGO_REPO) { $env:DNGO_REPO } else { 'crazidev/dartnative_go' }
$Version = if ($env:DNGO_VERSION) { $env:DNGO_VERSION } else { 'latest' }
$Dest = if ($env:DNGO_INSTALL_DIR) { $env:DNGO_INSTALL_DIR } else { Join-Path $HOME '.dngo' }
$Force = ($env:DNGO_FORCE -eq '1') -or ($env:DNGO_FORCE -eq 'true')

function Resolve-LatestTag {
  $apiUrl = "https://api.github.com/repos/$Repo/releases/latest"
  $headers = @{
    'Accept'     = 'application/vnd.github+json'
    'User-Agent' = 'dngo-install'
  }
  $release = Invoke-RestMethod -Uri $apiUrl -Headers $headers -UseBasicParsing
  if (-not $release.tag_name) {
    throw "No published release found on $Repo yet. Set `$env:DNGO_VERSION='vX.Y' once one exists."
  }
  return [string]$release.tag_name
}

function Normalize-Tag([string]$Raw) {
  $trimmed = $Raw.Trim()
  if ($trimmed -match '^v\d+(\.\d+){0,2}(-[0-9A-Za-z.-]+)?$') { return $trimmed }
  if ($trimmed -match '^\d+(\.\d+){0,2}(-[0-9A-Za-z.-]+)?$') { return "v$trimmed" }
  throw "DNGO_VERSION must be a version like 1.0, v1.0, or v1.0-beta (got '$Raw')"
}

function Detect-Arch {
  $arch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
  switch ($arch) {
    'x64'   { return 'x64' }
    'arm64' { return 'arm64' }
    default {
      $envArch = "$($env:PROCESSOR_ARCHITECTURE)".ToLowerInvariant()
      if ($envArch -eq 'arm64') { return 'arm64' }
      if ($envArch -eq 'amd64' -or $envArch -eq 'x86_64') { return 'x64' }
      throw "Unsupported CPU architecture: $arch ($envArch)"
    }
  }
}

$Arch = Detect-Arch
$Target = "windows-$Arch"

if ($Version -eq 'latest') {
  $Version = Resolve-LatestTag
} else {
  $Version = Normalize-Tag $Version
}

$VersionDir = Join-Path (Join-Path $Dest 'versions') $Version
$CachedBin = Join-Path $VersionDir 'dngo.exe'
$BinDir = Join-Path $Dest 'bin'
$ActiveBin = Join-Path $BinDir 'dngo.exe'
$CurrentFile = Join-Path $Dest 'current'

New-Item -ItemType Directory -Force -Path $VersionDir | Out-Null
New-Item -ItemType Directory -Force -Path $BinDir | Out-Null

if ((-not $Force) -and (Test-Path $CachedBin) -and ((Get-Item $CachedBin).Length -gt 0)) {
  Write-Host "▸ reusing cached dngo ($Target, $Version)"
} else {
  $Archive = "dngo-$Target.zip"
  $BaseUrl = "https://github.com/$Repo/releases/download/$Version"
  $Url = "$BaseUrl/$Archive"

  $TmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("dngo-install-" + [System.Guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force -Path $TmpDir | Out-Null
  try {
    $ZipPath = Join-Path $TmpDir $Archive
    Write-Host "▸ downloading dngo ($Target, $Version)"
    Invoke-WebRequest -Uri $Url -OutFile $ZipPath -UseBasicParsing

    # Verify SHA-256 checksum when published next to the archive.
    $SumPath = Join-Path $TmpDir "$Archive.sha256"
    try {
      Invoke-WebRequest -Uri "$Url.sha256" -OutFile $SumPath -UseBasicParsing
      $expected = ((Get-Content -Path $SumPath -Raw).Trim() -split '\s+')[0].ToLowerInvariant()
      $actual = (Get-FileHash -Path $ZipPath -Algorithm SHA256).Hash.ToLowerInvariant()
      if ($expected -and ($expected -ne $actual)) {
        throw "Checksum mismatch — expected $expected, got $actual"
      }
      Write-Host "  checksum verified"
    } catch {
      if ($_.Exception.Message -like 'Checksum mismatch*') {
        throw
      }
    }

    Write-Host "▸ caching in $VersionDir"
    $ExtractDir = Join-Path $TmpDir 'x'
    Expand-Archive -Path $ZipPath -DestinationPath $ExtractDir -Force

    $ExtractedBin = Get-ChildItem -Path $ExtractDir -Recurse -Filter 'dngo.exe' | Select-Object -First 1
    if (-not $ExtractedBin) {
      throw "Unexpected archive layout: dngo.exe not found in $Archive"
    }
    Copy-Item -Path $ExtractedBin.FullName -Destination $CachedBin -Force
  } finally {
    if (Test-Path $TmpDir) {
      Remove-Item -Path $TmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}

# Windows cannot overwrite a running executable directly; move it aside first.
$BackupBin = "$ActiveBin.old"
if (Test-Path $BackupBin) {
  Remove-Item -Path $BackupBin -Force -ErrorAction SilentlyContinue
}
$StagedBin = "$ActiveBin.tmp.$PID"
Copy-Item -Path $CachedBin -Destination $StagedBin -Force
if (Test-Path $ActiveBin) {
  Move-Item -Path $ActiveBin -Destination $BackupBin -Force
}
Move-Item -Path $StagedBin -Destination $ActiveBin -Force
Set-Content -Path $CurrentFile -Value $Version -Encoding ascii

# Add $BinDir to the user's persistent PATH if not already present.
$UserPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$PathEntries = if ($UserPath) { $UserPath -split ';' | Where-Object { $_ -ne '' } } else { @() }
$AlreadyOnUserPath = $PathEntries | Where-Object { $_.TrimEnd('\') -ieq $BinDir.TrimEnd('\') }
if (-not $AlreadyOnUserPath) {
  $NewUserPath = if ($UserPath) { "$BinDir;$UserPath" } else { $BinDir }
  [Environment]::SetEnvironmentVariable('Path', $NewUserPath, 'User')
  Write-Host "▸ added $BinDir to your User PATH"
} else {
  Write-Host "▸ PATH already configured"
}

if (-not (($env:Path -split ';') | Where-Object { $_.TrimEnd('\') -ieq $BinDir.TrimEnd('\') })) {
  $env:Path = "$BinDir;$env:Path"
}

Write-Host ""
Write-Host "✓ dngo $Version ($Target) installed to $ActiveBin"
Write-Host ""
Write-Host "  Next:"
Write-Host "    dngo version"
Write-Host "    dngo use --list"
Write-Host "    dngo start"
