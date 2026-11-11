// The page's motion: smooth scrolling (Lenis), scroll-driven scenes
// (GSAP ScrollTrigger), type effects (SplitText, ScrambleText) and the WebGL
// background (field.js, on Three.js).
//
// The markup is complete without any of it. Everything here either animates
// what is already on the page or hides something only to show it again, and
// every scene is built inside gsap.matchMedia, so reduced motion -- or a
// window resized across a breakpoint -- reverts it to the page as written.

const { gsap, ScrollTrigger, SplitText, ScrambleTextPlugin, Lenis } = window;
const root = document.documentElement;

if (!gsap || !ScrollTrigger || !SplitText || !ScrambleTextPlugin) {
  root.classList.add("ready");
} else {
  run();
}

function run() {
  gsap.registerPlugin(ScrollTrigger, SplitText, ScrambleTextPlugin);

  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const finePointer = matchMedia("(pointer: fine)").matches;
  const BLOCKS = "░▒▓█▚▞";

  // --- Smooth scrolling --------------------------------------------------------

  let lenis = null;
  if (!reduce && Lenis) {
    lenis = new Lenis({ lerp: 0.1 });
    lenis.on("scroll", ScrollTrigger.update);
    gsap.ticker.add((time) => lenis.raf(time * 1000));
    gsap.ticker.lagSmoothing(0);
  }

  function go(target) {
    if (lenis) return lenis.scrollTo(target, { duration: 1.4 });
    const top = typeof target === "number" ? target : target.getBoundingClientRect().top + scrollY;
    scrollTo({ top, behavior: "auto" });
  }

  document.addEventListener("click", (event) => {
    const link = event.target.closest('a[href^="#"]');
    if (!link) return;
    const id = link.getAttribute("href");
    const target = id === "#top" ? 0 : document.querySelector(id);
    if (target == null) return;
    event.preventDefault();
    go(target);
  });

  // --- Background field --------------------------------------------------------

  const railButtons = [...document.querySelectorAll(".rail button")];
  const themes = railButtons.map((button) => ({ button, ...button.dataset }));
  let field = null;

  import("./field.js")
    .then(({ startField }) => {
      field = startField(document.getElementById("field"), { accent: themes[current].accent, still: reduce });
    })
    .catch(() => { /* No WebGL, or Three.js did not load: the page has a plain background. */ });

  // --- Top bar and progress ----------------------------------------------------

  const bar = document.querySelector(".bar");
  const progress = gsap.quickSetter(".progress span", "scaleX");
  ScrollTrigger.create({
    start: 0,
    end: "max",
    onUpdate(self) {
      const y = self.scroll();
      progress(self.progress);
      bar.classList.toggle("scrolled", y > 40);
      bar.classList.toggle("away", self.direction === 1 && y > 500);
      field?.setCalm(Math.min(1, y / innerHeight));
    },
  });

  // --- Themes ------------------------------------------------------------------

  const shot = document.getElementById("shot");
  const canvas = document.querySelector(".dissolve");
  const nameEl = document.querySelector(".theme-name");
  const descEl = document.querySelector(".theme-desc");
  const last = themes.length - 1;
  let current = 0;
  let dissolve = null;
  let tour = null;      // the pinned ScrollTrigger, when motion is allowed
  const shown = { p: 0 };

  function select(index) {
    if (index === current) return;
    current = index;
    const theme = themes[index];
    railButtons.forEach((b, i) => {
      b.setAttribute("aria-selected", String(i === index));
      b.tabIndex = i === index ? 0 : -1;
    });
    shot.alt = theme.alt;
    canvas.setAttribute("aria-label", theme.alt);
    descEl.textContent = theme.desc;
    field?.setAccent(theme.accent);
    if (reduce) {
      nameEl.textContent = theme.name;
      root.style.setProperty("--accent", theme.accent);
      return;
    }
    gsap.to(nameEl, { duration: 0.7, scrambleText: { text: theme.name, chars: BLOCKS, speed: 0.8 } });
    gsap.fromTo(descEl, { autoAlpha: 0, y: 10 }, { autoAlpha: 1, y: 0, duration: 0.6, ease: "power3.out" });
    gsap.to(root, { "--accent": theme.accent, duration: 0.9, ease: "power2.out" });
  }

  function setTheme(p) {
    shown.p = p;
    dissolve?.set(p);
    select(Math.round(p));
  }

  railButtons.forEach((button, index) => {
    button.tabIndex = index === 0 ? 0 : -1;
    button.addEventListener("click", () => {
      if (tour) return go(tour.start + (tour.end - tour.start) * (index / last));
      if (reduce) return setTheme(index);
      gsap.to(shown, { p: index, duration: 1.1, ease: "power2.inOut", onUpdate: () => setTheme(shown.p) });
    });
    button.addEventListener("keydown", (event) => {
      const step = { ArrowRight: 1, ArrowLeft: -1 }[event.key];
      if (!step) return;
      const next = railButtons[(index + step + themes.length) % themes.length];
      next.focus();
      next.click();
    });
  });

  // The screenshots dissolve into each other a block at a time, drawn into a
  // canvas only when the scroll position moves. Until all five have loaded,
  // the plain image stands in.
  const images = themes.map((theme) => Object.assign(new Image(), { src: theme.src }));
  Promise.all(images.map((image) => image.decode()))
    .then(() => {
      dissolve = new Dissolve(canvas, images, themes.map((t) => t.accent));
      canvas.setAttribute("aria-label", themes[current].alt);
      canvas.hidden = false;
      shot.hidden = true;
      new ResizeObserver(() => dissolve.resize()).observe(canvas);
      dissolve.resize();
      dissolve.set(shown.p);
    })
    .catch(() => { /* A screenshot failed to load: keep the plain image and the instant switch. */ });

  // --- Intro -------------------------------------------------------------------

  document.fonts.ready.then(() => {
    root.classList.add("ready");
    if (!reduce) intro();
    scenes();
  });

  function intro() {
    const split = SplitText.create(".hero h1", { type: "words,chars", mask: "words" });
    gsap.timeline({ defaults: { ease: "expo.out" }, onComplete: () => split.revert() })
      .to(".hero .eyebrow", { duration: 1.2, scrambleText: { text: "{original}", chars: BLOCKS, speed: 0.5 } }, 0)
      .from(split.chars, { yPercent: 115, duration: 1.2, stagger: 0.018 }, 0.1)
      .from(".hero .lede", { y: 24, autoAlpha: 0, duration: 1.1 }, 0.55)
      .from(".hero .actions > *", { y: 20, autoAlpha: 0, duration: 1, stagger: 0.08 }, 0.7)
      .from(".hero .fine, .scroll-hint", { autoAlpha: 0, duration: 1 }, 0.95)
      .from(".floater", {
        scale: 0,
        autoAlpha: 0,
        rotate: () => gsap.utils.random(-30, 30),
        duration: 1.3,
        ease: "back.out(1.7)",
        stagger: 0.12,
      }, 0.6);
  }

  // --- Scenes ------------------------------------------------------------------

  function scenes() {
    const mm = gsap.matchMedia();
    mm.add(
      { motion: "(prefers-reduced-motion: no-preference)", wide: "(min-width: 900px)" },
      ({ conditions }) => {
        if (!conditions.motion) return;
        // In page order: ScrollTrigger lays pins out in the order they are
        // made, so a pin made before one above it starts in the wrong place.
        const cleanups = [hero(), themeTour(), conditions.wide ? castGallery() : castGrid(), agents(), reveals()];
        return () => cleanups.forEach((cleanup) => cleanup?.());
      },
    );
    pointerEffects();
    footer();
    copyButtons();
    addEventListener("load", () => ScrollTrigger.refresh());
  }

  function hero() {
    gsap.to(".floater", {
      yPercent: (i, el) => -140 * el.dataset.depth,
      ease: "none",
      scrollTrigger: { trigger: ".hero", start: "top top", end: "bottom top", scrub: true },
    });
    gsap.to(".hero-copy", {
      yPercent: -18,
      opacity: 0.15,
      ease: "none",
      scrollTrigger: { trigger: ".hero", start: "top top", end: "bottom top", scrub: true },
    });
  }

  function themeTour() {
    // The window rises out of the page tilted back, and lands flat as the
    // section reaches the top.
    gsap.fromTo(".frame",
      { rotateX: 40, scale: 0.8, yPercent: 10 },
      {
        rotateX: 0, scale: 1, yPercent: 0, ease: "none",
        scrollTrigger: { trigger: ".themes", start: "top bottom", end: "top top", scrub: true },
      });
    gsap.from(".themes-head > *", {
      y: 40, autoAlpha: 0, duration: 1, ease: "expo.out", stagger: 0.1,
      scrollTrigger: { trigger: ".themes", start: "top 70%", once: true },
    });

    // Then it pins, and the scroll walks through the themes. Each theme
    // holds for a stretch at either end of its segment, so the page rests on
    // one rather than always sitting mid-dissolve.
    tour = ScrollTrigger.create({
      trigger: ".themes-pin",
      pin: true,
      start: "top top",
      end: () => `+=${innerHeight * last * 0.75}`,
      onUpdate(self) {
        const raw = self.progress * last;
        const segment = Math.min(Math.floor(raw), last - 1);
        const t = gsap.utils.clamp(0, 1, (raw - segment - 0.2) / 0.6);
        setTheme(segment + gsap.parseEase("power1.inOut")(t));
      },
    });
    return () => { tour = null; };
  }

  function castGallery() {
    const section = document.querySelector(".cast");
    section.classList.add("is-horizontal");
    const track = section.querySelector(".cast-track");
    const counter = section.querySelector(".counter .now");
    const cards = gsap.utils.toArray(".card", track);
    const distance = () => track.scrollWidth - innerWidth;

    const slide = gsap.to(track, {
      x: () => -distance(),
      ease: "none",
      scrollTrigger: {
        trigger: ".cast-pin",
        pin: true,
        start: "top top",
        end: () => `+=${distance()}`,
        scrub: 0.8,
        invalidateOnRefresh: true,
        onUpdate(self) {
          counter.textContent = String(Math.round(self.progress * (cards.length - 1)) + 1).padStart(2, "0");
        },
      },
    });
    // Cards swing in from the right edge as the gallery brings them on.
    for (const card of cards) {
      gsap.from(card, {
        rotateY: -32, xPercent: 18, opacity: 0.3, ease: "none",
        scrollTrigger: { trigger: card, containerAnimation: slide, start: "left right", end: "left 60%", scrub: true },
      });
    }
    return () => section.classList.remove("is-horizontal");
  }

  function castGrid() {
    const cards = gsap.utils.toArray(".card");
    gsap.set(cards, { y: 50, autoAlpha: 0 });
    ScrollTrigger.batch(cards, {
      start: "top 92%",
      once: true,
      onEnter: (batch) => gsap.to(batch, { y: 0, autoAlpha: 1, duration: 1, ease: "expo.out", stagger: 0.08 }),
    });
  }

  function agents() {
    const section = document.querySelector(".agents");
    const q = gsap.utils.selector(section);
    const steps = q(".steps li");
    section.classList.add("is-playing");

    // Step boundaries in timeline seconds; the list follows the playhead.
    const marks = [0, 1.6, 3.5, 5, 6.8];
    const mark = () => {
      const t = tl.time();
      const at = marks.findLastIndex((m) => t >= m - 0.01);
      steps.forEach((step, i) => step.classList.toggle("on", i === at));
    };

    // The list follows the timeline, not the scroll: scrubbing eases the
    // playhead after the scroll position, and the two disagree until it lands.
    const tl = gsap.timeline({
      defaults: { ease: "none" },
      onUpdate: () => mark(),
      scrollTrigger: { trigger: ".agents-pin", pin: true, start: "top top", end: "+=320%", scrub: 0.6 },
    });

    // Typing is a clip that opens a character at a time, so it scrubs both
    // ways and never reflows the line.
    const type = (selector, at, duration = 0.9) => {
      const el = q(selector)[0];
      tl.fromTo(el, { clipPath: "inset(0 100% 0 0)" },
        { clipPath: "inset(0 0% 0 0)", ease: `steps(${el.textContent.length})`, duration }, at);
    };
    const appear = (selector, at, duration = 0.3) =>
      tl.fromTo(q(selector), { autoAlpha: 0, y: 6 }, { autoAlpha: 1, y: 0, duration, stagger: 0.12 }, at);

    type(".user .type", 0.1, 1);
    appear(".say-1", 1.2);
    type(".cmd-1 .type", 1.6);
    tl.fromTo(".pane-dev",
      { width: "0%", paddingLeft: 0, paddingRight: 0, autoAlpha: 0 },
      { width: "44%", paddingLeft: 16, paddingRight: 16, autoAlpha: 1, duration: 0.8, ease: "power2.inOut" }, 2.6);
    appear(".out-id", 2.8);
    appear(".dev-lines .ln", 3.5, 0.2);
    tl.fromTo(".pane-sprite", { scale: 0, autoAlpha: 0 }, { scale: 1, autoAlpha: 1, duration: 0.4, ease: "back.out(2)" }, 3.6);
    appear(".say-2", 5);
    type(".cmd-2 .type", 5.3);
    appear(".out-read", 6.3);
    appear(".say-3", 6.8);
    tl.fromTo(".badge", { scale: 0 }, { scale: 1, duration: 0.3, ease: "back.out(3)" }, 7);
    tl.fromTo(".toast", { autoAlpha: 0, x: 50, scale: 0.94 }, { autoAlpha: 1, x: 0, scale: 1, duration: 0.6, ease: "power3.out" }, 7.1);
    tl.to({}, { duration: 0.8 });
    mark();

    return () => {
      section.classList.remove("is-playing");
      steps.forEach((step) => step.classList.remove("on"));
    };
  }

  function reveals() {
    for (const heading of document.querySelectorAll("h2.reveal")) {
      SplitText.create(heading, {
        type: "lines",
        mask: "lines",
        autoSplit: true,
        onSplit: (self) => gsap.from(self.lines, {
          yPercent: 110, duration: 1.2, ease: "expo.out", stagger: 0.1,
          scrollTrigger: { trigger: heading, start: "top 88%", once: true },
        }),
      });
    }
    for (const eyebrow of document.querySelectorAll("section:not(.hero, .themes) .eyebrow")) {
      gsap.to(eyebrow, {
        duration: 1, scrambleText: { text: "{original}", chars: BLOCKS, speed: 0.6 },
        scrollTrigger: { trigger: eyebrow, start: "top 90%", once: true },
      });
    }
    for (const intro of document.querySelectorAll(".intro")) {
      gsap.from(intro, {
        y: 30, autoAlpha: 0, duration: 1.1, ease: "expo.out",
        scrollTrigger: { trigger: intro, start: "top 90%", once: true },
      });
    }
    const tiles = gsap.utils.toArray(".bento .tile, .install .tile");
    gsap.set(tiles, { y: 60, autoAlpha: 0 });
    ScrollTrigger.batch(tiles, {
      start: "top 90%",
      once: true,
      onEnter: (batch) => gsap.to(batch, { y: 0, autoAlpha: 1, duration: 1.1, ease: "expo.out", stagger: 0.09 }),
    });

    // The stylesheet tile recolours itself, the way saving a theme does.
    const tile = document.querySelector(".tile-wide");
    const value = tile.querySelector(".accent-value");
    const colors = ["#ec9ab2", "#ff2e88", "#8fc79a", "#9ac4e8", "#d9a441"];
    const cycle = gsap.timeline({ repeat: -1, paused: true });
    for (const color of colors) {
      cycle
        .to(value, { duration: 0.6, scrambleText: { text: color, chars: "0123456789abcdef", speed: 1 } }, "+=1.8")
        .to(tile, { "--accent": color, duration: 0.6 }, "<");
    }
    ScrollTrigger.create({
      trigger: tile,
      onToggle: (self) => (self.isActive ? cycle.play() : cycle.pause()),
    });
    return () => { cycle.kill(); tile.style.removeProperty("--accent"); value.textContent = "#d9a441"; };
  }

  // --- Pointer -----------------------------------------------------------------

  function pointerEffects() {
    // Spotlights follow the pointer over tiles and cards.
    for (const el of document.querySelectorAll(".tile, .card")) {
      el.addEventListener("pointermove", (event) => {
        const box = el.getBoundingClientRect();
        el.style.setProperty("--mx", `${event.clientX - box.left}px`);
        el.style.setProperty("--my", `${event.clientY - box.top}px`);
      });
    }
    if (reduce || !finePointer) return;

    // Hero sprites drift against the pointer, nearer ones further.
    const floaters = gsap.utils.toArray(".floater").map((el) => ({
      x: gsap.quickTo(el, "x", { duration: 1.4, ease: "power3" }),
      y: gsap.quickTo(el, "y", { duration: 1.4, ease: "power3" }),
      depth: Number(el.dataset.depth),
    }));
    addEventListener("pointermove", (event) => {
      const nx = event.clientX / innerWidth - 0.5;
      const ny = event.clientY / innerHeight - 0.5;
      for (const f of floaters) { f.x(nx * -70 * f.depth); f.y(ny * -50 * f.depth); }
    }, { passive: true });

    // Buttons lean towards the pointer.
    for (const el of document.querySelectorAll(".magnetic")) {
      const x = gsap.quickTo(el, "x", { duration: 0.5, ease: "power3" });
      const y = gsap.quickTo(el, "y", { duration: 0.5, ease: "power3" });
      el.addEventListener("pointermove", (event) => {
        const box = el.getBoundingClientRect();
        x((event.clientX - box.left - box.width / 2) * 0.3);
        y((event.clientY - box.top - box.height / 2) * 0.45);
      });
      el.addEventListener("pointerleave", () => { x(0); y(0); });
    }

    // A card's sprite leans after the pointer.
    for (const card of document.querySelectorAll(".card")) {
      const img = card.querySelector("img");
      const x = gsap.quickTo(img, "x", { duration: 0.8, ease: "power3" });
      const y = gsap.quickTo(img, "y", { duration: 0.8, ease: "power3" });
      card.addEventListener("pointermove", (event) => {
        const box = card.getBoundingClientRect();
        x(((event.clientX - box.left) / box.width - 0.5) * 24);
        y(((event.clientY - box.top) / box.height - 0.5) * 16);
      });
      card.addEventListener("pointerleave", () => { x(0); y(0); });
    }
  }

  // --- Footer ------------------------------------------------------------------

  function footer() {
    const sprites = gsap.utils.toArray(".shelf img");
    for (const img of sprites) {
      img.addEventListener("pointerenter", () => {
        if (!gsap.isTweening(img)) gsap.to(img, { y: -22, duration: 0.22, ease: "power2.out", yoyo: true, repeat: 1 });
      });
    }
    if (reduce) return;
    gsap.from(sprites, {
      y: -140, autoAlpha: 0, duration: 1.2, ease: "bounce.out", stagger: 0.08,
      scrollTrigger: { trigger: ".foot", start: "top 85%", once: true },
    });
    const split = SplitText.create(".wordmark", { type: "chars", mask: "chars", charsClass: "wm" });
    gsap.from(split.chars, {
      yPercent: 100, duration: 1.3, ease: "expo.out", stagger: 0.05,
      scrollTrigger: { trigger: ".wordmark", start: "top 95%", once: true },
    });
  }

  function copyButtons() {
    for (const button of document.querySelectorAll(".copy")) {
      button.addEventListener("click", async () => {
        const text = button.previousElementSibling.textContent
          .split("\n").map((line) => line.replace(/^❯ /, "")).join("\n");
        try {
          await navigator.clipboard.writeText(text);
          button.textContent = "Copied";
        } catch {
          button.textContent = "Select it";
        }
        setTimeout(() => { button.textContent = "Copy"; }, 1600);
      });
    }
  }
}

