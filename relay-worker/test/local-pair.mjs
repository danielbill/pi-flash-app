// 本地端到端联调：验证中继协议（配对/透传/掉线通知）
// 跑法：先起 node fc/server.js（FC 版与 CF 版同协议），再 RELAY_PORT=<port> node test/local-pair.mjs
import WebSocket from "ws";

const PORT = process.env.RELAY_PORT || 19876;
const BASE = `ws://127.0.0.1:${PORT}/ws`;
const code = "localpairtest0123456789abcd";
const URL = `${BASE}?code=${code}&role=`;

// 看门狗：8s 内没跑完判死
setTimeout(() => { console.error("TIMEOUT：测试挂起"); process.exit(2); }, 8000).unref();

const results = [];
const check = (name, ok) => {
  results.push([name, ok]);
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}`);
};

const host = new WebSocket(URL + "host");
const guest = new WebSocket(URL + "guest");

// 消息收集器（文本 JSON / 二进制分开），断言用轮询等待，避免 once/on 触发时序坑
const hostText = [], guestText = [], hostBin = [], guestBin = [];
host.on("message", (d, bin) => bin ? hostBin.push(d.toString()) : hostText.push(JSON.parse(d.toString())));
guest.on("message", (d, bin) => bin ? guestBin.push(d.toString()) : guestText.push(JSON.parse(d.toString())));

const waitText = (arr, type) => new Promise((res) => {
  const t = setInterval(() => {
    const i = arr.findIndex((m) => m.type === type);
    if (i >= 0) { arr.splice(i, 1); clearInterval(t); res(true); }
  }, 20);
});
const waitBin = (arr, val) => new Promise((res) => {
  const t = setInterval(() => {
    const i = arr.indexOf(val);
    if (i >= 0) { arr.splice(i, 1); clearInterval(t); res(true); }
  }, 20);
});

check("host 先连 → waiting", await waitText(hostText, "waiting"));
const bothPaired = await Promise.all([waitText(guestText, "paired"), waitText(hostText, "paired")]);
check("guest 后连 → 双方 paired", bothPaired.every(Boolean));

guest.send(Buffer.from("ping-from-guest"));
host.send(Buffer.from("pong-from-host"));
const passBoth = await Promise.all([
  waitBin(hostBin, "ping-from-guest"),   // guest 发的 → host 收到
  waitBin(guestBin, "pong-from-host"),   // host 发的 → guest 收到
]);
check("二进制双向透传", passBoth.every(Boolean));

// 同 code 同角色拒绝
const second = new WebSocket(URL + "host");
const rejected = await new Promise((res) => second.on("close", (c) => res(c !== 1000)));
check("同角色重复连接被拒", rejected);

host.close();
check("host 掉线 → guest 收到 peer-lost", await waitText(guestText, "peer-lost"));

guest.close();
const failed = results.filter(([, ok]) => !ok);
console.log(failed.length === 0 ? `\n全部通过（${results.length}/${results.length}）` : `\n${failed.length} 项失败`);
process.exit(failed.length === 0 ? 0 : 1);
