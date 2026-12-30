# Native Windows Forms presentation; automatic checks log into Activity.
$script:Tips=New-Object Windows.Forms.ToolTip
$script:UiScale=1.0
$script:LastViewIdentity=$null;$script:ToolDialog=$null;$script:NextTidyPage=$null;$script:AppOptionsExpanded=$false
$script:DwellRecommendedPlan=$null;$script:DwellFilterBatch=$false
# StrictMode is inherited from the engine; initialize before first construction-time call.
$script:DwellAppliedFilterExpansion=$null
$script:DwellPendingTask=''
$script:TaskTitle='Ready';$script:StatusMessage='Find or enter a TV, then Connect & scan.';$script:TaskOutcome='';$script:UIHadProblem=$false
$script:TaskWatch=New-Object Diagnostics.Stopwatch
$script:TaskTimer=New-Object Windows.Forms.Timer;$script:TaskTimer.Interval=1000
$script:SearchTimer=New-Object Windows.Forms.Timer;$script:SearchTimer.Interval=220

# Keep fixed construction dimensions for the normal desktop, but measure every
# visible flow row using actual control sizes at the current DPI. Tabs and tools
# retain a vertical scroll fallback when the screen cannot hold the content.
$script:DwellResponsiveBusy=$false
$script:DwellResponsiveForms=New-Object 'System.Collections.Generic.HashSet[object]'
$script:DwellResponsiveControls=New-Object 'System.Collections.Generic.HashSet[object]'
$script:DwellResponsiveWidth=@{}
$script:DwellResponsiveTimers=@{}
$script:DwellResponsiveTimerOwners=@{}
function Get-DwellWrapHeight([object[]]$Items,[int]$Width,[int]$VerticalPadding=0,[switch]$Vertical) {
    if($Width -lt 1){return [Math]::Max(0,$VerticalPadding)}
    $total=[Math]::Max(0,$VerticalPadding);$used=0;$rowHeight=0
    foreach($item in $Items) {
        if($null -eq $item -or -not $item.Visible){continue}
        $w=[Math]::Max(1,[Math]::Min($Width,[int]$item.Width));$h=[Math]::Max(1,[int]$item.Height)
        if($Vertical){$total+=$h;continue}
        if($used -gt 0 -and $used+$w -gt $Width){$total+=$rowHeight;$used=0;$rowHeight=0}
        $used+=$w;$rowHeight=[Math]::Max($rowHeight,$h)
        if($item.BreakAfter){$total+=$rowHeight;$used=0;$rowHeight=0}
    }
    return ($total+$rowHeight)
}
function Get-DwellMeasureText($Control,[int]$Width,[switch]$Button) {
    $flags=[Windows.Forms.TextFormatFlags]::WordBreak -bor [Windows.Forms.TextFormatFlags]::TextBoxControl
    if($Button){$flags=$flags -bor [Windows.Forms.TextFormatFlags]::NoPrefix}
    $inner=[Math]::Max(1,$Width-$Control.Padding.Horizontal)
    $size=[Windows.Forms.TextRenderer]::MeasureText([string]$Control.Text,$Control.Font,(New-Object Drawing.Size($inner,32767)),$flags)
    return [Math]::Max($Control.Font.Height,$size.Height)+$Control.Padding.Vertical+4
}
# Measure the exact DwellButton-painted text box at the current control DPI.
function Get-DwellButtonFitHeight($Button,[int]$Width) {
    $dpi=[int]$Button.DeviceDpi
    $inside=[Math]::Max(1,$Width-2*[DwellButtonLayout]::HorizontalInset($dpi)-$Button.Padding.Horizontal)
    $flags=[Windows.Forms.TextFormatFlags]::WordBreak -bor [Windows.Forms.TextFormatFlags]::NoPadding -bor [Windows.Forms.TextFormatFlags]::NoPrefix
    $size=[Windows.Forms.TextRenderer]::MeasureText([string]$Button.Text,$Button.Font,(New-Object Drawing.Size($inside,32767)),$flags)
    return [DwellButtonLayout]::FitHeight($dpi,$Button.Font.Height,$size.Height,$Button.Padding.Vertical)
}
function Set-DwellFlowInputAlignment($Control,[int]$Dpi) {
    # Centre inline single-line search/select fields alongside the common button band.
    $top=[DwellButtonLayout]::InputMarginTop($Dpi,$Control.Height)
    $bottom=[DwellButtonLayout]::InputMarginBottom($Dpi,$Control.Height)
    if($Control.Margin.Top -ne $top -or $Control.Margin.Bottom -ne $bottom){
        $Control.Margin=New-Object Windows.Forms.Padding($Control.Margin.Left,$top,$Control.Margin.Right,$bottom)
    }
}
function Measure-DwellFlow($Flow,[int]$AvailableWidth) {
    $window=$Flow.FindForm()
    if($null -eq $window -or -not $window.IsHandleCreated -or -not $window.Visible -or -not $Flow.Visible -or $AvailableWidth -le 0){return [Math]::Max(1,$Flow.Height)}
    $inner=[Math]::Max(1,$AvailableWidth-$Flow.Padding.Horizontal-3)
    $vertical=$Flow.FlowDirection -in @([Windows.Forms.FlowDirection]::TopDown,[Windows.Forms.FlowDirection]::BottomUp)
    if(-not $vertical){$Flow.WrapContents=$true}
    if($vertical -or $Flow.VerticalScroll.Visible){$inner=[Math]::Max(1,$inner-[Windows.Forms.SystemInformation]::VerticalScrollBarWidth)}
    $items=@()
    foreach($child in $Flow.Controls) {
        if(-not $child.Visible){continue}
        $cap=[Math]::Max(1,$inner-$child.Margin.Horizontal)
        if(-not $script:DwellResponsiveWidth.ContainsKey($child)){$script:DwellResponsiveWidth[$child]=[pscustomobject]@{Width=$child.Width;Height=$child.Height}}
        $base=$script:DwellResponsiveWidth[$child]
        if($child -is [Windows.Forms.Label] -or $child -is [Windows.Forms.LinkLabel]) {
            $child.MaximumSize=New-Object Drawing.Size($cap,0)
            $child.AutoEllipsis=$false
            if(-not $vertical -and (([string]$child.Text -in @('Search','TV action','Sort','App:','Find app','TV IP:','TV address')) -or ((Get-Variable BusyAddress -Scope Script -ErrorAction SilentlyContinue) -and [object]::ReferenceEquals($child,$script:BusyAddress)))){
                Set-DwellFlowInputAlignment $child ([int]$child.DeviceDpi)
            }
        } elseif($child -is [Windows.Forms.Button] -or $child -is [Windows.Forms.CheckBox] -or $child -is [Windows.Forms.RadioButton]) {
            if($child -is [Windows.Forms.CheckBox] -or $child -is [Windows.Forms.RadioButton]){
                $needed=[Windows.Forms.TextRenderer]::MeasureText([string]$child.Text,$child.Font).Width+26
                $child.AutoSize=$false
                $target=if($vertical){$cap}else{[Math]::Min($cap,[Math]::Max([int]$base.Width,$needed))}
                if($child.Width -ne $target){$child.Width=$target}
                $height=[Math]::Max([int]$base.Height,(Get-DwellMeasureText $child ([Math]::Max(1,$target-22)) -Button))
                if($child.Height -ne $height){$child.Height=$height}
            }else{
                $target=[Math]::Min($cap,[Math]::Max(1,[int]$base.Width))
                # Read actual font extents. Widen a button to fit its label when
                # possible, otherwise increase its height for wrapped text.
                if($child -is [Windows.Forms.Button]) {
                    $inset=if($child -is [DwellButton]){2*[DwellButtonLayout]::HorizontalInset([int]$child.DeviceDpi)+[DwellButtonLayout]::Scale(4,[int]$child.DeviceDpi)}else{16}
                    $needed=[Windows.Forms.TextRenderer]::MeasureText([string]$child.Text,$child.Font).Width+$child.Padding.Horizontal+$inset
                    if($null -ne $child.Image){$needed+=$child.Image.Width+8}
                    $target=[Math]::Min($cap,[Math]::Max($target,$needed))
                }elseif($vertical){$target=$cap}
                if($child.Width -ne $target){$child.Width=$target}
                if($child -is [DwellButton]){
                    $height=Get-DwellButtonFitHeight $child $target
                }else{
                    $textWidth=[Math]::Max(1,$target-14)
                    $height=[Math]::Max([int]$base.Height,(Get-DwellMeasureText $child $textWidth -Button))
                }
                if($child.Height -ne $height){$child.Height=$height}
            }
        } elseif($child -is [Windows.Forms.FlowLayoutPanel]) {
            $target=[Math]::Min($cap,[Math]::Max(1,[int]$base.Width))
            if($child.Width -ne $target){$child.Width=$target}
            $height=Measure-DwellFlow $child $child.ClientSize.Width
            if($child.Height -ne $height){$child.Height=$height}
        } elseif($child -is [Windows.Forms.ComboBox] -or $child -is [Windows.Forms.TextBox] -or $child -is [Windows.Forms.ListBox]) {
            $target=[Math]::Min($cap,[Math]::Max(1,[int]$base.Width))
            if($child.Width -ne $target){$child.Width=$target}
            if(-not $vertical -and ($child -is [Windows.Forms.ComboBox] -or ($child -is [Windows.Forms.TextBox] -and -not $child.Multiline))){
                Set-DwellFlowInputAlignment $child ([int]$child.DeviceDpi)
            }
        }
        $items+=@([pscustomobject]@{Width=$child.Width+$child.Margin.Horizontal;Height=$child.Height+$child.Margin.Vertical;Visible=$child.Visible;BreakAfter=$Flow.GetFlowBreak($child)})
    }
    return (Get-DwellWrapHeight $items $inner ($Flow.Padding.Vertical+4) -Vertical:$vertical)
}
# Pure height calculation also used by the non-Windows geometry regression.
function Get-DwellMeasuredContentHeight([object[]]$Rows,[int]$Padding,[int]$BodyMinimum) {
    $total=[Math]::Max(0,$Padding)
    foreach($row in $Rows){
        if([string]$row.SizeType -ceq 'Absolute'){$total+=[int][Math]::Ceiling([Math]::Max(0,[double]$row.Height))}
        elseif([string]$row.SizeType -ceq 'Percent'){$total+=[Math]::Max(0,$BodyMinimum)}
    }
    return $total
}
function Update-DwellMeasuredTable($Table) {
    if(-not $Table.Visible -or $Table.ClientSize.Width -le 0){return}
    $widths=@($Table.GetColumnWidths())
    if(-not $widths.Count){return}
    for($rowIndex=0;$rowIndex -lt $Table.RowStyles.Count;$rowIndex++){
        $style=$Table.RowStyles[$rowIndex]
        if($style.SizeType.ToString() -cne 'Absolute' -or $style.Height -le 0){continue}
        $needed=0;$measurable=$false
        foreach($child in $Table.Controls){
            if(-not $child.Visible -or $Table.GetRow($child) -ne $rowIndex -or $Table.GetRowSpan($child) -ne 1){continue}
            $col=$Table.GetColumn($child);if($col -lt 0 -or $col -ge $widths.Count){continue}
            $end=[Math]::Min($widths.Count-1,$col+$Table.GetColumnSpan($child)-1)
            $available=[int](($widths[$col..$end] | Measure-Object -Sum).Sum)-$child.Margin.Horizontal
            if($available -le 0){continue}
            if($child -is [Windows.Forms.FlowLayoutPanel]){
                $child.AutoScroll=$true;$measurable=$true
                $needed=[Math]::Max($needed,(Measure-DwellFlow $child $available)+$child.Margin.Vertical)
            }elseif($child -is [Windows.Forms.Label]){
                $measurable=$true
                if($child.AutoSize){$child.MaximumSize=New-Object Drawing.Size($available,0)}
                if($child -ne $script:TaskStatus){$child.AutoEllipsis=$false}
                $needed=[Math]::Max($needed,(Get-DwellMeasureText $child $available)+$child.Margin.Vertical)
                if($child -ne $script:TaskStatus){$script:Tips.SetToolTip($child,[string]$child.Text)}
            }elseif($child -is [Windows.Forms.Button] -or $child -is [Windows.Forms.CheckBox] -or $child -is [Windows.Forms.RadioButton]){
                # Docked tool-card buttons and review checkboxes are not flow children.
                # Reserve the actual wrapped text plus the paint/control inset.
                if($child -is [DwellButton]){$height=Get-DwellButtonFitHeight $child $available}
                else{
                    $inset=if($child -is [Windows.Forms.Button]){14}else{26}
                    $height=[Math]::Max($child.Font.Height+10,(Get-DwellMeasureText $child ([Math]::Max(1,$available-$inset)) -Button)+4)
                }
                $measurable=$true;$needed=[Math]::Max($needed,$height+$child.Margin.Vertical)
            }elseif($child -is [Windows.Forms.TableLayoutPanel] -and [string]$child.Tag -ceq 'DwellToolCards'){
                # The actual tool rows must determine the host height, not a generic
                # percentage-body minimum that can clip the lower optional tools.
                Update-DwellMeasuredTable $child
                $height=Get-DwellMeasuredContentHeight @($child.RowStyles) $child.Padding.Vertical 0
                $measurable=$true;$needed=[Math]::Max($needed,$height+$child.Margin.Vertical)
            }elseif($child -is [Windows.Forms.ComboBox]){
                $measurable=$true;$needed=[Math]::Max($needed,$child.PreferredHeight+$child.Margin.Vertical+4)
            }
        }
        if($measurable){
            $height=[Math]::Max(1,[int]$needed)
            if([Math]::Abs($style.Height-$height) -gt 1){$style.Height=$height}
        }
    }
    # When fixed rows exceed a page's viewport, preserve a readable minimum
    # body size. Page/tool hosts may scroll vertically without losing actions.
    # Direct review/tool-finder dialog tables also need a readable body on a small
    # working area. Do not scroll the main shell or the shared modal task footer.
    $modalContent=$Table.Parent -is [Windows.Forms.Form] -and -not [object]::ReferenceEquals($Table.Parent,$script:Form) -and @($Table.Controls|Where-Object {$_ -is [Windows.Forms.TextBox] -or $_ -is [Windows.Forms.ListBox] -or $_ -is [Windows.Forms.DataGridView]}).Count -gt 0
    if($Table.Parent -is [Windows.Forms.TabPage] -or ($Table.Parent -is [Windows.Forms.Panel] -and $Table.Parent.Parent -is [Windows.Forms.TableLayoutPanel]) -or $modalContent){
        $Table.AutoScroll=$true
        $minimum=Get-DwellMeasuredContentHeight @($Table.RowStyles) $Table.Padding.Vertical ([Math]::Max(96,6*$Table.Font.Height))
        $target=New-Object Drawing.Size(0,$minimum)
        if($Table.AutoScrollMinSize -ne $target){$Table.AutoScrollMinSize=$target}
    }
}
function Update-DwellResponsiveTree($Root) {
    if($null -eq $Root -or $Root.IsDisposed -or -not $Root.Visible){return}
    if($Root -is [Windows.Forms.TableLayoutPanel]){Update-DwellMeasuredTable $Root}
    if($Root -is [Windows.Forms.FlowLayoutPanel] -and $Root.FlowDirection -in @([Windows.Forms.FlowDirection]::TopDown,[Windows.Forms.FlowDirection]::BottomUp)){
        $Root.AutoScroll=$true;$null=Measure-DwellFlow $Root $Root.ClientSize.Width
    }
    foreach($child in $Root.Controls){if($child.Visible -and -not ($child -is [Windows.Forms.DataGridView])){Update-DwellResponsiveTree $child}}
}
function Update-DwellResponsiveForm($Window) {
    if($script:DwellResponsiveBusy -or $null -eq $Window -or $Window.IsDisposed -or -not $Window.IsHandleCreated -or -not $Window.Visible){return}
    $script:DwellResponsiveBusy=$true
    try{Update-DwellResponsiveTree $Window}finally{$script:DwellResponsiveBusy=$false}
}

function Queue-DwellResponsiveForm($Window) {
    if($script:DwellResponsiveBusy -or $null -eq $Window -or $Window.IsDisposed -or -not $Window.IsHandleCreated -or -not $Window.Visible){return}
    if($script:DwellResponsiveTimers.ContainsKey($Window)){
        # Do not restart an already armed timer on every scan progress update.
        # One measurement occurs at most per 80 ms interval.
        $timer=$script:DwellResponsiveTimers[$Window]
        if(-not $timer.Enabled){$timer.Start()}
    }
}
function Register-DwellResponsiveControls($Control) {
    $new=$script:DwellResponsiveControls.Add($Control)
    if($new) {
        if($Control -is [Windows.Forms.Label] -or $Control -is [Windows.Forms.Button] -or $Control -is [Windows.Forms.CheckBox]){
            $Control.Add_TextChanged({param($sender,$event) Queue-DwellResponsiveForm $sender.FindForm()})
        }
        if($Control -is [Windows.Forms.TableLayoutPanel] -or $Control -is [Windows.Forms.FlowLayoutPanel]){
            $Control.Add_VisibleChanged({param($sender,$event) if($sender.Visible){Queue-DwellResponsiveForm $sender.FindForm()}})
        }
        $Control.Add_Disposed({param($sender,$event)
            $null=$script:DwellResponsiveControls.Remove($sender)
            if($script:DwellResponsiveWidth.ContainsKey($sender)){$script:DwellResponsiveWidth.Remove($sender)}
        })
    }
    if(-not ($Control -is [Windows.Forms.DataGridView])){foreach($child in $Control.Controls){Register-DwellResponsiveControls $child}}
}
function Register-DwellResponsiveForm($Window) {
    # The first theme pass occurs during construction. Measurement starts on
    # Shown, not on invisible controls with temporary default dimensions.
    if($null -eq (Get-Variable Tips -Scope Script -ErrorAction SilentlyContinue) -or $null -eq (Get-Variable TaskStatus -Scope Script -ErrorAction SilentlyContinue)){return}
    Register-DwellResponsiveControls $Window
    if($script:DwellResponsiveForms.Add($Window)){
        $timer=New-Object Windows.Forms.Timer;$timer.Interval=80
        $script:DwellResponsiveTimers[$Window]=$timer
        $script:DwellResponsiveTimerOwners[$timer]=$Window
        $timer.Add_Tick({param($sender,$event)
            $sender.Stop()
            if($script:DwellResponsiveTimerOwners.ContainsKey($sender)){Update-DwellResponsiveForm $script:DwellResponsiveTimerOwners[$sender]}
        })
        $Window.Add_Shown({param($sender,$event) Update-DwellResponsiveForm $sender})
        $Window.Add_SizeChanged({param($sender,$event) Queue-DwellResponsiveForm $sender})
        $Window.Add_FontChanged({param($sender,$event) Queue-DwellResponsiveForm $sender})
        if($null -ne $Window.PSObject.Methods['add_DpiChanged']){
            $Window.Add_DpiChanged({param($sender,$event)
                $script:DwellResponsiveWidth.Clear()
                Queue-DwellResponsiveForm $sender
            })
        }
        $Window.Add_Disposed({param($sender,$event)
            $null=$script:DwellResponsiveForms.Remove($sender)
            if($script:DwellResponsiveTimers.ContainsKey($sender)){
                $timer=$script:DwellResponsiveTimers[$sender];$timer.Stop();$script:DwellResponsiveTimerOwners.Remove($timer);$timer.Dispose();$script:DwellResponsiveTimers.Remove($sender)
            }
        })
    }
}

function Set-DwellGridSizingPolicy($Control) {
    # Fill columns and content-sized rows are controlled by layout, not by a
    # manual divider. Disable every resize path so no false mouse affordance.
    $Control.AllowUserToResizeColumns=$false
    $Control.AllowUserToResizeRows=$false
    $Control.RowHeadersWidthSizeMode='DisableResizing'
    $Control.ColumnHeadersHeightSizeMode='AutoSize'
    $Control.RowTemplate.Resizable='False'
    foreach($column in $Control.Columns){$column.Resizable='False'}
}
function Set-DwellGridTextLayout($Control) {
    Set-DwellGridSizingPolicy $Control
    $Control.ColumnHeadersDefaultCellStyle.WrapMode='True';$Control.ColumnHeadersHeightSizeMode='AutoSize'
    $Control.ScrollBars='Both';$Control.ShowCellToolTips=$true
    $Control.AutoSizeRowsMode='DisplayedCellsExceptHeaders'
    foreach($column in $Control.Columns){
        if($column -is [Windows.Forms.DataGridViewTextBoxColumn]){
            $column.DefaultCellStyle.WrapMode='True'
            $headerMin=[Windows.Forms.TextRenderer]::MeasureText([string]$column.HeaderText,$Control.Font).Width+14
            $column.MinimumWidth=[Math]::Max(55,[Math]::Min(240,$headerMin))
        }
    }
}
function Set-TidyTheme($Control) {
    if ([Windows.Forms.SystemInformation]::HighContrast) {
        $Control.ResetBackColor();$Control.ResetForeColor()
        if ($Control -is [Windows.Forms.Button]) {$Control.FlatStyle='Flat';$Control.UseVisualStyleBackColor=$false}
        if($Control -is [Windows.Forms.DataGridView]){Set-DwellGridTextLayout $Control}
        foreach ($child in $Control.Controls) {Set-TidyTheme $child};if($Control -is [Windows.Forms.Form]){Register-DwellResponsiveForm $Control};return
    }
    $ink=[DwellPalette]::Ink;$surface=[DwellPalette]::Surface
    $raised=[DwellPalette]::Raised;$border=[DwellPalette]::Border
    $Control.ForeColor=$ink
    if ($Control -is [Windows.Forms.Form] -or $Control -is [Windows.Forms.Panel] -or $Control -is [Windows.Forms.TabPage] -or $Control -is [Windows.Forms.TabControl]) {$Control.BackColor=$surface}
    if ($Control -is [Windows.Forms.Button]) {
        $Control.FlatStyle='Flat';$Control.FlatAppearance.BorderColor=$border;$Control.FlatAppearance.BorderSize=1
        $Control.FlatAppearance.MouseOverBackColor=[DwellPalette]::Selected
        $Control.FlatAppearance.MouseDownBackColor=[DwellPalette]::Primary
        $Control.BackColor=$raised
    }
    if ($Control -is [Windows.Forms.ComboBox]) {$Control.FlatStyle='Flat';$Control.BackColor=$raised}
    if ($Control -is [Windows.Forms.CheckBox] -or $Control -is [Windows.Forms.RadioButton]) {$Control.BackColor=$surface}
    if ($Control -is [Windows.Forms.TextBox] -or $Control -is [Windows.Forms.ListBox]) {$Control.BackColor=$raised;$Control.BorderStyle='FixedSingle'}
    if ($Control -is [Windows.Forms.DataGridView]) {
        $Control.BackgroundColor=$surface;$Control.EnableHeadersVisualStyles=$false;$Control.BorderStyle='None';$Control.CellBorderStyle='SingleHorizontal';$Control.GridColor=$border
        $Control.ColumnHeadersBorderStyle='None';$Control.ColumnHeadersDefaultCellStyle.BackColor=$raised;$Control.ColumnHeadersDefaultCellStyle.ForeColor=$ink
        $Control.DefaultCellStyle.BackColor=$surface;$Control.DefaultCellStyle.ForeColor=$ink
        $Control.DefaultCellStyle.SelectionBackColor=[DwellPalette]::Selected;$Control.DefaultCellStyle.SelectionForeColor=$ink
        foreach($column in $Control.Columns){if($column -is [Windows.Forms.DataGridViewButtonColumn]){$column.FlatStyle='Flat';$column.DefaultCellStyle.BackColor=$raised;$column.DefaultCellStyle.ForeColor=$ink;$column.DefaultCellStyle.SelectionBackColor=[DwellPalette]::Selected;$column.DefaultCellStyle.SelectionForeColor=$ink}}
        $Control.AlternatingRowsDefaultCellStyle.BackColor=[DwellPalette]::Raised
        Set-DwellGridTextLayout $Control
        [DwellGridActionPainter]::SetDarkActionPainting($Control)
        try {$Control.GetType().GetProperty('DoubleBuffered',[Reflection.BindingFlags]'Instance,NonPublic').SetValue($Control,$true,$null)} catch { }
    }
    foreach ($child in $Control.Controls) {Set-TidyTheme $child}
    if($Control -is [Windows.Forms.Form]){Register-DwellResponsiveForm $Control}
}

