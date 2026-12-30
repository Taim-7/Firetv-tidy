$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$root=Split-Path $PSScriptRoot
$uiPath=Join-Path $root 'App/InterfacePanel.ps1'
$mainPath=Join-Path $root 'App/FireTV-Tidy.ps1'
$ui=Get-Content $uiPath -Raw;$main=Get-Content $mainPath -Raw
$checks=0
function Check($Condition,[string]$Name){if(-not $Condition){throw "FAIL: $Name"};$script:checks++}
foreach($file in @($uiPath,$mainPath)){$tokens=$null;$err=$null;$ast=[Management.Automation.Language.Parser]::ParseFile($file,[ref]$tokens,[ref]$err);Check ($err.Count -eq 0) "parse $file";if($file -ceq $uiPath){foreach($name in @('Get-DwellWrapHeight','Get-DwellMeasuredContentHeight','Get-DwellVisibleRowSeed')){$fn=$ast.Find({param($x)$x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -ceq $name},$true);. ([scriptblock]::Create($fn.Extent.Text))}}}
function Row([string]$Type,[double]$Height){[pscustomobject]@{SizeType=$Type;Height=$Height}}
function Flow([int[]]$Widths,[int]$Available,[double]$Scale){
    $items=@($Widths|ForEach-Object{[pscustomobject]@{Width=[int](($_+8)*$Scale);Height=[int](44*$Scale);Visible=$true;BreakAfter=$false}})
    Get-DwellWrapHeight $items $Available ([int](6*$Scale))
}
Check ((Get-DwellMeasuredContentHeight @((Row Absolute 54),(Row Absolute 54),(Row Absolute 0),(Row Percent 100)) 10 96) -eq 214) 'row sum includes actual fixed heights and one useful viewport'
Check ((Get-DwellMeasuredContentHeight @((Row Absolute 21.2),(Row Absolute 21.2),(Row Percent 100)) 6 32) -eq 82) 'round upward, no underneath clipped pixels'
Check ((Get-DwellMeasuredContentHeight @((Row Absolute -1),(Row Percent 100)) 0 0) -eq 0) 'nonnegative bounds'
Check ((Get-DwellVisibleRowSeed 82 $true 30) -eq 82) 'wrapped connection status never resets each timer tick'
Check ((Get-DwellVisibleRowSeed 82 $false 30) -eq 0) 'hidden status collapses'
Check ((Get-DwellVisibleRowSeed 0 $true 37) -eq 37) 'visible status seeds at current DPI'
Check ($ui.Contains('Add-PixelRow $toolsLayout 378')) 'tool page uses fixed measured content host rather than a single percentage body'
Check ($ui -match 'DwellToolCards' -and $ui -match 'Update-DwellMeasuredTable \$child' -and $ui -match 'Get-DwellMeasuredContentHeight @\(\$child.RowStyles\)') 'actual nested tool row heights propagate'
Check ($ui -match 'Docked tool-card buttons and review checkboxes' -and $ui -match 'Get-DwellMeasureText \$child \(\[Math\]::Max\(1,\$available-\$inset\)\) -Button') 'direct button and checkbox text measured'
Check ($ui -match '\$modalContent=\$Table.Parent -is \[Windows.Forms.Form\] -and -not \[object\]::ReferenceEquals\(\$Table.Parent,\$script:Form\)' -and $ui -match '\-or \$modalContent') 'modal content table scroll, not main shell'
Check ($ui -match "Add-DwellToolCard 'Control TV screen'" -and $ui -notmatch "New-TidyMenuItem 'TV screen controls…" -and $ui -match '\$copyActivity=New-Button ''Copy diagnostics''' -and $ui -notmatch '\$restoreDiagnostics=New-Button') 'duplicate direct commands removed, canonical screen controls and diagnostics retained'
Check ($main -match '(?s)function Select-DiscoveryScope.*?Set-TidyTheme \$dialog.*?ShowDialog\(\$script:Form\)' -and $main -match '(?s)function Confirm-Plan.*?AutoScaleMode=''Dpi''.*?\$dialog.AcceptButton=\$no; \$dialog.CancelButton=\$no') 'network dialog dark DPI theme; reviewed writes still default Cancel'
# Source budgets use the real control factory widths and margins. Text-height
# floors below are conservative model inputs, not measured Windows glyph extents.
foreach($spec in @(@(1024,720,1.25),@(1366,850,1.25),@(1920,1080,1.5))){
 $w=[int]$spec[0];$h=[int]$spec[1];$s=[double]$spec[2]
 $width=$w-[int](50*$s);$header=Flow @(92,96,80,99,112,90) $width $s
 $viewport=$h-[int](46*$s)-$header-[int](58*$s)
 $body=[int](96*$s);$margin=[int](22*$s)
 $content=@{
   Connect=@((Row Absolute (Flow @(135,143,228) $width $s)),(Row Absolute (Flow @(285,95,178,110) $width $s)),(Row Absolute (100*$s)))
   Launcher=@((Row Absolute (70*$s)),(Row Absolute (Flow @(210,182,164,156,198,183) $width $s)),(Row Percent 100))
   DNS=@((Row Absolute (62*$s)),(Row Absolute (Flow @(180) $width $s)),(Row Absolute (34*$s)),(Row Percent 100),(Row Absolute (80*$s)),(Row Absolute (Flow @(220,175,155,176,116) $width $s)),(Row Absolute (40*$s)),(Row Absolute (Flow @(215,135) $width $s)))
   Recovery=@((Row Absolute (34*$s)),(Row Absolute (82*$s)),(Row Percent 100),(Row Absolute (Flow @(165,180,155) $width $s)))
   PCSetup=@((Row Absolute (44*$s)),(Row Absolute (Flow @(170,140) $width $s)),(Row Absolute (42*$s)),(Row Absolute (51*$s)),(Row Absolute (Flow @(170,191) $width $s)),(Row Absolute (Flow @(175,175) $width $s)),(Row Percent 100))
   Diagnostics=@((Row Percent 100),(Row Absolute (Flow @(170,195,145) $width $s)))
 }
 foreach($name in $content.Keys){
   $minimum=Get-DwellMeasuredContentHeight $content[$name] $margin $body
   Check ($minimum -ge $margin) "$name sensible actual row floor at $w x $h $s"
   if($name -eq 'DNS'){Check ($minimum -gt $body) 'DNS keeps reader, result and actions distinct'}
   Write-Output ("MODEL {0} {1}x{2} @{3:P0}: content minimum {4}px, page viewport {5}px; scroll {6}px" -f $name,$w,$h,$s,$minimum,$viewport,[Math]::Max(0,$minimum-$viewport))
 }
 # At 125%, even seven cards (one conditional) need 7*54*1.25 plus outer
 # notice/margins. The old percent body reserved only 96*1.25.
 $cards=Get-DwellMeasuredContentHeight @(1..7|ForEach-Object{Row Absolute (54*$s)}) 0 0
 $old=Get-DwellMeasuredContentHeight @((Row Absolute (42*$s)),(Row Percent 100),(Row Absolute (8*$s))) $margin $body
 $fixed=Get-DwellMeasuredContentHeight @((Row Absolute (42*$s)),(Row Absolute $cards)) $margin $body
 Check ($fixed -gt $old -and $fixed -ge $cards) "nested tool height includes all seven rows including contextual recovery $w"
 Write-Output ("MODEL TV tools {0}x{1} @{2:P0}: before reserve {3}px, actual card content {4}px, new reserve {5}px." -f $w,$h,$s,$old,$cards,$fixed)
}
"PASS $checks non-Apps responsive and route assertions (source/geometry only; no native WinForms)."
