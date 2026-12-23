-- 机库动画共用的图集参数。机甲出仓直接复用行走图集的朝南一行。
return {
  work_frames = 32,
  gate_frames = 48,
  walk_frames = 24,
  walk_size = 168,
  walk_scale = 0.75,
  -- 支撑脚在半个循环内沿地面反向走过 32 个贴图像素。
  step = 0.75,
  shift = -1.10,
  spacing = 2.5,
}
