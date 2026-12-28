// WristTalk server. No dependencies: needs only Node 20+.
import http from "node:http";
import http2 from "node:http2";
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";

const { PORT = 8080, DATA_DIR = "./data", MAX_USERS = 100,
  APNS_KEY, APNS_KEY_ID, APNS_TEAM_ID, APNS_TOPIC,
  APNS_HOST = "https://api.push.apple.com" } = process.env;
const MAX_AUDIO = 1_000_000, MAX_WAITING = 50, KEEP_MS = 24 * 3600_000;

const audioDir = path.join(DATA_DIR, "audio"), dbFile = path.join(DATA_DIR, "db.json");
fs.mkdirSync(audioDir, { recursive: true });
let db = { users: {}, messages: {} };
if (fs.existsSync(dbFile)) db = JSON.parse(fs.readFileSync(dbFile, "utf8"));
function save() {
  fs.writeFileSync(dbFile + ".tmp", JSON.stringify(db));
  fs.renameSync(dbFile + ".tmp", dbFile);
}

const hash = s => crypto.createHash("sha256").update(s).digest("hex");
const newCode = () => String(crypto.randomInt(0, 1e8)).padStart(8, "0");
const fail = (status, error) => { throw Object.assign(new Error(error), { status }); };

function readBody(req, limit) {
  return new Promise((resolve, reject) => {
    const parts = []; let size = 0;
    req.on("data", c => {
      size += c.length;
      if (size > limit) reject(Object.assign(new Error("Too large"), { status: 413 }));
      else parts.push(c);
    });
    req.on("end", () => resolve(Buffer.concat(parts)));
    req.on("error", reject);
  });
}
async function readJSON(req) {
  let v; try { v = JSON.parse(await readBody(req, 10_000)); } catch { fail(400, "Bad JSON"); }
  return v && typeof v === "object" ? v : {};
}

// ---- Apple push ----
let jwt, jwtAt = 0;
function apnsToken() {
  if (Date.now() - jwtAt > 45 * 60_000) {
    const b64 = o => Buffer.from(JSON.stringify(o)).toString("base64url");
    const body = b64({ alg: "ES256", kid: APNS_KEY_ID }) + "." +
      b64({ iss: APNS_TEAM_ID, iat: Math.floor(Date.now() / 1000) });
    const key = APNS_KEY.replace(/\\n/g, "\n");
    jwt = body + "." + crypto.sign("sha256", Buffer.from(body),
      { key, dsaEncoding: "ieee-p1363" }).toString("base64url");
    jwtAt = Date.now();
  }
  return jwt;
}
function push(user, title, text) {
  if (!APNS_KEY || !user.pushToken) return;
  try {
    const token = user.pushToken;
    const client = http2.connect(APNS_HOST);
    client.on("error", e => console.error("push failed:", e.message));
    const req = client.request({
      ":method": "POST", ":path": "/3/device/" + token,
      authorization: "bearer " + apnsToken(), "apns-topic": APNS_TOPIC,
      "apns-push-type": "alert", "apns-priority": "10",
      "apns-expiration": String(Math.floor((Date.now() + KEEP_MS) / 1000)),
    });
    let status, out = "";
    req.on("response", h => { status = h[":status"]; });
    req.on("data", d => { out += d; });
    req.on("error", e => console.error("push failed:", e.message));
    req.on("end", () => {
      client.close();
      if (status !== 200) console.error("push rejected:", status, out);
      if (status === 410 && user.pushToken === token) { user.pushToken = null; save(); }
    });
    req.setTimeout(10_000, () => { req.close(); client.destroy(); });
    req.end(JSON.stringify({ aps: { alert: { title, body: text }, sound: "default" } }));
  } catch (e) { console.error("push failed:", e.message); }
}

// ---- Messages ----
const audioFile = id => path.join(audioDir, id + ".m4a");
function dropMessage(id) {
  delete db.messages[id];
  fs.rmSync(audioFile(id), { force: true });
}
setInterval(() => {
  const old = Object.keys(db.messages).filter(id => db.messages[id].at < Date.now() - KEEP_MS);
  if (old.length) { old.forEach(dropMessage); save(); }
}, 60_000).unref();

const wrongCodes = new Map(); // user id -> recent wrong tries
setInterval(() => wrongCodes.clear(), 3600_000).unref();

