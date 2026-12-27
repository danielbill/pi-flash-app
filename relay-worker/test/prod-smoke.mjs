// 线上冒烟：验证 wss://piflash.dpdns.org/ws 配对与二进制转发
import WebSocket from "ws";

const BASE = process.env.RELAY_WS_BASE || "wss://piflash.dpdns.org/ws";
const code = "smoke_" + Date.now().toString(36) + "_" + Math.random().toString(36).slice(2, 10);
const mk = (role) => new WebSocket(`${BASE}?code=${code}&role=${role}`);
const timeout = (ms, msg) => new Promise((_, rej) => setTimeout(() => rej(new Error("timeout: " + msg)), ms));
const waitMsg = (ws, pred, label) =>
  new Promise((resolve, reject) => {
    const on = (data, isBinary) => {
      if (pred(data, isBinary)) { ws.off("message", on); resolve({ data, isBinary }); }
    };
    ws.on("message", on);
    timeout(15000, label).catch(reject);
  });
const waitOpen = (ws) => new Promise((res, rej) => { ws.once("open", res); ws.once("error", rej); });

const host = mk("host");
await waitOpen(host);
console.log("host connected, waiting...");

const guest = mk("guest");
const pairedGuest = waitMsg(guest, (d) => String(d).includes("paired"), "guest paired");
const pairedHost = waitMsg(host, (d) => String(d).includes("paired"), "host paired");
await waitOpen(guest);
await Promise.all([pairedGuest, pairedHost]);
console.log("paired ok");

const payload = Buffer.from([0, 1, 2, 250, 251]);
const gotBinary = waitMsg(host, (_d, isBinary) => isBinary, "host binary");
guest.send(payload);
const { data } = await gotBinary;
const buf = Buffer.from(data);
if (!buf.equals(payload)) throw new Error("binary mismatch: " + buf.toString("hex"));
console.log("binary relay ok:", buf.toString("hex"));

const gotLost = waitMsg(host, (d) => String(d).includes("peer-lost"), "peer-lost");
guest.close();
await gotLost;
console.log("peer-lost ok");
host.close();
console.log("PROD SMOKE PASS");
process.exit(0);
