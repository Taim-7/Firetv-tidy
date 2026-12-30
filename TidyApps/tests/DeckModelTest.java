package org.firetvtidy.apps;
import java.util.*;
public class DeckModelTest{
 static int tests;
 static void check(boolean ok){tests++;if(!ok)throw new AssertionError("Case "+tests);}
 public static void main(String[]args){
  LinkedHashSet<String> pins=DeckModel.readPins("org.a\norg.b\norg.a\ninvalid key\norg.c");
  check(new ArrayList<>(pins).equals(Arrays.asList("org.a","org.b","org.c")));
  check(DeckModel.savePins(pins).equals("org.a\norg.b\norg.c"));
  List<String> sorted=Arrays.asList("org.a","org.b","org.c","org.d");
  check(DeckModel.ordered(sorted,pins,false,x->x,x->!x.equals("org.b")).equals(Arrays.asList("org.a","org.c","org.d")));
  check(DeckModel.ordered(sorted,new LinkedHashSet<>(Arrays.asList("org.d","org.a","org.unknown")),false,x->x,x->true).equals(Arrays.asList("org.d","org.a","org.b","org.c")));
  check(DeckModel.ordered(sorted,pins,true,x->x,x->false).equals(sorted));
  for(int count=0;count<=600;count++)for(int columns=2;columns<=4;columns++)for(int rows=1;rows<=12;rows++){
   int size=DeckModel.pageSize(columns,rows),pages=DeckModel.pages(count,size);
   check(size>=1&&size<=24&&pages>=1);
   check(DeckModel.clampPage(-2,count,size)==0);
   check(DeckModel.clampPage(Integer.MAX_VALUE,count,size)==pages-1);
   check((pages-1)*size<=count&&pages*size>=count);
   if(count>0)check(DeckModel.pageFor(count-1,size)==pages-1);
  }
  for(int count:new int[]{0,1,2,4,5,6,9,12,17,24,25,40,75,100,200})
   for(int pinsCount=0;pinsCount<=count;pinsCount++)
    for(int columns=2;columns<=6;columns++)
     for(int height:new int[]{155,205,320,420,600,840}){
      List<DeckModel.Page> planned=DeckModel.plan(count,pinsCount,columns,height,118,140,26,false);
      int pos=0;
      for(int pageIndex=0;pageIndex<planned.size();pageIndex++){
       DeckModel.Page pg=planned.get(pageIndex);int used=0,cards=0;
       check(pg.from()==pos);boolean lastPinned=false,first=true;
       for(DeckModel.Row row:pg.rows){
        check(row.from==pos);check(row.to>row.from&&row.to-row.from<=columns);
        check(row.pinned==(row.from<pinsCount));check(!(row.from<pinsCount&&row.to>pinsCount));
        check(row.heading==(first||row.pinned!=lastPinned));
        used+=(row.pinned?140:118)+(row.heading?26:0);cards+=row.to-row.from;
        check(DeckModel.pageContaining(planned,row.from,-1)==pageIndex);
        pos=row.to;first=false;lastPinned=row.pinned;
       }
       check(used<=height||pg.rows.size()==1);check(cards<=24);
       if(count>0)check(cards>0);
      }
      check(pos==count);check(DeckModel.pageContaining(planned,-1,Integer.MAX_VALUE)==planned.size()-1);
     }
  List<String> peerInput=Arrays.asList("org.alpha","org.smarttube.stable","com.amazon.cloud9","com.amazon.firetv.youtube",DeckModel.DEFAULT_FEATURE,"org.pinned");
  check(DeckModel.homeOrder(peerInput,new LinkedHashSet<>(Arrays.asList("org.pinned")),"",x->x,x->true).equals(Arrays.asList(DeckModel.DEFAULT_FEATURE,"org.pinned","org.smarttube.stable","com.amazon.firetv.youtube","com.amazon.cloud9","org.alpha")));
  List<String> featuredInput=Arrays.asList("org.pinned","org.other","io.gh.reisxd.tizentube.cobalt","org.last");
  check(DeckModel.homeOrder(featuredInput,new LinkedHashSet<>(Arrays.asList("org.pinned")),"",x->x,x->true).get(0).equals(DeckModel.DEFAULT_FEATURE));
  check(DeckModel.homeOrder(featuredInput,new LinkedHashSet<>(Arrays.asList("org.pinned")),"org.last",x->x,x->true).get(0).equals("org.last"));
  check(DeckModel.homeOrder(featuredInput,new LinkedHashSet<>(Arrays.asList("org.pinned")),"org.last",x->x,x->!x.equals("org.last")).get(0).equals(DeckModel.DEFAULT_FEATURE));
  check(DeckModel.homeOrder(featuredInput,new LinkedHashSet<>(Arrays.asList("org.pinned")),"",x->x,x->!x.equals(DeckModel.DEFAULT_FEATURE)).get(0).equals("org.pinned"));
  for(int count:new int[]{0,1,3,5,8,11,25,45,80,201})for(int pinned=0;pinned<Math.max(1,count);pinned++)
   for(int cols=2;cols<=6;cols++)for(int peers=2;peers<=5;peers++)for(int height:new int[]{150,230,320,430,650})for(int peerLimit:new int[]{1,2}) {
    List<DeckModel.ShelfPage> shelf=DeckModel.shelfPlan(count,pinned,cols,peers,height,72,90,24,110,peerLimit,true);
    int index=0;boolean featureSeen=false;
    for(int p=0;p<shelf.size();p++){
     DeckModel.ShelfPage page=shelf.get(p);check(page.from==index);
     if(page.featured){check(!featureSeen&&p==0&&count>0);check(page.peers.size()<=peerLimit);featureSeen=true;index++;
      for(DeckModel.Row row:page.peers){check(row.from==index&&row.to>row.from&&row.to-row.from<=peers);check(!row.pinned);index=row.to;}
     }else check(page.peers.isEmpty());
     for(DeckModel.Row row:page.rows){check(row.from==index&&row.to>row.from&&row.to-row.from<=cols);check(row.pinned==(row.from<=pinned));check(!row.pinned||row.to<=pinned+1);index=row.to;}
     int used=page.featureHeight;for(DeckModel.Row r:page.rows)used+=72+(r.heading?24:0);check(used<=height||page.rows.size()==1&&!page.featured);
     check(page.to==index&&page.to-page.from<=DeckModel.MAX_PAGE_SIZE);
     if(count>0)check(page.to>page.from);
    }
    check(index==count);check(featureSeen==(count>0));
   }
  System.out.println(tests+" paging, feature and pin-order assertions passed.");
 }
}
