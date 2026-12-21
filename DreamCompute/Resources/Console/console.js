import RFB from "./novnc/core/rfb.js";

const params = new URLSearchParams(location.search);
const demo = params.get("demo") === "1";
const serverName = params.get("name") || "ubuntu-web-01";
const wsURL = params.get("ws") || "";
const initialScale = params.get("scale") || "fit";
const initialMode = params.get("mode") || "touch";
const initialSensitivity = Number(params.get("sensitivity") || "1.15");

const screen = document.getElementById("screen");
const cursorEl = document.getElementById("cursor");
const statusEl = document.getElementById("status");
const kb = document.getElementById("kb");

let rfb = null;
let mode = initialMode;
let scaleMode = initialScale;
let sensitivity = initialSensitivity;
let remoteClipboard = "";
let userZoom = 1;
let panX = 0;
let panY = 0;
let viewportManaged = false;
let scrollMode = false;
let demoScroll = 0;
let reportedFramebuffer = "";
let cursor = { x: 640, y: 400 };
let dragLock = false;
let buttonMask = 0;
let lastTap = 0;
let pointerDown = false;
let capturedFramebuffer = "";
let demoCanvas = null;
let demoCtx = null;
let demoBuffer = "";
let demoLines = [
  "Welcome to Ubuntu 24.04.1 LTS (GNU/Linux 6.8.0-51-generic x86_64)",
  "",
  " * DreamCompute iad2 · noVNC preview",
  " * Documentation:  https://help.ubuntu.com",
  " * Management:     https://iad2.dreamcompute.com",
  "",
  "System load:  0.08   Memory: 412Mi / 2048Mi",
  ""
];
let demoPrompt = `ubuntu@${serverName}:~$ `;

function post(type, extra = {}) {
  const payload = Object.assign({ type }, extra);
  if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dreamcompute) {
    window.webkit.messageHandlers.dreamcompute.postMessage(payload);
  }
}

function setStatus(text) {
  statusEl.textContent = text;
  post("status", { text });
}

function framebufferCanvas() {
  return screen.querySelector("canvas") || demoCanvas;
}

function reportFramebuffer() {
  const canvas = framebufferCanvas();
  if (!canvas) return;
  canvas.style.width = canvas.width + "px";
  canvas.style.height = canvas.height + "px";
  canvas.style.display = "block";
  const key = canvas.width + "x" + canvas.height;
  if (key === reportedFramebuffer) return;
  reportedFramebuffer = key;
  post("framebuffer", { width: canvas.width, height: canvas.height });
}

function applyTransform() {
  const canvas = framebufferCanvas();
  if (canvas) {
    canvas.style.width = canvas.width + "px";
    canvas.style.height = canvas.height + "px";
    canvas.style.objectFit = "fill";
    screen.style.width = canvas.width + "px";
    screen.style.height = canvas.height + "px";
  }
  const scale = viewportManaged ? userZoom : baseScale();
  screen.style.transformOrigin = "0 0";
  screen.style.transform = `translate(${panX}px, ${panY}px) scale(${scale})`;
  if (rfb) {
    rfb.scaleViewport = false;
    rfb.clipViewport = false;
    rfb.dragViewport = false;
  }
  reportFramebuffer();
}

function baseScale() {
  const fbW = (rfb && rfb._fbWidth) || (demoCanvas ? demoCanvas.width : 1280);
  const fbH = (rfb && rfb._fbHeight) || (demoCanvas ? demoCanvas.height : 800);
  const vw = window.innerWidth;
  const vh = window.innerHeight;
  if (scaleMode === "native") return 1;
  const fit = Math.min(vw / fbW, vh / fbH);
  const fill = Math.max(vw / fbW, vh / fbH);
  return scaleMode === "fill" ? fill : fit;
}

function canvasPoint(x, y) {
  const canvas = screen.querySelector("canvas") || demoCanvas;
  if (!canvas) return { x, y };
  const rect = canvas.getBoundingClientRect();
  const cx = ((x - rect.left) / Math.max(rect.width, 1)) * canvas.width;
  const cy = ((y - rect.top) / Math.max(rect.height, 1)) * canvas.height;
  return {
    x: Math.max(0, Math.min(canvas.width - 1, cx)),
    y: Math.max(0, Math.min(canvas.height - 1, cy))
  };
}

