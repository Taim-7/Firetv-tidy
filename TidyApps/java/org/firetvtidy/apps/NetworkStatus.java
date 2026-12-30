package org.firetvtidy.apps;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkInfo;
import android.net.wifi.WifiInfo;
import android.net.wifi.WifiManager;
import android.os.Build;

/** Read-only snapshot of the active default connection; does not test internet reachability. */
@SuppressWarnings("deprecation")
public final class NetworkStatus {
    public enum Kind { WIFI, ETHERNET, OTHER, DISCONNECTED, UNKNOWN }

    public final Kind kind;
    /** 0–4 measured Wi-Fi levels, or -1 if unavailable/not a known Wi-Fi signal. */
    public final int bars;

    private NetworkStatus(Kind kind, int bars) {
        this.kind = kind;
        this.bars = kind == Kind.WIFI && bars >= 0 && bars <= 4 ? bars : -1;
    }

    public static NetworkStatus of(Kind kind) {
        return new NetworkStatus(kind == null ? Kind.UNKNOWN : kind, -1);
    }

    public static NetworkStatus wifi(int rssiDbm) {
        return new NetworkStatus(Kind.WIFI, barsForRssi(rssiDbm));
    }

    /** Five inclusive levels across the conventional Wi-Fi -100 to -55 dBm range. */
    public static int barsForRssi(int rssiDbm) {
        // Android's invalid RSSI is -127; unspecified NetworkCapabilities strength is MIN_VALUE.
        // Refuse impossible/non-negative/redacted values rather than displaying invented strength.
        if (rssiDbm <= -127 || rssiDbm >= 0) return -1;
        if (rssiDbm <= -100) return 0;
        if (rssiDbm >= -55) return 4;
        return (rssiDbm + 100) * 4 / 45;
    }

    public String label() {
        switch (kind) {
            case WIFI: return bars < 0 ? "Wi-Fi (unknown strength)" : "Wi-Fi";
            case ETHERNET: return "Ethernet";
            case OTHER: return "Network";
            case DISCONNECTED: return "Disconnected";
            default: return "Network unknown";
        }
    }

    public String accessibilityLabel() {
        switch (kind) {
            case WIFI: return bars < 0 ? "Wi-Fi connected, signal strength unavailable. Open network settings."
                    : "Wi-Fi connected, signal " + bars + " of 4 bars. Open network settings.";
            case ETHERNET: return "Ethernet connected. Open network settings.";
            case OTHER: return "Another network connection is active. Open network settings.";
            case DISCONNECTED: return "No active network connection. Open network settings.";
            default: return "Network connection unknown. Open network settings.";
        }
    }

    public static NetworkStatus read(Context context) {
        return readForSdk(context, Build.VERSION.SDK_INT);
    }

    // The SDK argument is internal so the minSdk compatibility path can be fixture-tested.
    static NetworkStatus readForSdk(Context context, int sdk) {
        if (context == null) return of(Kind.UNKNOWN);
        try {
            ConnectivityManager cm = (ConnectivityManager) context.getSystemService(Context.CONNECTIVITY_SERVICE);
            if (cm == null) return of(Kind.UNKNOWN);
            if (sdk >= 23) {
                Network active = cm.getActiveNetwork();
                if (active == null) return of(Kind.DISCONNECTED);
                NetworkCapabilities caps = cm.getNetworkCapabilities(active);
                if (caps == null) return of(Kind.UNKNOWN);
                // VPN/mixed capabilities cannot reliably establish the underlying physical transport.
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return of(Kind.OTHER);
                boolean wifi = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI);
                boolean ethernet = caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET);
                if (wifi && ethernet) return of(Kind.OTHER);
                if (wifi) return readWifi(context, caps, sdk);
                if (ethernet) return of(Kind.ETHERNET);
                return of(Kind.OTHER);
            }
            // minSdk 22: active default connection only, no scan or remembered network access.
            NetworkInfo info = cm.getActiveNetworkInfo();
            if (info == null || !info.isConnected()) return of(Kind.DISCONNECTED);
            if (info.getType() == ConnectivityManager.TYPE_WIFI) return readWifi(context, null, sdk);
            if (info.getType() == ConnectivityManager.TYPE_ETHERNET) return of(Kind.ETHERNET);
            return of(Kind.OTHER);
        } catch (RuntimeException unavailable) {
            // Permission denied, service unavailable, or a concurrent framework state transition.
            return of(Kind.UNKNOWN);
        }
    }

    private static NetworkStatus readWifi(Context context, NetworkCapabilities caps, int sdk) {
        try {
            if (caps != null && sdk >= 29) {
                // Strength on an established Wi-Fi network is dBm, when the framework supplies it.
                int strength = caps.getSignalStrength();
                if (barsForRssi(strength) >= 0) return wifi(strength);
            }
            if (caps != null && sdk >= 31) {
                // When multiple Wi-Fi links coexist, don't use another link's global WifiInfo.
                // The TransportInfo of this active network can provide its own non-sensitive RSSI.
                Object transport = caps.getTransportInfo();
                return transport instanceof WifiInfo ? wifi(((WifiInfo) transport).getRssi()) : of(Kind.WIFI);
            }
            Context app = context.getApplicationContext();
            WifiManager wm = (WifiManager) (app == null ? context : app).getSystemService(Context.WIFI_SERVICE);
            if (wm == null) return of(Kind.WIFI);
            WifiInfo info = wm.getConnectionInfo();
            // Only RSSI is read. Never inspect SSID/BSSID/IP/MAC or saved network information.
            return info == null ? of(Kind.WIFI) : wifi(info.getRssi());
        } catch (RuntimeException unavailable) {
            // Connection type was already established; report unknown strength, not guessed bars.
            return of(Kind.WIFI);
        }
    }
}
