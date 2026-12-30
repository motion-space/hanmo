# 笔架上的毛笔和橡皮

在 Blender 5.1.1 里编辑这两个工程。Git LFS 保存 `.blend` 原件，iOS 书桌沿用
[`DeskTools` 资源目录](../../apps/ios/Hanmo/Assets.xcassets/DeskTools)里的透明 PNG。
构建 App 无需安装 Blender。

- `brushes.blend` 按 `BrushKind.id` 分成四个场景。小楷用 `xiaokai`，中楷用
  `zhongkai`，大楷用 `dakai`，斗笔用 `dou`。
- `eraser.blend` 的 `eraser` 场景包含橡皮和纸套。

毛笔材质里的 `Ink traces`、`Lacquer` 和 `Brass` 节点组分别控制笔毛残墨、漆面磨痕和铜箍氧化。
在着色器编辑器里调节各组的 `Wear`，设为 0 可还原该材质做旧前的外观。

## 笔与印

从笔架的「编辑笔身」或印章面板的「编辑章身」进入横排。摆不下整排时，右侧露出下一件的一部分。
左右滑动可以停在任意位置，进出详情保留横排的位置。点开一件后，单指可向任意方向转动，
双指可捏合缩放或扭转。双击模型或点底部百分比切换近景和全貌。点旁边的复位键回到初始视角，
途中可以随时接手。转动或缩放时，上排编辑控件略向下淡出，松手后沿原路恢复。
底部标签、百分比和复位键始终可见。镜头只影响查看，不改变保存的外观。

「贴图」里的大小和位置分别调节。直接拖动数字或滑杆，双击对应读数可恢复原始大小或回到正中。
背景从底部的笔身色渐变至黑色。载入贴图时按不透明度取色，全透明图沿用材质色，
纯黑图保留很淡的中性光。改变视角或贴图位置不会重新取色。
点勾后外观留在设备上。点返回或从左边缘向右滑出会放弃编辑。
移除贴图并选回默认材质即可还原。换外观不会修改笔触、印面或已有作品。

iOS 和 Web 共用 `BrushModels` 的四组网格、材质图和缩略图，以及
[`BrushFinish.h`](../../apps/ios/Hanmo/Shaders/BrushFinish.h) 里的材质函数。
书写和横排仅使用平面图。iOS 印章复用 [印章模型](../seal/) 的方章和长章，按印面长宽比选择。
只有详情页加载所选物件的几何数据。印面继续由当前印章的刻字和印泥决定。

在仓库根目录，用 Blender 5.3 重新生成网格和未打光的 Cycles 颜色图。
第二个路径可省略，给出时会另存包含四支笔和七方内置印的可编辑工程。

```sh
git lfs pull --include="design/desk-tools/brushes.blend"
mkdir -p build
blender -b --factory-startup --python-exit-code 1 -P design/desk-tools/brush_models.py -- \
  design/desk-tools/brushes.blend build/Hanmo-Studio.blend
blender -b --factory-startup --python-exit-code 1 -P design/desk-tools/brush_materials.py
```

`.brush` 以 48 字节的小端 `HMB2` 头开头，包含顶点数、索引数和各部件尺寸。
每个顶点 16 字节，依次为四个有符号短整数（坐标和部件）、四个有符号字节（法线和填充）与两个半精度 UV，
其后是 16 位三角形索引。笔毫保留原始连续曲面。离线散毛用颜色图上的纤维细节表达，
避免大幅缩小时出现成排断点。编辑器和笔架沿用同一根笔杆的圆周与轴向坐标。

在 Xcode 的 Hanmo scheme 执行 Test 可检查模型、全笔取景、缩略图轮廓和外观存取。
`pnpm test` 包含不同刷新率下的横滑、回弹和中断用例。改模型后同时检查近景、横排与书桌，
并从 `ToolModel.gallery` 更新对应的 `gallery-*.png`，保留透明边缘。

## 重新渲染

在仓库根目录执行以下命令。若只检出了 LFS 指针，先运行
`git lfs pull --include="design/desk-tools/*.blend"`。

