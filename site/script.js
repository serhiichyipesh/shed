const $ = (id) => document.getElementById(id);
const still = matchMedia("(prefers-reduced-motion: reduce)");

// The pile: finished worktrees leave, the rest falls to the floor
const pile = document.querySelector(".pile");
const clear = $("clear");
clear.hidden = false;

// Lower boxes land first, so nothing falls onto thin air
function dropIn() {
  pile.classList.remove("waiting");
  if (still.matches) return;
  const boxes = [...pile.children].map((box) => [box, +getComputedStyle(box).getPropertyValue("--y")]);
  boxes.sort((a, b) => a[1] - b[1]).forEach(([box], i) => {
    const timing = { duration: 760, delay: 150 + i * 95, fill: "backwards" };
    box.animate({ opacity: [0, 1, 1], offset: [0, 0.2, 1] }, timing);
    box.animate([
      { transform: "translateY(-260px)", easing: "cubic-bezier(0.5, 0, 1, 0.7)" },
      { transform: "translateY(0)", offset: 0.6, easing: "cubic-bezier(0, 0.5, 0.5, 1)" },
      { transform: "translateY(-12px)", offset: 0.76, easing: "cubic-bezier(0.5, 0, 1, 0.5)" },
      { transform: "translateY(0)", offset: 0.9 },
      { transform: "translateY(0)" },
    ], { ...timing, composite: "add" }); // on top of the box's own place in the pile
  });
}
// On a phone the pile is below the first screen, so it waits until you get there
if (!still.matches) {
  pile.classList.add("waiting");
  new IntersectionObserver((seen, watcher) => {
    if (!seen.some((entry) => entry.isIntersecting)) return;
    watcher.disconnect();
    dropIn();
  }, { threshold: 0.35 }).observe(pile);
}

clear.addEventListener("click", () => {
  const cleared = pile.classList.toggle("cleared");
  if (!cleared) dropIn();
  clear.textContent = cleared ? "Bring them back" : "Clear out 14.6 GB";
  $("state").textContent = cleared
    ? "14.6 GB freed. The other 3 are not finished, so they stay."
    : "9 example worktrees. The 6 amber ones are finished.";
});

// The video: the poster only, when the reader prefers less motion
const demo = $("demo");
const play = $("play");
const label = () => { play.textContent = demo.paused ? "Play" : "Pause"; };
demo.addEventListener("play", label);
demo.addEventListener("pause", label);
demo.addEventListener("loadedmetadata", () => { play.hidden = false; label(); });
play.addEventListener("click", () => (demo.paused ? demo.play() : demo.pause()));
if (still.matches) {
  demo.autoplay = false;
  demo.pause();
  demo.load(); // back to the poster
}

for (const button of document.querySelectorAll("[data-copy]")) {
  button.addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(button.dataset.copy);
      button.textContent = "Copied";
    } catch {
      getSelection().selectAllChildren(button.previousElementSibling);
      button.textContent = "Press ⌘C";
    }
    setTimeout(() => { button.textContent = "Copy"; }, 1800);
  });
}
