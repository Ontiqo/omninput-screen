# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

# Builds Omninput Screen for Xbox as an MSIX package (x64; Xbox and any Windows 10/11 device), on Windows:
#   ./build.ps1 [-Version 1.0.0.0] [-Store]
# -Store: the Microsoft Store upload (Store ID 9NKZCDGHGR26): the Store's Publisher, Xbox only (Windows uses the full
# Omninput app, not this one), unsigned (the Store signs it). Without it: a sideload build signed as below, for Xbox
# Dev Mode and tests on a Windows PC.
# Needs Rust, the Windows SDK (makeappx) and the odp repository beside this one. Sign the package afterwards with
# the Ontiqo certificate (remote-compute skill: scripts/sign_windows.py), whose subject is the manifest's Publisher.
param([string]$Version = "1.0.0.0", [switch]$Store)
# Exit codes are checked (cargo's progress goes to stderr, which "Stop" would take for a failure).
$ErrorActionPreference = "Continue"
$here = $PSScriptRoot
# A UWP app runs in an app container; the C runtime goes inside the executable (no framework package needed).
$env:RUSTFLAGS = "-C target-feature=+crt-static -C link-arg=/APPCONTAINER"
# The settings' About shows it.
$env:OMNINPUT_SCREEN_VERSION = $Version
cargo build --release --target x86_64-pc-windows-msvc --manifest-path "$here\Cargo.toml"
if ($LASTEXITCODE) { throw "cargo build failed" }
python "$here\..\tools\make-xbox-assets.py"
$layout = Join-Path $here "target\package"
Remove-Item -Recurse -Force $layout -ErrorAction SilentlyContinue
New-Item -ItemType Directory $layout | Out-Null
Copy-Item "$here\target\x86_64-pc-windows-msvc\release\OmninputScreen.exe" $layout
Copy-Item -Recurse "$here\package\Assets" $layout
$manifest = (Get-Content -Raw "$here\package\AppxManifest.xml").Replace("__VERSION__", $Version)
if ($Store) {
  $manifest = $manifest -replace 'Publisher="[^"]*"', 'Publisher="CN=661FC2B5-02FF-4221-B721-D0F62D951714"'
  $manifest = $manifest -replace '\s*<TargetDeviceFamily Name="Windows.Universal"[^>]*/>', ''
}
$manifest | Set-Content -Encoding UTF8 "$layout\AppxManifest.xml"
$makeappx = Get-ChildItem "C:\Program Files (x86)\Windows Kits\10\bin\10.*\x64\makeappx.exe" | Sort-Object FullName | Select-Object -Last 1
$out = Join-Path $here ("target\OmninputScreen-$Version-x64" + $(if ($Store) { "-store" } else { "" }) + ".msix")
& $makeappx.FullName pack /o /d $layout /p $out
if ($LASTEXITCODE) { throw "makeappx failed" }
Write-Output $out