function Assert-DwellVisibleGeometry($Root) {
    if($null -eq $Root -or -not $Root.Visible -or $Root.IsDisposed){return}
    if($Root -is [Windows.Forms.FlowLayoutPanel]){
        foreach($child in $Root.Controls){
            if(-not $child.Visible){continue}
            if($child.Width -gt $Root.DisplayRectangle.Width -and -not $Root.HorizontalScroll.Visible){throw ('Control wider than reachable flow: '+$child.Text)}
            if(($child.Bottom+$child.Margin.Bottom) -gt ($Root.DisplayRectangle.Bottom+2) -and -not $Root.VerticalScroll.Visible){throw ('Control below reachable flow: '+$child.Text)}
        }
    }
    if($Root -is [Windows.Forms.DataGridView]){
        if($Root.ScrollBars -ne [Windows.Forms.ScrollBars]::Both -or $Root.ColumnHeadersHeight -lt $Root.Font.Height){throw 'Grid header or scrolling is not usable.'}
        if($Root.AllowUserToResizeColumns -or $Root.AllowUserToResizeRows -or $Root.RowHeadersWidthSizeMode.ToString() -cne 'DisableResizing' -or $Root.ColumnHeadersHeightSizeMode.ToString() -cne 'AutoSize' -or @($Root.Columns|Where-Object {$_.Resizable.ToString() -cne 'False'}).Count){throw 'Grid resize affordance must be disabled where size is automatic.'}
        return
    }
    foreach($child in $Root.Controls){Assert-DwellVisibleGeometry $child}
}

