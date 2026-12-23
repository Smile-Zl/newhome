# 请别人来测（TestFlight）

## 两种请法

- **内部测试**：对方要先加进你的 App Store Connect 团队（用 Apple ID 邀请成“用户”），最多 100 人。不用苹果审，传上去就能装。适合很熟的一两个人。
- **外部测试**：发一个公开链接或邮件邀请，最多 1 万人。**每个版本的第一个包要先过苹果的测试版审核**（一般一两天），之后同一版本的新包多半不用再审。适合小红书上认识的人。

外部测试在 App Store Connect → TestFlight → 测试信息 里要填下面这些（以页面上标了必填的为准）。【】里的要你定。

## 测试信息

**反馈邮箱**：【邮箱】（会显示给测试的人，建议专门开一个）
**隐私政策网址**：【网址】（把 隐私政策.md 放到一个公开网页上）

**测试版 App 描述（中文）**

Yowo 是连接你自己 AI 服务的效率工具。连上 DeepSeek、Claude、GPT 等服务后，可以聊天、通话、让 AI 记住事情、制作小应用、设定提醒。对话存储在你的设备和你自己的 iCloud 备份中，无需注册账号。使用时需要你自己的 AI 服务密钥，费用由该服务收取。

**Beta App Description（English）**

Yowo is a productivity app for the AI services you already use. Connect DeepSeek, Claude, GPT, or another service to chat, make voice calls, have the AI remember things, build small apps, and set reminders. Conversations are stored on your device and in your own iCloud backup, and no account is needed. You’ll need your own API key for an AI service, which bills you directly.

**这个版本请测试（中文）**（每次传新包时改这一段）

- 连接一个 AI 服务，发几条消息，试试“十分钟后提醒我喝水”“做一个记账本”。
- 长按首页日期 →「编辑首页」，添加便签、照片，拖动、移除。
- 「设置」→「外观」换主题、气泡和卡片材质。
- iPad：窗口足够宽时（例如全屏横放），「对话」页左边是列表、右边是聊天。
- 遇到问题：截屏后在 TestFlight 里提交反馈，或在「设置」→「关于」→「反馈」中发帖。

**What to Test（English）**

- Connect an AI service and send a few messages. Try “Remind me to drink water in 10 minutes” or “Make an expense tracker.”
- Touch and hold the date on Home, tap Edit Home, then add, move, and remove notes and photos.
- In Settings > Appearance, change the theme, bubble style, and card material.
- On iPad, when the window is wide enough (for example, full screen in landscape), the Conversations tab shows the list on the left and the conversation on the right.
- If something goes wrong, take a screenshot and send feedback in TestFlight, or go to Settings > About > Feedback.

**测试版审核信息**：照 审核和问卷.md 里的「审核说明」填，登录信息那栏放给审核员用的密钥（单独建一把、限好额度、审完就删）。

## 测试的人要知道的

- 设备：iOS 26 或更新的 iPhone、iPad。先在 App Store 装 TestFlight，再点邀请链接。
- 要有自己的 AI 服务密钥，比如在 DeepSeek 开放平台充一点钱、建一把。花多少由那家服务收。
- 东西都存在他自己的手机上，登着 iCloud 的每天还会备份一份到他自己的 iCloud（能关），你看不到他的聊天。
- 测试版 90 天后过期，到时装新的。

## 给对方的一段话（草稿，你改了再发）

我在做一个叫 Yowo 的 iPhone/iPad app，连自己的 AI（DeepSeek、Claude 这些）用：聊天、打电话、记事、做小应用，东西都存在手机上，不用注册。现在在内测，想请你帮忙试试，挑挑毛病。要先装 TestFlight，再点这个链接：【链接】。需要你自己有一个 AI 服务的密钥，费用是那家收的，不经过我。用的时候哪里不顺手，截屏在 TestFlight 里反馈给我就行，谢谢！
