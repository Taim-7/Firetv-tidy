package org.firetvtidy.apps;

import java.util.*;

/** Real package-backed shelves, with a single feature and bounded, lossless pages. */
final class DwellModel {
    static final int MEDIA=0,TOOLS=1,APPS=2,FAVORITES=3;
    private static final String[] MEDIA_ORDER={DeckModel.DEFAULT_FEATURE,"org.smarttube.stable","com.amazon.firetv.youtube","com.google.android.youtube.tv","com.stremio.one","com.netflix.ninja","com.netflix.mediaclient","com.acb.nvplayer","com.player.bear"};
    private static final String[] TOOLS_ORDER={"com.amazon.cloud9","com.amazon.tv.website_launcher","com.esaba.downloader","me.zhanghai.android.files","com.yablio.sendfilestotv","com.lonelycatgames.Xplore","info.t4w.vp"};
    static final class Section<T>{
        final String title;final int kind;final boolean firstFeatured;final List<T> items;
        Section(String title,int kind,boolean firstFeatured,List<T> items){this.title=title;this.kind=kind;this.firstFeatured=firstFeatured;this.items=items;}
    }
    static final class Content<T>{
        final List<Section<T>> sections=new ArrayList<>();final ArrayList<T> all=new ArrayList<>();
        void add(String title,int kind,boolean feature,List<T> items){
            if(items.isEmpty())return;sections.add(new Section<>(title,kind,feature,items));all.addAll(items);
        }
    }
    static int category(String pkg){
        for(String k:MEDIA_ORDER)if(k.equals(pkg))return MEDIA;
        for(String k:TOOLS_ORDER)if(k.equals(pkg))return TOOLS;
        return APPS;
    }
    private static <T> ArrayList<T> priority(List<T> items,Set<String> pins,String[] order,DeckModel.Key<T> key){
        LinkedHashMap<String,T> remaining=new LinkedHashMap<>();for(T item:items)remaining.put(key.key(item),item);
        ArrayList<T> result=new ArrayList<>();
        for(String p:pins){T item=remaining.remove(p);if(item!=null)result.add(item);}
        for(String p:order){T item=remaining.remove(p);if(item!=null)result.add(item);}
        result.addAll(remaining.values());return result;
    }
    static <T> Content<T> home(List<T> sorted,Set<String> pins,String explicit,DeckModel.Key<T> key,DeckModel.Visible<T> visible,int columns){
        return home(sorted,pins,explicit,key,visible,columns,Collections.<String>emptyList());
    }
    static <T> Content<T> home(List<T> sorted,Set<String> pins,String explicit,DeckModel.Key<T> key,DeckModel.Visible<T> visible,int columns,List<String> savedOrder){
        ArrayList<T> selected=DeckModel.homeOrder(sorted,pins,explicit,key,visible);
        Content<T> result=new Content<>();if(selected.isEmpty())return result;
        T featured=selected.remove(0);String featureKey=key.key(featured);
        ArrayList<T> media=new ArrayList<>(),tools=new ArrayList<>(),apps=new ArrayList<>(),favourites=new ArrayList<>();
        Set<String> seen=new HashSet<>();seen.add(featureKey);
        for(T item:selected){String id=key.key(item);if(!seen.add(id))continue;if(pins.contains(id)){favourites.add(item);continue;}
            switch(category(id)){case MEDIA:media.add(item);break;case TOOLS:tools.add(item);break;default:apps.add(item);}}
        ArrayList<T> first=OrderModel.apply(priority(media,pins,MEDIA_ORDER,key),savedOrder,key);first.add(0,featured);
        // Quick access contains fixed feature only if favourites are available. Otherwise retain
        // the original real app peers; manual order of these peers remains local to this section.
        apps=OrderModel.apply(apps,savedOrder,key);
        if(media.isEmpty()&&category(featureKey)!=MEDIA&&favourites.isEmpty()){
            while(first.size()<Math.max(1,columns-1)&&!apps.isEmpty())first.add(apps.remove(0));
        }
        result.add(category(featureKey)==MEDIA?"Media":"Quick access",MEDIA,true,first);
        result.add("Favourites",FAVORITES,false,OrderModel.apply(favourites,savedOrder,key));
        result.add("Tools",TOOLS,false,OrderModel.apply(priority(tools,pins,TOOLS_ORDER,key),savedOrder,key));
        result.add("Apps",APPS,false,apps);return result;
    }
    static <T> Content<T> catalogue(List<T> sorted,Set<String> pins,boolean favourites,DeckModel.Key<T> key,DeckModel.Visible<T> visible){
        Content<T> result=new Content<>();ArrayList<T> items=new ArrayList<>();
        if(favourites)items=DeckModel.ordered(sorted,pins,false,key,item->visible.visible(item)&&pins.contains(key.key(item)));
        else for(T item:sorted)if(visible.visible(item))items.add(item); // alphabetical visible-only.
        result.add("",APPS,false,items);return result;
    }
    static final class Row {
        final int from,to,kind,units;final boolean featured,heading;final String title;
        Row(int from,int to,int kind,int units,boolean featured,boolean heading,String title){
            this.from=from;this.to=to;this.kind=kind;this.units=units;this.featured=featured;this.heading=heading;this.title=title;
        }
    }
    static final class Page {
        final List<Row> rows=new ArrayList<>();int from,to,used;
    }
    static <T> List<Page> plan(Content<T> content,int columns,int space,int mediaHeight,int rowHeight,int headingHeight){
        columns=Math.max(2,Math.min(6,columns));List<Page> pages=new ArrayList<>();Page page=new Page();pages.add(page);
        int index=0,count=0;
        for(Section<T> section:content.sections){
            int end=index+section.items.size();boolean firstRow=true;
            while(index<end){
                boolean featured=section.firstFeatured&&firstRow;
                int capacity=columns;
                int stop=Math.min(end,index+Math.min(capacity,DeckModel.MAX_PAGE_SIZE));
                int items=stop-index,units=Math.max(items,Math.min(columns,3)),height=(section.kind==MEDIA?mediaHeight:rowHeight);
                boolean heading=!section.title.isEmpty()&&(firstRow||page.rows.isEmpty());
                int cost=height+(heading?headingHeight:0);
                if(!page.rows.isEmpty()&&(page.used+cost>space||count+items>DeckModel.MAX_PAGE_SIZE)){
                    page=new Page();page.from=index;pages.add(page);count=0;
                    heading=!section.title.isEmpty();cost=height+(heading?headingHeight:0);
                }
                page.rows.add(new Row(index,stop,section.kind,units,featured,heading,section.title));
                page.used+=cost;count+=items;index=stop;page.to=index;firstRow=false;
            }
        }
        return pages;
    }
    static int pageContaining(List<Page> pages,int index,int fallback){
        if(index>=0)for(int i=0;i<pages.size();i++)if(index>=pages.get(i).from&&index<pages.get(i).to)return i;
        return Math.max(0,Math.min(fallback,pages.size()-1));
    }
    private DwellModel(){}
}
