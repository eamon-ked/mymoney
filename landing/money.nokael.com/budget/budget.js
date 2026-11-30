// Shared budget page: reads the budget from the part of the link after "#", which the browser never
// sends to the website, and shows it. Only textContent is used, so nothing in the link becomes page code.
(function () {
  var raw = (location.hash || '').replace(/^#/, '');
  // Opened from the website rather than a shared link: say what the page is for
  if (!raw) { document.getElementById('about').hidden = false; return; }
  var values = {}, lines = [];
  raw.split('&').forEach(function (pair) {
    var i = pair.indexOf('=');
    if (i < 1) return;
    var key = pair.slice(0, i), value = pair.slice(i + 1);
    if (key === 'b') {
      var star = value.indexOf('*');
      if (star < 1) return;
      var name, amount = Number(value.slice(star + 1));
      try { name = decodeURIComponent(value.slice(0, star)).slice(0, 40); } catch (e) { return; }
      if (name && isFinite(amount) && amount >= 0 && lines.length < 60) lines.push([name, amount]);
    } else {
      try { values[key] = decodeURIComponent(value); } catch (e) {}
    }
  });
  var currency = (values.c || '').toUpperCase();
  var month = /^(\d{4})-(\d{2})$/.exec(values.m || '');
  if (values.v !== '1' || !/^[A-Z]{3}$/.test(currency) || !month || !lines.length) {
    document.getElementById('missing').hidden = false;
    return;
  }
  function money(n) {
    try { return new Intl.NumberFormat(undefined, { style: 'currency', currency: currency }).format(n); }
    catch (e) { return currency + ' ' + n.toFixed(2); }
  }
  var name = (values.n || '').slice(0, 60);
  var monthName = new Date(Number(month[1]), Number(month[2]) - 1, 1)
    .toLocaleDateString(undefined, { month: 'long', year: 'numeric' });
  document.getElementById('who').textContent = (name || 'Someone') + ' shared a budget';
  document.getElementById('month').textContent = 'For ' + monthName + '.';
  var body = document.getElementById('lines'), total = 0;
  function row(label, amount, cls) {
    var tr = document.createElement('tr'), a = document.createElement('td'), b = document.createElement('td');
    if (cls) tr.className = cls;
    a.textContent = label; b.textContent = money(amount); b.className = 'n';
    tr.appendChild(a); tr.appendChild(b); body.appendChild(tr);
  }
  lines.forEach(function (l) { total += l[1]; row(l[0], l[1]); });
  row('Total', total, 'total');
  document.getElementById('open').href = 'nokaelmoney://budget#' + raw;
  document.title = (name ? name + ': ' : '') + 'budget for ' + monthName + ' · Nokael Money';
  document.getElementById('found').hidden = false;
})();
