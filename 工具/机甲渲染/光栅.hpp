// 正交相机、太阳深度图、接触阴影与发光通道。所有空间量用原图像素表示。
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <vector>
#include <string>
#include <cstdio>
#include <cstdlib>
#include <stdexcept>
using namespace std;
constexpr float PI=3.14159265359f, TAU=2*PI, CY=.64f, CZ=.76837491f;
float sat(float v){return clamp(v,0.f,1.f);}
float smooth(float x){x=sat(x);return x*x*(3-2*x);}
struct V {
    float x=0,y=0,z=0;
    V operator+(V b)const{return {x+b.x,y+b.y,z+b.z};}
    V operator-(V b)const{return {x-b.x,y-b.y,z-b.z};}
    V operator*(float f)const{return {x*f,y*f,z*f};}
    float dot(V b)const{return x*b.x+y*b.y+z*b.z;}
    V cross(V b)const{return {y*b.z-z*b.y,z*b.x-x*b.z,x*b.y-y*b.x};}
    float length()const{return sqrt(dot(*this));}
    V normal()const{return *this*(1/max(1e-8f,length()));}
};
const V X{1,0,0},Y{0,1,0},Z{0,0,1};
V mix(V a,V b,float t){return a+(b-a)*t;}
struct Frame {
    V p={},r=X,f=Y,u=Z;
    V vec(V a)const{return r*a.x+f*a.y+u*a.z;}
    V operator()(V a)const{return p+vec(a);}
    Frame at(V v)const{return {(*this)(v),r,f,u};}
    Frame yaw(float t)const{return {p,r*cos(t)+f*sin(t),f*cos(t)-r*sin(t),u};}
    Frame pitch(float t)const{return {p,r,f*cos(t)+u*sin(t),u*cos(t)-f*sin(t)};}
    Frame roll(float t)const{return {p,r*cos(t)+u*sin(t),f,u*cos(t)-r*sin(t)};}
};
struct RGBA{uint8_t r=0,g=0,b=0,a=0;};
uint8_t bytef(float v){return (uint8_t)clamp(int(v+.5f),0,255);}
struct Paint {
    V rgb;
    float metal, glow=0;
    Paint dim(float k) const{return {rgb*k,metal,glow};}
};
struct Face{V a,b,c,n;Paint m;};
struct Glow{V p,col; float rad,strength;};
struct Plume{V p;float size,alpha;};
struct Scene {
    vector<Plume> smoke;
    vector<Face> faces;
    vector<Glow> lamps;
    vector<V> feet;
    void quad(V a,V b,V c,V d,V n,Paint m){
        faces.push_back({a,b,c,n,m});faces.push_back({a,c,d,n,m});
    }
    // 切角装甲。每个倒角独立计算法向和镜面高光。
    void box(Frame t,V loc,V size,Paint m,float bevel=0){
        V o=t(loc);
        const V ax[3]={t.r,t.f,t.u};
        float h[3]={size.x*.5f,size.y*.5f,size.z*.5f};
        float b=min(bevel,.94f*min({h[0],h[1],h[2]}));
        V k[3]={ax[0]*(h[0]-b),ax[1]*(h[1]-b),ax[2]*(h[2]-b)};
        for(int i=0;i<3;i++){
            int j=(i+1)%3,l=(i+2)%3;
            for(float sign:{-1.f,1.f}){
                V n=ax[i]*sign,q=o+n*h[i],a=k[j],c=k[l];
                quad(q-a-c,q+a-c,q+a+c,q-a+c,n,m);
                if(b>0)for(float s:{-1.f,1.f}){
                    V v=ax[j]*s,root=o+k[i]*sign+k[j]*s;
                    V e=root+n*b,g=root+v*b;
                    quad(e+c,e-c,g-c,g+c,(n+v)*.707107f,m.dim(1.075f));
                    if(i==0)for(float w:{-1.f,1.f}){
                        V a0=root+c*w;
                        faces.push_back({a0+n*b,a0+v*b,a0+ax[l]*(w*b),(n+v+ax[l]*w)*.57735f,m});
                    }
                }
            }
        }
    }
    // 截锥用于关节、液压杆、枪管及弹头。端帽和侧壁分别着色。
    void tube(V a,V b,float ra,Paint m,int sides=10,float rb=-1){
        if(rb<0)rb=ra;
        auto z=(b-a).normal(),x=z.cross(abs(z.z)>.9f?Y:Z).normal(),y=z.cross(x);
        V last=x;float slope=(ra-rb)/max(.01f,(b-a).length());
        for(int i=1;i<=sides;i++){
            float theta=TAU*i/sides;
            V u=x*cos(theta)+y*sin(theta);
            V p=a+last*ra,q=a+u*ra,r=b+u*rb,s=b+last*rb;
            quad(p,q,r,s,((last+u)*.5f+z*slope).normal(),m);
            faces.push_back({a,p,q,z*(-1),m});faces.push_back({b,s,r,z,m});
            last=u;
        }
    }
    void lamp(V p,V color,float radius,float strength=1){
        lamps.push_back({p,color,radius,strength});
    }
};
constexpr int SM=384, SW=144, SH=96;
constexpr float SX=.76f,SY=.28f, SOX=44,SOY=12;
const V sun=V{-SX,-SY,1}.normal(), eye{0,CZ,CY}, halfDir=(sun+eye).normal();
struct Picture {
    int w,h;
    vector<RGBA> px;
    Picture(int w,int h):w(w),h(h),px(w*h){}
    RGBA &operator()(int x,int y){return px[y*w+x];}
};
struct Renderer {
    int W,H,S,w,h;
    vector<float> depth,shadow;
    vector<const Face*> surface;
    Picture paint, glow, ground;
    Renderer(int W,int H,int S):W(W),H(H),S(S),w(W*S),h(H*S),
        depth(w*h,-10000),shadow(SM*SM,-1),surface(w*h),paint(W,H),glow(W/2,H/2),ground(SW,SH){}
    V camera(V p)const{return {(W*.5f+p.x)*S,(H*.5f+47+CY*p.y-CZ*p.z)*S,CZ*p.y+CY*p.z};}
    V lightmap(V p)const{return {SM*.5f+(p.x+SX*p.z-SOX)*1.28f,SM*.5f+(p.y+SY*p.z-SOY/CY)*1.28f,p.z};}
    // 同一套三角形分别从相机、太阳方向光栅化。
    template<bool light> void triangle(const Face &f){
        if(f.n.dot(light?sun:eye)<=0)return;
        V a=light?lightmap(f.a):camera(f.a);
        V b=light?lightmap(f.b):camera(f.b);
        V c=light?lightmap(f.c):camera(f.c);
        int ww=light?SM:w,hh=light?SM:h;
        int l=max(0,int(ceil(min({a.x,b.x,c.x})-.5f))),r=min(ww-1,int(floor(max({a.x,b.x,c.x})-.5f)));
        int t=max(0,int(ceil(min({a.y,b.y,c.y})-.5f))),bot=min(hh-1,int(floor(max({a.y,b.y,c.y})-.5f)));
        if(l>r||t>bot)return;
        V e=b-a,g=c-a;
        float det=e.x*g.y-e.y*g.x;
        if(abs(det)<1e-6f)return;
        float du=g.y/det,dv=-e.y/det;
        auto &buf=light?shadow:depth;
        for(int y=t;y<=bot;y++){
            float u=((l+.5f-a.x)*g.y-(y+.5f-a.y)*g.x)/det;
            float v=((y+.5f-a.y)*e.x-(l+.5f-a.x)*e.y)/det;
            int i=y*ww+l;
            for(int x=l;x<=r;x++,i++,u+=du,v+=dv)if(u>=-.00002f&&v>=-.00002f&&u+v<=1.00002f){
                float z=a.z+u*e.z+v*g.z;
                if(z>buf[i]){buf[i]=z;if(!light)surface[i]=&f;}
            }
        }
    }
    float occlusion(int x,int y,float d){
        float sum=0;
        for(int radius:{2,6,11}){
            int r=radius*S;
            for(int off:{-r,r,-r*w,r*w}){
                float dz=depth[y*w+x+off]-d;
                if(dz>radius*.65f)sum+=min(1.f,(dz-.65f*radius)/radius)*min(1.f,25/dz);
            }
        }
        return 1-sum*.046f;
    }
    float shade(V p,V n){
        auto a=lightmap(p+n*.85f);
        int x=int(a.x),y=int(a.y);
        if(x<1||x>=SM-1||y<1||y>=SM-1)return 1;
        float sum=0;
        for(int j=-1;j<=1;j++)for(int i=-1;i<=1;i++)sum+=shadow[(y+j)*SM+x+i]>a.z+1.25f;
        return 1-sum*.094f;
    }
    V color(int x,int y,const Face &f){
        float d=depth[y*w+x],v=(y+.5f)/S-H*.5f-47;
        V p{(x+.5f)/S-W*.5f,v*CY+d*CZ,d*CY-v*CZ};
        V n=f.n,c=f.m.rgb;
        float a=sat(n.dot(sun)),sunlight=a>0?shade(p,n):0;
        float ao=x>=11*S&&y>=11*S&&x<w-11*S&&y<h-11*S?occlusion(x,y,d):1;
        float sky=.35f+.16f*n.z+.08f*n.y;
        float spec=sat(n.dot(halfDir));
        float gloss=spec*spec;gloss*=gloss;gloss*=gloss;gloss*=gloss;
        float edge=1-sat(n.dot(eye));edge*=edge;
        float rim=sat(n.x*.89f-n.y*.4f+n.z*.24f);
        float shine=f.m.metal*(gloss*(90+120*gloss)*sunlight+21*edge+42*rim*rim*rim);
        V light={1,.94f,.81f},cold={.65f,.79f,1};
        float bounce=.2f+.8f*sat((p.z+15)/33);
        // 以零件平面为坐标生成锈蚀和磨损，不在逐帧贴图上随机撒点。
        if(f.m.glow==0){
            V tangent=(f.b-f.a).normal(),d0=p-f.a;
            float u=d0.dot(tangent),v=d0.dot(tangent.cross(n));
            auto noise=[](int i,int j){
                uint32_t k=uint32_t(i)*73856093u ^ uint32_t(j)*19349663u;
                k=(k^(k>>13))*2654435761u;
                return float(k>>24)/255.f;
            };
            float grain=noise(int(abs(u)*1.27f),int(abs(v)*1.27f));
            float dirt=noise(int(abs(u)*.27f),int(abs(v)*.32f));
            float scar=noise(int(abs(u-.17f*v)*.75f),int(abs(v)*2.5f));
            c=c*(.815f+.21f*grain+.105f*dirt);
            if(grain<.08f&&dirt<.44f)c=mix(c,{75,49,28},.58f);
            if(scar>.974f)c=mix(c,{212,198,163},.42f);
        }
        V out=(V{c.x*sky*.93f,c.y*sky,c.z*sky*1.1f}+V{c.x,c.y*.95f,c.z*.84f}*(sunlight*a*.9f)
            +mix(light,cold,rim)*shine)*ao*bounce;
        return mix(out,c,f.m.glow);
    }
    void render(Scene &scene){
        for(auto &f:scene.faces){triangle<false>(f);triangle<true>(f);}
        for(int y=0;y<H;y++)for(int x=0;x<W;x++){
            V c;int count=0;
            for(int j=y*S;j<y*S+S;j++)for(int i=x*S;i<x*S+S;i++){
                const auto f=surface[j*w+i];
                if(f){c=c+color(i,j,*f);count++;}
            }
            if(!count)continue;
            c=c*(1.f/count);
            paint(x,y)={bytef(c.x),bytef(c.y),bytef(c.z),bytef(count*255.f/(S*S))};
        }
        for(auto &sm:scene.smoke){
            auto q=camera(sm.p);
            float cx=q.x/S,cy=q.y/S,r=sm.size;
            for(int y=max(0,int(cy-r));y<min(H,int(cy+r+1));y++)
            for(int x=max(0,int(cx-r));x<min(W,int(cx+r+1));x++){
                if(depth[(y*S)*w+x*S]>q.z)continue;
                float u=(x+.5f-cx)/r,v=(y+.5f-cy)/r;
                float a=sat(1-u*u-v*v)*sm.alpha;
                if(a<.015f)continue;
                auto &px=paint(x,y);
                float b=(1-a)*px.a/255.f;
                float t=145-29*v-18*u;
                px={bytef((a*t+b*px.r)/(a+b)),bytef((a*t*.93f+b*px.g)/(a+b)),
                    bytef((a*t*.80f+b*px.b)/(a+b)),bytef((a+b)*255)};
            }
        }
        for(auto &lamp:scene.lamps){
            auto q=camera(lamp.p);int x=q.x,y=q.y;
            if(x<0||x>=w||y<0||y>=h||depth[y*w+x]>q.z+1.8f)continue;
            float u=q.x/(2*S),v=q.y/(2*S),r=lamp.rad*.5f;
            for(int j=max(0,int(v-r));j<min(H/2,int(v+r+1));j++)
            for(int i=max(0,int(u-r));i<min(W/2,int(u+r+1));i++){
                float dx=(i+.5f-u)/r,dy=(j+.5f-v)/r;
                float k=sat(1-dx*dx-dy*dy); k=k*k*k*k;
                auto &g=glow(i,j);
                uint8_t alpha=bytef(225*k*lamp.strength);
                auto c=mix(lamp.col,{255,253,234},sat((k-.82f)*4));
                if(alpha>g.a)g={bytef(c.x),bytef(c.y),bytef(c.z),alpha};
            }
        }
        for(int y=0;y<SH;y++)for(int x=0;x<SW;x++){
            float px=(x+.5f-SW/2)*2+SOX,py=(y+.5f-SH/2)*2+SOY;
            V q=lightmap({px,py/CY,0});
            int i=q.x,j=q.y;if(i<5||j<5||i>=SM-5||j>=SM-5)continue;
            float penumbra=0;
            for(int b=-4;b<=4;b+=2)for(int a=-4;a<=4;a+=2)penumbra+=shadow[(j+b)*SM+i+a]>0;
            float contact=0;
            for(auto p:scene.feet){
                float u=(px-p.x)/21,v=(py-CY*p.y)/13,k=sat(1-u*u-v*v);
                contact+=k*k*sat(1-p.z*.055f);
            }
            int opacity=int(min(180.f,penumbra*3.55f+contact*110+sat(1-px*px/2100-py*py/625)*23));
            if(opacity>2)ground(x,y)={11,9,7,(uint8_t)opacity};
        }
    }
};
