# PinePoints 精灵社区（Sprite Packs）

欢迎为 **PinePoints** 投稿你的自定义指针精灵！  
只需一个文件夹（`pack.json` + 1 张透明背景 PNG），**不需要修改任何 Swift 代码**，即可让所有 PinePoints 用户一键切换或拖入本地使用。

在 [PinePoints 社区精灵画廊](https://baisiqi6.github.io/PinePoints/) 试玩现有作品并下载精灵包。

---

## 目录结构

每个精灵包放在 `Themes/<id>/` 下（`<id>` 仅允许小写字母、数字和短横线，例如 `ink-snowman`）：

```text
Themes/
  your-sprite-id/
    pack.json            # 必填：元信息与热点坐标
    pointer.png          # 必填：白天/默认主指针（透明背景 PNG，建议高 64~256px）
    pointer_night.png    # 可选：夜间主指针（缺省自动复用 pointer.png）
    beam_candle.png      # 可选：自定义「秉烛」文字指针
    beam_star.png        # 可选：自定义「摘星挂坠」文字指针
    beam_snow.png        # 可选：自定义「笔尖积雪」文字指针
    beam_pine.png        # 可选：自定义「小树跟班」文字指针
```

> 安全说明：精灵包采用纯声明式 `JSON + PNG`，PinePoints 绝不加载或执行主题目录中的任何代码或脚本。

---

## `pack.json` 字段说明

```json
{
  "id": "ink-snowman",
  "name": "钢笔手绘小雪人",
  "author": "@your-github-handle",
  "summary": "一句话介绍你的精灵",
  "version": "1.0.0",
  "license": "MITNC-1.0",
  "style": "glass",
  "pointer": {
    "day": "snowman_ink.png",
    "night": "snowman_night.png",
    "height": 36.0,
    "hotspotX": 0.505,
    "accentCenter": { "x": 0.0, "y": -0.067 },
    "globeCenter": { "x": 0.0, "y": -0.50 },
    "jewels": [
      { "x": 0.10, "y": -0.35, "color": [1.0, 0.74, 0.24] }
    ],
    "miniCompanionUsesDefaultTree": true
  },
  "beams": {
    "candle": "beam_candle.png",
    "star": "beam_star.png",
    "snow": "beam_snow.png",
    "pine": "beam_pine.png"
  }
}
```

| 字段 | 必填 | 说明 |
| --- | :---: | --- |
| `id` | 是 | 必须与文件夹名一致，仅限 `[a-z0-9-]`，不可使用保留 ID `pine-tree` |
| `name` | 是 | 面板展示名称（≤ 40 字） |
| `author` | 是 | 作者署名，建议填 `@GitHub用户名`（≤ 40 字） |
| `summary` | 否 | 一句话简介，展示在社区画廊与卡片提示中 |
| `style` | 是 | `"glass"`（双线性平滑）或 `"pixel"`（最近邻锐利像素采样 + 像素特效） |
| `pointer.day` | 是 | 主指针 PNG 文件名（同目录内，禁止路径穿越） |
| `pointer.night` | 否 | 夜间主指针 PNG 文件名（缺省复用 `day`） |
| `pointer.height` | 是 | 标准档渲染高度（单位 pt，范围 `16 ~ 80`，参考圣诞树 `42`，小雪人 `35.9`） |
| `pointer.hotspotX` | 是 | 点击热点位于图片最顶沿（`y = 0`）的水平比例（`0.0` 最左 ~ `1.0` 最右） |
| `pointer.accentCenter` | 是 | 蓄力点灯与北极星信标的发光中心（以 `height` 归一化，相对热点向右为 `+x`，向下为 `-y`） |
| `pointer.globeCenter` | 否 | 摇晃水晶球圆心偏移（默认 `{ "x": 0.0, "y": -0.50 }`） |
| `pointer.jewels` | 否 | 最多 16 颗装饰灯珠坐标与 RGB（`0~1`），省略时蓄力直接点亮 `accentCenter` |
| `pointer.miniCompanionUsesDefaultTree` | 否 | 为 `true` 时，「小树跟班」文字态保留内置小圣诞树，否则缩小显示你的精灵 |
| `beams` | 否 | 可选覆盖 4 款文字输入指针 PNG，未提供的自动沿用内置玻璃/像素文字指针 |

---

## 本地热加载试效果（无需重新编译）

1. 按 `⌃⌥P` 打开 PinePoints 面板，点击「精灵角色」右侧的 **文件夹图标** 打开：
   `~/Library/Application Support/PinePoints/Themes/`
2. 把你的 `your-sprite-id/` 文件夹拖入该目录。
3. 点击面板里的 **刷新按钮**，即可立刻看到缩略图并切换试用！

## 提交社区 PR

1. Fork 本仓库，在 `Themes/<id>/` 下放入 `pack.json` 与透明 PNG（单图 ≤ 512×512 px、≤ 512 KB）。
2. 发起 PR（使用 Sprite Pack 模板），CI 会自动校验字段与图片格式。
3. 合入 `main` 后，你的精灵会自动出现在 PinePoints 社区画廊与后续版本中！
