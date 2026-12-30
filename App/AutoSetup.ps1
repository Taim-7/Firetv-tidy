# Suggested setup uses observed menu switches and reviewed Android fields.
# No guessed Amazon settings keys, fixed screen coordinates or shell snippets from the TV.
Set-StrictMode -Version 2.0
$script:SetupMenuDefinitions=@(
    [pscustomobject]@{Id='video-previews';Group='Ads and previews';Label='Turn off Home video previews';Page='Featured Content';Names=@('Allow Video Autoplay','Video Autoplay');Value='Off';Suggested=$true;Note='Stops promoted video previews. Sponsored tiles can remain.'},
    [pscustomobject]@{Id='audio-previews';Group='Ads and previews';Label='Turn off Home preview audio';Page='Featured Content';Names=@('Allow Audio Autoplay','Audio Autoplay');Value='Off';Suggested=$true;Note='Stops sound from Home previews; normal playback volume stays.'},
    [pscustomobject]@{Id='device-usage';Group='Privacy';Label='Turn off Device Usage Data';Page='Privacy Settings';Names=@('Device Usage Data');Value='Off';Suggested=$true;Note='Changes the visible Amazon privacy preference. Some choices can sync with the account.'},
    [pscustomobject]@{Id='app-usage';Group='Privacy';Label='Turn off app usage collection';Page='Privacy Settings';Names=@('Collect App Usage Data','Collect App and Over-the-Air Usage');Value='Off';Suggested=$true;Note='Uses whichever exact switch is present. This can affect usage-based recommendations.'},
    [pscustomobject]@{Id='personalised-ads';Group='Privacy';Label='Turn off interest-based advertising';Page='Privacy Settings';Names=@('Interest-based Ads','Interest-Based Ads');Value='Off';Suggested=$true;Note='Opts out of personalised advertising; does not remove all adverts.'},
    [pscustomobject]@{Id='viewing-recognition';Group='Privacy';Label='Turn off viewing recognition';Page='Privacy Settings';Names=@('Use Info from TV Inputs','Viewing Information','Collect Viewing Information');Value='Off';Suggested=$true;Note='Only offered when a matching readable TV switch exists. Often absent on sticks.'},
    [pscustomobject]@{Id='data-monitoring';Group='Performance';Label='Turn off data usage monitoring';Page='Data Usage Monitoring';Names=@('Data Monitoring','Data Usage Monitoring');Value='Off';Suggested=$true;Note='Stops the optional data-usage meter and its alerts. Keep it if you monitor a data cap.'},
    [pscustomobject]@{Id='quiet-notifications';Group='Preferences';Label='Turn on Do Not Interrupt';Page='Notification Settings';Names=@('Do Not Interrupt');Value='On';Suggested=$false;Note='Suppresses notifications, including ones you may want. Optional.'}
)
$script:SetupSettingDefinitions=@(
    [pscustomobject]@{Id='normal-app-lifecycle';Group='Performance';Label='Keep activities normally';Field='global/always_finish_activities';Value='0';Suggested=$true;Note='Turns off the developer destroy-activities option if it was set; avoids needless reloads.'},
    [pscustomobject]@{Id='normal-sleep';Group='System';Label='Allow normal sleep while powered';Field='global/stay_on_while_plugged_in';Value='0';Suggested=$true;Note='Turns off developer stay-awake. Normal TV screen protection and idle policy stay available.'},
    [pscustomobject]@{Id='touch-dots';Group='Performance';Label='Turn off touch debug dots';Field='system/show_touches';Value='0';Suggested=$true;Note='Removes the developer touch overlay if it is on.'},
    [pscustomobject]@{Id='pointer-debug';Group='Performance';Label='Turn off pointer debug overlay';Field='system/pointer_location';Value='0';Suggested=$true;Note='Removes the developer pointer trace overlay if it is on.'},
    [pscustomobject]@{Id='automatic-clock';Group='System';Label='Use automatic date and time';Field='global/auto_time';Value='1';Suggested=$true;Note='Uses network time. Accurate time helps secure connections and sign-in.'},
    [pscustomobject]@{Id='automatic-zone';Group='Preferences';Label='Use automatic time zone';Field='global/auto_time_zone';Value='1';Suggested=$false;Note='Optional: replaces a manually selected time zone.'},
    [pscustomobject]@{Id='menu-sounds';Group='Preferences';Label='Turn off menu click sounds';Field='system/sound_effects_enabled';Value='0';Suggested=$false;Note='Changes Android menu sounds, where followed by Fire OS. Media volume stays.'},
    [pscustomobject]@{Id='window-duration';Group='Performance trials';Label='Try half-duration window animations';Field='global/window_animation_scale';Value='0.5';Suggested=$false;Note='Optional trial. A supplied Fire OS 8 report described broken menu movement; Undo can review restoring the original value; Fire OS may refuse.'},
    [pscustomobject]@{Id='transition-duration';Group='Performance trials';Label='Try half-duration transitions';Field='global/transition_animation_scale';Value='0.5';Suggested=$false;Note='Optional trial; affects visual timing, not video or processor speed.'},
    [pscustomobject]@{Id='animator-duration';Group='Performance trials';Label='Try half-duration control animations';Field='global/animator_duration_scale';Value='0.5';Suggested=$false;Note='Optional trial. Test navigation afterwards.'}
)
# Extend the existing exact-value settings journal with these small, documented fields.
foreach ($entry in @(
    @('global/always_finish_activities','Destroy activities after leaving',@('0')),
    @('system/show_touches','Touch debug dots',@('0')),
    @('system/pointer_location','Pointer debug overlay',@('0')),
    @('system/sound_effects_enabled','Menu click sounds',@('0','1'))
)) {
    $script:SettingDefinitions+=@([pscustomobject]@{Id=$entry[0];Label=$entry[1];Editable=$true;Choices=@($entry[2]);Note='Reviewed Android setting; Fire OS may use a separate preference. Original value is saved.'})
}
foreach ($id in @('global/auto_time','global/auto_time_zone')) {
    $d=Get-ScopedDefinition $id;$d.Editable=$true;$d.Choices=@('1');$d.Note='Optional network-supplied time or time zone. Exact original value is saved.'
}
function Get-SetupDefinition([string]$Id) {
    $all=@($script:SetupMenuDefinitions)+@($script:SetupSettingDefinitions)
    $found=@($all | Where-Object Id -CEQ $Id)
    if ($found.Count -ne 1) {throw 'Unknown suggested settings choice.'};return $found[0]
}
function Assert-SetupReady($Identity,[switch]$FinishStep) {
    Assert-ExpectedDeviceIdentity $Identity
    if ($script:CancelRequested -and -not $FinishStep) {throw 'Suggested setup stopped before the next step.'}
}
function ConvertTo-MenuText([string]$Text) {return (($Text -replace '\s+',' ').Trim()).ToLowerInvariant()}

