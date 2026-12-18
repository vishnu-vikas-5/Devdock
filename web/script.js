(function () {
  var root = document.documentElement;

  // Theme toggle: system setting by default, then the user's choice.
  var toggle = document.querySelector(".theme-toggle");
  function currentTheme() {
    var set = root.getAttribute("data-theme");
    if (set) return set;
    return window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
  }
  if (toggle) {
    toggle.addEventListener("click", function () {
      var next = currentTheme() === "dark" ? "light" : "dark";
      root.setAttribute("data-theme", next);
      try { localStorage.setItem("devdock-theme", next); } catch (e) {}
    });
  }

  // Menu bar clock: the visitor's own time, like the real menu bar.
  var clock = document.querySelector("[data-clock]");
  if (clock) {
    var fmt;
    try {
      fmt = new Intl.DateTimeFormat(undefined, { weekday: "short", hour: "numeric", minute: "2-digit" });
    } catch (e) { fmt = null; }
    var tick = function () {
      if (fmt) clock.textContent = fmt.format(new Date()).replace(",", "");
    };
    tick();
    setInterval(tick, 15000);
  }

  // Open an FAQ answer when a link points at it, such as #first-open.
  function openFromHash() {
    var target = location.hash ? document.getElementById(location.hash.slice(1)) : null;
    if (target && target.tagName === "DETAILS") target.open = true;
  }
  window.addEventListener("hashchange", openFromHash);
  openFromHash();

  // Demo: step buttons switch the terminal; it also advances on its own
  // until someone clicks.
  var buttons = Array.prototype.slice.call(document.querySelectorAll(".steps button"));
  var panes = Array.prototype.slice.call(document.querySelectorAll(".term-body code"));
  var current = 0;
  var timer = null;
  var userChose = false;

  function show(i) {
    current = i;
    buttons.forEach(function (b, n) { b.setAttribute("aria-selected", n === i ? "true" : "false"); });
    panes.forEach(function (p, n) { p.hidden = n !== i; });
  }
  buttons.forEach(function (b, n) {
    b.addEventListener("click", function () {
      userChose = true;
      if (timer) { clearInterval(timer); timer = null; }
      show(n);
    });
  });

  var reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  if (buttons.length && !reduceMotion && "IntersectionObserver" in window) {
    var demo = document.getElementById("demo");
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) {
        if (e.isIntersecting && !timer && !userChose) {
          timer = setInterval(function () { show((current + 1) % buttons.length); }, 3800);
        } else if (!e.isIntersecting && timer) {
          clearInterval(timer);
          timer = null;
        }
      });
    }, { threshold: 0.4 });
    if (demo) io.observe(demo);
  }
})();
