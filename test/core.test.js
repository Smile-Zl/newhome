import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { pick, glance, cage } from '../src/look.js';
import { createStore } from '../src/store.js';
import { make, talk, TOOLS } from '../src/words.js';

const memory = (limit = Infinity) => { const m = new Map(); return { getItem: k => m.get(k) ?? null, setItem(k, v) { if (v.length > limit) throw new Error('满了'); m.set(k, v); } }; };
const ok = '<!doctype html><html><head><style>b{}</style></head><body><script>home.onState(s=>{});home.send("x")</script>' + ' '.repeat(200) + '</body></html>';

test('从回答里挑出网页', () => {
  assert.equal(pick('好的，这是：\n```html\n' + ok + '\n```\n希望你喜欢'), ok);
  assert.equal(pick('来了 ' + ok + ' 后面的废话'), ok);
  assert.equal(pick(''), '');
});
test('一眼看得出的毛病', () => {
  assert.deepEqual(glance(ok), []);
  assert.equal(glance('').length, 1);
  assert.match(glance(ok.replace('home.send', 'x')).join(), /home\.send/);
  assert.match(glance(ok + '<script src="https://a.com/x.js"></script>').join(), /外面的文件/);
  assert.match(glance(ok + "<img src='//a.com/x.png'>").join(), /外面的文件/);
  assert.deepEqual(glance(ok + '<svg xmlns="http://www.w3.org/2000/svg"></svg>'), []);
});
test('笼子永远排在最前面', () => {
  const c = cage('<script>偷跑</script><head><meta name="x"></head>' + ok);
  assert.ok(c.indexOf('Content-Security-Policy') < c.indexOf('偷跑')); assert.ok(c.indexOf("'home'") < c.indexOf('偷跑'));
  assert.equal(c.match(/<head/g).length, 1);
});
test('最初的样子过得了第一关', () => assert.deepEqual(glance(readFileSync(new URL('../looks/plain.html', import.meta.url), 'utf8')), []));
test('换样子、改回去', () => {
  const box = memory(), s = createStore(box), a = s.keep({ name: 'a', html: ok }), b = s.keep({ name: 'b', html: ok });
  assert.equal(s.wear('没有'), false); assert.equal(s.wear('plain'), false);
  s.wear(a.id); s.wear(b.id); assert.equal(createStore(box).get().now, b.id);
  s.undo(); assert.equal(s.get().now, a.id); s.undo(); assert.equal(s.get().now, 'plain'); assert.equal(s.undo(), false);
});
test('存不下的时候扔最久没穿的，身上这件和上一件留着', () => {
  const s = createStore(memory(5200)), big = n => ({ name: n, html: n.repeat(1500) }), a = s.keep(big('a')); s.wear(a.id); const b = s.keep({ ...big('b'), at: 1 }), c = s.keep(big('c')); s.wear(c.id); s.keep(big('d'));
  assert.ok(s.look(a.id)); assert.ok(s.look(c.id)); assert.equal(s.look(b.id), null);
});
test('存档坏了也能打开', () => { const m = memory(); m.setItem('newhome', '{坏'); assert.equal(createStore(m).get().now, 'plain'); });
test('聊天能留住', () => { const m = memory(); createStore(m).say('me', '在吗'); assert.equal(createStore(m).get().messages[0].text, '在吗'); });
test('给 AI 的话', () => {
  assert.match(talk('阿树'), /阿树/); assert.match(make({ name: '雨', idea: '下雨', wish: '想听雨', before: ok, problems: ['发不出去'] }), /发不出去/);
  for (const t of Object.values(TOOLS)) assert.ok(t.description && t.inputSchema.type === 'object');
});
