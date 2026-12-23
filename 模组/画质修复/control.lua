commands.add_command("graphics-fix-status", {"graphics-fix.command-help"}, function(event)
  local message = {"graphics-fix.status", script.active_mods[script.mod_name]}
  if event.player_index then
    game.get_player(event.player_index).print(message)
  else
    log(message)
  end
end)
