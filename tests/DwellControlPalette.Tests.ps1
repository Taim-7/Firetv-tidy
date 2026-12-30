$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$source=Get-Content -LiteralPath (Join-Path $root 'Windows/GridCellBridge.cs') -Raw
# Compile the exact portable palette class from the application, not a second color table.
$start=$source.IndexOf('public static class DwellPalette');$end=$source.IndexOf('public class DwellButton',$start)
if($start -lt 0 -or $end -le $start){throw 'The actual typed palette is missing.'}
Add-Type -TypeDefinition ('using System; using System.Drawing;'+[Environment]::NewLine+$source.Substring($start,$end-$start))
function Get-Luminance($Color){
    $parts=@($Color.R,$Color.G,$Color.B)|ForEach-Object {$v=[double]$_/255;if($v -le 0.04045){$v/12.92}else{[Math]::Pow(($v+0.055)/1.055,2.4)}}
    return (0.2126*$parts[0]+0.7152*$parts[1]+0.0722*$parts[2])
}
function Get-Contrast($Fg,$Bg){$a=Get-Luminance $Fg;$b=Get-Luminance $Bg;return ([Math]::Max($a,$b)+0.05)/([Math]::Min($a,$b)+0.05)}
$script:cases=0
function Assert-Contrast($Name,$Ink,$Fill){$ratio=Get-Contrast $Ink $Fill;if($ratio -lt 4.5){throw "$Name failed: $ratio"};$script:cases++;Write-Output ('{0}: {1:N2}:1' -f $Name,$ratio)}
foreach($role in @(@('Secondary',[DwellPalette]::Raised,[DwellPalette]::Ink),@('Primary',[DwellPalette]::Primary,[DwellPalette]::PrimaryInk),@('Active navigation',[DwellPalette]::Selected,[DwellPalette]::AccentInk),@('Idle navigation',[DwellPalette]::Surface,[DwellPalette]::Ink))){
    foreach($state in @(@('ready',$true,$false,$false),@('hover',$true,$true,$false),@('pressed',$true,$true,$true),@('disabled',$false,$false,$false),@('disabled stale hover',$false,$true,$true))){
        $fill=[DwellPalette]::ButtonFill($state[1],$role[1],$state[2],$state[3]);$ink=[DwellPalette]::ButtonInk($state[1],$role[2]);Assert-Contrast "$($role[0]) $($state[0])" $ink $fill
    }
}
Assert-Contrast 'Passive selected TV address' ([DwellPalette]::DisabledInk) ([DwellPalette]::DisabledSurface)
Assert-Contrast 'Owner-draw unavailable grid action' ([DwellPalette]::DisabledInk) ([DwellPalette]::DisabledSurface)
Assert-Contrast 'Grid selected text' ([DwellPalette]::Ink) ([DwellPalette]::Selected)
Assert-Contrast 'Menu disabled text' ([DwellPalette]::DisabledInk) ([DwellPalette]::Raised)
Assert-Contrast 'Busy scan phase' ([DwellPalette]::Accent) ([DwellPalette]::Raised)
Assert-Contrast 'Footer status' ([DwellPalette]::Muted) ([DwellPalette]::Surface)
if($source -notmatch 'ControlStyles.UserPaint\|ControlStyles.AllPaintingInWmPaint' -or $source -notmatch 'protected override void OnEnabledChanged' -or $source -notmatch 'ButtonInk\(Enabled,ForeColor\)' -or $source -notmatch 'DwellGridCellBridge' -or $source -notmatch 'e.Handled=true' -or $source -notmatch 'DisplayRectangle' -or $source -notmatch 'AccessibleRole.ProgressBar'){throw 'The tested palette is not bound to all expected control paint routes.'}
$app=Get-Content -LiteralPath (Join-Path $root 'App/InterfacePanel.ps1') -Raw
foreach($pattern in @('New-Object DwellProgress','\[DwellGridActionPainter\]::SetDarkActionPainting','\$script:Address.Visible=\(-not \$script:Busy\)','\$script:BusyAddress.Visible=\$script:Busy','\$script:DwellScanPhase.Visible=\$script:Busy','New-Object DwellMenuRenderer','\[DwellPalette\]::Primary')){if($app -notmatch $pattern){throw "UI integration absent: $pattern"}}
$main=Get-Content -LiteralPath (Join-Path $root 'App/FireTV-Tidy.ps1') -Raw
if($main -notmatch '\$control.Enabled=-not \$Value' -or $main -notmatch '\$script:Stop.Enabled=\$Value'){throw 'Busy safety gating changed.'}
Write-Output "$script:cases actual C# palette contrast cases and source route checks passed. Windows native painting not executed here."
if($app -notmatch '\$script:HideOff.Checked=\$false;' -or $app -notmatch '\$script:HideUnavailable.Checked=\$false;' -or $app -notmatch '\$script:Filter.SelectedItem=\x27All apps\x27'){throw 'Fresh All apps must show every genuinely scanned row, and Show all must reset filters.'}
if($main -notmatch 'DwellIconDefinitions.ContainsKey\(\$key\)' -or $main -notmatch "DwellFallbackIcons\['blank'\]" -or $main -match 'DrawString\(\$letter'){throw 'Unknown app artwork must be honest blank and known artwork must use exact index.'}
Write-Output 'Fresh All apps and authentic/blank image routes checked.'
