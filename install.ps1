# DartNative Go — CLI (`dngo`) installer for Windows (PowerShell).
#
#   irm https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.ps1 | iex
#
# Resolves the target `dngo` release and its required DartNative SDK version:
# - If the DartNative SDK (`dn`) is not installed, automatically installs it
#   and switches to the required version without prompting (unless $env:DNGO_SKIP_DN='1').
# - If another version of `dn` is already installed, prompts interactively
#   whether to switch to the required version or keep the current one (or
#   switches automatically in non-interactive shells unless $env:DNGO_KEEP_DN_VERSION='1').
# Ensures `%USERPROFILE%\zero\bin` and Dart's global executable directories
# (`%LOCALAPPDATA%\Dart\install\bin` for `dart install` and
# `%LOCALAPPDATA%\Pub\Cache\bin` for `pub global`) are on your User PATH,
# downloads and verifies the matching `dngo` zip archive from GitHub Releases,
# caches it under %USERPROFILE%\.dngo\versions\<tag>\dngo.exe (so `dngo use`
# can switch back without re-downloading), activates it at
# %USERPROFILE%\.dngo\bin\dngo.exe, and adds %USERPROFILE%\.dngo\bin to your
# User PATH. Re-run any time to update.
#
# Env overrides:
#   $env:DNGO_INSTALL_DIR      Install root (default: $HOME\.dngo)
#   $env:DNGO_VERSION          Release version/tag to install (default: latest, e.g. 1.0 or v1.0)
#   $env:DNGO_REPO             GitHub owner/repo (default: crazidev/dartnative_go)
#   $env:DNGO_FORCE            Set to "1" or "true" to re-download even when cached
#   $env:DNGO_SKIP_DN          Set to "1" or "true" to skip the DartNative SDK check/install/switch
#   $env:DNGO_KEEP_DN_VERSION  Set to "1" or "true" to keep an already-installed different `dn` version
#   $env:DN_VERSION            Override the target DartNative SDK version (default: release's required version)
#   $env:DN_INSTALL_DIR        DartNative SDK root (default: $HOME\zero)
#   $env:DN_SDK_URL            DartNative SDK archive URL (default: https://cdn.dartnative.com/dn_infra/sdk/latest/dn-sdk.tar.gz)

$ErrorActionPreference = 'Stop'

$Repo = if ($env:DNGO_REPO) { $env:DNGO_REPO } else { 'crazidev/dartnative_go' }
$Version = if ($env:DNGO_VERSION) { $env:DNGO_VERSION } else { 'latest' }
$Dest = if ($env:DNGO_INSTALL_DIR) { $env:DNGO_INSTALL_DIR } else { Join-Path $HOME '.dngo' }
$Force = ($env:DNGO_FORCE -eq '1') -or ($env:DNGO_FORCE -eq 'true')
$SkipDn = ($env:DNGO_SKIP_DN -eq '1') -or ($env:DNGO_SKIP_DN -eq 'true') -or ($env:DNGO_SKIP_DN -eq 'yes')
$KeepDnVersion = ($env:DNGO_KEEP_DN_VERSION -eq '1') -or ($env:DNGO_KEEP_DN_VERSION -eq 'true') -or ($env:DNGO_KEEP_DN_VERSION -eq 'yes')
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

