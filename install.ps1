# DartNative Go — CLI (`dngo`) installer for Windows (PowerShell).
#
#   irm https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.ps1 | iex
#
# Checks whether the DartNative SDK (`dn`) is installed (offering an interactive
# choice to install or skip it, and installing automatically in non-interactive
# shells unless $env:DNGO_SKIP_DN='1'), adds Dart's global executable directories
# (`%LOCALAPPDATA%\Dart\install\bin` for `dart install` and
# `%LOCALAPPDATA%\Pub\Cache\bin` for `pub global`) to your User PATH, detects
# your CPU architecture (x64 or arm64), downloads the matching `dngo` zip archive
# from the unified DartNative Go GitHub Release (`v*`), caches it under
# %USERPROFILE%\.dngo\versions\<tag>\dngo.exe (so `dngo use <version>` can switch
# back without re-downloading), activates it at %USERPROFILE%\.dngo\bin\dngo.exe,
# and adds %USERPROFILE%\.dngo\bin to your User PATH. Re-run any time to update.
#
# Env overrides:
#   $env:DNGO_INSTALL_DIR  Install root (default: $HOME\.dngo)
#   $env:DNGO_VERSION      Release version/tag to install (default: latest, e.g. 1.0 or v1.0)
#   $env:DNGO_REPO         GitHub owner/repo (default: crazidev/dartnative_go)
#   $env:DNGO_FORCE        Set to "1" or "true" to re-download even when cached
#   $env:DNGO_SKIP_DN      Set to "1" or "true" to skip the DartNative SDK check/install
#   $env:DN_INSTALL_DIR    DartNative SDK root (default: $HOME\zero)
#   $env:DN_SDK_URL        DartNative SDK archive URL (default: https://cdn.dartnative.com/dn_infra/sdk/latest/dn-sdk.tar.gz)

$ErrorActionPreference = 'Stop'

$Repo = if ($env:DNGO_REPO) { $env:DNGO_REPO } else { 'crazidev/dartnative_go' }
$Version = if ($env:DNGO_VERSION) { $env:DNGO_VERSION } else { 'latest' }
$Dest = if ($env:DNGO_INSTALL_DIR) { $env:DNGO_INSTALL_DIR } else { Join-Path $HOME '.dngo' }
$Force = ($env:DNGO_FORCE -eq '1') -or ($env:DNGO_FORCE -eq 'true')
$SkipDn = ($env:DNGO_SKIP_DN -eq '1') -or ($env:DNGO_SKIP_DN -eq 'true') -or ($env:DNGO_SKIP_DN -eq 'yes')
$DnDest = if ($env:DN_INSTALL_DIR) { $env:DN_INSTALL_DIR } else { Join-Path $HOME 'zero' }
$DnSdkUrl = if ($env:DN_SDK_URL) { $env:DN_SDK_URL } else { 'https://cdn.dartnative.com/dn_infra/sdk/latest/dn-sdk.tar.gz' }

