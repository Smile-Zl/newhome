// 新家服务器：不干活，只帮两个忙（以后社区也放这）。
//  1. 中转：用户的电脑主动连上来等活，手机把加密好的请求交给这里，这里原样递给电脑、把回话递回手机。
//     内容在手机和电脑之间加密，这里只看得到乱码。
//  2. 推送：电脑干完了，经这里请苹果给手机发一条「有更新」，不带任何内容。
// 只用 Go 标准库。
package main

import (
	"context"
	"flag"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

func main() {
	addr := flag.String("listen", ":8080", "监听地址（前面放 Caddy / Nginx 做 HTTPS）")
	data := flag.String("data", "server-data", "数据目录（电脑的注册、推送路由）")
	flag.Parse()
	os.MkdirAll(*data, 0o700)
	push, err := LoadAPNs() // 没配推送密钥也能跑，只是不推
	if err != nil {
		log.Fatal(err)
	}
	r, err := NewRelay(*data, push)
	if err != nil {
		log.Fatal(err)
	}
	srv := &http.Server{Addr: *addr, Handler: r.Routes(), ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 2 * time.Minute}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	go func() { <-ctx.Done(); c, cancel := context.WithTimeout(context.Background(), 5*time.Second); defer cancel(); srv.Shutdown(c) }()
	log.Printf("新家服务器在 %s，推送：%v", *addr, push != nil)
	if err := srv.ListenAndServe(); err != nil && ctx.Err() == nil {
		log.Fatal(err)
	}
}
