commands.add_command("workbench-status", {"workbench.command-help"}, function(event)
  local message = {"workbench.status", script.active_mods[script.mod_name]}
  if event.player_index then
    game.get_player(event.player_index).print(message)
  else
    log(message)
  end
end)
