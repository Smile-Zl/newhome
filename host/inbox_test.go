package main

import (
	"bufio"
	"context"
	"fmt"
	"mime"
	"net"
	"strings"
	"testing"
	"time"
)

func TestParseICSAndUpcoming(t *testing.T) {
	ics := "BEGIN:VCALENDAR\r\n" +
		"BEGIN:VEVENT\r\nUID:a\r\nSUMMARY:牙医\r\nLOCATION:市中心\\, 二楼\r\nDTSTART:20261210T013000Z\r\nEND:VEVENT\r\n" +
		"BEGIN:VEVENT\r\nUID:b\r\nSUMMARY:生日\r\nDTSTART;VALUE=DATE:20261211\r\nEND:VEVENT\r\n" +
		"BEGIN:VEVENT\r\nUID:c\r\nSUMMARY:很久以后\r\nDTSTART:20270301T090000\r\nEND:VEVENT\r\n" +
		"BEGIN:VEVENT\r\nUID:d\r\nSUMMARY:取消了\r\nSTATUS:CANCELLED\r\nDTSTART:20261210T090000\r\nEND:VEVENT\r\n" +
		"BEGIN:VEVENT\r\nUID:e\r\nSUMMARY:很长的标题被折\r\n 了行\r\nDTSTART:20261212T090000\r\nEND:VEVENT\r\n" +
		"END:VCALENDAR\r\n"
	evs := parseICS(ics)
	if len(evs) != 5 {
		t.Fatalf("应该读出 5 个，读出 %d 个", len(evs))
	}
	if evs[0].Where != "市中心, 二楼" || !evs[1].AllDay || evs[4].Title != "很长的标题被折了行" {
		t.Fatalf("内容不对：%+v", evs)
	}
	now := time.Date(2026, 12, 9, 15, 0, 0, 0, time.Local)
	out := upcoming(evs, now, 7)
	if !strings.Contains(out, "牙医（市中心, 二楼）") || !strings.Contains(out, "12-11 Fri 全天 生日") || !strings.Contains(out, "很长的标题被折了行") {
		t.Fatalf("接下来 7 天的不对：\n%s", out)
	}
	if strings.Contains(out, "很久以后") || strings.Contains(out, "取消了") {
		t.Fatalf("不该有的出现了：\n%s", out)
	}
	if strings.Index(out, "牙医") > strings.Index(out, "生日") {
		t.Fatalf("没按时间排：\n%s", out)
	}
	if got := upcoming(nil, now, 3); got != "接下来 3 天没有日程" {
		t.Fatal(got)
	}
}

func TestRecurringEvents(t *testing.T) {
	ics := "BEGIN:VEVENT\nUID:w\nSUMMARY:周会\nDTSTART:20261102T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO,WE\nEXDATE:20261209T100000\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:w\nSUMMARY:周会（改到下午）\nRECURRENCE-ID:20261214T100000\nDTSTART:20261214T150000\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:d\nSUMMARY:吃药\nDTSTART:20261201T080000\nRRULE:FREQ=DAILY;COUNT=10\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:y\nSUMMARY:纪念日\nDTSTART;VALUE=DATE:20201212\nRRULE:FREQ=YEARLY\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:m\nSUMMARY:交房租\nDTSTART:20260131T090000\nRRULE:FREQ=MONTHLY;UNTIL=20261231\nEND:VEVENT\n"
	evs := parseICS(ics)
	now := time.Date(2026, 12, 9, 0, 0, 0, 0, time.Local)
	out := upcoming(evs, now, 7) // 12-09 到 12-15
	lines := strings.Split(out, "\n")
	count := func(s string) int {
		n := 0
		for _, l := range lines {
			if strings.HasSuffix(l, " "+s) {
				n++
			}
		}
		return n
	}
	// 周一周三的周会：12-09 跳过了，12-14 那次改到下午
	if count("周会") != 0 || !strings.Contains(out, "12-14 Mon 15:00 周会（改到下午）") {
		t.Fatalf("周会不对：\n%s", out)
	}
	// 每天吃药，一共 10 次：12-01 到 12-10，这里能看到 09、10 两次
	if count("吃药") != 2 {
		t.Fatalf("吃药应该 2 次：\n%s", out)
	}
	if !strings.Contains(out, "12-12 Sat 全天 纪念日") {
		t.Fatalf("每年的纪念日没算出来：\n%s", out)
	}
	if strings.Contains(out, "交房租") {
		t.Fatalf("12 月 31 号不在这 7 天里：\n%s", out)
	}
	// 周会往后看两周：12-16（三）、12-21（一）、12-23（三）都在
	out = upcoming(evs, time.Date(2026, 12, 15, 0, 0, 0, 0, time.Local), 9)
	for _, d := range []string{"12-16 Wed 10:00 周会", "12-21 Mon 10:00 周会", "12-23 Wed 10:00 周会"} {
		if !strings.Contains(out, d) {
			t.Fatalf("少了 %s：\n%s", d, out)
		}
	}
	// 交房租：31 号的，没有 31 号的月份跳过；12-31 还在 UNTIL 里
	out = upcoming(evs, time.Date(2026, 12, 25, 0, 0, 0, 0, time.Local), 10)
	if !strings.Contains(out, "12-31 Thu 09:00 交房租") {
		t.Fatalf("交房租没算出来：\n%s", out)
	}
	if n := len(occurrences(evs[4], time.Date(2026, 1, 1, 0, 0, 0, 0, time.Local), time.Date(2027, 6, 1, 0, 0, 0, 0, time.Local))); n != 7 {
		t.Fatalf("有 31 号的月份一年 7 个，算出 %d 个", n)
	}
}

