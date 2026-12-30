# Launcher-only shelf setup. No private Projectivy app data, ADB writes or package actions.
function Get-LauncherShelfGuide {
    # Exact on-screen names requested by the owner, not package identifiers.
    # These may include virtual launcher cards that have no uninstallable package.
    $hide=@('Amazon Luna','Prime Video','Fire TV troubleshooting','Amazon Music','Amazon Kids','Amazon Photos','Amazon TV Early Access','News')
    $keep=@('Silk','Projectivy Settings','Android Settings')
    return [pscustomobject]@{
        Hide=$hide
        Review=@('You','Home')
        Keep=$keep
        Text=@'
On the TV
1. Open Projectivy. Keep the settings gear visible (top right) and keep both Settings tiles. Open Android Settings once to check you can still reach it. If it returns to the launcher, use Tidy's Amazon Home / Settings recovery controls or turn Home replacement off.

2. From the top-right gear, choose Edit categories. Choose the Apps category, then Manage apps. Leave only the apps you actually use selected, including Silk if you browse. You can also add an Apps/Favourites category and select the apps to show there, keeping the Settings category visible.

3. To remove unwanted cards from a visible app row, highlight a card and hold Select. If Visibility > Hide is offered, use it. Repeat in each category where the unwanted card appears. If a card is offered by a built-in category instead, go back to Edit categories and turn off that individual category (only if you don't use anything in it). Never hide the Settings category or the top-right gear.

Suggested cards to hide, if present:
• Amazon Luna, Prime Video, Fire TV troubleshooting
• Amazon Music, Amazon Kids, Amazon Photos
• Amazon TV Early Access, News
• You and Home only if redundant. Keep one way to open Amazon Home.

A simpler home
Keep one app row plus Settings. In Edit categories, hide unused recommendation, input or other rows only once you are sure you don't use them. In Projectivy Launcher settings > Appearance, choose a static or plain background; avoid video backgrounds and large animations. New apps or restored cards may appear again: use Manage apps to remove them from the shelf.

Show an app again
Top-right gear > Edit categories > choose the previous category > Manage apps. Select the app to restore it and make the category visible if hidden. All Apps is not the right place to restore a card to a specific category.

Check before you finish
Open Silk (if installed), open Settings and return. Turn Home replacement off before trying Amazon Home, then press Home. Restore the override only if all recovery controls work.
'@
    }
}
function Show-LauncherShelfGuide {
    $guide=Get-LauncherShelfGuide
    $null=Confirm-Plan 'Tidy Projectivy apps' $guide.Text 'Close' -ReadOnly
}