function Assert-TidyNavigation($Control,[object[]]$Pages) {
    if ($Pages.Count -lt 3 -or $Control.TabPages.Count -ne $Pages.Count) {throw 'The task navigation lost a page.'}
    for ($i=0;$i -lt $Pages.Count;$i++) {
        if ($null -eq $Pages[$i] -or $Control.TabPages.IndexOf($Pages[$i]) -ne $i -or -not [object]::ReferenceEquals($Pages[$i].Parent,$Control)) {throw 'A main page is missing from its navigation position.'}
    }
    if ($Control.SelectedIndex -lt 0 -or $Control.SelectedIndex -ge $Pages.Count) {throw 'The main navigation has no valid selected page.'}
}
function Initialize-TidyNavigation($Control,[object[]]$Pages) {
    if ($Control.TabPages.Count -ne 0 -or $Pages.Count -lt 3) {throw 'Build each task page once on an empty navigation control.'}
    for ($i=0;$i -lt $Pages.Count;$i++) {
        if ($null -eq $Pages[$i] -or $null -ne $Pages[$i].Parent) {throw 'Build each main page before attaching it to navigation.'}
        for ($j=0;$j -lt $i;$j++) {if ([object]::ReferenceEquals($Pages[$i],$Pages[$j])) {throw 'A main navigation page was supplied twice.'}}
    }
    $Control.SuspendLayout()
    try {
        foreach ($page in $Pages) {$null=$Control.TabPages.Add($page)}
        # Text is set by each page constructor while detached. Do not rename attached pages.
        $Control.SelectedIndex=0
        Assert-TidyNavigation $Control $Pages
    } finally {$Control.ResumeLayout($true)}
}
function Select-TidyPage($Page) {
    if($Page -ne $undoTab -and $tabs.SelectedTab -eq $undoTab -and (Get-Command Clear-DwellRecoveryContext -ErrorAction SilentlyContinue)){Clear-DwellRecoveryContext}
    if ($script:Busy) {
        if ($null -eq $script:ToolDialog -and $Page -in $script:MainPages) {$tabs.SelectedTab=$Page}
        return
    }
    if ($null -ne $script:ToolDialog) {
        $script:NextTidyPage=$Page;$script:ToolDialog.Close()
        return
    }
    while ($null -ne $Page) {
        if ($Page -in $script:MainPages) {$tabs.SelectedTab=$Page;Update-TaskIndicator;return}
        $script:NextTidyPage=$null
        Show-TidyTool $Page
        $Page=$script:NextTidyPage
    }
}
function Show-TidyTool($Page) {
    if ($script:Busy -or $null -ne $script:ToolDialog) {return}
    $allowed=@($script:LauncherTab,$optionsTab,$script:AutoSetupTab,$script:HomeSetupTab,$script:SettingsTab,$script:AdBlockTab,$logTab,$script:WindowsSetupTab,$script:TvToolsTab)
    if ($Page -notin $allowed) {throw 'Unknown settings tool.'}
    if ($Page -eq $logTab) {Refresh-DiagnosticBox}
    if ($Page -eq $script:TvToolsTab) {Update-TvToolActions}
    $dialog=New-DwellDialog;$dialog.Text=$Page.Text;$dialog.Size=New-Object Drawing.Size(1000,700);$dialog.MinimumSize=New-Object Drawing.Size(700,520);$dialog.StartPosition='CenterParent';$dialog.Font=$script:Form.Font;$dialog.AutoScaleMode='Dpi';$dialog.ShowInTaskbar=$false
    if ($script:Packaged) {$dialog.Icon=$script:Form.Icon}
    $hostPanel=New-Object Windows.Forms.TableLayoutPanel;$hostPanel.Dock='Fill';$hostPanel.ColumnCount=1;$hostPanel.RowCount=2
    Add-PercentRow $hostPanel 100;Add-PixelRow $hostPanel 54;$dialog.Controls.Add($hostPanel)
    $content=New-Object Windows.Forms.Panel;$content.Dock='Fill';$hostPanel.Controls.Add($content,0,0)
    $children=@($Page.Controls);foreach ($child in $children) {$content.Controls.Add($child)}
    # The same task indicator and Stop control follow the active window.
    $hostPanel.Controls.Add($taskLayout,0,1);$script:ToolDialog=$dialog;Update-TaskIndicator
    $dialog.Add_FormClosing({param($sender,$event) if ($script:Busy) {$event.Cancel=$true;$script:CancelRequested=$true;Write-TidyLog 'Stop requested. Wait for the current settings step before closing.'}})
    $dialog.Add_Shown({Fit-WindowToDesktop $script:ToolDialog})
    Set-TidyTheme $dialog
    try {$null=$dialog.ShowDialog($script:Form)}
    finally {
        foreach ($child in $children) {$Page.Controls.Add($child)}
        $layout.Controls.Add($taskLayout,0,5);$script:ToolDialog=$null;$dialog.Dispose();Update-TaskIndicator
    }
}
function Set-TidyToolbarHeight($Table,[ValidateRange(0,100)][int]$Row,[ValidateRange(1,4096)][int]$Height) {
    if ($Row -ge $Table.RowStyles.Count) {throw 'The toolbar row is outside its layout.'}
    $style=$Table.RowStyles[$Row]
    if ($style.SizeType.ToString() -cne 'Absolute') {$style.SizeType='Absolute'}
    if ([Math]::Abs($style.Height-$Height) -gt 0.5) {$style.Height=$Height}
}
function Get-SelectedInventoryRow {
    if ($script:Grid.SelectedRows.Count) {return $script:Grid.SelectedRows[0].Tag};return $null
}
function Reset-DeviceViewScope($Identity,[switch]$InvalidateObservations) {
    $changed=($null -eq $script:LastViewIdentity -or $script:LastViewIdentity.Id -cne $Identity.Id -or $script:LastViewIdentity.Fingerprint -cne $Identity.Fingerprint)
    if ($changed -or $null -eq $script:Scan -or $InvalidateObservations) {
        Reset-AutoSetupView;$script:LastDnsRead=$null;$script:LastDwellHomeCapability=$null
        $script:Half.Checked=$false;$script:Dns.Checked=$false;$script:ProjectivyOn.Checked=$false;$script:ProjectivyOff.Checked=$false
        $script:SettingsRows=@();$script:SettingsGrid.Rows.Clear();Update-SettingChoices
        $script:HomeStatus.Text='Connect and scan a TV to check Home & startup.'
        $script:DnsReport.Text='Use Check DNS / VPN to read the selected TV.'
        Clear-StartPreview
    }
    $script:LastViewIdentity=[pscustomobject]@{Id=$Identity.Id;Fingerprint=$Identity.Fingerprint}
}
function Update-AddressScope {
    if ($script:FindingEndpoints) {return}
    if ($null -eq $script:Scan) {Update-StartWorkspace;return}
    $typed=try {ConvertTo-NetworkTarget (Get-TVConnectionInput)} catch {''}
    if ($typed -ceq $script:Target) {return}
    $previous=$script:Scan.Identity;$script:Scan=$null;$script:Target=$null;$script:ScanNetworkKey='';Reset-MediaWatch
    $script:Rows=@();$retryRefused.Enabled=$false
    Reset-DeviceViewScope $previous
    $script:DeviceInfo.Text='TV address changed. Scan and preview before reviewing this address.'
    Show-Rows;Update-LauncherStatus;Update-AdBlockingStatus;Update-MaintenanceStatus;Update-AutoSetupStatus;Update-StartWorkspace;Update-UndoWorkspace
    Write-TidyLog 'The edited TV address needs a new connection and scan. Previous app selections were cleared; no TV command was sent.'
}
function Refresh-AfterDeviceChange($Identity,[string]$Context='Change',$ManualStage=$null) {
    # An old pre-change inventory cannot authorise more work after an interrupted refresh.
    $script:Scan=$null
    foreach ($row in $script:Rows) {$row.Checked=$false}
    Reset-DeviceViewScope $Identity
    Show-Rows
    if ($script:CancelRequested) {
        $script:DeviceInfo.Text=$Context+' refresh skipped after Stop. Keep the saved records; use Scan and preview before more changes.'
        Write-TidyLog $script:DeviceInfo.Text;return $false
    }
    try {
        $fresh=Get-DeviceScan
        if ($fresh.Identity.Id -cne $Identity.Id -or $fresh.Identity.Fingerprint -cne $Identity.Fingerprint) {throw 'The TV or firmware changed before the refresh finished.'}
        # Restore eligible same-TV staged actions before the grid resolves its actual mode.
        if($null -ne $ManualStage){Restore-DwellManualStage $ManualStage $fresh}
        Show-Scan $fresh;return $true
    } catch {
        $script:Scan=$null;$script:UIHadProblem=$true
        $script:DeviceInfo.Text=$Context+' refresh did not finish. Keep the saved records; use Scan and preview before more changes.'
        Write-TidyLog ($script:DeviceInfo.Text+' '+$_.Exception.Message);return $false
    }
}
function Get-DwellTaskWorkspaceState($Scan,$Plan,[bool]$AdbReady,[string]$Address,[string]$Outcome,[bool]$Busy) {
    $connected=($AdbReady -and $null -ne $Scan)
    $current=($connected -and $null -ne $Plan -and $Plan -isnot [array] -and $Plan.PSObject.Properties['Identity'] -and $null -ne $Plan.Identity -and $Plan.Identity.PSObject.Properties['Id'] -and $Plan.Identity.PSObject.Properties['Fingerprint'] -and $Plan.Identity.Id -ceq $Scan.Identity.Id -and $Plan.Identity.Fingerprint -ceq $Scan.Identity.Fingerprint)
    $count=0
    if($current){$presentation=Get-DwellRecommendedPresentation $Plan;$current=[bool]$presentation.Valid;if($current){$count=$presentation.Count}}
    $phase=if($connected){'Scanned'}elseif(-not $AdbReady){'ADB required'}elseif($Outcome -ceq 'awaiting approval'){'Approval needed'}elseif($Address){'Ready to connect'}else{'Find or enter a TV'}
    return [pscustomobject]@{Connected=$connected;CurrentPlan=$current;Count=$count;CanReview=($current -and $count -gt 0 -and -not $Busy);Phase=$phase;ConnectLabel=$(if(-not $AdbReady){'Set up ADB'}elseif($connected){'Scan again'}else{'Connect & scan'})}
}
function Get-DwellTaskLauncherState($Scan,[string]$BundledVersion) {
    if($null -eq $Scan){return [pscustomobject]@{Text='Connect a TV first.';Action='Install Dwell';CanOpen=$false;CanHome=$false}}
    $rows=@($Scan.Rows | Where-Object Package -CEQ 'org.firetvtidy.apps')
    if(-not $rows.Count){return [pscustomobject]@{Text='Dwell is not installed on this TV.';Action='Install Dwell';CanOpen=$true;CanHome=$false}}
    if($rows.Count -ne 1){return [pscustomobject]@{Text='Dwell installation is unconfirmed. Scan again.';Action='Check Dwell';CanOpen=$false;CanHome=$false}}
    $row=$rows[0];$version=[string]$row.Version
    if($row.Hidden -or $row.State -notin @(0,1) -or -not $row.PSObject.Properties['HiddenRead'] -or -not $row.HiddenRead -or -not $version){return [pscustomobject]@{Text='Dwell is off or its installed state is unreadable. Check Apps or Fire TV Settings.';Action='Check Dwell';CanOpen=$false;CanHome=$false}}
    if($version -ceq $BundledVersion){return [pscustomobject]@{Text=('Dwell '+$version+' installed');Action='Open Dwell';CanOpen=$true;CanHome=$true}}
    if($version -cin @('1.0.0','1.1.0','1.2.0','1.2.1','1.2.2','1.3.0','1.3.1','1.4.0','1.4.1','1.4.2','1.4.3','1.4.4','1.4.5','1.4.6','1.4.7','1.4.8','1.4.9','1.4.10','1.4.11','1.4.12')){return [pscustomobject]@{Text=('Dwell '+$version+' installed · Update '+$BundledVersion+' available');Action='Update Dwell';CanOpen=$true;CanHome=$true}}
    return [pscustomobject]@{Text=('Dwell '+$version+' installed · Version not checked by this manager');Action='Check Dwell';CanOpen=$false;CanHome=$false}
}
function Get-DwellRecommendationKey($Plan) {
    if($null -eq $Plan){return ''}
    $items=@($Plan.Items | Sort-Object Package | ForEach-Object {[ordered]@{Package=[string]$_.Package;Label=[string]$_.Label;Action=[string]$_.Action;Reason=[string]$_.Reason;State=[int]$_.State;Version=[string]$_.Version;InstallType=[string]$_.InstallType}})
    $blocked=@($Plan.Unavailable | Sort-Object Package | ForEach-Object {[ordered]@{Package=[string]$_.Package;Reason=[string]$_.Reason;State=[int]$_.State;Version=[string]$_.Version}})
    return ([ordered]@{Id=[string]$Plan.Identity.Id;Fingerprint=[string]$Plan.Identity.Fingerprint;Method=[string]$Plan.Method;Items=$items;Unavailable=$blocked;Retained=$(if($Plan.PSObject.Properties['RetainedPlan'] -and $null -ne $Plan.RetainedPlan){@($Plan.RetainedPlan.Items | Sort-Object Package)}else{@()})}|ConvertTo-Json -Depth 6 -Compress)
}
function Get-DwellRecommendedReviewPlan($Scan,$Plan) {
    $packages=@(Get-DwellStageSelection $Scan.Rows @($Plan.Packages) 'Hide/disable')
    if (@($packages | Sort-Object) -join "`n" -cne (@($Plan.Packages | Sort-Object) -join "`n")) {throw 'A recommended app is no longer eligible. Nothing was applied.'}
    if(-not $packages.Count){return @()}
    # Deliberately never use the advanced page's ticks, DNS or animation options.
    $review=New-ReviewPlan $Scan $packages -HalfAnimations:$false -DnsProviderId ''
    $ops=@($review.Operations);$kind=if($Plan.Method -ceq 'Hide'){'HiddenPackage'}else{'Package'}
    if($ops.Count -ne $packages.Count -or @($review.SkippedSettings).Count -or @($ops|Where-Object {$_.Kind -cne $kind -or $_.Name -cnotin $packages -or $_.Status -cne 'Pending'}).Count -or (@($ops.Name|Sort-Object) -join "`n") -cne (@($packages|Sort-Object) -join "`n")){throw 'The reversible app plan did not match the recommendations. Nothing was applied.'}
    return $ops
}
function Get-DwellOperationKey($Operations) {
    return (@($Operations|ForEach-Object {[ordered]@{Kind=$_.Kind;Name=$_.Name;Label=$_.Label;Before=$_.Before;After=$_.After;EnabledBefore=$(if($_.PSObject.Properties['EnabledBefore']){$_.EnabledBefore}else{$null})}})|ConvertTo-Json -Depth 5 -Compress)
}
# The recommendation can contain two distinct groups. The same validated
# presentation drives the visible count, row labels, accessibility and final consent.
# A retained firmware uninstall is NOT ordinary reversible disable/hide.
function Get-DwellRecommendedPresentation($Plan) {
    $notReady=[pscustomobject]@{Valid=$false;Count=0;TurnOff=0;Remove=0;Unavailable=0;OffAction='No verified app action';RemoveAction='Uninstall for this user';Summary='Recommendations are unavailable. Review Apps individually.';ReviewLabel='Review recommended apps…';AccessibleName='No current verified recommendation';Effect='Connect and scan before reviewing TV package changes.';ConfirmTitle='No verified recommendation';ConfirmButton='Cancel'}
    if($null -eq $Plan -or $Plan -is [array]){return $notReady}
    foreach($name in 'Items','Packages','RemovalPackages','Unavailable','Method'){if(-not $Plan.PSObject.Properties[$name]){return $notReady}}
    if($Plan.Method -cnotin @('Disable','Hide')){return $notReady}
    $items=@($Plan.Items|Where-Object {$_});$unavailable=@($Plan.Unavailable|Where-Object {$_})
    if(@($Plan.Items).Count -ne $items.Count -or @($Plan.Unavailable).Count -ne $unavailable.Count -or @(@($items)+@($unavailable)|Where-Object {-not $_.PSObject.Properties['Package'] -or -not $_.PSObject.Properties['Action']}).Count){return $notReady}
    $off=@($items|Where-Object Action -CEQ 'Turn off');$rem=@($items|Where-Object Action -CEQ 'Remove for user')
    $offKeys=@($off|ForEach-Object {[string]$_.Package}|Sort-Object);$removeKeys=@($rem|ForEach-Object {[string]$_.Package}|Sort-Object)
    $keys=@($items|ForEach-Object {[string]$_.Package});$offExpected=@($Plan.Packages|Where-Object {$_}|Sort-Object);$removeExpected=@($Plan.RemovalPackages|Where-Object {$_}|Sort-Object)
    # Do not provide a reassuring display if membership/verbs are inconsistent.
    if($off.Count+$rem.Count -ne $items.Count -or @($keys|Where-Object {-not $_}).Count -or @($keys|Select-Object -Unique).Count -ne $keys.Count -or ($offKeys -join "`n") -cne ($offExpected -join "`n") -or ($removeKeys -join "`n") -cne ($removeExpected -join "`n")){return $notReady}
    $blockedKeys=@($unavailable|ForEach-Object {[string]$_.Package})
    if(@($unavailable|Where-Object {$_.Action -cne 'Unavailable' -or -not $_.Package -or $_.Package -cin $keys}).Count -or @($blockedKeys|Select-Object -Unique).Count -ne $blockedKeys.Count){return $notReady}
    $d=$off.Count;$u=$rem.Count;$blocked=$unavailable.Count;$total=$items.Count
    $legacy=$Plan.Method -ceq 'Hide';$gerund=if($legacy){'hiding'}else{'disabling'};$short=if($legacy){'hide'}else{'disable'}
    $offAction=if($legacy){'Hide on TV lists (legacy)'}else{'Disable on TV'}
    $offNoun=if($d -eq 1){'app'}else{'apps'};$removeNoun=if($u -eq 1){'app'}else{'apps'}
    $offEffect=if($legacy){'Legacy hiding changes TV app lists, not just Dwell. App data stays; Undo can review the recorded visible state on this TV and firmware. Fire OS may refuse restoration.'}else{'Disabling stops the installed app for this TV user. App data stays; Undo can review the recorded enabled state on this TV and firmware. Fire OS may refuse restoration.'}
    $removeEffect='Uninstall for this TV user retains the verified firmware APK. Data retention is requested, but app data may be lost. A separate retained-app receipt allows a fresh restore review; data or later recovery is not guaranteed.'
    if($d -and $u){$label="Review uninstall & $short…";$accessible="Review uninstalling $u $removeNoun for this TV user and $gerund $d $offNoun on TV";$effect=$removeEffect+' '+$offEffect;$title="Review uninstall and $short on TV";$button="Uninstall and $short"}
    elseif($u){$label="Review uninstalling $u $removeNoun…";$accessible="Review uninstalling $u $removeNoun for this TV user";$effect=$removeEffect;$title=$accessible;$button='Uninstall for this user'}
    elseif($d){$label="Review $gerund $d $offNoun…";$accessible="Review $gerund $d $offNoun on TV";$effect=$offEffect;$title=$accessible;$button=if($legacy){'Hide these on TV'}else{'Disable these on TV'}}
    else{$label='Review recommended apps…';$accessible='No eligible recommended app changes';$effect='No verified app changes to apply.';$title=$accessible;$button='Cancel'}
    $summary=if($total){$pieces=@();if($d){$pieces+="${offAction}: $d"};if($u){$pieces+="Uninstall for this user: $u"};if($blocked){$pieces+="Unavailable: $blocked"};$pieces -join ' · '}elseif($blocked){"0 ready · $blocked unavailable"}else{'No optional apps need cleanup.'}
    return [pscustomobject]@{Valid=$true;Count=$total;TurnOff=$d;Remove=$u;Unavailable=$blocked;OffAction=$offAction;RemoveAction='Uninstall for this user';Summary=$summary;ReviewLabel=$label;AccessibleName=$accessible;Effect=$effect;ConfirmTitle=$title;ConfirmButton=$button}
}
function Format-DwellRecommendedReview($Plan) {
    $p=Get-DwellRecommendedPresentation $Plan
    if(-not $p.Valid){return $p.Summary}
    $lines=@("Recommended app changes: $($p.Count)",$p.Summary,'')
    if($p.Remove){$lines+=@('UNINSTALL FOR THIS TV USER: only verified optional preinstalled apps. The firmware APK must remain. Data retention is requested (-k), but app data may be lost. A separate retained-app receipt permits a new restore review of the same TV, firmware and APK. Data or later recovery is not guaranteed. A refusal or unconfirmed result stops remaining actions.')}
    else{$lines+=@('No apps are uninstalled; app data stays.')}
    if($p.TurnOff){
        $lines+=@("$($p.OffAction.ToUpperInvariant()): App data stays. An Undo record is saved before changing the app state; restoring the recorded state requires a new review on the same TV and firmware, and Fire OS may refuse.")
        if($Plan.Method -ceq 'Hide'){$lines+=@('This legacy Android hiding method affects the normal TV app lists, not merely the Dwell Home tile.')}
    }
    if($p.Remove -and $p.TurnOff){$lines+=@('The reviewed uninstalls run first. The turn-off group runs only after all required removal results and the remaining plan are verified again.')}
    $lines+=@('Only these listed apps will be changed. DNS, launcher, animation, other settings and apps are untouched. The TV will be checked again after review. This runs only once.')
    foreach($item in $Plan.Items){$action=if($item.Action -ceq 'Remove for user'){$p.RemoveAction}else{$p.OffAction};$lines+=@('', "$action`: $($item.Label) [$($item.Package)]", [string]$item.Reason)}
    if(@($Plan.Unavailable).Count){$lines+=@('', 'Unavailable — no changes to these apps:');foreach($item in $Plan.Unavailable){$lines+=@('', [string]$item.Label, [string]$item.Reason)}}
    return $lines -join [Environment]::NewLine
}
function Clear-StartPreview {
    $script:DwellRecommendedPlan=$null
    $script:StartPreview.Text='No preview yet.'
    if (Get-Variable DwellOverviewGrid -Scope Script -ErrorAction SilentlyContinue) {
        $script:DwellOverviewGrid.Rows.Clear()
        Update-DwellOverviewSizing
    }
}
function Update-StartWorkspace {
    $connected=($null -ne $script:Scan)
    $plan=$script:DwellRecommendedPlan
    $selected=Get-TVConnectionInput
    $state=Get-DwellTaskWorkspaceState $script:Scan $plan ([bool]$script:AdbPath) ([string]$selected) $script:TvChoiceOutcome ([bool]$script:Busy)
    $connected=$state.Connected
    if(-not $connected -and $null -ne $script:DwellRecommendedPlan){Clear-StartPreview;$plan=$null}
    if(Get-Variable taskTvBadge -Scope Script -ErrorAction SilentlyContinue){
        $taskTvBadge.Text=if($connected){[string]$script:Scan.Identity.Model+' · Scanned'}else{'Not connected'}
        $taskTvBadge.Visible=($tabs.SelectedTab -ne $script:StartTab)
    }
    $recommendation=Get-DwellRecommendedPresentation $(if($state.CurrentPlan){$plan}else{$null})
    $startApply.Visible=$state.Connected;$startApply.Enabled=$state.CanReview
    $startApply.Text=$recommendation.ReviewLabel;$startApply.AccessibleName=$recommendation.AccessibleName
    $startApply.AccessibleDescription=$recommendation.Effect;$script:Tips.SetToolTip($startApply,$recommendation.Effect)
    $startDns.Visible=$false;$startDns.Enabled=(-not $script:Busy)
    $tvTools.Visible=$false;$tvTools.Enabled=$false
    $network.Enabled=(-not $script:Busy);$network.Text=$state.ConnectLabel
    $network.AccessibleName=if($script:AdbPath){'Connect and scan this selected TV without changing it'}else{'Set up the reviewed Google Android Platform Tools'}
    $status=if(-not $script:AdbPath -and $script:DeviceInfo.Text -cne $script:AdbSetupReason){$script:AdbSetupReason}else{''}
    if ($script:MediaWatchOn) {$status+=' Media watch is on until disconnect or Stop watching.'}
    if ($script:UpgradeNotice) {$status+=[Environment]::NewLine+$script:UpgradeNotice}
    $script:StartState.Text=$status;$script:StartState.Visible=[bool]$status
    if(Get-Variable taskConnectionTable -Scope Script -ErrorAction SilentlyContinue){
        $script:BusyAddress.Text=$script:Address.Text;$script:BusyAddress.Width=$script:Address.Width;$script:BusyAddress.Height=$script:Address.Height
        $script:Address.Visible=(-not $script:Busy);$script:BusyAddress.Visible=$script:Busy
        if(-not [Windows.Forms.SystemInformation]::HighContrast){$script:BusyAddress.BackColor=[DwellPalette]::DisabledSurface;$script:BusyAddress.ForeColor=[DwellPalette]::DisabledInk;$script:DwellScanPhase.ForeColor=[DwellPalette]::Accent}
        $script:DwellScanPhase.Visible=$script:Busy;$taskConnectionTable.RowStyles[4].Height=Get-DwellVisibleRowSeed $taskConnectionTable.RowStyles[4].Height $script:Busy ([Math]::Max(48,[int](48*$script:UiScale)))
        if($script:Busy){Update-TaskIndicator}
        $taskConnectionTable.RowStyles[3].Height=if($status){[Math]::Max(28,(Get-DwellMeasureText $script:StartState ([Math]::Max(180,$taskConnectionTable.ClientSize.Width-20))))}else{0}
        $taskConnectHeading.Text=if($connected){'Connected TV'}elseif($script:DwellPendingTask){'Connect your TV to continue to '+(Get-DwellTaskLabel $script:DwellPendingTask)}else{'Connect your TV'}
        # DeviceInfo owns the actual response, approval or connection error. No invented model/approval.
        $taskCleanupCard.Visible=$connected;$taskLauncherCard.Visible=$connected
        $taskCleanupCard.Enabled=$connected;$taskLauncherCard.Enabled=$connected
        $taskCleanupCount.Text=$recommendation.Summary
        $taskCleanupCount.AccessibleName=$recommendation.Summary;$taskCleanupCount.AccessibleDescription=$recommendation.Effect
        $script:DwellOverviewGrid.Visible=($state.CurrentPlan -and ($state.Count -gt 0 -or $recommendation.Unavailable -gt 0))
        $viewAllRecommended.Visible=($state.CurrentPlan -and ($state.Count+$recommendation.Unavailable -gt 2));$viewAllRecommended.Enabled=(-not $script:Busy)
        $taskBrowseApps.Enabled=($connected -and -not $script:Busy);$taskAppsDns.Enabled=($connected -and -not $script:Busy)
        $taskLaunchState=Get-DwellTaskLauncherState $script:Scan (Get-LauncherDefinition 'tidy-apps').Version
        $taskLauncherStatus.Text=$taskLaunchState.Text+$(if($connected -and @($script:Scan.Rows|Where-Object {$_.Package -cin @('org.firetvtidy.apps','com.spocky.projengmenu','io.github.toolicious.homeonfire')}).Count){[Environment]::NewLine+(Format-DwellHomeCompact $script:LastDwellHomeCapability)}else{''});$taskInstallDwell.Text=$taskLaunchState.Action
        $taskInstallDwell.Enabled=($taskLaunchState.CanOpen -and -not $script:Busy)
        Update-DwellOverviewSizing
    }
    Queue-DwellResponsiveForm $script:Form
}
function Set-DwellRecommendedPreview($Scan) {
    $script:DwellRecommendedPlan=$null
    try {$script:DwellRecommendedPlan=Get-DwellRecommendationSnapshot $Scan;$script:StartPreview.Text=Format-DwellRecommendedReview $script:DwellRecommendedPlan}
    catch {$script:StartPreview.Text='Recommended cleanup is unavailable for this scan. Review Apps individually.';Write-TidyLog ('Recommended cleanup unavailable: '+$_.Exception.Message)}
    $script:StartPreview.SelectionStart=0
    if(Get-Variable DwellOverviewGrid -Scope Script -ErrorAction SilentlyContinue){Update-DwellOverview $Scan $script:StartPreview.Text}
    Update-StartWorkspace
}
function Get-DwellTaskDestination([string]$Task) {
    switch -CaseSensitive ($Task) {'Apps' {return $appsTab};'DNS' {return $script:AdBlockTab};'Launcher' {return $script:HomeSetupTab};default{return $null}}
}
function Get-DwellTaskLabel([string]$Task) {
    switch -CaseSensitive ($Task) {'Apps' {'Manage apps'};'DNS' {'Block ads'};'Launcher' {'Install or change launcher'};default{''}}
}
function Select-DwellTask([string]$Task) {
    if($script:Busy){return}
    $page=Get-DwellTaskDestination $Task
    if($null -eq $page){return}
    if($null -ne $script:Scan){$script:DwellPendingTask='';Select-TidyPage $page;return}
    $script:DwellPendingTask=$Task
    Select-TidyPage $script:StartTab
    $script:TaskPage=$script:StartTab;$script:UIHadProblem=$false
    $script:StatusMessage='Connect and scan your TV to continue to '+(Get-DwellTaskLabel $Task)+'.'
    Update-TaskIndicator
    Update-StartWorkspace
    $null=$script:Address.Focus()
}
function Complete-DwellPendingTask {
    if($script:CancelRequested -or $null -eq $script:Scan -or -not $script:DwellPendingTask){return}
    $page=Get-DwellTaskDestination $script:DwellPendingTask
    $script:DwellPendingTask=''
    if($null -ne $page){Select-TidyPage $page}
}
function Show-AutomaticSetupPreview($Scan) {
    # Retain the scan entrypoint; all recommendations are read-only until explicit review, including optional retained firmware uninstall.
    Set-DwellRecommendedPreview $Scan
    $script:TaskOutcome='Read-only recommended cleanup ready. Nothing changed.'
    Write-TidyLog $script:TaskOutcome
    Select-TidyPage $script:StartTab
}
function Get-DwellManualStageSnapshot {
    if($null -eq $script:Scan){return $null}
    return [pscustomobject]@{Identity=$script:Scan.Identity;Mode=[string]$script:ActionMode.SelectedItem;Rows=@($script:Rows | Where-Object Checked | ForEach-Object {[pscustomobject]@{Package=[string]$_.Package;Checked=$true}})}
}
function Restore-DwellManualStage($Snapshot,$Fresh) {
    if($null -eq $Snapshot -or $null -eq $Fresh -or $Snapshot.Identity.Id -cne $Fresh.Identity.Id -or $Snapshot.Identity.Fingerprint -cne $Fresh.Identity.Fingerprint -or $Snapshot.Mode -cne [string]$script:ActionMode.SelectedItem){return}
    Copy-DwellReviewSelection $Snapshot $Fresh
}
function Format-DwellCleanupResult($Journal) {
    $done=@($Journal.Operations|Where-Object Status -CEQ 'Done')
    $disabled=@($done|Where-Object Kind -CEQ 'Package').Count;$hidden=@($done|Where-Object Kind -CEQ 'HiddenPackage').Count
    $refused=@($Journal.Operations|Where-Object Status -CEQ 'Refused').Count
    $other=@($Journal.Operations).Count-$done.Count-$refused
    $parts=@();if($disabled){$parts+="Disabled $disabled on TV"};if($hidden){$parts+="Hidden $hidden on TV lists"}
    if(-not $parts.Count){$parts+='No confirmed hide/disable changes'}
    if($refused){$parts+="$refused refused"};if($other){$parts+="$other not completed"}
    if($script:CancelRequested){$parts+='Stopped'}
    $parts+='Undo record saved; review eligible recorded states. Restoration may be refused.'
    return $parts -join ' · '
}
function Review-DwellRecommendedCleanup {
    $displayed=$script:DwellRecommendedPlan
    $display=Get-DwellRecommendedPresentation $displayed
    if(-not $display.Valid -or -not $display.Count){throw 'Connect and scan first. No verified recommended app changes can be reviewed.'}
    $previewKey=Get-DwellRecommendationKey $displayed
    $manual=Get-DwellManualStageSnapshot
    $fresh=Get-ReviewedDeviceScan
    $plan=Get-DwellRecommendationSnapshot $fresh
    if((Get-DwellRecommendationKey $plan) -cne $previewKey){Restore-DwellManualStage $manual $fresh;Show-Scan $fresh;throw 'Recommendations changed since the scan. Review the updated list. Nothing was applied.'}
    $scope=Get-DwellRecommendedPresentation $plan
    if(-not $scope.Valid -or -not $scope.Count){throw 'Recommendation scope could not be verified. Nothing was applied.'}
    $ops=@(Get-DwellRecommendedReviewPlan $fresh $plan)
    $operationKey=Get-DwellOperationKey $ops
    $keepRemoved=$false
    $accepted=if ($scope.Remove) {Confirm-Plan $scope.ConfirmTitle (Format-DwellRecommendedReview $plan) $scope.ConfirmButton -KeepRemoved ([ref]$keepRemoved)} else {Confirm-Plan $scope.ConfirmTitle (Format-DwellRecommendedReview $plan) $scope.ConfirmButton}
    if (-not $accepted -or $script:CancelRequested) {return}
    $again=Get-ReviewedDeviceScan;$check=Get-DwellRecommendationSnapshot $again
    if((Get-DwellRecommendationKey $check) -cne $previewKey){Restore-DwellManualStage $manual $again;Show-Scan $again;throw 'Recommendations changed during review. Nothing was applied.'}
    $exact=@(Get-DwellRecommendedReviewPlan $again $check)
    if((Get-DwellOperationKey $exact) -cne $operationKey){Restore-DwellManualStage $manual $again;Show-Scan $again;throw 'The exact app plan changed during review. Nothing was applied.'}
    if($script:CancelRequested){return}
    $removals=@(if($null -ne $check.RetainedPlan){$check.RetainedPlan.Items | Where-Object {$_}})
    if($removals.Count -ne @($check.RemovalPackages).Count -or @($removals|Where-Object {$_.Package -cin @($check.Packages)}).Count -or (@($removals|ForEach-Object {$_.Package}|Sort-Object) -join "`n") -cne (@($check.RemovalPackages|Sort-Object) -join "`n")){throw 'The removal plan was not the reviewed separate group. Nothing was applied.'}
    Reset-MediaWatch
    $resultPath=$null;$verifiedRemoved=New-Object 'Collections.Generic.List[string]';$failure=''
    try {
        if($removals.Count){
            # The existing retained engine rechecks the full metadata, then each individual app and writes its distinct receipt before removing it.
            if ($keepRemoved) {Invoke-RetainedOptionalRemoval $again $removals (Join-Path $script:DataRoot 'Retained-removal-receipts') -VerifiedRemoved $verifiedRemoved -KeepRemovedRoot $script:DataRoot}
            else {Invoke-RetainedOptionalRemoval $again $removals (Join-Path $script:DataRoot 'Retained-removal-receipts') -VerifiedRemoved $verifiedRemoved}
            if($verifiedRemoved.Count -ne $removals.Count -and -not $script:CancelRequested){throw 'Not all removal outcomes were verified. Remaining changes stopped.'}
            # No next group after cancellation/refusal. A fresh scan confirms exact untouched reversible subset, with no new adds.
            if($exact.Count -and -not $script:CancelRequested){
                $post=Get-ReviewedDeviceScan
                if($post.Identity.Id -cne $again.Identity.Id -or $post.Identity.Fingerprint -cne $again.Identity.Fingerprint){throw 'TV changed after removal. Remaining changes stopped.'}
                if(@($post.Rows|Where-Object {$_.Package -cin @($check.RemovalPackages)}).Count){throw 'A removed app was again observed installed. Remaining changes stopped.'}
                # Compare the exact reviewed reversible item fields, not merely commands or enabled state.
                $expectedItems=@($check.Items|Where-Object {$_.Package -cin @($check.Packages)}|Sort-Object Package)
                $postPlan=Get-DwellRecommendedCleanup $post
                $postItems=@($postPlan.Items|Where-Object {$_.Package -cin @($check.Packages)}|Sort-Object Package)
                if(($expectedItems|ConvertTo-Json -Depth 6 -Compress) -cne ($postItems|ConvertTo-Json -Depth 6 -Compress)){throw 'Turn-off app metadata changed after removal. Remaining changes stopped.'}
                $postOps=@(Get-DwellRecommendedReviewPlan $post $check)
                if((Get-DwellOperationKey $postOps) -cne $operationKey){throw 'Turn-off plan changed after removal. Remaining changes stopped.'}
                $again=$post;$exact=$postOps
            }
        }
        if($exact.Count -and -not $script:CancelRequested){$resultPath=Invoke-ChangePlan $again $exact $script:BackupRoot}
    }catch{$failure=$_.Exception.Message}
    finally {$script:LastChange=[DateTime]::UtcNow}
    $refreshed=Refresh-AfterDeviceChange $again.Identity 'Recommended cleanup' $manual
    if($refreshed){Restore-DwellManualStage $manual $script:Scan;Show-Rows}
    else{$script:Scan=$null;Clear-StartPreview;Show-Rows}
    $messages=@()
    if($verifiedRemoved.Count){$noun=if($verifiedRemoved.Count -eq 1){'app'}else{'apps'};$messages+=("Uninstalled $($verifiedRemoved.Count) $noun for this TV user (firmware APK retained; app data not guaranteed). Review separate retained-app receipts for recovery.")}
    if($resultPath){$result=Read-UndoJournal $resultPath;$messages+=(Format-DwellCleanupResult $result);Write-TidyLog (Format-RunSummary $result)}
    if($failure){$messages+=('App changes stopped: '+$failure+' Check Activity and Undo / Restore for eligible recorded states or retained-app receipts; data or recovery is not guaranteed.')}
    elseif($script:CancelRequested){$messages+='Stopped before remaining changes.'}
    if(-not $refreshed){$messages+='Scan again.'}
    $script:TaskOutcome=$messages -join ' · ';Write-TidyLog $script:TaskOutcome
    if($failure){throw $script:TaskOutcome}
}
function Review-ManualAutomaticSetup {
    $fresh=Get-ReviewedDeviceScan
    $text=Get-AutomaticSetupPreview $fresh
    $note=[Environment]::NewLine+[Environment]::NewLine+'Apply runs the reviewed setup once. Cancelling leaves the TV unchanged. It will not enable changes on future scans.'
    $confirmed=Confirm-Plan 'Review apps and DNS' ($text+$note) 'Apply apps and DNS'
    if ($confirmed -isnot [bool] -or -not $confirmed) {return}
    if ($script:CancelRequested) {return}
    $again=Get-ReviewedDeviceScan
    if ((Get-AutomaticSetupPreview $again) -cne $text) {throw 'The setup preview changed. Nothing was applied. Open Review apps and DNS again.'}
    Reset-MediaWatch
    $script:AutomaticSetup=$true
    try {Start-AutomaticSetupUI $again}
    finally {$script:AutomaticSetup=$false;Update-StartWorkspace}
}
function Start-AutomaticSetupUI($Scan) {
    try {Show-Scan (Invoke-AutomaticSetup $Scan $script:DataRoot $script:BackupRoot)}
    catch {$script:Scan=$null;foreach ($row in $script:Rows) {$row.Checked=$false};Show-Rows;$script:DeviceInfo.Text='Apps & DNS stopped. Read Activity or use Undo, then reconnect.';throw}
    Show-NetworkDnsStatus
}
function Toggle-TidyMediaWatch {
    if ($script:MediaWatchOn) {
        Reset-MediaWatch;Update-StartWorkspace
        Write-TidyLog 'Media watch stopped. No TV command was sent.'
        return
    }
    Run-Task {
        $fresh=Get-ReviewedDeviceScan;$names=@(Get-MediaWatchPackages $fresh)
        if (-not $names.Count) {throw 'No reviewed media apps can be watched on this TV.'}
        $rows=@($fresh.Rows | Where-Object Package -CIn $names | ForEach-Object {'• '+$_.Label+' ['+$_.Package+']'})
        $note=@('Watch these apps on '+$fresh.Identity.Model+'?','Every 90 seconds while this TV is selected, Tidy can turn one of these apps off if it returns. Each change goes to Undo.','This does not install apps or change DNS. It stops if you scan again, change TV, request Undo, or close Tidy.','')+$rows
        $yes=Confirm-Plan 'Watch these media apps?' ($note -join [Environment]::NewLine) 'Start media watch'
        if ($yes -isnot [bool] -or -not $yes -or $script:CancelRequested) {return}
        Assert-ExpectedDeviceIdentity $fresh.Identity
        $script:AutomaticWatchIdentity=$fresh.Identity;$script:AutomaticWatchPackages=$names;$script:MediaWatchOn=$true
        $script:TaskOutcome='Media watch enabled for this connected TV. No immediate changes were sent.'
        Write-TidyLog $script:TaskOutcome
    } 'Reviewing media watch'
}
function Show-TidyNotices {
    $root=Join-Path (Split-Path -Parent $PSScriptRoot) 'Licences'
    $text=@('Dwell Manager '+$script:AppVersion,'Windows executable using the built-in Windows PowerShell 5.1 and ADB.','The application does not require administrator rights. The exe is not signed.','')
    foreach ($notice in 'CleanYourTV-MIT.txt','TV-Detox-MIT.txt') {
        $text+=@($notice,(Get-Content -LiteralPath (Join-Path $root $notice) -Raw -Encoding UTF8),'')
    }
    $null=Confirm-Plan 'About Dwell Manager and licences' ($text -join [Environment]::NewLine) -ReadOnly
}
function Import-PrivateTidyApk {
    $picker=New-Object Windows.Forms.OpenFileDialog
    $picker.Title='Choose your supplied Projectivy or Fire TV Settings APK';$picker.Filter='APK files (*.apk)|*.apk'
    $owner=if ($null -ne $script:ToolDialog) {$script:ToolDialog} else {$script:Form}
    try {if ($picker.ShowDialog($owner) -ne 'OK') {return};$chosen=$picker.FileName}
    finally {$picker.Dispose()}
    Run-Task {
        $length=(Get-Item -LiteralPath $chosen).Length
        $definition=@(foreach ($id in 'projectivy','firetv-settings') {
            $item=Get-LauncherDefinition $id
            if ($item.Bytes -eq $length) {
                try {Assert-PinnedApk $chosen $id;$item} catch { }
            }
        })
        if ($definition.Count -ne 1) {throw 'This file is not one of the two exact supplied APKs. No file was imported or installed.'}
        $null=[IO.Directory]::CreateDirectory($script:UserApkRoot)
        $destination=Join-Path $script:UserApkRoot $definition[0].File
        if (-not (Test-Path -LiteralPath $destination -PathType Leaf)) {
            $temp=$destination+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
            try {[IO.File]::Copy($chosen,$temp,$false);Assert-PinnedApk $temp $definition[0].Id;[IO.File]::Move($temp,$destination)}
            finally {if ([IO.File]::Exists($temp)) {[IO.File]::Delete($temp)}}
        } else {Assert-PinnedApk $destination $definition[0].Id}
        $script:LauncherBundleRoot=$script:UserApkRoot
        $script:TaskOutcome=$definition[0].Label+' is ready on this PC. Nothing was installed on the TV.'
        Write-TidyLog $script:TaskOutcome
        if ($script:Scan) {Show-AutomaticSetupPreview $script:Scan}
    } 'Checking your private APK'
}
function Show-SelectedAppDetails {
    $row=Get-SelectedInventoryRow
    if ($null -eq $row) {$script:Details.Text=if ($null -eq $script:Scan) {'Scan the selected TV to load its apps.'} elseif ($script:Grid.Rows.Count) {'Select an app for details.'} else {'No matching apps. Choose All apps for the complete inventory. Your selections are unchanged.'};return}
    $version=if ($row.Version) {'  |  Version '+$row.Version} else {''}
    $script:Details.Text="$($row.Label)  |  $(Get-DwellDisplayedAppState $row)  |  $($row.InstallType)$version`r`n$($row.Description)"
    $script:Tips.SetToolTip($script:Details,'Package: '+$row.Package+"`r`nSources: "+($row.Sources -join ', '))
}
# A focus change does not change package eligibility, staged selection or firmware.
# Direct actions are driven by current selected/ticked apps, not by a hidden
# row button or a restricted combo box. No TV reads occur on focus changes.
function Start-DwellDirectReview([ValidateSet('Hide/disable','Uninstall user apps')][string]$Mode) {
    if($script:Busy -or $null -eq $script:Scan){return}
    $plan=Get-DwellDirectReviewSelection $script:Rows (Get-SelectedInventoryRow) $Mode
    if(-not $plan.CanReview){Show-Problem $plan.Reason;return}
    $names=@($plan.Packages)
    Run-Task {Apply-Selection -AppsOnly -RequestedMode $Mode -RequestedPackages $names} $(if($Mode -ceq 'Uninstall user apps'){'Reviewing uninstall'}else{'Reviewing turn off'})
}
function Get-DwellSelectedPreinstalledCandidates {
    if($null -eq $script:Scan){return @()}
    $picked=Get-DwellDirectReviewSelection $script:Rows (Get-SelectedInventoryRow) 'Uninstall user apps'
    if(-not $picked.Count -or @($picked.Packages|Where-Object {$_ -cnotin @($script:RetainedOptionalApps.Keys)}).Count){return @()}
    $candidates=@(Get-DwellRetainedRemovalCandidates $script:Scan)
    $match=@($candidates|Where-Object {$_.Package -cin $picked.Packages})
    if($match.Count -ne $picked.Count){return @()}
    return @($match.Package)
}
function Start-DwellSelectedPreinstalledReview {
    if($script:Busy){return}
    $names=@(Get-DwellSelectedPreinstalledCandidates)
    if(-not $names.Count){Show-Problem 'Choose only optional preinstalled apps that meet the current candidate checks.';return}
    Start-RetainedOptionalRemoval -Packages $names
}
function Update-DwellDirectReviewButtons {
    if(-not (Get-Variable reviewUninstall -Scope Script -ErrorAction SilentlyContinue)){return}
    $available=($null -ne $script:Scan -and -not $script:Busy)
    $focused=Get-SelectedInventoryRow
    $off=Get-DwellDirectReviewSelection $script:Rows $focused 'Hide/disable'
    $remove=Get-DwellDirectReviewSelection $script:Rows $focused 'Uninstall user apps'
    $method=if($null -ne $script:Scan -and $script:Scan.PSObject.Properties['PackageMethod']){[string]$script:Scan.PackageMethod}else{''}
    $noun=if($off.UsesTicks){"selected ($($off.Count))"}else{'app'}
    $apply.Text=if($method -ceq 'Hide'){"Hide $noun…"}else{"Disable $noun…"}
    $reviewUninstall.Text="Uninstall $noun…"
    $apply.Enabled=($available -and $off.CanReview)
    $reviewUninstall.Enabled=($available -and $remove.CanReview)
    $preinstalledAvailable=$false
    if(Get-Variable reviewPreinstalled -Scope Script -ErrorAction SilentlyContinue){$preinstalled=@(Get-DwellSelectedPreinstalledCandidates);$preinstalledAvailable=($available -and $preinstalled.Count -gt 0);$reviewPreinstalled.Visible=$preinstalledAvailable;$reviewPreinstalled.Enabled=$preinstalledAvailable}
    $script:Tips.SetToolTip($apply,$(if($off.CanReview){(Get-DwellActionPresentation 'Hide/disable' $method).Effect}else{$off.Reason}))
    $script:Tips.SetToolTip($reviewUninstall,$(if($remove.CanReview){(Get-DwellActionPresentation 'Uninstall user apps' $method).Effect}else{$remove.Reason}))
    if(Get-Variable appEffectHint -Scope Script -ErrorAction SilentlyContinue){
        $appEffectHint.Text=if(-not $available){'Connect and scan to load apps.'}elseif(-not $off.Count){'Click one app or tick multiple apps. Choose a review action; nothing changes before confirmation.'}
            elseif($off.CanReview -and $remove.CanReview){'Disable leaves app data; uninstall deletes app data. Choose the action you want to review.'}
            elseif($preinstalledAvailable){'This is a preinstalled app. Check removal only for this TV user; restore needs verified retained firmware. Ordinary uninstall is unavailable.'}
            elseif(-not $remove.CanReview){'Uninstall unavailable: '+$remove.Reason}
            else{'Disable unavailable: '+$off.Reason}
        if(Get-Command Update-DwellAppDetailsSizing -ErrorAction SilentlyContinue){Update-DwellAppDetailsSizing}
    }
}
function Update-DwellFocusedAppActions {
    $selected=Get-SelectedInventoryRow
    $focused=Get-DwellFocusedAppAvailability $selected
    $appSettings.Enabled=($null -ne $script:Scan -and -not $script:Busy -and $focused.AppSettings -and (Test-DwellCurrentGridRow $selected))
    $copyPackage.Enabled=(-not $script:Busy -and $focused.Copy)
    if(Get-Command Update-DwellDirectReviewButtons -ErrorAction SilentlyContinue){Update-DwellDirectReviewButtons}
}
function Test-DwellSelectedTrial {
    $row=Get-SelectedInventoryRow
    return ($null -ne $script:Scan -and (Test-DwellCurrentGridRow $row) -and (Get-DwellFocusedAppAvailability $row).Trial)
}
function Test-DwellRetainedRemovalAvailable {
    # A potential candidate permits a read-only eligibility check, never a claim
    # it is already removable. The reviewed live metadata route still decides.
    return ($null -ne $script:Scan -and @(Get-DwellRetainedRemovalCandidates $script:Scan).Count -gt 0)
}
function Update-InventoryActions($SelectionSummary=$null,$VisibleRows=$null) {
    $available=($null -ne $script:Scan -and -not $script:Busy)
    $script:Half.Enabled=$available;$script:Dns.Enabled=($available -and $script:Scan.Identity.SDK -ge 28)
    if ($null -eq $script:Scan) {$script:ConnectionBadge.Text=if (@($script:Rows | Where-Object InstallType -ne 'Not scanned').Count) {'Scan required'} else {'Not connected'}}
    Update-DwellFocusedAppActions
    $refreshScan.Enabled=$available
    Update-AppOptionsView
    $view=Get-InventoryViewScope ([string]$script:Filter.SelectedItem) $script:Search.Text
    $script:HideOff.Enabled=($available -and -not $view.RevealOff)
    $script:HideUnavailable.Enabled=($available -and -not $view.RevealUnavailable)
    $clearSearch.Enabled=(-not $script:Busy -and $script:Search.Text.Length -gt 0)
    $experimentalApps.Enabled=($available -and @(Get-ExperimentalPackageCandidates $script:Scan).Count -gt 0)
    $uninstall=([string]$script:ActionMode.SelectedItem -eq 'Uninstall user apps')
    $shown=if($null -ne $VisibleRows){@($VisibleRows)}else{@(foreach($viewRow in $script:Grid.Rows){$viewRow.Tag})}
    # Checkboxes change the stage without structural rerender; update mode options, never auto-switch here.
    $script:ActionMode.Enabled=$false
    $pick=if($null -ne $SelectionSummary){$SelectionSummary}else{Get-DwellReviewSelectionView $(if(Get-Command Get-DwellDisplayInventoryRows -ErrorAction SilentlyContinue){@(Get-DwellDisplayInventoryRows)}else{@($script:Rows)}) $shown}
    $method=if($null -ne $script:Scan -and $script:Scan.PSObject.Properties['PackageMethod']){[string]$script:Scan.PackageMethod}else{''}
    $presentation=Get-DwellActionPresentation ([string]$script:ActionMode.SelectedItem) $method $pick.Selected
    # Format uses the actual selected device method, not a generic hide/disable label.
    if($script:ActionMode.Tag -cne $method){$script:ActionMode.Tag=$method;$script:ActionMode.Invalidate()}
    $script:ActionMode.AccessibleName='Choose '+$presentation.ModeText
    $script:ActionMode.AccessibleDescription=$presentation.Effect+' Review or clear the current selection before changing action. '+$presentation.HomeOnly
    $script:Tips.SetToolTip($script:ActionMode,$presentation.Effect+' '+$presentation.HomeOnly)
    $script:Grid.Columns['HideAction'].HeaderText=(Get-DwellActionPresentation 'Hide/disable' $method).Column
    $script:Grid.Columns['RemoveAction'].HeaderText=(Get-DwellActionPresentation 'Uninstall user apps' $method).Column
    $script:Grid.AccessibleName='Verified TV apps and staged package actions. Uninstalled-for-user rows are read-only. Dwell Home visibility is separate.'
    # The Apps review cannot include DNS or animation settings, even if those legacy controls hold stale ticks.
    # Review buttons are updated from focused or ticked selection below.
    $suggested=if($available){Get-SuggestedPackageSet $script:Rows $script:FeatureIds}else{@{}}
    $suggest.Enabled=($available -and $pick.Eligible -gt 0 -and @($script:Rows|Where-Object {$suggested.ContainsKey($_.Package) -and -not $_.Checked -and (Test-AppActionable $_)}).Count -gt 0)
    $tickVisible.Enabled=($available -and $pick.SelectRemaining -gt 0);$completeReview.Enabled=$available
    $clear.Enabled=($available -and $pick.Selected -gt 0)
    $showTicked.Enabled=($available -and $pick.Selected -gt 0)
    if(Get-Variable retainedAppsMenu -Scope Script -ErrorAction SilentlyContinue){$retainedAppsMenu.Enabled=$available}
    $script:ActionMode.Enabled=$false
    # Review buttons display their own action, independent of selection filter mode.
    $tickVisible.Text='Select shown'
    $script:Tips.SetToolTip($tickVisible,'Select apps with an available disable or uninstall action in this filtered list. Choose the action afterwards. Existing selections elsewhere stay selected.')
    if (-not [Windows.Forms.SystemInformation]::HighContrast) {
        $apply.BackColor=[DwellPalette]::Primary
        if(Get-Variable reviewUninstall -Scope Script -ErrorAction SilentlyContinue){$reviewUninstall.BackColor=[DwellPalette]::Raised;$reviewUninstall.ForeColor=[DwellPalette]::Ink}
        $apply.ForeColor=[Drawing.Color]::White
    }
}
function Queue-InventorySearch {
    $script:SearchTimer.Stop()
    if (-not $script:Busy -and -not $script:DwellFilterBatch) {$script:SearchTimer.Start()}
}
# A visible dynamic row keeps its measured height until the next measured
# layout pass; only a transition from hidden to visible seeds an initial size.
function Get-DwellVisibleRowSeed([double]$Current,[bool]$Visible,[int]$Seed) {
    if(-not $Visible){return 0}
    if($Current -gt 0){return $Current}
    return [Math]::Max(1,$Seed)
}
function Update-DwellConnectionNotice {
    if(-not (Get-Variable taskConnectionTable -Scope Script -ErrorAction SilentlyContinue)){return}
    $genericBusy=$script:Busy -and $script:DeviceInfo.Text -ceq 'Checking the selected TV connection...'
    $show=-not $genericBusy
    if($tabs.SelectedTab -eq $script:StartTab -or -not $script:Busy){
        $changed=($script:DeviceInfo.Visible -ne $show)
        $script:DeviceInfo.Visible=$show
        $height=Get-DwellVisibleRowSeed $taskConnectionTable.RowStyles[2].Height $show ([Math]::Max(30,[int](30*$script:UiScale)))
        if($taskConnectionTable.RowStyles[2].Height -ne $height){$taskConnectionTable.RowStyles[2].Height=$height;$changed=$true}
        # The visible busy phase itself may wrap. Reconcile the card's measured
        # outer height without resetting its inner row to a fixed 30px on each tick.
        if($changed -or ($script:Busy -and $tabs.SelectedTab -eq $script:StartTab)){Update-DwellOverviewSizing}
    }
}
function Update-TaskIndicator {
    $message=$script:StatusMessage
    $localProblem=$script:UIHadProblem
    if(-not $script:Busy -and (Get-Variable TaskPage -Scope Script -ErrorAction SilentlyContinue)) {
        $visiblePage=if($null -ne $script:ToolDialog){$script:ToolDialog}else{$tabs.SelectedTab}
        if($script:TaskPage -ne $visiblePage){$localProblem=$false;$message=if($null -ne $script:Scan){'Connected TV'}else{'Ready to scan'}}
    }
    if ($script:UIHadProblem -and -not $script:Busy -and ((-not (Get-Variable TaskPage -Scope Script -ErrorAction SilentlyContinue)) -or $script:TaskPage -eq $visiblePage)) {$message='Stopped. Open Activity for details.'}
    elseif ($script:Busy) {
        $elapsed=$script:TaskWatch.Elapsed
        $message+=' ('+$elapsed.ToString('mm\:ss')+')'
    }
    if ($message.Length -gt 180 -or $message -match '[\r\n]') {$message=$script:TaskTitle+' - read Activity for details.'}
    $footerMessage=if($script:Busy -and $tabs.SelectedTab -eq $script:StartTab -and (Get-Variable DwellScanPhase -Scope Script -ErrorAction SilentlyContinue)){'Elapsed '+$script:TaskWatch.Elapsed.ToString('mm\:ss')}else{$message}
    $script:TaskStatus.Text=$footerMessage;$script:Tips.SetToolTip($script:TaskStatus,$message)
    $script:TaskStatus.ForeColor=if ([Windows.Forms.SystemInformation]::HighContrast) {[Drawing.SystemColors]::ControlText} elseif ($localProblem) {[Drawing.Color]::FromArgb(245,147,147)} else {[DwellPalette]::Muted}
    if(Get-Variable ToolTaskPhase -Scope Script -ErrorAction SilentlyContinue){if($null -ne $script:ToolTaskPhase -and $script:Busy -and -not $script:ToolTaskPhase.IsDisposed){$script:ToolTaskPhase.Text=$message}}
    if(Get-Variable DwellScanPhase -Scope Script -ErrorAction SilentlyContinue){
        if($script:Busy -and $script:DwellScanPhase.Text -cne $message){$script:DwellScanPhase.Text=$message;$script:Tips.SetToolTip($script:DwellScanPhase,$message)}
        if($script:Busy -and $script:BusyAddress.Text -cne $script:Address.Text){$script:BusyAddress.Text=$script:Address.Text}
        Update-DwellConnectionNotice
    }
}
function Set-TaskIndicator([bool]$Busy) {
    $script:SearchTimer.Stop();$script:TaskProgress.Visible=$Busy;$script:Stop.Visible=$Busy
    $taskLayout.ColumnStyles[3].Width=if ($Busy) {125*$script:UiScale} else {0}
    $taskLayout.ColumnStyles[0].Width=if ($Busy) {104*$script:UiScale} else {12*$script:UiScale}
    if ($Busy) {$script:TaskWatch.Restart();$script:TaskProgress.Style='Marquee';$script:TaskProgress.MarqueeAnimationSpeed=28;$script:TaskTimer.Start()}
    else {$script:TaskTimer.Stop();$script:TaskWatch.Stop();$script:TaskProgress.Style='Blocks'}
    Update-TaskIndicator
}

