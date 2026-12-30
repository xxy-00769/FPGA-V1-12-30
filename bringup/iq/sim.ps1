param(
    [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$FromRun,
    [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [switch]$ReadFrame,
    [switch]$WriteFrame,
    [ValidateSet('None','Interrupt','Short','Busy','ShortRepro','CoreStop')][string]$WriteFault='None',
    [switch]$NoStall,
    [switch]$ScanProtocolFaults,
    [string]$PdsHome='D:/PDS/pango/PDS_2025.2-ads',
    [string]$ModelsimBin='D:/Modelsim/win64'
)
$ErrorActionPreference = 'Stop'
$runs = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../build_runs')).Path
$from = Join-Path $runs $FromRun
$run = Join-Path $runs $RunName
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$manifest = Get-Content -LiteralPath (Join-Path $from 'input_manifest.json') -Raw | ConvertFrom-Json
$iq = $manifest.project.image_quality
$readOwner = [bool]$iq.read_line_owner
$rowDeadline = [bool]$iq.row_deadline
$cam0WriteRows = [bool]$iq.cam0_write_rows
if (!$iq -or $manifest.constraint_mode -ne 'Audit' -or $iq.camera_id -ne $manifest.project.camera_id) {
    throw 'Expected camera IQ audit snapshot'
}
$trial = [int]$iq.office_wb + 2 * [int]$iq.limit_gain
if ($WriteFrame -and $ReadFrame) { throw 'Choose one frame direction per snapshot' }
if ($WriteFault -ne 'None' -and !$WriteFrame) { throw 'Write faults require -WriteFrame' }
if ($NoStall -and !$ReadFrame -and !$WriteFrame) { throw '-NoStall requires a frame simulation' }
if ($ScanProtocolFaults -and (!$ReadFrame -or $NoStall -or !$iq.dvp_only -or
    !$iq.scan_stop_ack -or !$iq.sync_read_events -or !$iq.valid_read_done)) {
    throw '-ScanProtocolFaults requires -ReadFrame and the CAM0 original-profile scan CDC path'
}
if ($WriteFault -eq 'ShortRepro' -and (!$rowDeadline -or $cam0WriteRows)) {
    throw 'Short row reproduction requires the unmodified R3 writer'
}
if ($WriteFault -eq 'CoreStop' -and !$cam0WriteRows) { throw 'Core stop requires tagged CAM0 rows' }
$r3WriteTest = $WriteFrame -and ($cam0WriteRows -or $WriteFault -eq 'ShortRepro')
if ($readOwner -and !($r3WriteTest -or ($ReadFrame -and !$ScanProtocolFaults))) {
    throw 'The CAM0 read owner requires the passing read frame test, not the old fault reproduction'
}
$scanFaults = @()
if ($ScanProtocolFaults) { $scanFaults = @('core_stall','late_read') }
if ($iq.dvp_only -and !(($ReadFrame -or $r3WriteTest) -and $iq.wr_vsync_align -and $iq.sync_scan_start)) {
    throw 'For the CAM0 original-profile scan CDC candidate, use -ReadFrame; use the separate DVP or VSYNC checks otherwise'
}
$dvpSources = @()
$dvpOptions = @()
if ($iq.align_dvp) {
    $ramName = 'ipml_sdpram_v1_6_wr_fram_buf.v'
    $writer = if ($iq.write_session -or $iq.wr_vsync_align) { 'iq_wr_buf.v' } else { 'source/rtl/wr_buf.v' }
    if ($writer -notin $manifest.project.sources) { throw 'Writer is not a build input' }
    $dvpSources = @('iq_dvp_aligned.v','reset_sync.v','cdc_bit_sync.v',$writer,
        'source/rtl/wr_fram_buf/wr_fram_buf.v',"source/rtl/wr_fram_buf/rtl/$ramName")
    if ($iq.write_session -or $cam0WriteRows) { $dvpSources += 'iq_write_session.v' }
    if ($iq.complete_write_line -or $cam0WriteRows) { $dvpSources += 'iq_write_lines.v' }
    $dvpOptions = @('+define+CHECK_ALIGNED') + @($dvpSources | ForEach-Object {
        if ((Split-Path $_ -Leaf) -eq $ramName) { 'sim_wr_ram.v' } else { Split-Path $_ -Leaf }
    })
    if ($iq.complete_write_line) { $dvpOptions += '+define+CHECK_COMPLETE_LINE' }
    if ($iq.wr_vsync_align) { $dvpOptions += '+define+CHECK_WR_VSYNC' }
    if ($cam0WriteRows) { $dvpOptions += '+define+CHECK_CAM0_WRITE_ROWS' }
}
if ($iq.sync_scan_start) {
    if (!$iq.align_dvp) { throw 'Missing clock/reset sources for scan start' }
    $dvpSources += @('iq_scan_start.v','iq_fram_buf.v','source/rtl/sync_vg.v')
    $dvpOptions += @('iq_scan_start.v','sync_vg.v')
    if ($iq.scan_stop_ack) { $dvpOptions += '+define+CHECK_SCAN_ACK' }
}
if ($iq.local_read_reset) {
    if (!$iq.scan_stop_ack) { throw 'Missing STOP handshake for read port' }
    $rdRamName = 'ipml_sdpram_v1_6_rd_fram_buf.v'
    $dvpSources += @('iq_rd_buf.v','source/rtl/rd_fram_buf/rd_fram_buf.v',
        "source/rtl/rd_fram_buf/rtl/$rdRamName")
    $dvpOptions += @('+define+CHECK_READ_RAM','iq_rd_buf.v','rd_fram_buf.v','sim_rd_ram.v')
}
if ($iq.sync_read_events) {
    $dvpSources += 'iq_read_events.v'
    $dvpOptions += @('+define+CHECK_READ_EVENTS','iq_read_events.v')
}
if ($rowDeadline) {
    if (!$readOwner -or $iq.sync_read_events -or 'iq_read_row_cdc.v' -notin $manifest.project.sources) {
        throw 'Missing exclusive read row deadline implementation'
    }
    $dvpSources += 'iq_read_row_cdc.v'
    $dvpOptions += @('+define+CHECK_ROW_DEADLINE','iq_read_row_cdc.v')
}
if ($readOwner) {
    if ('iq_read_line_owner.v' -notin $manifest.project.sources) { throw 'Missing build input: iq_read_line_owner.v' }
    $dvpSources += 'iq_read_line_owner.v'
    $dvpOptions += @('+define+CHECK_READ_OWNER','iq_read_line_owner.v')
}
if ($ReadFrame -or $WriteFrame) {
    if (!$iq.local_read_reset) { throw 'Frame test requires local read RAM permission' }
    $cmd = if ($iq.valid_read_done) { 'iq_wr_cmd_trans.v' } else { 'source/rtl/wr_cmd_trans.v' }
    $ctrl = @($cmd,'source/rtl/wr_ctrl.v','source/rtl/rd_ctrl.v','source/rtl/wr_rd_ctrl_top.v')
    foreach ($path in $ctrl + 'iq_fram_buf.v') {
        if ($path -notin $manifest.project.sources) { throw "Missing frame source: $path" }
    }
    $dvpSources += $ctrl
    $dvpOptions += @($ctrl | ForEach-Object { Split-Path $_ -Leaf }) + 'iq_fram_buf.v'
}
if ($iq.ddr_local_reset -or $cam0WriteRows) {
    $dvpSources += 'power_on_reset.v'
    $dvpOptions += 'power_on_reset.v'
    if ($iq.ddr_local_reset) { $dvpOptions += '+define+CHECK_DDR_POR' }
}
$null = New-Item -ItemType Directory -Path $run
$files = @()
$inputs = @('iq_top.v') + $dvpSources
if (!$iq.dvp_only) {
    $inputs += @('camera_ov5640_profile.v','iq_demo_table.v','iq_reg_config.v',
                 'source/rtl/reg_config.v','source/rtl/cmos_8_16bit.v')
}
foreach ($name in $inputs) {
    $entry = @($manifest.project.inputs | Where-Object path -eq $name)
    $copy = Join-Path $run (Split-Path $name -Leaf)
    [IO.File]::Copy((Join-Path $from $name),$copy)
    if ($entry.Count -ne 1 -or (Get-FileHash $copy).Hash -ne $entry[0].sha256) { throw "Changed: $name" }
    $files += $entry
}
function New-SimRam([string]$name, [string]$sha, [string]$outName) {
    # Same ModelSim compatibility as S3's import_event_fifo.ps1, for the
    # pinned demo RAM wrapper only. Preserve both the original and primitive.
    $ram = Join-Path $run $name
    if ((Get-FileHash $ram).Hash -ne $sha) { throw "Unexpected demo RAM version: $name" }
    $code = [IO.File]::ReadAllText($ram)
    foreach ($port in 'A','B') {
        $bus = if ($port -eq 'A') { 'wr_addr_bus' } else { 'rd_addr_bus' }
        $width = "ADDR_WIDTH_$port"
        $pattern = "wire\s+\[$width-1:0\]\s+$bus\s*;"
        if ([regex]::Matches($code,$pattern).Count -ne 1) { throw "Unexpected declaration: $bus" }
        $code = $code -creplace $pattern,"wire [$width+1:0] $bus;`nassign ${bus}[$width+1:$width] = 2'b00;"
    }
    $derived = Join-Path $run $outName
    $code.Replace('.RSTB(rd_rst)', '.RSTB(rd_rst), .WWCONF()') |
        Set-Content -LiteralPath $derived -Encoding ascii
    [pscustomobject]@{path=$outName;derived_from=$name;sha256=(Get-FileHash $derived).Hash}
}
if ($iq.align_dvp) {
    $files += New-SimRam $ramName '0E22059FE11C9FD49EE34BA22A464B30775A9E6EF8DEC467F223731A6E9A3F6F' 'sim_wr_ram.v'
}
if ($iq.local_read_reset) {
    $files += New-SimRam $rdRamName '998316F4C2DDDD2EC53B8619C5E96440A77F1B87DDBD8489160017E32A702577' 'sim_rd_ram.v'
}
$top = [IO.File]::ReadAllText((Join-Path $run 'iq_top.v'))
if ($iq.ddr_local_reset -and
    (!$top.Contains('power_on_reset ddr_ref_start (.clk(sys_clk), .reset_n(ddr_ref_reset_n));') -or
     $top -cnotmatch 'DDR3_50H u_DDR3_50H \(\s*\.ref_clk\(sys_clk\),\s*\.resetn\(ddr_ref_reset_n\)' -or
     $top -cnotmatch '\.rst_n\s*\(\s*rstn_out\s*\)')) { throw 'DDR/HDMI reset binding mismatch' }
$selected = 1 + $iq.camera_id
$other = 3 - $selected
$configDriver = if ($iq.dvp_only) { 'reg_config' } else { 'iq_reg_config' }
if ($top -cnotmatch "\b$configDriver\s+coms${selected}_reg_config\(" -or
    $top -cnotmatch "\breg_config\s+coms${other}_reg_config\(") { throw 'Wrong camera selection' }
$dvpType = if ($iq.align_dvp) { 'iq_dvp_aligned' } else { 'cmos_8_16bit' }
if ($top -cnotmatch "\b$dvpType\s+cmos${selected}_8_16bit\(" -or
    $top -cnotmatch "\bcmos_8_16bit\s+cmos${other}_8_16bit\(") { throw 'Wrong DVP selection' }
if ($iq.align_dvp -and !$top.Contains(".config_done(cmos_init_done[$($iq.camera_id)]), .pll_locked(locked)")) {
    throw 'Wrong DVP synchronization inputs'
}
if ($iq.sync_scan_start) {
    $frame = [IO.File]::ReadAllText((Join-Path $run 'iq_fram_buf.v'))
    if (!$frame.Contains('output wire frame_wirq,') -or !$top.Contains('.rstn(scan_enable)') -or
        !$top.Contains('.init_done(), .frame_wirq(scan_frame_irq)') -or
        !$top.Contains('.ddr_clk(core_clk), .pix_clk(pix_clk), .pll_locked(locked)') -or
        !$top.Contains('.ddr_ready(ddr_init_done), .frame_wirq(scan_frame_irq), .scan_enable(scan_enable)')) {
        throw 'Wrong display start wiring'
    }
    $readInhibit = if ($readOwner) {
        $permission = if ($rowDeadline) { 'read_row_admit' } else { 'read_enable' }
        $frame.Contains(".rd_cmd_en(1'b0)") -and
        $frame.Contains(".clk(ddr_clk), .read_enable($permission)") -and
        $frame.Contains('.axi_rvalid(axi_rvalid), .axi_rlast(axi_rlast), .axi_rid(axi_rid)') -and
        $frame.Contains('.ram_wr_addr(read_ram_addr), .ddr_rdata(axi_rdata), .ddr_rdata_en(read_en)')
    } else { $frame.Contains('.rd_cmd_en(read_enable && rd_cmd_en)') }
    if ($iq.scan_stop_ack -and (!$readInhibit -or
        [regex]::Matches($top,'\.read_enable\(read_enable\)').Count -ne 2)) {
        throw 'Missing DDR command inhibit during scan stop'
    }
    if ($iq.local_read_reset -and
        (!$frame.Contains('.pixel_ram_ready(pixel_ram_ready)') -or
         [regex]::Matches($top,'\.pixel_ram_ready\(pixel_ram_ready\)').Count -ne 2 -or
         'iq_rd_buf.v' -notin $manifest.project.sources -or 'source/rtl/rd_buf.v' -in $manifest.project.sources)) {
        throw 'Missing local RAM permission binding'
    }
    if (($iq.sync_read_events -or $rowDeadline) -and !$frame.Contains('.read_session(read_enable)')) {
        throw 'Read session not bound to the core request'
    }
    if ($rowDeadline -and (!$top.Contains('.pixel_ram_ready(pixel_ram_ready), .scan_active(scan_enable)') -or
        !$frame.Contains('.scan_active(scan_active), .line_done(rd_cmd_done), .read_admit(read_row_admit)'))) {
        throw 'Wrong read row deadline wiring'
    }
}
if ($cam0WriteRows) {
    $writerCode = [IO.File]::ReadAllText((Join-Path $run 'iq_wr_buf.v'))
    if ($writerCode -match 'rd_fsync_|rd_pulse' -or !$writerCode.Contains('.vs_wr(wr_fsync_pixel)') -or
        !$writerCode.Contains('.TAG_FIRST_ROW(1)') -or !$writerCode.Contains('.rd_first(frame_core)') -or
        !$top.Contains('.wr_fsync_pixel(wr_vsync_pixel)') -or !$frame.Contains('.wr_fsync_pixel(wr_fsync_pixel)')) {
        throw 'Wrong CAM0 tagged write row wiring'
    }
}
# Extract only the combinational blocks. The demo divider does not provide
# a reset edge to the legacy FSM in RTL simulation; this is not a bus test.
$profileOptions = @()
if (!$iq.dvp_only) {
    $original = [IO.File]::ReadAllText((Join-Path $run 'reg_config.v'))
    $driver = [IO.File]::ReadAllText((Join-Path $run 'iq_reg_config.v'))
    if (!$driver.Contains('if(!table_done)')) { throw 'Unexpected stop condition' }
    $oracle = $original.Substring($original.IndexOf('always@(reg_index)'))
    $choice = $driver.Substring($driver.IndexOf('iq_demo_table #'))
    $profileOptions = @('camera_ov5640_profile.v','iq_demo_table.v','snapshot.v','cmos_8_16bit.v')
}
$checkTx = $ReadFrame -and $iq.hdmi_launch_edge -eq 'Falling'
if ($checkTx) {
    $tx = [regex]::Matches($top,'(?s)always@\(negedge pix_clk\) begin\s+r_out<=\{o_rgb565.*?de_out<=de_o;\s+end\b')
    if ($tx.Count -ne 1) { throw 'Missing falling-edge TX register group' }
    $dvpOptions += '+define+CHECK_FALLING_TX'
}
if (!$iq.dvp_only) {
    @(
        '`timescale 1ns/1ps'
        'module iq_snapshot_oracle(input wire [8:0] reg_index, output reg [23:0] reg_data);'
        $oracle
        'module iq_snapshot_choice(input wire [8:0] reg_index, output wire [23:0] reg_data, output wire table_done);'
        $choice
        if ($checkTx) {
            'module iq_snapshot_tx(input wire pix_clk, vs_o, hs_o, de_o, input wire [15:0] o_rgb565,'
            '    output reg vs_out, hs_out, de_out, output reg [7:0] r_out, g_out, b_out);'
            $tx[0].Value
            'endmodule'
        }
    ) | Set-Content -LiteralPath (Join-Path $run 'snapshot.v') -Encoding ascii
}
$models = Join-Path $PdsHome 'arch/vendor/pango/verilog/simulation'
$additional = @('GTP_GRS.v','GTP_IOCLKBUF.v','GTP_IOCLKDIV.v')
if (!$iq.dvp_only) { $additional += @('iq_demo_table_tb.sv','iq_dvp_tb.sv') }
if ($iq.align_dvp) { $additional += 'GTP_DRM18K.v' }
if ($iq.sync_scan_start) { $additional += 'iq_scan_start_tb.sv' }
if ($ReadFrame) { $additional += 'iq_read_frame_tb.sv' }
if ($readOwner) { $additional += 'iq_read_line_owner_tb.sv' }
if ($rowDeadline) { $additional += 'iq_read_row_cdc_tb.sv' }
if ($WriteFrame) { $additional += 'iq_write_frame_tb.sv' }
foreach ($name in $additional) {
    $src = if ($name -like 'GTP_*') { Join-Path $models $name } else { Join-Path $PSScriptRoot $name }
    $hash = (Get-FileHash -LiteralPath $src).Hash
    $dst = Join-Path $run $name
    [IO.File]::Copy($src,$dst)
    if ((Get-FileHash -LiteralPath $dst).Hash -ne $hash) { throw "Changed: $name" }
    $files += [pscustomobject]@{path=$name;sha256=$hash}
}
$vsim = Join-Path $ModelsimBin 'vsim.exe'
[ordered]@{
    from_run=$FromRun;trial=$iq;inputs=$files;wrapper_sha256=(Get-FileHash $PSCommandPath).Hash
    read_frame=$ReadFrame.IsPresent;no_stall=$NoStall.IsPresent
    write_frame=$WriteFrame.IsPresent;write_fault=$WriteFault
    scan_protocol_faults=$scanFaults
    oracle_sha256=$(if (!$iq.dvp_only) { (Get-FileHash (Join-Path $run 'snapshot.v')).Hash })
    read_tb_sha256=$(if ($ReadFrame) { (Get-FileHash (Join-Path $run 'iq_read_frame_tb.sv')).Hash })
    tb_sha256=$(if (!$iq.dvp_only) { (Get-FileHash (Join-Path $run 'iq_demo_table_tb.sv')).Hash })
    simulator_sha256=(Get-FileHash $vsim).Hash
} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8
$passed = $false
$readOwnerChecked = $false
$rowDeadlineChecked = $false
$writeRowsChecked = $false
$scope = 'Demo ROM, selection, stop index, legacy phase control, optional DVP packing, raster and local read RAM with synthetic words. No SCCB, ISP, DDR transfer or hardware.'
if ($ReadFrame) { $scope = 'Read-side raster, demo commands, synthetic read responses and local RAM only. No DDR PHY, camera or hardware.' }
if ($WriteFrame) { $scope = 'Aligned RGB565 to demo command/data pins and local RAM, synthetic write requests. No DDR PHY, camera or hardware.' }
if ($cam0WriteRows -and $WriteFrame) { $scope += ' Tagged first row, short and busy rejection, and stop/rearm.' }
if ($iq.dvp_only -and $ReadFrame) { $scope += ' Also checks the scan STOP and fresh-start handshake.' }
if ($readOwner -and $ReadFrame) {
    $scope += ' Checks native read ownership, RLAST/RID, late line returns and AR backpressure with synthetic responses.'
}
if ($rowDeadline -and $ReadFrame) { $scope += ' Checks line deadline, core-only stop, stale response drain and coordinated fresh start.' }
if ($ReadFrame -and $iq.ddr_local_reset) { $scope += ' The reference-clock POR is checked independently of DDR calibration.' }
if ($ScanProtocolFaults) {
    $scope = 'RTL fault reproduction only: core clock stop with readiness retained and delayed last return beat. Synthetic DDR responses; no board or signoff.'
}
$faultResults = [ordered]@{}
function Test-ScanStart {
    & $vsim -c -onfinish exit -do 'run -all' work.iq_scan_start_tb 2>&1 | Tee-Object -FilePath scan.log
    if ($LASTEXITCODE) { throw 'Scan start simulation failed' }
    $scan = Get-Content -LiteralPath 'scan.log' -Raw
    if ($scan -match '\*\* (Warning|Error|Fatal)' -or $scan -notmatch 'Errors: 0, Warnings: 0' -or
        !$scan.Contains('PASS scan start width=1280 restarts=2')) { throw 'Scan start check failed' }
    if ($iq.scan_stop_ack -and !$scan.Contains('PASS scan STOP handshake and pending start cancellation')) {
        throw 'Missing STOP acknowledgment checks'
    }
    if ($iq.local_read_reset -and !$scan.Contains('PASS read RAM first line, active stop and refill width=1280')) {
        throw 'Missing read RAM checks'
    }
    if ($rowDeadline -and !$scan.Contains('PASS row deadline STOP and fresh refill')) {
        throw 'Missing deadline STOP and refill check'
    }
}
$saved = @{}
Push-Location $run
try {
    foreach ($v in 'LM_LICENSE_FILE','MGLS_LICENSE_FILE') {
        $saved[$v] = [Environment]::GetEnvironmentVariable($v,'Process')
        $value = [Environment]::GetEnvironmentVariable($v,'User')
        if ($value) { [Environment]::SetEnvironmentVariable($v,$value,'Process') }
    }
    & (Join-Path $ModelsimBin 'vlib.exe') work
    if ($LASTEXITCODE) { throw 'vlib failed' }
    & (Join-Path $ModelsimBin 'vlog.exe') -sv -work work -timescale 1ns/1ps @dvpOptions @profileOptions @additional 2>&1 |
        Tee-Object -FilePath compile.log
    if ($LASTEXITCODE) { throw 'vlog failed' }
    if ($ScanProtocolFaults) {
        $compile = Get-Content -LiteralPath 'compile.log' -Raw
        if ($compile -match '\*\* (Warning|Error|Fatal)' -or $compile -notmatch 'Errors: 0, Warnings: 0') {
            throw 'ModelSim failed: compile.log'
        }
        foreach ($fault in $scanFaults) {
            $log = "scan_$fault.log"
            & $vsim -c -onfinish exit -do 'run -all' work.iq_read_frame_tb "+SCAN_FAULT=$fault" 2>&1 |
                Tee-Object -FilePath $log
            if ($LASTEXITCODE) { throw "Scan fault simulation failed: $fault" }
            $text = Get-Content -LiteralPath $log -Raw
            $marker = [regex]::Matches($text, "(?m)^# REPRODUCED scan_$fault (?<metrics>[a-z0-9_= ]+)\r?$")
            if ($text -match '\*\* (Warning|Error|Fatal)' -or $text -notmatch 'Errors: 0, Warnings: 0' -or
                $marker.Count -ne 1) { throw "Scan fault not confirmed: $fault" }
            $counts = [ordered]@{log=$log}
            foreach ($metric in $marker[0].Groups['metrics'].Value -split ' ') {
                $key,$value = $metric -split '=',2
                $counts.Add($key, $(if ($key.EndsWith('_addr')) { "0x$value" } else { [long]$value }))
            }
            $faultResults.Add($fault,$counts)
        }
        return
    }
    if ($ReadFrame -or $WriteFrame) {
        if ($ReadFrame -and $rowDeadline) {
            & $vsim -c -onfinish exit -do 'run -all' work.iq_read_row_cdc_tb 2>&1 |
                Tee-Object -FilePath row_stop_ack.log
            if ($LASTEXITCODE) { throw 'Row STOP acknowledgment simulation failed' }
            $stopLog = Get-Content -LiteralPath 'row_stop_ack.log' -Raw
            if ($stopLog -match '\*\* (Warning|Error|Fatal)' -or $stopLog -notmatch 'Errors: 0, Warnings: 0' -or
                !$stopLog.Contains('PASS row deadline STOP cannot acknowledge old row; new session rearmed')) {
                throw 'Row STOP acknowledgment check failed'
            }
        }
        $tb = if ($WriteFrame) { 'iq_write_frame_tb' } else { 'iq_read_frame_tb' }
        $options = @()
        if ($NoStall) { $options += '+NO_STALL' }
        switch ($WriteFault) {
            'None' {}
            'ShortRepro' { $options += '+SHORT_REPRO' }
            'CoreStop' { $options += '+CORE_STOP' }
            default { $options += '+' + $WriteFault.ToUpperInvariant() }
        }
        & $vsim -c -onfinish exit -do 'run -all' "work.$tb" @options 2>&1 | Tee-Object -FilePath frame.log
        if ($LASTEXITCODE) { throw "$tb simulation failed" }
        foreach ($log in 'compile.log','frame.log') {
            $text = Get-Content -LiteralPath $log -Raw
            if ($text -match '\*\* (Warning|Error|Fatal)' -or $text -notmatch 'Errors: 0, Warnings: 0') {
                throw "ModelSim failed: $log"
            }
        }
        $marker = switch ($WriteFault) {
            'Busy' { 'PASS write busy drain' }
            'CoreStop' { 'PASS write core stop held row' }
            'ShortRepro' { 'REPRODUCED short_row pixels_in=1270 bursts=5 beats=80' }
            default { "PASS $tb lines=720 bursts=3600 pixels=921600" }
        }
        if (!$text.Contains($marker)) { throw "Missing frame marker: $marker" }
        if ($WriteFault -eq 'Interrupt' -and !$text.Contains('PASS write interrupt rearm')) { throw 'Missing rearm PASS' }
        if ($WriteFault -eq 'Short' -and !$text.Contains('PASS write short line rejected')) { throw 'Missing short line PASS' }
        if ($ReadFrame -and $iq.ddr_local_reset -and !$text.Contains('PASS DDR reference POR cycles=50000')) {
            throw 'Missing DDR reference POR PASS'
        }
        if ($checkTx -and !$text.Contains('PASS TX rising sample ticks=1237500 active=921600')) {
            throw 'Missing TX sampling PASS'
        }
        if ($ReadFrame -and $rowDeadline -and !$text.Contains('PASS row deadline next frame rows=2 pixels=2560')) {
            throw 'Missing next frame page and line checks'
        }
        if ($cam0WriteRows -and $WriteFrame -and $WriteFault -eq 'None' -and !$NoStall) {
            $checks = [ordered]@{
                SHORT='PASS write short line rejected'
                BUSY='PASS write busy drain'
                INTERRUPT='PASS write interrupt rearm'
                CORE_STOP='PASS write core stop held row'
            }
            foreach ($fault in $checks.Keys) {
                $log = "write_$($fault.ToLowerInvariant()).log"
                & $vsim -c -onfinish exit -do 'run -all' work.iq_write_frame_tb "+$fault" 2>&1 |
                    Tee-Object -FilePath $log
                $text = Get-Content -LiteralPath $log -Raw
                if ($LASTEXITCODE -or $text -match '\*\* (Warning|Error|Fatal)' -or
                    $text -notmatch 'Errors: 0, Warnings: 0' -or !$text.Contains($checks[$fault])) {
                    throw "CAM0 write case failed: $fault"
                }
                if ($fault -in 'SHORT','INTERRUPT' -and
                    !$text.Contains('PASS iq_write_frame_tb lines=720 bursts=3600 pixels=921600')) {
                    throw "Missing full recovery frame: $fault"
                }
            }
            $writeRowsChecked = $true
        }
        if ($ReadFrame -and $readOwner) {
            & $vsim -c -onfinish exit -do 'run -all' work.iq_read_line_owner_tb 2>&1 |
                Tee-Object -FilePath read_owner.log
            if ($LASTEXITCODE) { throw 'Read owner simulation failed' }
            $lateMode = if ($rowDeadline) { '+ROW_LATE_READ' } else { '+OWNER_LATE_READ' }
            & $vsim -c -onfinish exit -do 'run -all' work.iq_read_frame_tb $lateMode 2>&1 |
                Tee-Object -FilePath raster_late_read.log
            if ($LASTEXITCODE) { throw 'Late raster return simulation failed' }
            $checks = [ordered]@{
                'read_owner.log' = 'PASS iq_read_line_owner_tb'
                'raster_late_read.log' = 'PASS raster late read ownership'
            }
            if ($rowDeadline) {
                & $vsim -c -onfinish exit -do 'run -all' work.iq_read_frame_tb '+SCAN_FAULT=core_stall' 2>&1 |
                    Tee-Object -FilePath raster_core_stall.log
                if ($LASTEXITCODE) { throw 'Raster core stall simulation failed' }
                $checks['raster_late_read.log'] = 'PASS row deadline late return drained=1 written=0 blank_rows=2'
                $checks['raster_core_stall.log'] = 'PASS row deadline core stall prefetched=1 blank_rows=2 replayed=0'
            }
            foreach ($log in $checks.Keys) {
                $text = Get-Content -LiteralPath $log -Raw
                if ($text -match '\*\* (Warning|Error|Fatal)' -or $text -notmatch 'Errors: 0, Warnings: 0' -or
                    !$text.Contains($checks[$log])) { throw "Read owner check failed: $log" }
            }
            $readOwnerChecked = $true
        }
        if ($iq.dvp_only -and $ReadFrame) { Test-ScanStart }
        if ($rowDeadline -and $ReadFrame) { $rowDeadlineChecked = $true }
        $passed = $true
        return
    }
    & $vsim -c -onfinish exit -do 'run -all' work.iq_demo_table_tb "+TRIAL=$trial" 2>&1 | Tee-Object -FilePath simulate.log
    if ($LASTEXITCODE) { throw 'vsim failed' }
    & $vsim -c -onfinish exit -do 'run -all' work.iq_dvp_tb 2>&1 | Tee-Object -FilePath dvp.log
    if ($LASTEXITCODE) { throw 'DVP simulation failed' }
    foreach ($log in 'compile.log','simulate.log','dvp.log') {
        $text = Get-Content -LiteralPath $log -Raw
        if ($text -match '\*\* (Warning|Error|Fatal)' -or $text -notmatch 'Errors: 0, Warnings: 0') {
            throw "ModelSim failed: $log"
        }
    }
    if (!(Get-Content -LiteralPath 'simulate.log' -Raw).Contains("PASS iq_demo_table_tb modes=4 indices=512 trial=$trial")) {
        throw 'Missing table PASS marker'
    }
    if (!$text.Contains('REPRODUCED demo RGB565 phase loss')) { throw 'Missing demo control' }
    if ($iq.ddr_local_reset -and !$text.Contains('PASS independent DDR POR cycles=50000')) {
        throw 'Missing DDR reference reset PASS'
    }
    if ($iq.align_dvp -and (!$text.Contains('PASS aligned RGB565 cases=8') -or
        !$text.Contains('PASS demo write packing windows=2 lines=4 words_per_line=640') -or
        !$text.Contains('PASS stopped PCLK lock loss and rearm'))) { throw 'Missing alignment PASS' }
    if ($iq.sync_scan_start) { Test-ScanStart }
    $passed = $true
} finally {
    Pop-Location
    foreach ($v in $saved.Keys) { [Environment]::SetEnvironmentVariable($v,$saved[$v],'Process') }
    $result = [ordered]@{
        from_run=$FromRun;passed=$passed;scope=$scope
        read_frame=$ReadFrame.IsPresent;no_stall=$NoStall.IsPresent
        write_frame=$WriteFrame.IsPresent;write_fault=$WriteFault
        tx_register_check_requested=$checkTx
        aligned_dvp_requested=[bool]$iq.align_dvp
        sync_scan_start_requested=[bool]$iq.sync_scan_start
        local_read_reset_requested=[bool]$iq.local_read_reset
        ddr_local_reset_requested=[bool]$iq.ddr_local_reset
        board_validation='NOT_RUN';programmed_hardware=$false
    }
    if ($readOwner) { $result['read_line_owner_checked'] = $readOwnerChecked }
    if ($rowDeadline) { $result['row_deadline_checked'] = $rowDeadlineChecked }
    if ($cam0WriteRows) { $result['cam0_write_rows_checked'] = $writeRowsChecked }
    if ($WriteFault -eq 'ShortRepro' -and $passed) { $result['outcome'] = 'SHORT_ROW_REPRODUCED' }
    if ($ScanProtocolFaults) {
        $reproduced = $faultResults.Count -eq $scanFaults.Count
        $result['outcome'] = if ($reproduced) { 'FAULTS_REPRODUCED' } else { 'INCOMPLETE' }
        $result['faults_reproduced'] = $reproduced
        $result['scan_protocol_cases'] = $faultResults
        $result['timing_signoff'] = 'NOT_RUN'
    }
    $result | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
}
