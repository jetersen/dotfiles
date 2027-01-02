(.[0] // {})
| .wallpaperFolders //= []
| if any(.wallpaperFolders[]; .path == $folder) then .
  else .wallpaperFolders += [{path: $folder}] end
| .wallpaperCyclingFolderPath = $folder
| .wallpaperCyclingEnabled = true
| .wallpaperCyclingRandom = true
| .wallpaperCyclingMode = "interval"
| .wallpaperCyclingInterval = 3600
| .wallpaperPath as $current
| if ($ARGS.positional | index($current)) == null
  then .wallpaperPath = ($folder + "/clearnight.jpg") else . end