func TestMailText(t *testing.T) {
	plain := mailText("text/plain; charset=utf-8", "quoted-printable", strings.NewReader("=E4=BD=A0=E5=A5=BD=\r\n world"))
	if plain != "你好 world" {
		t.Fatalf("quoted-printable：%q", plain)
	}
	b64 := mailText("text/plain; charset=UTF-8", "base64", strings.NewReader("5L2g5aW9\r\n"))
	if b64 != "你好" {
		t.Fatalf("base64：%q", b64)
	}
	multi := "--x\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<p>网页<b>版</b></p><script>bad()</script>\r\n--x\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n纯文字版\r\n--x--\r\n"
	if got := mailText(`multipart/alternative; boundary="x"`, "", strings.NewReader(multi)); got != "纯文字版" {
		t.Fatalf("有纯文字先用纯文字：%q", got)
	}
	onlyHTML := "--x\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<p>只有网页&amp;版</p><style>p{}</style>\r\n--x--\r\n"
	if got := strings.TrimSpace(mailText(`multipart/alternative; boundary="x"`, "", strings.NewReader(onlyHTML))); got != "只有网页&版" {
		t.Fatalf("只有网页版要去掉标签：%q", got)
	}
	if got := mailText("text/plain; charset=gb2312", "", strings.NewReader("\xc4\xe3\xba\xc3")); got != "你好" {
		t.Fatalf("GBK（标成 GB2312）：%q", got)
	}
	if got := mailText("text/html; charset=big5", "", strings.NewReader("<b>\xa7\x41\xa6\x6e</b>")); strings.TrimSpace(got) != "你好" {
		t.Fatalf("Big5：%q", got)
	}
	if got := mailText("text/plain; charset=x-made-up", "", strings.NewReader("abc")); !strings.Contains(got, "暂时读不了") {
		t.Fatalf("不认得的编码不该给乱码：%q", got)
	}
	if got := decodeHeader(new(mime.WordDecoder), "=?GBK?B?xOO6ww==?= =?gb2312?Q?=C4=E3?="); got != "你好你" {
		t.Fatalf("GBK 标题：%q", got)
	}
	if got := mailText("application/pdf", "base64", strings.NewReader("AAAA")); got != "" {
		t.Fatalf("附件不该读：%q", got)
	}
}

func TestInboxFor(t *testing.T) {
	if len(inboxFor(State{})) != 0 {
		t.Fatal("什么都没设不该给工具")
	}
	got := inboxFor(State{Calendars: []string{"https://x/a.ics"}})
	if len(got) != 1 || got[0].Name != "calendar_upcoming" {
		t.Fatalf("只设了日历：%v", got)
	}
	if len(inboxFor(State{Mail: &MailConf{Server: "imap.x.com:993"}})) != 2 {
		t.Fatal("只设了邮箱应该两样")
	}
	if !isInbox("mail_read") || isInbox("read_web") {
		t.Fatal("isInbox")
	}
	if out := useInbox(nil, State{}, "mail_search", nil); !strings.Contains(out, "还没在电脑上设置邮箱") {
		t.Fatal(out)
	}
}