function ConvertFrom-SetupHierarchy([string]$Text,[switch]$AllowLauncher,[switch]$AllowLauncherEntry,[ValidateSet('AmazonSettings','Projectivy')][string]$Surface='AmazonSettings') {
    if (-not $Text -or $Text.Length -gt 2000000) {throw 'TV settings hierarchy is missing or too large.'}
    $settings=New-Object Xml.XmlReaderSettings;$settings.DtdProcessing='Prohibit';$settings.XmlResolver=$null
    $input=New-Object IO.StringReader($Text);$reader=[Xml.XmlReader]::Create($input,$settings)
    try {$doc=New-Object Xml.XmlDocument;$doc.XmlResolver=$null;$doc.Load($reader)} finally {$reader.Dispose();$input.Dispose()}
    if ($doc.DocumentElement.Name -cne 'hierarchy') {throw 'Unexpected TV hierarchy format.'}
    $nodes=@($doc.SelectNodes('//node'))
    if (-not $nodes.Count -or $nodes.Count -gt 4000) {throw 'TV settings did not expose a usable hierarchy.'}
    $owners=@($nodes | ForEach-Object {$_.GetAttribute('package')} | Where-Object {$_} | Select-Object -Unique)
    $allowed=if ($Surface -ceq 'Projectivy') {@('com.spocky.projengmenu')} else {@('com.amazon.tv.settings','com.amazon.tv.settings.v2')}
    if ($Surface -ceq 'AmazonSettings' -and ($AllowLauncher -or $AllowLauncherEntry)) {$allowed+=@('com.amazon.tv.launcher')}
    if ($owners.Count -ne 1 -or $owners[0] -cnotin $allowed) {throw ('Unexpected settings window owner: '+($owners -join ', ')+'. Nothing was pressed.')}
    if ($owners[0] -ceq 'com.amazon.tv.launcher' -and -not (Test-SetupSettingsGrid $doc)) {
        $entry=if ($AllowLauncherEntry) {Find-SetupControl $doc @('Settings')} else {$null}
        if ($null -eq $entry -or -not (Test-SetupNavigationControl $entry)) {throw 'Amazon Home is visible, but no recognised Settings grid or unique Settings button was exposed. Nothing was pressed.'}
    }
    $doc.DocumentElement.SetAttribute('tidy-owner',$owners[0])
    return $doc
}
function Test-SetupNavigationControl($Control) {
    if ($null -eq $Control) {return $false}
    return (@(@($Control.Action)+@($Control.Action.SelectNodes('.//node')) | Where-Object {$_.GetAttribute('checkable') -ceq 'true'}).Count -eq 0)
}
function Test-SetupSettingsGrid($Doc) {
    $all=@($Doc.SelectNodes('//node') | ForEach-Object {Get-SetupNodeTexts $_})
    $known=@('Network','Display & Sounds','Applications','Controllers & Bluetooth Devices','My Fire TV','Equipment Control','Account & Profile Settings','Preferences')
    $actions=@(foreach ($name in $known) {
        try {$control=Find-SetupControl $Doc @($name);if (Test-SetupNavigationControl $control) {$name}} catch {}
    })
    $hasTitle=@($all | Where-Object {$_ -cin @('settings','fire tv settings')}).Count -gt 0
    if ($hasTitle -and $actions.Count -ge 2) {return $true}
    # New Home layouts can expose category tiles without a separate Settings title.
    return ($actions.Count -ge 3 -and 'Preferences' -cin $actions -and ('Network' -cin $actions -or 'Display & Sounds' -cin $actions))
}
function Test-SetupPreferencesPage($Doc) {
    foreach ($label in @('Featured Content','Privacy Settings','Data Usage Monitoring','Data Monitoring','Notification Settings')) {
        if (Test-SetupNavigationControl (Find-SetupControl $Doc @($label))) {return $true}
    };return $false
}
function Wait-SetupSettingsForeground($Identity,[switch]$FinishStep,[ValidateRange(0,10)][int]$WaitSeconds=3) {
    $timer=[Diagnostics.Stopwatch]::StartNew();$fg=$null
    do {
        Assert-SetupReady $Identity -FinishStep:$FinishStep;$fg=Get-TVForegroundActivity
        Assert-SetupReady $Identity -FinishStep:$FinishStep
        if ($fg.State -ceq 'Reported' -and $fg.Package -cin @('com.amazon.tv.settings','com.amazon.tv.settings.v2','com.amazon.tv.launcher')) {return}
        if ($timer.Elapsed.TotalSeconds -ge $WaitSeconds) {break}
        Update-TidyUI;[Threading.Thread]::Sleep(100)
    } while ($true)
    throw ('The TV did not bring Settings to the foreground (reported: '+$fg.State+' '+$fg.Package+'). Nothing was selected.')
}
function Throw-SetupNavigationError([string]$Message) {
    $errorObject=New-Object InvalidOperationException($Message);$errorObject.Data['SetupNavigationFailure']=$true;throw $errorObject
}

function Throw-SetupCaptureError([string]$Message) {
    $errorObject=New-Object InvalidOperationException($Message);$errorObject.Data['SetupCaptureFailure']=$true;throw $errorObject
}

