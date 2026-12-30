package org.firetvtidy.apps;

import android.content.pm.PackageManager;
import android.graphics.*;
import android.graphics.drawable.Drawable;

/** Uses installed resources first; generic tiles are original function symbols, not app logos. */
final class AppArtwork {
    static final int AUTO=0,ORIGINAL=1,DWELL=2,INHERIT=-1;
    static final String DEFAULT_KEY="_dwell_art_default_v1";
    static int mode(int value){return value>=AUTO&&value<=DWELL?value:AUTO;}
    static String key(String pkg){return "_dwell_art_v1:"+pkg;}
    static final class Rendered {
        final Bitmap bitmap;final boolean banner,fullTile;
        Rendered(Bitmap bitmap,boolean banner,boolean fullTile){this.bitmap=bitmap;this.banner=banner;this.fullTile=fullTile;}
    }
    static boolean hasBanner(AppCatalogue.Entry e){
        return e.info.activityInfo.banner!=0||e.info.activityInfo.applicationInfo.banner!=0;
    }
    static Bitmap load(AppCatalogue.Entry entry,PackageManager pm,int max,int dpi,int mode){
        return loadTile(entry,pm,max,max,dpi,mode,0).bitmap;
    }
    // Compare the declared art and the actual planned content box, not the screen aspect.
    // Require at least 80% occupation in both dimensions and adequate source pixels.
    static boolean fillsTile(Bitmap art,int cardAspect100){
        if(art==null||cardAspect100<=0)return false;
        float aspect=art.getWidth()/(float)art.getHeight(),tile=cardAspect100/100f;
        return Math.min(aspect/tile,tile/aspect)>=.80f;
    }
    static Rendered loadTile(AppCatalogue.Entry entry,PackageManager pm,int iconMax,int bannerMax,int dpi,int mode,int cardAspect100){
        if(mode!=DWELL){
            int min=mode==AUTO?24:1;Bitmap bitmap,banner=null;
            if(cardAspect100>0){
                // Even explicit Original may use its icon when a banner is too small or too inset.
                banner=readBanner(entry,pm,bannerMax,dpi,64);
                if(fillsTile(banner,cardAspect100)&&(mode==ORIGINAL||banner.getWidth()>=Math.round(bannerMax*.60f)))return new Rendered(banner,true,true);
            }
            String resolvePkg=entry.info.resolvePackageName;
            if(resolvePkg==null)resolvePkg=entry.pkg;
            int resolveId=entry.info.icon,activityId=entry.info.activityInfo.icon,appId=entry.info.activityInfo.applicationInfo.icon;
            bitmap=declared(entry,pm,resolvePkg,resolveId,iconMax,dpi,min,false);
            if(bitmap==null&&(activityId!=resolveId||!resolvePkg.equals(entry.pkg)))bitmap=declared(entry,pm,entry.pkg,activityId,iconMax,dpi,min,false);
            if(bitmap==null&&appId!=activityId&&(appId!=resolveId||!resolvePkg.equals(entry.pkg)))bitmap=declared(entry,pm,entry.pkg,appId,iconMax,dpi,min,false);
            if(bitmap!=null){if(banner!=null)banner.recycle();return new Rendered(bitmap,false,false);}
            if(banner!=null)return new Rendered(banner,true,false);
            bitmap=readBanner(entry,pm,iconMax,dpi,mode==AUTO?32:1);
            if(bitmap!=null)return new Rendered(bitmap,true,false);
        }
        return new Rendered(fallback(entry.pkg,entry.label,iconMax,dpi,cardAspect100==0),false,false);
    }
    private static Bitmap readBanner(AppCatalogue.Entry entry,PackageManager pm,int max,int dpi,int min){
        int activityBanner=entry.info.activityInfo.banner,appBanner=entry.info.activityInfo.applicationInfo.banner;
        Bitmap bitmap=declared(entry,pm,entry.pkg,activityBanner,max,dpi,min,true);
        if(bitmap!=null)return bitmap;
        return appBanner!=activityBanner?declared(entry,pm,entry.pkg,appBanner,max,dpi,min,true):null;
    }
    private static Bitmap declared(AppCatalogue.Entry entry,PackageManager pm,String resourcePkg,int id,int max,int dpi,int min,boolean banner){
        if(id==0||id==android.R.drawable.sym_def_app_icon)return null;
        try{
            Drawable d=pm.getDrawable(resourcePkg,id,resourcePkg.equals(entry.pkg)?entry.info.activityInfo.applicationInfo:null);
            return render(d,max,dpi,min,banner);
        }catch(RuntimeException unavailable){return null;}
    }
    private static Bitmap render(Drawable image,int max,int dpi,int min,boolean banner){
        if(image==null)return null;
        int w=image.getIntrinsicWidth(),h=image.getIntrinsicHeight();
        // A bitmap resource can report density-scaled intrinsic dimensions; use the actual pixel dimensions to avoid enlarging low-resolution artwork.
        if(image instanceof android.graphics.drawable.BitmapDrawable){Bitmap source=((android.graphics.drawable.BitmapDrawable)image).getBitmap();if(source!=null){w=source.getWidth();h=source.getHeight();}}
        if(banner&&w>0&&h>0)max=Math.min(max,Math.max(w,h));
        int width=max,height=max;
        if(w>0&&h>0){
            if(w<min||h<min)return null;
            float aspect=w/(float)h;
            if(banner?(aspect<1.3f||aspect>3.5f):(aspect<.25f||aspect>4f))return null;
            if(w>h)height=Math.max(1,(int)((long)max*h/w));
            else width=Math.max(1,(int)((long)max*w/h));
        }else if(banner)return null;
        Bitmap b=Bitmap.createBitmap(width,height,Bitmap.Config.ARGB_8888);
        b.setDensity(dpi);Drawable art=image.mutate();art.setBounds(0,0,width,height);art.draw(new Canvas(b));
        // Auto rejects objectively empty/minimally visible or uniform opaque pixels, not styles.
        // Stop early for real coloured art or an actual monochrome shape on transparency.
        int visible=0,firstColor=-1,needed=Math.max(4,width*height/200);boolean varied=false,transparent=false;
        for(int y=0;y<height;y++)for(int x=0;x<width;x++){
            int pixel=b.getPixel(x,y);if((pixel>>>24)<24){transparent=true;}else{visible++;int rgb=pixel&0xffffff;if(firstColor<0)firstColor=rgb;else if(firstColor!=rgb)varied=true;}
            if(visible>=needed&&(varied||transparent))return b;
        }
        b.recycle();return null;
    }
    static String glyph(String pkg){
        if(pkg.equals("com.amazon.cloud9")||pkg.equals("com.amazon.tv.website_launcher"))return "web";
        if(pkg.equals("com.esaba.downloader"))return "download";
        if(pkg.equals("me.zhanghai.android.files"))return "folder";
        if(pkg.equals("com.lonelycatgames.Xplore"))return "explore";
        if(pkg.equals("com.yablio.sendfilestotv"))return "send";
        if(pkg.equals("info.t4w.vp"))return "link";
        if(pkg.equals("com.stremio.one"))return "stream";
        if(pkg.equals(DeckModel.DEFAULT_FEATURE))return "screen";
        if(pkg.equals("org.smarttube.stable")||pkg.equals("org.smarttube.beta"))return "smartplay";
        if(pkg.equals("com.amazon.firetv.youtube")||pkg.equals("com.google.android.youtube.tv")||
           pkg.equals("com.google.android.youtube"))return "youtubeplay";
        if(pkg.equals("com.netflix.ninja")||pkg.equals("com.netflix.mediaclient"))return "cinema";
        if(pkg.equals("com.acb.nvplayer"))return "waveplay";
        if(pkg.equals("com.player.bear"))return "headphones";
        if(pkg.equals("com.spocky.projengmenu"))return "launcher";
        if(pkg.equals("uk.co.uktv.dave"))return "broadcast";
        if(pkg.equals("com.amazon.smarthomemapviewapp"))return "house";
        if(pkg.equals("com.amazon.ftv.screensaver"))return "landscape";
        return DwellModel.category(pkg)==DwellModel.MEDIA?"video":"apps";
    }
    // One or two local visible initials; safe for Unicode code points and not used for package matching.
    static String initials(String label){
        if(label==null)return "";
        StringBuilder out=new StringBuilder();boolean wordStart=true;
        for(int i=0;i<label.length()&&out.codePointCount(0,out.length())<2;){
            int cp=label.codePointAt(i);i+=Character.charCount(cp);
            if(Character.isLetterOrDigit(cp)){if(wordStart)out.appendCodePoint(Character.toUpperCase(cp));wordStart=false;}
            else if(Character.isWhitespace(cp)||cp=='-'||cp=='_')wordStart=true;
        }
        return out.toString();
    }
    private static void play(Canvas c,Paint p,float x,float y,float width,float height){
        Path triangle=new Path();triangle.moveTo(x,y);triangle.lineTo(x+width,y+height/2);triangle.lineTo(x,y+height);triangle.close();
        p.setStyle(Paint.Style.FILL);c.drawPath(triangle,p);p.setStyle(Paint.Style.STROKE);
    }
    private static Bitmap fallback(String pkg,String label,int max,int dpi,boolean decorated){
        Bitmap bitmap=Bitmap.createBitmap(max,max,Bitmap.Config.ARGB_8888);bitmap.setDensity(dpi);
        Canvas canvas=new Canvas(bitmap);canvas.scale(max/100f,max/100f);
        Paint p=new Paint(Paint.ANTI_ALIAS_FLAG);String glyph=glyph(pkg);
        int base;
        switch(glyph){
            case "video":base=0xff37586f;break;
            case "screen":base=0xff276b89;break;
            case "smartplay":base=0xff19786f;break;
            case "youtubeplay":base=0xffb63547;break;
            case "cinema":base=0xff8d3149;break;
            case "waveplay":base=0xff3e6089;break;
            case "headphones":base=0xff795b46;break;
            case "broadcast":base=0xff55649b;break;
            case "launcher":base=0xff45638a;break;
            case "house":base=0xff3d756d;break;
            case "landscape":base=0xff536c79;break;
            case "stream":base=0xff65519b;break;
            case "web":base=0xff276d7e;break;
            case "download":base=0xff9c672c;break;
            case "folder":base=0xff365f98;break;
            case "explore":base=0xff806b3e;break;
            case "send":base=0xff28796a;break;
            case "link":base=0xff6d5488;break;
            default:
                int[] palette={0xff38577d,0xff426d76,0xff675b86,0xff735c78,0xff586b56,0xff785d48};
                base=palette[(pkg.hashCode()&0x7fffffff)%palette.length];
        }
        if(decorated){p.setShader(new LinearGradient(0,0,100,100,new int[]{base,0xff172434},null,Shader.TileMode.CLAMP));
        canvas.drawRoundRect(2,2,98,98,19,19,p);p.setShader(null);
        p.setColor(0x55e9f2ff);p.setStyle(Paint.Style.STROKE);p.setStrokeWidth(1.6f);
        canvas.drawRoundRect(3,3,97,97,18,18,p);}else {p.setStyle(Paint.Style.STROKE);canvas.translate(-9,-9);canvas.scale(1.18f,1.18f);}
        p.setColor(0xfff1f6ff);p.setStrokeWidth(5.4f);p.setStrokeCap(Paint.Cap.ROUND);p.setStrokeJoin(Paint.Join.ROUND);
        Path path=new Path();
        switch(glyph){
            case "screen":
                canvas.drawRoundRect(18,23,82,66,8,8,p);canvas.drawLine(50,66,50,77,p);canvas.drawLine(35,77,65,77,p);
                play(canvas,p,43,34,20,21);break;
            case "smartplay":
                // Offset playback deck makes the mark distinct from the single-screen and YouTube symbols.
                path.moveTo(18,31);path.lineTo(18,21);path.lineTo(68,21);canvas.drawPath(path,p);
                canvas.drawRoundRect(27,30,82,74,8,8,p);play(canvas,p,48,40,20,24);
                canvas.drawLine(36,83,74,83,p);break;
            case "youtubeplay":
                // Original red playback button: a large filled triangle framed in a circular outline,
                // not the service's supplied logo or artwork.
                canvas.drawCircle(50,50,30,p);play(canvas,p,43,33,25,34);break;
            case "cinema":
                canvas.drawRoundRect(17,23,83,70,6,6,p);play(canvas,p,43,33,22,27);
                canvas.drawLine(27,80,73,80,p);break;
            case "waveplay":
                play(canvas,p,19,34,28,32);canvas.drawLine(53,44,53,56,p);canvas.drawLine(63,31,63,69,p);
                canvas.drawLine(73,39,73,61,p);canvas.drawLine(83,45,83,55,p);break;
            case "headphones":
                canvas.drawArc(20,21,80,81,180,180,false,p);
                canvas.drawRoundRect(20,48,35,75,5,5,p);canvas.drawRoundRect(65,48,80,75,5,5,p);
                play(canvas,p,45,45,13,17);break;
            case "broadcast":
                canvas.drawRoundRect(18,30,82,76,8,8,p);canvas.drawLine(38,18,50,30,p);canvas.drawLine(62,18,50,30,p);
                play(canvas,p,43,43,19,22);break;
            case "launcher":
                path.moveTo(19,47);path.lineTo(50,19);path.lineTo(81,47);canvas.drawPath(path,p);
                for(int y=0;y<2;y++)for(int x=0;x<2;x++)canvas.drawRoundRect(27+x*27,48+y*22,46+x*27,64+y*22,3,3,p);break;
            case "house":
                path.moveTo(18,47);path.lineTo(50,19);path.lineTo(82,47);path.lineTo(73,47);path.lineTo(73,78);path.lineTo(27,78);path.lineTo(27,47);path.close();canvas.drawPath(path,p);
                canvas.drawCircle(50,58,8,p);break;
            case "landscape":
                canvas.drawRoundRect(17,24,83,76,6,6,p);canvas.drawCircle(64,39,6,p);
                path.moveTo(21,68);path.lineTo(40,46);path.lineTo(52,59);path.lineTo(60,51);path.lineTo(79,68);canvas.drawPath(path,p);break;
            case "video":
                canvas.drawRoundRect(20,26,80,74,9,9,p);play(canvas,p,43,36,23,28);break;
            case "stream":
                // A clean media-library list and separate play mark, without crossing outlines.
                canvas.drawRoundRect(19,22,45,37,4,4,p);canvas.drawRoundRect(19,43,45,58,4,4,p);
                canvas.drawRoundRect(19,64,45,79,4,4,p);play(canvas,p,57,34,26,34);break;
            case "web":
                canvas.drawCircle(50,50,29,p);path.moveTo(37,64);path.lineTo(44,43);path.lineTo(66,35);path.lineTo(58,57);path.close();canvas.drawPath(path,p);
                canvas.drawLine(50,21,50,27,p);canvas.drawLine(50,73,50,79,p);break;
            case "download":
                canvas.drawLine(50,20,50,57,p);canvas.drawLine(35,42,50,58,p);canvas.drawLine(65,42,50,58,p);
                path.moveTo(22,61);path.lineTo(22,77);path.lineTo(78,77);path.lineTo(78,61);canvas.drawPath(path,p);break;
            case "folder":
                path.moveTo(18,31);path.lineTo(40,31);path.lineTo(49,40);path.lineTo(82,40);path.lineTo(82,75);path.lineTo(18,75);path.close();canvas.drawPath(path,p);
                canvas.drawLine(19,47,81,47,p);break;
            case "explore":
                // Original dual-pane explorer symbol, not an external logo; distinct from a single folder.
                canvas.drawRoundRect(18,30,46,76,5,5,p);canvas.drawRoundRect(54,30,82,76,5,5,p);
                canvas.drawLine(23,22,34,22,p);canvas.drawLine(34,22,40,30,p);
                canvas.drawLine(59,22,70,22,p);canvas.drawLine(70,22,76,30,p);
                canvas.drawLine(25,44,39,44,p);canvas.drawLine(61,44,75,44,p);
                canvas.drawLine(25,57,36,57,p);canvas.drawLine(61,57,72,57,p);break;
            case "send":
                canvas.drawRoundRect(20,24,80,66,7,7,p);canvas.drawLine(39,76,61,76,p);
                canvas.drawLine(31,43,65,43,p);canvas.drawLine(54,34,65,43,p);canvas.drawLine(54,52,65,43,p);
                canvas.drawLine(69,56,38,56,p);break;
            case "link":
                path.moveTo(41,46);path.lineTo(54,33);path.cubicTo(71,17,83,36,70,49);path.lineTo(59,60);canvas.drawPath(path,p);
                path.reset();path.moveTo(59,54);path.lineTo(46,67);path.cubicTo(29,83,17,64,30,51);path.lineTo(41,40);canvas.drawPath(path,p);
                canvas.drawLine(43,57,57,43,p);break;
            default:
                String letters=initials(label);
                if(letters.isEmpty()){
                    for(int y=0;y<2;y++)for(int x=0;x<2;x++)canvas.drawRoundRect(26+x*28,26+y*28,46+x*28,46+y*28,4,4,p);
                }else {
                    p.setStyle(Paint.Style.FILL);p.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));
                    p.setTextSize(letters.codePointCount(0,letters.length())==1?44:35);
                    float width=p.measureText(letters);if(width>70){p.setTextSize(p.getTextSize()*70/width);width=p.measureText(letters);}
                    Paint.FontMetrics metrics=p.getFontMetrics();canvas.drawText(letters,(100-width)/2,50-(metrics.ascent+metrics.descent)/2,p);
                }
        }
        return bitmap;
    }
    private AppArtwork(){}
}