# Three primary pages. Setup, Activity, DNS and seldom-used tools are opened in context.
$script:StartTab=New-Object Windows.Forms.TabPage('Start')
$tabs.Alignment='Top';$tabs.SizeMode='Normal';$tabs.Padding=New-Object Drawing.Point(15,8);$tabs.DrawMode='Normal';$tabs.Margin='12,0,12,0'
$tabs.AccessibleName='Dwell Manager pages'
$script:MainPages=@($script:StartTab,$appsTab,$undoTab)
Initialize-TidyNavigation $tabs $script:MainPages
$startLayout=New-Object Windows.Forms.TableLayoutPanel
$startLayout.Dock='Fill';$startLayout.AutoScroll=$true;$startLayout.Padding='18,12,18,8';$startLayout.ColumnCount=1;$startLayout.RowCount=7
Add-PixelRow $startLayout 50;Add-PixelRow $startLayout 50;Add-PixelRow $startLayout 53;Add-PixelRow $startLayout 72;Add-PixelRow $startLayout 32;Add-PercentRow $startLayout 100;Add-PixelRow $startLayout 39
$script:StartTab.Controls.Add($startLayout)
$startTitle=New-Text 'TV overview'
$startTitle.Font=New-Object Drawing.Font('Segoe UI',21,[Drawing.FontStyle]::Bold);$startTitle.Margin='4,4,4,0'
$startLayout.Controls.Add($startTitle,0,0)
$startIntro=New-Text 'Review proposed changes before applying them.'
$startIntro.Dock='Fill';$startIntro.AutoSize=$false;$startIntro.Margin='5,6,8,0';$startLayout.Controls.Add($startIntro,0,1)
$startActions=New-Flow;$startActions.WrapContents=$true
$network.Text='Scan and preview';$network.Width=178;$network.AccessibleName='Scan and preview the selected TV without changing it';$network.TabIndex=0
$startApply=New-Button 'Review apps & DNS...' 182;$startApply.UseMnemonic=$false;$startApply.AccessibleName='Review the apps and DNS changes before applying';$startApply.TabIndex=1
$startApply.Add_Click({Run-Task {Review-DwellRecommendedCleanup} 'Reviewing recommended cleanup'})
$startDns=New-Button 'Ad blocking...' 137;$startDns.AccessibleName='Read or review ad blocking and DNS'
$tvTools=New-Button 'TV tools...' 114;$tvTools.AccessibleName='Open advanced tools for this TV'
$startApply.Visible=$false;$startDns.Visible=$false;$tvTools.Visible=$false
$startDns.Add_Click({Select-TidyPage $script:AdBlockTab})
$tvTools.Add_Click({Select-TidyPage $script:TvToolsTab})
$startActions.Controls.AddRange(@($network,$startApply,$startDns,$tvTools));$startLayout.Controls.Add($startActions,0,2)
$script:StartState=New-Text ''; $script:StartState.Dock='Fill';$script:StartState.AutoSize=$false;$script:StartState.Margin='5,6,6,0';$startLayout.Controls.Add($script:StartState,0,3)
$previewHeading=New-Text 'Proposed changes on this TV';$previewHeading.Font=New-Object Drawing.Font('Segoe UI',11,[Drawing.FontStyle]::Bold)
$previewHeading.Margin='5,2,4,0';$startLayout.Controls.Add($previewHeading,0,4)
$script:StartPreview=New-Reader; $script:StartPreview.AccessibleName='Read-only apps and DNS setup preview';$script:StartPreview.TabIndex=2
$script:StartPreview.MinimumSize=New-Object Drawing.Size(235,96);$script:StartPreview.Margin='4,0,6,3';$startLayout.Controls.Add($script:StartPreview,0,5)
$shortcuts=New-Text 'F5: scan    Ctrl+F: find an app    Ctrl+K: find a tool'
$shortcuts.Dock='Fill';$shortcuts.AutoSize=$false;$shortcuts.Margin='4,6,6,0';$startLayout.Controls.Add($shortcuts,0,6)
Clear-StartPreview

# Shorter connection area with the ADB path available on demand.
$script:Form.BackColor=[Drawing.Color]::FromArgb(246,243,238);$script:Form.ForeColor=[Drawing.Color]::FromArgb(43,38,33)
$startLayout.BackColor=[Drawing.Color]::White;$startTitle.ForeColor=[Drawing.Color]::FromArgb(43,38,33)
$network.BackColor=[Drawing.Color]::FromArgb(118,72,36);$network.ForeColor=[Drawing.Color]::White;$network.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(118,72,36)
$startApply.BackColor=[Drawing.Color]::FromArgb(118,72,36);$startApply.ForeColor=[Drawing.Color]::White;$startApply.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(118,72,36)
$script:StartState.BackColor=[Drawing.Color]::FromArgb(38,33,26);$script:StartState.ForeColor=[Drawing.Color]::FromArgb(232,221,203);$script:StartState.Padding='10,7,10,7'
$script:StartPreview.BorderStyle='FixedSingle';$script:StartPreview.ForeColor=[Drawing.Color]::FromArgb(43,38,33)
$heading.Text='Dwell Manager';$heading.Margin='12,9,24,0'
$headingBar.Controls.Remove($script:ProjectivyShortcut)
$script:ConnectionBadge=New-Text 'Not connected';$script:ConnectionBadge.Visible=$false;$script:ConnectionBadge.Font=New-Object Drawing.Font($script:Form.Font,[Drawing.FontStyle]::Bold);$script:ConnectionBadge.Margin='22,19,4,0';$headingBar.Controls.Add($script:ConnectionBadge)
$connection.Controls.Clear();$connection.Controls.Add((New-Text 'TV IP:'));$script:Address.Width=175
$refreshScan=New-Button 'Refresh scan' 125
$layout.Controls.Clear();$layout.RowStyles.Clear();$layout.RowCount=6
Add-PixelRow $layout 60;Add-PixelRow $layout 48;Add-PixelRow $layout 0;Add-PixelRow $layout 62;Add-PercentRow $layout 100;Add-PixelRow $layout 54
$layout.Controls.Add($headingBar,0,0);$layout.Controls.Add($connection,0,1);$layout.Controls.Add($adbbar,0,2);$layout.Controls.Add($script:DeviceInfo,0,3);$layout.Controls.Add($tabs,0,4)
$script:DeviceInfo.Margin='16,4,16,4'

# Stop and the latest stage remain visible from every page.
$actions.Controls.Remove($script:Stop);$actions.Controls.Add($receiptFolder)
$taskLayout=New-Object Windows.Forms.TableLayoutPanel;$taskLayout.Dock='Fill';$taskLayout.ColumnCount=3;$taskLayout.RowCount=1;$taskLayout.Margin='10,0,10,4'
$null=$taskLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Absolute,12)))
$null=$taskLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Percent,100)))
$null=$taskLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Absolute,185)))
$script:TaskProgress=New-Object DwellProgress;$script:TaskProgress.Dock='Fill';$script:TaskProgress.Margin='7,17,7,15';$script:TaskProgress.Visible=$false
$script:TaskStatus=New-Text 'Connect and scan your TV.';$script:TaskStatus.Dock='Fill';$script:TaskStatus.AutoSize=$false;$script:TaskStatus.AutoEllipsis=$true;$script:TaskStatus.TextAlign='MiddleLeft';$script:TaskStatus.Margin='4,2,8,2'
$script:Stop.Anchor='Right';$script:Stop.Margin='4,9,8,6'
$taskLayout.Controls.Add($script:TaskProgress,0,0);$taskLayout.Controls.Add($script:TaskStatus,1,0);$taskLayout.Controls.Add($script:Stop,2,0);$layout.Controls.Add($taskLayout,0,5)

$script:Search.Width=200;$script:Filter.Width=160;$suggest.Width=150;$clear.Width=92;$tickVisible.Width=100
$script:ActionMode.Width=180;$script:SortApps.Width=180;$featureChoices.Width=150;$completeReview.Width=155
$clearSearch=New-Button 'Clear search' 98;$clearSearch.AccessibleName='Clear app search';$script:Tips.SetToolTip($clearSearch,'Clear the search (Esc). Ticked apps stay ticked.')
$script:HideOff=New-Object DwellCheckBox;$script:HideOff.Text='Hide disabled / hidden';$script:HideOff.AutoSize=$true;$script:HideOff.Checked=$false;$script:HideOff.Margin='7,9,8,4'
$script:HideUnavailable=New-Object DwellCheckBox;$script:HideUnavailable.Text='Hide ineligible';$script:HideUnavailable.AutoSize=$true;$script:HideUnavailable.Checked=$false;$script:HideUnavailable.Margin='7,9,8,4'
$showAllApps=New-Button 'Reset filters' 104
$filters.Controls.AddRange(@($clearSearch,$script:HideOff,$script:HideUnavailable,$showAllApps))
$script:ControlsWhileBusy.Add($script:HideOff);$script:ControlsWhileBusy.Add($script:HideUnavailable)
$script:Tips.SetToolTip($script:HideUnavailable,'Hide apps with no ordinary disable or uninstall action. Choose a specific state filter to inspect those rows; Reset filters returns to Apps; All apps shows the complete inventory.')
$script:HideOff.Add_CheckedChanged({Show-Rows});$script:HideUnavailable.Add_CheckedChanged({Show-Rows})
function Show-DwellSelectedApps {
    if($script:Busy){return}
    $script:DwellFilterBatch=$true
    try{$script:Search.Text='';$script:Filter.SelectedItem='Selected apps'}
    finally{$script:DwellFilterBatch=$false}
    Show-Rows
}
function Reset-DwellInventoryFilters {
    $script:DwellFilterBatch=$true
    try {$script:HideOff.Checked=$false;$script:HideUnavailable.Checked=$false;$script:Search.Text='';$script:Filter.SelectedItem='Apps'}
    finally {$script:DwellFilterBatch=$false}
    Show-Rows
}
$showAllApps.Add_Click({Reset-DwellInventoryFilters})
$appLayout.RowStyles[3].Height=132
$appLayout.Controls.Remove($script:Details)
$detailLayout=New-Object Windows.Forms.TableLayoutPanel;$detailLayout.Dock='Fill';$detailLayout.RowCount=2;$detailLayout.ColumnCount=1
Add-PercentRow $detailLayout 100;Add-PixelRow $detailLayout 42;$detailLayout.Controls.Add($script:Details,0,0)
$detailButtons=New-Flow;$appSettings=New-Button 'Open app settings on TV' 215;$copyPackage=New-Button 'Copy package' 135;$showTicked=New-Button 'Show ticked' 125
$detailButtons.Controls.AddRange(@($appSettings,$copyPackage,$showTicked));$detailLayout.Controls.Add($detailButtons,0,1);$appLayout.Controls.Add($detailLayout,0,3)
$script:Tips.SetToolTip($appSettings,'Open the selected app on the TV settings screen. Review Clear Cache there if needed. Clear Data deletes saved app information.')
$script:Tips.SetToolTip($verifyRecord,'Checking a saved settings record opens Settings on the TV. Pause playback and leave the remote idle during that check.')
$script:Tips.SetToolTip($refreshScan,'Refresh the app list and keep eligible selections for this TV.')
$script:Tips.SetToolTip($script:Search,'Search the selected view. Apps excludes known launchers and protected system entries. Choose All apps for everything. Ctrl+F to focus, Esc to clear.')
$script:Grid.RowTemplate.Height=34;$script:Grid.Columns['Decision'].HeaderText='Suggestion'
foreach ($column in $script:Grid.Columns) {$column.SortMode='NotSortable'}