// One screenshot dissolving into the next a block at a time, the blocks
// swept roughly left to right, with a front of the incoming theme's accent
// lighting just ahead of the change.
class Dissolve {
  constructor(canvas, images, accents) {
    this.canvas = canvas;
    this.ctx = canvas.getContext("2d");
    this.images = images;
    this.accents = accents;
    this.p = 0;
    // The frame is as tall as the tallest screenshot; shorter ones centre.
    this.aspect = Math.min(...images.map((image) => image.naturalWidth / image.naturalHeight));
  }

  resize() {
    const dpr = Math.min(devicePixelRatio || 1, 2);
    const width = Math.round(this.canvas.clientWidth * dpr);
    if (!width) return;
    this.canvas.width = width;
    this.canvas.height = Math.round(width / this.aspect);
    this.size = Math.max(4, Math.round(14 * dpr));
    this.cols = Math.ceil(this.canvas.width / this.size);
    this.rows = Math.ceil(this.canvas.height / this.size);

    let seed = 20240607;
    const random = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
    this.order = new Float32Array(this.cols * this.rows);
    for (let y = 0; y < this.rows; y++) {
      for (let x = 0; x < this.cols; x++) {
        this.order[y * this.cols + x] = 0.98 * (0.55 * random() + 0.45 * (x / Math.max(1, this.cols - 1)));
      }
    }
    this.draw();
  }

