# Build and run the Flux API integration test.
# ASCII only: PowerShell 5.1 misreads UTF-8 scripts without BOM.
# The build output is copied to %TEMP% because dotnet/Start-Process
# handle non-ASCII paths poorly.
$ErrorActionPreference = 'Stop'
$proj = Join-Path $PSScriptRoot 'Flux.SmokeTest.csproj'
& dotnet build $proj --nologo -v q -c Debug | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Output 'BUILD FAILED'; exit 1 }

$bin = Join-Path $PSScriptRoot 'bin\Debug\net8.0'
$tmp = Join-Path $env:TEMP 'flux_smoketest_bin'
if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
Copy-Item -LiteralPath $bin -Destination $tmp -Recurse

$out = Join-Path $env:TEMP 'flux_smoketest_out.txt'
$err = Join-Path $env:TEMP 'flux_smoketest_err.txt'
$p = Start-Process -FilePath 'dotnet' -ArgumentList (Join-Path $tmp 'Flux.SmokeTest.dll') `
     -RedirectStandardOutput $out -RedirectStandardError $err -NoNewWindow -PassThru -Wait
Get-Content -LiteralPath $out -Encoding UTF8
Get-Content -LiteralPath $err -Encoding UTF8
exit $p.ExitCode
