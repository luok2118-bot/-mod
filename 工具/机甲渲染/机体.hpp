// 在机身局部坐标系中装配。X 向右，Y 向前，Z 向上。所有关节随姿势重建。
#pragma once
#include "光栅.hpp"
const Paint black{{33,32,30},.36f}, iron{{77,79,78},.79f}, chrome{{177,172,157},1.25f},
    bronze{{177,113,57},.82f}, rubber{{24,21,20},.08f}, ivory{{223,208,173},.48f},
    red{{255,49,17},.4f,1},hot{{255,219,127},.2f,1}, fire{{255,112,21},.1f,1};
const Paint colors[]={{{230,150,44},.48f},{{195,65,40},.55f},{{47,116,160},.56f}};
const Paint visors[]={{{81,236,255},.2f,1},{{255,167,51},.2f,1},{{102,213,255},.2f,1}};
struct Mech : Scene {
    Paint coat,lens;
    bool punch,gun,rocket,firing;
    float t,hits,kick,flash;
    bool jumping;
    float fold;
    void ram(V a,V b,float size){
        tube(a,b,size*.62f,chrome,8);
        tube(a,mix(a,b,.51f),size,iron,8);
        tube(mix(a,b,.41f),mix(a,b,.53f),size*1.1f,bronze,8);
        tube(mix(a,b,.79f),b,size*.88f,black,8);
    }
    void bearing(Frame f,float side,float radius,float width){
        V p=f.p,v=f.r*side;
        tube(p-v*width,p+v*width,radius,black,14);
        tube(p+v*width,p+v*(width+1.4f),radius*.86f,iron,14);
        tube(p+v*(width+1.4f),p+v*(width+2.3f),radius*.62f,bronze);
        tube(p+v*(width+2.3f),p+v*(width+3.1f),radius*.4f,black,6);
        tube(p+v*(width+3.1f),p+v*(width+3.8f),radius*.24f,chrome,6);
    }
    void bolts(Frame f,float w,float z,float y,float radius=1.05f){
        for(float s:{-1.f,1.f})for(float e:{-1.f,1.f})
            tube(f({s*w,y,e*z}),f({s*w,y+.9f,e*z}),radius,chrome,6);
    }
    void boot(Frame f,float side){
        feet.push_back(f.p);
        float k=punch?1.10f:1;
        box(f,{0,2,2},{16*k,23,4},rubber,1.5f);
        for(int i=-2;i<=2;i++)box(f,{0,2+i*4.2f,1.7f},{17*k,2.4f,2.4f},iron,.6f);
        box(f,{0,1,5.2f},{16*k,22,6.6f},iron,2);
        box(f,{0,7,7.3f},{15*k,14,6},coat,2.4f);
        for(float s:{-1.f,1.f})box(f,{s*4*k,12,5},{7*k,6,6},black,1.3f);
        box(f,{0,8,10},{11,3,1.7f},bronze,.6f);
        bearing(f.at({0,0,10}),side,5,6);
    }
    void leg(Frame base,float side,V hip,float phase,float span,bool attacking){
        // 支撑区世界坐标固定。腾空区五次插值，触地前后的脚掌速度与地面一致。
        float p=phase-floor(phase),a=sat((p-.54f)/.46f),lift=sin(PI*a);
        float pass=a*a*a*(10+a*(-15+6*a));
        float travel=span*(.27f-p+pass);
        float raise=lift*lift*(punch?11.4f:13.2f);
        float pitch=-.32f*lift*sin(TAU*a);
        if(attacking){travel=-side*(punch?8.f:4.f);raise=pitch=0;}
        if(jumping){
            travel=-side*4-(12+side*6)*fold;
            pitch=-.42f*fold;
            raise=(15+5*side)*fold;
        }
        V foot{side*(punch?16.f:14.f),travel,raise};
        auto heel=base.at(foot).pitch(pitch);
        boot(heel,side);
        if(jumping){
            // 踝侧矢量喷口。起跳与制动时加力，滑翔时缩短火焰并抬起脚掌。
            auto nozzle=base.at(foot+V{side*9,-5,7}).pitch(-.13f*fold);
            tube(nozzle({0,0,8}),nozzle.p,5,iron,10);
            tube(nozzle({0,0,3}),nozzle({0,0,1}),5.6f,bronze,10);
            tube(nozzle.p,nozzle({0,0,-5}),4.5f,black,10,1.33f);
            float h=(33-13*fold)*(1+.11f*sin(9*t+side)+.08f*cos(13*t));
            auto jet=nozzle.at({0,0,-5});
            tube(jet.p,jet({0,0,-h}),4.9f,fire,9,.04f);
            tube(jet({0,0,-.2f}),jet({0,0,-h*.7f}),5.1f,hot,10,.08f);
            tube(jet.p,jet({0,0,-h*.42f}),5.25f,{{255,255,214},0,1},10,.2f);
            lamp(jet({0,0,-h*.33f}),hot.rgb,25-fold*6,1.32f);
            lamp(jet({0,0,-h*.8f}),fire.rgb,18-fold*4,.85f);
        }
        V ankle=foot+V{0,-sin(pitch)*10,cos(pitch)*10};
        V axis=(ankle-hip).normal();
        V pole=Y-axis*Y.dot(axis);
        float half=(ankle-hip).length()*.5f;
        V knee=mix(hip,ankle,.5f)+pole.normal()*sqrt(max(20.f,31*31-half*half));
        auto along=[&](V a,V b){
            V u=(a-b).normal(),f=(Y-u*Y.dot(u)).normal();
            return Frame{base(a),base.vec(f.cross(u)),base.vec(f),base.vec(u)};
        };
        auto thigh=along(hip,knee),shin=along(knee,ankle);
        float thighLen=(hip-knee).length(),shinLen=(knee-ankle).length();
        tube(base(hip),base(knee),7.8f,iron);
        box(thigh,{0,0,-thighLen*.46f},{14,16,thighLen*.6f},black,3);
        box(thigh,{side*3,2,-thighLen*.45f},{13,15,thighLen*.48f},coat.dim(.87f),2.4f);
        for(float s:{-1.f,1.f})ram(thigh({s*5,-7,-3}),thigh({s*5,-7,-thighLen+3}),2.1f);
        tube(base(knee),base(ankle),5.7f,black);
        for(float s:{-1.f,1.f})ram(shin({s*5.5f,-4,-3}),shin({s*5.5f,-3,-shinLen+2}),2.25f);
        box(shin,{0,2.7f,-shinLen*.50f},{12,9,shinLen*.69f},iron,1.5f);
        for(float s:{-1.f,1.f}){
            box(shin,{s*7.2f,0,-shinLen*.44f},{3.6f,11,shinLen*.48f},iron,1.6f);
            box(shin,{s*9.3f,1,-shinLen*.43f},{1.7f,6,shinLen*.32f},coat,0.7f);
            ram(shin({s*4,-8,-3}),shin({s*4,-6,-shinLen+1}),2);
        }
        box(shin,{0,6.1f,-shinLen*.49f},{13,6,shinLen*.62f},coat,2);
        for(int i=0;i<3;i++)box(shin,{0,9.3f,-shinLen*.52f-i*2.5f},{8,1,1.4f},black);
        bearing(base.at(knee),side,7.6f,7.4f);
        box(shin,{0,6.8f,-1.4f},{15,9,12},coat,3.3f);
        box(shin,{0,11.2f,-1.4f},{9,1.4f,3},iron,.55f);
        box(shin,{0,12,-1.4f},{5,1,1.5f},ivory);
    }
    void torso(Frame f){
        float w=punch?47:gun?36:40;
        box(f,{0,0,0},{w,30,34},black,6);
        box(f,{0,1,6},{w+3,32,25},iron,6);
        box(f,{0,3,8},{w+1,30,23},coat,5);
        // 分段胸甲、进气栅、腰部软管与两组背负式散热器。
        for(float s:{-1.f,1.f}){
            auto breast=f.at({w*.24f*s,16,7}).roll(.20f*s).yaw(-.12f*s);
            box(breast,{},{w*.46f,10,15},coat,3);
            box(breast,{0,5,3},{w*.34f,1.4f,1.8f},ivory,.5f);
            bolts(breast,w*.165f,4.2f,5);
            box(f,{s*(w*.5f-4),9,-5},{10,14,17},iron,3);
            ram(f({s*15,10,-6}),f({s*11,8,-21}),2.8f);
            V a=f({s*14,-9,-13}),b=f({s*21,-15,-6}),c=f({s*19,-14,10});
            tube(a,b,2.4f,rubber,8);tube(b,c,2.4f,rubber,8);
            box(f,{s*10,-17,2},{16,10,32},iron,3.1f);
            box(f,{s*10,-22,2},{13,3,24},black,1.4f);
            for(int i=0;i<6;i++)box(f,{s*10,-24,9-i*3.f},{11,2.4f,1.6f},i%2?iron:bronze);
            box(f,{s*10,-21,16},{15,6,7},coat,2);
            box(f,{s*10,-24.2f,-8},{8,1.4f,2},red);
            lamp(f({s*10,-25,-8}),red.rgb,6,.68f);
            tube(f({s*16,-12,11}),f({s*16,-12,22}),4,black);
            tube(f({s*16,-12,20}),f({s*16,-12,23}),4.4f,chrome);
            tube(f({s*16,-12,22.9f}),f({s*16,-12,23.5f}),3,black);
        }
        for(float s:{-1.f,1.f}){
            auto cap=f.at({s*11,-17,17}).pitch(.2f);
            for(int j=-1;j<=1;j++)box(cap,{j*3.4f,0,3.4f},{1.7f,10,2.4f},black,.55f);
            box(f,{s*3.7f,-19,-1},{1.6f,4,21},bronze,.5f);
            tube(f({s*14,19,13}),f({s*9,20,17}),1.6f,iron,8);
            tube(f({s*9,20,17}),f({s*9,12,20}),1.6f,chrome,8);
            for(int j=-1;j<=1;j++)box(f,{s*(w*.5f-4),16.4f,-5+j*3.f},{7,1.5f,1.5f},j==0?bronze:black);
            auto ear=f.at({s*14,-5,16});
            ram(ear({0,0,0}),ear({s*4,-1,9}),2);
        }
        box(f,{0,16,-4},{18,7,13},black,2);
        for(int i=-1;i<=1;i++)box(f,{0,20,-4+i*3.f},{13,1.8f,1.5f},chrome);
        tube(f({0,15,6}),f({0,22,6}),6.4f,black,8);
        tube(f({0,22,6}),f({0,23,6}),4.8f,bronze,8);
        tube(f({0,23,6}),f({0,24,6}),3.1f,lens,8);
        lamp(f({0,24.5f,6}),lens.rgb,9);
        // 头盔和遮光眉。后向视图保留排气和刹车灯。
        auto head=f.at({0,6,20}).yaw(-.035f*sin(t));
        tube(head({0,0,-8}),head({0,0,2}),9,black);
        box(head,{},{20,19,15},iron,4);
        box(head,{0,0,3},{21,19,11},coat,3.5f);
        box(head,{0,10,0},{17,5,7},black,2);
        box(head,{0,12.6f,.55f},{13,1,2.6f},lens,.47f);
        box(head,{0,13.1f,.7f},{8,.65f,1},ivory);
        lamp(head({0,13.6f,1}),lens.rgb,11);
        box(head,{0,8,5},{20,10,4},coat,1.8f);
        box(head,{0,0,8.6f},{9,11,1.3f},iron,.5f);
        for(int i=-1;i<=1;i++)box(head,{i*2.5f,0,9.4f},{1.4f,8,1},black);
        box(head,{0,11,-4},{9,3,3},iron,1);
        for(float s:{-1.f,1.f})tube(head({s*9,-6,0}),head({s*11,-7,11}),.95f,bronze,7);
        for(float s:{-1.f,1.f}){
            tube(head({s*9,0,-1}),head({s*12,0,-1}),4.2f,black);
            tube(head({s*12,0,-1}),head({s*13,0,-1}),3,bronze);
        }
    }
    void shoulder(Frame arm,float s){
        float size=punch?26:gun?20:17;
        bearing(arm,s,11,size*.43f);
        box(arm,{0,0,3},{size,25,22},coat,5.2f);
        box(arm,{0,0,11},{size+1,20,8},coat,2.6f);
        box(arm,{0,4,15},{size*.61f,3,1.2f},bronze);
        for(int i=0;i<3;i++)box(arm,{0,-6.f+2.6f*i,15},{size*.5f,1.4f,1},black);
        box(arm,{0,12,5},{size*.62f,3,6},iron,1.3f);
        box(arm,{0,13.7f,5},{size*.36f,1,2.5f},lens);
        lamp(arm({0,14.4f,5}),lens.rgb,6);
        for(float j:{-1.f,1.f}){
            box(arm,{j*(size*.5f-3),0,14},{2.3f,19,3.2f},iron,1);
            for(float k:{-1.f,1.f})tube(arm({j*(size*.5f-3),k*6,15}),arm({j*(size*.5f-3),k*6,16.8f}),1.3f,chrome,6);
        }
        box(arm,{0,11,-3},{size*.82f,4,2},black,.75f);
        auto side=arm.at({s*size*.5f,0,6}).yaw(-s*PI*.5f);
        box(side,{},{15,3,12},black,1.4f);
        for(int i=-1;i<=1;i++)box(side.roll(.33f),{i*4.f,1.6f,0},{2.5f,1,8},i==0?ivory:coat);
    }
    void cannon(Frame f,float side){
        box(f,{0,3,0},{15,29,15},black,2.5f);
        box(f,{0,4,4},{16,22,10},coat,2.7f);
        box(f,{side*8,0,-2},{5,19,12},iron,1.5f);
        for(int i=-2;i<=2;i++)box(f,{side*10.7f,3.2f*i,-2},{1,2,8},bronze);
        tube(f({0,12,0}),f({0,23,0}),6,iron);
        for(int i=0;i<3;i++){
            float q=TAU*i/3;
            V offset{2.7f*cos(q),0,2.7f*sin(q)};
            tube(f(offset+Y*19),f(offset+Y*39),2.2f,iron,8);
        }
        for(float d:{24.f,33.f,38.f})tube(f({0,d,0}),f({0,d+2,0}),5.5f,d==33?bronze:black);
        tube(f({0,39,0}),f({0,40.5f,0}),4.35f,chrome);
        tube(f({0,40,0}),f({0,41,0}),3.2f,black);
        if(flash>0){
            V a=f({0,41,0});
            tube(a,f({0,41+19*flash,0}),5*flash,fire,9,.3f);
            tube(a,f({0,41+11*flash,0}),5.5f*flash,hot,9,.4f);
            lamp(a,fire.rgb,24*flash,1.3f);
            lamp(f({0,43+5*flash,0}),hot.rgb,11*flash,1.4f);
        }
    }
    void arm(Frame f,float s,bool attacking){
        float swing=attacking?0:.20f*s*cos(t-.25f);
        if(jumping)swing=-.24f*fold;
        float strike=s>0?hits:0;
        auto pivot=f.at({s*(punch?34.f:gun?28.f:26.f),0,7});
        // 肘部沿肩到腕的连线折叠。拳套前伸时液压缸露出活塞杆。
        float a=(gun?.04f:-.14f)+swing+strike*1.48f;
        auto upper=pivot.pitch(a);
        shoulder(pivot.pitch(a*.48f),s);
        auto elbow=upper.at({s*1.4f,0,-26});
        tube(upper.p,elbow.p,7,black);
        box(upper,{0,0,-16},{13,14,14},iron,2);
        ram(upper({s*6,6,-6}),elbow({s*5,7,0}),2.5f);
        bearing(elbow,s,7,7);
        float angle=gun?(attacking?.045f:-.26f+.07f*s*sin(t)):(punch?-.75f:-1.09f)+swing*.5f;
        if(punch&&attacking)angle=-.54f+.6f*strike;
        auto hand=Frame{elbow.p,f.r,f.f,f.u}.pitch(angle);
        if(gun){cannon(hand.at({0,-kick*5,0}),s);return;}
        if(!punch){
            tube(hand.p,hand({0,18,0}),5.2f,iron);
            box(hand,{0,10,2},{12,16,11},coat,2.9f);
            box(hand,{0,22,1},{11,10,10},black,2);
            for(int i=-1;i<=1;i++)box(hand,{i*3.5f,25,0},{3,7,8},iron,1);
            return;
        }
        float reach=23+strike*13;
        tube(hand.p,hand({0,reach,0}),8,chrome,14);
        for(float j:{-1.f,1.f})ram(hand({j*8,1,3}),hand({j*8,reach,3}),2.8f);
        box(hand,{0,10,2},{21,20,20},coat,4.3f);
        for(int j=-1;j<=1;j++)box(hand,{0,10+j*3.4f,12},{13,1.8f,1},black);
        auto fist=hand.at({0,reach,0});
        box(fist,{},{21,16,18},black,3.8f);
        box(fist,{0,2,4},{22,14,12},coat,3.5f);
        for(int j=-1;j<=1;j++)box(fist,{j*6.f,9,0},{5.5f,6,12},iron,1.4f);
        box(fist,{0,5,10},{14,2,1.3f},lens);
        lamp(fist({0,5,11}),lens.rgb,7+strike*7);
        if(strike>.78f)lamp(fist({0,13,2}),lens.rgb,22,(strike-.78f)*5);
    }
    void launcher(Frame torso,float side){
        auto f=torso.at({side*24,-2,22}).pitch(.15f+kick*.11f).at({0,-kick*5,0});
        box(f,{},{22,30,25},iron,3);
        box(f,{0,-1,1},{23,24,26},coat,3.1f);
        box(f,{0,14,.5f},{21,5,23},black,2);
        box(f,{0,0,14},{15,19,2},black,.8f);
        for(int j=-2;j<=2;j++)box(f,{0,j*3.f,15},{13,1.7f,2},iron,.6f);
        for(float j:{-1.f,1.f}){
            box(f,{9*j,0,13},{2.4f,19,3},bronze,.8f);
            box(f,{12*side,j*7,0},{2,3,20},iron,.75f);
        }
        box(f,{0,-15,0},{19,3,21},black,1);
        for(int i=-2;i<=2;i++)box(f,{0,-17,i*3.5f},{14,1.4f,1.7f},iron);
        for(float dx:{-5.f,5.f})for(float dz:{-6.f,0.f,6.f}){
            tube(f({dx,16,dz}),f({dx,17.5f,dz}),3,iron,8);
            tube(f({dx,17.5f,dz}),f({dx,18,dz}),2.25f,black,8);
            tube(f({dx,18,dz}),f({dx,19.6f,dz}),1.6f,red,8,.5f);
        }
        if(firing&&t>0&&t<PI){
            float life=t/PI;
            for(float j=0;j<11;j++){
                float u=life*(22+j*2);
                V gas=f({cos(j*2.4f)*(3+u*.19f),-21-u,1+u*.58f+sin(j*2.4f)*6});
                smoke.push_back({gas,4+life*10,.48f*(1-life)});
            }
        }
        if(flash>0){
            auto muzzle=f.at({side*5,19,6});
            tube(muzzle.p,muzzle({0,flash*20,0}),5.5f*flash,hot,10,.2f);
            tube(f({0,-17,0}),f({0,-17-25*flash,0}),6.8f*flash,fire,10,.2f);
            lamp(muzzle.p,fire.rgb,28*flash,1.3f);
            lamp(f({0,-19,0}),hot.rgb,23*flash,1.1f);
        }
    }
    Mech(int id,float direction,float phase,bool attacking,bool jump=false):coat(colors[id]),lens(visors[id]),
        punch(id==0),gun(id==1),rocket(id==2),firing(attacking),t(TAU*phase),hits(0),kick(0),flash(0),
        jumping(jump),fold(jump?smooth(phase):0){
        faces.reserve(14000);
        // 预校正俯视缩短，使屏幕上正前方与地面行进矢量重合。
        float a=atan2(sin(direction)*CY,cos(direction));
        Frame base{{},{cos(a),sin(a),0},{sin(a),-cos(a),0},Z};
        float span=64/sqrt(sin(a)*sin(a)+CY*CY*cos(a)*cos(a));
        float sway=sin(t-.29f),bob=-2.65f*cos(2*t-.65f),twist=cos(t);
        if(attacking){
            bob=sway=twist=0;
            if(punch)hits=smooth(phase/.20f)*(1-smooth((phase-.23f)/.46f));
            else{
                float duration=gun?1.f:.38f;
                float u=phase/duration;
                kick=smooth(u/.24f)*(1-smooth((u-.24f)/.76f));
                flash=1-smooth(u/.32f);
            }
        }
        if(jumping){
            bob=-9*(1-smooth(phase*3.1f))+2*fold;
            sway=sin(PI*phase)*.25f;
            twist=.27f*fold;
        }
        V hip{3.15f*sway,2*hits,65+bob-3.6f*hits-2.4f*kick};
        auto pelvis=base.at(hip).yaw(.09f*twist);
        for(float s:{-1.f,1.f})leg(base,s,hip+V{s*12,s*twist*1.1f,0},phase+(s<0?.5f:0.f),span,attacking);
        box(pelvis,{},{36,22,16},iron,4);
        box(pelvis,{0,10,1},{21,9,14},coat,2);
        for(float s:{-1.f,1.f})bearing(pelvis.at({s*13,0,0}),s,8.5f,6);
        for(float z:{5.f,9.f,13.f})tube(pelvis({0,0,z}),pelvis({0,0,z+3.4f}),14,z==9?bronze:black,14);
        auto chest=base.at(hip+V{0,1+hits*5-kick*3,30-(rocket?5.f:0.f)})
            .yaw(-.098f*twist+.25f*hits).roll(-.043f*sway).pitch(-.04f-.075f*hits+.075f*kick-.24f*fold);
        torso(chest);
        for(float s:{-1.f,1.f}){
            arm(chest,s,attacking||jumping);
            if(jumping){
                auto pack=chest.at({s*15,-23,-7}).pitch(.10f);
                tube(pack({0,0,11}),pack.p,6.9f,iron,12);
                tube(pack({0,0,4}),pack({0,0,1}),7.3f,bronze,12);
                tube(pack.p,pack({0,0,-6}),5.f,black,12,1.35f);
                float len=39+7*cos(7*t+s)-7*fold;
                tube(pack({0,0,-6}),pack({0,0,-len}),5.5f,fire,10,.1f);
                tube(pack({0,0,-6}),pack({0,0,-len*.69f}),5.8f,hot,10,.12f);
                lamp(pack({0,0,-15}),fire.rgb,20,1.4f);
            }
            if(rocket)launcher(chest,s);
        }
    }
};
