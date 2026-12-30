package org.firetvtidy.apps;

import android.app.Activity;
import android.app.Dialog;
import android.content.ActivityNotFoundException;
import android.content.ComponentName;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.IntentFilter;
import android.net.ConnectivityManager;
import android.net.wifi.WifiManager;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Paint;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.StateListDrawable;
import android.os.Bundle;
import android.provider.Settings;
import android.text.TextUtils;
import android.util.LruCache;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;
import android.widget.TextClock;
import android.widget.ScrollView;
import android.widget.HorizontalScrollView;
import java.util.*;
import java.util.concurrent.*;

/** A regular Android TV app. No service, boot receiver, special permission or Home override. */
public final class MainActivity extends Activity {
    private static final String STORE="app_visibility_v1",ORDER_KEY="_dwell_manual_order_v1";
    private static final int HOME_PICKER_REQUEST=4402, HOME_ROLE_PREFLIGHT=4403, HOME_ROLE_REQUEST=4404, HOME_ROLE_RESTORE=4405;
    private static final int BG=Color.rgb(8,28,48), CARD=Color.rgb(18,44,67), EDGE=Color.rgb(35,68,94);
    private static final int FOCUS=Color.rgb(126,184,223), TEXT=Color.rgb(240,245,251);
    private static final int SUB=Color.rgb(169,195,217), SHOWN=Color.rgb(174,214,239);
    private static final int STATUS_BG=Color.rgb(12,29,46);
    private final ExecutorService catalogueWorker=Executors.newSingleThreadExecutor();
    private final ExecutorService iconWorker=Executors.newSingleThreadExecutor();
    private final LruCache<String,AppArtwork.Rendered> icons=new LruCache<String,AppArtwork.Rendered>(3*1024*1024){
        @Override protected int sizeOf(String key,AppArtwork.Rendered value){return value.bitmap.getByteCount();}
    };
    private SharedPreferences preferences;
    private LinkedHashSet<String> pins;
    private String explicitFeature="";
    private List<AppCatalogue.Entry> snapshot=Collections.emptyList();
    private boolean manage,resumed,destroyed,loaded,firstSelection=true;
    private ArrayList<String> manualOrder=new ArrayList<>();
    private OrderModel.Session moving;
    private int suppressMoveKey;
    private List<List<View>> appRows=Collections.emptyList();
    private View activeRow;
    private Button networkButton;
    private boolean receiverRegistered;
    private NetworkStatus networkStatus=NetworkStatus.of(NetworkStatus.Kind.UNKNOWN);
    private final BroadcastReceiver networkReceiver=new BroadcastReceiver(){
        @Override public void onReceive(Context context,Intent intent){if(resumed&&!destroyed)refreshNetwork();}
    };
    private int lifecycleEpoch,pageEpoch,requestEpoch,userNavigation,homePage,managePage;
    private Future<?> scanTask,iconTask,wallpaperTask;
    private DwellArt.Backdrop backdrop;
    private HorizontalScrollView dock;
    private boolean moveFromManage;
    private int homeRowSpan,homeCardHeight,moveStatusPadPx,moveStatusBasePx;
    private final ArrayList<LinearLayout> homeLines=new ArrayList<>();
    private LinearLayout dockTrack;
    private int wallpaperGeneration;
    private static final String WALLPAPER_KEY="_dwell_wallpaper_v1", DOCK_ORDER_KEY="_dwell_dock_order_v1";
    private ArrayList<String> dockOrder=new ArrayList<>();
    private LinearLayout headingPanel;
    private boolean inlineShelfLabels;
    private int shelfLabelWidth;
    private LinearLayout root,header,footer,grid;
    private TextView title,pageTitle,status,pageLabel;
    private ScrollView gridViewport;
    private final List<View> headerButtons=new ArrayList<>(),footerButtons=new ArrayList<>();
    private final List<List<View>> headerRows=new ArrayList<>(),footerRows=new ArrayList<>();
    private final Map<String,View> focusViews=new HashMap<>();
    private final Map<String,Tile> tiles=new LinkedHashMap<>();
    private ArrayList<AppCatalogue.Entry> displayed=new ArrayList<>();
    private String focusKey="",rememberedFocus="",lastDockFocus="";
    private int columns,cardHeight,pinnedHeight,headingHeight,availableHeight,displayedStart,cardWidthDp,galleryIconDp;
    private int featureWidthDp,peerColumns,peerHeight,shelfHeight,mediaHeight;
    private boolean featureEnabled;
    private boolean pickerPending,homePickerAvailable,roleConsentPending,roleAliasEnabledByRequest;
    private String roleRecoveryKey="";
    private String currentFeature="";
    private float fontScale=1f,uiScale=1f;
    private boolean wide,compactControls,stackedControls,compactGallery;

