// Friend page: copy the offer code so it can be pasted if the App Store asks for it,
// and point people to Safari or their iPhone when the link can't carry the code.
(function () {
  var CODE = 'NOKAELFRIEND';
  var ua = navigator.userAgent || '';
  var appleTouch = /iPhone|iPad|iPod/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1);
  var inAppBrowser = /FBAN|FBAV|FB_IAB|Instagram|BytedanceWebview|musical_ly|TikTok|Snapchat|LinkedInApp|Line\/|Pinterest|Twitter/i.test(ua);

  function show(sel) { var el = document.querySelector(sel); if (el) el.hidden = false; }

  function copy(done) {
    var finished = false;
    function finish(ok) { if (!finished) { finished = true; done(ok); } }
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(CODE).then(function () { finish(true); }, function () { finish(fallback()); });
      setTimeout(function () { finish(false); }, 800);
    } else {
      finish(fallback());
    }
  }

  function fallback() {
    try {
      var t = document.createElement('textarea');
      t.value = CODE;
      t.setAttribute('readonly', '');
      t.style.position = 'fixed';
      t.style.opacity = '0';
      document.body.appendChild(t);
      t.select();
      t.setSelectionRange(0, CODE.length);
      var ok = document.execCommand('copy');
      document.body.removeChild(t);
      return ok;
    } catch (e) { return false; }
  }

  function copied(ok) {
    var hint = document.getElementById('hint');
    if (ok && hint) hint.innerHTML = '<strong>Code copied.</strong> If the App Store asks for a code, paste it.';
  }

  document.addEventListener('DOMContentLoaded', function () {
    if (inAppBrowser) show('.note.inapp');
    else if (!appleTouch) show('.note.other');

    var button = document.getElementById('copy');
    if (button) {
      button.hidden = false;
      button.addEventListener('click', function () {
        copy(function (ok) {
          copied(ok);
          button.textContent = ok ? 'Copied' : 'Copy';
          if (!ok) {
            // Couldn't copy: select the code so a long press or ⌘C copies it
            var range = document.createRange();
            range.selectNodeContents(document.getElementById('code'));
            var sel = window.getSelection();
            sel.removeAllRanges();
            sel.addRange(range);
          }
        });
      });
    }

    var claim = document.getElementById('claim');
    if (claim) {
      claim.addEventListener('click', function (e) {
        e.preventDefault();
        var href = claim.href;
        copy(function (ok) {
          copied(ok);
          window.location.href = href;
        });
      });
    }
  });
})();
