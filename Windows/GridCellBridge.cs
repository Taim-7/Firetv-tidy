using System;
using System.Drawing;
using System.Management.Automation;
using System.Windows.Forms;

public static class DwellGridCellBridge
{
    // A PowerShell function result can be a PSObject even though ToString()
    // says System.Drawing.Bitmap. A WinForms object[] row initializer preserves
    // that wrapper, so Formatter receives a type which is not a Drawing.Image.
    private static object Unwrap(object value)
    {
        var wrapped = value as PSObject;
        return wrapped == null ? value : wrapped.BaseObject;
    }

    private static Image UsableImage(object candidate)
    {
        var image = Unwrap(candidate) as Image;
        if (image == null) return null;
        try
        {
            return image.Width > 0 && image.Height > 0 ? image : null;
        }
        catch (ArgumentException) { return null; } // e.g. already disposed
        catch (ObjectDisposedException) { return null; }
        catch (System.Runtime.InteropServices.ExternalException) { return null; }
    }

    public static bool IsUsableImage(object candidate)
    {
        return UsableImage(candidate) != null;
    }

    public static bool SetImage(DataGridViewImageCell cell, object candidate, object fallback)
    {
        if (cell == null) throw new ArgumentNullException("cell");
        // Use the Image column, not an Icon column. The C# assignment stores a
        // genuine managed Image reference rather than a PowerShell wrapper.
        if (cell.ValueIsIcon) cell.ValueIsIcon = false;
        if (cell.ValueType != typeof(Image)) cell.ValueType = typeof(Image);
        var image = UsableImage(candidate) ?? UsableImage(fallback);
        cell.Value = image;
        return image != null;
    }

    public static void SetText(DataGridViewCell cell, string value)
    {
        if (cell == null) throw new ArgumentNullException("cell");
        if (!(cell is DataGridViewTextBoxCell) && !(cell is DataGridViewButtonCell))
            throw new ArgumentException("Expected a text or button cell.", "cell");
        cell.Value = value ?? String.Empty;
    }

    public static void SetChecked(DataGridViewCheckBoxCell cell, bool value)
    {
        if (cell == null) throw new ArgumentNullException("cell");
        cell.Value = value;
    }
}

public static class DwellGridActionPainter
{
    public static void SetDarkActionPainting(DataGridView grid) {
        if (grid == null) return;
        grid.CellPainting -= PaintActionCell;
        grid.CellPainting += PaintActionCell;
    }
    private static void PaintActionCell(object sender, DataGridViewCellPaintingEventArgs e) {
        var grid = sender as DataGridView;
        if (grid == null || e.RowIndex < 0 || e.ColumnIndex < 0) return;
        // Keep read-only checkbox cells readable and noninteractive. The underlying
        // native ReadOnly gate still handles keyboard and mouse, not this painter.
        if (grid.Columns[e.ColumnIndex] is DataGridViewCheckBoxColumn) {
            if (grid.Rows[e.RowIndex].Cells[e.ColumnIndex].ReadOnly || !grid.Enabled) {
                e.PaintBackground(e.CellBounds, true); e.Handled=true; return;
            }
            if (SystemInformation.HighContrast) return;
            e.PaintBackground(e.CellBounds, true);
            int z=Math.Max(12,Math.Min(18,e.CellBounds.Height-8));
            Rectangle square=new Rectangle(e.CellBounds.Left+(e.CellBounds.Width-z)/2,e.CellBounds.Top+(e.CellBounds.Height-z)/2,z,z);
            bool tick=e.Value is bool && (bool)e.Value;
            using(var b=new SolidBrush(tick?DwellPalette.Primary:DwellPalette.Raised))e.Graphics.FillRectangle(b,square);
            using(var p=new Pen(DwellPalette.Accent))e.Graphics.DrawRectangle(p,square);
            if(tick)using(var p=new Pen(DwellPalette.Ink,2))e.Graphics.DrawLines(p,new[]{new Point(square.Left+3,square.Top+z/2),new Point(square.Left+z/2,square.Bottom-4),new Point(square.Right-3,square.Top+4)});
            if(grid.Focused && grid.CurrentCell!=null && grid.CurrentCell.RowIndex==e.RowIndex && grid.CurrentCell.ColumnIndex==e.ColumnIndex)ControlPaint.DrawFocusRectangle(e.Graphics,e.CellBounds);
            e.Handled=true;return;
        }
        if (!(grid.Columns[e.ColumnIndex] is DataGridViewButtonColumn)) return;
        string label = Convert.ToString(e.FormattedValue) ?? String.Empty;
        bool eligible = grid.Enabled && label.Length > 0 && label != "—";
        if(!eligible){e.PaintBackground(e.CellBounds,true);e.Handled=true;return;}
        if(SystemInformation.HighContrast)return;
        e.PaintBackground(e.CellBounds, true);
        Rectangle r=Rectangle.Inflate(e.CellBounds,-4,-4);
        if(r.Width<=0||r.Height<=0)return;
        Color fill=eligible?DwellPalette.Raised:DwellPalette.DisabledSurface;
        Color ink=eligible?DwellPalette.Ink:DwellPalette.DisabledInk;
        using(var b=new SolidBrush(fill))e.Graphics.FillRectangle(b,r);
        if(eligible)using(var pen=new Pen(DwellPalette.Border))e.Graphics.DrawRectangle(pen,r.Left,r.Top,r.Width-1,r.Height-1);
        TextRenderer.DrawText(e.Graphics,label,e.CellStyle.Font??grid.Font,r,ink,TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis|TextFormatFlags.NoPrefix|TextFormatFlags.SingleLine);
        if(grid.Focused&&grid.CurrentCell!=null&&grid.CurrentCell.RowIndex==e.RowIndex&&grid.CurrentCell.ColumnIndex==e.ColumnIndex)ControlPaint.DrawFocusRectangle(e.Graphics,r);
        e.Handled=true;
    }
}