// 假的收信服务器：照着命令回话，看搜索、取标题、读正文对不对，也看有没有乱发会改邮件的命令
func TestIMAPFake(t *testing.T) {
	cli, srv := net.Pipe()
	defer cli.Close()
	var seen []string
	go func() {
		r := bufio.NewReader(srv)
		hdr := func(uid int, from, subj, date string) string {
			h := "From: " + from + "\r\nSubject: " + subj + "\r\nDate: " + date + "\r\n\r\n"
			return fmt.Sprintf("* %d FETCH (UID %d BODY[HEADER.FIELDS (FROM SUBJECT DATE)] {%d}\r\n%s)\r\n", uid, uid, len(h), h)
		}
		for {
			l, err := r.ReadString('\n')
			if err != nil {
				return
			}
			tag, line, _ := strings.Cut(strings.TrimSpace(l), " ")
			seen = append(seen, line)
			switch {
			case strings.HasPrefix(line, "UID SEARCH"):
				fmt.Fprint(srv, "* SEARCH 7 9\r\n")
			case strings.HasPrefix(line, "UID FETCH 9,7 "):
				fmt.Fprint(srv, hdr(7, `"Ann" <ann@x.com>`, "=?UTF-8?B?5Lya6K6u?=", "Mon, 7 Dec 2026 10:00:00 +0000"))
				fmt.Fprint(srv, hdr(9, "shop@x.com", "Your order UID 999", "Tue, 8 Dec 2026 10:00:00 +0000")) // 标题里有像 UID 的字
			case strings.HasPrefix(line, "UID FETCH 9 (BODY.PEEK[]<0."):
				m := "From: shop@x.com\r\nSubject: Your order\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n已发货，单号 123\r\n"
				fmt.Fprintf(srv, "* 2 FETCH (BODY[]<0> {%d}\r\n%s UID 9)\r\n", len(m), m) // UID 放在后面也认
			}
			fmt.Fprint(srv, tag+" OK done\r\n")
		}
	}()
	c := &imapConn{conn: cli, r: bufio.NewReader(cli)}
	list, err := c.recent(7, "")
	if err != nil || len(list) != 2 {
		t.Fatalf("%v %v", list, err)
	}
	if !strings.HasPrefix(list[0], "#9 ") || !strings.Contains(list[1], "Ann <ann@x.com>") || !strings.Contains(list[1], "会议") {
		t.Fatalf("新的在前、标题要解开：%v", list)
	}
	only, _ := c.recent(7, "ANN")
	if len(only) != 1 || !strings.HasPrefix(only[0], "#7 ") {
		t.Fatalf("按发件人找：%v", only)
	}
	body, err := c.read(9)
	if err != nil || !strings.Contains(body, "已发货，单号 123") || !strings.Contains(body, "主题：Your order") {
		t.Fatalf("%q %v", body, err)
	}
	for _, s := range seen {
		if strings.Contains(s, "STORE") || strings.Contains(s, "EXPUNGE") || (strings.Contains(s, "BODY[") && !strings.Contains(s, "BODY.PEEK[")) {
			t.Fatalf("只读不该发这个：%s", s)
		}
	}
}

