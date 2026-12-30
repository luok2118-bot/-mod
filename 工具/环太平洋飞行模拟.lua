-- 两套离线测试共用的最小引擎替身。set_movement 只写速度，下一 tick 才会改变坐标。
return function(surface,proto,command,land)
  local seq=10000
  prototypes={entity=setmetatable({},{__index=function() return proto end})}
  local sim={}
  function sim.attach(e)
    e.destroy=function() assert(e.valid) e.valid=false return true end
    return e
  end
  surface.get_tile=function() return {prototype={items_to_place_this=sim.paved}} end
  surface.create_entity=function(spec)
    if spec.name:match("^pacific%-rim%-jump%-") then
      sim.pulses=sim.pulses or {}
      sim.pulses[#sim.pulses+1]=spec
      return
    end
    assert(spec.snap_to_grid==false and spec.force)
    local airborne=spec.name:match("%-air$")
    if not airborne and sim.reject then return end
    seq=seq+1
    local e=sim.attach{unit_number=seq,name=spec.name,position=spec.position,quality=spec.quality,
      force=spec.force,surface=surface,valid=true,prototype=proto,orientation=.25}
    if airborne then
      e.type,e.time_to_live="combat-robot",3600
      e.set_movement=function(delta,speed)
        assert(speed>=0 and speed<=.16)
        local k=speed/math.sqrt(delta[1]^2+delta[2]^2)
        e.dx,e.dy=delta[1]*k,delta[2]*k
      end
    else
      e.type,e.commandable="unit",{}
      e.commandable.set_command=function(c) command(e,c) end
      if land then land(e) end
    end
    return e
  end
  function sim.step()
    for id in pairs(storage.flights) do
      local e=storage.robots[id].entity
      if e.valid and e.type=="combat-robot" then
        e.position={x=e.position.x+(e.dx or 0),y=e.position.y+(e.dy or 0)}
        e.time_to_live=e.time_to_live-1
        assert(e.time_to_live>0)
      end
    end
  end
  return sim
end