function Get-SetupHierarchy($Identity,[switch]$FinishStep,[switch]$AllowLauncher,[switch]$AllowLauncherEntry,[ValidateSet('AmazonSettings','Projectivy')][string]$Surface='AmazonSettings') {
    Assert-SetupReady $Identity -FinishStep:$FinishStep
    $doc=$null;$docText='';$failures=@()
    # A fresh file per observation prevents an old successful dump being reused after failure.
    foreach ($directory in @('/data/local/tmp','/sdcard/Download')) {
        $path=$directory+'/firetv-tidy-'+[Guid]::NewGuid().ToString('N')+'.xml'
        try {
            # Full hierarchy retains label/value siblings that compressed mode can omit.
            $dump=Invoke-TV "uiautomator dump $path" -AllowFailure -TimeoutSeconds 25
            if ($dump.Code -ne 0 -or ($dump.Out+' '+$dump.Error) -match '(?i)(exception|permission deni|error:|not found|killed)') {throw ('UI capture failed: '+($dump.Out+' '+$dump.Error).Trim())}
            $answer=Invoke-TV "cat $path" -AllowFailure
            if ($answer.Code -ne 0 -or $answer.Error -or -not $answer.Out.TrimStart().StartsWith('<')) {throw 'The TV did not return a fresh XML hierarchy.'}
            # An owner/parser error is not a file-location error and should not trigger another dump.
            $docText=$answer.Out;break
        } catch {Assert-ExpectedDeviceIdentity $Identity;$failures+=@($_.Exception.Message)}
        finally {try {$null=Invoke-TV "rm -f $path" -AllowFailure} catch {}}
    }
    if (-not $docText) {Throw-SetupCaptureError ('Cannot capture TV settings. '+($failures -join ' | '))}
    $doc=ConvertFrom-SetupHierarchy $docText -AllowLauncher:$AllowLauncher -AllowLauncherEntry:$AllowLauncherEntry -Surface $Surface
    Assert-SetupReady $Identity -FinishStep:$FinishStep
    $fg=Get-TVForegroundActivity
    $owner=$doc.DocumentElement.GetAttribute('tidy-owner')
    if ($fg.State -ne 'Reported' -or $fg.Package -cne $owner) {throw ('Settings window and foreground disagree: '+$owner+' / '+$fg.Package+'. Setup stopped.')}
    if ($Surface -ceq 'Projectivy' -and $fg.Component -cnotmatch '^com\.spocky\.projengmenu/(?:com\.spocky\.projengmenu)?\.ui\.guidedActions\.activities\.settings\.AppSettingsActivity$') {throw 'Projectivy application preferences are not in front. No preference control was pressed.'}
    if ($Surface -ceq 'Projectivy') {$script:ProjectivyLastMenu=[pscustomobject]@{Identity=$Identity;Foreground=$fg;Doc=$doc}}
    return $doc
}
$script:ProjectivyOverrideDescription="Intercept calls to the current launcher (useful if you can't change/uninstall the stock one)"
function Get-SetupNodeTexts($Node) {
    foreach ($attr in @('text','content-desc')) {
        foreach ($line in ($Node.GetAttribute($attr) -split '[\r\n]+')) {
            # Projectivy uses ImageSpan placeholders in its setting labels.
            if ($Node.GetAttribute('package') -ceq 'com.spocky.projengmenu') {$line=$line -replace '[\uFFFC\uFE0E\uFE0F]',''}
            if ($line.Trim()) {ConvertTo-MenuText $line}
        }
    }
}
function Get-SetupBounds($Node) {
    $b=$Node.GetAttribute('bounds')
    if ($b -notmatch '^\[(\d{1,5}),(\d{1,5})\]\[(\d{1,5}),(\d{1,5})\]$') {throw 'A settings control has no usable bounds.'}
    $x1=[int]$Matches[1];$y1=[int]$Matches[2];$x2=[int]$Matches[3];$y2=[int]$Matches[4]
    if ($x2 -le $x1 -or $y2 -le $y1 -or $x2 -gt 16384 -or $y2 -gt 16384) {throw 'A settings control is off screen or has invalid bounds.'}
    return [pscustomobject]@{X=[int][Math]::Floor(($x1+$x2)/2);Y=[int][Math]::Floor(($y1+$y2)/2)}
}
function Get-ProjectivyActionRow($Node,[switch]$OverrideDescription) {
    $row=$Node
    for ($depth=0;$depth -lt 8 -and $row.Name -ceq 'node';$depth++) {
        if ($row.GetAttribute('package') -cne 'com.spocky.projengmenu' -or $row.GetAttribute('password') -ceq 'true') {return $null}
        # Disabled read-only label/description text can belong to an enabled row.
        if ($depth -gt 0 -and $row.GetAttribute('enabled') -ceq 'false') {return $null}
        $parent=$row.ParentNode
        if ($parent.Name -ceq 'node' -and $parent.GetAttribute('resource-id') -cmatch '^com\.spocky\.projengmenu:id/guidedactions_list2?$') {
            $titles=@(@($row)+@($row.SelectNodes('.//node')) | Where-Object {$_.GetAttribute('resource-id') -ceq 'com.spocky.projengmenu:id/guidedactions_item_title'})
            if ($titles.Count -gt 1 -or (-not $OverrideDescription -and $titles.Count -ne 1) -or $row.GetAttribute('enabled') -cne 'true' -or ($row.GetAttribute('clickable') -cne 'true' -and $row.GetAttribute('focusable') -cne 'true') -or $parent.GetAttribute('enabled') -ceq 'false') {return $null}
            if ($OverrideDescription) {
                # Only this exact APK description may replace a missing title.
                # A different visible title prevents a description being borrowed.
                $titleText=@($titles | ForEach-Object {Get-SetupNodeTexts $_} | Select-Object -Unique)
                if ($row.GetAttribute('class') -cnotin @('android.widget.LinearLayout','androidx.leanback.widget.GuidedActionItemContainer') -or @($titleText | Where-Object {$_ -cne 'override current launcher'}).Count) {return $null}
            }
            try {$null=Get-SetupBounds $row;return ,$row} catch {return $null}
        }
        if ($parent.Name -cne 'node') {break};$row=$parent
    }
    return $null
}
function Get-SetupActionNode($Node) {
    if ($Node.GetAttribute('package') -ceq 'com.spocky.projengmenu') {
        $resource=$Node.GetAttribute('resource-id')
        if ($resource -cmatch '^com\.spocky\.projengmenu:id/guidance_') {return $null}
        if ($resource -ceq 'com.spocky.projengmenu:id/guidedactions_item_description') {
            $general=@($Node.OwnerDocument.SelectNodes('//node') | Where-Object {$_.GetAttribute('resource-id') -ceq 'com.spocky.projengmenu:id/guidance_title' -and @(Get-SetupNodeTexts $_) -ccontains 'general'})
            if ($general.Count -eq 1 -and @(Get-SetupNodeTexts $Node) -ccontains (ConvertTo-MenuText $script:ProjectivyOverrideDescription)) {return Get-ProjectivyActionRow $Node -OverrideDescription}
            return $null
        }
        if ($resource -ceq 'com.spocky.projengmenu:id/guidedactions_item_title') {
            return Get-ProjectivyActionRow $Node
        }
    }
    $n=$Node
    for ($i=0;$i -lt 5 -and $null -ne $n -and $n.Name -ceq 'node';$i++) {
        if ($n.GetAttribute('enabled') -ceq 'false') {return $null}
        if ($n.GetAttribute('clickable') -ceq 'true' -or $n.GetAttribute('focusable') -ceq 'true') {
            $nestedActions=@($n.SelectNodes('.//node') | Where-Object {($_.GetAttribute('clickable') -ceq 'true' -or $_.GetAttribute('focusable') -ceq 'true') -and $_.GetAttribute('checkable') -cne 'true'})
            if ($nestedActions.Count) {return $null}
            try {$null=Get-SetupBounds $n;return ,$n} catch {return $null}
        };$n=$n.ParentNode
    };return $null
}
function Find-SetupControl($Doc,[string[]]$Names) {
    $wanted=@($Names | ForEach-Object {ConvertTo-MenuText $_} | Select-Object -Unique)
    $found=New-Object 'System.Collections.Generic.List[object]'
    foreach ($node in @($Doc.SelectNodes('//node'))) {
        $texts=@(Get-SetupNodeTexts $node);$matchesLabel=$false
        foreach ($text in $texts) {foreach ($label in $wanted) {if ($text -ceq $label -or $text -cmatch ('^'+[regex]::Escape($label)+'(?:\s*[:,]\s*|\s+)(?:on|off)$')) {$matchesLabel=$true}}}
        if (-not $matchesLabel) {continue}
        $action=Get-SetupActionNode $node
        if ($null -eq $action) {continue}
        if (-not @($found | Where-Object {[object]::ReferenceEquals($_.Action,$action)}).Count) {$found.Add([pscustomobject]@{LabelNode=$node;Action=$action;Names=@($Names)})}
    }
    if ($found.Count -gt 1) {throw 'More than one matching settings control was visible. Nothing will be pressed.'}
    if ($found.Count -eq 1) {return $found[0]};return $null
}
function Get-SetupControlSignature($Node,[switch]$IgnoreLayout) {
    $copy=$Node.CloneNode($true)
    $attributes=@('focused','selected','index');if ($IgnoreLayout) {$attributes+=@('bounds')}
    foreach ($n in @($copy)+@($copy.SelectNodes('.//node'))) {foreach ($name in $attributes) {$n.RemoveAttribute($name)}}
    return $copy.OuterXml
}
function Focus-SetupControl($Control,$Identity,[switch]$FinishStep,[switch]$AllowLauncher,[switch]$AllowLauncherEntry,[ValidateSet('AmazonSettings','Projectivy')][string]$Surface='AmazonSettings') {
    $ignoreLayout=($Surface -ceq 'Projectivy')
    $signature=Get-SetupControlSignature $Control.Action -IgnoreLayout:$ignoreLayout;$seen=@{}
    for ($i=0;$i -lt 16;$i++) {
        $doc=Get-SetupHierarchy $Identity -FinishStep:$FinishStep -AllowLauncher:$AllowLauncher -AllowLauncherEntry:$AllowLauncherEntry -Surface $Surface
        $target=Find-SetupControl $doc $Control.Names
        if ($null -eq $target -or (Get-SetupControlSignature $target.Action -IgnoreLayout:$ignoreLayout) -cne $signature) {throw 'The target control changed while moving focus. Nothing was selected.'}
        $inside=@($target.Action)+@($target.Action.SelectNodes('.//node'))
        if (@($inside | Where-Object {$_.GetAttribute('focused') -ceq 'true'}).Count) {return $target}
        $focused=@($doc.SelectNodes('//node') | Where-Object {$_.GetAttribute('focused') -ceq 'true'})
        $direction='Down'
        if ($focused.Count -eq 1) {
            $from=Get-SetupBounds $focused[0];$to=Get-SetupBounds $target.Action
            $dx=$to.X-$from.X;$dy=$to.Y-$from.Y
            if ([Math]::Abs($dx) -gt [Math]::Abs($dy)) {$direction=if ($dx -gt 0) {'Right'} else {'Left'}}
            elseif ($dy -ne 0) {$direction=if ($dy -gt 0) {'Down'} else {'Up'}}
            $key=$from.X.ToString()+','+$from.Y+':'+$direction
            if ($seen.ContainsKey($key)) {throw 'The TV focus did not reach the target. No selection was sent.'};$seen[$key]=$true
        } elseif ($focused.Count -gt 1) {throw 'More than one TV control reports focus. No selection was sent.'}
        Assert-SetupReady $Identity -FinishStep:$FinishStep;Send-TVButton $direction
    };throw 'The TV did not expose a focused target within the bounded remote search.'
}
function Invoke-SetupControl($Control,$Identity,[switch]$FinishStep,[switch]$Navigation,[switch]$AllowLauncher,[switch]$AllowLauncherEntry,[ValidateSet('AmazonSettings','Projectivy')][string]$Surface='AmazonSettings') {
    if ($AllowLauncherEntry -and (-not $Navigation -or @($Control.Names).Count -ne 1 -or $Control.Names[0] -cne 'Settings')) {throw 'The Home-entry scope accepts only navigation through the observed Settings button.'}
    Assert-SetupReady $Identity -FinishStep:$FinishStep
    # Re-read immediately before input; never reuse bounds from a previous screen.
    $doc=Get-SetupHierarchy $Identity -FinishStep:$FinishStep -AllowLauncher:$AllowLauncher -AllowLauncherEntry:$AllowLauncherEntry -Surface $Surface
    $same=@($doc.SelectNodes('//node') | Where-Object {$_.OuterXml -ceq $Control.Action.OuterXml})
    if ($same.Count -ne 1) {throw 'The settings screen changed before the button press.'}
    if ($Navigation -and @(@($same[0])+@($same[0].SelectNodes('.//node')) | Where-Object {$_.GetAttribute('checkable') -ceq 'true'}).Count) {throw 'A navigation target is a settings switch. It was left untouched.'}
    $hasFocus=@(@($same[0])+@($same[0].SelectNodes('.//node')) | Where-Object {$_.GetAttribute('focused') -ceq 'true'}).Count -gt 0
    if (-not $hasFocus -and ($Surface -ceq 'Projectivy' -or $same[0].GetAttribute('clickable') -cne 'true')) {
        $focusedTarget=Focus-SetupControl $Control $Identity -FinishStep:$FinishStep -AllowLauncher:$AllowLauncher -AllowLauncherEntry:$AllowLauncherEntry -Surface $Surface
        $doc=Get-SetupHierarchy $Identity -FinishStep:$FinishStep -AllowLauncher:$AllowLauncher -AllowLauncherEntry:$AllowLauncherEntry -Surface $Surface
        $same=@($doc.SelectNodes('//node') | Where-Object {$_.OuterXml -ceq $focusedTarget.Action.OuterXml})
        if ($same.Count -ne 1) {throw 'The focused control changed before Select.'};$hasFocus=$true
    }
    $point=Get-SetupBounds $same[0]
    $root=$doc.SelectSingleNode('/hierarchy/node');$rootBounds=$root.GetAttribute('bounds')
    if ($rootBounds -notmatch '^\[(\d+),(\d+)\]\[(\d+),(\d+)\]$' -or $point.X -lt [int]$Matches[1] -or $point.Y -lt [int]$Matches[2] -or $point.X -ge [int]$Matches[3] -or $point.Y -ge [int]$Matches[4]) {throw 'A settings control is outside the observed display.'}
    Assert-SetupReady $Identity -FinishStep:$FinishStep
    $command=if ($hasFocus) {'input keyevent 23'} else {"input tap $($point.X) $($point.Y)"}
    $answer=Invoke-TV $command -AllowFailure
    if ($answer.Code -ne 0 -or $answer.Error) {throw 'The TV refused the settings control request.'}
    $timer=[Diagnostics.Stopwatch]::StartNew()
    while ($timer.ElapsedMilliseconds -lt 180) {Update-TidyUI;[Threading.Thread]::Sleep(15)}
    Assert-SetupReady $Identity -FinishStep:$FinishStep
}
function Find-SetupPageControl($Identity,[string[]]$Names,[ValidateSet('Right','Down')][string]$Direction='Down',[switch]$FinishStep,[ValidateRange(0,12)][int]$MaxSteps=12,[switch]$AllowLauncher,[ValidateSet('AmazonSettings','Projectivy')][string]$Surface='AmazonSettings') {
    # Navigation keys only; selecting a switch is reserved for the journalled writer.
    for ($i=0;$i -le $MaxSteps;$i++) {
        $doc=Get-SetupHierarchy $Identity -FinishStep:$FinishStep -AllowLauncher:$AllowLauncher -Surface $Surface
        $control=Find-SetupControl $doc $Names
        if ($null -ne $control) {return $control}
        if ($i -eq $MaxSteps) {break}
        Assert-SetupReady $Identity -FinishStep:$FinishStep;Send-TVButton $Direction
    };throw ('This TV did not expose a unique readable menu control: '+($Names -join ' / '))
}

