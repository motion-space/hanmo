# 金丝楠木、白玉与宝石

这几种桌面和托盘的材质没有合适的可商用实拍，用 GPT 图像生成俯拍原图（做法同毛毡和亚麻），
放在 `source/`，再由 `make.py` 去掉明暗不匀、接成四边相接的方图、调色，写进 App 的资源目录。

| App 里的材质 | 原图 | 资源 | 画法 |
|---|---|---|---|
| 金丝楠木 `nanmu` | `source/nanmu.png` | `Desk-nanmu` | 和其他木纹一样上清漆 |
| 白玉 `jade-white` | `source/white.png` | `Jade-white` | 抛光玉 |
| 朱砂 `gem-cinnabar` | `source/cinnabar.png` | `Gem-cinnabar` | 抛光玉 |
| 绿松石 `gem-turquoise` | `source/turquoise.png` | `Gem-turquoise` | 抛光玉 |
| 蜜蜡 `gem-beeswax` | `source/beeswax.png` | `Gem-beeswax` | 抛光玉 |

白玉偏冷、带云絮；`design/desk-jade` 的羊脂白玉偏暖、更匀净，两种都留着。

## 重新生成

在仓库根目录执行（需要 numpy 和 Pillow，几秒钟）：

```sh
python design/desk-gems/make.py
```

脚本会打印每种材质的平均色，改了颜色要抄进
[`DeskMaterial.swift`](../../apps/ios/Hanmo/Desk/DeskMaterial.swift) 的 `jades` 和 `gems`，文字深浅按它定。
加一个文件夹作参数，只在那里出两两相接的大图看接缝，不动资源目录。

楠木左右相接时，先把两边的木纹线逐条对齐再混合，否则会看到一道竖缝；石头沿两边差别最小的线裁接。
