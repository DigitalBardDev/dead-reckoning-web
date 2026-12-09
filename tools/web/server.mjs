import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const PORT = Number(process.env.DR_WEB_PORT || process.env.PORT || "4174");
const HOST = "127.0.0.1";
const WEB_DIR = path.resolve(
  process.argv[2] || process.env.DR_WEB_DIR || path.join(__dirname, "..", "..", "build", "pages")
);

const MIME_TYPES = {
  ".html": "text/html; charset=utf-8",
  ".js": "application/javascript; charset=utf-8",
  ".mjs": "application/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".wasm": "application/wasm",
  ".pck": "application/octet-stream",
  ".png": "image/png",
  ".svg": "image/svg+xml",
  ".ico": "image/x-icon",
  ".json": "application/json; charset=utf-8",
};

const ISOLATION_HEADERS = {
  "Cross-Origin-Opener-Policy": "same-origin",
  "Cross-Origin-Embedder-Policy": "require-corp",
  "Cross-Origin-Resource-Policy": "same-origin",
  "Cache-Control": "no-store",
};

function resolveSafePath(urlPath) {
  const cleanPath = decodeURIComponent(urlPath.split("?")[0]);
  const relative = cleanPath === "/" ? "index.html" : cleanPath.replace(/^\/+/, "");
  const resolved = path.resolve(WEB_DIR, relative);
  if (!resolved.startsWith(WEB_DIR + path.sep) && resolved !== WEB_DIR) {
    return null;
  }
  return { cleanPath, resolved };
}

const server = http.createServer((req, res) => {
  const reqUrl = req.url || "/";

  if (reqUrl === "/healthz") {
    res.writeHead(200, {
      ...ISOLATION_HEADERS,
      "Content-Type": "application/json; charset=utf-8",
    });
    res.end(JSON.stringify({ ok: true, web_dir: WEB_DIR }));
    return;
  }

  const target = resolveSafePath(reqUrl);
  if (!target) {
    res.writeHead(403, { ...ISOLATION_HEADERS, "Content-Type": "text/plain; charset=utf-8" });
    res.end("Forbidden");
    return;
  }

  fs.stat(target.resolved, (statErr, stats) => {
    if (statErr) {
      res.writeHead(404, { ...ISOLATION_HEADERS, "Content-Type": "text/plain; charset=utf-8" });
      res.end("Not Found");
      return;
    }

    if (stats.isDirectory()) {
      if (!target.cleanPath.endsWith("/")) {
        res.writeHead(301, {
          ...ISOLATION_HEADERS,
          Location: `${target.cleanPath}/`,
        });
        res.end();
        return;
      }
      const indexFile = path.join(target.resolved, "index.html");
      fs.stat(indexFile, (idxErr, idxStats) => {
        if (idxErr || !idxStats.isFile()) {
          res.writeHead(404, { ...ISOLATION_HEADERS, "Content-Type": "text/plain; charset=utf-8" });
          res.end("Not Found");
          return;
        }
        res.writeHead(200, {
          ...ISOLATION_HEADERS,
          "Content-Type": "text/html; charset=utf-8",
          "Content-Length": idxStats.size,
        });
        fs.createReadStream(indexFile).pipe(res);
      });
      return;
    }

    if (!stats.isFile()) {
      res.writeHead(404, { ...ISOLATION_HEADERS, "Content-Type": "text/plain; charset=utf-8" });
      res.end("Not Found");
      return;
    }

    const ext = path.extname(target.resolved).toLowerCase();
    const contentType = MIME_TYPES[ext] || "application/octet-stream";
    res.writeHead(200, {
      ...ISOLATION_HEADERS,
      "Content-Type": contentType,
      "Content-Length": stats.size,
    });
    fs.createReadStream(target.resolved).pipe(res);
  });
});

server.listen(PORT, HOST, () => {
  console.log(`[WEB-SERVER] Serving ${WEB_DIR} at http://${HOST}:${PORT} (root / and subpaths like /v2/)`);
});
