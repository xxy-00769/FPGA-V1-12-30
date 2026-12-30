param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string]$FromRun = 'cam0_official_wr_rows_r1',
    [string]$ModelsimBin = 'D:/Modelsim/win64',
    [switch]$BaselineOnly
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path
$runs = Join-Path $root 'build_runs'
$from = Join-Path $runs $FromRun
$model = Join-Path $runs "${FromRun}_wr_sim"
$run = Join-Path $runs $RunName
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$implManifest = Join-Path $from 'input_manifest.json'
$simManifest = Join-Path $model 'input_manifest.json'
$impl = Get-Content -LiteralPath $implManifest -Raw | ConvertFrom-Json
$sim = Get-Content -LiteralPath $simManifest -Raw | ConvertFrom-Json
if ($impl.project.camera_id -ne 0 -or $impl.constraint_mode -ne 'Audit' -or
    !$impl.project.image_quality.cam0_write_rows -or !$impl.project.image_quality.row_deadline -or
    $sim.from_run -cne $FromRun -or !$sim.write_frame) { throw 'Expected tagged CAM0 write-row inputs and RAM models' }
$files = [Collections.Generic.List[object]]::new()
$latin = [Text.Encoding]::GetEncoding(28591)
$null = New-Item -ItemType Directory -Path $run

function Copy-Input([string]$Source, [string]$Name, [string]$Hash) {
    $actual = (Get-FileHash -LiteralPath $Source).Hash
    if ($Hash -and $actual -ne $Hash) { throw "Unexpected source hash: $Source" }
    $dest = Join-Path $run $Name
    [IO.File]::Copy($Source,$dest)
    if ((Get-FileHash -LiteralPath $dest).Hash -ne $actual) { throw "Snapshot changed: $Name" }
    $files.Add([ordered]@{path=$Name;sha256=$actual;source=$Source})
}
function Copy-Recorded([string]$SourceDir, [object[]]$Inputs, [string]$Path) {
    $entry = @($Inputs | Where-Object path -CEQ $Path)
    if ($entry.Count -ne 1 -or !$entry[0].sha256) { throw "Missing recorded input: $Path" }
    Copy-Input (Join-Path $SourceDir $Path) (Split-Path $Path -Leaf) $entry[0].sha256
}
function Read-Source([string]$Name) {
    [IO.File]::ReadAllText((Join-Path $run $Name),$latin).Replace("`r`n","`n")
}
function Replace-One([string]$Text, [string]$Old, [string]$New) {
    if ([regex]::Matches($Text,[regex]::Escape($Old)).Count -ne 1) {
        throw "Expected one instance of: $Old"
    }
    $Text.Replace($Old,$New)
}
function Replace-Section([string]$Text, [string]$Pattern, [string]$New) {
    $match = [regex]::Matches($Text,$Pattern)
    if ($match.Count -ne 1) { throw "Expected one section: $Pattern" }
    $Text.Substring(0,$match[0].Index) + $New + $Text.Substring($match[0].Index + $match[0].Length)
}
function Save-Derived([string]$Name, [string]$Text, [string]$Original) {
    $path = Join-Path $run $Name
    [IO.File]::WriteAllText($path,$Text,$latin)
    $files.Add([ordered]@{path=$Name;sha256=(Get-FileHash -LiteralPath $path).Hash;derived_from=$Original})
}

$ramPaths = @('source/rtl/wr_fram_buf/wr_fram_buf.v','source/rtl/rd_fram_buf/rd_fram_buf.v')
$sharedPaths = @('cdc_bit_sync.v','reset_sync.v','power_on_reset.v','iq_write_session.v',
    'iq_read_row_cdc.v','iq_rd_buf.v','iq_wr_cmd_trans.v','source/rtl/wr_ctrl.v',
    'source/rtl/rd_ctrl.v','source/rtl/wr_rd_ctrl_top.v') + $ramPaths
$originalPaths = @('iq_write_lines.v','iq_read_line_owner.v','iq_scan_start.v',
    'iq_wr_buf.v','iq_fram_buf.v')