func TestICSReviewCases(t *testing.T) {
	keep := time.Local
	defer func() { time.Local = keep }()
	syd, _ := time.LoadLocation("Australia/Sydney")
	time.Local = syd // 电脑在悉尼，日程是纽约的
	ics := "BEGIN:VEVENT\nUID:a\nSUMMARY:看牙\nDTSTART:20261210T090000\nBEGIN:VALARM\nSUMMARY:Alarm notification\nTRIGGER:-PT10M\nEND:VALARM\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:ny\nSUMMARY:纽约周会\nDTSTART;TZID=America/New_York:20260105T090000\nRRULE:FREQ=WEEKLY\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:ms\nSUMMARY:Outlook 会\nDTSTART;TZID=\"(UTC+10:00) Canberra, Melbourne, Sydney\":20261211T100000\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:q\nSUMMARY:带引号\nDTSTART;TZID=\"America/New_York\":20261211T090000\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:m\nSUMMARY:第二个周二\nDTSTART:20260113T190000\nRRULE:FREQ=MONTHLY;BYDAY=2TU\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:wd\nSUMMARY:工作日站会\nDTSTART:20261201T093000\nRRULE:FREQ=DAILY;BYDAY=MO,TU,WE,TH,FR\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:tg\nSUMMARY:感恩节\nDTSTART;VALUE=DATE:20201126\nRRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=4TH\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:odd\nSUMMARY:怪规则\nDTSTART:20261001T080000\nRRULE:FREQ=MONTHLY;BYSETPOS=-1;BYDAY=MO,TU\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:trip\nSUMMARY:出差\nDTSTART;VALUE=DATE:20261207\nDTEND;VALUE=DATE:20261212\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:old\nSUMMARY:每天吃药\nDTSTART:19990101T080000\nRRULE:FREQ=DAILY\nEND:VEVENT\n" +
		"BEGIN:VEVENT\nUID:esc\nSUMMARY:路径 C:\\\\temp\\N第二行\nDTSTART:20261212T120000\nEND:VEVENT\n"
	evs := parseICS(ics)
	if len(evs) != 11 {
		t.Fatalf("应该 11 个（引号里有冒号的不能丢），读出 %d 个", len(evs))
	}
	if evs[0].Title != "看牙" {
		t.Fatalf("提醒里的标题盖掉了日程标题：%q", evs[0].Title)
	}
	now := time.Date(2026, 12, 9, 0, 0, 0, 0, syd)
	out := upcoming(evs, now, 7) // 悉尼 12-09 到 12-15
	for _, w := range []string{
		"12-10 Thu 09:00 看牙",
		"12-11 Fri 10:00 Outlook 会",      // 悉尼时间
		"12-12 Sat 01:00 带引号",            // 纽约 12-11 09:00 = 悉尼 12-12 01:00
		"12-07 Mon 全天（到 12-11） 出差",       // 还没完的也在
		`12-12 Sat 12:00 路径 C:\temp 第二行`, // 转义：\\ 是反斜杠，\N 是换行
		"12-15 Tue 01:00 纽约周会",           // 纽约周一 9 点 = 悉尼周二 1 点
	} {
		if !strings.Contains(out, w) {
			t.Fatalf("少了「%s」：\n%s", w, out)
		}
	}
	if strings.Contains(out, "第二个周二") || strings.Contains(out, "怪规则") || strings.Contains(out, "Sat 09:30 工作日站会") || strings.Contains(out, "Sun 09:30 工作日站会") {
		t.Fatalf("不该有的出现了：\n%s", out)
	}
	if !strings.Contains(out, "12-09 Wed 09:30 工作日站会") || !strings.Contains(out, "12-14 Mon 09:30 工作日站会") || strings.Count(out, "每天吃药") != 7 {
		t.Fatalf("工作日或每天的不对：\n%s", out)
	}
	// 每月第二个周二：2026-12-08；感恩节：11 月第四个周四
	if got := occurrences(evs[4], time.Date(2026, 12, 1, 0, 0, 0, 0, syd), time.Date(2027, 1, 1, 0, 0, 0, 0, syd)); len(got) != 1 || got[0].Day() != 8 {
		t.Fatalf("第二个周二：%v", got)
	}
	if got := occurrences(evs[6], time.Date(2027, 1, 1, 0, 0, 0, 0, syd), time.Date(2028, 1, 1, 0, 0, 0, 0, syd)); len(got) != 1 || got[0].Format("01-02 Mon") != "11-25 Thu" {
		t.Fatalf("感恩节：%v", got)
	}
	// 纽约周会在七月：还是纽约的 9 点
	ny, _ := time.LoadLocation("America/New_York")
	if got := occurrences(evs[1], time.Date(2027, 7, 1, 0, 0, 0, 0, ny), time.Date(2027, 7, 8, 0, 0, 0, 0, ny)); len(got) != 1 || got[0].In(ny).Hour() != 9 {
		t.Fatalf("跨夏令时漂了：%v", got)
	}
	// 每月最后一个周五
	last := event{Start: time.Date(2026, 1, 30, 17, 0, 0, 0, syd), Rule: "FREQ=MONTHLY;BYDAY=-1FR"}
	if got := occurrences(last, time.Date(2026, 12, 1, 0, 0, 0, 0, syd), time.Date(2027, 1, 1, 0, 0, 0, 0, syd)); len(got) != 1 || got[0].Day() != 25 {
		t.Fatalf("最后一个周五：%v", got)
	}
}

