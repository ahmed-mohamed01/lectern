// Fork-owned: knows when the page is the book's last, so a turn past it can
// open the app's "You have finished" page. epub.js ignores such a turn, and
// the reader showed the same page turning onto itself, over and over.

// Whether epub.js's next() would find nothing to turn to. The same sums as
// its manager makes: nothing more laid out, and no section after this one. Its
// own location.atEnd is a page off where two sections meet.
function absorbAtBookEnd() {
  var m = typeof rendition !== "undefined" && rendition && rendition.manager;
  if (!m || !m.views || !m.views.length) return false;
  if (typeof absorbPeekBack === "function") absorbPeekBack();
  var c = m.container;
  var last = m.views.last();
  // The next section is added before it is laid out, with no width yet.
  if (!c || !last || !last.section || !last.displayed) return false;
  var layout = m.layout || {};
  if (m.isPaginated && m.settings.axis === "horizontal") {
    // A swipe letting go has already pulled the page partway to the next.
    var left = turnFromDrag ? turnFromDrag.base : c.scrollLeft;
    if (m.settings.direction === "rtl") {
      // How a web view counts scrolling right to left varies, so this goes by
      // where the last section's far edge is.
      var edge = last.element.getBoundingClientRect().left + c.scrollLeft - left;
      if (edge < c.getBoundingClientRect().left - 2) return false;
    } else if (left + c.offsetWidth + (layout.delta || 0) <= c.scrollWidth) return false;
  } else if (c.scrollTop + c.offsetHeight < c.scrollHeight - 2) {
    return false;
  }
  return !last.section.next();
}

(function () {
  function tell() {
    var app = window.flutter_inappwebview;
    if (app) app.callHandler.apply(app, arguments);
  }

  function ask() {
    tell("forkBookEnd", window.__absorbUserMoveAt || 0);
  }

  // Auto scroll turns the page itself, and says so when it reaches the end.
  function turningItself() {
    return !!(blindRendition || glideActive);
  }

  function attach(r) {
    if (!r || r.__forkBookEnd) return;
    r.__forkBookEnd = true;
    r.on("relocated", function () {
      // With the time of the last move asked for: a page laid out again for a
      // turned phone or a new font is not the reader going elsewhere.
      tell("forkBookAt", absorbAtBookEnd(), window.__absorbUserMoveAt || 0);
    });
    var upstreamNext = r.next;
    r.next = function () {
      if (turningItself() || hasActiveSelection() || !absorbAtBookEnd()) {
        return upstreamNext.apply(r, arguments);
      }
      turnAnimate = false;
      turnFromDrag = null;
      ask();
      return Promise.resolve(r.location);
    };
  }

  var upstreamBlocking = setupRenditionBlocking;
  setupRenditionBlocking = function () {
    upstreamBlocking.apply(this, arguments);
    if (typeof rendition !== "undefined" && originalNext) attach(rendition);
  };

  // Auto scroll stops as the last page comes into view, still unread: the app
  // waits as long as it would have given that page.
  var upstreamStop = autoScrollStop;
  autoScrollStop = function (reason) {
    var ended = reason === "end" && turningItself();
    var ms = 0;
    if (ended) {
      try {
        ms = Math.round((blindTravel() / blindSpeed) * 1000);
      } catch (e) {}
    }
    upstreamStop.apply(this, arguments);
    if (ended) tell("forkAutoScrollEnd", isFinite(ms) ? ms : 0);
  };

  // Scroll mode has no page to turn: a pull up past the last line asks.
  var PULL = 60;
  var upstreamTurnDrag = attachTurnDrag;
  attachTurnDrag = function (doc) {
    upstreamTurnDrag(doc);
    if (!doc || doc.__forkEndPull) return;
    doc.__forkEndPull = true;
    var from = null;
    doc.addEventListener("touchstart", function (e) {
      var one = e.touches && e.touches.length === 1;
      from = one && scrolledFlow() && !turningItself() && absorbAtBookEnd() ? e.touches[0].screenY : null;
    }, { capture: true, passive: true });
    doc.addEventListener("touchend", function (e) {
      var t = e.changedTouches && e.changedTouches[0];
      if (from !== null && t && from - t.screenY > PULL && !hasActiveSelection()) ask();
      from = null;
    }, { capture: true, passive: true });
    doc.addEventListener("touchcancel", function () { from = null; }, { capture: true, passive: true });
    // A mouse wheel or trackpad: one stroke, begun at the bottom, as a pull is.
    var wheelAt = 0;
    var wheeled = null;
    doc.addEventListener("wheel", function (e) {
      if (e.timeStamp - wheelAt > 250) {
        wheeled = scrolledFlow() && !turningItself() && absorbAtBookEnd() ? 0 : null;
      }
      wheelAt = e.timeStamp;
      if (e.deltaY < 0) wheeled = null;
      if (wheeled === null) return;
      wheeled += e.deltaMode ? e.deltaY * 20 : e.deltaY;
      if (wheeled <= PULL) return;
      wheeled = null;
      if (!hasActiveSelection()) ask();
    }, { capture: true, passive: true });
    // The keys that scroll a screen down do nothing more at the bottom.
    doc.addEventListener("keydown", function (e) {
      if ((e.key === "PageDown" || e.key === " ") && !e.shiftKey && scrolledFlow() &&
          !turningItself() && !hasActiveSelection() && absorbAtBookEnd()) ask();
    }, { capture: true, passive: true });
  };
})();
