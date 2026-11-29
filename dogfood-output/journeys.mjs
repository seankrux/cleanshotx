import { chromium } from "@playwright/test";
const out = "dogfood-output/screenshots/";
const log = (...a) => console.log(...a);
const b = await chromium.launch({ args: ["--use-fake-ui-for-media-stream","--use-fake-device-for-media-stream","--auto-select-desktop-capture-source=Entire screen"] });
const ctx = await b.newContext({ viewport: { width: 1280, height: 800 }, acceptDownloads: true, permissions: ["clipboard-read","clipboard-write"] });
const p = await ctx.newPage();
const errs = []; p.on("pageerror", e => errs.push(e.message)); p.on("console", m => m.type()==="error" && errs.push(m.text()));
await p.goto("http://127.0.0.1:4173/");
const png = async (w,h,color="#3366cc") => p.evaluate(async ([w,h,color]) => { const c=document.createElement("canvas"); c.width=w;c.height=h; const g=c.getContext("2d"); g.fillStyle=color; g.fillRect(0,0,w,h); g.fillStyle="#fff"; g.font="40px sans-serif"; g.fillText("sample",20,60); const u=c.toDataURL(); return u.split(",")[1]; }, [w,h,color]);
const file = async (w,h,c) => ({ name: "s.png", mimeType: "image/png", buffer: Buffer.from(await png(w,h,c), "base64") });
const drag = async (a,c) => { const bb = await p.locator("#canvas").boundingBox(); await p.mouse.move(bb.x+bb.width*a[0], bb.y+bb.height*a[1]); await p.mouse.down(); await p.mouse.move(bb.x+bb.width*c[0], bb.y+bb.height*c[1], {steps:8}); await p.mouse.up(); };
const shapes = () => p.evaluate(() => window.snapmark.doc?.shapes.length ?? null);

// J-KB: keyboard-only reachability from page load
const stops = [];
for (let i=0;i<25;i++){ await p.keyboard.press("Tab"); stops.push(await p.evaluate(()=>{const e=document.activeElement; return (e.id||e.dataset.tool||e.textContent.trim()||e.type||e.tagName).slice(0,14);})); }
log("TAB STOPS:", stops.join(" | "));
log("OPEN focusable:", stops.includes("file"), "color accessible name:", await p.evaluate(()=>document.querySelector("#color").labels[0]?.textContent.trim()));

// J-OPEN via file chooser
const [fc] = await Promise.all([p.waitForEvent("filechooser"), p.click("#open")]);
await fc.setFiles(await file(800,500));
await p.waitForSelector("#canvas:not([hidden])"); log("OPEN: canvas visible", await p.evaluate(()=>[canvas.width,canvas.height]));
// re-open same file again (input change event)
const [fc2] = await Promise.all([p.waitForEvent("filechooser"), p.click("#open")]);
await fc2.setFiles(await file(800,500)); await p.waitForTimeout(300);

// J-ANNOTATE
await p.click('[data-tool="arrow"]'); await drag([.2,.2],[.6,.6]);
await p.click('[data-tool="rect"]'); await drag([.1,.1],[.4,.4]);
log("ANNOTATE shapes:", await shapes());
// Text prompt cancel
await p.click('[data-tool="text"]'); p.once("dialog", d=>d.dismiss()); await drag([.5,.5],[.5,.5]); log("TEXT cancel shapes:", await shapes());
// Step numbering after undo
await p.click('[data-tool="step"]'); await drag([.3,.8],[.3,.8]); await drag([.4,.8],[.4,.8]);
await p.keyboard.press("Control+z"); await drag([.5,.8],[.5,.8]);
log("STEP numbers:", await p.evaluate(()=>window.snapmark.doc.shapes.filter(s=>s.type==="step").map(s=>s.n)));
// Escape cancels in-progress drag?
await p.click('[data-tool="rect"]'); { const bb=await p.locator("#canvas").boundingBox(); await p.mouse.move(bb.x+50,bb.y+50); await p.mouse.down(); await p.mouse.move(bb.x+200,bb.y+200,{steps:4}); await p.keyboard.press("Escape"); await p.mouse.up(); }
log("ESC during drag -> shapes:", await shapes(), "(5 = rect still committed)");
await p.screenshot({ path: out+"after-j3-annotated.png" });

// Drawing outside canvas edge
await p.click('[data-tool="line"]'); { const bb=await p.locator("#canvas").boundingBox(); await p.mouse.move(bb.x+bb.width-20,bb.y+30); await p.mouse.down(); await p.mouse.move(bb.x+bb.width+200,bb.y+30,{steps:4}); await p.mouse.up(); }
log("LINE past edge x2:", await p.evaluate(()=>{const s=window.snapmark.doc.shapes.at(-1); return [s.x2, canvas.width];}));

// J-CROP + undo
await p.click('[data-tool="crop"]'); await drag([.1,.1],[.5,.5]); const cropped = await p.evaluate(()=>[canvas.width,canvas.height]);
await p.keyboard.press("Control+z"); log("CROP:", cropped, "undo->", await p.evaluate(()=>[canvas.width,canvas.height]), "shapes restored:", await shapes());

// J-SAVE
const [dl] = await Promise.all([p.waitForEvent("download"), p.click("#save")]); const path = await dl.path();
const { statSync } = await import("node:fs"); log("SAVE:", dl.suggestedFilename(), statSync(path).size, "bytes");
// J-COPY
await p.click("#copy"); await p.waitForTimeout(400);
log("COPY toast:", await p.textContent("#toast"), "clipboard types:", await p.evaluate(async()=>{try{const it=await navigator.clipboard.read(); return it.flatMap(i=>i.types).join(",");}catch(e){return "ERR "+e.message}}));

