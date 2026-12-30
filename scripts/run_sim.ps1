param(
    [string]$Iverilog='iverilog',
    [string]$Vvp='vvp',
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName=('reset_cdc_'+(Get-Date -Format 'yyyyMMdd_HHmmss'))
)
$ErrorActionPreference='Stop'
$compiler=(Get-Command $Iverilog -ErrorAction Stop).Source
$runtime=(Get-Command $Vvp -ErrorAction Stop).Source
$root=Split-Path $PSScriptRoot -Parent
$run=Join-Path $root "build_runs/$RunName"
if(Test-Path -LiteralPath $run){throw "Refusing existing run: $run"}
$null=New-Item -ItemType Directory -Path $run
$output=Join-Path $run 'reset_cdc.vvp'
$sources=@('rtl/clock_reset/power_on_reset.v','rtl/clock_reset/reset_sync.v',
    'rtl/cdc/cdc_bit_sync.v','sim/reset_cdc_tb.v') | ForEach-Object {Join-Path $root $_}
$passed=$false
try {
    & $compiler -g2012 -s reset_cdc_tb -o $output @sources 2>&1 |
        Tee-Object -FilePath (Join-Path $run 'compile.log')
    if($LASTEXITCODE -ne 0){throw 'Simulation compilation failed'}
    $text=& $runtime $output 2>&1
    $code=$LASTEXITCODE
    $text | Set-Content -LiteralPath (Join-Path $run 'simulation.log') -Encoding utf8
    if($code -ne 0 -or ($text -join "`n") -notmatch '(?m)^PASS reset_cdc_tb\s*$'){
        throw 'Simulation failed or PASS marker absent'
    }
    $passed=$true
} finally {
    [ordered]@{passed=$passed;scope='Reset and one-bit level CDC only; no vendor DDR model or physical CDC proof.'} |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
}
Write-Output "PASS reset_cdc_tb: $run"
