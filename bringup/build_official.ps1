param(
    [Parameter(Mandatory=$true,ParameterSetName='Camera')][ValidateSet('0','1')][string]$Camera,
    [Parameter(Mandatory=$true,ParameterSetName='Display')][switch]$Hdmi720,
    [Parameter(ParameterSetName='Display')][switch]$HdmiTest1,
    [Parameter(ParameterSetName='Display')][switch]$HdmiTest2,
    [Parameter(ParameterSetName='Display')][switch]$HdmiTest6,
    [Parameter(Mandatory=$true,ParameterSetName='Preview')][ValidateSet('B','C','D')][string]$Preview,
    [Parameter(ParameterSetName='Preview')][switch]$DetailedTiming,
    [Parameter(ParameterSetName='Preview')][switch]$PreviewIoCapture,
    [Parameter(ParameterSetName='Preview')][switch]$PreviewCdcTrial,
    [Parameter(ParameterSetName='Preview')][switch]$PreviewSensorColorBar,
    [Parameter(ParameterSetName='Preview')][switch]$PreviewRuntimeBars,
    [Parameter(ParameterSetName='Preview')][switch]$PreviewPageCheck,
    [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [Parameter(ParameterSetName='Camera')][ValidateSet('Reference','Single','Audit')][string]$Mode='Audit',
    [Parameter(ParameterSetName='Camera')][switch]$OfficeWb,
    [Parameter(ParameterSetName='Camera')][switch]$LimitGain,
    [Parameter(ParameterSetName='Camera')][switch]$AlignDvp,
    [Parameter(ParameterSetName='Camera')][switch]$Cam0DvpOnly,
    [Parameter(ParameterSetName='Camera')][switch]$Cam0WrVsyncAlign,
    [Parameter(ParameterSetName='Camera')][switch]$SyncScanStart,
    [Parameter(ParameterSetName='Camera')][switch]$Cam0ReadLineOwner,
    [Parameter(ParameterSetName='Camera')][switch]$Cam0RowDeadline,
    [Parameter(ParameterSetName='Camera')][switch]$Cam0WriteRows,
    [Parameter(ParameterSetName='Camera')][switch]$DdrLocalReset,
    [Parameter(ParameterSetName='Camera')][switch]$TxReset,
    [Parameter(ParameterSetName='Camera')][switch]$TxSync,
    [Parameter(ParameterSetName='Camera')][switch]$WriteSession,
    [Parameter(ParameterSetName='Camera')][switch]$CompleteWriteLine,
    [Parameter(ParameterSetName='Camera')][ValidateSet('Rising','Falling')][string]$HdmiEdge,
    [Parameter(ParameterSetName='Camera')][ValidateSet(100,150,200)][int]$TreeHoldPs,
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [string]$ModelsimBin = 'D:/Modelsim/win64'
)
$ErrorActionPreference = 'Stop'
if ($Cam0ReadLineOwner -and (!$Cam0DvpOnly -or !$SyncScanStart -or $DdrLocalReset -or $TreeHoldPs)) {
    throw 'The CAM0 read owner trial requires the original scan CDC profile, DDR reset and router settings'
}
if ($Cam0RowDeadline -and !$Cam0ReadLineOwner) { throw 'The row deadline requires the native CAM0 read owner' }
if ($Cam0WriteRows -and !$Cam0RowDeadline) { throw 'CAM0 tagged write rows require the R3 read path' }
if ($Cam0WrVsyncAlign -and !$Cam0DvpOnly) {
    throw 'CAM0 write VSYNC phase trial requires -Cam0DvpOnly'
}
if ($Cam0DvpOnly) {
    if ($Camera -ne '0' -or $Mode -ne 'Audit' -or $OfficeWb -or $LimitGain -or
        ($SyncScanStart -and !$Cam0WrVsyncAlign) -or
        ($DdrLocalReset -and !$SyncScanStart) -or
        ($TreeHoldPs -and (!$SyncScanStart -or $DdrLocalReset)) -or
        $TxReset -or $TxSync -or $WriteSession -or $CompleteWriteLine -or $HdmiEdge) {
        throw 'CAM0 requires the original Audit profile; route Hold trials require scan CDC without a DDR reset change'
    }
    $AlignDvp = $true
}
if ($SyncScanStart -and !$AlignDvp) { throw 'Scan start trial requires -AlignDvp' }
if ($DdrLocalReset -and !$AlignDvp) { throw 'DDR reference reset trial requires -AlignDvp' }
if ($TxReset -and !$DdrLocalReset) { throw 'Isolate DDR with -DdrLocalReset before changing TX reset' }
if ($TxSync -and !$TxReset) { throw 'TX synchronization requires -TxReset' }
if ($WriteSession -and !($SyncScanStart -and $DdrLocalReset)) { throw 'Write session requires -SyncScanStart and -DdrLocalReset' }
if ($CompleteWriteLine -and !$WriteSession) { throw 'Complete rows require -WriteSession' }
if ($HdmiEdge -and !$SyncScanStart) { throw 'HDMI launch trial requires -SyncScanStart' }
$iq = $OfficeWb -or $LimitGain -or $AlignDvp
if ($iq -and $Mode -ne 'Audit') { throw 'Image quality trials require Audit mode' }
if ($TreeHoldPs -and $Mode -ne 'Audit') { throw 'Route hold trials require Audit mode' }
if ($PreviewCdcTrial -and (!$Preview -or !$DetailedTiming -or $PreviewIoCapture)) {
    throw 'The CDC trial requires -Preview B, C or D with -DetailedTiming and without -PreviewIoCapture'
}
if ($PreviewSensorColorBar -and ($Preview -ne 'B' -or !$PreviewCdcTrial)) {
    throw 'TEST3 requires -Preview B -DetailedTiming -PreviewCdcTrial'
}
if ($PreviewRuntimeBars -and ($Preview -ne 'B' -or !$PreviewCdcTrial -or $PreviewSensorColorBar)) {
    throw 'Runtime comparison requires -Preview B -DetailedTiming -PreviewCdcTrial without -PreviewSensorColorBar'
}
if ($PreviewPageCheck -and !$PreviewRuntimeBars) {
    throw 'TEST5 requires -Preview B -DetailedTiming -PreviewCdcTrial -PreviewRuntimeBars'
}
if ($PSCmdlet.ParameterSetName -eq 'Display') {
    if (!$Hdmi720) { throw 'Expected -Hdmi720' }
    if (@($HdmiTest1,$HdmiTest2,$HdmiTest6).Where({ $_.IsPresent }).Count -gt 1) {
        throw 'Select only one HDMI diagnostic'
    }
    $Camera = '0' # HDMI-only uses the pristine demo subset, not any camera logic.
}
if ($Preview) { $Camera = '0' }
$src = Join-Path $PSScriptRoot "official_cam$Camera"
$config = Get-Content -LiteralPath (Join-Path $src 'import.json') -Raw | ConvertFrom-Json
$run = Join-Path (Split-Path $PSScriptRoot -Parent) "build_runs/$RunName"
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$ownerSim = if ($Cam0ReadLineOwner) { "${RunName}_sim" }
$writeRowsSim = if ($Cam0WriteRows) { "${RunName}_wr_sim" }
foreach ($sim in @($ownerSim,$writeRowsSim) | Where-Object { $_ }) {
    if (Test-Path -LiteralPath (Join-Path (Split-Path $run -Parent) $sim)) {
        throw "Refusing existing simulation run: $sim"
    }
}
if ($config.camera_id -ne [int]$Camera) { throw 'Camera mismatch' }
$projectName = "official_cam$Camera"
$extra = @{}
if ($iq) {
    $projectName = "iq_cam$Camera"
    if (!$Cam0DvpOnly) {
        $extra['camera_ov5640_profile.v'] = Join-Path $PSScriptRoot '../rtl/capture/camera_ov5640_profile.v'
        $extra['iq_demo_table.v'] = Join-Path $PSScriptRoot 'iq/iq_demo_table.v'
    }
    if ($AlignDvp) {
        $extra['iq_dvp_aligned.v'] = Join-Path $PSScriptRoot 'iq/iq_dvp_aligned.v'
        $extra['reset_sync.v'] = Join-Path $PSScriptRoot '../rtl/clock_reset/reset_sync.v'
        $extra['cdc_bit_sync.v'] = Join-Path $PSScriptRoot '../rtl/cdc/cdc_bit_sync.v'
    }
    if ($Cam0WrVsyncAlign) {
        $extra['iq_wr_vsync.v'] = Join-Path $PSScriptRoot 'iq/iq_wr_vsync.v'
    }
    if ($SyncScanStart) {
        $extra['iq_scan_start.v'] = Join-Path $PSScriptRoot 'iq/iq_scan_start.v'
        $eventsFile = if ($Cam0RowDeadline) { 'iq_read_row_cdc.v' } else { 'iq_read_events.v' }
        $extra[$eventsFile] = Join-Path $PSScriptRoot "iq/$eventsFile"
    }
    if ($Cam0ReadLineOwner) {
        $extra['iq_read_line_owner.v'] = Join-Path $PSScriptRoot 'iq/iq_read_line_owner.v'
    }
    if ($DdrLocalReset -or $Cam0WriteRows) {
        $extra['power_on_reset.v'] = Join-Path $PSScriptRoot '../rtl/clock_reset/power_on_reset.v'
    }
    if ($TxReset) {
        $extra['hdmi720_reset.v'] = Join-Path $PSScriptRoot 'hdmi720/hdmi720_reset.v'
    }
    if ($TxSync) {
        $extra['hdmi720_tx.v'] = Join-Path $PSScriptRoot 'hdmi720/hdmi720_tx.v'
    }
    if ($WriteSession -or $Cam0WriteRows) {
        $extra['iq_write_session.v'] = Join-Path $PSScriptRoot 'iq/iq_write_session.v'
    }
    if ($CompleteWriteLine -or $Cam0WriteRows) {
        $extra['iq_write_lines.v'] = Join-Path $PSScriptRoot 'iq/iq_write_lines.v'
    }
    if ($HdmiEdge) {
        $extra['receiver_model.fdc'] = Join-Path $PSScriptRoot 'hdmi720/receiver_model.fdc'
    }
    $config | Add-Member -NotePropertyName image_quality -NotePropertyValue ([ordered]@{
        office_wb=$OfficeWb.IsPresent;limit_gain=$LimitGain.IsPresent;camera_id=[int]$Camera
        align_dvp=$AlignDvp.IsPresent;sync_scan_start=$SyncScanStart.IsPresent
        ddr_local_reset=$DdrLocalReset.IsPresent
        tx_reset=$TxReset.IsPresent
        tx_sync=$TxSync.IsPresent
        write_session=$WriteSession.IsPresent
        complete_write_line=$CompleteWriteLine.IsPresent
        scan_stop_ack=$SyncScanStart.IsPresent
        local_read_reset=$SyncScanStart.IsPresent
        valid_read_done=$SyncScanStart.IsPresent
        count_prefetch_once=$SyncScanStart.IsPresent
        sync_read_events=($SyncScanStart.IsPresent -and !$Cam0RowDeadline)
        hdmi_launch_edge=$HdmiEdge
    })
    if ($Cam0DvpOnly) { $config.image_quality.dvp_only = $true }
    if ($Cam0WrVsyncAlign) { $config.image_quality.wr_vsync_align = $true }
    if ($Cam0ReadLineOwner) { $config.image_quality.read_line_owner = $true }
    if ($Cam0RowDeadline) { $config.image_quality.row_deadline = $true }
    if ($Cam0WriteRows) { $config.image_quality.cam0_write_rows = $true }
    # Stable compile order across pwsh processes for one-variable P&R trials.
    foreach ($key in ($extra.Keys | Sort-Object)) {
        $config.inputs += [pscustomobject]@{path=$key;sha256=(Get-FileHash -LiteralPath $extra[$key]).Hash}
        if ($key -like '*.v') { $config.sources += $key }
    }
}
if ($Hdmi720 -or $Preview) {
    $projectName = 'hdmi720'
    $config.camera_id = $null
    $config.top = 'hdmi720_top'
    $extra = @{
        'hdmi720_top.v' = Join-Path $PSScriptRoot 'hdmi720/hdmi720_top.v'
        'hdmi720_reset.v' = Join-Path $PSScriptRoot 'hdmi720/hdmi720_reset.v'
        'hdmi720_tx.v' = Join-Path $PSScriptRoot 'hdmi720/hdmi720_tx.v'
        'receiver_model.fdc' = Join-Path $PSScriptRoot 'hdmi720/receiver_model.fdc'
        'reset_sync.v' = Join-Path $PSScriptRoot '../rtl/clock_reset/reset_sync.v'
        'cdc_bit_sync.v' = Join-Path $PSScriptRoot '../rtl/cdc/cdc_bit_sync.v'
    }
    $config.sources = @('hdmi720_top.v','hdmi720_reset.v','hdmi720_tx.v','reset_sync.v','cdc_bit_sync.v',
        'source/rtl/pll/pll.idf','source/rtl/sync_vg.v','source/rtl/ms7210_ctl.v',
        'source/rtl/iic_dri.v')
    if ($HdmiTest1) {
        $projectName = 'hdmi_test1'
        $config.top = 'hdmi_test1_top'
        $extra.Remove('hdmi720_top.v')
        $extra['hdmi_test1_top.v'] = Join-Path $PSScriptRoot 'hdmi720/hdmi_test1_top.v'
        $config.sources[0] = 'hdmi_test1_top.v'
    }
    if ($HdmiTest2) {
        $projectName = 'hdmi_test2'
        $config.top = 'hdmi_test2_top'
        $config | Add-Member -NotePropertyName ram_diagnostic -NotePropertyValue ([ordered]@{
            frame='1280x720';sample='320x180';pages=2;write_clock='cfg_clk';read_clock='pix_clk';ddr=$false
        })
        $extra.Remove('hdmi720_top.v')
        $extra['hdmi_test2_top.v'] = Join-Path $PSScriptRoot 'hdmi720/hdmi_test2_top.v'
        $config.sources[0] = 'hdmi_test2_top.v'
    }
    if ($HdmiTest6) {
        $projectName = 'hdmi_test6'
        $config.top = 'hdmi_test6_top'
        $config | Add-Member -NotePropertyName color_diagnostic -NotePropertyValue ([ordered]@{
            mode='A';frame='1280x720';pattern='RGB888';camera=$false;ram=$false;ddr=$false
        })
        $extra.Remove('hdmi720_top.v')
        $extra['hdmi_test6_top.v'] = Join-Path $PSScriptRoot 'hdmi720/hdmi_test6_top.v'
        $config.sources[0] = 'hdmi_test6_top.v'
    }
    if ($HdmiTest2 -or $Preview) {
        $extra['preview_buffer.v'] = Join-Path $PSScriptRoot 'preview/preview_buffer.v'
        $extra['preview_bit_sync.v'] = Join-Path $PSScriptRoot 'preview/preview_bit_sync.v'
        $extra['ipml_sdpram_v1_13_event_fifo.v'] = Join-Path $PSScriptRoot '../vendor/event_fifo/ipml_sdpram_v1_13_event_fifo.v'
    }
    if ($Preview) {
        $projectName = 'cam0_preview'
        $config.camera_id = 0
        $config.top = 'preview_top'
        $config | Add-Member -NotePropertyName preview -NotePropertyValue ([ordered]@{
            variant=$Preview.ToUpperInvariant();office_wb=($Preview -ne 'B');limit_gain=($Preview -eq 'D')
            sensor_color_bar=$PreviewSensorColorBar.IsPresent
            runtime_color_bar=$PreviewRuntimeBars.IsPresent
            page_check=$PreviewPageCheck.IsPresent
            frame='1280x720';sample='320x180';ddr=$false;warm_start_assumption=$true
            io_capture_requested=$PreviewIoCapture.IsPresent
        })
        $extra.Remove('hdmi720_top.v')
        $config.sources = @($config.sources -ne 'hdmi720_top.v')
        $extra['preview_top.v'] = Join-Path $PSScriptRoot 'preview/preview_top.v'
        if ($PreviewCdcTrial) {
            $config.preview.cdc_trial_requested = $true
            $cdcFile = if ($PreviewRuntimeBars) { 'cdc_mode_switch.fdc' } else { 'cdc_trial.fdc' }
            $extra[$cdcFile] = Join-Path $PSScriptRoot "preview/$cdcFile"
        }
        if ($PreviewRuntimeBars) {
            $extra['preview_mode_switch.v'] = Join-Path $PSScriptRoot 'preview/preview_mode_switch.v'
        }
        if ($PreviewPageCheck) {
            foreach ($name in 'preview_page_check.v','preview_check_panel.v','cdc_page_check.fdc') {
                $extra[$name] = Join-Path $PSScriptRoot "preview/$name"
            }
        }
        $extra['power_on_reset.v'] = Join-Path $PSScriptRoot '../rtl/clock_reset/power_on_reset.v'
        foreach ($module in 'startup_ctrl','ov5640_init','ov5640_profile','sccb_master','dvp_rx') {
            $extra["camera_$module.v"] = Join-Path $PSScriptRoot "../rtl/capture/camera_$module.v"
        }
    }
    if ($HdmiTest2 -or $Preview) {
        $config.sources += @($extra.Keys | Where-Object { $_ -like '*.v' -and $_ -notin $config.sources } | Sort-Object)
    }
    $config.inputs = @($config.inputs | Where-Object {
        $_.path -in $config.sources -or $_.path -in @($config.constraint,'source/rtl/pll/pll.v')
    })
    foreach ($key in $extra.Keys) {
        $config.inputs += [pscustomobject]@{path=$key;sha256=(Get-FileHash -LiteralPath $extra[$key]).Hash}
    }
}
if ($config.top -notin @('hdmi_ddr_ov5640_top','hdmi720_top','hdmi_test1_top','hdmi_test2_top','hdmi_test6_top','preview_top')) { throw 'Unexpected top' }
$shell = Join-Path $PdsHome 'bin/pds_shell.exe'
$version = (& $shell -version 2>&1 | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $version -notmatch '2025\.2') { throw "Expected PDS 2025.2: $version" }
$null = New-Item -ItemType Directory -Path $run
foreach ($entry in $config.inputs) {
    $file = $entry.path
    if ($file -notmatch '^[a-zA-Z0-9_./]+$' -or $file -match '\.\.|^/') { throw "Bad path: $file" }
    $to = Join-Path $run $file
    $null = New-Item -ItemType Directory -Path (Split-Path $to -Parent) -Force
    $from = if ($extra.ContainsKey($file)) { $extra[$file] } else { Join-Path $src $file }
    [IO.File]::Copy($from,$to)
    if ((Get-FileHash -LiteralPath $to).Hash -ne $entry.sha256) { throw "Changed source: $file" }
}
if ($iq) {
    # Preserve both imported files. Only the selected instance uses the
    # shared profile; do not change the legacy bus driver or clock topology.
    $encoding = [Text.Encoding]::GetEncoding(28591)
    $top = 'source/rtl/hdmi_ddr_ov5640_top.v'
    $rom = 'source/rtl/reg_config.v'
    $code = [IO.File]::ReadAllText((Join-Path $run $top),$encoding)
    $instance = [int]$Camera + 1
    $pattern = "(?m)^([ `t]+)reg_config([ `t]+coms${instance}_reg_config\()"
    if ([regex]::Matches($code,$pattern).Count -ne 1 -or
        $code -cnotmatch ('(?m)^`define CMOS_' + $instance + '\b') -or
        (Get-FileHash -LiteralPath (Join-Path $run $rom)).Hash -ne
          '3FB595D4000AAAAEDF9261551613C7C35D79DD5DB69E174EF901EA8C9F1A9469') {
        throw 'Unexpected camera selector or demo table revision'
    }
    if (!$Cam0DvpOnly) { $code = $code -creplace $pattern,'${1}iq_reg_config${2}' }
    if ($AlignDvp) {
        $dvpPattern = "(?m)^([ `t]+)cmos_8_16bit([ `t]+cmos${instance}_8_16bit\()"
        $donePattern = "\.rst_n\s*\((cmos_init_done\[$Camera\])\)"
        if ([regex]::Matches($code,$dvpPattern).Count -ne 1 -or
            [regex]::Matches($code,$donePattern).Count -ne 1 -or
            $code -cnotmatch '\.pll_lock\s*\(\s*locked\s*\)') { throw 'Unexpected DVP wiring' }
        $code = $code -creplace $dvpPattern,'${1}iq_dvp_aligned${2}'
        $code = $code -creplace $donePattern,'.config_done(${1}), .pll_locked(locked)'
    }
    if ($Cam0WrVsyncAlign) {
        $frame = 'source/rtl/fram_buf.v'
        $writer = 'source/rtl/wr_buf.v'
        $framePath = Join-Path $run $frame
        $writerPath = Join-Path $run $writer
        if ((Get-FileHash -LiteralPath $framePath).Hash -ne
            '0BDCD05FF538BB9C5D383F88C32062B1D2608A902E3343F9CB4743237D8EDBBC' -or
            (Get-FileHash -LiteralPath $writerPath).Hash -ne
            '2F17442E09C2FCD9FEEBAB9EB725D3A8DAEE99423121620C4513DB9437AF16D8') {
            throw 'Unexpected demo frame/write buffer revision'
        }
        $inst = '(?m)^    fram_buf fram_buf\('
        $vsPort = '\.wr_fsync\s*\(\s*vs_in_test\s*\),'
        $frameCode = [IO.File]::ReadAllText($framePath,$encoding)
        $wr = [IO.File]::ReadAllText($writerPath,$encoding)
        $vsDecl = '(?m)^([ \t]*input[ \t]+wr_fsync,)'
        $frameVsPort = '\.wr_fsync\s*\(\s*wr_fsync\s*\),'
        $wrEdge = '(~wr_fsync_1d\s*&\s*)wr_fsync\b'
        if ([regex]::Matches($code,$inst).Count -ne 1 -or
            [regex]::Matches($code,$vsPort).Count -ne 1 -or
            [regex]::Matches($frameCode,$vsDecl).Count -ne 1 -or
            [regex]::Matches($frameCode,$frameVsPort).Count -ne 1 -or
            [regex]::Matches($wr,$vsDecl).Count -ne 1 -or
            [regex]::Matches($wr,$wrEdge).Count -ne 2 -or
            [regex]::Matches($wr,'wr_fsync_1d <= wr_fsync;').Count -ne 1) {
            throw 'Unexpected demo VSYNC wiring'
        }
        # Only the /2 writer sees the aligned level. Leave the DDR-side
        # frame counter/interrupt source and all pin/clock constraints alone.
        $code = $code -creplace $inst,@'
    wire wr_vsync_pixel;
    iq_wr_vsync wr_vsync_align (
        .pclk(cmos1_pclk), .vs_pclk(cmos1_vsync_d0), .vs_wr(wr_vsync_pixel)
    );
    fram_buf fram_buf(
'@
        $code = $code -creplace $vsPort,'.wr_fsync_pixel(wr_vsync_pixel), .wr_fsync(vs_in_test),'
        $frameCode = $frameCode -creplace $vsDecl,'${1} input wire wr_fsync_pixel,'
        $frameCode = $frameCode -creplace $frameVsPort,'.wr_fsync_pixel(wr_fsync_pixel), .wr_fsync(wr_fsync),'
        $wr = $wr -creplace $vsDecl,'${1} input wire wr_fsync_pixel,'
        $wr = $wr -creplace $wrEdge,'${1}wr_fsync_pixel'
        $wr = $wr.Replace('wr_fsync_1d <= wr_fsync;','wr_fsync_1d <= wr_fsync_pixel;')
        if (!$Cam0WriteRows) {
            $derivedWriter = Join-Path $run 'iq_wr_buf.v'
            [IO.File]::WriteAllText($derivedWriter,$wr,$encoding)
            $config.sources = @($config.sources | ForEach-Object { if ($_ -eq $writer) {'iq_wr_buf.v'} else {$_} })
            $config.inputs += [pscustomobject]@{
                path='iq_wr_buf.v';sha256=(Get-FileHash -LiteralPath $derivedWriter).Hash;derived_from=$writer
            }
        }
    }
    if ($SyncScanStart) {
        # Expose only the demo's DDR-domain interrupt. Its original sticky
        # init_done cannot be rearmed on loss of DDR readiness.
        $frame = 'source/rtl/fram_buf.v'
        $framePath = Join-Path $run $frame
        $framePort = 'output reg                    init_done=0,'
        $inst = '(?m)^    fram_buf fram_buf\('
        $startPort = '\.init_done\s*\(\s*init_done\s*\)'
        $rasterPort = '\.rstn\s*\(\s*init_done\s*\)'
        if ((Get-FileHash -LiteralPath $framePath).Hash -ne
              '0BDCD05FF538BB9C5D383F88C32062B1D2608A902E3343F9CB4743237D8EDBBC' -or
            [regex]::Matches($code,$inst).Count -ne 1 -or
            [regex]::Matches($code,$startPort).Count -ne 1 -or
            [regex]::Matches($code,$rasterPort).Count -ne 1) { throw 'Unexpected demo scan wiring' }
        if (!$Cam0WrVsyncAlign) { $frameCode = [IO.File]::ReadAllText($framePath,$encoding) }
        if (!$frameCode.Contains($framePort)) { throw 'Unexpected frame port' }
        $frameCode = $frameCode.Replace($framePort,"$framePort`n    output wire frame_wirq, input wire read_enable, input wire pixel_ram_ready,")
        $frameCode = $frameCode -creplace '\.init_done\s*\(\s*init_done\s*\)', '.pixel_ram_ready(pixel_ram_ready), .read_session(read_enable)'
        $readCmd = '\.rd_cmd_en\s*\(\s*rd_cmd_en\s*\)'
        if ([regex]::Matches($frameCode,$readCmd).Count -ne 1) { throw 'Unexpected DDR read command' }
        $frameCode = $frameCode -creplace $readCmd,'.rd_cmd_en(read_enable && rd_cmd_en)'
        # Remove the second, independent sampling of DFI ready in the read
        # buffer. Only the read port uses the acknowledged pixel-domain level.
        $reader = 'source/rtl/rd_buf.v'
        $readerPath = Join-Path $run $reader
        if ((Get-FileHash -LiteralPath $readerPath).Hash -ne
              'E211CB731DE0D433A2D79A919CF45FCE47A5828C7E84191D6F5543909B6CEDC4') {
            throw 'Unexpected demo read buffer revision'
        }
        $readCode = [IO.File]::ReadAllText($readerPath,$encoding)
        $readCode = $readCode -creplace '\binit_done\b','pixel_ram_ready, input wire read_session'
        $readCode = $readCode -creplace '(?m)^[ \t]*(reg +ddr_rstn_1d,ddr_rstn_2d|ddr_rstn_[12]d <= \w+);[ \t]*\r?\n',''
        $readCode = $readCode.Replace('~ddr_rstn_2d','~pixel_ram_ready').
            Replace('rd_en_1d <= rd_en;', 'rd_en_1d <= pixel_ram_ready && rd_en;').
            Replace('rd_en_2d <= rd_en_1d;', 'rd_en_2d <= pixel_ram_ready && rd_en_1d;')
        if ($readCode.Contains('ddr_rstn_') -or !$readCode.Contains('~pixel_ram_ready') -or
            !$frameCode.Contains('.pixel_ram_ready(pixel_ram_ready)')) { throw 'Read buffer reset binding failed' }
        $events = '(?s)reg +wr_fsync_1d,wr_fsync_2d,wr_fsync_3d;.*?assign wr_rst = ~wr_fsync_3d && wr_fsync_2d;'
        if ([regex]::Matches($readCode,$events).Count -ne 1) { throw 'Unexpected read event logic' }
        $eventBlock = if ($Cam0RowDeadline) {
@'
wire wr_rst, wr_trig, row_visible;
    iq_read_row_cdc #(.HEIGHT(V_NUM)) prefetch (
        .pixel_clk(vout_clk), .scan_active(scan_active),
        .vs_pix(rd_fsync), .de_re_pix(rd_en), .row_visible(row_visible), .deadline_missed(),
        .core_clk(ddr_clk), .read_session(read_session), .line_done(line_done),
        .read_admit(read_admit), .frame_start(wr_rst), .line_request(wr_trig), .deadline_fault_core()
    );
'@
        } else {
@'
wire wr_rst, wr_trig;
    iq_read_events #(.HEIGHT(V_NUM)) prefetch (
        .core_clk(ddr_clk), .read_enable(read_session),
        .vs_pix(rd_fsync), .de_re_pix(rd_en),
        .frame_start(wr_rst), .line_request(wr_trig)
    );
'@
        }
        $readCode = $readCode -creplace $events,$eventBlock
        if ($Cam0ReadLineOwner) {
            # The demo write controller and pixel/RAM datapath stay in place.
            # Only the native read bus and the DDR-side RAM write port change owner.
            $readerPorts = '(?s)\boutput\s+ddr_rreq\s*,.*?input\s+ddr_rdone\s*,'
            $readerState = '(?s)\breg \[FRAME_CNT_WIDTH.*?(?=    rd_fram_buf rd_fram_buf)'
            $ramWrite = '\.wr_addr\s*\(\s*wr_addr\s*\)'
            $frameSignals = '(?s)\bwire\s+rd_cmd_en\s*;.*?(?=wire\s+ddr_wr_bac;)'
            $readerBinding = '(?s)\.ddr_rreq\s*\(\s*rd_cmd_en\s*\).*?(?=\r?\n[ \t]*\);)'
            $oldLineBus = '(?s)\.rd_cmd_en\(read_enable && rd_cmd_en\).*?(?=// write channel)'
            $oldDdrBus = '(?s)(?<=// read channel)\s*\.axi_araddr.*?(?=\r?\n[ \t]*\);)'
            foreach ($pattern in $readerPorts,$readerState,$ramWrite) {
                if ([regex]::Matches($readCode,$pattern).Count -ne 1) { throw "Unexpected owned read RAM: $pattern" }
            }
            foreach ($pattern in $frameSignals,$readerBinding,$oldLineBus,$oldDdrBus) {
                if ([regex]::Matches($frameCode,$pattern).Count -ne 1) { throw "Unexpected owned read bus: $pattern" }
            }
            $readCode = $readCode -creplace $readerPorts,@'
output wire ddr_rreq,
    output wire [LEN_WIDTH-1:0] ddr_rd_len,
    output wire frame_start,
    input wire [8:0] ram_wr_addr,
'@
            $readCode = $readCode -creplace $readerState,@'
assign frame_start = wr_rst;
    assign ddr_rreq = wr_trig;
    assign ddr_rd_len = RD_LINE_NUM;
    reg [11:0] rd_addr;
    wire [RAM_WIDTH-1:0] rd_data;

'@
            $readCode = $readCode -creplace $ramWrite,'.wr_addr(ram_wr_addr)'
            $frameCode = $frameCode -creplace $frameSignals,@'
wire rd_cmd_en, rd_cmd_done, read_line_request, read_frame_start, read_en;
    wire [CTRL_ADDR_WIDTH-1:0] rd_cmd_addr;
    wire [LEN_WIDTH-1:0] rd_cmd_len;
    wire [8:0] read_ram_addr;

'@
            $frameCode = $frameCode -creplace $readerBinding,@'
.ddr_rreq(read_line_request), .ddr_rd_len(rd_cmd_len), .frame_start(read_frame_start),
        .ram_wr_addr(read_ram_addr), .ddr_rdata(axi_rdata), .ddr_rdata_en(read_en)
'@
            $frameCode = $frameCode -creplace $oldLineBus,@'
.rd_cmd_en(1'b0), .rd_cmd_addr({CTRL_ADDR_WIDTH{1'b0}}), .rd_cmd_len(32'd0),
        .rd_cmd_ready(), .rd_cmd_done(), .read_ready(1'b0), .read_rdata(), .read_en(),

'@
            $frameCode = $frameCode -creplace $oldDdrBus,@'

        .axi_araddr(), .axi_arid(), .axi_arlen(), .axi_arsize(), .axi_arburst(),
        .axi_arvalid(), .axi_arready(1'b0), .axi_rready(),
        .axi_rdata(axi_rdata), .axi_rvalid(1'b0), .axi_rlast(1'b0), .axi_rid(4'd0), .axi_rresp(2'd0)
'@
            $frameCode = $frameCode -creplace '(?m)^endmodule\b',@'
    iq_read_line_owner #(.ADDR_WIDTH(CTRL_ADDR_WIDTH), .LINE_ADDR_WIDTH(LINE_ADDR_WIDTH)) read_owner (
        .clk(ddr_clk), .read_enable(read_enable),
        .frame_start(read_frame_start), .line_request(read_line_request),
        .axi_arready(axi_arready), .axi_arvalid(axi_arvalid), .axi_araddr(axi_araddr),
        .axi_rvalid(axi_rvalid), .axi_rlast(axi_rlast), .axi_rid(axi_rid),
        .ram_wr_addr(read_ram_addr), .ram_wr_en(read_en),
        .line_accept(rd_cmd_en), .line_addr(rd_cmd_addr), .line_done(rd_cmd_done),
        .protocol_fault(), .queue_overrun()
    );
    // Match the demo HMIC command encoding; this is not a full AXI master.
    assign axi_arlen = 4'd15;
    assign axi_arid = 4'd0;
    assign axi_arsize = 3'b110;
    assign axi_arburst = 2'b01;
    assign axi_rready = 1'b1;
endmodule
'@
        }
        if ($Cam0RowDeadline) {
            $readCode = $readCode.Replace('input wire read_session,',
                'input wire read_session, input wire scan_active, input wire line_done, output wire read_admit,').
                Replace('assign vout_data = read_data;', "assign vout_data = row_visible ? read_data : {PIX_WIDTH{1'b0}};")
            $frameCode = $frameCode.Replace('input wire pixel_ram_ready,',
                'input wire pixel_ram_ready, input wire scan_active,').
                Replace('wire [8:0] read_ram_addr;', "wire [8:0] read_ram_addr;`n    wire read_row_admit;").
                Replace('.read_session(read_enable)',
                '.read_session(read_enable), .scan_active(scan_active), .line_done(rd_cmd_done), .read_admit(read_row_admit)').
                Replace('.clk(ddr_clk), .read_enable(read_enable),', '.clk(ddr_clk), .read_enable(read_row_admit),')
            if (!$readCode.Contains('assign vout_data = row_visible ? read_data') -or
                !$readCode.Contains('input wire scan_active, input wire line_done, output wire read_admit') -or
                !$frameCode.Contains('input wire scan_active,') -or
                !$frameCode.Contains('.read_session(read_enable), .scan_active(scan_active), .line_done(rd_cmd_done)') -or
                !$frameCode.Contains('.clk(ddr_clk), .read_enable(read_row_admit),')) {
                throw 'Unexpected row deadline binding'
            }
        }
        $derivedReader = Join-Path $run 'iq_rd_buf.v'
        [IO.File]::WriteAllText($derivedReader,$readCode,$encoding)
        $config.sources = @($config.sources | ForEach-Object { if ($_ -eq $reader) {'iq_rd_buf.v'} else {$_} })
        $config.inputs += [pscustomobject]@{
            path='iq_rd_buf.v';sha256=(Get-FileHash -LiteralPath $derivedReader).Hash;derived_from=$reader
        }
        # The demo's return path drives read_en from RVALID, with RREADY tied high.
        # Counting 79 beats does not complete an 80-beat line until beat 80 arrives.
        $cmd = 'source/rtl/wr_cmd_trans.v'
        $cmdPath = Join-Path $run $cmd
        $cmdCode = [IO.File]::ReadAllText($cmdPath,$encoding)
        $lastBeat = "if\(rd_data_cnt == rd_trans_len - 1'b1\)(?=\s+rd_cmd_done <= 1'd1;)"
        if ((Get-FileHash -LiteralPath $cmdPath).Hash -ne
              'CCAA77338301EF6416F48B7AACDD6881BF5E8970D1E0575C41E45B79F826CA86' -or
            [regex]::Matches($cmdCode,$lastBeat).Count -ne 1) { throw 'Unexpected demo read completion' }
        $cmdCode = $cmdCode -creplace $lastBeat,"if(read_en && rd_data_cnt == rd_trans_len - 1'b1)"
        $derivedCmd = Join-Path $run 'iq_wr_cmd_trans.v'
        [IO.File]::WriteAllText($derivedCmd,$cmdCode,$encoding)
        $config.sources = @($config.sources | ForEach-Object { if ($_ -eq $cmd) {'iq_wr_cmd_trans.v'} else {$_} })
        $config.inputs += [pscustomobject]@{
            path='iq_wr_cmd_trans.v';sha256=(Get-FileHash -LiteralPath $derivedCmd).Hash;derived_from=$cmd
        }
        $scan = @'
    wire scan_frame_irq, scan_enable, read_enable, pixel_ram_ready;
    iq_scan_start scan_start (
        .ddr_clk(core_clk), .pix_clk(pix_clk), .pll_locked(locked),
        .read_enable(read_enable), .pixel_ram_ready(pixel_ram_ready),
        .ddr_ready(ddr_init_done), .frame_wirq(scan_frame_irq), .scan_enable(scan_enable)
    );
    fram_buf fram_buf(
'@
        $code = $code -creplace $inst,$scan
        $startBinding = '.init_done(), .frame_wirq(scan_frame_irq), .read_enable(read_enable), .pixel_ram_ready(pixel_ram_ready)'
        if ($Cam0RowDeadline) { $startBinding += ', .scan_active(scan_enable)' }
        $code = $code -creplace $startPort,$startBinding
        $code = $code -creplace $rasterPort,'.rstn(scan_enable)'
    }
    if ($Cam0WrVsyncAlign -or $SyncScanStart) {
        $derivedFrame = Join-Path $run 'iq_fram_buf.v'
        [IO.File]::WriteAllText($derivedFrame,$frameCode,$encoding)
        $config.sources = @($config.sources | ForEach-Object { if ($_ -eq $frame) {'iq_fram_buf.v'} else {$_} })
        $config.inputs += [pscustomobject]@{
            path='iq_fram_buf.v';sha256=(Get-FileHash -LiteralPath $derivedFrame).Hash;derived_from=$frame
        }
    }
    if ($WriteSession -or $Cam0WriteRows) {
        $writer = 'source/rtl/wr_buf.v'
        $writerPath = Join-Path $run $writer
        if ((Get-FileHash -LiteralPath $writerPath).Hash -ne
            '2F17442E09C2FCD9FEEBAB9EB725D3A8DAEE99423121620C4513DB9437AF16D8') {
            throw 'Unexpected demo write buffer revision'
        }
        if (!$Cam0WriteRows) { $wr = [IO.File]::ReadAllText($writerPath,$encoding) }
        $wr = $wr -creplace '(?s)reg +wr_fsync_1d;.*?assign rd_rst = [^;]+;',@'
wire live_core, frame_core, live_wr, frame_wr, wr_enable;
    wire wr_rst = !live_wr || frame_wr;
    wire rd_rst = !live_core || frame_core;
    wire frame_allowed;
    reg wr_en_1d;
    always @(posedge wr_clk) wr_en_1d <= wr_en;
    iq_write_session link (
        .wr_clk(wr_clk), .ddr_clk(ddr_clk), .ddr_ready(ddr_rstn), .vs_wr(wr_fsync),
        .frame_allowed(frame_allowed),
        .live_wr(live_wr), .armed_wr(wr_enable), .frame_wr(frame_wr),
        .live_core(live_core), .frame_core(frame_core)
    );
'@
        $wr = $wr.Replace('~ddr_rstn_2d','~live_wr').
            Replace('~rd_fsync_3d && rd_fsync_2d','frame_core').
            Replace('assign ddr_wreq =ddr_wr_req;', 'assign ddr_wreq = live_core && ddr_wr_req;').
            Replace('assign rd_trig = ~rd_pulse_3d', 'assign rd_trig = live_core && ~rd_pulse_3d').
            Replace('ddr_wr_req_1d <= ddr_wr_req;', 'ddr_wr_req_1d <= live_core && ddr_wr_req;')
        $wr = $wr -creplace '\.wr_en\s*\(\s*write_en\s*\)', '.wr_en(write_en && wr_enable && !wr_rst)'
        $wr = $wr -creplace 'if\(rd_trig\)(?=\s+ddr_wr_req <=)', "if(!live_core) ddr_wr_req <= 0;`n        else if(rd_trig)"
        $wr = $wr -creplace '(?s)reg wirq_en=0;.*?assign ddr_wdata =',@'
reg seen_frame, frame_irq;
    always @(posedge ddr_clk) begin
        if (!live_core) seen_frame <= 0;
        else if (frame_core) seen_frame <= 1;
        frame_irq <= seen_frame && frame_core;
    end
    assign ddr_wdata =
'@
        $wr = $wr.Replace('wirq_en && rd_fsync_3d','live_core && frame_irq')
        if ($CompleteWriteLine -or $Cam0WriteRows) {
            $wr = $wr -creplace '(?s)reg wr_en_1d;.*?wr_en_1d <= wr_en;', ''
            $wr = $wr -creplace '(?s)// wr_addr control.*?(?=reg  \[8:0\] rd_addr=0;)', @'
wire [11:0] wr_addr;
    wire [31:0] write_data;
    wire write_en, rd_trig;
    iq_write_lines #(.WIDTH(H_NUM), .HEIGHT(V_NUM)) lines (
        .wr_clk(wr_clk), .live_wr(live_wr), .frame_wr(frame_wr), .armed_wr(wr_enable),
        .wr_en(wr_en), .wr_data(wr_data), .frame_allowed(frame_allowed),
        .wr_addr(wr_addr), .write_data(write_data), .write_en(write_en),
        .ddr_clk(ddr_clk), .live_core(live_core), .ddr_wdone(ddr_wdone), .rd_trig(rd_trig), .rd_first()
    );

'@
            $wr = $wr -creplace '(?s)reg rd_pulse_1d,.*?assign rd_trig = [^;]+;', ''
            if ($wr -match 'rd_pulse|x_cnt|wr_en_1d' -or !$wr.Contains('iq_write_lines #') -or
                !$wr.Contains('wr_fram_buf wr_fram_buf')) { throw 'Unexpected complete-row wiring' }
        } else {
            $wr = $wr.Replace('wire frame_allowed;', "wire frame_allowed = 1'b1;")
        }
        if ($wr -match 'rd_fsync_|wr_fsync_[123]d|ddr_rstn_[12]d|wirq_en' -or !$wr.Contains('if(!live_core) ddr_wr_req') -or
            !$wr.Contains('iq_write_session link') -or !$wr.Contains('.wr_en(write_en && wr_enable && !wr_rst)')) {
            throw 'Unexpected writer session wiring'
        }
        if ($Cam0WriteRows) {
            # The first completed row starts the legacy DDR write address.
            # This keeps VS and the write request from racing across two CDCs.
            $wr = $wr.Replace('.vs_wr(wr_fsync)', '.vs_wr(wr_fsync_pixel)').
                Replace('.live_core(live_core), .frame_core(frame_core)', '.live_core(live_core), .frame_core()').
                Replace('iq_write_lines #(.WIDTH(H_NUM), .HEIGHT(V_NUM))',
                    'iq_write_lines #(.WIDTH(H_NUM), .HEIGHT(V_NUM), .TAG_FIRST_ROW(1))').
                Replace('.rd_first()', '.rd_first(frame_core)').
                Replace('if(~ddr_rstn)', 'if(!live_core)').
                Replace("line_flag <= 1'b0;", 'line_flag <= frame_core;')
            if ([regex]::Matches($wr,'\bwr_fsync\b').Count -ne 1 -or
                !$wr.Contains('.vs_wr(wr_fsync_pixel)') -or !$wr.Contains('.rd_first(frame_core)') -or
                !$wr.Contains('line_flag <= frame_core;')) { throw 'Unexpected tagged write row wiring' }
        }
        $derivedWriter = Join-Path $run 'iq_wr_buf.v'
        [IO.File]::WriteAllText($derivedWriter,$wr,$encoding)
        $config.sources = @($config.sources | ForEach-Object { if ($_ -eq $writer) {'iq_wr_buf.v'} else {$_} })
        $config.inputs += [pscustomobject]@{
            path='iq_wr_buf.v';sha256=(Get-FileHash -LiteralPath $derivedWriter).Hash;derived_from=$writer
        }
    }
    if ($DdrLocalReset) {
        # Use the DDR-only baseline's reference-clock POR, not the HDMI reset decoder.
        $ddrPort = '(?m)^[ \t]*DDR3_50H\s+u_DDR3_50H\s*\(\s*\.ref_clk\s*\(\s*sys_clk\s*\)\s*,\s*\.resetn\s*\(\s*rstn_out\s*\)'
        if ([regex]::Matches($code,$ddrPort).Count -ne 1) { throw 'Unexpected DDR reset wiring' }
        $code = $code -creplace $ddrPort,@'
    wire ddr_ref_reset_n;
    power_on_reset ddr_ref_start (.clk(sys_clk), .reset_n(ddr_ref_reset_n));
    DDR3_50H u_DDR3_50H (
             .ref_clk(sys_clk),
             .resetn(ddr_ref_reset_n)
'@
    }
    if ($TxReset) {
        $counter = '(?m)^[ \t]*reg\s+\[15:0\]\s+rstn_1ms\s*;'
        $resetBlock = "(?s)always @\(posedge cfg_clk\)\s+begin\s+if\(!locked\)\s+rstn_1ms.*?assign rstn_out = \(rstn_1ms == 16'h2710\);"
        if ([regex]::Matches($code,$counter).Count -ne 1 -or
            [regex]::Matches($code,$resetBlock).Count -ne 1) { throw 'Unexpected demo TX reset' }
        $code = $code -creplace $counter,'    wire cfg_reset_n;'
        $code = $code -creplace $resetBlock,@'
hdmi720_reset tx_reset (
        .cfg_clk(cfg_clk), .locked(locked), .cfg_reset_n(cfg_reset_n), .rstn_out(rstn_out)
    );
'@
        if ($code.Contains('rstn_1ms')) { throw 'Residual legacy reset counter' }
    }
    if ($TxSync) {
        $legacy = '(?s)\bms72xx_ctl ms72xx_ctl\(.*?\);(?=\s*assign\s+hdmi_int_led\s*=\s*init_over_tx;)'
        if ([regex]::Matches($code,$legacy).Count -ne 1) { throw 'Unexpected TX configuration wrapper' }
        $code = $code -creplace $legacy,@'
wire init_over_tx;
    hdmi720_tx tx (
        .clk(cfg_clk), .rst_n(rstn_out), .scl(iic_tx_scl), .sda(iic_tx_sda),
        .init_over_tx(init_over_tx)
    );
'@
        $config.sources = @($config.sources | Where-Object {
            $_ -notin @('source/rtl/ms72xx_ctl.v','source/rtl/ms7200_ctl.v')
        })
    }
    if ($HdmiEdge) {
        # Keep the forwarded M22 clock and the read RAM timing unchanged.
        $tx = 'always@\(posedge pix_clk\) begin(?=\s+r_out<=\{o_rgb565)'
        if ([regex]::Matches($code,$tx).Count -ne 1) { throw 'Unexpected HDMI register group' }
        if ($HdmiEdge -eq 'Falling') { $code = $code -creplace $tx,'always@(negedge pix_clk) begin' }
    }
    [IO.File]::WriteAllText((Join-Path $run 'iq_top.v'),$code,$encoding)
    $config.sources = @($config.sources | ForEach-Object { if ($_ -eq $top) {'iq_top.v'} else {$_} })
    $config.inputs += [pscustomobject]@{
        path='iq_top.v';sha256=(Get-FileHash -LiteralPath (Join-Path $run 'iq_top.v')).Hash;derived_from=$top
    }
}
if ($iq -and !$Cam0DvpOnly) {
    $driver = [IO.File]::ReadAllText((Join-Path $run $rom),$encoding)
    $driver = $driver.Substring(0,$driver.IndexOf('always@(reg_index)'))
    $driver = $driver.Replace('module reg_config(', 'module iq_reg_config(').
        Replace('reg [23:0]reg_data;', 'wire [23:0]reg_data; wire table_done;').
        Replace('if(reg_index<357)', 'if(!table_done)')
    $driver += @"
    iq_demo_table #(.OFFICE_WB($([int]$OfficeWb.IsPresent)), .LIMIT_GAIN($([int]$LimitGain.IsPresent)))
        iq_words (.reg_index(reg_index), .reg_data(reg_data), .table_done(table_done));
endmodule
"@
    [IO.File]::WriteAllText((Join-Path $run 'iq_reg_config.v'),$driver,$encoding)
    $config.sources += 'iq_reg_config.v'
    $config.inputs += [pscustomobject]@{
        path='iq_reg_config.v';sha256=(Get-FileHash -LiteralPath (Join-Path $run 'iq_reg_config.v')).Hash;derived_from=$rom
    }
}
if ($Preview) {
    $settings = Join-Path $run 'preview_settings.vh'
    @(
        "localparam OFFICE_WB = $([int]$config.preview.office_wb);"
        "localparam LIMIT_GAIN = $([int]$config.preview.limit_gain);"
        "localparam SENSOR_COLOR_BAR = $([int]$config.preview.sensor_color_bar);"
        "localparam PREVIEW_RUNTIME_COLOR_BAR = $([int]$config.preview.runtime_color_bar);"
        "localparam PREVIEW_PAGE_CHECK = $([int]$config.preview.page_check);"
    ) | Set-Content -LiteralPath $settings -Encoding ascii
    $config.inputs += [pscustomobject]@{path='preview_settings.vh';sha256=(Get-FileHash $settings).Hash}
}
foreach ($inputPath in @($config.sources) + $config.constraint) {
    if ($inputPath -notin $config.inputs.path) { throw "Not imported: $inputPath" }
}
$script = Join-Path $run 'run_official.tcl'
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'run_official.tcl') -Destination $script
$fdc = $config.constraint
if ($Hdmi720 -or $Preview) {
    $lines = Get-Content -LiteralPath (Join-Path $run $fdc)
    $end = [array]::IndexOf($lines, '#DDR')
    if ($end -ne 223 -or $lines[0] -ne '#HDMI') { throw 'Unexpected HDMI pin section' }
    $pins = $lines[0..($end-1)]
    $regs = $lines -match '^define_attribute \{p:[rgb]_out\[\d\]\} \{PAP_IO_REGISTER\}'
    $ref = $lines -match '^create_clock -name \{sys_clk\} '
    $pll = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'video_clocks.fdc') |
        Where-Object { $_ -match '^create_generated_clock -name (pix_clk|cfg_clk) ' }
    if (@($pins -match 'PAP_IO_LOC').Count -ne 32 -or $regs.Count -ne 24 -or
        $ref.Count -ne 1 -or $pll.Count -ne 2) { throw 'Unexpected demo HDMI constraints' }
    $fdc = 'hdmi720.fdc'
    if ($Preview) {
        # Preserve the demo pin properties for an isolated P&R comparison.
        # No camera input window or PCB skew is inferred from these attributes.
        $cameraPins = @($lines -match '^define_attribute \{p:cmos1_')
        $cameraClock = @($lines -match '^create_clock -name \{cmos1_pclk\} |^set_clock_uncertainty .*\{cmos1_pclk\}')
        if (@($cameraPins -match 'PAP_IO_LOC').Count -ne 14 -or $cameraClock.Count -ne 2 -or
            !($cameraPins -match 'cmos1_pclk\} \{PAP_IO_LOC\} \{T12\}')) { throw 'Unexpected CAM0 reference pins' }
        $pins += $cameraPins
        if ($PreviewIoCapture) {
            # Only the existing first-stage DVP capture registers, not PCLK or SCCB.
            $capturePorts = @(0..7 | ForEach-Object { "cmos1_data[$_]" }) + @('cmos1_href','cmos1_vsync')
            foreach ($port in $capturePorts) {
                $pins += "define_attribute {p:$port} {PAP_IO_REGISTER} {TRUE}"
            }
        }
        $pll += $cameraClock
        $fdc = 'preview.fdc'
    }
    $pins + $regs + $ref + $pll + (Get-Content -LiteralPath (Join-Path $run 'receiver_model.fdc')) |
        Set-Content -LiteralPath (Join-Path $run $fdc) -Encoding ascii
    if ($PreviewCdcTrial) {
        Get-Content -LiteralPath (Join-Path $run $cdcFile) |
            Add-Content -LiteralPath (Join-Path $run $fdc) -Encoding ascii
    }
    if ($PreviewPageCheck) {
        Get-Content -LiteralPath (Join-Path $run 'cdc_page_check.fdc') |
            Add-Content -LiteralPath (Join-Path $run $fdc) -Encoding ascii
    }
} elseif ($Mode -ne 'Reference') {
    # PDS 2025.2 can prune the unselected divider before constraint import.
    $unused = if ($Camera -eq '1') { 'cmos1_pclk_16bit' } else { 'cmos2_pclk_16bit' }
    $lines = Get-Content -LiteralPath (Join-Path $run $fdc)
    $drop = "^(create_generated_clock|set_clock_uncertainty|set_clock_groups) .*\b$unused\b"
    if (@($lines -match $drop).Count -ne 3) { throw "Unexpected inactive clock: $unused" }
    $lines = $lines -notmatch $drop
    if ($Mode -eq 'Audit') {
        # Retain real related clock paths, including DDR reset and PCLK /2.
        # Unrelated-domain paths in this report need CDC review, not a timing waiver.
        $oldPll = '^create_generated_clock -name \{(pix_clk|cfg_clk|clk_25M)\} '
        if (@($lines -match $oldPll).Count -ne 3 -or
            @($lines -match '^set_clock_groups ').Count -ne 12) { throw 'Unexpected reference clock set' }
        $lines = $lines -notmatch $oldPll -notmatch '^set_clock_groups '
        if ($Camera -eq '0') {
            $lines = $lines -notmatch 'PAP_CLOCK_DEDICATED_ROUTE'
        }
        $lines += Get-Content -LiteralPath (Join-Path $PSScriptRoot 'video_clocks.fdc')
        if ($HdmiEdge) { $lines += Get-Content -LiteralPath (Join-Path $run 'receiver_model.fdc') }
    }
    $fdc = $Mode.ToLowerInvariant() + '.fdc'
    $lines | Set-Content -LiteralPath (Join-Path $run $fdc) -Encoding ascii
}
$usedFdc = Join-Path $run $fdc
$fdcHash = (Get-FileHash -LiteralPath $usedFdc).Hash
$timingMaxPaths = if ($DetailedTiming -or $HdmiTest1 -or $HdmiTest2 -or $HdmiTest6) { 3000 } else { 12 }
@(
    "set top {$($config.top)}"
    "set sources {$($config.sources -join ' ')}"
    "set fdc {$fdc}"
    "set mode {$Mode}"
    "set tree_hold_ps {$TreeHoldPs}"
    "set timing_max_paths {$timingMaxPaths}"
) | Set-Content -LiteralPath (Join-Path $run 'inputs.tcl') -Encoding ascii
[ordered]@{
    generated_utc=[DateTime]::UtcNow.ToString('o');project=$config;tool=$version
    constraint_mode=$Mode;fdc=$fdc;fdc_sha256=$fdcHash
    route_tree_hold_ps=$(if ($TreeHoldPs) { $TreeHoldPs })
    timing_max_paths=$timingMaxPaths
    inputs_tcl_sha256=(Get-FileHash -LiteralPath (Join-Path $run 'inputs.tcl')).Hash
    tool_sha256=(Get-FileHash -LiteralPath $shell).Hash
    wrapper_sha256=(Get-FileHash -LiteralPath $PSCommandPath).Hash
    tcl_sha256=(Get-FileHash -LiteralPath $script).Hash
} | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8
$exitCode=$null
$failure=$null
$stages=@()
$logPath = Join-Path $run 'console.log'
$report = Join-Path $run "prj_tasks/pnr_1/report_timing/$($config.top).rtr"
$timingSummary = $null
Push-Location $run
try {
    if ($writeRowsSim) {
        & (Join-Path $PSScriptRoot 'iq/sim.ps1') -FromRun $RunName -RunName $writeRowsSim -WriteFrame `
            -PdsHome $PdsHome -ModelsimBin $ModelsimBin
        $simResult = Get-Content -LiteralPath (Join-Path (Split-Path $run -Parent) "$writeRowsSim/result.json") -Raw |
            ConvertFrom-Json
        if (!$simResult.passed -or !$simResult.cam0_write_rows_checked) {
            throw "CAM0 tagged write row simulation did not pass: $writeRowsSim"
        }
    }
    if ($ownerSim) {
        & (Join-Path $PSScriptRoot 'iq/sim.ps1') -FromRun $RunName -RunName $ownerSim -ReadFrame `
            -PdsHome $PdsHome -ModelsimBin $ModelsimBin
        $simResult = Get-Content -LiteralPath (Join-Path (Split-Path $run -Parent) "$ownerSim/result.json") -Raw |
            ConvertFrom-Json
        if (!$simResult.passed -or !$simResult.read_line_owner_checked) {
            throw "CAM0 line owner simulation did not pass: $ownerSim"
        }
        if ($Cam0RowDeadline -and !$simResult.row_deadline_checked) {
            throw "CAM0 row deadline simulation did not pass: $ownerSim"
        }
    }
    & $shell -file $script -work_dir $run -project_name $projectName 2>&1 |
        Tee-Object -FilePath $logPath | Where-Object { $_ -match '^(OFFICIAL_STAGE|[EF]:)' }
    $exitCode=$LASTEXITCODE
    $log=Get-Content -LiteralPath $logPath -Raw
    $stages=@([regex]::Matches($log,'(?m)^OFFICIAL_STAGE (\w+)') | ForEach-Object { $_.Groups[1].Value })
    if ($exitCode -ne 0 -or $log -match '(?m)^[EF]:' -or
        ($stages -join ',') -ne 'Compile,Synthesize,Map,Pnr,TimingReport' -or
        !(Test-Path -LiteralPath $report)) {
        throw "PDS flow incomplete or failed: exit $exitCode"
    }
    if ($TreeHoldPs -and !$log.Contains("Fix Hold Violation Threshold For Clock Path On Clock Tree(ps) : $TreeHoldPs")) {
        throw 'Router did not confirm requested clock tree hold target'
    }
    $summary = Select-String -LiteralPath $report -Pattern '^Design Summary\s*:\s*(.+)$'
    if (@($summary).Count -ne 1) { throw 'Missing or ambiguous timing summary' }
    $timingSummary = $summary.Matches[0].Groups[1].Value.Trim()
} catch { $failure=$_.Exception.Message }
finally {
    Pop-Location
    if ((Get-FileHash -LiteralPath $usedFdc).Hash -ne $fdcHash) { $failure='FDC changed' }
    foreach ($entry in $config.inputs) {
        if ((Get-FileHash -LiteralPath (Join-Path $run $entry.path)).Hash -ne $entry.sha256) {
            $failure="Input changed: $($entry.path)"
        }
    }
    [ordered]@{
        generated_utc=[DateTime]::UtcNow.ToString('o');camera_id=$config.camera_id;top=$config.top
        pds_exit_code=$exitCode;completed_stages=$stages;failure=$failure
        flow_completed=($null -eq $failure);constraint_mode=$Mode
        timing_report_summary=$timingSummary
        timing_report_sha256=$(if (Test-Path -LiteralPath $report) { (Get-FileHash -LiteralPath $report).Hash })
        read_line_owner_sim=$ownerSim
        cam0_write_rows_sim=$writeRowsSim
        timing_signoff='NOT_SIGNED_OFF';board_validation='NOT_RUN'
        bitstream_generated=$false;programmed_hardware=$false
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
}
if ($failure) { throw "$failure; see $logPath" }
Write-Output "$timingSummary (not timing signoff): $run"
