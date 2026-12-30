package org.firetvtidy.apps;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import java.util.*;

/** Immutable catalogue snapshots. Call scan only from the catalogue worker. */
public final class AppCatalogue {
    public static final class Entry {
        final String pkg,label,category,resourceIdentity;
        final ComponentName component;
        final boolean system;
        final ResolveInfo info;
        Entry(ResolveInfo r,String category,String identity,String label) {
            info=r;pkg=r.activityInfo.packageName;this.label=label;this.category=category;
            component=new ComponentName(pkg,r.activityInfo.name);resourceIdentity=identity;
            system=(r.activityInfo.applicationInfo.flags & (ApplicationInfo.FLAG_SYSTEM|ApplicationInfo.FLAG_UPDATED_SYSTEM_APP))!=0;
        }
        String iconKey(int size) { return pkg+"\n"+component.getClassName()+"\n"+resourceIdentity+"\n"+label+"\n"+size; }
        boolean same(Entry other){
            return other!=null && pkg.equals(other.pkg)&&category.equals(other.category)&&component.equals(other.component)&&
                label.equals(other.label)&&resourceIdentity.equals(other.resourceIdentity)&&system==other.system;
        }
    }
    private static String metadata(ResolveInfo r) {
        ApplicationInfo a=r.activityInfo.applicationInfo;
        // On ordinary app updates Android changes the package resource path. A system image update
        // creates a fresh process; nonlocalized labels and component resources also participate.
        return String.valueOf(a.sourceDir)+"|"+a.publicSourceDir+"|"+Arrays.toString(a.splitSourceDirs)+"|"+
               a.icon+"|"+a.banner+"|"+a.labelRes+"|"+a.nonLocalizedLabel+"|"+r.activityInfo.icon+"|"+r.activityInfo.banner+"|"+
               r.activityInfo.labelRes+"|"+r.activityInfo.nonLocalizedLabel+"|"+r.icon+"|"+r.labelRes+"|"+
               r.nonLocalizedLabel+"|"+r.resolvePackageName+"|"+r.activityInfo.name;
    }
    static ArrayList<Entry> scan(Activity activity,List<Entry> previous) {
        PackageManager pm=activity.getPackageManager();
        Map<String,Entry> old=new HashMap<>();
        for(Entry e:previous)old.put(e.pkg,e);
        LinkedHashMap<String,Entry> entries=new LinkedHashMap<>();
        for(String category:new String[]{Intent.CATEGORY_LEANBACK_LAUNCHER,Intent.CATEGORY_LAUNCHER}) {
            if(Thread.currentThread().isInterrupted())return new ArrayList<>();
            Intent query=new Intent(Intent.ACTION_MAIN).addCategory(category);
            List<ResolveInfo> results=new ArrayList<>(pm.queryIntentActivities(query,0));
            for(Iterator<ResolveInfo> it=results.iterator();it.hasNext();){
                ResolveInfo r=it.next();
                if(r==null||r.activityInfo==null||r.activityInfo.applicationInfo==null||
                   r.activityInfo.packageName==null||r.activityInfo.name==null)it.remove();
            }
            Collections.sort(results,(a,b)->{
                int p=a.activityInfo.packageName.compareTo(b.activityInfo.packageName);
                return p!=0?p:a.activityInfo.name.compareTo(b.activityInfo.name);
            });
            for(ResolveInfo r:results){
                if(Thread.currentThread().isInterrupted())return new ArrayList<>();
                if(!r.activityInfo.enabled||!r.activityInfo.exported||!r.activityInfo.applicationInfo.enabled)continue;
                String pkg=r.activityInfo.packageName;
                if(pkg.equals(activity.getPackageName())||pkg.equals("org.firetvtidy.settings")||entries.containsKey(pkg))continue;
                if(r.activityInfo.permission!=null && activity.checkCallingOrSelfPermission(r.activityInfo.permission)!=PackageManager.PERMISSION_GRANTED)continue;
                String identity=metadata(r);Entry cached=old.get(pkg);
                String label;
                if(cached!=null&&r.activityInfo.applicationInfo.sourceDir!=null&&cached.resourceIdentity.equals(identity)
                    && cached.category.equals(category)){label=cached.label;}
                else {
                    try {CharSequence l=r.loadLabel(pm);label=l==null||l.toString().trim().isEmpty()?pkg:l.toString();}
                    catch(RuntimeException badLabel){label=pkg;}
                }
                entries.put(pkg,new Entry(r,category,identity,label));
            }
        }
        ArrayList<Entry> result=new ArrayList<>(entries.values());
        Collections.sort(result,(a,b)->{int n=a.label.compareToIgnoreCase(b.label);return n!=0?n:a.pkg.compareTo(b.pkg);});
        return result;
    }
    static boolean same(List<Entry> first,List<Entry> second) {
        if(first.size()!=second.size())return false;
        for(int i=0;i<first.size();i++)if(!first.get(i).same(second.get(i)))return false;
        return true;
    }
    private AppCatalogue(){}
}
