import { createStore } from './store.js';
import { claudePage, rehearsal } from './ai.js';
import { open, craft } from './maker.js';
import { talk, TOOLS } from './words.js';

const $ = q => document.querySelector(q), stage = $('#stage'), desk = $('#desk'), grip = $('#grip'), sheet = $('#sheet'), row = $('#row'), back = $('#back'), toast = $('#toast');
const nothing = { getItem: () => null, setItem() {} }; let box = nothing; try { localStorage.setItem('nh-test', '1'); localStorage.removeItem('nh-test'); box = localStorage; } catch {}
const store = createStore(box), S = store.get, plain = fetch('looks/plain.txt').then(r => r.text());
const thinking = claudePage().then(a => a || (['localhost', '127.0.0.1'].includes(location.hostname) ? rehearsal() : null));
const dark = matchMedia('(prefers-color-scheme: dark)'); let worn = null, typing = null, picks = [], beat = 0;

// ── 现在的聊天，交给正穿着的样子去画
const state = () => ({ ai: { name: S().ai }, messages: S().messages.slice(-200), typing: !!typing, hour: new Date().getHours() + new Date().getMinutes() / 60 | 0, dark: dark.matches });
function tell(soon) {
  if (soon && beat) return; clearTimeout(beat);
  const go = () => { beat = 0; const s = state(); worn?.post({ t: 'state', state: s }); if (sheet.open) for (const f of row.querySelectorAll('iframe')) f.contentWindow?.postMessage({ nh: 1, t: 'state', state: s.messages.length ? s : { ...s, messages: HELLO } }, '*'); };
  if (soon) beat = setTimeout(go, 70); else { beat = 0; go(); }
}
const HELLO = [['me', '我回来啦'], ['ai', '回来了？外面冷不冷，先坐下。'], ['me', '有点冷，想喝热的']].map(([from, text], i) => ({ id: 'h' + i, from, text, at: Date.now() - (3 - i) * 60000 }));
dark.addEventListener('change', () => tell()); setInterval(() => tell(), 300000);

// ── 穿上一个样子：先在底下开好，好了再换上；开不了、老出错，就自己换回上一个
async function dress(id, first) {
  const html = id === 'plain' ? await plain : store.look(id)?.html; if (!html) return; let ok = false, bad = 0;
  const f = open(html, stage, {
    hello() { if (ok) return; ok = true; f.post({ t: 'state', state: state() }); setTimeout(() => { f.el.classList.add('on'); const old = worn; worn = f; setTimeout(() => old?.close(), 420); }, first ? 0 : 160); },
    send: d => worn === f && hear(d.text), stop: () => worn === f && typing?.abort(),
    error() { if (++bad > 4 && id !== 'plain' && S().now === id) broken(f); },
  });
  setTimeout(() => { if (!ok) { f.close(); if (id !== 'plain' && S().now === id) broken(); } }, 5000);
}
function broken() { if (!store.undo()) store.wear('plain'); dress(S().now); say('这个样子出了点毛病，先换回上一个'); }
function wear(id) { if (!store.wear(id)) return; dress(id); shut(); say('', true); }
function undo() { const ok = store.undo(); if (ok) dress(S().now); return ok; }

// ── 她说了一句
const NUM = { 1: 1, 2: 2, 3: 3, 一: 1, 二: 2, 两: 2, 三: 3 };
async function hear(text) {
  const n = text.match(/^\s*(?:要|选|就)?\s*(?:第)?([1-3一二两三])\s*(?:号|个)?[吧呀啊!！。~～ ]*$/), p = n && picks[NUM[n[1]] - 1]; store.say('me', text);
  if (p?.look) { tell(); return wear(p.look.id); }
  if (/^(改回去|换回去|变回去|还是原来的好?)[吧呀啊!！。~～ ]*$/.test(text)) { tell(); if (undo()) return; }
  typing?.abort(); const run = typing = new AbortController(); tell();
  const ai = await thinking; if (!ai) { typing = null; tell(); return say('这里还没接上 AI'); }
  let m = null; const onText = t => { if (run.signal.aborted) return; if (!m) m = store.say('ai', t); else store.edit(m, t); tell(true); };
  const tools = Object.entries(TOOLS).map(([name, t]) => ({ name, ...t, execute: i => ACT[name](i || {}, text) }));
  const recent = S().messages.slice(-40); while (recent.length && recent[0].from !== 'me') recent.shift();
  try { const t = await ai.talk({ system: talk(S().ai), messages: recent.map(x => ({ role: x.from === 'me' ? 'user' : 'assistant', content: x.text })), tools, onText, signal: run.signal }); if (t) onText(t); }
  catch (e) { if (!run.signal.aborted) say(e?.code === 'rate_limited' ? '说得太快了，歇几秒再来' : e?.code === 'not_granted' ? '要先允许它用你的 Claude' : '刚才没接上，再说一次'); }
  if (typing === run) typing = null; store.save(); tell();
}
const ACT = {
  offer_looks({ looks }, wish) { offer((Array.isArray(looks) ? looks : []).slice(0, 3).map(l => ({ name: String(l.name || '').slice(0, 12), idea: String(l.idea || '').slice(0, 800) })), wish); return { 正在做: looks.length }; },
  undo_look: () => ({ 换回去了: undo() }),
  set_name({ name }) { S().ai = String(name || '').slice(0, 20); store.save(); tell(); return { 记住了: S().ai }; },
};

