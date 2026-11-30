// Owe page: reads the reminder from the part of the link after "#", which the browser never sends to
// the website, shows it, and points the button at the app with the same details. Only textContent is
// used, so nothing in the link can become page code.
(function () {
  var raw = (location.hash || '').replace(/^#/, '');
  // Opened from the website rather than a shared link: say what the page is for
  if (!raw) { document.getElementById('about').hidden = false; return; }
  var values = {};
  raw.split('&').forEach(function (pair) {
    var i = pair.indexOf('=');
    if (i < 1) return;
    try { values[pair.slice(0, i)] = decodeURIComponent(pair.slice(i + 1)); } catch (e) {}
  });
  var amount = Number(values.a);
  var currency = (values.c || '').toUpperCase();
  var ok = values.v === '1' && isFinite(amount) && amount > 0 && /^[A-Z]{3}$/.test(currency);
  if (!ok) { document.getElementById('missing').hidden = false; return; }

  var shown;
  try { shown = new Intl.NumberFormat(undefined, { style: 'currency', currency: currency }).format(amount); }
  catch (e) { shown = currency + ' ' + amount.toFixed(2); }
  var name = (values.n || '').slice(0, 60);
  document.getElementById('who').textContent = name ? name + ' says you owe them' : 'Someone says you owe them';
  document.getElementById('amount').textContent = shown;
  if (/^\d{4}-\d{2}-\d{2}$/.test(values.d || '')) {
    var p = values.d.split('-');
    var day = new Date(Number(p[0]), Number(p[1]) - 1, Number(p[2]));
    var due = document.getElementById('due');
    due.textContent = 'Pay it back by ' + day.toLocaleDateString(undefined, { day: 'numeric', month: 'long', year: 'numeric' }) + '.';
    due.hidden = false;
  }
  document.getElementById('open').href = 'nokaelmoney://owe#' + raw;
  document.title = (name ? name + ': ' : '') + shown + ' · Nokael Money';
  document.getElementById('found').hidden = false;
})();
