#requires -Version 7.0
[CmdletBinding()]
param(
    [string]$Godot = $env:GODOT_BIN,
    [string[]]$Tests = @('test_project', 'test_bundle_cache', 'test_pack_materials', 'test_gamepad', 'test_rustyac', 'test_visual_import', 'test_scene', 'test_mobile_scene'),
    [int]$TimeoutSeconds = 90
)
$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
if (-not $Godot) {
    $command = Get-Command godot, godot4 -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { $Godot = $command.Source }
}
if (-not $Godot) {
    $candidates = @('D:/steam', 'C:/Program Files (x86)/Steam', 'C:/Program Files/Steam', 'E:/Steam')
    foreach ($candidate in $candidates) {
        $binary = Join-Path $candidate 'steamapps/common/Godot Engine/godot.windows.opt.tools.64.exe'
        if (Test-Path -LiteralPath $binary) { $Godot = $binary; break }
    }
}
if (-not $Godot -or -not (Test-Path -LiteralPath $Godot)) {
    throw 'Set GODOT_BIN or pass -Godot with the Godot executable path.'
}
$artifacts = Join-Path $project '.local/verification'
New-Item -ItemType Directory -Path $artifacts -Force | Out-Null
$nativeLibrary = if ($IsWindows) { 'rustyac_bridge.dll' } else { 'librustyac_bridge.linux.x86_64.so' }
$nativePath = Join-Path $project "addons/rustyac_physics/bin/$nativeLibrary"
$metadata = [ordered]@{
    timestamp_utc = [DateTime]::UtcNow.ToString('o')
    godot = $Godot
    source_commit = (& git -C $project rev-parse HEAD)
    working_tree = @(& git -C $project status --porcelain)
    native_library = $nativeLibrary
    native_sha256 = (Get-FileHash -LiteralPath $nativePath).Hash
}
$metadata | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $artifacts 'environment.json') -Encoding utf8NoBOM
$results = @()
$checks = @(
    @{ name = 'prepare_raw_assets'; arguments = @('--script', 'res://tools/prepare_content.gd', '--', '--prepare-imports-only'); needs_marker = $true },
    @{ name = 'import'; arguments = @('--editor', '--import'); needs_marker = $false },
    @{ name = 'prepare_content'; arguments = @('--script', 'res://tools/prepare_content.gd'); needs_marker = $true }
)
foreach ($test in $Tests) {
    if ($test -notmatch '^test_[a-z_]+$' -or -not (Test-Path -LiteralPath (Join-Path $project "tests/$test.gd"))) {
        throw "Unknown test: $test"
    }
    $arguments = @('--script', "res://tests/$test.gd", '--quit-after', '3600')
    if ($test -eq 'test_scene') { $arguments += @('--', '--no-track', '--car=ks_toyota_gt86') }
    if ($test -eq 'test_mobile_scene') { $arguments += @('--', '--touch-ui', '--quality=lite') }
    $checks += @{ name = $test; arguments = $arguments; needs_marker = $true }
}
foreach ($check in $checks) {
    $test = $check.name
    $start = [System.Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $Godot
    $start.WorkingDirectory = $project
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    foreach ($argument in @('--headless', '--path', $project, '--fixed-fps', '60') + $check.arguments) {
        $start.ArgumentList.Add($argument)
    }
    $process = [System.Diagnostics.Process]::Start($start)
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    $timedOut = -not $process.WaitForExit($TimeoutSeconds * 1000)
    if ($timedOut) { $process.Kill($true); $process.WaitForExit() }
    $output = $stdout.GetAwaiter().GetResult() + "`n" + $stderr.GetAwaiter().GetResult()
    $output | Set-Content -LiteralPath (Join-Path $artifacts "$test.log") -Encoding utf8NoBOM
    $passed = -not $timedOut -and $process.ExitCode -eq 0 -and $output -notmatch '(?m)^(SCRIPT ERROR:|ERROR:|.*_FAIL\b)' -and (-not $check.needs_marker -or $output -match '(?m)^[A-Z_]*_OK\s*$')
    $results += [pscustomobject]@{ test = $test; passed = $passed; exit_code = $process.ExitCode; timeout = $timedOut }
    Write-Host "$test $(if ($passed) { 'PASS' } else { 'FAIL' })"
    if (-not $passed) { Write-Host $output }
    $process.Dispose()
}
$results | ConvertTo-Json -AsArray | Set-Content -LiteralPath (Join-Path $artifacts 'results.json') -Encoding utf8NoBOM
if ($results.passed -contains $false) { throw "Verification failed. Logs: $artifacts" }
Write-Host "All $($results.Count) checks passed. Logs: $artifacts"
