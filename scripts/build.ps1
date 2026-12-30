param(
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [ValidateSet('Baseline','Capture','Sccb','Init','Startup','Control','Watchdog','CameraLink','Frontend','FrontendProbe','CameraStats','Cam0Diagnostic','CameraFrontStatsProbe','EventCdc','DdrBurst','DdrDiagnostic','FrameOwner','PixelPack','FrameWrite','DdrArbiter','FrameStore','CameraClockProbe','CameraClockRegionProbe','CameraClockIoProbe','CameraFrontClockProbe','RowRead','RowMailbox','VideoCore','Cam0DdrVideo','Cam0IqWriteRow','HdmiReadProbe','HdmiPattern','HdmiPixelProbe','HdmiClockForwardProbe','HdmiClockForward27Probe')][string]$Target = 'Baseline',
    [ValidateSet('Compile','Synthesize','Map')][string]$Stage = 'Compile',
    [switch]$DdrSstlTrial,
    [switch]$DdrGatePriorityTrial,
    [switch]$DdrTerminationTrial,
    [switch]$DdrPhyCascadeTrial,
    [switch]$DdrControllerResetTrial,
    [switch]$Cam0Only720p,
    [switch]$Cam0ColdController,
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName = ('s1_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
)
$ErrorActionPreference = 'Stop'
if ($DdrSstlTrial -and ($Target -ne 'DdrDiagnostic' -or $Stage -ne 'Map')) {
    throw 'DdrSstlTrial is only available for DdrDiagnostic Map; the baseline is unchanged.'
}
if ($DdrGatePriorityTrial -and !$DdrSstlTrial) {
    throw 'DdrGatePriorityTrial requires a new DdrSstlTrial Map snapshot for separate comparison.'
}
if ($DdrTerminationTrial -and (!$DdrSstlTrial -or $DdrGatePriorityTrial)) {
    throw 'DdrTerminationTrial requires DdrSstlTrial alone for separate comparison.'
}
if ($DdrPhyCascadeTrial -and !$DdrTerminationTrial) {
    throw 'DdrPhyCascadeTrial requires the DDR-only SSTL/termination comparison baseline.'
}
if ($DdrControllerResetTrial -and ($Target -ne 'DdrDiagnostic' -or $Stage -ne 'Map')) {
    throw 'DdrControllerResetTrial is only available for DdrDiagnostic Map; the baseline is unchanged.'
}
if ($DdrControllerResetTrial -and $DdrSstlTrial -and !$DdrPhyCascadeTrial) {
    throw 'Compare the controller reset on the original IO/clocks or the existing full PHY clock trial, not a mixed trial.'
}
if ($Target -eq 'CameraLink' -and $Stage -ne 'Compile') {
    throw 'CameraLink is simulation packaging; supports Compile only, not aggregate synthesis or Map'
}
if ($Target -eq 'Frontend' -and $Stage -eq 'Map') {
    throw 'Frontend supports Compile/Synthesize only; module ports are not physical IO. Direct Map is blocked pending an integration wrapper; no DRC bypass.'
}
if ($Target -eq 'CameraStats' -and $Stage -eq 'Map') {
    throw 'CameraStats supports Compile/Synthesize only; its buses are internal, not package IO.'
}
if ($Target -eq 'Cam0Diagnostic' -and $Stage -eq 'Map') {
    throw 'Cam0Diagnostic supports Compile/Synthesize only; CAM0 electrical and timing requirements are not approved.'
}
if ($Target -eq 'DdrBurst' -and $Stage -eq 'Map') {
    throw 'DdrBurst supports Compile/Synthesize only; DDR user bus ports are internal, not package IO.'
}
if ($Target -eq 'FrameOwner' -and $Stage -eq 'Map') {
    throw 'FrameOwner supports Compile/Synthesize only; frame descriptors are internal, not package IO.'
}
if ($Target -eq 'PixelPack' -and $Stage -eq 'Map') {
    throw 'PixelPack supports Compile/Synthesize only; pixel and DDR staging buses are internal, not package IO.'
}
if ($Target -eq 'FrameWrite' -and $Stage -eq 'Map') {
    throw 'FrameWrite supports Compile/Synthesize only; frame write buses are internal, not package IO.'
}
if ($Target -eq 'DdrArbiter' -and $Stage -eq 'Map') {
    throw 'DdrArbiter supports Compile/Synthesize only; DDR client buses are internal, not package IO.'
}
if ($Target -eq 'FrameStore' -and $Stage -eq 'Map') {
    throw 'FrameStore supports Compile/Synthesize only; frame store buses are internal, not package IO.'
}
if ($Target -eq 'RowRead' -and $Stage -eq 'Map') {
    throw 'RowRead supports Compile/Synthesize only; row-read buses are internal, not package IO.'
}
if ($Target -eq 'RowMailbox' -and $Stage -eq 'Map') {
    throw 'RowMailbox supports Compile/Synthesize only; line-slot buses are internal, not package IO.'
}
if ($Target -eq 'VideoCore' -and $Stage -eq 'Map') {
    throw 'VideoCore supports Compile/Synthesize only; its buses are internal, not package IO.'
}
if ($Target -eq 'Cam0DdrVideo' -and $Stage -eq 'Map') {
    throw 'Cam0DdrVideo is internal only. Physical DDR proof and pad/timing closure are not available.'
}
if ($Target -eq 'Cam0IqWriteRow' -and $Stage -eq 'Map') {
    throw 'Cam0IqWriteRow is an internal transport trial; board binding and physical timing are not approved.'
}
if ($Cam0Only720p -and ($Target -ne 'VideoCore' -or $Stage -ne 'Synthesize')) {
    throw 'Cam0Only720p is only available for internal VideoCore synthesis.'
}
if ($Cam0ColdController -and ($Target -ne 'Cam0DdrVideo' -or $Stage -ne 'Synthesize')) {
    throw 'Cam0ColdController is only available for internal Cam0DdrVideo synthesis.'
}
if ($Target -eq 'HdmiReadProbe' -and $Stage -eq 'Map') {
    throw 'HdmiReadProbe supports Compile/Synthesize only; board IO and timing are not approved.'
}
if ($Target -eq 'HdmiPattern' -and $Stage -eq 'Map') {
    throw 'HdmiPattern supports Compile/Synthesize only; board IO and timing are not approved.'
}
$root = (Resolve-Path -LiteralPath (Split-Path $PSScriptRoot -Parent)).Path
$shell = Join-Path $PdsHome 'bin/pds_shell.exe'
if (!(Test-Path -LiteralPath $shell -PathType Leaf)) { throw "PDS shell not found: $shell" }
$configFile = switch ($Target) {
    'Capture' { 'project/capture.json' }
    'Sccb' { 'project/sccb.json' }
    'Init' { 'project/init.json' }
    'Startup' { 'project/startup.json' }
    'Control' { 'project/control.json' }
    'Watchdog' { 'project/watchdog.json' }
    'CameraLink' { 'project/camera_link.json' }
    'Frontend' { 'project/frontend.json' }
    'FrontendProbe' { 'project/frontend_probe.json' }
    'CameraStats' { 'project/camera_stats.json' }
    'Cam0Diagnostic' { 'project/cam0_diagnostic.json' }
    'CameraFrontStatsProbe' { 'project/camera_front_stats_probe.json' }
    'EventCdc' { 'project/event_cdc.json' }
    'DdrBurst' { 'project/ddr_burst.json' }
    'DdrDiagnostic' { 'project/ddr_diagnostic.json' }
    'FrameOwner' { 'project/frame_owner.json' }
    'PixelPack' { 'project/pixel_pack.json' }
    'FrameWrite' { 'project/frame_write.json' }
    'DdrArbiter' { 'project/ddr_arbiter.json' }
    'FrameStore' { 'project/frame_store.json' }
    'CameraClockProbe' { 'project/camera_clock_probe.json' }
    'CameraClockRegionProbe' { 'project/camera_clock_region_probe.json' }
    'CameraClockIoProbe' { 'project/camera_clock_io_probe.json' }
    'CameraFrontClockProbe' { 'project/camera_front_clock_probe.json' }
    'RowRead' { 'project/row_read.json' }
    'RowMailbox' { 'project/row_mailbox.json' }
    'VideoCore' { 'project/video_core.json' }
    'Cam0DdrVideo' { 'project/cam0_ddr_video.json' }
    'Cam0IqWriteRow' { 'project/iq_native_write_row.json' }
    'HdmiReadProbe' { 'project/hdmi_read_probe.json' }
    'HdmiPattern' { 'project/hdmi_pattern.json' }
    'HdmiPixelProbe' { 'project/hdmi_pixel_probe.json' }
    'HdmiClockForwardProbe' { 'project/hdmi_clock_forward_probe.json' }
    'HdmiClockForward27Probe' { 'project/hdmi_clock_forward_27_probe.json' }
    default { 'project/project.json' }
}
$config = Get-Content -LiteralPath (Join-Path $root $configFile) -Raw | ConvertFrom-Json
$definedParameters = @()
if ($Cam0Only720p) {
    $definedParameters = @('ENABLE_CAM1', 0, 'FRAME_WIDTH', 1280, 'FRAME_HEIGHT', 720,
                           'H_ACTIVE', 1280, 'H_FRONT', 110, 'H_SYNC', 40, 'H_BACK', 220,
                           'V_ACTIVE', 720, 'V_FRONT', 5, 'V_SYNC', 5, 'V_BACK', 20)
}
if ($Target -eq 'Cam0DdrVideo') {
    # Nonzero test budgets keep the internal logic in the resource estimate.
    # These are NOT calibrated board reset/clock/progress watchdog requirements.
    $definedParameters = @('RESET_HOLD_CYCLES', 8, 'CLOCK_TIMEOUT_CYCLES', 32,
                           'CAM0_PCLK_TIMEOUT_CYCLES', 32, 'CAM0_FRAME_TIMEOUT_CYCLES', 4000000,
                           'NATIVE_PROGRESS_TIMEOUT_CYCLES', 64)
    if ($Cam0ColdController) { $definedParameters += @('COLD_CONTROLLER_ONLY', 1) }
}
$run = Join-Path $root "build_runs/$RunName"
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$version = (& $shell -version 2>&1 | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $version -notmatch '2025\.2') { throw "Expected PDS 2025.2: $version" }
$null = New-Item -ItemType Directory -Path $run
$inputs = @()
$derivedInputs = @()
foreach ($directory in @('rtl','vendor','constraints','project')) {
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $root $directory) -Recurse -File) {
        $relative = $file.FullName.Substring($root.Length+1).Replace('\','/')
        $destination = Join-Path $run $relative
        $null = New-Item -ItemType Directory -Force -Path (Split-Path $destination -Parent)
        Copy-Item -LiteralPath $file.FullName -Destination $destination
        $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
        if ((Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash -ne $hash) { throw "Copy mismatch: $relative" }
        $inputs += [ordered]@{path=$relative;sha256=$hash;bytes=$file.Length}
    }
}
if ($Target -eq 'Cam0IqWriteRow') {
    foreach ($source in $config.sources | Where-Object { $_ -like 'bringup/iq/*' }) {
        $destination = Join-Path $run $source
        $null = New-Item -ItemType Directory -Force -Path (Split-Path $destination -Parent)
        $original = Join-Path $root $source
        [IO.File]::Copy($original,$destination)
        $inputs += [ordered]@{path=$source;sha256=(Get-FileHash -LiteralPath $original).Hash}
    }
}
if ($DdrSstlTrial) {
    # UG022003 V1.6 section 2.8.3 and the PDS constraint checker apply
    # to this electrical trial only; pad placement and clocks stay intact.
    $baseFdc = 'constraints/mes50hp_pins.fdc'
    $trialFdc = 'constraints/ddr_sstl_trial_pins.fdc'
    $standard = '(?m)^(define_attribute \{p:mem_[^}\r\n]+\} \{PAP_IO_STANDARD\} \{)HSTL(15D?_I\})'
    $drive = '(?m)^(define_attribute \{p:mem_[^}\r\n]+\} \{PAP_IO_DRIVE\} \{)8(\})'
    $slew = '(?m)^define_attribute \{p:mem_[^}\r\n]+\} \{PAP_IO_SLEW\} \{FAST\}\r?\n'
    $original = Get-Content -LiteralPath (Join-Path $run $baseFdc) -Raw
    if ($baseFdc -notin $config.constraints) { throw 'DDR trial missing the original DDR FDC' }
    foreach ($pattern in @($standard,$drive,$slew)) {
        if ([regex]::Matches($original, $pattern).Count -ne 71) {
            throw 'DDR trial needs all 71 original standards, drive and slew attributes'
        }
    }
    $destination = Join-Path $run $trialFdc
    $trial = [regex]::Replace($original, $standard, '${1}SSTL${2}')
    $trial = [regex]::Replace($trial, $drive, '${1}7.5${2}')
    $trial = [regex]::Replace($trial, $slew, '')
    if ($DdrTerminationTrial) {
        # UG022003 V1.6 section 2.8.3 uses the DDR termination attribute.
        $dataIo = '(?m)^define_attribute \{p:(mem_(?:dq|dqs|dqs_n)\[\d+\])\} \{PAP_IO_STANDARD\} \{SSTL15D?_I\}(\r?\n)'
        $expected = @(0..31 | ForEach-Object { "mem_dq[$_]" }) +
                    @(0..3 | ForEach-Object { "mem_dqs[$_]"; "mem_dqs_n[$_]" })
        $actual = @([regex]::Matches($trial, $dataIo) | ForEach-Object { $_.Groups[1].Value })
        if ($actual.Count -ne $expected.Count -or (Compare-Object $expected $actual) -or
            $trial -match '\{PAP_IO_DDR_TERM_MODE\}') {
            throw 'DDR termination trial needs exactly the original 32 DQ and 8 DQS pads without prior termination constraints'
        }
        $trial = [regex]::Replace($trial, $dataIo, '$0define_attribute {p:${1}} {PAP_IO_DDR_TERM_MODE} {ON}${2}')
    }
    [IO.File]::WriteAllText($destination, $trial, [Text.Encoding]::ASCII)
    $derivedInputs += [ordered]@{path=$trialFdc;sha256=(Get-FileHash -LiteralPath $destination).Hash;derived_from=$baseFdc}
    $config.constraints = @($config.constraints | ForEach-Object { if ($_ -eq $baseFdc) { $trialFdc } else { $_ } })
}
if ($DdrGatePriorityTrial) {
    $config.constraints += 'constraints/diagnostics/ddr_ioclk_gate.rcf'
}
if ($DdrPhyCascadeTrial) {
    $baseClocks = 'constraints/mes50hp_clocks.fdc'
    if (@($config.constraints | Where-Object { $_ -eq $baseClocks }).Count -ne 1) {
        throw 'DDR clock trial requires exactly one baseline clock constraint file.'
    }
    $config.constraints = @($config.constraints | ForEach-Object {
        if ($_ -eq $baseClocks) { 'constraints/diagnostics/ddr_phy_cascade.fdc' } else { $_ }
    })
}
if ($DdrControllerResetTrial) {
    $baseIp = 'vendor/DDR3_50H'
    $trialIp = 'derived_vendor/DDR3_50H'
    $idf = "$baseIp/DDR3_50H.idf"
    if (@($config.sources | Where-Object { $_ -eq $idf }).Count -ne 1 -or
        'rtl/clock_reset/reset_sync.v' -notin $config.sources) {
        throw 'Expected the audited DDR-only IP and the existing reset synchronizer.'
    }
    $null = New-Item -ItemType Directory -Path (Join-Path $run 'derived_vendor')
    Copy-Item -LiteralPath (Join-Path $run $baseIp) -Destination (Join-Path $run $trialIp) -Recurse
    $wrapper = "$trialIp/DDR3_50H.v"
    $destination = Join-Path $run $wrapper
    $controller = '(?m)(^\s*\)u_ipsxb_ddrc_top\([ \t]*\r?\n[ \t]*\.clk[ \t]*\([ \t]*ddrphy_clkin[ \t]*\),[ \t]*\r?\n[ \t]*\.rst_n[ \t]*\([ \t]*)ddr_rstn([ \t]*\),)'
    $anchor = '(?m)^wire[ \t]+ddr_rstn;[ \t]*(\r?\n)'
    $source = [IO.File]::ReadAllText($destination)
    if ([regex]::Matches($source, $controller).Count -ne 1 -or
        [regex]::Matches($source, $anchor).Count -ne 1) {
        throw 'Unexpected controller reset binding in the DDR wrapper.'
    }
    # Preserve the reference-clock reset at the PHY; only the controller release changes.
    $insert = '${0}wire ddrc_local_rstn;${1}reset_sync u_ddrc_local_reset (${1}    .clk(ddrphy_clkin), .async_reset_n(ddr_rstn), .reset_n(ddrc_local_rstn)${1});${1}'
    $trial = [regex]::Replace($source, $anchor, $insert)
    $trial = [regex]::Replace($trial, $controller, '${1}ddrc_local_rstn${2}')
    [IO.File]::WriteAllText($destination, $trial, [Text.Encoding]::ASCII)
    foreach ($entry in $inputs | Where-Object { $_.path.StartsWith("$baseIp/") }) {
        $relative = $trialIp + $entry.path.Substring($baseIp.Length)
        $hash = (Get-FileHash -LiteralPath (Join-Path $run $relative)).Hash
        if ($relative -ne $wrapper -and $hash -ne $entry.sha256) {
            throw "Reset trial changed an IP dependency: $relative"
        }
        $derivedInputs += [ordered]@{path=$relative;sha256=$hash;derived_from=$entry.path}
    }
    $config.sources = @($config.sources | ForEach-Object {
        if ($_ -eq $idf) { "$trialIp/DDR3_50H.idf" } else { $_ }
    })
}
foreach ($relative in @($config.sources)+@($config.constraints)) {
    $absolute = [IO.Path]::GetFullPath((Join-Path $run $relative))
    if (!$absolute.StartsWith($run+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)) {
        throw "Input outside snapshot: $relative"
    }
    if (!(Test-Path -LiteralPath $absolute -PathType Leaf)) { throw "Missing input: $relative" }
}
$settings = @(
    "set project_top {$($config.top)}"
    "set part_family {$($config.part.family)}"
    "set part_device {$($config.part.device)}"
    "set part_speedgrade {$($config.part.speedgrade)}"
    "set part_package {$($config.part.package)}"
    "set design_sources {$($config.sources -join ' ')}"
    "set design_constraints {$($config.constraints -join ' ')}"
    "set defined_parameters {$($definedParameters -join ' ')}"
    "set build_stage {$Stage}"
)
$settings | Set-Content -LiteralPath (Join-Path $run 'project/inputs.tcl') -Encoding ascii
[ordered]@{
    generated_utc=[DateTime]::UtcNow.ToString('o');source_root=$root
    tool_version=$version;tool_sha256=(Get-FileHash -LiteralPath $shell -Algorithm SHA256).Hash
    wrapper_sha256=(Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash
    inputs=$inputs;derived_inputs=$derivedInputs;project=$config;stage=$Stage;target=$Target
    defined_parameters=$definedParameters
    ddr_sstl_trial=$DdrSstlTrial.IsPresent
    ddr_gate_priority_trial=$DdrGatePriorityTrial.IsPresent
    ddr_termination_trial=$DdrTerminationTrial.IsPresent
    ddr_phy_cascade_trial=$DdrPhyCascadeTrial.IsPresent
    ddr_controller_reset_trial=$DdrControllerResetTrial.IsPresent
} | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8
$passed=$false
$failure=$null
$exitCode=$null
$changed=@()
try {
    Push-Location $run
    try {
        & $shell -file (Join-Path $run 'project/build.tcl') -work_dir $run -project_name $config.name 2>&1 |
            Tee-Object -FilePath (Join-Path $run 'console.log')
        $exitCode=$LASTEXITCODE
    } finally { Pop-Location }
    $log=Get-Content -LiteralPath (Join-Path $run 'console.log') -Raw
    if ($exitCode -ne 0 -or $log -match '(?m)^[EF]:') { throw "PDS failed: exit $exitCode" }
    $stages=@('Compile')
    if ($Stage -ne 'Compile') { $stages+= 'Synthesize' }
    if ($Stage -eq 'Map') { $stages+= 'Map' }
    foreach ($name in $stages) {
        if ($log -notmatch "(?m)^FPGA_V1_STAGE_PASS $name\s*$") { throw "Missing stage marker: $name" }
    }
    if ($Cam0Only720p) {
        $netlist = Join-Path $run 'prj_tasks/syn_1/synthesize/dual_camera_video_core_syn.vm'
        $frontLane = Select-String -LiteralPath $netlist -SimpleMatch -Quiet -Pattern 'store/lane[0].ingress'
        $frontBank = Select-String -LiteralPath $netlist -SimpleMatch -Quiet -Pattern 'scanout/bank[1].row'
        $rearLogic = Select-String -LiteralPath $netlist -SimpleMatch -Quiet -Pattern @(
            'store/lane[1].ingress', 'scanout/bank[2].row', 'scanout/bank[3].row')
        if (!$frontLane -or !$frontBank -or $rearLogic) {
            throw 'CAM0-only synthesis did not elaborate just the front lane and its row buffers.'
        }
    }
    if ($Target -eq 'Cam0DdrVideo' -and $Stage -eq 'Synthesize') {
        $report = Join-Path $run 'prj_tasks/syn_1/synthesize/cam0_ddr_video.snr'
        foreach ($path in @('camera_input.capture(cam0_ddr_capture)', 'receiver(camera_dvp_rx)',
                            'events(camera_event_cdc)', 'lane[0].ingress(camera_frame_ingress)',
                            'bank[1].row(display_row_mailbox)', 'guard(ddr_session_guard)',
                            'camera_input.monitor_camera.watchdog(camera_stream_watchdog)')) {
            if (!(Select-String -LiteralPath $report -SimpleMatch -Quiet -Pattern $path)) {
                throw "CAM0 DDR internal synthesis dropped intended logic: $path"
            }
        }
        if (Select-String -LiteralPath $report -SimpleMatch -Quiet -Pattern @(
            'lane[1].ingress(camera_frame_ingress)', 'bank[2].row(display_row_mailbox)', 'pattern_input.source')) {
            throw 'Unexpected rear or test pattern logic in the CAM0 DDR synthesis.'
        }
    }
    $passed=$true
} catch { $failure=$_.Exception.Message }
finally {
    foreach ($inputFile in $inputs) {
        foreach ($base in @($root,$run)) {
            $path=Join-Path $base $inputFile.path
            if (!(Test-Path -LiteralPath $path -PathType Leaf) -or
                (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $inputFile.sha256) {
                $changed+=$path
            }
        }
    }
    foreach ($inputFile in $derivedInputs) {
        $path = Join-Path $run $inputFile.path
        if (!(Test-Path -LiteralPath $path -PathType Leaf) -or
            (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $inputFile.sha256) {
            $changed += $path
        }
    }
    if ($changed.Count) { $passed=$false; $failure='Build inputs changed during execution' }
    [ordered]@{
        generated_utc=[DateTime]::UtcNow.ToString('o');stage=$Stage;target=$Target
        passed=$passed;pds_exit_code=$exitCode;failure=$failure;changed_inputs=$changed
        ddr_sstl_trial=$DdrSstlTrial.IsPresent
        ddr_gate_priority_trial=$DdrGatePriorityTrial.IsPresent
        ddr_termination_trial=$DdrTerminationTrial.IsPresent
        ddr_phy_cascade_trial=$DdrPhyCascadeTrial.IsPresent
        ddr_controller_reset_trial=$DdrControllerResetTrial.IsPresent
        functional_simulation='NOT_RUN';cdc_signoff='NOT_RUN';place_route='NOT_RUN'
        timing_signoff='NOT_RUN';board_validation='NOT_RUN'
        bitstream_generated=$false;programmed_hardware=$false
    } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
}
if (!$passed) { throw "$failure; see $run/console.log" }
Write-Output "FPGA_v1 $Stage passed: $run"