# Advanced manual settings stay available; suggested setup is the main path.
$manual.Text='Optional animation and DNS choices. Use Settings for privacy preferences and Ad blocking for DNS status.'

$refreshScan.Add_Click({Run-Task {
    $fresh=Get-ReviewedDeviceScan;Copy-DwellReviewSelection $script:Scan $fresh;Show-Scan $fresh
    Write-TidyLog 'App list refreshed. Eligible selections kept.'
} 'Refreshing TV apps'})
$appSettings.Add_Click({$row=Get-SelectedInventoryRow;if ($appSettings.Enabled -and (Test-DwellCurrentGridRow $row)) {$name=$row.Package;Run-Task {Assert-CurrentScan;Open-InstalledAppSettings $script:Scan $name} 'Opening app settings'}})
$copyPackage.Add_Click({$row=Get-SelectedInventoryRow;if ($null -ne $row) {[Windows.Forms.Clipboard]::SetText($row.Package);Write-TidyLog ('Copied package: '+$row.Package)}})
$showTicked.Add_Click({Show-DwellSelectedApps})
$clearSearch.Add_Click({
    $script:DwellFilterBatch=$true;try{$script:Search.Text=''}finally{$script:DwellFilterBatch=$false}
    Show-Rows;$null=$script:Search.Focus()
})
$script:Half.Add_CheckedChanged({Update-InventoryActions});$script:Dns.Add_CheckedChanged({Update-InventoryActions})
$script:SearchTimer.Add_Tick({$script:SearchTimer.Stop();if (-not $script:Busy) {Show-Rows}})
$script:Address.Add_TextChanged({Update-AddressScope})
$script:TaskTimer.Add_Tick({Update-TaskIndicator})
$script:Form.KeyPreview=$true
$script:Form.Add_KeyDown({param($sender,$event)
    if ($script:Busy) {return}
    if ($event.Control -and $event.KeyCode -eq 'F') {Select-TidyPage $appsTab;$script:Search.Focus();$script:Search.SelectAll();$event.SuppressKeyPress=$true}
    elseif ($event.Control -and $event.KeyCode -eq 'K') {Show-TidyToolFinder;$event.SuppressKeyPress=$true}
    elseif ($event.KeyCode -eq 'Escape' -and $script:Search.Focused) {$script:Search.Text='';$event.SuppressKeyPress=$true}
    elseif ($event.KeyCode -eq 'F5' -or ($event.KeyCode -eq 'Enter' -and $script:Address.Focused)) {Connect-SelectedTV -PreviewSetup;$event.SuppressKeyPress=$true}
})

# Fixed construction-time row heights. Never resize rows from a SizeChanged/Layout event.
foreach ($spec in @(
    @($layout,1,88),@($appLayout,0,88),@($appLayout,1,88),@($appLayout,5,48),
    @($homeLayout,1,90),@($homeLayout,3,88),@($settingsLayout,1,48),@($settingsLayout,3,88),
    @($launcherLayout,0,50),@($launcherLayout,1,48),@($launcherLayout,2,88),
    @($setupLayout,1,88),@($setupLayout,5,88),@($adLayout,1,104),@($undoLayout,2,88),@($activityLayout,1,48)
)) {Set-TidyToolbarHeight $spec[0] $spec[1] $spec[2]}
$script:Form.Add_Shown({
    $graphics=$script:Form.CreateGraphics();try {$script:UiScale=$graphics.DpiX/96.0} finally {$graphics.Dispose()}
    Write-StartupStage 'Window Shown completed'
})
Write-StartupStage 'Applying window theme'
Set-TidyTheme $script:Form

Write-StartupStage 'Interface construction complete'


# Keep the frequent actions visible; specialised tools are available on demand.
function Get-TidyDestinations {
    # Destinations may display/read state. Never place changing commands in this list.
    [pscustomobject]@{Name='Start and TV addresses';Keywords='scan preview connect find network wifi';Page=$script:StartTab;Focus=$script:Address}
    [pscustomobject]@{Name='Setup on this PC';Keywords='adb platform tools windows start menu search icon pin shortcut import apk licences';Page=$script:WindowsSetupTab;Focus=$null}
    [pscustomobject]@{Name='TV settings';Keywords='screen control scrcpy restart reboot media watch fire tv settings advanced saved changes';Page=$script:TvToolsTab;Focus=$null}
    [pscustomobject]@{Name='Apps';Keywords='search package inventory installed uninstall suggestion disable app';Page=$appsTab;Focus=$script:Search}
    [pscustomobject]@{Name='Ad blocking';Keywords='dns vpn filter provider local adguard controld recovery private';Page=$script:AdBlockTab;Focus=$null}
    [pscustomobject]@{Name='Activity';Keywords='logs log diagnostic error status';Page=$logTab;Focus=$null}
    [pscustomobject]@{Name='Launcher and Fire TV Home';Keywords='launcher default startup home Projectivy Dwell settings';Page=$script:HomeSetupTab;Focus=$null}
    [pscustomobject]@{Name='System settings';Keywords='android fire os privacy telemetry updates';Page=$script:AutoSetupTab;Focus=$null}
    [pscustomobject]@{Name='App maintenance';Keywords='storage cache installed space apps';Page=$script:SettingsTab;Focus=$null}
    [pscustomobject]@{Name='Advanced launchers';Keywords='launcher projectivy home import';
        Page=$script:LauncherTab;Focus=$null}
    [pscustomobject]@{Name='Advanced DNS and animation';Keywords='animation scale network dns optional';
        Page=$optionsTab;Focus=$null}
}
function Update-ToolFinderList($List,[string]$Query) {
    $terms=@(Get-TidySearchTerms $Query)
    $List.BeginUpdate()
    try {
        $List.Items.Clear()
        foreach ($item in $List.Tag.Destinations) {
            if (Test-TidySearchTerms ($item.Name+' '+$item.Keywords) $terms) {$null=$List.Items.Add($item)}
        }
        if ($List.Items.Count) {$List.SelectedIndex=0}
        $List.Tag.Open.Enabled=($List.Items.Count -gt 0)
        $List.Tag.Status.Text=if ($List.Items.Count) {"$($List.Items.Count) destinations. Enter opens the selected one."} else {'No destinations match. Try fewer words.'}
    } finally {$List.EndUpdate()}
}
function Show-TidyToolFinder {
    if ($script:Busy -or $null -ne $script:ToolDialog) {return}
    $picker=New-DwellDialog
    $picker.Text='Find a page or tool';$picker.Size=New-Object Drawing.Size(560,435);$picker.MinimumSize=New-Object Drawing.Size(410,340)
    $picker.StartPosition='CenterParent';$picker.Font=$script:Form.Font;$picker.AutoScaleMode='Dpi';$picker.ShowInTaskbar=$false
    if ($script:Packaged) {$picker.Icon=$script:Form.Icon}
    $panel=New-Object Windows.Forms.TableLayoutPanel;$panel.Dock='Fill';$panel.ColumnCount=1;$panel.RowCount=5;$panel.Padding='12,10,12,6'
    Add-PixelRow $panel 31;Add-PixelRow $panel 42;Add-PercentRow $panel 100;Add-PixelRow $panel 30;Add-PixelRow $panel 48
    $picker.Controls.Add($panel)
    $panel.Controls.Add((New-Text 'Search for a Dwell page or tool. Opening it never applies changes.'),0,0)
    $query=New-Object Windows.Forms.TextBox;$query.Dock='Top';$query.MaxLength=100;$query.TabIndex=0;$query.AccessibleName='Find a Dwell page or tool'
    $results=New-Object Windows.Forms.ListBox;$results.Dock='Fill';$results.IntegralHeight=$false;$results.TabIndex=1
    $results.DisplayMember='Name';$results.AccessibleName='Matching destinations'
    $status=New-Text ''; $status.Margin='2,4,2,2'
    $open=New-Object DwellButton;$open.Text='Open';$open.Width=105;$open.Height=33;$open.DialogResult='OK'
    $cancel=New-Object DwellButton;$cancel.Text='Cancel';$cancel.Width=105;$cancel.Height=33;$cancel.DialogResult='Cancel'
    $buttons=New-Flow;$buttons.TabIndex=2;$buttons.Controls.AddRange(@($open,$cancel))
    $panel.Controls.Add($query,0,1);$panel.Controls.Add($results,0,2);$panel.Controls.Add($status,0,3);$panel.Controls.Add($buttons,0,4)
    $picker.AcceptButton=$open;$picker.CancelButton=$cancel;$picker.ActiveControl=$query
    $results.Tag=[pscustomobject]@{Destinations=@(Get-TidyDestinations);Open=$open;Status=$status}
    $query.Tag=$results
    $query.Add_TextChanged({param($sender,$event) Update-ToolFinderList $sender.Tag $sender.Text})
    $query.Add_KeyDown({param($sender,$event) if ($event.KeyCode -eq 'Down' -and $sender.Tag.Items.Count) {$null=$sender.Tag.Focus();$event.SuppressKeyPress=$true}})
    $results.Add_DoubleClick({param($sender,$event) if ($null -ne $sender.SelectedItem) {$sender.FindForm().DialogResult='OK'}})
    $picker.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender})
    Set-TidyTheme $picker;Update-ToolFinderList $results ''
    $chosen=$null
    try {if ($picker.ShowDialog($script:Form) -eq 'OK') {$chosen=$results.SelectedItem}}
    finally {$picker.Dispose()}
    if ($null -ne $chosen) {Select-TidyPage $chosen.Page;if ($null -ne $chosen.Focus) {$null=$chosen.Focus.Focus()}}
}
function New-TidyMenuItem([string]$Text,[scriptblock]$Action,$Target=$null,[bool]$NeedsScan=$false,[scriptblock]$Applicable=$null) {
    $item=New-Object Windows.Forms.ToolStripMenuItem($Text)
    $item.Tag=[pscustomobject]@{Action=$Action;Target=$Target;NeedsScan=$NeedsScan;Applicable=$Applicable}
    $item.Add_Click({param($sender,$event) if (-not $script:Busy -and ($null -eq $sender.Tag.Applicable -or (& $sender.Tag.Applicable))) {try {& $sender.Tag.Action} catch {Write-TidyLog ('Error location: '+$_.InvocationInfo.PositionMessage);Show-Problem $_.Exception.Message}}})
    return $item
}
function Set-TidyActionMenu($Button,[object[]]$Items) {
    $menu=New-Object Windows.Forms.ContextMenuStrip
    if(-not [Windows.Forms.SystemInformation]::HighContrast){$menu.Renderer=New-Object DwellMenuRenderer;$menu.BackColor=[DwellPalette]::Raised;$menu.ForeColor=[DwellPalette]::Ink}
    foreach ($item in $Items) {if ($null -eq $item) {$null=$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))} else {$null=$menu.Items.Add($item)}}
    $menu.Add_Opening({param($sender,$event)
        foreach ($item in $sender.Items) {
            if ($null -eq $item.Tag) {continue}
            $applicable=($null -eq $item.Tag.Applicable -or (& $item.Tag.Applicable))
            $item.Enabled=($applicable -and -not $script:Busy -and (-not $item.Tag.NeedsScan -or $null -ne $script:Scan) -and ($null -eq $item.Tag.Target -or $item.Tag.Target.Enabled))
            if($null -ne $item.Tag.Applicable){$item.Available=$item.Enabled}
        }
        $previous=$false;$pending=$null
        foreach($item in $sender.Items){
            if($item -is [Windows.Forms.ToolStripSeparator]){$item.Available=$false;$pending=$item;continue}
            if(-not $item.Available){continue}
            if($previous -and $null -ne $pending){$pending.Available=$true}
            $pending=$null;$previous=$true
        }
    })
    $Button.ContextMenuStrip=$menu
    $Button.Add_Click({param($sender,$event) $sender.ContextMenuStrip.Show($sender,(New-Object Drawing.Point(0,$sender.Height)))})
}
function Set-PrimaryAction($Button) {
    if ([Windows.Forms.SystemInformation]::HighContrast) {return}
    $Button.BackColor=[DwellPalette]::Primary;$Button.ForeColor=[DwellPalette]::PrimaryInk
    $Button.FlatAppearance.BorderColor=$Button.BackColor
}
function Set-DwellPrimaryPair($First,$Second,[bool]$UseSecond) {
    if([Windows.Forms.SystemInformation]::HighContrast){return}
    foreach($button in @($First,$Second)){
        $button.BackColor=[DwellPalette]::Raised;$button.ForeColor=[DwellPalette]::Ink;$button.FlatAppearance.BorderColor=[DwellPalette]::Border
    }
    Set-PrimaryAction $(if($UseSecond){$Second}else{$First})
}
function Update-DwellDnsPrimary {
    if(-not (Get-Variable testProviders -Scope Script -ErrorAction SilentlyContinue) -or -not (Get-Variable tryDns -Scope Script -ErrorAction SilentlyContinue)){return}
    Set-DwellPrimaryPair $testProviders $tryDns ([bool]$tryDns.Enabled)
}
function Update-DwellLauncherPrimary {
    if(-not (Get-Variable useDwellHome -Scope Script -ErrorAction SilentlyContinue) -or -not (Get-Variable simpleApps -Scope Script -ErrorAction SilentlyContinue)){return}
    $state=Get-DwellTaskLauncherState $script:Scan (Get-LauncherDefinition 'tidy-apps').Version
    $simpleApps.Text=$state.Action
    Set-DwellPrimaryPair $simpleApps $useDwellHome ($state.Action -ceq 'Open Dwell')
}

# Keep PC setup in one place. Finding a tool still only navigates.
function Request-StartMenuShortcut([ValidateSet('Add','Remove')][string]$Action) {
    if ($null -eq $script:ManageStartMenu) {Show-Problem 'Open Dwell Manager to manage its Windows Start shortcut.';return}
    try {
        $description=$script:ManageStartMenu.Invoke('Describe')
        $heading=if ($Action -eq 'Add') {'Add or update Dwell Manager in Windows Start'} else {'Remove the Dwell Manager Start shortcut'}
        $effect=if ($Action -eq 'Add') {'Copies or updates this version in your local app folder and adds or updates the Dwell Manager shortcut, just for this Windows account. You can still run your downloaded copy. This does not change your TV, settings or Windows security.'}
                else {'Removes only the shortcut created by this app for this Windows account. The app copy, your download, settings and Undo records stay.'}
        $verb=if ($Action -eq 'Add') {'Save Start shortcut'} else {'Remove shortcut'}
        $yes=Confirm-Plan $heading ($effect+[Environment]::NewLine+[Environment]::NewLine+$description) $verb
        if ($yes -isnot [bool] -or -not $yes) {return}
        $result=$script:ManageStartMenu.Invoke($Action)
        $script:SetupStartNote.Text=$result
        Write-TidyLog $result
    } catch {$script:SetupStartNote.Text=$_.Exception.GetBaseException().Message;Show-Problem $script:SetupStartNote.Text}
}
function Update-TvToolActions {
    $hasTV=($null -ne $script:Scan -and -not $script:Busy)
    foreach ($button in $script:TvToolActions) {$button.Enabled=$hasTV}
    if(Get-Variable DwellTvRecoveryCard -Scope Script -ErrorAction SilentlyContinue){
        $show=($hasTV -and (Test-DwellRecoveryScopeAvailable 'TV'))
        $script:DwellTvRecoveryCard.Button.Visible=$show;$script:DwellTvRecoveryCard.Caption.Visible=$show
        $script:DwellTvRecoveryCard.Row.Height=Get-DwellVisibleRowSeed $script:DwellTvRecoveryCard.Row.Height $show ([Math]::Max(54,[int](54*$script:UiScale)))
        if($null -ne $script:ToolDialog){Queue-DwellResponsiveForm $script:ToolDialog}
    }
    $script:TvToolTip.Text=if ($hasTV) {'These actions apply only to the selected TV. Opening this page changes nothing.'}
         else {'Scan and preview a TV first. These tools need a current device.'}
}
$script:WindowsSetupTab=New-Object Windows.Forms.TabPage('Setup on this PC')
$pc=New-Object Windows.Forms.TableLayoutPanel;$pc.Dock='Fill';$pc.AutoScroll=$true;$pc.ColumnCount=1;$pc.RowCount=7;$pc.Padding='15,12,15,8'
Add-PixelRow $pc 44;Add-PixelRow $pc 51;Add-PixelRow $pc 42;Add-PixelRow $pc 51;Add-PixelRow $pc 44;Add-PixelRow $pc 52;Add-PercentRow $pc 100
$script:WindowsSetupTab.Controls.Add($pc)
$pc.Controls.Add((New-Text 'Android Platform Tools (ADB) are needed only to scan or manage a TV.'),0,0)
$pcTools=New-Flow;$pcTools.Controls.AddRange(@($chooseAdb,$getAdb));$pc.Controls.Add($pcTools,0,1)
$getAdb.Text='Download ADB...';$getAdb.Width=140
$adbbar.Controls.Remove($script:AdbLabel)
$script:AdbLabel.Dock='Fill';$script:AdbLabel.Width=560;$script:AdbLabel.AutoEllipsis=$false;$pc.Controls.Add($script:AdbLabel,0,2)
$script:SetupStartNote=New-Text 'Windows Start menu: optional. Dwell runs from the download without an installation.'
$script:SetupStartNote.Dock='Fill';$script:SetupStartNote.AutoSize=$false;$pc.Controls.Add($script:SetupStartNote,0,3)
$startButtons=New-Flow;$addEntry=New-Button 'Add or update Start shortcut...' 210;$removeEntry=New-Button 'Remove Start shortcut...' 191
$addEntry.Add_Click({Request-StartMenuShortcut Add});$removeEntry.Add_Click({Request-StartMenuShortcut Remove})
$startButtons.Controls.AddRange(@($addEntry,$removeEntry));$pc.Controls.Add($startButtons,0,4)
$pcExtra=New-Flow;$importPrivate=New-Button 'Import private APK...' 175;$about=New-Button 'About and licences...' 175
$importPrivate.Add_Click({Import-PrivateTidyApk});$about.Add_Click({Show-TidyNotices})
$pcExtra.Controls.AddRange(@($importPrivate,$about));$pc.Controls.Add($pcExtra,0,5)

$script:TvToolsTab=New-Object Windows.Forms.TabPage('TV settings')
$toolsLayout=New-Object Windows.Forms.TableLayoutPanel
$toolsLayout.Dock='Fill';$toolsLayout.AutoScroll=$true;$toolsLayout.RowCount=2;$toolsLayout.ColumnCount=1;$toolsLayout.Padding='18,12,18,10'
# The nested card table supplies its measured height; optional recovery occupies no row without a relevant receipt.
Add-PixelRow $toolsLayout 42;Add-PixelRow $toolsLayout 378
$script:TvToolsTab.Controls.Add($toolsLayout)
$script:TvToolTip=New-Text '';$script:TvToolTip.Dock='Fill';$script:TvToolTip.AutoSize=$false;$toolsLayout.Controls.Add($script:TvToolTip,0,0)
$toolCards=New-Object Windows.Forms.TableLayoutPanel;$toolCards.Dock='Top';$toolCards.AutoSize=$true;$toolCards.AutoSizeMode='GrowAndShrink';$toolCards.ColumnCount=2;$toolCards.RowCount=0;$toolCards.Tag='DwellToolCards'
$toolCards.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Absolute,215)))|Out-Null
$toolCards.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Percent,100)))|Out-Null
$toolsLayout.Controls.Add($toolCards,0,1)
$script:TvToolActions=@()
function Add-DwellToolCard([string]$Title,[string]$Desc,[scriptblock]$Action,[switch]$Recovery) {
    $r=$toolCards.RowCount;$toolCards.RowCount=$r+1;Add-PixelRow $toolCards 54
    $button=New-Button $Title 202;$button.Dock='Fill';$button.Margin='2,5,10,5';$button.Add_Click($Action)
    $caption=New-Text $Desc;$caption.AutoSize=$false;$caption.Dock='Fill';$caption.TextAlign='MiddleLeft';$caption.Margin='6,3,3,3'
    $toolCards.Controls.Add($button,0,$r);$toolCards.Controls.Add($caption,1,$r)
    $script:TvToolActions+=@($button)
    if($Recovery){$script:DwellTvRecoveryCard=[pscustomobject]@{Button=$button;Caption=$caption;Row=$toolCards.RowStyles[$r]}}
}
Add-DwellToolCard 'System preferences' 'Review supported privacy, autoplay and device options.' {Select-TidyPage $script:AutoSetupTab}
Add-DwellToolCard 'App maintenance' 'Read installed app settings and manage individual settings.' {Select-TidyPage $script:SettingsTab}
Add-DwellToolCard 'Control TV screen' 'Open screen mirroring and input controls using reviewed scrcpy.' {Run-Task {Start-TvScreenControls} 'Opening TV screen controls'}
Add-DwellToolCard 'Restart TV…' 'Review a restart of the connected TV.' {Request-TVRestart}
Add-DwellToolCard 'Media app watch…' 'Optional selected-TV watch until disconnected or stopped.' {Toggle-TidyMediaWatch}
Add-DwellToolCard 'Advanced DNS & animation' 'Manual DNS and animation choices; use Ad blocking for provider testing.' {Select-TidyPage $optionsTab}
Add-DwellToolCard 'Saved TV changes…' 'Review saved settings and combined changes for this TV and firmware.' {Open-DwellSavedChanges 'TV'} -Recovery

$connection.Controls.Clear();$connection.WrapContents=$true
$script:Address.Width=285
$setupButton=New-Button 'PC setup...' 110;$setupButton.AccessibleName='Open PC setup and optional Windows Start menu entry';$setupButton.TabIndex=2
$setupButton.Add_Click({Select-TidyPage $script:WindowsSetupTab})
$findTVs.Width=95
$script:Address.AccessibleName='Responding TV or ADB device (approval status), or type a TV address';$script:Address.TabIndex=0
$findTVs.AccessibleName='Find local TV addresses without connecting';$findTVs.TabIndex=1
$script:Tips.SetToolTip($script:Address,'Choose a responding address or type your TV IP. Needs approval means ADB responded but its identity awaits TV approval.')
$startActions.Controls.Remove($network)
$network.TabIndex=2;$setupButton.TabIndex=3
$connection.Controls.AddRange(@((New-Text 'TV address'),$script:Address,$findTVs,$network,$setupButton))
function Update-ConnectionToolbarLayout {
    if($connection.ClientSize.Width -le 0 -or -not $script:Form.Visible -or -not $script:Form.IsHandleCreated){return}
    $height=[Math]::Max([int](50*$script:UiScale),(Measure-DwellFlow $connection $connection.ClientSize.Width))
    if(Get-Variable taskConnectionTable -Scope Script -ErrorAction SilentlyContinue){Set-TidyToolbarHeight $taskConnectionTable 1 $height}
    else{Set-TidyToolbarHeight $layout 1 $height}
}
$connection.Add_SizeChanged({Update-ConnectionToolbarLayout})
Set-TidyToolbarHeight $layout 1 50
Update-ConnectionToolbarLayout
$script:DeviceInfo.AutoEllipsis=$false