function sendMouse(x, y, mask) {
  if (demo) {
    demoPointer(x, y, mask);
    return;
  }
  if (rfb && typeof rfb._sendMouse === "function") {
    rfb._sendMouse(x, y, mask);
  }
}

function placeCursor(x, y) {
  cursor.x = x;
  cursor.y = y;
  if (mode === "trackpad") {
    cursorEl.style.display = "block";
    const canvas = screen.querySelector("canvas") || demoCanvas;
    if (!canvas) return;
    const rect = canvas.getBoundingClientRect();
    const px = rect.left + (x / canvas.width) * rect.width;
    const py = rect.top + (y / canvas.height) * rect.height;
    cursorEl.style.left = px + "px";
    cursorEl.style.top = py + "px";
  } else {
    cursorEl.style.display = "none";
  }
}

const KEYS = {
  Escape: 0xff1b,
  Tab: 0xff09,
  BackSpace: 0xff08,
  Return: 0xff0d,
  Delete: 0xffff,
  Home: 0xff50,
  End: 0xff57,
  Page_Up: 0xff55,
  Page_Down: 0xff56,
  Left: 0xff51,
  Up: 0xff52,
  Right: 0xff53,
  Down: 0xff54,
  Control_L: 0xffe3,
  Alt_L: 0xffe9,
  Super_L: 0xffeb,
  Shift_L: 0xffe1,
  Shift_R: 0xffe2,
  Caps_Lock: 0xffe5,
  F1: 0xffbe, F2: 0xffbf, F3: 0xffc0, F4: 0xffc1,
  F5: 0xffc2, F6: 0xffc3, F7: 0xffc4, F8: 0xffc5,
  F9: 0xffc6, F10: 0xffc7, F11: 0xffc8, F12: 0xffc9
};

const CODES = {
  Escape: "Escape", Tab: "Tab", BackSpace: "Backspace", Return: "Enter", Delete: "Delete",
  Home: "Home", End: "End", Page_Up: "PageUp", Page_Down: "PageDown",
  Left: "ArrowLeft", Up: "ArrowUp", Right: "ArrowRight", Down: "ArrowDown",
  Control_L: "ControlLeft", Alt_L: "AltLeft", Super_L: "MetaLeft",
  Shift_L: "ShiftLeft", Shift_R: "ShiftRight", Caps_Lock: "CapsLock"
};

const CHAR_CODES = {
  a: "KeyA", b: "KeyB", c: "KeyC", d: "KeyD", e: "KeyE", f: "KeyF", g: "KeyG",
  h: "KeyH", i: "KeyI", j: "KeyJ", k: "KeyK", l: "KeyL", m: "KeyM", n: "KeyN",
  o: "KeyO", p: "KeyP", q: "KeyQ", r: "KeyR", s: "KeyS", t: "KeyT", u: "KeyU",
  v: "KeyV", w: "KeyW", x: "KeyX", y: "KeyY", z: "KeyZ",
  "1": "Digit1", "2": "Digit2", "3": "Digit3", "4": "Digit4", "5": "Digit5",
  "6": "Digit6", "7": "Digit7", "8": "Digit8", "9": "Digit9", "0": "Digit0",
  "-": "Minus", "=": "Equal", "[": "BracketLeft", "]": "BracketRight",
  "\\": "Backslash", ";": "Semicolon", "'": "Quote", ",": "Comma",
  ".": "Period", "/": "Slash", "`": "Backquote", " ": "Space",
  "!": "Digit1", "@": "Digit2", "#": "Digit3", "$": "Digit4", "%": "Digit5",
  "^": "Digit6", "&": "Digit7", "*": "Digit8", "(": "Digit9", ")": "Digit0",
  "_": "Minus", "+": "Equal", "{": "BracketLeft", "}": "BracketRight",
  "|": "Backslash", ":": "Semicolon", "\"": "Quote", "<": "Comma",
  ">": "Period", "?": "Slash", "~": "Backquote"
};

function codeForCharacter(ch) {
  if (CHAR_CODES[ch]) return CHAR_CODES[ch];
  const lower = ch.toLowerCase();
  return CHAR_CODES[lower];
}

function sendKeysym(keysym, code, down) {
  if (demo) {
    if (down !== false) demoTypeKey(keysym);
    return;
  }
  if (!rfb) return;
  if (down === undefined) rfb.sendKey(keysym, code);
  else rfb.sendKey(keysym, code, down);
}

