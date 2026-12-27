// Port of RiderBody, Cyclist.Proportions and Cyclist.skeleton. Solve one
// complete revolution when a look changes. The frame loop only samples it.
const {hypot,sin,cos,min,max,tanh}=Math;
const plus=(a,b)=>a.map((v,i)=>v+b[i]);
const sub=(a,b)=>a.map((v,i)=>v-b[i]);
const scale=(a,k)=>a.map(v=>v*k);
const dot=(a,b)=>a.reduce((s,v,i)=>s+v*b[i],0);
const unit=a=>scale(a,1/hypot(...a));
const cross=([x,y,z],[u,v,w])=>[y*w-z*v,z*u-x*w,x*v-y*u];
const east=[1,0,0],up=[0,1,0],south=[0,0,1],zero=[0,0,0];
const pose=(p,x=east,y=up,z=south)=>[...x,0,...y,0,...z,0,...p,1];
const roll=a=>pose(zero,[cos(a),sin(a),0],[-sin(a),cos(a),0]);
const yaw=a=>pose(zero,[cos(a),0,-sin(a)],up,[sin(a),0,cos(a)]);
const pitch=a=>pose(zero,east,[0,cos(a),sin(a)],[0,-sin(a),cos(a)]);
function multiply(a,b) {
  const out=[];
  for (let i=0;i<16;i+=4) for(let j=0;j<4;j++)
    out.push(a[j]*b[i]+a[j+4]*b[i+1]+a[j+8]*b[i+2]+a[j+12]*b[i+3]);
  return out;
}
const point=(m,[x,y,z])=>[0,1,2].map(j=>m[j]*x+m[j+4]*y+m[j+8]*z+m[j+12]);

