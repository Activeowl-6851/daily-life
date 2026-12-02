# 我的日常 · 多人版

拍照、录音、写字记录生活，可以分享给好友、家人圈子，或所有人。

## 功能
- **📷 拍照 / 🖼️ 相册 / 🎙️ 录音 / ✏️ 写字**，照片自动压缩（1600px）
- **每条记录自己选谁能看**：🔒 只有自己 · 👫 好友 · 👨‍👩‍👧 圈子 · 🌏 所有人
- **分页**：全部（不含私人）/ 👫 好友 / 👨‍👩‍👧 圈子（多个圈子可以切换）/ 🌏 广场 / 🔒 自己（私人日记）/ 📜 历史（自己发过的全部，可筛选、跳日期）
- 发到哪里就显示在哪里：自己发给好友 / 圈子 / 所有人的，在对应分页也看得到；在哪个分页按发布，就默认发到那里
- **好友**：每人有 8 位好友码，输入或分享链接就能加；对方接受后成为好友
- **圈子**：建立家人群 / 朋友群，用邀请码或邀请链接加入
- 邀请链接：`网址?friend=好友码`、`网址?join=邀请码`，朋友打开后注册就会自动加好友 / 加入圈子
- 编辑、删除（照片和录音会一起删掉）、搜索文字
- 单机版留下的旧记录：登录后会提示上传，上传后设为「只有自己」

## 文件说明
```
├── index.html            ← App 本体（最上面要填 Supabase 设置）
├── supabase-setup.sql    ← 数据库结构和权限规则（在 Supabase 执行一次）
├── sw.js                 ← 离线缓存
├── manifest.webmanifest  ← 手机主屏幕设置
└── 图标：icon-192.png / icon.svg / icon-maskable.svg / apple-touch-icon.png
```

## 设置 Supabase（第一次，大约 10 分钟）

### 1. 建立项目
1. 打开 https://supabase.com → 用 GitHub 登录 → **New project**
2. Name 填 `daily-life`，设一个数据库密码（记下来），Region 选 **Southeast Asia (Singapore)**
3. 等 1~2 分钟项目建好

### 2. 执行数据库设置
左边 **SQL Editor** → **New query** → 把 `supabase-setup.sql` 整个内容贴上 → **Run**。
看到 `Success. No rows returned` 就对了。重复执行也没关系。

### 3. 关掉「确认电邮」（建议）
左边 **Authentication** → **Sign In / Providers**（或 Providers → Email）→ 把 **Confirm email** 关掉 → Save。
> 免费版每小时只能寄很少封确认信，家人朋友一起注册时会卡住。关掉后注册马上就能用。

### 4. 填入连接设置
左边 **Project Settings** → **API**（或 **Data API**），复制：
- **Project URL** → 贴到 `index.html` 的 `SUPABASE_URL`
- **anon public** key（或 **Publishable key**）→ 贴到 `SUPABASE_ANON_KEY`

> ⚠️ 不要用 **service_role** / **secret** key，那个是管理员钥匙，不能放在网页里。

### 5. 部署
把改好的 `index.html` 推上 GitHub，Vercel 会自动更新。

## 免费版的限制（Supabase Free）
- 照片和录音共 **1 GB**（压缩后的照片约 200~400 KB 一张，大约 3000 张）
- 数据库 500 MB（文字记录很省，几十万条都没问题）
- **连续 7 天没有人用，项目会被暂停**：到 Supabase 控制台按 Restore 就恢复，资料不会不见
- 没有自动备份

## 常见问题
| App 显示 | 解决方法 |
|---|---|
| 还没有填入 Supabase 设置 | 完成第 4 步 |
| Supabase 还没设置好 | 完成第 2 步（执行 supabase-setup.sql） |
| 注册后说要到邮箱确认 | 到邮箱按链接；或完成第 3 步关掉确认 |
| 找不到你的个人资料 | 重新执行一次 supabase-setup.sql，再重新登录 |
| 网络连接失败 | 检查网络；或 Supabase 项目被暂停了（去控制台按 Restore） |
| 没有麦克风权限 | iPhone：设置 → Safari → 麦克风 → 允许 |
| 操作太频繁 | Supabase 有次数限制，等几分钟再试 |

## 谁能看到什么（已用测试确认）
| | 🔒 只有自己 | 👫 好友 | 👨‍👩‍👧 圈子 | 🌏 所有人 |
|---|---|---|---|---|
| 自己 | ✅ | ✅ | ✅ | ✅ |
| 好友 | ❌ | ✅ | 要在同一个圈子 | ✅ |
| 圈子成员 | ❌ | 要是好友 | ✅ | ✅ |
| 其他用户 | ❌ | ❌ | ❌ | ✅ |
| 没登录的人 | ❌ | ❌ | ❌ | ❌ |

照片和录音文件也是同样的规则，看不到记录的人也拿不到照片。