function normalizeTypedText(text) {
  return String(text || "")
    .replace(/[\u2018\u2019\u201A\u2032]/g, "'")
    .replace(/[\u201C\u201D\u201E\u2033]/g, "\"")
    .replace(/[\u2013\u2014\u2212]/g, "-");
}

function isShiftedCharacter(ch) {
  return "ABCDEFGHIJKLMNOPQRSTUVWXYZ!@#$%^&*()_+{}|:\"<>?~".indexOf(ch) !== -1;
}

function pause(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

let typedKeyChain = Promise.resolve();

function enqueueTypedKeys(sendEvents) {
  typedKeyChain = typedKeyChain.then(async () => {
    await sendEvents();
  }).catch(() => {});
  return typedKeyChain;
}

async function sendPacedKeysym(keysym, code, down) {
  sendKeysym(keysym, code, down);
  await pause(12);
}

function typeText(text) {
  const normalized = normalizeTypedText(text);
  return enqueueTypedKeys(async () => {
    for (const ch of normalized) {
      if (ch === "\n" || ch === "\r") {
        await sendPacedKeysym(KEYS.Return, "Enter", true);
        await sendPacedKeysym(KEYS.Return, "Enter", false);
        continue;
      }
      if (ch === "\t") {
        await sendPacedKeysym(KEYS.Tab, "Tab", true);
        await sendPacedKeysym(KEYS.Tab, "Tab", false);
        continue;
      }
      const codePoint = ch.codePointAt(0);
      if (codePoint < 0x20 || codePoint > 0x7e) continue;
      const keysym = codePoint;
      const code = codeForCharacter(ch);
      if (isShiftedCharacter(ch)) {
        await sendPacedKeysym(KEYS.Shift_L, "ShiftLeft", true);
        await sendPacedKeysym(keysym, code, true);
        await sendPacedKeysym(keysym, code, false);
        await sendPacedKeysym(KEYS.Shift_L, "ShiftLeft", false);
      } else {
        await sendPacedKeysym(keysym, code, true);
        await sendPacedKeysym(keysym, code, false);
      }
    }
  });
}

let nativeChannel = null;
let handshakeStage = "starting console";
let watchdogTimer = null;
let connectedOnce = false;
let pendingNativeMessages = [];

function hostLabel() {
  try { return new URL(wsURL).host; } catch (e) { return ""; }
}

function bytesToBase64(bytes) {
  let binary = "";
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
  }
  return btoa(binary);
}

function base64ToArrayBuffer(base64) {
  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
  return bytes.buffer;
}

function toUint8Array(data) {
  if (!data) return new Uint8Array();
  if (data instanceof Uint8Array) return data;
  if (data instanceof ArrayBuffer) return new Uint8Array(data);
  if (ArrayBuffer.isView(data)) return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
  return new Uint8Array(data);
}

function createNativeChannel() {
  const listeners = { open: [], message: [], close: [], error: [] };
  const channel = {
    readyState: 0,
    binaryType: "arraybuffer",
    protocol: "",
    bufferedAmount: 0,
    onopen: null,
    onmessage: null,
    onclose: null,
    onerror: null,
    addEventListener(type, handler) {
      if (listeners[type]) listeners[type].push(handler);
    },
    removeEventListener(type, handler) {
      if (!listeners[type]) return;
      listeners[type] = listeners[type].filter((item) => item !== handler);
    },
    send(data) {
      post("wsSend", { data: bytesToBase64(toUint8Array(data)) });
    },
    close(code, reason) {
      channel.readyState = 2;
      post("wsClose", { code: code || 1000, reason: reason || "" });
    },
    dispatch(type, event) {
      const property = channel["on" + type];
      if (typeof property === "function") property.call(channel, event);
      (listeners[type] || []).forEach((handler) => handler.call(channel, event));
    }
  };
  return channel;
}

function armWatchdog() {
  clearWatchdog();
  watchdogTimer = setTimeout(() => {
    if (connectedOnce) return;
    setStatus("Timed out waiting for " + handshakeStage + (hostLabel() ? " · " + hostLabel() : ""));
  }, 12000);
}

function clearWatchdog() {
  if (watchdogTimer) {
    clearTimeout(watchdogTimer);
    watchdogTimer = null;
  }
}

