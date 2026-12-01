import { test, expect } from "@playwright/test";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";

const legacyWorker = `
  const cache = "snapmark-v1";
  self.addEventListener("install", (event) => {
    event.waitUntil(caches.open(cache).then((storage) => storage.addAll(["./", "app.js"])));
  });
  self.addEventListener("fetch", (event) => {
    event.respondWith(fetch(event.request).catch(() => caches.match(event.request)));
  });
`;

test("upgrading a web install refreshes offline assets and preserves sibling caches", async ({ page, context }) => {
  const worker = await readFile(new URL("../sw.js", import.meta.url), "utf8");
  let version = 1;
  const server = createServer((request, response) => {
    const { pathname } = new URL(request.url, "http://localhost");
    response.setHeader("Cache-Control", "no-store");
    if (pathname === "/sw.js" || pathname === "/app.js") {
      response.setHeader("Content-Type", "text/javascript");
      response.end(pathname === "/sw.js"
        ? (version === 1 ? legacyWorker : worker)
        : `document.body.dataset.version = "${version}";`);
    } else if (pathname === "/" || pathname === "/index.html") {
      response.setHeader("Content-Type", "text/html");
      response.end('<!doctype html><body><script src="app.js"></script>');
    } else {
      response.end("");
    }
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const origin = `http://127.0.0.1:${server.address().port}`;

  try {
    await page.goto(origin);
    await page.evaluate(async () => {
      await navigator.serviceWorker.register("sw.js");
      await navigator.serviceWorker.ready;
      const other = await caches.open("unrelated-app-v7");
      await other.put("/fixture", new Response("sibling contents"));
    });
    await page.reload();
    await expect(page.locator("body")).toHaveAttribute("data-version", "1");

    version = 2;
    await page.evaluate(async () => {
      const registration = await navigator.serviceWorker.ready;
      const controlled = new Promise((resolve) => {
        navigator.serviceWorker.addEventListener("controllerchange", resolve, { once: true });
      });
      await registration.update();
      await controlled;
    });
    await context.setOffline(true);
    await page.reload();
    await expect(page.locator("body")).toHaveAttribute("data-version", "2");
    const sibling = await page.evaluate(async () => {
      const other = await caches.open("unrelated-app-v7");
      return (await other.match("/fixture"))?.text();
    });
    expect(sibling).toBe("sibling contents");

    // An asset-only deploy refreshes the offline copy without changing the worker.
    await context.setOffline(false);
    version = 3;
    await page.reload();
    await expect(page.locator("body")).toHaveAttribute("data-version", "3");
    await context.setOffline(true);
    await page.reload();
    await expect(page.locator("body")).toHaveAttribute("data-version", "3");
  } finally {
    await context.setOffline(false);
    await new Promise((resolve) => server.close(resolve));
  }
});
