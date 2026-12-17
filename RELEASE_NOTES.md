# Pure Live v3.1.22

v3.1.22 build 4121 是抖音匿名搜索、动态画质与斗鱼短租约线路补丁。

## 抖音直播

- **匿名搜索可出结果**：直播间搜索与综合搜索接口改走与房间入口 API 相同的 `a_bogus` / `msToken` 签名（`buildRequestUrl`），未登录的新 ttwid 会话不再被风控返回 2483 空结果；匿名 Cookie 同时保留 `__ac_nonce` 与 `msToken`。补充签名请求形状、多房间解析、昵称/房间标识字段匹配、去重与空结果回归测试。
- **画质改为动态实时档位**：不再固定展示蓝光/超清/高清/标清四档；按本次 `stream_url` 返回的 `candidate_resolution` 与实际可用的 `FULL_HD1 / HD1 / SD1 / SD2` 等键、`pull_data` 拉流数组的 `quality_name` 解析画质，只渲染本次响应可用的档位；保留原有 sdk_key 排序、多线路收集与 URL 去重，退役或占位的旧档位不再生成按钮。
- 继续沿用 v3.1.21 的房间详情签名 API 优先、`Flv` / `Hls` 数组备用线路解析。

## 斗鱼直播

- 匿名 / 海外 ws CDN 线路的短租约 `expire=300` 改写为 `expire=0`，避免线路在约 300 秒租约到期后被 CDN 关闭；非 ws 线路与其他租约值保持不变。

## 待观察边界

- 本轮未调整播放器缓冲、码率选择或解码引擎；卡顿是否来自 HEVC 解码、高码率或 HLS/FLV 线路差异，仍需结合模拟器或真机 logcat 中的 codec、buffer underrun、403/超时记录继续定位。
