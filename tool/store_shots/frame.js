// frame.js SHOTS_DIR OUT_DIR : title each screen of sets.json; writes PNG without alpha
const {chromium}=require('playwright'),fs=require('fs'),path=require('path');
const [,,SRC,OUT]=process.argv, sets=JSON.parse(fs.readFileSync(path.join(__dirname,'sets.json')));
const font=f=>'data:font/ttf;base64,'+fs.readFileSync(f).toString('base64');
(async()=>{const b=await chromium.launch();
for(const [name,s] of Object.entries(sets)){ if(process.env.ONLY&&process.env.ONLY!==name)continue;
 const p=await b.newPage({viewport:{width:s.w,height:s.h}}); fs.mkdirSync(path.join(OUT,name),{recursive:true});
 let i=0; for(const c of s.pictures){i++;
  const img='data:image/png;base64,'+fs.readFileSync(path.join(SRC,s.dir,c.shot+'.png')).toString('base64');
  await p.setContent(`<style>@font-face{font-family:I;src:url(${font(process.env.FONT)})}
  *{margin:0;box-sizing:border-box}body{width:${s.w}px;height:${s.h}px;background:#0b0e13;overflow:hidden;font-family:I;color:#f4f5f7;text-align:center}
  .glow{position:absolute;left:0;right:0;top:0;height:${s.head*2}px;background:radial-gradient(ellipse 70% 100% at 50% 0,#3a1f08,#0b0e1300)}
  .head{position:relative;height:${s.head}px;display:flex;flex-direction:column;justify-content:center;gap:${s.size*.28}px}
  h1{font-size:${s.size}px;line-height:1.1;font-weight:750;letter-spacing:-.025em;text-wrap:balance;padding:0 ${s.w*.04}px}
  h2{font-size:${s.size*.44}px;font-weight:500;color:#ff7a00}
  .dev{position:absolute;left:50%;transform:translateX(-50%);top:${s.head}px;width:${s.sw+s.edge*2}px;border:${s.edge}px solid #2a303a;border-radius:${s.r}px;overflow:hidden;background:#0b0e13}
  .dev img{display:block;width:${s.sw}px;margin-top:-${(c.crop||0)*s.sw/s.cssw}px}</style>
  <div class=glow></div><div class=head><h1>${c.title}</h1>${c.sub?`<h2>${c.sub}</h2>`:''}</div><div class=dev><img src="${img}"></div>`);
  await p.evaluate(()=>document.fonts.ready); await p.waitForTimeout(150);
  await p.screenshot({path:path.join(OUT,name,`${String(i).padStart(2,'0')}-${c.name}.png`)});
 } await p.close();}
await b.close();})();
