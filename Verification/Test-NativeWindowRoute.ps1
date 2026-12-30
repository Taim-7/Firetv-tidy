param([Parameter(Mandatory)][string]$Exe,[Parameter(Mandatory)][string]$Root)
$ErrorActionPreference='Stop'
$count=0
function Check([bool]$ok,[string]$label){if(-not $ok){throw $label};$script:count++;Write-Output ("PASS "+$label)}
$path=[IO.Path]::GetFullPath($Exe)
$assembly=[Reflection.Assembly]::LoadFile($path)
$stream=$assembly.GetManifestResourceStream('FireTVTidy.AppAssets.zip')
$zip=[IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Read)
try {
    $scripts=@{}
    foreach($entry in $zip.Entries){
        if($entry.FullName -notlike 'App/*.ps1'){continue}
        $r=[IO.StreamReader]::new($entry.Open(),[Text.Encoding]::UTF8,$true)
        try {$txt=$r.ReadToEnd()}finally{$r.Dispose()}
        $tokens=$null;$errors=$null
        [void][Management.Automation.Language.Parser]::ParseInput($txt,[ref]$tokens,[ref]$errors)
        Check ($errors.Length -eq 0) ('actual embedded script syntax '+$entry.FullName)
        Check ($txt -ceq [IO.File]::ReadAllText((Join-Path $Root $entry.FullName))) ('actual embedded source '+$entry.FullName)
        $scripts[$entry.FullName]=$txt
    }
}finally{$zip.Dispose();$stream.Dispose()}
$main=$scripts['App/FireTV-Tidy.ps1']
Check ($main.Contains('$script:Form=[DwellMainForm]::new($WindowIcon)')) 'packaged main form uses compiled branded Form subclass'
Check ($main.Contains('[DwellMainForm]::RunMainWindow($script:Form)') -and (($main.Split('[DwellMainForm]::RunMainWindow($script:Form)',[StringSplitOptions]::None).Count) -eq 2)) 'one actual packaged main-loop call for normal and startup-check'
Check (-not $main.Contains('$script:Form.ShowDialog()') -and -not $main.Contains('$script:Form.Show()')) 'no alternate modal or modeless shortcut for the main entrypoint'
Check ($main.Contains('$script:Form.BeginInvoke([Action]') -and $main.Contains('$script:NativeCheckStarted=$true') -and $main.Contains('$script:Form.Close()') -and $main.Contains('throw $script:NativeCheckError')) 'startup check scheduled in the actual Shown message loop and propagates failure after closing'
Check ($main.Contains('Write-StartupStage ($script:Form.NativeWindowIconStatus())')) 'normal launch records native ownership and icon assignments'
Check ($main.Contains('function New-DwellDialog') -and $main.Contains('$dialog.ShowInTaskbar=$false') -and $main.Contains('$dialog.Icon=$script:Form.Icon')) 'secondary forms inherit artwork and leave taskbar to their main owner'
foreach($name in $scripts.Keys){
 $t=$scripts[$name]
 if($name -eq 'App/FireTV-Tidy.ps1'){
   Check (($t.Split('New-Object Windows.Forms.Form',[StringSplitOptions]::None).Count -eq 3)) 'only source-main and auxiliary factory allocate unqualified forms'
 }else{
   Check (-not $t.Contains('New-Object Windows.Forms.Form')) ('no unbranded modal form in '+$name)
 }
}
# Decode exact compiled IL instructions and resolve call tokens from the PE
# without loading or executing WinForms on Linux.
$f=[IO.File]::OpenRead($path);$pe=[System.Reflection.PortableExecutable.PEReader]::new($f)
try {
 $md=[System.Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($pe)
 $types=@{}
 foreach($th in $md.TypeDefinitions){$t=$md.GetTypeDefinition($th);$types[$md.GetString($t.Name)]=$t}
 Check ($types.ContainsKey('DwellMainForm')) 'actual compiled main window type'
 $type=$types['DwellMainForm']
 $ref=$md.GetTypeReference([System.Reflection.Metadata.TypeReferenceHandle]$type.BaseType)
 Check ($md.GetString($ref.Name) -ceq 'Form' -and $md.GetString($ref.Namespace) -ceq 'System.Windows.Forms') 'actual compiled type inherits System.Windows.Forms.Form'
 $methods=@{}
 foreach($name in @('DwellMainForm','Program')){
  foreach($mh in $types[$name].GetMethods()){
   $d=$md.GetMethodDefinition($mh);$methods[$name+'.'+$md.GetString($d.Name)]=$d
  }
 }
 $opcodes=@{}
 foreach($fld in [Reflection.Emit.OpCodes].GetFields([Reflection.BindingFlags]'Static,Public')){
   $op=$fld.GetValue($null);$opcodes[([int]$op.Value -band 0xffff)]=$op
 }
 function ResolveToken([int]$token) {
  $h=[System.Reflection.Metadata.Ecma335.MetadataTokens]::EntityHandle($token)
  switch([string]$h.Kind){
   'MemberReference' {
    $r=$md.GetMemberReference([System.Reflection.Metadata.MemberReferenceHandle]$h);$p=$r.Parent
    $parent=switch([string]$p.Kind){
     'TypeReference' {$md.GetString($md.GetTypeReference([System.Reflection.Metadata.TypeReferenceHandle]$p).Name)}
     'TypeDefinition' {$md.GetString($md.GetTypeDefinition([System.Reflection.Metadata.TypeDefinitionHandle]$p).Name)}
     default {''}
    }
    return "$parent.$($md.GetString($r.Name))"
   }
   'MethodDefinition' {
     $r=$md.GetMethodDefinition([System.Reflection.Metadata.MethodDefinitionHandle]$h)
     return "$($md.GetString($md.GetTypeDefinition($r.GetDeclaringType()).Name)).$($md.GetString($r.Name))"
   }
   default {return [string]$h.Kind}
  }
 }
 function Calls([string]$method){
   $d=$methods[$method];if($null -eq $d -or -not $d.RelativeVirtualAddress){throw "Missing method body $method"}
   $data=[System.Reflection.Metadata.PEReaderExtensions]::GetMethodBody($pe,$d.RelativeVirtualAddress).GetILBytes()
   for($i=0;$i -lt $data.Length;){
    $key=[int]$data[$i];$i++
    if($key -eq 0xfe){$key=0xfe00+[int]$data[$i];$i++}
    $op=$opcodes[$key];if($null -eq $op){throw "Unknown opcode $key"}
    switch([string]$op.OperandType){
     'InlineNone' {}
     {$_ -in 'ShortInlineBrTarget','ShortInlineI','ShortInlineVar'} {$i+=1}
     'InlineVar' {$i+=2}
     {$_ -in 'InlineBrTarget','InlineField','InlineI','InlineSig','InlineString','InlineTok','InlineType','ShortInlineR'} {$i+=4}
     'InlineMethod' {ResolveToken ([BitConverter]::ToInt32($data,$i));$i+=4}
     {$_ -in 'InlineI8','InlineR'} {$i+=8}
     'InlineSwitch' {$n=[BitConverter]::ToInt32($data,$i);$i+=4+4*$n}
     default {throw "Unexpected operand type $_"}
    }
   }
 }
 $rules=@(
  @('DwellMainForm.RunMainWindow','Application.Run'),
  @('DwellMainForm..ctor','Form.set_Icon','Form.set_ShowIcon','Form.set_ShowInTaskbar'),
  @('DwellMainForm.OnHandleCreated','DwellMainForm.ApplyWindowIcons'),
  @('DwellMainForm.OnShown','DwellMainForm.ApplyWindowIcons'),
  @('DwellMainForm.WndProc','DwellMainForm.IconFor','DwellMainForm.ApplyWindowIcons'),
  @('DwellMainForm.IconFor','DwellMainForm.LoadImageW','DwellMainForm.GetModuleHandleW','DwellMainForm.CopyIcon'),
  @('DwellMainForm.ApplyWindowIcons','DwellMainForm.SendMessageW','DwellMainForm.ApplyClassIconFallback'),
  @('DwellMainForm.ApplyClassIconFallback','DwellMainForm.GetWindowThreadProcessId','DwellMainForm.GetClassLongPtrW','DwellMainForm.SetLocalClassValue'),
  @('DwellMainForm.SetLocalClassValue','DwellMainForm.SetClassLongPtrW'),
  @('DwellMainForm.DestroyHandle','DwellMainForm.RestoreClassIcons','Control.DestroyHandle'),
  @('DwellMainForm.Dispose','Form.Dispose','DwellMainForm.DestroyIcon'),
  @('DwellMainForm.NativeWindowIconStatus','DwellMainForm.GetWindowThreadProcessId','DwellMainForm.GetWindow','DwellMainForm.GetAncestor','DwellMainForm.GetWindowLongPtrW','DwellMainForm.SendMessageW','DwellMainForm.GetClassLongPtrW'),
  @('DwellMainForm.RecreateForIconCheck','Control.RecreateHandle','DwellMainForm.ApplyWindowIcons'),
  @('Program.VerifyWindowIcon','DwellMainForm.VerifyNativeRoot','DwellMainForm.RecreateForIconCheck','Program.VerifyWindowIconFrames')
 )
 foreach($r in $rules){
  $actual=@(Calls $r[0]);foreach($name in $r[1..($r.Count-1)]){
    Check ($name -cin $actual) ("compiled call "+$r[0]+" -> "+$name)
  }
 }
 Check ((@(Calls 'DwellMainForm.ApplyWindowIcons')|Where-Object {$_ -ceq 'DwellMainForm.SendMessageW'}).Count -eq 2) 'two native icon assignments in actual compiled window'
 Check ((@(Calls 'Program.VerifyWindowIconFrames')|Where-Object {$_ -ceq 'Program.SendMessageW'}).Count -eq 3) 'native diagnostic reads caption, taskbar and SMALL2'
 foreach($pair in @(@('GetModuleHandleW','kernel32.dll'),@('LoadImageW','user32.dll'),@('SendMessageW','user32.dll'),@('SetClassLongPtrW','user32.dll'),@('DestroyIcon','user32.dll'))){
    $m=$methods['DwellMainForm.'+$pair[0]];$import=$m.GetImport()
    Check ($md.GetString($import.Name) -ceq $pair[0] -and $md.GetString($md.GetModuleReference($import.Module).Name) -ceq $pair[1]) ('actual native import '+$pair[0])
 }
}finally{$pe.Dispose();$f.Dispose()}
Write-Output "PASS $count exact packaged main-window and compiled native-route assertions; native Windows GUI not run on Linux."
