package org.firetvtidy.apps;
public class VisibilityPolicyTest {
    private static int count;
    private static void check(boolean expected,String p,String label,boolean sys,int state){
        count++;if(VisibilityPolicy.visible(p,label,sys,state)!=expected)throw new AssertionError(p+" "+label+" "+state);
    }
    public static void main(String[]args){
        String[] amazon={"com.amazon.amazonvideo.livingroom","com.amazon.avod","com.amazon.avod.thirdpartyclient","com.amazon.firebat","com.amazon.bueller.music","com.amazon.bueller.photos","com.amazon.dummy.music","com.amazon.hedwig","com.amazon.spiderpork","com.amazon.tahoe","com.amazon.tv.earlyaccess","com.amazon.tv.launcher","com.amazon.firehomestarter"};
        for(String pkg:amazon){check(false,pkg,"Localized name",true,0);check(true,pkg,"Localized name",true,1);check(false,pkg,"Localized name",true,2);}
        for(String label:new String[]{"Fire TV Troubleshooting","News","Early Access","  Amazon TV   Early Access ","You","Home","Prime Video","Luna","Amazon Music","Amazon Kids+","Fire TV Channels","Amazon Photos","Amazon News","Amazon Fire TV Early Access"}){
            check(false,"com.amazon.unknown",label,true,0);check(true,"com.amazon.unknown",label,true,1);
            check(true,"org.sample.news",label,true,0);check(true,"com.amazon.unknown",label,false,0);
        }
        check(true,"com.amazon.tv.settings.v2","Fire TV Settings",true,0);
        check(true,"com.amazon.tv.quicksettings","Settings",true,0);
        check(true,"com.amazon.whad","Multi-room music",true,0);
        check(true,"com.amazon.unknown","Hometown News and Weather",true,0);
        check(true,"com.amazon.unknown","News reader",true,0);
        check(true,"com.amazon.cloud9","Amazon Silk",true,2);
        check(true,"com.amazon.tv.website_launcher","Home",true,2);
        check(true,"org.sample.home","Home",false,0);
        check(false,"org.sample.home","Home",false,2);
        check(true,"org.sample.home","Home",false,1);
        check(true,"org.sample.home","Home",false,93);
        for(String pkg:new String[]{"com.netflix.ninja","com.netflix.mediaclient"})for(boolean sys:new boolean[]{false,true}){
            check(false,pkg,"Localized Netflix",sys,0);check(true,pkg,"Localized Netflix",sys,1);check(false,pkg,"Localized Netflix",sys,2);
        }
        for(String pkg:new String[]{"org.sample.netflix","com.netflix.ninja.preview","com.netflix.partner.activation","com.amazon.sample.netflix","org.netflix"}){
            check(true,pkg,"Netflix",false,0);check(true,pkg,"Netflix",true,0);
        }
        for(String pkg:new String[]{"com.acb.nvplayer","com.player.bear"})for(boolean sys:new boolean[]{false,true}){
            check(false,pkg,"Localized player",sys,0);check(true,pkg,"Localized player",sys,1);check(false,pkg,"Localized player",sys,2);
        }
        check(true,"org.sample.player","NV Player",false,0);
        check(true,"org.sample.bear","Bear Player",true,0);
        for(boolean system:new boolean[]{false,true}){
            check(false,"info.t4w.vp","URL Video Player",system,0);
            check(true,"info.t4w.vp","URL Video Player",system,1);
            check(false,"info.t4w.vp","URL Video Player",system,2);
            check(true,"org.sample.urlplayer","URL Video Player",system,0);
        }
        for(boolean system:new boolean[]{false,true}){
            check(false,"com.spocky.projengmenu","Localized Projectivy",system,0);
            check(true,"com.spocky.projengmenu","Localized Projectivy",system,1);
            check(false,"com.spocky.projengmenu","Localized Projectivy",system,2);
            check(true,"org.sample.projectivy","Projectivy",system,0);
            check(true,"com.spocky.projengmenu.preview","Projectivy",system,0);
            check(true,"com.spocky.anotherapp","Projectivy",system,0);
        }
        for(String pkg:new String[]{"com.amazon.smarthomemapviewapp","com.amazon.ftv.screensaver","com.amazon.ssm","uk.co.uktv.dave"})for(boolean system:new boolean[]{false,true}){
            check(false,pkg,"Other locale",system,0);check(true,pkg,"Other locale",system,1);check(false,pkg,"Other locale",system,2);
            check(true,pkg+".preview","Other locale",system,0);
        }
        for(boolean system:new boolean[]{false,true}){
            check(false,"com.amazon.firetv.troubleshooting","Localized label",system,0);
            check(true,"com.amazon.firetv.troubleshooting","Localized label",system,1);
            check(false,"com.amazon.firetv.troubleshooting","Localized label",system,2);
            check(true,"com.amazon.firetv.troubleshooting.preview","Localized label",system,0);
        }
        System.out.println(count+" visibility policy cases passed.");
    }
}
