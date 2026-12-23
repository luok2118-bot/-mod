-- 仅调整机甲自身的武器参数，保留原版攻击效果、弹药及科技加成机制。
-- 伤害倍率作用于每次攻击，物理抗性先减固定值再按百分比减伤。
return {
  gpt = {
    health = 960, speed = 0.068, range = 1.6, cooldown = 32, damage = 4,
    physical = 4, percent = 15, acid = 20,
  },
  claude = {
    health = 460, speed = 0.062, range = 18, cooldown = 6, damage = 2.4,
    physical = 2, percent = 5, acid = 10,
  },
  deepseek = {
    health = 300, speed = 0.056, range = 30, cooldown = 84, damage = 1,
    physical = 0, percent = 0, acid = 0,
  },
}