foreach ($path in $sharedPaths + $originalPaths) { Copy-Recorded $from $impl.project.inputs $path }
$simSources = @('sim_wr_ram.v','sim_rd_ram.v','GTP_GRS.v','GTP_DRM18K.v')
foreach ($path in $simSources) { Copy-Recorded $model $sim.inputs $path }
Copy-Input $implManifest 'baseline_input_manifest.json'
Copy-Input $simManifest 'ram_input_manifest.json'
Copy-Input $PSCommandPath 'check_cam0_frame_slots.ps1'
Copy-Input (Join-Path $PSScriptRoot 'iq_frame_slots_tb.sv') 'iq_frame_slots_tb.sv'

$owned = @()
if (!$BaselineOnly) {
    Copy-Input (Join-Path $root 'rtl/memory/frame_slot_owner.v') 'frame_slot_owner.v'
    Copy-Input (Join-Path $PSScriptRoot 'iq_frame_slots.v') 'iq_frame_slots.v'
    Copy-Input (Join-Path $PSScriptRoot 'iq_frame_slot_lease_tb.sv') 'iq_frame_slot_lease_tb.sv'
    Copy-Input (Join-Path $PSScriptRoot 'iq_read_row_cdc_tb.sv') 'iq_read_row_cdc_tb.sv'
    Copy-Recorded $from $impl.project.inputs 'source/rtl/sync_vg.v'
    Copy-Input (Join-Path $PSScriptRoot 'iq_scan_start_tb.sv') 'iq_scan_start_tb.sv'
    foreach ($unit in 'iq_write_lines','iq_read_line_owner','iq_scan_start','iq_read_row_cdc') {
        $source = "current_${unit}.v"
        $alias = $unit.Replace('iq_','iq_slots_')
        Copy-Input (Join-Path $PSScriptRoot "$unit.v") $source
        $text = Replace-One (Read-Source $source) "module $unit #" "module $alias #"
        if ($unit -eq 'iq_scan_start') {
            $text = Replace-One $text 'parameter REQUIRE_LOW_BEFORE_START = 1' 'parameter REQUIRE_LOW_BEFORE_START = 0'
        }
        Save-Derived "$alias.v" $text $source
        $owned += "$alias.v"
    }

    $scan = Replace-One (Read-Source 'current_iq_scan_start.v') 'module iq_scan_start #' 'module iq_default_scan_start #'
    Save-Derived 'iq_default_scan_start.v' $scan 'current_iq_scan_start.v'
    $scanTb = Replace-One (Read-Source 'iq_scan_start_tb.sv') 'iq_scan_start dut (' 'iq_default_scan_start dut ('
    Save-Derived 'iq_default_scan_start_tb.sv' $scanTb 'iq_scan_start_tb.sv'
    $rowTb = Replace-One (Read-Source 'iq_read_row_cdc_tb.sv') 'iq_read_row_cdc #(' 'iq_slots_read_row_cdc #('
    Save-Derived 'iq_slots_read_row_cdc_tb.sv' $rowTb 'iq_read_row_cdc_tb.sv'

    $rd = Replace-One (Read-Source 'iq_rd_buf.v') 'module rd_buf #(' 'module iq_slots_rd_buf #('
    $rd = Replace-One $rd 'output wire read_admit,' 'output wire read_admit, output wire deadline_fault_core,'
    $rd = Replace-One $rd 'iq_read_row_cdc #(' 'iq_slots_read_row_cdc #('
    $rd = Replace-One $rd '.line_request(wr_trig)' '.line_request(wr_trig), .deadline_fault_core(deadline_fault_core)'
    Save-Derived 'iq_slots_rd_buf.v' $rd 'iq_rd_buf.v'

    $wr = Replace-One (Read-Source 'iq_wr_buf.v') 'module wr_buf #(' 'module iq_slots_wr_buf #('
    $wr = Replace-One $wr 'output                        frame_wirq' @'
output                        frame_wirq,
    input wire slot_write_take, slot_write_slot,
    output wire slot_row_offer, slot_row_first, slot_frame_end, slot_frame_good
'@
    $wr = Replace-One $wr 'wire write_en, rd_trig;' @'
wire write_en, rd_trig;
    assign rd_trig = slot_row_offer && slot_write_take;
    assign frame_core = rd_trig && slot_row_first;
'@
    $wr = Replace-One $wr 'iq_write_lines #(.WIDTH(H_NUM), .HEIGHT(V_NUM), .TAG_FIRST_ROW(1)) lines' `
        'iq_slots_write_lines #(.WIDTH(H_NUM), .HEIGHT(V_NUM), .TAG_FIRST_ROW(1), .TRACK_FRAME_END(1)) lines'
    $wr = Replace-One $wr '.rd_trig(rd_trig), .rd_first(frame_core)' @'
.rd_trig(slot_row_offer), .rd_first(slot_row_first),
        .vs_aligned(wr_fsync_pixel), .rd_skip(!slot_write_take), .frame_byte_error(1'b0),
        .rd_end(slot_frame_end), .rd_good(slot_frame_good)
'@
    $wr = Replace-Section $wr '(?s)    reg \[FRAME_CNT_WIDTH - 1.b1 :0\] rd_frame_cnt=1;.*?(?=    reg \[LINE_ADDR_WIDTH)' ''
    $wr = Replace-Section $wr '(?s)    reg seen_frame, frame_irq;.*?(?=    assign ddr_wdata =)' ''
    $wr = Replace-One $wr '{rd_frame_cnt[0],rd_cnt}' '{slot_write_slot,rd_cnt}'
    $wr = Replace-One $wr 'assign frame_wcnt = rd_frame_cnt;' 'assign frame_wcnt = 0;'
    $wr = Replace-One $wr 'assign frame_wirq = live_core && frame_irq;' "assign frame_wirq = 1'b0;"
    Save-Derived 'iq_slots_wr_buf.v' $wr 'iq_wr_buf.v'

    $frame = Replace-One (Read-Source 'iq_fram_buf.v') 'module fram_buf #(' 'module iq_slots_fram_buf #('
    $frame = Replace-One $frame 'input wire scan_active,' @'
input wire scan_active,
    input wire cold_reset_n,
    input wire [31:0] session_epoch,
    output wire frame_visible, slots_closed,
    output wire fence_req_valid, fence_req_slot, fence_req_complete,
    output wire [31:0] fence_req_epoch, fence_req_frame_id,
    input wire fence_req_ready,
    input wire fence_rsp_valid, fence_rsp_slot,
    input wire [31:0] fence_rsp_epoch, fence_rsp_frame_id,
    input wire fence_rsp_quiescent, fence_rsp_visible,
    output wire fence_rsp_ready,
'@
    $frame = Replace-One $frame 'wire read_row_admit;' @'
wire read_row_admit;
    wire slot_write_take, slot_write_slot, slot_row_offer, slot_row_first, slot_frame_end, slot_frame_good;
    wire read_idle, read_protocol_fault, read_queue_overrun, read_deadline_fault, display_slot;
    reg lease_frame_start = 1'b0, lease_line_request = 1'b0;
    always @(posedge ddr_clk) begin
        // The owner commits on the prefetched VS. Sample its new slot before
        // sending the first line to the native read owner.
        lease_frame_start <= read_row_admit && read_frame_start;
        lease_line_request <= read_row_admit && read_line_request;
    end
    iq_frame_slots #(.HEIGHT(V_NUM)) slots (
        .clk(ddr_clk), .cold_reset_n(cold_reset_n), .ddr_ready(ddr_rstn), .session_epoch(session_epoch),
        .row_offer(slot_row_offer), .row_first(slot_row_first), .row_done(ddr_wdone),
        .frame_end(slot_frame_end), .frame_good(slot_frame_good),
        .write_take(slot_write_take), .write_slot(slot_write_slot),
        .display_boundary(read_row_admit && read_frame_start), .display_idle(read_idle),
        .read_fault(read_protocol_fault || read_queue_overrun || read_deadline_fault), .display_valid(frame_visible),
        .display_slot(display_slot), .scan_request(frame_wirq), .slots_closed(slots_closed),
        .fence_req_valid(fence_req_valid), .fence_req_ready(fence_req_ready), .fence_req_slot(fence_req_slot),
        .fence_req_epoch(fence_req_epoch), .fence_req_frame_id(fence_req_frame_id), .fence_req_complete(fence_req_complete),
        .fence_rsp_valid(fence_rsp_valid), .fence_rsp_ready(fence_rsp_ready), .fence_rsp_slot(fence_rsp_slot),
        .fence_rsp_epoch(fence_rsp_epoch), .fence_rsp_frame_id(fence_rsp_frame_id),
        .fence_rsp_quiescent(fence_rsp_quiescent), .fence_rsp_visible(fence_rsp_visible)
    );
'@
    $frame = Replace-One $frame '    wr_buf #(' '    iq_slots_wr_buf #('
    $frame = Replace-Section $frame '(?m)    [ ]*\.frame_wirq +\(  frame_wirq +\)[^\n]*' @'
        .frame_wirq(), .slot_write_take(slot_write_take), .slot_write_slot(slot_write_slot),
        .slot_row_offer(slot_row_offer), .slot_row_first(slot_row_first),
        .slot_frame_end(slot_frame_end), .slot_frame_good(slot_frame_good)
'@
    $frame = Replace-One $frame '    rd_buf #(' '    iq_slots_rd_buf #('
    $frame = Replace-One $frame '.read_admit(read_row_admit),' `
        '.read_admit(read_row_admit), .deadline_fault_core(read_deadline_fault),'
    $frame = Replace-One $frame 'iq_read_line_owner #(.ADDR_WIDTH(CTRL_ADDR_WIDTH), .LINE_ADDR_WIDTH(LINE_ADDR_WIDTH)) read_owner' `
        'iq_slots_read_line_owner #(.ADDR_WIDTH(CTRL_ADDR_WIDTH), .LINE_ADDR_WIDTH(LINE_ADDR_WIDTH), .EXTERNAL_SLOT(1)) read_owner'
    $frame = Replace-One $frame '.clk(ddr_clk), .read_enable(read_row_admit),' `
        '.clk(ddr_clk), .read_enable(read_row_admit && frame_visible),'
    $frame = Replace-One $frame '.frame_start(read_frame_start), .line_request(read_line_request),' `
        '.frame_start(lease_frame_start), .line_request(lease_line_request),'
    $frame = Replace-One $frame '.protocol_fault(), .queue_overrun()' `
        '.protocol_fault(read_protocol_fault), .queue_overrun(read_queue_overrun), .display_slot(display_slot), .idle(read_idle)'
    Save-Derived 'iq_slots_fram_buf.v' $frame 'iq_fram_buf.v'
    $owned += @('iq_frame_slots.v','frame_slot_owner.v','iq_slots_wr_buf.v','iq_slots_rd_buf.v','iq_slots_fram_buf.v')
}