export function proportions({height,weight,fat}) {
  const cm=height>0 && Number.isFinite(height) ? height : 178;
  const kg=weight>0 && Number.isFinite(weight) ? weight : 75;
  const baseline=75/1.78**2,bmi=kg/(cm/100)**2,delta=bmi-baseline;
  const size=min(1.15,max(.85,cm/178))-1,mass=tanh(delta/(delta<0?8:13));
  const composition=fat>=1 && fat<=75;
  const softness=composition ? tanh((fat-20)/17) : mass*.76;
  const muscle=composition ? tanh((bmi*(1-fat/100)-baseline*.8)/5.5) : mass*.41;
  return {size,mass,softness,muscle,torso:1+.8*size,arm:1+.83*size,
    shoulder:.169*(1+.56*size+.045*muscle+.032*mass),hip:.086+.029*size+.007*mass+.004*softness};
}
function hinge(start,end,a,b,direction) {
  const span=sub(end,start),axis=unit(span),length=hypot(...span);
  const pole=unit(sub(direction,scale(axis,dot(axis,direction))));
  const along=(a*a-b*b+length*length)/(2*length);
  const mid=plus(plus(start,scale(axis,along)),scale(pole,Math.sqrt(max(.0001,a*a-along*along))));
  const bone=(p,y)=>{
    const z=unit(cross(east,y));
    return pose(p,unit(cross(y,z)),y,z);
  };
  const top=sub(mid,start),bottom=sub(end,mid);
  return [bone(start,scale(top,1/a)),bone(mid,scale(bottom,1/b)),bone(mid,unit(plus(unit(top),unit(bottom))))];
}
function dimensions(fit,body) {
  const axis=sub(fit.saddle,fit.seat);
  const offset=scale(axis,max(.06-axis[1],body.size*.68)/axis[1]);
  const bottom=plus(fit.crank,[0,.101-fit.crankLength,.094]);
  const center=plus(fit.hip,offset);
  return {offset,center,leg:hypot(...sub(bottom,center))*1.041};
}
export function solvePose(fit,body,phase) {
  const {center,leg}=dimensions(fit,body);
  // Export.swift samples Cyclist.skeleton at full activity and default effort.
  const load=.5,drive=.55+.45*load,forward=sin(phase),height=cos(phase);
  const push=forward-.16*height,sway=push*drive*.039,bob=cos(phase*2-.38);
  const bike=roll(sway*.46);
  const hips=plus(center,[-.004*push*drive,.0024*bob,.002*drive*forward*height]);
  const pelvis=multiply(multiply(pose(hips),roll(-.48*sway)),yaw(-.66*sway));
  const [,y,z]=sub(plus(fit.grip,[.009,.043,.063]),hips);
  const dx=fit.grip[0]+.009-body.shoulder;
  const upper=.282*body.arm,lower=.272*body.arm;
  const reach=hypot(y,z),spineLength=.498*body.torso,armLength=(upper+lower)*(.959-.058*load);
  const cosine=(spineLength**2+reach**2+dx**2+hips[0]**2-armLength**2)/(2*spineLength*reach);
  const lean=Math.atan2(y,-z)+Math.acos(min(1,max(-1,cosine)))+.006*bob;
  const shoulders=multiply(multiply(pose(hips),roll(-sway)),yaw(.56*sway));
  const spine=multiply(shoulders,pitch(lean-Math.PI/2));
  const head=point(spine,[0,.61*.94*body.torso+.118,.031]);
  const joints=[];
  const set=(i,local)=>{joints[i]=multiply(bike,local);};
  set(1,spine);
  set(11,multiply(multiply(pose(head),yaw(-sway*.44)),pitch(-.116-load*.036-.012*bob)));
  set(22,pelvis);
  const spider=multiply(pose(fit.crank),pitch(-phase));
  for (let i=0;i<2;i++) {
    const s=i===0?1:-1;
    const pedal=point(spider,[fit.pedalOffset*s,fit.crankLength*s,0]);
    const sweep=s*(.154*forward-.061*height),followThrough=.033*(height**2-forward**2);
    const shoe=multiply(pose(pedal),pitch(-.149+sweep+followThrough+.012*drive*s*forward));
    const lift=max(0,s*(.93*height-.37*forward));
    const clearance=.016+.024*body.mass+(.026+.016*drive)*lift**2;
    const [thigh,shin,knee]=hinge(point(pelvis,[s*body.hip,0,0]),point(shoe,[0,.101,.094]),
      leg*.507,leg*.493,[s*clearance,0,-1]);
    set(5+i*3,thigh);set(6+i*3,shin);set(7+i*3,shoe);set(18+i,knee);
    const hand=[s*fit.grip[0],fit.grip[1],fit.grip[2]];
    const flare=.135+.056*load+s*.043*push*drive;
    const [arm,forearm,elbow]=hinge(point(spine,[s*body.shoulder,spineLength,0]),plus(hand,[s*.009,.043,.063]),
      upper,lower,[s*flare,-.5,1]);
    set(12+i*3,arm);set(13+i*3,forearm);set(14+i*3,pose(hand));set(20+i,elbow);
  }
  return joints;
}

export function fitRider(model,fit,measurements) {
  const body=proportions(measurements);
  const {offset,leg}=dimensions(fit,body);
  const legScale=leg/dimensions(fit,proportions({})).leg;
  for (let i=0;i<model.phases;i++) {
    const joints=solvePose(fit,body,i*2*Math.PI/model.phases);
    joints.forEach((m,j)=>model.poses.set(m,(i*32+j)*16));
  }
  const {pelvis,seat,waist,abdomen,chest,depth,thigh,calf,arm,forearm,joint}=anatomy(body);
  const bytes=model.vertices,a=new Float32Array(bytes.buffer,bytes.byteOffset,bytes.byteLength/4);
  for (let i=0;i<a.length;i+=5) {
    const j=bytes[i*4+19]-4,x=a[i],y=a[i+1],z=a[i+2];
    let w=1,h=1,d=1;
    if (j===0 && y>fit.seat[1] && Math.abs(z-fit.saddle[2])<.22 && Math.abs(x)<.14) {
      // The clamp moves with the saddle. The lower post stays fixed.
      const t=min(1,(y-fit.seat[1])/max(.01,fit.saddle[1]-.045-fit.seat[1]));
      a[i+1]+=offset[1]*t; a[i+2]+=offset[2]*t;
      continue;
    }
    if (j===1) {
      const t=min(1,max(0,(y-.2)/.22));
      w=waist+(chest-waist)*t; d=abdomen+(depth-abdomen)*t; h=body.torso;
    } else if (j===22) {
      w=pelvis;d=seat;
    } else if ([5,6,8,9].includes(j)) {
      w=d=j===5||j===8 ? thigh : calf; h=legScale;
    } else if ([12,13,15,16].includes(j)) {
      w=d=j===12||j===15 ? arm : forearm; h=body.arm;
    } else if (j>=18 && j<=21) w=d=joint;
    else continue;
    a[i]*=w; a[i+1]*=h; a[i+2]*=d;
    const normal=new Int8Array(bytes.buffer,bytes.byteOffset+i*4+16,3);
    const len=hypot(normal[0]/w,normal[1]/h,normal[2]/d);
    if (len) {
      normal[0]=Math.round(127*normal[0]/w/len);
      normal[1]=Math.round(127*normal[1]/h/len);
      normal[2]=Math.round(127*normal[2]/d/len);
    }
  }
  return model;
}

