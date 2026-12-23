# 测试时演服务商的：密钥是 good 才让进，说话一坨一坨地吐。me.json 里有的话，照里面的原话答、原样动手
import datetime
import base64, json, os, re, socket, struct, time, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TALK = """能用了。你问的事我分三步说：

1. 先把**密钥**贴进来
2. 连不上就换条路
3. 接好以后直接说话

写个小东西也行，比如让猫跳一下：

```
func jump() {
    cat.y -= 120
}
```

长一点的话也不会卡，前面写好的不动，只有最后一段在长。你可以边看边往上翻，我不拽你。

写完了。"""


ME = json.load(open('me.json', encoding='utf-8'))
os.makedirs('../out', exist_ok=True)


class H(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *a): pass

    def send(self, code, body):
        b = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(code); self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b)

    def do_GET(self):
        if self.path.split('?')[0] in ('/note', '/enter'):      # 测内置浏览器：不登录只看到「请先登录」，点了登录才看得到
            me = 'me=1' in (self.headers.get('Cookie') or '')
            print('网', self.path, '登录了' if me else '没登录', flush=True)
            if self.path == '/enter':
                self.send_response(302); self.send_header('Location', '/note'); self.send_header('Set-Cookie', 'me=1; Max-Age=86400; Path=/'); self.send_header('Content-Length', '0'); self.end_headers(); return
            b = ('<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width"><title>笔记</title>' + ('<main><h1>周末计划</h1><p id=t></p></main><script>setTimeout(() => { document.getElementById("t").innerText = "周六去爬山，带两瓶水。" }, 700)</script>' if me else '<p>请先登录</p><a href="/enter" style="font-size:32px">登录</a>')).encode()
            self.send_response(200); self.send_header('Content-Type', 'text/html; charset=utf-8'); self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b); return
        if self.path.split('?')[0] == '/book':      # 测翻页：下一章是脚本按钮，还有一个点赞
            b = ('<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width"><title>一本书</title><main><h1 id=h>第一章</h1><p id=t>头一章的正文。</p></main><button id=n type=button style="font-size:28px" onclick="setTimeout(() => { h.innerText = `第二章`; t.innerText = `第二章的正文，下雪了。` }, 600)">下一章</button> <button type=button style="font-size:28px" onclick="fetch(`/liked`); this.innerText = `已赞`">点赞</button>').encode()
            self.send_response(200); self.send_header('Content-Type', 'text/html; charset=utf-8'); self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b); return
        if self.path == '/liked':
            print('网 /liked 点上了', flush=True); return self.send(200, {})
        if self.path == '/page':      # 测「分享进来」：浏览器里开的一页
            b = '<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width"><title>一篇文章</title><h1>一篇文章</h1><p>正文在这里。</p>'.encode()
            self.send_response(200); self.send_header('Content-Type', 'text/html; charset=utf-8'); self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b); return
        print('GET', self.path, self.headers.get('Authorization'), flush=True)
        if self.headers.get('Authorization') != 'Bearer good': return self.send(401, {'error': {'message': 'no'}})
        self.send(200, {'data': [{'id': 'little-tree', 'created': 2}, {'id': 'text-embedding', 'created': 3}, {'id': 'gpt-image-fake', 'created': 1}]})

    def picky(self, kind, asked):      # 学几家的脾气：带着工具时缺一样就退回来，看 app 会不会补上再发、工具还在不在
        no = None
        if asked.get('tools'):
            if kind == 'strict' and any(m['role'] == 'assistant' and not m.get('reasoning_content') for m in asked['messages']): no = 'The `reasoning_content` in the thinking mode must be passed back to the API.'
            if kind == 'fussy':      # 只嫌其中一样工具
                if any(t['function']['name'] == 'remember' for t in asked['tools']): no = "Invalid schema for function 'remember': In context=(), object schema missing properties."
            elif kind in ('newgpt', 'inline') and asked.get('reasoning_effort') != 'none': no = "Function tools with reasoning_effort are not supported for gpt-6.2-sol in /v1/chat/completions. To use function tools, use /v1/responses or set reasoning_effort to 'none'."
        if no and kind != 'inline': return self.send(400, {'error': {'message': no, 'type': 'invalid_request_error'}})
        if kind == 'drop':      # 头两回什么都不回就断线
            H.drops = getattr(H, 'drops', 0) + 1
            if H.drops <= 2:
                self.close_connection = True
                return self.connection.shutdown(socket.SHUT_RDWR)
        one = {'error': {'message': no}} if no else {'choices': [{'delta': {'content': '工具还在' if asked.get('tools') else '工具没了'}, 'finish_reason': 'stop'}]}
        self.send_response(200); self.send_header('Content-Type', 'text/event-stream'); self.send_header('Connection', 'close'); self.end_headers()
        self.wfile.write(('data: ' + json.dumps(one, ensure_ascii=False) + '\n\ndata: [DONE]\n\n').encode())
        self.close_connection = True

    def do_POST(self):
        raw = self.rfile.read(int(self.headers['Content-Length']))
        if '/images/' in self.path:      # 画图：回一张渐变的 PNG。带 size 的先嫌一次，看它会不会去掉再试
            edit = self.path.endswith('/edits')
            if self.headers.get('Authorization') != 'Bearer good': return self.send(401, {'error': {'message': 'no key'}})
            if edit and (b'filename="photo.jpg"' not in raw or len(raw) < 3000): return self.send(400, {'error': {'message': 'no image'}})
            print('画', self.path, len(raw), self.headers.get('Content-Type', '')[:40], flush=True)
            if not edit and 'size' in json.loads(raw): return self.send(400, {'error': {'message': "Unknown parameter: 'size'"}})
            time.sleep(2)
            w, h = 600, 800
            rows = b''.join(b'\0' + bytes(c for x in range(w) for c in ((40 + y * 150 // h, 90 + x * 110 // w, 210 - y * 90 // h) if not edit else (230 - y * 60 // h, 120 + x * 60 // w, 90 + y * 70 // h))) for y in range(h))
            part = lambda k, d: struct.pack('>I', len(d)) + k + d + struct.pack('>I', zlib.crc32(k + d))
            png = b'\x89PNG\r\n\x1a\n' + part(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + part(b'IDAT', zlib.compress(rows)) + part(b'IEND', b'')
            return self.send(200, {'created': 1, 'data': [{'b64_json': base64.b64encode(png).decode()}]})
        asked = json.loads(raw)
        if self.path.split('/')[1] in ('strict', 'newgpt', 'inline', 'fussy', 'drop'): return self.picky(self.path.split('/')[1], asked)
        with open('../out/asked.jsonl', 'a', encoding='utf-8') as f: f.write(json.dumps(asked, ensure_ascii=False) + '\n')
        talk = asked['messages']
        at = max(i for i, m in enumerate(talk) if m['role'] == 'user' and not (isinstance(m['content'], list) and '刚才截的屏' in json.dumps(m['content'][:1], ensure_ascii=False)))      # 工具带回来的图也写成一条 user：不算新说的话
        line = talk[at]['content']
        if isinstance(line, str) and line.startswith('〔系统按这句话'): line = line.rsplit('\n\n', 1)[-1]      # 前面贴着翻出来的记忆
        if isinstance(line, str): line = re.sub(r'^〔[^〕]*〕(〔对方给[^〕]*〕\n)*', '', line)      # 前面写着什么时候说的、给它的话贴了什么表情
        if isinstance(line, list): line = next((p['text'] for p in line if p.get('type') == 'text'), '')      # 带图的话：只认字
        if line.startswith('讲讲这篇') and '/page' in line: line = '讲讲这篇'      # 分享来的：有的带标题，有的只有网址
        slow = '再讲' in line
        have = {(t.get('function') or t).get('name') for t in asked.get('tools', [])}
        fetched = lambda m: m['role'] == 'assistant' and m.get('tool_calls') and all(c['function']['name'] == 'load_tools' for c in m['tool_calls'])
        me = ME[line][sum(m['role'] == 'assistant' and not fetched(m) for m in talk[at:])] if line in ME else {'text': TALK}
        if line == '嗯嗯 晚安' and '〔对方给你说的“抱抱。今天早点睡。”贴了 🥰〕' not in json.dumps(talk[at], ensure_ascii=False): me = {'text': '没看到你贴的表情。'}      # 贴了什么得真的带到
        if me.get('must') and me['must'] not in json.dumps([m for m in talk[at:] if m['role'] == 'tool'], ensure_ascii=False): me = {'text': '没看到该看到的。'}      # 工具真把东西拿回来了才照着答
        need = sorted({n for n, _ in me.get('calls', []) if n not in have})
        if need and 'load_tools' in have: me = {'calls': [['load_tools', {'names': need}]]}      # 先拿说明，下一步照原样做
        text = me.get('text', '')
        time.sleep(.9)      # 真的服务商也要想一下
        self.send_response(200); self.send_header('Content-Type', 'text/event-stream'); self.send_header('Connection', 'close'); self.end_headers()
        try:
            think = me.get('think', '')
            for i in range(0, len(think), 6):
                self.wfile.write(('data: ' + json.dumps({'choices': [{'delta': {'reasoning_content': think[i:i + 6]}}]}, ensure_ascii=False) + '\n\n').encode()); self.wfile.flush(); time.sleep(.08)
            for i in range(0, len(text), 9):
                self.wfile.write(('data: ' + json.dumps({'choices': [{'delta': {'content': text[i:i + 9]}}]}, ensure_ascii=False) + '\n\n').encode()); self.wfile.flush(); time.sleep(.7 if slow else .15)
            for n, (name, args) in enumerate(me.get('calls', [])):
                args = json.dumps(args, ensure_ascii=False).replace('{明天}', (datetime.date.today() + datetime.timedelta(days=1)).isoformat()).replace('{今天}', datetime.date.today().isoformat())
                for k in range(0, len(args), 40):
                    if len(args) > 2000: time.sleep(.012)      # 写代码要写一会儿
                    one = {'index': n, 'function': {'arguments': args[k:k + 40]}}
                    if k == 0: one.update(id=f'call_{at}_{n}', type='function'); one['function']['name'] = name
                    self.wfile.write(('data: ' + json.dumps({'choices': [{'delta': {'tool_calls': [one]}}]}, ensure_ascii=False) + '\n\n').encode()); self.wfile.flush()
            self.wfile.write(b'data: [DONE]\n\n')
        except OSError: pass
        self.close_connection = True


ThreadingHTTPServer(('127.0.0.1', 8099), H).serve_forever()
