# WCLiquidGlass Icons

这里保存 WCLiquidGlass 自有图标的母版与运行时资源。

- `Source/Brand.svg` 与 `Source/WCLiquidGlass.icon`：2026-12-06 确认的薄荷绿微笑水母标志的可编辑母版与原生图标项目。
- `Source/Brand.png`、`Source/dark/Brand.png`：从同一原生图标的 Default / Dark 渲染缩小为 400×400 RGBA 的正式品牌资源，供 GitHub README 使用并保留为带底板的品牌资源；不再通过旧黑灰像素分类换色。
- `Source/BrandAction.svg`、`Source/dark/BrandAction.svg`：相同水母几何在动作入口的高对比透明版本，1024×1024 画布内宽 660px。由 `render-brand-action.py` 从 `Brand.svg` 生成，同时生成实际 UIKit 矢量路径 `WCLiquidGlassBrandAction.h`。
- 其余设置功能图标继续使用原有 SVG / 深色 SVG；微信功能素材不变。
- `Rendered`：最终 PNG。带底板的品牌图标及功能图标字节嵌入 dylib 的 `WCLiquidGlassIconAssets.c`，无需依赖安装目录。动作 PNG 仅供审阅，运行时动作入口及品牌卡直接按屏幕 scale 绘制生成的矢量路径；品牌卡放大同一透明水母标志，不绘制方形背景。

仅更新品牌：`zsh Resources/Icons/render-settings-icons.zsh brand`。
同时重新渲染所有设置图标：`zsh Resources/Icons/render-settings-icons.zsh all`。
修改后检查浅/深色资源、28pt 动作入口、58pt 品牌卡以及本地包构建。历史设计图仅作档案，不参与构建。
