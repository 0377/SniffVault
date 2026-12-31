# Plan 9 播放页解析与嗅探补全

根据现有实现补录。批量选集时每个子任务保存自己的播放页 URL，来源地址和请求上下文只在本机使用。

1. 下载前优先使用已有的 resolved_media_url，缺失时尝试静态解析。解析失败的播放页进入 needs_sniff，HTML 不得作为视频登记。
2. 任务页把父任务 ID 传给内置浏览器，按集序查找媒体候选。用户选择的资源必须能映射回 URL、媒体类型和清晰度。
3. 补全后恢复调度，普通失败可使用重试，needs_sniff 仍需补全。TV 无内置浏览器。
4. 验收覆盖播放页直链、空页面、已解析地址跳过重复请求、重启恢复和跨源重试清理鉴权。

执行 cargo test --manifest-path engine/Cargo.toml --lib download_integration 及应用的 browse_test.dart。
