/* Launch countdown — counts down to an absolute instant (default: 2027-01-08 00:00 KST).
   The target is parsed with its explicit +09:00 offset, so every timezone sees the
   same moment. When the countdown reaches zero the section switches to its live state. */
(function () {
  var root = document.querySelector("[data-launch]");
  if (!root) return;

  var target = Date.parse(root.getAttribute("data-target") || "2027-01-08T00:00:00+09:00");
  if (!isFinite(target)) return;

  var countdown = root.querySelector("[data-launch-countdown]");
  var live = root.querySelector("[data-launch-live]");
  var fields = {
    days: root.querySelector('[data-unit="days"]'),
    hours: root.querySelector('[data-unit="hours"]'),
    minutes: root.querySelector('[data-unit="minutes"]'),
    seconds: root.querySelector('[data-unit="seconds"]')
  };

  function pad(value) {
    return value < 10 ? "0" + value : String(value);
  }

  var timer = 0;

  function render() {
    var remaining = target - Date.now();

    if (remaining <= 0) {
      root.classList.add("is-live");
      if (countdown) countdown.hidden = true;
      if (live) live.hidden = false;
      if (timer) {
        clearInterval(timer);
        timer = 0;
      }
      return;
    }

    var totalSeconds = Math.floor(remaining / 1000);
    var days = Math.floor(totalSeconds / 86400);
    var hours = Math.floor((totalSeconds % 86400) / 3600);
    var minutes = Math.floor((totalSeconds % 3600) / 60);
    var seconds = totalSeconds % 60;

    if (fields.days) fields.days.textContent = pad(days);
    if (fields.hours) fields.hours.textContent = pad(hours);
    if (fields.minutes) fields.minutes.textContent = pad(minutes);
    if (fields.seconds) fields.seconds.textContent = pad(seconds);
  }

  render();
  if (!root.classList.contains("is-live")) {
    timer = setInterval(render, 250);
  }
})();