// ── 做几个样子给她挑
function offer(list, wish) {
  for (const p of picks) p.stop?.abort(); picks = list.map(l => ({ ...l, stop: new AbortController() })); dots(); if (sheet.open) show();
  picks.forEach(async p => {
    const ai = await thinking, mine = picks;
    for (let i = 0; i < 3; i++) {
      try { p.look = store.keep({ name: p.name, idea: p.idea, html: await craft(ai, { ...p, wish }, desk, { signal: p.stop.signal, onStep: s => { p.step = s; if (mine === picks) dots(); } }) }); break; }
      catch (e) { if (p.stop.signal.aborted) return; if (e?.code === 'rate_limited' && i < 2) { await new Promise(r => setTimeout(r, 9000 * (i + 1))); continue; } p.fail = true; console.warn(p.name, e?.message || e); break; }
    }
    if (mine !== picks) return; dots(); if (sheet.open) grow(p); else if (picks.every(x => x.look || x.fail) && picks.some(x => x.look)) show();
  });
}
function dots() {
  const busy = picks.some(p => !p.look && !p.fail), done = picks.length && !busy && !picks.some(p => p.look?.id === S().now);
  grip.className = busy ? 'busy' : done ? 'done' : ''; grip.replaceChildren(...(busy || done ? picks.map(p => { const i = document.createElement('i'); i.className = p.look ? 'ok' : p.fail ? 'no' : p.step || 'write'; return i; }) : [document.createElement('i')]));
}

// ── 挑样子那一页：每张都是活的，里面就是她自己的聊天
function card(id, name, html, idea) {
  const c = document.createElement('button'), phone = document.createElement('span'), cap = document.createElement('b');
  c.type = 'button'; c.dataset.id = id; c.className = html ? 'card' : 'card making'; c.classList.toggle('now', id === S().now); phone.className = 'phone'; cap.textContent = name; c.append(phone, cap);
  if (html) { const f = open(html, phone, { hello: () => { const s = state(); f.post({ t: 'state', state: s.messages.length ? s : { ...s, messages: HELLO } }); } }); f.el.tabIndex = -1; f.el.inert = true; c.onclick = () => id === S().now ? shut() : wear(id); }
  else { const i = document.createElement('em'); i.textContent = idea; phone.append(i); c.disabled = true; }
  return c;
}
const pickCard = p => card(p.look?.id || 'p' + picks.indexOf(p), picks.indexOf(p) + 1 + '　' + p.name, p.look?.html, p.idea);
function grow(p) { const c = row.querySelector('[data-id=p' + picks.indexOf(p) + ']'); if (c) p.look ? c.replaceWith(pickCard(p)) : c.remove(); }      // 只换这一张，别的不动（动了里面会重新加载）
async function show() {
  const live = picks.filter(p => !p.fail), old = Object.values(S().looks).filter(l => !live.some(p => p.look === l)).sort((a, b) => b.at - a.at).slice(0, 6), first = await plain;
  if (!sheet.open) sheet.showModal(); row.replaceChildren(...live.map(pickCard), ...old.map(l => card(l.id, l.name, l.html)), card('plain', '最初的样子', first)); back.hidden = !S().past.length; scale(); row.scrollLeft = 0;
}
const scale = () => { const p = row.querySelector('.phone'); if (p) row.style.setProperty('--k', p.clientWidth / 390); }; addEventListener('resize', scale);
function shut() { if (sheet.open) sheet.close(); }
sheet.addEventListener('close', () => { row.replaceChildren(); dots(); });
sheet.addEventListener('click', e => { if (e.target === sheet || e.target === row) shut(); });
grip.onclick = show; back.onclick = () => { undo(); shut(); };

// ── 底下冒一句话。换上新样子以后，留一个“改回去”在那儿几秒
let tm = 0;
function say(text, withUndo) { clearTimeout(tm); toast.replaceChildren(text); if (withUndo) { const b = document.createElement('button'); b.textContent = '改回去'; b.onclick = () => { undo(); toast.className = ''; }; toast.replaceChildren(b); } toast.className = 'on'; tm = setTimeout(() => toast.className = '', withUndo ? 7000 : 3600); }

dots(); dress(S().now, true);
window.__nh = { store, hear, show, wear, undo, picks: () => picks };      // 在电脑上试的时候用