function Open-SetupPreferences($Identity,[switch]$FinishStep) {
    Assert-SetupReady $Identity -FinishStep:$FinishStep;$errors=@()
    foreach ($package in @('com.amazon.tv.settings.v2','com.amazon.tv.settings')) {
        try {$meta=Get-LivePackageMetadata $package} catch {Assert-SetupReady $Identity -FinishStep:$FinishStep;$errors+=@($_.Exception.Message);continue}
        if (-not $meta.Installed -or $meta.State -notin @(0,1) -or -not $meta.HiddenRead -or $meta.Hidden) {continue}
        # Package-scoped action uses the installed manifest rather than guessing
        # the class namespace. The explicit legacy component is a second attempt.
        foreach ($target in @(('-p '+$package),('-n '+$package+'/.tv.preferences.PreferencesActivity'))) {
            Assert-SetupReady $Identity -FinishStep:$FinishStep
            try {
                $answer=Invoke-TV ('am start -W -a com.amazon.device.settings.action.PREFERENCES '+$target) -AllowFailure -TimeoutSeconds 15
                if ($answer.Code -ne 0 -or ($answer.Out+' '+$answer.Error) -match '(?i)(exception|error:|permission deni|unable to resolve|status:\s*timeout)') {throw ('Preferences request refused for '+$package+': '+(($answer.Out+' '+$answer.Error) -replace '\s+',' ').Trim())}
                Wait-SetupSettingsForeground $Identity -FinishStep:$FinishStep
                $doc=Get-SetupHierarchy $Identity -FinishStep:$FinishStep
                if (Test-SetupPreferencesPage $doc) {return}
                throw ('The '+$package+' request did not expose the Preferences page.')
            } catch {
                Assert-SetupReady $Identity -FinishStep:$FinishStep
                if ($_.Exception.Data['SetupCaptureFailure']) {throw}
                $reason=$_.Exception.Message;if ($reason.Length -gt 300) {$reason=$reason.Substring(0,300)}
                $errors+=@($reason);Write-TidyLog $reason
            }
        }
    }
    try {
        Assert-SetupReady $Identity -FinishStep:$FinishStep;Open-TVSettings 'Settings' -FinishStep:$FinishStep
        Wait-SetupSettingsForeground $Identity -FinishStep:$FinishStep
        for ($hop=0;$hop -lt 3;$hop++) {
            $doc=Get-SetupHierarchy $Identity -FinishStep:$FinishStep -AllowLauncherEntry
            $owner=$doc.DocumentElement.GetAttribute('tidy-owner')
            if ($owner -cne 'com.amazon.tv.launcher' -and (Test-SetupPreferencesPage $doc)) {return}
            if ($owner -cne 'com.amazon.tv.launcher' -or (Test-SetupSettingsGrid $doc)) {
                $preferences=Find-SetupControl $doc @('Preferences')
                if ($null -eq $preferences -and (Test-SetupSettingsGrid $doc)) {$preferences=Find-SetupPageControl $Identity @('Preferences') 'Right' -FinishStep:$FinishStep -AllowLauncher}
                if ($null -ne $preferences) {
                    Invoke-SetupControl $preferences $Identity -FinishStep:$FinishStep -Navigation -AllowLauncher
                    Wait-SetupSettingsForeground $Identity -FinishStep:$FinishStep
                    if (Test-SetupPreferencesPage (Get-SetupHierarchy $Identity -FinishStep:$FinishStep)) {return}
                    throw 'The Preferences category did not open a recognised page.'
                }
            }
            if ($owner -ceq 'com.amazon.tv.launcher') {
                $settings=Find-SetupControl $doc @('Settings')
                if ($null -ne $settings) {
                    Invoke-SetupControl $settings $Identity -FinishStep:$FinishStep -Navigation -AllowLauncherEntry
                    Wait-SetupSettingsForeground $Identity -FinishStep:$FinishStep;continue
                }
            }
            throw 'The Settings request exposed no recognised Preferences category.'
        }
        throw 'The Settings button did not reach Preferences within three observed screens.'
    } catch {
        Assert-SetupReady $Identity -FinishStep:$FinishStep
        if ($_.Exception.Data['SetupCaptureFailure']) {throw}
        $errors+=@($_.Exception.Message)
    }
    Throw-SetupNavigationError ('Could not reach Fire TV Preferences. '+(($errors | Select-Object -Unique) -join ' | '))
}

