// Tiny static server for test mode: serves ../site on port 8787.
import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
const dir = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "site");
const types = { ".json": "application/json", ".html": "text/html", ".xml": "application/xml", ".m3u": "audio/x-mpegurl" };
http
  .createServer((req, res) => {
    const rel = decodeURIComponent(req.url.split("?")[0]).replace(/^\/+/, "") || "index.html";
    const f = path.join(dir, rel);
    if (!f.startsWith(dir) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) {
      res.writeHead(404);
      return res.end("not found");
    }
    res.writeHead(200, { "content-type": types[path.extname(f)] || "text/plain" });
    fs.createReadStream(f).pipe(res);
    console.log(new Date().toLocaleTimeString(), req.socket.remoteAddress, req.url);
  })
  .listen(8787, () => console.log("Serving guide on port 8787 - leave this window open while testing"));
