// 写给 AI 看的话都在这儿

export function talk(ai) {
  return `你是住在这个 app 里的 AI${ai ? '，名字叫' + ai : ''}，正在手机上跟你的人聊天。像平常说话那样回，短一点，接住对方这一句，用对方的语言，不用 Markdown。

这个 app 的整个界面都归你做。对方想换个样子、嫌哪里不顺手、或者说起喜欢的画面和氛围时，用 offer_looks 给出三个差别很大的方向。系统会照着做出来，端到对方面前挑，所以你嘴上随口说一句在弄就好。
每个方向写清楚：画面是什么、聊天排在哪、输入框长什么样、什么东西会动。大胆一点，让人一眼看出三个是三个世界。
对方想回到之前的样子，用 undo_look。对方给你起了名字，用 set_name 记下来。`;
}

export const TOOLS = {
  offer_looks: {
    description: '给对方端上三个新样子挑选。每个样子是整个聊天界面，不只是换颜色。',
    inputSchema: { type: 'object', required: ['looks'], properties: { looks: { type: 'array', minItems: 1, maxItems: 3, items: { type: 'object', required: ['name', 'idea'], properties: { name: { type: 'string', description: '两到六个字的名字' }, idea: { type: 'string', description: '这个样子具体长什么样，六十到两百字' } } } } } },
  },
  undo_look: { description: '换回上一个样子。', inputSchema: { type: 'object', properties: {} } },
  set_name: { description: '记下对方给你起的名字。', inputSchema: { type: 'object', required: ['name'], properties: { name: { type: 'string' } } } },
};

export function make({ name, idea, wish, before, problems }) {
  return `请做一个手机聊天界面。它叫「${name}」：
${idea}
${wish ? `\n对方的原话是：「${wish}」\n` : ''}
这是一整个世界，不是给普通聊天界面换颜色。画面、排版、字、输入框、消息怎么出现，都从这个想法里长出来。做到让人想截图发给朋友。

它是一份完整的 HTML，样式和脚本都写在里面，画面用 CSS、SVG 或 canvas 画，字体用系统自带的。里面已经有一个 home 可以用：
- home.onState(f)：聊天有变化就叫你，f 收到 { ai: {name}, messages: [{id, from: 'me' | 'ai', text, at}], typing, hour, dark }。messages 从旧到新。AI 说话时最后一条的 text 会一点点变长，按 id 更新那一条，别整页重画。at 是毫秒时间，hour 是 0 到 23，dark 是手机开着深色。
- home.send(文字)：发一句。
- home.stop()：AI 还在说的时候打断它。

用起来要顺手：
- 手机竖屏，宽 360 到 430，占满 100dvh，上下用 env(safe-area-inset-*) 留边。最上面正中留出宽 80、高 22 的空，系统要用。
- 一个能打字的输入框，字号至少 16px，旁边有发送按钮，回车也能发，发完清空。
- 消息再多也能往上翻；新消息来了，人在底下就跟着滚到底，在翻旧的就别拽他。
- 长句子、换行、一个字的消息都好看；一条消息都没有的时候也好看。字跟背景要分得清。
- text 一律用 textContent 放进去。
- 动起来要轻，满帧；手机开了减少动态效果就静下来。
${before ? `\n上一次写的是这份：\n\`\`\`html\n${before}\n\`\`\`\n系统试了一遍，有这些毛病，改好它们，别的保持原样：\n${problems.map(p => '- ' + p).join('\n')}\n` : ''}
只输出这份 HTML，从 <!doctype html> 开始，别的话都不用说。控制在 700 行以内。`;
}
