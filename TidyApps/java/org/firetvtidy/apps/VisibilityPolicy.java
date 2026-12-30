package org.firetvtidy.apps;

import java.util.Arrays;
import java.util.HashSet;
import java.util.Locale;
import java.util.Set;

/** Visibility is local to Tidy Apps. We never disable, hide or uninstall an Android package. */
public final class VisibilityPolicy {
    public static final int DEFAULT = 0, SHOW = 1, HIDE = 2;
    private static final Set<String> KNOWN = new HashSet<>(Arrays.asList(
        "com.amazon.amazonvideo.livingroom","com.amazon.avod","com.amazon.avod.thirdpartyclient",
        "com.amazon.firebat","com.amazon.bueller.music","com.amazon.bueller.photos",
        "com.amazon.dummy.music","com.amazon.hedwig","com.amazon.spiderpork",
        "com.amazon.tahoe","com.amazon.tv.earlyaccess","com.amazon.tv.launcher",
        "com.amazon.firehomestarter","com.amazon.firetv.troubleshooting",
        // Exact Netflix Android TV and mobile/older-install packages, not a label or prefix.
        "com.netflix.ninja","com.netflix.mediaclient",
        "com.acb.nvplayer","com.player.bear","info.t4w.vp",
        // Explicitly requested default visibility. No system package or service is modified.
        "com.amazon.smarthomemapviewapp","com.amazon.ftv.screensaver","com.amazon.ssm","uk.co.uktv.dave",
        // Projectivy remains installed and can be shown again in Manage apps.
        "com.spocky.projengmenu"));
    private static final Set<String> AMAZON_LABELS = new HashSet<>(Arrays.asList(
        "amazon luna","luna","prime video","amazon music","amazon kids","amazon kids+",
        "amazon photos","fire tv troubleshooting","amazon tv early access","amazon fire tv early access","fire tv early access",
        "early access","news","amazon news","news by fire tv","fire tv channels","you","home","amazon home","fire tv home"));
    private static final Set<String> SILK = new HashSet<>(Arrays.asList("com.amazon.cloud9","com.amazon.tv.website_launcher"));
    public static boolean alwaysShown(String pkg) {return SILK.contains(pkg);}
    public static boolean isDefaultHidden(String pkg, String label, boolean systemApp) {
        if (alwaysShown(pkg)) return false;
        if (KNOWN.contains(pkg)) return true;
        return systemApp && pkg.startsWith("com.amazon.") &&
            AMAZON_LABELS.contains(label.trim().toLowerCase(Locale.ROOT).replaceAll("\\s+", " "));
    }
    public static boolean visible(String pkg, String label, boolean systemApp, int override) {
        if (alwaysShown(pkg)) return true;
        if (override == SHOW) return true;
        if (override == HIDE) return false;
        return !isDefaultHidden(pkg,label,systemApp);
    }
    private VisibilityPolicy() {}
}
