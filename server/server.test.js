import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import http2 from "node:http2";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const dir = fs.mkdtempSync(path.join(os.tmpdir(), "wt-")), base = "http://127.0.0.1:18080";
const { privateKey, publicKey } = crypto.generateKeyPairSync("ec", { namedCurve: "P-256" });
const pushes = [];
let apple, child;
async function start() {
  child = spawn("node", ["server.js"], { cwd: import.meta.dirname, stdio: "inherit", env: { ...process.env,
    PORT: "18080", DATA_DIR: dir, APNS_HOST: "http://127.0.0.1:18081", APNS_KEY_ID: "K", APNS_TEAM_ID: "T",
    APNS_TOPIC: "app", APNS_KEY: privateKey.export({ type: "pkcs8", format: "pem" }).replace(/\n/g, "\\n") } });
  for (let i = 0; i < 50; i++) {
    try { await fetch(base); return; } catch { await new Promise(r => setTimeout(r, 100)); }
  }
}
async function stop() { const gone = new Promise(r => child.once("exit", r)); child.kill(); await gone; }
before(async () => {
  apple = http2.createServer((req, res) => {
    let b = ""; req.on("data", d => b += d);
    req.on("end", () => { pushes.push({ h: req.headers, b: JSON.parse(b) }); res.end(); });
  }).listen(18081);
  await start();
});
after(async () => { await stop(); apple.close(); fs.rmSync(dir, { recursive: true }); });

const call = async (token, method, p, body) => {
  const r = await fetch(base + p, { method, headers: { authorization: "Bearer " + token },
    body: body === undefined || Buffer.isBuffer(body) ? body : JSON.stringify(body) });
  const isAudio = r.headers.get("content-type") === "audio/mp4";
  return { status: r.status, body: isAudio ? Buffer.from(await r.arrayBuffer()) : await r.json() };
};

test("two friends pair, talk and unpair; strangers are kept out", async () => {
  const reg = async name => (await call("", "POST", "/register", { name })).body;
  const [a, b, c] = [await reg("Ann"), await reg("Bo"), await reg("Cy")];
  assert.equal((await call("bad", "GET", "/me")).status, 401);
  const code = (await call(b.token, "GET", "/me")).body.code;
  await call(b.token, "POST", "/device", { pushToken: "ab".repeat(32) });

  assert.equal((await call(a.token, "POST", "/messages/" + b.id, Buffer.from("x"))).status, 403);
  assert.equal((await call(a.token, "POST", "/friends", { code })).body.name, "Bo");
  assert.equal((await call(c.token, "POST", "/friends", { code })).status, 404, "code works once");

  const audio = crypto.randomBytes(20_000);
  assert.equal((await call(a.token, "POST", "/messages/" + b.id, audio)).status, 200);
  await stop(); await start(); // survives a restart
  const [m] = (await call(b.token, "GET", "/messages")).body;
  assert.equal(m.name, "Ann");
  assert.equal((await call(c.token, "GET", "/messages/" + m.id)).status, 404);
  assert.deepEqual((await call(b.token, "GET", "/messages/" + m.id)).body, audio);
  assert.equal((await call(b.token, "DELETE", "/messages/" + m.id)).status, 200);
  assert.deepEqual((await call(b.token, "GET", "/messages")).body, []);

  assert.equal((await call(a.token, "POST", "/messages/" + b.id, Buffer.alloc(1_000_001))).status, 413);
  await call(b.token, "DELETE", "/friends/" + a.id);
  assert.equal((await call(a.token, "POST", "/messages/" + b.id, Buffer.from("x"))).status, 403);
  for (let i = 0; i < 10; i++) await call(c.token, "POST", "/friends", { code: "no" });
  assert.equal((await call(c.token, "POST", "/friends", { code: "no" })).status, 429);
});

test("push alert is correctly signed", () => {
  const p = pushes.find(p => p.b.aps.alert.body.includes("voice"));
  assert.equal(p.b.aps.alert.title, "Ann");
  assert.equal(p.h["apns-topic"], "app");
  const [h, c, s] = p.h.authorization.replace("bearer ", "").split(".");
  assert.ok(crypto.verify("sha256", Buffer.from(h + "." + c),
    { key: publicKey, dsaEncoding: "ieee-p1363" }, Buffer.from(s, "base64url")));
});
