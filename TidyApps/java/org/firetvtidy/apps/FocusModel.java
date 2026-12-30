package org.firetvtidy.apps;
/** Pure navigation geometry shared with the real views. */
final class FocusModel {
    static int wrap(int index,int delta,int count){
        if(count<=0)throw new IllegalArgumentException("empty row");
        int next=(index+delta)%count;return next<0?next+count:next;
    }
    /** Scale is clamped so the expanded edge cannot cross its reserved gutter. */
    static float safeScale(int size,int room,float target){
        return size<=0?1f:Math.max(1f,Math.min(target,1f+2f*Math.max(0,room)/size));
    }
    /** Nearest centre, stable leftward tie. The caller supplies real screen positions when laid out. */
    static int nearest(float source,float[] targets){
        if(targets.length==0)return -1;
        int best=0;
        for(int i=1;i<targets.length;i++)if(Math.abs(source-targets[i])<Math.abs(source-targets[best]))best=i;
        return best;
    }
    private FocusModel(){}
}
