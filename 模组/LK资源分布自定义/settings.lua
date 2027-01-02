-- LK资源分布自定义 —— 启动设置
--
-- 数值单位是百分比：
--   -1      不覆盖（原版界面/预设照常工作）
--    0      不生成该资源
--    1~600  自定义“分布情况”百分比，支持小数
-- 大于 0 且小于 1 的值会在数据/运行时按 1% 处理；
-- 游戏在极低频率下会生成极慢或出现异常，1% 是实测可稳定生成的下限。

local definitions = {
  {name = "lk-dist-all", order = "lk-a", default = -1},

  -- 瑙维斯
  {name = "lk-dist-iron-ore", order = "lk-b01", default = -1},
  {name = "lk-dist-copper-ore", order = "lk-b02", default = -1},
  {name = "lk-dist-stone", order = "lk-b03", default = -1},
  {name = "lk-dist-coal", order = "lk-b04", default = -1},
  {name = "lk-dist-crude-oil", order = "lk-b05", default = -1},
  {name = "lk-dist-uranium-ore", order = "lk-b06", default = -1},

  -- 祝融星
  {name = "lk-dist-vulcanus-coal", order = "lk-c01", default = -1},
  {name = "lk-dist-tungsten-ore", order = "lk-c02", default = -1},
  {name = "lk-dist-calcite", order = "lk-c03", default = -1},
  {name = "lk-dist-sulfuric-acid-geyser", order = "lk-c04", default = -1},

  -- 句芒星
  {name = "lk-dist-gleba-stone", order = "lk-d01", default = -1},

  -- 雷神星
  {name = "lk-dist-scrap", order = "lk-e01", default = -1},

  -- 玄冥星
  {name = "lk-dist-aquilo-crude-oil", order = "lk-f01", default = -1},
  {name = "lk-dist-fluorine-vent", order = "lk-f02", default = -1},
  {name = "lk-dist-lithium-brine", order = "lk-f03", default = -1},
}

local setting_prototypes = {}
for _, definition in ipairs(definitions) do
  setting_prototypes[#setting_prototypes + 1] = {
    type = "double-setting",
    name = definition.name,
    setting_type = "startup",
    default_value = definition.default,
    minimum_value = -1,
    maximum_value = 600,
    order = definition.order,
  }
end

data:extend(setting_prototypes)
