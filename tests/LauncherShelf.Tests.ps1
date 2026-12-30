$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../App/LauncherShelf.ps1')
function Assert-True($value,[string]$message) {
    if (-not $value) {throw $message}
}
$plan=Get-LauncherShelfGuide
foreach ($label in @('Amazon Luna','Prime Video','Fire TV troubleshooting','Amazon Music','Amazon Kids','Amazon Photos','Amazon TV Early Access','News')) {
    Assert-True ($plan.Hide -contains $label) ('Hide suggestion missing: '+$label)
    Assert-True ($plan.Text.Contains($label)) ('Guide omits: '+$label)
}
foreach ($label in @('Silk','Projectivy Settings','Android Settings')) {
    Assert-True ($plan.Hide -notcontains $label -and $plan.Keep -contains $label) ('Essential card in wrong set: '+$label)
}
foreach ($label in @('You','Home')) {
    Assert-True ($plan.Hide -notcontains $label -and $plan.Review -contains $label) ('Ambiguous card should not be hidden by default: '+$label)
}
Assert-True ($plan.Text.Contains('Edit categories > choose the previous category > Manage apps')) 'No hidden category restore route'
Assert-True ($plan.Text.Contains('Never hide the Settings category or the top-right gear.')) 'Settings escape is not protected'
Assert-True ($plan.Text.Contains('Turn Home replacement off before trying Amazon Home')) 'Amazon Home escape is missing'
# Exercise the actual entry point with the modal boundary substituted.
$script:dialogs=@()
function Confirm-Plan([string]$Title,[string]$Text,[string]$ButtonText,[switch]$ReadOnly) {
    $script:dialogs+=@([pscustomobject]@{Title=$Title;Text=$Text;ReadOnly=[bool]$ReadOnly})
    return $false
}
Show-LauncherShelfGuide
Assert-True ($script:dialogs.Count -eq 1 -and $script:dialogs[0].ReadOnly) 'Entry point failed to show one read-only dialog'
Assert-True ($script:dialogs[0].Text -ceq $plan.Text) 'Entry point did not use current guide'
# No hidden command invocation or package-changing methods in this module.
$tokens=$null;$parseErrors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '../App/LauncherShelf.ps1'),[ref]$tokens,[ref]$parseErrors)
Assert-True ($parseErrors.Count -eq 0) 'Launcher shelf script does not parse'
$commands=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.CommandAst]},$true)|ForEach-Object {$_.GetCommandName()})
Assert-True (@($commands|Where-Object {$_ -cnotin @('Get-LauncherShelfGuide','Confirm-Plan')}).Count -eq 0) 'Unexpected command in read-only launcher shelf route'
'Launcher shelf route: PASS (read-only guide; protected cards; hide/restore paths)'
