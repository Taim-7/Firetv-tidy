package org.firetvtidy.apps;

import android.app.role.RoleManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.os.Build;
import android.provider.Settings;

/** Optional standard Android Home-role route. Never grants a role or changes a setting itself. */
final class HomeRoleRoute {
    static final int UNKNOWN=-1,NOT_HELD=0,HELD=1;
    static final class Plan {
        final Intent recovery,request;
        final int held;
        Plan(Intent recovery,Intent request,int held){this.recovery=recovery;this.request=request;this.held=held;}
        String recoveryKey(){return recovery.getComponent().flattenToString();}
    }
    private static boolean accessible(Context c,ResolveInfo r){
        if(!HomePicker.systemActivity(r))return false;
        ActivityInfo a=r.activityInfo;
        return a.packageName.equals(a.applicationInfo.packageName)&&
            (a.permission==null||a.permission.isEmpty()||c.checkSelfPermission(a.permission)==PackageManager.PERMISSION_GRANTED);
    }
    private static boolean stock(Context c){
        ResolveInfo r=c.getPackageManager().resolveActivity(HomePicker.homeIntent().setPackage("com.amazon.tv.launcher"),PackageManager.MATCH_DEFAULT_ONLY);
        return accessible(c,r)&&"com.amazon.tv.launcher".equals(r.activityInfo.packageName);
    }
    private static boolean settingsOwner(String s){return "com.android.settings".equals(s)||"com.amazon.tv.settings".equals(s)||"com.amazon.tv.settings.v2".equals(s)||"com.amazon.tv.launcher".equals(s);}
    private static boolean permissionController(String s){return "com.android.permissioncontroller".equals(s)||"com.google.android.permissioncontroller".equals(s)||"com.android.packageinstaller".equals(s);}
    static int held(Context c){
        if(Build.VERSION.SDK_INT<29)return UNKNOWN;
        try{RoleManager roles=c.getSystemService(RoleManager.class);return roles!=null&&roles.isRoleAvailable(RoleManager.ROLE_HOME)?(roles.isRoleHeld(RoleManager.ROLE_HOME)?HELD:NOT_HELD):UNKNOWN;}
        catch(RuntimeException unavailable){return UNKNOWN;}
    }
    /** A resolver is only a candidate: user MUST verify an actual Home/stock picker before consenting. */
    static Plan probe(Context c){
        if(Build.VERSION.SDK_INT<29)return null;
        try{
            // Don't compete with the existing, symmetric normal Home picker.
            if(HomePicker.picker(c)!=null||!stock(c))return null;
            RoleManager roles=c.getSystemService(RoleManager.class);
            if(roles==null||!roles.isRoleAvailable(RoleManager.ROLE_HOME))return null;
            int held=roles.isRoleHeld(RoleManager.ROLE_HOME)?HELD:NOT_HELD;
            PackageManager pm=c.getPackageManager();
            Intent restore=new Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS);
            ResolveInfo recovery=pm.resolveActivity(restore,PackageManager.MATCH_DEFAULT_ONLY);
            if(!accessible(c,recovery)||!settingsOwner(recovery.activityInfo.packageName))return null;
            restore.setComponent(new ComponentName(recovery.activityInfo.packageName,recovery.activityInfo.name));
            // When Dwell holds this role, only present the normal default-app Settings recovery UI.
            if(held==HELD)return new Plan(restore,null,held);
            if(HomePicker.selected(c)==HomePicker.UNKNOWN)return null;
            Intent consent=roles.createRequestRoleIntent(RoleManager.ROLE_HOME);
            if(consent==null||!permissionController(consent.getPackage()))return null;
            ResolveInfo controller=pm.resolveActivity(consent,PackageManager.MATCH_DEFAULT_ONLY);
            if(!accessible(c,controller)||!consent.getPackage().equals(controller.activityInfo.packageName))return null;
            consent.setComponent(new ComponentName(controller.activityInfo.packageName,controller.activityInfo.name));
            return new Plan(restore,consent,held);
        }catch(RuntimeException unavailable){return null;}
    }
    static boolean available(Context c){return probe(c)!=null;}
    /** Called only after explicit on-TV recovery confirmation; re-check system components and role. */
    static Intent verifiedRequest(Context c,boolean confirmed,String recoveryKey){
        if(!confirmed||recoveryKey==null||recoveryKey.isEmpty())return null;
        Plan fresh=probe(c);
        return fresh!=null&&fresh.held==NOT_HELD&&fresh.request!=null&&recoveryKey.equals(fresh.recoveryKey())?fresh.request:null;
    }
    /** Never disable an alias already selected or a held/unconfirmed role. */
    static boolean rollbackCandidate(boolean enabledByRequest,int held,int selected){
        return enabledByRequest&&held==NOT_HELD&&HomePicker.canDisable(selected);
    }
    static boolean restoreCandidate(int held,int selected){return held==NOT_HELD&&HomePicker.canDisable(selected);}
    private HomeRoleRoute(){}
}
