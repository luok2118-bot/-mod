-- LK数据属性自定义（data-final-fixes）
-- 按启动设置修改原版原型的字段。
--
-- 用法：在下面的 overrides 列表里追加条目。
-- 每条：
--   type  = 原型类型（data.raw 的第一级键，如 "assembling-machine"、"rocket-silo"）
--   name  = 原型内部名
--   apply = function(proto) ... end，直接改 proto 的字段
--
-- 注意：
--  * 这是 data 阶段修改，只在加/改模组后重新进游戏时生效；
--  * 改之前最好判断字段是否存在，避免别的模组没有这个字段时报错；
--  * 修改数值会影响平衡，自己用就好。

local overrides = {
  {
    -- 火箭井：备用火箭数（不含井口那一发）
    -- 总发数 = 1（井口）+ N（备用）；cap 的单位是“备用部分的火箭零件”。
    -- 原版 cap = rocket_parts_required（1 发备用）；设 0 不再预制备用；
    -- 设 5 = 井下 5 发备用（零件上限 5 × 每发零件数）。
    type = "rocket-silo",
    name = "rocket-silo",
    apply = function(proto)
      local spares = settings.startup["lk-rocket-silo-spares"]
      spares = spares and spares.value or 5
      local required = proto.rocket_parts_required or 50
      proto.rocket_parts_storage_cap = required * spares
    end,
  },

  -- 模板：以后加自己的属性修改，照这个格式写
  -- {
  --   type = "assembling-machine",
  --   name = "assembling-machine-3",
  --   apply = function(proto)
  --     proto.crafting_speed = 2.0
  --   end,
  -- },
}

for _, o in ipairs(overrides) do
  local group = data.raw[o.type]
  local proto = group and group[o.name]
  if proto then
    o.apply(proto)
  else
    log("lk-custom-mod-series: 数据属性自定义跳过不存在的原型 " .. tostring(o.type) .. "/" .. tostring(o.name))
  end
end
