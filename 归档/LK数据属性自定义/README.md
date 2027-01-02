# LK数据属性自定义

LK 个人制作、使用、维护。按启动设置修改原版原型属性。

## 当前提供的修改

| 设置 | 默认 | 作用 |
|---|---|---|
| `lk-rocket-silo-spares` | 5 | 火箭井备用火箭数（不含井口那一发）。0 = 不预制备用；1 = 原版（1 发备用）；5 = 井口 1 发 + 井下 5 发备用 |

内部实现：`rocket_parts_storage_cap = 每发火箭零件数 × 备用数`。
Space Age 下每发 50 个零件，所以默认 5 备用 = 零件上限 250（总 6 发）。

## 界面限制（重要）

原版火箭井界面只有两个火箭位置：井口 1 发 + 备用 1 发；第二根进度条到 100% 后就不再上涨。
**超出的备用火箭不会显示成更多火箭实体**，而是以“火箭零件”的形式存在井里。
验证方法：悬停火箭井，看侧栏的火箭零件数，除以每发零件数（Space Age = 50）就是实际备用发数。

## 加新属性

编辑 `data-final-fixes.lua` 顶部的 `overrides` 列表：

```lua
{
  type = "assembling-machine",
  name = "assembling-machine-3",
  apply = function(proto) proto.crafting_speed = 2.0 end,
},
```

- `type` / `name` 是 `data.raw` 里的键；
- `apply` 直接改 proto 字段；
- 必须放在 `data-final-fixes.lua`：所有模组（包括 Space Age 把火箭井改成 50 零件/发）都改完之后才执行，
  在 `data.lua` 里改会按旧数值计算（实测会算错）。

改完重启游戏生效；这是启动设置，不能热改。