```sh
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
  --python-exit-code 1 --python design/desk-tools/render.py
```

脚本用 Cycles 覆盖四对毛笔图和一张橡皮图。修改工程时，把受影响的 PNG 一起纳入版本控制。

## 取景和分层

笔尖朝左，笔杆和纸套延伸到画面右边缘。相机正交俯视，每个设计单位渲染为 6 像素。
笔架按 [`DeskObjects.swift`](../../apps/ios/Hanmo/Desk/DeskObjects.swift) 中的尺寸缩放图片，
并根据选中状态添加投影。不要把桌面或投影烘进图片。

每支笔的两个视图层共用相机。`Dry` 渲染整支干笔，`Ink` 用中性灰材质渲染湿笔毛，
并通过 `Handle` 集合的 Holdout 遮去笔斗和笔杆。两张图须保持像素对齐，不要单独裁切。
`BrushHead` 用湿笔毛的透明度限定着色范围，用强光混合保留笔毛的明暗，再根据含墨量从笔尖向笔根渐隐。

### 整支的图

脚本还会给每支笔和橡皮各渲染一套 `-whole` 的图（`Brush-<id>-whole`、`Brush-<id>-whole-ink`、`Eraser-whole`）：同一台相机，
把取景拉到工具的尾端，每单位的像素数不变。直板 iPhone 竖屏的托盘里工具整支横躺，不伸出托盘，用的是这一套；
各图的单位尺寸记在 `DeskObjects.swift` 的 `BrushHead.wholeUnits` 和 `RubberBlock.wholeUnits` 里，改了模型的长度要一起改。

## 托盘

`tray.py` 不依赖工程文件：它用脚本建一个带边沿的托盘，借 `brushes.blend` 里的灯光渲染成灰模，再换算成两张图放进
`DeskTools` 资源目录。`Tray-shade` 是托盘的明暗和它落在桌上的投影，`Tray-mask` 是托盘的轮廓。App 把选中的木纹
裁成轮廓的形状，再盖上明暗（`TraySurface`），所以换木头不用重新渲染；两张图都从中间拉伸，一次渲染适用于任何尺寸的托盘。

```sh
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
  --python-exit-code 1 --python design/desk-tools/tray.py
```

脚本开头的尺寸（边沿宽、圆角、留给投影的边距）和 `Glass.swift` 里 `TraySurface` 的常量是同一组数，改一处要改另一处。

## 纸叠里的纸

`paper.py` 同样不依赖工程文件：脚本建三张带折痕、起伏和翘角的灰纸（纸边是手工纸的毛边，不是裁出来的直边），借 `brushes.blend` 的灯光渲染，换算成 `Sheet-N-shade`（明暗和投影）
与 `Sheet-N-mask`（轮廓）。App 把纸的颜色裁成轮廓的形状再盖上明暗（`PaperSheet`，`DeskObjects.swift`），两张图随纸叠的形状拉伸。

```sh
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
  --python-exit-code 1 --python design/desk-tools/paper.py
```

## 毛毡的边

`felt.py` 也不依赖工程文件：脚本建一块几点厚的灰毡（边是手裁的、不齐，几处边和角翘离桌面），借 `brushes.blend` 的灯光渲染，
再把轮廓按纤维和绒簇的粗细裁出毛边，换算成 `Felt-shade`（明暗和投影）与 `Felt-mask`（轮廓）。App 用 `feltEdge`
（`Surfaces.metal`）把这两张图铺到任意大小的毛毡四周：四角原样，中间的边来回镜像重复（`FeltMat`，`DeskObjects.swift`）。
毛毡表面的纤维纹理另见 `design/desk-surfaces/make.py` 的 `felt()`。

设置页和书桌页垫的那张纸由 `page.py` 生成（借用 `felt.py` 的渲染）：`Page-shade` 与 `Page-mask` 是轻微撕毛的纸边
（`PagePaper`，`DeskObjects.swift`）。

```sh
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
  --python-exit-code 1 --python design/desk-tools/felt.py
```