// The stock mesh already includes the chosen build. The area calculation
// additionally needs its absolute dimensions for comparison with regular.
function anatomy({size,mass:m,softness:f,muscle:l},{physique,build}={}) {
  const b=({Slim:-.13,Athletic:.04,Stocky:.09,Strong:.17})[physique]??
    (build==="lean"?-.13:build==="broad"?.13:0);
  const belt=physique==="Stocky"?.18:physique==="Athletic"?-.08:b*.68;
  const s=size*.46,v=max(0,.65*m+.35*f);
  return {
    pelvis:1+s+.44*b+.098*m+.046*f+.099*v,seat:1+.46*s+.26*b+.077*m+.038*f+.08*v,
    waist:max(.78,1+s+belt+.167*m+.113*f+.119*v),
    abdomen:max(.79,1+s+.82*belt+.193*m+.169*f+.157*v),
    chest:1+s+.78*b+.072*m+.044*l+.042*v,depth:1+s+.61*b+.113*m+.046*l+.071*v,
    thigh:max(.79,1+s+.56*b+.115*m+.068*l+.1*v),calf:max(.78,1+s+.45*b+.074*m+.075*l+.058*v),
    arm:max(.75,1+s+.68*b+.094*m+.118*l+.091*v),forearm:max(.79,1+s+.48*b+.062*m+.093*l+.079*v),
    joint:1+.68*s+.24*b+.041*m
  };
}

// RiderAerodynamics.swift and RoadPhysics.swift. Only the rider portion
// changes with stature, body composition, tailoring and posture.
export function riderDrag({height,weight,fat},styles,position,flatBar=false,preset="virtualRacing") {
  const flat=styles.bars ? styles.bars==="Flat" : flatBar;
  const automatic=styles.bars==="TT extensions"?"Aero":flat?"Upright":"Hoods";
  const [reference,angle]=({Upright:[.40,65],Hoods:[.32,40],Drops:[.29,27],Aero:[.25,12]})[
    !position || position==="auto"?automatic:position];
  const radians=angle*Math.PI/180;
  function silhouette(body,kit) {
    const a=anatomy(body,kit);
    const hips=.33*a.pelvis,waist=.276*a.waist,chest=.352*a.chest;
    const shoulders=2*body.shoulder+.065*(a.chest+a.arm);
    const bands=.12*hips+.20*waist+.15*chest+.08*shoulders;
    const end=Math.PI/8*(.111*a.abdomen+.118*a.depth)*(waist+chest);
    return .038+bands*body.torso*sin(radians)+end*cos(radians)+
      2*body.arm*(.018*a.arm+.011*a.forearm)+2*(1+body.size)*(.036*a.thigh+.032*a.calf);
  }
  const size=(weight/75)**.425*(height/178)**.725;
  const ratio=silhouette(proportions({height,weight,fat}),styles)/silhouette(proportions({height,weight}));
  const scale=min(1.85,max(.55,size*ratio));
  return (reference-.04)*(preset==="virtualRacing"?Math.sqrt(scale):scale);
}