// J-REPLACE: opening a new image with unsaved edits
const before = await shapes();
const [fc3] = await Promise.all([p.waitForEvent("filechooser"), p.click("#open")]); let confirmShown=false; p.once("dialog", d=>{confirmShown=true; d.dismiss();});
await fc3.setFiles(await file(600,400,"#cc3333")); await p.waitForTimeout(400);
log("REPLACE: shapes before", before, "after", await shapes(), "confirm shown", confirmShown, "undo disabled", await p.isDisabled("#undo"));

// J-PASTE
await p.evaluate(async()=>{const c=document.createElement("canvas");c.width=320;c.height=200;c.getContext("2d").fillRect(0,0,320,200);const blob=await new Promise(r=>c.toBlob(r));const dt=new DataTransfer();dt.items.add(new File([blob],"p.png",{type:"image/png"}));window.dispatchEvent(new ClipboardEvent("paste",{clipboardData:dt}));});
await p.waitForTimeout(400); log("PASTE size:", await p.evaluate(()=>[canvas.width,canvas.height]));
// J-DROP
await p.evaluate(async()=>{const c=document.createElement("canvas");c.width=250;c.height=150;c.getContext("2d").fillRect(0,0,250,150);const blob=await new Promise(r=>c.toBlob(r));const dt=new DataTransfer();dt.items.add(new File([blob],"d.png",{type:"image/png"}));const st=document.querySelector("#stage");st.dispatchEvent(new DragEvent("dragover",{dataTransfer:dt,bubbles:true,cancelable:true}));st.dispatchEvent(new DragEvent("drop",{dataTransfer:dt,bubbles:true,cancelable:true}));});
await p.waitForTimeout(400); log("DROP size:", await p.evaluate(()=>[canvas.width,canvas.height]), "drag class left:", await p.evaluate(()=>stage.className));
// Non-image drop / corrupt file
const [fc4] = await Promise.all([p.waitForEvent("filechooser"), p.click("#open")]);
await fc4.setFiles({ name: "bad.png", mimeType: "image/png", buffer: Buffer.from("not an image") }); await p.waitForTimeout(500);
log("CORRUPT file: toast=", JSON.stringify(await p.textContent("#toast")), "errors:", errs.slice(-1));

// J-CAPTURE
await p.click("#capture"); await p.waitForTimeout(1500); log("CAPTURE size:", await p.evaluate(()=>[canvas.width,canvas.height]));
// stray 'c' key while canvas focused triggers capture
// PERF: large image drag
const [fc5] = await Promise.all([p.waitForEvent("filechooser"), p.click("#open")]); await fc5.setFiles(await file(5120,2880)); await p.waitForTimeout(800);
await p.click('[data-tool="pen"]');
const t0 = Date.now(); await drag([.1,.1],[.9,.9]); const ms = Date.now()-t0;
const perMove = await p.evaluate(()=>{const t=performance.now(); for(let i=0;i<5;i++){canvas.dispatchEvent(new PointerEvent("pointermove",{clientX:300+i,clientY:300}));} return (performance.now()-t)/5;});
log("PERF 5K pen drag 16 moves:", ms, "ms; per pointermove (no draft):", perMove.toFixed(1));
await p.click('[data-tool="pen"]'); { const bb=await p.locator("#canvas").boundingBox(); await p.mouse.move(bb.x+100,bb.y+100); await p.mouse.down();
 const pm = await p.evaluate(async()=>{const r=canvas.getBoundingClientRect(); const t=performance.now(); for(let i=0;i<10;i++) canvas.dispatchEvent(new PointerEvent("pointermove",{clientX:r.left+120+i*5,clientY:r.top+120,bubbles:true})); return (performance.now()-t)/10;}); await p.mouse.up(); log("PERF 5K per pointermove while drawing:", pm.toFixed(1),"ms (16ms = 60fps budget)"); }

// J-MOBILE
const m = await b.newPage({ viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true });
await m.goto("http://127.0.0.1:4173/");
log("MOBILE horiz overflow:", await m.evaluate(()=>document.documentElement.scrollWidth - innerWidth));
await m.evaluate(async()=>{const c=document.createElement("canvas");c.width=1200;c.height=800;c.getContext("2d").fillRect(0,0,1200,800);await window.snapmark.loadBitmap(await new Promise(r=>c.toBlob(r)));});
const cb = await m.locator("#canvas").boundingBox(); log("MOBILE canvas box:", cb.width.toFixed(0), "x", cb.height.toFixed(0), "toolbar height:", (await m.locator(".bar").boundingBox()).height);
await m.tap('[data-tool="step"]'); await m.touchscreen.tap(cb.x+cb.width/2, cb.y+cb.height/2); await m.waitForTimeout(200);
log("MOBILE tap step shapes:", await m.evaluate(()=>window.snapmark.doc.shapes.length));
await m.screenshot({ path: out+"after-j9-mobile.png" });

// J-DARK
const d = await b.newPage({ colorScheme: "dark" }); await d.goto("http://127.0.0.1:4173/"); await d.screenshot({ path: out+"after-j10-dark.png" });
log("DARK body bg:", await d.evaluate(()=>getComputedStyle(document.body).backgroundColor), "pressed btn contrast colors:", await d.evaluate(()=>{const s=getComputedStyle(document.querySelector('[aria-pressed=true]')); return s.color+" on "+s.backgroundColor;}));

// J-OFFLINE
await p.goto("http://127.0.0.1:4173/"); await p.evaluate(()=>navigator.serviceWorker.ready); await ctx.setOffline(true); await p.reload(); log("OFFLINE reload title:", await p.textContent(".brand")); await ctx.setOffline(false);
log("PAGE ERRORS:", errs);
await b.close();
