param(
    [Parameter(Mandatory)][string]$DemoArchive,
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [switch]$AuditDdrResetClockPairs
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath (Split-Path $PSScriptRoot -Parent)).Path
$run = Join-Path $root "build_runs/$RunName"
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$archive = (Resolve-Path -LiteralPath $DemoArchive).Path
if ((Split-Path $archive -Leaf) -cne '07_ddr3_test.rar') { throw 'Expected 07_ddr3_test.rar' }
$shell = (Resolve-Path -LiteralPath (Join-Path $PdsHome 'bin/pds_shell.exe')).Path
$tar = (Get-Command tar.exe -CommandType Application).Source
$archiveHash = (Get-FileHash -LiteralPath $archive).Hash
$toolHash = (Get-FileHash -LiteralPath $shell).Hash
$sourceTcl = Join-Path $root 'project/official_ddr_rebuild.tcl'
$tclHash = (Get-FileHash -LiteralPath $sourceTcl).Hash
$mode = if ($AuditDdrResetClockPairs) { 'ExpandedResetTimingAudit' } else { 'Original' }
$entries = @(& $tar -tf $archive)
if ($LASTEXITCODE -ne 0 -or !$entries.Count -or
    @($entries | Where-Object {
        $_ -notmatch '^07_ddr3_test(?:/[A-Za-z0-9_.+-]+)*/?$' -or ($_ -split '/') -contains '..'
    }).Count) { throw 'Unexpected archive listing' }
