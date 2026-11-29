# OpenZher 云同步 Worker

[![部署到 Cloudflare](https://img.shields.io/badge/Deploy%20to%20Cloudflare-2B2B2B?logo=cloudflare&logoColor=F38020)](https://deploy.workers.cloudflare.com/?url=https://github.com/realtvop/OpenZher/tree/worker)

## 网页部署

1. 点击上方按钮，登录 Cloudflare 并授权 GitHub，按向导创建部署仓库和 Worker。部署时会自动创建 `OPENZHER_KV`。
2. 用密码管理器生成并保存一段至少 32 位、只含字母和数字的随机密钥。如果向导提供 `SYNC_SECRET` 字段，将它设为 Secret。部署后也可在 Worker 的 **Settings → Variables and Secrets** 添加 `SYNC_SECRET`，类型选 **Secret**，然后点击 **Deploy**。已有配对时沿用原密钥。
3. 复制 Worker 的 HTTPS 地址。在 OpenZher 登录页选择 **云同步**，填入 **Worker 地址**和**访问密钥**，点击**连接 Worker**。首次连接空的 Worker 时，按 App 提示登录并初始化。其他设备可从 App 设置中复制的配对配置导入。

如果当前网络无法访问 `workers.dev`，在 Cloudflare 的 **Settings → Domains & Routes → Add → Custom Domain** 绑定托管在 Cloudflare 上的域名，然后使用该域名的 HTTPS 地址配对。

## 网页更新

使用部署按钮创建的仓库，可在 GitHub 网页上将[更新工作流](https://github.com/realtvop/OpenZher/blob/main/.github/workflows/update-worker.yml)添加到部署仓库的 `.github/workflows/update-worker.yml`，然后点 **Actions → Update OpenZher Worker → Run workflow**。流程会测试并提交上游 Worker 更新，Cloudflare 随后自动重新部署。更新沿用部署仓库的 `wrangler.toml`、现有 KV 和密钥。

维护者可在 **Settings → Builds** 连接 `realtvop/OpenZher`，生产分支选 `worker`，构建根目录设为 `/`，部署命令填 `npm run deploy`。Worker 名称须与 `wrangler.toml` 中的 `name` 一致。`main` 上的 `worker/` 有改动时，GitHub Actions 会测试后同步到 `worker` 分支，由 Workers Builds 触发部署。也可以在 GitHub 的 **Actions → Sync Worker branch** 手动触发。使用 Fork 时，可连接 Fork 的 `main`，构建根目录设为 `worker`，通过 **Sync fork → Update branch** 同步上游。

## 命令行部署

需要 Node.js 24 和 Cloudflare 账号。在 `worker/` 目录（独立部署仓库中为仓库根目录）执行以下命令。

```sh
npm ci
npx wrangler login
npm run deploy
openssl rand -base64 32
npx wrangler secret put SYNC_SECRET
```

将生成的密钥粘贴到 `secret put` 的提示中。如果要绑定一个尚未关联到该 Worker 的现有 KV，可在 `wrangler.toml` 的 `OPENZHER_KV` 绑定下填写 `id`。

## 会话与存储

- 每个绑定只保存一个账号。配对 JSON 可读取、替换或删除会话，请像密码一样保管。密钥通过 Authorization 请求头传输，存放在 Cloudflare Secret 中。
- KV 保存住这儿凭据和 Cookie。限制 Cloudflare 账号、KV 访问和备份的权限，避免在代理或日志系统中记录请求头和响应体。密钥泄露时请轮换 `SYNC_SECRET` 并重新配对。
- KV 的 `preferences:v1` 保存置顶门禁、快捷门禁顺序、记录的门禁位置和停用的位置键；全局退出时会与会话一起清除。自动解锁开关、触发半径和开门优先级始终按设备保存。
- Cron 每 12 小时检查一次会话，到期不足 3 天时尝试刷新。KV 的跨地区复制存在延迟，版本检查依赖当前可见的记录。避免从多台设备同时上传或删除。[Cloudflare KV 一致性说明](https://developers.cloudflare.com/kv/concepts/how-kv-works/)
- 在同一目录运行 `npm test` 即可测试，无需安装依赖。

本 Worker 依据 [GPL-3.0-only](LICENSE) 发布。
