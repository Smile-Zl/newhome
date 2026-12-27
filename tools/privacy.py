"""隐私政策：稿子在 design/上架/隐私政策.md（中文一份、英文一份，中间一行 ---）。
跑一遍，生成 App 里「设置 → 关于 → 隐私政策」看的两份：app/Manual/privacy-zh.md、privacy-en.md。
手机上放不下宽表，表格一行变成一条。邮箱定了填在 MAIL，日期改了内容就跟着改。"""
import re, sys
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent
MAIL = ""
DATE = ("2026 年 12 月 28 日", "December 28, 2026")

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
for text, name, english in ((zh, "zh", False), (en, "en", True)):
    text = re.sub(r"^\s*# .*\n+", "", rows(text, english)).strip() + "\n"      # 大标题就是页面标题，不重复
    left = re.findall(r"【[^】]*】|\[[A-Z ]+\]", text)
    if left:
        sys.exit(f"{name} 还有没填的：{left}")
    (ROOT / f"app/Manual/privacy-{name}.md").write_text(text, encoding="utf-8", newline="\n")
    print(name, len(text), "字")
