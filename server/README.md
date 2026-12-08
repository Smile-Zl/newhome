# 新家服务器

不干活，只帮两个忙：中转（手机在外面经它找到用户的电脑，内容是手机和电脑之间加密的，这里只见乱码）、推送（电脑干完了经它请苹果推一条「后台任务有更新」，不带内容）。以后社区也放这。

## 上线
1. 租一台最小的（1 核 1G 就够），地区按用户：国内用户多选香港/新加坡/日本。
2. 编译：`GOOS=linux GOARCH=amd64 go build -o newhome-server .`，传上去。
3. 前面放 Caddy 自动 HTTPS：
   ```
   relay.你的域名 {
       reverse_proxy 127.0.0.1:8080
   }
   ```
4. 推送：苹果开发者后台 → Keys → 新建一把勾 Apple Push Notifications service 的密钥，下载 .p8（只能下一次），记下 Key ID 和 Team ID。
5. 用 systemd 跑：
   ```
   NEWHOME_APNS_KEY_FILE=/etc/newhome/AuthKey.p8 NEWHOME_APNS_KEY_ID=… NEWHOME_APNS_TEAM_ID=… NEWHOME_TRUST_PROXY=1 \
     ./newhome-server -listen 127.0.0.1:8080 -data /var/lib/newhome
   ```
6. 用户电脑上：`newhome-host relay https://relay.你的域名`，之后的配对邀请会带上服务器地址。