async function handle(req) {
  const url = new URL(req.url, "http://x");
  const [root, id] = url.pathname.split("/").slice(1);
  const route = req.method + " " + root + (id ? "/:id" : "");
  if (route === "GET ") return { ok: true };

  if (route === "POST register") {
    const name = String((await readJSON(req)).name ?? "").trim().slice(0, 30);
    if (!name) fail(400, "Name needed");
    if (Object.keys(db.users).length >= Number(MAX_USERS)) fail(403, "Server is full");
    const uid = crypto.randomUUID(), token = crypto.randomBytes(32).toString("base64url");
    db.users[uid] = { name, tokenHash: hash(token), code: newCode(), friends: [], pushToken: null };
    save();
    return { id: uid, token };
  }

  const given = hash((req.headers.authorization ?? "").replace(/^Bearer /, ""));
  const me = Object.keys(db.users).find(u => db.users[u].tokenHash === given);
  if (!me) fail(401, "Not signed in");
  const user = db.users[me];

  switch (route) {
    case "GET me":
      return { name: user.name, code: user.code,
        friends: user.friends.map(f => ({ id: f, name: db.users[f].name })) };
    case "POST device": {
      const { pushToken } = await readJSON(req);
      if (!/^[0-9a-f]{64,200}$/i.test(pushToken ?? "")) fail(400, "Bad push token");
      for (const u of Object.values(db.users)) if (u.pushToken === pushToken) u.pushToken = null;
      user.pushToken = pushToken; save();
      return { ok: true };
    }
    case "POST friends": {
      const { code } = await readJSON(req);
      const tries = wrongCodes.get(me) ?? 0;
      if (tries >= 10) fail(429, "Too many tries. Wait an hour.");
      const other = Object.keys(db.users).find(u => u !== me && db.users[u].code === code);
      if (!other) { wrongCodes.set(me, tries + 1); fail(404, "Code not found"); }
      if (!user.friends.includes(other)) {
        user.friends.push(other); db.users[other].friends.push(me);
      }
      db.users[other].code = newCode(); // each code works once
      save();
      push(db.users[other], user.name, "Added you as a friend");
      return { id: other, name: db.users[other].name };
    }
    case "DELETE friends/:id": {
      if (!user.friends.includes(id)) fail(404, "Not a friend");
      user.friends = user.friends.filter(f => f !== id);
      db.users[id].friends = db.users[id].friends.filter(f => f !== me);
      for (const [m, v] of Object.entries(db.messages))
        if ((v.to === me && v.from === id) || (v.to === id && v.from === me)) dropMessage(m);
      save();
      return { ok: true };
    }
    case "POST messages/:id": { // id = the friend
      if (!user.friends.includes(id)) fail(403, "Not a friend");
      if (Object.values(db.messages).filter(m => m.to === id && m.from === me).length >= MAX_WAITING)
        fail(429, "Too many unheard messages");
      const audio = await readBody(req, MAX_AUDIO);
      if (!audio.length) fail(400, "Empty message");
      if (!user.friends.includes(id)) fail(403, "Not a friend");
      const mid = crypto.randomUUID();
      fs.writeFileSync(audioFile(mid), audio);
      db.messages[mid] = { from: me, to: id, at: Date.now() };
      save();
      push(db.users[id], user.name, "Sent you a voice message");
      return { id: mid };
    }
    case "GET messages":
      return Object.entries(db.messages).filter(([, m]) => m.to === me)
        .sort((a, b) => a[1].at - b[1].at)
        .map(([mid, m]) => ({ id: mid, from: m.from, name: db.users[m.from].name }));
    case "GET messages/:id":
      if (db.messages[id]?.to !== me) fail(404, "No such message");
      return fs.readFileSync(audioFile(id));
    case "DELETE messages/:id":
      if (db.messages[id]?.to !== me) fail(404, "No such message");
      dropMessage(id); save();
      return { ok: true };
  }
  fail(404, "Not found");
}

http.createServer(async (req, res) => {
  let status = 200, out;
  try { out = await handle(req); }
  catch (e) {
    status = e.status ?? 500;
    if (status === 500) console.error(e);
    out = { error: status === 500 ? "Server error" : e.message };
    req.resume();
  }
  const audio = Buffer.isBuffer(out);
  res.writeHead(status, { "content-type": audio ? "audio/mp4" : "application/json" });
  res.end(audio ? out : JSON.stringify(out));
}).listen(PORT, () => console.log("WristTalk server on port " + PORT));
