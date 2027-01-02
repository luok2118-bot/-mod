-- 仅供独立测试场景使用，模拟恒功率负载，不向电网回送电能。
for _, mw in ipairs({1, 2, 5, 7}) do
  local load = table.deepcopy(data.raw["electric-energy-interface"]["electric-energy-interface"])
  load.name = "nct-test-load-" .. mw
  load.energy_source = {
    type = "electric", usage_priority = "secondary-input",
    input_flow_limit = mw .. "MW", output_flow_limit = "0W", buffer_capacity = "1MJ"
  }
  load.energy_production, load.energy_usage = "0W", mw .. "MW"
  load.minable = nil
  data:extend({load})
end
