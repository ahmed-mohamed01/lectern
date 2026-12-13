import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Runs fork/book-end.js under node with a stand-in for epub.js's manager.
const _harness = r'''
const fs = require('fs');
const vm = require('vm');
const told = [];
let turned = 0;
const listeners = {};
const container = { getBoundingClientRect: () => ({ left: 0 }), scrollLeft: 0, offsetWidth: 400, scrollWidth: 1200, scrollTop: 0, offsetHeight: 800, scrollHeight: 2400 };
const section = { next: () => env.more ? {} : undefined };
const env = {
  more: false, laidOut: true, farEdge: 0, scroll: false, selected: false,
  console, Promise,
  blindRendition: null, glideActive: false, turnAnimate: true, turnFromDrag: null, originalNext: null,
  hasActiveSelection: () => env.selected,
  scrolledFlow: () => env.scroll,
  attachTurnDrag: () => {},
  blindSpeed: 20, blindTravel: () => 800,
  autoScrollStop: () => { env.blindRendition = null; env.glideActive = false; },
  rendition: {
    location: {},
    manager: {
      isPaginated: true, settings: { axis: 'horizontal' }, layout: { delta: 400 }, container,
      views: { length: 1, last: () => ({ section, displayed: env.laidOut, element: { getBoundingClientRect: () => ({ left: env.farEdge }) } }) },
    },
    on: (name, fn) => { listeners[name] = fn; },
    next: () => { turned++; return Promise.resolve(); },
  },
  setupRenditionBlocking: () => { env.originalNext = env.rendition.next; },
};
env.window = env;
env.flutter_inappwebview = { callHandler: (...told_) => told.push(told_) };
vm.createContext(env);
vm.runInContext(fs.readFileSync(process.argv[2], 'utf8'), env);
env.setupRenditionBlocking();
env.setupRenditionBlocking();
const out = {};
function next() { told.length = 0; turned = 0; env.rendition.next(); return { turned, told: told.slice() }; }

out.middle = next();
container.scrollLeft = 800;
env.more = true;
out.chapterEnd = next();
env.more = false;
out.bookEnd = next();
env.laidOut = false;
out.lastChapterLoading = next();
env.laidOut = true;
env.rendition.manager.settings.direction = 'rtl';
out.rightToLeftEnd = next();
env.farEdge = -400;
out.rightToLeftBefore = next();
env.farEdge = 0;
env.rendition.manager.settings.direction = 'ltr';
env.selected = true;
out.selecting = next();
env.selected = false;
env.glideActive = true;
out.autoScroll = next();
env.glideActive = false;
told.length = 0;
env.__absorbUserMoveAt = 7;
listeners.relocated();
out.relocated = told.slice();

// A swipe has already moved the page on when it asks to turn.
container.scrollLeft = 700;
env.turnFromDrag = { base: 400, from: 700 };
out.swipeToLastPage = next();
env.turnFromDrag = null;
container.scrollLeft = 800;

told.length = 0;
env.blindRendition = {};
env.autoScrollStop('end');
out.autoScrollEnd = told.slice();
told.length = 0;
env.blindRendition = {};
env.autoScrollStop();
env.autoScrollStop('end');
out.autoScrollStopped = told.slice();

env.scroll = true;
env.rendition.manager.isPaginated = false;
env.rendition.manager.settings.axis = 'vertical';
const touch = {};
env.attachTurnDrag({ addEventListener: (name, fn) => { touch[name] = fn; } });
function pull(from, to) {
  told.length = 0;
  touch.touchstart({ touches: [{ screenY: from }] });
  touch.touchend({ changedTouches: [{ screenY: to }] });
  return told.slice();
}
out.pullMiddle = pull(700, 300);
container.scrollTop = 1600;
out.pullEnd = pull(700, 300);
out.pullDown = pull(300, 700);
out.pullShort = pull(700, 680);
let at = 0;
function wheel(deltas, rest) {
  told.length = 0;
  at += rest;
  for (const deltaY of deltas) touch.wheel({ timeStamp: at += 16, deltaY, deltaMode: 0 });
  return told.slice();
}
container.scrollTop = 1000;
touch.wheel({ timeStamp: at += 1000, deltaY: 100, deltaMode: 0 });
container.scrollTop = 1600;
out.wheelArriving = wheel([100, 100], 0);
out.wheelOn = wheel([40, 40, 40], 500);
out.wheelUpAndDown = wheel([10, -40, 60, 60], 500);
out.wheelUp = wheel([-40, -40], 500);
told.length = 0;
touch.keydown({ key: 'PageDown' });
out.pageDown = told.slice();
container.scrollTop = 1000;
told.length = 0;
touch.keydown({ key: 'PageDown' });
out.pageDownBefore = told.slice();
process.stdout.write(JSON.stringify(out));
''';

void main() {
  final node = Process.runSync('which', ['node']).exitCode == 0;

  test('only a turn past the last page asks for the finished page', () async {
    final dir = await Directory.systemTemp.createTemp('book_end');
    addTearDown(() => dir.delete(recursive: true));
    final harness = File('${dir.path}/harness.js')..writeAsStringSync(_harness);
    const script =
        'packages/flutter_epub_viewer/lib/assets/webpage/html/fork/book-end.js';
    final run = await Process.run('node', [harness.path, script]);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    final out = jsonDecode('${run.stdout}') as Map<String, dynamic>;
    final asked = [
      ['forkBookEnd', 0],
    ];

    expect(out['middle'], {'turned': 1, 'told': []});
    expect(out['chapterEnd'], {'turned': 1, 'told': []});
    expect(out['bookEnd'], {'turned': 0, 'told': asked});
    expect(out['lastChapterLoading'], {'turned': 1, 'told': []});
    expect(out['rightToLeftEnd'], {'turned': 0, 'told': asked});
    expect(out['rightToLeftBefore'], {'turned': 1, 'told': []});
    expect(out['selecting'], {'turned': 1, 'told': []});
    expect(out['autoScroll'], {'turned': 1, 'told': []});
    expect(out['relocated'], [
      ['forkBookAt', true, 7],
    ]);
    expect(out['swipeToLastPage'], {'turned': 1, 'told': []});
    expect(out['autoScrollEnd'], [
      ['forkAutoScrollEnd', 40000],
    ]);
    expect(out['autoScrollStopped'], isEmpty);
    expect(out['pullMiddle'], isEmpty);
    expect(out['pullEnd'], [
      ['forkBookEnd', 7],
    ]);
    expect(out['pullDown'], isEmpty);
    expect(out['pullShort'], isEmpty);
    final askedLater = [
      ['forkBookEnd', 7],
    ];
    expect(out['wheelArriving'], isEmpty);
    expect(out['wheelOn'], askedLater);
    expect(out['wheelUp'], isEmpty);
    expect(out['wheelUpAndDown'], isEmpty);
    expect(out['pageDown'], askedLater);
    expect(out['pageDownBefore'], isEmpty);
  }, skip: node ? false : 'node is not installed');
}
