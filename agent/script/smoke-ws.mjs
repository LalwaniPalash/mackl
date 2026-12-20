import fs from "node:fs";

const [home, port = "47811"] = process.argv.slice(2);
const token = fs.readFileSync(`${home}/token`, "utf8").trim();

function connect(value) {
  return new Promise((resolve, reject) => {
    const socket = new WebSocket(`ws://127.0.0.1:${port}/ws`);
    const messages = [];
    const timer = setTimeout(() => reject(new Error("websocket timeout")), 10000);
    socket.onmessage = event => {
      const message = JSON.parse(event.data);
      messages.push(message);
      if (message.type === "error" || message.type === "offer") {
        clearTimeout(timer);
        socket.close();
        resolve(messages);
      }
    };
    socket.onerror = reject;
    socket.onopen = () => socket.send(JSON.stringify({
      type: "hello",
      token: value,
      client: { w: 390, h: 844, dpr: 3, ua: "smoke" }
    }));
  });
}

const bad = await connect("00".repeat(32));
if (bad[0]?.code !== "auth") throw new Error("bad token was accepted");
const good = await connect(token);
if (good[0]?.type !== "welcome" || !good[0].screen) throw new Error("welcome missing screen");
if (!good.some(message => message.type === "offer" && message.sdp.includes("m=video"))) throw new Error("offer missing video");
console.log(JSON.stringify({ bad: bad[0], welcome: good[0].type, offerVideo: true }));
