param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [string]$ModelsimBin = 'D:/Modelsim/win64'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$run = Join-Path $root "build_runs/$RunName"
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$bin = (Resolve-Path -LiteralPath $ModelsimBin).Path
$sim = Join-Path $bin 'vsim.exe'
$ini = Join-Path $bin '../modelsim.ini'
$tools = Get-FileHash -LiteralPath @($sim, (Join-Path $bin 'vlog.exe'),
    (Join-Path $bin 'vlib.exe'), (Join-Path $bin 'vmap.exe'))
$null = New-Item -ItemType Directory -Path $run
$files = [ordered]@{
    'scripts/check_ddr_native_reset_contract.ps1' = $PSCommandPath
    'rtl/memory/ddr_native_burst.v' = (Join-Path $root 'rtl/memory/ddr_native_burst.v')
    'sim/ddr_native_burst_tb.v' = (Join-Path $root 'sim/ddr_native_burst_tb.v')
    'simulator/default.ini' = $ini
}
$inputs = foreach ($relative in $files.Keys) {
    $dest = Join-Path $run $relative
    $null = New-Item -Force -ItemType Directory -Path (Split-Path $dest -Parent)
    Copy-Item -LiteralPath $files[$relative] -Destination $dest
    $hash = (Get-FileHash -LiteralPath $dest).Hash
    if ($hash -ne (Get-FileHash -LiteralPath $files[$relative]).Hash) { throw "Snapshot mismatch: $relative" }
    @{path=$relative; sha256=$hash}
}
$workingIni = Join-Path $run 'modelsim.ini'
Copy-Item -LiteralPath (Join-Path $run 'simulator/default.ini') -Destination $workingIni
(Get-Item -LiteralPath $workingIni).IsReadOnly = $false
$macro = Join-Path $run 'reset_contract.do'
@'
onerror {quit -code 1}
vlib work
vmap work work
vlog -sv -work work rtl/memory/ddr_native_burst.v sim/ddr_native_burst_tb.v
vsim -onfinish stop -gRESET_CONTRACT_ONLY=1 work.ddr_native_burst_tb
run -all
quit -code 0
'@ | Set-Content -LiteralPath $macro -Encoding ascii
$inputs += @{path='reset_contract.do'; sha256=(Get-FileHash -LiteralPath $macro).Hash}
$arguments = @('-c','-l','modelsim.log','-do','reset_contract.do')
@{inputs=$inputs; tools=$tools; arguments=$arguments} |
    ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8

$passed = $false
$failure = $null
$exitCode = $null
$savedLicense = @{}
try {
    foreach ($name in @('LM_LICENSE_FILE','MGLS_LICENSE_FILE')) {
        $savedLicense[$name] = [Environment]::GetEnvironmentVariable($name,'Process')
        $value = [Environment]::GetEnvironmentVariable($name,'User')
        if (!$value) { $value = [Environment]::GetEnvironmentVariable($name,'Machine') }
        if ($value) { [Environment]::SetEnvironmentVariable($name,$value,'Process') }
    }
    Push-Location $run
    try {
        & $sim @arguments
        $exitCode = $LASTEXITCODE
    } finally { Pop-Location }
    $log = Get-Content -LiteralPath (Join-Path $run 'modelsim.log') -Raw
    if ($exitCode -ne 0 -or $log -match '(?im)^\s*(?:#\s*)?\*\* (Error|Warning|Fatal)' -or
        [regex]::Matches($log,'(?m)^(?:#\s*)?Errors: 0, Warnings: 0\s*$').Count -lt 2 -or
        $log -match 'Errors: [1-9]|Warnings: [1-9]') { throw 'ModelSim failed or reported warnings' }
    foreach ($marker in @('OBSERVED ddr_native_same_id_stale_response','PASS ddr_native_reset_flush_control',
                          'PASS ddr_native_reset_contract_diagnostic')) {
        if ([regex]::Matches($log,"(?m)^# $marker\s*$").Count -ne 1) { throw "Missing or repeated $marker" }
    }
    foreach ($inputFile in $inputs) {
        if ((Get-FileHash -LiteralPath (Join-Path $run $inputFile.path)).Hash -ne $inputFile.sha256) {
            throw "Input changed: $($inputFile.path)"
        }
    }
    $passed = $true
} catch { $failure = $_.Exception.Message }
finally {
    foreach ($name in $savedLicense.Keys) {
        [Environment]::SetEnvironmentVariable($name,$savedLicense[$name],'Process')
    }
    @{passed=$passed; failure=$failure; modelsim_exit_code=$exitCode
      top='ddr_native_burst_tb'; reset_contract_only=$true
      scope='Scripted native pins; same-ID response after user reset. Not an HMIC model or a reset/flush guarantee.'
      ddr_phy_simulation='NOT_RUN'; board_validation='NOT_RUN'; bitstream_generated=$false} |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'modelsim_result.json') -Encoding utf8
}
if (!$passed) { throw "$failure. See $run" }
