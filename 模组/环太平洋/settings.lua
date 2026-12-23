-- 管理员可为整张地图覆盖科技曲线。每个阵营单独计算实际占用。
data:extend({{
  type = "int-setting", name = "pacific-rim-capacity", setting_type = "runtime-global",
  default_value = -1, minimum_value = -1, maximum_value = 100000,
}})
