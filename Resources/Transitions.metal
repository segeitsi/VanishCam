#include <metal_stdlib>
using namespace metal;
constexpr sampler edge(coord::normalized, address::clamp_to_edge, filter::linear);
constexpr sampler zero(coord::normalized, address::clamp_to_zero, filter::linear);
float hash(float2 p) {
    float3 q=fract(p.xyx*float3(.1031,.1030,.0973));
    q+=dot(q,q.yzx+33.33);
    return fract((q.x+q.y)*q.z);
}
float noise(float2 p) {
    float2 i=floor(p),f=fract(p); f=f*f*(3.-2.*f);
    return mix(mix(hash(i),hash(i+float2(1,0)),f.x),mix(hash(i+float2(0,1)),hash(i+1.),f.x),f.y);
}
float fbm(float2 p) {
    float n=0.,a=.53;
    for(int i=0;i<5;i++){
        n+=a*noise(p);
        p=float2(1.63*p.x-1.28*p.y,1.28*p.x+1.63*p.y)+7.1;a*=.49;
    }
    return n;
}
float2 rot(float2 p,float a){
    float c=cos(a),s=sin(a);return float2(p.x*c-p.y*s,p.x*s+p.y*c);
}
float bell(float d,float w){return exp(-d*d/(w*w));}
kernel void transition(texture2d<float,access::sample> a [[texture(0)]],
                       texture2d<float,access::sample> b [[texture(1)]],
                       texture2d<float,access::sample> m [[texture(2)]],
                       texture2d<float,access::write> dst [[texture(3)]],
                       constant float4 &params [[buffer(0)]],constant float &amount [[buffer(1)]],uint2 id [[thread_position_in_grid]]){
    if(id.x>=dst.get_width()||id.y>=dst.get_height())return;
    float2 uv=(float2(id)+.5)/float2(dst.get_width(),dst.get_height());
    int kind=int(params.x);
    float t=params.y,u=smoothstep(.0,1.,t),s=sin(t*M_PI_F);
    float2 center=params.zw,aspect=float2(16./9.,1.);
    float2 p=(uv-center)*aspect;
    float3 src=a.sample(edge,uv).rgb, bg=b.sample(edge,uv).rgb;
    float3 col=bg;
    float mask=m.sample(zero,uv).r;
    if(kind==1){
        // Lens distortion and an accretion disk, with front and rear arcs.
        float pull=smoothstep(.08,.83,t);
        float lens=.6+.8*amount;
        float power=smoothstep(0.,.29,t)*(1.-smoothstep(.66,1.,t));
        float r=length(p)/lens, R=.092*power;
        float scale=max(.005,1.-pull);
        float swirl=9.5*pull*exp(-r*3.4);
        float2 q=rot(p,-swirl)/(scale*aspect)+center;
        float2 bent=uv-normalize(p+1e-6)*(.14*power*exp(-5.*r))/aspect;
        float3 space=b.sample(edge,bent).rgb*(1.-power*.38*exp(-r*2.7));
        float alpha=m.sample(zero,q).r*(1.-smoothstep(.73,.84,t));
        col=mix(space,a.sample(zero,q).rgb,alpha);
        float2 v=rot(p,.28)/lens;
        float x=v.x, y=v.y;
        float arc=y+.108*power*exp(-powr(abs(x)/(.112*power+.003),3.));
        float diskR=length(float2(x,y*5.7));
        float topR=length(float2(x,arc*5.));
        float angle=atan2(v.y*5.,v.x);
        float heat=.62+.38*noise(float2(diskR*240.-t*45.,angle*3.));
        float strength=bell(diskR-.18*power,.083*power+.001)*heat;
        float arcLight=bell(topR-.142*power,.054*power+.001);
        float3 copper=float3(1.,.345,.075),gold=float3(1.,.87,.57);
        col+=power*copper*(.45*bell(r-R,.076)+.8*arcLight);
        col*=smoothstep(R*.95,R+.002,r);
        float front=smoothstep(-.018,.012,y);
        float ring=bell(r-R,.0045)*1.85+bell(r-R,.015)*.64;
        float glare=bell(y,.0035)*bell(x,.38);
        col+=power*(gold*(ring+.73*glare)+copper*strength*(1.9*front+.23)*(.98-x));
        col+=power*gold*powr(strength,4.)*front;
        float2 star=float2(atan2(p.y,p.x)*42.,(r+t*.42)*28.);
        float dust=step(.935,hash(floor(star)))*bell(fract(star.x)-.5,.075)*bell(fract(star.y)-.5,.32);
        col+=power*gold*dust*bell(r-.27,.17)*smoothstep(.12,.19,r);
        col+=gold*bell(t-.825,.044)*bell(r,.158);
    }else if(kind==2){
        float tick=floor(t*21.);
        float stripe=hash(float2(floor(uv.y*44.),tick));
        float2 q=uv+float2((stripe-.5)*.24*step(.53,stripe)*s*(.25+1.5*amount),0.);
        float shift=(.008+stripe*.014)*s*(.12+amount*1.76);
        float3 from=float3(a.sample(edge,q+float2(shift,0)).r,a.sample(edge,q).g,a.sample(edge,q-float2(shift,0)).b);
        float3 to=float3(b.sample(edge,q+float2(shift,0)).r,b.sample(edge,q).g,b.sample(edge,q-float2(shift,0)).b);
        col=mix(from,to,step(.27+stripe*.46,t));
        col+=s*step(.9,stripe)*float3(.03,.24,.14)*hash(float2(id));
        col*=1.-.27*s*step(.5,fract(uv.y*180.));
    }else if(kind==3){
        float band=bell(uv.y-t*1.25+.125,.073)*(.12+1.76*amount);
        float row=hash(float2(id.y,floor(39.*t)));
        float2 q=uv+float2(s*(.007*sin(52.*uv.y+25.*t)+.19*band*(row-.4)),.012*s*sin(35.*t));
        col=mix(a.sample(edge,q).rgb,b.sample(edge,q).rgb,smoothstep(.47,.53,t));
        col.r=mix(a.sample(edge,q+.007).r,b.sample(edge,q+.007).r,step(.5,t));
        col+=s*(hash(float2(id)+floor(t*50.))-.5)*(.27*amount+band*1.2);
        col*=1.-.18*s*step(.52,fract(uv.y*217.));
    }else if(kind==4){
        float k=smoothstep(.21,1.,t);
        float2 grid=float2(32.,18.)*exp2(1.-2.*amount)*exp2(floor(4.*(1.-k)));
        float2 q=(floor(uv*grid)+.5)/grid;
        float cell=hash(floor(uv*float2(32.,18.)*exp2(1.-2.*amount)));
        col=mix(a.sample(edge,q).rgb,bg,step(cell,k));
        if(t<.2)col=src;
    }else if(kind==5){
        float2 flow=p*4.+float2(-.43*t,2.1*t);
        float n=fbm(flow);
        float mist=fbm(flow*1.75+float2(n*3.4,n*4.9-t));
        float2 smokeUV=uv+float2(.11*(n-.5),t*t*.6+(.5-mist)*.27);
        float fog=0.;
        for(int i=0;i<14;i++){
            float phase=float(i)*2.399963;
            float2 offset=float2(cos(phase),sin(phase))*.018*sqrt(float(i));
            fog+=m.sample(zero,smokeUV+offset/aspect).r;
        }
        fog=smoothstep(.04,.92,fog/14.)*(1.-smoothstep(.85,1.04,smokeUV.y));
        float alpha=mask*(1.-smoothstep(.19,.62,t+(.5-n)*.4));
        col=mix(bg,src,alpha);
        float density=smoothstep(.0,.32,t)*(1.-smoothstep(.4,1.,t));
        float3 steam=mix(float3(.21,.22,.29),float3(1.,.98,.96),smoothstep(.14,.86,mist));
        col=mix(col,steam,clamp(fog*density*(mist+.42)*(.45+1.4*amount),0.,1.));
    }else if(kind==6){
        float d=t*t*1.17-.065*sin(t*5.);
        float3 trail=0.;
        for(int i=0;i<10;i++){
            float2 q=uv-float2(0.,d-t*.168*amount*float(i)/10.);
            trail+=mix(bg,a.sample(edge,q).rgb,m.sample(zero,q).r);
        }
        col=trail*.1;
    }else if(kind==7){
        col=src*(1.-smoothstep(.2,.52,t)*(.5+.5*amount));
        float2 v=(uv-.5)*aspect;
        float th=fract(atan2(v.y,v.x)/6.2831853-2.45*t);
        col+=smoothstep(.24,.38,t)*bell(length(v)-.054,.004)*th;
        col=mix(col,bg,smoothstep(.71,.95,t));
    }
    if(t<.0001)col=src;
    if(t>.9999)col=bg;
    dst.write(float4(clamp(col,0.,1.),1.),id);
}
