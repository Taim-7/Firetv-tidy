package org.firetvtidy.apps;

import android.graphics.*;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.app.Activity;
import android.widget.ImageView;

/** Small static, self-owned decorative surface and navigation glyphs. No animation or image IO. */
final class DwellArt {
    static final class Backdrop extends Drawable {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);
        private Shader base,scrim;private float w,h;private Bitmap texture;private boolean midnight;
        void setMidnight(boolean value){midnight=value;invalidateSelf();}
        private final Rect crop=new Rect();private final RectF destination=new RectF();
        void setTexture(Bitmap image){
            Bitmap old=texture;texture=image;updateCrop();invalidateSelf();
            if(old!=null&&old!=image)old.recycle();
        }
        boolean hasTexture(){return texture!=null&&!texture.isRecycled();}
        int textureBytes(){return hasTexture()?texture.getByteCount():0;}
        private void updateCrop(){
            if(!hasTexture()||w<=0||h<=0)return;
            int iw=texture.getWidth(),ih=texture.getHeight();
            float output=w/h,source=iw/(float)ih;
            int cw=iw,ch=ih;
            if(source>output)cw=Math.max(1,Math.round(ih*output));else ch=Math.max(1,Math.round(iw/output));
            crop.set((iw-cw)/2,(ih-ch)/2,(iw-cw)/2+cw,(ih-ch)/2+ch);
            destination.set(0,0,w,h);
        }
        @Override protected void onBoundsChange(Rect b){
            super.onBoundsChange(b);w=b.width();h=b.height();if(w<=0||h<=0)return;
            base=new LinearGradient(0,h,w,0,new int[]{0xff061628,0xff081c30,0xff102f47},new float[]{0,.58f,1},Shader.TileMode.CLAMP);
            // Slight top/bottom contrast floor; the original local textile remains visible.
            scrim=new LinearGradient(0,0,0,h,new int[]{0x49040e20,0x12040e20,0x26040e20},new float[]{0,.48f,1},Shader.TileMode.CLAMP);
            updateCrop();
        }
        @Override public void draw(Canvas c){
            Rect b=getBounds();int save=c.save();c.translate(b.left,b.top);paint.setShader(null);paint.setColor(0xff081c30);
            if(base!=null&&!midnight)paint.setShader(base);else if(midnight)paint.setColor(0xff071525);c.drawRect(0,0,w,h,paint);paint.setShader(null);
            if(hasTexture()&&!midnight){
                paint.setColor(Color.WHITE);c.drawBitmap(texture,crop,destination,paint);
                if(scrim!=null){paint.setShader(scrim);c.drawRect(0,0,w,h,paint);paint.setShader(null);}
            }
            c.restoreToCount(save);
        }
        @Override public void setAlpha(int a){}
        @Override public void setColorFilter(ColorFilter f){}
        @Override public int getOpacity(){return PixelFormat.OPAQUE;}
    }
    /** Translucent slate material over the original still texture; no blur service or animation. */
    static final class Shelf extends Drawable {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final boolean active;private final float corner,border;
        private Shader surface;private float w,h;
        Shelf(boolean active,float corner,float border){this.active=active;this.corner=corner;this.border=border;}
        @Override protected void onBoundsChange(Rect b){
            super.onBoundsChange(b);w=b.width();h=b.height();if(w<=0||h<=0)return;
            surface=new LinearGradient(0,0,0,h,new int[]{active?0xcc3b5269:0xb62e4055,active?0xe1172b42:0xd0152335},null,Shader.TileMode.CLAMP);
        }
        @Override public void draw(Canvas c){
            if(surface==null)return;Rect b=getBounds();int save=c.save();c.translate(b.left,b.top);
            paint.setStyle(Paint.Style.FILL);paint.setShader(surface);c.drawRoundRect(0,0,w,h,corner,corner,paint);
            paint.setShader(null);paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(border);
            paint.setColor(active?0x8b91b5d2:0x63788da7);
            float e=border*.5f,rad=Math.max(0,corner-e);c.drawRoundRect(e,e,w-e,h-e,rad,rad,paint);
            paint.setStyle(Paint.Style.FILL);c.restoreToCount(save);
        }
        @Override public void setAlpha(int a){}
        @Override public void setColorFilter(ColorFilter f){}
        @Override public int getOpacity(){return PixelFormat.TRANSLUCENT;}
    }
    /** Clip actual banner pixels independently of framework state-list outline propagation. */
    static final class BannerImage extends ImageView {
        private final Path mask=new Path();private final RectF bounds=new RectF();private float corner;
        BannerImage(Activity activity){super(activity);}
        void rounded(float radius){corner=radius;invalidate();}
        @Override protected void onDraw(Canvas canvas){
            if(corner<=0){super.onDraw(canvas);return;}
            int save=canvas.save();bounds.set(0,0,getWidth(),getHeight());mask.reset();mask.addRoundRect(bounds,corner,corner,Path.Direction.CW);canvas.clipPath(mask);super.onDraw(canvas);canvas.restoreToCount(save);
        }
    }
    /** Locally composed, vivid app-specific card surface with readable labels and original glyphs. */
    static final class Banner extends GradientDrawable {
        static int[] colors(String pkg){switch(AppArtwork.glyph(pkg)){
            case "screen":return new int[]{0xff00758e,0xff00506d,0xff002d49};
            case "youtubeplay":return new int[]{0xffbd1b35,0xff99132b,0xff640f25};
            case "stream":return new int[]{0xff6342b6,0xff49239a,0xff2b105e};
            case "web":return new int[]{0xff007c89,0xff00606b,0xff003b4d};
            case "download":return new int[]{0xffb95500,0xffa33e00,0xff702200};
            case "folder":return new int[]{0xff0c66c7,0xff094b9d,0xff052965};
            case "send":return new int[]{0xff007b92,0xff005a73,0xff00354c};
            case "explore":return new int[]{0xff997000,0xff7f5900,0xff503400};
            case "smartplay":return new int[]{0xff007f76,0xff05615b,0xff103f3d};
            case "cinema":return new int[]{0xffad2a45,0xff891c36,0xff581026};
            default:return new int[]{0xff326695,0xff235075,0xff142f49};
        }}
        static int textColor(String pkg){return 0xffffffff;}
        Banner(String pkg,boolean focused,float radius,int stroke){super(Orientation.TL_BR,colors(pkg));setCornerRadius(radius);if(stroke>0)setStroke(stroke,0xff8de5ff);}
    }
    /** Smooth blue surface, no decorative geometry overlapping the title or app artwork. */
    static final class Hero extends Drawable {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final boolean focused;private final float corner,border;
        private Shader surface,highlight;private float w,h;
        Hero(boolean focused,float corner,float border){this.focused=focused;this.corner=corner;this.border=border;}
        @Override protected void onBoundsChange(Rect b){
            super.onBoundsChange(b);w=b.width();h=b.height();if(w<=0||h<=0)return;
            surface=new LinearGradient(0,0,w,h,new int[]{0xff102033,0xff142c43,focused?0xff1e415e:0xff192e44},new float[]{0,.52f,1},Shader.TileMode.CLAMP);
            highlight=new RadialGradient(w*.95f,h*.70f,w*.70f,new int[]{focused?0x403b7093:0x202b5c7e,0x0032516c},null,Shader.TileMode.CLAMP);
        }
        @Override public void draw(Canvas c){
            if(surface==null)return;Rect b=getBounds();int save=c.save();c.translate(b.left,b.top);
            paint.setStyle(Paint.Style.FILL);paint.setShader(surface);c.drawRoundRect(0,0,w,h,corner,corner,paint);
            paint.setShader(highlight);c.drawRoundRect(0,0,w,h,corner,corner,paint);
            paint.setShader(null);paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(border);paint.setColor(focused?0xff83b4db:0xff304d68);
            float inset=border*.5f,radius=Math.max(0,corner-inset);c.drawRoundRect(inset,inset,w-inset,h-inset,radius,radius,paint);
            paint.setStyle(Paint.Style.FILL);c.restoreToCount(save);
        }
        @Override public void setAlpha(int a){}
        @Override public void setColorFilter(ColorFilter f){}
        @Override public int getOpacity(){return PixelFormat.TRANSLUCENT;}
    }
    /** A small overlay denotes actual order membership without modifying installed artwork. */
    static final class OrderBadge extends Drawable {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);final boolean pinned,featured;private final Path path=new Path();
        OrderBadge(boolean pinned,boolean featured){this.pinned=pinned;this.featured=featured;}
        @Override public void draw(Canvas c){Rect b=getBounds();int save=c.save();c.translate(b.left,b.top);c.scale(b.width()/24f,b.height()/24f);
            paint.setStyle(Paint.Style.FILL);paint.setColor(0xe5102033);c.drawCircle(12,12,11,paint);paint.setColor(0xfff4faff);
            if(featured){path.reset();for(int i=0;i<10;i++){double a=-Math.PI/2+i*Math.PI/5;float r=i%2==0?8.2f:3.6f;float x=12+(float)Math.cos(a)*r,y=12+(float)Math.sin(a)*r;if(i==0)path.moveTo(x,y);else path.lineTo(x,y);}path.close();c.drawPath(path,paint);}
            else {path.reset();path.moveTo(8,5);path.lineTo(16,5);path.lineTo(15,11);path.lineTo(18,14);path.lineTo(13,14);path.lineTo(12,20);path.lineTo(11,14);path.lineTo(6,14);path.lineTo(9,11);path.close();c.drawPath(path,paint);}
            c.restoreToCount(save);
        }
        @Override public void setAlpha(int a){}@Override public void setColorFilter(ColorFilter f){}@Override public int getOpacity(){return PixelFormat.TRANSLUCENT;}
    }
    /** Move-only arrow affordances; dark local contrast discs and native vector chevrons. */
    /** Darken the card itself without compositing it through the wallpaper. */
    static final class MoveShade extends Drawable {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final float corner;int strength;
        MoveShade(float corner){this.corner=corner;}
        void setStrength(int value){if(strength!=value){strength=value;invalidateSelf();}}
        @Override public void draw(Canvas c){Rect b=getBounds();paint.setColor(strength<<24);paint.setStyle(Paint.Style.FILL);c.drawRoundRect(b.left,b.top,b.right,b.bottom,corner,corner,paint);}
        @Override public void setAlpha(int a){}@Override public void setColorFilter(ColorFilter f){}@Override public int getOpacity(){return PixelFormat.TRANSLUCENT;}
    }
    static final class MoveArrows extends Drawable {
        static final int LEFT=1,RIGHT=2,UP=4,DOWN=8;
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final float size;int mask;
        private boolean banner;
        MoveArrows(float size){this.size=size;}
        void setMask(int value){if(mask!=value){mask=value;invalidateSelf();}}
        void setBanner(boolean value){if(banner!=value){banner=value;invalidateSelf();}}
        @Override public void draw(Canvas c){Rect b=getBounds();float r=size*.5f,edge=r+3;
            // A full banner can carry central edge-to-edge lettering. Keep its move controls
            // in the narrow top/bottom margins rather than covering the artwork's centre line.
            if(banner){
                r*=.86f;edge=r+3;
                if((mask&LEFT)!=0)arrow(c,b.left+edge,b.top+edge,r,180);
                if((mask&RIGHT)!=0)arrow(c,b.right-edge,b.top+edge,r,0);
                if((mask&UP)!=0)arrow(c,(b.left+b.right)*.5f,b.top+edge,r,270);
                if((mask&DOWN)!=0)arrow(c,(b.left+b.right)*.5f,b.bottom-edge,r,90);
                return;
            }
            if((mask&LEFT)!=0)arrow(c,b.left+edge,b.centerY(),r,180);
            if((mask&RIGHT)!=0)arrow(c,b.right-edge,b.centerY(),r,0);
            // Offset vertical arrows from the central artwork and label, still near their directional edges.
            if((mask&UP)!=0)arrow(c,b.left+edge*1.25f,b.top+edge,r,270);
            if((mask&DOWN)!=0)arrow(c,b.right-edge*1.25f,b.bottom-edge,r,90);
        }
        private void arrow(Canvas c,float x,float y,float r,int angle){int save=c.save();c.translate(x,y);c.rotate(angle);paint.setStyle(Paint.Style.FILL);paint.setColor(0xf20c1d2e);c.drawCircle(0,0,r,paint);paint.setStyle(Paint.Style.STROKE);paint.setColor(0xfff0f5fb);paint.setStrokeWidth(Math.max(1f,r*.19f));paint.setStrokeCap(Paint.Cap.ROUND);paint.setStrokeJoin(Paint.Join.ROUND);c.drawLine(-r*.25f,-r*.45f,r*.28f,0,paint);c.drawLine(r*.28f,0,-r*.25f,r*.45f,paint);c.restoreToCount(save);}
        @Override public void setAlpha(int a){}@Override public void setColorFilter(ColorFilter f){}@Override public int getOpacity(){return PixelFormat.TRANSLUCENT;}
    }
    static final class Glyph extends Drawable {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
        private final String type;
        private final int color;
        private final Path path=new Path();
        Glyph(String type,int color){this.type=type;this.color=color;}
        @Override public void draw(Canvas c){
            Rect b=getBounds();int save=c.save();c.translate(b.left,b.top);c.scale(b.width()/24f,b.height()/24f);
            paint.setColor(color);paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(1.8f);paint.setStrokeJoin(Paint.Join.ROUND);paint.setStrokeCap(Paint.Cap.ROUND);
            if(type.equals("apps")||type.equals("manage")){
                paint.setStyle(Paint.Style.FILL);for(int x=0;x<3;x++)for(int y=0;y<3;y++)c.drawCircle(5+x*7,5+y*7,1.65f,paint);
            }else if(type.equals("settings")){
                path.reset();for(int i=0;i<8;i++)for(int j=0;j<4;j++){double a=(i*4+j)*Math.PI/16;float radius=(j==1||j==2)?10.4f:7.8f;float x=12+(float)Math.cos(a)*radius,y=12+(float)Math.sin(a)*radius;if(i==0&&j==0)path.moveTo(x,y);else path.lineTo(x,y);}path.close();paint.setStrokeWidth(1.65f);c.drawPath(path,paint);c.drawCircle(12,12,3.6f,paint);
            }else if(type.equals("network")){
                c.drawArc(2,2,22,22,225,90,false,paint);c.drawArc(5,6,19,20,225,90,false,paint);c.drawArc(8,10,16,18,225,90,false,paint);
                paint.setStyle(Paint.Style.FILL);c.drawCircle(12,17,1.6f,paint);
            }else if(type.equals("exit")){
                path.reset();path.moveTo(13,4);path.lineTo(5,4);path.lineTo(5,20);path.lineTo(13,20);c.drawPath(path,paint);
                c.drawLine(11,12,21,12,paint);c.drawLine(17,8,21,12,paint);c.drawLine(17,16,21,12,paint);
            }else if(type.equals("favourites")){
                path.reset();for(int i=0;i<10;i++){double a=-Math.PI/2+i*Math.PI/5;float r=i%2==0?10:4.5f;float x=12+(float)Math.cos(a)*r,y=12+(float)Math.sin(a)*r;if(i==0)path.moveTo(x,y);else path.lineTo(x,y);}path.close();c.drawPath(path,paint);
            }else{
                path.reset();path.moveTo(2.5f,11);path.lineTo(12,3);path.lineTo(21.5f,11);path.moveTo(5,10);path.lineTo(5,21);path.lineTo(10,21);path.lineTo(10,15);path.lineTo(14,15);path.lineTo(14,21);path.lineTo(19,21);path.lineTo(19,10);c.drawPath(path,paint);
            }
            c.restoreToCount(save);
        }
        @Override public void setAlpha(int a){paint.setAlpha(a);}
        @Override public void setColorFilter(ColorFilter f){paint.setColorFilter(f);}
        @Override public int getOpacity(){return PixelFormat.TRANSLUCENT;}
    }
    static final class NetworkGlyph extends Drawable {
        private final NetworkStatus state;private final int color;private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
        NetworkGlyph(NetworkStatus state,int color){this.state=state;this.color=color;}
        @Override public void draw(Canvas c){
            Rect b=getBounds();int save=c.save();c.translate(b.left,b.top);c.scale(b.width()/24f,b.height()/24f);
            paint.setColor(color);paint.setStrokeWidth(1.8f);paint.setStrokeCap(Paint.Cap.ROUND);paint.setStyle(Paint.Style.STROKE);
            if(state.kind==NetworkStatus.Kind.WIFI&&state.bars>=0){
                paint.setStyle(Paint.Style.FILL);
                for(int i=0;i<4;i++){paint.setColor(i<state.bars?color:0x365b7795);float h=4+i*4;c.drawRoundRect(3+i*5,21-h,6+i*5,21,1,1,paint);}
            }else if(state.kind==NetworkStatus.Kind.ETHERNET){
                c.drawRoundRect(4,4,20,18,3,3,paint);c.drawLine(8,8,8,12,paint);c.drawLine(12,8,12,12,paint);c.drawLine(16,8,16,12,paint);c.drawLine(12,18,12,22,paint);
            }else if(state.kind==NetworkStatus.Kind.DISCONNECTED){
                c.drawLine(5,5,19,19,paint);c.drawLine(19,5,5,19,paint);
            }else {
                c.drawCircle(12,12,9,paint);c.drawLine(12,7,12,12,paint);paint.setStyle(Paint.Style.FILL);c.drawCircle(12,16,1,paint);
            }
            c.restoreToCount(save);
        }
        @Override public void setAlpha(int a){paint.setAlpha(a);}
        @Override public void setColorFilter(ColorFilter f){paint.setColorFilter(f);}
        @Override public int getOpacity(){return PixelFormat.TRANSLUCENT;}
    }
    private DwellArt(){}
}
