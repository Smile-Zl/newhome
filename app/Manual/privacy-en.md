Effective date: January 1, 2027

Yowo is a productivity app. This policy explains how Yowo (“we”) handles your information.

## Summary

- You don’t need an account to use Yowo.
- We don’t operate servers that collect user data. We don’t sell your information, and the app contains no ads, analytics, or tracking code. Only when you post in Feedback are your posts stored in iCloud storage that Apple provides to us (CloudKit).
- Your conversations, memories, creations, and settings are stored on your device.
- What you send goes directly from your device to the AI service you connect. The first time you connect a service, Yowo tells you where your content will be sent and connects only after you allow it.

## 1. Information Stored on Your Device

The following is stored on your device, and we can’t access it:

- Conversations, AI memories, journals, the knowledge base, and imported materials
- Apps, documents, and images you create with AI
- Appearance and feature settings, and usage statistics
- API keys, and the authorization you grant when you sign in to an external connection. They are kept in the system keychain, can be used only on this device, and aren’t transferred with backups
- Sign-in sessions and website data in the built-in browser
- Diagnostic records of unexpected quits and unresponsiveness, up to 10 at a time

## 2. iCloud Backup and Sync

If your device is signed in to iCloud, Yowo by default backs up at most once a day to your own iCloud storage and keeps the 3 most recent backups from each device. Each backup folder’s name includes the device type (iPhone or iPad) and a random ID created by Yowo, used only to tell your devices apart; it isn’t a hardware identifier. Backups include conversations, memories, creations, and settings. They don’t include keys for AI services or the raw health records Yowo reads. You can turn off automatic backup in Settings > Backup and delete existing backups in iCloud storage management on your iPhone. iCloud is provided by Apple and is subject to Apple’s privacy policy.

**Sync (off by default)**: If you turn on sync in Settings > Sync, your one-on-one conversations (text, images, and voice messages), memories (including journal and knowledge base entries), your AIs’ names, avatars, and prompts, your nickname, and data in the built-in apps (Budget, Countdown, Habit Tracker, and Pomodoro Timer) are stored in your own private iCloud database so they stay up to date across devices signed in to the same Apple Account. Text is stored in encrypted fields. We can’t access this content. Group chats, other creations, and keys for AI services aren’t synced. If you turn sync off, content already in iCloud stays there until you delete it in iCloud storage management.

## 3. Information Sent to Third Parties

Information is sent to a service only after you connect or turn on that service, and it is subject to that service’s privacy policy.

- **The AI service you connect, such as DeepSeek, Anthropic (Claude), OpenAI (GPT), Google (Gemini), Moonshot (Kimi), Alibaba Cloud (Qwen), Zhipu (GLM), MiniMax, SiliconFlow, or a relay address you enter**: Messages, photos, and files you send; related memories and conversations; calendar events, reminders, location (place names), contacts, health data, photos, web pages, and other content you allow the AI to read; and a screenshot of the current Yowo screen when the AI looks at it. With your permission, images or questions may also be sent to another AI service you’ve connected for help. Purpose: generating replies and images, and carrying out your requests.
- **Image services: Volcengine Ark, fal, or your own computer (Apple’s Image Playground creates images on your device and doesn’t use these services)**: Your description of the image, and any picture you ask to edit or turn into a video. Purpose: generating and editing images, and generating videos.
- **Web search services: Tavily, Brave Search, Bocha, or your own SearXNG**: Search terms. Purpose: web search.
- **Voice services: ElevenLabs, MiniMax, OpenAI**: Text to be read aloud. Purpose: read-aloud.
- **Live Voice: OpenAI, Google (Gemini), Alibaba Cloud (Qwen), turned on separately for each service**: Call audio, recent conversation, and the personality and relationship settings you gave that AI. Purpose: live voice calls.
- **Apple speech recognition**: Speech. You can choose to have speech recognized only on your device. Purpose: converting speech to text.
- **Apple Weather, Open-Meteo**: The place you look up; your approximate location when you check local weather. Purpose: showing the weather.
- **Apple Maps**: The place names you search for and the surrounding area; coordinates when your current location is converted to a place name. Purpose: finding nearby places and setting reminders for arriving at or leaving a place.
- **The maps app you choose (Apple Maps, Amap, Baidu Maps)**: Your destination. Purpose: navigation.
- **MCP services and Home Assistant that you add**: The content of requests the AI makes to the service. Purpose: carrying out your requests.
- **Yowo Host on your own computer**: Tasks you hand off to your computer and, if you turn on Show Conversations on Computer, recent conversations. Encrypted end to end. Purpose: running tasks and continuing conversations on your computer. When you send a message there, the conversation is sent to the AI service set up on that computer.
- **Websites you visit in the built-in browser; when what you type in the address bar isn’t a web address, it is sent to Bing as a search**: The same as in any browser. Purpose: browsing and searching the web.