// Shared, deterministic WinForms palette. Native disabled button paint can ignore ForeColor;
// retain the real Button/ComboBox/CheckBox semantics and draw only their presentation.
public static class DwellPalette
{
    public static readonly Color Surface=Color.FromArgb(19,25,35);
    public static readonly Color Raised=Color.FromArgb(30,40,55);
    public static readonly Color Border=Color.FromArgb(62,79,101);
    public static readonly Color Ink=Color.FromArgb(231,238,248);
    public static readonly Color Muted=Color.FromArgb(176,190,209);
    public static readonly Color DisabledSurface=Color.FromArgb(39,49,63);
    public static readonly Color DisabledInk=Color.FromArgb(165,180,200);
    public static readonly Color Primary=Color.FromArgb(39,96,161);
    public static readonly Color PrimaryInk=Color.White;
    public static readonly Color Accent=Color.FromArgb(104,169,235);
    public static readonly Color AccentInk=Color.FromArgb(185,218,252);
    public static readonly Color Selected=Color.FromArgb(42,65,94);
    public static Color Mix(Color a, Color b, int percent) {
        int p=Math.Max(0,Math.Min(100,percent));return Color.FromArgb((a.R*(100-p)+b.R*p)/100,(a.G*(100-p)+b.G*p)/100,(a.B*(100-p)+b.B*p)/100);
    }
    public static Color ButtonFill(bool enabled,Color normal,bool hot,bool pressed) {
        if(!enabled)return DisabledSurface;
        return pressed?Mix(normal,Color.Black,16):hot?Mix(normal,Accent,16):normal;
    }
    public static Color ButtonInk(bool enabled,Color normal) {return enabled?normal:DisabledInk;}
}
public class DwellButton : Button
{
    private bool hot,down;
    public DwellButton(){SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer,true);UseVisualStyleBackColor=false;UseMnemonic=false;Height=36;Margin=new Padding(4);}
    protected override void OnMouseEnter(EventArgs e){hot=true;Invalidate();base.OnMouseEnter(e);}
    protected override void OnMouseLeave(EventArgs e){hot=false;down=false;Invalidate();base.OnMouseLeave(e);}
    protected override void OnMouseDown(MouseEventArgs e){if(e.Button==MouseButtons.Left)down=true;Invalidate();base.OnMouseDown(e);}
    protected override void OnMouseUp(MouseEventArgs e){down=false;Invalidate();base.OnMouseUp(e);}
    protected override void OnEnabledChanged(EventArgs e){down=false;hot=false;base.OnEnabledChanged(e);Invalidate();}
    protected override void OnGotFocus(EventArgs e){base.OnGotFocus(e);Invalidate();}
    protected override void OnLostFocus(EventArgs e){down=false;base.OnLostFocus(e);Invalidate();}
    protected override void OnPaint(PaintEventArgs e){
        bool hc=SystemInformation.HighContrast;
        Color fill=hc?(Enabled&&down?SystemColors.Highlight:SystemColors.Control):DwellPalette.ButtonFill(Enabled,BackColor,hot,down),ink=hc?(Enabled?(down?SystemColors.HighlightText:SystemColors.ControlText):SystemColors.GrayText):DwellPalette.ButtonInk(Enabled,ForeColor);
        using(var b=new SolidBrush(fill))e.Graphics.FillRectangle(b,ClientRectangle);
        var border=hc?(Focused&&Enabled?SystemColors.Highlight:SystemColors.ControlDark):Focused&&Enabled?DwellPalette.Accent:(!Enabled?DwellPalette.Border:FlatAppearance.BorderColor);
        if((FlatAppearance.BorderSize>0||Focused||!Enabled)&&Width>1&&Height>1)
            using(var p=new Pen(border,Focused&&Enabled?2:1))e.Graphics.DrawRectangle(p,0,0,Width-1,Height-1);
        var flags=TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter|TextFormatFlags.WordBreak|TextFormatFlags.EndEllipsis|TextFormatFlags.NoPadding;
        if(!UseMnemonic)flags|=TextFormatFlags.NoPrefix;else if(!ShowKeyboardCues)flags|=TextFormatFlags.HidePrefix;
        int hx=DwellButtonLayout.HorizontalInset(DeviceDpi),vy=DwellButtonLayout.VerticalInset(DeviceDpi);
        Rectangle r=Rectangle.FromLTRB(hx+Padding.Left,vy+Padding.Top,ClientSize.Width-hx-Padding.Right,ClientSize.Height-vy-Padding.Bottom);
        if(r.Width>0&&r.Height>0)TextRenderer.DrawText(e.Graphics,Text,Font,r,ink,flags);
    }
}
// Pure DPI metrics are shared by the actual painted button and PowerShell geometry.
// Keep a consistent single-line action height, growing only for wrapped text.
public static class DwellButtonLayout
{
    public static int Scale(int logical,int dpi) {
        return Math.Max(1,(int)Math.Round(logical*Math.Max(96,dpi)/96.0,MidpointRounding.AwayFromZero));
    }
    public static int HorizontalInset(int dpi) {return Scale(6,dpi);}
    public static int VerticalInset(int dpi) {return Scale(3,dpi);}
    public static int StandardHeight(int dpi) {return Scale(36,dpi);}
    public static int InputMarginTop(int dpi,int inputHeight) {
        return Scale(4,dpi)+(Math.Max(0,StandardHeight(dpi)-inputHeight)/2);
    }
    public static int InputMarginBottom(int dpi,int inputHeight) {
        int free=Math.Max(0,StandardHeight(dpi)-inputHeight);return Scale(4,dpi)+free-free/2;
    }
    public static int FitHeight(int dpi,int fontHeight,int textHeight,int padding) {
        return Math.Max(StandardHeight(dpi),Math.Max(fontHeight,textHeight)+2*VerticalInset(dpi)+Math.Max(0,padding)+Scale(2,dpi));
    }
}
public class DwellComboBox : ComboBox
{
    public DwellComboBox(){DrawMode=DrawMode.OwnerDrawFixed;FlatStyle=FlatStyle.Flat;}
    protected override void OnFontChanged(EventArgs e){base.OnFontChanged(e);ItemHeight=Math.Max(15,Font.Height+3); }
    protected override void OnDrawItem(DrawItemEventArgs e){
        bool hc=SystemInformation.HighContrast;
        bool disabled=!Enabled||(e.State&DrawItemState.Disabled)!=0;
        bool selected=(e.State&DrawItemState.Selected)!=0&&!disabled;
        Color fill=hc?(selected?SystemColors.Highlight:SystemColors.Window):disabled?DwellPalette.DisabledSurface:selected?DwellPalette.Selected:BackColor;
        Color ink=hc?(disabled?SystemColors.GrayText:selected?SystemColors.HighlightText:SystemColors.WindowText):disabled?DwellPalette.DisabledInk:ForeColor;
        using(var b=new SolidBrush(fill))e.Graphics.FillRectangle(b,e.Bounds);
        string label=e.Index>=0&&e.Index<Items.Count?GetItemText(Items[e.Index]):Text;
        Rectangle rect=Rectangle.Inflate(e.Bounds,-4,0);
        TextRenderer.DrawText(e.Graphics,label,Font,rect,ink,TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis|TextFormatFlags.SingleLine|TextFormatFlags.NoPrefix);
        if((e.State&DrawItemState.Focus)!=0&&!disabled)e.DrawFocusRectangle();
    }
}
public class DwellCheckBox : CheckBox
{
    public DwellCheckBox(){SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer,true);}
    protected override void OnPaint(PaintEventArgs e){
        if(SystemInformation.HighContrast||Height<13||Width<13){base.OnPaint(e);return;}
        e.Graphics.Clear(BackColor);
        int box=Math.Min(Height-4,Math.Max(13,Font.Height-3)),y=(Height-box)/2;
        Rectangle square=new Rectangle(2,y,box,box);
        using(var b=new SolidBrush(Checked?DwellPalette.Primary:DwellPalette.Raised))e.Graphics.FillRectangle(b,square);
        using(var p=new Pen(Focused&&Enabled?DwellPalette.Accent:DwellPalette.Border))e.Graphics.DrawRectangle(p,square);
        if(CheckState==CheckState.Checked)using(var p=new Pen(Enabled?DwellPalette.Ink:DwellPalette.DisabledInk,2)){
            e.Graphics.DrawLines(p,new[]{new Point(square.Left+3,square.Top+box/2),new Point(square.Left+box/2,square.Bottom-4),new Point(square.Right-3,square.Top+4)});
        }else if(CheckState==CheckState.Indeterminate)using(var p=new Pen(DwellPalette.Muted,2)){e.Graphics.DrawLine(p,square.Left+3,square.Top+box/2,square.Right-3,square.Top+box/2);}
        Rectangle text=new Rectangle(square.Right+6,0,Math.Max(1,Width-square.Right-8),Height);
        TextRenderer.DrawText(e.Graphics,Text,Font,text,Enabled?ForeColor:DwellPalette.DisabledInk,TextFormatFlags.Left|TextFormatFlags.VerticalCenter|TextFormatFlags.WordBreak|TextFormatFlags.EndEllipsis);
        if(Focused&&Enabled)ControlPaint.DrawFocusRectangle(e.Graphics,text);
    }
}
public class DwellRadioButton : RadioButton {
    public DwellRadioButton(){SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer,true);}
    protected override void OnPaint(PaintEventArgs e){
        if(SystemInformation.HighContrast||Height<13||Width<13){base.OnPaint(e);return;}
        e.Graphics.Clear(BackColor);int box=Math.Min(Height-4,Math.Max(13,Font.Height-3));Rectangle r=new Rectangle(2,(Height-box)/2,box,box);
        using(var b=new SolidBrush(DwellPalette.Raised))e.Graphics.FillEllipse(b,r);
        using(var p=new Pen(Focused&&Enabled?DwellPalette.Accent:DwellPalette.Border))e.Graphics.DrawEllipse(p,r);
        if(Checked)using(var b=new SolidBrush(Enabled?DwellPalette.Accent:DwellPalette.DisabledInk))e.Graphics.FillEllipse(b,Rectangle.Inflate(r,-3,-3));
        Rectangle t=new Rectangle(r.Right+6,0,Math.Max(1,Width-r.Right-8),Height);
        TextRenderer.DrawText(e.Graphics,Text,Font,t,Enabled?ForeColor:DwellPalette.DisabledInk,TextFormatFlags.Left|TextFormatFlags.VerticalCenter|TextFormatFlags.WordBreak|TextFormatFlags.EndEllipsis);
        if(Focused&&Enabled)ControlPaint.DrawFocusRectangle(e.Graphics,t);
    }
}
// The native TabControl is still the route selector. There is no visible tab strip:
// full-client page bounds and our paint replace the bright Windows tab frame.
public class DwellPageHost : TabControl
{
    public DwellPageHost(){SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer,true);}
    public override Rectangle DisplayRectangle {get{return SystemInformation.HighContrast?base.DisplayRectangle:ClientRectangle;}}
    protected override void OnPaintBackground(PaintEventArgs e){if(SystemInformation.HighContrast)base.OnPaintBackground(e);else e.Graphics.Clear(BackColor);}
    protected override void OnPaint(PaintEventArgs e){if(SystemInformation.HighContrast)base.OnPaint(e);else e.Graphics.Clear(BackColor);}
}
// An indeterminate activity cue, not a fabricated percentage. Timer runs only while visible.
public class DwellProgress : Control
{
    private readonly Timer timer=new Timer();private int offset;
    private ProgressBarStyle style=ProgressBarStyle.Blocks;
    public DwellProgress(){SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer,true);TabStop=false;AccessibleRole=AccessibleRole.ProgressBar;AccessibleName="Task in progress";timer.Interval=50;timer.Tick+=(s,e)=>{offset=(offset+Math.Max(2,Width/35))%Math.Max(1,Width);Invalidate();};}
    public ProgressBarStyle Style {get{return style;}set{style=value;UpdateAnimation();Invalidate();}}
    public int MarqueeAnimationSpeed {get{return timer.Interval;}set{timer.Interval=Math.Max(30,value);}}
    private void UpdateAnimation(){if(IsDisposed||Disposing)return;if(Visible&&style==ProgressBarStyle.Marquee)timer.Start();else timer.Stop();}
    protected override void OnVisibleChanged(EventArgs e){base.OnVisibleChanged(e);UpdateAnimation();}
    protected override void Dispose(bool disposing){if(disposing)timer.Stop();base.Dispose(disposing);if(disposing)timer.Dispose();}
    protected override void OnPaint(PaintEventArgs e){Color back=SystemInformation.HighContrast?SystemColors.ControlDark:DwellPalette.DisabledSurface;Color ink=SystemInformation.HighContrast?SystemColors.Highlight:DwellPalette.Accent;
        using(var b=new SolidBrush(back))e.Graphics.FillRectangle(b,ClientRectangle);
        if(style==ProgressBarStyle.Marquee&&Width>0){int length=Math.Max(12,Width/3);using(var b=new SolidBrush(ink)){e.Graphics.FillRectangle(b,offset,0,Math.Min(length,Width-offset),Height);if(offset+length>Width)e.Graphics.FillRectangle(b,0,0,offset+length-Width,Height);}}
    }
}
public class DwellMenuColors : ProfessionalColorTable
{
    public override Color ToolStripDropDownBackground {get{return DwellPalette.Raised;}}
    public override Color MenuItemSelected {get{return DwellPalette.Selected;}}
    public override Color MenuItemBorder {get{return DwellPalette.Border;}}
    public override Color MenuBorder {get{return DwellPalette.Border;}}
    public override Color ImageMarginGradientBegin {get{return DwellPalette.Raised;}}
    public override Color ImageMarginGradientMiddle {get{return DwellPalette.Raised;}}
    public override Color ImageMarginGradientEnd {get{return DwellPalette.Raised;}}
    public override Color SeparatorDark {get{return DwellPalette.Border;}}
    public override Color SeparatorLight {get{return DwellPalette.Raised;}}
}
public class DwellMenuRenderer : ToolStripProfessionalRenderer
{
    public DwellMenuRenderer():base(new DwellMenuColors()){RoundedEdges=false;}
    protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e){e.TextColor=e.Item.Enabled?DwellPalette.Ink:DwellPalette.DisabledInk;base.OnRenderItemText(e);}
}
