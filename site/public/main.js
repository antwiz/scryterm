// The page's motion, and nothing it needs to read: the markup is complete
// without this file. It reveals sections as they arrive, offers to copy the
// build commands, and starts the background field (field.js, on Three.js)
// when WebGL is there.

const root = document.documentElement;
const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;

// --- Reveals -------------------------------------------------------------------
// Hidden by the stylesheet only under .js, and shown again here. The head's
// timer shows everything if this file never gets this far.

window.revealing = true;
const reveals = [...document.querySelectorAll(".reveal")];
if (reduce || !("IntersectionObserver" in window)) {
  reveals.forEach((element) => element.classList.add("in"));
} else {
  const observer = new IntersectionObserver(
    (entries) => {
      for (const entry of entries) {
        if (!entry.isIntersecting) continue;
        entry.target.classList.add("in");
        observer.unobserve(entry.target);
      }
    },
    { rootMargin: "0px 0px -8% 0px" },
  );
  reveals.forEach((element) => observer.observe(element));
}

// --- Background field ------------------------------------------------------------

let field = null;
const accent = () => getComputedStyle(root).getPropertyValue("--accent").trim() || "#a690ff";

import("./field.js")
  .then(({ startField }) => {
    field = startField(document.getElementById("field"), { accent: accent(), still: reduce });
  })
  .catch(() => {});

addEventListener(
  "scroll",
  () => field?.setCalm(Math.min(1, scrollY / innerHeight)),
  { passive: true },
);

// --- Copy ---------------------------------------------------------------------------

for (const button of document.querySelectorAll(".copy-button")) {
  if (!navigator.clipboard) continue;
  button.hidden = false;
  button.addEventListener("click", async () => {
    const text = button.parentElement.querySelector("code").innerText.replace(/^❯ /gm, "");
    try {
      await navigator.clipboard.writeText(text);
      button.textContent = "Copied";
    } catch {
      button.textContent = "Select and copy";
    }
    setTimeout(() => (button.textContent = "Copy"), 1600);
  });
}
