// Plays Case in the notch: each part of the page asks it something, and it answers the way the app does.

// Case always answers in the notch at the top of the page
const stage = { notch: document.getElementById("notch"), content: document.getElementById("notch-content") };
const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;

const icons = {
  close: '<svg class="icon" viewBox="0 0 12 12" aria-hidden="true"><path d="M2.5 2.5l7 7M9.5 2.5l-7 7" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/></svg>',
  return: '<svg class="icon" viewBox="0 0 12 12" aria-hidden="true"><path d="M10 2.5v3.2a1.6 1.6 0 0 1-1.6 1.6H2.6M4.6 5.2L2.4 7.3l2.2 2.1" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>',
};

let state = {};
let run = 0;

class Stopped extends Error {}

function wait(ms, id) {
  return new Promise((resolve, reject) => {
    setTimeout(() => (id === run ? resolve() : reject(new Stopped())), calm ? 0 : ms);
  });
}

function render() {
  const s = state;
  let html = "";
  if (s.wings) {
    html = `<span class="bars"><i></i><i></i><i></i><i></i><i></i></span><span class="gap"></span><span class="timer">${s.wings}</span>`;
  } else if (s.card) {
    html = `<div class="card-body">${s.card}</div>`;
  } else if (s.question) {
    const dot = s.status === "working" ? "dot safelight pulse" : "dot muted";
    html += `<div class="line"><span class="${dot}"></span><span class="grow question">${s.question}</span>${icons.close}</div>`;
    if (s.chip) html += chip("under");
    if (s.answer) html += `<div class="answer under">${s.answer}</div>`;
    if (s.step) html += `<div class="step under" data-step="${s.step}">${s.step}</div>`;
    if (s.confirm) {
      html += `<div class="confirm under-confirm"><p>${s.confirm.title}</p><blockquote>${s.confirm.quote}</blockquote>
        <div class="buttons"><span>Don't send</span><span class="yes${s.confirm.pressed ? " pressed" : ""}">Send</span></div></div>`;
    }
    if (s.status === "done") html += '<div class="hint under">Tap <kbd>⌥⌘</kbd> to follow up · hold to talk</div>';
  } else if (s.listening) {
    const heard = s.listening.heard
      ? `<span class="grow heard">${s.listening.heard}</span>`
      : '<span class="grow heard waiting">Listening…</span>';
    html += `<div class="line"><span class="dot listening pulse"></span>${heard}<span class="soundbars"><i></i><i></i><i></i><i></i><i></i></span></div>`;
  } else if (s.input) {
    if (s.chip) html += chip("under");
    const typed = s.input.text
      ? `${s.input.text}<span class="typing-caret"></span>`
      : `<span class="typing-caret"></span><span class="placeholder">${s.input.placeholder}</span>`;
    html += `<div class="line"><span class="dot"></span><span class="grow input">${typed}</span>${icons.return}</div>`;
  }
  const { notch, content } = stage;
  // Keep the step's entrance animation from replaying on every streamed word
  const before = content.querySelector(".step")?.dataset.step;
  content.innerHTML = html;
  const step = content.querySelector(".step");
  if (step && step.dataset.step === before) step.style.animation = "none";

  notch.classList.toggle("wings", !!s.wings);
  notch.classList.toggle("open", !!s.open);
  notch.style.height = s.open ? `${content.scrollHeight}px` : "";
}

function chip(place) {
  return `<div class="chip ${place}"><span class="chip-thumb"></span>Screenshot</div>`;
}

function set(change) {
  Object.assign(state, change);
  render();
}

async function type(text, id, into = (t) => set({ input: { ...state.input, text: t } })) {
  let typed = "";
  for (const letter of text) {
    typed += letter;
    into(typed);
    await wait(letter === " " ? 70 : 38 + Math.random() * 40, id);
  }
}

async function stream(answer, id) {
  const words = answer.split(" ");
  for (let i = 1; i <= words.length; i++) {
    set({ answer: words.slice(0, i).join(" ") });
    await wait(55 + Math.random() * 45, id);
  }
}

async function ask(question, id, placeholder = "Ask Case") {
  set({ open: true, question: "", answer: "", step: "", confirm: null, status: null, input: { text: "", placeholder } });
  await wait(650, id);
  await type(question, id);
  await wait(380, id);
  set({ question, input: null, status: "working" });
}