func TestMailBodyNotAttachment(t *testing.T) {
	m := "--outer\r\nContent-Type: multipart/alternative; boundary=inner\r\n\r\n--inner\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n这是正文\r\n--inner\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<p>这是正文</p>\r\n--inner--\r\n" +
		"--outer\r\nContent-Type: text/plain; name=a.txt\r\nContent-Disposition: attachment; filename=a.txt\r\n\r\nATTACHMENT CONTENT\r\n--outer--\r\n"
	if got := strings.TrimSpace(mailText(`multipart/mixed; boundary=outer`, "", strings.NewReader(m))); got != "这是正文" {
		t.Fatalf("读成附件了：%q", got)
	}
}

func TestAfterInbox(t *testing.T) {
	for _, n := range []string{"WebFetch", "WebSearch", "Bash", "read_web", "run_command", "browser_open", "browser_navigate", "mcp__playwright__browser_type", "browser_click", "Task"} {
		if afterInbox(n, map[string]any{}) == "" {
			t.Fatalf("%s 读过邮件后该先问", n)
		}
	}
	for _, n := range []string{"Read", "browser_snapshot", "browser_shot", "mail_read", "TodoWrite", "write_file"} {
		if afterInbox(n, nil) != "" {
			t.Fatalf("%s 不用问", n)
		}
	}
}

func TestCalendarErrorHidesLink(t *testing.T) {
	out := useInbox(context.Background(), State{Calendars: []string{"https://127.0.0.1:1/calendar/ical/private-SECRET123/basic.ics"}}, "calendar_upcoming", nil)
	if strings.Contains(out, "SECRET123") || !strings.Contains(out, "第 1 个日历读不到") {
		t.Fatalf("%s", out)
	}
}

func TestICSRound2(t *testing.T) {
	syd, _ := time.LoadLocation("Australia/Sydney")
	from, to := time.Date(2026, 12, 1, 0, 0, 0, 0, syd), time.Date(2027, 1, 1, 0, 0, 0, 0, syd)
	for _, y := range []int{2025, 2023, 2020, 1990} { // 很多年前开始的每月日程也算得到
		rent := event{Start: time.Date(y, 1, 15, 9, 0, 0, 0, syd), Rule: "FREQ=MONTHLY"}
		if got := occurrences(rent, from, to); len(got) != 1 || got[0].Day() != 15 {
			t.Fatalf("%d 年开始的每月 15 号：%v", y, got)
		}
		second := event{Start: time.Date(y, 1, 13, 19, 0, 0, 0, syd), Rule: "FREQ=MONTHLY;BYDAY=2TU"}
		if got := occurrences(second, from, to); len(got) != 1 || got[0].Day() != 8 {
			t.Fatalf("%d 年开始的第二个周二：%v", y, got)
		}
		bday := event{Start: time.Date(y, 12, 20, 0, 0, 0, 0, syd), AllDay: true, Rule: "FREQ=YEARLY"}
		if got := occurrences(bday, from, to); len(got) != 1 || got[0].Day() != 20 {
			t.Fatalf("%d 年开始的每年：%v", y, got)
		}
	}
	// 隔周，一周从周一算：周一和周日是同一期
	bi := event{Start: time.Date(2026, 11, 30, 10, 0, 0, 0, syd), Rule: "FREQ=WEEKLY;INTERVAL=2;WKST=MO;BYDAY=MO,SU"}
	got := occurrences(bi, from, time.Date(2026, 12, 29, 0, 0, 0, 0, syd))
	var days []int
	for _, g := range got {
		days = append(days, g.Day())
	}
	if fmt.Sprint(days) != "[6 14 20 28]" {
		t.Fatalf("隔周（周一起算）：%v", days)
	}
	// 换夏令时那天的全天日程（25 小时）不显示「到哪天」
	dst := []event{{Start: time.Date(2027, 4, 4, 0, 0, 0, 0, syd), Dur: 25 * time.Hour, AllDay: true, Title: "换时间那天"}}
	if out := upcoming(dst, time.Date(2027, 4, 1, 0, 0, 0, 0, syd), 7); strings.Contains(out, "（到") {
		t.Fatalf("%s", out)
	}
	// Outlook 的「Eastern Time」：七月也是纽约 9 点
	ny, _ := time.LoadLocation("America/New_York")
	e, _ := icsTime("20270706T090000", `TZID="(UTC-05:00) Eastern Time (US & Canada)"`)
	if e.In(ny).Hour() != 9 {
		t.Fatalf("Eastern Time 夏令时：%v", e.In(ny))
	}
}

