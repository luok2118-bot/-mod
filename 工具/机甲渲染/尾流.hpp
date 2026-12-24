// 体积尘云与受重力影响的碎石。光照、扰动在时间轴上连续采样，避免各帧独立撒点。
#pragma once
namespace exhaust {
float noise(int x,int y){
    uint32_t n=(uint32_t)x*0x912ab7f3u+(uint32_t)y*0x3a4f742du;
    n=(n^(n>>13))*0xac4c1b51u;
    return float(n^(n>>16))/4294967295.f;
}
float cloud(float x,float y){
    int i=floor(x),j=floor(y);
    float u=smooth(x-i),v=smooth(y-j);
    return (noise(i,j)*(1-u)+noise(i+1,j)*u)*(1-v)+(noise(i,j+1)*(1-u)+noise(i+1,j+1)*u)*v;
}
struct Ball{float x,y,r,v;};
void bake(const string &path,bool lift){
    int w=240,h=192,n=lift?112:48;
    Sheet sheet(w,h,8,n/8);
    sheet.palette.push_back({});
    for(int a=1;a<=14;a++)for(int i=0;i<17;i++){
        V col=mix({50,42,34},{202,187,157},i/16.f);
        sheet.palette.push_back({bytef(col.x),bytef(col.y),bytef(col.z),bytef(255*a/14.f)});
    }
    for(int j=0;j<17;j++)sheet.palette.push_back({255,bytef(91+j*9),bytef(28+9*j),bytef(72+11*j)});
    int clipped=0;
    #pragma omp parallel for schedule(dynamic) reduction(+:clipped)
    for(int t=0;t<n;t++){
        vector<Ball> balls;
        float ramp=lift?smooth(t/11.f):1.f,fade=1-smooth((t-(lift?76:12))/(lift?35.f:35.f));
        for(int j=0;j<44;j++){
            float a=2.4f*j,r=noise(j,2),v=noise(j,9),age=sat((t-r*5.f)/(lift?20.f:25.f));
            float d=(lift?64.f:86.f)*(1-pow(1-age,3.f))*(.4f+.55f*r);
            float dz=(lift?-15:-18)*age+(lift?0.f:25.f);
            balls.push_back({cos(a)*d,sin(a)*d*.54f+dz+sin(.067f*t+j)*4,
                (12+v*(lift?25:15))*(.23f+.77f*sqrt(age)),age*(1-.26f*r)});
        }
        Picture image(w,h);
        for(int j=0;j<h;j++)for(int i=0;i<w;i++){
            float x=i+.5f-w*.5f,y=j+.5f-h*.5f;
            float u=x*x/10000+y*y/6400;
            if(u>1.36f)continue;
            float q=x+.012f*t*x,sy=y+.31f*t;
            float f=cloud(q*.055f,sy*.055f)*.5f+cloud(q*.13f,sy*.13f)*.27f
                +cloud(q*.3f,sy*.3f)*.14f+cloud(q*.75f,sy*.75f)*.09f;
            float depth=0,shade=0;
            for(const auto& b:balls){
                float dx=(x-b.x)/b.r,dy=(y-b.y)/b.r;
                float d=(1-dx*dx-dy*dy+(f-.5f)*1.4f)*b.v;
                if(d<=0)continue;
                depth+=d;
                shade+=d*(.54f-dy*.27f-dx*.13f);
            }
            float body=lift?smooth((1.14f-x*x/4700-y*y/4150+(f-.5f)*.32f)*4)*ramp:0;
            float light=(shade+.53f)/(depth+1)+(f-.55f)*.83f-.14f*body;
            float a=fade*max(body,sat(depth*1.12f)*(lift?.87f:.78f))*smooth((1.36f-u)*3.5f);
            image(i,j)={bytef(16*sat(light)),0,0,bytef(14*a)};
        }
        for(int j=0;j<115;j++){
            float u=t*.035f-noise(j,4)*(lift?.9f:.25f);
            if(u<0||u>1)continue;
            float a=2.4f*j,d=(25+85*noise(j,6))*u;
            float z=u*(1-u)*140*noise(j,7);
            int x=w/2+cos(a)*d,y=h/2+29+sin(a)*d*.42f-z;
            if(x<2||y<2||x>w-3||y>h-3)continue;
            image(x,y)={bytef(12*(1-u)),uint8_t(j%4!=0),0,bytef(14*(1-u))};
            if(!(j%3))image(x+1,y)=image(x,y);
        }
        for(int i=0;i<w;i++)if(image(i,0).a||image(i,h-1).a)clipped++;
        sheet.put(image,t,[](RGBA c){return c.g?239+c.r:1+17*(c.a-1)+c.r;});
    }
    if(clipped)throw runtime_error("尘云边缘裁切");
    sheet.save(path+(lift?"/jump-wash.png":"/jump-impact.png"));
}
}
void dust(const string& path){for(bool lift:{false,true})exhaust::bake(path,lift);}

// 每个喷口附挂一束燃气与炽热颗粒。位移由运行时的踝部三维投影驱动。
void jet(const string& path){
    using namespace exhaust;
    Sheet sheet(96,128,8,8);
    sheet.palette.push_back({});
    for(int a=1;a<=15;a++)for(int i=0;i<17;i++){
        V c=i<9?mix({238,64,10},{255,186,48},i/8.f):mix({255,186,48},{255,255,244},(i-8)/8.f);
        sheet.palette.push_back({bytef(c.x),bytef(c.y),bytef(c.z),bytef(17*a)});
    }
    for(int f=0;f<64;f++){
        Picture p(96,128);
        float burn=smooth(abs(f-31.5f)/31.5f);
        float h=40+19*burn+4*sin(.92f*f)+2*cos(1.76f*f);
        for(int j=0;j<128;j++)for(int i=0;i<96;i++){
            float x=i-47.5f,y=j-16.f;
            float blur=exp(-x*x/295-(y-15)*(y-15)/516);
            float t=y/h,turb=cloud(x*.26f,(y-f*4)*.13f);
            float v=abs(x+sin(f*.44f-y*.21f)*t*2);
            float core=sat((1-t)*1.55f-.14f*v+(turb-.5f)*.67f)*smooth((y+4)/9);
            float a=sat(blur*.38f+core*1.71f);
            p(i,j)={bytef(16*sat(core*1.3f+.24f*blur)),0,0,bytef(15*a)};
        }
        for(int k=0;k<33;k++){
            float t=fmod(f*.096f+noise(k,9),1.f);
            int x=48+int((noise(k,7)-.5f)*(15+50*t));
            int y=26+int(t*(48+41*noise(k,3)));
            for(int j=0;j<4;j++){
                auto &c=p(x,y+j);
                if(c.a<8)c={bytef(4+8*(1-t)),0,0,bytef((14-j*2)*(1-t))};
            }
        }
        sheet.put(p,f,[](RGBA c){return 1+17*(c.a-1)+c.r;});
    }
    sheet.save(path+"/jump-exhaust.png");
}
