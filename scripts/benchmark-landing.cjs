const { chromium } = require("playwright");
const { createServer } = require("node:http");
const { readFileSync } = require("node:fs");
const { gzipSync } = require("node:zlib");
const assert = require("node:assert/strict");
const mime = {
  html: "text/html",
  js: "text/javascript",
  jpg: "image/jpeg",
  webp: "image/webp",
  svg: "image/svg+xml",
  css: "text/css",
};
function serve(root) {
  const cache = new Map();
  const server = createServer((req, res) => {
    const path = req.url === "/" ? "/index.html" : req.url;
    const type = mime[path.split(".").pop()];
    if (!type || path.includes("..")) return res.writeHead(404).end();
    try {
      if (!cache.has(path)) {
        const bytes = readFileSync(root + path);
        const compress = type.startsWith("text");
        const body = compress ? gzipSync(bytes, { level: 6 }) : bytes;
        cache.set(path, [
          {
            "Content-Type": type,
            "Content-Length": body.length,
            ...(compress ? { "Content-Encoding": "gzip" } : {}),
          },
          body,
        ]);
      }
      const [headers, body] = cache.get(path);
      res.writeHead(200, headers).end(body);
    } catch {
      res.writeHead(404).end();
    }
  });
  return new Promise((resolve) =>
    server.listen(0, "127.0.0.1", () => resolve(server)),
  );
}
async function run(browser, server, width) {
  const mobile = width === 402;
  const p = await browser.newPage({
    viewport: { width, height: mobile ? 874 : 940 },
    deviceScaleFactor: mobile ? 2 : 1,
    isMobile: mobile,
    hasTouch: mobile,
  });
  const client = await p.context().newCDPSession(p);
  await client.send("Network.enable");
  await client.send("Network.emulateNetworkConditions", {
    offline: false,
    latency: 80,
    downloadThroughput: 1250000,
    uploadThroughput: 625000,
  });
  await p.addInitScript(() => {
    window.lcp = 0;
    new PerformanceObserver((list) => {
      window.lcp = list.getEntries().at(-1).startTime;
    }).observe({ type: "largest-contentful-paint", buffered: true });
  });
  await p.goto("http://127.0.0.1:" + server.address().port);
  await p.waitForFunction(
    () =>
      window.lcp && document.querySelector(".frame-stage img").naturalWidth > 0,
  );
  await p.waitForTimeout(300);
  const data = await p.evaluate(() => {
    const resources = [
      ...performance.getEntriesByType("navigation"),
      ...performance.getEntriesByType("resource"),
    ];
    const editor = resources.find(
      (r) => r.name === document.querySelector(".frame-stage img").currentSrc,
    );
    return {
      image: Math.round(editor.responseEnd),
      fcp: performance.getEntriesByName("first-contentful-paint")[0].startTime,
      lcp: window.lcp,
      bytes: resources.reduce((n, r) => n + r.encodedBodySize, 0),
      requests: resources.length,
    };
  });
  await p.context().close();
  return data;
}
(async () => {
  const browser = await chromium.launch();
  const servers = await Promise.all(process.argv.slice(2).map(serve));
  assert.equal(servers.length, 2);
  console.log(browser.version());
  for (const w of [402, 1440]) {
    const results = [[], []];
    for (let i = 0; i < 11; i++)
      for (const j of i % 2 ? [1, 0] : [0, 1])
        results[j].push(await run(browser, servers[j], w));
    for (const rows of results) {
      const median = (k) => rows.map((r) => r[k]).sort((a, b) => a - b)[5];
      console.log(w, JSON.stringify(rows), {
        image: median("image"),
        fcp: median("fcp"),
        lcp: median("lcp"),
        bytes: median("bytes"),
        requests: median("requests"),
      });
    }
  }
  servers.forEach((s) => s.close());
  await browser.close();
})().catch((err) => {
  console.error(err);
  process.exit(1);
});
