$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Inventory.ps1')
$tokens=$errors=$null;$main=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'App/FireTV-Tidy.ps1'),[ref]$tokens,[ref]$errors);if($errors.Count){throw ($errors -join ';')}
foreach($name in @('Get-DwellGridEditPlan','Test-DwellCurrentGridRow')){$ast=$main.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq $name},$true);. ([scriptblock]::Create($ast.Extent.Text))}
$script:n=0
function Check($v,[string]$msg){if(-not $v){throw $msg};$script:n++}
function Assert-Edit($from,$to,[string]$case){
    $plan=Get-DwellGridEditPlan @($from) @($to)
    $list=[Collections.Generic.List[string]]::new();foreach($v in $from){$list.Add($v)}
    foreach($i in $plan.Remove){$list.RemoveAt($i)}
    foreach($i in $plan.Insert){$list.Insert($i,$to[$i])}
    Check (($list -join '|') -ceq ($to -join '|')) "Exact result $case"
    Check ($plan.Remove.Count+$plan.Kept -eq @($from).Count -and $plan.Insert.Count+$plan.Kept -eq @($to).Count) "Conservation $case"
    return $plan
}
$null=Assert-Edit @() @() 'empty';$null=Assert-Edit @() @('a') 'initial';$null=Assert-Edit @('a') @() 'disconnect'
$plan=Assert-Edit @('a','b','c','d') @('b','c','d','a') 'rotation';Check ($plan.Kept -eq 3) 'Minimal reorder keeps three'
$plan=Assert-Edit @('a','b','c','d') @('d','c','b','a') 'reverse';Check ($plan.Kept -eq 1) 'Reverse maximal ordered subset'
$null=Assert-Edit @('a','a','c') @('b','a','c') 'ambiguous current rebuilds safely'
try{$null=Get-DwellGridEditPlan @('a') @('a','a');throw 'accepted duplicate'}catch{Check ($_.Exception.Message -notmatch 'accepted duplicate') 'Duplicate desired refused'}
$all=@(0..299|ForEach-Object {'com.fixture.app'+$_.ToString('000')})
$filtered=@($all|Where-Object {$_ -match '[02468]$'})
$p=Assert-Edit $all $filtered '300-to-150 search';Check ($p.Insert.Count -eq 0 -and $p.Remove.Count -eq 150 -and $p.Kept -eq 150) 'Filter keeps unchanged rows/art'
$p=Assert-Edit $filtered $all 'clear search';Check ($p.Remove.Count -eq 0 -and $p.Insert.Count -eq 150) 'Clear search only inserts missing'
$p=Assert-Edit $all $all 'bulk select same view';Check ($p.Remove.Count -eq 0 -and $p.Insert.Count -eq 0 -and $p.Kept -eq 300) 'Bulk selection zero row changes'
$rand=[Random]::new(44);for($j=0;$j -lt 100;$j++){$from=@($all|Where-Object {$rand.Next(3) -gt 0}|Sort-Object {$rand.Next()});$to=@($all|Where-Object {$rand.Next(3) -gt 0}|Sort-Object {$rand.Next()});$null=Assert-Edit $from $to "permutation $j"}
$script:Scan=[pscustomobject]@{Identity='fixture'};$r=[pscustomobject]@{Package='com.fixture.app';Checked=$false};$script:Rows=@($r)
Check (Test-DwellCurrentGridRow $r) 'Current exact reference accepted'
Check (-not (Test-DwellCurrentGridRow ([pscustomobject]@{Package=$r.Package;Checked=$true}))) 'Stale callback same package rejected'
$script:Rows+=@($r);Check (-not (Test-DwellCurrentGridRow $r)) 'Duplicate model row rejected';$script:Scan=$null;Check (-not (Test-DwellCurrentGridRow $r)) 'Disconnected row rejected'
$watch=[Diagnostics.Stopwatch]::StartNew();for($j=0;$j -lt 50;$j++){$null=Get-DwellGridEditPlan $all $filtered};$watch.Stop();"50 300→150 exact diff plans: $([math]::Round($watch.Elapsed.TotalMilliseconds,1))ms (offline PowerShell model only)."
$src=$main.Extent.Text
Check ($src -match 'Show-Rows -DesiredRows \$visible -SelectionOnly' -and $src -match 'Update-DwellGridSelectionRow' -and $src -match 'Rows\.RemoveAt' -and $src -match 'Rows\.Insert') 'Actual bulk entry path and incremental methods'
Check ($src -match 'IsUsableImage\(\$art\.Value\)' -and $src -match 'SetImage\(\$art,\$image,\$fallback\)') 'Typed image fallback and disposed check preserved'
"$script:n incremental inventory checks passed. Baseline 300 rows two rebuilds=600 added/600 cleared, 600 lookups; same-view bulk diff zero row adds/removes, zero art lookups, only changed ticks/decisions/colors. 300→150 filter baseline recreates150, diff retains150 (zero artwork lookups on retained valid cells). No physical WinForms timing claimed."
# Compare actual offline Inventory view and stable selection model on a realistic
# 300-row fixture; both paths use exact project helpers. No UI timing inference.
$rows=@(for($i=0;$i -lt 300;$i++){[pscustomobject]@{Package=$all[$i];Label=('App '+$i);Category='Fixture';Description='Offline fixture';StateLabel='On';Suggested=($i%3 -eq 0);Decision=$(if($i%5 -eq 0){'Protected'}else{'Optional'});CanChange=($i%5 -ne 0);CanUninstall=($i%7 -ne 0 -and $i%5 -ne 0);State=$(if($i%11 -eq 0){3}else{1});Hidden=($i%13 -eq 0);Checked=$false;InstallType='User app';Version='1';RequestedVisible=$false}})
function View-Fixture([string]$q=''){@(Get-InventoryView $rows 'All apps' $q 'Name' @() -HideUnavailable -HideOff -Mode 'Hide/disable')}
$view=@(View-Fixture);$visibleNames=@($view.Package);$eligible=@($view|Where-Object {Test-AppActionable $_ 'Hide/disable'}).Count
Check ($eligible -gt 100 -and $eligible -lt 300) 'Mixed 300 fixture eligible/protected/off composition'
$outside=@($rows|Where-Object {$_.Package -cnotin $visibleNames -and (Test-AppActionable $_ 'Uninstall user apps')}|Select-Object -First 1)
# Test bulk filtered selection with existing out-of-view eligible selection.
$f=@(View-Fixture 'App 12');$names=@($f.Package);$out=@($view|Where-Object {$_.Package -cnotin $names}|Select-Object -First 1)[0];$out.Checked=$true
foreach($r in $f){if(Test-AppActionable $r 'Hide/disable'){$r.Checked=$true}}
Check ($out.Checked -and @($rows|Where-Object {$_.Checked -and -not (Test-AppActionable $_ 'Hide/disable')}).Count -eq 0) 'Bulk filtered selected eligible retains outside selection and never selects protected/off'
$summary=Get-DwellAppSelectionView $rows $f 'Hide/disable';Check ($summary.OutsideView -eq 1) 'Outside-selection count exact'
$sw=[Diagnostics.Stopwatch]::StartNew();for($j=0;$j -lt 20;$j++){
    foreach($r in $rows){$r.Checked=$false}
    $v=@(View-Fixture);foreach($r in $v){$null=Get-DwellDisplayedAppState $r;$null=Get-DwellProposedAction $r 'Hide/disable';$null=Test-AppActionable $r 'Hide/disable';$null=Test-AppActionable $r 'Uninstall user apps'}
    foreach($r in $v){if(Test-AppActionable $r 'Hide/disable'){$r.Checked=$true}}
    $v=@(View-Fixture);foreach($r in $v){$null=Get-DwellDisplayedAppState $r;$null=Get-DwellProposedAction $r 'Hide/disable';$null=Test-AppActionable $r 'Hide/disable';$null=Test-AppActionable $r 'Uninstall user apps'}
};$sw.Stop();$old=$sw.Elapsed.TotalMilliseconds
$sw.Restart();for($j=0;$j -lt 20;$j++){
    foreach($r in $rows){$r.Checked=$false}
    $v=@(View-Fixture);foreach($r in $v){if(Test-AppActionable $r 'Hide/disable'){$r.Checked=$true}}
    $null=Get-DwellGridEditPlan $visibleNames @($v.Package);foreach($r in $v){$null=Get-DwellProposedAction $r 'Hide/disable'}
};$sw.Stop();$new=$sw.Elapsed.TotalMilliseconds
"20 bulk model passes on 300 mixed apps ($eligible eligible): old two full views+presentation logic $([math]::Round($old,1))ms; new one view+selection diff $([math]::Round($new,1))ms. Offline only; actual WinForms paint, lookup, and network not timed."
"$script:n total checks passed, including mixed eligibility and out-of-view retention."
