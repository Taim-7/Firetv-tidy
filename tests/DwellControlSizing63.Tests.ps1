$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$root=Split-Path $PSScriptRoot
$css=[IO.File]::ReadAllText((Join-Path $root 'Windows/GridCellBridge.cs'))
$ui=[IO.File]::ReadAllText((Join-Path $root 'App/InterfacePanel.ps1'))
$main=[IO.File]::ReadAllText((Join-Path $root 'App/FireTV-Tidy.ps1'))
$checks=0
function Check([bool]$ok,[string]$name){if(-not $ok){throw "FAIL $name"};$script:checks++}
# Compile only the actual pure metric class (not a substitute for native painting).
$start=$css.IndexOf('public static class DwellButtonLayout')
$end=$css.IndexOf('public class DwellComboBox',$start)
if($start -lt 0 -or $end -le $start){throw 'Shared metric class missing'}
Add-Type -TypeDefinition ("using System;"+[Environment]::NewLine+$css.Substring($start,$end-$start))
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'App/InterfacePanel.ps1'),[ref]$tokens,[ref]$errors)
Check ($errors.Count -eq 0) 'PowerShell parser clean'
$func=$ast.Find({param($x)$x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -ceq 'Get-DwellWrapHeight'},$true);. ([scriptblock]::Create($func.Extent.Text))
foreach($dpi in 96,120,144,192){
 $s=$dpi/96.0;$h=[DwellButtonLayout]::StandardHeight($dpi);$font=[int][Math]::Ceiling(14*$s)
 Check ($h -eq [int][Math]::Round(36*$s)) "consistent 36-logical-height at $dpi dpi"
 Check (([DwellButtonLayout]::FitHeight($dpi,$font,$font,0)) -eq $h) "one-line text never shrinks below common height at $dpi"
 $wrapped=3*$font
 $fit=[DwellButtonLayout]::FitHeight($dpi,$font,$wrapped,0)
 Check ($fit -ge $wrapped+2*[DwellButtonLayout]::VerticalInset($dpi) -and $fit -gt $h) "three lines have actual paint height at $dpi"
 Check (([DwellButtonLayout]::FitHeight($dpi,$font,$wrapped,12)) -eq $fit+12) "explicit vertical padding respected $dpi"
 foreach($input in @([int](22*$s),[int](25*$s),$h,$h+6)){
  $top=[DwellButtonLayout]::InputMarginTop($dpi,$input);$bottom=[DwellButtonLayout]::InputMarginBottom($dpi,$input)
  Check ($top -ge 0 -and $bottom -ge $top -and $bottom-$top -le 1) "centred input tolerance $dpi size $input"
  Check (($input+$top+$bottom) -eq [Math]::Max($h,$input)+2*[DwellButtonLayout]::Scale(4,$dpi)) "uniform action band $dpi size $input"
 }
}
Check ($css -match 'DwellButtonLayout.HorizontalInset\(DeviceDpi\)' -and $css -match 'DwellButtonLayout.VerticalInset\(DeviceDpi\)' -and $css -match 'Padding.Left' -and $ui -match 'Get-DwellButtonFitHeight \$child \$target') 'actual paint and flow sizing share metric'
Check ($ui -match 'Get-DwellButtonFitHeight \$child \$available' -and $ui -match 'InputMarginTop\(\$Dpi,\$Control.Height\)') 'docked/modal controls use matching sizing'
Check ($ui -match '\$filters.Controls.AddRange\(@\(\(New-Text ''Search''\),\$script:Search,\$script:Filter,\$clearSearch,\$showAllApps,\$refreshScan,\$appOptions,\$appMenu\)\)' -and $ui -match 'App details \(show / hide\)' -and $ui -match '\$showAllApps.Add_Click\(\{Reset-DwellInventoryFilters\}\)') 'accepted visible Clear/Reset and compact toolbar; informational details grouped'
Check ($ui -match '\$modeBar.Controls.AddRange\(@\(\(New-Text ''TV action''\),\$script:ActionMode,\$tickVisible,\$clear,\$suggest,' -and $ui -match '\$actions.Controls.AddRange\(@\(\$apply,\$retainedAppsMenu\)\)') 'all safety-critical action choices and confirmation remain direct'
Check ($main -match '\$dialog.AcceptButton=\$no; \$dialog.CancelButton=\$no') 'modal default remains Cancel'
# Derived from old 9-control source budgets and new 8-control source explicit widths.
# Approximate glyph padding conservatively; actual WinForms additionally measures
# labels and wraps when necessary. No physical Windows assertion.
$before=57,208,164,78,93,128,108,132,114
$after=57,133,138,63,102,80,82,102
$mode=72,226,153,100,146
foreach($spec in @(@(1024,720,1.25),@(1366,850,1.25),@(1920,1080,1.5))){
 $w=$spec[0];$h=$spec[1];$s=$spec[2];$inner=$w-[int](54*$s)
 $rowHeight=[DwellButtonLayout]::StandardHeight([int](96*$s))+2*[DwellButtonLayout]::Scale(4,[int](96*$s))
 function Make-Items($widths){@($widths|ForEach-Object{[pscustomobject]@{Width=[int]($_*$s);Height=$rowHeight;Visible=$true;BreakAfter=$false}})}
 $old=Get-DwellWrapHeight (Make-Items $before) $inner;$new=Get-DwellWrapHeight (Make-Items $after) $inner
 $stage=Get-DwellWrapHeight (Make-Items $mode) $inner
 # Root's contextual recovery change leaves five main buttons instead of six:
 # exact logical preferred widths plus margin and illustrative disconnected badge.
 $oldNav=Get-DwellWrapHeight (Make-Items @(116,102,86,105,118,94,98,120)) $inner
 $newNav=Get-DwellWrapHeight (Make-Items @(116,102,86,105,118,98,120)) $inner
 Check ($newNav -le $oldNav) "five-button current nav budget $w"
 Write-Output ("MODEL nav {0}x{1}: six-button header {2}px -> five-button header {3}px (status label may wrap)" -f $w,$h,$oldNav,$newNav)
 Check ($new -le $old) "default Apps toolbar does not consume more rows $w"
 if($w -eq 1024){Check ($new -eq $rowHeight) "modeled compact search row fits at1024/125; native wrapping remains fallback"}
 Check ($stage -ge $rowHeight) "staging retains a complete direct row $w"
 Write-Output ("MODEL Apps {0}x{1} scale{2}: search bands {3}px -> {4}px; +{5}px table height if viewport unchanged; action band {6}px" -f $w,$h,$s,$old,$new,($old-$new),$stage)
}
"PASS $checks actual metric and source-model assertions (not native WinForms runtime)."