function connectLive() {
  if (!wsURL) {
    setStatus("Missing WebSocket URL");
    return;
  }
  handshakeStage = "native WebSocket open";
  setStatus("Connecting native binary WebSocket…");
  nativeChannel = createNativeChannel();
  rfb = new RFB(screen, nativeChannel, { shared: true });
  rfb.scaleViewport = false;
  rfb.clipViewport = false;
  rfb.resizeSession = false;
  rfb.showDotCursor = true;
  rfb.background = "#111827";
  rfb.addEventListener("connect", () => {
    connectedOnce = true;
    handshakeStage = "connected";
    clearWatchdog();
    setStatus("Connected");
    if (rfb._qemuExtKeyEventSupported) {
      post("qemuextkey", { supported: true });
    }
    post("connected", { name: rfb._fbName || serverName });
    applyTransform();
  });
  rfb.addEventListener("disconnect", (ev) => {
    const clean = ev.detail && ev.detail.clean;
    clearWatchdog();
    const text = (clean ? "Disconnected" : "Connection closed") + (hostLabel() ? " · " + hostLabel() : "");
    setStatus(text);
    post("disconnected", { clean: !!clean, text: text });
  });
  rfb.addEventListener("clipboard", (ev) => {
    remoteClipboard = (ev.detail && ev.detail.text) || "";
    post("clipboard", { text: remoteClipboard });
  });
  rfb.addEventListener("ledstate", (ev) => {
    const ledState = ev.detail && typeof ev.detail.ledState === "number" ? ev.detail.ledState : 0;
    post("ledstate", { ledState });
  });
  rfb.addEventListener("qemuextkey", () => {
    post("qemuextkey", { supported: true });
  });
  rfb.addEventListener("desktopname", (ev) => {
    post("desktop", { name: ev.detail.name });
  });
  rfb.addEventListener("securityfailure", (ev) => {
    const reason = ev.detail && (ev.detail.reason || ev.detail.status);
    clearWatchdog();
    setStatus("Security failure" + (reason ? " · " + reason : "") + (hostLabel() ? " · " + hostLabel() : ""));
  });
  rfb.addEventListener("credentialsrequired", () => setStatus("VNC password required"));
  armWatchdog();
  post("wsConnect", { url: wsURL });
}

window.addEventListener("error", (ev) => {
  const message = (ev && (ev.message || (ev.error && ev.error.message))) || "JavaScript error";
  setStatus("Console error · " + message);
});
window.addEventListener("unhandledrejection", (ev) => {
  const reason = ev && ev.reason;
  const message = (reason && (reason.message || String(reason))) || "Unhandled promise rejection";
  setStatus("Console error · " + message);
});

function setupDemo() {
  demoCanvas = document.createElement("canvas");
  demoCanvas.width = 1280;
  demoCanvas.height = 800;
  demoCanvas.style.width = "1280px";
  demoCanvas.style.height = "800px";
  demoCanvas.style.display = "block";
  demoCanvas.style.objectFit = "fill";
  screen.appendChild(demoCanvas);
  demoCtx = demoCanvas.getContext("2d");
  demoLines = [
    "Ubuntu 26.04.1 LTS console scrollback",
    "tty1 ignores mouse wheel events; PgUp/PgDn and Shift+PgUp/PgDn move the text console.",
    "GUI desktops, xterm, and tmux mouse mode consume VNC wheel button 4/5.",
    ""
  ].concat(demoLines);
  for (let i = 1; i <= 18; i += 1) {
    demoLines.push(`scrollback line ${i}: earlier console output`);
  }
  demoLines.push("");
  cursor.x = demoCanvas.width * 0.46;
  cursor.y = demoCanvas.height * 0.55;
  drawDemo();
  setStatus("Demo console · Ubuntu 24.04");
  post("connected", { name: serverName, demo: true });
  reportFramebuffer();
  placeCursor(cursor.x, cursor.y);
}

