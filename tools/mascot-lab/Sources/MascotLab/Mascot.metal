#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float4 viewport;
    float4 motion;
    float4 appearance;
    float4 options;
    float4 tint;
    float4 flightPosition;
    float4 flightForward;
    float4 flightRight;
    float4 flightUp;
};
struct VertexOut { float4 position [[position]]; float2 uv; };
vertex VertexOut mascotVertex(uint id [[vertex_id]]) {
    float2 p = float2((id << 1) & 2, id & 2);
    return {float4(p*2-1,0,1),p};
}
float capsule(float2 p,float2 a,float2 b,float r) {
    float2 v=b-a;
    return length(p-a-v*clamp(dot(p-a,v)/max(dot(v,v),0.000001),0.0,1.0))-r;
}
float2 rotate2D(float2 p,float angle) {
    return float2(cos(angle)*p.x-sin(angle)*p.y,sin(angle)*p.x+cos(angle)*p.y);
}
float3 localPoint(float3 p,constant Uniforms &u) {
    float phase=u.viewport.z*u.viewport.w;
    p.y -= sin(phase*1.8)*0.012;
    if(u.options.z>0.5) {
        p.x-=sin(phase*0.9)*0.012;
        p.xy=rotate2D(p.xy,-0.035*sin(phase*1.3)-u.motion.x*0.035);
    }
    float yaw = 0.13+u.motion.x*0.10, pitch = -0.07-u.motion.y*0.08;
    p.xz = float2(cos(yaw)*p.x-sin(yaw)*p.z,sin(yaw)*p.x+cos(yaw)*p.z);
    p.yz = float2(cos(pitch)*p.y-sin(pitch)*p.z,sin(pitch)*p.y+cos(pitch)*p.z);
    return p/(1+0.009*sin(u.viewport.z*1.8));
}
float paperOutline(float2 p) {
    float2 vertices[4]={float2(-0.28,0.26),float2(0.34,0),float2(-0.28,-0.26),float2(-0.18,0)};
    float distanceSquared=100;
    bool inside=false;
    for(int i=0,j=3;i<4;j=i,i++) {
        float2 a=vertices[i],b=vertices[j];
        float2 edge=b-a,offset=p-a;
        float2 nearest=offset-edge*clamp(dot(offset,edge)/dot(edge,edge),0.0,1.0);
        distanceSquared=min(distanceSquared,dot(nearest,nearest));
        if((a.y>p.y)!=(b.y>p.y)) {
            if(p.x<(b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x) inside=!inside;
        }
    }
    return sqrt(distanceSquared)*(inside?-1.0:1.0);
}
float paperDistance(float3 p,constant Uniforms &u) {
    float2 paper=rotate2D(p.xy,-u.appearance.w);
    float dome=0.035*exp(-dot(p.xy,p.xy)*10.0);
    float fold=0.012*exp(-paper.y*paper.y*100.0);
    float2 d=float2(paperOutline(paper),abs(p.z-dome-fold)-0.035);
    return min(max(d.x,d.y),0.0)+length(max(d,0.0))-0.018;
}
float2 faceAnchor(constant Uniforms &u) {
    return rotate2D(float2(-0.06,0),u.appearance.w);
}
float2 eyeCenter(int side,constant Uniforms &u) {
    return faceAnchor(u)+float2(float(side)*0.072,0.015);
}
float bodyDistance(float3 p,constant Uniforms &u) {
    p=localPoint(p,u);
    if(u.options.z>0.5) return paperDistance(p,u);
    float3 curved=p;
    curved.z-=0.035*exp(-dot(p.xy,p.xy)*12);
    float3 q=abs(curved)-float3(0.19,0.19,0.075);
    float box=length(max(q,0.0))+min(max(q.x,max(q.y,q.z)),0.0)-0.115;
    return mix(length(p)-0.30,box,u.appearance.x);
}
float3 normalAt(float3 p,constant Uniforms &u) {
    float e=0.0005;
    return normalize(float3(bodyDistance(p+float3(e,0,0),u)-bodyDistance(p-float3(e,0,0),u),bodyDistance(p+float3(0,e,0),u)-bodyDistance(p-float3(0,e,0),u),bodyDistance(p+float3(0,0,e),u)-bodyDistance(p-float3(0,0,e),u)));
}
float rayTriangle(float3 origin,float3 ray,float3 a,float3 b,float3 c) {
    float3 e1=b-a,e2=c-a,h=cross(ray,e2);
    float det=dot(e1,h);
    if(abs(det)<0.00001) return 100;
    float inv=1/det;
    float3 s=origin-a;
    float u=inv*dot(s,h);
    float3 q=cross(s,e1);
    float v=inv*dot(ray,q);
    float t=inv*dot(e2,q);
    return u>=0 && v>=0 && u+v<=1 && t>0 ? t:100;
}
float3 planePoint(float3 p,constant Uniforms &u) {
    return u.flightPosition.xyz+u.flightForward.xyz*p.x+u.flightRight.xyz*p.y+u.flightUp.xyz*p.z;
}
float3 surfaceLight(float3 albedo,float3 normal,float3 view) {
    float3 light=normalize(float3(-0.5,0.8,1.5));
    float diffuse=max(dot(normal,light),0.0);
    float rim=pow(1-max(dot(normal,view),0.0),3.0);
    float spec=pow(max(dot(normal,normalize(light+view)),0.0),24.0)*0.035;
    return albedo*(0.36+0.60*diffuse)+float3(0.14,0.2,0.28)*rim+spec;
}
float maskDistance(float distance,float aa) {
    return 1-smoothstep(-aa,aa,distance);
}
float3 paperMaterial(float3 q,float aa,constant Uniforms &u) {
    float grain=fract(sin(dot(floor(q.xy*2200),float2(12.9898,78.233)))*43758.5453)-0.5;
    float boundary=0.018*sin(q.y*13.0);
    float3 albedo=mix(u.tint.rgb,float3(0.965,0.98,0.99),smoothstep(boundary-0.002,boundary+0.002,q.x));
    albedo+=grain*u.appearance.z*0.055;
    float3 ink=float3(0.11,0.18,0.23);
    float2 anchor=faceAnchor(u);
    float eye=1;
    float glint=1;
    for(int side=-1;side<=1;side+=2) {
        float2 center=eyeCenter(side,u)+u.motion.xy*float2(0.018,0.013);
        float height=0.013*u.motion.z;
        eye=min(eye,capsule(q.xy,center-float2(0,height),center+float2(0,height),mix(0.003,0.010,u.motion.z)));
        glint=min(glint,length(q.xy-center-float2(-0.003,0.010*u.motion.z))-0.0025*u.motion.z);
    }
    float face=maskDistance(eye,aa);
    if(u.options.y>0.5) {
        float mouth=1;
        for(int j=0;j<20;j++) {
            float a=float(j)/20,b=float(j+1)/20;
            float2 p0=anchor+float2(mix(-0.066,0.066,a),-0.061-0.027*sin(a*M_PI_F));
            float2 p1=anchor+float2(mix(-0.066,0.066,b),-0.061-0.027*sin(b*M_PI_F));
            mouth=min(mouth,capsule(q.xy,p0,p1,0.0032));
        }
        face=max(face,maskDistance(mouth,aa));
    }
    float front=smoothstep(0.025,0.05,q.z);
    albedo=mix(albedo,ink,face*front);
    return mix(albedo,float3(0.42,0.54,0.61),maskDistance(glint,aa)*front);
}
float4 renderScene(float2 pixel,constant Uniforms &u) {
    float2 uv=(pixel-0.5)*u.viewport.xy/min(u.viewport.x,u.viewport.y)/u.appearance.y*1.5;
    float3 origin=float3(0,0,2.5);
    float3 ray=normalize(float3(uv,-2.5));
    float4 result=float4(0);
    if(u.options.w<0.5) result=float4(mix(float3(0.035,0.045,0.065),float3(0.08,0.11,0.15),exp(-dot(uv,uv)*3.2)),1);
    float floorT=(-0.37-origin.y)/ray.y;
    if(floorT>0 && floorT<20) {
        float3 fp=origin+ray*floorT;
        float shadow=exp(-pow(fp.x/0.29,2.0)-pow(fp.z/0.23,2.0))*0.22;
        result.rgb*=1-shadow;
    }
    float t=1.7;
    bool hit=false;
    for(int i=0;i<72;i++) {
        float d=bodyDistance(origin+ray*t,u);
        if(d<0.00035) { hit=true; break; }
        t+=max(d,0.0002);
        if(t>3.3) break;
    }
    float nearest=hit?t:100;
    if(hit) {
        float3 position=origin+ray*t;
        float3 q=localPoint(position,u);
        float3 n=normalAt(position,u);
        float aa=0.9/min(u.viewport.x,u.viewport.y)/u.appearance.y;
        float3 albedo=u.tint.rgb;
        if(u.options.z>0.5) {
            albedo=paperMaterial(q,aa,u);
        } else {
        float grain=fract(sin(dot(floor(q.xy*2200),float2(12.9898,78.233)))*43758.5453)-0.5;
        albedo+=grain*u.appearance.z*0.055;
        float2 shift=u.motion.xy*float2(0.037,0.025);
        float eye=1;
        float blink=u.motion.z;
        for(int side=-1;side<=1;side+=2) {
            float2 center=float2(float(side)*0.078,0.035)+shift;
            eye=min(eye,capsule(q.xy,center-float2(0,0.021*blink),center+float2(0,0.021*blink),mix(0.003,0.012,blink)));
        }
        float ink=(1-smoothstep(-aa,aa,eye))*smoothstep(0.06,0.12,q.z);
        if(u.options.y>0.5) {
            float mouth=1;
            for(int j=0;j<24;j++) {
                float a=float(j)/24,b=float(j+1)/24;
                float2 p0=float2(mix(-0.065,0.065,a),-0.065-0.035*sin(a*M_PI_F));
                float2 p1=float2(mix(-0.065,0.065,b),-0.065-0.035*sin(b*M_PI_F));
                mouth=min(mouth,capsule(q.xy,p0,p1,0.004));
            }
            ink=max(ink,(1-smoothstep(-aa,aa,mouth))*smoothstep(0.06,0.12,q.z));
        }
        albedo=mix(albedo,float3(0.045,0.075,0.095),ink);
        }
        if(u.options.z>0.5) {
            float diffuse=max(dot(n,normalize(float3(-0.5,0.8,1.5))),0.0);
            float edge=pow(1-max(dot(n,-ray),0.0),2.0);
            result=float4(albedo*(0.92+0.08*diffuse)-float3(0.08,0.065,0.045)*edge,1);
        } else {
            result=float4(surfaceLight(albedo,n,-ray),1);
        }
    }
    if(u.options.x>0.5) {
        float3 nose=planePoint(float3(0.105,0,0.014),u);
        float3 spine=planePoint(float3(-0.065,0,-0.014),u);
        float3 left=planePoint(float3(-0.080,-0.067,0.018),u);
        float3 right=planePoint(float3(-0.080,0.067,0.018),u);
        float3 keel=planePoint(float3(-0.070,0,-0.038),u);
        float3 starts[3]={left,spine,keel};
        float3 ends[3]={spine,right,spine};
        for(int i=0;i<3;i++) {
            float d=rayTriangle(origin,ray,nose,starts[i],ends[i]);
            if(d<nearest) {
                nearest=d;
                float3 n=normalize(cross(starts[i]-nose,ends[i]-nose));
                if(dot(n,-ray)<0) n=-n;
                float3 color=i==2?float3(0.60,0.72,0.81):float3(0.97,0.96,0.92);
                result=float4(mix(color,surfaceLight(color,n,-ray),0.45),1);
            }
        }
    }
    return result;
}
fragment float4 mascotFragment(VertexOut in [[stage_in]],constant Uniforms &u [[buffer(0)]]) {
    float2 offset=0.25/u.viewport.xy;
    return (renderScene(in.uv+float2(-offset.x,-offset.y),u)+renderScene(in.uv+float2(offset.x,-offset.y),u)+renderScene(in.uv+float2(-offset.x,offset.y),u)+renderScene(in.uv+offset,u))*0.25;
}