// Hold ⌥⌘ and talk: the words arrive as they're heard, then Case starts on them
async function listen(question, id) {
  set({ open: true, question: "", answer: "", step: "", confirm: null, status: null, input: null, chip: false, listening: { heard: "" } });
  await wait(900, id);
  const words = question.split(" ");
  for (let i = 1; i <= words.length; i++) {
    set({ listening: { heard: words.slice(0, i).join(" ") } });
    await wait(260 + Math.random() * 120, id);
  }
  await wait(500, id);
  set({ listening: null, question, status: "working" });
}

async function think(steps, id) {
  for (const step of steps) {
    set({ step });
    await wait(1150, id);
  }
}

async function answer(text, id) {
  set({ step: "" });
  await stream(text, id);
  set({ status: "done" });
}

// ———— What each part of the page asks ————

let opened = false;

const scenes = {
  async hero(id) {
    // The first time, wait for the opening: the lamp, then the name, then Case
    await wait(opened ? 600 : 2000, id);
    opened = true;
    await ask("Summarise this page", id);
    await think(["Reading Google Chrome"], id);
    await answer("It’s the lease for <strong>Flat 4B in Koramangala</strong>: ₹38,000 a month from 1 January, for 11 months, with two months’ deposit. You can leave with one month’s notice after the first six.", id);
  },

  async work(id) {
    const keys = document.getElementById("keys");
    await wait(500, id);
    keys.classList.add("held");
    try {
      await listen("Text Devansh I’m running late", id);
    } finally {
      keys.classList.remove("held");
    }
    await think(["Opening Messages", "Typing in Messages"], id);
    set({ step: "", confirm: { title: "Send this to Devansh?", quote: "I'm running late, be there in 15" } });
    await wait(1700, id);
    set({ confirm: { ...state.confirm, pressed: true } });
    await wait(220, id);
    set({ confirm: null });
    await answer("Sent to Devansh.", id);
  },

  async screen(id) {
    await ask("What does this error mean?", id);
    await think(["Reading Xcode"], id);
    await answer("Swift won’t turn a <strong>CGFloat</strong> into a <strong>Double</strong> inside a tuple. Line 162 builds <code>(element, size)</code> from a CGFloat, but <code>best</code> holds a Double. Wrap it as <code>Double(width * height)</code> and it builds.", id);
  },

  async remember(id) {
    await ask("How much did I spend in October?", id);
    await think(["Searching your notes", "Adding up 23 bills"], id);
    await answer("<strong>₹41,280</strong> across 23 bills and receipts. Rent was the biggest at ₹28,000, then Swiggy at ₹4,310.", id);
  },

  async remind(id) {
    await ask("Remind me if Priya hasn’t replied by five", id);
    await think(["Setting a reminder"], id);
    await answer("Done. If Priya hasn’t replied by 5 pm, I’ll tell you here.", id);
  },

  async live(id) {
    await listen("What’s on my calendar tomorrow?", id);
    await think(["Reading Calendar"], id);
    await answer("Two things: the <strong>design review at 11</strong>, and dinner with Priya at 8. You’re free from 2 to 6.", id);
  },

  // Everything else the notch shows, one at a time, while the matching card lights up
  async states(id) {
    const shelf = document.querySelector(".shelf");
    const light = (name) => {
      shelf.classList.add("playing");
      shelf.querySelectorAll("figure").forEach((f) => f.classList.toggle("live", f.dataset.card === name));
    };
    try {
      for (let seconds = 724; ; ) {
        light("wings");
        for (let t = 0; t < 5; t++, seconds++) {
          set({ open: false, card: null, wings: `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}` });
          await wait(1000, id);
        }
        set({ wings: null });
        for (const name of ["notice", "reminder", "confirm"]) {
          light(name);
          set({ open: true, card: cards[name] });
          await wait(3400, id);
          set({ open: false });
          await wait(420, id);
          set({ card: null });
        }
      }
    } finally {
      shelf.classList.remove("playing");
      shelf.querySelectorAll("figure").forEach((f) => f.classList.remove("live"));
    }
  },

  async specs(id) {
    await ask("Does my stuff leave this Mac?", id);
    await think(["Checking what I keep"], id);
    await answer("Only what a question needs. Your notes, files and history stay here, passwords, card numbers and keys are hidden before Claude sees anything, and SSH keys and <code>.env</code> files are off limits.", id);
  },

  async build(id) {
    await ask("How do I get you on my Mac?", id);
    await think(["Reading the README"], id);
    await answer("Run <code>xcodegen</code>, open <code>Case.xcodeproj</code> and press <strong>⌘R</strong>. I’ll walk you through each permission right here, one at a time.", id);
  },

  async screenshot(id) {
    await wait(300, id);
    set({ open: true, chip: true, question: "", answer: "", step: "", status: null, input: { text: "", placeholder: "Ask about this screenshot" } });
    await wait(1100, id);
    await type("why did this fail?", id);
    await wait(380, id);
    set({ question: "why did this fail?", input: null, status: "working" });
    await think(["Looking at the screenshot"], id);
    await answer("The build stopped on one error in <strong>Scroll.swift</strong>: a CGFloat where a Double is expected. Wrap the size in <code>Double(...)</code> and build again.", id);
  },
};

