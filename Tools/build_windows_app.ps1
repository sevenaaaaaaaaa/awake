<#
.SYNOPSIS
  Build Awake for Windows (portable zip + optional NSIS installer).

.EXAMPLE
  pwsh -File Tools/build_windows_app.ps1
  pwsh -File Tools/build_windows_app.ps1 -WithInstaller
#>
[CmdletBinding()]
param(
  [string]$Target = "x86_64-pc-windows-msvc",
  [string]$Version = "",
  [switch]$WithInstaller,
  [switch]$SkipUi
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $ProjectRoot

if (-not $Version) {
  $Pkg = Get-Content (Join-Path $ProjectRoot "ui\package.json") -Raw | ConvertFrom-Json
  $Version = $Pkg.version
}

$Arch = switch ($Target) {
  "x86_64-pc-windows-msvc"  { "x64" }
  "aarch64-pc-windows-msvc" { "arm64" }
  default { throw "Unsupported Windows target: $Target" }
}

function Write-Sha256File([string]$FilePath) {
  $Hash = (Get-FileHash -Path $FilePath -Algorithm SHA256).Hash.ToLowerInvariant()
  $FileName = Split-Path -Leaf $FilePath
  Set-Content -Path "$FilePath.sha256" -Value "$Hash  $FileName" -NoNewline -Encoding ascii
  Add-Content -Path "$FilePath.sha256" -Value "" -Encoding ascii
}

if (-not $SkipUi) {
  Write-Host "Building UI..."
  npm run build --prefix ui
  if ($LASTEXITCODE -ne 0) { throw "UI build failed" }
}

$DistDir = Join-Path $ProjectRoot "dist-windows"
New-Item -ItemType Directory -Force -Path $DistDir | Out-Null

$TauriDir = Join-Path $ProjectRoot "rust\crates\awake-app"
$ReleaseDir = Join-Path $ProjectRoot "rust\target\$Target\release"

if ($WithInstaller) {
  $TauriBin = Join-Path $ProjectRoot "ui\node_modules\.bin\tauri.cmd"
  if (-not (Test-Path $TauriBin)) {
    throw "Tauri CLI not found at $TauriBin. Run 'npm ci --prefix ui' first."
  }
  Write-Host "Building Windows binary + NSIS installer ($Target)..."
  Push-Location $TauriDir
  try {
    & $TauriBin build --bundles nsis --target $Target
    if ($LASTEXITCODE -ne 0) { throw "tauri build failed" }
  } finally {
    Pop-Location
  }

  $NsisDir = Join-Path $ReleaseDir "bundle\nsis"
  $Installer = Get-ChildItem -Path $NsisDir -Filter "*-setup.exe" | Select-Object -First 1
  if (-not $Installer) {
    throw "NSIS installer not found in $NsisDir"
  }
  $OutInstaller = Join-Path $DistDir "Awake-$Version-windows-$Arch-setup.exe"
  Copy-Item -Force $Installer.FullName $OutInstaller
  Write-Sha256File $OutInstaller
  Write-Host "Built installer: $OutInstaller"
} else {
  Write-Host "Building awake-app release binary ($Target)..."
  cargo build --manifest-path rust/Cargo.toml -p awake-app --release --target $Target
  if ($LASTEXITCODE -ne 0) { throw "cargo build failed" }
}

$ExePath = Join-Path $ReleaseDir "awake-app.exe"
if (-not (Test-Path $ExePath)) {
  throw "Built executable not found at $ExePath"
}

$StageDir = Join-Path $DistDir "Awake"
if (Test-Path $StageDir) {
  Remove-Item -Recurse -Force $StageDir
}
New-Item -ItemType Directory -Force -Path $StageDir | Out-Null
Copy-Item -Force $ExePath (Join-Path $StageDir "Awake.exe")

$DemoDir = Join-Path $ProjectRoot "DemoMusic"
if (Test-Path $DemoDir) {
  Copy-Item -Recurse -Force $DemoDir (Join-Path $StageDir "DemoMusic")
}

$PortableZip = Join-Path $DistDir "Awake-$Version-windows-$Arch-portable.zip"
if (Test-Path $PortableZip) {
  Remove-Item -Force $PortableZip
}
Compress-Archive -Path $StageDir -DestinationPath $PortableZip -CompressionLevel Optimal
Write-Sha256File $PortableZip
Write-Host "Built portable zip: $PortableZip"
