// 消息探测：把 host/guest 收到的每条消息原样打印
import WebSocket from "ws";
const PORT = process.env.RELAY_PORT || 19878;
const BASE = `ws://127.0.0.1:${PORT}/ws`;
const code = "probe0123456789abcdef";
const URL = `${BASE}?code=${code}&role=`;

setTimeout(() => { console.error("TIMEOUT"); process.exit(2); }, 8000).unref();

const host = new WebSocket(URL + "host");
const guest = new WebSocket(URL + "guest");

const tag = (ws, name) => {
  ws.on("message", (d, bin) =>
    console.log(`[${name}] ${bin ? "BIN:" + d.toString() : d.toString()}`));
  ws.on("close", (c, r) => console.log(`[${name}] closed ${c} ${r.toString()}`));
  ws.on("error", (e) => console.log(`[${name}] error ${e.message}`));
};
tag(host, "host");
tag(guest, "guest");

setTimeout(async () => {
  guest.send(Buffer.from("ping-guest"));
  host.send(Buffer.from("pong-host"));
}, 1500);
setTimeout(() => { console.log("--- done ---"); process.exit(0); }, 4000);
