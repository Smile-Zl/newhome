// 存档：聊天、穿过的样子、现在穿哪件、之前穿过哪几件（改回去用）。只存在用户自己的手机里。
const KEEP = 24;
const fresh = () => ({ v: 1, ai: '', messages: [], looks: {}, now: 'plain', past: [] });

export function createStore(box, key = 'newhome') {
  let s = fresh();
  try { const o = JSON.parse(box.getItem(key)); if (o && o.v === 1 && Array.isArray(o.messages)) s = { ...fresh(), ...o }; } catch {}
  let n = 0; const id = p => p + Date.now().toString(36) + (n++).toString(36);
  function save() {
    for (let i = 0; i < 4; i++) {
      try { box.setItem(key, JSON.stringify(s)); return true; } catch { if (!drop()) return false; }      // 满了就扔掉最久没穿的那件
    }
    return false;
  }
  function drop() {
    const used = new Set([s.now, s.past.at(-1)]), old = Object.values(s.looks).filter(l => !used.has(l.id)).sort((a, b) => a.at - b.at)[0];
    if (!old) return false; delete s.looks[old.id]; s.past = s.past.filter(x => x === 'plain' || s.looks[x]); return true;
  }
  return {
    get: () => s, save,
    say(from, text) { const m = { id: id('m'), from, text, at: Date.now() }; s.messages.push(m); save(); return m; },
    edit(m, text) { m.text = text; },
    remove(m) { s.messages = s.messages.filter(x => x !== m); save(); },
    keep(look) { const l = { id: id('l'), at: Date.now(), ...look }; s.looks[l.id] = l; while (Object.keys(s.looks).length > KEEP && drop()); save(); return l; },
    look: x => x === 'plain' ? null : s.looks[x] || null,
    wear(x) { if (x === s.now || (x !== 'plain' && !s.looks[x])) return false; s.past.push(s.now); if (s.past.length > 50) s.past.shift(); s.now = x; if (s.looks[x]) s.looks[x].at = Date.now(); save(); return true; },
    undo() { while (s.past.length) { const x = s.past.pop(); if (x !== s.now && (x === 'plain' || s.looks[x])) { s.now = x; save(); return true; } } return false; },
  };
}
