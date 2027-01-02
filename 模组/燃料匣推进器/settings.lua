data:extend({
  {
    type = "int-setting",
    name = "nct-thrust-percent",
    setting_type = "startup",
    default_value = 75,
    minimum_value = 50,
    maximum_value = 100,
    order = "a"
  },
  {
    type = "int-setting",
    name = "nct-seconds-per-cartridge",
    setting_type = "startup",
    default_value = 20,
    minimum_value = 10,
    maximum_value = 60,
    order = "b"
  }
})
