package org.firetvtidy.apps;

import android.content.Context;
import android.content.ContextWrapper;
import android.net.ConnectivityManager;
import android.net.NetworkCapabilities;
import android.net.NetworkInfo;
import android.net.wifi.WifiInfo;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.Shadows;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowNetworkCapabilities;
import org.robolectric.shadows.ShadowNetworkInfo;
import org.robolectric.shadows.ShadowWifiInfo;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;
import static org.junit.Assert.*;

/** Actual modern framework fixture, simulating concurrently connected links without reading the host. */
@SuppressWarnings("deprecation")
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class NetworkStatusModernFrameworkTest {
    @Test public void transportSpecificAndCapabilityRssiNeverSubstituteOtherLink() {
        Context app = RuntimeEnvironment.getApplication();
        ConnectivityManager cm = (ConnectivityManager) app.getSystemService(Context.CONNECTIVITY_SERVICE);
        Shadows.shadowOf(cm).setActiveNetworkInfo(ShadowNetworkInfo.newInstance(NetworkInfo.DetailedState.CONNECTED,
                ConnectivityManager.TYPE_WIFI, 0, true, NetworkInfo.State.CONNECTED));
        NetworkCapabilities caps = ShadowNetworkCapabilities.newInstance();
        Shadows.shadowOf(caps).addTransportType(NetworkCapabilities.TRANSPORT_WIFI);
        Shadows.shadowOf(cm).setNetworkCapabilities(cm.getActiveNetwork(), caps);
        Context noGlobalWifi = new ContextWrapper(app) {
            @Override public Context getApplicationContext() {return this;}
            @Override public Object getSystemService(String name) {
                if (Context.WIFI_SERVICE.equals(name)) throw new AssertionError("modern reader substituted global WifiInfo");
                return super.getSystemService(name);
            }
        };
        int[] signal = {-100, -88, -76, -65, -55};
        for (int i=0; i<signal.length; i++) {
            ReflectionHelpers.callInstanceMethod(caps, "setSignalStrength", ClassParameter.from(int.class, signal[i]));
            NetworkStatus status = NetworkStatus.read(noGlobalWifi);
            assertEquals(NetworkStatus.Kind.WIFI, status.kind); assertEquals(i, status.bars);
        }
        ReflectionHelpers.callInstanceMethod(caps, "setSignalStrength", ClassParameter.from(int.class, Integer.MIN_VALUE));
        assertEquals(-1, NetworkStatus.read(noGlobalWifi).bars);
        WifiInfo info=ShadowWifiInfo.newInstance(); Shadows.shadowOf(info).setRssi(-65);
        Shadows.shadowOf(caps).setTransportInfo(info);
        assertEquals(3, NetworkStatus.read(noGlobalWifi).bars);
        Shadows.shadowOf(info).setRssi(-127);
        assertEquals(-1, NetworkStatus.read(noGlobalWifi).bars);
    }
}