function drawDemo() {
  const ctx = demoCtx;
  const w = demoCanvas.width;
  const h = demoCanvas.height;
  const g = ctx.createLinearGradient(0, 0, w, h);
  g.addColorStop(0, "#2c001e");
  g.addColorStop(0.45, "#e95420");
  g.addColorStop(1, "#77216f");
  ctx.fillStyle = g;
  ctx.fillRect(0, 0, w, h);

  const bar = Math.max(36, Math.floor(h * 0.045));
  ctx.fillStyle = "rgba(15, 15, 18, 0.88)";
  ctx.fillRect(0, 0, w, bar);
  ctx.fillStyle = "#f5f5f5";
  ctx.font = `${Math.floor(bar * 0.42)}px -apple-system, Ubuntu, sans-serif`;
  ctx.fillText("Activities", 16, bar * 0.68);
  ctx.fillStyle = "#fbbf24";
  ctx.fillText(serverName + "  ·  Ubuntu 24.04 LTS  ·  iad2", w * 0.22, bar * 0.68);
  ctx.fillStyle = "#e5e7eb";
  const clock = new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
  ctx.fillText(clock, w - 90, bar * 0.68);

  const tx = w * 0.05;
  const ty = h * 0.16;
  const tw = w * 0.90;
  const th = h * 0.52;
  const mono = Math.max(11, Math.floor(tw / 62));
  roundRect(ctx, tx, ty, tw, th, 16, "#1b1b1d");
  ctx.fillStyle = "#2a2a2d";
  ctx.fillRect(tx, ty, tw, bar);
  ctx.fillStyle = "#f8fafc";
  ctx.font = `${Math.floor(bar * 0.38)}px -apple-system, Ubuntu, sans-serif`;
  ctx.fillText("ubuntu@" + serverName + ": ~", tx + 18, ty + bar * 0.66);
  const dots = [tw - 70, tw - 46, tw - 22];
  ["#ef4444", "#f59e0b", "#22c55e"].forEach((color, index) => {
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.arc(tx + dots[index], ty + bar * 0.5, 6, 0, Math.PI * 2);
    ctx.fill();
  });

  ctx.font = `${mono}px ui-monospace, Menlo, monospace`;
  let y = ty + bar + Math.floor(mono * 1.4);
  const lineH = Math.floor(mono * 1.35);
  const windowSize = 16;
  const maxScroll = Math.max(0, demoLines.length - windowSize);
  demoScroll = Math.max(0, Math.min(maxScroll, demoScroll));
  const end = demoLines.length - demoScroll;
  const start = Math.max(0, end - windowSize);
  const visible = demoLines.slice(start, end);
  for (const line of visible) {
    ctx.fillStyle = "#d1d5db";
    ctx.fillText(line, tx + 18, y);
    y += lineH;
  }
  ctx.fillStyle = "#86efac";
  if (demoScroll === 0) {
    ctx.fillText(demoPrompt + demoBuffer + "█", tx + 18, y);
  } else {
    ctx.fillStyle = "#fbbf24";
    ctx.fillText(`scrollback  −${demoScroll}`, tx + 18, y);
  }

  const dockY = h * 0.74;
  roundRect(ctx, w / 2 - 190, dockY, 380, bar + 6, 16, "rgba(20,20,22,0.92)");
  ctx.fillStyle = "#e5e7eb";
  ctx.font = `${Math.floor(bar * 0.36)}px -apple-system, sans-serif`;
  ctx.fillText("Files     Terminal     Firefox     Settings", w / 2 - 160, dockY + bar * 0.68);
}

function roundRect(ctx, x, y, w, h, r, fill) {
  ctx.beginPath();
  ctx.moveTo(x + r, y);
  ctx.arcTo(x + w, y, x + w, y + h, r);
  ctx.arcTo(x + w, y + h, x, y + h, r);
  ctx.arcTo(x, y + h, x, y, r);
  ctx.arcTo(x, y, x + w, y, r);
  ctx.closePath();
  ctx.fillStyle = fill;
  ctx.fill();
}

function demoScrollBy(lines) {
  demoScroll = Math.max(0, demoScroll + lines);
  drawDemo();
}

function demoTypeKey(keysym) {
  if (keysym === KEYS.Page_Up) {
    demoScrollBy(8);
    return;
  }
  if (keysym === KEYS.Page_Down) {
    demoScrollBy(-8);
    return;
  }
  if (keysym === KEYS.Return) {
    demoScroll = 0;
    demoLines.push(demoPrompt + demoBuffer);
    const cmd = demoBuffer.trim();
    if (cmd === "uname -a") {
      demoLines.push(`Linux ${serverName} 6.8.0-51-generic #52-Ubuntu SMP x86_64 GNU/Linux`);
    } else if (cmd === "whoami") {
      demoLines.push("ubuntu");
    } else if (cmd === "clear") {
      demoLines = [];
    } else if (cmd.length) {
      demoLines.push(`bash: ${cmd.split(" ")[0]}: command not found`);
    }
    demoBuffer = "";
  } else if (keysym === KEYS.BackSpace) {
    demoBuffer = demoBuffer.slice(0, -1);
  } else if (keysym >= 32 && keysym < 127) {
    demoBuffer += String.fromCharCode(keysym);
  }
  drawDemo();
}

