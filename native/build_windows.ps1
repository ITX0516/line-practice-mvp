#requires -Version 7.0
[CmdletBinding()]
param([string]$MinGW = $env:MINGW_BIN)
$ErrorActionPreference = 'Stop'
if (-not $MinGW) {
    foreach ($candidate in @('D:/MSY32/ucrt64/bin', 'C:/msys64/ucrt64/bin', 'D:/msys64/ucrt64/bin')) {
        if (Test-Path -LiteralPath (Join-Path $candidate 'gcc.exe')) { $MinGW = $candidate; break }
    }
}
if (-not $MinGW -or -not (Test-Path -LiteralPath (Join-Path $MinGW 'gcc.exe'))) {
    throw 'Pass -MinGW with the MSYS2 ucrt64 bin directory, or set MINGW_BIN.'
}
$cargo = Join-Path $env:USERPROFILE '.cargo/bin/cargo.exe'
if (-not (Test-Path -LiteralPath $cargo)) { $cargo = (Get-Command cargo -ErrorAction Stop).Source }
$bridge = Join-Path $PSScriptRoot 'rustyac_bridge'
$destination = Join-Path $PSScriptRoot '../addons/rustyac_physics/bin'
$originalPath = $env:PATH
Push-Location $bridge
try {
    $env:PATH = "$MinGW;$originalPath"
    & $cargo +1.97.0-x86_64-pc-windows-gnu build --locked --release --target x86_64-pc-windows-gnu
    if ($LASTEXITCODE -ne 0) { throw "Rust build failed: $LASTEXITCODE" }
    $targetDirectory = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { 'target' }
    $library = Join-Path $targetDirectory 'x86_64-pc-windows-gnu/release/rustyac_bridge.dll'
    Copy-Item -LiteralPath $library -Destination $destination -Force
    foreach ($name in @('libstdc++-6.dll', 'libgcc_s_seh-1.dll', 'libwinpthread-1.dll')) {
        Copy-Item -LiteralPath (Join-Path $MinGW $name) -Destination $destination -Force
    }
    $installed = Join-Path $destination 'rustyac_bridge.dll'
    if ((Get-FileHash -LiteralPath $library).Hash -ne (Get-FileHash -LiteralPath $installed).Hash) {
        throw 'Installed DLL differs from the freshly built DLL.'
    }
    Write-Host "Built and installed $((Resolve-Path -LiteralPath $installed).Path)"
} finally {
    $env:PATH = $originalPath
    Pop-Location
}
