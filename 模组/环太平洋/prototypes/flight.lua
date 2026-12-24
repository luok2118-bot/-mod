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
for _,cue in ipairs({"wash","impact"}) do
  data:extend({{
    type="animation",name="pacific-rim-jump-"..cue,
    filename=root.."entity/jump-"..cue..".png",width=240,height=192,
    frame_count=cue=="wash" and 112 or 48,line_length=8,scale=.86,
    shift={0,cue=="wash" and bay.shift or -.73},
  }})
end
data:extend({{
  type="animation",name="pacific-rim-jump-exhaust",filename=root.."entity/jump-exhaust.png",
  width=96,height=128,shift={0,48*bay.walk_scale/32},scale=bay.walk_scale,
  frame_count=64,line_length=8,draw_as_glow=true,
}})
data:extend({sounds.jump("lift"),sounds.jump("land")})