function demoPointer(x, y, mask) {
  cursor.x = x;
  cursor.y = y;
  placeCursor(x, y);
  if (mask & 8) {
    demoScrollBy(3);
  } else if (mask & 16) {
    demoScrollBy(-3);
  } else if (mask & 1) {
    demoLines.push(`[click] left at ${Math.round(x)}, ${Math.round(y)}`);
    drawDemo();
  } else if (mask & 4) {
    demoLines.push(`[click] right at ${Math.round(x)}, ${Math.round(y)}`);
    drawDemo();
  }
}

function scrollWheel(up) {
  const mask = up ? 8 : 16;
  sendMouse(cursor.x, cursor.y, mask);
  sendMouse(cursor.x, cursor.y, 0);
}

function refit() {
  applyTransform();
  if (mode === "trackpad") placeCursor(cursor.x, cursor.y);
}

let activeTouches = new Map();
let gesture = null;

screen.addEventListener("touchstart", (ev) => {
  ev.preventDefault();
  for (const t of ev.changedTouches) activeTouches.set(t.identifier, { x: t.clientX, y: t.clientY, startX: t.clientX, startY: t.clientY });
  beginGesture(ev);
}, { passive: false });

screen.addEventListener("touchmove", (ev) => {
  ev.preventDefault();
  for (const t of ev.changedTouches) {
    const prev = activeTouches.get(t.identifier) || { x: t.clientX, y: t.clientY, startX: t.clientX, startY: t.clientY };
    activeTouches.set(t.identifier, { x: t.clientX, y: t.clientY, startX: prev.startX, startY: prev.startY });
  }
  moveGesture(ev);
}, { passive: false });

screen.addEventListener("touchend", (ev) => {
  ev.preventDefault();
  endGesture(ev);
  for (const t of ev.changedTouches) activeTouches.delete(t.identifier);
}, { passive: false });

screen.addEventListener("touchcancel", (ev) => {
  buttonMask = dragLock ? 1 : 0;
  sendMouse(cursor.x, cursor.y, buttonMask);
  for (const t of ev.changedTouches) activeTouches.delete(t.identifier);
}, { passive: false });

function beginGesture(ev) {
  const count = ev.touches.length;
  const now = Date.now();
  if (scrollMode) {
    gesture = { kind: "native-scroll" };
    return;
  }
  if (count >= 2) {
    clearTimeout(gesture && gesture.timer);
    gesture = { kind: "native-viewport" };
    return;
  }
  if (mode === "touch") {
    if (count === 1) {
      const p = canvasPoint(ev.touches[0].clientX, ev.touches[0].clientY);
      cursor.x = p.x;
      cursor.y = p.y;
      gesture = { kind: "touch", x: p.x, y: p.y, moved: false, start: now, long: false };
      gesture.timer = setTimeout(() => {
        if (gesture && !gesture.moved) {
          gesture.long = true;
          buttonMask = 4;
          sendMouse(gesture.x, gesture.y, 4);
          setTimeout(() => sendMouse(gesture.x, gesture.y, 0), 40);
          buttonMask = 0;
        }
      }, 450);
    }
  } else {
    if (count === 1) {
      const double = now - lastTap < 280;
      gesture = { kind: double && !dragLock ? "drag" : "glide", lastX: ev.touches[0].clientX, lastY: ev.touches[0].clientY, moved: false };
      if (double) {
        dragLock = true;
        buttonMask = 1;
        sendMouse(cursor.x, cursor.y, 1);
      }
    }
  }
}

