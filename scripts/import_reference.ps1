param([Parameter(Mandatory=$true)][string]$ReferenceRoot)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$reference = (Resolve-Path -LiteralPath $ReferenceRoot).Path
$vendorTarget = Join-Path $root 'vendor/DDR3_50H'
$pinTarget = Join-Path $root 'constraints/mes50hp_pins.fdc'
$receipt = Join-Path $root 'docs/reference_import.json'
foreach ($target in @($vendorTarget, $pinTarget, $receipt)) {
    if (Test-Path -LiteralPath $target) { throw "Refusing existing target: $target" }
}
[xml]$idf = Get-Content -LiteralPath (Join-Path $reference 'vendor/DDR3_50H/DDR3_50H.idf') -Raw
$relativeFiles = @('DDR3_50H.idf') + @($idf.ip_inst.file_list.source.file | ForEach-Object { $_.pathname })
foreach ($relative in $relativeFiles) {
    $path = Join-Path $reference "vendor/DDR3_50H/$relative"
    $destination = [IO.Path]::GetFullPath((Join-Path $vendorTarget $relative))
    if (!$destination.StartsWith($vendorTarget+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)) {
        throw "IP path outside destination: $relative"
    }
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing IP source: $path" }
}
$entries = @()
foreach ($relative in $relativeFiles) {
    $origin = Join-Path $reference "vendor/DDR3_50H/$relative"
    $destination = Join-Path $vendorTarget $relative
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $destination -Parent)
    Copy-Item -LiteralPath $origin -Destination $destination
    $hash = (Get-FileHash -LiteralPath $origin -Algorithm SHA256).Hash
    if ((Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash -ne $hash) {
        throw "Copy mismatch: $relative"
    }
    $entries += [ordered]@{ path="vendor/DDR3_50H/$relative"; sha256=$hash }
}
$pinLines = @('# Imported S1 pin subset; status_led uses the old intent_led pins.')
foreach ($line in Get-Content -LiteralPath (Join-Path $reference 'constraints/mes50hp.fdc')) {
    if ($line -match '^define_attribute \{p:(sys_clk|mem_[^}]+|intent_led\[\d\]|cmos[12]_reset|rstn_out)\} ') {
        $pinLines += $line.Replace('p:intent_led[', 'p:status_led[')
    }
}
$pinLines | Set-Content -LiteralPath $pinTarget -Encoding ascii
[ordered]@{
    generated_utc=[DateTime]::UtcNow.ToString('o')
    reference_root=$reference
    ip_files=$entries
    pin_source_sha256=(Get-FileHash -LiteralPath (Join-Path $reference 'constraints/mes50hp.fdc') -Algorithm SHA256).Hash
    pin_subset_sha256=(Get-FileHash -LiteralPath $pinTarget -Algorithm SHA256).Hash
    scope='One-time import only. Normal builds have no dependency on the reference root.'
} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $receipt -Encoding utf8
Write-Output "Imported $($entries.Count) IP inputs and the S1 pin subset."
