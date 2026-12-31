# 嗅影库界面效果图

[桌面片库](desktop.png) · [手机片库、分集详情与下载任务](mobile.png)

界面为静态设计提案，片名、容量与任务数据均为示例。沿用项目图标。搜索、排序、视图切换和存储用量为拟议功能。

分集默认显示「第 N 集」，仅在有真实集名时附加名称。续播卡片有季号时显示「第 N 季 · 第 M 集」，无季号时只显示集号。

## 画面生成提示词

使用内置 image_gen 生成无字电影画面，再用 HTML 和 CSS 排版并由 Edge 导出效果图。

```text
Use case: photorealistic-natural. Generate a WIDE 2:1 aspect ratio edge-to-edge film stills contact sheet for an offline cinema library mockup. Only photographic imagery, ZERO typography. Precise straight rectangular tile layout. This is a texture atlas with 7 separate original films. No spacing, no gutters, no borders, no strokes, no type, no numbers, no logos, no film sprockets, no frames. 
TOP HALF of the canvas: one single epic panoramic very wide (4:1) anamorphic film still, full width, exactly 50% of canvas height. Breathtaking expansive Icelandic black sand coast, reflected light on fine ripples of seawater on the beach, rugged misty mountains in distance, foaming waves, soft warm pale apricot sunset breaking through thick gray-blue clouds on the right. A single solitary adult explorer with windswept short dark hair and a bright burnt-orange hooded expedition jacket and small pack, seen from behind at 69% across image, close enough to fill 65% of the height of that panoramic strip, looking toward the far sea with a lonely slender white lighthouse on dark rocky cliff at 83% across. An intimate contemplative scene with an astonishing sense of scale. LEFT third of panorama is dark moody blue shadow mountains, deep petrol. Cinematic fine grain, spectacular detailed real location photography.
BOTTOM HALF: exactly SIX perfectly equal-width separate vertical 2:3 poster images in ONE row. Each image is precisely 1/6 of canvas width, extends from center seam to bottom. Beautiful distinctive high-end arthouse film key art contrasting in color, pure photographs with focal subjects throughout, no text or lettering. From left to right: 
1. Atmospheric double exposure portrait side profile of a young adult Chinese woman with short straight hair at night in a taxi looking through wet window, saturated turquoise with red neon reflections, noir. 
2. Distant tiny black silhouette of one climber against massive white snowy Himalayan peak in silver fog, extreme vertical alpine scale, high key almost monochrome white pale blue, breathtaking.
3. Vibrant warm tangerine graphic sky, giant pale yellow sun, silhouette of a red vintage racing car on an open desert road kicking up dust, striking vintage print, dramatic movement.
4. Lush dark emerald-green ancient forest, shafts of light, full body majestic stag looking over shoulder, wildlife photography. 
5. Close-up portrait of handsome adult East Asian man in midcentury cream suit smoking no cigarettes, amber blinds casting stripes over eyes, vintage golden film noir, dramatic chiaroscuro.
6. A monumental detailed humpback whale floating above a tiny scuba diver, cobalt underwater sunbeams, ocean depths. 
Maintain exact layout of one wide panorama above 6 independent equally sized portraits. Top row and bottom row equal height. ABSOLUTELY TEXT FREE everywhere.
```
