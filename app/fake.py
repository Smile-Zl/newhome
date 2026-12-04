# 测试时演服务商的：密钥是 good 才让进，说话一坨一坨地吐
import json, time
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


class H(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *a): pass

    def send(self, code, body):
        b = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(code); self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b)

    def do_GET(self):
        if self.headers.get('Authorization') != 'Bearer good': return self.send(401, {'error': {'message': 'no'}})
        self.send(200, {'data': [{'id': 'little-tree', 'created': 2}, {'id': 'text-embedding', 'created': 3}]})

    def do_POST(self):
        slow = '再讲' in json.loads(self.rfile.read(int(self.headers['Content-Length'])))['messages'][-1]['content']
        self.send_response(200); self.send_header('Content-Type', 'text/event-stream'); self.send_header('Connection', 'close'); self.end_headers()
        try:
            for i in range(0, len(TALK), 9):
                self.wfile.write(('data: ' + json.dumps({'choices': [{'delta': {'content': TALK[i:i + 9]}}]}, ensure_ascii=False) + '\n\n').encode()); self.wfile.flush(); time.sleep(.7 if slow else .15)
            self.wfile.write(b'data: [DONE]\n\n')
        except OSError: pass
        self.close_connection = True


ThreadingHTTPServer(('127.0.0.1', 8099), H).serve_forever()
