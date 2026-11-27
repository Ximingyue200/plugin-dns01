# 这个 fork 是干什么的

`nginxui/plugin-dns01` 的 fork，用于跟进 [issue #5](https://github.com/nginxui/plugin-dns01/issues/5)
（DNS-01 通配符签发在本机网络上卡在传播检查）的复现、证据沉淀和补丁。

- 上游：<https://github.com/nginxui/plugin-dns01>
- 本 fork：<https://github.com/Ximingyue200/plugin-dns01>
- 建立时的上游基线：`83b4d6a chore: release v1.0.4`（2026-11-27）

## 分支约定

| 分支 | 用途 | 说明 |
| --- | --- | --- |
| `main`（默认分支） | 完整代码 + 本文件 + `evidence/` + `scripts/` | 自足的一份：上游没了也能直接编、直接查。同步上游时 GitHub 会生成一个 merge commit（`merge_type` 为 `merge`） |
| `fork/notes` | 与 `main` 同内容的历史分支 | 保留着，随时可删 |
| `fix/*` | 准备提 PR 的补丁 | 从 `upstream/main` 切出，一个议题一个分支 |

## 怎么同步上游

三条路，任选其一。

### 1. GitHub 网页

fork 仓库首页 → `Sync fork` → `Update branch`。零配置，最快。

### 2. 脚本（API，一条命令）

```powershell
# Windows / PowerShell
$env:GH_TOKEN = '<你的 token>'
./scripts/sync-upstream.ps1
```

```sh
# Linux / OpenWrt / macOS
GH_TOKEN=<你的 token> ./scripts/sync-upstream.sh
```

等价的手工请求：

```sh
curl -X POST \
  -H "Authorization: token $GH_TOKEN" \
  -H "Accept: application/vnd.github+json" \
  https://api.github.com/repos/Ximingyue200/plugin-dns01/merge-upstream \
  -d '{"branch":"main"}'
```

返回 `200` 表示已合并（`merge_type` 为 `fast-forward` 或 `merge`），`204` 表示本来就是最新的。

### 3. 本机 git

```sh
git fetch upstream
git checkout main
git merge --ff-only upstream/main
git push origin main
```

### 可选：在 fork 里跑定时同步

`scripts/github-actions-sync-upstream.yml` 是现成的 workflow 模板，但 **fork 的定时工作流默认是关闭的**，
需要自己放到默认分支并到 Actions 页面点 `Enable workflow`。多数情况下上面三条路已经够用，
而且不影响 `main` 保持为纯镜像。

## 这台机器上到底发生了什么（结论摘要）

出问题的不是引号和 Cloudflare，而是本地 DNS 链路：

```
/etc/resolv.conf        nameserver 127.0.0.1 → dnsmasq → OpenClash(mihomo)
OpenClash               dns.enable=true, enhanced-mode=fake-ip, fake-ip-range 198.18.0.1/16
                        规则 DST-PORT,53,🌐 DNS_Hijack；tun.dns-hijack ["127.0.0.1:53"]
```

- 连发往权威服务器地址的查询都会被改写：`nslookup example.com 162.159.44.151` → `198.18.1.141`。
- 本地解析器对任何域名的 `TXT` 都不返回（`google.com` 也是空），`MX` 正常。
- 因此 `checkNameservers` 直连权威 NS 的轮询会随机落到代理的上游解析器，
  同一次轮询里出现 `NXDOMAIN` / `SERVFAIL` / `read udp ... i/o timeout` 三种结果。

三条已发布的证据与结论：

1. <https://github.com/nginxui/plugin-dns01/issues/5#issuecomment-7223536359> — 53 端口整体被重定向，权威应答 `AA=0`
2. <https://github.com/nginxui/plugin-dns01/issues/5#issuecomment-7223953039> — 盒子自身的解析链、临时 TXT 三路对照
3. <https://github.com/nginxui/plugin-dns01/issues/5#issuecomment-7224107430> — 关掉权威检查后一次签发成功，附原始 `dns01:` 日志

## 上游不在了也不影响使用

这个 fork 是完整克隆（全部提交历史 + 全部代码），不是链接，上游删库也照常可用：

- 代码：`go build ./...` 直接能编；`go.mod` 里的模块路径仍是 `github.com/nginxui/plugin-dns01`，
  本地编译、`go test ./...` 都不需要上游仓库存在。
- 文档：本文件 + `evidence/` 里的原始日志，都跟着默认分支走。
- 快照 tag：`fork-snapshot-2026-11-27`（对上 `v1.0.4` + 本文档）。
- 要接着自己维护：把 `upstream` 远端删掉或改成自己的镜像，然后直接在 `main` 上提交即可，
  自动同步脚本在没有上游时会返回 `not behind the upstream`，不会报错。

## 存档

`evidence/` 目录里是原始材料：

| 文件 | 内容 |
| --- | --- |
| `evidence/dns-evidence.log` | 局域网侧 DNS 实测：UDP/TCP、`AA` 位、发往 TEST-NET 的对照查询 |
| `evidence/issuance-success.txt` | 一次成功签发的 `dns01:` 原始日志、证书信息与对照说明 |
| `evidence/issue-5-comments.md` | 已发布的三条 issue 评论全文 |

## 复现与验证（本机已验证）

```sh
# 1. 临时写一条 TXT（60s TTL），用来做「记录存在但本地看不见」的对照
# 2. 三条路径分别查询
nslookup -type=txt _acme-challenge.<domain>           # 本地链：空
nslookup -type=txt _acme-challenge.<domain> <权威IP>  # 直连：有值
# 3. 删除临时记录
```

签发侧：在证书的 `challenge_config` 里设 `disable_authoritative_ns_propagation: true`
（递归检查也保持关闭），nginx-ui 会打一条 WARN 然后固定等 60 秒再让 CA 校验，实测签发成功。

## 待办

- [ ] 把 `check/check.go` 里「应答没有 `AA` 位」单独报成「查询被转发型解析器截获」，附单测
- [ ] README 故障排查补一条：有 fake-ip / DNS 劫持的局域网需要两个检查都关

两条都以 PR 形式提交，维护者收不收由他判断。
