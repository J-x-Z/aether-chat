"use strict";
// Visualize the state vector computed by src/sky.aeth. Its 64 probabilities
// weight light, relative phases drive trajectories, and six reduced Bloch
// vectors deform the orbits. This is an artistic projection, not a measurement.
(() => {
    const canvas=$("sky"), ctx=canvas.getContext("2d",{alpha:true});
    const dark=matchMedia("(prefers-color-scheme: dark)");
    const reduced=matchMedia("(prefers-reduced-motion: reduce)");
    const pi=Math.PI, tau=pi*2, {sin,cos,sqrt,abs,min,max,exp}=Math;
    const clamp=(x,a=0,b=1)=>max(a,min(b,x));
    let width=0, height=0, ratio=1, cx=0, cy=0, radius=0, chat=false;
    let time=0, lastDraw=0, lastTick=0, frameID=0, moving=!reduced.matches, ready=false;
    let from=null, to=null, requested=-1, waiting=false;
    const psi=new Float64Array(128), probability=new Float64Array(64);
    const bloch=Array.from({length:6},()=>new Float64Array(3));
    const knots=Array.from({length:64},(_,i)=>({i,phase:0,power:0}));
    let seed=102293;
    const rand=()=>((seed=Math.imul(1664525,seed)+1013904223>>>0)/4294967296);
    const stars=Array.from({length:600},()=>[rand(),rand(),rand(),rand()*tau]);
    const dust=Array.from({length:950},()=>[rand(),rand()+rand()+rand()-1.5,rand(),rand()*tau]);
    const colors=["117,158,255","162,142,255","118,203,255","218,160,255","151,177,255","178,164,255"];
    function sprite(rgb) {
        const img=document.createElement("canvas"); img.width=img.height=96;
        const p=img.getContext("2d"),g=p.createRadialGradient(48,48,0,48,48,48);
        for (const [stop,a] of [[0,1],[.06,.86],[.15,.55],[.37,.22],[.68,.065],[1,0]]) {
            g.addColorStop(stop,"rgba("+rgb+","+a+")");
        }
        p.fillStyle=g;p.fillRect(0,0,96,96);return img;
    }
    const glows=colors.map(sprite);
    function glow(index,x,y,r,strength) {
        ctx.globalAlpha=clamp(strength);
        ctx.drawImage(glows[index],x-r,y-r,2*r,2*r);
    }
    function point(x,y,r) {
        ctx.beginPath();ctx.arc(x,y,r,0,tau);ctx.fill();
    }
    function star(x,y,r,alpha) {
        ctx.globalAlpha=alpha;
        ctx.fillStyle="#e5edff";
        ctx.beginPath();
        ctx.moveTo(x-r*1.2,y);ctx.quadraticCurveTo(x,y-.12*r,x,y-r*1.5);
        ctx.quadraticCurveTo(x,y-.12*r,x+r*1.2,y);ctx.quadraticCurveTo(x,y+.12*r,x,y+r*1.5);
        ctx.quadraticCurveTo(x,y+.12*r,x-r*1.2,y);ctx.fill();
    }
    function interpolate() {
        const a=from.data, b=to.data;
        const mix=clamp((time-from.at)/max(.001,to.at-from.at));
        let norm=0;
        for(let i=0;i<128;i++) {
            const v=a[i]+(b[i]-a[i])*mix;
            psi[i]=v; norm+=v*v;
        }
        const s=1/sqrt(max(norm,1e-12));
        for (let i=0;i<128;i++) psi[i]*=s;
        for(let i=0;i<64;i++) {
            const x=psi[2*i], y=psi[2*i+1];
            probability[i]=x*x+y*y;
            knots[i].phase=Math.atan2(y,x);
            knots[i].power=clamp(sqrt(probability[i])*3.75);
        }
        for(let q=0;q<6;q++) {
            const bit=1<<q; let x=0,y=0,z=0;
            for(let i=0;i<64;i++) if(!(i&bit)) {
                const j=i|bit;
                const a=psi[i*2],b=psi[i*2+1],c=psi[j*2],d=psi[j*2+1];
                x+=2*(a*c+b*d);y+=2*(a*d-b*c);z+=probability[i]-probability[j];
            }
            bloch[q][0]=x; bloch[q][1]=y; bloch[q][2]=z;
        }
    }
    function field() {
        ctx.globalCompositeOperation="lighter";
        const n=min(600,Math.round(width*height/1800));
        for (let i=0;i<n;i++) {
            const [a,b,m,ph]=stars[i], k=knots[i&63];
            const x=a*width+2*sin(time*.1+ph),y=b*height+1.5*cos(time*.12+ph);
            const f=clamp(1.2-abs(y-cy)/max(100,radius*4.8),.18,1);
            const opacity=(.15+.43*m+.19*k.power)*(.81+.19*sin(.8*time+ph))*f;
            if(m>.971 && !chat) {
                glow(i%6,x,y,8,opacity*.46);star(x,y,1.8+2*k.power,opacity);
            } else {
                ctx.fillStyle=i%2?"#d7ddff":"#94aeff";
                ctx.globalAlpha=opacity;
                const r=.4+m*m;
                ctx.fillRect(x,y,r,r);
            }
        }
    }
    // Sixty-four phase-shifted paths cross the whole viewport. Each group
    // of eight is driven by a different coherent subset of the register.
    function ribbons() {
        const span=width*.5;
        const r=radius;
        const wave=ctx.createLinearGradient(0,0,width,0);
        wave.addColorStop(0,"#614ee3");wave.addColorStop(.22,"#4892ff");
        wave.addColorStop(.44,"#a3dbff");wave.addColorStop(.6,"#afa0ff");
        wave.addColorStop(.8,"#9465fd");wave.addColorStop(1,"#5364ef");
        ctx.strokeStyle=wave;
        const cy0=chat?height*.8:cy;
        function yAt(u,v,g) {
            const a=time*.19+g*1.54;
            const twist=sin(u*4.7-a*.6+g)*.42+sin(u*6.2+a)*.13;
            return cy0+r*(.12+twist+(v-.5)*(.26+.55*sin(u*4.5+g*2+a*.4))
                +.17*sin(u*4.3+v*2+g+time*.25)+g*.13)*(.3+.76*min(1,abs(u)*2.6));
        }
        for(let i=0;i<64;i++) {
            const g=i>>5, v=(i%32)/31, k=knots[i^(i>>1)];
            const amp=psi[k.i*2]*.24;
            ctx.globalAlpha=.028+.118*k.power*k.power;
            ctx.lineWidth=.45+.48*k.power;
            ctx.beginPath();
            for(let j=0;j<=100;j++) {
                const u=(j-50)*.02;
                const y=yAt(u,v,g) + r*amp*sin(u*7+g);
                if(j===0)ctx.moveTo(0,y);else ctx.lineTo((u+1)*span,y);
            }
            ctx.stroke();
        }
        ctx.fillStyle="#a2acff";
        for (let i=0;i<dust.length;i++) {
            const [a,offset,m,ph]=dust[i], g=i&1, k=knots[i%64];
            const u=((a+time*.006*(g?-1:1)+100)%1)*2-1;
            const y=yAt(u,.5+offset*.36,g)+r*(offset*m*m*.69+sin(ph+time*.29)*.06);
            ctx.globalAlpha=(.09+.5*m)*(.28+k.power*.79);
            const w=.5+1.25*m*m;
            ctx.fillRect((u+1)*span,y,w,w);
        }
    }
    // Perspective projection of six evolving rings. The complex amplitudes
    // distribute the bright nodes around them; Z controls apparent depth.
    function orbitals() {
        const r=radius, t=time;
        const ring=[];
        glow(0,cx-r*.43,cy-r*.13,r*1.75,.36);
        glow(1,cx+r*.4,cy+r*.12,r*1.72,.37);
        glow(2,cx,cy,r*.82,.27);
        for(let q=0;q<6;q++) {
            const [bx,by,bz]=bloch[q], angle=q*pi/6+.16*sin(.18*t)+.62*bx+.12;
            const ca=cos(angle),sa=sin(angle);
            const tilt=.42+.18*cos(q*1.71+.13*t)+.32*by;
            const depth=sqrt(max(.05,1-tilt*tilt));
            const scale=r*(.94+.09*sin(q*1.23+.16*t)+.16*bz);
            const spin=q*1.7+t*.27;
            function project(a,off) {
                const co=cos(a),si=sin(a),z=si*depth;
                const rad=scale*(1+.065*sin(3*a+spin)+off*.029)*(1+.1*z);
                const x=co*rad, y=(si*tilt+.04*sin(2*a+spin+off*.26))*rad;
                return [cx+ca*x-sa*y,cy+sa*x+ca*y,z];
            }
            ring.push(project);
            for(let line=-3;line<=3;line++) {
                ctx.strokeStyle="rgb("+colors[q]+")";
                ctx.globalAlpha=(line===0?.58:.16/(1+.5*abs(line)))*(1+.35*bz);
                ctx.lineWidth=line===0?.98:.58;
                ctx.beginPath();
                for(let j=0;j<=100;j++) {
                    const [x,y]=project(j*tau*.01,line);
                    if(j===0)ctx.moveTo(x,y);else ctx.lineTo(x,y);
                }
                ctx.closePath();ctx.stroke();
            }
            ctx.fillStyle="rgb("+colors[q]+")";
            for(let j=0;j<108;j++) {
                const f=j/108, a=tau*f+t*.09+q;
                const [x,y,z]=project(a,3.7*cos(j*13.19+q));
                ctx.globalAlpha=.15+.25*(z+1)*.5;
                const size=.6+.8*stars[j][2];
                ctx.fillRect(x,y,size,size);
            }
        }
        for(let i=0;i<64;i++) {
            const k=knots[i],q=i%6;
            const theta=i*2.39996323 + k.phase + time*(.11+.019*q);
            const [x,y,z]=ring[q](theta,0);
            const power=k.power*(.76+.24*z);
            const a=.18+.82*power;
            glow(q,x,y,4+12*power,a*.87);
            ctx.fillStyle="#f5f9ff";ctx.globalAlpha=a;
            point(x,y,.43+1.18*power);
            if(power>.72)star(x,y,4.3*power,clamp((power-.72)*3));
        }
        glow(1,cx,cy,r*.46,.98);glow(2,cx,cy,r*.21,.96);
        star(cx,cy,r*.115,.9);
    }
    // White mode: eight bands of the six-qubit QFT form the complex
    // envelope of three interleaved wavefronts. The front-to-back coordinate
    // twists into the plane of the screen. Each bright bead follows one bin.
    const bands=new Float64Array(16), powers=new Float64Array(8);
    const samples=156;
    const X=new Float64Array(samples+1), Y=new Float64Array(samples+1);
    const dx=new Float64Array(samples+1), dy=new Float64Array(samples+1);
    const bend=new Float64Array(samples+1), depth=new Float64Array(samples+1);
    const inks=[
        ["#3673da","#64c6f6","#457de8","#6d6bf0","#ab81f2","#6f90ea"],
        ["#6f81f7","#73affb","#42a8ef","#4c77e6","#8f78ee","#a979e6"],
        ["#4086d9","#319ed9","#4182f6","#5960e8","#9569db","#738cea"]
    ];
    function whiteWaves() {
        const r=radius, t=time*tau/96;
        const y0=chat?height*.82:cy-1;
        const count=chat?24:64;
        ctx.save();
        ctx.globalCompositeOperation="source-over";
        ctx.lineJoin="round";ctx.lineCap="round";
        bands.fill(0);powers.fill(0);
        for(let i=0;i<64;i++) {
            const group=i>>3, sign=(i&1)?-1:1;
            bands[2*group]+=psi[2*i]*sign;
            bands[2*group+1]+=psi[2*i+1]*sign;
            powers[group]+=probability[i];
        }
        const mid=.465+.03*sin(2*t)+.027*bands[4];
        const lift=.15*bands[1]+.08*bloch[1][1], roll=.18*bands[6];
        const bell=x=>exp(-x*x);
        for(let layer=0;layer<3;layer++) {
            const shift=layer-1, grad=ctx.createLinearGradient(0,0,width,0);
            const weights=[.28,.92,1,1,.91,.28];
            for(let j=0;j<6;j++) {
                const ink=inks[layer][j];
                grad.addColorStop([0,.19,.4,.59,.79,1][j],ink+Math.round(weights[j]*255).toString(16).padStart(2,"0"));
            }
            // One phase profile per sheet. The complex sum remains continuous
            // through phase wraps and the low-pass weights keep strokes smooth.
            for(let j=0;j<=samples;j++) {
                const u=j/samples, x=u+shift*.04;
                let field=0, quadrature=0;
                for(let m=0;m<8;m++) {
                    const a=tau*(m+1)*x-(m+2)*t+shift*1.17;
                    const c=cos(a),s=sin(a),w=1/(1+.18*m*m);
                    field+=w*(bands[2*m]*c-bands[2*m+1]*s);
                    quadrature+=w*(bands[2*m]*s+bands[2*m+1]*c);
                }
                const env=.48+.56*sin(u*pi);
                const crest=bell((x-mid+.018*cos(4*t+layer))/.119);
                const valley=bell((x-.62-.03*cos(3*t))/.11);
                const left=bell((x-.19+.03*sin(2*t))/.109);
                const right=bell((x-.803+.021*sin(4*t))/.11);
                const h=.075*sin(4*t+u*13+shift)+.06*cos(6*t+u*7);
                const swell=layer===0 ? -.46*left+.37*crest-.53*valley+.32*right-.08 :
                            layer===1 ? .33*left-(.69+lift)*crest+.37*valley-.34*right+.055 :
                                        .10-.34*left-.23*crest+(.36+roll)*valley-.56*right;
                const tilt=x*tau*(1.55+shift*.11)-3*t+layer*1.38+field*.71;
                const fan=(.43+.27*crest+.14*valley)*env*(.93+.19*bloch[layer+1][2]);
                X[j]=u*width; Y[j]=y0+r*env*(swell+h+.29*field);
                dx[j]=r*fan*.76*cos(tilt);
                dy[j]=r*fan*(.83*sin(tilt)+.23*quadrature);
                bend[j]=r*env*(.23*cos(tilt*1.06+.7*layer)+.095*field);
                depth[j]=r*env*.11*sin(tilt*1.7+3*t);
            }
            ctx.strokeStyle=grad;
            const path=(v,off=0)=>{
                const vv=v*v, cubic=v*(1-vv);
                ctx.beginPath();
                for(let j=0;j<=samples;j++) {
                    const x=X[j]+dx[j]*v;
                    const y=Y[j]+dy[j]*v+bend[j]*(vv-.39)+depth[j]*cubic+off;
                    if(j===0)ctx.moveTo(x,y);else ctx.lineTo(x,y);
                }
            };
            // Soft translucent fabric under fine, individually weighted lines.
            for(let k=0;k<11;k++) {
                const v=(k-5)*.196;
                ctx.lineWidth=r*(.16-.07*abs(v));
                ctx.globalAlpha=(layer===1?.043:.026)*(1.1-.44*abs(v));
                path(v);ctx.stroke();
            }
            for(let k=0;k<count;k++) {
                const idx=(k+layer*19)%64, v=(k/(count-1)-.5)*2;
                const strength=knots[idx].power, edge=(k===0||k===count-1);
                ctx.lineWidth=edge?.93:.44+.37*strength;
                ctx.globalAlpha=(edge?.55:.092+.155*strength+.085*powers[idx>>3])*(layer===1?1:.74);
                path(v);ctx.stroke();
            }
            for(const v of [-.74,.62]) {
                ctx.strokeStyle="#fff";ctx.lineWidth=.85;ctx.globalAlpha=.65;
                path(v);ctx.stroke();
            }
            if(chat) continue;
            for(let i=layer;i<64;i+=3) {
                const k=knots[i], m=k.power;
                const u=(i*.618033989+time*.006+layer*.3+psi[i*2]*.115+2)%1;
                const j=Math.round(u*samples);
                const v=.83*sin(i*9.09+2*t)+psi[2*i+1];
                const x=X[j]+dx[j]*v, y=Y[j]+dy[j]*v+bend[j]*(v*v-.39)+depth[j]*v*(1-v*v);
                ctx.fillStyle="#fff";ctx.globalAlpha=.83;
                point(x,y,.68+2.1*m);
                ctx.fillStyle=grad;ctx.globalAlpha=.85;
                point(x,y,.35+1.48*m);
            }
            ctx.fillStyle=grad;
            for(let i=layer;i<dust.length;i+=3) {
                const [a,b,m,angle]=dust[i],k=knots[i&63];
                const u=(a+.033*sin(angle+2*t)+2)%1;
                const j=Math.round(u*samples),v=sin(3*t+angle);
                const x=X[j]+dx[j]*v;
                const y=Y[j]+dy[j]*v+bend[j]*(v*v-.39)+r*(.91*b+.12*cos(angle+3*t));
                const size=.48+1.55*m*m;
                ctx.globalAlpha=(.17+.39*m)*(.46+k.power*.68)*clamp(1.35-abs((y-y0)/r));
                ctx.fillRect(x,y,size,size);
            }
        }
        ctx.restore();
    }
    function measure() {
        const box=$("main").getBoundingClientRect(), art=$("art").getBoundingClientRect();
        width=box.width;height=box.height;
        ratio=min(devicePixelRatio,2,2000/width);
        canvas.width=Math.max(1,Math.round(width*ratio));
        canvas.height=Math.max(1,Math.round(height*ratio));
        ctx.setTransform(ratio,0,0,ratio,0,0);
        chat=!!selected();
        cx=width*.5;cy=chat?height*.32:art.y-box.y+art.height*.48;
        radius=chat?90:min(88,art.height*.51,width*.159);
    }
    function paint() {
        if(!from || !to || width<1) return;
        interpolate();
        ctx.clearRect(0,0,width,height);
        if(!dark.matches) { if(radius>14) whiteWaves(); return; }
        field();
        if (chat) {
            // Keep the reading column quiet. Only the outer edges are lit.
            const r=min(width,height)*.5;
            glow(0,-r*.15,height*.3,r,.37);glow(1,width+r*.08,height*.76,r,.4);
        } else if(radius>14) {
            const r=radius;
            glow(0,cx-width*.29,cy+.18*r,r*2.2,.145);
            glow(1,cx+width*.31,cy+.18*r,r*2.4,.17);
            ribbons();orbitals();
        }
        ctx.globalAlpha=1;ctx.globalCompositeOperation="source-over";
    }
    function request(at) {
        if(waiting) return;
        waiting=true;requested=at;
        post("sky",{at,style:dark.matches?"night":"wave"});
    }
    window.quantumFrame=event=>{
        if (event.at!==requested || event.style!==(dark.matches?"night":"wave")) return;
        waiting=false;
        const raw=atob(event.data), bytes=Uint8Array.from(raw,c=>c.charCodeAt(0));
        if(bytes.length!==512) return;
        from=to||{at:event.at,data:new Float32Array(bytes.buffer)};
        to={at:event.at,data:new Float32Array(bytes.buffer)};
        if (!ready) { ready=true;paint(); }
        if (time>=to.at && moving && !document.hidden) request(time+.25);
    };
    function tick(stamp) {
        if(!moving||document.hidden) {frameID=0;return;}
        if(lastTick) time+=min(.08,(stamp-lastTick)*.001);
        lastTick=stamp;
        if (stamp-lastDraw>=(chat?125:32)) {
            lastDraw=stamp;
            if(!to||time>=to.at) request(time+(chat?.75:.25));
            paint();
        }
        frameID=requestAnimationFrame(tick);
    }
    function refresh() {
        cancelAnimationFrame(frameID); frameID=lastTick=0;
        $("motion").setAttribute("aria-pressed",String(moving));
        $("motion").title=(moving?"暂停":"播放")+"量子背景 · AetherLang 本地模拟 6 量子比特";
        if(document.hidden) return;
        measure(); if(!to)request(time); else paint();
        if (moving) frameID=requestAnimationFrame(tick);
    }
    $("motion").onclick=()=>{moving=!moving;refresh();};
    reduced.addEventListener("change",()=>{moving=!reduced.matches;refresh();});
    dark.addEventListener("change",()=>{
        from=to=null;ready=waiting=false;requested=-1;
        refresh();
    });
    document.addEventListener("visibilitychange",refresh);
    const observer=new ResizeObserver(refresh);
    observer.observe($("main"));observer.observe($("art"));observer.observe($("compose"));
    new MutationObserver(refresh).observe($("layout"),{attributeFilter:["class"]});
    refresh();
})();
