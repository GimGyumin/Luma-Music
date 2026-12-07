// Client-side search for the Luma Music support site.
// Loads search-{lang}.json, ranks title/summary/keyword matches above body matches,
// and announces results to assistive technology through a live region.
(function () {
  var script = document.currentScript;
  if (!script) return;
  var indexURL = script.dataset.index;
  var emptyText = script.dataset.empty || "No results.";
  var countLabel = script.dataset.count || "documents";
  var input = document.getElementById("q");
  var results = document.getElementById("results");
  var status = document.getElementById("status");
  if (!input || !results) return;

  var docs = null;
  var loading = false;

  function escapeHTML(s) {
    return s.replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  function normalize(s) {
    return (s || "").toLowerCase().normalize("NFC");
  }

  function score(doc, terms) {
    var title = normalize(doc.t);
    var summary = normalize(doc.s);
    var keywords = normalize(doc.k);
    var body = normalize(doc.b);
    var total = 0;
    for (var i = 0; i < terms.length; i++) {
      var term = terms[i];
      var s = 0;
      if (title.indexOf(term) !== -1) s += 12;
      if (keywords.indexOf(term) !== -1) s += 6;
      if (summary.indexOf(term) !== -1) s += 4;
      if (body.indexOf(term) !== -1) s += 1;
      if (s === 0) return 0; // every term must appear somewhere
      total += s;
    }
    return total;
  }

  function snippet(doc, terms) {
    var text = doc.s || doc.b || "";
    if (!text) return "";
    var lower = normalize(text);
    for (var i = 0; i < terms.length; i++) {
      var at = lower.indexOf(terms[i]);
      if (at > 60) {
        text = "…" + text.slice(at - 40);
        lower = normalize(text);
        at = lower.indexOf(terms[i]);
      }
      if (at !== -1) break;
    }
    if (text.length > 180) text = text.slice(0, 177).trim() + "…";
    return text;
  }

  function highlight(text, terms) {
    var safe = escapeHTML(text);
    terms.forEach(function (term) {
      if (!term) return;
      var pattern = new RegExp("(" + term.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + ")", "gi");
      safe = safe.replace(pattern, "<mark>$1</mark>");
    });
    return safe;
  }

  function render(query) {
    var terms = normalize(query).split(/\s+/).filter(Boolean);
    results.textContent = "";
    if (!docs) {
      status.textContent = "";
      return;
    }
    if (!terms.length) {
      status.textContent = emptyText.replace(/^No.*$/, "") === "" ? "" : "";
      status.textContent = document.body.dataset.emptyState || emptyText;
      return;
    }
    var hits = [];
    for (var i = 0; i < docs.length; i++) {
      var s = score(docs[i], terms);
      if (s > 0) hits.push({ doc: docs[i], score: s });
    }
    hits.sort(function (a, b) { return b.score - a.score; });
    status.textContent = hits.length
      ? hits.length + " " + countLabel
      : emptyText;
    hits.slice(0, 40).forEach(function (hit) {
      var li = document.createElement("li");
      var cat = document.createElement("span");
      cat.className = "cat";
      cat.textContent = hit.doc.c;
      var a = document.createElement("a");
      a.href = hit.doc.u;
      a.innerHTML = highlight(hit.doc.t, terms);
      var p = document.createElement("p");
      p.innerHTML = highlight(snippet(hit.doc, terms), terms);
      li.appendChild(cat);
      li.appendChild(a);
      li.appendChild(p);
      results.appendChild(li);
    });
  }

  function load(cb) {
    if (docs || loading) {
      if (docs) cb();
      return;
    }
    loading = true;
    fetch(indexURL)
      .then(function (r) { return r.json(); })
      .then(function (data) { docs = data; loading = false; cb(); })
      .catch(function () {
        loading = false;
        status.textContent = emptyText;
      });
  }

  var params = new URLSearchParams(location.search);
  var initial = params.get("q") || "";
  if (initial) {
    input.value = initial;
  }
  input.addEventListener("input", function () { render(input.value); });
  input.addEventListener("focus", function () { render(input.value); });
  load(function () { if (input.value) render(input.value); });
  if (!initial) input.focus();
})();
