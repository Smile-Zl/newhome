// 做一个样子：写出来 → 看一眼 → 关进笼子真的试用 → 有毛病带着毛病改，最多三回。过了才端给人挑
import { pick, glance, cage } from './look.js';
import { make } from './words.js';

export function open(html, parent, on = {}) {
  const el = document.createElement('iframe'); el.setAttribute('sandbox', 'allow-scripts allow-forms'); el.title = '聊天'; el.srcdoc = cage(html);
  const hear = e => { const d = e.data; if (e.source === el.contentWindow && d && d.nh === 1 && typeof d.t === 'string') on[d.t]?.(d); };
  addEventListener('message', hear); parent.append(el);
  return { el, post: m => el.contentWindow?.postMessage({ nh: 1, ...m }, '*'), close() { removeEventListener('message', hear); el.remove(); } };
}

const now = Date.now(), TALK = [['me', '在吗'], ['ai', '在呢，刚把窗户关上，外面风大。'], ['me', '今天好累，走了两万步，鞋都磨破了。\n还淋了一点雨。'], ['ai', '先坐下，把鞋脱了。我给你倒杯热水，你慢慢讲，今天是从哪一步开始累的？我一句一句听着，不着急。'], ['me', '嗯'], ['ai', '那就先不讲，歇一会儿。']];
export const SAMPLE = { ai: { name: '阿树' }, typing: false, hour: 20, dark: false, messages: TALK.map(([from, text], i) => ({ id: 's' + i, from, text, at: now - (6 - i) * 60000 })) };

const looked = () => new Promise(r => { const t = setInterval(() => { if (!document.hidden) { clearInterval(t); requestAnimationFrame(() => r()); } }, 1000); });

export async function exam(html, parent) {
  const p = [], wait = ms => new Promise(r => setTimeout(r, ms)); let hello, result;
  const up = new Promise(r => hello = r), done = new Promise(r => result = r), f = open(html, parent, { hello: () => hello(true), error: d => p.push('运行出错：' + d.text), probe: d => result(d) });
  try {
    if (!await Promise.race([up, wait(5000)])) return ['打不开，五秒都没有反应'];
    f.post({ t: 'state', state: { ...SAMPLE, messages: [], typing: false } }); await wait(250);
    f.post({ t: 'state', state: SAMPLE }); await wait(250);
    const more = { id: 's9', from: 'ai', text: '我', at: now }; f.post({ t: 'state', state: { ...SAMPLE, typing: true, messages: [...SAMPLE.messages, more] } }); await wait(150);
    more.text = '我在这儿陪你。'; f.post({ t: 'state', state: { ...SAMPLE, messages: [...SAMPLE.messages, more] } }); await wait(1600);      // 有的字是慢慢浮出来的
    const ask = { t: 'probe', want: ['那就先不讲，歇一会儿。', '我在这儿陪你。'] }; f.post({ ...ask, id: 1 });
    let r = await Promise.race([done, wait(6000)]);
    for (let i = 2; r?.blind; i++) { await looked(); const again = new Promise(x => result = x); f.post({ ...ask, id: i }); r = await Promise.race([again, wait(6000)]); }      // 人切出去了，画面没在动：等回来再考，不判不及格
    p.push(...(r ? r.problems : ['试着打字的时候卡住了']));
  } finally { f.close(); }
  return [...new Set(p)].slice(0, 6);
}

export async function craft(ai, want, parent, { signal, onStep = () => {} } = {}) {
  let before = '', problems = [];
  for (let i = 0; i < 3; i++) {
    onStep(i ? 'mend' : 'write'); const r = await ai.write(make({ ...want, before, problems }), { signal }), html = pick(r.text);
    problems = r.cut ? ['写到一半断了，写短一点'] : glance(html);
    if (!problems.length) { onStep('try'); problems = await exam(html, parent); if (!problems.length) return html; }
    if (signal?.aborted) throw signal.reason; before = html;
  }
  throw new Error('改了三回还是不顺手：' + problems.join('；'));
}
