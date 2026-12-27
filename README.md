# Cadence

Cadence 是一款**本地优先（Local-First）**的跨端视频播放器与漫画阅读器，基于 Flutter（Dart）、QuickJS 与 Go 1.23 构建。无需账号或服务端即可独自看剧、读漫画；接入轻量级 Go 同步中转服后，可邀请另一台设备进入**私密情侣房**，或邀请一群好友进入**多人房**，并在房内无缝切换影视与漫画，保留同一个房间和连接。

所有视频流与漫画图片均由各设备通过本地 QuickJS 插件自行解析与拉取，Go 中转服**仅负责房间成员管理、同步信令与进度持久化**，不中转任何媒体流量，单台 1C512M 轻量服务器即可流畅承载。

---

## 目录

- [核心特性](#核心特性)
- [客户端下载与安装](#客户端下载与安装)
  - [安装包与校验（GitHub Releases）](#安装包与校验github-releases)
  - [快速上手（订阅扩展与连接房间服）](#快速上手订阅扩展与连接房间服)
- [服务端安装教程](#服务端安装教程)
  - [方式一：预编译二进制直装（推荐）](#方式一预编译二进制直装推荐)
  - [方式二：源码编译安装（Go 1.23+）](#方式二源码编译安装go-123)
  - [方式三：Docker 与 Docker Compose 自建部署](#方式三docker-与-docker-compose-自建部署)
  - [配置参数、环境变量与接口规格参考](#配置参数环境变量与接口规格参考)
- [完整自部署教程（生产级上线）](#完整自部署教程生产级上线)
  - [1. Linux `systemd` 后台常驻服务](#1-linux-systemd-后台常驻服务)
  - [2. 配置 HTTPS 与 WebSocket 反向代理（Caddy 或 Nginx）](#2-配置-https-与-websocket-反向代理caddy-或-nginx)
  - [3. 防火墙放行、端到端验收与客户端接入](#3-防火墙放行端到端验收与客户端接入)
  - [4. 日常运维、数据备份、升级与故障排查 FAQ](#4-日常运维数据备份升级与故障排查-faq)
- [扩展转换器工具](#扩展转换器工具)
- [本地开发与验证](#本地开发与验证)
- [发版与打包](#发版与打包)
- [Wave 1–6 验收](#wave-16-验收)
- [仓库结构与核心文档](#仓库结构与核心文档)
- [许可证](#许可证)

---

## 核心特性

### 四大核心入口

| 入口 | 功能概览 |
| --- | --- |
| **发现** | 本地优先发现页与书架，无需账号或中转服即可看剧、读漫画；支持按影视、漫画或收藏筛选，并从本机历史直接续播、续读。 |
| **房间** | 创建、加入或重连已保存的情侣房和多人房；独看时可一键热升级邀请好友，房内点「切换内容」即可在影视与漫画间无缝互切。 |
| **扩展** | 在「扩展库」安装并启用扩展，在「内容源」浏览、置顶或跨源搜索影视与漫画。支持多语种筛选、桌面双栏详情与批量更新。 |
| **设置** | 外观与显示、视频播放设置、漫画阅读设置、房间与连接、扩展与内容安全、关于与数据六个分区。手机按组进入子页，桌面端并排显示分类和详情。 |

### 关键能力亮点

- **Apple HIG 界面**：发现、房间、扩展和设置统一采用分组列表与明暗主题，播放和阅读时通过半透明控制栏操作。Windows 和 macOS 使用无边框自定义标题栏，可拖动窗口、双击最大化或还原，进入全屏时自动隐藏。
- **播放与退出**：退出播放页或关闭桌面窗口时停止播放。独看切集时保存上一集的实际进度，明确重选当前集时从头播放。
- **情侣房 & 多人房跨媒体（影视 ↔ 漫画）同看共读**：
  - **情侣房（`DUO_PRIVATE`）**：绑定两台设备后永久锁房并自动销毁旧邀请码。双方均可播控、接管领读，在漫画分镜上发定位气泡，并支持戳一戳、比心、贴贴、催一下、笑哭与悄悄话互动（互动动效可在设置中按需关闭）。
  - **多人房（`PARTY_ROOM`）**：支持共同控场（`CO_CONTROL`）与房主控场（`HOST_ONLY`）两种模式。房主离线且主持人空缺时，在线成员按加入顺序自动接任；房主或当前主持人可随时移交主持权，房主重连后自动恢复主持权。
  - **离线保护与跨媒体续播**：两类房间全员离线时，服务端自动冻结并持久化当前视频进度（`ALL_OFFLINE`），重连后手动续播；房内可在视频与漫画之间自由切换，保留同一房间连接与成员状态。
- **Mihon 风格扩展生态与多协议兼容**：
  - **首启自动订阅双官方仓**：来自 [`niancapy/cadence-extensions`](https://github.com/niancapy/cadence-extensions) 的全量扩展仓和纯视频扩展仓。客户端已移除内置测试源和本地扩展导入入口，新增内容源通过 HTTPS 仓库订阅。
  - **内容分级**：成人内容默认隐藏。如需查看，请在 **「设置 → 扩展与内容安全」** 开启「显示 18+ 成人扩展（NSFW）」。该开关仅对本次会话生效。关闭后立即隐藏相关扩展、收藏和历史，并停止受限内容播放。
  - **内置零依赖转换器**：提供 [`tools/vod-converter`](tools/vod-converter/README.md)（将 TVBox 多仓中的 MacCMS、Type 4 与声明式 drpy2 点播源转换为 Spec v2.2 视频插件）与 [`tools/keiyoushi-converter`](tools/keiyoushi-converter/README.md)（v1.2 漫画源批量转换器，含 38 个中文站点模板）。
- **零新增依赖的流畅播放、缓冲与预加载**：
  - **视频**：沿用 `media_kit_video` 原生全屏，借鉴 Kazumi 与 PiliPlus 的交互手势（长按 2×、三区双击、横滑预览定位、左右竖滑调亮度与音量、桌面滚轮调音量、锁屏、五档画幅）。支持三档内存缓冲策略（省流 / 均衡 / 流畅）、连续卡顿 5 秒原位重试、临近片尾提前解析下一集；共看借鉴 Syncplay，短暂卡顿时保留房间播放状态，恢复后微调倍速平滑追平。
  - **漫画**：支持条漫、单页（LTR / RTL）与双页模式，支持跟随领读者或同话自由翻页后一键归队。借鉴 Mihon 预加载策略，优先加载可见页，翻页时自动取消越界请求，接近话末时预取下一话前几页。
- **协议**：采用 [MIT + No Capture License (MITNC-1.1)](LICENSE)。

---

## 客户端下载与安装

### 安装包与校验（GitHub Releases）

前往项目的 [GitHub Releases](https://github.com/niancapy/Cadence/releases) 页面下载对应平台的安装包及同版本 `SHA256SUMS.txt`。所有发布产物严格采用五段命名规范 `<安装包名称>-<版本号>-<系统平台>-<架构>.<尾缀>`（例如 `v0.4.0`）：

| 平台 | 发布产物命名格式 | 安装说明 |
| --- | --- | --- |
| **Windows（x64）** | `cadence-<version>-windows-x64.zip` | 将压缩包内**全部文件**解压到独立目录，双击 `cadence_client.exe` 启动（请勿仅单独拖出 `.exe`）。 |
| **Android（通用）** | `cadence-<version>-android-universal.apk` | 在手机端下载后允许安装未知来源应用，直接点击安装即可。 |

> **Android 首次升级**　早期测试包（包括 `v0.3.0`、`v0.4.0`）使用临时 debug 证书。换到首个正式签名版时，需先卸载一次旧包。卸载会清除本机应用数据，请先备份重要数据。此后使用同一正式证书、包名相同且版本号递增的发布包均可直接覆盖升级。

**下载后校验 SHA-256（将 `v0.4.0` 替换为实际版本号）**：

- **Windows（PowerShell）**：

```powershell
# 查看本地安装包哈希，与 SHA256SUMS.txt 中对应条目比对
Get-FileHash .\cadence-v0.4.0-windows-x64.zip -Algorithm SHA256
Select-String -Path .\SHA256SUMS.txt -Pattern "cadence-v0.4.0-windows-x64.zip"
```

- **Linux / macOS**：

```sh
# Linux（忽略未下载的其他平台条目）
sha256sum -c --ignore-missing SHA256SUMS.txt

# macOS
shasum -a 256 -c --ignore-missing SHA256SUMS.txt
```

### 快速上手（订阅扩展与连接房间服）

1. **官方内置扩展仓与自定义仓库订阅**
   首次启动时，客户端会在后台订阅以下两个官方 HTTPS 扩展仓。在 **「扩展 → 扩展仓库」** 中删除的仓库，重启后不会自动加回。如需重新订阅或添加其他仓库，请在 **「扩展」** 顶栏点击 **「+ 添加仓库」**，粘贴索引地址。

   ```text
   # 全量扩展仓（漫画 + 影视）
   https://raw.githubusercontent.com/niancapy/cadence-extensions/main/index.v2.json

   # 纯视频扩展仓（仅影视）
   https://raw.githubusercontent.com/niancapy/cadence-extensions/main/video-index.v2.json
   ```

   订阅阶段仅拉取索引元数据（零脚本下载），实际安装插件时会自动校验脚本 SHA-256；仓库管理页会自动消歧两仓展示名与同域名路径，支持单仓/全仓刷新、批量更新与失败回滚，不同仓库的同 ID 插件可独立安装与启停。

2. **订阅 `guoapp` 影视源（可选）**
   在 **「扩展 → 添加仓库」** 中粘贴小果 HTTPS `index.json`（`format: 1`）地址。客户端支持 `api: 1` 和 `api: 2`，按需安装时校验 `manifest.json` 与 `main.js` 的 SHA-256。脚本在独立 QuickJS Worker Isolate 中运行，详见 [Spec v2.2 第六节](docs/architecture/subsystems/extension-spec-v2.md)。

3. **配置自定义房间服务端地址（共看 / 共读）**
   独看模式无需任何服务端。如需与伙伴同看共读，打开 **「设置 → 房间与连接 → 中转服务器地址」**，填入你自建的同步服务基址（例如 `https://cadence.example.com` 或子路径 `https://cadence.example.com/cadence`）并保存：
   - 客户端会自动去除末尾 `/` 并按基址拼接 REST 接口（`<基址>/api/v1/space/*`）；
   - WebSocket 连接地址由客户端自动推导：`https://...` 自动转为 `wss://.../ws`，`http://...` 自动转为 `ws://.../ws`。

---

## 服务端安装教程

`cadence-server` 使用 Go 1.23 编写，仅依赖标准库与 `github.com/coder/websocket`，可静态编译为单一可执行文件，**无需安装 MySQL / PostgreSQL / Redis 等任何外部数据库**。所有房间、成员凭证与续播进度均原子持久化至数据目录下的 `spaces.json`。

下面提供三种完整的安装方式，你可以按服务器环境任选其一；如需面向公网正式运行，安装完成后请继续阅读下一节的 [完整自部署教程（生产级上线）](#完整自部署教程生产级上线)。

### 方式一：预编译二进制直装（推荐）

最快捷的方式是直接从 [GitHub Releases](https://github.com/niancapy/Cadence/releases) 下载对应架构的预编译压缩包：

| 服务器平台与架构 | 服务端发布包命名格式 |
| --- | --- |
| Linux `x86_64` / `amd64` | `cadence-server-<version>-linux-amd64.tar.gz` |
| Linux `aarch64` / `arm64` | `cadence-server-<version>-linux-arm64.tar.gz` |
| Windows `x86_64` / `amd64` | `cadence-server-<version>-windows-amd64.zip` |

#### Linux（amd64 / arm64）

```sh
# 1. 指定版本与架构（ARM 服务器请将 ARCH 改为 arm64）
VERSION=v0.4.0
ARCH=amd64
PKG="cadence-server-${VERSION}-linux-${ARCH}.tar.gz"
BASE_URL="https://github.com/niancapy/Cadence/releases/download/${VERSION}"

# 2. 下载发布包与校验清单
mkdir -p cadence-install && cd cadence-install
curl -fsSLO "${BASE_URL}/${PKG}"
curl -fsSLO "${BASE_URL}/SHA256SUMS.txt"

# 3. 校验 SHA-256（看到 OK 方可继续）
sha256sum -c --ignore-missing SHA256SUMS.txt

# 4. 解压并赋予执行权限
tar -xzf "${PKG}"
chmod +x ./cadence-server

# 5. 前台试运行（仅监听本机回环地址，数据存放于当前目录 ./data）
./cadence-server -addr 127.0.0.1:8080 -data ./data
```

另开一个终端窗口执行健康检查：

```sh
curl -fsS http://127.0.0.1:8080/healthz
# 预期输出类似：{"ok":true,"server_ts":1766700000000}
```

#### Windows（amd64，PowerShell）

```powershell
# 1. 指定版本并下载压缩包与校验清单
$Version = "v0.4.0"
$Pkg = "cadence-server-$Version-windows-amd64.zip"
$BaseUrl = "https://github.com/niancapy/Cadence/releases/download/$Version"

New-Item -ItemType Directory -Force -Path .\cadence-install | Out-Null
Set-Location .\cadence-install
Invoke-WebRequest -Uri "$BaseUrl/$Pkg" -OutFile $Pkg
Invoke-WebRequest -Uri "$BaseUrl/SHA256SUMS.txt" -OutFile SHA256SUMS.txt

# 2. 校验 SHA-256 并比对 SHA256SUMS.txt
Get-FileHash ".\$Pkg" -Algorithm SHA256
Select-String -Path .\SHA256SUMS.txt -Pattern $Pkg

# 3. 解压并启动服务端
Expand-Archive -Path ".\$Pkg" -DestinationPath . -Force
.\cadence-server.exe -addr 127.0.0.1:8080 -data .\data
```

另开 PowerShell 窗口验活：

```powershell
Invoke-RestMethod -Uri http://127.0.0.1:8080/healthz
# 预期输出：ok: True, server_ts: <毫秒时间戳>
```

---

### 方式二：源码编译安装（Go 1.23+）

**环境要求**：
- **Go 1.23+**（详见 [`server/go.mod`](server/go.mod)）；
- 如使用 `make server-build-linux` 一键产出规范命名的 Linux 归档，还需安装 `make`、`tar` 与 **Node.js 24+**。

```sh
# 1. 克隆仓库并进入服务端目录
git clone https://github.com/niancapy/Cadence.git
cd Cadence/server

# 2. 验证依赖并静态编译当前平台二进制
go mod verify
CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o cadence-server ./cmd/cadence-server

# 3. 启动并验活
./cadence-server -addr 127.0.0.1:8080 -data ./data
```

**跨平台编译 Linux 发布归档**：

```sh
# 在仓库根目录一键打包 Linux amd64 归档（输出 dist/cadence-server-<version>-linux-amd64.tar.gz）
make server-build-linux

# 可选：显式指定归档版本号
make server-build-linux VERSION=v0.4.0

# 如需编译 Linux arm64 二进制，在 server/ 目录执行：
cd server
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -trimpath -ldflags="-s -w" -o cadence-server ./cmd/cadence-server
```

---

### 方式三：Docker 与 Docker Compose 自建部署

仓库已在 [`server/deploy/`](server/deploy/) 内置完整的 [`Dockerfile`](server/deploy/Dockerfile) 与 [`docker-compose.yml`](server/deploy/docker-compose.yml)。

#### 方案 A：直接使用仓库内置模板

```sh
git clone https://github.com/niancapy/Cadence.git
cd Cadence/server/deploy

# 构建镜像、后台启动并等待 /healthz 健康检查通过
docker compose up -d --build --wait

# 查看运行状态与健康检查结果
docker compose ps
curl -fsS http://127.0.0.1:8080/healthz
```

#### 方案 B：参考配置（与仓内模板完全对齐，可复制到任意目录使用）

`Dockerfile`（多阶段构建，最终镜像基于 Alpine 3.23，内置 `/healthz` 健康检查，默认数据卷 `/app/data`）：

```dockerfile
FROM golang:1.23-alpine AS builder
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY cmd ./cmd
COPY internal ./internal
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o /out/cadence-server ./cmd/cadence-server

FROM alpine:3.23
WORKDIR /app
COPY --from=builder /out/cadence-server /app/cadence-server
VOLUME ["/app/data"]
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD wget -qO- http://127.0.0.1:8080/healthz || exit 1
ENTRYPOINT ["/app/cadence-server", "-addr", ":8080", "-data", "/app/data"]
```

`docker-compose.yml`（将容器 `8080` 仅映射到宿主机回环 `127.0.0.1:8080`，配合宿主机 Caddy/Nginx 对外提供 HTTPS/WSS；启用只读根文件系统与 64 MiB 内存上限）：

```yaml
services:
  cadence-relay:
    build:
      context: ..
      dockerfile: deploy/Dockerfile
    container_name: cadence-relay
    restart: unless-stopped
    read_only: true
    ports:
      - "127.0.0.1:8080:8080"
    volumes:
      - ./data:/app/data
    deploy:
      resources:
        limits:
          memory: 64M
```

> **注意**：若宿主机上的反向代理也运行在 Docker 容器中，可将 `cadence-relay` 加入同一自定义 Docker 网络并通过 `cadence-relay:8080` 反代，同时省略对宿主机的 `ports` 映射。持久化数据位于宿主机 `./data/spaces.json`，请确保挂载目录对容器内进程可写。

---

### 配置参数、环境变量与接口规格参考

以下全部参数与运行时行为均逐项核实自 [`server/cmd/cadence-server/main.go`](server/cmd/cadence-server/main.go) 与 [`server/internal/hub/`](server/internal/hub/) 源码。

#### 1. 服务端命令行参数

| 参数 | 类型 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `-addr` | `string` | `:8080` | HTTP / WebSocket 监听地址。生产环境强烈建议设为 `127.0.0.1:8080`，避免绕过反代暴露明文端口。 |
| `-data` | `string` | `./data` | 持久化数据目录（不存在时以 `0755` 自动创建），内部通过临时文件原子写入 `spaces.json`（文件权限 `0600`）。**同一目录严禁多实例并发共享**。 |

#### 2. 环境变量说明

> **`cadence-server` 服务端二进制在运行时不读取任何自定义环境变量**，全部运行参数均通过 `-addr` 与 `-data` 传入。下方环境变量仅用于**客户端编译、服务端交叉编译或打包脚本**阶段：

| 环境变量 | 适用阶段 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `CADENCE_SERVER_URL` | 客户端编译 / GitHub Actions 变量 | `http://127.0.0.1:8080` | 通过 `--dart-define=CADENCE_SERVER_URL=...` 编入客户端默认中转服地址（用户仍可在客户端设置中随时修改）。 |
| `VERSION` | `make server-build-linux` | 读取 `client/pubspec.yaml` | 显式覆写打包归档的版本号（如 `VERSION=v0.4.0`）。 |
| `CGO_ENABLED` / `GOOS` / `GOARCH` | Go 源码交叉编译 | 本机默认值 | 编译跨平台无依赖静态二进制时建议设 `CGO_ENABLED=0`。 |

#### 3. HTTP / WebSocket 路由与运行时约束

| 端点 | 方法 | 用途与核实边界 |
| --- | --- | --- |
| `/healthz` | `GET` | 存活检查，返回 HTTP 200 及 JSON `{"ok":true,"server_ts":<unix_ms>}`。 |
| `/api/v1/space/create` | `POST` | 创建情侣房（`DUO_PRIVATE`，固定 2 席，初始邀请码默认 24 小时）或多人房（`PARTY_ROOM`，默认 8 席、支持 2–24 席，初始邀请码默认 120 分钟）。 |
| `/api/v1/space/join` | `POST` | 凭 6 位邀请码加入房间；漫画房间需附带查询参数 `?comic=1`。 |
| `/api/v1/space/invite` | `POST` | 为未锁定空间增发 6 位邀请码（默认 60 分钟；成员凭证错配或已锁房返回 HTTP 403）。 |
| `/api/v1/space/summaries` | `POST` | 批量查询房间摘要（单次最多 32 个房间，请求体上限 `64 KiB`）。 |
| `/api/v1/space/leave` | `POST` | 离开房间（请求体上限 `64 KiB`；多人房普通成员注销席位，情侣房双方与多人房房主保留席位）。 |
| `/ws` | `GET`（WebSocket 升级） | 同步信令长连接，查询参数携带 `space_id`、`device_id`、`token`（漫画需 `comic=1`）。不校验 `Origin` 头，严格基于成员凭证鉴权（未授权返回 HTTP 401）。 |

**其他核心运行时特性**：
- **数据落盘**：仅 `spaces.json` 持久化（成员凭证、房间设置、最后观看媒体逻辑坐标与进度）；6 位邀请码仅驻内存，重启后旧邀请码失效但已绑定的房间凭证和进度不受影响。
- **连接与报文限制**：HTTP 请求头读取超时 `5s`；单条 WebSocket 帧读取上限 `64 KiB`；情侣房互动（`DUO_REACTION`）每连接 5 秒内至多 3 次；支持 `SIGINT` / `SIGTERM` 优雅停机（5 秒超时）。
- **日志隐私安全**：由于 `/ws` 的查询串包含成员 `token`，反向代理**必须脱敏或关闭 `/ws` 访问日志**，避免令牌写入日志文件。

---

## 完整自部署教程（生产级上线）

推荐生产部署拓扑（反代与服务端同机部署，对外仅开放 `80` / `443` 端口）：

```text
Cadence 客户端 (Windows / Android / ...)
        │  HTTPS / WSS (443)
        ▼
Caddy 或 Nginx (TLS 证书终结 + /ws 日志脱敏 + 长连接透传)
        │  HTTP / WS (127.0.0.1:8080)
        ▼
cadence-server (systemd 常驻 或 Docker Compose) ──▶ /opt/cadence/data/spaces.json (0600)
```

> 下文统一使用标准占位域名 `cadence.example.com`，请替换为已通过 DNS `A` / `AAAA` 记录指向你服务器公网 IP 的真实域名。仓库内还提供了精简版[一页部署指南](server/deploy/README.md)与原始模板文件。

### 1. Linux `systemd` 后台常驻服务

如果使用 Docker Compose，可跳过本步直接进入第 2 步。推荐使用预编译二进制搭配 `systemd` 运行，并以**非 root 专用用户**与严格权限隔离部署。

#### 创建专用用户并安装二进制

```sh
# 1. 创建无登录权限的专用系统用户 cadence（若希望直接复用 server/deploy/cadence.service 也可使用系统自带的 www-data）
sudo useradd --system --no-create-home --shell /usr/sbin/nologin cadence 2>/dev/null || true

# 2. 创建程序目录与受保护的数据目录（仅 cadence 用户可读写）
sudo install -d -o root -g root -m 755 /opt/cadence
sudo install -d -o cadence -g cadence -m 700 /opt/cadence/data

# 3. 安装已通过 SHA-256 校验的 cadence-server 二进制
sudo install -o root -g root -m 755 ./cadence-server /opt/cadence/cadence-server
```

#### 写入 `/etc/systemd/system/cadence-server.service`

创建单元文件（如系统缺少 `curl`，可先 `sudo apt install -y curl` 或移除 `ExecStartPost` 行；仓库内另有基于 `www-data` 的参考模板 [`server/deploy/cadence.service`](server/deploy/cadence.service)）：

```sh
sudo tee /etc/systemd/system/cadence-server.service > /dev/null <<'EOF'
[Unit]
Description=Cadence Relay Server (Private Duo + Party Room)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=cadence
Group=cadence
WorkingDirectory=/opt/cadence
ExecStart=/opt/cadence/cadence-server -addr 127.0.0.1:8080 -data /opt/cadence/data
ExecStartPost=/usr/bin/curl -fsS --retry 5 --retry-connrefused --max-time 3 http://127.0.0.1:8080/healthz
Restart=always
RestartSec=3
MemoryMax=64M
NoNewPrivileges=true
UMask=0077
ProtectSystem=strict
ReadWritePaths=/opt/cadence/data

[Install]
WantedBy=multi-user.target
EOF
```

#### 启动、开机自启与查看日志

```sh
# 重载 systemd 配置并立即启用服务
sudo systemctl daemon-reload
sudo systemctl enable --now cadence-server

# 查看服务状态与实时日志
sudo systemctl status cadence-server --no-pager
sudo journalctl -u cadence-server -n 50 -f
```

---

### 2. 配置 HTTPS 与 WebSocket 反向代理（Caddy 或 Nginx）

公网环境务必通过 HTTPS / WSS 访问，既可防止成员令牌与同步信令在公网明文传输，也能避免移动端拦截明文 HTTP。以下提供 **Caddy**（自动签发与续期证书，最省心）和 **Nginx** 两种方案，各包含**根域名**与**子路径 `/cadence/*`**两种写法。

#### 方案 A：Caddy（推荐，自动 Let's Encrypt HTTPS）

Caddy 的 `reverse_proxy` 原生支持 WebSocket 升级且自动管理 TLS 证书，参考仓内模板 [`server/deploy/Caddyfile.example`](server/deploy/Caddyfile.example)。

**写法 1：独立根域名部署（`https://cadence.example.com`）**

将以下内容写入 `/etc/caddy/Caddyfile`：

```caddyfile
{
	# /ws 查询参数包含成员 token，必须从访问日志中剔除请求 URI
	log default {
		format filter {
			fields {
				request>uri delete
			}
		}
	}
}

cadence.example.com {
	reverse_proxy 127.0.0.1:8080
}
```

**写法 2：复用已有域名的子路径部署（`https://cadence.example.com/cadence`）**

使用 `handle_path` 自动剥离 `/cadence` 前缀再转发至后端（无需修改 `cadence-server`）：

```caddyfile
{
	log default {
		format filter {
			fields {
				request>uri delete
			}
		}
	}
}

cadence.example.com {
	# 兼容 /cadence/* 下的 REST 接口与 /cadence/ws WebSocket 升级
	handle_path /cadence/* {
		reverse_proxy 127.0.0.1:8080
	}

	# 站点其余路由按原有业务配置
	# handle {
	#     reverse_proxy 127.0.0.1:3000
	# }
}
```

**校验并重载 Caddy**：

```sh
sudo caddy validate --config /etc/caddy/Caddyfile
sudo systemctl reload caddy
```

---

#### 方案 B：Nginx（手动证书 / Certbot）

使用 Nginx 前请先通过 Certbot 或其他 ACME 工具为 `cadence.example.com` 签发证书并配置自动续期。参考仓内模板 [`server/deploy/nginx.conf.example`](server/deploy/nginx.conf.example)。

> **关键要点**：WebSocket 必须显式配置 `proxy_http_version 1.1`、`Upgrade`、`Connection "upgrade"` 以及足够长的读写超时（建议 `1h`），否则 Nginx 默认 60 秒无数据即会断开长连接；同时必须对 `/ws` 关闭或脱敏访问日志以保护成员令牌。

**写法 1：独立根域名部署（`https://cadence.example.com`）**

将以下配置保存为 `/etc/nginx/conf.d/cadence.conf`（位于 `http {}` 上下文中）：

```nginx
server {
    listen 80;
    listen [::]:80;
    server_name cadence.example.com;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name cadence.example.com;

    ssl_certificate     /etc/letsencrypt/live/cadence.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/cadence.example.com/privkey.pem;

    # WebSocket 同步信令端点（关闭日志以防成员 token 写入磁盘）
    location = /ws {
        access_log off;
        error_log /dev/null;

        proxy_pass http://127.0.0.1:8080;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
        proxy_buffering off;
    }

    # REST API 与 /healthz
    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

**写法 2：子路径部署（`https://cadence.example.com/cadence`）**

若将 Cadence 挂载到已有 HTTPS 站点的 `/cadence` 子路径，可在对应 `server {}` 块中添加以下两个 `location`（注意末尾斜杠与 `/ws` 精确路径，用于剥离 `/cadence` 前缀）：

```nginx
    # 子路径 WebSocket：将 /cadence/ws 剥离前缀转发到后端 /ws
    location = /cadence/ws {
        access_log off;
        error_log /dev/null;

        proxy_pass http://127.0.0.1:8080/ws;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
        proxy_buffering off;
    }

    # 子路径 REST API 与健康检查：将 /cadence/* 剥离前缀转发到后端 /*
    location /cadence/ {
        proxy_pass http://127.0.0.1:8080/;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
```

**校验并重载 Nginx**：

```sh
sudo nginx -t
sudo systemctl reload nginx
```

---

### 3. 防火墙放行、端到端验收与客户端接入

#### 防火墙仅放行 80 / 443 端口（不要对外暴露 8080）

- **Ubuntu / Debian（UFW）**：

```sh
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw status
```

- **RHEL / Rocky / CentOS（firewalld）**：

```sh
sudo firewall-cmd --permanent --add-service=http
sudo firewall-cmd --permanent --add-service=https
sudo firewall-cmd --reload
sudo firewall-cmd --list-services
```

> 云服务器（阿里云、腾讯云、AWS、Cloudflare 等）请同时在云控制台安全组中放行入站 TCP `80` 和 `443`，确保 `8080` 保持关闭。

#### 端到端公网验收

在任意公网设备上依次执行以下 3 条检查（如采用子路径部署，将 `https://cadence.example.com` 替换为 `https://cadence.example.com/cadence`）：

```sh
# 1. 健康检查：预期 HTTP 200 及 {"ok":true,"server_ts":...}
curl -fsS https://cadence.example.com/healthz

# 2. REST 房间摘要接口：预期 HTTP 200 及 {"items":[]}
curl -fsS -X POST https://cadence.example.com/api/v1/space/summaries \
  -H "Content-Type: application/json" \
  -d '{"spaces":[]}'

# 3. WebSocket 路由透传检查：未带凭证访问 /ws 应返回 HTTP 401（而非 404/502）
curl -i -sS https://cadence.example.com/ws | head -n 5
```

#### 客户端接入与双端联调

1. 打开 Cadence 客户端，进入 **「设置 → 房间与连接 → 中转服务器地址」**；
2. 填入你的服务基址：
   - 根域名部署填：`https://cadence.example.com`（客户端自动推导 `wss://cadence.example.com/ws`）；
   - 子路径部署填：`https://cadence.example.com/cadence`（客户端自动推导 `wss://cadence.example.com/cadence/ws`）；
3. 保存后，在两台设备（或同一电脑开两个实例）上进入 **「房间」**：
   - 设备 A 创建情侣房或多人房，获取 6 位邀请码；
   - 设备 B 输入邀请码加入；
   - 任选一部视频或漫画，验证**播放/暂停、进度跳转、漫画翻页、气泡互动以及切换内容**均实时同步。

> **可选（将自建地址直接编入安装包）**：在自己的 Fork 仓库进入 **Settings → Secrets and variables → Actions → Variables**，新建变量 `CADENCE_SERVER_URL`（如 `https://cadence.example.com`），再运行 [Release 工作流](.github/workflows/release.yml) 即可将地址设为客户端默认值。

---

### 4. 日常运维、数据备份、升级与故障排查 FAQ

#### 数据备份与迁移

`cadence-server` 的全部持久化状态保存在数据目录的 `spaces.json`（默认 `/opt/cadence/data/spaces.json` 或 Docker 挂载的 `./data/spaces.json`）。**该文件包含所有房间的成员凭证，务必妥善保管并保持 `0600` 权限，切勿提交到仓库或公开分享。**

```sh
# 停服备份，确保一致性
sudo systemctl stop cadence-server
sudo cp -a /opt/cadence/data/spaces.json "/opt/cadence/data/spaces.json.bak-$(date +%F-%H%M)"
sudo systemctl start cadence-server

# 迁移恢复到新服务器时，务必修正属主与权限（0600）
sudo install -o cadence -g cadence -m 600 spaces.json /opt/cadence/data/spaces.json
```

#### 平滑升级

- **预编译二进制 + systemd 升级**（约 1–3 秒平滑重启，客户端自动重连并恢复房间进度）：

```sh
VERSION=v0.4.0
ARCH=amd64
PKG="cadence-server-${VERSION}-linux-${ARCH}.tar.gz"
BASE_URL="https://github.com/niancapy/Cadence/releases/download/${VERSION}"

# 1. 下载并校验新版本
mkdir -p /tmp/cadence-upgrade && cd /tmp/cadence-upgrade
curl -fsSLO "${BASE_URL}/${PKG}"
curl -fsSLO "${BASE_URL}/SHA256SUMS.txt"
sha256sum -c --ignore-missing SHA256SUMS.txt
tar -xzf "${PKG}"

# 2. 备份现有数据
sudo cp -a /opt/cadence/data/spaces.json "/opt/cadence/data/spaces.json.bak-$(date +%F-%H%M)" 2>/dev/null || true

# 3. 原子替换二进制并重启服务
sudo install -o root -g root -m 755 ./cadence-server /opt/cadence/cadence-server.new
sudo mv /opt/cadence/cadence-server.new /opt/cadence/cadence-server
sudo systemctl restart cadence-server

# 4. 验收
curl -fsS https://cadence.example.com/healthz
```

- **Docker Compose 升级**：

```sh
cd Cadence
git pull
cd server/deploy
cp -a ./data/spaces.json "./data/spaces.json.bak-$(date +%F-%H%M)" 2>/dev/null || true
docker compose up -d --build --wait
docker compose ps
```

#### 常见故障排查 FAQ

| 现象 | 常见根因与排查办法 |
| --- | --- |
| **WebSocket 握手失败（400 / 403 / 404 / 502）** | 1. 检查 Nginx 是否漏配 `proxy_http_version 1.1`、`Upgrade` 与 `Connection "upgrade"`；<br>2. 检查是否启用了仅允许特定端口或拦截 WebSocket 的 CDN/WAF（如 Cloudflare 需开启 WebSockets 并使用受支持的 443 端口）；<br>3. 子路径部署时确认 `location = /cadence/ws` 或 `handle_path /cadence/*` 正确剥离了前缀；<br>4. 若返回 `401`，说明本地房间凭证已失效或连接错了环境（例如测试服凭证连到正式服），请重新生成邀请码加入。 |
| **进入房间约 60 秒后频繁断线重连** | Nginx 默认 `proxy_read_timeout` 和 `proxy_send_timeout` 为 `60s`。请在 `/ws` 的 `location` 中将其调大至 `1h` 并执行 `sudo nginx -t && sudo systemctl reload nginx`。 |
| **启动报错 `address already in use`（端口占用）** | `8080` 端口已被其他进程占用。执行 `sudo ss -tlnp \| grep 8080` 查看占用进程；或将 `-addr` 改为其他本地端口（如 `127.0.0.1:18080`），并同步更新 Caddy/Nginx 反代目标地址。 |
| **启动失败：`permission denied` 或 `invalid spaces.json`** | 1. 核对数据目录与 `spaces.json` 的属主是否为服务运行用户（`cadence` 或 `www-data`），目录权限 `700`、文件权限 `600`；<br>2. 确认没有同时运行两个 `cadence-server` 实例共享同一个 `-data` 目录；<br>3. 若磁盘写满导致 `spaces.json` 损坏，停服后从最近的 `.bak` 备份恢复。 |
| **客户端保存地址时提示「请输入有效的 HTTP(S) 中转服务器地址」** | 地址必须以 `http://` 或 `https://` 开头，不能包含空格、用户名密码（`user:pass@`）、查询参数（`?a=1`）或锚点（`#...`）；确认未误填 `wss://`（客户端会自动从 `https://` 推导 `wss://`）。 |
| **服务端重启后旧邀请码失效，房间是否丢失？** | 不会丢失。**已绑定成员的房间、凭证与续播进度均持久化在 `spaces.json`**，重启后所有已加入设备可直接重连并续播；仅**未使用完的 6 位邀请码**保存在内存中，重启后在房内重新点击生成邀请码即可。 |

---

## 扩展转换器工具

仓库内置两套纯 Node.js（零第三方 npm 依赖）转换工具，均产出原生兼容 [Extension Spec v2.2](docs/architecture/subsystems/extension-spec-v2.md) 的插件仓库：

- **[TVBox 通用视频源转换器](tools/vod-converter/README.md)**（`tools/vod-converter`）：从 TVBox 多仓/单仓配置中提取 MacCMS Type 0/1、Type 4 与声明式 drpy2 点播源，跳过直播与黑盒爬虫；支持 `--probe-live` 按主机去重并实测播放直链、三级 NSFW 过滤，以及用 `--merge-into` 将视频扩展合并至现有扩展仓并生成独立的 `video-index.v2.json`。
- **[Keiyoushi 漫画源转换器 v1.2](tools/keiyoushi-converter/README.md)**（`tools/keiyoushi-converter`）：支持主题转换、静态提取 Kotlin 请求与混合解析 HTML/JSON。本批 1,243 个漫画源中，[38 个中文站点模板](tools/keiyoushi-converter/engines/zh-templates/index.mjs)生成 39 个源（其中咕咚漫画 `kutoon` 同时提供简体与繁体入口）。

在仓库根目录使用 Node.js 26 和 Git 运行漫画转换器示例（将产物输出到工作树外，避免污染主仓）：

```powershell
node tools/keiyoushi-converter/cli.mjs --out-dir "$env:TEMP/cadence-keiyoushi-repo"
node tools/keiyoushi-converter/cli.mjs --verify-only --out-dir "$env:TEMP/cadence-keiyoushi-repo"
```

将生成的 `index.v2.json` 和 `plugins/` 按原目录结构托管到同一 HTTPS 站点，即可在客户端「扩展」中订阅使用；查看 `conversion-report.md` 可了解源覆盖情况与阻塞原因。

---

## 本地开发与验证

开发环境要求：**Go 1.23**、**Flutter stable**（Dart `>=3.5.0 <4.0.0`）与 **Node.js 26**（CI 使用 Node.js 24 跑插件契约测试、Node.js 26 跑服务端 E2E 与 Flutter 联调）。以下命令默认在仓库根目录执行。

### 本地启动服务端

```sh
cd server
go mod verify
go vet ./...
go build ./...
go test -race ./...
go run ./cmd/cadence-server -addr 127.0.0.1:8080 -data ./data
```

启动后访问 `http://127.0.0.1:8080/healthz` 确认返回 `{"ok":true,...}`。

### 本地运行客户端

客户端包含 Android、iOS、Windows 和 macOS 工程。另开终端，用 `flutter devices` 查看可用设备（真机跨设备联调时，将 `CADENCE_SERVER_URL` 改为设备可达的局域网或公网 HTTPS 基址）：

```sh
cd client
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter run -d windows --dart-define=CADENCE_SERVER_URL=http://127.0.0.1:8080
```

> **Windows 跨盘构建 Android 提示**：需使用包含 `javac` 的完整 JDK 21；若 Pub 缓存与代码库位于不同盘符导致 Kotlin 增量编译报错，请在当前 PowerShell 设置 `$env:GRADLE_OPTS += ' -Dorg.gradle.project.kotlin.incremental=false'` 后再构建（详见 [`LESSONS.md`](LESSONS.md)）。

### 全仓与定向验证

根目录执行 `make verify` 会依次完成 Go 竞态测试、JSON/Schema/JS 语法校验、插件与转换器契约测试、真实服务端 Duo/Party 冒烟 E2E、Flutter 静态分析与单测，以及规则索引校验：

```sh
make verify
```

也可以按需单独运行定向检查（修改规则头后先执行 `node scripts/rule-index.mjs write`）：

```sh
make test-server
make test-plugins
make e2e-smoke
make test-client
node scripts/rule-index.mjs check
node scripts/rule-index.mjs for server/internal/hub/room.go
```

---

## 发版与打包

在 GitHub Actions 的 [Release 工作流](.github/workflows/release.yml) 中选择 **Run workflow** 可进行手动预演（可选填 `version` 覆写版本号），下载工作流产物 `cadence-release` 并解压后，可用 `sha256sum -c SHA256SUMS.txt` 一次校验全部五个发布包。手动运行即使选中标签也仅产出工作流产物；**推送 `v*` 标签才会创建或更新 GitHub Release**，重跑该标签任务会覆盖同名附件。

所有发布安装包与归档统一采用五段命名 `<安装包名称>-<版本号>-<系统平台>-<架构>.<尾缀>`，由 [release-naming.mjs](scripts/release-naming.mjs) 统一解析与校验。`<版本号>` 统一带 `v` 前缀（例如 `v0.4.0`）：推送 `v*` 标签或基于标签手动运行时取标签名；在分支上手动预演且未填 `version` 时，自动读取 [`client/pubspec.yaml`](client/pubspec.yaml) 的语义化版本号并加 `v` 前缀。

| 产物命名格式 | 本地构建入口 |
| --- | --- |
| `cadence-server-<version>-linux-{amd64,arm64}.tar.gz`、`cadence-server-<version>-windows-amd64.zip` | 根目录运行 `make server-build-linux` 生成 Linux amd64 归档，或在 `server/` 运行 `go build ./cmd/cadence-server`（完整交叉编译参数见 [Release 工作流](.github/workflows/release.yml)） |
| `cadence-<version>-windows-x64.zip` | `client/` 运行 `flutter build windows --release`，打包 `build/windows/x64/runner/Release/` 全部内容 |
| `cadence-<version>-android-universal.apk` | `client/` 运行 `flutter build apk --release`，输出 `build/app/outputs/flutter-apk/app-release.apk` |

- **默认服务端地址变量**：发版前可在仓库 Actions Variables 设置 `CADENCE_SERVER_URL`（如 `https://cadence.example.com`），Windows 与 Android 发布包会自动编入该地址；留空时默认使用 `http://127.0.0.1:8080`。

### Android 正式签名

妥善备份正式密钥库和密码，后续版本持续使用同一把签名密钥。在 GitHub 仓库 **Settings → Secrets and variables → Actions → Secrets** 配置以下四项。

| Secret | 内容 |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | 密钥库文件的 Base64 编码（单行） |
| `ANDROID_KEYSTORE_PASSWORD` | 密钥库密码 |
| `ANDROID_KEY_ALIAS` | 正式签名密钥的别名 |
| `ANDROID_KEY_PASSWORD` | 该密钥的密码 |

推送 `v*` 标签时，缺少任一项都会在 Android 构建前终止。手动预演（`workflow_dispatch`）仅在四项全空时允许使用 debug 签名并发出告警，部分配置也会终止。四项齐全时，工作流使用 `apksigner` 重签 APK。

可在同页 **Variables** 设置 `ANDROID_EXPECTED_CERT_SHA256`，填入可信正式 APK 的 `apksigner verify --print-certs` 输出中 `certificate SHA-256 digest` 的值（行首可能是 `Signer #1` 或 `V3.0 Signer:`，指纹为 64 位十六进制，不带冒号，忽略大小写）。工作流会在上传前验签，配置了指纹时还会核对证书，任何不匹配都会终止，包括手动预演。

本地构建时，[Gradle](client/android/app/build.gradle.kts) 从 `client/android/key.properties` 读取 `storeFile`、`storePassword`、`keyAlias`、`keyPassword`。每行写一个 `键=值`，`storeFile` 可用绝对路径或相对 `client/android/` 的路径，Windows 路径建议使用 `/`。文件缺失时本地 release 构建使用 debug 签名，文件存在但字段缺失或为空时构建失败。密钥库、密码文件和 Base64 内容均须保留在版本控制之外。

---

## Wave 1–6 验收

2026 年 12 月 23 日，公网 `/cadence` 子路径的健康检查与空列表房间摘要查询均返回 HTTP 200；Android API 36 模拟器实测视频出帧、原生全屏返回与离线漫画翻页，发现页修复后连续 10 次冷启动的 60 个检查阶段全部通过；[五个发布包的工作流预演](https://github.com/niancapy/Cadence/actions/runs/51278410689)通过构建与 SHA-256 校验。完整交付记录与后续演进方向见[版本路线图](docs/plans/2026-12-22-cadence-mvp-roadmap.md)。

---

## 仓库结构与核心文档

### 仓库目录结构

| 目录 | 说明 |
| --- | --- |
| [client/](client/) | `cadence_client`，跨端播放器、QuickJS 插件宿主、同步会话与界面 |
| [server/](server/) | `cadence-server`，含[启动入口](server/cmd/cadence-server/)、房间状态机与[部署模板](server/deploy/) |
| [shared/protocol/](shared/protocol/) | [WebSocket 消息结构](shared/protocol/protocol.v1.json)、Spec v2 Schema 与[跨端元数据样例](shared/protocol/media-examples.json) |
| [plugins-repo/](plugins-repo/) · [plugins/](plugins/) | [影视索引](plugins-repo/index.json)、[漫画索引](plugins/repo/comic-index.json)、示例插件与契约测试 |
| [tools/](tools/) | [TVBox 视频源转换器](tools/vod-converter/README.md)与 [Keiyoushi 漫画源转换器](tools/keiyoushi-converter/README.md) |
| [docs/](docs/) · [scripts/](scripts/) | 架构设计、研发计划、工程规则、发布命名校验与联调脚本 |

### 核心文档导航

- **工程与协作**：[协作入口](AGENTS.md) · [规则索引](docs/rules/rule-index.md) · [测试规范](docs/rules/test-standards.md) · [错题本](LESSONS.md) · [审阅口径](REVIEW.md)
- **架构与选型**：[架构不变量](docs/architecture/invariants.md) · [子系统索引](docs/architecture/subsystems/README.md) · [开源选型](docs/architecture/oss-references.md)
- **子系统设计**：[同步服务与协议](docs/architecture/subsystems/sync-server.md) · [Extension Spec v2.2](docs/architecture/subsystems/extension-spec-v2.md) · [QuickJS 插件 SDK](docs/architecture/subsystems/plugin-sdk.md) · [客户端播放与同步](docs/architecture/subsystems/player-sync-client.md) · [漫画共读](docs/architecture/subsystems/comic-reader-sync.md) · [界面设计与交互](docs/architecture/subsystems/ui-design.md)
- **部署与规划**：[一页公网部署指南](server/deploy/README.md) · [版本路线图](docs/plans/2026-12-22-cadence-mvp-roadmap.md)

---

## 许可证

本项目采用 [MIT + No Capture License (MITNC-1.1)](LICENSE)（`SPDX-License-Identifier: LicenseRef-MITNC-1.1`），详见根目录 [LICENSE](LICENSE)。
