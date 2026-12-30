# Recommendations: actual source-derived labels and scope, no TV or native GUI.
$ErrorActionPreference='Stop';$root=Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Inventory.ps1')
$tokens=$errors=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'App/InterfacePanel.ps1'),[ref]$tokens,[ref]$errors)
if($errors.Count){throw ($errors -join ';')}
foreach($name in 'Get-DwellRecommendedPresentation','Format-DwellRecommendedReview','Get-DwellTaskWorkspaceState','Format-DwellCleanupResult'){
 $node=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq $name},$true);. ([scriptblock]::Create($node.Extent.Text))
}
$script:n=0
function Check($v,[string]$reason){if(-not $v){throw $reason};$script:n++}
function Item($p,$verb){[pscustomobject]@{Package=$p;Label=$p;Action=$verb;Reason='Fixture reason'}}
function Plan($method,$disable,$uninstall,$unavailable=0){
 $d=@(for($i=0;$i -lt $disable;$i++){Item ('com.fixture.d'+$i) 'Turn off'})
 $u=@(for($i=0;$i -lt $uninstall;$i++){Item ('com.fixture.u'+$i) 'Remove for user'})
 $b=@(for($i=0;$i -lt $unavailable;$i++){Item ('com.fixture.b'+$i) 'Unavailable'})
 [pscustomobject]@{Identity=[pscustomobject]@{Id='fixture';Fingerprint='fixture'};Method=$method;Items=@($d+$u);Packages=@($d|ForEach-Object Package);RemovalPackages=@($u|ForEach-Object Package);RemovalItems=$u;Unavailable=$b}
}
$no=Get-DwellRecommendedPresentation $null;Check (-not $no.Valid -and $no.Count -eq 0 -and $no.ConfirmButton -ceq 'Cancel') 'Missing preview not presented as actionable'
$p=Plan 'Disable' 0 0 4;$v=Get-DwellRecommendedPresentation $p;Check ($v.Valid -and $v.Count -eq 0 -and $v.Summary -ceq '0 ready · 4 unavailable' -and $v.ConfirmButton -ceq 'Cancel') 'Unavailable only not offered a false review or restore'
$p=Plan 'Disable' 2 0 1;$v=Get-DwellRecommendedPresentation $p;$r=Format-DwellRecommendedReview $p
Check ($v.TurnOff -eq 2 -and $v.Remove -eq 0 -and $v.Summary -match 'Disable on TV: 2' -and $v.ReviewLabel -ceq 'Review disabling 2 apps…') 'Disable visible scope exact'
Check ($v.AccessibleName -match 'disabling 2 apps' -and $v.Effect -match 'App data stays' -and $v.Effect -match 'may refuse restoration') 'Disable accessibility describes conditional state restoration only'
Check ($v.ConfirmButton -ceq 'Disable these on TV' -and $r -match 'No apps are uninstalled' -and $r -match 'DISABLE ON TV' -and $r -match 'Undo record' -and $r -notmatch 'app data may be lost') 'Disable-only confirmation does not falsely mention deletion'
$p=Plan 'Hide' 1 0;$v=Get-DwellRecommendedPresentation $p;$r=Format-DwellRecommendedReview $p
Check ($v.OffAction -ceq 'Hide on TV lists (legacy)' -and $v.ReviewLabel -ceq 'Review hiding 1 app…' -and $v.ConfirmButton -ceq 'Hide these on TV' -and $r -match 'not merely the Dwell Home tile') 'Legacy hide distinct from launcher-local visibility'
$p=Plan 'Disable' 0 1 0;$v=Get-DwellRecommendedPresentation $p;$r=Format-DwellRecommendedReview $p
Check ($v.Remove -eq 1 -and $v.ReviewLabel -ceq 'Review uninstalling 1 app…' -and $v.AccessibleName -match 'for this TV user' -and $v.ConfirmButton -ceq 'Uninstall for this user') 'Uninstall-only exact user scope visible and accessible'
Check ($v.Effect -match 'app data may be lost' -and $v.Effect -match 'separate retained-app receipt' -and $v.Effect -match 'recovery is not guaranteed' -and $v.Effect -notmatch 'reversible|app data stays') 'No false reversible or data preservation assurance for uninstall'
Check ($r -match 'UNINSTALL FOR THIS TV USER' -and $r -match 'app data may be lost' -and $r -match 'same TV, firmware and APK' -and $r -notmatch 'Undo record is saved before changing the app state|No apps are uninstalled' ) 'Uninstall-only review distinguishes actual retained firmware receipt'
$p=Plan 'Disable' 1 2 3;$v=Get-DwellRecommendedPresentation $p;$r=Format-DwellRecommendedReview $p
Check ($v.Count -eq 3 -and $v.TurnOff -eq 1 -and $v.Remove -eq 2 -and $v.Unavailable -eq 3 -and $v.ReviewLabel -ceq 'Review uninstall & disable…' -and $v.ConfirmButton -ceq 'Uninstall and disable') 'Mixed action both verbs visible'
Check ($v.AccessibleName -match 'uninstalling 2 apps' -and $v.AccessibleName -match 'disabling 1 app' -and $v.Effect -match 'app data may be lost' -and $v.Effect -match 'App data stays') 'Mixed accessibility both action effects specific'
Check ($r -match 'reviewed uninstalls run first' -and $r -match 'remaining plan are verified again' -and $r -match 'Unavailable' -and $r -match 'DNS, launcher, animation') 'Mixed actual plan order, recovery and no unrelated changes'
Check ($r -match 'Uninstall for this user: com.fixture.u0' -and $r -match 'Disable on TV: com.fixture.d0') 'Visible individual rows distinguish exact action'
# Malformed/stale preview never offers a reassuring actionable label.
$scan=[pscustomobject]@{Identity=$p.Identity}
$p.RemovalPackages=@('com.fixture.other');$v=Get-DwellRecommendedPresentation $p;Check (-not $v.Valid -and $v.ConfirmButton -ceq 'Cancel') 'Mismatch removal subset invalid'
$s=Get-DwellTaskWorkspaceState $scan $p $true '192.0.2.1' 'identified' $false;Check (-not $s.CanReview -and -not $s.CurrentPlan) 'Malformed real Setup preview cannot review'
$p=Plan 'Disable' 2 1;$p.Items[0].Action='Something else';Check (-not (Get-DwellRecommendedPresentation $p).Valid) 'Unknown action invalid'
$p=Plan 'Disable' 1 1;$p.Items[1].Package=$p.Items[0].Package;$p.RemovalPackages=@($p.Items[0].Package);Check (-not (Get-DwellRecommendedPresentation $p).Valid) 'Duplicate package across groups invalid'
$p=Plan 'Unknown' 1 0;Check (-not (Get-DwellRecommendedPresentation $p).Valid) 'Unverified firmware method not described confidently'
$p=Plan 'Disable' 1 0 1;$p.Unavailable[0].Package=$p.Items[0].Package;Check (-not (Get-DwellRecommendedPresentation $p).Valid) 'Contradictory available and unavailable membership invalid'
$p=Plan 'Disable' 1 0;$p.Items=@([pscustomobject]@{Label='unreadable'});Check (-not (Get-DwellRecommendedPresentation $p).Valid) 'Missing package/action shape fails closed without throwing'
$s=Get-DwellTaskWorkspaceState $scan ([pscustomobject]@{Items=@()}) $true '192.0.2.1' 'identified' $false;Check (-not $s.CurrentPlan -and -not $s.CanReview) 'Missing plan identity cannot enable actual review'
$script:CancelRequested=$false
$j=[pscustomobject]@{Operations=@([pscustomobject]@{Kind='Package';Status='Done'},[pscustomobject]@{Kind='Package';Status='Refused'},[pscustomobject]@{Kind='Package';Status='Pending'})}
$r=Format-DwellCleanupResult $j;Check ($r -match 'Disabled 1 on TV' -and $r -match '1 refused' -and $r -match '1 not completed' -and $r -match 'Restoration may be refused' -and $r -notmatch 'Restore is available') 'Result exact completed/refused and conditional Undo'
$j=[pscustomobject]@{Operations=@([pscustomobject]@{Kind='HiddenPackage';Status='Refused'})};$r=Format-DwellCleanupResult $j;Check ($r -match 'No confirmed hide/disable changes' -and $r -notmatch 'Hidden 1') 'No invented success or guaranteed restoration after refusal'
$ui=Get-Content (Join-Path $root 'App/InterfacePanel.ps1') -Raw
Check ($ui -notmatch 'Review recommended reversible app cleanup' -and $ui.Contains('$startApply.AccessibleName=$recommendation.AccessibleName') -and $ui.Contains('$startApply.AccessibleDescription=$recommendation.Effect') -and $ui.Contains('$taskCleanupCount.Text=$recommendation.Summary')) 'Actual visible and accessible Setup state use same scope'
Check ($ui.Contains('Confirm-Plan $scope.ConfirmTitle (Format-DwellRecommendedReview $plan) $scope.ConfirmButton') -and $ui.Contains('$scope.Remove')) 'Actual confirmation button and title reflect exact mixed/uninstall/disable scope'
Check ($ui.Contains('$scope.RemoveAction') -and $ui.Contains('$scope.OffAction')) 'Actual read-only overview row uses same verified explicit actions'
"Dwell recommendation scope: $script:n checks passed (actual source/offline fixtures, not native Windows/TV)."
