package org.firetvtidy.apps;
public final class FocusModelTest {
    static int tests;
    static void check(boolean condition){tests++;if(!condition)throw new AssertionError("case "+tests);}
    public static void main(String[] args){
        for(int n=1;n<=25;n++)for(int i=0;i<n;i++){
            check(FocusModel.wrap(i,1,n)==(i+1)%n);
            check(FocusModel.wrap(i,-1,n)==(i+n-1)%n);
            check(FocusModel.wrap(FocusModel.wrap(i,1,n),-1,n)==i);
        }
        for(int s=1;s<=800;s++)for(int room=0;room<=10;room++){
            float scale=FocusModel.safeScale(s,room,1.055f);
            check(scale>=1f&&scale<=1.055f&&(scale-1)*s/2<=room+.0001f);
        }
        check(FocusModel.safeScale(0,4,1.035f)==1f);
        check(FocusModel.nearest(300,new float[]{100,280,500})==1);
        check(FocusModel.nearest(300,new float[]{200,400})==0);
        check(FocusModel.nearest(100,new float[]{})==-1);
        System.out.println(tests+" D-pad wrap, real-centre selection and focus-gutter cases passed.");
    }
}
