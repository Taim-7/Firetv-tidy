$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Inventory.ps1')
function Check($ok,$label){if(-not $ok){throw "FAILED: $label"};Write-Output "PASS: $label"}
function Row($p,$state=0,$change=$true,$uninstall=$true,$decision='Optional',$type='User app'){
 [pscustomobject]@{Package=$p;Label=$p;State=$state;Hidden=$false;HiddenRead=$true;CanChange=$change;CanUninstall=$uninstall;Decision=$decision;InstallType=$type;KnownRefused=$false;OemRefused=$false;StateVerified=$true;InstalledForUserKnown=$true;InstalledForUser=$true;UninstalledForUser=$false;Checked=$false;Category='Fixture';Description='';Version='1';Suggested=$false}
}
$user=Row 'com.fixture.userapp';$off=Row 'com.fixture.offapp' 3 $false;$stock=Row 'com.amazon.tv.launcher' 0 $false $false 'Protected' 'System app'
$script:Rows=@($user,$off,$stock)
$script:Scan=[pscustomobject]@{Identity=[pscustomobject]@{Id=('a'*64);Fingerprint='fixture';Model='Test TV';Build='test';SDK=30};Rows=$script:Rows;HomeCandidates=@($stock.Package);AccessibilityPackages=@();PackageMethod='Disable';RetryHideRefusals=$false}
$script:Busy=$false;$script:CancelRequested=$false
$script:Focused=$user
Check ((Get-DwellDirectReviewSelection $Rows $user 'Uninstall user apps').CanReview) 'focus ordinary app allows uninstall without switching mode'
$user.Checked=$true
Check ((Get-DwellDirectReviewSelection $Rows $stock 'Uninstall user apps').Packages[0] -ceq $user.Package) 'checked selection wins over focused protected row'
$user.Checked=$false
Check ((Test-DwellReviewSelectable $off) -and -not(Test-AppActionable $off 'Hide/disable')) 'disabled eligible user app can still be selected'
$filtered=@(Get-InventoryView $Rows -Filter 'Uninstall candidates' -SelectionFirst -HideUnavailable -HideOff)
Check ($filtered.Package -contains $off.Package) 'explicit uninstall candidate filter exposes disabled eligible application'
$off.Checked=$true; $user.Checked=$true
Check ((Get-DwellDirectReviewSelection $Rows $null 'Uninstall user apps').Count -eq 2) 'all checked rows preserved even outside filter'
Check (-not(Get-DwellDirectReviewSelection $Rows $null 'Hide/disable').CanReview) 'mixed incompatible selection cannot silently skip app'
$user.Checked=$false;$off.Checked=$false
$old=[pscustomobject]@{Identity=$script:Scan.Identity;Rows=@([pscustomobject]@{Package=$off.Package;Checked=$true})}
$freshOff=$off.PSObject.Copy();$fresh=[pscustomobject]@{Identity=$script:Scan.Identity;Rows=@($freshOff)}
Copy-DwellReviewSelection $old $fresh
Check $freshOff.Checked 'same-device refresh retains a selected disabled uninstall-only app'
$wrong=[pscustomobject]@{Identity=[pscustomobject]@{Id='another';Fingerprint='fixture'};Rows=@($freshOff)}
$rejected=$false;try{Copy-DwellReviewSelection $old $wrong}catch{$rejected=$true}
Check $rejected 'different device refresh rejects saved selection'
$sorted=@(Get-InventoryView @($stock,$off) -Sort 'Eligible first' -SelectionFirst)
Check ($sorted[0].Package -ceq $off.Package) 'selection-first eligible sort includes uninstall-only app'
Check (-not(Get-DwellDirectReviewSelection $Rows $stock 'Uninstall user apps').CanReview) 'protected stock cannot be uninstalled'
Check (-not(Get-DwellDirectReviewSelection $Rows ($user|Select-Object *) 'Uninstall user apps').CanReview) 'stale row reference cannot be targeted'
function Import-ActualFunction($file,$name){
 $t=$e=$null;$ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root "App/$file"),[ref]$t,[ref]$e)
 if($e.Count){throw ($e -join ';')}
 $fn=$ast.Find({param($n)$n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq $name},$true)
 if(!$fn){throw $name};. ([scriptblock]::Create($fn.Extent.Text.Replace("function $name","function script:$name")))
}
Import-ActualFunction InterfacePanel.ps1 Start-DwellDirectReview
Import-ActualFunction FireTV-Tidy.ps1 Apply-Selection
Import-ActualFunction InventoryPanel.ps1 Uninstall-SelectedApps
function Run-Task($Action,$Label){& $Action}
function Get-SelectedInventoryRow{$script:Focused}
function Get-ReviewedDeviceScan{$script:Scan}
function Show-Problem($text){$script:Problem=$text}
function Get-DeviceScan{$script:Scan}
function Confirm-Plan($title,$message,$button){$script:review=$message;return $script:consent}
function Assert-DeviceReady{}
function Get-DeviceIdentity{$script:Scan.Identity}
function Get-LivePackageMetadata($p){[pscustomobject]@{Installed=$true;System=$false;State=0;StateKnown=$true;InstalledKnown=$true;Package=$p}}
function Get-UninstallEligibility($m,$protected){return ($m.Package -ceq 'com.fixture.userapp' -and -not $protected)}
function Get-ActiveAccessibilityPackages{@{}}
function Assert-ExpectedDeviceIdentity($identity){if($identity.Id -cne $script:Scan.Identity.Id){throw 'device mismatch'}}
function Update-TidyUI{}
function Write-TidyLog($line){}
function Refresh-AfterDeviceChange($id,$kind){return $true}
function Invoke-TV($command,$TimeoutSeconds,[switch]$AllowFailure){
 $script:commands+=@($command)
 if($command -ceq 'pm uninstall --user 0 com.fixture.userapp'){return [pscustomobject]@{Code=0;Out="Success";Error=''}}
 if($command -ceq 'dumpsys package'){return [pscustomobject]@{Code=0;Out='fixture after user removal';Error=''}}
 throw "unexpected fake ADB command: $command"
}
function ConvertFrom-PackageDump($dump){@{android=[pscustomobject]@{Installed=$true}}}
function Write-AtomicJson($path,$value){$script:receipt=$value|ConvertTo-Json -Depth 12|ConvertFrom-Json}
$script:DataRoot=[IO.Path]::GetTempPath()
$script:commands=@();$script:consent=$false
Start-DwellDirectReview 'Uninstall user apps'
Check ($script:commands.Count -eq 0 -and $script:review -match 'com.fixture.userapp' -and $script:review -match 'deletes their app data') 'actual direct route reviews exact package and cancel makes no writes'
$script:consent=$true
Start-DwellDirectReview 'Uninstall user apps'
Check (($script:commands -join '|') -ceq 'pm uninstall --user 0 com.fixture.userapp|dumpsys package' -and $script:receipt.Finished -and $script:receipt.Operations[0].Status -ceq 'Removed') 'actual handler and uninstall execution use only reviewed ordinary app, simulated readback and receipt'
$script:Focused=$stock;$script:commands=@()
Start-DwellDirectReview 'Uninstall user apps'
Check ($script:commands.Count -eq 0 -and $script:Problem -match 'Protected') 'actual handler protected row no command'
$ui=Get-Content (Join-Path $root 'App/InterfacePanel.ps1') -Raw
$app=Get-Content (Join-Path $root 'App/FireTV-Tidy.ps1') -Raw
Check ($ui.Contains('$reviewUninstall.Add_Click') -and $ui.Contains('Start-DwellDirectReview') -and $app.Contains('$eligible=Test-DwellReviewSelectable $Row')) 'real UI footer and row checkbox use selection-first action eligibility'
Check ($app.Contains('Copy-DwellReviewSelection $previous $fresh;Show-Scan $fresh') -and -not $app.Contains('Copy-EligibleSelection $previous $fresh')) 'optional media-watch refresh uses action-independent selection preservation'
Check ($ui.Contains('$reviewPreinstalled.Visible=$preinstalledAvailable;$reviewPreinstalled.Enabled=$preinstalledAvailable') -and -not $ui.Contains('$reviewPreinstalled.Enabled=$reviewPreinstalled.Visible') -and $ui.Contains('$tabs.SelectedTab -eq $appsTab -and (Get-Variable reviewUninstall')) 'preinstalled action eligibility independent of effective parent visibility, refreshed on Apps page entry'
Write-Output '17 selection-first checks passed.'
