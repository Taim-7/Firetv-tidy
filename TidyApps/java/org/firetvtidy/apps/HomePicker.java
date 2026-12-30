package org.firetvtidy.apps;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.provider.Settings;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;
/** Capability-checked normal Android settings, never sets a preferred activity or grants a role. */
final class HomePicker {
    static final int UNKNOWN=0,DWELL=1,OTHER=2,UNSELECTED=3;
    private static final Set<String> SYSTEM_PICKER_PACKAGES=new HashSet<>(Arrays.asList(
        "com.android.settings","com.amazon.tv.settings.v2","com.amazon.tv.settings","com.amazon.tv.launcher"));
    static ComponentName alias(Context c){return new ComponentName(c.getPackageName(),c.getPackageName()+".HomeAlias");}
    static Intent homeIntent(){return new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);}
    static boolean systemActivity(ResolveInfo r){
        ActivityInfo a=r==null?null:r.activityInfo;
        return a!=null&&a.name!=null&&a.packageName!=null&&a.enabled&&a.exported&&a.applicationInfo!=null&&a.applicationInfo.enabled&&
            (a.applicationInfo.flags&(ApplicationInfo.FLAG_SYSTEM|ApplicationInfo.FLAG_UPDATED_SYSTEM_APP))!=0;
    }
    static Intent picker(Context c){
        try{
            PackageManager pm=c.getPackageManager();
            if(!pm.hasSystemFeature("android.software.home_screen"))return null;
            ResolveInfo stock=pm.resolveActivity(homeIntent().setPackage("com.amazon.tv.launcher"),PackageManager.MATCH_DEFAULT_ONLY);
            ResolveInfo picker=pm.resolveActivity(new Intent(Settings.ACTION_HOME_SETTINGS),PackageManager.MATCH_DEFAULT_ONLY);
            if(!systemActivity(stock)||!"com.amazon.tv.launcher".equals(stock.activityInfo.packageName)||
               !systemActivity(picker)||!SYSTEM_PICKER_PACKAGES.contains(picker.activityInfo.packageName)||selected(c)==UNKNOWN)return null;
            // Explicitly target the system-resolved settings component, never an arbitrary app.
            return new Intent(Settings.ACTION_HOME_SETTINGS).setComponent(new ComponentName(picker.activityInfo.packageName,picker.activityInfo.name));
        }catch(RuntimeException unavailable){return null;}
    }
    static int selected(Context c){
        try{
            PackageManager pm=c.getPackageManager();ResolveInfo r=pm.resolveActivity(homeIntent(),PackageManager.MATCH_DEFAULT_ONLY);
            if(r==null||r.activityInfo==null)return UNKNOWN;
            ActivityInfo a=r.activityInfo;
            if(alias(c).equals(new ComponentName(a.packageName,a.name)))return DWELL;
            // Real Android ResolverActivity is not a selected Home.
            if("android".equals(a.packageName)&&"com.android.internal.app.ResolverActivity".equals(a.name))return UNSELECTED;
            for(ResolveInfo candidate:pm.queryIntentActivities(homeIntent(),PackageManager.MATCH_DEFAULT_ONLY)){
                ActivityInfo ca=candidate.activityInfo;
                if(ca!=null&&ca.enabled&&ca.exported&&a.packageName.equals(ca.packageName)&&a.name.equals(ca.name))return OTHER;
            }
        }catch(RuntimeException unavailable){}
        return UNKNOWN;
    }
    static boolean isEnabled(Context c){
        return c.getPackageManager().getComponentEnabledSetting(alias(c))==PackageManager.COMPONENT_ENABLED_STATE_ENABLED;
    }
    static void enable(Context c,boolean enabled){
        c.getPackageManager().setComponentEnabledSetting(alias(c),enabled?PackageManager.COMPONENT_ENABLED_STATE_ENABLED:PackageManager.COMPONENT_ENABLED_STATE_DISABLED,PackageManager.DONT_KILL_APP);
    }
    static boolean canDisable(int observed){return observed==OTHER||observed==UNSELECTED;}
    private HomePicker(){}
}
