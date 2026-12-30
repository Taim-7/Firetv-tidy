package org.firetvtidy.apps;

import java.util.*;

/** Package-keyed local order; no app state or persistent writes are performed here. */
final class OrderModel {
    private static final int LIMIT=8192;
    private static boolean valid(String key){return key!=null&&key.length()<=255&&key.matches("[A-Za-z0-9_]+(?:\\.[A-Za-z0-9_]+)+");}
    private static ArrayList<String> clean(Collection<String> keys){
        LinkedHashSet<String> result=new LinkedHashSet<>();
        if(keys!=null)for(String k:keys){if(valid(k))result.add(k);if(result.size()>=LIMIT)break;}
        return new ArrayList<>(result);
    }
    static ArrayList<String> decode(String saved){
        if(saved==null||saved.isEmpty()||saved.length()>LIMIT*256)return new ArrayList<>();
        return clean(Arrays.asList(saved.split("\\r?\\n")));
    }
    static String encode(List<String> keys){
        StringBuilder result=new StringBuilder();for(String key:clean(keys)){if(result.length()>0)result.append('\n');result.append(key);}return result.toString();
    }
    static <T> ArrayList<T> apply(List<T> items,List<String> saved,DeckModel.Key<T> key){
        LinkedHashMap<String,T> remaining=new LinkedHashMap<>();
        for(T item:items){String id=key.key(item);if(!remaining.containsKey(id))remaining.put(id,item);}
        ArrayList<T> result=new ArrayList<>();
        for(String id:clean(saved))if(remaining.containsKey(id))result.add(remaining.remove(id));
        result.addAll(remaining.values());return result;
    }
    /** Explicit visible feature, then pinned apps, then ordinary apps. Keep the saved within-group order. */
    static int priority(String id,String feature,Set<String> pins){return id.equals(feature)?0:pins.contains(id)?1:2;}
    static <T> ArrayList<T> group(List<T> ordered,String feature,Set<String> pins,DeckModel.Key<T> key){
        ArrayList<T> result=new ArrayList<>();for(int p=0;p<3;p++)for(T item:ordered)if(priority(key.key(item),feature,pins)==p)result.add(item);return result;
    }
    /** Choose nearest valid same-priority card in the other visible row, including a short final row. */
    static int nearestInRow(List<String> order,int from,int start,int end,String feature,Set<String> pins,int column){
        if(from<0||from>=order.size()||start<0||end>order.size()||start>=end)return -1;
        int p=priority(order.get(from),feature,pins),best=-1,distance=Integer.MAX_VALUE;
        for(int i=start;i<end;i++){if(i==from||priority(order.get(i),feature,pins)!=p)continue;int d=Math.abs((i-start)-column);if(d<distance){best=i;distance=d;}}return best;
    }
    static final class Session {
        final String selected;
        private final ArrayList<String> original,baseline,visible;
        private final Set<String> shelf;
        private boolean changed;
        /** shelfKeys must be actual movable cards in one section, excluding its fixed feature. */
        Session(List<String> saved,List<String> shelfKeys,String selected){
            original=clean(saved);ArrayList<String> input=clean(shelfKeys);shelf=new HashSet<>(input);
            if(!shelf.contains(selected))throw new IllegalArgumentException("Choose a movable app in the shelf");
            this.selected=selected;
            visible=apply(input,original,x->x);
            baseline=new ArrayList<>(original);Set<String> existing=new HashSet<>(baseline);
            for(String id:visible)if(existing.add(id))baseline.add(id);
            if(baseline.size()>LIMIT)throw new IllegalArgumentException("Too many saved apps; reset local ordering first");
        }
        /** Reinsert at the target's current index. Right and left visibly exchange adjacent cards. */
        boolean moveTo(String targetKey){
            int from=visible.indexOf(selected),to=visible.indexOf(targetKey);
            if(to<0||to==from)return false;
            visible.remove(from);visible.add(to,selected);changed=true;return true;
        }
        /** Exchange the two real cards without shifting intervening items. */
        boolean swapTo(String targetKey){int from=visible.indexOf(selected),to=visible.indexOf(targetKey);if(to<0||from==to)return false;Collections.swap(visible,from,to);changed=true;return true;}
        boolean moveBy(int offset){
            int from=visible.indexOf(selected);long to=(long)from+offset;
            return to>=0&&to<visible.size()&&moveTo(visible.get((int)to));
        }
        /** A vertical move uses nearest allowed card, never a different category or fixed feature. */
        boolean moveVertical(List<String> targetRow,int nearestColumn){
            if(targetRow==null||targetRow.isEmpty())return false;
            int col=Math.max(0,Math.min(nearestColumn,targetRow.size()-1)),best=-1,distance=Integer.MAX_VALUE;
            for(int i=0;i<targetRow.size();i++){
                String key=targetRow.get(i);if(!shelf.contains(key)||selected.equals(key))continue;
                int d=Math.abs(i-col);if(d<distance){best=i;distance=d;}
            }
            return best>=0&&moveTo(targetRow.get(best));
        }
        ArrayList<String> visible(){return new ArrayList<>(visible);}
        /** Replace only this shelf's slots. Hidden/unavailable or other shelf IDs remain in position. */
        ArrayList<String> current(){
            ArrayList<String> result=new ArrayList<>(baseline);int i=0;
            for(int n=0;n<result.size();n++)if(shelf.contains(result.get(n)))result.set(n,visible.get(i++));
            return result;
        }
        ArrayList<String> commit(){return changed?current():new ArrayList<>(original);}
        ArrayList<String> cancel(){return new ArrayList<>(original);}
    }
    private OrderModel(){}
}
