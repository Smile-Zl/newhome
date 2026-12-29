# 假 AI：看用户说的话决定演哪一出
import json, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
OLD, PORT, LOG = sys.argv[1], int(sys.argv[2]), sys.argv[3]
DOC = '# 本周资料\n\n三份资料合成一份，按主题分成两类。\n\n## 市场\n\n- 三家同类产品的价格和卖点\n- 上半年的增长集中在二线城市\n\n## 用户\n\n- 最常提到的是「找不到入口」\n- 六成的人在手机上完成第一步\n'
class H(BaseHTTPRequestHandler):
    def log_message(s, *a): pass
    def do_POST(s):
        b = json.loads(s.rfile.read(int(s.headers['Content-Length']))); ms = b['messages']
        said = [m for m in ms if m['role'] == 'user'][-1]['content']; at = len([m for m in ms[ms.index([m for m in ms if m['role'] == 'user'][-1]):] if m['role'] == 'tool'])
        open(LOG, 'a', encoding='utf-8').write(json.dumps([at, said[:900], (ms[-1].get('content') or '')[:200]], ensure_ascii=False) + '\n')
        time.sleep(5 if '再短' in said else 1.2)
        call = lambda n, a: {'role': 'assistant', 'content': None, 'tool_calls': [{'id': f'c{time.time()}', 'type': 'function', 'function': {'name': n, 'arguments': json.dumps(a, ensure_ascii=False)}}]}
        play = [call('run_command', {'command': 'Get-ChildItem 资料'}), call('write_file', {'name': '本周资料.md', 'content': DOC}), call('run_command', {'command': f'Remove-Item "{OLD}" -Recurse'})]
        if '几点' in said: m = {'role': 'assistant', 'content': '悉尼比杭州早三个小时。杭州晚上八点，悉尼是十一点。'}
        elif '坏' in said: s.send_response(400); s.end_headers(); s.wfile.write(b'model not found'); return
        elif '再短' in said: m = call('write_file', {'name': '本周资料.md', 'content': DOC[:60]}) if at == 0 else {'role': 'assistant', 'content': '改好了，只留了开头。'}
        else: m = play[at] if at < 3 else {'role': 'assistant', 'content': '整理好了，旧的那些已经处理。'}
        out = json.dumps({'choices': [{'message': m, 'finish_reason': 'stop'}], 'usage': {'total_tokens': 100}}).encode()
        s.send_response(200); s.send_header('Content-Length', str(len(out))); s.end_headers(); s.wfile.write(out)
ThreadingHTTPServer(('127.0.0.1', PORT), H).serve_forever()
