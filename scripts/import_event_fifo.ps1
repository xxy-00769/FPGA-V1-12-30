param(
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string]$StagingRun
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$ip = 'ip/module_ip/ipml_flex_ram/ipml_flex_ram_eval/ipml_fifo'
$library = 'arch/vendor/pango/verilog/simulation'
$vendor = if ($StagingRun) {
    $staging = Join-Path $root "build_runs/$StagingRun"
    if (Test-Path -LiteralPath $staging) { throw "Refusing existing run: $staging" }
    Join-Path $staging 'vendor/event_fifo'
} else {
    Join-Path $root 'vendor/event_fifo'
}
if (Test-Path -LiteralPath $vendor) { throw "Refusing existing directory: $vendor" }

# Render only the public RTL templates for this fixed Logos DRM18K instance.
$parameters = @{MODE_9K = 0; MODE_18K = 1}
function Render-Template($node) {
    foreach ($child in $node.ChildNodes) {
        switch ($child.NodeType.ToString()) {
            'Text' { $child.Value }
            'CDATA' { $child.Value }
            'Whitespace' { $child.Value }
            'Comment' {}
            'Element' {
                switch ($child.LocalName) {
                    'name' {}
                    'iname' { 'event_fifo' }
                    'value' {
                        $key = $child.GetAttribute('param')
                        if (!$parameters.ContainsKey($key) -or $child.GetAttribute('type') -ne 'bool') {
                            throw "Unsupported template value: $key"
                        }
                        $child.InnerText.Replace('%v', [string]$parameters[$key])
                    }
                    'show' {
                        $key = $child.GetAttribute('param')
                        if (!$parameters.ContainsKey($key)) { throw "Unknown template branch: $key" }
                        if ($parameters[$key]) { Render-Template $child }
                    }
                    default { throw "Unsupported template element: $($child.LocalName)" }
                }
            }
            default { throw "Unsupported template node: $($child.NodeType)" }
        }
    }
}

function Adapt-DrmTemplate([string]$text) {
    foreach ($port in @('A', 'B')) {
        $side = if ($port -eq 'A') { 'wr' } else { 'rd' }
        $width = "ADDR_WIDTH_$port"
        $bus = "${side}_addr_bus"
        # The depth-cascade case statements contain unused indexing expressions
        # at width+0 and width+1 for a non-cascaded RAM; give them defined bits.
        $pattern = "\[$width-1:0\](\s+$bus\s*;)"
        $declaration = [regex]::Matches($text, $pattern)
        if ($declaration.Count -ne 1) { throw "Unexpected declaration: $bus" }
        $before = $declaration[0].Value
        $after = "[$width+1:0]" + $declaration[0].Groups[1].Value +
            "`nassign ${bus}[$width+1:$width] = 2'b00;"
        $text = $text.Replace($before, $after)
    }
    $portPattern = '(?m)^([ \t]*\.RSTB[ \t]+\(rd_rst[ \t]+\))[ \t]*(?=\r?$)'
    if ([regex]::Matches($text, $portPattern).Count -ne 1) {
        throw 'Unexpected DRM18K read reset port'
    }
    [regex]::Replace($text, $portPattern, ('$1,' + "`n                .WWCONF             ()"))
}

$files = [ordered]@{}
foreach ($name in @('ipml_fifo_v1_14', 'ipml_fifo_ctrl_v1_14', 'ipml_sdpram_v1_13')) {
    $files["${name}_event_fifo.v"] = "$ip/rtl/$name.v.xml"
}
$files['GTP_DRM18K.v'] = "$library/GTP_DRM18K.v"
$outputs = @(
    foreach ($name in $files.Keys) {
        $source = Join-Path $PdsHome $files[$name]
        $bytes = if ($source.EndsWith('.xml')) {
            $xml = [System.Xml.XmlDocument]::new()
            $xml.PreserveWhitespace = $true
            $xml.Load($source)
            if ($xml.DocumentElement.LocalName -ne 'ipc') { throw "Not an IPC template: $source" }
            $verilog = (Render-Template $xml.DocumentElement) -join ''
            if ($verilog -notmatch '(?m)^module\s' -or $verilog -notmatch '(?m)^endmodule\b') {
                throw "Incomplete rendered template: $source"
            }
            if ($name -like 'ipml_sdpram*') { $verilog = Adapt-DrmTemplate $verilog }
            [Text.UTF8Encoding]::new($false).GetBytes($verilog)
        } else {
            [IO.File]::ReadAllBytes($source)
        }
        [pscustomobject]@{
            name = $name; bytes = [byte[]]$bytes
            source = $files[$name]; source_sha256 = (Get-FileHash -LiteralPath $source).Hash
        }
    }
)
$null = New-Item -ItemType Directory -Path $vendor
$receipt = foreach ($output in $outputs) {
    $destination = Join-Path $vendor $output.name
    [IO.File]::WriteAllBytes($destination, $output.bytes)
    [ordered]@{
        path = "vendor/event_fifo/$($output.name)"
        pds_relative_source = $output.source
        source_sha256 = $output.source_sha256
        sha256 = (Get-FileHash -LiteralPath $destination).Hash
        rendered_template = $output.source.EndsWith('.xml')
    }
}
[ordered]@{
    pds_version = '2025.2'
    ip = 'Logos DRM Based FIFO 1.14'
    template_parameters = $parameters
    ram_rtl_adaptations = @('Zero-extend unused depth-cascade select indices',
                            'Explicitly leave single-writer DRM18K WWCONF output open')
    configuration = 'ASYNC, 128 x 512 symmetric, no prefetch or output register'
    ddr_compatibility_claim = $false
    inputs = @($receipt)
} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $vendor 'provenance.json') -Encoding ascii
