"""隐私政策：稿子在 design/上架/隐私政策.md（中文一份、英文一份，中间一行 ---）。
跑一遍，生成 App 里「设置 → 关于 → 隐私政策」看的两份：app/Manual/privacy-zh.md、privacy-en.md，
还有放到网上的两页：design/上架/网页/index.html（支持页）、privacy.html。App Store Connect 里要填这两个网址。
手机上放不下宽表，表格一行变成一条。邮箱定了填在 MAIL，日期改了内容就跟着改。"""
import html, re, sys
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent
MAIL = "yowoapp@outlook.com"
DATE = ("2026 年 12 月 29 日", "December 29, 2026")

def rows(text, en):
    out, head = [], False
    for line in text.split("\n"):
        if not line.startswith("|"):
            head = False
            out.append(line)
            continue
        cells = [c.strip() for c in line.strip("|").split("|")]
        if not head:
            head = True      # 表头那一行
            continue
        if set("".join(cells)) <= set("-: "):
            continue
        a, b, c = cells
        out.append(f"- **{a}**: {b}. Purpose: {c[0].lower() + c[1:]}." if en else f"- **{a}**：{b}。用途：{c}。")
    return "\n".join(out)

zh, en = re.split(r"\n---\n", (ROOT / "design/上架/隐私政策.md").read_text(encoding="utf-8"), maxsplit=1)
zh = zh.replace("Yowo 是由【开发者名称】提供的效率类 App。本政策说明 Yowo 如何处理你的信息。", "Yowo 是一款效率类 App。本政策说明 Yowo（“我们”）如何处理你的信息。")
en = en.replace("Yowo is a productivity app provided by [DEVELOPER NAME]. This policy explains how Yowo handles your information.", "Yowo is a productivity app. This policy explains how Yowo (“we”) handles your information.")
zh = zh.replace("【日期】", DATE[0]).replace("【开发者名称】\n邮箱：【邮箱】", "如有疑问，可在 App 的「设置」→「关于」→「反馈」中联系我们" + (f"，或发送邮件至 {MAIL}。" if MAIL else "。"))
en = en.replace("[DATE]", DATE[1]).replace("[DEVELOPER NAME]\nEmail: [EMAIL]", "If you have questions, contact us in the app under Settings > About > Feedback" + (f", or email {MAIL}." if MAIL else "."))
made = {}
for text, name, english in ((zh, "zh", False), (en, "en", True)):
    text = re.sub(r"^\s*# .*\n+", "", rows(text, english)).strip() + "\n"      # 大标题就是页面标题，不重复
    left = re.findall(r"【[^】]*】|\[[A-Z ]+\]", text)
    if left:
        sys.exit(f"{name} 还有没填的：{left}")
    (ROOT / f"app/Manual/privacy-{name}.md").write_text(text, encoding="utf-8", newline="\n")
    print(name, len(text), "字")
    made[name] = text

CSS = """:root{color-scheme:light dark;--ink:#1d1d1f;--soft:#6e6e73;--ground:#fff;--line:#d2d2d7;--link:#0066cc}
@media (prefers-color-scheme:dark){:root{--ink:#f5f5f7;--soft:#a1a1a6;--ground:#000;--line:#424245;--link:#2997ff}}
*{box-sizing:border-box}body{margin:0;background:var(--ground);color:var(--ink);font:17px/1.65 -apple-system,BlinkMacSystemFont,"SF Pro Text","PingFang SC","Microsoft YaHei",sans-serif}
main{max-width:720px;margin:0 auto;padding:56px 20px 80px}h1{font-size:34px;line-height:1.2;margin:0 0 8px}h2{font-size:22px;line-height:1.35;margin:40px 0 10px}
p{margin:12px 0}ul{padding-left:1.2em;margin:12px 0}li{margin:8px 0}a{color:var(--link);text-decoration:none}a:hover{text-decoration:underline}
.soft{color:var(--soft)}hr{border:0;border-top:1px solid var(--line);margin:56px 0}nav{margin:0 0 32px;font-size:15px}nav a{margin-right:20px}"""

def page(title, body):
    return f'''<!doctype html>
<html lang="zh-Hans">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>{title}</title><style>{CSS}</style></head>
<body><main>
{body}
</main></body>
</html>
'''

def web(text):
    out, items = [], []
    def inline(t):
        t = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", html.escape(t, quote=False))
        return t.replace(MAIL, f'<a href="mailto:{MAIL}">{MAIL}</a>') if MAIL else t
    def shut():
        if items:
            out.append("<ul>\n" + "\n".join(f"<li>{i}</li>" for i in items) + "\n</ul>")
            items.clear()
    for line in text.split("\n"):
        if line.startswith("- "):
            items.append(inline(line[2:]))
        elif line.strip():
            shut()
            out.append(f"<h2>{inline(line[3:])}</h2>" if line.startswith("## ") else f"<p>{inline(line)}</p>")
    shut()
    return "\n".join(out)

site = ROOT / "design/上架/网页"
site.mkdir(exist_ok=True)
site.joinpath("privacy.html").write_text(page("Yowo 隐私政策 · Privacy Policy", f'''<nav><a href="index.html">Yowo</a><a href="#zh">中文</a><a href="#en">English</a></nav>
<section id="zh"><h1>Yowo 隐私政策</h1>
{web(made["zh"])}
</section>
<hr>
<section id="en" lang="en"><h1>Yowo Privacy Policy</h1>
{web(made["en"])}
</section>'''), encoding="utf-8", newline="\n")
mail = f'<a href="mailto:{MAIL}">{MAIL}</a>'
site.joinpath("index.html").write_text(page("Yowo", f'''<h1>Yowo</h1>
<p class="soft">你的 AI，你的空间</p>
<p>连接自己的 AI 服务，在一个地方聊天、通话、记录和创作。对话存储在你的设备和你自己的 iCloud 中，无需注册账号。适用于 iPhone 和 iPad。</p>
<h2>支持</h2>
<p>使用中遇到问题，可在 App 的「设置」→「关于」→「反馈」中告诉我们，或发送邮件至 {mail}。</p>
<p><a href="privacy.html#zh">隐私政策</a></p>
<hr>
<section lang="en">
<p class="soft">Your AI. Your space.</p>
<p>Connect your own AI services to chat, call, take notes, and create in one place. Conversations stay on your device and in your own iCloud, with no account to sign up for. For iPhone and iPad.</p>
<h2>Support</h2>
<p>If something isn’t working, tell us in the app under Settings &gt; About &gt; Feedback, or email {mail}.</p>
<p><a href="privacy.html#en">Privacy Policy</a></p>
</section>'''), encoding="utf-8", newline="\n")
print("网页两页写好了")
