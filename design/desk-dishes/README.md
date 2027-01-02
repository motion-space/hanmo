# 托盘上的盘子

墨盘、清水盘、印泥盘用的是同一套 42 款盘体贴图，各自单独选。贴图不用着色器画，
从效果图里抠出来：`source/` 里的七张图各有六只盘子，俯拍，光从左上来。iOS 只用
[`DeskDishes` 资源目录](../../apps/ios/Hanmo/Assets.xcassets/DeskDishes)里处理好的 JPEG。

| 图 | 左 | 中 | 右 |
|---|---|---|---|
| `sheet-1` 上 | 象牙白瓷 `ivory` | 开片青瓷 `crackle` | 天目釉 `tenmoku` |
| `sheet-1` 下 | 紫砂 `zisha` | 青黑石 `bluestone` | 青花竹纹瓷 `bamboo` |
| `sheet-2` 上 | 汝窑天青 `ru` | 柿红釉 `persimmon` | 钧瓷窑变 `jun` |
| `sheet-2` 下 | 龙泉梅子青 `longquan` | 银兔毫 `hare` | 志野釉 `shino` |
| `sheet-3` 上 | 羊脂白玉 `jade` | 洮河青石 `taohe` | 黄金段泥 `duanni` |
| `sheet-3` 下 | 釉彩红梅 `plum` | 青花山水 `landscape` | 描金游鱼 `goldfish` |
| `sheet-4` 上 | 胭脂粉 `rouge` | 柠檬黄 `lemon` | 豆青 `douqing` |
| `sheet-4` 下 | 祭蓝 `jilan` | 茄皮紫 `aubergine` | 郎窑红 `langyao` |
| `sheet-5` 上 | 油滴天目 `oilspot` | 金丝铁线 `ge` | 孔雀蓝 `peacock` |
| `sheet-5` 下 | 桃花釉 `peachbloom` | 木叶天目 `leaf` | 雪花结晶 `snowflake` |
| `sheet-6` 上 | 清荷蜻蜓 `lotus` | 柳枝春燕 `swallow` | 墨兰 `orchid` |
| `sheet-6` 下 | 祥云仙鹤 `crane` | 柿柿如意 `kaki` | 稻穗麻雀 `sparrow` |
| `sheet-7` 上 | 青花回纹 `fret` | 朱红如意 `ruyi` | 星月描金 `starry` |
| `sheet-7` 下 | 青瓷莲瓣 `petal` | 黑漆螺钿 `nacre` | 金色麦穗 `wheat` |

## 重新生成

在仓库根目录执行（需要 numpy、scipy 和 Pillow）：

```sh
python design/desk-dishes/make.py
```

脚本沿盘沿把每只盘子裁下来，拉成正圆，盘沿正好落在 512 像素方图的边上，不带背景和投影
（投影由 App 画）。盘沿从没有投影的左上半边找；找不准的两只（兔毫、天目）在 `BY_HAND`
里手工给了位置。第四张起的盘子高比宽多出约十像素，按椭圆找：盘沿之外
只有平滑的底和投影，外面还有边的，是画在盘沿里侧的线。脚本还会从 `Seals/paste-box.png` 里单独取出印泥，写成 `Seals/paste.png`，
铺在选中的印泥盘里。

## 新增一款

把图放进 `source/`，在 `make.py` 的 `DISHES` 里加一行，再在
[`DeskMaterial.swift`](../../apps/ios/Hanmo/Desk/DeskMaterial.swift) 的 `Dish.presets` 里加一项，
放在它那一类（`family`：单色釉、花釉、彩绘、边饰、陶石）里。
`pool` 是墨、水、印泥铺到的位置占盘子半径的比例，取池底边缘再往盘壁上一点；凹坑明显不在盘子正中的，用 `well` 给出它的偏移（占盘子半径的比例，向右、向下为正）；着色器
（`Inkstone.metal` 的 `u.dish`）按它缩放取景，所以不同盘型在托盘上一样大。名字要在
`Localizable.xcstrings` 里补上各语言。盘子必须是圆的，光从左上来。