$vsim = Join-Path $ModelsimBin 'vsim.exe'
$toolHashes = @{}
foreach ($name in 'vsim','vlog','vlib') {
    $toolHashes[$name] = (Get-FileHash -LiteralPath (Join-Path $ModelsimBin "$name.exe")).Hash
}
[ordered]@{from_run=$FromRun;inputs=$files;simulator_sha256=$toolHashes;baseline_only=$BaselineOnly.IsPresent} |
    ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8
$saved = @{}
$baselinePass = $false
$leasePass = $false
$ownedPass = $false
$defaultScanPass = $false
$rowCdcPass = $false
$failure = $null
function Assert-Log([string]$Path, [string]$Marker) {
    $text = Get-Content -LiteralPath $Path -Raw
    if ($LASTEXITCODE -ne 0 -or $text -match '(?im)^\s*(?:#\s*)?\*\* (Error|Warning|Fatal)' -or
        $text -notmatch '(?m)Errors: 0, Warnings: 0\s*$' -or $text -match 'Errors: [1-9]|Warnings: [1-9]' -or
        ($Marker -and !$text.Contains($Marker))) { throw "ModelSim check failed: $Path" }
}
Push-Location $run
try {
    foreach ($v in 'LM_LICENSE_FILE','MGLS_LICENSE_FILE') {
        $saved[$v] = [Environment]::GetEnvironmentVariable($v,'Process')
        $value = [Environment]::GetEnvironmentVariable($v,'User')
        if ($value) { [Environment]::SetEnvironmentVariable($v,$value,'Process') }
    }
    & (Join-Path $ModelsimBin 'vlib.exe') work
    if ($LASTEXITCODE) { throw 'vlib failed' }
    $base = @($sharedPaths + $originalPaths | ForEach-Object { Split-Path $_ -Leaf }) + $simSources
    $vlog = Join-Path $ModelsimBin 'vlog.exe'
    & $vlog -sv -work work -timescale 1ns/1ps @base iq_frame_slots_tb.sv 2>&1 | Tee-Object -FilePath baseline_compile.log
    Assert-Log 'baseline_compile.log'
    & $vsim -c -onfinish exit -do 'run -all' work.iq_frame_slots_tb 2>&1 | Tee-Object -FilePath baseline.log
    Assert-Log 'baseline.log' 'REPRO iq_frame_slots_tb old AW=0000000 AR=0000000'
    $baselinePass = $true
    if (!$BaselineOnly) {
        & $vlog -sv -work work -timescale 1ns/1ps '+define+CHECK_SCAN_ACK' sync_vg.v iq_default_scan_start.v iq_default_scan_start_tb.sv 2>&1 |
            Tee-Object -FilePath scan_default_compile.log
        Assert-Log 'scan_default_compile.log'
        & $vsim -c -onfinish exit -do 'run -all' work.iq_scan_start_tb 2>&1 | Tee-Object -FilePath scan_default.log
        Assert-Log 'scan_default.log' 'PASS scan start width=1280 restarts=2'
        $defaultScanPass = $true
        & $vlog -sv -work work -timescale 1ns/1ps '+define+CHECK_OWNED_SLOTS' @owned iq_frame_slots_tb.sv iq_frame_slot_lease_tb.sv iq_slots_read_row_cdc_tb.sv 2>&1 |
            Tee-Object -FilePath owned_compile.log
        Assert-Log 'owned_compile.log'
        & $vsim -c -onfinish exit -do 'run -all' work.iq_read_row_cdc_tb 2>&1 | Tee-Object -FilePath row_cdc.log
        Assert-Log 'row_cdc.log' 'PASS row deadline STOP cannot acknowledge old row; new session rearmed'
        $rowCdcPass = $true
        & $vsim -c -onfinish exit -do 'run -all' work.iq_frame_slot_lease_tb 2>&1 | Tee-Object -FilePath lease.log
        Assert-Log 'lease.log' 'PASS iq_frame_slot_lease_tb'
        $leasePass = $true
        & $vsim -c -onfinish exit -do 'run -all' work.iq_frame_slots_tb 2>&1 | Tee-Object -FilePath owned.log
        Assert-Log 'owned.log' 'PASS iq_frame_slots_tb owned'
        $ownedPass = $true
    }
    foreach ($file in $files) {
        if ((Get-FileHash -LiteralPath $file.path).Hash -ne $file.sha256) { throw "Changed: $($file.path)" }
    }
} catch {
    $failure = $_.Exception.Message
} finally {
    Pop-Location
    foreach ($v in $saved.Keys) { [Environment]::SetEnvironmentVariable($v,$saved[$v],'Process') }
    [ordered]@{
        from_run=$FromRun;baseline_collision_reproduced=$baselinePass
        default_scan_passed=$defaultScanPass;row_cdc_passed=$rowCdcPass
        lease_passed=$leasePass;owned_path_passed=$ownedPass;failure=$failure
        scope='Aligned RGB565 and demo frame-buffer RTL, synthetic native replies and proof. No sensor, PHY, HDMI transmitter, timing or hardware signoff.'
        board_validation='NOT_RUN';timing_signoff='NOT_RUN';bitstream_generated=$false;programmed_hardware=$false
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
}
if ($failure) { throw "$failure (see $run)" }
