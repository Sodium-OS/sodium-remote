# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# Supply -Exe for an existing PE, or build native x64 MSVC release from this source. -Gpu is strict.
param([string]$Exe, [switch]$Gpu)
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
if ($Exe) { $Exe = (Resolve-Path $Exe).Path }
Push-Location $root
try {
    if (!$Exe) {
        cargo build --locked --release --target x86_64-pc-windows-msvc
        if ($LASTEXITCODE -ne 0) { throw "Release build failed: $LASTEXITCODE" }
        $targetDir = if ($env:CARGO_TARGET_DIR) {$env:CARGO_TARGET_DIR} else {"target"}
        $Exe = (Resolve-Path (Join-Path $targetDir "x86_64-pc-windows-msvc/release/sodium-mf-probe.exe")).Path
    }
    Get-FileHash -Algorithm SHA256 $Exe
    $modes = @("--inspect", "--self-test")
    if ($Gpu) { $modes += "--gpu-surfaces" }
    foreach ($mode in $modes) {
        & $Exe $mode
        if ($LASTEXITCODE -ne 0) { throw "$mode failed: $LASTEXITCODE" }
    }
} finally { Pop-Location }