func TestInboxMarkCarriesOver(t *testing.T) {
	st, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	st.Do(func(s *State) error { s.Tasks = append(s.Tasks, Task{ID: "t1", State: "active"}); return nil })
	h := NewHost(st)
	if h.hasRead("t1") {
		t.Fatal("还没读过")
	}
	if err := h.markRead("t1"); err != nil || !h.hasRead("t1") {
		t.Fatal("读过邮件的任务要记着（记在后台数据里）", err)
	}
	if h.markRead("nope") == nil {
		t.Fatal("没有的任务不该记成功")
	}
	// 管理口：不是正在跑的运行，不给读
	if _, err := h.adminInbox("inbox", map[string]string{"task": "t1", "run": "t1.x", "tool": "calendar_upcoming"}); err == nil {
		t.Fatal("没在跑的运行不该能读邮箱日历")
	}
	if out, _ := h.adminInbox("inboxed", map[string]string{"task": "t1"}); out != "1" {
		t.Fatal("子进程要问得到读过没有")
	}
}

func TestReadSkipsFlagNotice(t *testing.T) {
	cli, srv := net.Pipe()
	defer cli.Close()
	go func() {
		r := bufio.NewReader(srv)
		for {
			l, err := r.ReadString('\n')
			if err != nil {
				return
			}
			tag, _, _ := strings.Cut(l, " ")
			m := "Subject: hi\r\n\r\n正文\r\n"
			fmt.Fprint(srv, "* 3 FETCH (UID 7 FLAGS (Seen))\r\n")
			fmt.Fprintf(srv, "* 4 FETCH (UID 9 BODY[]<0> {%d}\r\n%s)\r\n", len(m), m)
			fmt.Fprint(srv, tag+" OK\r\n")
		}
	}()
	c := &imapConn{conn: cli, r: bufio.NewReader(cli)}
	if body, err := c.read(9); err != nil || !strings.Contains(body, "正文") {
		t.Fatalf("%q %v", body, err)
	}
}

func TestSetPosAndUnknownNote(t *testing.T) {
	syd, _ := time.LoadLocation("Australia/Sydney")
	lastWork := event{Start: time.Date(2026, 1, 30, 17, 0, 0, 0, syd), Title: "交周报", Rule: "FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1"}
	got := occurrences(lastWork, time.Date(2027, 1, 1, 0, 0, 0, 0, syd), time.Date(2027, 6, 1, 0, 0, 0, 0, syd))
	var days []string
	for _, g := range got {
		days = append(days, g.Format("01-02"))
	}
	if fmt.Sprint(days) != "[01-29 02-26 03-31 04-30 05-31]" {
		t.Fatalf("每月最后一个工作日：%v", days)
	}
	odd := event{Start: time.Date(2026, 12, 1, 9, 0, 0, 0, syd), Title: "按小时的", Rule: "FREQ=HOURLY"}
	out := upcoming([]event{odd}, time.Date(2026, 12, 9, 0, 0, 0, 0, syd), 7)
	if !strings.Contains(out, "看不懂") || !strings.Contains(out, "按小时的") {
		t.Fatalf("看不懂的规则要说一声：%s", out)
	}
	many := event{Start: time.Date(2000, 1, 1, 8, 0, 0, 0, syd), Title: "很多次", Rule: "FREQ=DAILY;COUNT=20000"}
	if len(occurrences(many, time.Date(2026, 12, 1, 0, 0, 0, 0, syd), time.Date(2026, 12, 3, 0, 0, 0, 0, syd))) != 2 {
		t.Fatal("有次数的也要算到")
	}
}
