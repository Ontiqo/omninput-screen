# Builds Omninput Screen for Xbox as an MSIX package (x64; Xbox and any Windows 10/11 device), on Windows:
#   ./build.ps1 [-Version 1.0.0.0]
# Needs Rust, the Windows SDK (makeappx) and the odp repository beside this one. Sign the package afterwards with
# the Ontiqo certificate (remote-compute skill: scripts/sign_windows.py), whose subject is the manifest's Publisher.
param([string]$Version = "1.0.0.0")
# Exit codes are checked (cargo's progress goes to stderr, which "Stop" would take for a failure).
$ErrorActionPreference = "Continue"
$here = $PSScriptRoot
# A UWP app runs in an app container; the C runtime goes inside the executable (no framework package needed).
$env:RUSTFLAGS = "-C target-feature=+crt-static -C link-arg=/APPCONTAINER"
cargo build --release --target x86_64-pc-windows-msvc --manifest-path "$here\Cargo.toml"
if ($LASTEXITCODE) { throw "cargo build failed" }
python "$here\..\tools\make-xbox-assets.py"
$layout = Join-Path $here "target\package"
Remove-Item -Recurse -Force $layout -ErrorAction SilentlyContinue
New-Item -ItemType Directory $layout | Out-Null
Copy-Item "$here\target\x86_64-pc-windows-msvc\release\OmninputScreen.exe" $layout
Copy-Item -Recurse "$here\package\Assets" $layout
(Get-Content -Raw "$here\package\AppxManifest.xml").Replace("__VERSION__", $Version) | Set-Content -Encoding UTF8 "$layout\AppxManifest.xml"
$makeappx = Get-ChildItem "C:\Program Files (x86)\Windows Kits\10\bin\10.*\x64\makeappx.exe" | Sort-Object FullName | Select-Object -Last 1
$out = Join-Path $here "target\OmninputScreen-$Version-x64.msix"
& $makeappx.FullName pack /o /d $layout /p $out
if ($LASTEXITCODE) { throw "makeappx failed" }
Write-Output $out
