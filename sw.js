const CACHE_PREFIX = `snapmark-shell:${self.registration.scope}:`;
const CACHE = `${CACHE_PREFIX}1`;
const SHELL = new Set([
  "./", "index.html", "app.js", "styles.css", "icon.svg", "manifest.webmanifest",
].map((path) => new URL(path, self.registration.scope).href));

self.addEventListener("install", (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(CACHE);
    await cache.addAll([...SHELL].map((url) => new Request(url, { cache: "reload" })));
    await self.skipWaiting();
  })());
});

self.addEventListener("activate", (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys.filter((key) => key.startsWith(CACHE_PREFIX) && key !== CACHE)
      .map((key) => caches.delete(key)));
    await self.clients.claim();
  })());
});

self.addEventListener("fetch", (event) => {
  const { request } = event;
  if (request.method !== "GET" || !SHELL.has(request.url)) return;
  event.respondWith((async () => {
    let response;
    try {
      response = await fetch(request);
    } catch {
      const cache = await caches.open(CACHE);
      return (await cache.match(request)) ?? Response.error();
    }

    if (response.ok && !response.redirected) {
      try {
        const cache = await caches.open(CACHE);
        await cache.put(request, response.clone());
      } catch {
        // Storage can be unavailable even when the network response is usable.
      }
    }
    return response;
  })());
});
