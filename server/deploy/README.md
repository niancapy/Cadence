# Cadence 公网同步服务

将 `sync.example.com` 替换成指向本机的域名。反代和服务端放在同一台 Linux 主机上，对公网开放 TCP 80、443，8080 仅供本机使用。每份数据只运行一个实例。以下命令从 `server/deploy/` 执行。

## 1. 启动服务端，二选一

**Docker Compose** 需要完整的 `server/` 目录。[Compose](docker-compose.yml) 用 [Dockerfile](Dockerfile) 构建镜像，容器监听 `:8080`，宿主机映射到 `127.0.0.1:8080`。镜像内置 `/healthz` 检查，`./data` 挂载到 `/app/data`。

```sh
docker compose up -d --build --wait
docker compose ps
```

**systemd** 适用于有 `www-data` 用户和 `/usr/bin/curl` 的 Debian / Ubuntu。校验 Release 的 SHA256 后将对应 Linux 压缩包解到当前目录，安装[服务单元](cadence.service)。启动时 curl 会重试本地健康检查。

```sh
sudo install -d /opt/cadence
sudo install -m 755 cadence-server /opt/cadence/cadence-server
sudo install -d -o www-data -g www-data -m 700 /opt/cadence/data
sudo install -m 644 cadence.service /etc/systemd/system/cadence.service
sudo systemctl daemon-reload
sudo systemctl enable --now cadence.service
```

两种方式都可运行 `curl -fsS http://127.0.0.1:8080/healthz`，应返回 `ok: true` 和 `server_ts`。[服务端入口](../cmd/cadence-server/main.go) 只读取 `-addr`、`-data`。迁移前先停服，备份数据目录中的 `spaces.json`，恢复到新目录并将文件所有者设为运行用户，权限设为 `0600`。文件包含成员凭证。

## 2. 配置 HTTPS 和 WebSocket，二选一

- **Caddy** 将 [Caddyfile.example](Caddyfile.example) 中的域名替换后用作 `/etc/caddy/Caddyfile`。执行 `sudo caddy validate --config /etc/caddy/Caddyfile` 和 `sudo systemctl reload caddy`。Caddy 自动申请和续期证书，`reverse_proxy` 自动处理 WebSocket 升级。
- **Nginx** 先取得域名证书并安排续期。修改 [nginx.conf.example](nginx.conf.example) 的域名及证书路径，放到 `http` 块包含的 `/etc/nginx/conf.d/cadence.conf`，执行 `sudo nginx -t` 和 `sudo systemctl reload nginx`。`/ws` 透传 Upgrade，读写超时各为一小时。

`/ws` 的查询参数含成员令牌。保留模板的日志保护，其他网关也要移除查询串。REST 请求使用同域的 `/api/v1/space/`。

## 3. 验证公网连接

```sh
curl -fsS https://sync.example.com/healthz
cd ../../client
flutter run --dart-define=CADENCE_SERVER_URL=https://sync.example.com
```

[客户端](../../client/lib/core/config/app_config.dart) 将 HTTPS 基址转换为 `wss://sync.example.com/ws`。用两台设备创建并加入同一房间，确认暂停与续播同步。若要让安装包使用该域名，在[发版前](../../README.md#发版与打包)设置同名仓库变量。
