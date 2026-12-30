$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$script:n=0
function Check($Condition,[string]$Message){if(-not $Condition){throw $Message};$script:n++}
# Compile the real bridge, not a reimplementation of its unwrapping logic.
# Linux lacks WinForms/GDI+, so replace only its imports with local test shims.
# The real Windows test is Verification/GridBinding.Windows.Tests.ps1.
$bridge=Get-Content (Join-Path $root 'Windows/GridCellBridge.cs') -Raw
# The typed control painters are native WinForms-only. The original image-cell bridge
# is compiled unchanged against the narrow Linux shim; native code is compiled by the host build.
$end=$bridge.IndexOf('public static class DwellGridActionPainter');if($end -gt 0){$bridge=$bridge.Substring(0,$end)}
$bridge=$bridge.Replace('using System.Drawing;','using DwellFixture.Drawing;').Replace('using System.Windows.Forms;','using DwellFixture.Forms;')
$fixture=@'
namespace DwellFixture.Drawing {
 public class Image : IDisposable {
   private bool disposed;
   public virtual int Width { get { if(disposed) throw new ObjectDisposedException("Image"); return 36; } }
   public virtual int Height { get { if(disposed) throw new ObjectDisposedException("Image"); return 36; } }
   public void Dispose() { disposed=true; }
 }
 public sealed class Bitmap : Image {
   public override string ToString() { return "System.Drawing.Bitmap"; }
 }
}
namespace DwellFixture.Forms {
 using DwellFixture.Drawing;
 public class DataGridViewCell { public object Value {get;set;} }
 public class DataGridViewImageCell : DataGridViewCell {
    public bool ValueIsIcon {get;set;}
    public Type ValueType {get;set;}
    public string RawType { get {return Value == null ? "" : Value.GetType().FullName;} }
    public Image ReadFormatted() {
      if(Value == null) return null;
      var i=Value as Image;
      if(i==null) throw new FormatException("Value '"+Value+"' cannot be converted to type 'Image'.");
      return i;
    }
 }
 public class DataGridViewTextBoxCell : DataGridViewCell {}
 public class DataGridViewButtonCell : DataGridViewCell {}
 public class DataGridViewCheckBoxCell : DataGridViewCell {}
 public sealed class RowArrayFixture {
   public DataGridViewImageCell Cell = new DataGridViewImageCell();
   public void Add(object[] values){ Cell.Value=values[0]; }
 }
}
'@
Add-Type -TypeDefinition ($bridge+"`n"+$fixture)
function Get-TestArtwork {return (New-Object DwellFixture.Drawing.Bitmap)}
$bitmap=Get-TestArtwork
$old=[DwellFixture.Forms.RowArrayFixture]::new()
$old.Add([object[]]@($bitmap,'Test app','Installed','Keep'))
Check ($old.Cell.RawType -eq 'System.Management.Automation.PSObject') 'Prior row Add(object[]) retained the PowerShell wrapper'
$refused=$false
try{$null=$old.Cell.ReadFormatted()}catch{$refused=$_.Exception.ToString() -match "Value 'System.Drawing.Bitmap' cannot be converted to type 'Image'"}
Check $refused 'Prior wrapping reproduces the reported Formatter message with equivalent assignability check'
$c=[DwellFixture.Forms.DataGridViewImageCell]::new()
$c.ValueIsIcon=$true
Check ([DwellGridCellBridge]::SetImage($c,$bitmap,$null)) 'Typed bridge accepts raw or wrapped Bitmap'
Check ($c.RawType -ceq 'DwellFixture.Drawing.Bitmap' -and -not $c.ValueIsIcon -and $c.ValueType -eq [DwellFixture.Drawing.Image]) 'Bridge stores genuine image not PSObject and fixes the cell type'
Check ($null -ne $c.ReadFormatted()) 'Equivalent formatter accepts corrected value'
$fallback=Get-TestArtwork
Check ([DwellGridCellBridge]::SetImage($c,$null,$fallback)) 'Missing icon uses fallback'
Check ([object]::ReferenceEquals($c.Value,$fallback)) 'Fallback retained exactly'
Check ([DwellGridCellBridge]::SetImage($c,[byte[]](1,2,3),$fallback)) 'Corrupt bytes use fallback'
Check ([object]::ReferenceEquals($c.Value,$fallback)) 'Corrupt bytes cannot enter image cell'
$bitmap.Dispose()
Check (-not [DwellGridCellBridge]::IsUsableImage($bitmap)) 'Disposed icon is unusable'
Check ([DwellGridCellBridge]::SetImage($c,$bitmap,$fallback)) 'Disposed icon uses fallback'
$fallback.Dispose()
Check (-not [DwellGridCellBridge]::SetImage($c,$bitmap,$fallback)) 'If both fail, null replaces cell value'
Check ($null -eq $c.Value -and $null -eq $c.ReadFormatted()) 'Null image is honest and format-safe'
$tc=[DwellFixture.Forms.DataGridViewTextBoxCell]::new()
[DwellGridCellBridge]::SetText($tc,'Installed')
Check ($tc.Value -is [string] -and $tc.Value -ceq 'Installed') 'Typed text cell'
[DwellGridCellBridge]::SetText($tc,$null)
Check ($tc.Value -ceq '') 'Missing text becomes empty string'
$bc=[DwellFixture.Forms.DataGridViewButtonCell]::new()
[DwellGridCellBridge]::SetText($bc,'Disable');Check ($bc.Value -ceq 'Disable') 'Typed action cell'
$ck=[DwellFixture.Forms.DataGridViewCheckBoxCell]::new()
[DwellGridCellBridge]::SetChecked($ck,$true)
Check ($ck.Value -is [bool] -and $ck.Value) 'Typed checkbox cell'
[DwellGridCellBridge]::SetChecked($ck,$false);Check (-not $ck.Value) 'Typed checkbox untick'
$files=@('App/FireTV-Tidy.ps1','App/InterfacePanel.ps1','App/AppSetup.ps1','App/AutoSetupPanel.ps1','App/MaintenancePanel.ps1')
foreach($file in $files) {
 $raw=Get-Content (Join-Path $root $file) -Raw
 Check ($raw -notmatch 'Rows\.Add\(\[object\[\]\]') "$file never inserts PSObject array into grid"
 Check ($raw -match '\[DwellGridCellBridge\]::SetText') "$file uses explicit cell binding"
}
foreach($file in @('App/FireTV-Tidy.ps1','App/InterfacePanel.ps1')) {
 $raw=Get-Content (Join-Path $root $file) -Raw
 Check ($raw -match '\[DwellGridCellBridge\]::SetImage') "$file uses typed image binding"
 Check ($raw -match 'ValuesAreIcons=\$false;\$[a-zA-Z]+\.ValueType=\[Drawing.Image\];\$[a-zA-Z]+\.DefaultCellStyle.NullValue=\$null') "$file configures image and null types explicitly"
}
foreach($name in 'AppsGrid','OverviewGrid','RequestedSetupGrid','AutoSetupGrid','DeviceSettingsGrid') {
 $hit=@($files | ForEach-Object {Select-String -Path (Join-Path $root $_) -SimpleMatch "'$name'"})
 Check ($hit.Count -ge 1) "Unexpected DataError logged for $name"
}
$build=Get-Content (Join-Path $root 'Windows/Build-Windows.ps1') -Raw
Check ($build -match 'Compile|Compilation' -and $build -match 'GridCellBridge\.cs') 'Packaged host compiles same typed bridge'
Write-Output "Dwell grid binding: $script:n checks passed (real PowerShell wrapping + actual bridge compiled with equivalent CLR type stubs; native Windows formatter not executed)."