**Proactive Messages**: When you turn on Proactive Messages for an AI, Yowo contacts that AI service in the background from time to time, and the AI decides whether to send you a message. These requests include recent conversation, related memories, and the next two days of calendar events (if you’ve allowed calendar access). They use your API key and count toward your usage. This feature is off by default.

You can disconnect a service at any time, or turn off permissions and revoke access in Settings > Tool Permissions.

## 4. System Permissions

Yowo asks for a permission only when you use a related feature. If you decline, other features keep working.

- **Microphone and Speech Recognition:** voice messages and voice calls. When the sleep timer is on, sounds such as snoring and coughing are analyzed on your device and aren’t uploaded; what you say during the call is still handled as described above for Apple speech recognition or Live Voice. The time you fell asleep, the number of times you snored or coughed, and the text of any sleep talking are saved as a note in that conversation.
- **Camera:** taking photos, showing the AI what you see during voice calls, and scanning QR codes.
- **Photos:** sending photos, or having the AI look for them in your library. Text and scene recognition happens on your device; the results and the photos found are sent to the AI you use.
- **Location:** your current location is obtained once when you ask about nearby places or the weather, and the place name (down to the street) is sent to the AI you use. Reminders for arriving at or leaving a place are evaluated by the system. Yowo doesn’t track your location continuously.
- **Calendars, Reminders, and Music Library:** used when you ask the AI to do something related. Calendars are also used for Proactive Messages and widgets.
- **Contacts:** used to find a contact when you ask the AI to make a call, send a message, or look up contact details. The names, contact details, and birthdays found are sent to the AI you use.
- **Home (HomeKit):** viewing and controlling your home devices.
- **Health:** see the next section.
- **Local Network:** connecting to your computer and devices at home.
- **Notifications and Alarms:** delivering the reminders you set.

## 5. Health Data

With your permission, Yowo reads steps, sleep, heart rate, active energy, weight, and workouts to answer your questions. What it reads is sent to the AI service you’re using, and Yowo asks for your consent separately before reading for the first time. Health data is never used for advertising, marketing, or data mining. Raw records aren’t saved in conversations or stored in iCloud. Anything the AI mentions in its replies is part of the conversation, and is saved and backed up with it. When you turn on Live Heart Rate on Apple Watch, a temporary workout session is started for continuous measurement and discarded when you turn it off; when you ask the AI about your heart rate, your current heart rate is sent to the AI you use. Information provided by Yowo is not a substitute for professional medical advice.

## 6. Feedback and Diagnostics

**Feedback board**: When you post in Feedback, your post and nickname are stored in iCloud storage that Apple provides to us (the CloudKit public database). Yowo tells posters apart by the iCloud account signed in on your device: we and other users see only your nickname and a random ID, never your Apple Account, name, or email. Public posts are visible to all Yowo users; posts marked Only Visible to Developer are visible only to you and the developer. You can delete your own posts at any time. We remove content that breaks the rules and may ban users who break them from posting. When you report a post, its content, the poster’s ID, and your reason are sent to the developer and deleted once the report has been handled; users you block are saved only on your device.

**Diagnostics**: Diagnostic records stay on your device. What you write, and any diagnostics you choose to include, is sent only when you share it yourself in Settings > Report a Problem, and only to the recipient you choose. You can review everything before sharing. If you’ve turned on Share With App Developers in system settings, Apple may provide us with anonymous crash reports.

## 7. Retention and Deletion

- You can delete conversations, memories, creations, materials, and website data in the app.
- Deleting the app removes its data from your device. The system may keep keys in the keychain; to clear them, disconnect each service before deleting the app.
- For content already sent to a third-party service, follow that service’s instructions for deletion.

## 8. Children’s Privacy

Yowo isn’t directed to children under 13, or under the higher age set by local law. We don’t knowingly collect information from children.

## 9. Changes to This Policy

We’ll post updates on this page and revise the effective date.

## 10. Contact Us

If you have questions, contact us in the app under Settings > About > Feedback, or email yowoapp@outlook.com.
