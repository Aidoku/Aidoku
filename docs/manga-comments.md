# 图源可选评论接口 v1

漫画详情页根据当前图源的声明和实现显示「评论」。只有用户点开时才请求数据。接口用于阅读作品评论和一级回复。登录、发表、点赞等操作可通过图源给出的 HTTPS 地址在原站完成。

## WASM 图源接入

本项目锁定的 AidokuRunner 2ed3f0d3 没有独立评论导出。此版本使用现有的 `get_page_description` 传递带专用前缀的文本请求。这是本客户端的扩展。旧客户端仍可加载图源，并忽略这项配置。

1. 在 `res/source.json` 的 `config` 对象中加入 `"mangaComments": "pageDescription.v1"`。保留其他设置。省略该字段即可关闭。未导出函数或版本不匹配时客户端也会隐藏入口。
2. 把 [aidoku_comments.rs](manga-comments/aidoku_comments.rs) 复制到图源的 `src/`。图源需要 aidoku-rs 0.3、serde 和启用 alloc 的 serde_json。
3. 在 `register_source!` 的现有参数中增加 `PageDescriptionProvider`，并由图源实现 `get_manga_comments`。已有页面说明功能时，在原有处理逻辑前加入下面的分支。

```rust
mod aidoku_comments;

impl aidoku::PageDescriptionProvider for MySource {
    fn get_page_description(&self, page: aidoku::Page) -> aidoku::Result<aidoku::alloc::String> {
        if let Some(result) = aidoku_comments::handle(&page, get_manga_comments) {
            return result;
        }
        // 已支持页面说明的源在这里保留原逻辑。
        Err(aidoku::error!("No page description"))
    }
}
```

`get_manga_comments` 接收 `aidoku_comments::Query`，返回 `aidoku::Result<aidoku_comments::CommentPage>`。图源自行解析作品标识、选择域名、处理认证和分页。请求或解析失败应返回错误，客户端保留已加载的数据并提供重试。

## 数据约定

请求是文本页，首行为 `aidoku.mangaComments.v1`，后接一个换行符和 UTF-8 JSON。作品标识是图源自己的 manga key。页码从 1 开始。顶层评论省略 `parentId`，查看回复时传入顶层评论 ID 并重新从第 1 页开始。

```json
{"mangaKey":"sample-book","page":1,"parentId":"42"}
```

返回值为 JSON 字符串。每条评论须有稳定的非空字符串 ID、作者和非空纯文本。时间、回复数、隐藏标记和原站讨论地址可省略。回复数大于零表示可请求该楼的回复。客户端按 ID 去重，遇到空页或全重复页停止分页。无评论时返回 `{"comments":[],"hasMore":false}`。

```json
{
  "comments": [
    {"id":"43","author":"读者","text":"这一话的伏笔很有意思。","date":"2026-12-29","replyCount":0,"concealed":false}
  ],
  "hasMore":false,
  "website":"https://example.org/discussion/sample-book"
}
```

原站地址只在用户点击时打开，不能包含登录凭据。图源请勿把令牌或 Cookie 放入返回字段。

## 内建源

Swift Runner 可直接实现 [MangaCommentProvider](../Aidoku/Core/Sources/MangaComments.swift)。客户端调用 `getMangaComments(_:)`，与 WASM 图源共用同一列表和分页逻辑。

## 接入验证

检查未声明、声明但没有导出、正常分页、重复页、空列表、回复、登录失效及失败重试。已有页面说明的源还需确认正常阅读和下载时仍返回原来的说明。
