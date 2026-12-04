// 接 AI 的地方。每一家都给出同样两件事：talk 聊天（会用工具），write 写一份长东西。
const merge = list => list.reduce((a, m) => { const l = a.at(-1); if (l && l.role === m.role) l.content += '\n\n' + m.content; else a.push({ ...m }); return a; }, []);

// 在 Claude 里打开时：用打开页面的人自己的 Claude，不用填密钥
export async function claudePage() {
  const ask = await window.claude?.use?.('sample').catch(() => null); if (!ask) return null;
  return {
    async talk({ system, messages, tools, onText, signal }) {
      const list = merge([{ role: 'user', content: system }, { role: 'assistant', content: '好。' }, ...messages]);
      const r = await ask(list, { signal, cache: false, modelTier: 'default', tools, onText: e => e.text && e.text !== 'Thinking...' && onText(e.text) });
      return r.text;
    },
    async write(prompt, { signal, onText } = {}) { const r = await ask(prompt, { signal, cache: false, modelTier: 'complex', onText: e => onText?.(e.text) }); return { text: r.text, cut: r.truncated }; },
  };
}

// 在电脑上试的时候：照着剧本演，不花钱。剧本在 test/looks 里
export function rehearsal(base = 'test/looks/') {
  const wait = ms => new Promise(r => setTimeout(r, ms)), names = { '雨夜房间': 'rain', '掌上游戏机': 'pixel', '一封封信': 'letter' };
  const type = async (t, onText) => { for (let i = 2; i < t.length; i += 2) { onText(t.slice(0, i)); await wait(26); } onText(t); return t; };
  return {
    async talk({ messages, tools, onText }) {
      await wait(350); const say = messages.at(-1).content;
      if (/样子|界面|换|做成|住在|信|房间|游戏/.test(say)) {
        await tools.find(t => t.name === 'offer_looks').execute({ looks: Object.keys(names).map(name => ({ name, idea: name })) });
        return type('好，我给你弄三个，等我一下。', onText);
      }
      return type('嗯，我在听。' + (say.length > 12 ? '你刚说的那个，再跟我讲讲？' : ''), onText);
    },
    async write(prompt) {
      const name = prompt.match(/它叫「(.+?)」/)[1]; await wait(700 + Math.random() * 1500);
      const r = await fetch(base + names[name] + '.html'); return { text: r.ok ? await r.text() : '', cut: false };
    },
  };
}