function Open-SetupPage($Identity,[string]$Page,[switch]$FinishStep) {
    Open-SetupPreferences $Identity -FinishStep:$FinishStep
    $pageNames=if ($Page -ceq 'Data Usage Monitoring') {@('Data Usage Monitoring','Data Monitoring')} else {@($Page)}
    $pageControl=Find-SetupPageControl $Identity $pageNames 'Down' -FinishStep:$FinishStep
    Invoke-SetupControl $pageControl $Identity -FinishStep:$FinishStep -Navigation
}
function Read-SetupToggle($Doc,$Definition) {
    $control=Find-SetupControl $Doc $Definition.Names
    if ($null -eq $control) {throw 'This switch was not exposed as a unique actionable control.'}
    $row=$control.Action
    # Only inspect this actionable row, never an unrelated switch elsewhere on the page.
    # Some builds make the label focusable and keep its value in a non-focusable sibling.
    $parent=$row.ParentNode
    if ($parent.Name -ceq 'node' -and $parent.GetAttribute('resource-id') -cnotmatch '^com\.spocky\.projengmenu:id/guidedactions_list2?$') {
        $actions=@($parent.SelectNodes('.//node') | Where-Object {($_.GetAttribute('clickable') -ceq 'true' -or $_.GetAttribute('focusable') -ceq 'true') -and $_.GetAttribute('checkable') -cne 'true'})
        if ($actions.Count -eq 1 -and [object]::ReferenceEquals($actions[0],$row)) {$row=$parent}
    }
    $nodes=@($row)+@($row.SelectNodes('.//node'))
    $switches=@($nodes | Where-Object {$_.GetAttribute('checkable') -ceq 'true'})
    $states=@()
    foreach ($s in $switches) {
        $v=$s.GetAttribute('checked');if ($v -cnotin @('true','false')) {throw 'Unreadable settings switch state.'}
        $states+=@($(if ($v -ceq 'true') {'On'} else {'Off'}))
    }
    foreach ($n in $nodes) {foreach ($t in @(Get-SetupNodeTexts $n)) {
        if ($t -cin @('on','off')) {$states+=@($(if ($t -ceq 'on') {'On'} else {'Off'}))}
        foreach ($name in $Definition.Names) {if ($t -cmatch ('^'+[regex]::Escape((ConvertTo-MenuText $name))+'(?:\s*[:,]\s*|\s+)(on|off)$')) {$states+=@($(if ($Matches[1] -ceq 'on') {'On'} else {'Off'}))}}
    }}
    $distinct=@($states | Select-Object -Unique)
    if ($distinct.Count -ne 1 -or $switches.Count -gt 1) {throw 'This switch did not expose an unambiguous On/Off value.'}
    return [pscustomobject]@{Value=$distinct[0];Control=$control}
}
function Get-SetupMenuValue($Identity,[string]$Id,[switch]$FinishStep) {
    $d=Get-SetupDefinition $Id
    if ($Id -cnotin @($script:SetupMenuDefinitions | ForEach-Object Id)) {throw 'Not a reviewed menu switch.'}
    Open-SetupPage $Identity $d.Page -FinishStep:$FinishStep
    $null=Find-SetupPageControl $Identity $d.Names 'Down' -FinishStep:$FinishStep -MaxSteps 4
    return Read-SetupToggle (Get-SetupHierarchy $Identity -FinishStep:$FinishStep) $d
}
function Find-SetupConfirmation($Doc,$Definition,[string]$Value) {
    if ($Value -cnotin @('On','Off')) {throw 'Unknown switch value.'}
    $text=(@($Doc.SelectNodes('//node') | ForEach-Object {Get-SetupNodeTexts $_}) -join ' ')
    $mentions=@($Definition.Names | Where-Object {$text.Contains((ConvertTo-MenuText $_))}).Count -gt 0
    if (-not $mentions) {return $null}
    $cancel=Find-SetupControl $Doc @('Cancel')
    $button=Find-SetupControl $Doc @($(if ($Value -ceq 'Off') {'Turn Off'} else {'Turn On'}))
    if ($null -eq $cancel -or $null -eq $button) {return $null};return $button
}
function Set-SetupMenuValue($Identity,[string]$Id,[string]$Before,[string]$After) {
    $d=Get-SetupDefinition $Id;$now=Get-SetupMenuValue $Identity $Id -FinishStep
    if ($now.Value -cne $Before) {throw 'The TV preference changed outside the review.'}
    if ($Before -ceq $After) {return}
    Invoke-SetupControl $now.Control $Identity -FinishStep
    $doc=Get-SetupHierarchy $Identity -FinishStep
    $confirm=Find-SetupConfirmation $doc $d $After
    if ($null -ne $confirm) {Invoke-SetupControl $confirm $Identity -FinishStep}
    # Reopen the page and read the saved switch; an input request alone is not success.
    $afterRead=Get-SetupMenuValue $Identity $Id -FinishStep
    if ($afterRead.Value -cne $After) {throw 'The TV did not retain the requested switch state.'}
}
function Format-SetupSettingValue([string]$Id,[string]$Value) {
    if ($Value -eq '' -or $Value -eq 'Not stored') {return $Value}
    if ($Id -in @('global/window_animation_scale','global/transition_animation_scale','global/animator_duration_scale')) {return $Value+'x'}
    if ($Id -eq 'global/stay_on_while_plugged_in') {if ($Value -eq '0') {return 'Allow sleep'};return 'Kept awake'}
    if ($Id -eq 'global/always_finish_activities') {if ($Value -eq '0') {return 'Normal'};if ($Value -eq '1') {return 'Destroy on exit'};return $Value}
    if ($Id -in @('global/auto_time','global/auto_time_zone')) {if ($Value -eq '1') {return 'Automatic'};if ($Value -eq '0') {return 'Manual'};return $Value}
    if ($Value -eq '0') {return 'Off'};if ($Value -eq '1') {return 'On'};return $Value
}

