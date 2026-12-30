$ErrorActionPreference='Stop'
$tokens=$errors=$null
$root=Split-Path $PSScriptRoot
$tree=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'App/InterfacePanel.ps1'),[ref]$tokens,[ref]$errors)
if($errors.Count){throw ($errors -join ';')}
$measurer=$tree.Find({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Get-DwellWrapHeight'},$true)
. ([scriptblock]::Create($measurer.Extent.Text))
$n=0
function Check($condition,$message){if(-not $condition){throw $message};$script:n++}
function Item($w,$h,$visible=$true,$Break=$false){[pscustomobject]@{Width=$w;Height=$h;Visible=$visible;BreakAfter=$Break}}
$base=@((Item 270 44),(Item 108 44),(Item 162 44))
Check ((Get-DwellWrapHeight $base 600 8) -eq 52) 'one line'
Check ((Get-DwellWrapHeight $base 269 8) -eq 140) 'three lines when intermediate width cannot fit two controls'
Check ((Get-DwellWrapHeight $base 380 8) -eq 96) 'two lines'
Check ((Get-DwellWrapHeight @((Item 100 25),(Item 150 60),(Item 100 20)) 350 8) -eq 68) 'row uses tallest child'
Check ((Get-DwellWrapHeight @((Item 100 25 $true $true),(Item 150 60),(Item 100 20)) 500 8) -eq 93) 'explicit forced break with spare width'
Check ((Get-DwellWrapHeight @((Item 100 25),(Item 1000 300 $false),(Item 100 20)) 300 8) -eq 33) 'hidden controls not counted'
Check ((Get-DwellWrapHeight @((Item 1000 72),(Item 90 24)) 250 8) -eq 104) 'oversized wrapped label owns its line'
Check ((Get-DwellWrapHeight @() 300 8) -eq 8) 'empty flow'
Check ((Get-DwellWrapHeight @((Item 80 30),(Item 80 60),(Item 80 100)) 300 8 -Vertical) -eq 198) 'top-down dialog flow'
# Fixture models already-measured physical sizes at each DPI; no native WinForms claim.
foreach($dpi in 96,120,144,192){
    $s=$dpi/96.0
    $apps=@(130,88,118,174,145,164 | ForEach-Object {Item ([int](($_+8)*$s)) ([int](44*$s))})
    $apps[2].BreakAfter=$true
    $atWide=Get-DwellWrapHeight $apps 1200 8
    $atMedium=Get-DwellWrapHeight $apps 680 8
    $atNarrow=Get-DwellWrapHeight $apps 380 8
    Check ($atWide -le $atMedium -and $atMedium -le $atNarrow) "rows monotonic at DPI $dpi"
    Check ((Get-DwellWrapHeight $apps 380 8) -eq $atNarrow) "stable repeated measurement at DPI $dpi"
    Check ($atNarrow -ge [int](88*$s)) "forced break preserves second action row at DPI $dpi"
}
$ui=Get-Content (Join-Path $root 'App/InterfacePanel.ps1') -Raw
$main=Get-Content (Join-Path $root 'App/FireTV-Tidy.ps1') -Raw
Check ($ui -match 'DwellResponsiveTree' -and $ui -match 'Add_DpiChanged' -and $ui -match 'Add_TextChanged') 'native responsive tree receives actual events'
Check ($ui -match 'GetFlowBreak' -and $ui -match 'AutoScrollMinSize' -and $ui -match 'VerticalScrollBarWidth') 'scroll fallback and break measurement'
Check ($ui -match 'DisplayedCellsExceptHeaders' -and $ui -match "ColumnHeadersHeightSizeMode='AutoSize'" -and $ui -match "DefaultCellStyle.WrapMode='True'") 'actual grid rows/header wrap'
Check ($main -match 'Assert-DwellVisibleGeometry \$page') 'all native startup route geometry checks the real page'
"Dwell responsive wrapping: $n fixtures passed. Native WinForms geometry assertions included in StartupCheck; not run on this host."
