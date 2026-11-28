# OpenZher 云同步 Worker

[![部署到 Cloudflare](https://img.shields.io/badge/Deploy%20to%20Cloudflare-2B2B2B?logo=cloudflare&logoColor=F38020)](https://deploy.workers.cloudflare.com/?url=https%3A%2F%2Fgithub.com%2Frealtvop%2FOpenZher%2Ftree%2Fmain%2Fworker)

## 网页部署

1. 点击上方按钮，登录 Cloudflare 并授权 GitHub。按向导选择 Worker 名称和用于部署的 GitHub 仓库名，创建 `OPENZHER_KV`，然后部署。Cloudflare 会把 Worker 源码放进这个新仓库，并为它启用 Workers Builds。
2. 用密码管理器生成并保存一段至少 32 位、只含字母和数字的随机密钥。在 Cloudflare 的 **Workers & Pages → 你的 Worker → Settings → Variables and Secrets** 添加名为 `SYNC_SECRET` 的 **Secret**，填入密钥并点击 **Deploy**。如果已在部署向导里将它设为 Secret，可以直接配对。
3. 复制 Worker 的 HTTPS 地址。在 OpenZher 登录页选择 **云同步**，填入 **Worker 地址**和**访问密钥**，点击**连接 Worker**。首次连接空的 Worker 时，按 App 提示登录并初始化。其他设备可从 App 设置中复制的配对配置导入。

如果当前网络无法访问 `workers.dev`，在 Cloudflare 的 **Settings → Domains & Routes → Add → Custom Domain** 绑定托管在 Cloudflare 上的域名，然后使用该域名的 HTTPS 地址配对。

## 网页更新

1. 打开部署向导创建的 GitHub 仓库，进入 **Actions → Update OpenZher Worker → Run workflow**，使用与 Cloudflare 生产部署相同的默认分支。如果 GitHub 提示启用 Actions，先在网页上启用。
2. 更新流程会同步上游 `main` 的 Worker 源码和依赖，测试通过后提交到你的仓库。Cloudflare Workers Builds 会部署该提交，可在 Worker 的 **Deployments** 查看结果。上游 Worker 没有改动时，流程不会提交。

更新会沿用现有 Worker、KV、密钥和配对地址。流程会覆盖部署仓库里的 Worker 源码。若新版本要求更改 Wrangler 配置，请按版本说明在部署仓库中编辑 `wrangler.toml`。如果部署仓库里缺少 Actions 工作流，可以在 GitHub 网页上把[更新工作流](https://github.com/realtvop/OpenZher/blob/main/worker/.github/workflows/update-worker.yml)添加到仓库根目录下的 `.github/workflows/update-worker.yml`。

## 命令行部署

需要 Node.js 24 和 Cloudflare 账号。在 `worker/` 目录（独立部署仓库中为仓库根目录）执行以下命令。

```sh
npm ci
npx wrangler login
npx wrangler kv namespace create openzher-sync
```

将命令输出的 namespace ID 填入 `wrangler.toml` 的 `OPENZHER_KV` 绑定，部署后生成并设置密钥。

```sh
npm run deploy
openssl rand -base64 32
npx wrangler secret put SYNC_SECRET
```

将生成的密钥粘贴到 `secret put` 的提示中。已有 Worker 时可沿用它的 KV ID 和密钥。

## 会话与存储

- 每个绑定只保存一个账号。配对 JSON 可读取、替换或删除会话，请像密码一样保管。密钥通过 Authorization 请求头传输，存放在 Cloudflare Secret 中。
- KV 保存住这儿凭据和 Cookie。限制 Cloudflare 账号、KV 访问和备份的权限，避免在代理或日志系统中记录请求头和响应体。密钥泄露时请轮换 `SYNC_SECRET` 并重新配对。
- Cron 每 12 小时检查一次会话，到期不足 3 天时尝试刷新。KV 的跨地区复制存在延迟，版本检查依赖当前可见的记录。避免从多台设备同时上传或删除。[Cloudflare KV 一致性说明](https://developers.cloudflare.com/kv/concepts/how-kv-works/)
- 在 Worker 目录运行 `npm test` 即可测试，无需安装依赖。

本 Worker 依据 [GPL-3.0-only](LICENSE) 发布。