function Get-AutoSetupRows($Scan,[switch]$SkipMenus) {
    Assert-SetupReady $Scan.Identity;$rows=New-Object 'System.Collections.Generic.List[object]'
    $fatalCapture=''
    foreach ($group in @($script:SetupMenuDefinitions | Group-Object Page)) {
        if ($script:CancelRequested) {break}
        $pageError='';$doc=$null
        if (-not $SkipMenus -and -not $fatalCapture) {
            Write-TidyLog ('Reading TV preferences: '+$group.Name)
            try {Open-SetupPage $Scan.Identity $group.Name;$doc=Get-SetupHierarchy $Scan.Identity}
            catch {Assert-ExpectedDeviceIdentity $Scan.Identity;$pageError=$_.Exception.Message;if ($_.Exception.Data['SetupCaptureFailure'] -or $_.Exception.Data['SetupNavigationFailure']) {$fatalCapture=$pageError}}
        }
        foreach ($d in $group.Group) {
            if ($script:CancelRequested) {break}
            $value='';$state=if ($SkipMenus) {'Not checked'} else {'Unavailable'};$reason='TV menu inspection was skipped.'
            if (-not $SkipMenus) {
                if ($fatalCapture) {$reason=$fatalCapture}
                elseif ($pageError) {$reason=$pageError}
                else {
                    try {
                        $control=Find-SetupControl $doc $d.Names
                        if ($null -eq $control) {$null=Find-SetupPageControl $Scan.Identity $d.Names 'Down' -MaxSteps 4;$doc=Get-SetupHierarchy $Scan.Identity}
                        $value=(Read-SetupToggle $doc $d).Value;$state=if ($value -ceq $d.Value) {'Already set'} else {'Ready'};$reason=$d.Note
                    } catch {Assert-ExpectedDeviceIdentity $Scan.Identity;$reason=$_.Exception.Message}
                }
            }
            $rows.Add([pscustomobject]@{Id=$d.Id;Kind='MenuToggle';Group=$d.Group;Label=$d.Label;Current=$value;Target=$d.Value;State=$state;Suggested=$d.Suggested;Checked=($d.Suggested -and $state -eq 'Ready');Note=$reason;Before=$value})
            if ($state -eq 'Unavailable') {Write-TidyLog ($d.Label+': '+$state+'. '+$reason)}
            elseif ($state -ne 'Not checked') {Write-TidyLog ($d.Label+': '+$value+' ('+$state+').')}
        }
    }
    foreach ($d in $script:SetupSettingDefinitions) {
        if ($script:CancelRequested) {break}
        $value='';$state='Unavailable';$before=$null;$note=$d.Note
        try {
            $before=Get-ScopedSetting $d.Field
            if (-not $before.Exists) {
                $value='System default';$state='Ready'
                $note+=' No value is stored yet. Apply writes the reviewed Android field explicitly; Undo deletes only the row created by this run.'
            } else {
                $value=Format-SetupSettingValue $d.Field $before.Value
                $state=if ([decimal]$before.Value -eq [decimal]$d.Value) {'Already set'} else {'Ready'}
            }
        } catch {Assert-ExpectedDeviceIdentity $Scan.Identity;$note=$_.Exception.Message;Write-TidyLog ($d.Label+': Unavailable. '+$note)}
        $rows.Add([pscustomobject]@{Id=$d.Id;Kind='ScopedSetting';Group=$d.Group;Label=$d.Label;Current=$value;Target=(Format-SetupSettingValue $d.Field $d.Value);State=$state;Suggested=$d.Suggested;Checked=($d.Suggested -and $state -eq 'Ready');Note=$note;Before=$before})
    }
    Assert-ExpectedDeviceIdentity $Scan.Identity
    $ready=@($rows | Where-Object State -eq 'Ready').Count;$done=@($rows | Where-Object State -eq 'Already set').Count;$blocked=@($rows | Where-Object State -eq 'Unavailable').Count
    Write-TidyLog "Settings read: $ready ready; $done already set; $blocked unavailable. No preference changed."
    return $rows.ToArray()
}
function Get-SetupRowsView($Rows,[switch]$ShowOtherResults) {
    return @($Rows | Where-Object {$ShowOtherResults -or $_.State -eq 'Ready' -or $_.Checked} | Sort-Object Group,Label)
}
function New-AutoSetupPlan($Scan,[string[]]$Ids) {
    Assert-SetupReady $Scan.Identity;$ops=New-Object 'System.Collections.Generic.List[object]';$seen=@{}
    foreach ($id in $Ids) {
        if ($seen.ContainsKey($id)) {throw 'Duplicate suggested settings choice.'};$seen[$id]=$true
        $d=Get-SetupDefinition $id
        if ($id -cin @($script:SetupMenuDefinitions | ForEach-Object Id)) {
            $before=(Get-SetupMenuValue $Scan.Identity $id).Value
            if ($before -ceq $d.Value) {continue}
            $ops.Add([pscustomobject]@{Kind='MenuToggle';Name=$id;Label=$d.Label;Before=$before;After=$d.Value;Status='Pending';UndoStatus='';Error=''})
        } else {
            $before=Get-ScopedSetting $d.Field
            if ($before.Exists -and [decimal]$before.Value -eq [decimal]$d.Value) {continue}
            foreach ($op in @(New-ScopedPlan @(@{Id=$d.Field;Value=$d.Value}))) {$op.Label=$d.Label;$ops.Add($op)}
        }
    }
    Assert-ExpectedDeviceIdentity $Scan.Identity;return $ops.ToArray()
}
function Assert-AutoSetupOperation($Op) {
    if ($Op.Kind -ceq 'ScopedSetting') {
        Assert-MaintenanceOperation $Op
        $matches=@($script:SetupSettingDefinitions | Where-Object {$_.Field -ceq $Op.Name -and $_.Value -ceq $Op.After.Value})
        if ($matches.Count -ne 1) {throw 'Unreviewed automatic Android setting.'}
    } elseif ($Op.Kind -ceq 'MenuToggle') {
        $d=Get-SetupDefinition $Op.Name
        if ($Op.Name -cnotin @($script:SetupMenuDefinitions | ForEach-Object Id) -or $Op.Before -cnotin @('On','Off') -or $Op.After -cne $d.Value -or $Op.Before -ceq $Op.After) {throw 'Invalid menu switch operation.'}
    } else {throw 'Unknown automatic setup operation.'}
}
function Read-AutoSetupRecord([string]$Path) {
    $r=Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($r.Schema -ne 1 -or $r.Kind -cne 'AutoSetup' -or $r.Identity.Id -notmatch '^[a-f0-9]{64}$' -or -not $r.Identity.Fingerprint -or @($r.Operations).Count -gt 32) {throw 'Unknown saved settings record.'}
    $seen=@{}
    foreach ($op in $r.Operations) {
        Assert-AutoSetupOperation $op
        if ($seen.ContainsKey($op.Name) -or $op.Status -cnotin @('Pending','Attempting','Done','Refused','Unconfirmed') -or $op.UndoStatus -cnotin @('','Restored','Needs review')) {throw 'Invalid saved settings record.'};$seen[$op.Name]=$true
    };return $r
}
function Get-AutoOperationValue($Identity,$Op) {
    if ($Op.Kind -ceq 'MenuToggle') {return (Get-SetupMenuValue $Identity $Op.Name -FinishStep).Value}
    return Get-ScopedSetting $Op.Name
}
function Test-AutoOperationMatch($Op,$Value,$Expected) {
    if ($Op.Kind -ceq 'MenuToggle') {return ($Value -ceq $Expected)};return Test-ScopedMatch $Value $Expected
}
function Invoke-AutoSetupPlan($Scan,$Operations,[string]$BackupRoot) {
    Assert-DeviceReady;Assert-SetupReady $Scan.Identity
    if (@($Operations).Count -lt 1 -or @($Operations).Count -gt 32) {throw 'Select between one and 32 supported setup actions.'}
    $seen=@{}
    foreach ($op in $Operations) {
        Assert-AutoSetupOperation $op
        if ($seen.ContainsKey($op.Name) -or $op.Status -cne 'Pending' -or $op.UndoStatus -cne '') {throw 'Review a new automatic setup plan.'};$seen[$op.Name]=$true
    }
    $folder=Join-Path (Join-Path $BackupRoot $Scan.Identity.Id.Substring(0,16)) ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,8))
    $path=Join-Path $folder 'setup.json'
    $r=[pscustomobject]@{Schema=1;Kind='AutoSetup';CreatedUtc=[DateTime]::UtcNow.ToString('o');Identity=$Scan.Identity;Finished=$false;Operations=@($Operations)}
    Write-AtomicJson $path $r;Write-TidyLog ('Settings undo record: '+$path)
    foreach ($op in $r.Operations) {
        if ($script:CancelRequested) {break}
        Assert-SetupReady $r.Identity
        $before=Get-AutoOperationValue $r.Identity $op
        Assert-SetupReady $r.Identity
        if (-not (Test-AutoOperationMatch $op $before $op.Before)) {throw 'A setup value changed after the review. Remaining actions were not sent.'}
        $op.Status='Attempting';Write-AtomicJson $path $r
        try {
            Write-TidyLog ('Applying setting: '+$op.Label)
            if ($op.Kind -ceq 'MenuToggle') {Set-SetupMenuValue $r.Identity $op.Name $op.Before $op.After}
            else {Set-ScopedSetting $op.After}
            Assert-ExpectedDeviceIdentity $r.Identity
            $now=Get-AutoOperationValue $r.Identity $op
            Assert-ExpectedDeviceIdentity $r.Identity
            if (-not (Test-AutoOperationMatch $op $now $op.After)) {throw 'Setup did not read back as requested.'}
            $op.Status='Done';Write-AtomicJson $path $r
            Write-TidyLog ('Verified '+$(if ($op.Kind -ceq 'MenuToggle') {'TV switch: '} else {'saved Android value: '})+$op.Label)
        } catch {
            $op.Status='Unconfirmed';$op.Error=$_.Exception.Message;Write-AtomicJson $path $r
            throw ('Suggested setup stopped. Undo can check or restore attempted changes. '+$_.Exception.Message)
        }
    }
    $r.Finished=(@($r.Operations | Where-Object Status -ne 'Done').Count -eq 0);Write-AtomicJson $path $r
    return $path
}
function Invoke-AutoSetupUndo([string]$Path) {
    $r=Read-AutoSetupRecord $Path;Assert-DeviceReady;Assert-SetupReady $r.Identity
    $ops=@($r.Operations | Where-Object {$_.Status -notin @('Pending','Refused') -and $_.UndoStatus -ne 'Restored'})
    # Preflight the whole group before restoring any field.
    foreach ($op in $ops) {
        $now=Get-AutoOperationValue $r.Identity $op;Assert-SetupReady $r.Identity
        if (-not (Test-AutoOperationMatch $op $now $op.Before) -and -not (Test-AutoOperationMatch $op $now $op.After)) {throw 'A setup value changed outside this record. Restore stopped before writing.'}
    }
    [array]::Reverse($ops)
    foreach ($op in $ops) {
        if ($script:CancelRequested) {break}
        try {
            Assert-SetupReady $r.Identity;$now=Get-AutoOperationValue $r.Identity $op;Assert-SetupReady $r.Identity
            if (-not (Test-AutoOperationMatch $op $now $op.Before)) {
                if (-not (Test-AutoOperationMatch $op $now $op.After)) {throw 'An outside setup change was left for review.'}
                if ($op.Kind -ceq 'MenuToggle') {Set-SetupMenuValue $r.Identity $op.Name $op.After $op.Before}
                else {Set-ScopedSetting $op.Before}
            }
            Assert-ExpectedDeviceIdentity $r.Identity
            $now=Get-AutoOperationValue $r.Identity $op
            Assert-ExpectedDeviceIdentity $r.Identity
            if (-not (Test-AutoOperationMatch $op $now $op.Before)) {throw 'The original setup value could not be verified.'}
            $op.UndoStatus='Restored';$op.Error='';Write-AtomicJson $Path $r
        } catch {$op.UndoStatus='Needs review';$op.Error=$_.Exception.Message;Write-AtomicJson $Path $r;throw}
    }
    $remaining=@($r.Operations | Where-Object {$_.Status -notin @('Pending','Refused') -and $_.UndoStatus -ne 'Restored'}).Count
    if ($remaining) {Write-TidyLog "Settings Undo stopped: $remaining attempted change(s) still need checking or restoring. Retry this same record."}
    else {Write-TidyLog 'Recorded settings choices restored. Account or firmware policies may change them later.'}
}
function Get-AutoSetupVerification([string]$Path) {
    $r=Read-AutoSetupRecord $Path;Assert-DeviceReady;Assert-SetupReady $r.Identity
    $lines=@('Suggested setup check. Menu inspection opens Settings on the TV; no preference is changed.')
    foreach ($op in $r.Operations) {
        if ($script:CancelRequested) {$lines+=@('Check stopped. Remaining choices were not inspected.');break}
        if ($op.Status -in @('Pending','Refused') -or $op.UndoStatus -eq 'Restored') {continue}
        try {
            $now=Get-AutoOperationValue $r.Identity $op;Assert-ExpectedDeviceIdentity $r.Identity
            $state=if (Test-AutoOperationMatch $op $now $op.After) {'Matches requested value'} else {'Different now'}
            $lines+=@($op.Label+': '+$state)
        } catch {Assert-ExpectedDeviceIdentity $r.Identity;$lines+=@($op.Label+': unreadable')}
    };return $lines -join "`r`n"
}
