package org.firetvtidy.apps;

import android.content.Context;
import android.content.ContextWrapper;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkInfo;
import android.net.wifi.WifiInfo;
import android.net.wifi.WifiManager;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowConnectivityManager;
import org.robolectric.shadows.ShadowNetworkCapabilities;
import org.robolectric.shadows.ShadowNetworkInfo;
import org.robolectric.shadows.ShadowWifiInfo;
import org.robolectric.Shadows;
import static org.junit.Assert.*;

/** Actual Android framework fixtures; no physical network or TV accessed. */
@SuppressWarnings("deprecation")
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 28)
public class NetworkStatusFrameworkTest {
    private Context context() { return RuntimeEnvironment.getApplication(); }
    private ConnectivityManager connectivity() { return (ConnectivityManager) context().getSystemService(Context.CONNECTIVITY_SERVICE); }
    private void active(int type, int... transports) {
        ConnectivityManager cm = connectivity();
        ShadowConnectivityManager shadow = Shadows.shadowOf(cm);
        NetworkInfo info = ShadowNetworkInfo.newInstance(NetworkInfo.DetailedState.CONNECTED, type, 0, true, NetworkInfo.State.CONNECTED);
        shadow.setActiveNetworkInfo(info);
        Network active = cm.getActiveNetwork();
        assertNotNull("test fixture creates active network", active);
        NetworkCapabilities caps = ShadowNetworkCapabilities.newInstance();
        for (int transport : transports) Shadows.shadowOf(caps).addTransportType(transport);
        shadow.setNetworkCapabilities(active, caps);
    }
    private void rssi(int value) {
        WifiInfo info = ShadowWifiInfo.newInstance();
        Shadows.shadowOf(info).setRssi(value);
        WifiManager wm = (WifiManager) context().getSystemService(Context.WIFI_SERVICE);
        Shadows.shadowOf(wm).setConnectionInfo(info);
    }
    private static void verify(NetworkStatus status, NetworkStatus.Kind kind, int bars) {
        assertEquals(kind, status.kind); assertEquals(bars, status.bars);
        assertFalse(status.label().isEmpty());
        assertTrue(status.accessibilityLabel().endsWith("Open network settings."));
    }
    @Test public void realFrameworkWifiLevelsAndRedactedValues() {
        active(ConnectivityManager.TYPE_WIFI, NetworkCapabilities.TRANSPORT_WIFI);
        int[] signal = {-110, -88, -76, -65, -51, -127, Integer.MIN_VALUE, 0, 10};
        int[] bars = {0, 1, 2, 3, 4, -1, -1, -1, -1};
        for (int i = 0; i < signal.length; i++) {
            rssi(signal[i]); verify(NetworkStatus.read(context()), NetworkStatus.Kind.WIFI, bars[i]);
        }
    }
    @Test public void noDefaultNetworkAndEthernetUseNoWifiRead() {
        Shadows.shadowOf(connectivity()).setActiveNetworkInfo(null);
        Context forbiddenWifi = new ContextWrapper(context()) {
            @Override public Context getApplicationContext() { return this; }
            @Override public Object getSystemService(String service) {
                if (Context.WIFI_SERVICE.equals(service)) throw new AssertionError("Wi-Fi service accessed for non-Wi-Fi connection");
                return super.getSystemService(service);
            }
        };
        verify(NetworkStatus.read(forbiddenWifi), NetworkStatus.Kind.DISCONNECTED, -1);
        active(ConnectivityManager.TYPE_ETHERNET, NetworkCapabilities.TRANSPORT_ETHERNET);
        verify(NetworkStatus.read(forbiddenWifi), NetworkStatus.Kind.ETHERNET, -1);
        active(ConnectivityManager.TYPE_MOBILE, NetworkCapabilities.TRANSPORT_CELLULAR);
        verify(NetworkStatus.read(forbiddenWifi), NetworkStatus.Kind.OTHER, -1);
        active(ConnectivityManager.TYPE_VPN, NetworkCapabilities.TRANSPORT_VPN, NetworkCapabilities.TRANSPORT_WIFI);
        verify(NetworkStatus.read(forbiddenWifi), NetworkStatus.Kind.OTHER, -1);
    }
    @Test public void missingAndDeniedServicesNeverInventSignal() {
        verify(NetworkStatus.read(null), NetworkStatus.Kind.UNKNOWN, -1);
        Context denied = new ContextWrapper(context()) {
            @Override public Object getSystemService(String service) { throw new SecurityException("fixture permission denied"); }
        };
        verify(NetworkStatus.read(denied), NetworkStatus.Kind.UNKNOWN, -1);
        Context missing = new ContextWrapper(context()) {
            @Override public Object getSystemService(String service) { return null; }
        };
        verify(NetworkStatus.read(missing), NetworkStatus.Kind.UNKNOWN, -1);
        active(ConnectivityManager.TYPE_WIFI, NetworkCapabilities.TRANSPORT_WIFI);
        Context deniedWifi = new ContextWrapper(context()) {
            @Override public Context getApplicationContext() {return this;}
            @Override public Object getSystemService(String service) {
                if (Context.WIFI_SERVICE.equals(service)) throw new SecurityException("fixture Wi-Fi permission denied");
                return super.getSystemService(service);
            }
        };
        verify(NetworkStatus.read(deniedWifi), NetworkStatus.Kind.WIFI, -1);
        Shadows.shadowOf(connectivity()).setNetworkCapabilities(connectivity().getActiveNetwork(), null);
        verify(NetworkStatus.read(context()), NetworkStatus.Kind.UNKNOWN, -1);
    }
    @Test public void legacyMinSdkBranchOnFrameworkFixture() {
        active(ConnectivityManager.TYPE_WIFI, NetworkCapabilities.TRANSPORT_WIFI);
        rssi(-63);
        verify(NetworkStatus.readForSdk(context(), 22), NetworkStatus.Kind.WIFI, 3);
        active(ConnectivityManager.TYPE_ETHERNET, NetworkCapabilities.TRANSPORT_ETHERNET);
        verify(NetworkStatus.readForSdk(context(), 22), NetworkStatus.Kind.ETHERNET, -1);
        Shadows.shadowOf(connectivity()).setActiveNetworkInfo(null);
        verify(NetworkStatus.readForSdk(context(), 22), NetworkStatus.Kind.DISCONNECTED, -1);
    }
    @Test public void pureRssiMappingBoundariesAndSemantics() {
        int previous = -1;
        for (int value = -126; value < 0; value++) {
            int bars = NetworkStatus.barsForRssi(value);
            assertTrue(bars >= 0 && bars <= 4 && bars >= previous);
            previous = bars;
        }
        assertEquals(-1, NetworkStatus.barsForRssi(-127));
        assertEquals(-1, NetworkStatus.barsForRssi(Integer.MIN_VALUE));
        assertEquals(-1, NetworkStatus.barsForRssi(0));
        assertEquals(-1, NetworkStatus.barsForRssi(Integer.MAX_VALUE));
        assertTrue(NetworkStatus.wifi(-55).accessibilityLabel().contains("4 of 4"));
        assertTrue(NetworkStatus.wifi(-127).accessibilityLabel().contains("unavailable"));
    }
}
