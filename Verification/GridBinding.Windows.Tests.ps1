#requires -Version 5.1
# Native Windows-only, source-only UI regression; no device connections.
$ErrorActionPreference='Stop'
if([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT){throw 'This test requires native Windows Forms; no surrogate success is claimed.'}
$root=Split-Path $PSScriptRoot
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -Path (Join-Path $root 'Windows/GridCellBridge.cs') -ReferencedAssemblies @([Windows.Forms.DataGridViewCell].Assembly.Location,[Drawing.Image].Assembly.Location,[Management.Automation.PSObject].Assembly.Location,'System.dll')
[Windows.Forms.Application]::EnableVisualStyles()
$script:n=0
function Check($Condition,[string]$Message){if(-not $Condition){throw $Message};$script:n++}
function Import-Function($file,$name){
    $tokens=$errors=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root $file),[ref]$tokens,[ref]$errors)
    if($errors.Count){throw ($errors -join ';')}
    $where=$ast.Find({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name},$true)
    if($null -eq $where){throw "Missing source function $name"}
    return [scriptblock]::Create($where.Extent.Text)
}
# Use the actual row population functions from the release source.
foreach($name in 'Get-DwellFallbackIcon','Get-DwellCachedIcon','Get-DwellGridEditPlan','Get-DwellDisplayInventoryRows','Get-DwellVisibleInventoryRows','Test-DwellCurrentGridRow','Set-DwellGridTextIfChanged','Set-DwellGridTipIfChanged','Update-DwellGridSelectionRow','Bind-DwellInventoryGridRow','Show-Rows'){. (Import-Function 'App/FireTV-Tidy.ps1' $name)}
 . (Import-Function 'App/InventoryPanel.ps1' 'Sync-DwellApplicableActionMode')
 . (Import-Function 'App/InterfacePanel.ps1' 'Set-DwellGridSizingPolicy')
 . (Import-Function 'App/InterfacePanel.ps1' 'Get-DwellRecommendedPresentation')
 . (Import-Function 'App/InterfacePanel.ps1' 'Update-DwellOverview')
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Inventory.ps1')
. (Join-Path $root 'App/Launchers.ps1')
. (Join-Path $root 'App/RequestedApps.ps1')
function Write-TidyLog($msg){}
function Update-DwellOverviewSizing {}
function Get-SelectedInventoryRow {if($script:Grid.SelectedRows.Count){return $script:Grid.SelectedRows[0].Tag}}
function Show-SelectedAppDetails {}
function Update-Count {}
function Invoke-Adb {throw 'Network prohibited in native grid QA'}
function Invoke-TV {throw 'Network prohibited in native grid QA'}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('dwell-grid-native-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
$script:DataRoot=$temp;$script:UserApkRoot=$temp;$script:TidyAppsBundleRoot=Join-Path $root 'App'
$script:DwellIconCache=@{};$script:DwellIconAttempts=@{};$script:DwellFallbackIcons=@{}
function Make-Grid($overview){
    $g=New-Object Windows.Forms.DataGridView;$g.Dock='Fill';$g.AllowUserToAddRows=$false;$g.AllowUserToDeleteRows=$false;$g.SelectionMode='FullRowSelect';$g.MultiSelect=$false;$g.AutoGenerateColumns=$false;$g.RowTemplate.Height=44
    if(-not $overview){$c=New-Object Windows.Forms.DataGridViewCheckBoxColumn;$c.Name='Tick';$null=$g.Columns.Add($c)}
    $c=New-Object Windows.Forms.DataGridViewImageColumn;$c.Name=if($overview){'OverviewIcon'}else{'Icon'};$c.ValuesAreIcons=$false;$c.ValueType=[Drawing.Image];$c.DefaultCellStyle.NullValue=$null;$c.ReadOnly=$true;$c.SortMode='NotSortable';$null=$g.Columns.Add($c)
    $names=if($overview){@('OverviewApp','OverviewCurrent','OverviewAction')}else{@('App','Group','State','Decision','Package')}
    foreach($name in $names){$c=New-Object Windows.Forms.DataGridViewTextBoxColumn;$c.Name=$name;$c.ReadOnly=$true;$c.SortMode='NotSortable';$null=$g.Columns.Add($c)}
    if(-not $overview){foreach($name in 'HideAction','RemoveAction'){$c=New-Object Windows.Forms.DataGridViewButtonColumn;$c.Name=$name;$c.ReadOnly=$true;$c.SortMode='NotSortable';$null=$g.Columns.Add($c)}}
    $g.Add_DataError({param($sender,$e) $script:nativeErrors++;$e.ThrowException=$false;$e.Cancel=$true})
    Set-DwellGridSizingPolicy $g
    return $g
}
function New-Row($pkg,$label,$version,$state,$checked){
    [pscustomobject]@{Package=$pkg;Label=$label;Version=$version;State=$state;Hidden=$false;CanChange=$true;CanUninstall=$true;Checked=$checked;Decision='Optional';Description='Fixture description';Category='Fixture';Suggested=$false;InstallType='User app';StateLabel=if($state -eq 3){'Disabled'}else{'Installed'}}
}
$script:nativeErrors=0
$script:Grid=Make-Grid $false;$script:DwellOverviewGrid=Make-Grid $true
$script:Search=New-Object Windows.Forms.TextBox;$script:SearchTimer=New-Object Windows.Forms.Timer
$script:Filter=New-Object Windows.Forms.ComboBox;$null=$script:Filter.Items.Add('All apps');$script:Filter.SelectedIndex=0
$script:SortApps=New-Object Windows.Forms.ComboBox;$script:SortApps.Items.AddRange(@('Name','Package'));$script:SortApps.SelectedIndex=0
$script:ActionMode=New-Object Windows.Forms.ComboBox;$script:ActionMode.Items.AddRange(@('Hide/disable','Uninstall user apps'));$script:ActionMode.SelectedIndex=0
$script:DwellCommittedActionMode='Hide/disable';$script:DwellFilterBatch=$false;$script:DwellApplicableActionModeCount=0
$script:HideUnavailable=New-Object Windows.Forms.CheckBox;$script:HideOff=New-Object Windows.Forms.CheckBox
$script:FeatureIds=@();$script:Filling=$false
$script:DwellDnsCurrent=New-Object Windows.Forms.Label;$script:DwellDnsProposed=New-Object Windows.Forms.Label
$script:DwellPreviewDns=[pscustomobject]@{Current='Automatic';Proposed='Keep current'}
$script:Rows=@((New-Row 'org.firetvtidy.apps' 'Dwell' '1.4.13' 1 $false),(New-Row 'example.missing' 'Absent artwork' '0' 1 $true),(New-Row 'example.corrupt' 'Corrupt icon fallback' '0' 3 $false))
$script:Scan=[pscustomobject]@{Rows=$script:Rows;PackageMethod='Disable'}
$script:DwellRecommendedPlan=[pscustomobject]@{Method='Disable';Items=@($script:Rows|ForEach-Object{[pscustomobject]@{Package=$_.Package;Label=$_.Label;Reason='Fixture reason';Action='Turn off'}});Packages=@($script:Rows|ForEach-Object Package);RemovalPackages=@();Unavailable=@()}
[void][IO.Directory]::CreateDirectory((Join-Path $temp 'Downloads'))
$bad=Join-Path (Join-Path $temp 'Downloads') 'fixture.apk';[IO.File]::WriteAllBytes($bad,[byte[]](1,2,3,4))
$script:LauncherDefinitions+=@([pscustomobject]@{Id='fixture-corrupt';Label='Corrupt fixture';Package='example.corrupt';Version='0';File='fixture.apk';Bytes=4;Sha256=(Get-FileHash $bad).Hash.ToLowerInvariant()})
$script:DwellIconDefinitions=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
foreach($definition in $script:LauncherDefinitions){$key=[string]$definition.Package+'|'+[string]$definition.Version;if($script:DwellIconDefinitions.ContainsKey($key)){$script:DwellIconDefinitions[$key]=@($script:DwellIconDefinitions[$key])+@($definition)}else{$script:DwellIconDefinitions[$key]=@($definition)}}
$form=New-Object Windows.Forms.Form;$form.Size=New-Object Drawing.Size(1024,720)
$split=New-Object Windows.Forms.SplitContainer;$split.Dock='Fill';$split.Orientation='Horizontal';$split.Panel1.Controls.Add($script:DwellOverviewGrid);$split.Panel2.Controls.Add($script:Grid);$form.Controls.Add($split)
try{
    $form.Show();[Windows.Forms.Application]::DoEvents()
    Show-Rows;Update-DwellOverview $script:Scan ''
    foreach($grid in @($script:Grid,$script:DwellOverviewGrid)){
        Check ($grid.Rows.Count -eq 3) 'Three connected fixture rows'
        Check (-not $grid.AllowUserToResizeColumns -and -not $grid.AllowUserToResizeRows -and @($grid.Columns|Where-Object {$_.Resizable.ToString() -ne 'False'}).Count -eq 0 -and $grid.RowHeadersWidthSizeMode.ToString() -eq 'DisableResizing') 'Actual WinForms columns/rows/header are not manually resizable'
        $iconName=if($grid -eq $script:Grid){'Icon'}else{'OverviewIcon'}
        foreach($row in $grid.Rows){
            Check ($row.Cells[$iconName].Value -is [Drawing.Image]) 'Real native Image value for actual/missing/corrupt artwork'
            Check ($row.Cells[$iconName].FormattedValue -is [Drawing.Image]) 'Native formatted value is an Image'
        }
    }
    Check (@($script:DwellOverviewGrid.Rows|Where-Object {$_.Cells['OverviewAction'].Value -ceq 'Disable on TV'}).Count -eq 3) 'Actual overview uses precise disable wording'
    $script:DwellRecommendedPlan.Items[0].Action='Remove for user';$script:DwellRecommendedPlan.RemovalPackages=@($script:DwellRecommendedPlan.Items[0].Package);$script:DwellRecommendedPlan.Packages=@($script:DwellRecommendedPlan.Items|Where-Object Action -CEQ 'Turn off'|ForEach-Object Package)
    Update-DwellOverview $script:Scan '';Check ($script:DwellOverviewGrid.Rows[0].Cells['OverviewAction'].Value -ceq 'Uninstall for this user' -and $script:DwellOverviewGrid.Rows[0].Cells['OverviewAction'].ToolTipText -match 'not guaranteed') 'Actual mixed overview distinguishes retained uninstall and recovery risk'
    # Dwell's embedded icon is a real PNG and the APK hash is pinned. Even if
    # a platform cannot decode its Android resource table, explicit Bitmap
    # decoding of that bundled icon verifies the bridge with real artwork.
    $actual=$copy=$null
    $zip=[IO.Compression.ZipFile]::OpenRead((Join-Path $root 'App/TidyApps.apk'))
    try{
        $e=$zip.GetEntry('res/drawable/icon.png');$stream=$e.Open()
        try{$actual=[Drawing.Image]::FromStream($stream,$false,$true);$copy=New-Object Drawing.Bitmap($actual)}finally{if($actual){$actual.Dispose()};$stream.Dispose()}
    }finally{$zip.Dispose()}
    try {
        $cell=$script:DwellOverviewGrid.Rows[0].Cells['OverviewIcon']
        Check ([DwellGridCellBridge]::SetImage($cell,$copy,$null)) 'Real bundled artwork assigned'
        Check ($cell.FormattedValue -is [Drawing.Image]) 'Native formatter accepts real bundled bitmap'
        $null=[DwellGridCellBridge]::SetImage($cell,$null,(Get-DwellFallbackIcon 'D'))
    }finally{$copy.Dispose()}
    Check ($script:DwellFallbackIcons.Count -eq 1 -and $script:DwellFallbackIcons.ContainsKey('blank')) 'Missing and corrupt inputs share one honest blank bitmap'
    $missing=@($script:Grid.Rows|Where-Object {$_.Tag.Package -ceq 'example.missing'})[0]
    $corrupt=@($script:Grid.Rows|Where-Object {$_.Tag.Package -ceq 'example.corrupt'})[0]
    Check ([object]::ReferenceEquals($missing.Cells['Icon'].Value,$corrupt.Cells['Icon'].Value)) 'Missing and corrupt artwork uses the same valid fallback'
    $sameRow=$missing;$sameImage=$missing.Cells['Icon'].Value
    $missing.Tag.Checked=$false;Show-Rows -SelectionOnly
    Check ([object]::ReferenceEquals($sameRow,@($script:Grid.Rows|Where-Object {$_.Tag.Package -ceq 'example.missing'})[0]) -and [object]::ReferenceEquals($sameImage,$sameRow.Cells['Icon'].Value) -and -not $sameRow.Cells['Tick'].Value) 'Actual bulk selection updates only changed cell and preserves valid art'
    $sameRow.Tag.Checked=$true;Show-Rows -SelectionOnly
    $dwell=@($script:Grid.Rows|Where-Object {$_.Tag.Package -ceq 'org.firetvtidy.apps'})[0]
    $script:Grid.ClearSelection();$dwell.Selected=$true;$script:Grid.CurrentCell=$dwell.Cells['App']
    $script:SortApps.SelectedIndex=1;Show-Rows;Check ($script:Grid.SelectedRows[0].Tag.Package -ceq 'org.firetvtidy.apps') 'Sorting preserves selected identity'
    Check (@($script:Grid.Rows|Where-Object {$_.Tag.Package -ceq 'example.missing'})[0].Cells['Tick'].Value -eq $true) 'Staged selection survives rebind'
    foreach($size in @((New-Object Drawing.Size(1024,720)),(New-Object Drawing.Size(1366,850)),(New-Object Drawing.Size(1920,1080)))){
        $form.Size=$size;Show-Rows;Update-DwellOverview $script:Scan '';[Windows.Forms.Application]::DoEvents()
        Check ($script:nativeErrors -eq 0) 'No native DataError during populated rebind or resize'
    }
    $script:Search.Text='corrupt';Show-Rows;Check ($script:Grid.Rows.Count -eq 1 -and $script:Grid.Rows[0].Tag.Package -ceq 'example.corrupt') 'Search filters without losing proper binding'
    # Actual 300-row native view, no television. Timing measures grid updates, not scan.
    $script:Search.Text='';$script:Rows=@(for($i=0;$i -lt 300;$i++){New-Row ('com.fixture.item'+$i.ToString('000')) ('Fixture '+$i.ToString('000')) '1' 1 $false});$script:Scan.Rows=$script:Rows
    Show-Rows;[Windows.Forms.Application]::DoEvents();Check ($script:Grid.Rows.Count -eq 300) '300 real WinForms rows created'
    $first=@($script:Grid.Rows|Where-Object {$_.Tag.Package -ceq 'com.fixture.item120'})[0];$script:Grid.CurrentCell=$first.Cells['App'];$first.Selected=$true;$script:Grid.FirstDisplayedScrollingRowIndex=115
    $held=@($script:Grid.Rows);$timer=[Diagnostics.Stopwatch]::StartNew();foreach($r in $script:Rows){$r.Checked=$true};Show-Rows -SelectionOnly;$timer.Stop()
    Check ($script:Grid.Rows.Count -eq 300 -and [object]::ReferenceEquals($first,$script:Grid.Rows[120]) -and $script:Grid.CurrentCell.OwningRow.Tag.Package -ceq 'com.fixture.item120' -and $script:Grid.FirstDisplayedScrollingRowIndex -eq 115) 'Bulk selection preserves actual row, selection and viewport anchor'
    Check (@($held | Where-Object {-not $_.Cells['Tick'].Value}).Count -eq 0) 'All 300 actual eligible checks displayed'
    Write-Host ('Native WinForms 300-row select/render ms: '+[Math]::Round($timer.Elapsed.TotalMilliseconds,1))
    $script:Search.Text='Fixture 12';$timer.Restart();Show-Rows;$timer.Stop()
    Check ($script:Grid.Rows.Count -eq 10 -and [object]::ReferenceEquals($first,$script:Grid.Rows[0])) 'Native search retains matching actual row reference'
    Write-Host ('Native WinForms 300-to-10 filtered render ms: '+[Math]::Round($timer.Elapsed.TotalMilliseconds,1))
    $script:Search.Text='';$script:Scan=$null;Show-Rows;Check ($script:Grid.Rows.Count -eq 0) 'Disconnected view releases cell references'
    $fallback=Get-DwellFallbackIcon 'Z';$fallback.Dispose()
    $newFallback=Get-DwellFallbackIcon 'Z';Check ([DwellGridCellBridge]::IsUsableImage($newFallback)) 'Disposed cache item is replaced'
    Check ($script:nativeErrors -eq 0) 'No formatter default errors were suppressed'
    Write-Output "Native Windows grid formatter: $script:n checks passed."
}finally{
    $form.Close();$form.Dispose();$script:SearchTimer.Dispose()
    foreach($item in @($script:DwellIconCache.Values)+@($script:DwellFallbackIcons.Values)){if($item){$item.Dispose()}}
    if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Recurse -Force}
}
