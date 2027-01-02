-- LK数据属性自定义 —— 启动设置

data:extend({
  {
    type = "int-setting",
    name = "lk-rocket-silo-spares",
    setting_type = "startup",
    default_value = 5,
    minimum_value = 0,
    maximum_value = 10,
    order = "lk-a[rocket-silo]"
  },
})