function Add-UserPathEntry {
  param(
    [Parameter(Mandatory = $true)][string]$Dir,
    [ValidateSet('Prepend', 'Append')][string]$Position = 'Append'
  )
  if (-not $Dir) { return }
  $normalized = $Dir.TrimEnd('\')
  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  $entries = if ($userPath) { $userPath -split ';' | Where-Object { $_ -ne '' } } else { @() }
  $exists = $entries | Where-Object { $_.TrimEnd('\') -ieq $normalized }
  if (-not $exists) {
    $newUserPath = if (-not $userPath) {
      $Dir
    } elseif ($Position -eq 'Prepend') {
      "$Dir;$userPath"
    } else {
      "$userPath;$Dir"
    }
    [Environment]::SetEnvironmentVariable('Path', $newUserPath, 'User')
    Write-Host "▸ added $Dir to your User PATH"
  } else {
    Write-Host "▸ $Dir already configured in User PATH"
  }

  $sessionEntries = ($env:Path -split ';') | Where-Object { $_ -ne '' }
  if (-not ($sessionEntries | Where-Object { $_.TrimEnd('\') -ieq $normalized })) {
    $env:Path = if ($Position -eq 'Prepend') { "$Dir;$env:Path" } else { "$env:Path;$Dir" }
  }
}

function Resolve-DnBinDir {
  $configuredBin = Join-Path $DnDest 'bin'
  if ((Test-Path (Join-Path $configuredBin 'dn.bat')) -or (Test-Path (Join-Path $configuredBin 'dn'))) {
    return $configuredBin
  }
  $dnCmd = Get-Command dn -ErrorAction SilentlyContinue
  if ($dnCmd -and $dnCmd.Source) {
    $item = Get-Item -Path $dnCmd.Source -ErrorAction SilentlyContinue
    $resolvedPath = if ($item -and $item.Target) {
      if ($item.Target -is [Array]) { $item.Target[0] } else { [string]$item.Target }
    } else {
      $dnCmd.Source
    }
    $dir = Split-Path -Parent $resolvedPath
    if ($dir -and ((Test-Path (Join-Path $dir 'dn.bat')) -or (Test-Path (Join-Path $dir 'dn')))) {
      return $dir
    }
  }
  return $null
}

function Resolve-DnDart {
  $dnBin = Resolve-DnBinDir
  if (-not $dnBin) { return $null }
  foreach ($rel in @('dart.bat', 'cache\dart-sdk\bin\dart.exe', 'dart')) {
    $candidate = Join-Path $dnBin $rel
    if (Test-Path $candidate) { return $candidate }
  }
  return $null
}

function Test-DnInstalled {
  return [bool](Resolve-DnBinDir)
}

function Test-IsInteractive {
  if (-not [Environment]::UserInteractive) { return $false }
  try {
    if ([Console]::IsInputRedirected) { return $false }
  } catch {
    return $false
  }
  return $true
}

function Install-DartNativeSdk {
  $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("dn-sdk-install-" + [System.Guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
  try {
    $tarPath = Join-Path $tmpDir 'dn-sdk.tar.gz'
    Write-Host "▸ downloading the dn SDK"
    if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
      & curl.exe -fsSL $DnSdkUrl -o $tarPath
      if ($LASTEXITCODE -ne 0) { throw "Failed to download $DnSdkUrl" }
    } else {
      Invoke-WebRequest -Uri $DnSdkUrl -OutFile $tarPath -UseBasicParsing
    }

    # Verify checksum when published next to the tarball.
    $sumPath = Join-Path $tmpDir 'dn-sdk.tar.gz.sha256'
    try {
      Invoke-WebRequest -Uri "$DnSdkUrl.sha256" -OutFile $sumPath -UseBasicParsing
      $expected = ((Get-Content -Path $sumPath -Raw).Trim() -split '\s+')[0].ToLowerInvariant()
      $actual = (Get-FileHash -Path $tarPath -Algorithm SHA256).Hash.ToLowerInvariant()
      if ($expected -and ($expected -ne $actual)) {
        throw "Checksum mismatch — expected $expected, got $actual"
      }
      Write-Host "  checksum verified"
    } catch {
      if ($_.Exception.Message -like 'Checksum mismatch*') { throw }
    }

    Write-Host "▸ unpacking DartNative SDK to $DnDest"
    $extractDir = Join-Path $tmpDir 'x'
    New-Item -ItemType Directory -Force -Path $extractDir | Out-Null
    & tar -xzf $tarPath -C $extractDir
    if ($LASTEXITCODE -ne 0) { throw "tar failed to extract $tarPath" }

    $extractedZero = Join-Path $extractDir 'zero'
    if (-not (Test-Path $extractedZero)) {
      throw "Unexpected archive layout (no zero/ at the root)"
    }

    $cacheKeep = Join-Path $tmpDir 'cache-keep'
    if (Test-Path $DnDest) {
      $existingCache = Join-Path $DnDest 'bin\cache'
      if (Test-Path $existingCache) {
        Move-Item -Path $existingCache -Destination $cacheKeep -Force
      }
      Remove-Item -Path $DnDest -Recurse -Force
    }
    $parentDir = Split-Path -Parent $DnDest
    if ($parentDir -and -not (Test-Path $parentDir)) {
      New-Item -ItemType Directory -Force -Path $parentDir | Out-Null
    }
    Move-Item -Path $extractedZero -Destination $DnDest -Force
    if (Test-Path $cacheKeep) {
      Move-Item -Path $cacheKeep -Destination (Join-Path $DnDest 'bin\cache') -Force
      Write-Host "  kept the existing engine cache"
    }

    $dnBinDir = Join-Path $DnDest 'bin'
    $otherFlutter = Get-Command flutter -ErrorAction SilentlyContinue
    $dnPathPos = if ($otherFlutter -and ($otherFlutter.Source -notlike "$dnBinDir*")) { 'Append' } else { 'Prepend' }
    Add-UserPathEntry -Dir $dnBinDir -Position $dnPathPos
    Write-Host "✓ dn installed to $DnDest"
  } finally {
    if (Test-Path $tmpDir) {
      Remove-Item -Path $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}

function Invoke-MaybeInstallDartNative {
  if ($SkipDn) {
    Write-Host "▸ skipping DartNative SDK check (DNGO_SKIP_DN set)"
    return
  }

  $existingBin = Resolve-DnBinDir
  if ($existingBin) {
    $dnExe = if (Test-Path (Join-Path $existingBin 'dn.bat')) { Join-Path $existingBin 'dn.bat' } else { Join-Path $existingBin 'dn' }
    Write-Host "▸ DartNative SDK (dn) already installed at $dnExe"
    return
  }

  $shouldInstall = $true
  if (Test-IsInteractive) {
    Write-Host ""
    Write-Host "DartNative SDK (dn) is not installed."
    Write-Host "  1) Install DartNative SDK (recommended)"
    Write-Host "  2) Skip (install dngo CLI only)"
    while ($true) {
      $choice = Read-Host "Select an option [1/2] (default: 1)"
      if ([string]::IsNullOrWhiteSpace($choice) -or $choice.Trim() -eq '1') {
        $shouldInstall = $true
        break
      }
      if ($choice.Trim() -eq '2') {
        $shouldInstall = $false
        break
      }
      Write-Host "  Please enter 1 or 2."
    }
  } else {
    Write-Host "▸ DartNative SDK (dn) not found — installing automatically (set `$env:DNGO_SKIP_DN='1' to skip)"
  }

  if ($shouldInstall) {
    Install-DartNativeSdk
  } else {
    Write-Host "▸ skipping DartNative SDK installation"
  }
}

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

Invoke-MaybeInstallDartNative

# Resolve DartNative's own `dart` binary explicitly so stock Flutter or system
# `dart` earlier on PATH is never picked by mistake.
$DnDart = Resolve-DnDart
if ($DnDart) {
  Write-Host "▸ detected DartNative Dart SDK at $DnDart"
  $pathDart = Get-Command dart -ErrorAction SilentlyContinue
  if ($pathDart -and ($pathDart.Source -ine $DnDart)) {
    Write-Host "▸ another dart is earlier on PATH ($($pathDart.Source)); DartNative tools will use $DnDart"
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

# Add dngo bin + Dart global executable directories (`dart install` ahead of
# legacy `dart pub global activate`) to persistent User PATH.
Add-UserPathEntry -Dir $BinDir -Position Prepend

$DartInstallBin = if ($env:DART_DATA_HOME) {
  Join-Path $env:DART_DATA_HOME 'install\bin'
} else {
  Join-Path $env:LOCALAPPDATA 'Dart\install\bin'
}
$PubCacheBin = if ($env:PUB_CACHE) {
  Join-Path $env:PUB_CACHE 'bin'
} else {
  Join-Path $env:LOCALAPPDATA 'Pub\Cache\bin'
}
Add-UserPathEntry -Dir $DartInstallBin -Position Append
Add-UserPathEntry -Dir $PubCacheBin -Position Append

Write-Host ""
Write-Host "✓ dngo $Version ($Target) installed to $ActiveBin"
Write-Host ""
Write-Host "  Next:"
Write-Host "    dngo version"
Write-Host "    dngo use --list"
Write-Host "    dngo start"
