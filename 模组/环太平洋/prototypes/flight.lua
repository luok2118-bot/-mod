-- 所有武器、底盘和品质共用同一套方向图集。飞行时机身、投影、喷焰分层运动。
local bay = require("bay")
local sounds = require("prototypes.sounds")
local root = "__pacific-rim__/graphics/"
for _,model in ipairs({"gpt","claude","deepseek"}) do
  for dir=0,bay.directions-1 do
    local function register(suffix,w,h,scale,shift)
      local layer = {
        type="animation", name="pacific-rim-jump-"..model.."-"..dir..suffix,
        filename=root.."mechs/"..model.."-jump"..suffix.."-"..(math.floor(dir/8)+1)..".png",
        width=w,height=h,scale=scale,shift=shift,frame_count=32,line_length=16,
        y=(dir%8)*2*h,allow_forced_downscale=true,
      }
      if suffix=="-shadow" then layer.draw_as_shadow=true end
      if suffix=="-light" then layer.draw_as_glow=true end
      data:extend({layer})
    end
    register("",176,224,bay.walk_scale,{0,bay.shift})
    register("-light",88,112,2*bay.walk_scale,{0,bay.shift})
    register("-shadow",144,96,2*bay.walk_scale,{44*bay.walk_scale/32,12*bay.walk_scale/32})
  end
end
data:extend({{
  type="animation",name="pacific-rim-jump-impact",
  filename=root.."entity/jump-impact.png",width=240,height=192,
  frame_count=48,line_length=8,scale=.86,shift={0,-.73},
}})
data:extend({{
  type="animation",name="pacific-rim-jump-exhaust",filename=root.."entity/jump-exhaust.png",
  width=96,height=128,shift={0,48*bay.walk_scale/32},scale=bay.walk_scale,
  frame_count=64,line_length=8,draw_as_glow=true,
}})
data:extend({sounds.jump("lift"),sounds.jump("land")})

-- 脚底喷射先把地面尘土向外吹开，外圈减速后才随风飘散。
-- 烟团由引擎独立模拟，不随飞行时长拉伸。地面层低于机身，保留喷口和腿部轮廓。
local prefix="pacific-rim-jump-"
local function plume(name,tint,life,size,drag,wind)
  data:extend({{
    type="trivial-smoke", name=prefix..name, color=tint, duration=life,
    fade_in_duration=3, fade_away_duration=life-4, spread_duration=life,
    start_scale=.12, end_scale=size, affected_by_wind=wind,
    movement_slow_down_factor=drag, render_layer=wind and "smoke" or "lower-object-above-shadow",
    animation={filename="__base__/graphics/entity/smoke/smoke.png",width=152,height=120,
      frame_count=60,line_length=5,animation_speed=53/life,flags={"smoke"}},
  }})
end
plume("vapor",{.56,.60,.62,.64},23,.32,.93,true)
plume("dust",{.51,.38,.24,.55},52,.51,.948,false)
plume("grit",{.39,.38,.36,.43},34,.36,.936,false)
plume("haze",{.32,.30,.27,.34},74,.58,.91,true)
local function burst(name,count,speed,rise)
  return {type="create-trivial-smoke",smoke_name=prefix..name,repeat_count=count,
    offset_deviation={{-.14,-.14},{.14,.14}},initial_height=.025,
    speed_from_center=speed,speed_from_center_deviation=speed*.34,
    speed={0,-rise},starting_frame=3,starting_frame_deviation=3}
end
local function pulse(name,effects)
  data:extend({{
    type="explosion",name=prefix..name,hidden=true,flags={"not-on-map"},
    animations={{filename="__core__/graphics/empty.png",width=1,height=1}},
    created_effect={type="direct",action_delivery={type="instant",target_effects=effects}},
  }})
end
pulse("ignition",{burst("vapor",3,.052,.024)})
pulse("soil",{burst("dust",7,.125,.008),burst("haze",3,.085,.018)})
pulse("mist",{burst("vapor",7,.112,.026)})
pulse("paving",{burst("grit",4,.115,.006),burst("vapor",2,.09,.014)})
