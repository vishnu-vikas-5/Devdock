// Runs before first paint to apply a saved light/dark choice without a flash.
(function () {
  try {
    var saved = localStorage.getItem("devdock-theme");
    if (saved === "light" || saved === "dark") {
      document.documentElement.setAttribute("data-theme", saved);
    }
  } catch (e) { /* storage blocked: follow the system setting */ }
})();
