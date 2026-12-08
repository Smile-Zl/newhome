package main

import (
	"bufio"
	"fmt"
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
	if got := mailText("text/plain; charset=gbk", "", strings.NewReader("\xc4\xe3\xba\xc3")); !strings.Contains(got, "暂时读不了") {
		t.Fatalf("GBK 不该给乱码：%q", got)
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
				fmt.Fprint(srv, hdr(9, "shop@x.com", "Your order", "Tue, 8 Dec 2026 10:00:00 +0000"))
			case strings.HasPrefix(line, "UID FETCH 9 (BODY.PEEK[])"):
				m := "From: shop@x.com\r\nSubject: Your order\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n已发货，单号 123\r\n"
				fmt.Fprintf(srv, "* 2 FETCH (UID 9 BODY[] {%d}\r\n%s)\r\n", len(m), m)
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
