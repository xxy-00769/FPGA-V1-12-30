param(
    [Parameter(Mandatory)][ValidatePattern('^[a-zA-Z0-9_]+$')][string]$RunName,
    [string]$ModelsimBin = 'D:/Modelsim/win64',
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [switch]$DdrPattern,
    [switch]$SessionIntegration,
    [switch]$Native720p,
    [switch]$Native720pOwnership,
    [switch]$NontailVisibility,
    [switch]$ColdIsolation,
    [switch]$DualDvpService
)
$ErrorActionPreference = 'Stop'
if ([int]$DdrPattern.IsPresent + [int]$SessionIntegration.IsPresent +
    [int]$Native720p.IsPresent + [int]$Native720pOwnership.IsPresent +
    [int]$NontailVisibility.IsPresent + [int]$ColdIsolation.IsPresent + [int]$DualDvpService.IsPresent -gt 1) {
    throw 'Select one regression scope.'
}
$root = Split-Path $PSScriptRoot -Parent
$run = Join-Path $root "build_runs/$RunName"
$vsim = Join-Path $ModelsimBin 'vsim.exe'
$top = if ($DdrPattern) { 'ddr_hdmi_pattern_tb' } else { 'cam0_line_service_tb' }
$markers = if ($DdrPattern) {
    @('ddr_hdmi_pattern_admission', 'ddr_hdmi_full_pattern', 'ddr_pattern_minimum_full_id',
      'ddr_hdmi_pattern_same_parity_reuse', $top)
} else {
    @('cam0_concurrent_read_stall','cam0_delayed_tail_repeat','cam0_line_deadline_recovery', $top)
}
$scope = if ($DdrPattern) {
    'Three 720p RGB565 frames through S3/S4 and SDR launch, with same-parity reuse of slot 0 and a held stale tail. Also 16x1 full frame-ID tags. Scripted native responses and synthetic fence; no physical DDR or HDMI proof.'
} else {
    '1280x8, synthetic DVP, scripted native responses and synthetic drain. Not a hardware fence or a worst-case bound.'
}
$tops = @($top)
$specPath = 'project/video_core.json'
$benches = @('sim/dual_camera_video_core_tb.v')
if ($DualDvpService) {
    $top = 'dual_dvp_service_tb'
    $tops = @($top)
    $benches = @('sim/dual_dvp_service_tb.sv')
    $markers = $tops
    $scope = 'Two independent 256x8 synthetic DVP clocks through event FIFOs, frame storage and scanout; two start offsets and a bounded native pause. No PHY, board or worst-case proof.'
}
if ($SessionIntegration -or $Native720p -or $Native720pOwnership) {
    $top = 'cam0_ddr_video_tb'
    $tops = @('ddr_session_guard_tb', 'cam0_ddr_capture_tb', $top, 'cam0_ddr_pattern_link_tb',
              'cam0_ddr_native_watchdog_tb')
    $specPath = 'project/cam0_ddr_video.json'
    $benches = @('sim/ddr_session_guard_tb.sv','sim/cam0_ddr_capture_tb.sv','sim/cam0_ddr_video_tb.sv')
    $markers = $tops + @('cam0_ddr_bad_frame_old_repeat','cam0_ddr_stop_old_response_new_epoch',
                         'cam0_ddr_native_fault_isolation','cam0_ddr_pclk_loss_recovery',
                         'cam0_ddr_frame_timeout','cam0_ddr_camera_config_loss','cam0_ddr_pattern_fenced_switch',
                         'cam0_ddr_sdr_stop_revocation','cam0_ddr_native_progress_timeout',
                         'cam0_ddr_native_aw_timeout','cam0_ddr_native_w_timeout','cam0_ddr_native_ar_timeout',
                         'ddr_session_guard_proof_during_raw_loss')
    $scope = '256x4 DVP/pattern-to-SDR, session and source-loss recovery. Scripted PHY port, clear proof and visibility fence; no physical timing or board proof.'
    if ($Native720p) {
        $top = 'cam0_ddr_full_frame_tb'
        $tops = @($top)
        $benches = @('sim/cam0_ddr_video_tb.sv')
        $markers = $tops + 'cam0_ddr_native_dimensions'
        $scope = 'One 1280x720 synthetic DVP frame through the new CAM0 shell, with all served pixels verified at SDR launch. Scripted PHY port, clear proof and fence.'
    }
    if ($Native720pOwnership) {
        $top = 'cam0_ddr_slot_reuse_tb'
        $tops = @($top)
        $benches = @('sim/cam0_ddr_video_tb.sv')
        $markers = $tops + @('cam0_ddr_reuse_distinct_full_frames_and_old_repeat',
                              'cam0_ddr_reuse_reject_stale_slot_epoch_and_undrained')
        $scope = 'Three distinct synthetic 1280x720 DVP frames reuse CAM0 slots 0,1,0; stale fences, ownership and four full SDR scans. Scripted memory and fence, not a physical write visibility proof.'
    }
}
if ($ColdIsolation) {
    $top = 'cam0_ddr_cold_isolation_tb'
    $tops = @($top, 'cam0_ddr_cold_full_frame_tb')
    $specPath = 'project/cam0_ddr_video.json'
    $benches = @('sim/cam0_ddr_cold_isolation_tb.sv', 'sim/cam0_ddr_video_tb.sv')
    $markers = $tops + @('cam0_cold_aw_held', 'cam0_cold_w_completed',
        'cam0_cold_ar_held', 'cam0_cold_r_clock_stop', 'cam0_cold_phy_loss_not_rearmed',
        'cam0_cold_unoffered_aw_blocked', 'cam0_cold_unoffered_ar_blocked',
        'cam0_cold_fence_offer_revoked', 'cam0_cold_fence_response_revoked',
        'cam0_ddr_native_dimensions')
    $scope = 'CAM0 cold isolation and one native 1280x720 DVP frame. A healthy peer can finish offered/in-flight native requests; no canceled session handshake resumes. Scripted proofs, no physical DDR or board proof.'
}
if ($NontailVisibility) {
    $top = 'cam0_ddr_nontail_visibility_tb'
    $tops = @($top)
    $specPath = 'project/cam0_ddr_video.json'
    $benches = @('sim/cam0_ddr_video_tb.sv')
    $markers = $tops + @('cam0_ddr_tail_readback_not_full_visibility',
                         'cam0_ddr_nontail_pending_old_repeat_and_no_reuse',
                         'cam0_ddr_nontail_fenced_full_slot_scan')
    $scope = '256x4 DVP and S3/S4, with synthetic HMIC storage and independent model-port probes. Withhold one non-tail burst after native write acceptance, check tail-new/non-tail-old, then require matching full-slot visibility evidence before vertical-blank switch. Not a physical HMIC ordering or board proof.'
}
$files = [System.Collections.Generic.List[object]]::new()
function Snapshot([string]$Rel, [string]$Source = (Join-Path $root $Rel)) {
    $dest = Join-Path $run $Rel
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent)
    Copy-Item -LiteralPath $Source -Destination $dest
    $hash = (Get-FileHash -LiteralPath $dest).Hash
    if ($hash -ne (Get-FileHash -LiteralPath $Source).Hash) { throw "Snapshot mismatch: $Rel" }
    $files.Add(@{path=$Rel; sha256=$hash})
}
$null = New-Item -ItemType Directory -Path $run
$passed = $false
$failure = $null
$exitCode = $null
try {
    Snapshot 'scripts/check_cam0_line_service.ps1'
    Snapshot $specPath
    $spec = Get-Content -LiteralPath (Join-Path $run $specPath) -Raw | ConvertFrom-Json
    $sources = @($spec.sources)
    if ($DdrPattern) { $sources += @('rtl/diagnostics/ddr_test_pattern_source.v','rtl/display/hdmi_sdr_launch.v') }
    if ($DualDvpService) { $sources += 'rtl/capture/cam0_ddr_capture.v' }
    foreach ($path in $sources) { Snapshot $path }
    foreach ($path in $benches) { Snapshot $path }
    Snapshot 'vendor/event_fifo/GTP_DRM18K.v'
    foreach ($name in @('GTP_GRS','GTP_BUF','GTP_INV')) {
        Snapshot "vendor/functional/$name.v" (Join-Path $PdsHome "arch/vendor/pango/verilog/simulation/$name.v")
    }
    Snapshot 'simulator/default.ini' (Join-Path $ModelsimBin '../modelsim.ini')
    Copy-Item -LiteralPath (Join-Path $run 'simulator/default.ini') -Destination (Join-Path $run 'modelsim.ini')
    (Get-Item -LiteralPath (Join-Path $run 'modelsim.ini')).IsReadOnly = $false
    $actions = 'onerror {quit -code 1}; vlib work; vlib usim; vmap work work; vmap usim usim; ' +
        'vlog -work usim vendor/functional/GTP_GRS.v vendor/functional/GTP_BUF.v vendor/functional/GTP_INV.v vendor/event_fifo/GTP_DRM18K.v; ' +
        "vlog -sv -work work $($sources -join ' ') $($benches -join ' '); "
    $actions += ($tops | ForEach-Object {
        "vsim -voptargs=+acc -onfinish stop -L work -L usim work.$_; run -all; quit -sim; "
    }) -join ''
    $actions += 'quit -code 0'
    $macro = Join-Path $run 'line_service.do'
    $actions.Replace('; ', "`n") | Set-Content -LiteralPath $macro -Encoding ascii
    $files.Add(@{path='line_service.do'; sha256=(Get-FileHash $macro).Hash})
    $arguments = @('-c','-l','modelsim.log','-do','line_service.do')
    @{inputs=$files; simulator=$vsim; simulator_sha256=(Get-FileHash $vsim).Hash; arguments=$arguments} |
        ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8
    foreach ($name in @('LM_LICENSE_FILE','MGLS_LICENSE_FILE')) {
        $value = [Environment]::GetEnvironmentVariable($name,'User')
        if (!$value) { $value = [Environment]::GetEnvironmentVariable($name,'Machine') }
        if ($value) { [Environment]::SetEnvironmentVariable($name,$value,'Process') }
    }
    Push-Location $run
    try {
        & $vsim @arguments
        $exitCode = $LASTEXITCODE
    } finally { Pop-Location }
    $log = Get-Content -LiteralPath (Join-Path $run 'modelsim.log') -Raw
    if ($exitCode -ne 0 -or $log -match '(?im)^\s*(?:#\s*)?\*\* (Error|Warning|Fatal)' -or
        $log -notmatch '(?m)Errors: 0, Warnings: 0\s*$' -or $log -match 'Errors: [1-9]|Warnings: [1-9]') {
        throw 'ModelSim failed or reported warnings'
    }
    foreach ($marker in $markers) {
        if ($log -notmatch "(?m)^# PASS $marker\s*$") { throw "Missing PASS: $marker" }
    }
    if ($DualDvpService -and
        ([regex]::Matches($log, '(?m)^# DVP_SERVICE ').Count -ne 4 -or
         [regex]::Matches($log, '(?m)^# DVP_PAUSE ').Count -ne 2)) {
        throw 'Missing dual DVP phase evidence'
    }
    foreach ($file in $files) {
        if ((Get-FileHash (Join-Path $run $file.path)).Hash -ne $file.sha256) { throw "Changed: $($file.path)" }
    }
    $passed = $true
} catch { $failure = $_.Exception.Message }
finally {
    @{passed=$passed; failure=$failure; modelsim_exit_code=$exitCode; top=$top; tops=$tops
      scope=$scope
      board_validation='NOT_RUN'; bitstream_generated=$false; ddr_phy_simulation='NOT_RUN'} |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'modelsim_result.json') -Encoding utf8
}
if (!$passed) { throw $failure }