# Search and visibility occupy one row; selection and ordering occupy the next.
$filters.Controls.Clear();$filters.WrapContents=$false
$filters.Controls.Add((New-Text 'Find app'));$script:Search.Width=216;$script:Search.MaxLength=180;$script:Search.AccessibleName='Search apps by name, package, state or description';$script:Filter.Width=164;$script:Filter.AccessibleName='App list view'
$script:HideOff.Text='Hide off / hidden';$script:HideUnavailable.Text='Hide ineligible'
$appOptions=New-Button 'App options...' 136;$appOptions.AccessibleName='Show or hide additional app options'
$filters.Controls.AddRange(@($script:Search,$clearSearch,$script:Filter,$appOptions))
$modeBar.Controls.Clear();$modeBar.WrapContents=$true
function Update-AppOptionsView {
    $uninstall=([string]$script:ActionMode.SelectedItem -eq 'Uninstall user apps')
    $expanded=$script:AppOptionsExpanded
    # Before the final workspace is constructed retain the original staging layout.
    if(Get-Variable appSortLabel -Scope Script -ErrorAction SilentlyContinue){
        $changed=($null -eq $script:DwellAppliedFilterExpansion -or $script:DwellAppliedFilterExpansion -ne $expanded)
        if($changed){
            foreach($control in @($appSortLabel,$script:SortApps,$script:HideOff,$script:HideUnavailable)){$control.Visible=$expanded}
            $script:DwellAppliedFilterExpansion=$expanded
        }
    }else{
        $height=if($expanded){88*$script:UiScale}else{0}
        $changed=($modeBar.Visible -ne $expanded -or [Math]::Abs($appLayout.RowStyles[1].Height-$height) -gt .5)
        if($changed){$modeBar.Visible=$expanded;$appLayout.RowStyles[1].Height=$height}
    }
    $appOptions.Enabled=(-not $script:Busy)
    $appOptions.Text=if ($expanded) {'Hide filters'} else {'Filters…'}
    if($changed){if(Get-Command Update-DwellInventoryScopeChoices -ErrorAction SilentlyContinue){Update-DwellInventoryScopeChoices};Queue-DwellResponsiveForm $script:Form}
}
$appOptions.Add_Click({$script:AppOptionsExpanded=(-not $script:AppOptionsExpanded);Update-AppOptionsView})
$modeBar.Visible=$false
$script:ActionMode.Width=170;$script:SortApps.Width=175
$suggest.Text='Add suggested';$suggest.Width=147;$clear.Text='Clear ticks';$clear.Width=100
$script:Tips.SetToolTip($suggest,'Add all eligible suggestions for this TV to your ticks, including outside this view. Existing ticks stay. No TV changes yet.')
$appMenu=New-Button 'App tools…' 124
$modeBar.Controls.AddRange(@((New-Text 'Sort'),$script:SortApps,$script:HideOff,$script:HideUnavailable))
Set-TidyActionMenu $appMenu @(
    (New-TidyMenuItem 'Show or hide app details' {Toggle-DwellAppDetails} $null $true),
    (New-TidyMenuItem 'Other disable methods for selected app…' {$row=Get-SelectedInventoryRow;Start-ExperimentalPackageTrial -Package $row.Package} $null $true -Applicable {Test-DwellSelectedTrial}),
    (New-TidyMenuItem 'Choose unused features…' {Show-FeatureChoices} $featureChoices $true),
    (New-TidyMenuItem 'Find or identify an app…' {Show-RequestedApps} $null $true),
    (New-TidyMenuItem 'Install missing requested apps…' {Run-Task {Start-RequestedAppSetup} 'Reviewing requested apps'} $null $true),
    $null,
    (New-TidyMenuItem 'Copy selected package' {$row=Get-SelectedInventoryRow;if ($null -ne $row) {[Windows.Forms.Clipboard]::SetText($row.Package)}} $copyPackage -Applicable {$copyPackage.Enabled}),
    $null,
    (New-TidyMenuItem 'Recheck previously refused apps' {Run-Task {Assert-CurrentScan;Show-Scan (Get-DeviceScan -RetryPackageRefusals);Write-TidyLog 'Refusals can be reviewed again for this scan. No app changed.'}} $retryRefused $true -Applicable {($null -ne $script:Scan -and [bool]@($script:Rows|Where-Object {$_.PSObject.Properties['KnownRefused'] -and $_.KnownRefused}|Select-Object -First 1).Count)}),
    (New-TidyMenuItem 'Save installed-app report...' {Save-InstalledAppReport} $null $true),
    (New-TidyMenuItem 'Saved app changes…' {Open-DwellSavedChanges 'Apps'} $null $true -Applicable {Test-DwellRecoveryScopeAvailable 'Apps'}),
    (New-TidyMenuItem 'Open selected app settings on TV' {$row=Get-SelectedInventoryRow;if ($appSettings.Enabled -and (Test-DwellCurrentGridRow $row)) {$package=$row.Package;Run-Task {Assert-CurrentScan;Open-InstalledAppSettings $script:Scan $package} 'Opening app settings'}} $appSettings $true -Applicable {$appSettings.Enabled})
)
$detailButtons.Controls.Clear();$detailLayout.Controls.Remove($script:Details);$detailLayout.RowStyles.Clear();$detailLayout.RowCount=1;Add-PercentRow $detailLayout 100;$detailLayout.Controls.Add($script:Details,0,0)
$actions.Controls.Clear();$apply.Text='Review selected changes...';$apply.Width=205
$appSettings.Text='App settings on TV';$appSettings.Width=185
$experimentalApps=New-Button 'Experimental methods...' 210
$script:Tips.SetToolTip($experimentalApps,'Try disable-user or disable on one reviewed app, including apps refused by the standard method. Nothing runs before a separate review.')
$experimentalApps.Add_Click({Start-ExperimentalPackageTrial})
$appSetup=New-Button 'Review apps & DNS...' 180;$appSetup.UseMnemonic=$false;$script:MaintenanceControls.Add($appSetup)
$appSetup.Add_Click({Run-Task {Review-ManualAutomaticSetup} 'Reviewing apps & DNS'})
$script:Tips.SetToolTip($appSetup,'Reviews the plan. Applying it runs once and does not change later scans.')
$actions.Controls.AddRange(@($apply,$suggest,$clear))
Set-TidyToolbarHeight $appLayout 0 48; $appLayout.RowStyles[1].Height=0;Set-TidyToolbarHeight $appLayout 3 88;Set-TidyToolbarHeight $appLayout 5 48

# The Settings page focuses on suggested changes; other feature tabs remain visible.
$setupIntro.Text='Read settings, tick the changes you want, then Review settings. TV menu checks interrupt playback; leave the remote idle.'
$setupActions.Controls.Clear();$applySetup.Text='Review settings...';$setupActions.Controls.Add($applySetup)
$tickSetup.Text='Select suggested';$tickSetup.Width=155;$clearSetup.Text='Clear ticks';$clearSetup.Width=100
Set-TidyToolbarHeight $setupLayout 1 48;Set-TidyToolbarHeight $setupLayout 5 48

# Keep the DNS status, report and recovery actions on the visible Ad blocking tab.
# DNS results are a directly selectable table; details stay available without dominating the tab.
$adButtons.Controls.Clear();$readDns.Text='Check current DNS';$readDns.Width=175
$tryDns.Text='Review & apply DNS…';$tryDns.Width=250;$installFilter.Text='Set up Local DNS…';$installFilter.Width=165;$dnsRecovery.Text='Turn off filters…';$dnsRecovery.Width=150
$testProviders.Width=145
$filterDisplay.Text='Check old display change…';$filterDisplay.Width=210
$dnsTools=New-Button 'DNS tools…' 116
Set-TidyActionMenu $dnsTools @(
    (New-TidyMenuItem 'Set up Local DNS…' {Run-Task {Start-LocalFilterSetup} 'Setting up local ad filtering'} $installFilter $true),
    (New-TidyMenuItem 'Prepare local filter mode…' {Run-Task {Start-LocalFilterMode} 'Preparing local filter mode'} $localMode $true),
    (New-TidyMenuItem 'Check old display change…' {Run-Task {Start-LocalFilterRecovery} 'Recovering interrupted filter setup'} $filterDisplay $true),
    (New-TidyMenuItem 'Copy selected encrypted hostname' {$p=Get-PublicDnsProvider (Get-SelectedDnsProviderId);[Windows.Forms.Clipboard]::SetText($p.HostName)} $tryDns)
)
$script:DnsProviderChoice.Visible=$false
$testProviders.Text='1 Test providers on PC';$testProviders.Width=180
$tryDns.Text='3 Review & apply DNS…';$tryDns.Width=220
$dnsRecovery.Text='Turn off filtering…';$dnsRecovery.Width=155
function Clear-DwellRecoveryContext {
    $script:DwellRecoveryScope='';$script:DwellRecoveryOrigin=$null;$script:DwellRecoveryEntered=$false
    $script:Backups.SelectedIndex=-1;$script:Backups.SelectedItem=$null;$script:Backups.Items.Clear()
    Update-UndoWorkspace
}
function Return-DwellRecoveryContext {
    if($script:Busy){return}
    $origin=$script:DwellRecoveryOrigin
    if($null -eq $origin){$origin=$script:StartTab}
    Clear-DwellRecoveryContext
    Select-TidyPage $origin
}
function Open-DwellSavedChanges([ValidateSet('Apps','DNS','TV')][string]$Scope) {
    if($script:Busy -or $null -eq $script:Scan){return}
    $script:DwellRecoveryScope=$Scope
    $script:DwellRecoveryOrigin=switch($Scope){'Apps'{$appsTab};'DNS'{$script:AdBlockTab};'TV'{$script:TvToolsTab}}
    $undoHeading.Text=switch($Scope){'Apps'{'Saved app changes'};'DNS'{'Saved DNS changes'};'TV'{'Saved TV changes'}}
    $recoveryBack.Text=switch($Scope){'Apps'{'Back to Apps'};'DNS'{'Back to Ad blocking'};'TV'{'Back to TV settings'}}
    # Reload only current-TV records that exactly belong to this recovery task.
    # Clear the previous selection BEFORE displaying anything; even a combined
    # record previously selected elsewhere can never be armed by the DNS route.
    $script:Backups.SelectedIndex=-1;$script:Backups.SelectedItem=$null
    Reload-Records
    if($Scope -ceq 'DNS' -and $script:Backups.Items.Count){$script:Backups.SelectedItem=$script:Backups.Items[0]}
    Update-UndoWorkspace
    $script:TaskPage=$undoTab;$script:UIHadProblem=$false
    $script:StatusMessage=if($Scope -ceq 'DNS' -and $null -ne $script:Backups.SelectedItem){'Saved DNS-only record selected. Review before confirming.'}elseif($Scope -ceq 'DNS'){'No matching DNS-only record. Turn off filtering is separate.'}else{'Review a matching saved change before confirming.'}
    Select-TidyPage $undoTab
    Update-TaskIndicator
}
function Find-DwellDnsRestoreRecord {Open-DwellSavedChanges 'DNS'}
function Test-DwellRetainedRestoreAvailable {
    if($null -eq $script:Scan){return $false}
    try{
        foreach($receipt in @(Get-RetainedOwnReceipts $script:Scan.Identity (Join-Path $script:DataRoot 'Retained-removal-receipts'))){
            $p=[string]$receipt.Record.Before.Package
            if(@($script:Scan.Rows|Where-Object {$_.Package -ceq $p -and (Test-DwellInstalledForUser $_)}).Count -eq 0){return $true}
        }
    }catch{}
    return $false
}
$dnsSavedRestore=New-Button 'Find saved DNS restore' 176
$dnsSavedRestore.Add_Click({Find-DwellDnsRestoreRecord})
$script:MaintenanceControls.Add($dnsSavedRestore)
$adButtons.WrapContents=$true;$adButtons.Controls.Add($testProviders)
$dnsCommitActions=New-Flow;$dnsCommitActions.WrapContents=$true
$dnsCommitActions.Controls.AddRange(@($tryDns,$readDns,$dnsRecovery,$dnsSavedRestore,$dnsTools))
$script:DwellDnsResultTitle=New-Text '2 Choose a provider with Available results.'
$script:DwellDnsResultTitle.AutoSize=$false;$script:DwellDnsResultTitle.Dock='Fill';$script:DwellDnsResultTitle.Font=New-Object Drawing.Font($script:Form.Font,[Drawing.FontStyle]::Bold)
$script:DwellDnsGrid=New-Object Windows.Forms.DataGridView
$script:DwellDnsGrid.Dock='Fill';$script:DwellDnsGrid.ReadOnly=$true;$script:DwellDnsGrid.MultiSelect=$false;$script:DwellDnsGrid.AllowUserToAddRows=$false;$script:DwellDnsGrid.AllowUserToDeleteRows=$false;$script:DwellDnsGrid.AllowUserToResizeRows=$false
$script:DwellDnsGrid.RowHeadersVisible=$false;$script:DwellDnsGrid.SelectionMode='FullRowSelect';$script:DwellDnsGrid.AutoSizeColumnsMode='Fill';$script:DwellDnsGrid.RowTemplate.Height=34;$script:DwellDnsGrid.AccessibleName='Tested DNS providers; select a row marked Available'
foreach($col in @(@('Provider','Provider',23),@('Replies','Replies',10),@('Lookup','Lookup',14),@('TLS','TLS + connect',16),@('Speed','Sample speed',17),@('State','Result',20))){
    $c=New-Object Windows.Forms.DataGridViewTextBoxColumn;$c.Name=$col[0];$c.HeaderText=$col[1];$c.FillWeight=[single]$col[2];$c.SortMode='NotSortable';$null=$script:DwellDnsGrid.Columns.Add($c)
}
Register-DwellGridDataErrors $script:DwellDnsGrid 'DNS results grid'
$script:DwellDnsGridFilling=$false;$script:DwellDnsGridKey=$null
$script:ControlsWhileBusy.Add($script:DwellDnsGrid)
$script:DwellDnsGrid.Add_SelectionChanged({
    if($script:DwellDnsGridFilling -or $script:Busy -or $null -eq $script:DwellDnsGrid.CurrentRow -or $script:DwellDnsGrid.SelectedRows.Count -eq 0){return}
    $r=$script:DwellDnsGrid.CurrentRow.Tag
    if($null -eq $r){return}
    if(-not $r.Eligible -or -not (Select-DwellTestedDns $r.Id)){$script:DnsProviderChoice.SelectedIndex=0;Update-AdBlockingStatus;$adText.Text=$r.Status+'. Choose another available result or test again.';return}
    Update-DnsProviderDetails
    Update-AdBlockingStatus
})
$adFooter.Text='Tests measure PC connectivity, not TV playback. DNS cannot guarantee YouTube ad blocking or replace VPN filtering. To revert, use Turn off filtering or Find saved DNS restore.'
$adFooter.Dock='Fill';$adFooter.AutoSize=$false;$adFooter.Margin='4,2,4,2'
$adText.Font=$script:Form.Font;$adText.Visible=$true
$adDetailsRow=New-Flow;$script:DnsShowDetails.Text='Show test / network details'
$copyTestLog=New-Button 'Copy test log' 135
$copyTestLog.Add_Click({if($null -ne $script:ProviderTestSnapshot){[Windows.Forms.Clipboard]::SetText($script:ProviderTestSnapshot.Report)}elseif($null -ne $script:LastDnsRead){[Windows.Forms.Clipboard]::SetText($script:LastDnsRead.Report)}})
$adDetailsRow.Controls.AddRange(@($script:DnsShowDetails,$copyTestLog))
$adLayout.Controls.Clear();$adLayout.RowStyles.Clear();$adLayout.RowCount=9
Add-PixelRow $adLayout 62;Add-PixelRow $adLayout 52;Add-PixelRow $adLayout 34;Add-PercentRow $adLayout 100;Add-PixelRow $adLayout 80;Add-PixelRow $adLayout 52;Add-PixelRow $adLayout 40;Add-PixelRow $adLayout 44;Add-PixelRow $adLayout 0
$adLayout.Controls.Add($script:AdBlockStatus,0,0);$adLayout.Controls.Add($adButtons,0,1);$adLayout.Controls.Add($script:DwellDnsResultTitle,0,2);$adLayout.Controls.Add($script:DwellDnsGrid,0,3)
$adLayout.Controls.Add($adText,0,4);$adLayout.Controls.Add($dnsCommitActions,0,5);$adLayout.Controls.Add($adFooter,0,6);$adLayout.Controls.Add($adDetailsRow,0,7);$adLayout.Controls.Add($script:DnsReport,0,8);$script:DnsReport.Visible=$false
$script:DnsShowDetails.Add_CheckedChanged({
    $script:DnsReport.Visible=$script:DnsShowDetails.Checked
    $adLayout.RowStyles[8].Height=if($script:DnsShowDetails.Checked){[Math]::Min([int](180*$script:UiScale),[int]($adLayout.Height*0.30))}else{0}
    if($script:ProviderSummaryShown -and $null -ne $script:ProviderTestSnapshot){$script:DnsReport.Text=$script:ProviderTestSnapshot.Report}
    elseif($null -ne $script:LastDnsRead){$script:DnsReport.Text=if($script:DnsShowDetails.Checked){$script:LastDnsRead.Details}else{$script:LastDnsRead.Report}}
})
Update-DnsProviderDetails


# Main launcher controls never need a private APK, a default-home change or an accessibility service.
$script:HomeSetupTab.Text='Launcher'
$homeButtons.Controls.Clear()
$simpleApps=New-Button 'Open Dwell' 164
$stock=New-Button 'Amazon Home' 150
$settingsNow=New-Button 'Fire TV Settings' 155
$restoreStock=New-Button 'Restore Home...' 156
$projectMenu=New-Button 'Launcher tools…' 183
$helperHome=New-Button 'Home on Fire options…' 198
$helperHome.Add_Click({Show-HomeOnFireOptions})
foreach ($control in @($simpleApps,$stock,$settingsNow,$restoreStock,$projectMenu,$helperHome)) {$script:MaintenanceControls.Add($control)}
$simpleApps.Add_Click({Run-Task {Start-TidyApps} 'Opening Dwell'})
$stock.Add_Click({Run-Task {Assert-CurrentScan;$m=Open-StockFireHome $script:Scan.Identity;$script:HomeStatus.Text=$m;$script:TaskOutcome=$m} 'Opening Amazon Home'})
$settingsNow.Add_Click({Run-Task {Assert-CurrentScan;Open-FireTVSettings $script:Scan.Identity;$script:TaskOutcome='Fire TV Settings opened.'} 'Opening Fire TV Settings'})
$restoreStock.Add_Click({Run-Task {
    try {Start-DwellRestoreHome}
    catch {
        if (-not $script:CancelRequested) {
            $script:HomeStatus.Text='Amazon Home is unconfirmed. In Projectivy settings, turn off General > Override current launcher and check Power > Autostart on boot. If Home on Fire is active, turn it off in that app.'
        }
        throw
    }
} 'Restoring the Home button'})
Set-TidyActionMenu $projectMenu @(
    (New-TidyMenuItem 'Show installed launchers' {Show-DwellLauncherInventory} $null $true -Applicable {Test-DwellHasOtherLaunchers $script:Scan}),
    (New-TidyMenuItem 'Open Amazon Home once' {Run-Task {Assert-CurrentScan;$m=Open-StockFireHome $script:Scan.Identity;$script:HomeStatus.Text=$m;$script:TaskOutcome=$m} 'Opening Amazon Home'} $null $true),
    (New-TidyMenuItem 'Open Fire TV Settings' {Run-Task {Assert-CurrentScan;Open-FireTVSettings $script:Scan.Identity;$script:TaskOutcome='Fire TV Settings opened.'} 'Opening Fire TV Settings'} $null $true),
    $null,
    (New-TidyMenuItem 'Turn off Projectivy Home on TV…' {Run-Task {Review-HomeSetup $true}} $null $true -Applicable {Test-DwellHasOpenablePackage $script:Scan 'com.spocky.projengmenu'}),
    (New-TidyMenuItem 'Open installed Projectivy' {Run-Task {Assert-CurrentScan;Open-KnownHomeApp 'com.spocky.projengmenu'} 'Opening installed Projectivy'} $null $true -Applicable {Test-DwellHasOpenablePackage $script:Scan 'com.spocky.projengmenu'}),
    (New-TidyMenuItem 'Read Projectivy status' {Run-Task {Assert-CurrentScan;$script:HomeStatus.Text=Get-ProjectivyHomeReport}} $null $true -Applicable {Test-DwellHasInstalledPackage $script:Scan 'com.spocky.projengmenu'}),
    (New-TidyMenuItem 'Open installed Home on Fire' {Run-Task {Assert-CurrentScan;Open-KnownHomeApp 'io.github.toolicious.homeonfire';$script:TaskOutcome='Open its settings on TV to turn its redirect off.'} 'Opening installed Home on Fire'} $null $true -Applicable {Test-DwellHasOpenablePackage $script:Scan 'io.github.toolicious.homeonfire'})
)
function Show-DwellLauncherInventory {
    if($script:Busy -or -not (Test-DwellHasOtherLaunchers $script:Scan)){return}
    Update-DwellInventoryScopeChoices
    $script:DwellFilterBatch=$true
    try{$script:Search.Text='';$script:Filter.SelectedItem='Launchers'}finally{$script:DwellFilterBatch=$false}
    Show-Rows
    Select-TidyPage $appsTab
}

$homeButtons.WrapContents=$true
$homeHelp.Text='Home & startup    |    Set up Home checks what this TV supports. Choose the Home app yourself on the TV, then verify the Home button. Restore is always available when connected.'
$homeHelp.TabStop=$false;$homeButtons.TabIndex=0;$homeHelp.TabIndex=1
$homeButtons.Controls.AddRange(@($simpleApps,$stock,$settingsNow,$restoreStock,$projectMenu))
$remote.Controls.Clear()
Set-TidyToolbarHeight $homeLayout 0 70;Set-TidyToolbarHeight $homeLayout 1 94;Set-TidyToolbarHeight $homeLayout 3 1
function Start-TidyApps {
    Assert-CurrentScan
    $fresh=$script:Scan;$id=$fresh.Identity
    if ($id.SDK -lt 22) {throw 'Dwell needs Android-based Fire OS with Android API 22 or later.'}
    $def=Get-LauncherDefinition 'tidy-apps'
    $state=Get-TidyAppsInstallState $id
    if ($script:CancelRequested) {return}
    if ($state.State -cne 'Current') {
        $upgrade=($state.State -ceq 'Upgrade')
        $prior=if ($upgrade) {[string]$state.Version} else {''}
        $apk=Get-PinnedApk 'tidy-apps' ''
        if ($upgrade) {
            if (-not (Confirm-Plan 'Update Dwell on your TV?' "Updates the installed version $prior to Dwell $($def.Version) in place. Your app visibility choices remain. Android checks the app signature. Nothing is uninstalled or reset, and your Home button stays unchanged." 'Update Dwell')) {return}
        } else {
            if (-not (Confirm-Plan 'Add Dwell to your TV?' 'Installs the bundled app drawer. It does not replace Amazon Home, turn on accessibility or uninstall anything. You can remove it later in Fire TV Settings.' 'Install Dwell')) {return}
        }
        Assert-ExpectedDeviceIdentity $id
        $ok=$false
        try {$null=Install-KnownLauncher $fresh 'tidy-apps' $apk (Join-Path $script:DataRoot 'Install-receipts') -UpgradeTidyApps:$upgrade -ExpectedTidyAppsVersion $prior;$ok=$true}
        finally {$script:LastChange=[DateTime]::UtcNow;$refreshed=Refresh-AfterDeviceChange $id 'Dwell'}
        if (-not $ok -or -not $refreshed -or $script:CancelRequested) {return}
    }
    Assert-ExpectedDeviceIdentity $id
    if ((Get-TidyAppsInstallState $id).State -cne 'Current') {throw ('Dwell '+$def.Version+' is not verified on this TV. No app was opened.')}
    if ($script:CancelRequested) {return}
    Open-KnownHomeApp $def.Package
    $script:HomeStatus.Text='Dwell requested. Manage apps on the TV changes which cards appear.'
}
Update-MaintenanceStatus

