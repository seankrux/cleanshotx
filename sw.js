const CACHE_PREFIX = "snapmark-";
const CACHE = `${CACHE_PREFIX}v1`;
const FILES = ["./", "index.html", "app.js", "styles.css", "icon.svg", "manifest.webmanifest"];
self.addEventListener("install", (e) => e.waitUntil(caches.open(CACHE).then((c) => c.addAll(FILES))));
self.addEventListener("activate", (e) => {
  e.waitUntil(caches.keys().then((keys) => {
    const obsoleteCaches = keys.filter((key) => key.startsWith(CACHE_PREFIX) && key !== CACHE);
    return Promise.all(obsoleteCaches.map((key) => caches.delete(key)));
  }));
});
self.addEventListener("fetch", (e) => e.respondWith(fetch(e.request).catch(() => caches.match(e.request))));
