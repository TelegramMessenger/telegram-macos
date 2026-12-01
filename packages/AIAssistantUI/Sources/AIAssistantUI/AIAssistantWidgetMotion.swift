import Foundation

enum AIAssistantWidgetMotion {
    static let spinner = #"<svg id="spin" class="spin" viewBox="0 0 22 22"><circle id="arc" cx="11" cy="11" r="9" stroke-dasharray="3 57"/></svg>"#

    static let track = #"<div id="bar" class="bar"><div id="run" class="run"></div></div>"#

    static let css = #"""
.spin { position: absolute; left: 0; top: 0; width: 22px; height: 22px; transform: rotate(-90deg); }
.spin circle { fill: none; stroke: var(--tg-theme-button-color); stroke-width: 2.2; stroke-linecap: round; }
.bar { height: 3px; border-radius: 2px; background: var(--tg-theme-secondary-bg-color); overflow: hidden; }
.run { height: 3px; border-radius: 2px; background: var(--tg-theme-button-color); transform-origin: 0 50%; transform: scaleX(0); }
"""#

    static let script = #"""
var motionRunning = false;
var motionFrame = null;
var motionWidth = 0;
var motionLast = 0;
var motionGeneration = 0;
var motionUseTimer = false;
var MOTION_C = 2 * Math.PI * 9;

function motionEase(x) { return x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2; }

function motionRequest(callback) {
  if (!motionUseTimer && typeof requestAnimationFrame === 'function') return requestAnimationFrame(callback);
  return setTimeout(callback, 16);
}

function motionStep(now) {
  motionLast = Date.now();
  var period = 1500, min = 0.05, span = 0.88;
  var cycle = Math.floor(now / period), p = (now % period) / period;
  var arc, start;
  if (p < 0.5) {
    arc = min + span * motionEase(p * 2);
    start = 0;
  } else {
    var q = motionEase((p - 0.5) * 2);
    arc = min + span - span * q;
    start = span * q;
  }
  var angle = ((now / 2400) + cycle * span + start) % 1 * 360 - 90;
  var arcEl = document.getElementById('arc');
  var spinEl = document.getElementById('spin');
  if (arcEl && spinEl) {
    var dash = (arc * MOTION_C).toFixed(2) + ' ' + MOTION_C.toFixed(2);
    arcEl.style.strokeDasharray = dash;
    arcEl.setAttribute('stroke-dasharray', dash);
    spinEl.style.transform = 'rotate(' + angle.toFixed(1) + 'deg)';
  }
  var dots = document.getElementsByClassName('dot');
  for (var i = 0; i < dots.length; i++) {
    dots[i].style.transform = 'rotate(' + ((now / 800) % 1 * 360).toFixed(1) + 'deg)';
  }
  var runEl = document.getElementById('run');
  if (runEl && motionWidth > 0) {
    var b = (now % 1800) / 1800;
    var head = motionEase(Math.min(1, b * 1.3));
    var tail = motionEase(Math.max(0, b * 1.3 - 0.3));
    runEl.style.transform = 'translateX(' + (tail * motionWidth).toFixed(1) + 'px) scaleX(' + Math.max(0.001, head - tail).toFixed(3) + ')';
  }
}

function motionStart() {
  motionGeneration += 1;
  var generation = motionGeneration;
  var loop = function () {
    if (generation !== motionGeneration) return;
    if (!motionRunning) { motionFrame = null; return; }
    motionStep(Date.now());
    motionFrame = motionRequest(loop);
  };
  motionFrame = motionRequest(loop);
}

function motion(on) {
  motionRunning = on;
  if (!on) return;
  var bar = document.getElementById('bar');
  motionWidth = bar ? bar.clientWidth : 0;
  motionStep(Date.now());
  if (motionFrame === null) motionStart();
}

setInterval(function () {
  if (!motionRunning || Date.now() - motionLast < 400) return;
  var bar = document.getElementById('bar');
  if (bar && bar.clientWidth) motionWidth = bar.clientWidth;
  if (motionFrame !== null) motionUseTimer = true;
  motionStart();
}, 500);
"""#
}