    private static final class Tile {
        final LinearLayout view;final ImageView art;final TextView label,detail;final AppCatalogue.Entry entry;
        final int iconSize,iconMargin;final boolean home;
        boolean showingBanner;DwellArt.OrderBadge orderBadge;DwellArt.MoveArrows moveArrows;DwellArt.MoveShade moveShade;int cardAspect100;String appliedArtKey="";
        Tile(LinearLayout view,ImageView art,TextView label,TextView detail,AppCatalogue.Entry entry,int iconSize,int iconMargin,boolean home){
            this.view=view;this.art=art;this.label=label;this.detail=detail;this.entry=entry;this.iconSize=iconSize;this.iconMargin=iconMargin;this.home=home;
        }
    }
    @Override public void onCreate(Bundle state){
        super.onCreate(state);
        preferences=getSharedPreferences(STORE,MODE_PRIVATE);
        try{pins=DeckModel.readPins(preferences.getString(DeckModel.PIN_KEY,""));}catch(ClassCastException bad){pins=new LinkedHashSet<>();}
        try{explicitFeature=preferences.getString(DeckModel.FEATURE_KEY,"");}catch(ClassCastException bad){explicitFeature="";}
        try{manualOrder=OrderModel.decode(preferences.getString(ORDER_KEY,""));}catch(ClassCastException bad){manualOrder=new ArrayList<>();}
        try{dockOrder=OrderModel.decode(preferences.getString(DOCK_ORDER_KEY,""));}catch(ClassCastException invalid){dockOrder=new ArrayList<>();}
        if(state!=null){pickerPending=state.getBoolean("pickerPending");roleConsentPending=state.getBoolean("roleConsentPending");roleAliasEnabledByRequest=state.getBoolean("roleAliasEnabledByRequest");roleRecoveryKey=state.getString("roleRecoveryKey","");manage=state.getBoolean("manage");focusKey=state.getString("focus","");
            homePage=state.getInt("homePage",0);managePage=state.getInt("managePage",0);firstSelection=focusKey.isEmpty();rememberedFocus=focusKey;}
        buildShell();
    }
    @Override protected void onSaveInstanceState(Bundle state){
        super.onSaveInstanceState(state);state.putBoolean("pickerPending",pickerPending);state.putBoolean("roleConsentPending",roleConsentPending);state.putBoolean("roleAliasEnabledByRequest",roleAliasEnabledByRequest);state.putString("roleRecoveryKey",roleRecoveryKey);state.putBoolean("manage",manage);state.putString("focus",focusKey);
        state.putInt("homePage",homePage);state.putInt("managePage",managePage);
    }
    @Override public void onResume(){super.onResume();resumed=true;lifecycleEpoch++;startNetwork();requestCatalogue();}
    @Override public void onPause(){resumed=false;stopNetwork();if(moving!=null){finishMove(false);}lifecycleEpoch++;requestEpoch++;pageEpoch++;if(scanTask!=null)scanTask.cancel(true);if(iconTask!=null)iconTask.cancel(true);super.onPause();}
    @Override public void onDestroy(){
        destroyed=true;resumed=false;lifecycleEpoch++;requestEpoch++;pageEpoch++;
        catalogueWorker.shutdownNow();iconWorker.shutdownNow();icons.evictAll();if(backdrop!=null)backdrop.setTexture(null);super.onDestroy();
    }
    @Override public boolean dispatchKeyEvent(KeyEvent event){
        int key=event.getKeyCode();
        if(suppressMoveKey!=0&&key==suppressMoveKey){if(event.getAction()==KeyEvent.ACTION_UP)suppressMoveKey=0;return true;}
        if(event.getAction()==KeyEvent.ACTION_DOWN)userNavigation++;
        boolean arrow=key==KeyEvent.KEYCODE_DPAD_LEFT||key==KeyEvent.KEYCODE_DPAD_RIGHT||key==KeyEvent.KEYCODE_DPAD_UP||key==KeyEvent.KEYCODE_DPAD_DOWN;
        boolean ok=key==KeyEvent.KEYCODE_DPAD_CENTER||key==KeyEvent.KEYCODE_ENTER;
        if(moving!=null){
            if(event.getAction()==KeyEvent.ACTION_DOWN){
                if(arrow)moveKey(key);
                else if(ok&&event.getRepeatCount()==0){suppressMoveKey=key;finishMove(true);}
                else if(key==KeyEvent.KEYCODE_BACK){suppressMoveKey=key;finishMove(false);}
            }
            // While lifted, no directional/select/menu key may launch an app.
            if(arrow||ok||key==KeyEvent.KEYCODE_BACK||key==KeyEvent.KEYCODE_MENU)return true;
        }
        if(key==KeyEvent.KEYCODE_MENU){
            Tile tile=tiles.get(focusKey);
            if(tile!=null){if(event.getAction()==KeyEvent.ACTION_UP)showOptions(tile.entry);return true;}
        }
        if(arrow){
            View focused=root.findFocus();
            if(focused!=null&&focusViews.containsValue(focused)){
                if(event.getAction()==KeyEvent.ACTION_DOWN){
                    int direction=key==KeyEvent.KEYCODE_DPAD_LEFT?View.FOCUS_LEFT:key==KeyEvent.KEYCODE_DPAD_RIGHT?View.FOCUS_RIGHT:key==KeyEvent.KEYCODE_DPAD_UP?View.FOCUS_UP:View.FOCUS_DOWN;
                    if(!manage&&dock!=null){
                        if(focusKey.startsWith("head_")&&key==KeyEvent.KEYCODE_DPAD_DOWN){if(!requestFocus(lastDockFocus)&&!displayed.isEmpty())requestFocus(displayed.get(0).pkg);return true;}
                        if(tiles.containsKey(focusKey)){
                            int local=indexOf(displayed,focusKey),row=local/homeRowSpan,col=local%homeRowSpan;
                            if(key==KeyEvent.KEYCODE_DPAD_LEFT||key==KeyEvent.KEYCODE_DPAD_RIGHT){int count=Math.min(homeRowSpan,displayed.size()-row*homeRowSpan);int next=FocusModel.wrap(col,key==KeyEvent.KEYCODE_DPAD_LEFT?-1:1,count);requestFocus(displayed.get(row*homeRowSpan+next).pkg);return true;}
                            if(key==KeyEvent.KEYCODE_DPAD_DOWN&&row==0&&displayed.size()>homeRowSpan){requestFocus(displayed.get(Math.min(displayed.size()-1,homeRowSpan+col)).pkg);return true;}
                            if(key==KeyEvent.KEYCODE_DPAD_UP&&row==1){requestFocus(displayed.get(col).pkg);return true;}
                        }
                    }
                    View target=focused.focusSearch(direction);
                    if(target!=null&&focusViews.containsValue(target))target.requestFocus();
                }
                return true;
            }
        }
        return super.dispatchKeyEvent(event);
    }
    @Override public void onBackPressed(){if(moving!=null){finishMove(false);return;}if(manage){setManage(false);return;}finish();}
    private int dp(float n){return (int)(n*getResources().getDisplayMetrics().density+0.5f);}
    private GradientDrawable shape(int fill,int line,int thickness){
        GradientDrawable d=new GradientDrawable();d.setColor(fill);d.setCornerRadius(dp(9));d.setStroke(dp(thickness),line);return d;
    }
    private StateListDrawable states(boolean quiet){
        StateListDrawable d=new StateListDrawable();
        d.addState(new int[]{android.R.attr.state_focused},shape(Color.rgb(28,60,88),FOCUS,2));
        d.addState(new int[]{android.R.attr.state_pressed},shape(Color.rgb(28,60,88),FOCUS,2));
        d.addState(new int[]{},shape(quiet?Color.TRANSPARENT:CARD,quiet?Color.TRANSPARENT:EDGE,quiet?0:1));return d;
    }
    private void focusable(View view,String key,Runnable action){focusable(view,key,action,false);}
    private void focusable(View view,String key,Runnable action,boolean quiet){
        view.setId(View.generateViewId());view.setBackground(states(quiet));view.setFocusable(true);view.setFocusableInTouchMode(true);
        view.setOnClickListener(v->action.run());view.setOnFocusChangeListener((v,on)->{if(on)focusKey=key;});
        focusViews.put(key,view);
    }
    private TextView text(String value,int size,int color){
        TextView t=new TextView(this);t.setText(value);t.setTextColor(color);t.setTextSize(size*uiScale);
        t.setFocusable(false);return t;
    }
    private Button button(String text,String key,Runnable action){
        Button b=new Button(this);b.setAllCaps(false);b.setText(text);b.setTextColor(TEXT);b.setTextSize((compactControls?14:16)*uiScale);
        b.setGravity(Gravity.CENTER);b.setSingleLine(!compactControls);b.setMaxLines(compactControls?2:1);b.setEllipsize(TextUtils.TruncateAt.END);b.setPadding(dp(5),0,dp(5),0);b.setMinHeight(dp(38));b.setMinimumHeight(dp(38));b.setMinimumWidth(0);b.setMinWidth(0);
        focusable(b,key,action);return b;
    }
    private void addControl(LinearLayout line,List<View> group,String label,String key,int width,Runnable action){
        Button button=button(label,key,action);
        LinearLayout.LayoutParams lp=width>0?new LinearLayout.LayoutParams(dp(width*uiScale*Math.min(1.4f,fontScale)),dp(controlHeight())):new LinearLayout.LayoutParams(0,dp(controlHeight()),1);
        lp.setMargins(dp(4),dp(2),dp(4),dp(2));line.addView(button,lp);group.add(button);
    }
    private int controlHeight(){return Math.round((compactControls?48:38)*uiScale);}
    private int headerHeight(){return Math.max(48,controlHeight()+4);}
    private void buildShell(){
        root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);backdrop=new DwellArt.Backdrop();root.setBackground(backdrop);
        int width=getResources().getDisplayMetrics().widthPixels,height=getResources().getDisplayMetrics().heightPixels;
        root.setPadding(width/20,height/20,width/20,height/20);
        int usable=width-root.getPaddingLeft()-root.getPaddingRight();
        fontScale=Math.max(1f,getResources().getConfiguration().fontScale);
        float density=getResources().getDisplayMetrics().density;
        uiScale=Math.max(1f,Math.min(1.22f,Math.min(width/density/960f,height/density/540f)));
        compactControls=usable<dp(620)||fontScale>1.3f;
        stackedControls=false;
        // A normal-size 480p TV can fit the wordmark and four controls on one line.
        // Reclaim that title row rather than shrinking legible app labels or artwork.
        int inlineThreshold=height<=dp(520)?500:580;
        wide=!stackedControls&&usable>=dp(Math.round(inlineThreshold*Math.min(1.25f,fontScale)));
        LinearLayout top=new LinearLayout(this);top.setOrientation(wide?LinearLayout.HORIZONTAL:LinearLayout.VERTICAL);
        root.addView(top,new LinearLayout.LayoutParams(-1,-2));
        LinearLayout brand=new LinearLayout(this);brand.setOrientation(LinearLayout.HORIZONTAL);
        top.addView(brand,wide?new LinearLayout.LayoutParams(0,dp(headerHeight()),1):new LinearLayout.LayoutParams(-1,dp(32)));
        title=text("Dwell",wide?24:21,TEXT);title.setTypeface(Typeface.DEFAULT_BOLD);title.setGravity(Gravity.CENTER_VERTICAL);
        brand.addView(title,new LinearLayout.LayoutParams(0,-1,1));
        // Framework-managed wall clock follows timezone, always 12-hour AM/PM; no timer per frame.
        TextClock clock=new TextClock(this);clock.setTextColor(TEXT);clock.setTextSize(22*uiScale);clock.setTypeface(Typeface.DEFAULT_BOLD);clock.setFormat12Hour("h:mm a");clock.setFormat24Hour("h:mm a");
        clock.setGravity(Gravity.CENTER_VERTICAL|Gravity.END);clock.setFocusable(false);clock.setPadding(dp(6),0,dp(7),0);
        LinearLayout.LayoutParams cp=new LinearLayout.LayoutParams(-2,-1);brand.addView(clock,cp);
        header=new LinearLayout(this);header.setOrientation(stackedControls?LinearLayout.VERTICAL:LinearLayout.HORIZONTAL);
        top.addView(header,new LinearLayout.LayoutParams(wide?-2:-1,dp(headerHeight())));
        status=text("",14,TEXT);status.setGravity(Gravity.CENTER_VERTICAL);status.setVisibility(View.GONE);
        status.setPadding(dp(10),dp(5),dp(10),dp(5));status.setBackground(shape(STATUS_BG,STATUS_BG,0));
        root.addView(status,new LinearLayout.LayoutParams(-2,-2));
        headingPanel=new LinearLayout(this);headingPanel.setOrientation(LinearLayout.VERTICAL);LinearLayout heading=headingPanel;
        root.addView(heading,new LinearLayout.LayoutParams(-1,dp(pageHeadingHeight())));
        pageTitle=text("Home",compactControls?25:30,TEXT);pageTitle.setTypeface(Typeface.DEFAULT_BOLD);pageTitle.setGravity(Gravity.CENTER_VERTICAL);
        heading.addView(pageTitle,new LinearLayout.LayoutParams(-1,0,1));
        View accent=new View(this);accent.setBackground(shape(FOCUS,FOCUS,0));
        LinearLayout.LayoutParams accentSize=new LinearLayout.LayoutParams(dp(42),dp(3));accentSize.setMargins(0,0,0,dp(6));heading.addView(accent,accentSize);
        gridViewport=new ScrollView(this);gridViewport.setFillViewport(true);gridViewport.setSmoothScrollingEnabled(true);
        gridViewport.setVerticalScrollBarEnabled(false);gridViewport.setFocusable(false);gridViewport.setClipChildren(false);
        grid=new LinearLayout(this);grid.setOrientation(LinearLayout.VERTICAL);grid.setClipChildren(false);
        gridViewport.addView(grid,new ScrollView.LayoutParams(-1,-2));
        LinearLayout.LayoutParams gp=new LinearLayout.LayoutParams(-1,0,1);gp.topMargin=dp(8);root.addView(gridViewport,gp);
        footer=new LinearLayout(this);footer.setOrientation(LinearLayout.HORIZONTAL);footer.setGravity(Gravity.CENTER_VERTICAL|Gravity.END);
        root.addView(footer,new LinearLayout.LayoutParams(-1,-2));
        setContentView(root);showHeader();loadWallpaper();
        showMessage("Loading apps…");
        requestFocus("head_settings");
    }
    private int wallpaperChoice(){try{int v=preferences.getInt(WALLPAPER_KEY,0);return v==1?1:0;}catch(ClassCastException invalid){return 0;}}
    private void loadWallpaper(){
        final int generation=++wallpaperGeneration, choice=wallpaperChoice();
        if(wallpaperTask!=null)wallpaperTask.cancel(true);
        backdrop.setMidnight(choice==1);
        if(choice==1){backdrop.setTexture(null);return;}
        // One bounded immutable local bitmap, decoded away from the UI thread. Never fetch wallpaper.
        final int id=getResources().getIdentifier("dwell_wallpaper","drawable",getPackageName());
        if(id==0){backdrop.setTexture(null);return;}
        wallpaperTask=iconWorker.submit(()->{
            Bitmap image=null;
            try{
                BitmapFactory.Options bounds=new BitmapFactory.Options();bounds.inJustDecodeBounds=true;bounds.inScaled=false;
                BitmapFactory.decodeResource(getResources(),id,bounds);
                if(bounds.outWidth<=0||bounds.outHeight<=0)return;
                BitmapFactory.Options opts=new BitmapFactory.Options();opts.inScaled=false;opts.inPreferredConfig=Bitmap.Config.ARGB_8888;
                int sample=1;while(bounds.outWidth/sample>1280||bounds.outHeight/sample>720)sample*=2;
                opts.inSampleSize=sample;image=BitmapFactory.decodeResource(getResources(),id,opts);
                if(image==null)return;
                if(image.getWidth()>1280||image.getHeight()>720){image.recycle();return;}
                final Bitmap ready=image;
                runOnUiThread(()->{if(destroyed||generation!=wallpaperGeneration)ready.recycle();else backdrop.setTexture(ready);});
            }catch(RuntimeException|OutOfMemoryError unavailable){if(image!=null&&!image.isRecycled())image.recycle();}
        });
    }
    private void showHeader(){
        for(String key:new String[]{"head_settings","head_network","head_done"})focusViews.remove(key);
        headerButtons.clear();headerRows.clear();header.removeAllViews();
        title.setText("Dwell");pageTitle.setText("Manage apps");headingPanel.setVisibility(manage?View.VISIBLE:View.GONE);
        addHeaderControl(header,"","head_network","network",wide?52:0,this::openNetworkSettings);
        networkButton=(Button)headerButtons.get(0);updateNetworkIndicator();
        addHeaderControl(header,manage?"Done":"",manage?"head_done":"head_settings",manage?"exit":"settings",wide?(manage?106:52):0,manage?()->setManage(false):this::showSettingsMenu);
        headerRows.add(new ArrayList<>(headerButtons));
        linkFocus(Collections.emptyList());
    }
    private int pageHeadingHeight(){return Math.round((compactControls?43:51)*uiScale*Math.min(1.4f,fontScale));}
    private void attachGlyph(Button b,String icon,int color){
        Drawable glyph=new DwellArt.Glyph(icon,color);int size=dp((compactControls?16:18)*uiScale);glyph.setBounds(0,0,size,size);
        b.setCompoundDrawables(glyph,null,null,null);b.setCompoundDrawablePadding(dp(6*uiScale));
    }
    private void addHeaderControl(LinearLayout row,String label,String key,String icon,int width,Runnable action){
        Button b=button(label,key,action);b.setTextSize((compactControls?13:14)*uiScale);
        b.setBackground(states(true));b.setGravity(label.isEmpty()?Gravity.CENTER:Gravity.CENTER_VERTICAL|Gravity.START);
        b.setPadding(dp(label.isEmpty()?4:8),0,dp(label.isEmpty()?4:5),0);attachGlyph(b,icon,TEXT);
        if(key.equals("head_settings"))b.setContentDescription("Settings");
        LinearLayout.LayoutParams lp=width>0?new LinearLayout.LayoutParams(dp(width*uiScale*Math.min(1.4f,fontScale)),dp(controlHeight())):new LinearLayout.LayoutParams(0,dp(controlHeight()),1);
        lp.setMargins(dp(2),dp(2),dp(2),dp(2));row.addView(b,lp);headerButtons.add(b);
    }
    private void startNetwork(){
        refreshNetwork();
        if(receiverRegistered)return;
        try{
            IntentFilter filter=new IntentFilter(ConnectivityManager.CONNECTIVITY_ACTION);
            filter.addAction(WifiManager.RSSI_CHANGED_ACTION);
            filter.addAction(WifiManager.NETWORK_STATE_CHANGED_ACTION);
            registerReceiver(networkReceiver,filter);receiverRegistered=true;
        }catch(RuntimeException unavailable){}
    }
    private void stopNetwork(){if(receiverRegistered){try{unregisterReceiver(networkReceiver);}catch(RuntimeException ignored){}receiverRegistered=false;}}
    private void refreshNetwork(){
        NetworkStatus next=NetworkStatus.read(this);
        if(networkStatus!=null&&next.kind==networkStatus.kind&&next.bars==networkStatus.bars)return;
        networkStatus=next;updateNetworkIndicator();
    }
    private void updateNetworkIndicator(){
        if(networkButton==null||networkStatus==null)return;
        Drawable glyph=new DwellArt.NetworkGlyph(networkStatus,TEXT);int size=dp(22*uiScale);glyph.setBounds(0,0,size,size);
        networkButton.setCompoundDrawables(glyph,null,null,null);networkButton.setCompoundDrawablePadding(dp(8));
        networkButton.setText("");
        networkButton.setContentDescription(networkStatus.accessibilityLabel()); 
    }
    private void showSettingsMenu(){
        if(moving!=null)finishMove(false);
        ArrayList<String> choices=new ArrayList<>();choices.add("Manage apps");choices.add("TV settings");choices.add("Wi-Fi settings");choices.add("Wallpaper");
        if(homePickerAvailable)choices.add(HomePicker.isEnabled(this)?"Choose Home":"Set as Home");
        choices.add("Amazon Home");choices.add("Exit");
        showActionDialog("Settings",choices,index->{
            String action=choices.get(index);
            switch(action){case "Manage apps":setManage(true);break;case "TV settings":openSettings();break;case "Wi-Fi settings":openNetworkSettings();break;case "Wallpaper":showWallpaperOptions();break;
            case "Set as Home":case "Choose Home":openHomePicker();break;case "Amazon Home":openAmazonHome();break;case "Exit":finish();break;}
        });
    }
    private void showWallpaperOptions(){
        final List<String> choices=Arrays.asList("Blue architecture","Midnight");
        showActionDialog("Wallpaper · "+choices.get(wallpaperChoice()),choices,index->{preferences.edit().putInt(WALLPAPER_KEY,index).apply();loadWallpaper();});
    }
    private void showMessage(String value){
        boolean wasVisible=status.getVisibility()==View.VISIBLE;
        if(value.contentEquals(status.getText())&&wasVisible==!value.isEmpty())return;
        status.setText(value);status.setVisibility(value.isEmpty()?View.GONE:View.VISIBLE);
        // A longer move message may wrap at large text sizes. Reclaim existing top spacing,
        // not the app cards: do not rebuild the dock/header/art for each remote repeat.
        if(moving!=null&&dock!=null&&wasVisible&&!value.isEmpty()&&moveStatusBasePx>0){
            int usable=getResources().getDisplayMetrics().widthPixels-root.getPaddingLeft()-root.getPaddingRight();
            int delta=measuredStatusHeight(usable)-moveStatusBasePx;
            int top=Math.max(0,moveStatusPadPx-delta);
            if(grid.getPaddingTop()!=top)grid.setPadding(0,top,0,0);
        }
    }
    private int measuredStatusHeight(int usableWidth){
        if(status.getVisibility()!=View.VISIBLE)return 0;
        status.measure(View.MeasureSpec.makeMeasureSpec(Math.max(1,usableWidth),View.MeasureSpec.AT_MOST),View.MeasureSpec.makeMeasureSpec(0,View.MeasureSpec.UNSPECIFIED));
        return status.getMeasuredHeight();
    }
    private void requestCatalogue(){
        if(!resumed||destroyed)return;
        if(scanTask!=null)scanTask.cancel(true);
        final int life=lifecycleEpoch,req=++requestEpoch;
        final List<AppCatalogue.Entry> previous=snapshot;
        scanTask=catalogueWorker.submit(()->{
            try{
                List<AppCatalogue.Entry> next=AppCatalogue.scan(this,previous);
                boolean nextHomePicker=HomePicker.picker(this)!=null||HomeRoleRoute.available(this);
                if(Thread.currentThread().isInterrupted())return;
                runOnUiThread(()->{
                    if(!resumed||destroyed||life!=lifecycleEpoch||req!=requestEpoch)return;
                    boolean changed=!loaded||status.getVisibility()==View.VISIBLE||!AppCatalogue.same(snapshot,next)||(manage&&homePickerAvailable!=nextHomePicker);
                    homePickerAvailable=nextHomePicker;
                    snapshot=next;loaded=true;if(moving==null)showMessage("");else if(indexOf(next,moving.selected)<0){moving=null;if(moveFromManage){manage=true;showHeader();}moveFromManage=false;showMessage("");}
                    if(changed){boolean initial=firstSelection&&userNavigation==0&&!manage;
                        String saved=userNavigation==0&&!rememberedFocus.isEmpty()?rememberedFocus:focusKey;rememberedFocus="";firstSelection=false;renderPage(initial?"":saved,true);}
                    else scheduleIcons();
                });
            }catch(RuntimeException failure){
                if(Thread.currentThread().isInterrupted())return;
                runOnUiThread(()->{
                    if(!resumed||destroyed||life!=lifecycleEpoch||req!=requestEpoch)return;
                    showMessage("Could not read apps. Settings and Exit are available.");if(loaded)renderPage(focusKey,true);
                });
            }
        });
    }
    private boolean visible(AppCatalogue.Entry e){
        int value;
        try{value=preferences.getInt(e.pkg,VisibilityPolicy.DEFAULT);}catch(ClassCastException bad){value=VisibilityPolicy.DEFAULT;}
        return VisibilityPolicy.visible(e.pkg,e.label,e.system,value);
    }
    private int currentPage(){return manage?managePage:homePage;}
    private void page(int p){if(manage)managePage=p;else homePage=p;}
    private void setManage(boolean value){
        if(moving!=null)finishMove(false);
        if(manage==value)return;
        manage=value;firstSelection=false;
        // A mode change is a user navigation event, even if triggered by touch.
        userNavigation++;
        showHeader();renderPage(value?"head_done":"head_settings",false);
    }
    private void layoutDimensions(boolean withFooter){
        int width=getResources().getDisplayMetrics().widthPixels,height=getResources().getDisplayMetrics().heightPixels;
        int usable=width-root.getPaddingLeft()-root.getPaddingRight();
        fontScale=Math.max(1f,getResources().getConfiguration().fontScale);
        int safeDp=Math.round(usable/getResources().getDisplayMetrics().density);
        int available=height-root.getPaddingTop()-root.getPaddingBottom()-dp(headerHeight()+(wide?0:32)+(manage?pageHeadingHeight():0)+8+(withFooter?(controlHeight()+4)*(manage&&compactControls?2:1):0) )-measuredStatusHeight(usable);
        availableHeight=Math.max(0,Math.round(available/getResources().getDisplayMetrics().density));
        inlineShelfLabels=!manage&&safeDp>=850&&fontScale<=1.3f;
        shelfLabelWidth=inlineShelfLabels?Math.round(89*uiScale*Math.min(1.15f,fontScale)):0;
        headingHeight=manage||inlineShelfLabels?0:Math.max(22,Math.round(24*fontScale*uiScale));
        int extra=Math.round(35*(fontScale*uiScale-1));
        int maxCard=Math.max(36,availableHeight-headingHeight-(manage?16:32));
        compactGallery=safeDp<560||fontScale>1.3f;
        columns=manage?Math.max(2,Math.min(3,(safeDp+10)/205)):Math.max(2,Math.min(5,(safeDp-shelfLabelWidth-12)/145));
        if(fontScale>1.3f)columns=Math.min(columns,3);
        cardWidthDp=Math.max(1,(safeDp-shelfLabelWidth-(manage?0:12)-18*columns)/columns);
        galleryIconDp=Math.max(38,Math.min(48,Math.round(cardWidthDp*.3f)));
        cardHeight=Math.max(38,Math.min(74+extra,maxCard));pinnedHeight=cardHeight;
        shelfHeight=Math.max(42,Math.min(Math.round(72*uiScale)+extra,maxCard));
        mediaHeight=Math.max(48,Math.min(Math.round((availableHeight>=300&&fontScale<=1.3f?96:80)*uiScale)+extra,maxCard));
        featureWidthDp=Math.max(cardWidthDp,cardWidthDp*2);peerColumns=columns;peerHeight=mediaHeight;
        featureEnabled=true;
    }
    private void clearGrid(){
        pageEpoch++;if(iconTask!=null)iconTask.cancel(true);
        for(String key:tiles.keySet())focusViews.remove(key);
        for(String key:new String[]{"foot_previous","foot_next","foot_restore","foot_icons","foot_home_picker"})focusViews.remove(key);
        tiles.clear();activeRow=null;dock=null;dockTrack=null;homeLines.clear();footerButtons.clear();footerRows.clear();grid.removeAllViews();footer.removeAllViews();gridViewport.scrollTo(0,0);
    }
    private ArrayList<AppCatalogue.Entry> homeOrder(){
        return DeckModel.homeOrder(snapshot,pins,explicitFeature,e->e.pkg,this::visible);
    }
    private void renderPage(String desiredFocus,boolean locateFocus){
        layoutDimensions(manage);clearGrid();
        if(manage)renderManage(desiredFocus,locateFocus);else renderHome(desiredFocus,locateFocus);
        if(!requestFocus(desiredFocus)){
            if(!displayed.isEmpty())requestFocus(displayed.get(0).pkg);else requestFocus(manage?"head_done":"head_settings");
        }
        scheduleIcons();
    }
    private void finishFooter(int p,int pages){
        boolean split=manage&&compactControls&&pages>1;
        footer.setOrientation(split?LinearLayout.VERTICAL:LinearLayout.HORIZONTAL);
        LinearLayout paging=footer,settingsRow=footer;
        if(split){
            paging=new LinearLayout(this);paging.setOrientation(LinearLayout.HORIZONTAL);paging.setGravity(Gravity.END|Gravity.CENTER_VERTICAL);
            settingsRow=new LinearLayout(this);settingsRow.setOrientation(LinearLayout.HORIZONTAL);settingsRow.setGravity(Gravity.CENTER_VERTICAL);
            footer.addView(paging,new LinearLayout.LayoutParams(-1,-2));footer.addView(settingsRow,new LinearLayout.LayoutParams(-1,-2));
        }
        if(pages>1){
            if(p>0)addControl(paging,footerButtons,"Previous","foot_previous",compactControls?67:91,()->changePage(-1));
            pageLabel=text((p+1)+" / "+pages,14,SUB);pageLabel.setGravity(Gravity.CENTER);paging.addView(pageLabel,new LinearLayout.LayoutParams(dp((compactControls?44:76)*uiScale),dp(controlHeight())));
            if(p+1<pages)addControl(paging,footerButtons,"Next","foot_next",compactControls?55:75,()->changePage(1));
        }
        if(split){footerRows.add(new ArrayList<>(footerButtons));footerButtons.clear();}
        if(manage){
            addControl(settingsRow,footerButtons,"Restore defaults","foot_restore",compactControls?0:145,this::restoreDefaults);
        }
        if(!footerButtons.isEmpty())footerRows.add(new ArrayList<>(footerButtons));
    }
    private int indexOf(List<AppCatalogue.Entry> list,String key){
        for(int i=0;i<list.size();i++)if(list.get(i).pkg.equals(key))return i;
        return -1;
    }
    private void renderManage(String desiredFocus,boolean locateFocus){
        grid.setPadding(0,0,0,0);grid.setGravity(Gravity.TOP);
        ArrayList<AppCatalogue.Entry> ordered=DeckModel.ordered(snapshot,pins,true,e->e.pkg,this::visible);
        ArrayList<AppCatalogue.Entry> home=dockEntries();currentFeature=home.isEmpty()?"":home.get(0).pkg;
        List<DeckModel.Page> plan=DeckModel.plan(ordered.size(),0,columns,availableHeight,
            cardHeight+16,pinnedHeight+16,0,true);
        int p=DeckModel.pageContaining(plan,locateFocus?indexOf(ordered,desiredFocus):-1,currentPage());page(p);
        DeckModel.Page current=plan.get(p);displayedStart=current.from();displayed=new ArrayList<>(ordered.subList(current.from(),current.to()));
        List<List<View>> rows=new ArrayList<>();
        for(DeckModel.Row row:current.rows)rows.add(addShelfRow(grid,ordered,row.from,row.to,columns,cardHeight,"manage"));
        if(displayed.isEmpty()&&loaded)grid.addView(text("No launchable apps found.",17,SUB));
        finishFooter(p,plan.size());linkFocus(rows);
    }
    private DwellModel.Content<AppCatalogue.Entry> currentContent(){
        return DwellModel.home(snapshot,pins,explicitFeature,e->e.pkg,this::visible,columns,moving==null?manualOrder:moving.current());
    }
    private ArrayList<AppCatalogue.Entry> dockEntries(){
        ArrayList<AppCatalogue.Entry> all=new ArrayList<>(currentContent().all);
        if(all.isEmpty())return all;
        ArrayList<AppCatalogue.Entry> ordered=OrderModel.apply(all,moving==null?dockOrder:moving.current(),e->e.pkg);
        if(moving!=null)return ordered;
        if(dockOrder.isEmpty()&&manualOrder.isEmpty()&&pins.isEmpty()&&explicitFeature.isEmpty()){
            int front=0;
            int tizen=indexOf(ordered,DeckModel.DEFAULT_FEATURE);
            if(tizen>=0){ordered.add(front++,ordered.remove(tizen));}
            // Promote exactly one actual visible YouTube variant, prioritizing the Fire TV package.
            for(String preferred:new String[]{"com.amazon.firetv.youtube","com.google.android.youtube.tv","com.google.android.youtube"}){
                int i=indexOf(ordered,preferred);if(i>=0){ordered.add(front,ordered.remove(i));break;}
            }
        }
        return OrderModel.group(ordered,explicitFeature,pins,e->e.pkg);
    }
    private void renderHome(String desiredFocus,boolean locateFocus){
        ArrayList<AppCatalogue.Entry> all=dockEntries();currentFeature=all.isEmpty()?"":all.get(0).pkg;
        final int pageSize=DeckModel.MAX_PAGE_SIZE,pages=DeckModel.pages(all.size(),pageSize);
        int position=locateFocus?indexOf(all,desiredFocus):-1;
        int p=position>=0?DeckModel.pageFor(position,pageSize):DeckModel.clampPage(currentPage(),all.size(),pageSize);page(p);
        displayedStart=p*pageSize;int end=Math.min(all.size(),displayedStart+pageSize);
        displayed=new ArrayList<>(all.subList(displayedStart,end));
        int safePx=getResources().getDisplayMetrics().widthPixels-root.getPaddingLeft()-root.getPaddingRight();
        float density=getResources().getDisplayMetrics().density;
        int safeDp=Math.round(safePx/density);
        // Two landscape rows; four columns show all eight apps on normal TV resolutions.
        homeRowSpan=Math.max(1,(displayed.size()+1)/2);
        int visibleCount=Math.min(4,Math.max(2,homeRowSpan));
        if(fontScale>1.3f)visibleCount=Math.min(visibleCount,3);
        int card=Math.max(85,(int)Math.floor((safeDp-20f)/visibleCount-12));
        int maxCard=Math.max(85,Math.round(Math.max(50,(availableHeight-44)/2f)*16f/9f));
        card=Math.min(card,maxCard);
        if(homeRowSpan>visibleCount)card=Math.max(85,card-8);
        int height=Math.max(50,Math.round(card*9f/16f));homeCardHeight=height;
        int rows=displayed.size()>1?2:1,dockHeight=rows*(height+12)+20;
        grid.setPadding(0,dp(Math.max(0,Math.round((availableHeight-dockHeight-10)*.77f))),0,0);
        if(moving!=null){moveStatusPadPx=grid.getPaddingTop();moveStatusBasePx=measuredStatusHeight(safePx);}
        grid.setGravity(Gravity.TOP);
        dock=new HorizontalScrollView(this);dock.setFillViewport(false);dock.setHorizontalScrollBarEnabled(false);
        dock.setFocusable(false);dock.setClipChildren(true);dock.setClipToPadding(false);dock.setPadding(0,0,0,0);
        dock.setBackground(new DwellArt.Shelf(false,dp(20),dp(1)));
        grid.addView(dock,new LinearLayout.LayoutParams(-1,dp(dockHeight)));
        dockTrack=new LinearLayout(this);dockTrack.setOrientation(LinearLayout.VERTICAL);dockTrack.setGravity(Gravity.CENTER_VERTICAL);
        dockTrack.setClipChildren(false);dockTrack.setClipToPadding(false);dockTrack.setPadding(dp(10),dp(10),dp(10),dp(10));
        dock.addView(dockTrack,new HorizontalScrollView.LayoutParams(-2,-1));
        for(int r=0;r<rows;r++){LinearLayout line=new LinearLayout(this);line.setOrientation(LinearLayout.HORIZONTAL);line.setClipChildren(false);line.setClipToPadding(false);dockTrack.addView(line,new LinearLayout.LayoutParams(-1,dp(height+12)));homeLines.add(line);}
        for(AppCatalogue.Entry entry:displayed){cardWidthDp=card;Tile tile=createTile(entry,entry.pkg.equals(currentFeature)?"hero":"dock",height);tile.cardAspect100=Math.round(100f*card/height);tiles.put(entry.pkg,tile);}
        arrangeHomeViews();
        if(displayed.isEmpty()&&loaded)grid.addView(text("No visible apps. Open Settings to manage apps.",17,SUB));
        finishFooter(p,pages);linkHomeRows();updateMoveVisuals();
    }
    private void arrangeHomeViews(){
        // Existing view identities/artwork survive remote repeats. Move only mismatched positions.
        for(int i=0;i<displayed.size();i++){
            Tile tile=tiles.get(displayed.get(i).pkg);if(tile==null)continue;
            LinearLayout line=homeLines.get(i/homeRowSpan);int column=i%homeRowSpan;
            if(line.getChildCount()>column&&line.getChildAt(column)==tile.view)continue;
            if(tile.view.getParent() instanceof android.view.ViewGroup)((android.view.ViewGroup)tile.view.getParent()).removeView(tile.view);
            LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(dp(cardWidthDp),dp(homeCardHeight));lp.setMargins(dp(6),dp(6),dp(6),dp(6));line.addView(tile.view,Math.min(column,line.getChildCount()),lp);
        }
    }
    private void linkHomeRows(){List<List<View>> lines=new ArrayList<>();for(LinearLayout line:homeLines){List<View> row=new ArrayList<>();for(int i=0;i<line.getChildCount();i++)row.add(line.getChildAt(i));if(!row.isEmpty())lines.add(row);}linkFocus(lines);}
    private void addHeading(LinearLayout target,String name){
        TextView heading=text(name,18,SUB);heading.setGravity(Gravity.CENTER_VERTICAL);
        heading.setPadding(dp(5),0,0,0);target.addView(heading,new LinearLayout.LayoutParams(-1,dp(headingHeight)));
    }
    private List<View> addShelfRow(LinearLayout host,List<AppCatalogue.Entry> entries,int from,int to,int count,int height,String kind){
        LinearLayout line=new LinearLayout(this);line.setOrientation(LinearLayout.HORIZONTAL);line.setClipChildren(false);host.addView(line,new LinearLayout.LayoutParams(-1,-2));
        List<View> result=new ArrayList<>();
        for(int j=0;j<count;j++){
            LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(0,dp(height),1);
            lp.setMargins(dp(9),dp(8),dp(9),dp(8));
            if(from+j<to){AppCatalogue.Entry e=entries.get(from+j);Tile tile=createTile(e,kind,height);line.addView(tile.view,lp);tiles.put(e.pkg,tile);result.add(tile.view);}
            else line.addView(new View(this),lp);
        }
        return result;
    }
    private int cardTint(String pkg){
        if(pkg.equals("com.amazon.cloud9")||pkg.equals("com.amazon.tv.website_launcher"))return Color.rgb(23,46,57);
        if(pkg.equals("com.esaba.downloader"))return Color.rgb(39,45,57);
        if(pkg.equals("me.zhanghai.android.files")||pkg.equals("com.yablio.sendfilestotv"))return Color.rgb(26,43,62);
        if(pkg.equals("com.stremio.one")||pkg.equals("info.t4w.vp"))return Color.rgb(38,39,63);
        return CARD;
    }
    private StateListDrawable cardStates(String pkg,boolean featured){
        StateListDrawable states=new StateListDrawable();int tint=cardTint(pkg);
        if(!manage){states.addState(new int[]{android.R.attr.state_focused},new DwellArt.Banner(pkg,true,dp(10),dp(2)));states.addState(new int[]{android.R.attr.state_pressed},new DwellArt.Banner(pkg,true,dp(10),dp(2)));states.addState(new int[]{},new DwellArt.Banner(pkg,false,dp(10),0));return states;}
        if(featured){
            Drawable active=new DwellArt.Hero(true,dp(11),dp(3));
            states.addState(new int[]{android.R.attr.state_focused},active);
            states.addState(new int[]{android.R.attr.state_pressed},active);
            states.addState(new int[]{},new DwellArt.Hero(false,dp(11),dp(1)));
            return states;
        }
        GradientDrawable normal=new GradientDrawable(GradientDrawable.Orientation.TL_BR,new int[]{featured?Color.rgb(26,43,64):tint,featured?Color.rgb(35,65,102):tint});
        normal.setCornerRadius(dp(13));normal.setStroke(dp(1),Color.rgb(51,69,88));
        GradientDrawable focused=new GradientDrawable(GradientDrawable.Orientation.TL_BR,new int[]{featured?Color.rgb(34,55,87):Color.rgb(34,53,78),featured?Color.rgb(43,82,127):tint});
        focused.setCornerRadius(dp(13));focused.setStroke(dp(3),FOCUS);
        states.addState(new int[]{android.R.attr.state_focused},focused);states.addState(new int[]{android.R.attr.state_pressed},focused);states.addState(new int[]{},normal);return states;
    }
    private Tile createTile(AppCatalogue.Entry entry,String kind,int height){
        boolean hero=kind.equals("hero"),media=kind.equals("media"),narrow=!manage&&cardWidthDp<160;
        LinearLayout frame=new LinearLayout(this);frame.setOrientation(manage?LinearLayout.HORIZONTAL:LinearLayout.VERTICAL);frame.setGravity(manage?Gravity.CENTER_VERTICAL:Gravity.CENTER);
        frame.setPadding(dp(manage?9:6),dp(manage?5:3),dp(manage?9:6),dp(manage?5:3));
        if(!manage)frame.setClipToOutline(true);
        focusable(frame,entry.pkg,()->{if(moving!=null){if(entry.pkg.equals(moving.selected))finishMove(true);return;}if(manage)showOptions(entry);else launch(entry);});
        frame.setBackground(cardStates(entry.pkg,hero));
        frame.setOnFocusChangeListener((v,on)->{
            if(on){focusKey=entry.pkg;if(!manage)lastDockFocus=entry.pkg;}
            v.animate().cancel();
            float sx=on?Math.min(FocusModel.safeScale(v.getWidth(),dp(8),1.065f),FocusModel.safeScale(v.getHeight(),dp(6),1.065f)):1f;
            float sy=sx;
            v.setTranslationZ(on?dp(5):0);
            View row=v.getParent() instanceof View?(View)v.getParent():null;
            if(on&&row!=null){if(activeRow!=null&&activeRow!=row)setRowActive(activeRow,false);
                activeRow=row;setRowActive(row,true);}
            else if(!on&&row!=null&&activeRow==row){setRowActive(row,false);activeRow=null;}
            if(reducedMotion()){v.setScaleX(sx);v.setScaleY(sy);}else v.animate().scaleX(sx).scaleY(sy).setDuration(150).start();
            if(on)revealFocused(v);
        });
        frame.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,orr,ob)->{
            if(v.isFocused()&&(r-l!=orr-ol||b-t!=ob-ot)){
                v.animate().cancel();float scale=Math.min(FocusModel.safeScale(v.getWidth(),dp(8),1.065f),FocusModel.safeScale(v.getHeight(),dp(6),1.065f));v.setScaleX(scale);
                v.setScaleY(scale);
                final int generation=pageEpoch;v.post(()->{if(resumed&&!destroyed&&generation==pageEpoch&&root.findFocus()==v)revealFocused(v);});
            }
        });
        if(moving!=null&&entry.pkg.equals(moving.selected))frame.setBackground(new DwellArt.Banner(entry.pkg,true,dp(10),dp(3)));
        frame.setOnLongClickListener(v->{if(moving==null)showOptions(entry);return true;});
        ImageView art=new DwellArt.BannerImage(this);art.setFocusable(false);art.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        int iconWidth=!manage?Math.max(20,Math.min(72,Math.round(height*.49f))):(hero?Math.min(narrow?34:42,height-12):media?Math.min(narrow?34:40,height-12):Math.min(narrow?30:38,height-12));
        if(iconWidth<20)art.setVisibility(View.GONE);
        LinearLayout.LayoutParams artSize=new LinearLayout.LayoutParams(dp(Math.max(0,iconWidth)),dp(Math.max(0,iconWidth)));
        artSize.setMargins(0,0,manage?dp(8):0,manage?0:dp(2));frame.addView(art,artSize);
        TextView label=text(entry.label,!manage?Math.max(12,Math.min(17,Math.round(cardWidthDp/9f))):hero?17:16,!manage?DwellArt.Banner.textColor(entry.pkg):TEXT);label.setGravity(manage?Gravity.START|Gravity.CENTER_VERTICAL:Gravity.CENTER);
        if(!manage){
            label.setTypeface(Typeface.DEFAULT_BOLD);
            // Keep a long one-word label whole where possible; fitted type is still 20+ px on 1080p xhdpi.
            float size=Math.max(12,Math.min(17,Math.round(cardWidthDp/9f)))*uiScale;
            float scaled=getResources().getDisplayMetrics().scaledDensity;
            float available=dp(Math.max(1,cardWidthDp-14));
            Paint measure=new Paint(Paint.ANTI_ALIAS_FLAG);measure.setTypeface(Typeface.DEFAULT_BOLD);measure.setTextSize(size*scaled);
            float longest=measure.measureText(entry.label.trim());
            if(longest>available)label.setTextSize(Math.max(10.5f*uiScale,size*available/longest));
        }
        if(hero)label.setTypeface(Typeface.DEFAULT_BOLD);
        int labelLines=!manage?1:2;
        label.setMaxLines(labelLines);label.setEllipsize(TextUtils.TruncateAt.END);
        TextView detail=null;
        if(manage){
            LinearLayout labels=new LinearLayout(this);labels.setOrientation(LinearLayout.VERTICAL);labels.setGravity(Gravity.CENTER_VERTICAL);
            frame.addView(labels,new LinearLayout.LayoutParams(0,-1,1));labels.addView(label,new LinearLayout.LayoutParams(-1,-2));
            detail=text("",14,SUB);detail.setGravity(Gravity.START);detail.setMaxLines(1);detail.setEllipsize(TextUtils.TruncateAt.END);labels.addView(detail,new LinearLayout.LayoutParams(-1,-2));
        }else frame.addView(label,new LinearLayout.LayoutParams(-1,0,1));
        Tile result=new Tile(frame,art,label,detail,entry,dp(Math.max(0,iconWidth)),dp(manage?8:2),!manage);updateTile(result);return result;
    }
    private void updateTile(Tile tile){
        boolean shown=visible(tile.entry),pinned=pins.contains(tile.entry.pkg);
        String description=manage?(VisibilityPolicy.alwaysShown(tile.entry.pkg)?"Always shown":shown?"Shown":"Hidden"):"";
        if(pinned)description=description.isEmpty()?"Pinned":description+" · Pinned";
        boolean featured=tile.entry.pkg.equals(explicitFeature);
        if(featured)description=description.isEmpty()?(shown?"Featured first":"Featured when shown"):description+(shown?" · Featured first":" · Featured when shown");
        if(tile.home&&(pinned||featured)){
            if(tile.orderBadge==null){tile.orderBadge=new DwellArt.OrderBadge(pinned,featured);tile.view.getOverlay().add(tile.orderBadge);tile.view.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,orr,ob)->positionOrderBadge(tile));}
            positionOrderBadge(tile);
        }
        if(tile.detail!=null){tile.detail.setText(description);tile.detail.setTextColor(shown?SHOWN:SUB);
            tile.detail.setVisibility(description.isEmpty()?View.GONE:View.VISIBLE);}
        tile.view.setContentDescription(tile.entry.label+(description.isEmpty()?"":", "+description));
    }
    private void positionOrderBadge(Tile tile){if(tile.orderBadge==null||tile.view.getWidth()<=0)return;int size=dp(20),margin=dp(6);tile.orderBadge.setBounds(tile.view.getWidth()-size-margin,margin,tile.view.getWidth()-margin,margin+size);}
    private void revealFocused(View card){
        if(!manage&&dock!=null&&dockTrack!=null&&homeLines.contains(card.getParent())){
            if(destroyed||!resumed||dock.getWidth()<=0||root.findFocus()!=card)return;
            int[] tilePosition=new int[2],viewport=new int[2];card.getLocationInWindow(tilePosition);dock.getLocationInWindow(viewport);
            float currentScale=card.getScaleX(),targetScale=FocusModel.safeScale(card.getWidth(),dp(8),1.085f);
            int animationGutter=Math.max(0,Math.round((targetScale-currentScale)*card.getWidth()*.5f));
            int left=tilePosition[0]-viewport[0]-animationGutter-dp(5);
            int right=tilePosition[0]-viewport[0]+Math.round(card.getWidth()*currentScale)+animationGutter+dp(5);
            int delta=left<0?left:right>dock.getWidth()?right-dock.getWidth():0;
            int x=dock.getScrollX(),max=Math.max(0,dockTrack.getWidth()-dock.getWidth()),target=Math.max(0,Math.min(max,x+delta));
            if(target!=x){if(reducedMotion())dock.scrollTo(target,0);else dock.smoothScrollTo(target,0);}
            return;
        }
        if(destroyed||!resumed||gridViewport==null||gridViewport.getHeight()<=0||card.getHeight()<=0||root.findFocus()!=card)return;
        View row=card.getParent() instanceof View?(View)card.getParent():card;
        View target=Math.round(row.getHeight()*row.getScaleY())<=gridViewport.getHeight()?row:card;
        int[] position=new int[2],viewportPosition=new int[2];
        target.getLocationInWindow(position);gridViewport.getLocationInWindow(viewportPosition);
        int top=position[1]-viewportPosition[1],bottom=top+Math.round(target.getHeight()*target.getScaleY());
        int height=gridViewport.getHeight();
        int delta=top<0?top:bottom>height?bottom-height:0;
        int current=gridViewport.getScrollY(),maximum=Math.max(0,grid.getHeight()-height);
        int destination=Math.max(0,Math.min(maximum,current+delta));
        if(destination!=current){if(reducedMotion())gridViewport.scrollBy(0,destination-current);else gridViewport.smoothScrollBy(0,destination-current);}
        else if(delta!=0)card.requestRectangleOnScreen(new android.graphics.Rect(0,0,card.getWidth(),card.getHeight()),reducedMotion());
    }
    private void setRowActive(View row,boolean active){
        if(!manage&&homeLines.contains(row)){row.setBackgroundColor(Color.TRANSPARENT);row.animate().cancel();if(reducedMotion())row.setScaleY(active?1.025f:1f);else row.animate().scaleY(active?1.025f:1f).setDuration(150).start();return;}
        if(!manage)row.setBackground(new DwellArt.Shelf(active,dp(20),dp(1)));
        else if(active)row.setBackground(shape(Color.rgb(12,35,57),Color.TRANSPARENT,0));else row.setBackgroundColor(Color.TRANSPARENT);
        row.animate().cancel();float scale=active?1.025f:1f;
        if(reducedMotion())row.setScaleY(scale);else row.animate().scaleY(scale).setDuration(150).start();
    }
    private boolean reducedMotion(){try{return Settings.Global.getFloat(getContentResolver(),Settings.Global.ANIMATOR_DURATION_SCALE,1f)==0f;}catch(RuntimeException unavailable){return false;}}
    private interface MenuAction {void choose(int index);}
    private void showActionDialog(String label,List<String> actions,MenuAction choose){
        final String oldFocus=focusKey;
        int safeHeight=getResources().getDisplayMetrics().heightPixels-root.getPaddingTop()-root.getPaddingBottom();
        boolean smallDialog=safeHeight<dp(345)||dp((actions.size()+1)*56+70)>safeHeight;
        Dialog dialog=new Dialog(this);dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dialog.setCancelable(true);dialog.setCanceledOnTouchOutside(true);
        LinearLayout panel=new LinearLayout(this);panel.setOrientation(LinearLayout.VERTICAL);
        panel.setBackground(shape(CARD,EDGE,1));panel.setPadding(dp(18),dp(smallDialog?8:16),dp(18),dp(smallDialog?8:16));
        TextView heading=text(label,20,TEXT);heading.setTypeface(Typeface.DEFAULT_BOLD);
        heading.setMaxLines(smallDialog?1:2);heading.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams titleParams=new LinearLayout.LayoutParams(-1,-2);titleParams.bottomMargin=dp(smallDialog?6:12);panel.addView(heading,titleParams);
        List<View> options=new ArrayList<>();
        for(int i=0;i<=actions.size();i++){
            final int index=i;
            Button button=new Button(this);button.setId(View.generateViewId());button.setAllCaps(false);
            button.setText(index==actions.size()?"Cancel":actions.get(index));button.setTextColor(TEXT);
            button.setTextSize(16*uiScale);button.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);
            button.setPadding(dp(16),dp(6),dp(16),dp(6));button.setSingleLine(false);button.setMaxLines(2);
            button.setEllipsize(TextUtils.TruncateAt.END);button.setBackground(states(false));
            button.setFocusable(true);button.setFocusableInTouchMode(true);
            button.setOnClickListener(v->{dialog.dismiss();if(index<actions.size())choose.choose(index);});
            LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-1,dp(smallDialog?(actions.size()>2?38:42):Math.round((fontScale>1.3f?62:48)*uiScale)));
            lp.setMargins(0,0,0,dp(smallDialog?4:7));panel.addView(button,lp);options.add(button);
        }
        for(int i=0;i<options.size();i++){
            View v=options.get(i);v.setNextFocusLeftId(v.getId());v.setNextFocusRightId(v.getId());
            v.setNextFocusUpId(options.get(Math.max(0,i-1)).getId());
            v.setNextFocusDownId(options.get(Math.min(options.size()-1,i+1)).getId());
        }
        ScrollView dialogScroll=new ScrollView(this);dialogScroll.setFillViewport(false);dialogScroll.addView(panel,new ScrollView.LayoutParams(-1,-2));
        dialog.setContentView(dialogScroll);
        dialog.setOnDismissListener(d->{if(resumed&&!destroyed)requestFocus(oldFocus);});
        dialog.show();Window window=dialog.getWindow();
        if(window!=null){
            window.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            window.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);window.setDimAmount(.55f);
            window.setGravity(Gravity.CENTER);
            int safe=getResources().getDisplayMetrics().widthPixels-root.getPaddingLeft()-root.getPaddingRight();
            window.setLayout(Math.min(safe,dp(Math.round(420*uiScale))),Math.min(safeHeight,dp((actions.size()+1)*(smallDialog?43:56)+64)));
        }
        options.get(0).requestFocus();
    }
    private boolean canMove(AppCatalogue.Entry entry){
        if(!visible(entry)||entry.pkg.equals(explicitFeature))return false;
        int priority=OrderModel.priority(entry.pkg,explicitFeature,pins);for(AppCatalogue.Entry e:snapshot)if(!entry.pkg.equals(e.pkg)&&visible(e)&&OrderModel.priority(e.pkg,explicitFeature,pins)==priority)return true;return false;
    }
    private void showOptions(AppCatalogue.Entry entry){
        final boolean shown=visible(entry),locked=VisibilityPolicy.alwaysShown(entry.pkg),pinned=pins.contains(entry.pkg);
        final ArrayList<String> choices=new ArrayList<>();choices.add("Open");
        if(canMove(entry))choices.add("Move");
        if(!locked)choices.add(shown?"Hide from Home":"Show on Home");
        if(shown||pinned)choices.add(pinned?"Unpin":"Pin to favourites");
        if(shown||entry.pkg.equals(explicitFeature))choices.add(entry.pkg.equals(explicitFeature)?"Clear featured app":"Feature first on Home");
        if(!manage)choices.add("Manage this app");
        showActionDialog(entry.label,choices,index->{String action=choices.get(index);
            switch(action){case "Open":launch(entry);break;case "Move":beginMove(entry);break;
                case "Hide from Home":case "Show on Home":setAppVisibility(entry,shown);break;
                case "Pin to favourites":case "Unpin":
                    if(pinned)pins.remove(entry.pkg);else{pins.add(entry.pkg);promoteDock(entry.pkg);}preferences.edit().putString(DeckModel.PIN_KEY,DeckModel.savePins(pins)).apply();refreshOrder(entry);break;
                case "Clear featured app":explicitFeature="";preferences.edit().remove(DeckModel.FEATURE_KEY).apply();refreshOrder(entry);break;
                case "Feature first on Home":explicitFeature=entry.pkg;preferences.edit().putString(DeckModel.FEATURE_KEY,explicitFeature).apply();refreshOrder(entry);break;
                case "Manage this app":manage=true;firstSelection=false;userNavigation++;showHeader();renderPage(entry.pkg,true);break;}
        });
    }
    private void refreshOrder(AppCatalogue.Entry entry){
        if(manage){ArrayList<AppCatalogue.Entry> order=dockEntries();currentFeature=order.isEmpty()?"":order.get(0).pkg;for(Tile tile:tiles.values())updateTile(tile);}
        else renderPage(entry.pkg,true);
    }
    private void setAppVisibility(AppCatalogue.Entry entry,boolean shown){
        preferences.edit().putInt(entry.pkg,shown?VisibilityPolicy.HIDE:VisibilityPolicy.SHOW).apply();
        if(manage){ArrayList<AppCatalogue.Entry> order=dockEntries();currentFeature=order.isEmpty()?"":order.get(0).pkg;for(Tile tile:tiles.values())updateTile(tile);}
        else{ArrayList<AppCatalogue.Entry> remaining=dockEntries();int old=displayedStart+Math.max(0,indexOf(displayed,entry.pkg));String next=remaining.isEmpty()?"head_settings":remaining.get(Math.min(old,remaining.size()-1)).pkg;renderPage(next,true);}
    }
    private void promoteDock(String pkg){
        dockOrder.remove(pkg);dockOrder.add(0,pkg);preferences.edit().putString(DOCK_ORDER_KEY,OrderModel.encode(dockOrder)).apply();
    }
    private void beginMove(AppCatalogue.Entry entry){
        if(!visible(entry))return;
        if(entry.pkg.equals(explicitFeature)){Toast.makeText(this,"Featured app stays first. Clear the featured app to move it.",Toast.LENGTH_LONG).show();return;}
        boolean wasManage=manage;moveFromManage=manage;if(manage){manage=false;layoutDimensions(false);}
        List<String> shelfKeys=new ArrayList<>();for(AppCatalogue.Entry e:dockEntries())shelfKeys.add(e.pkg);
        if(shelfKeys.size()<2||!shelfKeys.contains(entry.pkg)){manage=wasManage;layoutDimensions(manage);Toast.makeText(this,"Only one movable app in the dock.",Toast.LENGTH_SHORT).show();return;}
        List<String> seed=new ArrayList<>(shelfKeys);for(String k:dockOrder)if(!seed.contains(k))seed.add(k);try{moving=new OrderModel.Session(seed,shelfKeys,entry.pkg);}catch(IllegalArgumentException invalid){manage=wasManage;layoutDimensions(manage);return;}
        if(wasManage)showHeader();
        showMessage("Use arrows to move · OK to save · Back to cancel");
        renderPage(entry.pkg,true);
    }
    private String keyOf(View v){for(Map.Entry<String,View> e:focusViews.entrySet())if(e.getValue()==v)return e.getKey();return "";}
    private static final class MoveTarget {final int index;final String feedback;MoveTarget(int index,String feedback){this.index=index;this.feedback=feedback;}}
    private MoveTarget moveTarget(List<String> order,int from,int key){
        int local=from-displayedStart;
        int to=-1;int row=local/homeRowSpan,col=local%homeRowSpan;
        boolean vertical=key==KeyEvent.KEYCODE_DPAD_UP||key==KeyEvent.KEYCODE_DPAD_DOWN;boolean noRow=false;
        int targetStart=-1,targetEnd=-1;
        if(vertical){int targetRow=row+(key==KeyEvent.KEYCODE_DPAD_UP?-1:1);targetStart=displayedStart+targetRow*homeRowSpan;targetEnd=Math.min(displayedStart+displayed.size(),targetStart+homeRowSpan);
            if(targetRow>=0&&targetRow<homeLines.size())to=OrderModel.nearestInRow(order,from,targetStart,targetEnd,explicitFeature,pins,col);else noRow=true;
        }else{int step=key==KeyEvent.KEYCODE_DPAD_LEFT?-1:1;to=from+step;
            // Within the visible window, horizontal arrows exchange adjacent cards in the same row.
            int nextLocal=local+step;
            if(nextLocal>=0&&nextLocal<displayed.size()&&nextLocal/homeRowSpan!=row)return new MoveTarget(-1,"End of row · OK save · Back cancel");
        }
        if(to<0||to>=order.size()||local<0||OrderModel.priority(moving.selected,explicitFeature,pins)!=OrderModel.priority(order.get(to),explicitFeature,pins)){
            boolean featureBlock=to>=0&&to<order.size()&&order.get(to).equals(explicitFeature),pinBlock=to>=0&&to<order.size()&&pins.contains(order.get(to))!=pins.contains(moving.selected)&&!featureBlock;
            // The vertical search returns -1 for any incompatible row; inspect that row to explain the actual barrier.
            if(vertical&&!noRow&&to<0&&targetStart>=0&&targetEnd<=order.size())for(int i=targetStart;i<targetEnd;i++){
                String id=order.get(i);if(id.equals(explicitFeature))featureBlock=true;else if(pins.contains(id)!=pins.contains(moving.selected))pinBlock=true;
            }
            if(noRow)return new MoveTarget(-1,"No row in that direction · OK save · Back cancel");
            else if(pinBlock)return new MoveTarget(-1,pins.contains(moving.selected)?"Unpin to move past ordinary apps · OK save · Back cancel":"Pin to move before pinned apps · OK save · Back cancel");
            else if(featureBlock)return new MoveTarget(-1,"Featured app stays first · OK save · Back cancel");
            else if(vertical)return new MoveTarget(-1,"No compatible card in that row · OK save · Back cancel");
            else return new MoveTarget(-1,"End of apps · OK save · Back cancel");
        }
        return new MoveTarget(to,"");
    }
    private void updateMoveVisuals(){
        if(moving==null)return;
        List<String> order=moving.visible();int from=order.indexOf(moving.selected);if(from<0)return;
        int mask=0;Set<String> adjacent=new HashSet<>();
        int[] directions={KeyEvent.KEYCODE_DPAD_LEFT,KeyEvent.KEYCODE_DPAD_RIGHT,KeyEvent.KEYCODE_DPAD_UP,KeyEvent.KEYCODE_DPAD_DOWN};int[] flags={DwellArt.MoveArrows.LEFT,DwellArt.MoveArrows.RIGHT,DwellArt.MoveArrows.UP,DwellArt.MoveArrows.DOWN};
        for(int i=0;i<directions.length;i++){int target=moveTarget(order,from,directions[i]).index;if(target>=0){mask|=flags[i];adjacent.add(order.get(target));}}
        for(Tile tile:tiles.values()){
            boolean selected=tile.entry.pkg.equals(moving.selected);
            if(!selected){if(tile.moveShade==null){tile.moveShade=new DwellArt.MoveShade(dp(10));tile.view.getOverlay().add(tile.moveShade);tile.view.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,orr,ob)->tile.moveShade.setBounds(0,0,r-l,b-t));}tile.moveShade.setBounds(0,0,tile.view.getWidth(),tile.view.getHeight());tile.moveShade.setStrength(adjacent.contains(tile.entry.pkg)?70:105);}
            if(selected){if(tile.moveArrows==null){tile.moveArrows=new DwellArt.MoveArrows(dp(22));tile.view.getOverlay().add(tile.moveArrows);tile.view.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,orr,ob)->tile.moveArrows.setBounds(0,0,r-l,b-t));}
                tile.moveArrows.setBounds(0,0,tile.view.getWidth(),tile.view.getHeight());tile.moveArrows.setBanner(tile.showingBanner);tile.moveArrows.setMask(mask);
            }
        }
    }
    private void moveKey(int key){
        if(moving==null)return;
        List<String> order=moving.visible();int from=order.indexOf(moving.selected),local=from-displayedStart;
        MoveTarget target=moveTarget(order,from,key);int to=target.index;
        if(to<0){showMessage(target.feedback);return;}
        showMessage("Use arrows to move · OK to save · Back to cancel");
        if(!moving.swapTo(order.get(to)))return;
        if(to<displayedStart||to>=displayedStart+displayed.size()){renderPage(moving.selected,true);return;}
        int targetLocal=to-displayedStart;
        Tile sourceTile=tiles.get(order.get(from)),targetTile=tiles.get(order.get(to));
        if(sourceTile==null||targetTile==null){renderPage(moving.selected,true);return;}
        LinearLayout sourceLine=homeLines.get(local/homeRowSpan),targetLine=homeLines.get(targetLocal/homeRowSpan);
        int sourceCol=local%homeRowSpan,targetCol=targetLocal%homeRowSpan;
        android.view.ViewGroup.LayoutParams sourceParams=sourceTile.view.getLayoutParams(),targetParams=targetTile.view.getLayoutParams();
        sourceLine.removeView(sourceTile.view);targetLine.removeView(targetTile.view);
        if(sourceLine==targetLine&&sourceCol>targetCol){targetLine.addView(sourceTile.view,targetCol,sourceParams);sourceLine.addView(targetTile.view,sourceCol,targetParams);}
        else{sourceLine.addView(targetTile.view,sourceCol,targetParams);targetLine.addView(sourceTile.view,targetCol,sourceParams);}
        Collections.swap(displayed,local,targetLocal);
        // No art decode, new card, or header rebuild for a two-card exchange.
        linkHomeRows();updateMoveVisuals();requestFocus(moving.selected);View card=focusViews.get(moving.selected);if(card!=null)card.post(()->revealFocused(card));
    }
    private void finishMove(boolean save){
        if(moving==null)return;String pkg=moving.selected;
        if(save){dockOrder=moving.commit();preferences.edit().putString(DOCK_ORDER_KEY,OrderModel.encode(dockOrder)).apply();}
        moving=null;showMessage("");if(moveFromManage){manage=true;showHeader();}moveFromManage=false;renderPage(pkg,true);
    }
    // Legacy override preference keys remain untouched for rollback. Auto is always active here.
    private int artMode(String pkg){return AppArtwork.AUTO;}
    private void restoreDefaults(){
        showActionDialog("Restore app visibility, order, pins, featured choice and icons?",Collections.singletonList("Restore"),index->{
            int wall=wallpaperChoice();preferences.edit().clear().putInt(WALLPAPER_KEY,wall).apply();pins.clear();manualOrder.clear();dockOrder.clear();explicitFeature="";
            ArrayList<AppCatalogue.Entry> order=dockEntries();currentFeature=order.isEmpty()?"":order.get(0).pkg;
            for(Tile tile:tiles.values())updateTile(tile);
            pageEpoch++;scheduleIcons();
        });
    }
    private void changePage(int delta){page(currentPage()+delta);renderPage("",false);}
    private void linkHorizontal(List<? extends View> line){
        for(int i=0;i<line.size();i++){View v=line.get(i);v.setNextFocusLeftId(line.get(FocusModel.wrap(i,-1,line.size())).getId());v.setNextFocusRightId(line.get(FocusModel.wrap(i,1,line.size())).getId());}
    }
    private void linkFocus(List<List<View>> rows){
        ArrayList<List<View>> all=new ArrayList<>(headerRows);
        all.addAll(rows);
        all.addAll(footerRows);
        appRows=new ArrayList<>(rows);
        for(int r=0;r<all.size();r++){
            List<View> row=all.get(r);linkHorizontal(row);
            for(int c=0;c<row.size();c++){
                View v=row.get(c);
                List<View> above=all.get((r+all.size()-1)%all.size());
                List<View> below=all.get((r+1)%all.size());
                v.setNextFocusUpId(above.isEmpty()?v.getId():above.get(Math.min(c,above.size()-1)).getId());
                v.setNextFocusDownId(below.isEmpty()?v.getId():below.get(Math.min(c,below.size()-1)).getId());
            }
        }
        // Once laid out, map vertical arrows to the nearest real card centre, including the wide hero,
        // shorter rows and the footer/dock. The synchronous links above work before the first layout.
        final int generation=pageEpoch;
        root.post(()->{if(destroyed||generation!=pageEpoch)return;
            for(int r=0;r<all.size();r++){
                List<View> row=all.get(r);List<View> above=all.get((r+all.size()-1)%all.size());
                List<View> below=all.get((r+1)%all.size());
                for(View v:row){
                    if(!v.isAttachedToWindow()||!v.isLaidOut())continue;
                    v.setNextFocusUpId(nearestView(v,above).getId());v.setNextFocusDownId(nearestView(v,below).getId());
                }
            }
        });
    }
    private View nearestView(View source,List<View> target){
        if(target.isEmpty())return source;
        float[] centres=new float[target.size()];int[] location=new int[2];
        source.getLocationInWindow(location);float x=location[0]+source.getWidth()*.5f;
        for(int i=0;i<target.size();i++){View v=target.get(i);v.getLocationInWindow(location);centres[i]=location[0]+v.getWidth()*.5f;}
        return target.get(FocusModel.nearest(x,centres));
    }
    private boolean requestFocus(String key){
        View v=focusViews.get(key);return v!=null&&v.requestFocus();
    }
    private void scheduleIcons(){
        if(!resumed||destroyed||tiles.isEmpty())return;
        if(iconTask!=null)iconTask.cancel(true);
        final int life=lifecycleEpoch,gen=pageEpoch;
        final int iconMax=Math.max(48,Math.min(160,dp(Math.max(56,galleryIconDp))));
        final int bannerMax=Math.max(128,Math.min(420,dp(Math.max(110,cardWidthDp-10))));
        final Map<Tile,Integer> pending=new LinkedHashMap<>();
        for(Tile tile:tiles.values()){
            if(tile.art.getVisibility()==View.GONE)continue;
            int mode=artMode(tile.entry.pkg);
            boolean prefer=tile.home;
            String key=artCacheKey(tile,mode,iconMax,bannerMax,prefer);
            if(key.equals(tile.appliedArtKey))continue;
            AppArtwork.Rendered image=icons.get(key);
            if(image!=null){applyArt(tile,image);tile.appliedArtKey=key;}else pending.put(tile,mode);
        }
        if(pending.isEmpty())return;
        iconTask=iconWorker.submit(()->{
            for(Map.Entry<Tile,Integer> request:pending.entrySet()){
                if(Thread.currentThread().isInterrupted())return;
                Tile tile=request.getKey();int mode=request.getValue();
                boolean prefer=tile.home;
                String key=artCacheKey(tile,mode,iconMax,bannerMax,prefer);
                AppArtwork.Rendered bitmap=icons.get(key);
                if(bitmap==null){bitmap=AppArtwork.loadTile(tile.entry,getPackageManager(),iconMax,bannerMax,getResources().getDisplayMetrics().densityDpi,mode,prefer?tile.cardAspect100:0);if(bitmap!=null&&!Thread.currentThread().isInterrupted())icons.put(key,bitmap);}
                if(Thread.currentThread().isInterrupted())return;
                if(bitmap!=null){
                    final AppArtwork.Rendered image=bitmap;
                    runOnUiThread(()->{if(!destroyed&&resumed&&life==lifecycleEpoch&&gen==pageEpoch&&tiles.get(tile.entry.pkg)==tile){applyArt(tile,image);tile.appliedArtKey=key;}});
                }
            }
        });
    }
    private String artCacheKey(Tile tile,int mode,int iconMax,int bannerMax,boolean prefer){
        return tile.entry.iconKey(iconMax)+"\nart"+mode+(prefer?"\ndock"+bannerMax+"/"+tile.cardAspect100:"");
    }
    private void applyArt(Tile tile,AppArtwork.Rendered rendered){
        boolean banner=tile.home&&rendered.banner&&rendered.fullTile;
        if(tile.showingBanner!=banner){
            tile.showingBanner=banner;if(tile.moveArrows!=null)tile.moveArrows.setBanner(banner);
            LinearLayout.LayoutParams ap=banner?new LinearLayout.LayoutParams(-1,-1):new LinearLayout.LayoutParams(tile.iconSize,tile.iconSize);
            ap.setMargins(0,0,0,banner?0:tile.iconMargin);
            tile.art.setLayoutParams(ap);tile.label.setVisibility(banner?View.GONE:View.VISIBLE);
            if(tile.home)tile.view.setPadding(dp(banner?2:6),dp(banner?2:3),dp(banner?2:6),dp(banner?2:3));
        }
        // A declared banner is original artwork intended for a TV launcher. Preserve its aspect;
        // the tile continues to expose the installed app label to accessibility and the options menu.
        ((DwellArt.BannerImage)tile.art).rounded(banner?dp(8):0);tile.art.setScaleType(ImageView.ScaleType.FIT_CENTER);
        tile.art.setImageBitmap(rendered.bitmap);
    }
    private void launch(AppCatalogue.Entry entry){
        Intent launch=new Intent(Intent.ACTION_MAIN).addCategory(entry.category).setComponent(entry.component).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try{startActivity(launch);}
        catch(ActivityNotFoundException|SecurityException unavailable){Toast.makeText(this,"This app could not be opened.",Toast.LENGTH_LONG).show();requestCatalogue();}
    }
    private void openSettings(){
        Intent amazon=new Intent("amazon.intent.action.MAINSETTINGS").setComponent(new ComponentName("com.amazon.tv.launcher","com.amazon.tv.launcher.ui.MainSettingsActivity"));
        try{startActivity(amazon);return;}catch(ActivityNotFoundException|SecurityException unavailable){}
        try{startActivity(new Intent(Settings.ACTION_SETTINGS));}
        catch(ActivityNotFoundException|SecurityException unavailable){Toast.makeText(this,"Settings is unavailable here. Use Fire TV Home > Settings.",Toast.LENGTH_LONG).show();}
    }
    private void openHomePicker(){
        Intent picker=HomePicker.picker(this);if(picker==null){openRoleFallback();return;}
        boolean initiallyEnabled;
        try{initiallyEnabled=HomePicker.isEnabled(this);}catch(RuntimeException unavailable){return;}
        try{
            if(!initiallyEnabled)HomePicker.enable(this,true);
            pickerPending=true;
            startActivityForResult(picker,HOME_PICKER_REQUEST);
        }catch(RuntimeException unavailable){
            pickerPending=false;
            // Capability checks established a known Home before enabling; the picker did not open.
            // Revert only the candidate this request enabled, never an observed selected alias.
            if(!initiallyEnabled&&HomePicker.selected(this)!=HomePicker.DWELL)try{HomePicker.enable(this,false);}catch(RuntimeException ignored){}
            Toast.makeText(this,"Home launcher settings are unavailable. Amazon Home is still available.",Toast.LENGTH_LONG).show();
        }
    }
    @Override protected void onActivityResult(int request,int result,Intent data){
        super.onActivityResult(request,result,data);
        if(request==HOME_ROLE_PREFLIGHT){finishRolePreflight();return;}
        if(request==HOME_ROLE_REQUEST){finishRoleConsent();return;}
        if(request==HOME_ROLE_RESTORE){finishRoleRestore();return;}
        if(request!=HOME_PICKER_REQUEST||!pickerPending)return;
        pickerPending=false;
        int selected=HomePicker.selected(this);
        if(HomePicker.canDisable(selected))try{HomePicker.enable(this,false);}catch(RuntimeException ignored){}
        if(selected==HomePicker.UNKNOWN)Toast.makeText(this,"Home selection could not be confirmed. Use the system Home launcher settings.",Toast.LENGTH_LONG).show();
        if(resumed&&!destroyed)renderPage(manage?"head_done":"head_settings",false);
    }
    // Android 10+ standard role consent is a separate fallback only when ordinary Home settings are absent.
    private void openRoleFallback(){
        HomeRoleRoute.Plan plan=HomeRoleRoute.probe(this);
        if(plan==null){Toast.makeText(this,"Normal Home settings are unavailable. Amazon Home is unchanged.",Toast.LENGTH_LONG).show();return;}
        if(plan.held==HomeRoleRoute.HELD){
            try{startActivityForResult(plan.recovery,HOME_ROLE_RESTORE);}
            catch(RuntimeException refused){Toast.makeText(this,"Default apps settings are unavailable. Open Amazon Home normally.",Toast.LENGTH_LONG).show();}
            return;
        }
        // No candidate or role state is changed while opening this preflight.
        showActionDialog("First check Home app in Default apps",Collections.singletonList("Open settings and check Amazon Home"),index->{
            HomeRoleRoute.Plan fresh=HomeRoleRoute.probe(this);
            if(fresh==null||fresh.held!=HomeRoleRoute.NOT_HELD||!plan.recoveryKey().equals(fresh.recoveryKey()))return;
            try{roleRecoveryKey=fresh.recoveryKey();startActivityForResult(fresh.recovery,HOME_ROLE_PREFLIGHT);}
            catch(RuntimeException refused){roleRecoveryKey="";Toast.makeText(this,"Default apps settings did not open. Home is unchanged.",Toast.LENGTH_LONG).show();}
        });
    }
    private void finishRolePreflight(){
        String expected=roleRecoveryKey;roleRecoveryKey="";
        HomeRoleRoute.Plan fresh=HomeRoleRoute.probe(this);
        if(expected.isEmpty()||fresh==null||fresh.held!=HomeRoleRoute.NOT_HELD||!expected.equals(fresh.recoveryKey()))return;
        // Android's generic settings action does not prove the OEM has a usable Home option.
        // Continue ONLY on the user's explicit observation that they can choose Amazon Home there.
        showActionDialog("Was Amazon Home selectable under Home app?",Collections.singletonList("Yes, ask Android to set Dwell"),index->beginRoleConsent(expected));
    }
    private void beginRoleConsent(String verifiedRecovery){
        Intent request=HomeRoleRoute.verifiedRequest(this,true,verifiedRecovery);
        if(request==null)return;
        try{
            roleAliasEnabledByRequest=!HomePicker.isEnabled(this);
            if(roleAliasEnabledByRequest)HomePicker.enable(this,true);
            roleConsentPending=true;
            startActivityForResult(request,HOME_ROLE_REQUEST);
        }catch(RuntimeException refused){
            roleConsentPending=false;
            rollbackRoleCandidate();
            Toast.makeText(this,"Android Home consent did not open. No role change was confirmed.",Toast.LENGTH_LONG).show();
        }
    }
    private void rollbackRoleCandidate(){
        if(HomeRoleRoute.rollbackCandidate(roleAliasEnabledByRequest,HomeRoleRoute.held(this),HomePicker.selected(this)))
            try{HomePicker.enable(this,false);}catch(RuntimeException ignored){}
        roleAliasEnabledByRequest=false;
    }
    private void finishRoleConsent(){
        if(!roleConsentPending)return;roleConsentPending=false;
        int held=HomeRoleRoute.held(this),selected=HomePicker.selected(this);
        if(held==HomeRoleRoute.HELD&&selected==HomePicker.DWELL){
            roleAliasEnabledByRequest=false;
            Toast.makeText(this,"Dwell is the reported system Home. Test the Home button. Restore in Default apps.",Toast.LENGTH_LONG).show();
        }else{
            rollbackRoleCandidate();
            Toast.makeText(this,"Home selection was not confirmed. Check Default apps or open Amazon Home.",Toast.LENGTH_LONG).show();
        }
        if(resumed&&!destroyed)renderPage(manage?"head_done":"head_settings",false);
    }
    private void finishRoleRestore(){
        int held=HomeRoleRoute.held(this),selected=HomePicker.selected(this);
        if(HomeRoleRoute.restoreCandidate(held,selected))try{HomePicker.enable(this,false);}catch(RuntimeException ignored){}
        if(held!=HomeRoleRoute.NOT_HELD||selected==HomePicker.UNKNOWN||selected==HomePicker.DWELL)
            Toast.makeText(this,"Amazon Home restoration was not confirmed. Check Default apps or open Amazon Home.",Toast.LENGTH_LONG).show();
        if(resumed&&!destroyed)renderPage(manage?"head_done":"head_settings",false);
    }
    private void openNetworkSettings(){
        if(moving!=null)finishMove(false);
        // Only standard, user-controlled Settings activities. Do not assume a private Fire OS component.
        for(String action:new String[]{Settings.ACTION_WIFI_SETTINGS,Settings.ACTION_WIRELESS_SETTINGS}){
            try{startActivity(new Intent(action));return;}catch(ActivityNotFoundException|SecurityException unavailable){}
        }
        Toast.makeText(this,"Network settings are unavailable here. Open Settings > Network.",Toast.LENGTH_LONG).show();
        openSettings();
    }
    private void openAmazonHome(){
        Intent home=new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).setPackage("com.amazon.tv.launcher").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try{startActivity(home);finish();}
        catch(ActivityNotFoundException|SecurityException unavailable){Toast.makeText(this,"Amazon Home could not be opened. Use TV settings or Choose Home in Settings when available.",Toast.LENGTH_LONG).show();}
    }
}
