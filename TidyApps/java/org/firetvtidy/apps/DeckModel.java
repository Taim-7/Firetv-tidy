package org.firetvtidy.apps;

import java.util.*;

/** Stateless ordering and paging; package names are stable keys across upgrades. */
public final class DeckModel {
    public static final int MAX_PAGE_SIZE=24;
    public static final String PIN_KEY="_deck_pin_order_v1";
    public static final String FEATURE_KEY="_deck_feature_v1";
    public static final String DEFAULT_FEATURE="io.gh.reisxd.tizentube.cobalt";
    private static final String[] PEER_DEFAULTS={DEFAULT_FEATURE,"org.smarttube.stable","com.amazon.firetv.youtube","com.google.android.youtube.tv","com.stremio.one","com.amazon.cloud9"};
    public static LinkedHashSet<String> readPins(String stored) {
        LinkedHashSet<String> pins=new LinkedHashSet<>();
        if(stored==null)return pins;
        for(String pkg:stored.split("\n"))if(pkg.matches("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)+"))pins.add(pkg);
        return pins;
    }
    public static String savePins(Collection<String> pins) {
        StringBuilder result=new StringBuilder();
        for(String pkg:pins){if(result.length()>0)result.append('\n');result.append(pkg);}
        return result.toString();
    }
    public static <T> ArrayList<T> ordered(List<T> sorted,Set<String> pins,boolean manage,Key<T> key,Visible<T> visible) {
        ArrayList<T> result=new ArrayList<>();
        if(manage){result.addAll(sorted);return result;}
        Map<String,T> byKey=new LinkedHashMap<>();
        for(T item:sorted)if(visible.visible(item))byKey.put(key.key(item),item);
        for(String pin:pins){T item=byKey.remove(pin);if(item!=null)result.add(item);}
        result.addAll(byKey.values());return result;
    }
    public interface Key<T>{String key(T entry);}
    public interface Visible<T>{boolean visible(T entry);}
    public static int pageSize(int columns,int rows){return Math.max(1,Math.min(MAX_PAGE_SIZE,Math.max(1,columns)*Math.max(1,rows)));}
    public static int pages(int count,int size){return Math.max(1,(count+size-1)/size);}
    public static int clampPage(int requested,int count,int size){return Math.max(0,Math.min(requested,pages(count,size)-1));}
    public static int pageFor(int index,int size){return index<0?0:index/size;}
    /** A grouped page consumes measured row/heading heights and never splits cards across pages. */
    public static final class Row {
        public final int from,to;
        public final boolean pinned,heading;
        Row(int from,int to,boolean pinned,boolean heading){this.from=from;this.to=to;this.pinned=pinned;this.heading=heading;}
    }
    public static final class Page {
        public final List<Row> rows=new ArrayList<>();
        public int from(){return rows.isEmpty()?0:rows.get(0).from;}
        public int to(){return rows.isEmpty()?0:rows.get(rows.size()-1).to;}
    }
    public static List<Page> plan(int count,int pinnedCount,int columns,int available,int rowHeight,int pinnedRowHeight,int headingHeight,boolean manage){
        if(columns<1||rowHeight<1)throw new IllegalArgumentException("Invalid deck geometry");
        List<Page> pages=new ArrayList<>();
        Page page=new Page();pages.add(page);
        int space=0,cards=0;
        for(int first=0;first<count;){
            boolean pinned=!manage&&first<pinnedCount;
            int boundary=pinned?pinnedCount:count;
            int end=Math.min(boundary,first+Math.min(columns,MAX_PAGE_SIZE));
            boolean heading=!manage&&(page.rows.isEmpty()||page.rows.get(page.rows.size()-1).pinned!=pinned);
            int row=pinned?pinnedRowHeight:rowHeight;
            int height=row+(heading?headingHeight:0);
            if(!page.rows.isEmpty()&&(space+height>available||cards+end-first>MAX_PAGE_SIZE)){
                page=new Page();pages.add(page);space=0;cards=0;heading=!manage;height=row+(heading?headingHeight:0);
            }
            page.rows.add(new Row(first,end,pinned,heading));space+=height;cards+=end-first;first=end;
        }
        return pages;
    }
    public static int pageContaining(List<Page> pages,int index,int fallback){
        if(index>=0)for(int i=0;i<pages.size();i++)if(index>=pages.get(i).from()&&index<pages.get(i).to())return i;
        return Math.max(0,Math.min(fallback,pages.size()-1));
    }
    /** Featured app is moved rather than copied; invisible/uninstalled choices stay remembered. */
    public static <T> ArrayList<T> homeOrder(List<T> sorted,Set<String> pins,String explicit,Key<T> key,Visible<T> visible){
        ArrayList<T> result=ordered(sorted,pins,false,key,visible);
        if(result.isEmpty())return result;
        int choice=-1;
        if(explicit!=null&&!explicit.isEmpty())for(int i=0;i<result.size();i++)if(explicit.equals(key.key(result.get(i)))){choice=i;break;}
        if(choice<0)for(int i=0;i<result.size();i++)if(DEFAULT_FEATURE.equals(key.key(result.get(i)))){choice=i;break;}
        if(choice<0)choice=0; // already pin-ordered; otherwise first actual visible app.
        T featured=result.remove(choice);
        ArrayList<T> ordered=new ArrayList<>();ordered.add(featured);
        LinkedHashMap<String,T> remaining=new LinkedHashMap<>();for(T item:result)remaining.put(key.key(item),item);
        for(String pin:pins){T item=remaining.remove(pin);if(item!=null)ordered.add(item);}
        for(String pkg:PEER_DEFAULTS){T item=remaining.remove(pkg);if(item!=null)ordered.add(item);}
        ordered.addAll(remaining.values());
        return ordered;
    }
    public static final class ShelfPage {
        public final List<Row> peers=new ArrayList<>(),rows=new ArrayList<>();
        public boolean featured;
        public int featureHeight,from,to;
    }
    /** First page has a unique featured tile and peer rows; following pages only contain shelves. */
    public static List<ShelfPage> shelfPlan(int count,int pinnedAfterFeature,int columns,int peerColumns,
            int available,int shelfRowHeight,int peerRowHeight,int headingHeight,int minimumFeatureHeight,int maxPeerRows,boolean useFeature){
        List<ShelfPage> pages=new ArrayList<>();
        ShelfPage page=new ShelfPage();pages.add(page);int index=0,used=0,items=0;
        if(count>0&&useFeature&&available>=minimumFeatureHeight){
            page.featured=true;index=1;items=1;int peerHeight=0;
            while(index<count&&page.peers.size()<Math.max(1,Math.min(2,maxPeerRows))&&items<MAX_PAGE_SIZE){
                // The peer gallery is Quick access, not a fictional Favourites-only row.
                // Pins lead the order, then genuine supported apps fill every available slot.
                int last=Math.min(count,index+Math.min(peerColumns,MAX_PAGE_SIZE-items));
                boolean heading=page.peers.isEmpty();
                int cost=peerRowHeight+(heading?headingHeight:0);
                if(!page.peers.isEmpty()&&peerHeight+cost>available)break;
                page.peers.add(new Row(index,last,false,heading));peerHeight+=cost;items+=last-index;index=last;
            }
            page.featureHeight=Math.max(minimumFeatureHeight,peerHeight);used=page.featureHeight;
            page.to=index;
        }
        // When constrained we use the normal shelf; the featured selection remains first in order.
        for(;index<count;){
            boolean pinned=index>0&&index<=pinnedAfterFeature;
            int boundary=pinned?pinnedAfterFeature+1:count;
            int end=Math.min(boundary,index+Math.min(columns,MAX_PAGE_SIZE));
            boolean heading=page.rows.isEmpty()||page.rows.get(page.rows.size()-1).pinned!=pinned;
            int height=shelfRowHeight+(heading?headingHeight:0);
            if((page.featured||!page.rows.isEmpty())&&(used+height>available||items+end-index>MAX_PAGE_SIZE)){
                page=new ShelfPage();page.from=index;pages.add(page);used=0;items=0;heading=true;height=shelfRowHeight+headingHeight;
            }
            page.rows.add(new Row(index,end,pinned,heading));used+=height;items+=end-index;index=end;page.to=index;
        }
        return pages;
    }
    public static int shelfPageContaining(List<ShelfPage> pages,int index,int fallback){
        if(index>=0)for(int i=0;i<pages.size();i++)if(index>=pages.get(i).from&&index<pages.get(i).to)return i;
        return Math.max(0,Math.min(fallback,pages.size()-1));
    }
    private DeckModel(){}
}