const cards = {
  notice: `<div class="row"><span class="dot safelight"></span><div><p class="title"><span class="from">From Downloads:</span> IndiGo BLR → DEL, 12 Dec</p><p class="detail">Booking · ₹6,240 · noted</p></div><span class="ghost">Undo</span></div>`,
  reminder: `<div class="row"><span class="dot safelight"></span><div><p class="title">Reply to Priya</p><p class="detail">You opened Slack</p></div></div><div class="buttons"><span class="ghost">Snooze 10 min</span><span class="primary">Done</span></div>`,
  confirm: `<div class="row"><span class="dot"></span><div><p class="title">Send this to Devansh?</p><p class="quote">I’m running late, be there in 15</p></div></div><div class="buttons"><span class="ghost">Don’t send</span><span class="primary">Send</span></div>`,
};

// ———— Which part of the page is in front of you ————

let current = null;

async function show(name, again = false) {
  if (name === current && !again) return;
  current = name;
  const id = ++run;
  for (const step of document.querySelectorAll(".feature")) {
    if (scenes[name] && document.querySelector(`.feature[data-name="${name}"]`)) step.classList.toggle("active", step.dataset.name === name);
  }
  if (state.open) {
    set({ open: false });
    try { await wait(360, id); } catch { return; }
  }
  state = {};
  render();
  const scene = scenes[name];
  if (!scene) return;
  try {
    await scene(id);
  } catch (error) {
    if (!(error instanceof Stopped)) throw error;
  }
}

const watching = new IntersectionObserver((entries) => {
  for (const entry of entries) {
    if (entry.isIntersecting) show(entry.target.dataset.scene);
  }
}, { rootMargin: "-45% 0px -50% 0px" });

document.querySelectorAll("[data-scene]").forEach((part) => watching.observe(part));

addEventListener("resize", () => render());

// ———— Hold ⌥⌘ on this page, and Case listens ————

let holding = false;
addEventListener("keydown", (event) => {
  if (holding || !(event.altKey && event.metaKey) || !["Alt", "Meta"].includes(event.key)) return;
  holding = true;
  show("live", true);
});
addEventListener("keyup", (event) => {
  if (event.key === "Alt" || event.key === "Meta") holding = false;
});

// ———— The menu bar: a clock, and solid once you've left the desktop ————

const clock = document.getElementById("clock");
function tick() {
  const now = new Date();
  const day = now.toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short" });
  const time = now.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
  clock.textContent = `${day}  ${time}`;
}
tick();
setInterval(tick, 15000);

const menubar = document.querySelector(".menubar");
const desktop = document.querySelector(".display");
new IntersectionObserver(([entry]) => {
  menubar.classList.toggle("solid", !entry.isIntersecting);
}, { rootMargin: "-40px 0px 0px 0px", threshold: 0.12 }).observe(desktop);

// ———— Each Mac screen is drawn at 1120 × 700, then scaled to its frame ————

const fitting = new ResizeObserver((entries) => {
  for (const entry of entries) {
    entry.target.firstElementChild.style.setProperty("--fit", entry.contentRect.width / 1120);
  }
});
document.querySelectorAll(".screen-frame").forEach((frame) => fitting.observe(frame));