# Undo keeps its review, with file management moved off the main row.
$undoButtons.Controls.Clear();$restore.Text='Review restore...';$restore.Width=180;$restore.AccessibleName='Review restoring the selected record on the current TV'
$script:Backups.AccessibleName='Undo records, current TV first'
$undoExplanation.Text='Undo reviews restoring recorded app states and settings on the same TV and firmware; Fire OS may refuse. Deleted app data, new installations and resets cannot be restored by ordinary Undo. Preinstalled app receipts have a separate reviewed restore.'
$undoMenu=New-Button 'Record options' 155
$recoveryBack=New-Button 'Back' 165
$recoveryBack.Add_Click({Return-DwellRecoveryContext})
$undoButtons.Controls.AddRange(@($recoveryBack,$restore,$undoMenu))
# A contextual page has one task title and one Back action, not a main Restore tab.
$undoLayout.Controls.Clear();$undoLayout.RowStyles.Clear();$undoLayout.RowCount=4
Add-PixelRow $undoLayout 34;Add-PixelRow $undoLayout 82;Add-PercentRow $undoLayout 100;Add-PixelRow $undoLayout 50
$undoHeading=New-Text 'Saved changes';$undoHeading.Font=New-Object Drawing.Font('Segoe UI Semibold',13);$undoHeading.Dock='Fill'
$undoLayout.Controls.Add($undoHeading,0,0);$undoLayout.Controls.Add($undoExplanation,0,1);$undoLayout.Controls.Add($script:Backups,0,2);$undoLayout.Controls.Add($undoButtons,0,3)
Set-TidyActionMenu $undoMenu @(
    (New-TidyMenuItem 'Refresh saved records' {Reload-Records}),
    (New-TidyMenuItem 'Open saved change file…' {Choose-UndoRecord}),
    (New-TidyMenuItem 'Check selected record now' {Run-Task {if(-not (Test-DwellRecoveryEntry $script:Backups.SelectedItem $script:DwellRecoveryScope)){throw 'Choose a matching saved record first.'};Write-TidyLog (Get-RecordVerification $script:Backups.SelectedItem.Path);$script:TaskOutcome='Report available in Activity.'} 'Checking saved changes'} $null $true -Applicable {Test-DwellRecoveryEntry $script:Backups.SelectedItem $script:DwellRecoveryScope}),
    (New-TidyMenuItem 'Open saved records folder' {$null=[IO.Directory]::CreateDirectory($script:BackupRoot);Open-LocalFile $script:BackupRoot})
)
Set-TidyToolbarHeight $undoLayout 3 48

# All messages, errors and recorded ADB results share this one copyable box.
$script:Activity.WordWrap=$false;$script:Activity.ScrollBars='Both';$script:Activity.MaxLength=1000000
$activityButtons.Controls.Clear()
$copyActivity=New-Button 'Copy diagnostics' 170;$clearActivity=New-Button 'Clear activity' 145
$saveLog.Text='Save detailed local log...';$saveLog.Width=195
$activityButtons.Controls.AddRange(@($copyActivity,$saveLog,$clearActivity))
$copyActivity.Add_Click({Copy-TidyDiagnostics});$clearActivity.Add_Click({Clear-TidyActivity})
$script:ControlsWhileBusy.Remove($copyActivity) | Out-Null
$script:Stop.Text='Stop';$script:Stop.Width=105;$script:Stop.Visible=$false
$activityButton=New-Button 'Activity...' 105;$activityButton.Add_Click({Select-TidyPage $logTab})
$taskLayout.ColumnCount=4;$taskLayout.ColumnStyles[2].Width=116
$null=$taskLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Absolute,0)))
$taskLayout.Controls.Remove($script:Stop);$taskLayout.Controls.Add($activityButton,2,0);$taskLayout.Controls.Add($script:Stop,3,0)
$script:Form.MinimumSize=New-Object Drawing.Size(920,650)
Set-TidyTheme $script:Form
Set-PrimaryAction $network;Set-PrimaryAction $readDns;Set-PrimaryAction $apply;Set-PrimaryAction $applySetup;Set-PrimaryAction $restore
# Programmatic actions remain direct functions. Detached controls are never invoked
# via PerformClick, which ignores buttons without a visible, selectable parent.


$script:Tips.SetToolTip($script:Stop,'Stop after the current ADB command finishes and its result is recorded.')

$script:Tips.SetToolTip($network,'Read the selected TV and show the proposed setup. No app or DNS changes are sent.')
$script:Tips.SetToolTip($findTVs,'Show addresses responding on this network. Nothing is applied to a TV.')

$script:Tips.SetToolTip($tryDns,'Review switching the selected TV to this provider. Requires Android API 28 or newer and no connected or unconfirmed VPN.')

function Show-ExperimentalPackagePicker($Scan,[string]$Package='') {
    $candidates=@(Get-ExperimentalPackageCandidates $Scan | Where-Object {-not $Package -or $_.Package -ceq $Package})
    if (-not $candidates.Count) {Show-Problem 'No reviewed, active apps are eligible for a trial in this scan. Protected and unreadable apps stay excluded.';return $null}
    $dialog=New-DwellDialog
    $dialog.Text='Experimental app methods';$dialog.Size=New-Object Drawing.Size(850,540);$dialog.MinimumSize=New-Object Drawing.Size(680,440);$dialog.StartPosition='CenterParent';$dialog.Font=$script:Form.Font;$dialog.AutoScaleMode='Dpi'
    $panel=New-Object Windows.Forms.TableLayoutPanel;$panel.Dock='Fill';$panel.Padding='12,10,12,10';$panel.ColumnCount=1;$panel.RowCount=5
    Add-PixelRow $panel 30;Add-PixelRow $panel 48;Add-PixelRow $panel 48;Add-PercentRow $panel 100;Add-PixelRow $panel 48;$dialog.Controls.Add($panel)
    $panel.Controls.Add((New-Text 'Choose one app and one method. Nothing runs until the next review.'),0,0)
    $apps=New-Object DwellComboBox;$apps.DropDownStyle='DropDownList';$apps.DisplayMember='Label';$apps.Dock='Fill';$apps.DropDownWidth=760
    $selected=Get-SelectedInventoryRow;$selectedIndex=0
    foreach ($row in $candidates) {
        $suffix=if ($row.KnownRefused) {' | standard method previously refused'} else {''}
        $index=$apps.Items.Add([pscustomobject]@{Package=$row.Package;Label=($row.Label+' ['+$row.Package+']'+$suffix)})
        if ($null -ne $selected -and $selected.Package -ceq $row.Package) {$selectedIndex=$index}
    }
    $apps.SelectedIndex=$selectedIndex;$panel.Controls.Add($apps,0,1)
    $methods=New-Object DwellComboBox;$methods.DropDownStyle='DropDownList';$methods.DisplayMember='Label';$methods.Dock='Fill'
    foreach ($method in @(Get-ExperimentalPackageMethods)) {$null=$methods.Items.Add($method)}
    $methods.SelectedIndex=0;$panel.Controls.Add($methods,0,2)
    $notes=New-Reader ("These are optional tests of disable-user and disable. Fire OS can refuse both. A refusal does not trigger a different command.`r`n`r`nThis list includes apps refused by the standard method, even when Hide unavailable is ticked. Protected Home, input, network and system components remain excluded.`r`n`r`nA new scan checks your choice. The next review shows the exact command and the Undo command before anything runs. Normal cleanup ticks clear when that scan is shown.`r`n`r`nOn older firmware, Undo may turn an app explicitly ON rather than restore its DEFAULT flag. The review states which applies. Undo can also be refused by firmware.")
    $panel.Controls.Add($notes,0,3)
    $buttons=New-Flow;$review=New-Button 'Review this trial...' 185;$review.DialogResult='OK';$cancel=New-Button 'Cancel' 100;$cancel.DialogResult='Cancel';$buttons.Controls.AddRange(@($review,$cancel));$panel.Controls.Add($buttons,0,4)
    $dialog.AcceptButton=$cancel;$dialog.CancelButton=$cancel;$dialog.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender});Set-TidyTheme $dialog
    try {
        if ($dialog.ShowDialog($script:Form) -ne 'OK') {return $null}
        return [pscustomobject]@{Package=[string]$apps.SelectedItem.Package;Method=[string]$methods.SelectedItem.Id}
    } finally {
        $null=$script:ControlsWhileBusy.Remove($review);$null=$script:ControlsWhileBusy.Remove($cancel)
        $dialog.Dispose()
    }
}
function Start-ExperimentalPackageTrial([string]$Package='') {
    if ($script:Busy -or $null -eq $script:Scan) {return}
    $pick=Show-ExperimentalPackagePicker $script:Scan $Package
    if ($null -eq $pick) {return}
    $expected=$script:Scan.Identity
    Run-Task {
        Assert-ExpectedDeviceIdentity $expected
        $fresh=Get-DeviceScan
        if ($fresh.Identity.Id -cne $expected.Id -or $fresh.Identity.Fingerprint -cne $expected.Fingerprint) {throw 'The TV changed before this experimental review.'}
        Show-Scan $fresh
        Write-TidyLog ('Preparing experimental review: '+$pick.Package+' | '+$pick.Method+'. No app has changed.')
        $op=New-ExperimentalPackagePlan $fresh $pick.Package $pick.Method
        if (-not (Confirm-Plan 'Review one experimental app trial' (Format-ExperimentalPackageReview $fresh $op) 'Try this one method')) {return}
        $path=$null
        try {$path=Invoke-ExperimentalPackagePlan $fresh $op $script:BackupRoot}
        catch {
            $script:Scan=$null;foreach ($row in $script:Rows) {$row.Checked=$false};Show-Rows
            $script:DeviceInfo.Text='Experimental trial stopped. Read Activity and Undo, then connect and scan.';throw
        } finally {$script:LastChange=[DateTime]::UtcNow}
        $null=Refresh-AfterDeviceChange $fresh.Identity 'Experimental trial'
        $result=Read-UndoJournal $path;Write-TidyLog (Format-RunSummary $result)
        $script:TaskOutcome='Read the result in Activity.'
    } 'Reviewing one experimental app trial'
}

# Task workspace: one wordmark, a compact route bar, and secondary tools.
$script:StartTab.Text='Setup';$undoTab.Text='Saved changes';$script:WindowsSetupTab.Text='PC setup'
$tabs.TabPages.Clear()
$script:MainPages=@($script:StartTab,$appsTab,$script:HomeSetupTab,$script:AdBlockTab,$undoTab,$script:WindowsSetupTab,$logTab)
Initialize-TidyNavigation $tabs $script:MainPages
$tabs.Appearance='FlatButtons';$tabs.SizeMode='Fixed';$tabs.ItemSize=New-Object Drawing.Size(1,1)
$tabs.TabStop=$false;$tabs.Margin='0,0,0,0';$tabs.Multiline=$false
$layout.Padding='12,4,12,0'
$heading.Text='Dwell';$heading.Font=New-Object Drawing.Font('Segoe UI Semibold',21,[Drawing.FontStyle]::Regular)
$heading.Margin='5,7,20,0';$headingBar.Controls.Clear()
if ($script:Packaged -and $null -ne $script:ManagerBrandImage) {
    # Directly display same artwork from its dedicated bitmap resource, independently of HICON rendering.
    $brand=New-Object Windows.Forms.PictureBox
    $brand.Image=[Drawing.Bitmap]::new($script:ManagerBrandImage);$brand.SizeMode='Zoom'
    $brand.Size=New-Object Drawing.Size(26,26);$brand.Margin='3,13,0,0';$brand.TabStop=$false
    $brand.AccessibleRole='Graphic';$brand.AccessibleName='Dwell Manager'
    $heading.Margin='4,7,4,0';$headingBar.Controls.Add($brand)
    $script:DwellBrandBitmap=$brand.Image;$script:DwellBrandControl=$brand
}
$headingBar.Controls.Add($heading);$headingBar.WrapContents=$true
$headingBar.AutoScroll=$true
$connection.Controls.Clear();$connection.WrapContents=$true
$script:Address.Width=270;$findTVs.Width=108;$findTVs.Text='Find TVs';$network.Width=158
$script:Address.AccessibleName='TV address or responding device';$script:Address.TabIndex=0
$script:BusyAddress=New-Text '';$script:BusyAddress.AutoSize=$false;$script:BusyAddress.Visible=$false;$script:BusyAddress.TabStop=$false;$script:BusyAddress.Width=$script:Address.Width;$script:BusyAddress.Height=$script:Address.Height;$script:BusyAddress.Margin=$script:Address.Margin;$script:BusyAddress.Padding='7,0,7,0';$script:BusyAddress.TextAlign='MiddleLeft';$script:BusyAddress.AccessibleName='Selected TV address while task is running'
$connection.Controls.AddRange(@($script:Address,$script:BusyAddress,$findTVs,$network))
$script:DeviceInfo.Margin='7,2,4,3'
$layout.Controls.Remove($connection);$layout.Controls.Remove($script:DeviceInfo)
$layout.RowStyles[0].Height=52;$layout.RowStyles[1].Height=0;$layout.RowStyles[2].Height=0;$layout.RowStyles[3].Height=0
$script:ConnectionBadge.Visible=$false
$script:NavButtons=@{};$script:DwellNavImages=@()
$script:DwellNavRegular=New-Object Drawing.Font($script:Form.Font,[Drawing.FontStyle]::Regular)
$script:DwellNavBold=New-Object Drawing.Font($script:Form.Font,[Drawing.FontStyle]::Bold)
$destinations=@(@('Overview','Connect',$script:StartTab,96),@('Apps','Apps',$appsTab,80),@('Launcher','Launcher',$script:HomeSetupTab,99),@('Ad blocking','Ad blocking',$script:AdBlockTab,112))
foreach($destination in $destinations){
    $nav=New-Button ([string]$destination[1]) ([int]$destination[3])
    # Read-only navigation stays usable while discovery is busy; all write controls retain their gates.
    $script:ControlsWhileBusy.Remove($nav)|Out-Null
    $nav.Margin='3,5,3,4';$nav.Tag=$destination[2];$nav.AccessibleName=[string]$destination[1]
    $nav.Add_Click({param($sender,$event) $script:DwellPendingTask='';Select-TidyPage $sender.Tag})
    $script:NavButtons[[string]$destination[0]]=$nav;$headingBar.Controls.Add($nav)
}
$moreTools=New-Button 'Tools…' 90
Set-TidyActionMenu $moreTools @(
    (New-TidyMenuItem 'TV settings' {Select-TidyPage $script:TvToolsTab} $null $true),
    (New-TidyMenuItem 'PC setup' {Select-TidyPage $script:WindowsSetupTab}),
    (New-TidyMenuItem 'Activity and diagnostics' {Select-TidyPage $logTab})
)
$headingBar.Controls.Add($moreTools)
$taskTvBadge=New-Text 'Not connected';$taskTvBadge.Margin='12,12,4,0';$taskTvBadge.Visible=$false;$headingBar.Controls.Add($taskTvBadge)
$activityButton.Visible=$false;$taskLayout.ColumnStyles[2].Width=0
function Update-DwellSidebar {
    # Kept as the page-change hook; navigation now occupies the compact top bar.
    if($null -eq $tabs.SelectedTab){return}
    foreach($nav in @($script:NavButtons.Values)+@($moreTools)){
        $contextPage=if($tabs.SelectedTab -eq $undoTab){$script:DwellRecoveryOrigin}else{$tabs.SelectedTab}
        $selected=if($nav -eq $moreTools){$contextPage -in @($script:TvToolsTab,$script:WindowsSetupTab,$logTab)}else{[object]::ReferenceEquals($nav.Tag,$contextPage)}
        if(-not [Windows.Forms.SystemInformation]::HighContrast){
            $nav.BackColor=if($selected){[DwellPalette]::Selected}else{[DwellPalette]::Surface}
            $nav.ForeColor=if($selected){[DwellPalette]::AccentInk}else{[DwellPalette]::Ink}
            $nav.FlatAppearance.BorderSize=if($selected){1}else{0};$nav.FlatAppearance.BorderColor=[DwellPalette]::Border
        }
        $nav.Font=if($selected){$script:DwellNavBold}else{$script:DwellNavRegular}
    }
}
# Hide the internal recovery route from both primary navigation and accidental keyboard cycling.
$tabs.Add_Selecting({param($sender,$event) if($event.TabPage -eq $undoTab -and $script:DwellRecoveryScope -cnotin @('Apps','DNS','TV')){$event.Cancel=$true}})
$tabs.Add_SelectedIndexChanged({
    if($tabs.SelectedTab -eq $undoTab){$script:DwellRecoveryEntered=$true}
    elseif($script:DwellRecoveryEntered){Clear-DwellRecoveryContext}
    if($tabs.SelectedTab -eq $appsTab -and (Get-Variable reviewUninstall -Scope Script -ErrorAction SilentlyContinue)){Update-DwellDirectReviewButtons}
    Update-DwellSidebar;if(Get-Variable taskConnectionTable -Scope Script -ErrorAction SilentlyContinue){Update-StartWorkspace};if(Get-Variable TaskStatus -Scope Script -ErrorAction SilentlyContinue){Update-TaskIndicator};Queue-DwellResponsiveForm $script:Form
})
# Direct app actions, never immediate changes. Select-all is limited to shown,
# eligible rows; user can select the uninstall-candidate filter for hidden apps.
$script:Grid.RowTemplate.Height=44;$script:Grid.RowTemplate.MinimumHeight=44
$script:Grid.Columns['State'].HeaderText='Current';$script:Grid.Columns['Decision'].HeaderText='Selection';$script:Grid.Columns['Tick'].HeaderText='Select'
$script:Grid.Columns['Tick'].Width=60;$script:Grid.Columns['HideAction'].HeaderText='Disable on TV';$script:Grid.Columns['HideAction'].Width=132
$script:Grid.Columns['RemoveAction'].HeaderText='Uninstall for user';$script:Grid.Columns['RemoveAction'].Width=150
$filters.WrapContents=$true;$filters.AutoScroll=$true
$filters.Controls.Clear();$script:Search.Width=125;$script:Filter.Width=130;$script:Filter.DropDownWidth=270;$appOptions.Width=74;$appOptions.Text='Filters…'
$clearSearch.Text='Clear';$clearSearch.Width=55;$showAllApps.Width=94;$appMenu.Width=94
$script:DwellDetailsExpanded=$false
function Toggle-DwellAppDetails {
    if($script:Busy){return}
    $script:DwellDetailsExpanded=-not $script:DwellDetailsExpanded
    $script:Details.Visible=$script:DwellDetailsExpanded
    Update-DwellAppDetailsSizing
    Queue-DwellResponsiveForm $script:Form
}
$refreshScan.Text='Refresh';$refreshScan.Width=72;$refreshScan.AccessibleName='Refresh installed apps'
$filters.Controls.AddRange(@((New-Text 'Search'),$script:Search,$script:Filter,$clearSearch,$showAllApps,$refreshScan,$appOptions,$appMenu))
$script:Tips.SetToolTip($script:Search,'Search apps by name, package, state or category within the current filters. Selections outside this search remain selected.')
$script:Tips.SetToolTip($appMenu,'App details, requested apps and advanced tools for the selected TV.')
$script:Filter.AccessibleName='Filter apps by verified TV state or action eligibility'
$script:Tips.SetToolTip($script:ActionMode,'Choose the actual TV package action. Review or clear selected apps before changing action. Local Hide from Home is separate in the TV launcher.')
$apply.Width=220;$suggest.Width=138;$clear.Width=92;$tickVisible.Width=145;$tickVisible.Text='Select eligible';$clear.Text='Clear selection';$suggest.Text='Add suggested'
$actions.Controls.Clear();$actions.WrapContents=$true
$completeReview.Text='Requested apps…';$completeReview.Width=145
$installRequested=New-Button 'Install / restore apps…' 168;$installRequested.Enabled=$false
$installRequested.Add_Click({Run-Task {Start-RequestedAppSetup} 'Reviewing requested apps'});$script:MaintenanceControls.Add($installRequested)
$script:ActionMode.AccessibleName='TV package action';$script:ActionMode.Width=218;$script:ActionMode.DropDownWidth=290
# Stage actions next to search, before the table. One review action at the bottom.
$modeBar.Controls.Clear()
$modeBar.WrapContents=$true;$modeBar.Visible=$true
$appSortLabel=New-Text 'Sort';$appSortLabel.Visible=$false
$script:ActionMode.Visible=$false # internal legacy action state only
$modeBar.Controls.AddRange(@($tickVisible,$clear,$suggest,$appSortLabel,$script:SortApps,$script:HideOff,$script:HideUnavailable))
$modeBar.SetFlowBreak($suggest,$false)
Update-AppOptionsView
$retainedAppsMenu=New-Button 'Preinstalled apps…' 160
Set-TidyActionMenu $retainedAppsMenu @(
    (New-TidyMenuItem 'Check optional preinstalled removal…' {Start-RetainedOptionalRemoval} $null $true -Applicable {(Test-DwellRetainedRemovalAvailable) -and -not @(Get-DwellSelectedPreinstalledCandidates).Count}),
    (New-TidyMenuItem 'Saved removal reminders…' {Show-DwellKeepRemovedList} $null $true -Applicable {($null -ne $script:Scan -and (Get-DwellKeepRemoved $script:Scan.Identity $script:DataRoot).Count -gt 0)}),
    (New-TidyMenuItem 'Restore removed preinstalled app…' {Start-RetainedOptionalRestore} $null $true -Applicable {Test-DwellRetainedRestoreAvailable})
)
$script:Tips.SetToolTip($retainedAppsMenu,'Review eligible optional preinstalled apps separately from ordinary uninstall. Keep removed only remembers confirmed removals.')
$retainedAppsMenu.Enabled=$false
$reviewUninstall=New-Button 'Uninstall app…' 208
$reviewUninstall.AccessibleName='Review uninstall selected apps'
$reviewUninstall.Enabled=$false
$reviewUninstall.Add_Click({Start-DwellDirectReview 'Uninstall user apps'})
$script:ControlsWhileBusy.Add($reviewUninstall)
$apply.AccessibleName='Review disable selected apps'
$reviewPreinstalled=New-Button 'Check selected preinstalled removal…' 246
$reviewPreinstalled.Visible=$false;$reviewPreinstalled.Enabled=$false
$reviewPreinstalled.Add_Click({Start-DwellSelectedPreinstalledReview})
$script:ControlsWhileBusy.Add($reviewPreinstalled)
$actions.Controls.AddRange(@($apply,$reviewUninstall,$reviewPreinstalled,$retainedAppsMenu))
$showTicked.Text='Show selected apps';$showTicked.Width=148
$script:Tips.SetToolTip($showTicked,'Show selected apps in the table. Does not open a confirmation or change the TV.')
$apply.Width=250
$appLayout.RowStyles[1].Height=48
# One unobtrusive distinct effect note, no system actions offered for protected-only rows.
$appEffectHint=New-Text ''; $appEffectHint.AutoSize=$false;$appEffectHint.Dock='Fill';$appEffectHint.Margin='4,0,4,4';$appEffectHint.AccessibleName='Selected TV action and restoration consequence'
$detailLayout.RowStyles.Clear();$detailLayout.RowCount=2;Add-PixelRow $detailLayout 0;Add-PercentRow $detailLayout 100;$detailLayout.Controls.Add($appEffectHint,0,1)
$script:Details.Visible=$false
$script:Count.Margin='4,4,4,4'
$script:Details.Margin='0,4,0,4'
$script:Details.Font=New-Object Drawing.Font('Segoe UI',9)
$appLayout.RowStyles[3].Height=46;$appLayout.RowStyles[5].Height=48
$script:Count.Dock='Fill';$script:Count.AutoSize=$false
$script:Count.Font=New-Object Drawing.Font($script:Form.Font,[Drawing.FontStyle]::Bold)
# Keep choices discoverable without exposing a long stack of filters by default.

