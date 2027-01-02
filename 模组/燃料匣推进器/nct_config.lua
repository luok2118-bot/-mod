-- 原型和运行阶段共用同一组参数。普通品质推进器每刻从两个内置液槽各消耗 1 单位。
local c = {
  engine = "nct-cartridge-thruster",
  cartridge = "nct-propellant-cartridge",
  technology = "nct-cartridge-propulsion",
  generator = "nct-cartridge-generator",
  cell = "nct-power-cartridge",
  category = "nct-ship-power",
  power_tech = "nct-ship-electricity",
  cell_joules = 100000000,
  fuel = "thruster-fuel",
  oxidizer = "thruster-oxidizer",
  percent = settings.startup["nct-thrust-percent"].value,
  seconds = settings.startup["nct-seconds-per-cartridge"].value,
  step = 30
}

function c.multiplier(level)
  return 1 + 0.3 * level
end

function c.charge(level)
  return math.floor(c.seconds * 60 * c.multiplier(level) + 0.5)
end

return c
