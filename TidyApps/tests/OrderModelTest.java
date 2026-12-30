package org.firetvtidy.apps;
import java.util.*;
public class OrderModelTest {
    static int checks;
    static void check(boolean ok){checks++;if(!ok)throw new AssertionError("Case "+checks);}
    static List<String> l(String... keys){return Arrays.asList(keys);}
    public static void main(String[] args){
        List<String> original=l("org.a","org.other","org.b","org.hidden","org.c");
        List<String> shelf=l("org.a","org.b","org.c","org.new");
        OrderModel.Session s=new OrderModel.Session(original,shelf,"org.b");
        check(s.visible().equals(shelf));check(s.commit().equals(original));
        check(s.moveBy(1));check(s.visible().equals(l("org.a","org.c","org.b","org.new")));
        check(s.moveBy(1));check(s.visible().equals(l("org.a","org.c","org.new","org.b")));
        check(!s.moveBy(1));check(!s.moveTo("org.other"));check(!s.moveTo("org.feature"));
        check(s.moveBy(-3));check(s.visible().equals(l("org.b","org.a","org.c","org.new")));
        check(!s.moveBy(-1));check(!s.moveBy(Integer.MAX_VALUE));
        check(s.cancel().equals(original));
        List<String> committed=s.commit();check(committed.equals(l("org.b","org.other","org.a","org.hidden","org.c","org.new")));
        check(OrderModel.apply(l("org.a","org.b","org.c","org.new","org.future"),committed,x->x).equals(l("org.b","org.a","org.c","org.new","org.future")));
        check(OrderModel.apply(l("org.a","org.hidden","org.new","org.b","org.c"),committed,x->x).equals(l("org.b","org.a","org.hidden","org.c","org.new")));
        check(OrderModel.apply(l("org.a","org.a","org.b"),committed,x->x).equals(l("org.b","org.a")));
        check(OrderModel.decode("org.a\norg.a\r\ninvalid key\n\norg.b\norg.c\0").equals(l("org.a","org.b")));
        check(OrderModel.decode(OrderModel.encode(committed)).equals(committed));
        check(OrderModel.decode(null).isEmpty());
        check(OrderModel.encode(l("org.a","bad key","org.b","org.a")).equals("org.a\norg.b"));
        s=new OrderModel.Session(original,shelf,"org.a");
        check(s.moveVertical(l("org.feature","org.c","org.new"),0));check(s.visible().equals(l("org.b","org.c","org.a","org.new")));
        check(!s.moveVertical(l("org.other","org.feature"),0));
        check(s.moveVertical(l("org.b"),5));check(s.visible().equals(l("org.a","org.b","org.c","org.new")));
        try{new OrderModel.Session(original,shelf,"org.feature");throw new AssertionError("Feature not excluded");}catch(IllegalArgumentException ok){checks++;}
        // Every move preserves all membership and the independent feature/other category positions.
        for(int count=1;count<=150;count++){
            List<String> keys=new ArrayList<>();for(int i=0;i<count;i++)keys.add("org.app"+i);
            for(int selected=0;selected<count;selected++){
                List<String> saved=new ArrayList<>(keys);saved.add(0,"org.feature");saved.add("org.hidden");
                OrderModel.Session run=new OrderModel.Session(saved,keys,keys.get(selected));
                for(int move=0;move<count+1;move++)run.moveBy(1);
                check(run.visible().get(count-1).equals(keys.get(selected)));check(run.cancel().equals(saved));
                List<String> result=run.commit();check(new HashSet<>(result).equals(new HashSet<>(saved)));check(result.size()==saved.size());
                check(result.get(0).equals("org.feature")&&result.get(result.size()-1).equals("org.hidden"));
            }
        }
        // Actual Home shelves: one feature, one favorite shelf, no duplicated pin or hidden card.
        List<String> all=l(DeckModel.DEFAULT_FEATURE,"org.smarttube.stable","com.amazon.cloud9","org.alpha","org.beta","org.hidden");
        Set<String> pins=new LinkedHashSet<>(l(DeckModel.DEFAULT_FEATURE,"org.beta","com.amazon.cloud9","org.hidden"));
        DwellModel.Content<String> home=DwellModel.home(all,pins,"",x->x,x->!x.equals("org.hidden"),5,l("com.amazon.cloud9","org.beta"));
        check(home.all.equals(l(DeckModel.DEFAULT_FEATURE,"org.smarttube.stable","com.amazon.cloud9","org.beta","org.alpha")));
        check(home.sections.size()==3&&home.sections.get(1).kind==DwellModel.FAVORITES);
        check(home.sections.get(1).items.equals(l("com.amazon.cloud9","org.beta")));
        check(pins.size()==4&&pins.contains("org.hidden"));
        for(int columns=2;columns<=6;columns++)for(int height:new int[]{150,260,500,800}){
            List<DwellModel.Page> pages=DwellModel.plan(home,columns,height,90,72,24);int n=0;
            for(DwellModel.Page p:pages)for(DwellModel.Row r:p.rows){check(r.from==n);n=r.to;}
            check(n==home.all.size());
        }
        OrderModel.Session exchange=new OrderModel.Session(original,shelf,"org.a");check(exchange.swapTo("org.new"));check(exchange.visible().equals(l("org.new","org.b","org.c","org.a")));check(!exchange.swapTo("org.hidden"));check(exchange.cancel().equals(original));
        Set<String> groupPins=new HashSet<>(l("org.a","org.b"));List<String> ordered=l("org.a","org.b","org.c","org.d","org.e","org.f","org.g");
        check(OrderModel.group(ordered,"org.c",groupPins,x->x).equals(l("org.c","org.a","org.b","org.d","org.e","org.f","org.g")));
        check(OrderModel.group(ordered,"org.absent",groupPins,x->x).equals(ordered));
        check(OrderModel.group(ordered,"org.b",groupPins,x->x).equals(l("org.b","org.a","org.c","org.d","org.e","org.f","org.g")));
        check(OrderModel.nearestInRow(ordered,3,4,7,"",groupPins,3)==6);check(OrderModel.nearestInRow(ordered,0,4,7,"",groupPins,0)==-1);check(OrderModel.nearestInRow(ordered,5,0,4,"",groupPins,0)==2);
        System.out.println(checks+" order, movement, hidden-app and commit/cancel assertions passed.");
    }
}