# Setup is progressive: connection first, two connected task cards, no empty app/DNS tables.
$startLayout.Controls.Clear();$startLayout.RowStyles.Clear();$startLayout.RowCount=4;$startLayout.Padding='12,6,12,8';$startLayout.AutoScroll=$true
Add-PixelRow $startLayout 40;Add-PixelRow $startLayout 118;Add-PixelRow $startLayout 0;Add-PixelRow $startLayout 0
$startTitle.Text='What would you like to do?';$startTitle.Font=New-Object Drawing.Font('Segoe UI Semibold',15)
$startTitle.Margin='4,2,8,4'
$taskChooser=New-Flow;$taskChooser.Margin='0,1,0,2'
$taskChooser.Controls.Add($startTitle);$taskChooser.SetFlowBreak($startTitle,$true)
foreach($task in @(@('Block ads','DNS',135),@('Manage apps','Apps',143),@('Install or change launcher','Launcher',228))){
    $taskButton=New-Button ([string]$task[0]) ([int]$task[2]);$taskButton.Tag=[string]$task[1]
    $taskButton.Add_Click({param($sender,$event) Select-DwellTask ([string]$sender.Tag)})
    $taskChooser.Controls.Add($taskButton)
}
$startLayout.Controls.Add($taskChooser,0,0)
$startLayout.RowStyles[0].Height=92
function New-DwellTaskCard($Rows) {
    $card=New-Object Windows.Forms.TableLayoutPanel;$card.Dock='Fill';$card.ColumnCount=1;$card.RowCount=$Rows;$card.Padding='12,8,12,8';$card.Margin='4,4,4,6';return $card
}
$taskConnectionTable=New-DwellTaskCard 5
Add-PixelRow $taskConnectionTable 28;Add-PixelRow $taskConnectionTable 44;Add-PixelRow $taskConnectionTable 30;Add-PixelRow $taskConnectionTable 0;Add-PixelRow $taskConnectionTable 0
$taskConnectHeading=New-Text 'Connect your TV';$taskConnectHeading.Font=New-Object Drawing.Font('Segoe UI Semibold',13);$taskConnectHeading.Margin='0,1,0,0';$taskConnectionTable.Controls.Add($taskConnectHeading,0,0)
$connection.Margin='0,0,0,0';$taskConnectionTable.Controls.Add($connection,0,1)
$script:DeviceInfo.Dock='Fill';$script:DeviceInfo.Margin='4,1,4,0';$taskConnectionTable.Controls.Add($script:DeviceInfo,0,2)
$script:StartState.Dock='Fill';$script:StartState.Margin='4,1,4,0';$script:StartState.Padding='0,0,0,0';$taskConnectionTable.Controls.Add($script:StartState,0,3)
$script:DwellScanPhase=New-Text '';$script:DwellScanPhase.Dock='Fill';$script:DwellScanPhase.AutoSize=$false;$script:DwellScanPhase.Visible=$false;$script:DwellScanPhase.Margin='4,4,4,0';$script:DwellScanPhase.Font=New-Object Drawing.Font('Segoe UI Semibold',11);$script:DwellScanPhase.AccessibleName='Current scan phase and elapsed time';$taskConnectionTable.Controls.Add($script:DwellScanPhase,0,4)
$startLayout.Controls.Add($taskConnectionTable,0,1)
$taskCleanupCard=New-DwellTaskCard 4
Add-PixelRow $taskCleanupCard 30;Add-PixelRow $taskCleanupCard 28;Add-PixelRow $taskCleanupCard 0;Add-PixelRow $taskCleanupCard 46
$previewHeading.Text='Recommended app cleanup';$previewHeading.Font=New-Object Drawing.Font('Segoe UI Semibold',13);$previewHeading.Margin='0,1,0,0';$taskCleanupCard.Controls.Add($previewHeading,0,0)
$taskCleanupCount=New-Text '';$taskCleanupCount.Dock='Fill';$taskCleanupCount.AutoSize=$false;$taskCleanupCount.Margin='4,1,4,0';$taskCleanupCard.Controls.Add($taskCleanupCount,0,1)
$script:DwellOverviewGrid=New-Object Windows.Forms.DataGridView
$script:DwellOverviewGrid.Dock='Fill';$script:DwellOverviewGrid.ReadOnly=$true;$script:DwellOverviewGrid.AllowUserToAddRows=$false;$script:DwellOverviewGrid.AllowUserToDeleteRows=$false
$script:DwellOverviewGrid.RowHeadersVisible=$false;$script:DwellOverviewGrid.AllowUserToResizeRows=$false;$script:DwellOverviewGrid.RowTemplate.Height=36;$script:DwellOverviewGrid.RowTemplate.MinimumHeight=36;$script:DwellOverviewGrid.AutoSizeColumnsMode='Fill';$script:DwellOverviewGrid.SelectionMode='FullRowSelect'
$overviewIcon=New-Object Windows.Forms.DataGridViewImageColumn
$overviewIcon.Name='OverviewIcon';$overviewIcon.HeaderText='';$overviewIcon.ImageLayout='Zoom';$overviewIcon.AutoSizeMode='None';$overviewIcon.Width=44
$overviewIcon.ValuesAreIcons=$false;$overviewIcon.ValueType=[Drawing.Image];$overviewIcon.DefaultCellStyle.NullValue=$null;$overviewIcon.ReadOnly=$true;$overviewIcon.SortMode='NotSortable';$null=$script:DwellOverviewGrid.Columns.Add($overviewIcon)
Register-DwellGridDataErrors $script:DwellOverviewGrid 'OverviewGrid'
foreach($spec in @(@('OverviewApp','App',33),@('OverviewCurrent','Reason',40),@('OverviewAction','TV action',27))){
    $c=New-Object Windows.Forms.DataGridViewTextBoxColumn;$c.Name=$spec[0];$c.HeaderText=$spec[1];$c.FillWeight=$spec[2];$c.SortMode='NotSortable';$null=$script:DwellOverviewGrid.Columns.Add($c)
}
$script:DwellOverviewGrid.AccessibleName='Verified proposed TV package changes; uninstall is separate from disable or legacy hiding';$script:DwellOverviewGrid.Columns['OverviewAction'].DefaultCellStyle.WrapMode='True'
$taskCleanupCard.Controls.Add($script:DwellOverviewGrid,0,2)
$script:DwellOverviewExpanded=$false
$viewAllRecommended=New-Button 'Expand list' 123
$viewAllRecommended.Add_Click({
    if($script:Busy -or $null -eq $script:DwellRecommendedPlan){return}
    $script:DwellOverviewExpanded=-not $script:DwellOverviewExpanded
    $viewAllRecommended.Text=if($script:DwellOverviewExpanded){'Compact list'}else{'Expand list'}
    Update-DwellOverviewSizing
})
$taskBrowseApps=New-Button 'Choose apps yourself' 167
$taskBrowseApps.Add_Click({Reset-DwellInventoryFilters;Select-TidyPage $appsTab})
$startApply.Text='Review recommended apps…';$startApply.Width=244;$startApply.TabIndex=3;$startApply.AccessibleName='No current verified recommendation';$startApply.AccessibleDescription='Connect and scan before reviewing TV package changes.'
$startActions.Controls.Clear();$startActions.FlowDirection='LeftToRight';$startActions.WrapContents=$true
$taskAppsDns=New-Button 'Review apps & DNS…' 165;$taskAppsDns.Add_Click({Run-Task {Review-ManualAutomaticSetup} 'Reviewing apps & DNS'})
$startActions.Controls.AddRange(@($startApply,$viewAllRecommended,$taskBrowseApps,$taskAppsDns));$startActions.Margin='0,2,0,0';$taskCleanupCard.Controls.Add($startActions,0,3)
$startLayout.Controls.Add($taskCleanupCard,0,2)
$taskLauncherCard=New-DwellTaskCard 3
Add-PixelRow $taskLauncherCard 30;Add-PixelRow $taskLauncherCard 49;Add-PixelRow $taskLauncherCard 46
$taskLauncherHeading=New-Text 'Dwell launcher';$taskLauncherHeading.Font=New-Object Drawing.Font('Segoe UI Semibold',13);$taskLauncherHeading.Margin='0,1,0,0';$taskLauncherCard.Controls.Add($taskLauncherHeading,0,0)
$taskLauncherStatus=New-Text '';$taskLauncherStatus.AutoSize=$false;$taskLauncherStatus.Dock='Fill';$taskLauncherStatus.Margin='4,1,4,0';$taskLauncherCard.Controls.Add($taskLauncherStatus,0,1)
$taskLauncherActions=New-Flow;$taskLauncherActions.Margin='0,0,0,0';$taskLauncherActions.WrapContents=$true
$taskInstallDwell=New-Button 'Install Dwell' 139;$taskInstallDwell.Add_Click({Run-Task {Start-TidyApps} 'Opening or updating Dwell'})
$taskLauncherActions.Controls.Add($taskInstallDwell);$taskLauncherCard.Controls.Add($taskLauncherActions,0,2)
$startLayout.Controls.Add($taskLauncherCard,0,3)
$taskCleanupCard.Visible=$false;$taskLauncherCard.Visible=$false
$script:DwellOverviewSizing=$false
function Get-DwellTaskGridHeight([int]$ClientHeight,[int]$Count,[int]$RowHeight,[int]$HeaderHeight,[double]$Scale=1.0) {
    if($Count -le 0){return 0}
    # Keep the launcher card in view on smaller displays. The grid itself scrolls to additional apps.
    $limit=if($ClientHeight -lt (500*$Scale)){2}elseif($ClientHeight -lt (680*$Scale)){4}else{6}
    return ($HeaderHeight+[Math]::Min($Count,$limit)*$RowHeight+8)
}
function Update-DwellOverviewSizing {
    if($startLayout.ClientSize.Height -le 0 -or $script:DwellOverviewSizing -or -not $script:Form.Visible -or $tabs.SelectedTab -ne $script:StartTab){return}
    $script:DwellOverviewSizing=$true
    try {
        $scale=[Math]::Max(1.0,$script:UiScale)
        if($taskChooser.ClientSize.Width -gt 0){$startLayout.RowStyles[0].Height=[Math]::Max([int](78*$scale),(Measure-DwellFlow $taskChooser $taskChooser.ClientSize.Width)+$taskChooser.Margin.Vertical)}
        $count=if($script:DwellOverviewGrid.Visible){$script:DwellOverviewGrid.Rows.Count}else{0}
        $gridH=Get-DwellTaskGridHeight $startLayout.ClientSize.Height $count $script:DwellOverviewGrid.RowTemplate.Height $script:DwellOverviewGrid.ColumnHeadersHeight $scale
        if($script:DwellOverviewExpanded -and $count -gt 0){$gridH=$script:DwellOverviewGrid.ColumnHeadersHeight+[Math]::Min($count,12)*$script:DwellOverviewGrid.RowTemplate.Height+8}
        $taskCleanupCard.RowStyles[2].Height=$gridH
        foreach($card in @($taskConnectionTable,$taskCleanupCard,$taskLauncherCard)){
            if(-not $card.Visible){continue}
            Update-DwellMeasuredTable $card
            # Compute actual card geometry from its measured rows and padding, including wrapping at current DPI.
            $height=[int]($card.Padding.Vertical+$card.Margin.Vertical+(@($card.RowStyles|ForEach-Object {$_.Height})|Measure-Object -Sum).Sum)
            $row=$startLayout.GetRow($card)
            if([Math]::Abs($startLayout.RowStyles[$row].Height-$height) -gt 1){$startLayout.RowStyles[$row].Height=$height}
        }
        if(-not $taskCleanupCard.Visible){$startLayout.RowStyles[2].Height=0}
        if(-not $taskLauncherCard.Visible){$startLayout.RowStyles[3].Height=0}
        $whole=[int]($startLayout.Padding.Vertical+(@($startLayout.RowStyles|ForEach-Object {$_.Height})|Measure-Object -Sum).Sum)
        $startLayout.AutoScrollMinSize=New-Object Drawing.Size(0,$whole)
    }finally{$script:DwellOverviewSizing=$false}
}
$startLayout.Add_SizeChanged({Update-DwellOverviewSizing})
function Update-DwellOverview($Scan,[string]$Preview) {
    $script:DwellOverviewGrid.Rows.Clear()
    $scope=Get-DwellRecommendedPresentation $script:DwellRecommendedPlan
    if($scope.Valid){
        foreach($entry in @($script:DwellRecommendedPlan.Items)+@($script:DwellRecommendedPlan.Unavailable)){
            $row=@($Scan.Rows | Where-Object Package -CEQ $entry.Package | Select-Object -First 1)
            $image=if($row.Count){Get-DwellCachedIcon $row[0]}else{Get-DwellFallbackIcon $entry.Label}
            $fallback=if([DwellGridCellBridge]::IsUsableImage($image)){$null}else{Get-DwellFallbackIcon ([string]$entry.Label)}
            $index=$script:DwellOverviewGrid.Rows.Add();$view=$script:DwellOverviewGrid.Rows[$index]
            $null=[DwellGridCellBridge]::SetImage($view.Cells['OverviewIcon'],$image,$fallback)
            [DwellGridCellBridge]::SetText($view.Cells['OverviewApp'],[string]$entry.Label)
            [DwellGridCellBridge]::SetText($view.Cells['OverviewCurrent'],[string]$entry.Reason)
            [DwellGridCellBridge]::SetText($view.Cells['OverviewAction'],$(if($entry.Action -ceq 'Remove for user'){$scope.RemoveAction}elseif($entry.Action -ceq 'Unavailable'){'No change available'}else{$scope.OffAction}))
            $view.Cells['OverviewApp'].ToolTipText=[string]$entry.Package;$view.Cells['OverviewCurrent'].ToolTipText=[string]$entry.Reason
            $view.Cells['OverviewAction'].ToolTipText=if($entry.Action -ceq 'Remove for user'){'Data retention requested, not guaranteed; separate retained-app receipt.'}elseif($entry.Action -ceq 'Unavailable'){'No change will be made to this app.'}else{'App data stays; review recorded state restoration in Undo.'}
        }
    }
    Update-DwellOverviewSizing
}
# Existing launcher and recovery tools are always reachable from task navigation.
function Show-HomeOnFireOptions {
    if ($script:Busy -or $null -ne $script:ToolDialog) {return}
    foreach ($item in $script:LauncherChoice.Items) {
        if ($item.Id -cne 'homeonfire') {continue}
        # Reuse the reviewed installer/open actions, without displaying unrelated launcher choices.
        $previous=$script:LauncherChoice.SelectedItem;$previousTitle=$script:LauncherTab.Text
        $previousText=$launcherText.Text
        try {
            $script:LauncherChoice.SelectedItem=$item;$script:LauncherTab.Text='Home on Fire (optional)'
            $trialBar.Visible=$false;$pick.Visible=$false;$helperSettings.Visible=$true
            $launcherText.Text="Home on Fire is a separate optional app that redirects Home. It is not a system default.`r`n`r`n1. Open TV Settings. Check that normal Accessibility service controls are available. If they are unavailable, stop. Review installation only if needed.`r`n2. Use normal TV settings to decide whether to enable its service and choose Dwell as target. Keep other redirects off; keep long-press Home escape enabled. Do not grant permissions through ADB.`r`n3. Verify Home and escape first. Only then choose whether to enable startup inside the helper and test a real restart.`r`n`r`nIf accessibility is unavailable, stop. Return to the Launcher page to verify or restore Home."
            Select-TidyPage $script:LauncherTab
        } finally {
            $trialBar.Visible=$true;$pick.Visible=$true;$helperSettings.Visible=$false;$launcherText.Text=$previousText
            $script:LauncherTab.Text=$previousTitle;$script:LauncherChoice.SelectedItem=$previous
        }
        return
    }
    Show-Problem 'The separate Home on Fire options are unavailable.'
}
function Start-DwellHomeGuide {
    Assert-CurrentScan
    $identity=$script:Scan.Identity
    $cap=Get-DwellHomeCapability $identity
    $script:LastDwellHomeCapability=$cap
    $guide=Format-DwellHomeGuide $cap
    $script:HomeStatus.Text=$guide
    $offer=Get-DwellHomeSelectionOffer $cap 'Dwell'
    if (-not $offer.CanOpen) {
        $script:TaskOutcome='Home capability read. No preference was changed.'
        return
    }
    $review=$guide+"`r`n`r`nOpen the normal system Home picker? Before you choose Dwell, turn the other Home overrides off. This button only opens a verified system settings activity; you choose and confirm on the TV."
    if (-not (Confirm-Plan 'Review Dwell Home selection' $review 'Open Home picker') -or $script:CancelRequested) {return}
    Assert-CurrentScan
    $script:HomeStatus.Text=Open-DwellHomeSelection $identity 'Dwell' $cap.PickerComponent
    $script:TaskOutcome='Check the Home choices on your TV. No preference was selected.'
}
function Start-DwellHomeButtonReview {
    Assert-CurrentScan
    $identity=$script:Scan.Identity
    $text="Check which launcher the Home button opens?`r`n`r`nDwell Manager will open Fire TV Settings on the selected TV, confirm a Settings screen, send one Home key, then read the foreground activity for at least nine seconds. Keep the remote idle until the check ends.`r`n`r`nNo app install, Home, accessibility or boot setting is changed. You can stop the observation; then no destination is claimed."
    if (-not (Confirm-Plan 'Verify Dwell Home button' $text 'Send one Home check') -or $script:CancelRequested) {return}
    Assert-CurrentScan
    $result=Test-DwellHomeButton $identity
    $script:HomeStatus.Text=Format-DwellHomeButtonResult $result
    Write-TidyLog $script:HomeStatus.Text
    $script:TaskOutcome='Home observation: '+$result.Destination
}
function Start-DwellRestoreHome {
    Assert-CurrentScan
    $identity=$script:Scan.Identity
    $cap=Get-DwellHomeCapability $identity
    $script:LastDwellHomeCapability=$cap
    if (Test-DwellHomeComponent $cap.DefaultHome) {
        $offer=Get-DwellHomeSelectionOffer $cap 'Amazon'
        $script:HomeStatus.Text=(Format-DwellHomeCapability $cap)+"`r`n`r`nChoose Amazon Home in the normal picker to restore it. No launcher is removed. Turn off Home on Fire separately if enabled."
        if (-not $offer.CanOpen) {$script:HomeStatus.Text+="`r`n"+$offer.Reason+' Open the TV system settings manually if the picker is unavailable. Do not disable or remove either launcher.';return}
        if (-not (Confirm-Plan 'Restore Amazon Home in system settings' 'Open the normal Home picker so you can select Amazon Home yourself? Dwell Manager does not change the default on your behalf. Keep both launchers installed.' 'Open Home picker') -or $script:CancelRequested) {return}
        Assert-CurrentScan
        $script:HomeStatus.Text=Open-DwellHomeSelection $identity 'Amazon' $cap.PickerComponent
        $script:TaskOutcome='Choose Amazon Home on the TV, then verify the Home button.'
        return
    }
    if ($cap.HomeOnFire -like 'Listed*' -and $cap.HomeOnFire -notlike '*master off*') {
        $script:HomeStatus.Text=(Format-DwellHomeCapability $cap)+"`r`n`r`nHome on Fire is listed. Open it on the TV and switch off its Accessibility service. Use its long-press Home escape to return to Amazon, then verify the Home button. If Projectivy still opens, use Launcher tools > Turn off Projectivy Home on TV. No service was changed automatically."
        $script:TaskOutcome='Turn off the optional redirect on the TV, then verify Home.'
        return
    }
    # Keep recovery manual; only use the existing Projectivy route when the
    # capability read reports it, not when a different launcher is present.
    if($cap.Projectivy -like 'Listed*' -or (ConvertTo-DwellActivityKey $cap.DefaultHome) -clike 'com.spocky.projengmenu/*'){Review-HomeSetup $true;return}
    $script:HomeStatus.Text=(Format-DwellHomeGuide $cap)+"`r`n`r`nNo separate launcher override was verified. Check the Home button and use Amazon Home recovery if needed. No setting changed."
    $script:TaskOutcome='Home restoration not needed or not confirmed. No setting changed.'
}
$useDwellHome=New-Button 'Set up Home & startup…' 210
$verifyDwellHome=New-Button 'Verify Home button…' 182
$useDwellHome.Add_Click({Run-Task {Start-DwellHomeGuide} 'Checking Home options'})
$verifyDwellHome.Add_Click({Run-Task {Start-DwellHomeButtonReview} 'Verifying Home button'})
foreach ($control in @($useDwellHome,$verifyDwellHome)) {$script:MaintenanceControls.Add($control)}
$homeButtons.Controls.Clear()
$homeButtons.Controls.AddRange(@($useDwellHome,$verifyDwellHome,$simpleApps,$restoreStock,$projectMenu))
Set-PrimaryAction $useDwellHome
$script:HomeStatus.Text='Connect and scan a TV, then choose Set up Home & startup to read supported Home options. No setting changes until you choose them on the TV.'
$homeHelp.Text='Set up Home & startup checks what this TV supports. Verify Home checks the result. Restore Home opens the supported system route to choose Amazon Home. Launcher tools opens stock Home once or lists installed alternatives.'
$script:Tips.SetToolTip($useDwellHome,'Read HOME capability and offer the normal user-controlled picker if available. No service or default changes automatically.')
$script:Tips.SetToolTip($verifyDwellHome,'After review, observe one Home key from Fire TV Settings for at least nine seconds.')
Update-MaintenanceStatus
# Responsive rows use actual widths. Header navigation wraps instead of clipping.
$script:DwellLayoutBusy=$false
function Update-DwellAppDetailsSizing {
    if(-not $appLayout.Visible -or $appLayout.ClientSize.Width -le 0){return}
    $scale=[Math]::Max(1.0,$script:UiScale)
    $detailH=if($script:DwellDetailsExpanded){[int](100*$scale)}else{0}
    $effectH=[Math]::Max([int](36*$scale),(Get-DwellMeasureText $appEffectHint ([Math]::Max(80,$appLayout.ClientSize.Width-24)))+$appEffectHint.Margin.Vertical)
    if($detailLayout.RowStyles[0].Height -ne $detailH){$detailLayout.RowStyles[0].Height=$detailH}
    if($appLayout.RowStyles[3].Height -ne ($detailH+$effectH+8)){ $appLayout.RowStyles[3].Height=$detailH+$effectH+8;Queue-DwellResponsiveForm $script:Form }
}
function Update-DwellShellLayout {
    if($layout.ClientSize.Width -le 0 -or -not $script:Form.Visible -or -not $script:Form.IsHandleCreated -or $script:DwellLayoutBusy){return}
    $script:DwellLayoutBusy=$true
    try {
        $scale=[Math]::Max(1.0,$script:UiScale)
        $headerHeight=[Math]::Max([int](48*$scale),(Measure-DwellFlow $headingBar $headingBar.ClientSize.Width))
        Set-TidyToolbarHeight $layout 0 $headerHeight
        Update-ConnectionToolbarLayout
        if ($filters.ClientSize.Width -gt 0){Set-TidyToolbarHeight $appLayout 0 ([Math]::Max([int](48*$scale),(Measure-DwellFlow $filters $filters.ClientSize.Width)))}
        if($modeBar.ClientSize.Width -gt 0){Set-TidyToolbarHeight $appLayout 1 ([Math]::Max([int](48*$scale),(Measure-DwellFlow $modeBar $modeBar.ClientSize.Width)))}
        if($actions.ClientSize.Width -gt 0){Set-TidyToolbarHeight $appLayout 5 ([Math]::Max([int](48*$scale),(Measure-DwellFlow $actions $actions.ClientSize.Width)))}
        Update-DwellAppDetailsSizing
        Update-DwellOverviewSizing
        Queue-DwellResponsiveForm $script:Form
    } finally {$script:DwellLayoutBusy=$false}
}
$layout.Add_SizeChanged({Update-DwellShellLayout})
$filters.Add_SizeChanged({Update-DwellShellLayout})
$script:Form.Add_Shown({Update-DwellShellLayout})
Set-TidyTheme $script:Form
if(-not [Windows.Forms.SystemInformation]::HighContrast){
    foreach($card in @($taskConnectionTable,$taskCleanupCard,$taskLauncherCard)){$card.BackColor=[DwellPalette]::Raised}
}
Update-DwellSidebar;Update-DwellOverviewSizing;Set-PrimaryAction $network;Set-PrimaryAction $startApply;Set-PrimaryAction $taskInstallDwell;Update-DwellLauncherPrimary;Update-DwellDnsPrimary;Set-PrimaryAction $restore;Set-PrimaryAction $apply
Update-DwellShellLayout