$official = Join-Path $run 'original'
$fresh = Join-Path $run 'fresh'
$pnr = Join-Path $fresh 'pnr'
$null = New-Item -ItemType Directory -Path $official, $pnr
$ip = '07_ddr3_test/ipcore/ddr3_test'
$legacy = Join-Path $official $ip
$tcl = Join-Path $run 'official_ddr_rebuild.tcl'
$logPath = Join-Path $run 'console.log'
$inputs = [Collections.Generic.List[object]]::new()
$stages = @()
$exitCode = $null
$failure = $null
try {
    & $tar -xf $archive -C $official
    if ($LASTEXITCODE -ne 0) { throw "Archive extraction failed: $LASTEXITCODE" }
    $files = @(
        'ddr3_test.v', 'ddr3_test_ddrphy_top.v', 'ddr3_test.idf',
        'pnr/ddr3_test.pds', 'pnr/ddr_test.fdc', 'pnr/ddr3_test.rcf'
    )
    $files += @($entries | Where-Object {
        $_ -match "^$ip/(?:example_design/rtl|rtl)/.+\.(?:v|vp|vh|sv|svh|vhd)$"
    } | ForEach-Object { $_.Substring($ip.Length + 1) })
    foreach ($relative in $files) {
        $source = Join-Path $legacy $relative
        $destination = Join-Path $fresh $relative
        $null = New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force
        Copy-Item -LiteralPath $source -Destination $destination
        $hash = (Get-FileHash -LiteralPath $source).Hash
        if ((Get-FileHash -LiteralPath $destination).Hash -ne $hash) { throw "Copy mismatch: $relative" }
        if ($AuditDdrResetClockPairs -and $relative -eq 'pnr/ddr_test.fdc') {
            $text = [IO.File]::ReadAllText($source)
            if ([regex]::Matches($text, '(?m)^set_clock_groups -name ').Count -ne 6) {
                throw 'Expected the six original clock-group directives'
            }
            foreach ($clock in @('ref_clk', 'ioclk0', 'ioclk1', 'ioclk2')) {
                $line = 'set_clock_groups -name {0} -asynchronous -group [get_clocks {{{0}}}]' -f $clock
                $matchLine = '(?m)^' + [regex]::Escape($line) + '[ \t]*(?=\r?$)'
                if ([regex]::Matches($text, $matchLine).Count -ne 1) { throw "Unexpected group: $clock" }
                $text = [regex]::Replace($text, $matchLine, '# Audit only: $0')
            }
            # Keep the existing IO-to-IO and gate exclusions in this audit copy.
            $iou = 'set_clock_groups -name audit_keep_io_pairs -asynchronous -group [get_clocks {ioclk0}] -group [get_clocks {ioclk1}] -group [get_clocks {ioclk2}]'
            $gate = 'set_clock_groups -name ioclk_gate_clk -asynchronous -group [get_clocks {ioclk_gate_clk}]'
            if (!$text.Contains($gate)) { throw 'Missing original gate clock group' }
            $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
            $text = $text.Replace($gate, "$gate$newline$iou")
            [IO.File]::WriteAllText($destination, $text, [Text.UTF8Encoding]::new($false))
        }
        $inputs.Add([ordered]@{
            path = $relative; archive_sha256 = $hash
            sha256 = (Get-FileHash -LiteralPath $destination).Hash
            bytes = (Get-Item -LiteralPath $destination).Length
        })
    }
    $project = Get-Content -LiteralPath (Join-Path $pnr 'ddr3_test.pds') -Raw
    $srcBlock = [regex]::Match($project, '(?s)\(_widget wgt_my_design_src\b(.+?)\(_widget wgt_my_ips_src\b')
    $listed = [regex]::Matches($srcBlock.Value, '\(_file "\.\./([^"]+)"')
    if (!$listed.Count -or $project -notmatch '"../example_design/rtl/test_ddr\.v" \+ "test_ddr"') {
        throw 'Expected the original inner project with test_ddr as top'
    }
    foreach ($entry in $listed) {
        if ($entry.Groups[1].Value -cnotin $files) { throw "Missing original source $($entry.Groups[1].Value)" }
    }
    Copy-Item -LiteralPath $sourceTcl -Destination $tcl
    if ((Get-FileHash -LiteralPath $tcl).Hash -ne $tclHash) { throw 'Driver copy mismatch' }
    [ordered]@{
        archive = $archive; archive_sha256 = $archiveHash
        shell = $shell; shell_sha256 = $toolHash; driver_sha256 = $tclHash
        project = 'fresh/pnr/ddr3_test.pds'; top = 'test_ddr'; mode = $mode
        original_project_source_count = $listed.Count
        design_inputs = $inputs
        scope = 'Complete archive in original; clean project inputs only in fresh; no archived implementation database opened'
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8
    Push-Location $pnr
    try {
        & $shell -file $tcl -work_dir $pnr -project_name official_ddr_driver 2>&1 |
            Tee-Object -FilePath $logPath | Where-Object { $_ -match '^(OFFICIAL_DDR_STAGE|[EF]:|Process .+ (started|done)\.)' }
        $exitCode = $LASTEXITCODE
    } finally { Pop-Location }
    $log = Get-Content -LiteralPath $logPath -Raw
    $stages = @([regex]::Matches($log, '(?m)^OFFICIAL_DDR_STAGE (\w+)\s*$') |
        ForEach-Object { $_.Groups[1].Value })
    if ($exitCode -ne 0 -or $log -match '(?m)^(?:[EF]:|Action was skipped)' -or
        ($stages -join ',') -ne 'OpenProject,Compile,Synthesize,Map,Pnr,TimingReport') {
        throw 'PDS stage missing or failed; see console.log'
    }
    foreach ($file in $inputs) {
        if ((Get-FileHash -LiteralPath (Join-Path $legacy $file.path)).Hash -ne $file.archive_sha256 -or
            ($file.path -ne 'pnr/ddr3_test.pds' -and
             (Get-FileHash -LiteralPath (Join-Path $fresh $file.path)).Hash -ne $file.sha256)) {
            throw "Input changed: $($file.path)"
        }
    }
    if ((Get-FileHash -LiteralPath $archive).Hash -ne $archiveHash) { throw 'Source archive changed' }
    if (Get-ChildItem -LiteralPath $fresh -File -Recurse -Filter '*.sbit') {
        throw 'Unexpected new bitstream'
    }
} catch {
    $failure = $_.Exception.Message
} finally {
    [ordered]@{
        generated_utc = [DateTime]::UtcNow.ToString('o')
        completed = $null -eq $failure; pds_exit_code = $exitCode; completed_stages = $stages
        failure = $failure; mode = $mode; timing_signoff = 'NOT_EVALUATED'; bitstream_requested = $false
        programmed_hardware = $false
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
}
if ($failure) { throw "$failure. See $run" }