function moveGesture(ev) {
  if (!gesture) return;
  if (mode === "touch" && gesture.kind === "touch" && ev.touches.length === 1) {
    const p = canvasPoint(ev.touches[0].clientX, ev.touches[0].clientY);
    if (Math.hypot(p.x - gesture.x, p.y - gesture.y) > 6) {
      gesture.moved = true;
      if (!pointerDown) {
        pointerDown = true;
        buttonMask = 1;
        sendMouse(gesture.x, gesture.y, 1);
      }
    }
    gesture.x = p.x;
    gesture.y = p.y;
    if (gesture.moved) sendMouse(p.x, p.y, buttonMask);
  } else if (mode === "trackpad" && (gesture.kind === "glide" || gesture.kind === "drag") && ev.touches.length === 1) {
    const t = ev.touches[0];
    const zoom = Math.max(userZoom, 0.0001);
    const dx = ((t.clientX - gesture.lastX) * sensitivity * 2.2) / zoom;
    const dy = ((t.clientY - gesture.lastY) * sensitivity * 2.2) / zoom;
    if (Math.hypot(dx, dy) > 1.2) gesture.moved = true;
    gesture.lastX = t.clientX;
    gesture.lastY = t.clientY;
    const canvas = screen.querySelector("canvas") || demoCanvas;
    const maxX = canvas ? canvas.width - 1 : 1279;
    const maxY = canvas ? canvas.height - 1 : 799;
    cursor.x = Math.max(0, Math.min(maxX, cursor.x + dx));
    cursor.y = Math.max(0, Math.min(maxY, cursor.y + dy));
    placeCursor(cursor.x, cursor.y);
    sendMouse(cursor.x, cursor.y, dragLock ? 1 : buttonMask);
  }
}

function endGesture(ev) {
  if (!gesture) return;
  clearTimeout(gesture.timer);
  if (mode === "touch" && gesture.kind === "touch") {
    if (pointerDown) {
      pointerDown = false;
      buttonMask = 0;
      sendMouse(gesture.x, gesture.y, 0);
    } else if (!gesture.long && !gesture.moved) {
      sendMouse(gesture.x, gesture.y, 1);
      setTimeout(() => sendMouse(gesture.x, gesture.y, 0), 30);
    }
  }
  if (mode === "trackpad" && gesture.kind === "glide" && !gesture.moved && ev.touches.length === 0 && activeTouches.size <= 1) {
    const now = Date.now();
    if (ev.changedTouches.length === 1 && activeTouches.size <= 1) {
      sendMouse(cursor.x, cursor.y, 1);
      setTimeout(() => sendMouse(cursor.x, cursor.y, 0), 30);
      lastTap = now;
    }
  }
  if (mode === "trackpad" && gesture.kind === "drag" && dragLock && gesture.moved === false) {
    dragLock = false;
    buttonMask = 0;
    sendMouse(cursor.x, cursor.y, 0);
  }
  if (activeTouches.size === 0) gesture = null;
}

kb.addEventListener("keydown", (ev) => {
  ev.preventDefault();
  if (ev.key === "Enter") sendKeysym(KEYS.Return, "Enter", true);
  else if (ev.key === "Backspace") sendKeysym(KEYS.BackSpace, "Backspace", true);
  else if (ev.key === "Tab") sendKeysym(KEYS.Tab, "Tab", true);
  else if (ev.key === "Escape") sendKeysym(KEYS.Escape, "Escape", true);
  else if (ev.key.length === 1) typeText(ev.key);
});
kb.addEventListener("keyup", (ev) => {
  ev.preventDefault();
  if (ev.key === "Enter") sendKeysym(KEYS.Return, "Enter", false);
  else if (ev.key === "Backspace") sendKeysym(KEYS.BackSpace, "Backspace", false);
});

