// 构建方法见同目录的说明。输出索引色图集，按方向连续分文件。
#include "机体.hpp"
#include <filesystem>
#include <map>
#include <numeric>
#include <zlib.h>
namespace fs=std::filesystem;
using Bytes=vector<uint8_t>;
void big(Bytes &b,uint32_t n){for(int i=3;i>=0;i--)b.push_back(n>>(i*8));}
void chunk(Bytes &b,const string &key,const Bytes &v){
    big(b,v.size());auto j=b.size();b.insert(b.end(),key.begin(),key.end());b.insert(b.end(),v.begin(),v.end());
    big(b,crc32(0,b.data()+j,v.size()+4));
}
struct Sheet {
    int width,height,w,h,cols;
    Bytes data;
    vector<RGBA> palette;
    Sheet(int w,int h,int cols,int rows):width(w*cols),height(h*rows),w(w),h(h),cols(cols),
         data((width+1)*height){}
    void save(const string &name){
        Bytes png{137,80,78,71,13,10,26,10},ihdr;
        big(ihdr,width);big(ihdr,height);
        for(int c:{8,3,0,0,0})ihdr.push_back(c);
        chunk(png,"IHDR",ihdr);
        Bytes rgb,alpha;
        for(auto c:palette){rgb.insert(rgb.end(),{c.r,c.g,c.b});alpha.push_back(c.a);}
        chunk(png,"PLTE",rgb);chunk(png,"tRNS",alpha);
        uLongf n=compressBound(data.size());Bytes z(n);
        if(compress2(z.data(),&n,data.data(),data.size(),7)!=Z_OK)throw runtime_error("PNG 压缩失败");
        z.resize(n);
        chunk(png,"IDAT",z);chunk(png,"IEND",{});
        auto f=fopen(name.c_str(),"wb");
        if(!f||fwrite(png.data(),1,png.size(),f)!=png.size()||fclose(f))throw runtime_error("无法写入 "+name);
    }
    template<class Fn> void put(const Picture& p,int idx,Fn color){
        int x=(idx%cols)*w,y=(idx/cols)*h;
        for(int j=0;j<h;j++)for(int i=0;i<w;i++){
            RGBA c=p.px[j*w+i];
            if(!c.a)continue;
            data[(y+j)*(width+1)+1+x+i]=color(c);
        }
    }
};
// 固定调色板由三种材料色、灰阶、金属、信号灯和边缘覆盖率组成，跨文件不闪色。
struct Colors {
    vector<RGBA> palette{{}};
    vector<uint8_t> lookup;
    Colors(int model):lookup(32768){
        auto ramp=[&](V low,V high,int n,int a=255){
            for(int i=0;i<n;i++){
                V c=mix(low,high,float(i)/(n-1));
                palette.push_back({bytef(c.x),bytef(c.y),bytef(c.z),(uint8_t)a});
            }
        };
        auto base=colors[model].rgb;
        ramp({6,6,6},{127,128,127},30);
        ramp({15,13,11},{176,151,118},27);
        ramp({56,57,58},{255,250,229},18);
        ramp({12,13,14},{121,142,165},14);
        ramp({44,25,13},{233,143,62},22);
        ramp(base*.17f,base,39);
        ramp(base,mix(base,{255,245,206},.9f),14);
        ramp(base*.29f+V{18,16,14},base*.86f+V{48,44,37},15);
        ramp({130,34,16},{255,95,32},6);
        ramp({255,114,16},{255,249,168},8);
        ramp({72,139,165},{98,241,255},8);
        ramp({135,133,120},{255,212,137},6);
        int end=palette.size();
        for(int a:{45,105,164,220}){
            ramp({13,13,12},{179,166,151},6,a);
            ramp(base*.25f,base,4,a);
            ramp({156,86,31},{255,224,166},2,a);
        }
        if(palette.size()>256)throw runtime_error("色表溢出");
        for(int j=0;j<32768;j++){
            int dist=1<<30;
            for(int i=1;i<end;i++){
                const auto c=palette[i];
                int r=((j>>10)*8+4)-c.r,g=((j>>5&31)*8+4)-c.g,b=((j&31)*8+4)-c.b;
                int d=2*r*r+3*g*g+2*b*b;
                if(d<dist){dist=d;lookup[j]=i;}
            }
        }
    }
    uint8_t operator()(RGBA c)const{
        if(c.a>240)return lookup[(c.r>>3)*1024+(c.g>>3)*32+(c.b>>3)];
        int start=int(palette.size())-48+12*clamp((int(c.a)-17)/58,0,3);
        int best=0,low=1<<30;
        for(int i=start;i<start+12;i++){
            RGBA p=palette[i];
            int r=c.r-p.r,g=c.g-p.g,b=c.b-p.b,d=r*r+g*g+b*b;
            if(d<low){best=i;low=d;}
        }
        return best;
    }
};
void render(int id,bool attack,int group,const string &path,const Colors &colors,bool jump=false){
    string model=vector<string>{"gpt","claude","deepseek"}[id];
    int frames=attack?vector<int>{32,12,64}[id]:48,cols=frames==12?12:16;
    int w=attack?224:160,h=attack?(id==2?256:224):176,rows=frames/cols*8;
    if(jump){frames=32;cols=16;rows=16;w=176;h=224;}
    Sheet img(w,h,cols,rows),light(w/2,h/2,cols,rows),shade(SW,SH,cols,rows);
    img.palette=colors.palette;
    for(int i=0;i<256;i++)shade.palette.push_back({10,8,6,(uint8_t)i});
    light.palette.push_back({});
    for(V col:{V{255,81,18},V{255,188,64},V{80,220,255},V{245,248,225}})
        for(int j=1;j<=63;j++)light.palette.push_back({bytef(col.x),bytef(col.y),bytef(col.z),bytef(j*4.04f)});
    int cropped=0;
    #pragma omp parallel for schedule(dynamic,4) reduction(+:cropped)
    for(int i=0;i<frames*8;i++){
        float heading=TAU*(group*8+i/frames)/64;
        Mech scene(id,heading,(i%frames)/float(jump?frames-1:frames),attack,jump);
        Renderer r(w,h,3);r.render(scene);
        img.put(r.paint,i,colors);
        light.put(r.glow,i,[](RGBA p){
            int k=p.r<190?2:p.b>135?3:p.g>120?1:0;
            return p.a<4?0:63*k+min(63,(p.a+2)/4);
        });
        shade.put(r.ground,i,[](RGBA p){return p.a;});
        auto clipped=[](Picture &a){
            for(int i=0;i<a.w;i++)if(a(i,0).a||a(i,a.h-1).a)return true;
            for(int i=0;i<a.h;i++)if(a(0,i).a||a(a.w-1,i).a)return true;
            return false;
        };
        if(clipped(r.paint)||clipped(r.ground)||clipped(r.glow))cropped++;
    }
    string stem=path+"/"+model+(jump?"-jump":attack?"-attack":"-walk"),end="-"+to_string(group+1)+".png";
    img.save(stem+end);
    light.save(stem+"-light"+end);
    shade.save(stem+"-shadow"+end);
    printf("%s%s 边缘接触 %d 帧\n",stem.c_str(),end.c_str(),cropped);fflush(stdout);
}
#include "尾流.hpp"
int main(int argc,char**argv){
    if(argc<2){fprintf(stderr,"请指定输出目录\n");return 1;}
    fs::create_directories(argv[1]);
    if(argc>2&&string(argv[2])=="jump"){
        for(int id=0;id<3;id++){
            Colors palette(id);
            for(int group=0;group<8;group++)render(id,false,group,argv[1],palette,true);
        }
        return 0;
    }
    if(argc>2&&string(argv[2])=="dust"){dust(argv[1]);jet(argv[1]);return 0;}
    for(int id=0;id<3;id++){
        Colors palette(id);
        for(int a=0;a<2;a++)for(int group=0;group<8;group++){
            int n=id*16+a*8+group;
            if(argc>2&&n<atoi(argv[2]))continue;
            if(argc>3&&n>=atoi(argv[3]))continue;
            render(id,a,group,argv[1],palette);
        }
    }
}
