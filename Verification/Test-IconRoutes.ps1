param([Parameter(Mandatory)][string]$Exe,[Parameter(Mandatory)][string]$Root)
$ErrorActionPreference='Stop'
$a=[Reflection.Assembly]::LoadFile([IO.Path]::GetFullPath($Exe));$t=$a.GetType('StartMenuRegistration',$true)
$bind=[Reflection.BindingFlags]'Static,NonPublic';$branch=$t.GetMethod('MatchIconRoute',$bind)
$info=$t.GetNestedType('ShortcutInfo',[Reflection.BindingFlags]'NonPublic')
$fields=[Reflection.BindingFlags]'Instance,Public,NonPublic'
$old=$t.GetField('LegacyAppId',$bind).GetRawConstantValue()
$new=$t.GetField('AppId',$bind).GetRawConstantValue()
if($old -ne 'FireTVTidy.Desktop' -or $new -ne 'Dwell.Manager.Windows'){throw 'unexpected desktop identities'}
$base='C:\fixture\Dwell\Installed';$target="$base\Dwell-Manager.exe";$art="$base\"+$t.GetField('IconName',$bind).GetRawConstantValue()
$ico=$a.GetManifestResourceStream('FireTVTidy.Window.ico');try{$digest=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($ico)).ToLowerInvariant()}finally{$ico.Dispose()}
if($digest -cne $t.GetField('IconHash',$bind).GetRawConstantValue() -or $digest -cne (Get-FileHash (Join-Path $Root 'Windows/FireTVTidy.ico')).Hash.ToLowerInvariant()){throw 'resource icon identity mismatch'}
$previous="$base\"+$t.GetField('PreviousIconName',$bind).GetRawConstantValue()
$total=0
foreach($id in @($old,$new,'foreign')){foreach($icon in @($target,$art,$previous,'C:\wrong.ico')){foreach($allow in @($false,$true)){foreach($valid in @('yes','moved','arguments','index','cwd')) {
  $ob=[Activator]::CreateInstance($info,$true)
  $props=@{AppId=$id;Icon=$icon;IconIndex=0;Target=$target;Arguments='';Folder=$base}
  switch($valid){'moved'{$props.Target='D:\other.exe'} 'arguments'{$props.Arguments='--other'} 'index'{$props.IconIndex=1} 'cwd'{$props.Folder='C:\other'}}
  foreach($key in $props.Keys){$info.GetField($key,$fields).SetValue($ob,$props[$key])}
  $actual=$branch.Invoke($null,@($ob,$target,$art,$base,$allow))
  $expected=($valid -eq 'yes') -and (($id -ceq $new -and $icon -ceq $art) -or ($allow -and (($id -ceq $old -and $icon -ceq $target) -or ($id -ceq $new -and $icon -ceq $previous))))
  if($actual -ne $expected){throw "wrong route: $id $allow $valid"}
  $total++
}}}}
$prog=Get-Content (Join-Path $Root 'Windows/Program.cs') -Raw;$main=Get-Content (Join-Path $Root 'App/FireTV-Tidy.ps1') -Raw;$ui=Get-Content (Join-Path $Root 'App/InterfacePanel.ps1') -Raw
if($prog -notlike '*shell.AddParameter("WindowIcon", icon)*' -or -not $main.Contains('$script:Form=[DwellMainForm]::new($WindowIcon)') -or -not $ui.Contains('$brand.Image=[Drawing.Bitmap]::new($script:ManagerBrandImage)') -or -not $ui.Contains('$headingBar.Controls.Add($brand)')){throw 'window/header icon binding missing'}
$brand=$a.GetManifestResourceStream('DwellManager.Brand.png')
try {if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($brand)) -cne (Get-FileHash (Join-Path $Root 'Windows/DwellManagerBrand.png')).Hash) {throw 'embedded brand PNG mismatch'}}finally {$brand.Dispose()}
if(-not $prog.Contains('!check && StartMenuRegistration.IsOwnedInstalledLaunch()')){throw 'portable launch must use system identity'}
$formSource=Get-Content (Join-Path $Root 'Windows/DwellMainForm.cs') -Raw
if(-not $formSource.Contains('Application.Run(form)') -or -not $main.Contains('[DwellMainForm]::RunMainWindow($script:Form)') -or $main.Contains('$script:Form.ShowDialog()') -or $main.Contains('$script:Form.Show()')){throw 'real main window route mismatch'}
if(-not $formSource.Contains('WM_SETICON') -or -not $formSource.Contains('ICON_SMALL2') -or -not $formSource.Contains('RestoreClassIcons()') -or -not $prog.Contains('main.RecreateForIconCheck()')){throw 'native window icon lifetime/diagnostic route mismatch'}
Write-Output "PASS $total routed Start identity combinations executed against actual compiled predicate; embedded ICO digest matched revision hash; packaged window and header source binding present. Native Shell COM and Windows rendering not exercised here."