window.DC = {
  setMode(next) {
    mode = next;
    cursorEl.style.display = next === "trackpad" ? "block" : "none";
    if (next === "trackpad") placeCursor(cursor.x, cursor.y);
    post("mode", { mode: next });
  },
  setScale(next) {
    scaleMode = next;
    refit();
  },
  resetZoom() {
    refit();
  },
  applyViewport(zoom, nextPanX, nextPanY) {
    viewportManaged = true;
    userZoom = Number(zoom) || 1;
    panX = Number(nextPanX) || 0;
    panY = Number(nextPanY) || 0;
    applyTransform();
    if (demo) drawDemo();
    if (mode === "trackpad") placeCursor(cursor.x, cursor.y);
  },
  setScrollMode(enabled) {
    scrollMode = !!enabled;
  },
  scrollWheel(up) {
    scrollWheel(!!up);
  },
  nativeTouch(phase, x, y) {
    const touch = { clientX: Number(x) || 0, clientY: Number(y) || 0, identifier: 1 };
    if (phase === "began") {
      activeTouches.set(1, { x: touch.clientX, y: touch.clientY, startX: touch.clientX, startY: touch.clientY });
      beginGesture({ touches: [touch], changedTouches: [touch] });
    } else if (phase === "moved") {
      const prev = activeTouches.get(1) || { startX: touch.clientX, startY: touch.clientY };
      activeTouches.set(1, { x: touch.clientX, y: touch.clientY, startX: prev.startX, startY: prev.startY });
      moveGesture({ touches: [touch], changedTouches: [touch] });
    } else if (phase === "ended") {
      endGesture({ touches: [], changedTouches: [touch] });
      activeTouches.delete(1);
    } else if (phase === "cancel") {
      if (gesture && gesture.timer) clearTimeout(gesture.timer);
      buttonMask = dragLock ? 1 : 0;
      pointerDown = false;
      sendMouse(cursor.x, cursor.y, buttonMask);
      activeTouches.clear();
      gesture = null;
    }
  },
  setSensitivity(value) { sensitivity = Number(value) || 1; },
  refit,
  pasteClipboard(text) {
    const normalized = normalizeTypedText(String(text || "").replace(/\r\n/g, "\n").replace(/\r/g, "\n"));
    if (demo) {
      typeText(normalized);
      remoteClipboard = normalized;
      return;
    }
    if (rfb) rfb.clipboardPasteFrom(normalized);
    typeText(normalized);
  },
  captureFramebuffer() {
    const canvas = framebufferCanvas();
    capturedFramebuffer = "";
    if (!canvas || !canvas.width || !canvas.height) return 0;
    try {
      capturedFramebuffer = canvas.toDataURL("image/png");
    } catch (e) {
      capturedFramebuffer = "";
    }
    return capturedFramebuffer.length;
  },
  captureFramebufferChunk(offset, length) {
    const start = Math.max(0, Number(offset) || 0);
    const count = Math.max(0, Number(length) || 0);
    return capturedFramebuffer.slice(start, start + count);
  },
  requestRemoteClipboard() {
    post("clipboard", { text: remoteClipboard });
    return remoteClipboard;
  },
  typeClipboard(text) { typeText(text); },
  sendNamedKey(name, down) {
    const keysym = KEYS[name];
    if (!keysym) return;
    sendKeysym(keysym, CODES[name], down);
  },
  ctrlAltDel() {
    sendKeysym(KEYS.Control_L, "ControlLeft", true);
    sendKeysym(KEYS.Alt_L, "AltLeft", true);
    sendKeysym(KEYS.Delete, "Delete", true);
    sendKeysym(KEYS.Delete, "Delete", false);
    sendKeysym(KEYS.Alt_L, "AltLeft", false);
    sendKeysym(KEYS.Control_L, "ControlLeft", false);
  },
  focusKeyboard() { kb.focus(); },
  blurKeyboard() { kb.blur(); },
  nativeWSOpen(protocolName) {
    if (!nativeChannel) return;
    handshakeStage = "RFB server banner";
    nativeChannel.protocol = protocolName || "binary";
    nativeChannel.readyState = 1;
    nativeChannel.dispatch("open", { type: "open" });
    const queued = pendingNativeMessages;
    pendingNativeMessages = [];
    queued.forEach((base64) => nativeChannel.dispatch("message", { data: base64ToArrayBuffer(base64) }));
    setStatus("WebSocket open · handshaking RFB…");
  },
  nativeWSMessage(base64) {
    if (!nativeChannel) return;
    if (nativeChannel.readyState !== 1) {
      pendingNativeMessages.push(base64);
      return;
    }
    nativeChannel.dispatch("message", { data: base64ToArrayBuffer(base64) });
  },
  nativeWSClose(code, reason) {
    if (!nativeChannel) return;
    const closeCode = Number(code) || 1006;
    const closeReason = reason || "";
    nativeChannel.readyState = 3;
    nativeChannel.dispatch("close", { code: closeCode, reason: closeReason, wasClean: closeCode === 1000 });
    if (!connectedOnce) {
      clearWatchdog();
      setStatus("Closed (" + closeCode + ")" + (closeReason ? " · " + closeReason : "") + (hostLabel() ? " · " + hostLabel() : ""));
    }
  }
};

window.addEventListener("resize", () => refit());

if (demo) setupDemo();
else connectLive();
window.DC.setMode(initialMode);
window.DC.setScale(initialScale);
