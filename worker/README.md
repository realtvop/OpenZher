# OpenZher 云同步 Worker

需要 Node.js 24 和 Cloudflare 账号。在 `worker/` 目录执行：

```sh
npm install
npx wrangler login
npx wrangler kv namespace create openzher-sync
```

将命令输出的 namespace ID 填入 `wrangler.toml` 的 `OPENZHER_KV` 绑定。生成并保管专用密钥：

```sh
openssl rand -base64 32
npx wrangler secret put SYNC_SECRET
npx wrangler deploy
```

将生成的密钥粘贴到 `secret put` 的提示中。生产环境使用 HTTPS。如果中国大陆网络无法访问 `workers.dev`，在 Cloudflare 控制台打开 Worker 的 **Settings → Domains & Routes → Add → Custom Domain**，绑定已托管在 Cloudflare 上的域名，再使用该域名的 HTTPS 地址配对。不同网络的可达性可能不同。

- 每个绑定只保存一个账号。配对 JSON 可读取、替换或删除会话，请像密码一样保管。密钥通过 Authorization 请求头传输，存放在 Cloudflare Secret 中。
- KV 保存住这儿凭据和 Cookie。限制 Cloudflare 账号、KV 访问和备份的权限，避免在代理或日志系统中记录请求头和响应体。密钥泄露时请轮换 `SYNC_SECRET` 并重新配对。
- Cron 每 12 小时检查一次会话，到期不足 3 天时尝试刷新。KV 的跨地区复制存在延迟，版本检查依赖当前可见的记录。避免从多台设备同时上传或删除。[Cloudflare KV 一致性说明](https://developers.cloudflare.com/kv/concepts/how-kv-works/)
- 运行 `node --test worker/test/worker.test.ts`（从仓库根目录）即可测试，无需安装依赖。
