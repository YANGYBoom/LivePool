# 映射合集 · 封面风格与在线清单

「映射合集」页面的封面库不再写死在代码里，而是由一组**封面风格（pack）**组成：

- **内置风格**：5 套 LivePool 原创封面，每套 40 个常见板块语义，随安装包提供、离线可用：
  - `原生渐变`、`暗夜霓虹`、`莫兰迪`、`糖果撞色`：Apache-2.0 的 Remix Icon 实心图标 + 原创配色；
  - `3D 插画`：40 张随包原创立体插画（`assets/cover_packs/illustrated/<artId>.jpg`，320px JPEG），贴纸质感、贴近主流直播平台分区封面观感；不包含任何平台官方图、商标或版权角色。
- **在线风格**：随包的 `assets/cover_packs/manifest.json` 作为离线种子，同时从仓库 `main` 分支的同一路径在线刷新。当前在线示例为 `彩色表情`（Twemoji，CC-BY 4.0）与 `谷歌表情`（Google Noto Color Emoji，Apache-2.0），72px PNG，通过 emojicdn 加载。

切换风格后，所有开启「一键替换」的平台分区卡片会立即换图；切换结果和最近一次在线清单会写入本地偏好，断网或清单失效时保留上次可用内容并回退内置风格。

## 版权约定

此前精选库直接引用斗鱼 / 虎牙 / SOOP 的官方分类图，属于未授权的第三方素材。现在精选库已移除这些图片，只接受以下两类来源：

1. 项目原创或随项目以 MIT 许可发布的素材；
2. 有明确开放许可（Apache-2.0、MIT、CC0、CC-BY 等）且可在清单中署名的素材。

每套在线风格必须显式填写 `license`、`author` 与 `sourceUrl`，否则解析时会被拒绝；页面会展示作者、许可与来源。请不要提交平台官方图、未授权截图或来源不明的图片。平台自带封面在未开启替换时仍由 App 原有逻辑直接显示，不进入精选库。

## 清单格式

```json
{
  "version": 1,
  "packs": [
    {
      "id": "twemoji",
      "name": "彩色表情",
      "description": "Twemoji 彩色表情图标，在线加载；72px PNG",
      "license": "CC-BY 4.0",
      "author": "Twitter/X Twemoji（jdecked 维护）",
      "sourceUrl": "https://github.com/jdecked/twemoji",
      "categories": [
        {
          "label": "音乐",
          "keywords": ["音乐", "唱歌", "点唱", "ktv"],
          "cover": "https://example.com/music.png"
        }
      ]
    }
  ]
}
```

约束：

- `id` 为 2–40 位小写字母、数字、`_`、`-`，不能使用保留的 `builtin`；重复 id 会被跳过。
- `cover` 只接受 `http(s)` 图片地址，或内置风格使用的 `builtin:<artId>`；单套风格最多 120 个分类。
- 单个分类解析失败会被跳过，单套风格解析失败不会拖垮其它风格；整份清单没有可用风格时不会覆盖本地缓存。
- 清单大小上限 256 KB；在线刷新按 `raw.githubusercontent.com`、`gh-proxy.com`、`cdn.gh-proxy.org`、`jsDelivr` 顺序尝试。

## 相关代码

- `lib/domains/live/domain/area_cover_pack.dart`：风格模型、许可校验与三级匹配。
- `lib/domains/live/presentation/areas/area_cover_builtin_pack.dart`：内置 5 套 × 40 组图标/插画与配色。
- `assets/cover_packs/illustrated/`：`3D 插画` 风格的 40 张原创封面图。
- `lib/domains/live/presentation/areas/area_cover_pack_store.dart`：在线清单缓存、刷新与风格切换状态。
- `lib/domains/live/presentation/areas/area_cover_artwork_view.dart`：内置渐变图标渲染。
- `lib/features/settings/pages/area_cover_mapping_page.dart`：映射合集页面。
- `assets/cover_packs/manifest.json`：随包清单，也是在线清单的源文件。
- `test/domains/live/area_cover_pack_test.dart`、`test/domains/live/area_pic_mapper_test.dart`：解析、授权拒绝、切换、缓存与渲染测试。