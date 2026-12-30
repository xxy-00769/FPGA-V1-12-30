param([Parameter(Mandatory=$true)][string]$ReferenceRoot)
$ErrorActionPreference = 'Stop'
$src = (Resolve-Path -LiteralPath $ReferenceRoot).Path
$top = 'source/rtl/hdmi_ddr_ov5640_top.v'
$fdc = 'hdmi_ddr_ov5640_top.fdc'
$pds = Join-Path $src 'HDMI_DDR3_OV5640_test.pds'
$project = [IO.File]::ReadAllText($pds)
$design = @([regex]::Matches($project, '(?m)^\s*\(_(?:file|ip) "(source/rtl/[^"]+\.(?:v|idf))"') |
    ForEach-Object { $_.Groups[1].Value })
if ($design.Count -ne 21 -or $design[0] -ne $top -or
    @($design -like '*.idf').Count -ne 4) { throw 'Unexpected demo project inputs' }
$files = $design + $fdc
foreach ($idf in $design -like '*.idf') {
    [xml]$ip = Get-Content -LiteralPath (Join-Path $src $idf) -Raw
    $dir = $idf.Substring(0, $idf.LastIndexOf('/')+1)
    $files += @($ip.ip_inst.file_list.source.file | ForEach-Object { $dir + $_.pathname })
}
foreach ($file in $files) {
    if ($file -notmatch '^[a-zA-Z0-9_./]+$' -or $file -match '\.\.|^/' -or
        !(Test-Path -LiteralPath (Join-Path $src $file) -PathType Leaf)) {
        throw "Invalid source: $file"
    }
}
foreach ($cam in 0,1) {
    $dest = Join-Path $PSScriptRoot "official_cam$cam"
    if (Test-Path -LiteralPath $dest) { throw "Refusing existing import: $dest" }
    $null = New-Item -ItemType Directory -Path $dest
    $inputs = foreach ($file in $files) {
        $from = Join-Path $src $file
        $to = Join-Path $dest $file
        $null = New-Item -ItemType Directory -Path (Split-Path $to -Parent) -Force
        $original = (Get-FileHash -LiteralPath $from).Hash
        if ($cam -eq 1 -and $file -eq $top) {
            # Preserve every non-ASCII byte in the original Chinese comments.
            $encoding = [Text.Encoding]::GetEncoding(28591)
            $code = [IO.File]::ReadAllText($from, $encoding)
            $a = '(?m)^`define CMOS_1\b'
            $b = '(?m)^//`define CMOS_2\b'
            if ([regex]::Matches($code,$a).Count -ne 1 -or [regex]::Matches($code,$b).Count -ne 1) {
                throw 'Unexpected CMOS selector'
            }
            $code = ($code -creplace $a,'//`define CMOS_1') -creplace $b,'`define CMOS_2'
            [IO.File]::WriteAllText($to,$code,$encoding)
        } else {
            [IO.File]::Copy($from,$to)
            if ((Get-FileHash -LiteralPath $to).Hash -ne $original) { throw "Copy failed: $file" }
        }
        [ordered]@{path=$file;reference_sha256=$original;sha256=(Get-FileHash -LiteralPath $to).Hash}
    }
    [ordered]@{
        camera_id=$cam;top='hdmi_ddr_ov5640_top';sources=$design;constraint=$fdc
        reference_project_sha256=(Get-FileHash -LiteralPath $pds).Hash;inputs=$inputs
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $dest 'import.json') -Encoding ascii
    Write-Output "Imported $($inputs.Count) files into $dest"
}
