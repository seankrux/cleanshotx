import { chromium } from "@playwright/test";
const b = await chromium.launch(); const p = await b.newPage();
await p.goto("http://127.0.0.1:4173/");
const r = await p.evaluate(() => Promise.race([navigator.mediaDevices.getDisplayMedia({video:true}).then(()=>"resolved",e=>"rejected "+e.name), new Promise(r=>setTimeout(()=>r("pending after 5s"),5000))]));
console.log("getDisplayMedia:", r);
await p.click("#capture"); await p.waitForTimeout(800); console.log("toast:", await p.textContent("#toast"), "| visible:", await p.evaluate(()=>toast.classList.contains("show")));
await b.close();