function Resolve-DnExe {
  $dnBin = Resolve-DnBinDir
  if (-not $dnBin) { return $null }
  foreach ($name in @('dn.bat', 'dn.exe', 'dn')) {
    $candidate = Join-Path $dnBin $name
    if (Test-Path $candidate) { return $candidate }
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

function Get-CurrentDnVersion([string]$DnExe) {
  if (-not $DnExe) { return $null }
  try {
    $lines = & $DnExe releases 2>$null
    foreach ($line in $lines) {
      if ($line -match 'in use' -and $line -match '^\s*([0-9][0-9A-Za-z._-]*)') {
        return $Matches[1]
      }
    }
  } catch {}
  try {
    $verOut = (& $DnExe --version 2>$null) -join "`n"
    if ($verOut -match 'DartNative\s+([0-9][0-9A-Za-z._-]*)') {
      return $Matches[1]
    }
  } catch {}
  return $null
}

function Resolve-SupportedDnVersion {
  if ($env:DN_VERSION) { return $env:DN_VERSION.Trim() }
  try {
    $lockText = (Invoke-WebRequest -Uri "https://raw.githubusercontent.com/$Repo/$Version/dn_plugins.lock" -UseBasicParsing).Content
    if ($lockText -match '(?m)^#\s*Built with DartNative\s+([0-9][0-9A-Za-z._-]*)\.') {
      return $Matches[1]
    }
  } catch {}
  if ($script:MainVersionMeta -and ($script:MainVersionMeta.tag -eq $Version) -and $script:MainVersionMeta.dartnative_version -and ($script:MainVersionMeta.dartnative_version -ne 'unknown')) {
    return [string]$script:MainVersionMeta.dartnative_version
  }
  return $null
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

function Switch-DnVersion {
  param(
    [Parameter(Mandatory = $true)][string]$DnExe,
    [string]$Target,
    [bool]$ForceSwitch = $false
  )
  if (-not $Target) { return }
  $current = Get-CurrentDnVersion $DnExe
  if ($current -eq $Target) {
    Write-Host "▸ DartNative SDK (dn) already on required version $Target"
    return
  }

  $shouldSwitch = $true
  if ((-not $ForceSwitch) -and $current) {
    if ($KeepDnVersion) {
      Write-Host "▸ keeping DartNative SDK $current (DNGO_KEEP_DN_VERSION set)"
      return
    }
    if (Test-IsInteractive) {
      Write-Host ""
      Write-Host "DartNative SDK $current is already installed, but dngo $Version requires DartNative $Target."
      Write-Host "  1) Switch DartNative SDK to $Target (recommended)"
      Write-Host "  2) Keep $current"
      while ($true) {
        $choice = Read-Host "Select an option [1/2] (default: 1)"
        if ([string]::IsNullOrWhiteSpace($choice) -or $choice.Trim() -eq '1') {
          $shouldSwitch = $true
          break
        }
        if ($choice.Trim() -eq '2') {
          $shouldSwitch = $false
          break
        }
        Write-Host "  Please enter 1 or 2."
      }
    } else {
      Write-Host "▸ DartNative SDK $current is installed, but dngo $Version requires DartNative $Target — switching automatically (set `$env:DNGO_KEEP_DN_VERSION='1' to keep $current)"
    }
  } elseif ($current) {
    Write-Host "▸ switching DartNative SDK from $current to required version $Target..."
  } else {
    Write-Host "▸ switching DartNative SDK to required version $Target..."
  }

  if ($shouldSwitch) {
    & $DnExe use $Target
    if ($LASTEXITCODE -eq 0) {
      Write-Host "▸ DartNative SDK switched to $Target"
    } else {
      Write-Warning "Could not switch DartNative SDK to $Target (run: dn use $Target)"
    }
  } else {
    Write-Host "▸ keeping DartNative SDK $current"
  }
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

  $existingExe = Resolve-DnExe
  if ($existingExe) {
    Write-Host "▸ DartNative SDK (dn) already installed at $existingExe"
    Switch-DnVersion -DnExe $existingExe -Target $script:DnTargetVersion -ForceSwitch:$false
    return
  }

  $dnLabel = if ($script:DnTargetVersion) { "DartNative SDK $($script:DnTargetVersion)" } else { "DartNative SDK" }
  Write-Host "▸ DartNative SDK (dn) not found — installing $dnLabel (set `$env:DNGO_SKIP_DN='1' to skip)..."
  Install-DartNativeSdk
  $installedExe = Resolve-DnExe
  if ($installedExe) {
    Switch-DnVersion -DnExe $installedExe -Target $script:DnTargetVersion -ForceSwitch:$true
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

$Arch = Detect-Arch
$Target = "windows-$Arch"

if ($Version -eq 'latest') {
  $Version = Resolve-LatestTag
} else {
  $Version = Normalize-Tag $Version
}

$script:MainVersionMeta = $null
try {
  $script:MainVersionMeta = Invoke-RestMethod -Uri "https://raw.githubusercontent.com/$Repo/main/version.json" -UseBasicParsing
} catch {}

$script:DnTargetVersion = Resolve-SupportedDnVersion

Invoke-MaybeInstallDartNative

# Resolve DartNative's own `dart` binary explicitly so stock Flutter or system
# `dart` earlier on PATH is never picked by mistake.
$DnBinDir = Resolve-DnBinDir
$DnDart = Resolve-DnDart
if ($DnDart) {
  Write-Host "▸ detected DartNative Dart SDK at $DnDart"
  $pathDart = Get-Command dart -ErrorAction SilentlyContinue
  if ($pathDart -and ($pathDart.Source -ine $DnDart)) {
    Write-Host "▸ another dart is earlier on PATH ($($pathDart.Source)); DartNative tools will use $DnDart"
  }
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

    # Verify SHA-256 checksum from per-asset sidecar or main's SHA256SUMS.txt
    # when installing the current release.
    $expected = $null
    $SumPath = Join-Path $TmpDir "$Archive.sha256"
    try {
      Invoke-WebRequest -Uri "$Url.sha256" -OutFile $SumPath -UseBasicParsing
      $expected = ((Get-Content -Path $SumPath -Raw).Trim() -split '\s+')[0].ToLowerInvariant()
    } catch {}
    if (-not $expected -and $script:MainVersionMeta -and ($script:MainVersionMeta.tag -eq $Version)) {
      try {
        $sumsText = (Invoke-WebRequest -Uri "https://raw.githubusercontent.com/$Repo/main/SHA256SUMS.txt" -UseBasicParsing).Content
        foreach ($line in ($sumsText -split "`r?`n")) {
          $parts = $line.Trim() -split '\s+', 2
          if ($parts.Length -eq 2 -and $parts[1] -eq $Archive) {
            $expected = $parts[0].ToLowerInvariant()
            break
          }
        }
      } catch {}
    }
    if ($expected) {
      $actual = (Get-FileHash -Path $ZipPath -Algorithm SHA256).Hash.ToLowerInvariant()
      if ($expected -ne $actual) {
        throw "Checksum mismatch — expected $expected, got $actual"
      }
      Write-Host "  checksum verified"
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

# Add dngo bin, DartNative bin (self-healing if already unpacked), and Dart
# global executable directories (`dart install` ahead of legacy `pub global`)
# to persistent User PATH.
Add-UserPathEntry -Dir $BinDir -Position Prepend

if ($DnBinDir) {
  $otherFlutter = Get-Command flutter -ErrorAction SilentlyContinue
  $dnPathPos = if ($otherFlutter -and ($otherFlutter.Source -notlike "$DnBinDir*")) { 'Append' } else { 'Prepend' }
  Add-UserPathEntry -Dir $DnBinDir -Position $dnPathPos
}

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