  set(p) {
    if (p === this.p) return;
    this.p = p;
    this.draw();
  }

  placement(image) {
    const scale = this.canvas.width / image.naturalWidth;
    const height = image.naturalHeight * scale;
    return { scale, top: (this.canvas.height - height) / 2, height };
  }

  block(image, x, y) {
    const { ctx, size } = this;
    const at = this.placement(image);
    const dx = x * size, dy = y * size;
    const w = Math.min(size, this.canvas.width - dx);
    const h = Math.min(size, this.canvas.height - dy);
    ctx.clearRect(dx, dy, w, h);
    const top = Math.max(dy, at.top);
    const bottom = Math.min(dy + h, at.top + at.height);
    if (bottom <= top) return;
    ctx.drawImage(image,
      dx / at.scale, (top - at.top) / at.scale, w / at.scale, (bottom - top) / at.scale,
      dx, top, w, bottom - top);
  }

  draw() {
    if (!this.order) return;
    const { ctx, canvas, images, size, cols } = this;
    const last = images.length - 1;
    const p = Math.min(Math.max(this.p, 0), last);
    const from = Math.min(Math.floor(p), last - 1);
    const f = p - from;

    ctx.clearRect(0, 0, canvas.width, canvas.height);
    const a = images[from];
    const at = this.placement(a);
    ctx.drawImage(a, 0, at.top, canvas.width, at.height);
    if (f <= 0) return;

    const b = images[from + 1];
    const front = 0.08;
    ctx.fillStyle = this.accents[from + 1];
    for (let k = 0; k < this.order.length; k++) {
      const t = this.order[k];
      if (t >= f + front) continue;
      const x = k % cols, y = (k / cols) | 0;
      if (t < f) {
        this.block(b, x, y);
      } else {
        const top = Math.max(y * size, at.top);
        const bottom = Math.min((y + 1) * size, at.top + at.height);
        if (bottom <= top) continue;
        ctx.globalAlpha = (1 - (t - f) / front) * 0.7;
        ctx.fillRect(x * size, top, size, bottom - top);
        ctx.globalAlpha = 1;
      }
    }
  }
}
