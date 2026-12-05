// 从 Solace 导出搬家包，给新家的「导入」用。只读旧数据，写到另一个文件夹。
// node solace-export.cjs 旧数据文件夹 输出文件夹 [来源名，默认 solace-main]
// 出来三个文件：manifest.json、memories.jsonl、messages.jsonl。条数和 sha256 写在 manifest 里，导入时会核对。
// 旧的向量（embedding）不带：别的模型算的，新家用不上。
'use strict'
const fs = require('fs'), path = require('path'), crypto = require('crypto')
const [from, to, source = 'solace-main'] = process.argv.slice(2)
if (!from || !to) { console.error('用法：node solace-export.cjs 旧数据文件夹 输出文件夹 [来源名]'); process.exit(1) }
if (path.resolve(to).startsWith(path.resolve(from))) { console.error('输出文件夹别放在旧数据里面'); process.exit(1) }
fs.mkdirSync(to, { recursive: true })

const read = n => JSON.parse(fs.readFileSync(path.join(from, n), 'utf8'))
const sha = b => crypto.createHash('sha256').update(b).digest('hex')

// 记忆：可能是 {id: 记录}，也可能是数组
const raw = read('sweetie-memories.json')
const list = Array.isArray(raw) ? raw : Array.isArray(raw.memories) ? raw.memories : Object.entries(raw).map(([id, r]) => ({ id, ...r }))
const memories = list.map(r => {
  const o = { ...r }
  delete o.embedding
  if (o.id == null) throw new Error('有一条记忆没有编号，先别导')
  o.id = String(o.id)
  return JSON.stringify(o)
})

// 聊天：只带说话人、原文、时间、编号
const data = read('sweetie-data.json')
const msgs = (data.messages || (data.data && data.data.messages) || []).map(m => {
  const o = { from: m.from, text: typeof m.text === 'string' ? m.text : '', time: m.time ?? null }
  if (m.id != null) o.id = String(m.id)
  return JSON.stringify(o)
})

const write = (name, lines) => {
  const b = Buffer.from(lines.join('\n') + (lines.length ? '\n' : ''), 'utf8')
  fs.writeFileSync(path.join(to, name), b)
  return { name, count: lines.length, sha256: sha(b) }
}
const manifest = {
  schema: 1, source, cutoff: new Date().toISOString(),
  memories: write('memories.jsonl', memories),
  messages: write('messages.jsonl', msgs),
}
fs.writeFileSync(path.join(to, 'manifest.json'), JSON.stringify(manifest, null, 1))
console.log(`导好了：记忆 ${manifest.memories.count} 条，聊天 ${manifest.messages.count} 句 → ${to}`)
